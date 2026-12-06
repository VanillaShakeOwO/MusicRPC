import SwiftUI
import UIKit
import CoreImage

// MARK: - Design tokens
//
// Stage plum for the base, the current album cover for the light, and an "on air" coral that only
// ever means "you are live". Titles use the system serif (liner-note feel), everything else the
// regular system face.

enum Theme {
    static let plum = Color(hex: 0x1A1126)
    static let ink = Color(hex: 0xF6F3FA)
    static let onAir = Color(hex: 0xFF5C4D)
    static let mint = Color(hex: 0x6FE3B0)
    static let amber = Color(hex: 0xF5C060)
    static let idleGlow = Color(hex: 0x6B58C9)
    static let rowFill = Color.white.opacity(0.07)

    static func title(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .serif) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Appearance {
    /// Serif large titles on the navigation bars. Called once at launch.
    static func apply() {
        func serif(_ size: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: .bold)
            guard let d = base.fontDescriptor.withDesign(.serif) else { return base }
            return UIFont(descriptor: d, size: size)
        }
        let nav = UINavigationBar.appearance()
        nav.largeTitleTextAttributes = [.font: serif(34), .foregroundColor: UIColor(Theme.ink)]
        nav.titleTextAttributes = [.font: serif(17), .foregroundColor: UIColor(Theme.ink)]
    }
}

// MARK: - Album-cover glow

/// Samples the average color of the current cover and turns it into the screen's light.
@MainActor
final class ArtworkTinter: ObservableObject {
    @Published var glow: Color = Theme.idleGlow
    private var cache: [URL: Color] = [:]
    private var current: URL?

    func update(for url: URL?) async {
        guard let url else {
            current = nil
            withAnimation(.easeInOut(duration: 1.0)) { glow = Theme.idleGlow }
            return
        }
        if url == current { return }
        current = url
        if let c = cache[url] {
            withAnimation(.easeInOut(duration: 1.2)) { glow = c }
            return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              current == url,
              let color = Self.dominant(from: data) else { return }
        cache[url] = color
        withAnimation(.easeInOut(duration: 1.2)) { glow = color }
    }

    nonisolated static func dominant(from data: Data) -> Color? {
        guard let image = UIImage(data: data), let ci = CIImage(image: image) else { return nil }
        let e = ci.extent
        let region = CIVector(x: e.origin.x, y: e.origin.y, z: e.size.width, w: e.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: region]),
              let out = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &px, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let ui = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        ui.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        if s < 0.1 { return Color(white: 0.55) }      // black-and-white cover: neutral light
        // Averages come out muddy; lift them so the glow reads as light, not dirt.
        return Color(UIColor(hue: h, saturation: min(1, max(s * 1.25, 0.45)), brightness: min(0.85, max(v, 0.55)), alpha: 1))
    }
}

struct StageBackground: View {
    let glow: Color
    var body: some View {
        ZStack {
            Theme.plum
            RadialGradient(colors: [glow.opacity(0.62), .clear], center: UnitPoint(x: 0.15, y: 0.0), startRadius: 10, endRadius: 520)
            RadialGradient(colors: [glow.opacity(0.26), .clear], center: UnitPoint(x: 1.0, y: 0.78), startRadius: 10, endRadius: 460)
        }
        .ignoresSafeArea()
    }
}

// MARK: - Small pieces

/// Four bars that move only while music is actually playing.
struct EqualizerBars: View {
    var playing: Bool
    var color: Color = Theme.ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !playing || reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    let phase = t * (2.2 + Double(i) * 0.7) + Double(i) * 1.3
                    let level = playing ? 0.35 + 0.65 * abs(sin(phase)) : 0.25
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(color)
                        .frame(width: 3, height: 16 * level)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// Coral dot that pulses while you are live on Discord.
struct OnAirDot: View {
    var live: Bool
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if live && !reduceMotion {
                Circle()
                    .fill(Theme.onAir.opacity(0.4))
                    .frame(width: 18, height: 18)
                    .scaleEffect(pulse ? 1.3 : 0.6)
                    .opacity(pulse ? 0 : 1)
            }
            Circle()
                .fill(live ? Theme.onAir : Color.white.opacity(0.28))
                .frame(width: 9, height: 9)
        }
        .frame(width: 18, height: 18)
        .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulse)
        .onAppear { pulse = live }
        .onChange(of: live) { pulse = $0 }
        .accessibilityHidden(true)
    }
}

struct PillButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(filled ? Color.white : Theme.ink)
            .background(Capsule().fill(filled ? Theme.onAir : Color.white.opacity(0.1)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(filled ? 0 : 0.25)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - The preview of what Discord will show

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

struct ArtworkTile: View {
    let url: URL?
    let badge: (symbol: String, colors: [Color])?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    ZStack {
                        LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.05)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 88, height: 88)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)

            if let badge {
                Circle()
                    .fill(LinearGradient(colors: badge.colors, startPoint: .top, endPoint: .bottom))
                    .frame(width: 28, height: 28)
                    .overlay(Image(systemName: badge.symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(.white))
                    .overlay(Circle().strokeBorder(Theme.plum, lineWidth: 2))
                    .offset(x: 8, y: 8)
            }
        }
        .padding(.trailing, 8)
        .padding(.bottom, 8)
    }
}

struct ProgressRow: View {
    let track: Track
    let stamp: Date
    let live: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = live ? ctx.date.timeIntervalSince(stamp) : 0
            let duration = Double(track.durationMs)
            let pos = min(duration, Double(track.positionMs) + elapsed * 1000)
            let frac = duration > 0 ? pos / duration : 0
            VStack(spacing: 6) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule().fill(Color.white.opacity(0.92)).frame(width: g.size.width * frac)
                    }
                }
                .frame(height: 4)
                HStack {
                    Text(PresenceText.time(pos))
                    Spacer()
                    Text(PresenceText.time(duration))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// Mirrors the Discord activity card, driven by the real settings, so every template or toggle change shows instantly.
struct PresencePreviewCard: View {
    let config: RPCConfig
    let track: Track?
    let stamp: Date
    var coverURL: URL? = nil

    var body: some View {
        let isSample = track == nil
        let t = track ?? Track(title: "Song title", artist: "Artist", album: "Album",
                               artworkURL: nil, animatedArtworkURL: nil, isPlaying: false,
                               positionMs: 83_000, durationMs: 225_000,
                               source: config.showAppleMusic ? .appleMusic : .spotify)
        let playing = track?.isPlaying ?? false
        let name = config.activityName.isEmpty ? "Music" : PresenceText.fill(config.activityName, t)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Listening to \(name)")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                EqualizerBars(playing: playing)
            }

            HStack(alignment: .top, spacing: 8) {
                if config.showArtwork {
                    ArtworkTile(url: coverURL ?? t.artworkURL, badge: badge(for: t))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(PresenceText.fill(config.details, t))
                        .font(Theme.title(19))
                        .lineLimit(2)
                    Text(PresenceText.fill(config.state, t))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.top, 2)
                Spacer(minLength: 0)
            }

            if config.showTimestamps, t.durationMs > 0 {
                ProgressRow(track: t, stamp: stamp, live: playing)
            }

            if isSample {
                Text("Sample preview. Play a song in Apple Music or Spotify and yours appears here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .opacity(isSample ? 0.78 : 1)
        .accessibilityElement(children: .combine)
    }

    // Stand-ins for the real app icons, which Discord supplies from your Application assets.
    private func badge(for t: Track) -> (symbol: String, colors: [Color])? {
        guard config.showSmallBadge else { return nil }
        switch t.source {
        case .appleMusic: return ("music.note", [Color(hex: 0xFA5C7C), Color(hex: 0xFC3C44)])
        case .spotify: return ("waveform", [Color(hex: 0x1ED760), Color(hex: 0x16A34A)])
        }
    }
}
