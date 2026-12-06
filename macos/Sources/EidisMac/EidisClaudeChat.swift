import Foundation

/// 2026-12-06 DECHIVE "채팅창을 Claude API로, Opus 5.5 medium": 아이폰 대화창의 머리.
///
/// - 키: ~/.jarvis-lab/secrets/anthropic_api_key (0600, DECHIVE가 직접 넣음). 요청할 때만 읽고 어디에도 남기지 않는다.
/// - 돈: Max 플랜의 매달 API 크레딧 $100. 이번 달 쓴 돈을 ~/.jarvis-lab/phone-chat/api-spend.json 에 적고,
///   $80을 넘으면 Sonnet 5.5로, $97을 넘으면 API를 쉬고 로컬 Qwen으로 돌아간다 (다음 달 1일에 다시 Opus).
/// - 키가 없거나 API가 실패하면 nil을 돌려주고, JarvisPhoneChat이 원래대로 로컬 Qwen에 묻는다.
@MainActor
enum EidisClaudeChat {
    nonisolated static let opus = "claude-opus-5-5"
    nonisolated static let sonnet = "claude-sonnet-5-5"
    nonisolated static let sonnetFromUSD = 80.0
    nonisolated static let stopAtUSD = 97.0
    nonisolated private static let ledgerLock = NSLock()

    nonisolated private static let home = FileManager.default.homeDirectoryForCurrentUser
    nonisolated private static let keyFile = home.appendingPathComponent(".jarvis-lab/secrets/anthropic_api_key")
    nonisolated private static let spendFile = home.appendingPathComponent(".jarvis-lab/phone-chat/api-spend.json")

    struct Answer { let text: String; let model: String; let usd: Double }

    nonisolated static var hasKey: Bool { apiKey() != nil }

    nonisolated static func apiKey() -> String? {
        guard let raw = try? String(contentsOf: keyFile, encoding: .utf8) else { return nil }
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.hasPrefix("sk-ant-") && key.count > 40 ? key : nil
    }

    // MARK: 이번 달 지출

    nonisolated private static func monthKey(_ date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyy-MM"
        return f.string(from: date)
    }

    nonisolated static func spentThisMonth() -> (usd: Double, calls: Int) {
        guard let data = try? Data(contentsOf: spendFile),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["month"] as? String == monthKey() else { return (0, 0) }
        return (object["usd"] as? Double ?? 0, object["calls"] as? Int ?? 0)
    }

    /// 2026-12-06: 폰 채팅·맥 음성·잔일(Haiku)이 같은 장부에 쓴다 → 동시에 써도 안 겹치게 잠근다
    nonisolated static func addSpend(_ usd: Double, model: String) {
        ledgerLock.lock(); defer { ledgerLock.unlock() }
        let now = spentThisMonth()
        let object: [String: Any] = ["month": monthKey(), "usd": now.usd + usd, "calls": now.calls + 1,
                                     "lastModel": model, "updatedAt": ISO8601DateFormatter().string(from: Date())]
        try? FileManager.default.createDirectory(at: spendFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: spendFile, options: .atomic)
        }
    }

    /// 2026-12-06: 폰 채팅방 맨 위에 보여 줄 이번 달 사용량 (이디스 채팅이 쓴 몫만, 매달 크레딧 $100 기준)
    nonisolated static func spendSummary() -> [String: Any] {
        let now = spentThisMonth()
        let model = modelForNow()
        return ["usd": (now.usd * 10_000).rounded() / 10_000, "calls": now.calls, "budget": 100,
                "month": monthKey(), "model": model == nil ? "Qwen" : (model == sonnet ? "Sonnet" : "Opus")]
    }

    /// 이번 달 쓴 돈에 따라 고른 모델 (nil = 이번 달은 API 쉼)
    nonisolated static func modelForNow() -> String? {
        let spent = spentThisMonth().usd
        if spent >= stopAtUSD { return nil }
        return spent >= sonnetFromUSD ? sonnet : opus
    }

    /// 100만 토큰당 달러 (입력, 캐시 읽기, 캐시 쓰기, 출력)
    nonisolated static func price(_ model: String) -> (input: Double, read: Double, write: Double, output: Double) {
        if model.hasPrefix("claude-haiku") { return (0.10, 0.01, 0.125, 0.50) }
        return model.hasPrefix("claude-sonnet") ? (2, 0.10, 2.5, 10) : (4, 0.20, 5, 20)
    }

    // MARK: 묻기

    /// stable: 매번 같은 규칙(캐시), dynamic: 시각·오늘 요약처럼 매번 바뀌는 것.
    /// history는 user/assistant 번갈아. image는 이번 말에 붙인 사진(JPEG base64).
    nonisolated static func ask(stable: String, dynamic: String, history: [[String: String]], text: String,
                    image: String?) async -> Answer? {
        guard let key = apiKey(), let model = modelForNow() else { return nil }

        // Claude는 user로 시작해 번갈아 와야 한다: 같은 역할이 이어지면 합친다.
        var turns: [[String: Any]] = []
        for item in history {
            guard let role = item["role"], let content = item["content"], !content.isEmpty else { continue }
            if turns.isEmpty && role != "user" { continue }
            if let last = turns.last, last["role"] as? String == role {
                turns[turns.count - 1]["content"] = (last["content"] as? String ?? "") + "\n" + content
            } else {
                turns.append(["role": role, "content": content])
            }
        }
        var content: [[String: Any]] = []
        if let image, !image.isEmpty {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]])
        }
        // 앞 말에 답을 못 받아 user가 이어지면, 그 말을 이번 말 앞에 붙인다.
        var said = text
        if turns.last?["role"] as? String == "user" {
            said = (turns.removeLast()["content"] as? String ?? "") + "\n" + text
        }
        content.append(["type": "text", "text": said])
        turns.append(["role": "user", "content": content])

        let body: [String: Any] = [
            "model": model,
            "max_tokens": 8000,
            "system": [
                ["type": "text", "text": stable, "cache_control": ["type": "ephemeral"]],
                ["type": "text", "text": dynamic]
            ],
            "messages": turns,
            // 2026-12-06 DECHIVE: 대화는 Opus 5.5 낮음 (티키타카는 빠르게, 머리는 그대로 Opus)
            "output_config": ["effort": "low"],
            "fallbacks": "default"
        ]
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 75
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        req.httpBody = payload

        guard let (data, response) = try? await URLSession.shared.data(for: req) else {
            NSLog("EIDIS claude chat: no response"); return nil
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            // 본문에는 키가 들어 있지 않다 (오류 종류·메시지만)
            NSLog("EIDIS claude chat \(status): \(String(String(data: data, encoding: .utf8)?.prefix(300) ?? ""))")
            return nil
        }
        let usage = object["usage"] as? [String: Any] ?? [:]
        func n(_ k: String) -> Double { Double(usage[k] as? Int ?? 0) }
        let servedBy = object["model"] as? String ?? model
        let p = price(servedBy)
        let usd = (n("input_tokens") * p.input + n("cache_read_input_tokens") * p.read
                   + n("cache_creation_input_tokens") * p.write + n("output_tokens") * p.output) / 1_000_000
        addSpend(usd, model: servedBy)

        if object["stop_reason"] as? String == "refusal" {
            return Answer(text: "이건 제가 답하기 어려운 내용이에요. 다르게 물어봐 줄래요?", model: servedBy, usd: usd)
        }
        let blocks = object["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return Answer(text: text, model: servedBy, usd: usd)
    }
}
