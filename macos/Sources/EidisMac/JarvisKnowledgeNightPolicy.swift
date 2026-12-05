import Foundation
import Darwin

struct JarvisKnowledgeInventory: Decodable {
    struct Document: Decodable {
        let _id: String
        let title: String?
        let slug: String?
        let status: String?
        let humanVerified: Bool?
    }
    struct Category: Decodable { let title: String }
    let documents: [Document]
    let categories: [Category]

    func next(in catalog: JarvisKnowledgeCatalog, root: URL = JarvisKnowledgeCatalog.root) throws -> JarvisKnowledgeTopic? {
        let order = catalog.nightOrder(root: root)
        let known = Set((catalog.topics + order.additions).map(\.resolvedSlug))
        // Do not guess whether an unrecognized article is a duplicate.
        guard documents.allSatisfy({ $0.slug.map { known.contains($0) } ?? false }),
              !order.forward.isEmpty
        else { throw CocoaError(.fileReadCorruptFile) }
        let occupied = Set(documents.compactMap(\.slug))
        let open: (JarvisKnowledgeTopic) -> Bool = { !occupied.contains($0.resolvedSlug) }
        let sanityCategories = categories.map(\.title)
        let hasCategory: (JarvisKnowledgeTopic) -> Bool = { t in sanityCategories.filter { $0 == t.category }.count == 1 }
        // 2026-12-03 ① 앞에 비어 있는 글 → ② 승인된 새 주제 (Sanity에 분야가 아직 없으면 건너뛴다) → ③ 원래 순서
        let topic = order.holes.first(where: open)
            ?? order.additions.first(where: { open($0) && hasCategory($0) })
            ?? order.forward.first(where: open)
        guard let topic else { return nil }
        guard hasCategory(topic) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return topic
    }
}

enum JarvisKnowledgeNightPolicy {
    /// 2026-12-04 밤 사슬 ①: 00:10에 시작, 01:10 마감 (00:00은 위키·인스타 발행 시간).
    static let startMinute = 10
    static let deadlineMinute = 70

    static func deadline(at date: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        // 2026-12-05: Codex 한도에 걸린 밤은 풀린 뒤로 1시간 창을 미룬다 (EidisCodexLimit). 아직 걸려 있거나 오늘은 못 풀리면 시작하지 않는다.
        if EidisCodexLimit.active(now: date) { return nil }
        let start = EidisCodexLimit.startMinute(now: date) ?? startMinute
        let end = start + (deadlineMinute - startMinute)
        guard (start..<end).contains(minute) else { return nil }
        return calendar.startOfDay(for: date).addingTimeInterval(TimeInterval(end * 60))
    }
    static func mayStart(at now: Date, deadline: Date) -> Bool {
        // No new generation in the final five minutes.
        deadline.timeIntervalSince(now) >= 300
    }
    static func claim(root: URL, day: String) throws -> URL? {
        let folder = root.appendingPathComponent("night-shifts", isDirectory: true)
            .appendingPathComponent(day, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = Darwin.open(folder.appendingPathComponent("started.lock").path,
                             O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        if fd >= 0 { Darwin.close(fd); return folder }
        if errno == EEXIST { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
