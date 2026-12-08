import Foundation

/// 지난 캐러셀 실행과 게시 기록을 읽기만 한다.
/// 2026-12-08 DECHIVE "둘다 싹 지워": 인스타·Threads 게시 코드(JarvisInstagramPublisher·JarvisThreadsPublisher·JarvisThreadsFix)를 지웠다.
/// SNS는 DECHIVE가 직접 올린다. 이 파일엔 네트워크도 쓰기도 없다.
enum JarvisSNSRecords {
    static func runs() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: JarvisCarouselRunner.root, includingPropertiesForKeys: nil)) ?? [])
            .filter { JarvisCarouselRunner.runDirectory(named: $0.lastPathComponent) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func status(of dir: URL) -> String? { json(dir.appendingPathComponent("meta.json"))?["status"] as? String }
    /// 예전 인스타 게시 기록 (publish.json)
    static func record(_ dir: URL) -> [String: Any]? { json(dir.appendingPathComponent("publish.json")) }
    /// 예전 Threads 게시 기록 (threads-publish.json)
    static func threadsRecord(_ dir: URL) -> [String: Any]? { json(dir.appendingPathComponent("threads-publish.json")) }

    nonisolated static let allowedTopics = ["History Threads", "Science Threads", "AI Threads", "Philosophy"]
    nonisolated static func topic(_ dir: URL) -> String? {
        guard let raw = try? String(contentsOf: dir.appendingPathComponent("threads-topic.txt"), encoding: .utf8) else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return allowedTopics.first { $0.caseInsensitiveCompare(value) == .orderedSame }
    }

    private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }
}
