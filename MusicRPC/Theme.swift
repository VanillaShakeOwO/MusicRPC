import SwiftUI
import UIKit
import CoreImage

// MARK: - Look
//
// A record-sleeve look: flat color fields with print grain instead of glass and glows, heavy condensed
// type for names, monospaced type for small facts, hard-edged panels and buttons that press into their
// own shadow. Idle, the app is cream paper with black ink; once a song plays, the whole app turns the
// color of the cover. The signal-red "on air" color is only used for things that mean "live".

struct Palette: Equatable {
    var bg: Color
    var fg: Color
    var muted: Color
    var panel: Color
    var line: Color
    var accent: Color
    var glow: Color
    var isDark: Bool

    static let paper = Palette(
        bg: Color(hex: 0xEDE6D8), fg: Color(hex: 0x1A1813), muted: Color(hex: 0x1A1813).opacity(0.58),
        panel: Color(hex: 0xE1D8C6), line: Color(hex: 0x1A1813), accent: Color(hex: 0xE5432E),
        glow: Color(hex: 0xD9A441), isDark: false)

    /// A dark field in the cover's hue with cream type. Brightness is pinned so text is always readable.
    static func cover(_ base: UIColor) -> Palette {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        let neutral = s < 0.1                      // black-and-white cover: warm gray instead of a random hue
        let hue: CGFloat = neutral ? 0.09 : h
        let sat: CGFloat = neutral ? 0.10 : min(0.85, max(s, 0.38))
        let cream = Color(hex: 0xF4ECDD)
        return Palette(
            bg: Color(UIColor(hue: hue, saturation: sat, brightness: 0.30, alpha: 1)),
            fg: cream, muted: cream.opacity(0.62),
            panel: Color(UIColor(hue: hue, saturation: sat, brightness: 0.22, alpha: 1)),
            line: cream.opacity(0.85), accent: Color(hex: 0xFF5A3C),
            glow: Color(UIColor(hue: hue, saturation: neutral ? 0.08 : min(0.75, max(s, 0.4)), brightness: 0.78, alpha: 1)),
            isDark: true)
    }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.paper }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

enum Face {
    /// Names and headlines: heavy and condensed.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .black).width(.condensed) }
    /// Small facts: statuses, labels, times.
    static func mono(_ size: CGFloat = 12) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Cover color

/// Samples the average color of the current cover and turns it into the app's palette.
@MainActor
final class ArtworkTinter: ObservableObject {
    @Published var palette: Palette = .paper
    private var cache: [URL: Palette] = [:]
    private var current: URL?

    func update(for url: URL?) async {
        guard let url else {
            current = nil
            withAnimation(.easeInOut(duration: 0.8)) { palette = .paper }
            return
        }
        if url == current { return }
        current = url
        if let p = cache[url] {
            withAnimation(.easeInOut(duration: 0.9)) { palette = p }
            return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              current == url,
              let base = Self.dominant(from: data) else { return }
        let p = Palette.cover(base)
        cache[url] = p
        withAnimation(.easeInOut(duration: 0.9)) { palette = p }
    }

    nonisolated static func dominant(from data: Data) -> UIColor? {
        guard let image = UIImage(data: data), let ci = CIImage(image: image) else { return nil }
        let e = ci.extent
        let region = CIVector(x: e.origin.x, y: e.origin.y, z: e.size.width, w: e.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: region]),
              let out = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &px, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
    }
}

// MARK: - Surface

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

/// Print grain: a fixed scatter of specks, so the flat color doesn't look like a screen.
struct Grain: View {
    var opacity: Double = 0.08

    private static let specks: [CGPoint] = {
        var g = SeededGenerator(seed: 7)
        return (0..<1800).map { _ in
            CGPoint(x: Double.random(in: 0..<1, using: &g), y: Double.random(in: 0..<1, using: &g))
        }
    }()

    var body: some View {
        Canvas { ctx, size in
            for (i, s) in Self.specks.enumerated() {
                let rect = CGRect(x: s.x * size.width, y: s.y * size.height, width: 1.3, height: 1.3)
                ctx.fill(Path(rect), with: .color(i % 2 == 0 ? Color.black.opacity(opacity) : Color.white.opacity(opacity)))
            }
        }
        .allowsHitTesting(false)
    }
}

struct Backdrop: View {
    @Environment(\.palette) private var p
    var body: some View {
        ZStack {
            p.bg
            Grain(opacity: p.isDark ? 0.07 : 0.10)
        }
        .ignoresSafeArea()
    }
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
