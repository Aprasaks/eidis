import Foundation

/// 맥북과 연결되지 않았을 때만 쓰는 폰 안 답 (연결되면 모든 대화는 맥의 Qwen이 답한다).
/// 2026-12-03: 첫 빌드 문구가 "처리할 수 없어요"처럼 기능이 없는 것처럼 보여서, 연결이 안 된 것이라고 바로 말하게 바꿈.
/// 맥 연결 전에는 원격 작업을 성공했다고 말하지 않는다.
enum JARVISIntent: Equatable {
    case greeting
    case macStatus
    case macWake
    case stockBoard
    case help
    case unavailable
}

enum JARVISCommand {
    static let hints: [String] = [
        "애기야", "아기야", "이디스", "자비스",
        "애기야 안녕", "맥북 연결 상태", "맥북 켜줘",
        "주식 현황표 열어봐", "국내 미국 주식", "뭐 할 수 있어"
    ]

    static func intent(for raw: String) -> JARVISIntent {
        let normalized = String(raw.lowercased().filter {
            !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol
        })
        guard !normalized.isEmpty else { return .unavailable }

        if has(normalized, ["맥북켜", "맥켜", "맥북깨", "컴퓨터깨", "컴퓨터켜"]) {
            return .macWake
        }
        if has(normalized, ["주식", "증권", "코스피", "나스닥"]) {
            return .stockBoard
        }
        if has(normalized, ["맥북", "맥상태", "컴퓨터상태", "원격제어", "맥연결"]) {
            return .macStatus
        }
        if has(normalized, ["뭐할수", "뭘할수", "기능", "사용법", "도움"]) {
            return .help
        }
        if has(normalized, ["애기야", "아기야", "이디스", "자비스", "안녕"]) {
            return .greeting
        }
        return .unavailable
    }

    static func response(to input: String) -> String {
        switch intent(for: input) {
        case .greeting:
            return "네, DECHIVE. 다만 지금은 맥북과 연결되지 않아서 Qwen이랑 대화는 못 해요. 맥북을 등록하면 바로 이어서 얘기할 수 있어요."
        case .macStatus:
            return "DECHIVE, 맥 이디스와 아직 연결되지 않았어요. 연결이 완료되기 전에는 맥 상태를 알 수 없어요."
        case .macWake:
            return "DECHIVE, 맥 깨우기 기능은 아직 연결 전이에요. 명령을 실행한 것은 아니에요."
        case .stockBoard:
            return "DECHIVE, 주식 현황표는 맥과 연결한 후에 열 수 있도록 준비할게요. 아직 실제 시세를 가져오지 않았어요."
        case .help:
            return "맥북과 연결되면 Qwen이랑 대화하고 날씨·일정·레터·승인 같은 걸 물어볼 수 있어요. 지금은 연결 전이라 일정·알람만 폰에서 돼요."
        case .unavailable:
            return "DECHIVE, 지금 맥북과 연결되지 않아서 이 말을 Qwen한테 전하지 못했어요. 맥북이 연결되면 다시 보내 주세요."
        }
    }

    private static func has(_ text: String, _ candidates: [String]) -> Bool {
        candidates.contains(where: text.contains)
    }
}
