import Foundation

final class SpotifyAuth: ObservableObject {
    @Published var accessTokenString: String? = nil

    func accessToken(clientID: String) async -> String? {
        // Return your valid or cached Spotify token here
        return accessTokenString
    }
}
