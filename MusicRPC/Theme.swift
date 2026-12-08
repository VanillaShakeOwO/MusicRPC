import SwiftUI
import UIKit
import CoreImage

// MARK: - Palette
//
// Pastel candy colors with a warm cocoa for text and outlines (softer than black). Everything is drawn
// with chunky rounded outlines, like stickers. All shapes here are original drawings.

enum Kawaii {
    static let pink = Color(hex: 0xFF8DBF)        // strawberry milk
    static let pinkDeep = Color(hex: 0xF04E93)    // main accent
    static let blush = Color(hex: 0xFFDCEB)       // default background
    static let cream = Color(hex: 0xFFF8FB)
    static let sky = Color(hex: 0xBFE4FF)
    static let lilac = Color(hex: 0xDFD0FF)
    static let butter = Color(hex: 0xFFEFA6)
    static let mint = Color(hex: 0xC6F2DC)
    static let cocoa = Color(hex: 0x5C3B4F)       // text and outlines
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Rounded type everywhere. `fontDesign` needs iOS 16.1, so this keeps the app building for iOS 16.0 too.
struct RoundedDesign: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.1, *) {
            content.fontDesign(.rounded)
        } else {
            content
        }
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

enum Appearance {
    /// Rounded navigation titles and a pastel tab bar. Called once at launch.
    static func apply() {
        func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let base = UIFont.systemFont(ofSize: size, weight: weight)
            guard let d = base.fontDescriptor.withDesign(.rounded) else { return base }
            return UIFont(descriptor: d, size: size)
        }
        let cocoa = UIColor(Kawaii.cocoa)
        let deep = UIColor(Kawaii.pinkDeep)

        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.largeTitleTextAttributes = [.font: rounded(34, .heavy), .foregroundColor: cocoa]
        nav.titleTextAttributes = [.font: rounded(17, .bold), .foregroundColor: cocoa]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(Kawaii.cream)
        tab.shadowColor = cocoa.withAlphaComponent(0.25)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.selected.iconColor = deep
            item.selected.titleTextAttributes = [.foregroundColor: deep, .font: rounded(10, .heavy)]
            item.normal.iconColor = cocoa.withAlphaComponent(0.5)
            item.normal.titleTextAttributes = [.foregroundColor: cocoa.withAlphaComponent(0.5), .font: rounded(10, .bold)]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

// MARK: - Cover color, made pastel

/// The cover's average color, softened into a pastel to tint the background.
@MainActor
final class ArtworkTinter: ObservableObject {
    @Published var pastel: Color = Kawaii.blush
    private var cache: [URL: Color] = [:]
    private var current: URL?

    func update(for url: URL?) async {
        guard let url else {
            current = nil
            withAnimation(.easeInOut(duration: 0.8)) { pastel = Kawaii.blush }
            return
        }
        if url == current { return }
        current = url
        if let c = cache[url] {
            withAnimation(.easeInOut(duration: 0.9)) { pastel = c }
            return
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              current == url,
              let color = Self.pastelColor(from: data) else { return }
        cache[url] = color
        withAnimation(.easeInOut(duration: 0.9)) { pastel = color }
    }

    nonisolated static func pastelColor(from data: Data) -> Color? {
        guard let image = UIImage(data: data), let ci = CIImage(image: image) else { return nil }
        let e = ci.extent
        let region = CIVector(x: e.origin.x, y: e.origin.y, z: e.size.width, w: e.size.height)
        guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: region]),
              let out = filter.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        CIContext().render(out, toBitmap: &px, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        let base = UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        if s < 0.1 { return Kawaii.blush }          // black-and-white cover: stay pink
        return Color(UIColor(hue: h, saturation: min(0.38, max(0.16, s * 0.4)), brightness: 1.0, alpha: 1))
    }
}

// MARK: - Original shapes

struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + w / 2, y: rect.minY + h * 0.95))
        p.addCurve(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.33),
                   control1: CGPoint(x: rect.minX + w * 0.12, y: rect.minY + h * 0.78),
                   control2: CGPoint(x: rect.minX, y: rect.minY + h * 0.55))
        p.addCurve(to: CGPoint(x: rect.minX + w / 2, y: rect.minY + h * 0.25),
                   control1: CGPoint(x: rect.minX, y: rect.minY + h * 0.08),
                   control2: CGPoint(x: rect.minX + w * 0.4, y: rect.minY))
        p.addCurve(to: CGPoint(x: rect.minX + w, y: rect.minY + h * 0.33),
                   control1: CGPoint(x: rect.minX + w * 0.6, y: rect.minY),
                   control2: CGPoint(x: rect.minX + w, y: rect.minY + h * 0.08))
        p.addCurve(to: CGPoint(x: rect.minX + w / 2, y: rect.minY + h * 0.95),
                   control1: CGPoint(x: rect.minX + w, y: rect.minY + h * 0.55),
                   control2: CGPoint(x: rect.minX + w * 0.88, y: rect.minY + h * 0.78))
        p.closeSubpath()
        return p
    }
}

struct SparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.midY), control: c)
        p.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.maxY), control: c)
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.midY), control: c)
        p.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: c)
        p.closeSubpath()
        return p
    }
}

struct StarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.5
        var p = Path()
        for i in 0..<10 {
            let r = i % 2 == 0 ? outer : inner
            let a: Double = Double(i) * Double.pi / 5.0 - Double.pi / 2.0
            let dx: CGFloat = CGFloat(cos(a)) * r
            let dy: CGFloat = CGFloat(sin(a)) * r
            let pt = CGPoint(x: c.x + dx, y: c.y + dy)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

private struct BowWing: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.05))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - rect.height * 0.05),
                       control: CGPoint(x: rect.minX - rect.width * 0.14, y: rect.midY))
        p.closeSubpath()
        return p
    }
}

/// A plain ribbon bow.
struct BowSticker: View {
    var color: Color = Kawaii.pinkDeep

    private func wing() -> some View {
        BowWing().fill(color)
            .overlay(BowWing().stroke(Kawaii.cocoa, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round)))
    }

    var body: some View {
        ZStack {
            HStack(spacing: -3) {
                wing()
                wing().scaleEffect(x: -1, y: 1)
            }
            Circle().fill(color)
                .overlay(Circle().strokeBorder(Kawaii.cocoa, lineWidth: 2.5))
                .frame(width: 16, height: 16)
        }
    }
}

/// A small sticker: a shape with a white-ish fill and a cocoa outline.
struct StickerShape<S: Shape>: View {
    let shape: S
    var fill: Color
    var body: some View {
        shape.fill(fill)
            .overlay(shape.stroke(Kawaii.cocoa, style: StrokeStyle(lineWidth: 2, lineJoin: .round)))
    }
}

// MARK: - Backgrounds and motion

/// Polka dots on a pastel field.
struct DotBackground: View {
    var base: Color
    var dot: Color = Color.white.opacity(0.6)
    var spacing: CGFloat = 30

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            var y: CGFloat = 0
            var row = 0
            while y < size.height + spacing {
                var x: CGFloat = row % 2 == 0 ? 0 : spacing / 2
                while x < size.width + spacing {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(dot))
                    x += spacing
                }
                y += spacing * 0.8
                row += 1
            }
        }
        .ignoresSafeArea()
    }
}

/// Hearts, stars and sparkles that drift upward while music plays; still when it doesn't.
struct FloatingConfetti: View {
    var active: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Item {
        let x: Double, speed: Double, phase: Double, size: CGFloat, kind: Int
    }

    private static let items: [Item] = {
        var result: [Item] = []
        for i in 0..<10 {
            let x: Double = Double((i * 37) % 100) / 100.0
            let speed: Double = 0.02 + Double(i % 4) * 0.008
            let phase: Double = Double(i) * 0.17
            let size: CGFloat = CGFloat(14 + (i * 7) % 14)
            result.append(Item(x: x, speed: speed, phase: phase, size: size, kind: i % 3))
        }
        return result
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active || reduceMotion)) { ctx in
            let t = (active && !reduceMotion) ? ctx.date.timeIntervalSinceReferenceDate : 0
            GeometryReader { g in
                ForEach(0..<Self.items.count, id: \.self) { i in
                    let it = Self.items[i]
                    let progress: Double = (t * it.speed + it.phase).truncatingRemainder(dividingBy: 1.0)
                    let sway: Double = sin(t * 0.8 + it.phase * 6.0) * 14.0
                    let px: CGFloat = g.size.width * CGFloat(it.x) + CGFloat(sway)
                    let py: CGFloat = g.size.height * CGFloat(1.05 - progress * 1.2)
                    let alpha: Double = 0.35 + 0.45 * sin(progress * Double.pi)
                    piece(it.kind)
                        .frame(width: it.size, height: it.size)
                        .position(x: px, y: py)
                        .opacity(alpha)
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func piece(_ kind: Int) -> some View {
        switch kind {
        case 0: StickerShape(shape: HeartShape(), fill: Kawaii.pink)
        case 1: StickerShape(shape: StarShape(), fill: Kawaii.butter)
        default: StickerShape(shape: SparkleShape(), fill: Kawaii.sky)
        }
    }
}

/// A little cloud with a face. Bounces and blinks while you're sharing, naps when you're not.
struct CloudBuddy: View {
    enum Mood { case happy, waiting, sleepy }
    let mood: Mood
    var size: CGFloat = 78
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion || mood == .sleepy)) { ctx in
            let t = reduceMotion ? 0 : ctx.date.timeIntervalSinceReferenceDate
            let bob: CGFloat = mood == .happy ? CGFloat(sin(t * 3.0) * 3.0) : 0
            let blink = t.truncatingRemainder(dividingBy: 4) < 0.15
            ZStack {
                blob(grow: 2.5, color: Kawaii.cocoa)
                blob(grow: 0, color: Color.white)
                face(blink: blink)
            }
            .frame(width: size, height: size * 0.72)
            .offset(y: bob)
        }
        .frame(width: size, height: size * 0.72 + 6)
        .accessibilityHidden(true)
    }

    private func blob(grow: CGFloat, color: Color) -> some View {
        let w = size, h = size * 0.72
        return ZStack {
            Circle().fill(color).frame(width: w * 0.40 + grow * 2, height: w * 0.40 + grow * 2)
                .position(x: w * 0.30, y: h * 0.52)
            Circle().fill(color).frame(width: w * 0.52 + grow * 2, height: w * 0.52 + grow * 2)
                .position(x: w * 0.52, y: h * 0.38)
            Circle().fill(color).frame(width: w * 0.38 + grow * 2, height: w * 0.38 + grow * 2)
                .position(x: w * 0.74, y: h * 0.54)
            Capsule().fill(color).frame(width: w * 0.88 + grow * 2, height: h * 0.40 + grow * 2)
                .position(x: w * 0.5, y: h * 0.74)
        }
        .frame(width: w, height: h)
    }

    private func face(blink: Bool) -> some View {
        let w = size, h = size * 0.72
        return ZStack {
            if mood == .sleepy || blink {
                eyeArc.position(x: w * 0.38, y: h * 0.62)
                eyeArc.position(x: w * 0.62, y: h * 0.62)
            } else {
                Ellipse().fill(Kawaii.cocoa).frame(width: 6, height: 8).position(x: w * 0.38, y: h * 0.60)
                Ellipse().fill(Kawaii.cocoa).frame(width: 6, height: 8).position(x: w * 0.62, y: h * 0.60)
            }
            Ellipse().fill(Kawaii.pink.opacity(0.7)).frame(width: 11, height: 7).position(x: w * 0.28, y: h * 0.72)
            Ellipse().fill(Kawaii.pink.opacity(0.7)).frame(width: 11, height: 7).position(x: w * 0.72, y: h * 0.72)
            mouth.position(x: w * 0.5, y: h * 0.74)
        }
        .frame(width: w, height: h)
    }

    private var eyeArc: some View {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 0))
            p.addQuadCurve(to: CGPoint(x: 8, y: 0), control: CGPoint(x: 4, y: 5))
        }
        .stroke(Kawaii.cocoa, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .frame(width: 8, height: 5)
    }

    @ViewBuilder
    private var mouth: some View {
        if mood == .waiting {
            Circle().fill(Kawaii.cocoa).frame(width: 5, height: 5)
        } else {
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0))
                p.addQuadCurve(to: CGPoint(x: 7, y: 0), control: CGPoint(x: 3.5, y: 6))
                p.addQuadCurve(to: CGPoint(x: 14, y: 0), control: CGPoint(x: 10.5, y: 6))
            }
            .stroke(Kawaii.cocoa, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 14, height: 6)
        }
    }
}
