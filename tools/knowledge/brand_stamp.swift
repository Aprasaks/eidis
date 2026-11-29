// DECHIVE Knowledge cover brand stamp (2026-11-29).
//
// The image model kept redrawing the two brand marks differently (font, weight, spacing, broken
// "DECHIV" signature). From now on the model never draws them. This tool stamps the exact pixels
// taken from the approved reference cover onto every new cover, always at the same place.
//
//   swift brand_stamp.swift extract <reference-cover.png> <out-dir>   # one-time: cut the two marks
//   swift brand_stamp.swift stamp   <in.png> <out.png> [brand-dir]     # 1672×941 + both marks
//   swift brand_stamp.swift check   <cover.png> [brand-dir]            # exit 0 only if both marks are exact
import AppKit
import Foundation

let canvas = (w: 1672, h: 941)
// Fixed positions on the 1672×941 cover (from the reference cover, pixels).
struct Mark { let name: String; let x: Int; let y: Int; let w: Int; let h: Int }
let marks = [Mark(name: "brand-top", x: 38, y: 60, w: 534, h: 54),          // ▎DECHIVE KNOWLEDGE
             Mark(name: "brand-signature", x: 1466, y: 824, w: 170, h: 78)]  // DECHIVE (handwritten)

struct RGBA { var data: [UInt8]; let w: Int; let h: Int }

func load(_ path: String) -> RGBA {
    guard let img = NSImage(contentsOfFile: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        fatalError("cannot read \(path)") }
    return draw(cg, w: cg.width, h: cg.height)
}
func draw(_ cg: CGImage, w: Int, h: Int, fill: Bool = false) -> RGBA {
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    if fill { // aspect-fill into w×h (centre crop) when a generated cover has another size
        let s = max(Double(w) / Double(cg.width), Double(h) / Double(cg.height))
        let dw = Double(cg.width) * s, dh = Double(cg.height) * s
        ctx.draw(cg, in: CGRect(x: (Double(w) - dw) / 2, y: (Double(h) - dh) / 2, width: dw, height: dh))
    } else { ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h)) }
    return RGBA(data: buf, w: w, h: h)
}
func save(_ img: RGBA, _ path: String) {
    var buf = img.data
    let ctx = CGContext(data: &buf, width: img.w, height: img.h, bitsPerComponent: 8, bytesPerRow: img.w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
// CoreGraphics bitmaps are bottom-up in memory only when drawn that way; we always index (x, y) from the top.
func idx(_ img: RGBA, _ x: Int, _ y: Int) -> Int { (y * img.w + x) * 4 }
func smooth(_ e0: Double, _ e1: Double, _ v: Double) -> Double { let t = min(1, max(0, (v - e0) / (e1 - e0))); return t * t * (3 - 2 * t) }

func extract(_ ref: String, _ out: String) {
    let src = load(ref)
    precondition(src.w == canvas.w && src.h == canvas.h, "reference must be 1672×941")
    try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
    for m in marks {
        var layer = RGBA(data: [UInt8](repeating: 0, count: m.w * m.h * 4), w: m.w, h: m.h)
        for y in 0..<m.h { for x in 0..<m.w {
            let i = idx(src, m.x + x, m.y + y)
            let r = Double(src.data[i]) / 255, g = Double(src.data[i + 1]) / 255, b = Double(src.data[i + 2]) / 255
            let lum = 0.2126 * r + 0.7152 * g + 0.0722 * b, sat = max(r, g, b) - min(r, g, b)
            var a = 0.0, c = (1.0, 1.0, 1.0)
            if b - max(r, g) > 0.15 && b > 0.45 { a = 1; c = (r, g, b) }                 // the blue bar
            else if sat < 0.2 { a = smooth(0.36, 0.82, lum) }                             // white lettering only
            if a < 0.12 { a = 0 }
            let o = idx(layer, x, y)
            layer.data[o] = UInt8(c.0 * a * 255); layer.data[o + 1] = UInt8(c.1 * a * 255)
            layer.data[o + 2] = UInt8(c.2 * a * 255); layer.data[o + 3] = UInt8(a * 255)
        } }
        save(layer, out + "/" + m.name + ".png")
        print("EXTRACTED \(m.name) \(m.w)x\(m.h) at (\(m.x),\(m.y))")
    }
}

func brandDir(_ args: [String], _ i: Int) -> String {
    args.count > i ? args[i] : (URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path + "/brand")
}

func stamp(_ input: String, _ output: String, _ dir: String) {
    guard let img = NSImage(contentsOfFile: input), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("cannot read \(input)") }
    var cover = draw(cg, w: canvas.w, h: canvas.h, fill: true)
    for m in marks {
        let layer = load(dir + "/" + m.name + ".png")
        // Soft darkening behind the mark so it stays readable on any background (max 35%).
        let pad = 26
        for y in max(0, m.y - pad)..<min(canvas.h, m.y + m.h + pad) { for x in max(0, m.x - pad)..<min(canvas.w, m.x + m.w + pad) {
            let dx = Double(max(m.x - x, 0, x - (m.x + m.w))), dy = Double(max(m.y - y, 0, y - (m.y + m.h)))
            let k = 1 - 0.35 * (1 - min(1, (dx * dx + dy * dy).squareRoot() / Double(pad)))
            let i = idx(cover, x, y); for c in 0..<3 { cover.data[i + c] = UInt8(Double(cover.data[i + c]) * k) }
        } }
        for y in 0..<m.h { for x in 0..<m.w {            // premultiplied "source over"
            let s = idx(layer, x, y), d = idx(cover, m.x + x, m.y + y), a = Double(layer.data[s + 3]) / 255
            for c in 0..<3 { cover.data[d + c] = UInt8(min(255, Double(layer.data[s + c]) + Double(cover.data[d + c]) * (1 - a))) }
            cover.data[d + 3] = 255
        } }
    }
    save(cover, output)
    print("STAMPED \(output) 1672x941")
}

func check(_ path: String, _ dir: String) -> Bool {
    let cover = load(path)
    guard cover.w == canvas.w && cover.h == canvas.h else { print("BRAND_CHECK fail: size \(cover.w)x\(cover.h)"); return false }
    var ok = true
    for m in marks {
        let layer = load(dir + "/" + m.name + ".png")
        var solid = 0, match = 0
        for y in 0..<m.h { for x in 0..<m.w {
            let s = idx(layer, x, y); guard layer.data[s + 3] > 240 else { continue }
            solid += 1
            let d = idx(cover, m.x + x, m.y + y)
            if (0..<3).allSatisfy({ abs(Int(cover.data[d + $0]) - Int(layer.data[s + $0])) <= 6 }) { match += 1 }
        } }
        let ratio = solid == 0 ? 0 : Double(match) / Double(solid)
        print(String(format: "BRAND_CHECK %@ %.3f", m.name, ratio))
        if ratio < 0.98 { ok = false }
    }
    print(ok ? "BRAND_CHECK pass" : "BRAND_CHECK fail")
    return ok
}

let a = CommandLine.arguments
switch a.count > 1 ? a[1] : "" {
case "extract" where a.count >= 4: extract(a[2], a[3])
case "stamp" where a.count >= 4: stamp(a[2], a[3], brandDir(a, 4))
case "check" where a.count >= 3: exit(check(a[2], brandDir(a, 3)) ? 0 : 1)
default: print("usage: brand_stamp.swift extract|stamp|check …"); exit(2)
}
