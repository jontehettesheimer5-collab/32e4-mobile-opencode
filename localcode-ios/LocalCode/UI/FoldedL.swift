import SwiftUI

/// The Local Code mark: an L folded from a strip of metal.
/// While `active` it folds and catches the light, like a pulse that says Local Code is at work.
struct FoldedL: View {
    var size: CGFloat = 44
    var active = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !active)) { tl in
            let t = active ? tl.date.timeIntervalSinceReferenceDate : 0
            mark(t)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func mark(_ t: Double) -> some View {
        // One fold every 1.6 s: the foot draws in while the bar dips, then both spring back.
        let wave = active ? (1 - cos(t * .pi * 2 / 1.6)) / 2 : 0
        let foot = 1 - 0.38 * wave
        let bar = 1 - 0.16 * wave
        let shine = active ? (t.truncatingRemainder(dividingBy: 1.6) / 1.6) : -1
        return ZStack {
            LShape(part: .bar, barScale: bar, footScale: foot)
                .fill(LinearGradient(colors: barColors, startPoint: .topLeading, endPoint: .bottomTrailing))
            LShape(part: .foot, barScale: bar, footScale: foot)
                .fill(LinearGradient(colors: footColors, startPoint: .top, endPoint: .bottom))
            if shine >= 0 {
                LShape(part: .whole, barScale: bar, footScale: foot)
                    .fill(LinearGradient(
                        stops: [
                            .init(color: .white.opacity(0), location: max(0, shine - 0.18)),
                            .init(color: .white.opacity(scheme == .dark ? 0.55 : 0.35), location: shine),
                            .init(color: .white.opacity(0), location: min(1, shine + 0.18)),
                        ],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .blendMode(.plusLighter)
            }
        }
    }

    private var barColors: [Color] {
        scheme == .dark
            ? [Color(UIColor(hex: 0xFFFFFF)), Color(UIColor(hex: 0xC7C9D0))]
            : [Color(UIColor(hex: 0x9A9DA6)), Color(UIColor(hex: 0x4F5159))]
    }

    private var footColors: [Color] {
        scheme == .dark
            ? [Color(UIColor(hex: 0x82858E)), Color(UIColor(hex: 0x45474D))]
            : [Color(UIColor(hex: 0x34353B)), Color(UIColor(hex: 0x141416))]
    }
}

/// The two faces of the folded L, drawn in a 56 x 62 box and scaled to fit.
struct LShape: Shape {
    enum Part { case bar, foot, whole }
    var part: Part
    var barScale: CGFloat = 1
    var footScale: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height) * 0.86
        let k = side / 62
        let ox = rect.midX - 28 * k
        let oy = rect.midY - 31 * k
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
        // Corner of the fold sits at (0, 62); the bar rises from it, the foot runs right from it.
        let top = 62 - 62 * barScale
        let footEnd = 16 + 40 * footScale
        var path = Path()
        if part != .foot {
            path.addLines([p(0, top), p(16, top), p(16, 46), p(0, 62)])
            path.closeSubpath()
        }
        if part != .bar {
            path.addLines([p(0, 62), p(16, 46), p(footEnd, 46), p(footEnd, 62)])
            path.closeSubpath()
        }
        return path
    }
}
