import Foundation

/// Knowledge 승인 탭 다시 올리기 고리 (2026-12-09 DECHIVE "다시 올려도 올라간다는 거잖아 · 그럼 루프를 설계하는 게 맞지").
///
/// - 원고·그림·검사는 통과했는데 아이폰 승인 탭(Sanity 비공개 검토 초안)에 못 올라간 묶음만 다룬다.
/// - 고리: 5분마다 desk.py --restage를 부른다. desk.py가 묶음마다 정한 다음 시각(10분·30분·1시간·3시간·6시간 뒤)이
///   된 것만 한 번 다시 올린다. 다섯 번 다 안 되면 이디스가 말하고 아이폰 승인 탭 '오류'에 남는다.
/// - 아이폰 '다시 올리기' 버튼 = 같은 일을 그 글 하나만 바로 (--restage --slug).
/// - 올리기만 한다. 공개(발행)는 언제나 아이폰 승인 버튼으로만.
@MainActor
enum EidisKnowledgeRestage {
    nonisolated static let requestKind = "knowledgeRestage"
    nonisolated static let interval: TimeInterval = 5 * 60
    private static var lastTick = Date.distantPast
    private static var busy = false

    /// 승인 탭에 못 올라간 묶음 (폰 '오류' 칸): slug · 제목 · 오류 한 줄 · 몇 번 해 봤는지 · 다음 자동 시각("" = 자동 끝)
    nonisolated static func errors(root: URL = EidisKnowledgeDesk.home.appendingPathComponent("packages")) -> [[String: Any]] {
        let fm = FileManager.default
        let folders = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
        var out: [[String: Any]] = []
        for folder in folders {
            guard let meta = json(folder.appendingPathComponent("meta.json")),
                  (meta["state"] as? String ?? "").hasPrefix("승인 대기"),
                  meta["phone"] as? String == "승인 탭에 못 올림",
                  !fm.fileExists(atPath: folder.appendingPathComponent("sanity-stage.json").path) else { continue }
            let job = json(folder.appendingPathComponent("job.json")) ?? [:]
            out.append(["slug": job["slug"] as? String ?? folder.lastPathComponent,
                        "title": job["title"] as? String ?? (meta["concept"] as? String ?? folder.lastPathComponent),
                        "error": meta["stage_error"] as? String ?? "",
                        "attempts": meta["stage_attempts"] as? Int ?? 1,
                        "next": meta["stage_next"] as? String ?? ""])
        }
        return out
    }

    /// 이디스 오류함 (~/.jarvis-lab/errors.json · jarvis/errorbox.py) → 폰 승인 탭 '오류' 칸
    /// 안 풀린 것 전부 + 36시간 안에 혼자 푼 것. 칸마다 지금까지 한 일(시각 · 무엇)을 최근 6줄.
    nonisolated static func box(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".jarvis-lab/errors.json"),
                                now: Date = Date()) -> [[String: Any]] {
        guard let data = try? Data(contentsOf: file),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        let order = ["escalated": 0, "fixing": 1, "retrying": 2, "resolved": 3]
        let kept = rows.filter { r in
            guard r["state"] as? String == "resolved" else { return true }
            guard let u = r["updated"] as? String, let d = iso.date(from: u) else { return false }
            return now.timeIntervalSince(d) < 36 * 3600
        }
        let sorted = kept.sorted { ($0["updated"] as? String ?? "") > ($1["updated"] as? String ?? "") }
            .sorted { (order[$0["state"] as? String ?? ""] ?? 9) < (order[$1["state"] as? String ?? ""] ?? 9) }
        return sorted.prefix(30).map { r in
            let history = (r["history"] as? [[String: Any]] ?? []).suffix(6).map { h -> String in
                let at = (h["at"] as? String ?? "")
                let hm = at.count >= 16 ? String(at.dropFirst(11).prefix(5)) : ""
                return "\(hm) \(h["ev"] as? String ?? "") · \(h["text"] as? String ?? "")"
            }
            return ["id": r["id"] as? String ?? "", "area": r["area"] as? String ?? "", "key": r["key"] as? String ?? "",
                    "title": r["title"] as? String ?? "", "state": r["state"] as? String ?? "", "kind": r["kind"] as? String ?? "",
                    "reason": r["reason"] as? String ?? "", "attempts": r["attempts"] as? Int ?? 0, "fixes": r["fixes"] as? Int ?? 0,
                    "next": r["next"] as? String ?? "", "steps": Array(history)]
        }
    }

    nonisolated private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// 밤 사슬 30초 tick이 부른다: 5분에 한 번. 작업대마다 그 작업대가 안 돌 때만.
    /// 2026-12-09 "전부 싹 고쳐": AI Update(사이트·레터 올리기)도 같은 사다리 — tools/aiupdate/desk.py --restage
    static func tick(now: Date = Date()) async {
        guard now.timeIntervalSince(lastTick) >= interval else { return }
        lastTick = now
        if !EidisKnowledgeDesk.shared.running { _ = await run(area: "Knowledge", slug: nil) }   // 08시 뒤 하루 오류 요약도 여기서
        if !EidisAIUpdateDesk.shared.running, !JarvisLetterDaily.shared.running { _ = await run(area: "AI Update", slug: nil) }
    }

    private static var busyAreas: Set<String> = []

    nonisolated static func script(area: String) -> URL? {
        area == "AI Update" ? EidisAIUpdateDesk.scriptURL : EidisKnowledgeDesk.scriptURL
    }

    /// 다시 올리기 한 번. slug가 있으면 그 글 하나만 바로 (폰 버튼). 결과 {"ok":[…], "fail":[…], "wait":n}
    static func run(area: String = "Knowledge", slug: String?) async -> [String: Any] {
        guard !busyAreas.contains(area) else { return ["error": "이미 다시 올리는 중이에요"] }
        busyAreas.insert(area)
        defer { busyAreas.remove(area) }
        guard let script = script(area: area) else { return ["error": "작업대 스크립트가 없어요"] }
        let args = ["-u", script.path, "--restage"] + (slug.map { ["--slug", $0] } ?? [])
        let python = EidisKnowledgeDesk.pythonPath
        let out: String = await withCheckedContinuation { cont in
            DispatchQueue.global().async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: python)
                p.arguments = args
                var env = ProcessInfo.processInfo.environment
                env["PYTHONIOENCODING"] = "utf-8"
                env.removeValue(forKey: "GITHUB_TOKEN")
                p.environment = env
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                do { try p.run() } catch { cont.resume(returning: ""); return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                cont.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
        // AI Update 작업대는 진행 줄(JSON)도 찍는다 → 마지막 줄이 결과
        let last = out.split(separator: "\n").last.map(String.init) ?? ""
        let res = (try? JSONSerialization.jsonObject(with: Data(last.utf8))) as? [String: Any] ?? ["error": "결과를 못 읽었어요"]
        NSLog("EIDIS restage %@ %@: %@", area, slug ?? "auto", last)
        return res
    }

    @MainActor private final class Pending { var result: [String: Any]? }

    /// 아이폰 '지금 다시 올리기' 요청 {area, slug}. 고치기(claude -p)가 길어지면 75초에 먼저 답하고 결과는 오류함에.
    static func handle(_ request: [String: Any], requestID: String) async -> [String: Any] {
        let area = (request["area"] as? String) == "AI Update" ? "AI Update" : "Knowledge"
        let raw = (request["slug"] as? String ?? "")
        let slug = String(raw.split(separator: ":").first ?? "")
        guard !slug.isEmpty, slug.range(of: #"^[a-z0-9-]{1,120}$"#, options: .regularExpression) != nil else {
            return ["kind": "knowledgeRestageReply", "requestID": requestID, "ok": false, "message": "잘못된 요청"]
        }
        let pending = Pending()
        Task { pending.result = await run(area: area, slug: slug) }
        for _ in 0..<75 {
            if pending.result != nil { break }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard let res = pending.result else {
            return ["kind": "knowledgeRestageReply", "requestID": requestID, "ok": false,
                    "message": "이디스가 고치는 중이에요 · 결과는 오류함에 나와요"]
        }
        let ok = (res["ok"] as? [String] ?? []).contains { $0 == slug || $0.hasPrefix(slug + ":") }
        let item = EidisErrorBox.read().first { ($0["area"] as? String) == area && (($0["key"] as? String) ?? "").hasPrefix(slug) }
        let message = ok ? "승인 탭에 올라갔어요" : (res["error"] as? String)
            ?? (item?["reason"] as? String).map { "또 실패 · " + $0 } ?? "다시 올리지 못했어요"
        return ["kind": "knowledgeRestageReply", "requestID": requestID, "ok": ok, "message": message]
    }
}
