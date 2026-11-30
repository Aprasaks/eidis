// DECHIVE Knowledge cover brand stamp (2026-11-29).
//
// The image model kept redrawing the two brand marks differently (font, weight, spacing, broken
// "DECHIV" signature). From now on the model never draws them. This tool stamps the exact pixels
// taken from the approved reference cover onto every new cover, always at the same place.
//
//   swift brand_stamp.swift extract <reference-cover.png> <out-dir>   # one-time: cut the two marks
//   swift brand_stamp.swift stamp   <in.png> <out.png> [brand-dir]     # 1672×941 + both marks
//   swift brand_stamp.swift check   <cover.png> [brand-dir]            # exit 0 only if both marks are exact
//   swift brand_stamp.swift compose <base.png> <out.png> <cover-text.json> [brand-dir]
//        # 2026-11-30: 제목·부제도 이디스가 찍는다. base는 글자 없는 배경. 항상 같은 글꼴·크기·자리.
//   swift brand_stamp.swift textcheck <image.png>   # exit 0 if the title area has lettering (title present)
//   swift brand_stamp.swift blankcheck <image.png>  # exit 0 if the title area is blank (safe base)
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

// MARK: - Title (2026-11-30)
// 기준 표지(reference-cover.png)에서 잰 값: 제목 글자 윗선 y 270 · 393 (줄 간격 123), 왼쪽 x 76,
// 산돌고딕 ExtraBold 약 106px · 부제 Regular 58px, 윗선 y 548. 한 줄 제목이면 부제가 그만큼 올라간다.
struct CoverText: Decodable { let title: [String]; let subtitle: String }
let titleX: CGFloat = 76, titleTop: CGFloat = 270, titlePitch: CGFloat = 123, subtitleGap: CGFloat = 155
let titleMaxWidth: CGFloat = 1080, subtitleMaxWidth: CGFloat = 1080
let titleArea = (x0: 60, x1: 1000, y0: 240, y1: 640)

func lettering(_ img: RGBA) -> Int {   // near-white, unsaturated pixels in the title area
    var n = 0
    for y in titleArea.y0..<titleArea.y1 { for x in titleArea.x0..<titleArea.x1 {
        let i = idx(img, x, y); let r = img.data[i], g = img.data[i + 1], b = img.data[i + 2]
        if min(r, g, b) > 205 && Int(max(r, g, b)) - Int(min(r, g, b)) < 30 { n += 1 }
    } }
    return n
}

func fitted(_ text: String, _ name: String, _ size: CGFloat, _ maxWidth: CGFloat) -> (CTLine, CGRect) {
    var s = size
    while true {
        let font = NSFont(name: name, size: s) ?? NSFont.boldSystemFont(ofSize: s)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor.white]))
        let r = CTLineGetImageBounds(line, nil)
        if r.width <= maxWidth || s <= size * 0.75 { return (line, r) }
        s -= 2
    }
}

func compose(_ base: String, _ output: String, _ textPath: String, _ dir: String) {
    guard let data = FileManager.default.contents(atPath: textPath),
          let text = try? JSONDecoder().decode(CoverText.self, from: data),
          (1...2).contains(text.title.count), text.title.allSatisfy({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }),
          !text.subtitle.trimmingCharacters(in: .whitespaces).isEmpty else {
        print("COMPOSE fail: cover-text.json needs title (1-2 lines) and subtitle"); exit(1) }
    guard let img = NSImage(contentsOfFile: base), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("cannot read \(base)") }
    var cover = draw(cg, w: canvas.w, h: canvas.h, fill: true)
    guard lettering(cover) < 1500 else { print("COMPOSE fail: base already has lettering in the title area"); exit(1) }
    // 제목 뒤를 부드럽게 어둡게 (왼쪽 최대 40%, x 650→1250에서 0으로)
    for y in 200..<720 { for x in 0..<1250 {
        let fx = x < 650 ? 1.0 : 1 - Double(x - 650) / 600
        let fy = min(1, Double(min(y - 200, 720 - y)) / 80)
        let k = 1 - 0.40 * fx * fy
        let i = idx(cover, x, y); for c in 0..<3 { cover.data[i + c] = UInt8(Double(cover.data[i + c]) * k) }
    } }
    cover.data.withUnsafeMutableBytes { raw in
        let ctx = CGContext(data: raw.baseAddress, width: canvas.w, height: canvas.h, bitsPerComponent: 8, bytesPerRow: canvas.w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 14, color: NSColor.black.withAlphaComponent(0.55).cgColor)
        func put(_ line: CTLine, _ r: CGRect, top: CGFloat) {   // top = 글자 윗선 (위에서부터)
            ctx.textPosition = CGPoint(x: titleX - r.minX, y: CGFloat(canvas.h) - top - r.maxY)
            CTLineDraw(line, ctx)
        }
        for (n, t) in text.title.enumerated() {
            let (line, r) = fitted(t, "AppleSDGothicNeo-ExtraBold", 106, titleMaxWidth)
            put(line, r, top: titleTop + titlePitch * CGFloat(n))
        }
        let sub = CTLineCreateWithAttributedString(NSAttributedString(string: text.subtitle, attributes: [
            .font: NSFont(name: "AppleSDGothicNeo-Regular", size: 58)!, .foregroundColor: NSColor(white: 0.93, alpha: 1)]))
        let (subLine, subRect) = CTLineGetImageBounds(sub, nil).width <= subtitleMaxWidth ? (sub, CTLineGetImageBounds(sub, nil))
            : fitted(text.subtitle, "AppleSDGothicNeo-Regular", 58, subtitleMaxWidth)
        put(subLine, subRect, top: titleTop + titlePitch * CGFloat(text.title.count - 1) + subtitleGap)
    }
    let tmp = output + ".title.png"; save(cover, tmp)
    stamp(tmp, output, dir); try? FileManager.default.removeItem(atPath: tmp)
    print("COMPOSED \(output)")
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
case "compose" where a.count >= 5: compose(a[2], a[3], a[4], brandDir(a, 5))
case "textcheck" where a.count >= 3: let n = lettering(load(a[2])); print("TEXT_CHECK \(n)"); exit(n >= 3000 ? 0 : 1)
case "blankcheck" where a.count >= 3: let n = lettering(load(a[2])); print("BLANK_CHECK \(n)"); exit(n < 1500 ? 0 : 1)
default: print("usage: brand_stamp.swift extract|stamp|check …"); exit(2)
}
