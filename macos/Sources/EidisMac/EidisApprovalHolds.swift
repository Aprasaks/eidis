import Foundation

/// 2026-12-08 DECHIVE "전부 똑같이 진행하게 바꿔, 다를 이유가 없잖아": 승인 탭 보류는 네 탭 모두 같은 뜻 —
/// 발행하지 않고 목록에 '보류'로 남겨 두고, 나중에 다시 읽고 승인할 수 있다. 기록은 맥 한 곳에.
///  - Knowledge · AI Update · Wiki: 여기 (~/.jarvis-lab/approval-held.json, "review:<slug>" · "wiki:<slug>")
///  - Letter: 레터 저장소 초안 상태 "held" (JarvisLetterPhone, 원래부터 맥 기록)
/// 승인하면 보류 표시는 지운다.
enum EidisApprovalHolds {
    nonisolated static let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/approval-held.json")
    private static let lock = NSLock()

    nonisolated static func all(file: URL = file) -> [String: String] {
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] } ?? [:]
    }

    nonisolated static func contains(_ id: String, file: URL = file) -> Bool { all(file: file)[id] != nil }

    nonisolated static func set(_ id: String, held: Bool, file: URL = file) {
        lock.lock(); defer { lock.unlock() }
        var map = all(file: file)
        if held { map[id] = ISO8601DateFormatter().string(from: Date()) } else { map.removeValue(forKey: id) }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: file, options: .atomic)
        }
    }

    /// 폰에 보내는 승인 목록 한 줄에 보류 표시를 붙인다
    nonisolated static func mark(_ rows: [[String: Any]], prefix: String) -> [[String: Any]] {
        let map = all()
        return rows.map { row in
            var r = row
            if let slug = r["slug"] as? String, map[prefix + slug] != nil { r["held"] = true }
            return r
        }
    }
}
