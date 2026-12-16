import Foundation

/// 2026-12-08 DECHIVE: Knowledge 작업대 — "569개의 주제를 다 없애. 현재 올라와 있는 정보만 기억하고 기본 주제랑 겹치는지 아닌지만 판단하면 돼".
///  - 수집실 Knowledge 칸(inbox/knowledge.jsonl)에서 아직 안 본 개념 → 겹침 판단 → (확인 필요면) 직접 확인 → Codex 원고·그림 → 마무리 검사 → 승인 대기
///  - 승인 직전에서 멈춘다 ("만들어 놓고 승인 전까지만 놔둬"): ~/.jarvis-lab/knowledge-desk/packages/<날짜>-<slug>/meta.json
///    Sanity·사이트·Git에는 아무것도 하지 않는다. 승인 체계는 DECHIVE가 새로 정한다.
///  - 하루 몇 편이라는 한도는 없다 ("없을 수도, 5개일 수도, 1개일 수도"). 한 번에 최대 10건(수집 사고 방지)만.
///  - 실행: Resources/knowledge_desk.py (tools/knowledge/desk.py). 수집이 끝나면 스스로(일시 정지 중엔 안 함) · 말 "Knowledge 작업 시작" · jarvis-mac://board?name=knowledgeDesk
///  - 화면: 작업실 현황 다섯 칸 (위 = Dechive.dev - Knowledge · 프리뷰 · 파일 · 터미널 · 워크플로우 불)
@MainActor
final class EidisKnowledgeDesk {
    static let shared = EidisKnowledgeDesk()
    /// 569 목록 순서 밤 집필·새 주제 찾기는 끝났다. 밤 사슬은 그 두 단계를 늘 "끝"으로 본다.
    nonisolated static let retiredNightWriting = true

    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/knowledge-desk")
    nonisolated static var eventsFile: URL { home.appendingPathComponent("last-events.jsonl") }

    private(set) var running = false
    private(set) var events: [String] = []
    private(set) var startedAt: Date?
    private var process: Process?

    func lastEvents() -> [String] {
        if !events.isEmpty { return events }
        let text = (try? String(contentsOf: Self.eventsFile, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").map(String.init).filter { $0.hasPrefix("{") }
    }

    /// 마지막으로 끝난 때 (현황 화면이 수집과 이 일 중 더 최근 것을 보여 준다)
    nonisolated static func lastRunAt() -> Date? {
        (try? eventsFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// "Knowledge 작업 시작", "지식 작업 돌려", "날리지 작업해 줘"
    nonisolated static func isRunRequest(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "")
        guard ["knowledge", "날리지", "놀리지", "지식"].contains(where: t.contains), t.contains("작업") else { return false }
        return t.range(of: #"작업(을|를)?(시작|해|돌려|돌리|하자|해줘|부탁)"#, options: .regularExpression) != nil
    }

    nonisolated static var scriptURL: URL? {
        if let bundled = Bundle.main.url(forResource: "knowledge_desk", withExtension: "py") { return bundled }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tools/knowledge/desk.py").standardizedFileURL
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    private var script: URL? { Self.scriptURL }
    private var python: String { Self.pythonPath }
    nonisolated static var pythonPath: String {
        for p in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "/usr/bin/python3"
    }

    @discardableResult
    func start(reason: String, dry: Bool = false) -> Bool {
        guard !running, !JarvisCollector.shared.running, !EidisAIUpdateDesk.shared.running, let script else { return false }
        running = true
        events = []
        startedAt = Date()
        EidisStudio.shared.watchWork()   // 2026-12-16 집필실이 진행을 실시간으로 받아 적게
        NSLog("EIDIS knowledge desk: start (%@)", reason)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = ["-B", "-u", script.path] + (dry ? ["--dry"] : [])
        var env = ProcessInfo.processInfo.environment
        env["PYTHONIOENCODING"] = "utf-8"
        env.removeValue(forKey: "GITHUB_TOKEN")
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        let reader = DeskLineReader()
        out.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            for line in reader.feed(chunk) { Task { @MainActor in EidisKnowledgeDesk.shared.events.append(line) } }
        }
        err.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            let tail = reader.feed(out.fileHandleForReading.readDataToEndOfFile())
            err.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            Task { @MainActor in
                let me = EidisKnowledgeDesk.shared
                me.events += tail
                if !me.events.contains(where: { $0.contains(#""event": "finish""#) }) {
                    me.events.append(#"{"event": "fail"}"#)
                }
                me.running = false
                me.process = nil
                NSLog("EIDIS knowledge desk: exit %d (%d lines)", code, me.events.count)
                // 새로 본 자료가 있을 때만 남긴다 — 빈 실행이 마지막 기록을 지우지 않게
                if me.events.contains(where: { $0.contains(#""event": "step""#) || $0.contains(#""event": "fail""#) }) {
                    try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
                    try? (me.events.joined(separator: "\n") + "\n").write(to: Self.eventsFile, atomically: true, encoding: .utf8)
                }
                EidisStudio.shared.pushLive()
            }
        }
        do { try p.run(); process = p } catch {
            running = false
            NSLog("EIDIS knowledge desk: launch failed %@", error.localizedDescription)
            return false
        }
        return true
    }

    // MARK: 현황 화면 (다섯 칸)

    nonisolated static let steps = ["받기", "겹침 판단", "직접 확인", "원고 · 그림", "마무리 검사", "승인 대기"]
    nonisolated static let stepIndex = ["overlap": 1, "verify": 2, "write": 3, "check": 4, "ready": 5]

    /// desk.py 줄 → 작업실 현황 {mission, steps, term, preview, files, running}. 지금(마지막) 다루는 한 건을 중심으로.
    nonisolated static func live(_ lines: [String], running: Bool, started: Date?, now: Date,
                                 thumb: (URL) -> String? = { _ in nil }) -> [String: Any] {
        let ev: [[String: Any]] = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        func s(_ e: [String: Any], _ k: String) -> String { (e[k] as? String) ?? "" }
        var items: [[String: Any]] = [], order: [String] = []
        var state: [String: String] = [:], title: [String: String] = [:]
        var stepSt: [String: [Int: String]] = [:], files: [String: [[String: String]]] = [:], lastImg: [String: (String, String)] = [:]
        var why: [String: String] = [:], verifyOf: [String: [String: Any]] = [:]
        var term: [[String: String]] = [], cur = "", published = 0, failed = false, finish: [String: Any]?
        for e in ev {
            let key = s(e, "key")
            switch s(e, "event") {
            case "begin":
                items = (e["items"] as? [[String: Any]]) ?? []
                order = items.map { ($0["key"] as? String) ?? "" }
                published = (e["published"] as? Int) ?? 0
                term.append(["k": "cmd", "t": "$ python3 knowledge_desk.py"])
                term.append(["k": "info", "t": "공개된 Knowledge \(published)편 기억 · 새 개념 \(items.count)건"])
            case "step":
                cur = key
                if let i = stepIndex[s(e, "step")] { stepSt[key, default: [:]][i] = s(e, "st") }
                if stepSt[key]?[0] == nil { stepSt[key, default: [:]][0] = "done" }
            case "overlap":
                title[key] = s(e, "title")
                why[key] = s(e, "why")
                if (e["new"] as? Bool) == false || (e["worth"] as? Bool) == false {
                    let with = (e["with"] as? [String: Any])?["title"] as? String
                    state[key] = (e["new"] as? Bool) == false ? "겹침" + (with.map { " · " + $0 } ?? "") : "쓸 거리 아님"
                }
            case "verify":
                verifyOf[key] = e
                term.append(["k": s(e, "result") == "confirmed" ? "ok" : "fail",
                             "t": (s(e, "result") == "confirmed" ? "[확인됨] " : "[확인 못 함] ") + s(e, "note")])
            case "term":
                term.append(["k": s(e, "k"), "t": s(e, "t")])
            case "file":
                let name = s(e, "name")
                var f = ["name": name, "note": name.hasSuffix(".png") || e["img"] != nil ? "그림" : "원고"]
                if let p = e["img"] as? String, let t = thumb(URL(fileURLWithPath: p)) { f["img"] = t; lastImg[key] = (t, name) }
                files[key, default: []].removeAll { $0["name"] == name }
                files[key, default: []].append(f)
            case "package":
                state[key] = s(e, "state")
                files[key, default: []].append(["name": "meta.json", "note": s(e, "state")])
            case "finish": finish = e
            case "fail": failed = true; term.append(["k": "fail", "t": "[FAIL] 작업이 멈췄어요"])
            default: break
            }
        }
        if finish != nil, !running {
            let f = finish!
            term.append(["k": "ok", "t": "[끝] 승인 대기 \((f["made"] as? Int) ?? 0)\(((f["unstaged"] as? Int) ?? 0) > 0 ? " · 승인 탭 못 올림 \((f["unstaged"] as? Int) ?? 0)" : "") · 확인 못 함 \((f["unconfirmed"] as? Int) ?? 0) · 겹침 \((f["overlap"] as? Int) ?? 0) · 실패 \((f["failed"] as? Int) ?? 0)"])
        }

        // 아래 띠: 지금 다루는 한 건의 흐름
        let st = stepSt[cur] ?? [:]
        let steps: [[String: String]] = Self.steps.enumerated().map { i, name in
            var v = st[i] ?? "wait"
            if v == "run", !running { v = failed ? "fail" : "wait" }
            if i == 0, !order.isEmpty { v = "done" }
            return ["name": name, "st": v]
        }

        // 가운데 큰 칸: 그림이 생겼으면 그림 → 확인 결과 → 판단 이유 → 이번 목록
        var preview: [String: Any] = ["kind": "empty", "text": ev.isEmpty ? "아직 Knowledge 작업 기록이 없어요" : "새로 들어온 Knowledge 자료가 없어요"]
        if let img = lastImg[cur] {
            preview = ["kind": "image", "img": img.0, "label": (title[cur] ?? "") + " · " + img.1]
        } else if let v = verifyOf[cur] {
            let checked = ((v["checked"] as? [[String: Any]]) ?? []).map { "· " + (($0["url"] as? String) ?? "") + " — " + (($0["what"] as? String) ?? "") }
            preview = ["kind": "doc", "file": "확인 필요 → " + (s(v, "result") == "confirmed" ? "확인됨" : "확인 못 함"),
                       "title": "왜 확인했나 · " + s(v, "reason"), "text": ([s(v, "note")] + checked).joined(separator: "\n")]
        } else if !cur.isEmpty, let t = title[cur], !t.isEmpty, (st[3] == nil) {
            preview = ["kind": "doc", "file": "겹침 판단", "title": t, "text": why[cur] ?? ""]
        } else if !items.isEmpty {
            preview = ["kind": "items", "items": items.map { it -> [String: String] in
                let k = (it["key"] as? String) ?? ""
                return ["t": (it["concept"] as? String) ?? "", "src": (it["from"] as? String) ?? "",
                        "lane": state[k] ?? (k == cur && running ? "작업 중" : "대기"), "v": (it["verdict"] as? String) ?? ""]
            }]
        }

        let n = order.firstIndex(of: cur).map { $0 + 1 } ?? 0
        let concept = items.first { ($0["key"] as? String) == cur }?["concept"] as? String
        var mission: [String: Any] = ["title": "Dechive.dev - Knowledge", "job": "knowledge",
                                      "tone": failed ? "fail" : (running ? "run" : "done")]
        var sub = [String]()
        if let concept { sub.append(title[cur].flatMap { $0.isEmpty ? nil : $0 } ?? concept) }
        if !order.isEmpty { sub.append("\(n)/\(order.count)건") }
        if !running, let w = EidisStudio.when(started, now: now) { sub.append(w) }
        mission["sub"] = sub.isEmpty ? "새 자료 없음" : sub.joined(separator: " · ")
        if let started { mission["since"] = Int(started.timeIntervalSince1970) }
        return ["mission": mission, "steps": steps, "term": Array(term.suffix(80)), "preview": preview,
                "files": files[cur] ?? [], "running": running]
    }
}

/// desk.py 출력에서 한 줄(JSON)씩 (파이프 읽기는 다른 스레드에서 온다)
final class DeskLineReader: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    func feed(_ chunk: Data) -> [String] {
        lock.lock(); defer { lock.unlock() }
        buffer.append(chunk)
        var out: [String] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...nl)
            if line.hasPrefix("{") { out.append(line) }
        }
        return out
    }
}
