import Foundation

/// SoundCloud's public oEmbed endpoint can resolve a shared track URL without an API key.
/// iOS does not expose another app's private playback session to third-party apps, so this
/// source currently uses an explicit shared-link import rather than pretending to auto-detect.
enum SoundCloudSource {
    private static var cachedIconURL: URL?
    private static var didResolveIcon = false

    private struct OEmbedResponse: Decodable {
        let title: String?
        let author_name: String?
        let thumbnail_url: String?
        let provider_name: String?
    }

    private struct AppStoreLookupResponse: Decodable {
        let results: [AppStoreResult]
    }
    private struct AppStoreResult: Decodable {
        let artworkUrl512: String?
        let artworkUrl100: String?
    }

    static func isSoundCloudURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "soundcloud.com" || host.hasSuffix(".soundcloud.com") || host == "on.soundcloud.com"
    }

    static func appIconURL() async -> URL? {
        if didResolveIcon { return cachedIconURL }
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: "336353151"),
            URLQueryItem(name: "entity", value: "software")
        ]
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(AppStoreLookupResponse.self, from: data),
              let result = decoded.results.first,
              let raw = result.artworkUrl512 ?? result.artworkUrl100,
              let icon = URL(string: raw) else { return nil }
        cachedIconURL = icon
        didResolveIcon = true
        return icon
    }

    /// Best-effort artwork lookup using Apple's public iTunes catalog; no SoundCloud API key is needed.
    static func lookupArtwork(title: String, artist: String) async -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "8")
        ]
        struct SearchResponse: Decodable { let results: [Result] }
        struct Result: Decodable { let trackName: String?; let artistName: String?; let artworkUrl100: String? }
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(SearchResponse.self, from: data) else { return nil }
        let normalizedTitle = title.lowercased()
        let normalizedArtist = artist.lowercased()
        let match = decoded.results.first { result in
            (result.trackName?.lowercased().contains(normalizedTitle) == true) &&
            (result.artistName?.lowercased().contains(normalizedArtist) == true)
        } ?? decoded.results.first
        guard let raw = match?.artworkUrl100 else { return nil }
        return URL(string: raw.replacingOccurrences(of: "100x100bb", with: "600x600bb"))
    }

    /// Resolves a user-shared SoundCloud track URL into title, uploader, and cover art.
    /// oEmbed does not expose live playback state, duration, or album metadata.
    static func resolve(sharedURL: String) async throws -> Track {
        let cleaned = sharedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trackURL = URL(string: cleaned), isSoundCloudURL(trackURL),
              trackURL.scheme?.lowercased() == "https" else {
            throw SoundCloudImportError.invalidURL
        }

        var components = URLComponents(string: "https://soundcloud.com/oembed")!
        components.queryItems = [
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "url", value: trackURL.absoluteString)
        ]
        guard let endpoint = components.url else { throw SoundCloudImportError.invalidURL }
        var request = URLRequest(url: endpoint)
        request.timeoutInterval = 15
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw SoundCloudImportError.network }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode(OEmbedResponse.self, from: data),
              let title = decoded.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
              decoded.provider_name?.localizedCaseInsensitiveContains("soundcloud") == true else {
            throw SoundCloudImportError.unavailable
        }
        let artwork = decoded.thumbnail_url.flatMap(URL.init(string:))
        return Track(
            title: title,
            artist: decoded.author_name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? decoded.author_name!.trimmingCharacters(in: .whitespacesAndNewlines) : "Unknown Artist",
            album: "",
            artworkURL: artwork,
            animatedArtworkURL: nil,
            isPlaying: true,
            positionMs: 0,
            durationMs: 0,
            source: .soundcloud,
            albumArtist: decoded.author_name
        )
    }
}

enum SoundCloudImportError: LocalizedError {
    case invalidURL, network, unavailable
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a valid HTTPS SoundCloud track link."
        case .network: return "Couldn't reach SoundCloud. Check your connection and try again."
        case .unavailable: return "SoundCloud couldn't return track details for that link. Make sure it's a public track."
        }
    }
}
