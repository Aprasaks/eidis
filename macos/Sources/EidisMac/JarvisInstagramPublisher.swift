import Foundation
import AppKit
import Network
import CryptoKit

/// 승인된 캐러셀을 Instagram 공식 API(Content Publishing)로 게시한다 (SNS 영역 전용 파일).
///
/// 원칙
/// - 사용자가 아이폰(또는 Mac)에서 승인한 실행만 게시한다: meta.status == "approved" 이고,
///   approval.json의 digest가 지금 파일의 digest와 같아야 한다 (승인 이후 바뀌었으면 게시 안 함).
/// - 자동 게시는 00:00~01:00 KST(미국 동부 오전, 위키 발행 뒤)에 하루 한 번만 시도한다. 실패하면 자동 재시도하지 않는다.
///   (2026-12-04 밤 사슬: 맥은 00~09시만 켜져 있다. 예전엔 22:00~23:30)
/// - 중복 게시 방지: 게시 직전에 publishing 표시를 남기고, 결과를 모르는 상태로 끝나면
///   자동으로 다시 게시하지 않는다 (사용자가 인스타에서 확인 후 수동 처리).
/// - 이미지 공개 주소: Instagram API는 이미지를 공개 URL(JPEG)로만 받는다. 게시하는 몇 분 동안만
///   이 Mac의 Tailscale Funnel로 "슬라이드 JPEG만" 임의 경로에 공개하고, 끝나면 바로 끈다.
/// - 토큰은 Keychain에서 읽어 Authorization 헤더로만 보낸다. 로그·파일·URL에 남기지 않는다.
@MainActor
final class JarvisInstagramPublisher: ObservableObject {
    static let shared = JarvisInstagramPublisher()

    @Published private(set) var permissionStatus = "게시 권한 확인 전"
    @Published private(set) var permissionOK: Bool?
    @Published private(set) var publishing = false
    @Published private(set) var lastMessage: String?

    private static let seoul = TimeZone(identifier: "Asia/Seoul")!
    nonisolated private static let tailscale = "/usr/local/bin/tailscale"
    private static let filePort: UInt16 = 48781
    private var scheduleTask: Task<Void, Never>?
    private var fileServer: NWListener?
    private var publicCheck = ""

    // MARK: Schedule (00:00~01:00 KST, 위키 발행 뒤)

    func startSchedule() {
        guard scheduleTask == nil else { return }
        scheduleTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.publishIfDue()
                await self?.recoverUnknown()
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        NSLog("JARVIS SNS publisher active (approved carousels only, KST 00:00-01:00 after wiki)")
    }

    private func publishIfDue() async {
        guard !EidisHold.active() else { return }   // 2026-12-07 일시 정지
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = Self.seoul
        let now = Date()
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        // P6 A3: 게시 15분 전에 Tailscale을 미리 확인한다 (11/27 22:00 실패 원인). 꺼져 있으면 폰으로 알린다.
        if (23 * 60 + 45 ..< 24 * 60).contains(minutes), !JarvisSNSPause.paused,
           Self.runs().contains(where: { Self.status(of: $0) == "approved" }) {
            let key = "eidis.ig.precheck." + Self.dayKey(now)
            if !UserDefaults.standard.bool(forKey: key) {
                UserDefaults.standard.set(true, forKey: key)
                if !(await Self.tailscaleRunning()) {
                    JarvisPushNotifier.shared.send(title: "⚠️ 자정 인스타 게시 전에 확인",
                                                   body: "맥의 Tailscale이 꺼져 있어요. 켜야 게시할 수 있어요.", page: "approval")
                }
            }
        }
        guard EidisNightChain.instagramWindow.contains(minutes), !publishing, !JarvisSNSPause.paused else { return }
        // 하루 한 번: 오늘 이미 게시했거나 시도한 기록이 있으면 건너뛴다.
        let today = Self.dayKey(now)
        guard !Self.runs().contains(where: { Self.record($0)?["day"] as? String == today }) else { return }
        // 위키 묶음의 캐러셀은 그 위키 글이 00:00에 발행된 뒤에만 (JarvisWikiApprovals.socialCleared)
        guard let dir = Self.runs().first(where: { Self.status(of: $0) == "approved" && JarvisWikiApprovals.socialCleared($0) }) else { return }
        await publish(dir, trigger: "schedule")
    }

    // MARK: Permission check (읽기 전용)

    /// content_publishing_limit 조회는 게시 권한(instagram_content_publish)이 있어야 성공한다.
    func checkPermission() async {
        guard let token = JarvisMetaInstagramService.readToken() else {
            permissionOK = false; permissionStatus = "Instagram 토큰 없음"; return
        }
        let (host, account) = Self.endpoint()
        var parts = URLComponents(string: "https://\(host)/v27.0/\(account)/content_publishing_limit")!
        parts.queryItems = [URLQueryItem(name: "fields", value: "quota_usage,config")]
        let (status, json) = await Self.request(parts.url!, token: token)
        if status == 200 {
            let used = ((json?["data"] as? [[String: Any]])?.first?["quota_usage"] as? Int) ?? 0
            permissionOK = true
            permissionStatus = "게시 권한 확인 · 24시간 사용 \(used)/50"
        } else {
            permissionOK = false
            permissionStatus = Self.describe(status: status, json: json, missingPermissionHint: true)
        }
    }

    // MARK: Publish

    /// 승인된 실행 하나를 게시한다. trigger: "schedule" | "manual"
    func publish(_ dir: URL, trigger: String) async {
        guard !publishing else { return }
        // 위키 묶음: 위키 글이 아직 발행 전이면 인스타를 먼저 올리지 않는다 (기록도 남기지 않아 그날 기회를 쓰지 않음).
        guard JarvisWikiApprovals.socialCleared(dir) else {
            lastMessage = "위키 글이 발행된 뒤(00:00)에 올라가요"
            return
        }
        publishing = true
        defer { publishing = false }
        func finish(_ result: String, _ extra: [String: Any] = [:]) {
            var record: [String: Any] = ["day": Self.dayKey(Date()), "trigger": trigger, "result": result,
                                         "at": ISO8601DateFormatter().string(from: Date())]
            extra.forEach { record[$0.key] = $0.value }
            if trigger == "recovery" { record["recoveryTried"] = true }   // 복구 재게시는 한 번만
            Self.writeRecord(dir, record)
            lastMessage = result == "posted" ? "인스타 게시 완료" : "게시 실패 · " + (extra["error"] as? String ?? result)
            JarvisPushNotifier.shared.send(title: result == "posted" ? "✅ 인스타 게시 완료" : "⚠️ 인스타 게시 안 됨",
                                           body: result == "posted" ? "DECHIVE.WIKI 캐러셀이 올라갔어요" : (extra["error"] as? String ?? result))
            log(dir, lastMessage ?? "")
        }

        // 1) 승인 확인: 상태 + 승인 당시 digest와 지금 파일이 같은지
        guard Self.status(of: dir) == "approved",
              let approval = Self.json(dir.appendingPathComponent("approval.json")),
              let approved = approval["digest"] as? String,
              JarvisCarouselRunner.contentDigest(of: dir) == approved else {
            return finish("blocked", ["error": "승인 정보와 현재 결과물이 다릅니다. 다시 승인해 주세요."])
        }
        if let previous = Self.record(dir), previous["result"] as? String == "publishing" {
            return finish("unknown", ["error": "이전 게시 결과를 확인할 수 없어 자동 재게시하지 않습니다. 인스타에서 확인하세요."])
        }
        guard let token = JarvisMetaInstagramService.readToken() else { return finish("failed", ["error": "Instagram 토큰 없음"]) }
        guard let caption = try? String(contentsOf: dir.appendingPathComponent("caption.txt"), encoding: .utf8) else {
            return finish("failed", ["error": "캡션 없음"])
        }
        log(dir, "📤 인스타 게시 시작 (\(trigger == "schedule" ? "자정 자동" : trigger == "recovery" ? "다시 시도" : "수동"))")

        // 2) 슬라이드를 JPEG로 변환 (Instagram API는 JPEG만 받는다)
        let secret = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let outbox = dir.appendingPathComponent("publish-jpeg", isDirectory: true)
        try? FileManager.default.removeItem(at: outbox)
        try? FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
        var names: [String] = []
        for index in 1...10 {   // 캐러셀은 최대 10장
            let png = dir.appendingPathComponent(String(format: "slide-%02d.png", index))
            guard let image = NSImage(contentsOf: png),
                  let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { break }
            let name = String(format: "slide-%02d.jpg", index)
            try? jpeg.write(to: outbox.appendingPathComponent(name))
            names.append(name)
        }
        guard names.count >= 2 else { return finish("failed", ["error": "슬라이드가 2장 미만"]) }

        // 3) 몇 분 동안만 공개 주소 열기 → 4) 게시 → 공개 주소 닫기 (성공·실패와 관계없이 항상 닫는다)
        let base = await openPublicFolder(outbox, secret: secret)
        let outcome: (String, [String: Any])
        if let base {
            log(dir, "🌐 슬라이드 \(names.count)장 임시 공개 (게시 후 바로 닫음) · \(publicCheck)")
            outcome = await upload(dir: dir, names: names, base: base, token: token, caption: caption, trigger: trigger)
        } else {
            outcome = ("failed", ["error": "공개 이미지 주소를 열지 못함 (Tailscale Funnel 설정 필요)"])
        }
        await closePublicFolder()
        finish(outcome.0, outcome.1)
    }

    /// 컨테이너 생성 → 캐러셀 → 처리 대기 → 게시. (결과, 기록할 값)을 돌려준다.
    private func upload(dir: URL, names: [String], base: String, token: String, caption: String,
                        trigger: String) async -> (String, [String: Any]) {
        // 4) 컨테이너 생성 → 캐러셀 → 처리 대기 → 게시
        let (host, account) = Self.endpoint()
        let mediaURL = URL(string: "https://\(host)/v27.0/\(account)/media")!
        var children: [String] = []
        for name in names {
            // 이미지 등록(컨테이너 생성)은 아직 게시가 아니라서 다시 시도해도 중복 게시가 생기지 않는다.
            // Meta가 이미지를 못 받아간 경우(공용 주소가 아직 준비 안 됨)만 15초 간격으로 최대 3번 더 시도한다.
            var attempt = 0
            while true {
                let (status, json) = await Self.request(mediaURL, token: token, form: [
                    "image_url": base + name, "is_carousel_item": "true"])
                if status == 200, let id = json?["id"] as? String { children.append(id); break }
                attempt += 1
                guard attempt <= 3, Self.isImageFetchError(json) else {
                    return ("failed", ["error": Self.describe(status: status, json: json, missingPermissionHint: true)])
                }
                log(dir, "⏳ \(name): Meta가 이미지를 아직 못 받아감 · 15초 뒤 다시 (\(attempt)/3)")
                try? await Task.sleep(for: .seconds(15))
            }
        }
        let (cStatus, cJSON) = await Self.request(mediaURL, token: token, form: [
            "media_type": "CAROUSEL", "children": children.joined(separator: ","), "caption": caption])
        guard cStatus == 200, let container = cJSON?["id"] as? String else {
            return ("failed", ["error": Self.describe(status: cStatus, json: cJSON, missingPermissionHint: false)])
        }
        var ready = false
        for _ in 0..<20 {
            var parts = URLComponents(string: "https://\(host)/v27.0/\(container)")!
            parts.queryItems = [URLQueryItem(name: "fields", value: "status_code")]
            let (_, sJSON) = await Self.request(parts.url!, token: token)
            let code = sJSON?["status_code"] as? String
            if code == "FINISHED" { ready = true; break }
            if code == "ERROR" || code == "EXPIRED" { break }
            try? await Task.sleep(for: .seconds(3))
        }
        guard ready else { return ("failed", ["error": "Instagram이 캐러셀 처리를 끝내지 못함"]) }

        // 중복 게시 방지 표시 → 게시
        Self.writeRecord(dir, ["day": Self.dayKey(Date()), "trigger": trigger, "result": "publishing",
                               "at": ISO8601DateFormatter().string(from: Date())])
        let publishStarted = Date()
        var (pStatus, pJSON) = await Self.request(URL(string: "https://\(host)/v27.0/\(account)/media_publish")!,
                                                  token: token, form: ["creation_id": container])
        // 2026-12-05 00:01: media_publish가 "호출 한도 초과"(code 4·9…)로 답하고 끝나, 올라갔는지 모르는 채 멈췄다.
        // 이제는 ① 인스타 최근 게시물에서 같은 캡션을 찾아 보고 ② 없고 한도 초과면 1분 뒤 같은 컨테이너로 두 번 더 게시한다.
        var publishAttempt = 0
        while !(pStatus == 200 && pJSON?["id"] is String) {
            log(dir, "⚠️ 게시 응답 이상 · \(Self.rawError(status: pStatus, json: pJSON)) · 인스타 최근 게시물에서 확인")
            try? await Task.sleep(for: .seconds(20))
            switch await Self.findPosted(caption: caption, since: publishStarted, token: token) {
            case .found(let media, let link):
                log(dir, "✅ 확인해 보니 올라가 있어요")
                JarvisCarouselRunner.shared.markPosted(dir)
                return ("posted", ["mediaID": media, "permalink": link, "note": "게시 응답은 오류였지만 인스타에서 확인됨"])
            case .notFound where Self.isRateLimit(pJSON) && publishAttempt < 2:
                publishAttempt += 1
                log(dir, "⏳ 아직 안 올라감 · 호출 한도 · 1분 뒤 다시 게시 (\(publishAttempt)/2)")
                try? await Task.sleep(for: .seconds(60))
                (pStatus, pJSON) = await Self.request(URL(string: "https://\(host)/v27.0/\(account)/media_publish")!,
                                                      token: token, form: ["creation_id": container])
            case .notFound:
                return ("unknown", ["error": "게시 안 됨 · " + Self.describe(status: pStatus, json: pJSON, missingPermissionHint: false),
                                    "notPosted": true, "rateLimited": Self.isRateLimit(pJSON),
                                    "raw": Self.rawError(status: pStatus, json: pJSON)])
            case .unknown:
                return ("unknown", ["error": "게시 응답 확인 실패 · 인스타에서 직접 확인하세요. " +
                                         Self.describe(status: pStatus, json: pJSON, missingPermissionHint: false),
                                    "rateLimited": Self.isRateLimit(pJSON), "raw": Self.rawError(status: pStatus, json: pJSON)])
            }
        }
        let media = pJSON?["id"] as? String ?? ""
        var permalink = ""
        var linkParts = URLComponents(string: "https://\(host)/v27.0/\(media)")!
        linkParts.queryItems = [URLQueryItem(name: "fields", value: "permalink")]
        let (_, lJSON) = await Self.request(linkParts.url!, token: token)
        permalink = lJSON?["permalink"] as? String ?? ""
        JarvisCarouselRunner.shared.markPosted(dir)
        return ("posted", ["mediaID": media, "permalink": permalink])
    }

    // MARK: Temporary public folder (Tailscale Funnel → 127.0.0.1 전용 파일 서버)

    /// 127.0.0.1에서 /<secret>/slide-NN.jpg 만 응답하는 서버를 열고 Funnel로 외부 공개한다.
    private func openPublicFolder(_ folder: URL, secret: String) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: Self.tailscale),
              let dns = await Self.tailscaleDNSName() else { return nil }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.filePort)!)
        guard let listener = try? NWListener(using: params) else { return nil }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let request = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                var body = Data(), status = "404 Not Found", type = "text/plain"
                let prefix = "/" + secret + "/"
                if path.hasPrefix(prefix) {
                    let name = String(path.dropFirst(prefix.count))
                    if name.range(of: "^slide-[0-9]{2}\\.jpg$", options: .regularExpression) != nil,
                       let file = try? Data(contentsOf: folder.appendingPathComponent(name)) {
                        body = file; status = "200 OK"; type = "image/jpeg"
                    }
                }
                let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        fileServer = listener
        // Funnel이 꺼져 있으면 CLI가 관리자 페이지 안내를 띄우고 기다릴 수 있어 15초 제한을 둔다.
        guard await Self.run(Self.tailscale, ["funnel", "--bg", "--https=443", "http://127.0.0.1:\(Self.filePort)"]) == 0 else { return nil }
        let base = "https://\(dns)/\(secret)/"
        // 공개 주소가 실제로 열렸는지 확인 (최대 20초)
        // 주의: 이 Mac에서 dns 이름으로 요청하면 MagicDNS가 tailnet 내부(100.x)로 보내므로
        // 외부(Meta 서버)에서 열렸는지는 증명하지 못한다. 그래서 아래에서 공용 경로를 따로 확인한다.
        var localOK = false
        for _ in 0..<10 {
            if let url = URL(string: base + "slide-01.jpg"),
               let (_, response) = try? await URLSession.shared.data(from: url),
               (response as? HTTPURLResponse)?.statusCode == 200 { localOK = true; break }
            try? await Task.sleep(for: .seconds(2))
        }
        guard localOK else { return nil }
        // 11/28·11/30 실패 원인: Funnel을 막 켠 직후 공용 인그레스가 아직 준비되지 않아 Meta가 이미지 대신
        // 오류 응답을 받음 → "Only photo or video can be accepted as media type."
        // 공용 DNS(1.1.1.1)로 Funnel 인그레스 IP를 찾고, 그 IP로 직접 받아 JPEG가 오는지 확인한다 (최대 약 90초).
        for attempt in 0..<30 {
            if await Self.publicFetchIsJPEG(host: dns, path: "/\(secret)/slide-01.jpg") {
                publicCheck = attempt == 0 ? "공용 경로 확인됨" : "공용 경로 확인됨 (\(attempt * 3)초 대기)"
                try? await Task.sleep(for: .seconds(3))   // 인그레스 여러 대가 모두 따라오도록 잠깐 더
                return base
            }
            try? await Task.sleep(for: .seconds(3))
        }
        // 공용 확인이 끝내 안 되면(dig/curl 문제 포함) 그래도 시도하되, 이미지 등록 재시도에 맡긴다.
        publicCheck = "공용 경로 확인 실패 · 재시도로 진행"
        return base
    }

    /// 공용 DNS로 찾은 Funnel 인그레스 IP에 직접 접속해 200 + image/jpeg 인지 본다 (tailnet 내부 경로 우회).
    nonisolated private static func publicFetchIsJPEG(host: String, path: String) async -> Bool {
        let ips = await output("/usr/bin/dig", ["+short", "+time=3", "+tries=1", "@1.1.1.1", host, "A"])
            .split(separator: "\n").map(String.init)
            .filter { $0.range(of: "^[0-9]{1,3}(\\.[0-9]{1,3}){3}$", options: .regularExpression) != nil }
        guard !ips.isEmpty else { return false }
        for ip in ips {
            let result = await output("/usr/bin/curl", ["-s", "-o", "/dev/null", "--max-time", "8",
                                                        "-w", "%{http_code} %{content_type}",
                                                        "--resolve", "\(host):443:\(ip)", "https://\(host)\(path)"])
            guard result.hasPrefix("200 image/jpeg") else { return false }
        }
        return true
    }

    /// 외부 명령의 표준 출력을 받는다 (최대 timeout초).
    nonisolated private static func output(_ path: String, _ arguments: [String], timeout: Double = 12) async -> String {
        await Task.detached { () -> String in
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return "" }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline { usleep(100_000) }
            if process.isRunning { process.terminate() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }

    private func closePublicFolder() async {
        _ = await Self.run(Self.tailscale, ["funnel", "--https=443", "off"])
        fileServer?.cancel()
        fileServer = nil
    }

    // MARK: Helpers

    private func log(_ dir: URL, _ line: String) {
        let stamp = Date().formatted(date: .omitted, time: .standard)
        if let data = (stamp + "  " + line + "\n").data(using: .utf8),
           let handle = try? FileHandle(forWritingTo: dir.appendingPathComponent("run.log")) {
            handle.seekToEndOfFile(); handle.write(data); try? handle.close()
        }
        JarvisCarouselRunner.shared.noteExternal(dir, line)
    }

    private static func endpoint() -> (host: String, account: String) {
        JarvisMetaInstagramService.savedMode() == .facebookBusiness
            ? ("graph.facebook.com", JarvisMetaInstagramService.accountID)
            : ("graph.instagram.com", "me")
    }

    nonisolated private static func request(_ url: URL, token: String, form: [String: String]? = nil) async -> (Int, [String: Any]?) {
        var req = URLRequest(url: url)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30
        if let form {
            req.httpMethod = "POST"
            // 캡션의 &, =, +, 줄바꿈까지 안전하게: 영숫자와 -._~ 외에는 모두 퍼센트 인코딩.
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
            let body = form.map { key, value in
                key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
            }.joined(separator: "&")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(body.utf8)
        }
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: req) else { return (0, nil) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0,
                (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
    }

    nonisolated static func isRateLimit(_ json: [String: Any]?) -> Bool {
        [4, 17, 32, 613, 9].contains((json?["error"] as? [String: Any])?["code"] as? Int ?? 0)
    }

    /// 기록용 원문 오류 (코드·하위 코드·메시지 앞부분). 토큰은 들어 있지 않다.
    nonisolated static func rawError(status: Int, json: [String: Any]?) -> String {
        let e = json?["error"] as? [String: Any]
        return "HTTP \(status) code \(e?["code"] as? Int ?? 0)/\(e?["error_subcode"] as? Int ?? 0) "
            + String(((e?["message"] as? String) ?? "").prefix(120))
    }

    enum PostedCheck { case found(String, String), notFound, unknown }

    /// 인스타 최근 게시물 5개에서 같은 캡션(앞 80자)이 since 이후에 올라왔는지 본다 (읽기 전용).
    nonisolated static func findPosted(caption: String, since: Date, token: String) async -> PostedCheck {
        let (host, account) = await MainActor.run { endpoint() }
        var parts = URLComponents(string: "https://\(host)/v27.0/\(account)/media")!
        parts.queryItems = [URLQueryItem(name: "fields", value: "id,caption,permalink,timestamp"),
                            URLQueryItem(name: "limit", value: "5")]
        let (status, json) = await request(parts.url!, token: token)
        guard status == 200, let items = json?["data"] as? [[String: Any]] else { return .unknown }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        func head(_ text: String) -> String {
            String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        }
        for item in items {
            guard let text = item["caption"] as? String, head(text) == head(caption),
                  let stamp = (item["timestamp"] as? String).flatMap(f.date(from:)),
                  stamp >= since.addingTimeInterval(-15 * 60) else { continue }
            return .found(item["id"] as? String ?? "", item["permalink"] as? String ?? "")
        }
        return .notFound
    }

    /// 결과를 모른 채 끝난 게시를 나중에 다시 확인한다 (23시간 안, 10분에 한 번).
    /// 올라가 있으면 "게시됨"으로 바로잡고, 확실히 안 올라갔고 원인이 호출 한도면 한 번만 다시 게시한다.
    private var lastRecoveryCheck: [String: Date] = [:]
    private func recoverUnknown() async {
        guard !publishing, !JarvisSNSPause.paused else { return }
        for dir in Self.runs() {
            guard let rec = Self.record(dir), ["unknown", "publishing"].contains(rec["result"] as? String ?? ""),
                  let at = (rec["at"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }),
                  Date().timeIntervalSince(at) < 23 * 3600,
                  Date().timeIntervalSince(lastRecoveryCheck[dir.lastPathComponent] ?? .distantPast) > 600,
                  let token = JarvisMetaInstagramService.readToken(),
                  let caption = try? String(contentsOf: dir.appendingPathComponent("caption.txt"), encoding: .utf8) else { continue }
            lastRecoveryCheck[dir.lastPathComponent] = Date()
            switch await Self.findPosted(caption: caption, since: at.addingTimeInterval(-10 * 60), token: token) {
            case .found(let media, let link):
                var fixed = rec
                fixed["result"] = "posted"; fixed["mediaID"] = media; fixed["permalink"] = link
                fixed["note"] = "결과 불명이었으나 인스타에서 확인됨"
                Self.writeRecord(dir, fixed)
                JarvisCarouselRunner.shared.markPosted(dir)
                log(dir, "✅ 다시 확인: 인스타에 올라가 있어요 · 게시됨으로 바로잡음")
                lastMessage = "인스타 게시 완료 (나중에 확인)"
            case .notFound where rec["result"] as? String == "unknown" && rec["recoveryTried"] == nil
                && (rec["rateLimited"] as? Bool == true || (rec["error"] as? String ?? "").contains("호출 한도")):
                var marked = rec
                marked["recoveryTried"] = true
                Self.writeRecord(dir, marked)
                log(dir, "🔁 다시 확인: 안 올라갔어요 · 호출 한도가 원인이라 한 번 더 게시")
                await publish(dir, trigger: "recovery")
            default:
                break
            }
        }
    }

    /// Meta가 image_url에서 JPEG를 받지 못했을 때의 오류인지 (주소가 아직 안 열렸거나 오류 페이지를 받음).
    nonisolated private static func isImageFetchError(_ json: [String: Any]?) -> Bool {
        let error = json?["error"] as? [String: Any]
        let message = ((error?["message"] as? String) ?? "") + " " + ((error?["error_user_msg"] as? String) ?? "")
        return (error?["code"] as? Int) == 9004
            || message.localizedCaseInsensitiveContains("only photo or video")
            || message.localizedCaseInsensitiveContains("media download")
    }

    nonisolated private static func describe(status: Int, json: [String: Any]?, missingPermissionHint: Bool) -> String {
        let error = json?["error"] as? [String: Any]
        let code = error?["code"] as? Int ?? 0
        let message = (error?["message"] as? String).map { String($0.prefix(140)) } ?? "HTTP \(status)"
        switch code {
        case 190: return "인증 만료 · 토큰 재발급 필요"
        case 10, 200, 3:
            return missingPermissionHint ? "게시 권한 없음 · 토큰에 instagram_content_publish 필요" : "권한 부족 · " + message
        case 4, 17, 32, 613, 9: return "호출 한도 초과 · 잠시 후 다시"
        default: return status == 0 ? "네트워크 오류" : message
        }
    }

    /// 외부 명령은 백그라운드에서, 최대 timeout초만 기다린다 (자비스 화면이 멈추지 않게).
    nonisolated private static func run(_ path: String, _ arguments: [String], timeout: Double = 15) async -> Int32 {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return -1 }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline { usleep(100_000) }
            if process.isRunning { process.terminate(); return -2 }
            return process.terminationStatus
        }.value
    }

    /// Tailscale이 실제로 연결돼 있는지 (BackendState == "Running")
    nonisolated static func tailscaleRunning() async -> Bool {
        guard FileManager.default.isExecutableFile(atPath: tailscale) else { return false }
        return await Task.detached { () -> Bool in
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tailscale)
            process.arguments = ["status", "--json"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return false }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            return json?["BackendState"] as? String == "Running"
        }.value
    }

    nonisolated private static func tailscaleDNSName() async -> String? {
        await Task.detached { () -> String? in
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: tailscale)
            process.arguments = ["status", "--json"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let me = json["Self"] as? [String: Any], let dns = me["DNSName"] as? String else { return nil }
            let name = dns.hasSuffix(".") ? String(dns.dropLast()) : dns
            return name.range(of: "^[a-z0-9-]+\\.[a-z0-9-]+\\.ts\\.net$", options: .regularExpression) != nil ? name : nil
        }.value
    }

    static func runs() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: JarvisCarouselRunner.root, includingPropertiesForKeys: nil)) ?? [])
            .filter { JarvisCarouselRunner.runDirectory(named: $0.lastPathComponent) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func status(of dir: URL) -> String? { json(dir.appendingPathComponent("meta.json"))?["status"] as? String }
    static func record(_ dir: URL) -> [String: Any]? { json(dir.appendingPathComponent("publish.json")) }

    private static func writeRecord(_ dir: URL, _ record: [String: Any]) {
        if let data = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("publish.json"))
        }
    }

    private static func json(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
    }

    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = seoul
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }
}
