import Foundation
import Security

/// 2026-12-06 DECHIVE "밖에서 맥북이 꺼져도 채팅을 좀 치려고": 맥이 답하지 않으면 폰이 Claude에 직접 묻는다.
///
/// - 키: 주인님이 대화창에 `sk-ant-…`를 한 번 붙여 넣으면 이 아이폰 키체인에만 저장된다.
///   대화 기록·맥·로그 어디에도 남기지 않는다.
/// - 기억: 맥이 켜져 있을 때 받아 둔 묶음(성격·기억·오늘 대화 요약·오늘 한 일·승인 대기)을 그대로 쓴다.
///   맥이 꺼진 뒤에 생긴 일은 모른다. 그래서 언제 받은 묶음인지 같이 알려 준다.
/// - 돈: 맥 장부(이번 달 쓴 돈) + 아직 맥에 안 보낸 폰 대화 몫으로 판단한다. $80부터 Sonnet 5.5, $97부터는 쉰다.
/// - 맥이 다시 연결되면 폰에서 한 대화를 맥으로 보낸다 (맥 대화 기록·오늘 요약·장부에 합침).
enum JARVISDirectClaude {
    static let opus = "claude-opus-5-5"
    static let sonnet = "claude-sonnet-5-5"

    // MARK: 키 (키체인)

    private static let service = "dev.dechive.eidis.anthropic"

    static func looksLikeKey(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("sk-ant-") && t.count > 40 && !t.contains(" ")
    }

    static var hasKey: Bool { key() != nil }

    @discardableResult
    static func saveKey(_ text: String) -> Bool {
        let value = Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: "api"]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = value
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private static func key() -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service, kSecAttrAccount as String: "api",
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data, let s = String(data: data, encoding: .utf8), looksLikeKey(s) else { return nil }
        return s
    }

    // MARK: 맥에서 받은 기억 묶음

    private static let contextKey = "eidis.chat.context.v1"

    static func saveContext(_ context: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: context) else { return }
        UserDefaults.standard.set(data, forKey: contextKey)
    }

    private static func context() -> (stable: String, dynamic: String, at: Date)? {
        guard let data = UserDefaults.standard.data(forKey: contextKey),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let stable = j["stable"] as? String, let at = j["at"] as? Double else { return nil }
        return (stable, j["dynamic"] as? String ?? "", Date(timeIntervalSince1970: at))
    }

    static var contextAt: Date? { context()?.at }

    // MARK: 돈

    static func saveMacSpend(_ spend: [String: Any]) {
        let d = UserDefaults.standard
        d.set(spend["usd"] as? Double ?? 0, forKey: "eidis.chat.spend.usd")
        d.set(spend["calls"] as? Int ?? 0, forKey: "eidis.chat.spend.calls")
        d.set(spend["model"] as? String ?? "", forKey: "eidis.chat.spend.model")
        d.set(spend["month"] as? String ?? "", forKey: "eidis.chat.spend.month")
        d.set(Date().timeIntervalSince1970, forKey: "eidis.chat.spend.at")
    }

    private static func monthKey() -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM"
        return f.string(from: Date())
    }

    /// 이번 달 쓴 돈 = 맥이 마지막으로 알려 준 값 + 아직 맥에 안 보낸 폰 대화 몫
    static func spentThisMonth() -> Double {
        let d = UserDefaults.standard
        let mac = d.string(forKey: "eidis.chat.spend.month") == monthKey() ? d.double(forKey: "eidis.chat.spend.usd") : 0
        let mine = unsynced().filter { ($0["month"] as? String) == monthKey() }.reduce(0) { $0 + ($1["usd"] as? Double ?? 0) }
        return mac + mine
    }

    static func modelForNow() -> String? {
        let spent = spentThisMonth()
        if spent >= 97 { return nil }
        return spent >= 80 ? sonnet : opus
    }

    private static func price(_ model: String) -> (input: Double, read: Double, write: Double, output: Double) {
        model.hasPrefix("claude-sonnet") ? (2, 0.10, 2.5, 10) : (4, 0.20, 5, 20)
    }

    // MARK: 맥에 아직 안 보낸 대화

    private static let pendingKey = "eidis.chat.offline.v1"

    static func unsynced() -> [[String: Any]] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list
    }

    private static func storeUnsynced(_ list: [[String: Any]]) {
        if let data = try? JSONSerialization.data(withJSONObject: Array(list.suffix(200))) {
            UserDefaults.standard.set(data, forKey: pendingKey)
        }
    }

    static func markSynced(_ ids: [String]) {
        let done = Set(ids)
        storeUnsynced(unsynced().filter { !done.contains($0["id"] as? String ?? "") })
    }

    // MARK: 묻기

    enum Failure: Error { case noKey, budget, network(String) }

    static func ask(_ text: String, history: [[String: String]], image: String?) async -> Result<(text: String, engine: String), Failure> {
        guard let key = key() else { return .failure(.noKey) }
        guard let model = modelForNow() else { return .failure(.budget) }
        let ctx = context()
        let when: String = ctx.map {
            let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "M월 d일 a h:mm"
            return f.string(from: $0.at)
        } ?? "받은 적 없음"
        let stable = ctx?.stable ?? """
        당신은 주인님의 개인 AI 비서 이디스(EIDIS)예요. 사근사근하고 다정한 해요체로, 사실과 숫자는 정확하게 말해요.
        주인님을 언제나 '주인님'이라고 불러요.
        """
        let now: String = {
            let f = DateFormatter(); f.locale = Locale(identifier: "ko_KR"); f.dateFormat = "yyyy년 M월 d일 EEEE a h:mm"
            return f.string(from: Date())
        }()
        let dynamic = "[지금 상황] 맥북이 꺼져 있거나 연결되지 않아서, 아이폰이 맥 없이 직접 답하고 있어요. " +
            "아래 기억과 오늘 일은 맥에서 \(when)에 받은 것이라 그 뒤의 일은 몰라요. 그 뒤의 일을 물으면 맥이 켜지면 확인할 수 있다고 솔직히 말해요. " +
            "맥의 파일·사이트·일정을 새로 읽거나 무언가를 실행할 수는 없어요.\n[아이폰 시각] \(now)\n" + (ctx?.dynamic ?? "")

        // Claude는 user로 시작해 번갈아 와야 한다
        var turns: [[String: Any]] = []
        for item in history {
            guard let role = item["role"], let content = item["content"], !content.isEmpty else { continue }
            if turns.isEmpty && role != "user" { continue }
            if let last = turns.last, last["role"] as? String == role {
                turns[turns.count - 1]["content"] = (last["content"] as? String ?? "") + "\n" + content
            } else { turns.append(["role": role, "content": content]) }
        }
        var said = text
        if turns.last?["role"] as? String == "user" { said = (turns.removeLast()["content"] as? String ?? "") + "\n" + text }
        var content: [[String: Any]] = []
        if let image, !image.isEmpty {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": image]])
        }
        content.append(["type": "text", "text": said.isEmpty ? "이 사진 봐 줘." : said])
        turns.append(["role": "user", "content": content])

        let body: [String: Any] = [
            "model": model, "max_tokens": 8000,
            "system": [["type": "text", "text": stable, "cache_control": ["type": "ephemeral"]],
                       ["type": "text", "text": dynamic]],
            "messages": turns,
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
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return .failure(.network("요청을 만들지 못했어요")) }
        req.httpBody = payload
        guard let (data, response) = try? await URLSession.shared.data(for: req) else { return .failure(.network("인터넷 연결을 확인해 주세요")) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(.network(status == 401 ? "키가 맞지 않아요 (sk-ant-… 다시 붙여 넣어 주세요)" : "Claude 응답 오류 \(status)"))
        }
        let usage = object["usage"] as? [String: Any] ?? [:]
        func n(_ k: String) -> Double { Double(usage[k] as? Int ?? 0) }
        let servedBy = object["model"] as? String ?? model
        let p = price(servedBy)
        let usd = (n("input_tokens") * p.input + n("cache_read_input_tokens") * p.read
                   + n("cache_creation_input_tokens") * p.write + n("output_tokens") * p.output) / 1_000_000
        var answer: String
        if object["stop_reason"] as? String == "refusal" {
            answer = "이건 제가 답하기 어려운 내용이에요. 다르게 물어봐 줄래요?"
        } else {
            answer = ((object["content"] as? [[String: Any]]) ?? []).filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !answer.isEmpty else { return .failure(.network("빈 답이 왔어요")) }
        answer = String(answer.prefix(4_000))
        // 맥에 보낼 기록 (맥이 켜지면 syncOfflineChats)
        var list = unsynced()
        list.append(["id": UUID().uuidString, "user": String(text.prefix(1_500)), "assistant": answer,
                     "at": Date().timeIntervalSince1970, "usd": usd, "model": servedBy, "month": monthKey()])
        storeUnsynced(list)
        let engine = servedBy.contains("sonnet") ? "Sonnet · 폰 직접" : "Opus · 폰 직접"
        return .success((answer, engine))
    }
}
