import Foundation

/// 2026-12-07 DECHIVE: "오늘 돌아가야 하는 것들 전부 일시 정지시켜놓을래?"
/// ~/.jarvis-lab/hold 파일이 있으면 시간 맞춰 도는 일(밤 사슬·00시 발행·인스타·스레드·레터·AI Update·지식 야간·06시 알람·수리)은
/// 하나도 시작하지 않는다. 숫자만 읽는 기록(유튜브·네이버 방문자·성장 기록)은 계속 돈다. 파일을 지우면 다시 돈다.
enum EidisHold {
    nonisolated static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/hold")
    }
    nonisolated static func active() -> Bool { FileManager.default.fileExists(atPath: file.path) }
}
