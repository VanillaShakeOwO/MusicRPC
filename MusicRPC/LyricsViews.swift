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

// MARK: - Rows

private struct StaticWords: View {
    let words: [WordTiming]
    let style: LyricsStyle

    var body: some View {
        FlowLayout(spacing: style.size * 0.28, lineSpacing: 4, centered: style.centered) {
            ForEach(words) { w in
                Text(w.text).font(style.font).foregroundStyle(Kawaii.cocoa)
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

    var body: some View {
        TimelineView(.animation) { _ in
            let t = position()
            FlowLayout(spacing: style.size * 0.28, lineSpacing: 4, centered: style.centered) {
                ForEach(words) { w in
                    let progress = w.progress(at: t)
                    let held = swell && style.motion && (w.end - w.start) > 0.9 && progress > 0 && progress < 1
                    Text(w.text)
                        .font(style.font)
                        .foregroundStyle(Kawaii.cocoa.opacity(0.3))
                        .overlay(alignment: .leading) {
                            Text(w.text)
                                .font(style.font)
                                .foregroundStyle(Kawaii.pinkDeep)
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
                    .foregroundStyle(Kawaii.cocoa)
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
    @ObservedObject var tinter: ArtworkTinter
    @State private var showLook = false

    private var offset: Double { settings.config.lyricsOffset }
    private var style: LyricsStyle { LyricsStyle(settings.config) }
    private var cover: URL? { engine.coverURL ?? session.track?.artworkURL }

    var body: some View {
        ZStack(alignment: .top) {
            DotBackground(base: tinter.pastel)
            FloatingConfetti(active: settings.config.lyricsMotion && session.track?.isPlaying == true)
            VStack(spacing: 0) {
                header
                content
            }
        }
        .task {
            await session.run(config: { settings.config }, spotify: engine.spotify)
        }
        .sheet(isPresented: $showLook) {
            LyricsAppearanceSheet(settings: settings)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(spacing: 12) {
            if let t = session.track {
                AsyncImage(url: cover) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        ZStack {
                            Kawaii.cream
                            StickerShape(shape: HeartShape(), fill: Kawaii.pink).frame(width: 24, height: 22)
                        }
                    }
                }
                .frame(width: 50, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Kawaii.cocoa, lineWidth: 2.5))

                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title)
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundStyle(Kawaii.cocoa).lineLimit(1)
                    Text(t.artist + (t.isPlaying ? "" : " · Paused"))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Kawaii.pinkDeep).lineLimit(1)
                    if !session.timingNote.isEmpty {
                        Text(session.timingNote)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Kawaii.cocoa.opacity(0.6))
                    }
                }
            } else {
                Text("Lyrics")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(Kawaii.cocoa)
            }
            Spacer(minLength: 8)

            Button { showLook = true } label: {
                Image(systemName: "textformat.size")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Kawaii.cocoa)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().strokeBorder(Kawaii.cocoa, lineWidth: 2))
            }
            .buttonStyle(.plain)

            Menu {
                Button("Lyrics Earlier (-0.25 s)") { settings.config.lyricsOffset -= 0.25 }
                Button("Lyrics Later (+0.25 s)") { settings.config.lyricsOffset += 0.25 }
                Button("Reset Timing") { settings.config.lyricsOffset = 0 }
                Text(String(format: "Timing offset: %+.2f s", offset))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Kawaii.cocoa)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white))
                    .overlay(Circle().strokeBorder(Kawaii.cocoa, lineWidth: 2))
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
            message(title: "Nothing Playing",
                    detail: "Play a song in Apple Music or Spotify and its lyrics appear here.")
        case .loading:
            VStack { Spacer(); ProgressView().tint(Kawaii.pinkDeep); Spacer() }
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
                    Text("These lyrics are not time-synced.")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(Kawaii.cocoa.opacity(0.65))
                    Text(text)
                        .font(.system(size: max(style.size * 0.72, 18), weight: .semibold, design: style.design))
                        .foregroundStyle(Kawaii.cocoa)
                        .multilineTextAlignment(style.centered ? .center : .leading)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: style.frameAlignment)
            }
        case .instrumental:
            message(title: "Instrumental", detail: "This song has no lyrics.")
        case .notFound:
            message(title: "No Lyrics Found", detail: "The free lyrics database doesn't have this song yet.")
        case .failed(let why):
            message(title: "Couldn't Load Lyrics", detail: why + ". Retrying.")
        }
    }

    private func message(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            CloudBuddy(mood: .sleepy, size: 96)
            Text(title)
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundStyle(Kawaii.cocoa)
            Text(detail)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(Kawaii.cocoa.opacity(0.65))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Appearance

struct LyricsAppearanceForm: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("Text") {
                SliderRow(title: "Size", value: $settings.config.lyricsFontSize, range: 22...42, step: 1, format: "%.0f pt")
                Picker("Typeface", selection: $settings.config.lyricsFontDesign) {
                    Text("Rounded").tag("rounded")
                    Text("Standard").tag("default")
                    Text("Serif").tag("serif")
                    Text("Mono").tag("mono")
                }
                Picker("Alignment", selection: $settings.config.lyricsAlignment) {
                    Text("Left").tag("left")
                    Text("Center").tag("center")
                }
                .pickerStyle(.segmented)
                SliderRow(title: "Line Spacing", value: $settings.config.lyricsLineSpacing, range: 10...36, step: 2, format: "%.0f pt")
            }

            Section {
                SliderRow(title: "Blur on Other Lines", value: $settings.config.lyricsBlur, range: 0...2, step: 0.25, format: "%.2fx")
                Toggle("Word-by-Word Fill", isOn: $settings.config.lyricsKaraoke)
                Toggle("Motion", isOn: $settings.config.lyricsMotion)
            } header: {
                Text("Effects")
            } footer: {
                Text("Word-by-word fill lights each word as it is sung. Turned off, the whole line lights at once. Motion adds the slowly drifting background and a slight swell on held words.")
            }

            Section {
                SliderRow(title: "Offset", value: $settings.config.lyricsOffset, range: -2...2, step: 0.05, format: "%+.2f s")
                Button("Reset Timing") { settings.config.lyricsOffset = 0 }
                    .disabled(settings.config.lyricsOffset == 0)
            } header: {
                Text("Timing")
            } footer: {
                Text("Positive makes lyrics later, negative earlier.")
            }
        }
        .kawaiiForm()
    }
}

struct LyricsAppearanceSheet: View {
    @ObservedObject var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            LyricsAppearanceForm(settings: settings)
                .navigationTitle("Lyrics Appearance")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
