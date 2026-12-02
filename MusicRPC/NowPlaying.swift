import Foundation
import MediaPlayer
import CryptoKit
import AuthenticationServices

// MARK: - Apple Music (system Music app only)
enum AppleMusicSource {
    static func requestAccess() async -> Bool {
        await withCheckedContinuation { c in MPMediaLibrary.requestAuthorization { c.resume(returning: $0 == .authorized) } }
    }

    static func current() async -> Track? {
        let p = MPMusicPlayerController.systemMusicPlayer
        guard p.playbackState == .playing, let item = p.nowPlayingItem else { return nil }
        let title = item.title ?? "Unknown"
        let artist = item.artist ?? "Unknown"
        let album = item.albumTitle ?? ""
        let storeID = item.playbackStoreID
        let artURL = await fetchArtwork(storeID: storeID, title: title, artist: artist, album: album)
        
        return Track(title: title, artist: artist, album: album,
                     durationMs: Int(item.playbackDuration * 1000),
                     positionMs: Int(p.currentPlaybackTime * 1000),
                     artworkURL: artURL,
                     animatedArtworkURL: nil,
                     source: .appleMusic)
    }

    private static var cache: [String: URL] = [:]
    
    private static func clean(_ text: String) -> String {
        let patterns = [
            "\\s*\\((?:feat|ft|with|prod)\\.[^)]*\\)",
            "\\s*\\[(?:feat|ft|with|Explicit|Deluxe|Remix)[^\\]]*\\]",
            "\\s*-\\s*(?:Single|EP|Deluxe|Remix|Live).*$"
        ]
        var result = text
        for pattern in patterns {
            result = result.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    private static func fetchArtwork(storeID: String, title: String, artist: String, album: String) async -> URL? {
        let cacheKey = !storeID.isEmpty && storeID != "0" ? "id:\(storeID)" : "\(title)|\(artist)|\(album)"
        if let cached = cache[cacheKey] { return cached }
        
        // 1. Exact Apple Music catalog ID lookup (100% accurate for Apple Music tracks)
        if !storeID.isEmpty, storeID != "0", let url = await lookupByStoreID(storeID) {
            cache[cacheKey] = url
            return url
        }
        
        // 2. Fallback for local/synced tracks without a store ID
        let primaryArtist = artist.components(separatedBy: CharacterSet(charactersIn: ",&")).first?.trimmingCharacters(in: .whitespaces) ?? artist
        let cleanTitle = clean(title)
        let cleanAlbum = clean(album)
        
        if !cleanAlbum.isEmpty, let url = await searchITunes(term: "\(cleanAlbum) \(primaryArtist)", targetTitle: cleanAlbum, targetArtist: primaryArtist, entity: "album") {
            cache[cacheKey] = url
            return url
        }
        
        if let url = await searchITunes(term: "\(cleanTitle) \(primaryArtist)", targetTitle: cleanTitle, targetArtist: primaryArtist, entity: "song") {
            cache[cacheKey] = url
            return url
        }
        
        return nil
    }
    
    private static func lookupByStoreID(_ id: String) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "id", value: id)]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first,
              let art100 = first["artworkUrl100"] as? String else {
            return nil
        }
        return URL(string: art100.replacingOccurrences(of: "100x100", with: "300x300"))
    }
    
    private static func searchITunes(term: String, targetTitle: String, targetArtist: String, entity: String) async -> URL? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [
            .init(name: "term", value: term),
            .init(name: "entity", value: entity),
            .init(name: "limit", value: "10")
        ]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]], !results.isEmpty else {
            return nil
        }
        
        let bestMatch = results.first { item in
            let itemArtist = (item["artistName"] as? String) ?? ""
            let itemName = (item["trackName"] as? String) ?? (item["collectionName"] as? String) ?? ""
            let artistMatches = itemArtist.localizedCaseInsensitiveContains(targetArtist) || targetArtist.localizedCaseInsensitiveContains(itemArtist)
            let nameMatches = itemName.localizedCaseInsensitiveContains(targetTitle) || targetTitle.localizedCaseInsensitiveContains(itemName)
            return artistMatches && nameMatches
        } ?? results.first
        
        guard let best = bestMatch, let art100 = best["artworkUrl100"] as? String else { return nil }
        return URL(string: art100.replacingOccurrences(of: "100x100", with: "300x300"))
    }
}

// MARK: - Spotify (Web API, OAuth PKCE)
@MainActor
final class SpotifyAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var loggedIn = Keychain.get("spotify.refresh") != nil
    private let redirect = "musicrpc://spotify"

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    func login(clientID: String) async {
        let verifier = (0..<64).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~".randomElement()! }.map(String.init).joined()
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [.init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
                        .init(name: "redirect_uri", value: redirect), .init(name: "code_challenge_method", value: "S256"),
                        .init(name: "code_challenge", value: challenge),
                        .init(name: "scope", value: "user-read-currently-playing user-read-playback-state")]
        let callback: URL? = await withCheckedContinuation { cont in
            let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "musicrpc") { url, _ in cont.resume(returning: url) }
            s.presentationContextProvider = self
            s.start()
        }
        guard let code = URLComponents(url: callback ?? URL(string: "x://")!, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "code" })?.value else { return }
        await tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                            "client_id": clientID, "code_verifier": verifier])
    }

    func logout() { Keychain.delete("spotify.refresh"); Keychain.delete("spotify.access"); loggedIn = false }

    func accessToken(clientID: String) async -> String? {
        if let exp = Double(Keychain.get("spotify.exp") ?? ""), exp > Date().timeIntervalSince1970 + 30,
           let t = Keychain.get("spotify.access") { return t }
        guard let r = Keychain.get("spotify.refresh") else { return nil }
        await tokenRequest(["grant_type": "refresh_token", "refresh_token": r, "client_id": clientID])
        return Keychain.get("spotify.access")
    }

    private func tokenRequest(_ body: [String: String]) async {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = body.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }.joined(separator: "&").data(using: .utf8)
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let access = j["access_token"] as? String else { return }
        Keychain.set(access, for: "spotify.access")
        Keychain.set(String(Date().timeIntervalSince1970 + (j["expires_in"] as? Double ?? 3600)), for: "spotify.exp")
        if let r = j["refresh_token"] as? String { Keychain.set(r, for: "spotify.refresh") }
        loggedIn = true
    }
}

enum SpotifySource {
    static func current(token: String) async -> Track? {
        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/currently-playing")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (d, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              j["is_playing"] as? Bool == true,
              j["currently_playing_type"] as? String == "track",
              let item = j["item"] as? [String: Any] else { return nil }
        let artists = (item["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ") ?? ""
        let album = item["album"] as? [String: Any]
        let img = (album?["images"] as? [[String: Any]])?.first?["url"] as? String
        return Track(title: item["name"] as? String ?? "", artist: artists, album: album?["name"] as? String ?? "",
                     durationMs: item["duration_ms"] as? Int ?? 0, positionMs: j["progress_ms"] as? Int ?? 0,
                     artworkURL: img.flatMap(URL.init), animatedArtworkURL: nil, source: .spotify)
    }
}
