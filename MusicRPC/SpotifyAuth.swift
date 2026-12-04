import Foundation

final class SpotifyAuth {
    func accessToken(clientID: String) async -> String? {
        // Placeholder for Spotify OAuth token refresh flow
        return Keychain.get("spotify.access_token")
    }
}
