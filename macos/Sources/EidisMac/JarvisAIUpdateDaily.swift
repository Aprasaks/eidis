import Foundation

/// dechive.dev AI Update 매일 초안 (2026-12-04 DECHIVE: "레터 우리 매일 찾는 거 있잖아, 그걸 쓰자").
///
/// - 레터 일일 편집기가 그날 만든 짧은 소식 목록(editorial/daily/<날짜>/briefs.json, 항목마다 공식 원문 링크)에서
///   한국 독자가 검색할 만한 큰 소식 1~2개를 골라 dechive.dev AI Update 형식으로 새로 쓴다. 레터 글을 옮기지 않는다.
/// - 낮에 하루 한 번 (KST 08:00~22:00, 오늘 briefs.json이 생긴 뒤, 레터 편집기가 돌고 있지 않을 때).
/// - Claude(claude -p)는 ~/.jarvis-lab/ai-update 안에서만 쓴다: runs/<날짜>-<slug>/update.md · cover.* · report.md.
///   그림은 레터의 letter-media.mjs(공식 이미지 받기·실제 화면 캡처)만 쓴다 (bin/media.sh가 runs/ 밖 저장을 막는다).
/// - 끝나면 이디스가 직접 검사(--mode check)하고 Sanity에 초안(status draft)으로 올린다 (--mode stage).
///   공개는 DECHIVE가 아이폰 승인 탭에서 승인한 것만 (JarvisMacNearbyCalendar → jarvis-ai-update-publish-approved.mjs).
/// - 표시 시간은 사이트 규칙대로 기록 날짜의 낮 12:00 KST.
/// - 기록: ~/.jarvis-lab/ai-update/days/<날짜>/record.json · 로그: 같은 폴더 run.log
@MainActor
final class JarvisAIUpdateDaily {
    static let shared = JarvisAIUpdateDaily()

    nonisolated static let window = (8 * 60)..<(22 * 60)
    nonisolated static let maxPerDay = 2
    nonisolated static let timeLimit: TimeInterval = 50 * 60
    nonisolated static let home = FileManager.default.homeDirectoryForCurrentUser
    nonisolated static let lab = home.appendingPathComponent(".jarvis-lab/ai-update")
    nonisolated static let runs = lab.appendingPathComponent("runs")
    nonisolated static let days = lab.appendingPathComponent("days")
    nonisolated static let bin = lab.appendingPathComponent("bin")
    nonisolated static let site = home.appendingPathComponent("Documents/ChatGPT/Dechive Site")
    nonisolated static let node = home.appendingPathComponent(".nvm/versions/node/v24.7.0/bin/node").path

    private(set) var running = false
    private var loop: Task<Void, Never>?
    private var process: Process?
    private var watchdog: Task<Void, Never>?

    func start() {
        guard loop == nil else { return }
        let day = Self.dayKey()
        if Self.record(day)["state"] as? String == "running" { Self.updateRecord(day, ["state": "interrupted"]) }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: .seconds(120)) } catch { return }
            }
        }
        NSLog("EIDIS AI Update daily writer active (KST 08:00-22:00, once a day after the letter radar)")
    }

    // MARK: 날짜

    nonisolated static var seoul: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }
    nonisolated static func dayKey(_ date: Date = Date()) -> String {
        let p = seoul.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }
    nonisolated static func minutes(_ date: Date = Date()) -> Int {
        let p = seoul.dateComponents([.hour, .minute], from: date)
        return (p.hour ?? 0) * 60 + (p.minute ?? 0)
    }

    /// 레터가 오늘 만든 짧은 소식 목록 (전용 클론). 없으면 nil.
    nonisolated static func briefsFile(_ day: String, letter: URL = JarvisLetterDaily.work) -> URL? {
        let f = letter.appendingPathComponent("editorial/daily/\(day)/briefs.json")
        guard let data = try? Data(contentsOf: f),
              let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = j["items"] as? [[String: Any]], !items.isEmpty else { return nil }
        return f
    }

    // MARK: 기록

    nonisolated static func recordURL(_ day: String) -> URL { days.appendingPathComponent(day).appendingPathComponent("record.json") }
    nonisolated static func record(_ day: String) -> [String: Any] {
        guard let data = try? Data(contentsOf: recordURL(day)),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [:] }
        return o
    }
    nonisolated static func updateRecord(_ day: String, _ values: [String: Any]) {
        var current = record(day)
        for (k, v) in values { current[k] = v }
        try? FileManager.default.createDirectory(at: recordURL(day).deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: recordURL(day))
        }
    }

    /// 오늘 시작해도 되나 (시험용으로 분리).
    nonisolated static func shouldStart(record: [String: Any], minute: Int, hasBriefs: Bool, letterRunning: Bool) -> Bool {
        guard window.contains(minute), hasBriefs, !letterRunning else { return false }
        let state = record["state"] as? String
        let attempts = record["attempts"] as? Int ?? 0
        return state == nil || (state == "interrupted" && attempts < 2)
    }

    private func tick() async {
        guard !EidisAIUpdateDesk.retiredBriefsWriter else { return }   // 2026-12-08 수집실 → AI Update 작업대로 바뀜
        guard !running, !EidisHold.active() else { return }
        let day = Self.dayKey()
        guard Self.shouldStart(record: Self.record(day), minute: Self.minutes(),
                               hasBriefs: Self.briefsFile(day) != nil,
                               letterRunning: JarvisLetterDaily.shared.running) else { return }
        await launch(day: day, attempts: (Self.record(day)["attempts"] as? Int ?? 0) + 1)
    }

    /// 맥에서 직접 한 번 돌려 보기 (시험·수동). 오늘 기록이 있어도 force면 다시.
    func runNow(force: Bool = false) async -> String {
        let day = Self.dayKey()
        guard !running else { return "이미 쓰고 있어요." }
        guard Self.briefsFile(day) != nil else { return "오늘 레터 짧은 소식이 아직 없어요." }
        if !force, Self.record(day)["state"] != nil { return "오늘은 이미 돌았어요." }
        await launch(day: day, attempts: (Self.record(day)["attempts"] as? Int ?? 0) + 1)
        return "AI Update 초안을 쓰기 시작했어요."
    }

    // MARK: 준비물

    /// 이미 있는 AI Update 제목 (공개 + 우리가 올린 초안) — 같은 소식을 두 번 쓰지 않게.
    nonisolated static func existingTitles() async -> [String] {
        var titles: [String] = []
        var url = URLComponents(string: "https://5e2ms6sb.apicdn.sanity.io/v2026-09-16/data/query/production")!
        url.queryItems = [URLQueryItem(name: "query", value: "*[_type==\"aiUpdate\" && status==\"published\"]|order(publishedAt desc)[0...80].title"),
                          URLQueryItem(name: "perspective", value: "published")]
        if let (data, response) = try? await URLSession.shared.data(from: url.url!),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let result = j["result"] as? [String] { titles += result }
        for receipt in stagedReceipts() { if let t = receipt["title"] as? String { titles.append(t) } }
        return titles
    }

    /// runs/*/sanity-stage.json (우리가 올린 초안 기록)
    nonisolated static func stagedReceipts(root: URL = runs) -> [[String: Any]] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return folders.compactMap { folder in
            guard let v = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  v.isDirectory == true, v.isSymbolicLink != true,
                  let data = try? Data(contentsOf: folder.appendingPathComponent("sanity-stage.json")),
                  var o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  o["kind"] as? String == "aiUpdate" else { return nil }
            o["dir"] = folder.path
            o["published"] = FileManager.default.fileExists(atPath: folder.appendingPathComponent("sanity-publish.json").path)
            return o
        }
    }

    nonisolated static func writeTools() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: bin, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.createDirectory(at: runs, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let media = """
        #!/bin/bash
        # AI Update 그림: 레터의 letter-media.mjs (fetch·shot·og만). 저장은 ~/.jarvis-lab/ai-update/runs/ 안에만.
        set -euo pipefail
        case "${1:-}" in fetch|shot) out="${3:-}";; og) out="";; *) echo "media.sh: fetch | shot | og 만 쓸 수 있어요" >&2; exit 2;; esac
        if [ -n "$out" ]; then
          dir="$(cd "$(dirname "$out")" 2>/dev/null && pwd -P || true)"
          case "$dir/" in "\(runs.path)"/*) ;; *) echo "media.sh: runs/<날짜>-<slug>/ 안에만 저장해요" >&2; exit 2;; esac
        fi
        exec "\(node)" "\(JarvisLetterDaily.work.path)/scripts/letter-media.mjs" "$@"
        """
        let check = """
        #!/bin/bash
        # AI Update 실행 폴더 검사 (Sanity에 올리지 않는다): LOCAL_VALIDATED가 나오면 통과.
        set -euo pipefail
        run="$(cd "${1:?run dir}" && pwd -P)"
        cd "\(site.path)"
        exec "\(node)" node_modules/.bin/sanity exec scripts/jarvis-ai-update-import.mjs -- --run-dir "$run" --mode check
        """
        for (name, text) in [("media.sh", media), ("check.sh", check)] {
            let f = bin.appendingPathComponent(name)
            try text.write(to: f, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.path)
        }
    }

    nonisolated static func brief(day: String, briefs: String, existing: [String]) -> String {
        """
        # AI Update 일일 초안 — \(day) (KST)

        너는 dechive.dev의 AI Update 편집자다. DECHIVE의 맥에서 EIDIS가 너를 실행했다.
        오늘 레터 레이더가 모은 짧은 소식 목록(`days/\(day)/briefs.json`)에서 **한국 독자가 검색할 만한 큰 소식을 최대 \(maxPerDay)개** 골라
        AI Update 초안을 새로 쓴다. 레터 글을 옮기지 말고 공식 원문을 직접 읽고 쓴다.

        ## 고르는 기준
        - 많은 사람이 쓰는 서비스·모델의 출시, 한국 제공 시작, 가격·요금 변화, 무료 공개, 큰 기능 추가를 먼저 고른다.
        - 작은 개발 도구 소식, 이미 다룬 소식(아래 목록과 같은 내용)은 고르지 않는다. 쓸 만한 게 없으면 0개도 괜찮다.
        - 이미 있는 AI Update 제목:
        \(existing.prefix(80).map { "  - " + $0 }.joined(separator: "\n"))

        ## 지켜야 할 것
        - 공식 원문(briefs.json의 url, 필요하면 같은 회사의 공식 문서)을 WebFetch로 직접 읽고, 거기서 확인한 사실만 쓴다. 추측·소문을 쓰지 않는다.
        - 써 보지 않은 것을 써 봤다고 쓰지 않는다. '테스트 전', '써보지 않았다' 같은 문장도 쓰지 않는다.
        - 공식 발표 날짜를 확인해 본문 첫 섹션에 적는다. 확인 못 한 것은 '미확인'이라고 쓴다.
        - 사람 이름·회사 이름·숫자·가격은 원문 그대로. 한국어로 쓴다.

        ## 만들 것 (소식마다 폴더 하나)
        폴더: `runs/\(day)-<slug>/` (slug는 영어 소문자-하이픈, 60자 이하, 예: gemini-tasks-korea-free-launch)

        1. `update.md`
        ```
        ---
        title: "회사, 무엇을 했다…핵심 한 줄"      # 120자 이하
        summary: "두세 문장 요약"                  # 20~240자
        slug: <slug>
        date: \(day)
        official_link: https://...                 # 가장 중요한 공식 원문
        official_link_label: "회사 — 문서 이름"     # 60자 이하
        cover:
          file: cover.webp
          alt: "무엇이 보이는지 구체적으로 (5~150자, '로고'만 쓰지 않는다)"
          caption: "출처: 회사 공식 페이지 (실제 화면 캡처)"   # 실제 출처를 적는다
        images: []                                   # 본문 그림을 더 넣으면 [{file, alt, caption}]
        # 표지는 발표 내용이 보이는 실제 화면(제품 화면·발표 페이지 캡처)을 먼저 찾고, 그런 그림이 정말 없을 때만 공식 OG 이미지·로고를 쓴다.
        ---
        # 상세 내용
        ## 발표일과 조사 기준
        공식 발표일, DECHIVE 기록일(\(day) 낮 12:00 KST), 제공 범위(나라·요금제·플랫폼)를 짧게.
        ## 무엇이 발표됐는가
        ## (필요한 만큼 h2·h3 섹션, 문단은 짧게)
        # 무엇이 바뀌는가
        ## 기존 방식
        ## 변경된 방식
        ## 실제 영향 — DECHIVE 해석
        # 이 변화로 무엇을 할 수 있는가
        ### 활용 사례 A — ...
        적합한 사용자: ... / 어떻게 시작하나 / 주의점: ...
        (2~3개)
        ```
        - 쓸 수 있는 마크다운: `##`·`###` 제목, 문단, `-`·`1.` 목록(한 단계만), `**굵게**`, `[글자](https://...)` 링크, `>` 인용.
          표·각주·HTML·이미지 링크 외의 그림 문법은 쓰지 않는다. `#`(h1)은 위 세 덩어리 이름에만 쓴다.
        - 본문에 공식 원문 링크를 한두 번 자연스럽게 건다.
        - 분량: 상세 내용 900~1800자, 나머지 두 덩어리는 각 500~1200자.

        2. 그림 `cover.webp` (실제 그림만):
           - `bin/media.sh og <공식 URL>` 로 공식 이미지 후보를 보고 `bin/media.sh fetch <이미지 URL> runs/\(day)-<slug>/cover.webp`
           - 마땅치 않으면 `bin/media.sh shot <공식 URL> runs/\(day)-<slug>/cover.webp` (실제 화면 캡처)
           - 저장한 그림은 Read로 직접 열어 소식과 맞는지, 쿠키 배너·빈 화면이 아닌지 확인한다. 아니면 다시 받는다.
           - 그림을 만들어 내지(생성) 않는다.
           - 셸 명령은 위 모양 그대로 한 번에 하나씩만 쓴다. `cd`·`&&`·`;`·파이프·`2>&1`을 붙이거나 여러 명령을 묶으면 막힌다.
           - 그래도 막히면 멈추지 말고 report.md에 `커버 이미지 출처: <이미지 URL 또는 캡처할 공식 URL>` 한 줄을 남긴다. 이디스가 대신 받는다.

        3. `report.md` — 아래 두 줄을 그대로 포함 (확인했을 때만 pass/ready):
        ```
        official source check: pass
        final package status: ready
        ```
        그 아래에 읽은 공식 원문 URL 목록과 확인한 핵심 사실을 적는다.

        4. 검사: `bin/check.sh runs/\(day)-<slug>` 가 LOCAL_VALIDATED를 낼 때까지 고친다.
           (Sanity 등록은 네가 하지 않는다. 끝나면 이디스가 한다.)

        ## 마지막 응답
        첫 줄: `RESULT: AI Update 초안 N편` 또는 `RESULT: 초안 없음 · 이유`
        그 아래: 고른 소식 제목과 slug, 고르지 않은 주요 후보와 이유 한 줄씩.

        ## 오늘 목록 (briefs.json 원문)
        ```json
        \(briefs)
        ```
        """
    }

    // MARK: 실행

    private func launch(day: String, attempts: Int) async {
        let fm = FileManager.default
        guard let claude = JarvisCarouselRunner.claudeExecutable() else {
            Self.updateRecord(day, ["state": "failed", "error": "claude CLI not found"])
            return
        }
        guard let briefsURL = Self.briefsFile(day), let briefs = try? String(contentsOf: briefsURL, encoding: .utf8) else { return }
        running = true
        Self.updateRecord(day, ["state": "running", "attempts": attempts, "startedAt": Date().timeIntervalSince1970])
        let existing = await Self.existingTitles()
        let dayDir = Self.days.appendingPathComponent(day)
        do {
            try Self.writeTools()
            try fm.createDirectory(at: dayDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try briefs.write(to: dayDir.appendingPathComponent("briefs.json"), atomically: true, encoding: .utf8)
            try Self.brief(day: day, briefs: briefs, existing: existing)
                .write(to: dayDir.appendingPathComponent("BRIEF.md"), atomically: true, encoding: .utf8)
        } catch {
            running = false
            Self.updateRecord(day, ["state": "failed", "error": "setup failed"])
            return
        }
        let log = dayDir.appendingPathComponent("run.log")
        fm.createFile(atPath: log.path, contents: nil)
        let result = dayDir.appendingPathComponent("result.md")
        let prompt = "days/\(day)/BRIEF.md를 처음부터 끝까지 읽고 그대로 따른다. 작업 폴더는 지금 폴더(~/.jarvis-lab/ai-update)이고, 쓰는 것은 runs/ 안에만 둔다."
        // 2026-12-05 작업실 라이브: claude-live 래퍼로 동작을 days/<day>/stream.jsonl에 (결과 글은 예전처럼 stdout → result.md)
        EidisLive.installWrapper()
        fm.createFile(atPath: dayDir.appendingPathComponent("stream.jsonl").path, contents: nil)
        let p = Process()
        p.executableURL = EidisLive.wrapper
        p.currentDirectoryURL = Self.lab
        p.arguments = ["-p", prompt,
                       "--permission-mode", "acceptEdits",
                       "--allowedTools", "Read,Write,Edit,Glob,Grep,WebFetch,WebSearch,Bash(bin/media.sh:*),Bash(bin/check.sh:*),Bash(./bin/media.sh:*),Bash(./bin/check.sh:*),Bash(bash bin/media.sh:*),Bash(bash bin/check.sh:*),Bash(\(Self.bin.path)/media.sh:*),Bash(\(Self.bin.path)/check.sh:*)",
                       "--disallowedTools", "NotebookEdit",
                       "--max-turns", "150",
                       "--output-format", "text",
                       "--no-session-persistence"]
        var env = ProcessInfo.processInfo.environment
        for key in Array(env.keys) where ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "SANITY", "VERCEL", "GEMINI",
                                          "ELEVENLABS", "META", "SECRET"].contains(where: { key.uppercased().contains($0) }) {
            env.removeValue(forKey: key)
        }
        let claudeDir = URL(fileURLWithPath: claude).deletingLastPathComponent().path
        env["PATH"] = [claudeDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["TZ"] = "Asia/Seoul"
        env["EIDIS_REAL_CLAUDE"] = claude
        env["EIDIS_STREAM"] = dayDir.appendingPathComponent("stream.jsonl").path
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        fm.createFile(atPath: result.path, contents: nil)
        let out = FileHandle(forWritingAtPath: result.path)
        let err = FileHandle(forWritingAtPath: log.path)
        p.standardOutput = out ?? FileHandle.nullDevice
        p.standardError = err ?? FileHandle.nullDevice
        p.terminationHandler = { proc in
            let code = proc.terminationStatus
            try? out?.close(); try? err?.close()
            Task { @MainActor in await JarvisAIUpdateDaily.shared.finished(code: code, day: day) }
        }
        do { try p.run() } catch {
            running = false
            Self.updateRecord(day, ["state": "failed", "error": "claude did not start"])
            return
        }
        process = p
        NSLog("EIDIS AI Update writer started (%@)", day)
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.timeLimit))
            guard let self, let proc = self.process, proc.isRunning else { return }
            proc.terminate()
        }
    }

    private func finished(code: Int32, day: String) async {
        watchdog?.cancel()
        process = nil
        let dayDir = Self.days.appendingPathComponent(day)
        let text = (try? String(contentsOf: dayDir.appendingPathComponent("result.md"), encoding: .utf8)) ?? ""
        let resultLine = text.split(separator: "\n").map(String.init)
            .map { $0.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("RESULT:") }?
            .replacingOccurrences(of: "RESULT:", with: "").trimmingCharacters(in: .whitespaces) ?? ""
        // 오늘 폴더 중 아직 안 올린 것을 이디스가 검사·등록한다 (하루 최대 maxPerDay편)
        let folders = ((try? FileManager.default.contentsOfDirectory(at: Self.runs, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(day + "-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var staged: [String] = [], failed: [String] = []
        for folder in folders.prefix(Self.maxPerDay) {
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent("sanity-stage.json").path) {
                staged.append(folder.lastPathComponent); continue
            }
            await Self.ensureCover(folder)
            let ok = await Self.stage(folder)
            if ok { staged.append(folder.lastPathComponent) } else { failed.append(folder.lastPathComponent) }
        }
        running = false
        let titles = Self.stagedReceipts().filter { ($0["dir"] as? String).map { staged.contains(URL(fileURLWithPath: $0).lastPathComponent) } ?? false }
            .compactMap { $0["title"] as? String }
        Self.updateRecord(day, ["state": code == 0 ? "done" : "failed", "exitCode": Int(code), "summary": resultLine,
                                "staged": staged, "stageFailed": failed, "finishedAt": Date().timeIntervalSince1970])
        if !titles.isEmpty {
            let list = titles.map { "'\($0)'" }.joined(separator: ", ")
            JarvisCompletionNotices.shared.announce(agent: "AI Update",
                                                    text: "AI Update 초안 \(titles.count)편을 올렸어요. \(list). 아이폰 승인 탭에서 보고 승인하면 dechive.dev에 나가요.",
                                                    pushTitle: "AI Update 초안 \(titles.count)편 승인 대기")
        } else if code != 0 || !failed.isEmpty {
            JarvisPushNotifier.shared.send(title: "AI Update 초안 실패",
                                           body: "오늘 AI Update 초안을 올리지 못했어요. 기록: ~/.jarvis-lab/ai-update/days/\(day)/",
                                           page: "core")
        }
        NSLog("EIDIS AI Update writer finished (code %d): %@ · staged %d", code, resultLine, staged.count)
    }

    /// 2026-12-05: 글쓴이(claude -p)의 media.sh 명령이 막혀 표지 없이 끝났고, 두 편 다 등록에 실패했다.
    /// 표지가 없으면 이디스가 report.md에 적힌 출처로 직접 받는다: 그림 URL이면 fetch, 아니면 첫 공식 URL을 shot.
    nonisolated static func coverSource(report: String) -> (mode: String, url: String)? {
        let stop = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "()<>[]\"'`"))
        let urls = report.components(separatedBy: stop).filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:")) }
        if let img = urls.first(where: { $0.lowercased().range(of: #"\.(png|jpe?g|webp|gif)(\?|$)"#, options: .regularExpression) != nil }) {
            return ("fetch", img)
        }
        return urls.first.map { ("shot", $0) }
    }

    nonisolated static func ensureCover(_ folder: URL) async {
        let cover = folder.appendingPathComponent("cover.webp")
        guard !FileManager.default.fileExists(atPath: cover.path),
              let report = try? String(contentsOf: folder.appendingPathComponent("report.md"), encoding: .utf8),
              let src = coverSource(report: report) else { return }
        let log = folder.appendingPathComponent("cover-eidis.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let _: Int32 = await withCheckedContinuation { continuation in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.currentDirectoryURL = lab
            p.arguments = [bin.appendingPathComponent("media.sh").path, src.mode, src.url, cover.path]
            let h = FileHandle(forWritingAtPath: log.path)
            p.standardOutput = h ?? FileHandle.nullDevice
            p.standardError = h ?? FileHandle.nullDevice
            p.terminationHandler = { proc in try? h?.close(); continuation.resume(returning: proc.terminationStatus) }
            do { try p.run() } catch { continuation.resume(returning: -1) }
        }
        NSLog("EIDIS AI Update: cover by EIDIS (%@) %@", src.mode, FileManager.default.fileExists(atPath: cover.path) ? "ok" : "failed")
    }

    /// 검사(check) 뒤 Sanity 초안 등록(stage). 성공하면 sanity-stage.json이 생긴다.
    nonisolated static func stage(_ folder: URL) async -> Bool {
        for mode in ["check", "stage"] {
            let code: Int32 = await withCheckedContinuation { continuation in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: node)
                p.currentDirectoryURL = site
                p.arguments = [site.appendingPathComponent("node_modules/.bin/sanity").path, "exec",
                               site.appendingPathComponent("scripts/jarvis-ai-update-import.mjs").path,
                               "--with-user-token", "--", "--run-dir", folder.path, "--mode", mode]
                let log = folder.appendingPathComponent("stage-\(mode).log")
                FileManager.default.createFile(atPath: log.path, contents: nil)
                let h = FileHandle(forWritingAtPath: log.path)
                p.standardOutput = h ?? FileHandle.nullDevice
                p.standardError = h ?? FileHandle.nullDevice
                p.terminationHandler = { proc in try? h?.close(); continuation.resume(returning: proc.terminationStatus) }
                do { try p.run() } catch { continuation.resume(returning: -1) }
            }
            if code != 0 { return false }
        }
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("sanity-stage.json").path)
    }

    // MARK: 아이폰 승인 목록에 끼우기 (Knowledge 검토 목록과 같은 모양)

    /// 아직 공개 안 된 AI Update 초안. 폰은 Knowledge 검토 카드와 같은 화면으로 보여 준다.
    nonisolated static func phoneReviews(root: URL = runs) -> [[String: Any]] {
        stagedReceipts(root: root).compactMap { r in
            guard r["published"] as? Bool != true,
                  let slug = r["slug"] as? String, let rev = r["rev"] as? String,
                  let title = r["title"] as? String, let dir = r["dir"] as? String,
                  let assets = r["assets"] as? [String: String],
                  let raw = try? String(contentsOf: URL(fileURLWithPath: dir).appendingPathComponent("update.md"), encoding: .utf8),
                  raw.utf8.count < 45_000 else { return nil }
            // 머리말은 빼고 본문만 (요약은 맨 위에)
            var article = raw
            if raw.hasPrefix("---"), let end = raw.range(of: "\n---\n", range: raw.index(raw.startIndex, offsetBy: 3)..<raw.endIndex) {
                article = String(raw[end.upperBound...])
            }
            let summary = (raw.range(of: #"summary:\s*"?([^\n"]+)"#, options: .regularExpression)
                .map { String(raw[$0]) } ?? "").replacingOccurrences(of: "summary:", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            return ["slug": slug, "rev": rev, "title": "AI Update · " + title,
                    "article": (summary.isEmpty ? "" : summary + "\n\n") + article,
                    "assets": assets, "checkedAt": r["checkedAt"] as? String ?? "", "kind": "aiUpdate"]
        }
        .sorted { ($0["checkedAt"] as? String ?? "") < ($1["checkedAt"] as? String ?? "") }
    }

    /// 폰 승인(slug + rev)이 AI Update 초안을 가리키나
    nonisolated static func isStaged(slug: String, rev: String, root: URL = runs) -> Bool {
        stagedReceipts(root: root).contains { $0["slug"] as? String == slug && $0["rev"] as? String == rev && $0["published"] as? Bool != true }
    }
}
