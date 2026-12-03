import Foundation

/// 아이폰 이디스 "레터" 탭 (2026-12-03 DECHIVE: 일정 옆에 letter).
///
/// 맥 레터 보드(JarvisProjectBoard.letter)가 모으는 것과 같은 숫자를 그대로 보낸다 — 읽기 전용.
/// 보내는 것: 구독자 수, 이번 주 증가, 승인 기사 제목·날짜·분류, 오늘 자동 편집 흐름 단계 상태,
///           구독자 명단(사이트 API가 이미 가린 이메일 he***@gmail.com과 가입일만).
/// 보내지 않는 것: 전체 이메일, 통계 비밀 값, 원고 본문.
/// 연결·암호화·기기 인증은 JarvisMacNearbyCalendar가 맡는다.
@MainActor
enum JarvisLetterRemote {
    static let requestKind = "letterSnapshotRequest"
    private static var cache: (at: Date, body: [String: Any])?

    /// 폰에서 승인·해지하면 다음 요청 때 새로 받는다.
    static func invalidate() { cache = nil }

    /// kind "letterSnapshotRequest" → "letterSnapshot". 사이트 API를 아끼려고 60초 캐시.
    static func snapshot(requestID: String) async -> [String: Any] {
        var reply: [String: Any] = ["kind": "letterSnapshot", "requestID": requestID]
        if let cache, Date().timeIntervalSince(cache.at) < 60 { return reply.merging(cache.body) { $1 } }
        let s = await JarvisProjectBoard.letter()
        var body: [String: Any] = [
            "checkedAt": ISO8601DateFormatter().string(from: Date()),
            "big": s.big, "sub": s.sub, "say": s.say, "next": s.next,
            "metrics": s.metrics, "rows": s.rows
        ]
        if let detail = s.letter { body["detail"] = detail }
        cache = (Date(), body)
        reply.merge(body) { $1 }
        return reply
    }
}
