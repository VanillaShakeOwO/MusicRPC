import Foundation

/// Laya support. Laya is a third-party YouTube Music client with its own iOS media session.
/// Public-link import remains a fallback; live detection matches Laya's verified iOS bundle ID.
enum YouTubeMusicSource {
    static let bundleIdentifier = "com.music.laya"
    private static var cachedIconURL: URL?
    private static var didResolveIcon = false

    private struct OEmbedResponse: Decodable {
        let title: String?
        let author_name: String?
        let thumbnail_url: String?
        let provider_name: String?
    }
    private struct SearchResponse: Decodable { let results: [Result] }
    private struct Result: Decodable {
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let artworkUrl100: String?
    }
    private struct LookupResponse: Decodable { let results: [IconResult] }
    private struct IconResult: Decodable { let artworkUrl512: String?; let artworkUrl100: String? }

    static func isYouTubeMusicURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "music.youtube.com" || host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
    }

    private static func videoID(from url: URL) -> String? {
        if url.host?.lowercased() == "youtu.be" {
            return url.pathComponents.dropFirst().first
        }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value
    }

    static func appIconURL() async -> URL? {
        if didResolveIcon { return cachedIconURL }
        // Laya is distributed outside the App Store; use its published iOS app icon.
        let icon = URL(string: "https://raw.githubusercontent.com/impin2rex/Laya/main/iosApp/iosApp/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
        cachedIconURL = icon
        didResolveIcon = true
        return icon
    }

    static func lookupArtwork(title: String, artist: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "10")
        ]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }
        let t = title.lowercased(), a = artist.lowercased()
        let match = decoded.results.first {
            $0.trackName?.lowercased().contains(t) == true && $0.artistName?.lowercased().contains(a) == true
        } ?? decoded.results.first
        guard let raw = match?.artworkUrl100 else { return nil }
        return URL(string: raw.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
    }

    static func resolve(sharedURL: String) async throws -> Track {
        let cleaned = sharedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let inputURL = URL(string: cleaned), inputURL.scheme?.lowercased() == "https",
              isYouTubeMusicURL(inputURL), let videoID = videoID(from: inputURL), !videoID.isEmpty else {
            throw YouTubeMusicImportError.invalidURL
        }
        var components = URLComponents(string: "https://www.youtube.com/oembed")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=\(videoID)")
        ]
        guard let endpoint = components.url else { throw YouTubeMusicImportError.invalidURL }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        let data: Data
        let response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw YouTubeMusicImportError.network }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let metadata = try? JSONDecoder().decode(OEmbedResponse.self, from: data),
              let rawTitle = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty else {
            throw YouTubeMusicImportError.unavailable
        }
        let artist = metadata.author_name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? metadata.author_name!.trimmingCharacters(in: .whitespacesAndNewlines) : "Unknown Artist"
        let albumInfo = await lookupAlbum(title: rawTitle, artist: artist)
        let thumbnail = metadata.thumbnail_url.flatMap(URL.init(string:))
        let artwork: URL?
        if let thumbnail { artwork = thumbnail } else { artwork = await lookupArtwork(title: rawTitle, artist: artist) }
        return Track(title: rawTitle, artist: artist, album: albumInfo.album ?? "",
                     artworkURL: artwork, animatedArtworkURL: nil, isPlaying: true,
                     positionMs: 0, durationMs: 0, source: .youtubeMusic,
                     albumArtist: albumInfo.artist ?? artist)
    }

    private static func lookupAlbum(title: String, artist: String) async -> (album: String?, artist: String?) {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(title)"),
                                 URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "10")]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return (nil, nil) }
        let t = title.lowercased(), a = artist.lowercased()
        let match = decoded.results.first { $0.trackName?.lowercased().contains(t) == true && $0.artistName?.lowercased().contains(a) == true } ?? decoded.results.first
        return (match?.collectionName, match?.artistName)
    }
}

enum YouTubeMusicImportError: LocalizedError {
    case invalidURL, network, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a valid HTTPS Laya or YouTube Music track link."
        case .network: return "Couldn't reach YouTube. Check your connection and try again."
        case .unavailable: return "YouTube couldn't return details for that video. Check that the link is public."
        }
    }
}
