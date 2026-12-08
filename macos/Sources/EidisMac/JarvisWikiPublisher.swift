import Foundation

/// 맥 편집실에서 발행 → 공개 사이트 자동 반영 (2026-11-29, AWS 이전).
///
/// 2분마다:
///   1. 맥 DB의 공개 뷰를 읽기 전용 역할(kg_public_http)로 content/ 스냅샷에 내보낸다.
///   2. content/ 가 바뀌었으면 그 폴더만 커밋해 GitHub(Aprasaks/dechive-wiki-site)에 push → Vercel이 배포.
///   3. 공개 주소에서 바뀐 글이 실제로 보일 때까지 확인하고, 자비스 목소리와 폰 알림으로 알린다.
/// 초안·검토 데이터는 공개 뷰에 없으므로 내보내지지 않는다. 실패하면 다음 회차에 다시 시도하고,
/// 강제 push나 기록 덮어쓰기는 하지 않는다.
@MainActor
final class JarvisWikiPublisher: ObservableObject {
    static let shared = JarvisWikiPublisher()

    /// 2026-11-29 21:20 도메인 전환 완료: dechive.wiki는 Vercel(dechive-wiki-site)에서 나온다.
    nonisolated static let publicBase = "https://dechive.wiki"
    nonisolated static let interval: Duration = .seconds(120)

    @Published private(set) var lastCheckAt: Date?
    @Published private(set) var lastDeployAt: Date?
    @Published private(set) var lastDeployed: [String] = []
    @Published private(set) var status: String = "대기"
    @Published private(set) var failing = false

    private var loop: Task<Void, Never>?
    private var running = false
    private var lastAlertedError: String?

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                do { try await Task.sleep(for: Self.interval) } catch { return }
            }
        }
        NSLog("EIDIS wiki publisher active (every 2 min: export → commit content/ → push → Vercel)")
    }

    func tick() async {
        guard !running else { return }
        running = true
        defer { running = false; lastCheckAt = Date() }

        let repo = JarvisWikiStore.siteRepo.path
        let before = Self.readSnapshot(at: JarvisWikiStore.siteRepo.appendingPathComponent("content/snapshot.json"))
        guard await JarvisWikiStore.exportSnapshot() else {
            fail("스냅샷 내보내기 실패 (위키 DB 확인 필요)")
            return
        }
        guard let porcelain = await Self.git(["-C", repo, "status", "--porcelain", "--", "content"]) else {
            fail("git 상태 확인 실패")
            return
        }
        let dirty = !porcelain.out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // 커밋은 했는데 push가 거절된 채 남은 것(12/01 Lucretius)도 다시 올린다.
        let unpushed = Int((await Self.git(["-C", repo, "rev-list", "--count", "@{u}..HEAD"]))?.out
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        guard dirty || unpushed > 0 else {
            status = "변경 없음"
            failing = false
            return
        }

        let after = Self.readSnapshot(at: JarvisWikiStore.siteRepo.appendingPathComponent("content/snapshot.json"))
        let changes = Self.changedEntries(before: before, after: after)
        let titles = changes.map(\.title)
        let message = titles.isEmpty ? "위키 공개 내용 반영" : "위키 발행 반영: " + titles.joined(separator: ", ")

        status = "배포 중…"
        let commitSteps: [[String]] = dirty ? [["-C", repo, "add", "--", "content"],
                                               ["-C", repo, "commit", "-q", "-m", message, "--", "content"]] : []
        for args in commitSteps + [
                     // 12/01: 다른 곳(파비콘 커밋)이 먼저 push해 Lucretius 배포가 거절됐다. 받아서 올린다.
                     ["-C", repo, "pull", "-q", "--rebase", "--autostash", "origin", "main"],
                     ["-C", repo, "push", "-q", "origin", "main"]] {
            guard let r = await Self.git(args), r.ok else {
                if args.contains("--rebase") { _ = await Self.git(["-C", repo, "rebase", "--abort"]) }
                fail("배포 실패: git " + (args.dropFirst(2).first ?? ""))
                return
            }
        }

        // Vercel이 새 버전을 올릴 때까지(최대 6분) 바뀐 글의 새 리비전이 보이는지 확인한다.
        let live = await Self.waitUntilLive(changes)
        lastDeployAt = Date()
        lastDeployed = titles
        failing = false
        lastAlertedError = nil
        status = live ? "배포 완료" : "push 완료 · 사이트 반영 확인 중"
        let what = titles.isEmpty ? "위키 공개 내용" : "위키 글 " + titles.map { "'\($0)'" }.joined(separator: ", ")
        let text = live ? "\(what)이 사이트에 올라갔어요." : "\(what)을 배포했어요. 사이트 반영은 아직 확인 중이에요."
        JarvisCompletionNotices.shared.announce(agent: "WIKI", text: text, pushTitle: "EIDIS · DECHIVE.WIKI")
    }

    private func fail(_ message: String) {
        status = message
        failing = true
        NSLog("EIDIS wiki publisher: %@", message)
        // 같은 오류는 한 번만 알린다 (2분마다 폰이 울리지 않게).
        guard lastAlertedError != message else { return }
        lastAlertedError = message
        JarvisCompletionNotices.shared.announce(agent: "WIKI", text: "위키 " + message + ". 다음 확인 때 다시 시도해요.",
                                               pushTitle: "EIDIS · DECHIVE.WIKI")
    }

    // MARK: - Snapshot diff

    struct Entry: Equatable { let id: String; let title: String; let version: Int; var revision: String = "" }

    nonisolated static func readSnapshot(at url: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[String: Any]] else { return [:] }
        var map: [String: Entry] = [:]
        for e in entries {
            guard let id = e["entity_id"] as? String else { continue }
            let title = (e["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            map[id] = Entry(id: id, title: title, version: (e["version"] as? NSNumber)?.intValue ?? 0,
                            revision: e["revision_id"] as? String ?? "")
        }
        return map
    }

    /// 새로 생긴 글, 리비전이 올라간 글. (내려간 글은 제목 없이 "공개 내용 반영"으로만 커밋된다.)
    nonisolated static func changedEntries(before: [String: Entry], after: [String: Entry]) -> [Entry] {
        after.values.filter { e in before[e.id].map { $0.version != e.version || $0.title != e.title } ?? true }
            .sorted { $0.title < $1.title }
    }

    nonisolated static func waitUntilLive(_ changes: [Entry]) async -> Bool {
        guard !changes.isEmpty else { return true }
        for _ in 0..<24 {
            try? await Task.sleep(for: .seconds(15))
            var all = true
            for e in changes {
                guard let url = URL(string: publicBase + "/knowledge/" + e.id),
                      let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      // 12/08: 글 페이지의 리비전 문구는 React가 숫자 앞에 <!-- -->를 끼워 한 번도 맞지 않았다. 리비전 ID로 본다.
                      String(decoding: data, as: UTF8.self).contains(e.revision.isEmpty ? e.id : e.revision) else { all = false; break }
            }
            if all { return true }
        }
        return false
    }

    // MARK: - git

    struct GitResult { let ok: Bool; let out: String }

    /// 시스템 git + macOS 키체인 자격 증명(osxkeychain). 대화형 입력은 막는다.
    nonisolated static func git(_ args: [String]) async -> GitResult? {
        await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = args
            p.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                             "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                             "GIT_TERMINAL_PROMPT": "0"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            p.terminationHandler = { proc in
                let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                cont.resume(returning: GitResult(ok: proc.terminationStatus == 0, out: out))
            }
            do { try p.run() } catch { cont.resume(returning: nil) }
        }
    }
}
