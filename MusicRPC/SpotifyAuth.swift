import Foundation
import AuthenticationServices
import CryptoKit
import UIKit

/// Spotify login (OAuth PKCE). Add  musicrpc://spotify  as a Redirect URI in your Spotify developer app.
@MainActor
final class SpotifyAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published var loggedIn = Keychain.get("spotify.refresh") != nil
    @Published var lastError: String?
    private let redirect = "musicrpc://spotify"

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }

    func login(clientID: String) async {
        lastError = nil
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let verifier = String((0..<64).map { _ in chars.randomElement()! })
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "scope", value: "user-read-currently-playing user-read-playback-state user-read-private"),
            .init(name: "show_dialog", value: "true"),
        ]
        let callback: URL? = await withCheckedContinuation { cont in
            let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "musicrpc") { url, _ in
                cont.resume(returning: url)
            }
            s.presentationContextProvider = self
            s.start()
        }
        guard let cb = callback else {
            lastError = "Spotify login was cancelled or failed"
            return
        }
        let callbackItems = URLComponents(url: cb, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let error = callbackItems.first(where: { $0.name == "error" })?.value {
            lastError = "Spotify authorization failed: \(error)"
            return
        }
        guard let code = callbackItems.first(where: { $0.name == "code" })?.value else {
            lastError = "Spotify did not return an authorization code"
            return
        }
        await tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                            "client_id": clientID, "code_verifier": verifier])
    }

    func logout() {
        Keychain.delete("spotify.refresh"); Keychain.delete("spotify.access"); Keychain.delete("spotify.exp")
        loggedIn = false
    }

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
        req.httpBody = body
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        guard let (d, response) = try? await URLSession.shared.data(for: req) else {
            lastError = "Spotify token request failed: could not reach accounts.spotify.com"
            return
        }
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let access = j["access_token"] as? String else {
            let status = (response as? HTTPURLResponse)?.statusCode
            let body = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
            let reason = body?["error_description"] as? String ?? body?["error"] as? String
            lastError = "Spotify token request failed\(status.map { " (HTTP \($0))" } ?? ""): \(reason ?? "check Client ID, Redirect URI, and PKCE configuration")"
            return
        }
        Keychain.set(access, for: "spotify.access")
        Keychain.set(String(Date().timeIntervalSince1970 + (j["expires_in"] as? Double ?? 3600)), for: "spotify.exp")
        if let r = j["refresh_token"] as? String { Keychain.set(r, for: "spotify.refresh") }
        loggedIn = true
    }
}
