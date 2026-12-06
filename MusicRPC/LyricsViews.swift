import SwiftUI
import UIKit

// MARK: - Layout

/// Wraps words onto lines. Used for every lyric row, so a row keeps the same height whether it is
/// the current line or not (no jumping when the highlight moves).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + lineSpacing
                x = bounds.minX
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Background

/// Slow-drifting blobs of the cover's color behind the lyrics.
struct LyricsBackground: View {
    let glow: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { ctx in
            let t = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
            GeometryReader { g in
                ZStack {
                    Theme.plum
                    blob(glow.opacity(0.75), size: g.size.width * 1.2,
                         x: g.size.width * (0.2 + 0.18 * sin(t * 0.21)), y: g.size.height * (0.18 + 0.10 * cos(t * 0.17)))
                    blob(glow.opacity(0.45), size: g.size.width * 1.1,
                         x: g.size.width * (0.85 + 0.12 * cos(t * 0.13)), y: g.size.height * (0.62 + 0.12 * sin(t * 0.19)))
                    blob(Theme.idleGlow.opacity(0.35), size: g.size.width,
                         x: g.size.width * (0.4 + 0.2 * sin(t * 0.11 + 2)), y: g.size.height * (0.95 + 0.05 * cos(t * 0.15)))
                }
            }
            .ignoresSafeArea()
        }
    }

    private func blob(_ color: Color, size: CGFloat, x: CGFloat, y: CGFloat) -> some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .blur(radius: 90)
            .position(x: x, y: y)
    }
}

// MARK: - Rows

private let lyricFont = Font.system(size: 30, weight: .heavy, design: .rounded)

private struct StaticWords: View {
    let words: [WordTiming]
    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 4) {
            ForEach(words) { w in
                Text(w.text).font(lyricFont).foregroundStyle(Theme.ink)
            }
        }
    }
}

/// The line being sung: each word fills left to right as its (estimated) time passes.
private struct CurrentWords: View {
    let words: [WordTiming]
    let swell: Bool            // held words grow slightly; only when the timings are real
    let position: () -> Double

    var body: some View {
        TimelineView(.animation) { _ in
            let t = position()
            FlowLayout(spacing: 8, lineSpacing: 4) {
                ForEach(words) { w in
                    let p = w.progress(at: t)
                    let held = swell && (w.end - w.start) > 0.9 && p > 0 && p < 1
                    Text(w.text)
                        .font(lyricFont)
                        .foregroundStyle(Theme.ink.opacity(0.32))
                        .overlay(alignment: .leading) {
                            Text(w.text)
                                .font(lyricFont)
                                .foregroundStyle(Theme.ink)
                                .mask(alignment: .leading) {
                                    Rectangle().scaleEffect(x: p, y: 1, anchor: .leading)
                                }
                        }
                        .shadow(color: Theme.ink.opacity(p > 0 && p < 1 ? 0.55 : 0), radius: 10)
                        .offset(y: p > 0 && p < 1 ? -1.5 : 0)
                        .scaleEffect(held ? 1 + 0.06 * CGFloat(sin(Double(p) * .pi)) : 1, anchor: .bottom)
                }
            }
        }
    }
}

private struct LyricRow: View {
    let line: LyricLine
    let distance: Int          // line index minus current index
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
                Text("• • •")
                    .font(lyricFont)
                    .foregroundStyle(Theme.ink)
                    .opacity(isCurrent ? 1 : 0.35)
            } else if isCurrent {
                CurrentWords(words: line.words, swell: line.hasWordTiming, position: position)
            } else {
                StaticWords(words: line.words)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .scaleEffect(isCurrent ? 1 : 0.93, anchor: .leading)
        .opacity(opacity)
        .blur(radius: isCurrent ? 0 : min(Double(abs(distance)), 5) * 0.9)
        .animation(.easeInOut(duration: 0.45), value: distance)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

// MARK: - Synced view

private struct SyncedLyricsView: View {
    let lines: [LyricLine]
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
                LazyVStack(alignment: .leading, spacing: 20) {
                    Color.clear.frame(height: 90)
                    ForEach(lines) { line in
                        LyricRow(line: line, distance: line.id - currentIndex, position: position) {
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

// MARK: - Tab

struct LyricsTab: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var engine: RPCEngine
    @ObservedObject var tinter: ArtworkTinter
    @StateObject private var session = LyricsSession()

    private var offset: Double { settings.config.lyricsOffset }

    var body: some View {
        ZStack(alignment: .top) {
            LyricsBackground(glow: tinter.glow)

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
                            Color.white.opacity(0.12)
                            Image(systemName: "music.note").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(t.title).font(Theme.title(17)).lineLimit(1)
                    Text(t.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if !session.timingNote.isEmpty {
                        Text(session.timingNote).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Lyrics").font(Theme.title(28))
            }
            Spacer()
            Menu {
                Button("Lyrics earlier (-0.25 s)") { settings.config.lyricsOffset -= 0.25 }
                Button("Lyrics later (+0.25 s)") { settings.config.lyricsOffset += 0.25 }
                Button("Reset timing") { settings.config.lyricsOffset = 0 }
                Text(String(format: "Timing offset: %+.2f s", offset))
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3)
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: body states

    @ViewBuilder
    private var content: some View {
        switch session.state {
        case .idle:
            message(icon: "music.note.list", title: "Nothing playing",
                    detail: "Play a song in Apple Music or Spotify and its lyrics appear here.")
        case .loading:
            VStack { Spacer(); ProgressView(); Spacer() }
        case .synced(let lines):
            SyncedLyricsView(
                lines: lines,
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
                        .font(.footnote).foregroundStyle(.secondary)
                    Text(text)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .instrumental:
            message(icon: "waveform", title: "Instrumental", detail: "This song has no lyrics.")
        case .notFound:
            message(icon: "text.badge.xmark", title: "No lyrics found",
                    detail: "The free lyrics database doesn't have this song yet.")
        case .failed(let why):
            message(icon: "wifi.exclamationmark", title: "Couldn't load lyrics", detail: why + ". Retrying.")
        }
    }

    private func message(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(Theme.title(24))
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
