import SwiftUI
import UIKit

// MARK: - Look (from the user's settings)

struct LyricsStyle {
    var size: CGFloat
    var design: Font.Design
    var centered: Bool
    var spacing: CGFloat
    var blur: Double
    var karaoke: Bool
    var motion: Bool

    init(_ c: RPCConfig) {
        size = CGFloat(min(max(c.lyricsFontSize, 20), 46))
        switch c.lyricsFontDesign {
        case "serif": design = .serif
        case "mono": design = .monospaced
        case "default": design = .default
        default: design = .rounded
        }
        centered = c.lyricsAlignment == "center"
        spacing = CGFloat(min(max(c.lyricsLineSpacing, 8), 44))
        blur = min(max(c.lyricsBlur, 0), 2.5)
        karaoke = c.lyricsKaraoke
        motion = c.lyricsMotion
    }

    var font: Font { .system(size: size, weight: .heavy, design: design) }
    var frameAlignment: Alignment { centered ? .center : .leading }
    var horizontal: HorizontalAlignment { centered ? .center : .leading }
    var anchor: UnitPoint { centered ? .center : .leading }
}

// MARK: - Layout

/// Wraps words onto lines. Used for every lyric row, so a row keeps the same height whether it is
/// the current line or not (no jumping when the highlight moves).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4
    var centered = false

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var result: [Row] = [Row()]
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            var row = result[result.count - 1]
            if !row.items.isEmpty, row.width + spacing + size.width > maxWidth {
                result.append(Row())
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((i, size))
            result[result.count - 1] = row
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let width = r.map(\.width).max() ?? 0
        let height = r.map(\.height).reduce(0, +) + CGFloat(max(r.count - 1, 0)) * lineSpacing
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(maxWidth: bounds.width, subviews: subviews) {
            var x = centered ? bounds.minX + (bounds.width - row.width) / 2 : bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

// MARK: - Background

/// The cover's color as a flat field with grain. With motion on, two soft patches of lighter color drift slowly.
struct LyricsBackground: View {
    let motion: Bool
    @Environment(\.palette) private var p
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animate = motion && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !animate)) { ctx in
            let t = animate ? ctx.date.timeIntervalSinceReferenceDate : 0
            GeometryReader { g in
                ZStack {
                    p.bg
                    if motion {
                        patch(size: g.size.width * 1.2,
                              x: g.size.width * (0.2 + 0.18 * sin(t * 0.21)),
                              y: g.size.height * (0.2 + 0.10 * cos(t * 0.17)), opacity: 0.30)
                        patch(size: g.size.width * 1.0,
                              x: g.size.width * (0.85 + 0.12 * cos(t * 0.13)),
                              y: g.size.height * (0.72 + 0.12 * sin(t * 0.19)), opacity: 0.20)
                    }
                    Grain(opacity: p.isDark ? 0.07 : 0.10)
                }
            }
            .ignoresSafeArea()
        }
    }

    private func patch(size: CGFloat, x: CGFloat, y: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(p.glow.opacity(opacity))
            .frame(width: size, height: size)
            .blur(radius: 80)
            .position(x: x, y: y)
    }
}

// MARK: - Rows

private struct StaticWords: View {
    let words: [WordTiming]
    let style: LyricsStyle
    @Environment(\.palette) private var p

    var body: some View {
        FlowLayout(spacing: style.size * 0.28, lineSpacing: 4, centered: style.centered) {
            ForEach(words) { w in
                Text(w.text).font(style.font).foregroundStyle(p.fg)
            }
        }
    }
}

/// The line being sung: each word fills left to right as its (estimated or real) time passes.
private struct CurrentWords: View {
    let words: [WordTiming]
    let swell: Bool            // held words grow slightly; only when the timings are real
    let style: LyricsStyle
    let position: () -> Double
    @Environment(\.palette) private var p

    var body: some View {
        TimelineView(.animation) { _ in
            let t = position()
            FlowLayout(spacing: style.size * 0.28, lineSpacing: 4, centered: style.centered) {
                ForEach(words) { w in
                    let progress = w.progress(at: t)
                    let held = swell && style.motion && (w.end - w.start) > 0.9 && progress > 0 && progress < 1
                    Text(w.text)
                        .font(style.font)
                        .foregroundStyle(p.fg.opacity(0.32))
                        .overlay(alignment: .leading) {
                            Text(w.text)
                                .font(style.font)
                                .foregroundStyle(p.fg)
                                .mask(alignment: .leading) {
                                    Rectangle().scaleEffect(x: progress, y: 1, anchor: .leading)
                                }
                        }
                        .scaleEffect(held ? 1 + 0.06 * CGFloat(sin(Double(progress) * .pi)) : 1, anchor: .bottom)
                }
            }
        }
    }
}

private struct LyricRow: View {
    let line: LyricLine
    let distance: Int          // line index minus current index
    let style: LyricsStyle
    let position: () -> Double
    let onTap: () -> Void
    @Environment(\.palette) private var p

    private var isCurrent: Bool { distance == 0 }

    private var opacity: Double {
        if isCurrent { return 1 }
        if distance < 0 { return 0.4 }
        return distance == 1 ? 0.62 : (distance == 2 ? 0.5 : 0.38)
    }

    var body: some View {
        Group {
            if line.words.isEmpty {
                Text("· · ·")
                    .font(style.font)
                    .foregroundStyle(p.fg)
                    .opacity(isCurrent ? 1 : 0.35)
            } else if isCurrent && style.karaoke {
                CurrentWords(words: line.words, swell: line.hasWordTiming, style: style, position: position)
            } else {
                StaticWords(words: line.words, style: style)
            }
        }
        .frame(maxWidth: .infinity, alignment: style.frameAlignment)
        .scaleEffect(isCurrent ? 1 : 0.93, anchor: style.anchor)
        .opacity(opacity)
        .blur(radius: isCurrent ? 0 : min(Double(abs(distance)), 5) * 0.9 * style.blur)
        .animation(.easeInOut(duration: 0.45), value: distance)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

// MARK: - Synced view

private struct SyncedLyricsView: View {
    let lines: [LyricLine]
    let style: LyricsStyle
    let position: () -> Double
    let canSeek: Bool
    let seek: (Double) -> Void

    @State private var currentIndex = -1

    private func index(at t: Double) -> Int {
        lines.lastIndex(where: { $0.time <= t }) ?? -1
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: style.horizontal, spacing: style.spacing) {
                    Color.clear.frame(height: 90)
                    ForEach(lines) { line in
                        LyricRow(line: line, distance: line.id - currentIndex, style: style, position: position) {
                            guard canSeek else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            seek(line.time)
                        }
                        .id(line.id)
                    }
                    Color.clear.frame(height: 320)
                }
                .padding(.horizontal, 24)
            }
            .background(
                // Checks the playback position ten times a second and moves the highlight and scroll.
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    let idx = index(at: position())
                    Color.clear
                        .onChange(of: idx) { newValue in
                            currentIndex = newValue
                            withAnimation(.easeInOut(duration: 0.6)) {
                                proxy.scrollTo(max(newValue, 0), anchor: UnitPoint(x: 0.5, y: 0.3))
                            }
                        }
                }
            )
            .onAppear {
                let idx = index(at: position())
                currentIndex = idx
                proxy.scrollTo(max(idx, 0), anchor: UnitPoint(x: 0.5, y: 0.3))
            }
        }
    }
}

// MARK: - Screen

struct LyricsScreen: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject var session: LyricsSession
    @Binding var showLook: Bool
    @Environment(\.palette) private var p

    private var offset: Double { settings.config.lyricsOffset }
    private var style: LyricsStyle { LyricsStyle(settings.config) }

    var body: some View {
        ZStack(alignment: .top) {
            LyricsBackground(motion: settings.config.lyricsMotion)
            VStack(spacing: 0) {
                header
                content
            }
        }
        .task {
            await session.run(config: { settings.config }, spotify: engine.spotify)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 12) {
            if let t = session.track {
                AsyncImage(url: engine.coverURL ?? t.artworkURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            p.panel
                            Image(systemName: "music.note").foregroundStyle(p.muted)
                        }
                    }
                }
                .frame(width: 48, height: 48)
                .clipped()
                .overlay(Rectangle().strokeBorder(p.line, lineWidth: 1.5))

                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(Face.display(22)).foregroundStyle(p.fg).lineLimit(1)
                    Text(t.artist + (t.isPlaying ? "" : " · paused"))
                        .font(.subheadline).foregroundStyle(p.muted).lineLimit(1)
                    if !session.timingNote.isEmpty {
                        Text(session.timingNote.lowercased()).font(Face.mono(10)).foregroundStyle(p.muted)
                    }
                }
            } else {
                Text("Lyrics").font(Face.display(36)).foregroundStyle(p.fg)
            }
            Spacer(minLength: 8)

            Button { showLook = true } label: {
                Text("Aa").font(Face.display(20)).foregroundStyle(p.fg)
                    .frame(width: 42, height: 42)
                    .overlay(Rectangle().strokeBorder(p.line, lineWidth: 1.5))
            }
            .buttonStyle(.plain)

            Menu {
                Button("Lyrics earlier (-0.25 s)") { settings.config.lyricsOffset -= 0.25 }
                Button("Lyrics later (+0.25 s)") { settings.config.lyricsOffset += 0.25 }
                Button("Reset timing") { settings.config.lyricsOffset = 0 }
                Text(String(format: "Timing offset: %+.2f s", offset))
            } label: {
                Image(systemName: "slider.horizontal.3").foregroundStyle(p.fg)
                    .frame(width: 42, height: 42)
                    .overlay(Rectangle().strokeBorder(p.line, lineWidth: 1.5))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    // MARK: body states

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .idle:
            message(title: "Nothing playing",
                    detail: "Play a song in Apple Music or Spotify and its lyrics appear here.")
        case .loading:
            VStack { Spacer(); ProgressView().tint(p.fg); Spacer() }
        case .synced(let lines):
            SyncedLyricsView(
                lines: lines,
                style: style,
                position: { session.position() + offset },
                canSeek: session.track?.source == .appleMusic,
                seek: { session.seek(to: $0 - offset) }
            )
            // A new song gets a fresh view so no scroll position or highlight carries over.
            .id(lines.first.map { "\($0.time)-\(lines.count)" })
        case .plain(let text):
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("these lyrics are not time-synced").font(Face.mono(11)).foregroundStyle(p.muted)
                    Text(text)
                        .font(.system(size: max(style.size * 0.72, 18), weight: .semibold, design: style.design))
                        .foregroundStyle(p.fg)
                        .multilineTextAlignment(style.centered ? .center : .leading)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: style.frameAlignment)
            }
        case .instrumental:
            message(title: "Instrumental", detail: "This song has no lyrics.")
        case .notFound:
            message(title: "No lyrics found", detail: "The free lyrics database doesn't have this song yet.")
        case .failed(let why):
            message(title: "Couldn't load lyrics", detail: why + ". Retrying.")
        }
    }

    private func message(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer()
            Text(title).font(Face.display(40)).foregroundStyle(p.fg)
            Text(detail).font(.system(size: 16)).foregroundStyle(p.muted)
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Look sheet

struct LyricsLookSheet: View {
    @ObservedObject var settings: SettingsStore
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text("Lyrics look").font(Face.display(34)).foregroundStyle(p.fg)
                        Spacer()
                        Button("Done") { dismiss() }
                            .font(Face.mono(14))
                            .foregroundStyle(p.fg)
                    }

                    Panel(title: "type") {
                        SliderRow(title: "Size", value: $settings.config.lyricsFontSize, range: 22...42, step: 1, format: "%.0f pt")
                        PickerRow(title: "typeface", selection: $settings.config.lyricsFontDesign,
                                  options: [("rounded", "Rounded"), ("default", "Standard"), ("serif", "Serif"), ("mono", "Mono")])
                        PickerRow(title: "alignment", selection: $settings.config.lyricsAlignment,
                                  options: [("left", "Left"), ("center", "Center")])
                        SliderRow(title: "Line spacing", value: $settings.config.lyricsLineSpacing, range: 10...36, step: 2, format: "%.0f pt")
                    }

                    Panel(title: "effects") {
                        SliderRow(title: "Blur on other lines", value: $settings.config.lyricsBlur, range: 0...2, step: 0.25, format: "%.2fx")
                        ToggleRow(title: "Word-by-word fill",
                                  detail: "Off lights the whole line at once",
                                  isOn: $settings.config.lyricsKaraoke)
                        ToggleRow(title: "Motion",
                                  detail: "Drifting background and held-word swell",
                                  isOn: $settings.config.lyricsMotion)
                    }

                    Panel(title: "timing", note: "Positive makes lyrics later, negative earlier.") {
                        SliderRow(title: "Offset", value: $settings.config.lyricsOffset, range: -2...2, step: 0.05, format: "%+.2f s")
                        ActionRow(title: "Reset timing", disabled: settings.config.lyricsOffset == 0) {
                            settings.config.lyricsOffset = 0
                        }
                    }
                }
                .padding(20)
            }
        }
        .presentationDetents([.medium, .large])
    }
}
