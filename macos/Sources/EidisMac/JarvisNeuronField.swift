import AppKit
import MetalKit
import simd
import IOKit.ps
import SwiftUI

/// EIDIS 뉴런 세포 (2026-12-01).
/// 금빛 코어 영상 대신 뇌 모양으로 떠 있는 세포들. 보드(날씨·주식·일정…)를 열면 같은 세포들이
/// 그 보드의 테두리와 실제 값(기온, 지수, 일정 수)을 그 자리에서 그려 만들고, 그 위로 실제 보드가 나타난다.
/// 닫으면 세포는 다시 뇌로 돌아간다.
///
/// 상시 실행 원칙: 세포 움직임·밝기 계산과 그리기를 모두 GPU(Metal)에서 한다 — CPU는 프레임마다 버퍼 몇 개만 넘긴다.
/// 창이 안 보이거나 화면이 꺼지면 멈추고, 조용할 때는 15fps, 배터리일 때는 세포 수와 프레임을 줄인다.
/// (SwiftUI Canvas로 그리던 첫 버전은 상시 화면에서 CPU 9~12%를 썼다.)
/// 끄려면: defaults write dev.dechive.eidis eidis.neuron.enabled -bool false (예전 금빛 코어로 돌아간다)
enum JarvisNeuron {
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: "eidis.neuron.enabled") as? Bool ?? true
    }
    /// 보드가 세포로 만들어진 뒤 실제 보드가 나타나기까지 (초)
    static let assembleSeconds = 1.15
}

/// 세포가 만들 보드. rect는 뉴런 필드 좌표계.
struct JarvisNeuronTarget: Equatable {
    /// "보드|값" — 값이 바뀌면(날씨 자료 도착 등) 세포가 새 값으로 다시 모인다. 보드 공개 여부는 kind로만 정한다.
    var key: String
    var kind: String { String(key.split(separator: "|").first ?? Substring(key)) }
    var rect: CGRect
    var headline: String
    var lines: [String]
}

/// 창이 실제로 보이는지 · 화면이 켜져 있는지 · 전원이 연결됐는지.
@MainActor final class JarvisNeuronEnvironment: ObservableObject {
    static let shared = JarvisNeuronEnvironment()
    @Published private(set) var visible = true
    @Published private(set) var onPower = true
    private var screensAsleep = false
    private var observers: [NSObjectProtocol] = []
    private var powerTimer: Timer?

    private init() {
        let center = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensAsleep = true; self?.refresh() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensAsleep = false; self?.refresh() }
        })
        powerTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPower() }
        }
        refreshPower()
        refresh()
    }

    private func refresh() {
        let appVisible = NSApp.occlusionState.contains(.visible)
        let anyWindow = NSApp.windows.contains { $0.isVisible && $0.occlusionState.contains(.visible) }
        let now = appVisible && anyWindow && !screensAsleep
        if now != visible { visible = now }
    }

    private func refreshPower() {
        let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let type = info.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let ac = type == nil || type == kIOPMACPowerKey
        if ac != onPower { onPower = ac }
    }
}

/// 뇌 모양 · 보드 모양 점 만들기 (CPU, 바뀔 때 한 번만)
enum JarvisNeuronShapes {
    /// 옆에서 본 뇌: 대뇌(큰 타원, 주름) + 소뇌(뒤 아래 작은 타원) + 뇌줄기.
    static func brainPoint(_ rng: inout SystemRandomNumberGenerator) -> CGPoint {
        let roll = Double.random(in: 0...1, using: &rng)
        let angle = CGFloat.random(in: 0...(2 * .pi), using: &rng)
        // 겉쪽에 더 많이 (주름진 피질 느낌)
        let r = pow(CGFloat.random(in: 0...1, using: &rng), 0.35)
        if roll < 0.82 {
            let fold = 1 + 0.045 * sin(angle * 11) + 0.03 * sin(angle * 23)
            return CGPoint(x: cos(angle) * r * fold * 0.95, y: -0.08 + sin(angle) * r * fold * 0.68)
        } else if roll < 0.95 {
            return CGPoint(x: 0.42 + cos(angle) * r * 0.30, y: 0.50 + sin(angle) * r * 0.17)
        } else {
            return CGPoint(x: 0.12 + CGFloat.random(in: -0.06...0.06, using: &rng),
                           y: CGFloat.random(in: 0.45...0.92, using: &rng))
        }
    }

    /// 보드 모양을 화면 밖 비트맵에 그려 보고, 선·글자가 있는 픽셀 좌표를 세포 자리로 쓴다.
    static func sample(_ t: JarvisNeuronTarget) -> [CGPoint] {
        let scale: CGFloat = 0.5
        let w = max(40, Int(t.rect.width * scale)), h = max(40, Int(t.rect.height * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return [] }
        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let W = CGFloat(w), H = CGFloat(h)
        NSColor.white.setStroke()
        let frame = NSBezierPath(roundedRect: NSRect(x: 4, y: 4, width: W - 8, height: H - 8), xRadius: 14, yRadius: 14)
        frame.lineWidth = 3
        frame.stroke()
        let headSize = min(H * 0.24, W * 0.16)
        let head = NSAttributedString(string: t.headline, attributes: [
            .font: NSFont.systemFont(ofSize: headSize, weight: .heavy), .foregroundColor: NSColor.white])
        head.draw(at: NSPoint(x: W * 0.08, y: H * 0.12))
        let lineSize = max(9, headSize * 0.30)
        for (i, line) in t.lines.prefix(4).enumerated() {
            let y = H * 0.12 + headSize * 1.35 + CGFloat(i) * lineSize * 1.9
            guard y < H - lineSize * 2 else { break }
            NSAttributedString(string: line, attributes: [
                .font: NSFont.systemFont(ofSize: lineSize, weight: .bold), .foregroundColor: NSColor.white])
                .draw(at: NSPoint(x: W * 0.08, y: y))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = ctx.data else { return [] }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h)
        var points: [CGPoint] = []
        let step = 2
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) where px[y * w + x] > 110 {
                // 뒤집은 좌표계로 그렸으므로 메모리의 행 번호가 곧 위에서부터의 y
                points.append(CGPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale))
            }
        }
        return points
    }

}

/// GPU에 올리는 세포 하나 (Metal 쪽 struct Cell과 배치가 같아야 한다: 48바이트)
struct JarvisNeuronGPUCell {
    var pos: SIMD2<Float>
    var home: SIMD2<Float>        // 뇌 안의 자리 (단위 좌표 -1…1)
    var target: SIMD2<Float>      // 보드에서의 자리 (화면 포인트)
    var phase: Float
    var delay: Float
    var targeted: Float
    var light: Float
    var a: Int32
    var b: Int32
}

struct JarvisNeuronUniforms {
    var waves: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>) = (.zero, .zero, .zero, .zero, .zero)
    var viewSize: SIMD2<Float> = .zero
    var homeCenter: SIMD2<Float> = .zero
    var homeScale: Float = 1
    var time: Float = 0
    var dt: Float = 0.016
    var activity: Float = 0
    var sinceTarget: Float = 0
    var assemble: Float = 1.15
    var igniteAge: Float = 100
    var pixelScale: Float = 2
    var hasTarget: Int32 = 0
    var waveCount: Int32 = 0
    var cellCount: Int32 = 0
    var pad: Int32 = 0
}

private let jarvisNeuronShader = """
#include <metal_stdlib>
using namespace metal;
struct Cell { float2 pos; float2 home; float2 target; float phase; float delay; float targeted; float light; int a; int b; };
struct U {
    float4 waves[5]; float2 viewSize; float2 homeCenter; float homeScale; float time; float dt; float activity;
    float sinceTarget; float assemble; float igniteAge; float pixelScale; int hasTarget; int waveCount; int cellCount; int pad;
};
kernel void stepCells(device Cell *cells [[buffer(0)]], constant U &u [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    if ((int)i >= u.cellCount) return;
    Cell c = cells[i];
    float2 goal; float k;
    if (c.targeted > 0.5) {
        float q = clamp((u.sinceTarget - c.delay) / 0.85, 0.0, 1.0);
        goal = c.target + float2(sin(u.time * 0.8 + c.phase), cos(u.time * 0.7 + c.phase)) * 0.6;
        k = 0.05 + q * 0.17;
    } else {
        float drift = 3.0 + 4.0 * u.activity;
        goal = u.homeCenter + c.home * u.homeScale
             + float2(sin(u.time * 0.5 + c.phase), cos(u.time * 0.43 + c.phase)) * drift;
        k = u.hasTarget != 0 ? 0.02 : 0.045;
    }
    float kk = min(1.0, k * u.dt * 60.0);
    c.pos += (goal - c.pos) * kk;
    float fire = 0.0;
    for (int j = 0; j < u.waveCount; j++) {
        float4 w = u.waves[j];
        float band = abs(distance(c.pos, w.xy) - w.z);
        if (band < 22.0) fire = max(fire, (1.0 - band / 22.0) * w.w);
    }
    float s1 = max(0.0, sin(u.time * 1.3 + c.phase * 3.0));
    float s4 = (s1 * s1) * (s1 * s1);
    float b;
    if (c.targeted > 0.5) {
        b = u.sinceTarget < u.assemble ? 0.95 : max(0.22, 0.95 - (u.sinceTarget - u.assemble) * 1.2);
    } else {
        b = 0.36 + 0.5 * fire + 0.35 * s4 * s4 * s4;
    }
    if (u.igniteAge < 2.2) {
        float d = distance(c.pos, u.homeCenter) / max(1.0, u.homeScale);
        b *= clamp(u.igniteAge * 1.1 - d * 0.9, 0.0, 1.0);
    }
    c.light = min(1.0, b);
    cells[i] = c;
}
struct VOut { float4 position [[position]]; float size [[point_size]]; float4 color; };
float2 ndc(float2 p, float2 view) { return float2(p.x / view.x * 2.0 - 1.0, 1.0 - p.y / view.y * 2.0); }
float4 tint(float b) {
    float3 lo = float3(0.25, 0.45, 0.95), mid = float3(0.40, 0.78, 1.0), hi = float3(0.88, 0.98, 1.0);
    float3 col = b < 0.6 ? mix(lo, mid, b / 0.6) : mix(mid, hi, (b - 0.6) / 0.4);
    return float4(col * (0.45 + 0.55 * b), b);
}
vertex VOut cellVertex(const device Cell *cells [[buffer(0)]], constant U &u [[buffer(1)]], uint vid [[vertex_id]]) {
    Cell c = cells[vid];
    VOut o;
    o.position = float4(ndc(c.pos, u.viewSize), 0, 1);
    o.size = (2.6 + c.light * 3.6) * u.pixelScale;
    o.color = c.light > 0.02 ? tint(c.light) : float4(0);
    return o;
}
fragment float4 cellFragment(VOut in [[stage_in]], float2 pc [[point_coord]]) {
    float r = length(pc - 0.5) * 2.0;
    float core = smoothstep(0.55, 0.25, r);
    float glow = smoothstep(1.0, 0.3, r) * 0.35;
    return in.color * (core + glow);
}
vertex VOut linkVertex(const device Cell *cells [[buffer(0)]], constant U &u [[buffer(1)]], uint vid [[vertex_id]]) {
    uint ci = vid / 4;
    uint end = vid % 4;
    Cell c = cells[ci];
    int other = end < 2 ? c.a : c.b;
    float2 p = (end % 2 == 0) ? c.pos : cells[other].pos;
    float need = end < 2 ? 0.55 : 0.75;
    float a = (u.hasTarget == 0 && c.light > need) ? 0.22 * c.light : 0.0;
    VOut o;
    o.position = float4(ndc(p, u.viewSize), 0, 1);
    o.size = 1;
    o.color = float4(0.35 * a, 0.70 * a, 1.0 * a, a);
    return o;
}
fragment float4 linkFragment(VOut in [[stage_in]]) { return in.color; }
"""

/// MTKView를 그리는 쪽. 프레임마다 CPU는 균일값(uniform)만 채우고 GPU가 세포 수천 개를 옮기고 그린다.
@MainActor final class JarvisNeuronRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let stepPipeline: MTLComputePipelineState
    private let cellPipeline: MTLRenderPipelineState
    private let linkPipeline: MTLRenderPipelineState
    private var cells: MTLBuffer?
    private var count = 0
    private var uniforms = JarvisNeuronUniforms()
    private var waves: [(x: Float, y: Float, born: Double)] = []
    private var lastWave: Double = 0
    private var lastFrame: Double = 0
    private var targetKey: String?
    private var targetSince: Double = 0
    private var igniteAt: Double = -100
    private var pendingTarget: JarvisNeuronTarget??
    private var pendingIgnite = false
    var home: CGRect = .zero
    var activity: Float = 0

    init?(view: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let lib = try device.makeLibrary(source: jarvisNeuronShader, options: nil)
            guard let stepFn = lib.makeFunction(name: "stepCells") else { return nil }
            stepPipeline = try device.makeComputePipelineState(function: stepFn)
            func pipeline(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: v)
                d.fragmentFunction = lib.makeFunction(name: f)
                let a = d.colorAttachments[0]!
                a.pixelFormat = view.colorPixelFormat
                a.isBlendingEnabled = true                 // 더하기 합성 (빛이 겹치면 밝아짐)
                a.sourceRGBBlendFactor = .one; a.destinationRGBBlendFactor = .one
                a.sourceAlphaBlendFactor = .one; a.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            cellPipeline = try pipeline("cellVertex", "cellFragment")
            linkPipeline = try pipeline("linkVertex", "linkFragment")
        } catch {
            NSLog("EIDIS neuron: Metal setup failed: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        super.init()
    }

    func ensure(count newCount: Int) {
        guard newCount != count else { return }
        var rng = SystemRandomNumberGenerator()
        var list: [JarvisNeuronGPUCell] = (0..<newCount).map { _ in
            let p = JarvisNeuronShapes.brainPoint(&rng)
            return JarvisNeuronGPUCell(pos: .zero, home: SIMD2(Float(p.x), Float(p.y)), target: .zero,
                                       phase: .random(in: 0...6.283, using: &rng), delay: .random(in: 0...0.45, using: &rng),
                                       targeted: 0, light: 0, a: 0, b: 0)
        }
        for i in list.indices {   // 가까운 이웃 두 개 (무작위 후보 24개 중)
            var best: [(Int, Float)] = []
            for _ in 0..<24 {
                let j = Int.random(in: 0..<newCount, using: &rng)
                guard j != i else { continue }
                best.append((j, simd_distance(list[i].home, list[j].home)))
            }
            best.sort { $0.1 < $1.1 }
            list[i].a = Int32(best.first?.0 ?? i)
            list[i].b = Int32(best.dropFirst().first?.0 ?? i)
        }
        let s = homeScale, c = homeCenter
        for i in list.indices { list[i].pos = c + list[i].home * s }
        cells = device.makeBuffer(bytes: list, length: MemoryLayout<JarvisNeuronGPUCell>.stride * newCount, options: .storageModeShared)
        count = newCount
        targetKey = nil
    }

    private var homeScale: Float { Float(min(home.width / 2, home.height / 1.6)) }
    private var homeCenter: SIMD2<Float> { SIMD2(Float(home.midX), Float(home.midY)) }

    func setTarget(_ target: JarvisNeuronTarget?) {
        guard target?.key != targetKey else { return }
        pendingTarget = .some(target)
    }

    func ignite() { pendingIgnite = true }

    /// 그리기 직전(GPU가 버퍼를 안 쓰는 때)에 CPU 쪽 변경을 버퍼에 반영한다.
    private func applyPending(now: Double) {
        guard let cells else { return }
        let ptr = cells.contents().bindMemory(to: JarvisNeuronGPUCell.self, capacity: count)
        if pendingIgnite {
            pendingIgnite = false
            igniteAt = now
            let c = homeCenter
            for i in 0..<count { ptr[i].pos = c + SIMD2(Float.random(in: -6...6), Float.random(in: -6...6)) }
        }
        if let change = pendingTarget {
            pendingTarget = nil
            let target = change
            targetKey = target?.key
            targetSince = now
            for i in 0..<count { ptr[i].targeted = 0 }
            if let target {
                var points = JarvisNeuronShapes.sample(target)
                points.shuffle()
                for i in 0..<min(count, points.count) {
                    ptr[i].target = SIMD2(Float(target.rect.minX + points[i].x), Float(target.rect.minY + points[i].y))
                    ptr[i].targeted = 1
                }
            }
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let cells, count > 0, let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else { return }
        let now = Date().timeIntervalSinceReferenceDate
        applyPending(now: now)
        let dt = lastFrame == 0 ? 0.016 : min(0.1, now - lastFrame)
        lastFrame = now
        // 발화 파동: 조용하면 0.9초, 생각 중이면 0.2초마다 하나
        if now - lastWave > 0.9 - 0.7 * Double(activity) {
            lastWave = now
            let ptr = cells.contents().bindMemory(to: JarvisNeuronGPUCell.self, capacity: count)
            let p = ptr[Int.random(in: 0..<count)].pos
            waves.append((p.x, p.y, now))
            if waves.count > 5 { waves.removeFirst() }
        }
        waves.removeAll { now - $0.born > 1.6 }
        var w = [SIMD4<Float>](repeating: .zero, count: 5)
        for (i, wave) in waves.enumerated() {
            let age = Float(now - wave.born)
            w[i] = SIMD4(wave.x, wave.y, age * 260, 1 - age / 1.6)
        }
        uniforms.waves = (w[0], w[1], w[2], w[3], w[4])
        uniforms.waveCount = Int32(waves.count)
        uniforms.viewSize = SIMD2(Float(view.bounds.width), Float(view.bounds.height))
        uniforms.homeCenter = homeCenter
        uniforms.homeScale = homeScale
        uniforms.time = Float(now.truncatingRemainder(dividingBy: 10_000))
        uniforms.dt = Float(dt)
        uniforms.activity = activity
        uniforms.sinceTarget = Float(now - targetSince)
        uniforms.assemble = Float(JarvisNeuron.assembleSeconds)
        uniforms.igniteAge = Float(now - igniteAt)
        uniforms.pixelScale = Float(view.window?.backingScaleFactor ?? 2)
        uniforms.hasTarget = targetKey == nil ? 0 : 1
        uniforms.cellCount = Int32(count)

        if let enc = cmd.makeComputeCommandEncoder() {
            enc.setComputePipelineState(stepPipeline)
            enc.setBuffer(cells, offset: 0, index: 0)
            enc.setBytes(&uniforms, length: MemoryLayout<JarvisNeuronUniforms>.stride, index: 1)
            let width = stepPipeline.threadExecutionWidth
            enc.dispatchThreadgroups(MTLSize(width: (count + width - 1) / width, height: 1, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
            enc.endEncoding()
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        if let enc = cmd.makeRenderCommandEncoder(descriptor: pass) {
            enc.setVertexBuffer(cells, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<JarvisNeuronUniforms>.stride, index: 1)
            if targetKey == nil {
                enc.setRenderPipelineState(linkPipeline)
                enc.drawPrimitives(type: .line, vertexStart: 0, vertexCount: count * 4)
            }
            enc.setRenderPipelineState(cellPipeline)
            enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count)
            enc.endEncoding()
        }
        cmd.present(drawable)
        cmd.commit()
    }
}

/// SwiftUI에 끼우는 Metal 뷰. 프레임 수는 상태에 따라 바꾼다.
struct JarvisNeuronMetalView: NSViewRepresentable {
    let home: CGRect
    let target: JarvisNeuronTarget?
    let activity: CGFloat
    let igniteToken: Int
    let fps: Int
    let paused: Bool
    let count: Int

    final class Coordinator {
        var renderer: JarvisNeuronRenderer?
        var lastIgnite: Int?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero)
        view.device = MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.layer?.isOpaque = false
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.enableSetNeedsDisplay = false
        context.coordinator.renderer = JarvisNeuronRenderer(view: view)
        view.delegate = context.coordinator.renderer
        update(view, context.coordinator)
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) { update(view, context.coordinator) }

    private func update(_ view: MTKView, _ coordinator: Coordinator) {
        guard let renderer = coordinator.renderer else { view.isPaused = true; return }
        renderer.home = home
        renderer.ensure(count: count)
        renderer.activity = Float(activity)
        renderer.setTarget(target)
        if coordinator.lastIgnite != igniteToken {
            coordinator.lastIgnite = igniteToken
            renderer.ignite()
        }
        view.preferredFramesPerSecond = fps
        view.isPaused = paused
    }

    static func dismantleNSView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
    }
}

struct JarvisNeuronField: View {
    /// 세포가 뇌로 떠 있을 자리
    let home: CGRect
    let target: JarvisNeuronTarget?
    /// 0 조용 … 1 생각 중
    let activity: CGFloat
    let igniteToken: Int
    @ObservedObject private var env = JarvisNeuronEnvironment.shared
    /// 보드를 만드는 1.5초 동안만 60fps
    @State private var boosted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 상시 화면 기준: 조용할 때 15fps, 듣기·말하기·생각 중 30fps, 보드가 다 만들어진 뒤에는 거의 정지(4fps).
        // 배터리에서는 절반.
        let base = target != nil ? 4 : (activity > 0.3 ? 30 : 15)
        let fps = boosted ? 60 : (env.onPower ? base : max(4, base / 2))
        JarvisNeuronMetalView(home: home, target: target, activity: activity, igniteToken: igniteToken,
                              fps: fps, paused: !env.visible || reduceMotion, count: env.onPower ? 2600 : 1400)
            .onChange(of: target?.key) { _, _ in
                boosted = true
                DispatchQueue.main.asyncAfter(deadline: .now() + JarvisNeuron.assembleSeconds + 0.5) { boosted = false }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 보드가 열렸을 때 세포가 그릴 내용 (실제 값이 있으면 그 값).
@MainActor enum JarvisNeuronBoards {
    static func target(rect: CGRect, calendar: JarvisMacCalendarStore, weather: JarvisWeatherCenter,
                       stock: JarvisStockBoard, social: String?, briefing: Bool, browser: Bool,
                       live: Bool, vault: Bool, dashboard: Bool) -> JarvisNeuronTarget? {
        if calendar.visible {
            let n = calendar.entries.count
            return .init(key: "calendar|\(n)", rect: rect, headline: "Today",
                         lines: calendar.entries.prefix(3).map { $0.title }.ifEmpty(["\(n) events"]))
        }
        if let social { return .init(key: "social-\(social)", rect: rect, headline: social.uppercased(), lines: ["Insights"]) }
        if weather.visible {
            let t = weather.snapshot?.data.current.temperature_2m.map { "\(Int($0.rounded()))°" } ?? "Weather"
            return .init(key: "weather|\(t)|\(weather.selected.name)", rect: rect, headline: t, lines: [weather.selected.name])
        }
        if stock.visible {
            let lines = stock.indices.prefix(3).map { "\($0.symbol)  \($0.lastPrice)" }
            return .init(key: "stocks|\(lines.first ?? "")", rect: rect, headline: "Markets", lines: lines)
        }
        if briefing { return .init(key: "briefing", rect: rect, headline: "Briefing", lines: []) }
        if browser { return .init(key: "browser", rect: rect, headline: "Web", lines: []) }
        if live { return .init(key: "live", rect: rect, headline: "Live", lines: []) }
        if vault { return .init(key: "vault", rect: rect, headline: "Knowledge", lines: []) }
        if dashboard { return .init(key: "dashboard", rect: rect, headline: "Dashboard", lines: []) }
        return nil
    }
}

private extension Array {
    func ifEmpty(_ fallback: [Element]) -> [Element] { isEmpty ? fallback : self }
}
