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
        let title = item.title ?? "Unknown", artist = item.artist ?? "Unknown"
        return Track(title: title, artist: artist, album: item.albumTitle ?? "",
                     durationMs: Int(item.playbackDuration * 1000),
                     positionMs: Int(p.currentPlaybackTime * 1000),
                     artworkURL: await artwork(title: title, artist: artist),
                     source: .appleMusic)
    }

    private static var cache: [String: URL] = [:]
    /// Discord needs a URL, and MPMediaItemArtwork is local, so look the cover up via the iTunes Search API.
    private static func artwork(title: String, artist: String) async -> URL? {
        let key = "\(title)|\(artist)"
        if let u = cache[key] { return u }
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: "\(title) \(artist)"), .init(name: "entity", value: "song"), .init(name: "limit", value: "1")]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = (json["results"] as? [[String: Any]])?.first,
              let s = r["artworkUrl100"] as? String,
              let url = URL(string: s.replacingOccurrences(of: "100x100", with: "512x512")) else { return nil }
        cache[key] = url
        return url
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
                     artworkURL: img.flatMap(URL.init), source: .spotify)
    }
}
