import Foundation

/// CI 단독 시험용 EidisLLM 자리 (2026-12-09).
/// 진짜 EidisLLM은 EidisClaudeChat·EidisClaudeCode 등 앱 전체를 끌고 와서 작은 시험에 못 넣는다.
/// 시험은 모델을 부르지 않으므로, 부르면 언제나 실패로 돌려준다 (앱 빌드에는 들어가지 않는다).
enum EidisLLM {
    enum Tier: String, Sendable { case haiku, opusLow, code }

    nonisolated static func data(for request: URLRequest, session: URLSession = .shared,
                                 tier: Tier = .haiku) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}
