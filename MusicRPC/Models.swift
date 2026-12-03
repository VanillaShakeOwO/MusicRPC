 import Foundation
import Security

struct Track: Equatable {
    enum Source: String { case spotify = "Spotify", appleMusic = "Apple Music" }
    var title: String
    var artist: String
    var album: String
    var durationMs: Int
    var positionMs: Int
    var artworkURL: URL?
    var animatedArtworkURL: URL? // Added for motion covers
    var source: Source
}

/// Everything the user can customize. {title} {artist} {album} {app} are placeholders.
struct RPCConfig: Codable {
    var enabled = true
    var showSpotify = true
    var showAppleMusic = true
    var activityName = "{app}"          // "Listening to ___"
    var details = "{title}"
    var state = "by {artist}"
    var largeText = "{album}"
    var showArtwork = true
    var showTimestamps = true
    var showSmallBadge = true           // Small icon badge over artwork
    var smallBadgeText = "{app}"        // Hover text for small badge
    var idleText = "Idle"               // Status text when nothing plays
    var status = "online"               // online | idle | dnd
    var applicationID = ""              // your Discord dev-portal app ID (needed for artwork)
    var spotifyClientID = ""
}

final class SettingsStore: ObservableObject {
    @Published var config: RPCConfig { didSet { save() } }
    private let key = "rpc.config"
    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let c = try? JSONDecoder().decode(RPCConfig.self, from: d) { config = c } else { config = RPCConfig() }
    }
    private func save() {
        if let d = try? JSONEncoder().encode(config) { UserDefaults.standard.set(d, forKey: key) }
    }
}

enum Keychain {
    static func set(_ value: String, for key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(_ key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary)
    }
}
