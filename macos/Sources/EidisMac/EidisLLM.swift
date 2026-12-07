import Foundation

/// 2026-12-06 DECHIVE: "Qwen이 하는 일이 거의 없는 거 같아" → 로컬 Qwen(맥 RAM 5GB 상주) 대신 Claude API.
/// - 대화(맥 음성·폰 채팅)와 밤 ⑦ 새 주제는 Opus 5.5 낮음, 나머지 잔일(요약·고르기·JSON 채우기)은 Haiku 5.5.
/// - 기존 호출처는 Ollama /api/chat 요청을 그대로 만들고 여기로 넘긴다. 여기서 Claude 요청으로 바꿔 묻고,
///   답을 Ollama 모양({"message":{"content":…}})으로 돌려준다. 그래서 각 파일의 답 읽는 코드는 그대로다.
/// - 2026-12-07: Qwen은 지웠다. 키가 없거나 $97을 넘었거나 실패하면 그냥 실패로 돌려준다 (부르는 쪽이 '못 했어요'로 처리).
///   백그라운드 잔일(tier .code)은 Claude Code(구독), 대화와 대화 안 잔일만 API.
/// - 쓴 돈은 폰 채팅과 같은 장부(~/.jarvis-lab/phone-chat/api-spend.json)에 합친다.
enum EidisLLM {
    /// haiku: 대화 안 잔일(폰 질문 분류·영어 명령·말 라우터·웹 요약) — 채팅이라 API
    /// opusLow: 대화 자체 — API
    /// code: 2026-12-07 DECHIVE "API는 채팅창에서만" → 백그라운드 잔일(하루 요약·완료 알림·기억 후보·검증·SNS 초안·주식 해설·공부)은 Claude Code(구독)
    enum Tier: String, Sendable { case haiku, opusLow, code }

    static let haiku = "claude-haiku-5-5"

    /// Claude로 돌릴 수 있나 (키 있음 + 이번 달 한도 안). Qwen 미리 올리기·상주를 할지 정할 때 쓴다.
    nonisolated static var claudeReady: Bool { EidisClaudeChat.apiKey() != nil && EidisClaudeChat.modelForNow() != nil }

    /// Opus 낮음 → $80 넘으면 Sonnet. Haiku는 한도($97) 전까지 그대로.
    nonisolated static func model(_ tier: Tier) -> String? {
        guard let big = EidisClaudeChat.modelForNow() else { return nil }
        return tier == .haiku ? haiku : big
    }

    // MARK: Ollama 요청 → Claude 요청

    /// Ollama 요청 본문을 Claude Messages 본문으로 바꾼다 (테스트하기 쉽게 따로 둔다).
    nonisolated static func claudeBody(fromOllama o: [String: Any], model: String, stream: Bool) -> [String: Any]? {
        guard let raw = o["messages"] as? [[String: Any]] else { return nil }
        var system: [String] = []
        var turns: [[String: Any]] = []
        for m in raw {
            guard let role = m["role"] as? String, let text = m["content"] as? String, !text.isEmpty else { continue }
            if role == "system" { system.append(text); continue }
            guard role == "user" || role == "assistant" else { continue }
            if turns.isEmpty && role != "user" { continue }
            if let last = turns.last, last["role"] as? String == role {
                turns[turns.count - 1]["content"] = (last["content"] as? String ?? "") + "\n\n" + text
            } else {
                turns.append(["role": role, "content": text])
            }
        }
        guard turns.last?["role"] as? String == "user" else { return nil }
        // format: "json" 또는 JSON 스키마 → 답을 JSON 하나로만
        if let format = o["format"] {
            var rule = "\n\n[답 형식] 설명이나 코드 울타리(```) 없이 JSON 객체 하나만 답하세요."
            if let schema = format as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) {
                rule += " 이 JSON 스키마를 지키세요: " + s
            }
            system.append(rule)
        }
        let options = o["options"] as? [String: Any] ?? [:]
        let predict = options["num_predict"] as? Int ?? 800
        var body: [String: Any] = [
            "model": model,
            // 생각에 쓰는 몫까지 들어가므로 Qwen의 num_predict보다 넉넉히
            "max_tokens": min(16_000, max(2_000, predict * 4)),
            "messages": turns,
            "output_config": ["effort": "low"]
        ]
        if !system.isEmpty {
            body["system"] = [["type": "text", "text": system.joined(separator: "\n"), "cache_control": ["type": "ephemeral"]]]
        }
        if model != haiku { body["fallbacks"] = "default" }
        if stream { body["stream"] = true }
        // Ollama 도구(function) → Claude 도구
        if let tools = o["tools"] as? [[String: Any]], !tools.isEmpty {
            body["tools"] = tools.compactMap { t -> [String: Any]? in
                guard let f = t["function"] as? [String: Any], let name = f["name"] as? String else { return nil }
                return ["name": name, "description": f["description"] as? String ?? "",
                        "input_schema": f["parameters"] as? [String: Any] ?? ["type": "object", "properties": [:]]]
            }
        }
        return body
    }

    /// 답에서 JSON 객체만 떼어 낸다 (앞뒤 말·코드 울타리가 붙어 와도)
    nonisolated static func jsonOnly(_ text: String) -> String {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return text }
        return String(text[a...b])
    }

    nonisolated private static func request(_ body: [String: Any], key: String, timeout: Double) -> URLRequest? {
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var req = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if body["fallbacks"] != nil { req.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        req.httpBody = payload
        return req
    }

    nonisolated private static func cost(_ usage: [String: Any], model: String) -> Double {
        func n(_ k: String) -> Double { Double(usage[k] as? Int ?? 0) }
        let p = EidisClaudeChat.price(model)
        return (n("input_tokens") * p.input + n("cache_read_input_tokens") * p.read
                + n("cache_creation_input_tokens") * p.write + n("output_tokens") * p.output) / 1_000_000
    }

    // MARK: 한 번에 받기

    /// Ollama /api/chat 요청 그대로 받아, Claude가 답하면 Ollama 모양 답을, 아니면 원래 Qwen 답을 돌려준다.
    nonisolated static func data(for ollama: URLRequest, session: URLSession = .shared,
                                 tier: Tier = .haiku) async throws -> (Data, URLResponse) {
        // 2026-12-07 DECHIVE "qwen 전부 지워": 로컬 Qwen으로 대신 묻지 않는다. 안 되면 실패로 돌려준다.
        if tier == .code {
            if let reply = await claudeCode(ollama) { return reply }
            throw URLError(.cannotConnectToHost)
        }
        if let reply = await claude(ollama, tier: tier) { return reply }
        throw URLError(.cannotConnectToHost)
    }

    nonisolated private static func claude(_ ollama: URLRequest, tier: Tier) async -> (Data, URLResponse)? {
        guard let url = ollama.url, url.port == 11434, url.path == "/api/chat",
              let raw = ollama.httpBody,
              let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let key = EidisClaudeChat.apiKey(), let model = model(tier),
              let body = claudeBody(fromOllama: o, model: model, stream: false),
              let req = request(body, key: key, timeout: max(60, ollama.timeoutInterval)) else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(for: req) else {
            NSLog("EIDIS llm \(tier.rawValue): no response"); return nil
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            NSLog("EIDIS llm \(tier.rawValue) \(status): \(String(String(data: data, encoding: .utf8)?.prefix(300) ?? ""))")
            return nil
        }
        let servedBy = object["model"] as? String ?? model
        EidisClaudeChat.addSpend(cost(object["usage"] as? [String: Any] ?? [:], model: servedBy), model: servedBy)
        guard object["stop_reason"] as? String != "refusal" else { return nil }
        let blocks = object["content"] as? [[String: Any]] ?? []
        var text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if o["format"] != nil { text = jsonOnly(text) }
        var message: [String: Any] = ["role": "assistant", "content": text]
        let calls: [[String: Any]] = blocks.filter { $0["type"] as? String == "tool_use" }.compactMap { b in
            guard let name = b["name"] as? String else { return nil }
            return ["function": ["name": name, "arguments": b["input"] as? [String: Any] ?? [:]]]
        }
        if !calls.isEmpty { message["tool_calls"] = calls }
        guard !text.isEmpty || !calls.isEmpty else { return nil }
        let shaped: [String: Any] = ["model": servedBy, "message": message, "response": text, "done": true]
        guard let out = try? JSONSerialization.data(withJSONObject: shaped),
              let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"]) else { return nil }
        return (out, ok)
    }

    // MARK: Claude Code (구독)로 받기

    /// Ollama 요청을 한 덩어리 글로 바꿔 Claude Code에 묻는다 (API 키 없이). 답은 Ollama 모양.
    nonisolated static func codePrompt(fromOllama o: [String: Any]) -> String? {
        guard let raw = o["messages"] as? [[String: Any]] else { return nil }
        var system: [String] = [], talk: [String] = []
        for m in raw {
            guard let role = m["role"] as? String, let text = m["content"] as? String, !text.isEmpty else { continue }
            if role == "system" { system.append(text) } else { talk.append((role == "assistant" ? "[이전 답]\n" : "") + text) }
        }
        guard !talk.isEmpty else { return nil }
        var prompt = system.joined(separator: "\n") + "\n\n" + talk.joined(separator: "\n\n")
        if let format = o["format"] {
            prompt += "\n\n[답 형식] 설명이나 코드 울타리(```) 없이 JSON 객체 하나만 답하세요."
            if let schema = format as? [String: Any],
               let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { prompt += " 이 JSON 스키마를 지키세요: " + s }
        }
        return prompt
    }

    nonisolated private static func claudeCode(_ ollama: URLRequest) async -> (Data, URLResponse)? {
        guard let url = ollama.url, let raw = ollama.httpBody,
              let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let prompt = codePrompt(fromOllama: o),
              var text = await EidisClaudeCode.ask(prompt, effort: "low", timeout: max(120, ollama.timeoutInterval + 60)) else {
            NSLog("EIDIS llm code: no reply"); return nil
        }
        if o["format"] != nil { text = jsonOnly(text) }
        let shaped: [String: Any] = ["model": "claude-code", "message": ["role": "assistant", "content": text], "response": text, "done": true]
        guard let out = try? JSONSerialization.data(withJSONObject: shaped),
              let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"]) else { return nil }
        return (out, ok)
    }

    // MARK: 흘려 받기 (맥 음성 대화)

    /// 말하는 동안 글자를 흘려 받는다. Claude가 안 되면 nil (부르는 쪽이 Qwen으로).
    nonisolated static func stream(_ ollama: URLRequest, tier: Tier, maxChars: Int,
                                   onPartial: @MainActor (String) -> Void) async throws -> String? {
        guard let raw = ollama.httpBody,
              let o = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any],
              let key = EidisClaudeChat.apiKey(), let model = model(tier),
              let body = claudeBody(fromOllama: o, model: model, stream: true),
              let req = request(body, key: key, timeout: 60),
              let (bytes, response) = try? await URLSession.shared.bytes(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        var content = "", servedBy = model
        var usage: [String: Any] = [:]
        var lastPush = Date.distantPast
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:"),
                  let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any],
                  let type = event["type"] as? String else { continue }
            switch type {
            case "message_start":
                let m = event["message"] as? [String: Any] ?? [:]
                servedBy = m["model"] as? String ?? model
                usage = m["usage"] as? [String: Any] ?? [:]
            case "content_block_delta":
                if let d = event["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String {
                    content += t
                    if Date().timeIntervalSince(lastPush) >= 0.07 {
                        await onPartial(String(content.prefix(maxChars))); lastPush = Date()
                    }
                }
            case "message_delta":
                if let u = event["usage"] as? [String: Any], let out = u["output_tokens"] { usage["output_tokens"] = out }
                if let d = event["delta"] as? [String: Any], d["stop_reason"] as? String == "refusal" { content = "" }
            case "error":
                NSLog("EIDIS llm stream error"); return nil
            default: break
            }
        }
        EidisClaudeChat.addSpend(cost(usage, model: servedBy), model: servedBy)
        let final = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !final.isEmpty else { return nil }
        await onPartial(String(final.prefix(maxChars)))
        return String(final.prefix(maxChars))
    }
}
