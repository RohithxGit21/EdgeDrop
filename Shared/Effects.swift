import SwiftUI

/// Draws one transfer with its signature effect. `progress` is real bytes received (0...1);
/// the iPhone plays it backwards (1 → 0) as the photo leaves.
/// Animatable so SwiftUI smooths the jumps between progress reports.
struct EffectView: View, Animatable {
    let effect: Effect
    let art: Art
    var progress: Double
    var phase: EffectPhase
    let size: CGSize

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = phase == .flying ? min(max(progress, 0), 1) : 1
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Group {
                switch effect {
                case .warp: Warp(art: art, p: p)
                case .particles: Particles(art: art, p: p)
                case .liquid: Liquid(art: art, p: p, t: t)
                case .paperFold: PaperFold(art: art, p: p)
                case .pixel: Pixelate(art: art, p: p)
                case .portal: Portal(art: art, p: p, t: t, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        // Shared endings: a glow pop when it lands, a shrink-and-fade when it fails.
        .shadow(color: .white.opacity(phase == .landed ? 0.9 : 0.2), radius: phase == .landed ? 28 : 8)
        .scaleEffect(phase == .failed ? 0.5 : 1)
        .rotationEffect(.degrees(phase == .failed ? 14 : 0))
        .saturation(phase == .failed ? 0 : 1)
        .opacity(phase == .failed ? 0 : 1)
        .animation(.spring(response: 0.45, dampingFraction: 0.55), value: phase)
    }
}

/// Stretches into a light streak, then snaps into shape.
private struct Warp: View {
    let art: Art
    let p: Double

    var body: some View {
        let q = 1 - p
        ZStack {
            ForEach(1..<4) { i in
                art.card.opacity(0.25 * q).offset(x: CGFloat(i) * 40 * q)
            }
            art.card
        }
        .scaleEffect(x: 1 + 2.5 * q, y: 0.15 + 0.85 * p, anchor: .trailing)
        .blur(radius: 10 * q)
        .brightness(0.6 * q)
    }
}

/// Breaks into colored dust that streams in and rebuilds the photo.
private struct Particles: View {
    let art: Art
    let p: Double

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let n = 24, step = Art.n / n
                let cw = size.width / CGFloat(n), ch = size.height / CGFloat(n)
                for y in 0..<n {
                    for x in 0..<n {
                        let seed = Double((x * 73 + y * 151) % 97) / 97          // stable per-cell randomness
                        let local = min(max(p * 1.5 - seed * 0.5, 0), 1)       // each grain starts at its own time
                        let e = 1 - pow(1 - local, 3)
                        let home = CGPoint(x: CGFloat(x) * cw, y: CGFloat(y) * ch)
                        let from = CGPoint(x: size.width + seed * 200, y: home.y + (seed - 0.5) * 300)
                        let at = CGPoint(x: from.x + (home.x - from.x) * e, y: from.y + (home.y - from.y) * e)
                        ctx.opacity = local
                        ctx.fill(Path(CGRect(x: at.x, y: at.y, width: cw + 0.5, height: ch + 0.5)),
                                 with: .color(art.color(x * step, y * step)))
                    }
                }
            }
            art.card.opacity(max(0, (p - 0.85) / 0.15))
        }
    }
}

/// Pours in from the right edge with a wobbling liquid front.
private struct Liquid: View {
    let art: Art
    let p: Double
    let t: Double

    var body: some View {
        art.card
            .mask(Wave(level: p, phase: t * 4, amp: 16 * (1 - p)))
            .overlay(art.card.mask(Wave(level: p, phase: t * 4 + 1, amp: 16 * (1 - p))).blur(radius: 6).opacity(0.5 * (1 - p)))
    }
}

private struct Wave: Shape {
    var level: Double
    var phase: Double
    var amp: Double

    func path(in r: CGRect) -> Path {
        var path = Path()
        let front = r.maxX - r.width * level
        path.move(to: CGPoint(x: r.maxX, y: r.minY))
        for y in stride(from: r.minY, through: r.maxY, by: 4) {
            path.addLine(to: CGPoint(x: front + sin(y / 22 + phase) * amp, y: y))
        }
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.closeSubpath()
        return path
    }
}

/// Arrives folded in half and tilted, then unfolds flat.
private struct PaperFold: View {
    let art: Art
    let p: Double

    var body: some View {
        let q = 1 - p
        ZStack {
            art.card.mask(HalfMask(trailing: true))
            art.card.mask(HalfMask(trailing: false))
                .brightness(-0.35 * q)
                .rotation3DEffect(.degrees(180 * q), axis: (x: 0, y: 1, z: 0), anchor: .center, perspective: 0.5)
        }
        .scaleEffect(0.35 + 0.65 * p)
        .rotationEffect(.degrees(-25 * q))
        .opacity(min(1, p * 3))
    }
}

private struct HalfMask: View {
    let trailing: Bool

    var body: some View {
        GeometryReader { g in
            Rectangle()
                .frame(width: g.size.width / 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: trailing ? .trailing : .leading)
        }
    }
}

/// Starts as big blocks that get finer as bytes arrive, like a slow download.
private struct Pixelate: View {
    let art: Art
    let p: Double

    var body: some View {
        let levels = [16, 8, 4, 2, 1]                 // block size, in grid cells
        let k = levels[min(Int(p * 5), 4)]
        ZStack {
            Canvas { ctx, size in
                let n = Art.n / k
                let cw = size.width / CGFloat(n), ch = size.height / CGFloat(n)
                for y in 0..<n {
                    for x in 0..<n {
                        ctx.fill(Path(CGRect(x: CGFloat(x) * cw, y: CGFloat(y) * ch, width: cw + 0.5, height: ch + 0.5)),
                                 with: .color(art.color(x * k + k / 2, y * k + k / 2)))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            art.card.opacity(max(0, (p - 0.9) / 0.1))
        }
        .opacity(min(1, p * 4))
    }
}

/// A glowing ring opens and the photo comes out of it.
private struct Portal: View {
    let art: Art
    let p: Double
    let t: Double
    let size: CGSize

    var body: some View {
        let open = min(1, p * 4)                      // ring opens in the first quarter
        let reveal = max(0, (p - 0.15) / 0.85)
        let d = max(size.width, size.height)
        ZStack {
            art.card
                .clipShape(Circle().scale(reveal * 2))
                .scaleEffect(0.6 + 0.4 * reveal)
            Circle()
                .strokeBorder(AngularGradient(colors: [.cyan, .purple, .pink, .cyan], center: .center,
                                              angle: .degrees(t * 240)), lineWidth: 6)
                .frame(width: d * (0.3 + 0.9 * reveal) * open, height: d * (0.3 + 0.9 * reveal) * open)
                .blur(radius: 1.5)
                .opacity(1 - reveal * 0.9)
        }
    }
}
