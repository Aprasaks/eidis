import AppKit
import Foundation

/// 작업실 라이브 (2026-12-05 DECHIVE: "새벽에 책 읽다가 이디스 화면을 보면 실시간으로 움직이고 작업하는 걸 보고 싶어").
/// - claude -p를 stream-json으로 돌려 동작 하나하나(읽기·쓰기·실행·원문 읽기)를 파일에 한 줄씩 남기고, 작업실이 그 끝을 읽는다.
///   레터(run-daily.sh)·AI Update처럼 끝난 글만 받던 곳은 래퍼(claude-live)를 거친다: 인자는 그대로, 마지막 글은 예전처럼 stdout으로.
/// - 만들어지는 결과물(그림·초안)은 작은 썸네일(data URL)로 보낸다. 같은 파일은 다시 줄이지 않는다.
@MainActor
enum EidisLive {
    nonisolated static let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/bin")
    nonisolated static var wrapper: URL { bin.appendingPathComponent("claude-live") }

    /// 래퍼: EIDIS_REAL_CLAUDE를 같은 인자로 돌리되 --output-format만 stream-json으로 바꾼다.
    /// 흐름은 EIDIS_STREAM 파일에 한 줄씩, 마지막 결과 글만 stdout으로 (--output-format text와 같은 모양).
    static func installWrapper() {
        let script = #"""
        #!/bin/bash
        # EIDIS claude-live (EidisLive.swift가 쓴다 · 손으로 고치지 말 것)
        real="${EIDIS_REAL_CLAUDE:-claude}"; stream="${EIDIS_STREAM:-/dev/null}"
        args=(); skip=0
        for a in "$@"; do
          if [ "$skip" = 1 ]; then skip=0; continue; fi
          if [ "$a" = "--output-format" ]; then skip=1; continue; fi
          args+=("$a")
        done
        "$real" "${args[@]}" --output-format stream-json --verbose | /usr/bin/python3 -u -c '
        import json, sys
        out = open(sys.argv[1], "a", buffering=1)
        final = ""
        for line in sys.stdin:
            out.write(line)
            try:
                e = json.loads(line)
            except ValueError:
                continue
            if isinstance(e, dict) and e.get("type") == "result":
                final = e.get("result") or ""
        sys.stdout.write(final)
        ' "$stream"
        exit "${PIPESTATUS[0]}"
        """#
        let fm = FileManager.default
        try? fm.createDirectory(at: bin, withIntermediateDirectories: true)
        if (try? String(contentsOf: wrapper, encoding: .utf8)) != script {
            try? script.write(to: wrapper, atomically: true, encoding: .utf8)
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
    }

    // MARK: 동작 줄

    /// stream-json 한 줄 → 사람 말 한 줄 (없는 말은 만들지 않는다)
    nonisolated static func humanize(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let e = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = e["type"] as? String else { return nil }
        switch type {
        case "assistant":
            let content = ((e["message"] as? [String: Any])?["content"] as? [[String: Any]]) ?? []
            var parts: [String] = []
            for block in content {
                if let name = block["name"] as? String {
                    parts.append(tool(name, block["input"] as? [String: Any] ?? [:]))
                } else if let text = block["text"] as? String {
                    let t = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { parts.append("💬 " + String(t.prefix(90))) }
                }
            }
            return parts.isEmpty ? nil : parts.joined(separator: "  ")
        case "result":
            return (e["is_error"] as? Bool) == true ? "✗ 끝 · 오류" : "✓ 끝"
        default:
            return nil
        }
    }

    nonisolated static func tool(_ name: String, _ input: [String: Any]) -> String {
        let file = (input["file_path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
        switch name {
        case "Read": return "📖 읽기 · " + file
        case "Write": return "✍️ 쓰기 · " + file
        case "Edit", "MultiEdit": return "✏️ 고치기 · " + file
        case "Bash":
            let cmd = (input["command"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
            let short = cmd.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
            return "▶ 실행 · " + String(short.prefix(70))
        case "WebFetch":
            let host = (input["url"] as? String).flatMap { URL(string: $0)?.host } ?? ""
            return "🌐 원문 읽기 · " + host
        case "WebSearch": return "🔎 찾기 · " + String((input["query"] as? String ?? "").prefix(50))
        case "Glob", "Grep": return "🔍 찾기 · " + String((input["pattern"] as? String ?? "").prefix(40))
        case "TodoWrite": return "📝 할 일 정리"
        default: return "🔧 " + name
        }
    }

    /// 흐름 파일 끝부분 → 사람 말 몇 줄 (오래된 것 → 새 것)
    nonisolated static func tail(_ url: URL, limit: Int = 7) -> [String] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > 200_000 ? size - 200_000 : 0
        try? h.seek(toOffset: start)
        let text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
        return Array(text.split(separator: "\n").compactMap { humanize(String($0)) }.suffix(limit))
    }

    // MARK: 결과물 썸네일

    private static var thumbs: [String: (Date, String)] = [:]

    /// 그림 → 작은 JPEG data URL (긴 변 maxSide). 같은 파일·같은 수정 시각이면 다시 줄이지 않는다.
    static func thumb(_ url: URL, maxSide: CGFloat = 300) -> String? {
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        if let hit = thumbs[url.path], hit.0 == mtime { return hit.1 }
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = NSSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return nil }
        let out = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        if thumbs.count > 80 { thumbs.removeAll() }
        thumbs[url.path] = (mtime, out)
        return out
    }

    nonisolated static let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp"]

    /// 폴더 안(바로 아래만)의 그림을 순서대로 (slide-01, slide-02 … 처럼 이름순), 최대 limit장
    static func images(in dir: URL, limit: Int = 8) -> [[String: String]] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { imageExts.contains(($0 as NSString).pathExtension.lowercased()) && !$0.hasPrefix(".") }
            .sorted()
        return names.prefix(limit).compactMap { name in
            thumb(dir.appendingPathComponent(name)).map { ["img": $0, "label": (name as NSString).deletingPathExtension] }
        }
    }

    /// 마크다운 초안의 제목과 첫 문단 한 줄
    nonisolated static func doc(_ url: URL) -> [String: String]? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var title = "", body = ""
        var inFront = raw.hasPrefix("---")
        for (k, line) in raw.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            if inFront {
                if k > 0, t == "---" { inFront = false; continue }
                if title.isEmpty, t.hasPrefix("title:") {
                    title = t.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
                continue
            }
            if t.isEmpty { continue }
            if t.hasPrefix("#") {
                if title.isEmpty { title = t.trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
                continue
            }
            if body.isEmpty, !t.hasPrefix("!["), !t.hasPrefix("|"), !t.hasPrefix(">") { body = String(t.prefix(140)) }
            if !title.isEmpty, !body.isEmpty { break }
        }
        return title.isEmpty && body.isEmpty ? nil : ["title": title, "text": body, "file": url.lastPathComponent]
    }

    /// 폴더에서 가장 최근에 바뀐 .md
    nonisolated static func latestDoc(in dir: URL, prefer: [String] = ["article.md", "update.md"]) -> [String: String]? {
        let fm = FileManager.default
        for name in prefer where fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            if let d = doc(dir.appendingPathComponent(name)) { return d }
        }
        let mds = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.pathExtension == "md" && !["CLAUDE.md", "task.md", "BRIEF.md"].contains($0.lastPathComponent) }
            .sorted { modified($0) > modified($1) }
        return mds.lazy.compactMap(doc).first
    }

    /// 하위 폴더 중 가장 최근에 바뀐 것 (within 안에 바뀐 것만)
    nonisolated static func latestSubdir(_ root: URL, prefix: String = "", within: TimeInterval = 3 * 3600) -> URL? {
        let dirs = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .filter { $0.hasDirectoryPath && $0.lastPathComponent.hasPrefix(prefix) && !$0.lastPathComponent.hasPrefix(".") }
        guard let last = dirs.max(by: { modified($0) < modified($1) }), Date().timeIntervalSince(modified(last)) < within else { return nil }
        return last
    }

    nonisolated static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}
