import Foundation
import MediaPlayer
import CryptoKit

// MARK: - Model

struct WordTiming: Identifiable {
    let id: Int
    let text: String
    let start: Double
    let end: Double

    func progress(at t: Double) -> CGFloat {
        if end <= start { return t >= start ? 1 : 0 }
        return CGFloat(min(1, max(0, (t - start) / (end - start))))
    }
}

struct LyricLine: Identifiable {
    let id: Int
    let time: Double
    let text: String        // empty = instrumental break
    let end: Double
    let words: [WordTiming]
    let hasWordTiming: Bool // true when the source supplied real per-word times (not estimated)
}

// MARK: - LRC parsing

enum LyricsParser {
    private static let wordTag = try! NSRegularExpression(pattern: "<(\\d{1,2}):(\\d{2}(?:\\.\\d{1,3})?)>")

    private typealias Entry = (time: Double, text: String, marks: [(text: String, start: Double)]?)

    /// Parses synced lyrics in LRC format ("[mm:ss.xx] text"). If a line carries enhanced word tags
    /// ("<mm:ss.xx>word"), those real word times are used; otherwise each line's words are spread across
    /// the line's duration (see `spread`).
    static func parse(_ lrc: String) -> [LyricLine] {
        var entries: [Entry] = []

        for raw in lrc.components(separatedBy: .newlines) {
            var rest = raw.trimmingCharacters(in: .whitespaces)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = String(rest[rest.index(after: rest.startIndex)..<close])
                if let t = seconds(from: tag) { times.append(t) }
                rest = String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }
            guard !times.isEmpty else { continue }   // metadata such as [ar:...] or blank lines

            let marks = wordMarks(in: rest)
            let range = NSRange(location: 0, length: (rest as NSString).length)
            let clean = wordTag.stringByReplacingMatches(in: rest, range: range, withTemplate: "")
                .split(whereSeparator: { $0 == " " }).joined(separator: " ")
            for t in times { entries.append((t, clean, marks)) }
        }
        entries.sort { $0.time < $1.time }

        var lines: [LyricLine] = []
        for (i, e) in entries.enumerated() {
            let end = i + 1 < entries.count ? entries[i + 1].time : e.time + 6
            if let marks = e.marks, !marks.isEmpty {
                var words: [WordTiming] = []
                for (j, m) in marks.enumerated() {
                    let segmentEnd = j + 1 < marks.count ? marks[j + 1].start : min(end, m.start + 1.2)
                    for w in spread(m.text, start: m.start, end: segmentEnd, estimate: false) {
                        words.append(WordTiming(id: words.count, text: w.text, start: w.start, end: w.end))
                    }
                }
                lines.append(LyricLine(id: i, time: e.time, text: e.text, end: end,
                                       words: words, hasWordTiming: !words.isEmpty))
            } else {
                lines.append(LyricLine(id: i, time: e.time, text: e.text, end: end,
                                       words: spread(e.text, start: e.time, end: end), hasWordTiming: false))
            }
        }
        return lines
    }

    private static func seconds(from tag: String) -> Double? {
        let parts = tag.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) else { return nil }
        return m * 60 + s
    }

    /// Splits "<00:12.00>Hello <00:12.50>world" into [("Hello ", 12.0), ("world", 12.5)].
    private static func wordMarks(in body: String) -> [(text: String, start: Double)]? {
        let ns = body as NSString
        let matches = wordTag.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }
        var marks: [(text: String, start: Double)] = []
        for (i, m) in matches.enumerated() {
            guard let minutes = Double(ns.substring(with: m.range(at: 1))),
                  let secs = Double(ns.substring(with: m.range(at: 2))) else { continue }
            let textStart = m.range.location + m.range.length
            let textEnd = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let text = ns.substring(with: NSRange(location: textStart, length: max(0, textEnd - textStart)))
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                marks.append((text, minutes * 60 + secs))
            }
        }
        return marks.isEmpty ? nil : marks
    }

    /// Spreads words across [start, end]. With `estimate` the span is limited to how long the line would
    /// naturally take to sing (so a long instrumental gap doesn't stretch the line); without it the span is
    /// exactly what the source gave.
    private static func spread(_ text: String, start: Double, end: Double, estimate: Bool = true) -> [WordTiming] {
        let parts = text.split(whereSeparator: { $0 == " " }).map(String.init)
        guard !parts.isEmpty else { return [] }
        let weights = parts.map { Double(max($0.count, 1)) + 1 }
        let totalWeight = weights.reduce(0, +)
        let span: Double
        if estimate {
            let natural = Double(text.count) * 0.085 + 0.5
            span = max(0.3, min((end - start) * 0.92, natural * 1.8))
        } else {
            span = max(0.05, end - start)
        }
        var t = start
        var words: [WordTiming] = []
        for (i, p) in parts.enumerated() {
            let d = span * weights[i] / totalWeight
            words.append(WordTiming(id: i, text: p, start: t, end: t + d))
            t += d
        }
        return words
    }
}

// MARK: - Providers (any source that can return lyrics plugs in here)

struct LyricsQuery {
    var title: String
    var artist: String
    var album: String
    var durationSec: Int
}

struct LyricsPayload {
    var lines: [LyricLine]?
    var plain: String?
    var instrumental: Bool
    var source: String

    var hasWordTiming: Bool { lines?.contains(where: { $0.hasWordTiming }) ?? false }

    /// Higher is better: real word timing, then line timing, then plain text.
    var rank: Int {
        if instrumental { return 3 }
        if hasWordTiming { return 4 }
        if lines != nil { return 2 }
        return plain != nil ? 1 : 0
    }
}

enum LyricsOutcome {
    case found(LyricsPayload)
    case notFound
    case failed(String)
}

protocol LyricsProvider {
    var name: String { get }
    func fetch(_ q: LyricsQuery) async -> LyricsOutcome
}

/// Free community database; line-synced (word-synced only when a song's lyrics happen to include word tags).
struct LRCLibProvider: LyricsProvider {
    let name = "LRCLIB"

    func fetch(_ q: LyricsQuery) async -> LyricsOutcome {
        switch await LyricsService.shared.fetch(title: q.title, artist: q.artist, album: q.album, durationSec: q.durationSec) {
        case .instrumental:
            return .found(LyricsPayload(lines: nil, plain: nil, instrumental: true, source: name))
        case .notFound:
            return .notFound
        case .failed(let m):
            return .failed(m)
        case .found(let synced, let plain):
            var lines: [LyricLine]?
            if let s = synced {
                let parsed = LyricsParser.parse(s)
                if parsed.count >= 3 { lines = parsed }
            }
            if lines == nil && plain == nil { return .notFound }
            return .found(LyricsPayload(lines: lines, plain: plain, instrumental: false, source: name))
        }
    }
}

/// Placeholder for the Spicy Lyrics API. It needs a client key from the Spicy Lyrics app catalog and the
/// API's request/response format, which still has to come from its documentation. Until then it reports
/// "not found", so the next provider (LRCLIB) answers.
struct SpicyLyricsProvider: LyricsProvider {
    let name = "Spicy Lyrics"
    var clientKey: String

    func fetch(_ q: LyricsQuery) async -> LyricsOutcome {
        guard !clientKey.isEmpty, !clientKey.hasPrefix("sl_sk_") else { return .notFound }
        return .notFound
    }
}

enum LyricsProviders {
    /// Best source first. The first provider that returns word-synced lyrics wins; otherwise the best answer does.
    static func ordered() -> [LyricsProvider] {
        var list: [LyricsProvider] = []
        let key = (Keychain.get("spicy.key") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { list.append(SpicyLyricsProvider(clientKey: key)) }
        list.append(LRCLibProvider())
        return list
    }
}

// MARK: - Fetching (LRCLIB: free, no key)

actor LyricsService {
    static let shared = LyricsService()

    enum Result {
        case found(synced: String?, plain: String?)
        case instrumental
        case notFound
        case failed(String)
    }

    private struct Record: Codable {
        var trackName: String?
        var artistName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?

        var asResult: Result {
            if instrumental == true { return .instrumental }
            let s = (syncedLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let p = (plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty && p.isEmpty { return .notFound }
            return .found(synced: s.isEmpty ? nil : s, plain: p.isEmpty ? nil : p)
        }
    }

    private enum GetOutcome {
        case record(Record)
        case missing
        case error
    }

    private var missUntil: [String: Date] = [:]
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.httpAdditionalHeaders = ["User-Agent": "MusicRPC/1.0 (personal project)"]
        return URLSession(configuration: cfg)
    }()

    func fetch(title: String, artist: String, album: String, durationSec: Int) async -> Result {
        let key = cacheKey(title: title, artist: artist)
        if let cached = loadDisk(key) { return cached.asResult }
        if let until = missUntil[key], until > Date() { return .notFound }

        var hadError = false

        // 1) Exact lookup (artist + title + album + length), first with the title as given, then without
        //    "(feat. X)" / "- Remastered" style suffixes.
        var titles = [title]
        let cleaned = Self.clean(title)
        if !cleaned.isEmpty, cleaned != title { titles.append(cleaned) }
        for t in titles {
            switch await get(title: t, artist: artist, album: album, durationSec: durationSec) {
            case .record(let r):
                if case .notFound = r.asResult { continue }
                saveDisk(key, r)
                return r.asResult
            case .missing: continue
            case .error: hadError = true
            }
        }

        // 2) Fuzzy search by artist + title.
        if let results = await search(title: cleaned.isEmpty ? title : cleaned, artist: artist) {
            if let best = pick(results, title: title, durationSec: durationSec) {
                saveDisk(key, best)
                return best.asResult
            }
        } else {
            hadError = true
        }

        if hadError { return .failed("Lyrics service unreachable") }
        missUntil[key] = Date().addingTimeInterval(3600)
        return .notFound
    }

    // MARK: requests

    private func get(title: String, artist: String, album: String, durationSec: Int) async -> GetOutcome {
        var c = URLComponents(string: "https://lrclib.net/api/get")!
        var items = [URLQueryItem(name: "track_name", value: title),
                     URLQueryItem(name: "artist_name", value: artist)]
        if !album.isEmpty, !album.hasPrefix("Unknown") { items.append(URLQueryItem(name: "album_name", value: album)) }
        if durationSec > 0 { items.append(URLQueryItem(name: "duration", value: String(durationSec))) }
        c.queryItems = items
        guard let url = c.url,
              let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse else { return .error }
        if http.statusCode == 404 { return .missing }
        guard http.statusCode == 200, let r = try? JSONDecoder().decode(Record.self, from: data) else { return .error }
        return .record(r)
    }

    private func search(title: String, artist: String) async -> [Record]? {
        var c = URLComponents(string: "https://lrclib.net/api/search")!
        c.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        guard let url = c.url,
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONDecoder().decode([Record].self, from: data) else { return nil }
        return list
    }

    /// Only accepts a result that is this song: same (normalized) title and a similar length.
    private func pick(_ records: [Record], title: String, durationSec: Int) -> Record? {
        let wanted = Self.clean(title).isEmpty ? Self.norm(title) : Self.clean(title)
        let candidates = records.filter { r in
            guard let name = r.trackName, case .found = r.asResult else { return false }
            let n = Self.clean(name).isEmpty ? Self.norm(name) : Self.clean(name)
            guard n == wanted else { return false }
            if durationSec > 0, let d = r.duration { return abs(d - Double(durationSec)) <= 4 }
            return true
        }
        return candidates.max { a, b in
            let aSynced = (a.syncedLyrics ?? "").isEmpty ? 0 : 1
            let bSynced = (b.syncedLyrics ?? "").isEmpty ? 0 : 1
            if aSynced != bSynced { return aSynced < bSynced }
            let wantedD = Double(durationSec)
            return abs((a.duration ?? 0) - wantedD) > abs((b.duration ?? 0) - wantedD)
        }
    }

    // MARK: text helpers

    static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Title without "(feat. X)", "[Deluxe]" or "- Remastered 2011" suffixes.
    static func clean(_ title: String) -> String {
        var s = title.replacingOccurrences(of: "\\s*[\\(\\[][^\\)\\]]*[\\)\\]]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+-\\s+.*$", with: "", options: .regularExpression)
        return norm(s)
    }

    // MARK: disk cache (lyrics are fetched once per song)

    private func cacheKey(title: String, artist: String) -> String {
        let raw = Self.norm(artist) + "|" + Self.norm(title)
        return SHA256.hash(data: Data(raw.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    private func cacheURL(_ key: String) -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key + ".json")
    }

    private func loadDisk(_ key: String) -> Record? {
        guard let url = cacheURL(key), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private func saveDisk(_ key: String, _ record: Record) {
        guard let url = cacheURL(key), let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Session: what is playing + its lyrics

enum LyricsState {
    case idle
    case loading
    case synced([LyricLine])
    case plain(String)
    case instrumental
    case notFound
    case failed(String)
}

@MainActor
final class LyricsSession: ObservableObject {
    @Published var track: Track?
    @Published var state: LyricsState = .idle
    @Published var timingNote = ""

    private var loadedKey: String?
    private var fetchedAt = Date()
    private var generation = 0

    /// Runs until the Lyrics tab goes away (SwiftUI cancels the surrounding task).
    func run(config: @escaping () -> RPCConfig, spotify: SpotifyAuth) async {
        while !Task.isCancelled {
            await refresh(config: config(), spotify: spotify)
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    private func refresh(config: RPCConfig, spotify: SpotifyAuth) async {
        var found: Track?
        var apple: Track?
        if config.showAppleMusic { apple = await AppleMusicSource.current() }
        if let a = apple, a.isPlaying { found = a }
        if found == nil, config.showSpotify, !config.spotifyClientID.isEmpty,
           let token = await spotify.accessToken(clientID: config.spotifyClientID),
           let s = await SpotifySource.current(token: token), s.isPlaying { found = s }
        if found == nil { found = apple }   // paused: keep showing the song

        if found?.positionMs != track?.positionMs { fetchedAt = Date() }
        track = found

        guard let t = found else {
            loadedKey = nil
            state = .idle
            return
        }
        let key = "\(t.source.rawValue)|\(t.title)|\(t.artist)|\(t.album)"
        if key != loadedKey {
            loadedKey = key
            await load(t)
        }
    }

    private func load(_ t: Track) async {
        generation += 1
        let gen = generation
        state = .loading
        timingNote = ""
        let query = LyricsQuery(title: t.title, artist: t.artist, album: t.album, durationSec: t.durationMs / 1000)

        var best: LyricsPayload?
        var failure: String?
        search: for provider in LyricsProviders.ordered() {
            switch await provider.fetch(query) {
            case .found(let payload):
                if best == nil || payload.rank > best!.rank { best = payload }
                if payload.hasWordTiming { break search }
            case .failed(let message):
                failure = message
            case .notFound:
                break
            }
        }
        guard gen == generation else { return }   // the song changed while loading

        guard let result = best else {
            if let failure {
                state = .failed(failure)
                loadedKey = nil                    // try again on the next poll
            } else {
                state = .notFound
            }
            return
        }
        if result.instrumental {
            state = .instrumental
        } else if let lines = result.lines {
            state = .synced(lines)
            timingNote = (result.hasWordTiming ? "Word-synced" : "Line-synced") + " · " + result.source
        } else if let plain = result.plain {
            state = .plain(plain)
            timingNote = "Not synced · " + result.source
        } else {
            state = .notFound
        }
    }

    /// Current playback position in seconds. Apple Music is read live from the player; Spotify is
    /// extrapolated from the last poll.
    func position() -> Double {
        guard let t = track else { return 0 }
        switch t.source {
        case .appleMusic:
            let p = MPMusicPlayerController.systemMusicPlayer.currentPlaybackTime
            return p.isFinite ? p : 0
        case .spotify, .soundcloud, .youtubeMusic:
            let base = Double(t.positionMs) / 1000
            return t.isPlaying ? base + Date().timeIntervalSince(fetchedAt) : base
        }
    }

    func seek(to seconds: Double) {
        guard track?.source == .appleMusic else { return }
        MPMusicPlayerController.systemMusicPlayer.currentPlaybackTime = max(0, seconds)
    }
}
