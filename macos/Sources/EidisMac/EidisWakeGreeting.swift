import Foundation

/// 2026-12-12 DECHIVE: "키면 항상 어서오세요 주인님 이라고 세팅해 놔"
/// "Hey EIDIS"(또는 이름 호출)로 깨우면 매번 이 인사를 ElevenLabs 목소리로 먼저 하고 듣기 시작한다.
/// 호칭 '주인님'은 DECHIVE가 직접 정한 호출 인사 문구다 (주소 규칙 예외 파일).
enum EidisWakeGreeting {
    nonisolated static func line(english: Bool) -> String { english ? "Welcome back, master." : "어서 오세요, 주인님." }
}
