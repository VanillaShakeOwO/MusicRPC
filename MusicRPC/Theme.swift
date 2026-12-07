import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Brand {
    /// Discord's blue-purple. The only accent color in the app.
    static let blurple = Color(hex: 0x5865F2)
}

enum PresenceText {
    static func fill(_ template: String, _ t: Track) -> String {
        template
            .replacingOccurrences(of: "{title}", with: t.title)
            .replacingOccurrences(of: "{artist}", with: t.artist)
            .replacingOccurrences(of: "{album}", with: t.album)
            .replacingOccurrences(of: "{app}", with: t.source.rawValue)
    }

    static func time(_ ms: Double) -> String {
        let s = max(0, Int(ms / 1000))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
