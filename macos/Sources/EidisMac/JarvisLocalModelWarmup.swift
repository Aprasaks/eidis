import Foundation

/// 2026-12-07 DECHIVE "qwen 전부 지워, 안 쓸 거니까": 예전에는 로컬 Qwen을 메모리에 올려 두던 자리.
/// 이제 Qwen은 지웠고 대화는 Claude API(채팅), 잔일은 Claude Code가 맡는다. 부르는 곳이 남아 있어 이름만 둔다.
@MainActor
final class JarvisLocalModelWarmup {
    func start() {}
    func warmNow() {}
    func stop() {}
}
