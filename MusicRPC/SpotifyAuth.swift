import Foundation

final class SpotifyAuth {
    func accessToken(clientID: String) async -> String? {
        return Keychain.get("spotify.access_token")
    }
}
