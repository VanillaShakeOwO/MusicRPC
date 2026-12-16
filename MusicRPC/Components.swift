import SwiftUI
import UIKit

extension View {
    /// Pastel dotted background behind a Form or List.
    func kawaiiForm() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(DotBackground(base: Kawaii.blush))
            .tint(Kawaii.pinkDeep)
    }
}

// MARK: - Buttons and bubbles

/// A chunky sticker button that presses down onto its own shadow.
struct KawaiiButtonStyle: ButtonStyle {
    var fill: Color
    var textColor: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(textColor)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(Kawaii.cocoa, lineWidth: 3))
            .offset(y: pressed ? 4 : 0)
            .background(alignment: .bottom) {
                Capsule().fill(Kawaii.cocoa).offset(y: 4)
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: pressed)
    }
}

struct SpeechBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .bold, design: .rounded))
            .foregroundStyle(Kawaii.cocoa)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Kawaii.cocoa, lineWidth: 2.5))
    }
}

// MARK: - Artwork

/// The cover as a sticker: white border, bow in the corner, a pink shadow, tilted a little.
struct StickerArtwork: View {
    let url: URL?
    var sourceLabel: String? = nil
    var animated: Bool = false
    @ObservedObject private var featureStore = MusicRPCFeatureStore.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            ZStack {
                                Kawaii.cream
                                StickerShape(shape: HeartShape(), fill: Kawaii.pink)
                                    .frame(width: 64, height: 58)
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(Kawaii.cocoa, lineWidth: 3))
                .background {
                    RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Kawaii.pink).offset(x: 6, y: 8)
                }
                .rotationEffect(.degrees(-2.5))

            BowSticker()
                .frame(width: 64, height: 44)
                .rotationEffect(.degrees(-16))
                .offset(x: -12, y: -16)
        }
        .overlay(alignment: .topTrailing) {
            StickerShape(shape: SparkleShape(), fill: Kawaii.butter)
                .frame(width: 30, height: 30)
                .offset(x: 8, y: -12)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 5) {
                if featureStore.preferences.showSourceBadge, let sourceLabel {
                    Text(sourceLabel == "Spotify" ? "SPOTIFY" : (sourceLabel == "YouTube Music" || sourceLabel == "Laya" ? "LAYA" : (sourceLabel == "SoundCloud" ? "SOUNDCLOUD" : "APPLE MUSIC")))
                        .font(.system(size: 8, weight: .heavy, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 5)
                        .background(Color.white, in: Capsule())
                        .overlay(Capsule().strokeBorder(Kawaii.cocoa, lineWidth: 1.5))
                }
                if featureStore.preferences.showAnimatedBadge && animated {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(6)
                        .background(Kawaii.butter, in: Circle())
                        .overlay(Circle().strokeBorder(Kawaii.cocoa, lineWidth: 1.5))
                }
            }
            .padding(.trailing, 4).padding(.bottom, 3)
        }
        .modifier(ArtworkVisualEffects(preferences: featureStore.preferences))
    }
}

private struct ArtworkVisualEffects: ViewModifier {
    let preferences: FeaturePreferences

    func body(content: Content) -> some View {
        let active = preferences.parallax || preferences.pulse || preferences.colorShift || preferences.particles
        return TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate
            content
                .scaleEffect(preferences.pulse ? 1 + sin(phase * 2.0) * 0.018 : 1)
                .hueRotation(.degrees(preferences.colorShift ? sin(phase * 0.65) * 9 : 0))
                .rotation3DEffect(.degrees(preferences.parallax ? sin(phase * 0.55) * 1.4 : 0), axis: (x: 0, y: 1, z: 0))
                .overlay {
                    if preferences.particles {
                        GeometryReader { geometry in
                            ZStack {
                                ForEach(0..<4, id: \.self) { index in
                                    Image(systemName: index.isMultiple(of: 2) ? "sparkle" : "heart.fill")
                                        .font(.system(size: index.isMultiple(of: 2) ? 12 : 8, weight: .bold))
                                        .foregroundStyle(index.isMultiple(of: 2) ? Kawaii.butter : Kawaii.pink)
                                        .opacity(0.35 + abs(sin(phase + Double(index))) * 0.55)
                                        .position(
                                            x: geometry.size.width * (0.18 + CGFloat(index) * 0.21),
                                            y: geometry.size.height * (0.18 + CGFloat((index * 3) % 4) * 0.19) + CGFloat(sin(phase + Double(index)) * 5)
                                        )
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    }
                }
        }
    }
}

/// Progress as a pink bar with a heart that rides along it.
struct HeartBar: View {
    let track: Track
    let stamp: Date
    let live: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = live ? ctx.date.timeIntervalSince(stamp) : 0
            let duration = Double(track.durationMs)
            let pos = min(duration, Double(track.positionMs) + elapsed * 1000)
            let frac = duration > 0 ? pos / duration : 0
            VStack(spacing: 8) {
                GeometryReader { g in
                    let heartX = min(max(g.size.width * frac - 11, 0), g.size.width - 22)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white)
                            .overlay(Capsule().strokeBorder(Kawaii.cocoa, lineWidth: 2))
                        Capsule().fill(Kawaii.pink)
                            .frame(width: max(14, g.size.width * frac))
                        StickerShape(shape: HeartShape(), fill: Kawaii.pinkDeep)
                            .frame(width: 22, height: 20)
                            .offset(x: heartX)
                    }
                }
                .frame(height: 14)
                HStack {
                    Text(PresenceText.time(pos))
                    Spacer()
                    Text(PresenceText.time(duration))
                }
                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(Kawaii.cocoa.opacity(0.7))
            }
        }
    }
}

// MARK: - Settings rows

/// A row label with a pastel icon tile.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Kawaii.cocoa)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Kawaii.cocoa, lineWidth: 1.5))
        }
    }
}

struct TextRow: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var keyboard: UIKeyboardType = .default
    var secure = false

    var body: some View {
        LabeledContent(title) {
            Group {
                if secure {
                    SecureField("", text: $text, prompt: Text(placeholder))
                } else {
                    TextField("", text: $text, prompt: Text(placeholder))
                }
            }
            .multilineTextAlignment(.trailing)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step).tint(Kawaii.pink)
        }
        .padding(.vertical, 2)
    }
}

struct SpotifyRow: View {
    @ObservedObject var auth: SpotifyAuth
    let clientID: String

    var body: some View {
        if auth.loggedIn {
            Button("Log Out of Spotify", role: .destructive) { auth.logout() }
        } else {
            Button("Log In to Spotify") { Task { await auth.login(clientID: clientID) } }
        }
        if let e = auth.lastError {
            Text(e).font(.footnote).foregroundStyle(.red)
        }
    }
}

// MARK: - Discord preview

/// Drawn like Discord's own activity card and driven by the real settings, so every change shows instantly.
struct PresencePreviewCard: View {
    let config: RPCConfig
    let track: Track?
    let stamp: Date
    var coverURL: URL? = nil

    private let discordPanel = Color(hex: 0x1E1F22)
    private let discordMuted = Color(hex: 0xB5BAC1)

    var body: some View {
        let isSample = track == nil
        let t = track ?? Track(title: "Song title", artist: "Artist", album: "Album",
                               artworkURL: nil, animatedArtworkURL: nil, isPlaying: false,
                               positionMs: 83_000, durationMs: 225_000,
                               source: config.showAppleMusic ? .appleMusic : .spotify)
        let paused = !t.isPlaying && !isSample
        let name = config.activityName.isEmpty ? "Music" : PresenceText.fill(config.activityName, t)
        let state = stateLine(t, paused: paused)

        VStack(alignment: .leading, spacing: 10) {
            Text("Listening to \(name)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)

            HStack(alignment: .top, spacing: 12) {
                if config.showArtwork {
                    cover(t)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(PresenceText.fill(config.details, t))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(2)
                    Text(state)
                        .font(.system(size: 13))
                        .foregroundStyle(discordMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            if config.showTimestamps, t.durationMs > 0, !paused {
                ProgressRow(track: t, stamp: stamp, live: t.isPlaying && !isSample, tint: discordMuted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(discordPanel))
        .opacity(isSample ? 0.85 : 1)
        .accessibilityElement(children: .combine)
    }

    /// Line 2, plus the paused label while paused (mirrors what is sent to Discord).
    private func stateLine(_ t: Track, paused: Bool) -> String {
        var state = PresenceText.fill(config.state, t)
        let label = config.pausedLabel.trimmingCharacters(in: .whitespaces)
        if paused, !label.isEmpty { state += state.isEmpty ? label : " · " + label }
        return state
    }

    private func cover(_ t: Track) -> some View {
        ZStack(alignment: .bottomTrailing) {
            AsyncImage(url: coverURL ?? t.artworkURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "music.note").foregroundStyle(discordMuted)
                    }
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            if config.showSmallBadge {
                Circle()
                    .fill(t.source == .spotify ? Color(hex: 0x1ED760) : Color(hex: 0xFA3C54))
                    .frame(width: 22, height: 22)
                    .overlay(Image(systemName: t.source == .spotify ? "waveform" : "music.note")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(Color.white))
                    .overlay(Circle().strokeBorder(discordPanel, lineWidth: 2))
                    .offset(x: 6, y: 6)
            }
        }
        .padding(.trailing, 6)
        .padding(.bottom, 6)
    }
}

struct ProgressRow: View {
    let track: Track
    let stamp: Date
    let live: Bool
    var tint: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = live ? ctx.date.timeIntervalSince(stamp) : 0
            let duration = Double(track.durationMs)
            let pos = min(duration, Double(track.positionMs) + elapsed * 1000)
            let frac = duration > 0 ? pos / duration : 0
            VStack(spacing: 5) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.white).frame(width: g.size.width * frac)
                    }
                }
                .frame(height: 4)
                HStack {
                    Text(PresenceText.time(pos))
                    Spacer()
                    Text(PresenceText.time(duration))
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(tint)
            }
        }
    }
}
