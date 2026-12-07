import SwiftUI
import UIKit

// MARK: - Buttons

/// A flat button with a hard shadow that it presses down into.
struct HardButtonStyle: ButtonStyle {
    var fill: Color
    var textColor: Color
    var shadow: Color
    var outline: Color

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(textColor)
            .background(Rectangle().fill(fill))
            .overlay(Rectangle().strokeBorder(outline, lineWidth: 2))
            .offset(x: pressed ? 5 : 0, y: pressed ? 5 : 0)
            .background(alignment: .topLeading) {
                Rectangle().fill(shadow).offset(x: 5, y: 5)
            }
            .animation(.easeOut(duration: 0.07), value: pressed)
    }
}

// MARK: - Panels and rows

struct Panel<Content: View>: View {
    let title: String
    var note: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.palette) private var p

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Face.mono(12))
                .foregroundStyle(p.muted)
            VStack(spacing: 0) { content }
                .background(p.panel)
                .overlay(Rectangle().strokeBorder(p.line, lineWidth: 1.5))
            if let note {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(p.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PanelRow<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.palette) private var p

    var body: some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle().fill(p.line.opacity(0.16)).frame(height: 1)
            }
    }
}

struct FieldRow: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var secure = false
    var keyboard: UIKeyboardType = .default
    @Environment(\.palette) private var p

    var body: some View {
        PanelRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Face.mono(11)).foregroundStyle(p.muted)
                Group {
                    if secure {
                        SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(p.muted))
                    } else {
                        TextField("", text: $text, prompt: Text(placeholder).foregroundColor(p.muted))
                    }
                }
                .font(.system(size: 16))
                .foregroundStyle(p.fg)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
        }
    }
}

struct ToggleRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    @Environment(\.palette) private var p

    var body: some View {
        PanelRow {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).foregroundStyle(p.fg)
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(p.muted)
                    }
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $isOn).labelsHidden().tint(p.accent)
            }
        }
    }
}

struct ActionRow: View {
    let title: String
    var destructive = false
    var disabled = false
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            PanelRow {
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(destructive ? p.accent : p.fg)
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

/// A value the app fixes for you: shown, but not editable.
struct FixedRow: View {
    let title: String
    let value: String
    @Environment(\.palette) private var p

    var body: some View {
        PanelRow {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Face.mono(11)).foregroundStyle(p.muted)
                HStack(spacing: 6) {
                    Text(value).font(.system(size: 16)).foregroundStyle(p.fg).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Image(systemName: "lock.fill").font(.caption).foregroundStyle(p.muted)
                }
            }
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: String
    @Environment(\.palette) private var p

    var body: some View {
        PanelRow {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(.system(size: 16)).foregroundStyle(p.fg)
                    Spacer()
                    Text(String(format: format, value)).font(Face.mono(13)).foregroundStyle(p.muted)
                }
                Slider(value: $value, in: range, step: step).tint(p.accent)
            }
        }
    }
}

struct PickerRow: View {
    let title: String
    @Binding var selection: String
    let options: [(value: String, label: String)]
    @Environment(\.palette) private var p

    var body: some View {
        PanelRow {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Face.mono(11)).foregroundStyle(p.muted)
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
                }
                .pickerStyle(.segmented)
            }
        }
    }
}

// MARK: - Tab bar

/// Text-only tabs; the current one is an inverted block.
struct TabBar: View {
    @Binding var selection: Int
    let items: [String]
    @Environment(\.palette) private var p

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                Button {
                    if selection != i { UIImpactFeedbackGenerator(style: .rigid).impactOccurred() }
                    selection = i
                } label: {
                    Text(items[i])
                        .font(Face.display(21))
                        .foregroundStyle(selection == i ? p.bg : p.fg)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(selection == i ? p.fg : Color.clear)
                }
                .buttonStyle(.plain)
            }
        }
        .background(p.bg)
        .overlay(alignment: .top) { Rectangle().fill(p.line).frame(height: 2) }
    }
}

// MARK: - Live details

/// Four bars that move only while music is actually playing.
struct EqualizerBars: View {
    var playing: Bool
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !playing || reduceMotion)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    let phase = t * (2.2 + Double(i) * 0.7) + Double(i) * 1.3
                    let level = playing ? 0.35 + 0.65 * abs(sin(phase)) : 0.25
                    Rectangle().fill(color).frame(width: 3, height: 16 * level)
                }
            }
            .frame(height: 16, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

/// The "on air" lamp: lit and pulsing only while you are connected and sharing.
struct OnAirLamp: View {
    var live: Bool
    @State private var pulse = false
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if live && !reduceMotion {
                Circle()
                    .fill(p.accent.opacity(0.45))
                    .frame(width: 20, height: 20)
                    .scaleEffect(pulse ? 1.4 : 0.6)
                    .opacity(pulse ? 0 : 1)
            }
            Circle()
                .fill(live ? p.accent : p.fg.opacity(0.25))
                .frame(width: 10, height: 10)
        }
        .frame(width: 20, height: 20)
        .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulse)
        .onAppear { pulse = live }
        .onChange(of: live) { pulse = $0 }
        .accessibilityHidden(true)
    }
}

// MARK: - Record and sleeve

/// Keeps the record's angle between frames so it stops where it is when paused and carries on from there.
final class SpinClock {
    private var angle = 0.0
    private var last: Date?

    func angle(at date: Date, playing: Bool) -> Double {
        defer { last = date }
        if playing, let l = last { angle += date.timeIntervalSince(l) * 200 }   // about 33 rpm
        return angle.truncatingRemainder(dividingBy: 360)
    }
}

private struct Record: View {
    let diameter: CGFloat
    let coverURL: URL?
    @Environment(\.palette) private var p

    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0x121212))
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                for k in stride(from: 0.40, through: 0.97, by: 0.04) {
                    let r = size.width / 2 * k
                    let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                    ctx.stroke(ring, with: .color(Color.white.opacity(0.08)), lineWidth: 0.8)
                }
                // a bright edge so the spin is visible
                var sheen = Path()
                sheen.addArc(center: c, radius: size.width * 0.44, startAngle: .degrees(-60), endAngle: .degrees(-20), clockwise: false)
                ctx.stroke(sheen, with: .color(Color.white.opacity(0.22)), lineWidth: 2)
            }
            AsyncImage(url: coverURL) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    p.accent
                }
            }
            .frame(width: diameter * 0.34, height: diameter * 0.34)
            .clipShape(Circle())
            Circle().fill(Color(hex: 0xEDE6D8)).frame(width: 7, height: 7)
        }
        .frame(width: diameter, height: diameter)
    }
}

private struct Sleeve: View {
    let url: URL?
    @Environment(\.palette) private var p

    var body: some View {
        AsyncImage(url: url) { phase in
            if case .success(let image) = phase {
                image.resizable().scaledToFill()
            } else {
                ZStack {
                    p.panel
                    Text("no cover").font(Face.mono(12)).foregroundStyle(p.muted)
                }
            }
        }
        .clipped()
        .overlay(Rectangle().strokeBorder(Color.black.opacity(0.9), lineWidth: 2))
        .background(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.85)).offset(x: 6, y: 6)
        }
    }
}

/// The cover as a sleeve, with the record sliding out from behind it. It spins while music plays.
struct VinylHero: View {
    let coverURL: URL?
    let playing: Bool
    @State private var clock = SpinClock()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let side = min(230, g.size.width / 1.5)
            ZStack(alignment: .leading) {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing || reduceMotion)) { ctx in
                    Record(diameter: side * 0.96, coverURL: coverURL)
                        .rotationEffect(.degrees(clock.angle(at: ctx.date, playing: playing && !reduceMotion)))
                }
                .offset(x: side * 0.52)

                Sleeve(url: coverURL)
                    .frame(width: side, height: side)
                    .rotationEffect(.degrees(-2))
            }
            .frame(width: g.size.width, height: side + 8, alignment: .topLeading)
        }
        .frame(height: 246)
    }
}

// MARK: - Discord preview

/// Drawn like Discord's own activity card, driven by the real settings, so every change shows instantly.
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
        .opacity(isSample ? 0.8 : 1)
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
