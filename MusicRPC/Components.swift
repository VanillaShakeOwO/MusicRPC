import SwiftUI
import UIKit

// MARK: - Backgrounds and artwork

/// The cover, enlarged and blurred behind the screen, the way Apple's own players do it.
struct BlurredCover: View {
    let url: URL?
    var dim: Double = 0.45
    var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color(.systemBackground)
            if let url {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !drift || reduceMotion)) { ctx in
                    let t = (drift && !reduceMotion) ? ctx.date.timeIntervalSinceReferenceDate : 0
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Color.clear
                        }
                    }
                    .scaleEffect(1.6)
                    .rotationEffect(.degrees(sin(t * 0.06) * 10))
                    .blur(radius: 60)
                }
                Color.black.opacity(dim)
            }
        }
        .clipped()
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.8), value: url)
    }
}

struct ArtworkView: View {
    let url: URL?
    var cornerRadius: CGFloat = 12

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color(.tertiarySystemFill)
                            Image(systemName: "music.note")
                                .font(.system(size: 44))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
    }
}

struct PlaybackBar: View {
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
                        Capsule().fill(Color.primary.opacity(0.2))
                        Capsule().fill(Color.primary).frame(width: g.size.width * frac)
                    }
                }
                .frame(height: 5)
                HStack {
                    Text(PresenceText.time(pos))
                    Spacer()
                    Text(PresenceText.time(duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Settings rows

/// A row label with a colored icon tile, like the iOS Settings app.
struct SettingsLabel: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(color))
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
            Slider(value: $value, in: range, step: step)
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
