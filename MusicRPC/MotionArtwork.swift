import Foundation
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

// MARK: - Config handed to the background pipeline

struct MotionConfig {
    var apiBase: String
    var repo: String
    var branch: String
    var folder: String
    var token: String
}

enum MotionLookup {
    case ready(URL)
    case working
    case unavailable(String)
    case startNeeded
}

// MARK: - Naming

enum MotionNaming {
    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func key(artist: String, album: String) -> String {
        norm(artist) + "|" + norm(album)
    }

    /// File-name-safe, ASCII-only name such as "linkin-park-living-things-1a2b3c".
    /// The short hash keeps different albums from colliding and handles non-Latin titles.
    static func slug(artist: String, album: String) -> String {
        func clean(_ s: String) -> String {
            var out = ""
            var lastDash = false
            for u in norm(s).unicodeScalars {
                if u.isASCII, CharacterSet.alphanumerics.contains(u) {
                    out.unicodeScalars.append(u)
                    lastDash = false
                } else if !lastDash, !out.isEmpty {
                    out.append("-")
                    lastDash = true
                }
            }
            while out.hasSuffix("-") { out.removeLast() }
            return String(out.prefix(40))
        }
        let hash = SHA256.hash(data: Data(key(artist: artist, album: album).utf8))
            .prefix(3).map { String(format: "%02x", $0) }.joined()
        return [clean(artist), clean(album), hash].filter { !$0.isEmpty }.joined(separator: "-")
    }
}


// MARK: - Alternate-edition matching

/// Recognizes common re-release labels without stripping meaningful versions such as "Live" or "Acoustic".
enum MotionAlbumEdition {
    private static let editionPattern = #"(?i)\s*(?:[\(\[\{]\s*)?(?:the\s+)?(?:(?:super\s+)?deluxe|expanded|(?:\d+(?:st|nd|rd|th)\s+)?anniversary|special|bonus(?:\s+(?:tracks?|disc))?|platinum|complete|collector(?:'s)?|legacy|gold|tour|limited|international|remastered|reissue|extended|til\s+dawn|target(?:\s+exclusive)?|amazon(?:\s+exclusive)?|itunes(?:\s+exclusive)?|digital\s+deluxe)\b[^)\]\}]*[\)\]\}]?\s*$"#

    static func originalTitle(from album: String) -> String? {
        let searchableAlbum = album.replacingOccurrences(
            of: #"(?i)\s*[\(\[]\s*(?:explicit|clean)\s*[\)\]]\s*$"#,
            with: "",
            options: .regularExpression
        )
        guard let range = searchableAlbum.range(of: editionPattern, options: .regularExpression) else { return nil }
        let candidate = String(searchableAlbum[..<range.lowerBound])
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—:|[](){}"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty,
              MotionNaming.norm(candidate) != MotionNaming.norm(album) else { return nil }
        return candidate
    }
}

/// Only borrows the original release's animation when its static cover is visually close to
/// the currently playing edition. A difference hash is resilient to resizing and mild compression.
enum MotionEditionMatcher {
    private struct SearchResponse: Decodable {
        let results: [AlbumResult]
    }
    private struct AlbumResult: Decodable {
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
    }
    private struct Fingerprint {
        let difference: UInt64
        let average: UInt64
    }
    private struct MusicBrainzResponse: Decodable {
        struct ReleaseGroup: Decodable {
            struct Credit: Decodable {
                struct Artist: Decodable { let name: String? }
                let name: String?
                let artist: Artist?
            }
            let id: String
            let title: String
            let artistCredit: [Credit]?
            enum CodingKeys: String, CodingKey { case id, title; case artistCredit = "artist-credit" }
        }
        let releaseGroups: [ReleaseGroup]
        enum CodingKeys: String, CodingKey { case releaseGroups = "release-groups" }
    }

    static func originalAlbum(artist: String, album: String, currentArtworkURL: URL?) async -> String? {
        guard let baseTitle = MotionAlbumEdition.originalTitle(from: album),
              let currentArtworkURL,
              let currentHash = await fingerprint(for: currentArtworkURL) else { return nil }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(baseTitle) \(artist)"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "limit", value: "50")
        ]

        let wantedArtist = MotionNaming.norm(artist)
        let wantedAlbum = MotionNaming.norm(baseTitle)
        var candidates: [AlbumResult] = []
        if let searchURL = components.url,
           let (data, response) = try? await URLSession.shared.data(from: searchURL),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) {
            candidates = decoded.results.filter { result in
                guard let name = result.collectionName, let candidateArtist = result.artistName else { return false }
                let a = MotionNaming.norm(candidateArtist)
                return MotionNaming.norm(name) == wantedAlbum &&
                    (a == wantedArtist || a.contains(wantedArtist) || wantedArtist.contains(a))
            }
        }

        for candidate in candidates {
            guard let artwork = candidate.artworkUrl100,
                  let url = URL(string: artwork),
                  await coversAreSimilar(currentHash, url: url) else { continue }
            return baseTitle
        }

        // Second catalog source: MusicBrainz release groups + Cover Art Archive.
        // It is only used when iTunes did not produce a visually safe match.
        guard var mb = URLComponents(string: "https://musicbrainz.org/ws/2/release-group/") else { return nil }
        mb.queryItems = [
            URLQueryItem(name: "query", value: "releasegroup:\"\(baseTitle)\" AND artist:\"\(artist)\""),
            URLQueryItem(name: "fmt", value: "json"),
            URLQueryItem(name: "limit", value: "15")
        ]
        guard let mbURL = mb.url else { return nil }
        var mbRequest = URLRequest(url: mbURL)
        mbRequest.timeoutInterval = 12
        mbRequest.setValue("MusicRPC-Kawaii/1.0 (artwork matching)", forHTTPHeaderField: "User-Agent")
        guard let (mbData, mbResponse) = try? await URLSession.shared.data(for: mbRequest),
              (mbResponse as? HTTPURLResponse)?.statusCode == 200,
              let catalog = try? JSONDecoder().decode(MusicBrainzResponse.self, from: mbData) else { return nil }

        for release in catalog.releaseGroups {
            let titleMatches = MotionNaming.norm(release.title) == wantedAlbum
            let artistMatches = release.artistCredit?.contains { credit in
                let name = credit.artist?.name ?? credit.name ?? ""
                let normalized = MotionNaming.norm(name)
                return normalized == wantedArtist || normalized.contains(wantedArtist) || wantedArtist.contains(normalized)
            } ?? false
            guard titleMatches, artistMatches,
                  let coverURL = URL(string: "https://coverartarchive.org/release-group/\(release.id)/front-250"),
                  await coversAreSimilar(currentHash, url: coverURL) else { continue }
            return baseTitle
        }
        return nil
    }

    private static func coversAreSimilar(_ current: Fingerprint, url: URL) async -> Bool {
        guard let candidate = await fingerprint(for: url) else { return false }
        // Require both gradient structure (dHash) and broad light/dark layout (aHash) to agree.
        // This is deliberately conservative: uncertain matches are rejected rather than borrowed.
        let differenceDistance = (current.difference ^ candidate.difference).nonzeroBitCount
        let averageDistance = (current.average ^ candidate.average).nonzeroBitCount
        return differenceDistance <= 16 && averageDistance <= 18
    }

    private static func fingerprint(for url: URL) async -> Fingerprint? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 32
              ] as CFDictionary) else { return nil }

        var pixels = [UInt8](repeating: 0, count: 9 * 8)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 9, height: 8,
                                          bitsPerComponent: 8, bytesPerRow: 9,
                                          space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard rendered else { return nil }

        var difference: UInt64 = 0
        for y in 0..<8 {
            for x in 0..<8 {
                if pixels[y * 9 + x] > pixels[y * 9 + x + 1] {
                    difference |= (UInt64(1) << UInt64(y * 8 + x))
                }
            }
        }

        let sample = (0..<8).flatMap { y in (0..<8).map { x in pixels[y * 9 + x] } }
        let average = Double(sample.reduce(0) { $0 + Int($1) }) / Double(sample.count)
        var averageHash: UInt64 = 0
        for (index, value) in sample.enumerated() where Double(value) >= average {
            averageHash |= (UInt64(1) << UInt64(index))
        }
        return Fingerprint(difference: difference, average: averageHash)
    }
}

// MARK: - Motion artwork lookup (public API, returns an HLS video playlist)

enum MotionAPI {
    enum Result {
        case found(URL)
        case none
        case failed(String)
    }

    static func lookup(base: String, artist: String, album: String) async -> Result {
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: b + "/api/v1/artwork/search"),
              comps.scheme?.lowercased() == "https" else { return .failed("Motion artwork API address must be HTTPS") }
        comps.queryItems = [URLQueryItem(name: "artist", value: artist), URLQueryItem(name: "album", value: album)]
        guard let url = comps.url else { return .failed("Bad motion artwork API address") }

        var req = URLRequest(url: url)
        req.timeoutInterval = 45   // the first request for an album may make the server fetch it from Apple
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return .failed("Motion artwork API unreachable") }
        if http.statusCode == 404 { return .none }
        guard http.statusCode == 200 else { return .failed("Motion artwork API error (HTTP \(http.statusCode))") }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let s = json["url"] as? String, !s.isEmpty,
              let video = URL(string: s), video.scheme?.lowercased() == "https" else { return .none }
        return .found(video)
    }
}

// MARK: - GitHub hosting (contents API + raw.githubusercontent.com)

struct GitHubHost {
    enum Existence { case exists, missing, error(String) }

    let owner: String
    let repo: String
    let branch: String
    let folder: String
    let token: String

    init?(repoField: String, branch: String, folder: String, token: String) {
        var r = repoField.trimmingCharacters(in: .whitespacesAndNewlines)
        r = r.replacingOccurrences(of: "https://github.com/", with: "")
        if r.hasSuffix("/") { r.removeLast() }
        if r.hasSuffix(".git") { r.removeLast(4) }
        let parts = r.split(separator: "/").map(String.init)
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !t.isEmpty else { return nil }
        self.owner = parts[0]
        self.repo = parts[1]
        let b = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        self.branch = b.isEmpty ? "main" : b
        self.folder = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
        self.token = t
    }

    func path(forSlug slug: String, ext: String = "gif") -> String {
        folder.isEmpty ? "\(slug).\(ext)" : "\(folder)/\(slug).\(ext)"
    }

    private func encoded(_ path: String) -> String {
        path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
    }

    /// The public URL Discord will fetch. The repository must be public.
    func rawURL(path: String) -> URL? {
        URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(branch)/\(encoded(path))")
    }

    private func request(_ path: String, method: String) -> URLRequest? {
        guard var c = URLComponents(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(encoded(path))") else { return nil }
        if method == "GET" { c.queryItems = [URLQueryItem(name: "ref", value: branch)] }
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return req
    }

    func exists(path: String) async -> Existence {
        guard let req = request(path, method: "GET") else { return .error("Bad GitHub repo or folder") }
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return .error("GitHub unreachable") }
        switch http.statusCode {
        case 200: return .exists
        case 404: return .missing
        case 401, 403: return .error("GitHub rejected the token (needs Contents: read and write on this repo)")
        default: return .error("GitHub error (HTTP \(http.statusCode))")
        }
    }

    /// Returns nil on success, otherwise a short error message.
    func upload(path: String, data: Data) async -> String? {
        guard var req = request(path, method: "PUT") else { return "Bad GitHub repo or folder" }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "message": "Add animated artwork",
            "content": data.base64EncodedString(),
            "branch": branch,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return "GitHub unreachable during upload" }
        switch http.statusCode {
        case 200, 201: return nil
        case 422: return nil   // file already exists
        case 401, 403: return "GitHub rejected the token (needs Contents: read and write on this repo)"
        case 404: return "GitHub repo not found, or the token cannot access it"
        default: return "GitHub upload failed (HTTP \(http.statusCode))"
        }
    }
}

/// GitHub rejects simultaneous commits to the same branch, so every upload (GIFs and covers) goes through here.
actor UploadGate {
    static let shared = UploadGate()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

// MARK: - Video -> frames (on-device)

struct CapturedFrames {
    var frames: [CGImage]
    var times: [Double]
}

/// Plays the HLS motion artwork silently and samples frames. AVAssetImageGenerator cannot read HLS
/// streams, so this uses AVPlayerItemVideoOutput. It runs in real time (roughly the clip length).
@MainActor
final class MotionFrameCapturer {
    static func run(url: URL, maxSide: CGFloat = 300, fps: Double = 10, maxSeconds: Double = 15) async -> CapturedFrames? {
        let capturer = MotionFrameCapturer(maxSide: maxSide, maxSeconds: maxSeconds)
        return await capturer.capture(url: url, fps: fps)
    }

    private let maxSide: CGFloat
    private let maxSeconds: Double
    private var player: AVPlayer?
    private var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var timer: Timer?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var continuation: CheckedContinuation<CapturedFrames?, Never>?
    private var frames: [CGImage] = []
    private var times: [Double] = []
    private var reachedEnd = false
    private let ciContext = CIContext()

    private init(maxSide: CGFloat, maxSeconds: Double) {
        self.maxSide = maxSide
        self.maxSeconds = maxSeconds
    }

    private func capture(url: URL, fps: Double) async -> CapturedFrames? {
        await withCheckedContinuation { (cont: CheckedContinuation<CapturedFrames?, Never>) in
            self.continuation = cont

            let item = AVPlayerItem(asset: AVURLAsset(url: url))
            item.preferredMaximumResolution = CGSize(width: 640, height: 640)
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(output)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.actionAtItemEnd = .pause
            self.item = item
            self.output = output
            self.player = player

            statusObservation = item.observe(\.status, options: [.new]) { [weak self] it, _ in
                if it.status == .failed {
                    Task { @MainActor in self?.finish() }
                }
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.reachedEnd = true
                    self?.finish()
                }
            }
            timer = Timer.scheduledTimer(withTimeInterval: 1.0 / fps, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.sample() }
            }
            player.play()

            // Overall safety timeout (loading + playing).
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
                Task { @MainActor in self?.finish() }
            }
        }
    }

    private func sample() {
        guard let item, let output else { return }
        let t = item.currentTime()
        let seconds = t.seconds
        guard seconds.isFinite else { return }
        if seconds >= maxSeconds {
            reachedEnd = true   // long clip: keep the first maxSeconds
            finish()
            return
        }
        guard output.hasNewPixelBuffer(forItemTime: t),
              let buffer = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) else { return }
        if let last = times.last, seconds <= last { return }
        guard let image = makeImage(buffer) else { return }
        frames.append(image)
        times.append(seconds)
    }

    private func makeImage(_ buffer: CVPixelBuffer) -> CGImage? {
        let ci = CIImage(cvPixelBuffer: buffer)
        let longest = max(ci.extent.width, ci.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxSide / longest)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaled, from: scaled.extent)
    }

    private func finish() {
        guard let cont = continuation else { return }
        continuation = nil
        timer?.invalidate()
        timer = nil
        player?.pause()
        if let o = endObserver { NotificationCenter.default.removeObserver(o) }
        endObserver = nil
        statusObservation = nil
        if let output, let item { item.remove(output) }
        player = nil
        item = nil
        output = nil
        // A clip that stalled part-way (timeout) would give a truncated GIF, so it counts as a failure.
        if reachedEnd, frames.count >= 6 {
            cont.resume(returning: CapturedFrames(frames: frames, times: times))
        } else {
            cont.resume(returning: nil)
        }
    }
}

// MARK: - Frames -> GIF

enum GIFEncoder {
    static func encode(frames: [CGImage], times: [Double], maxBytes: Int) -> Data? {
        var f = frames
        var d = delays(from: times)
        while true {
            guard let data = encodeOnce(frames: f, delays: d) else { return nil }
            if data.count <= maxBytes || f.count <= 24 { return data }
            // Too large for comfortable hosting: keep every other frame and double the delays.
            var nf: [CGImage] = []
            var nd: [Double] = []
            var i = 0
            while i < f.count {
                nf.append(f[i])
                nd.append(d[i] + (i + 1 < f.count ? d[i + 1] : 0))
                i += 2
            }
            f = nf
            d = nd
        }
    }

    private static func delays(from times: [Double]) -> [Double] {
        guard times.count > 1 else { return times.map { _ in 0.1 } }
        var steps = zip(times.dropFirst(), times).map { $0 - $1 }
        let typical = steps.sorted()[steps.count / 2]
        steps.append(typical)
        return steps.map { min(max($0, 0.04), 0.5) }
    }

    private static func encodeOnce(frames: [CGImage], delays: [Double]) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames.count, nil) else { return nil }
        let fileProps = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
        for (i, image) in frames.enumerated() {
            let frameProps = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFDelayTime as String: delays[i]]]
            CGImageDestinationAddImage(dest, image, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}

// MARK: - The pipeline: API -> video -> GIF -> GitHub -> cached public URL

actor MotionArtworkService {
    private struct Entry: Codable {
        var url: String?    // nil = Apple has no motion artwork for this album
        var date: Date
    }

    private enum Outcome {
        case ready(URL)
        case none
        case failed(String)
    }

    private var entries: [String: Entry] = [:]
    private var failures: [String: (reason: String, date: Date)] = [:]
    private var active: Set<String> = []            // queued or running
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var busy = false

    private let storeKey = "motion.cache.v2"
    private let noneTTL: TimeInterval = 7 * 24 * 3600
    private let failureTTL: TimeInterval = 10 * 60
    private let maxQueued = 3

    init() {
        if let d = UserDefaults.standard.data(forKey: storeKey),
           let e = try? JSONDecoder().decode([String: Entry].self, from: d) {
            entries = e
        }
    }

    // MARK: lookups used by the engine

    func lookup(_ key: String) -> MotionLookup {
        if let e = entries[key] {
            if let s = e.url, let u = URL(string: s) { return .ready(u) }
            if Date().timeIntervalSince(e.date) < noneTTL {
                return .unavailable("Apple has no motion artwork for this album")
            }
            entries[key] = nil
            persist()
        }
        if active.contains(key) { return .working }
        if let f = failures[key], Date().timeIntervalSince(f.date) < failureTTL { return .unavailable(f.reason) }
        return .startNeeded
    }

    /// Reserves a slot for this album. False when too many conversions are already waiting.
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

    /// Forgets what the app remembers. It does not delete files already in your GitHub repo.
    func clearAll() {
        entries = [:]
        failures = [:]
        persist()
    }

    // MARK: running a conversion

    func process(key: String, artist: String, album: String, lookupAlbum: String? = nil,
                 currentArtworkURL: URL?, cfg: MotionConfig,
                 progress: @escaping @Sendable (String) async -> Void) async {
        await acquire()
        failures[key] = nil
        let outcome = await run(artist: artist, album: album, lookupAlbum: lookupAlbum ?? album,
                                currentArtworkURL: currentArtworkURL, cfg: cfg, progress: progress)
        switch outcome {
        case .ready(let u): entries[key] = Entry(url: u.absoluteString, date: Date()); persist()
        case .none: entries[key] = Entry(url: nil, date: Date()); persist()
        case .failed(let m): failures[key] = (m, Date())
        }
        active.remove(key)
        release()
    }

    private func run(artist: String, album: String, lookupAlbum: String, currentArtworkURL: URL?, cfg: MotionConfig,
                     progress: @escaping @Sendable (String) async -> Void) async -> Outcome {
        guard let host = GitHubHost(repoField: cfg.repo, branch: cfg.branch, folder: cfg.folder, token: cfg.token) else {
            return .failed("Set a GitHub repo (owner/repo) and token")
        }

        // Resolve the original-edition candidate before checking hosting, so the new edition-specific
        // filename cannot accidentally reuse an older GIF generated from the wrong release.
        let originalAlbum = await MotionEditionMatcher.originalAlbum(
            artist: artist, album: lookupAlbum, currentArtworkURL: currentArtworkURL
        )
        let slug = MotionNaming.slug(artist: artist, album: lookupAlbum) + (originalAlbum == nil ? "" : "-original")
        let path = host.path(forSlug: slug)
        guard let raw = host.rawURL(path: path) else { return .failed("Bad GitHub repo or folder") }

        await progress("Checking GitHub for existing animated artwork…")
        switch await host.exists(path: path) {
        case .error(let m): return .failed(m)
        case .exists:
            return await confirmReachable(raw) ? .ready(raw) : .failed("The GIF is in the repo but not reachable. Is the repo public?")
        case .missing: break
        }

        await progress(originalAlbum == nil
            ? "Looking up Apple Music motion artwork for \(lookupAlbum)…"
            : "Original album cover matches; looking up its animation…")

        let videoURL: URL
        if let originalAlbum {
            switch await MotionAPI.lookup(base: cfg.apiBase, artist: artist, album: originalAlbum) {
            case .found(let u):
                videoURL = u
            case .none:
                // The original has no motion artwork; try the exact edition before giving up.
                switch await MotionAPI.lookup(base: cfg.apiBase, artist: artist, album: lookupAlbum) {
                case .found(let u): videoURL = u
                case .none: return .none
                case .failed(let m): return .failed(m)
                }
            case .failed:
                // A transient lookup failure should not prevent the exact-edition attempt.
                switch await MotionAPI.lookup(base: cfg.apiBase, artist: artist, album: lookupAlbum) {
                case .found(let u): videoURL = u
                case .none: return .none
                case .failed(let m): return .failed(m)
                }
            }
        } else {
            switch await MotionAPI.lookup(base: cfg.apiBase, artist: artist, album: lookupAlbum) {
            case .found(let u): videoURL = u
            case .none: return .none
            case .failed(let m): return .failed(m)
            }
        }

        await progress("Converting motion artwork to a GIF (about 30 seconds, keep the app open)…")
        guard let captured = await MotionFrameCapturer.run(url: videoURL) else {
            return .failed("Could not play the motion artwork video")
        }
        let gif = await Task.detached(priority: .utility) {
            GIFEncoder.encode(frames: captured.frames, times: captured.times, maxBytes: 8_000_000)
        }.value
        guard let gif else { return .failed("GIF encoding failed") }

        await progress("Uploading the GIF to GitHub…")
        await UploadGate.shared.acquire()
        let uploadError = await host.upload(path: path, data: gif)
        await UploadGate.shared.release()
        if let err = uploadError { return .failed(err) }

        await progress("Waiting for GitHub to publish the GIF…")
        return await confirmReachable(raw) ? .ready(raw) : .failed("Uploaded, but the GIF is not reachable. Is the repo public?")
    }

    private func confirmReachable(_ url: URL) async -> Bool {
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

    // MARK: one conversion at a time

    private func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }

    private func persist() {
        if let d = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(d, forKey: storeKey) }
    }
}
