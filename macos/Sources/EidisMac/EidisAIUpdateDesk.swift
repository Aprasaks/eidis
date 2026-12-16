import Foundation

/// 2026-12-08 DECHIVE: AI Update 작업대 — "dechive.dev랑 레터는 같아도 돼. 다만 문체나 이런 게 다를 뿐이지."
///  - 설계: docs/ai-update/AI_UPDATE_DESIGN.md · 실행: Resources/aiupdate_desk.py (tools/aiupdate/desk.py)
///  - 소식 하나 = 확인 한 번 = 사실 카드(facts.json) 하나 → 글 두 벌: dechive.dev(update.md) · 레터(letter/<slug>.ko.md)
///  - 승인 직전에서 멈춘다: dechive는 Sanity 비공개 초안(아이폰 AI Update 탭), 레터는 레터 저장소 초안 pending(아이폰 Letter 탭).
///  - 작업실은 하나: 수집 → AI Update → Knowledge 순서로 같은 다섯 칸 화면이 일만 바꿔 보여 준다 (위 띠 제목이 바뀜).
///  - 하루 한도 없음, 한 번에 최대 10건 (Knowledge와 같음). 실행: 수집 뒤 스스로(일시 정지 중엔 안 함) · 말 "AI 업데이트 작업 시작" · jarvis-mac://board?name=aiUpdateDesk
@MainActor
final class EidisAIUpdateDesk {
    static let shared = EidisAIUpdateDesk()
    /// 레터 레이더 briefs.json에서 고르던 예전 낮 작성기는 멈춘다 (수집은 한 곳 · 수집실).
    nonisolated static let retiredBriefsWriter = true

    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/ai-update/desk")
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

    nonisolated static func lastRunAt() -> Date? {
        (try? eventsFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// "AI 업데이트 작업 시작", "에이아이 업데이트 작업 돌려"
    nonisolated static func isRunRequest(_ text: String) -> Bool {
        let t = text.lowercased().replacingOccurrences(of: " ", with: "")
        guard ["aiupdate", "ai업데이트", "에이아이업데이트"].contains(where: t.contains), t.contains("작업") else { return false }
        return t.range(of: #"작업(을|를)?(시작|해|돌려|돌리|하자|해줘|부탁)"#, options: .regularExpression) != nil
    }

    private var script: URL? { Self.scriptURL }

    /// 2026-12-09 오류함 다시 올리기(EidisKnowledgeRestage)도 같은 스크립트를 부른다
    nonisolated static var scriptURL: URL? {
        if let bundled = Bundle.main.url(forResource: "aiupdate_desk", withExtension: "py") { return bundled }
        let dev = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../tools/aiupdate/desk.py").standardizedFileURL
        return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
    }

    private var python: String {
        for p in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"] where FileManager.default.isExecutableFile(atPath: p) { return p }
        return "/usr/bin/python3"
    }

    /// then: 끝나면 이어서 할 일 (수집 뒤에는 Knowledge 작업대)
    @discardableResult
    func start(reason: String, dry: Bool = false, then: (@MainActor () -> Void)? = nil) -> Bool {
        guard !running, !JarvisCollector.shared.running, !EidisKnowledgeDesk.shared.running,
              !JarvisLetterDaily.shared.running, !JarvisAIUpdateDaily.shared.running, let script else { return false }
        try? JarvisAIUpdateDaily.writeTools()          // bin/media.sh · bin/check.sh (글쓴이가 쓰는 두 도구)
        running = true
        events = []
        startedAt = Date()
        EidisStudio.shared.watchWork()   // 2026-12-16 집필실이 진행을 실시간으로 받아 적게
        NSLog("EIDIS AI Update desk: start (%@)", reason)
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
            for line in reader.feed(chunk) { Task { @MainActor in EidisAIUpdateDesk.shared.events.append(line) } }
        }
        err.fileHandleForReading.readabilityHandler = { handle in _ = handle.availableData }
        p.terminationHandler = { proc in
            out.fileHandleForReading.readabilityHandler = nil
            let tail = reader.feed(out.fileHandleForReading.readDataToEndOfFile())
            err.fileHandleForReading.readabilityHandler = nil
            let code = proc.terminationStatus
            Task { @MainActor in
                let me = EidisAIUpdateDesk.shared
                me.events += tail
                if !me.events.contains(where: { $0.contains(#""event": "finish""#) }) { me.events.append(#"{"event": "fail"}"#) }
                me.running = false
                me.process = nil
                NSLog("EIDIS AI Update desk: exit %d (%d lines)", code, me.events.count)
                if me.events.contains(where: { $0.contains(#""event": "step""#) || $0.contains(#""event": "fail""#) }) {
                    try? FileManager.default.createDirectory(at: Self.home, withIntermediateDirectories: true)
                    try? (me.events.joined(separator: "\n") + "\n").write(to: Self.eventsFile, atomically: true, encoding: .utf8)
                }
                me.announce()
                EidisStudio.shared.pushLive()
                then?()
            }
        }
        do { try p.run(); process = p } catch {
            running = false
            NSLog("EIDIS AI Update desk: launch failed %@", error.localizedDescription)
            return false
        }
        return true
    }

    /// 승인 대기로 올린 게 있으면 이디스가 먼저 말한다
    private func announce() {
        let ev = events.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        let made = ev.filter { $0["event"] as? String == "package" && (($0["site"] as? Bool) == true || ($0["letter"] as? Bool) == true) }
        guard !made.isEmpty else { return }
        let site = made.filter { ($0["site"] as? Bool) == true }.count
        let letter = made.filter { ($0["letter"] as? Bool) == true }.count
        JarvisCompletionNotices.shared.announce(agent: "AI Update",
                                                text: "AI Update 소식 \(made.count)건을 확인해서 글을 만들었어요. dechive.dev \(site)편, 레터 \(letter)편이 아이폰 승인 탭에 있어요.",
                                                pushTitle: "AI Update \(made.count)건 승인 대기")
    }

    // MARK: 현황 화면 (다섯 칸)

    nonisolated static let steps = ["받기", "고르기", "직접 확인", "사실 카드", "그림 · 글 두 벌", "검사", "승인 대기"]
    nonisolated static let stepIndex = ["pick": 1, "verify": 2, "facts": 3, "write": 4, "check": 5, "ready": 6]

    nonisolated static func live(_ lines: [String], running: Bool, started: Date?, now: Date,
                                 thumb: (URL) -> String? = { _ in nil }) -> [String: Any] {
        let ev: [[String: Any]] = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        func s(_ e: [String: Any], _ k: String) -> String { (e[k] as? String) ?? "" }
        var items: [[String: Any]] = [], order: [String] = []
        var state: [String: String] = [:], title: [String: String] = [:], why: [String: String] = [:]
        var stepSt: [String: [Int: String]] = [:], files: [String: [[String: String]]] = [:], lastImg: [String: (String, String)] = [:]
        var verifyOf: [String: [String: Any]] = [:], factsOf: [String: [String: Any]] = [:]
        var term: [[String: String]] = [], cur = "", failed = false, finish: [String: Any]?
        for e in ev {
            let key = s(e, "key")
            switch s(e, "event") {
            case "begin":
                items = (e["items"] as? [[String: Any]]) ?? []
                order = items.map { ($0["key"] as? String) ?? "" }
                term.append(["k": "cmd", "t": "$ python3 aiupdate_desk.py"])
                term.append(["k": "info", "t": "이미 쓴 글 \((e["existing"] as? Int) ?? 0)편 기억 · 새 소식 \(items.count)건"])
            case "step":
                cur = key
                if let i = stepIndex[s(e, "step")] { stepSt[key, default: [:]][i] = s(e, "st") }
                if stepSt[key]?[0] == nil { stepSt[key, default: [:]][0] = "done" }
            case "pick":
                title[key] = s(e, "title"); why[key] = s(e, "why")
                let d = s(e, "decision")
                if d != "new" { state[key] = d == "dup" ? "이미 씀" + (s(e, "with").isEmpty ? "" : " · " + s(e, "with")) : "안 씀" }
                term.append(["k": d == "new" ? "ok" : "dim", "t": (d == "new" ? "[쓸 소식] " : d == "dup" ? "[이미 씀] " : "[안 씀] ") + s(e, "why")])
            case "verify":
                verifyOf[key] = e
                term.append(["k": s(e, "result") == "confirmed" ? "ok" : "fail",
                             "t": (s(e, "result") == "confirmed" ? "[확인됨] " : "[확인 못 함] ") + s(e, "note")])
            case "facts":
                factsOf[key] = e
                term.append(["k": "info", "t": "사실 카드 · 사실 \((e["facts"] as? Int) ?? 0)개 · 모름 \((e["unknowns"] as? Int) ?? 0)개 · 발표 \(s(e, "announced"))"])
            case "term":
                term.append(["k": s(e, "k"), "t": s(e, "t")])
            case "file":
                let name = s(e, "name")
                var f = ["name": name, "note": e["img"] != nil ? "그림" : name.hasPrefix("letter") ? "레터" : name == "facts.json" ? "사실 카드" : "원고"]
                if let p = e["img"] as? String, let t = thumb(URL(fileURLWithPath: p)) { f["img"] = t; lastImg[key] = (t, name) }
                files[key, default: []].removeAll { $0["name"] == name }
                files[key, default: []].append(f)
            case "package":
                state[key] = s(e, "state")
                files[key, default: []].append(["name": "desk-meta.json", "note": s(e, "state")])
            case "finish": finish = e
            case "fail": failed = true; term.append(["k": "fail", "t": "[FAIL] 작업이 멈췄어요"])
            default: break
            }
        }
        if let f = finish, !running {
            term.append(["k": "ok", "t": "[끝] 승인 대기 \((f["made"] as? Int) ?? 0) · 확인 못 함 \((f["unconfirmed"] as? Int) ?? 0) · 이미 씀 \((f["dup"] as? Int) ?? 0) · 안 씀 \((f["skip"] as? Int) ?? 0) · 실패 \((f["failed"] as? Int) ?? 0)"])
        }
        let st = stepSt[cur] ?? [:]
        let steps: [[String: String]] = Self.steps.enumerated().map { i, name in
            var v = st[i] ?? "wait"
            if v == "run", !running { v = failed ? "fail" : "wait" }
            if i == 0, !order.isEmpty { v = "done" }
            return ["name": name, "st": v]
        }
        var preview: [String: Any] = ["kind": "empty", "text": ev.isEmpty ? "아직 AI Update 작업 기록이 없어요" : "새로 들어온 AI Update 소식이 없어요"]
        if let img = lastImg[cur] {
            preview = ["kind": "image", "img": img.0, "label": (title[cur] ?? "") + " · " + img.1]
        } else if let f = factsOf[cur] {
            preview = ["kind": "doc", "file": "facts.json · 사실 카드", "title": s(f, "headline"),
                       "text": "발표일 \(s(f, "announced")) · 확인된 사실 \((f["facts"] as? Int) ?? 0)개 · 공식 자료에 없음 \((f["unknowns"] as? Int) ?? 0)개"]
        } else if let v = verifyOf[cur] {
            let checked = ((v["checked"] as? [String]) ?? []).map { "· " + $0 }
            preview = ["kind": "doc", "file": "직접 확인 → " + (s(v, "result") == "confirmed" ? "확인됨" : "확인 못 함"),
                       "title": "왜 확인했나 · " + s(v, "reason"), "text": ([s(v, "note")] + checked).joined(separator: "\n")]
        } else if !cur.isEmpty, let t = title[cur], !t.isEmpty {
            preview = ["kind": "doc", "file": "고르기", "title": t, "text": why[cur] ?? ""]
        } else if !items.isEmpty {
            preview = ["kind": "items", "items": items.map { it -> [String: String] in
                let k = (it["key"] as? String) ?? ""
                return ["t": (it["title"] as? String) ?? "", "src": (it["source"] as? String) ?? "",
                        "lane": state[k] ?? (k == cur && running ? "작업 중" : "대기"), "v": (it["verdict"] as? String) ?? ""]
            }]
        }
        let n = order.firstIndex(of: cur).map { $0 + 1 } ?? 0
        let raw = items.first { ($0["key"] as? String) == cur }?["title"] as? String
        var mission: [String: Any] = ["title": "Dechive.dev - AI Update", "job": "aiUpdate",
                                      "tone": failed ? "fail" : (running ? "run" : "done")]
        var sub = [String]()
        if let raw { sub.append(title[cur].flatMap { $0.isEmpty ? nil : $0 } ?? raw) }
        if !order.isEmpty { sub.append("\(n)/\(order.count)건") }
        if !running, let w = EidisStudio.when(started, now: now) { sub.append(w) }
        mission["sub"] = sub.isEmpty ? "새 소식 없음" : sub.joined(separator: " · ")
        if let started { mission["since"] = Int(started.timeIntervalSince1970) }
        return ["mission": mission, "steps": steps, "term": Array(term.suffix(80)), "preview": preview,
                "files": files[cur] ?? [], "running": running]
    }
}
