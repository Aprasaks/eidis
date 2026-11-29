import SwiftUI

/// 위키 지식 지도를 세포·신경처럼 그린다 (2026-11-29, DECHIVE가 고른 시안 graph-neural.html).
/// - 글 = 세포: 천천히 일렁이는 막, 밝은 핵과 작은 소기관, 은은한 빛, 둘레의 가는 수상돌기
/// - 연결 = 휘어진 신경 다발: 양쪽 세포 색이 섞이고, 가끔 작은 신호가 흐른다 (최대 3개)
/// - 다음 주제 = 반투명 점선 막이 천천히 맥동하는 "자라날 세포"
/// 움직임은 잔잔하게 유지한다 (대시보드 파편 효과처럼 산만해지지 않게).
enum JarvisWikiNeuralRenderer {
    typealias Sim = JarvisWikiGraphSim

    static func draw(_ ctx: inout GraphicsContext, size: CGSize, sim: Sim, compact: Bool, selected sel: Int?) {
        let t = sim.time
        let pts = sim.nodes.indices.map { sim.screen($0, size: size) }
        let lit = sel.map { sim.neighbors(of: $0) } ?? []
        func dim(_ i: Int) -> Bool { sel != nil && i != sel && !lit.contains(i) }
        func radius(_ i: Int) -> CGFloat { sim.radius(sim.nodes[i], compact: compact) * sim.zoom * (i == sel ? 1.12 : 1) }

        // 배경: 가운데가 아주 조금 밝은 어둠
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(colors: [Color(red: 0.05, green: 0.047, blue: 0.08), Color(red: 0.012, green: 0.012, blue: 0.02)]),
            center: CGPoint(x: size.width / 2, y: size.height / 2), startRadius: 0, endRadius: max(size.width, size.height) * 0.7))

        // 신경 (빛이 겹치면 밝아지게)
        var glow = ctx
        glow.blendMode = .plusLighter
        for (k, edge) in sim.edges.enumerated() {
            let (a, b, dashed) = edge
            let on = sel != nil && (a == sel || b == sel)
            let path = nerve(pts[a], pts[b], bend: sim.bends[k], sway: sin(t * 0.5 + sim.sways[k]) * 5)
            if dashed {
                glow.stroke(path, with: .color(JarvisWikiPalette.gold.opacity(on ? 0.6 : (sel != nil ? 0.08 : 0.3))),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 6]))
                continue
            }
            let boost: Double = sel == nil ? 1 : (on ? 1.6 : 0.25)
            let ca = color(sim.nodes[a]), cb = color(sim.nodes[b])
            for (width, opacity) in [(5.0, 0.035), (2.2, 0.09), (0.9, 0.32)] {
                glow.stroke(path, with: .linearGradient(Gradient(colors: [ca.opacity(min(1, opacity * boost)), cb.opacity(min(1, opacity * boost))]),
                                                        startPoint: pts[a], endPoint: pts[b]),
                            lineWidth: width)
            }
        }
        // 신호
        for pulse in sim.pulses where pulse.edge < sim.edges.count {
            let (a, b, _) = sim.edges[pulse.edge]
            let s = pulse.forward ? pulse.s : 1 - pulse.s
            let p = point(on: pts[a], pts[b], bend: sim.bends[pulse.edge], sway: sin(t * 0.5 + sim.sways[pulse.edge]) * 5, s: s)
            let c = color(sim.nodes[pulse.forward ? b : a])
            let fade = sin(Double(pulse.s) * .pi)
            glow.fill(Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)), with: .radialGradient(
                Gradient(stops: [.init(color: .white.opacity(0.85 * fade), location: 0),
                                 .init(color: c.opacity(0.5 * fade), location: 0.35),
                                 .init(color: c.opacity(0), location: 1)]),
                center: p, startRadius: 0, endRadius: 9))
        }

        // 세포
        for i in sim.nodes.indices {
            let n = sim.nodes[i], q = pts[i], r = radius(i), a = dim(i) ? 0.18 : 1.0
            let c = color(n)
            if n.next {
                let pr = r * (1 + 0.06 * sin(t * 1.2 + n.organic.phases[0]))
                let m = membrane(q, pr, n.organic, t)
                ctx.fill(m, with: .radialGradient(Gradient(colors: [c.opacity(0.16 * a), c.opacity(0.02 * a)]),
                                                  center: q, startRadius: 0, endRadius: pr * 1.2))
                ctx.stroke(m, with: .color(c.opacity(0.55 * a)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                continue
            }
            // 수상돌기
            for k in 0..<7 {
                let ang = n.organic.phases[k % 6] + Double(k) * 0.9 + sin(t * 0.25 + Double(k)) * 0.06
                let len = r * (1.8 + CGFloat(k % 3) * 0.55)
                let base = CGPoint(x: q.x + cos(ang) * r * 0.95, y: q.y + sin(ang) * r * 0.95)
                let mid = CGPoint(x: q.x + cos(ang + 0.12) * len * 0.7, y: q.y + sin(ang + 0.12) * len * 0.7)
                var trunk = Path(); trunk.move(to: base); trunk.addLine(to: mid)
                ctx.stroke(trunk, with: .color(c.opacity((dim(i) ? 0.04 : 0.26))), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                for fork in [-0.32, 0.28] {
                    var twig = Path(); twig.move(to: mid)
                    twig.addQuadCurve(to: CGPoint(x: q.x + cos(ang + fork) * len * 1.08, y: q.y + sin(ang + fork) * len * 1.08),
                                      control: CGPoint(x: q.x + cos(ang + fork * 0.5) * len * 0.9, y: q.y + sin(ang + fork * 0.5) * len * 0.9))
                    ctx.stroke(twig, with: .color(c.opacity((dim(i) ? 0.03 : 0.16))), style: StrokeStyle(lineWidth: 0.6, lineCap: .round))
                }
            }
            // 세포질 빛
            glow.fill(Path(ellipseIn: CGRect(x: q.x - r * 2.6, y: q.y - r * 2.6, width: r * 5.2, height: r * 5.2)), with: .radialGradient(
                Gradient(colors: [c.opacity(0.16 * a), c.opacity(0)]), center: q, startRadius: r * 0.6, endRadius: r * 2.6))
            // 막 + 몸체
            let m = membrane(q, r, n.organic, t)
            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: c.opacity(0.8 * a), radius: i == sel ? 14 : 8))
                layer.fill(m, with: .radialGradient(
                    Gradient(stops: [.init(color: lighter(c).opacity(0.95 * a), location: 0),
                                     .init(color: c.opacity(0.75 * a), location: 0.55),
                                     .init(color: c.opacity(0.12 * a), location: 1)]),
                    center: CGPoint(x: q.x - r * 0.25, y: q.y - r * 0.3), startRadius: r * 0.1, endRadius: r * 1.15))
            }
            ctx.stroke(m, with: .color(.white.opacity(0.18 * a)), lineWidth: 0.7)
            // 핵과 소기관
            let nc = CGPoint(x: q.x + n.organic.nucleus.x * r, y: q.y + n.organic.nucleus.y * r)
            ctx.fill(Path(ellipseIn: CGRect(x: nc.x - r * 0.28, y: nc.y - r * 0.22, width: r * 0.56, height: r * 0.44)),
                     with: .color(Color(red: 1, green: 0.98, blue: 0.94).opacity(0.55 * a)))
            for o in n.organic.organelles {
                let oa = o.angle + t * 0.1, od = r * o.dist, rr = max(0.8, r * 0.07)
                ctx.fill(Path(ellipseIn: CGRect(x: q.x + cos(oa) * od - rr, y: q.y + sin(oa) * od - rr, width: rr * 2, height: rr * 2)),
                         with: .color(.white.opacity(0.25 * a)))
            }
        }

        // 이름표
        for i in sim.nodes.indices {
            let n = sim.nodes[i], r = radius(i)
            let label = Text(n.label)
                .font(.system(size: (compact ? 11 : 12) * min(1.3, max(0.85, sim.zoom)), weight: i == sel ? .semibold : .regular))
                .foregroundColor(n.next ? JarvisWikiPalette.gold.opacity(dim(i) ? 0.2 : 0.85) : Color.white.opacity(dim(i) ? 0.18 : 0.88))
            ctx.draw(label, at: CGPoint(x: pts[i].x, y: pts[i].y + r * 1.9 + 10))
        }
    }

    // MARK: Shapes

    private static func color(_ n: Sim.Node) -> Color { n.next ? JarvisWikiPalette.gold : JarvisWikiPalette.color(n.domain) }

    private static func lighter(_ c: Color) -> Color {
        let ns = NSColor(c).usingColorSpace(.sRGB) ?? .white
        return Color(red: min(1, ns.redComponent + 0.31), green: min(1, ns.greenComponent + 0.31), blue: min(1, ns.blueComponent + 0.31))
    }

    /// 몇 개의 사인파를 겹쳐 천천히 일렁이는 세포막
    private static func membrane(_ c: CGPoint, _ r: CGFloat, _ o: Sim.Organic, _ t: Double) -> Path {
        var path = Path()
        for s in 0...48 {
            let th = Double(s) / 48 * 2 * .pi
            var k = 1.0
            for h in 0..<6 { k += o.amps[h] * sin(Double(h + 2) * th + o.phases[h] + t * (0.35 + Double(h) * 0.12)) }
            let p = CGPoint(x: c.x + cos(th) * r * k, y: c.y + sin(th) * r * k)
            s == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }

    private static func control(_ a: CGPoint, _ b: CGPoint, bend: CGFloat, sway: Double) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y, d = max(1, hypot(dx, dy))
        let off = bend * d + sway
        return CGPoint(x: (a.x + b.x) / 2 - dy / d * off, y: (a.y + b.y) / 2 + dx / d * off)
    }

    private static func nerve(_ a: CGPoint, _ b: CGPoint, bend: CGFloat, sway: Double) -> Path {
        var p = Path(); p.move(to: a); p.addQuadCurve(to: b, control: control(a, b, bend: bend, sway: sway)); return p
    }

    private static func point(on a: CGPoint, _ b: CGPoint, bend: CGFloat, sway: Double, s: CGFloat) -> CGPoint {
        let c = control(a, b, bend: bend, sway: sway), u = 1 - s
        return CGPoint(x: u * u * a.x + 2 * u * s * c.x + s * s * b.x, y: u * u * a.y + 2 * u * s * c.y + s * s * b.y)
    }
}
