import Foundation

// MARK: - Formats

enum AnimatedArtworkFormat: String {
    case gif = "GIF"
    case webp = "WebP"
    case avif = "AVIF"
}

// MARK: - URL template -> URL

/// Builds the animated-artwork URL from the user's template.
/// Placeholders {title} {artist} {album} are replaced with percent-encoded metadata.
enum AnimatedArtworkURL {
    private static let componentAllowed: CharacterSet = {
        var cs = CharacterSet.alphanumerics
        cs.insert(charactersIn: "-._~")
        return cs
    }()

    private static func isUnknown(_ value: String) -> Bool {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty || v == "Unknown Title" || v == "Unknown Artist" || v == "Unknown Album" || v == "Unknown"
    }

    /// Returns nil when the template is empty, malformed, not HTTPS, points at a private host,
    /// or uses a placeholder for which the player gave us no real metadata.
    static func build(template: String, title: String, artist: String, album: String) -> URL? {
        let t = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }

        if t.contains("{title}"), isUnknown(title) { return nil }
        if t.contains("{artist}"), isUnknown(artist) { return nil }
        if t.contains("{album}"), isUnknown(album) { return nil }

        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: componentAllowed) ?? "" }
        let filled = t
            .replacingOccurrences(of: "{title}", with: enc(title))
            .replacingOccurrences(of: "{artist}", with: enc(artist))
            .replacingOccurrences(of: "{album}", with: enc(album))

        guard let comps = URLComponents(string: filled),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, isPublicHost(host),
              let url = comps.url else { return nil }
        return url
    }

    static func isAllowedPublicHTTPS(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host else { return false }
        return isPublicHost(host)
    }

    /// Discord's servers fetch the image, so local / private addresses can never work.
    private static func isPublicHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".localhost") { return false }
        if h.contains(":") { return false }                       // IPv6 literal
        let pieces = h.split(separator: ".")
        let nums = pieces.compactMap { Int($0) }
        if pieces.count == 4, nums.count == 4 {                   // IPv4 literal
            switch (nums[0], nums[1]) {
            case (10, _), (127, _), (0, _), (169, 254), (192, 168): return false
            case (172, 16...31): return false
            default: break
            }
        }
        return h.contains(".")
    }
}

// MARK: - Content sniffing (pure functions)

enum AnimatedImageSniffer {
    enum Result {
        case animated(AnimatedArtworkFormat)
        case notAnimated(String)
        case needMoreData
    }

    /// Decides from the first bytes of a file whether it is an animated GIF / WebP / AVIF.
    /// Looks at the file contents, never at the URL's extension.
    static func inspect(_ b: [UInt8], atEOF: Bool) -> Result {
        if b.count < 12 { return atEOF ? .notAnimated("File too small to be an image") : .needMoreData }

        // GIF
        if ascii(b, 0..<4) == "GIF8", b[4] == 0x37 || b[4] == 0x39, b[5] == 0x61 {
            let scan = gifScan(b)
            if scan.frames >= 2 { return .animated(.gif) }
            if scan.finished { return .notAnimated("Single-frame GIF (not animated)") }
            return atEOF ? .notAnimated("Truncated GIF") : .needMoreData
        }

        // WebP: "RIFF" size "WEBP" then the first chunk
        if ascii(b, 0..<4) == "RIFF", ascii(b, 8..<12) == "WEBP" {
            if b.count < 21 { return atEOF ? .notAnimated("Truncated WebP") : .needMoreData }
            if ascii(b, 12..<16) == "VP8X" {
                return (b[20] & 0x02) != 0 ? .animated(.webp) : .notAnimated("Static WebP (not animated)")
            }
            return .notAnimated("Static WebP (not animated)")
        }

        // AVIF: ISO-BMFF "ftyp" box; the "avis" brand marks an image sequence (animation)
        if ascii(b, 4..<8) == "ftyp" {
            let size = Int(b[0]) << 24 | Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            if size < 16 || size > 4096 { return .notAnimated("Unsupported file type") }
            if b.count < size { return atEOF ? .notAnimated("Truncated AVIF") : .needMoreData }
            var brands = [ascii(b, 8..<12)]
            var i = 16
            while i + 4 <= size { brands.append(ascii(b, i..<(i + 4))); i += 4 }
            if brands.contains("avis") { return .animated(.avif) }
            if brands.contains("avif") { return .notAnimated("Still AVIF (not animated)") }
            return .notAnimated("Unsupported file type")
        }

        return .notAnimated("Not a GIF, WebP or AVIF image")
    }

    private static func ascii(_ b: [UInt8], _ r: Range<Int>) -> String {
        String(decoding: b[r], as: UTF8.self)
    }

    /// Walks the GIF block structure and counts image frames (stops as soon as it sees two).
    static func gifScan(_ d: [UInt8]) -> (frames: Int, finished: Bool) {
        guard d.count >= 13 else { return (0, false) }
        let screenFlags = d[10]
        var i = 13
        if screenFlags & 0x80 != 0 { i += 3 * (1 << (Int(screenFlags & 0x07) + 1)) }

        var frames = 0
        while i < d.count {
            let block = d[i]
            i += 1
            switch block {
            case 0x3B:                                   // trailer
                return (frames, true)
            case 0x21:                                   // extension: label + sub-blocks
                guard i < d.count else { return (frames, false) }
                i += 1
                i = skipSubBlocks(d, i)
            case 0x2C:                                   // image descriptor
                frames += 1
                if frames >= 2 { return (frames, false) }
                guard i + 9 <= d.count else { return (frames, false) }
                let flags = d[i + 8]
                i += 9
                if flags & 0x80 != 0 { i += 3 * (1 << (Int(flags & 0x07) + 1)) }
                i += 1                                   // LZW minimum code size
                i = skipSubBlocks(d, i)
            default:
                return (frames, true)                    // malformed: stop scanning
            }
        }
        return (frames, false)
    }

    private static func skipSubBlocks(_ d: [UInt8], _ start: Int) -> Int {
        var i = start
        while i < d.count {
            let size = Int(d[i])
            i += 1
            if size == 0 { return i }
            i += size
        }
        return d.count + 1                               // ran out of data
    }
}

// MARK: - Remote validation

/// Checks (once per URL, then cached) that a URL really serves an animated GIF / WebP / AVIF.
/// Only the first part of the file is read; the animation is never fully downloaded.
actor AnimatedArtworkValidator {
    struct Verdict {
        var format: AnimatedArtworkFormat?
        var reason: String
        var transient = false
    }

    private struct Entry { let verdict: Verdict; let date: Date }

    private var cache: [URL: Entry] = [:]
    private let session: URLSession
    private let maxBytes = 2 * 1024 * 1024

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 20
        session = URLSession(configuration: cfg)
    }

    func verdict(for url: URL) async -> Verdict {
        if let e = cache[url] {
            let ttl: TimeInterval = e.verdict.format != nil ? 24 * 3600 : (e.verdict.transient ? 60 : 600)
            if Date().timeIntervalSince(e.date) < ttl { return e.verdict }
        }
        let v = await check(url)
        if cache.count > 200 { cache.removeAll() }
        cache[url] = Entry(verdict: v, date: Date())
        return v
    }

    private func fail(_ reason: String, transient: Bool = false) -> Verdict {
        Verdict(format: nil, reason: reason, transient: transient)
    }

    private func check(_ url: URL) async -> Verdict {
        var req = URLRequest(url: url)
        req.setValue("bytes=0-\(maxBytes - 1)", forHTTPHeaderField: "Range")
        req.setValue("image/gif,image/webp,image/avif,image/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (bytes, resp) = try await session.bytes(for: req)
            guard let http = resp as? HTTPURLResponse else { return fail("No HTTP response", transient: true) }
            guard (200...299).contains(http.statusCode) else {
                return fail("HTTP \(http.statusCode)", transient: http.statusCode >= 500)
            }
            if let final = http.url, final.scheme?.lowercased() != "https" {
                return fail("Redirected to a non-HTTPS URL")
            }

            var buf = [UInt8]()
            buf.reserveCapacity(64 * 1024)
            for try await byte in bytes {
                buf.append(byte)
                let n = buf.count
                if n == 64 || n == 512 || n == 4096 || n % 32768 == 0 {
                    switch AnimatedImageSniffer.inspect(buf, atEOF: false) {
                    case .animated(let f): return Verdict(format: f, reason: "OK")
                    case .notAnimated(let why): return fail(why)
                    case .needMoreData: break
                    }
                }
                if n >= maxBytes { return fail("Could not confirm the image is animated (first 2 MB inconclusive)") }
            }
            switch AnimatedImageSniffer.inspect(buf, atEOF: true) {
            case .animated(let f): return Verdict(format: f, reason: "OK")
            case .notAnimated(let why): return fail(why)
            case .needMoreData: return fail("Could not read image")
            }
        } catch {
            return fail("Could not reach URL", transient: true)
        }
    }
}
