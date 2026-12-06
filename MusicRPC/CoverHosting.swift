import Foundation
import CryptoKit

struct CoverHostConfig {
    var repo: String
    var branch: String
    var folder: String
    var token: String
}

enum CoverLookup {
    case ready(URL)
    case working
    case unavailable(String)
    case startNeeded
}

/// Hosts album covers that Apple's catalog doesn't know (local files, uploads, obscure releases).
/// The cover is read from the phone's own music library, uploaded once per album to the user's GitHub repo,
/// and the public raw.githubusercontent.com address is remembered. File names are hashes, not song names.
actor CoverHostService {
    private var entries: [String: String] = [:]          // album key -> public cover URL
    private var failures: [String: (reason: String, date: Date)] = [:]
    private var active: Set<String> = []
    private let storeKey = "cover.host.cache.v1"
    private let failureTTL: TimeInterval = 10 * 60
    private let maxQueued = 4

    init() {
        if let d = UserDefaults.standard.data(forKey: storeKey),
           let e = try? JSONDecoder().decode([String: String].self, from: d) {
            entries = e
        }
    }

    /// One cover per album. Without a usable album name it falls back to artist + title.
    static func key(artist: String, album: String, title: String) -> String {
        let albumKnown = !MotionNaming.norm(album).isEmpty && !album.hasPrefix("Unknown")
        return albumKnown
            ? MotionNaming.norm(artist) + "|" + MotionNaming.norm(album)
            : MotionNaming.norm(artist) + "|" + MotionNaming.norm(title)
    }

    private static func slug(for key: String) -> String {
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return "covers/" + hash
    }

    func lookup(_ key: String) -> CoverLookup {
        if let s = entries[key], let u = URL(string: s) { return .ready(u) }
        if active.contains(key) { return .working }
        if let f = failures[key], Date().timeIntervalSince(f.date) < failureTTL { return .unavailable(f.reason) }
        return .startNeeded
    }

    func enqueue(_ key: String) -> Bool {
        if active.contains(key) { return true }
        guard active.count < maxQueued else { return false }
        active.insert(key)
        return true
    }

    func forget(_ key: String) {
        entries[key] = nil
        failures[key] = nil
        persist()
    }

    func clearAll() {
        entries = [:]
        failures = [:]
        persist()
    }

    func process(key: String, jpeg: Data, cfg: CoverHostConfig) async {
        let outcome = await run(key: key, jpeg: jpeg, cfg: cfg)
        switch outcome {
        case .success(let url):
            entries[key] = url.absoluteString
            persist()
        case .failure(let reason):
            failures[key] = (reason, Date())
        }
        active.remove(key)
    }

    private enum Outcome {
        case success(URL)
        case failure(String)
    }

    private func run(key: String, jpeg: Data, cfg: CoverHostConfig) async -> Outcome {
        guard let host = GitHubHost(repoField: cfg.repo, branch: cfg.branch, folder: cfg.folder, token: cfg.token) else {
            return .failure("Set a GitHub repo (owner/repo) and token to host covers")
        }
        let path = host.path(forSlug: Self.slug(for: key), ext: "jpg")
        guard let raw = host.rawURL(path: path) else { return .failure("Bad GitHub repo or folder") }

        switch await host.exists(path: path) {
        case .error(let m): return .failure(m)
        case .exists: break
        case .missing:
            await UploadGate.shared.acquire()
            let err = await host.upload(path: path, data: jpeg)
            await UploadGate.shared.release()
            if let err { return .failure(err) }
        }
        return await reachable(raw) ? .success(raw) : .failure("Cover uploaded but not reachable. Is the repo public?")
    }

    private func reachable(_ url: URL) async -> Bool {
        for _ in 0..<10 {
            var req = URLRequest(url: url)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 10
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (_, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200 { return true }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        return false
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(d, forKey: storeKey) }
    }
}
