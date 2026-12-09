import Foundation
import MultipeerConnectivity
import CryptoKit
import Security
import Network
import WidgetKit

/// Nearby, owner-approved calendar sync. No API key, public IP or open LAN
/// listener. MCSession *requires* encryption; Mac only accepts an invitation
/// proving both peers know the fresh twelve-digit code; PIN never sent.
@MainActor
final class JARVISMobileNearbyCalendar: NSObject, ObservableObject {
    @Published private(set) var peers: [MCPeerID] = []
    @Published private(set) var connected = false
    @Published private(set) var searching = false
    @Published private(set) var syncing = false
    @Published private(set) var status = "동기화 연결 안 됨"
    @Published private(set) var lastSync: Date?

    private let localPeer = MCPeerID(displayName: "JARVIS iPhone")
    private let calendar: JARVISCalendarStore
    private var session: MCSession!
    private var browser: MCNearbyServiceBrowser!
    private var requestID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var invitedPeer: MCPeerID?
    private var pairingCode: String?
    private var clientNonce: String?
    private var serverNonce: String?
    private var trustedPeer: MCPeerID?
    @Published private(set) var remembered = false
    private var savedSecret: String?
    private var resuming = false
    private var foreground = false
    private var retryTask: Task<Void, Never>?
    private var handshakeTask: Task<Void, Never>?
    private var boundClient: String?
    private var boundServer: String?
    private var nextSecret: String?


    private var remoteConnection: NWConnection?
    @Published private(set) var remoteProjectVerified = false
    @Published private(set) var remoteOnly = false
    @Published private(set) var remoteStatus = "원격 조회 전"
    /// Tailscale 원격 요청의 마지막 성공·실패 시각 (코어 탭 "지금은 뭘로 연결" 한 줄용)
    @Published private(set) var lastRemoteReplyAt: Date?
    @Published private(set) var lastRemoteFailureAt: Date?
    /// 맥이 꺼져 있어 폰에 모아 둔 결정 수 (JARVISOutbox)
    @Published private(set) var outboxCount = JARVISOutbox.load().count
    /// 조용한 푸시가 앱을 깨웠을 때 쓰는 지금 인스턴스
    static weak var current: JARVISMobileNearbyCalendar?

    /// 맥이 답하지 않은 결정은 폰에 담아 두고, 맥이 켜지면 보낸다.
    private func queueDecision(_ object: [String: Any], expect: String, label: String) {
        JARVISOutbox.add(object, expect: expect, label: label)
        outboxCount = JARVISOutbox.load().count
    }

    static let queuedNote = "맥이 꺼져 있어요 · 폰에 담아 뒀다가 맥이 켜지면 자동으로 보내요"

    func flushOutbox(completion: (() -> Void)? = nil) {
        JARVISOutbox.flush { [weak self] sent, left in
            guard let self else { completion?(); return }
            self.outboxCount = left
            if sent > 0, self.foreground {
                self.refreshWiki()
                self.refreshLearning()
                self.refreshSocial()
            }
            completion?()
        }
    }

    /// 나만 쓰는 앱: 맥과 한 번 등록하면 "동기화 완료"는 그대로 두고, 지금 연결 방법만 바꿔 보여준다.
    var macLink: JARVISMacLink {
        if connected { return .nearby }
        guard remembered else { return .unpaired }
        if let ok = lastRemoteReplyAt, Date().timeIntervalSince(ok) < 300,
           (lastRemoteFailureAt ?? .distantPast) <= ok { return .remote }
        if lastRemoteFailureAt != nil { return .offline }
        return .checking
    }

    var connectionSummary: String {
        if connected { return "근거리 보안 연결 · 일정·발행 가능" }
        if remoteProjectVerified { return "Tailscale 원격 연결 · 조회 및 승인 발행" }
        return remembered ? "등록된 Mac 연결 확인 중" : "기기 등록 필요"
    }

    func setRemoteOnly(_ enabled: Bool) {
        guard remembered, !publishing, remoteOnly != enabled else { return }
        remoteOnly = enabled
        if enabled {
            stopSearch()
            clearHandshake()
            trustedPeer = nil
            connected = false
            finishSync()
            session.disconnect()
            projectRequestID = nil
            status = "근거리 연결 일시 중지"
        }
        stopRemoteRead()
        remoteStatus = "원격 조회 전"
        remoteLastRefresh = .distantPast
        setForeground(foreground)
        refreshProjects()
    }
    private var remoteLastRefresh = Date.distantPast

    private func stopRemoteRead() {
        remoteConnection?.cancel()
        remoteConnection = nil
        remoteProjectVerified = false
    }

    private func readRemoteProjects() {
        guard foreground, remembered, !connected, remoteConnection == nil,
              let secret = savedSecret else { return }
        guard let mac = JARVISRemoteWire.mac else { remoteStatus = "원격 주소 설정 필요"; return }
        let id = UUID().uuidString
        let request: [String: Any] = ["kind":"projectSnapshotRequest", "requestID":id,
                                      "sentAt":Date().timeIntervalSince1970]
        guard let frame = try? JARVISRemoteWire.encode(request, secret: secret, response: false) else { return }
        let c = NWConnection(host: NWEndpoint.Host(mac), port: JARVISRemoteWire.port, using: .tcp)
        remoteConnection = c
        remoteLastRefresh = Date()
        remoteStatus = "원격 인증 및 조회 중"
        if !remoteProjectVerified { projectStatus = remoteStatus }
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let c else { return }
            Task { @MainActor in
                guard let self, self.remoteConnection === c else { return }
                if case .ready = state {
                    c.stateUpdateHandler = nil
                    c.send(content: frame, completion: .contentProcessed { error in
                        guard error == nil else { c.cancel(); return }
                        JARVISRemoteWire.read(c) { data in
                            Task { @MainActor in
                                guard self.remoteConnection === c else { return }
                                defer { c.cancel(); self.remoteConnection = nil }
                                guard !self.connected, self.remembered,
                                      let data, let clear = try? JARVISRemoteWire.decode(data, secret: secret, response: true),
                                      let object = (try? JSONSerialization.jsonObject(with: clear)) as? [String: Any],
                                      object["kind"] as? String == "projectSnapshot",
                                      object["requestID"] as? String == id,
                                      let snapshot = try? JSONDecoder().decode(JARVISProjectSnapshot.self, from: clear)
                                else {
                                    self.remoteProjectVerified = false
                                    self.remoteStatus = "원격 인증 또는 조회 실패 · 마지막 확인값"
                                    self.projectStatus = self.remoteStatus
                                    return
                                }
                                self.projectSnapshot = snapshot
                                self.remoteProjectVerified = true
                                self.lastRemoteReplyAt = Date()
                                if self.invitedPeer == nil { self.stopSearch() }
                                self.remoteStatus = "Tailscale 원격 조회 완료"
                                self.projectStatus = self.remoteStatus
                            }
                        }
                    })
                } else if case .failed = state {
                    self.stopRemoteRead()
                    self.remoteStatus = "원격 Mac 응답 없음 · 마지막 확인값"
            self.projectStatus = self.remoteStatus
                }
            }
        }
        c.start(queue: .main)
        Task { [weak self, weak c] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, let c, self.remoteConnection === c else { return }
            self.stopRemoteRead()
            self.remoteStatus = "원격 Mac 응답 없음 · 마지막 확인값"
            self.projectStatus = self.remoteStatus
        }
    }

    func setForeground(_ active: Bool) {
        foreground = active
        retryTask?.cancel()
        retryTask = nil
        guard active else { stopRemoteRead(); return }
        savedSecret = JARVISRememberedPeer.load()
        remembered = savedSecret != nil
        guard remembered else { return }
        flushOutbox()
        retryTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.foreground, self.remembered else { return }
                if !self.remoteOnly && !self.remoteProjectVerified && !self.connected && self.invitedPeer == nil {
                    if !self.searching { self.startSearch() }
                }
                if !self.connected && Date().timeIntervalSince(self.remoteLastRefresh) >= 10 { self.readRemoteProjects() }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func armHandshakeTimeout(_ nonce: String) {
        handshakeTask?.cancel()
        handshakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, self.clientNonce == nonce, !self.connected else { return }
            self.clearHandshake()
            self.session.disconnect()
            self.status = "기기 인증 응답 없음"
        }
    }

    private func clearHandshake() {
        handshakeTask?.cancel()
        handshakeTask = nil
        invitedPeer = nil
        pairingCode = nil
        clientNonce = nil
        serverNonce = nil
        boundClient = nil
        boundServer = nil
        nextSecret = nil
        resuming = false
    }

    private func resume(_ peer: MCPeerID) {
        guard foreground, remembered, !remoteOnly, !remoteProjectVerified, !connected, invitedPeer == nil, let secret = savedSecret else { return }
        let nonce = UUID().uuidString
        let proof = JARVISPairProof.hex(code: secret, role: "invite", client: nonce, server: "resume-v2")
        guard let context = try? JSONSerialization.data(withJSONObject: ["nonce":nonce,"proof":proof]) else { return }
        invitedPeer = peer
        pairingCode = secret
        clientNonce = nonce
        resuming = true
        armHandshakeTimeout(nonce)
        browser.invitePeer(peer, to: session, withContext: context, timeout: 25)
    }
    @Published private(set) var projectSnapshot: JARVISProjectSnapshot?
    @Published private(set) var projectStatus = "Mac 연결 전"
    private var projectRequestID: String?

    @Published private(set) var publishing = false
    @Published private(set) var publishStatus: String?
    @Published private(set) var publishRevision = 0
    private var publishRequestID: String?
    private var remotePublishConnection: NWConnection?
    var canPublish: Bool {
        remembered && (connected || remoteProjectVerified) && !publishing
    }

    private func finishPublish(_ id: String, state: String) {
        guard publishRequestID == id else { return }
        remotePublishConnection?.cancel()
        remotePublishConnection = nil
        publishRequestID = nil
        publishing = false
        switch state {
        case "siteConfirmed": publishStatus = "발행 완료 · 실제 사이트 확인"
        case "cmsConfirmed": publishStatus = "CMS 공개 완료 · 사이트 반영은 추가 확인 필요"
        case "busy": publishStatus = "다른 발행 처리 중"
        case "outOfOrder": publishStatus = "앞선 목차의 검토 원고부터 발행하세요. 공개 변경 없음."
        case "invalidApproval": publishStatus = "승인 정보가 유효하지 않음 · 원고를 다시 확인하세요."
        default: publishStatus = "발행 결과 미확인 · 공개 목록 확인 후 판단하세요. 자동 재전송 없음."
        }
        publishRevision += 1
        refreshProjects()
    }

    private func publishRemotely(_ review: JARVISReviewArticle, id: String) {
        guard let secret = savedSecret, let mac = JARVISRemoteWire.mac, remoteProjectVerified, foreground else {
            finishPublish(id, state: "unconfirmed"); return
        }
        let object: [String: Any] = ["kind":"publishKnowledge","requestID":id,
            "slug":review.slug,"rev":review.rev,"ownerApproved":true,"sentAt":Date().timeIntervalSince1970]
        guard let frame = try? JARVISRemoteWire.encode(object, secret: secret, response: false) else {
            finishPublish(id, state: "unconfirmed"); return
        }
        let c = NWConnection(host: NWEndpoint.Host(mac), port: JARVISRemoteWire.port, using: .tcp)
        remotePublishConnection = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let c else { return }
            Task { @MainActor in
                guard let self, self.remotePublishConnection === c, self.publishRequestID == id else { return }
                if case .ready = state {
                    c.stateUpdateHandler = nil
                    c.send(content: frame, completion: .contentProcessed { error in
                        if error != nil {
                            Task { @MainActor in self.finishPublish(id, state: "unconfirmed") }
                            return
                        }
                        JARVISRemoteWire.read(c) { data in
                            Task { @MainActor in
                                guard self.remotePublishConnection === c, self.publishRequestID == id else { return }
                                guard let data, let clear = try? JARVISRemoteWire.decode(data, secret: secret, response: true),
                                      let reply = (try? JSONSerialization.jsonObject(with: clear)) as? [String: Any],
                                      reply["kind"] as? String == "publishResult",
                                      reply["requestID"] as? String == id,
                                      let result = reply["status"] as? String else {
                                    self.finishPublish(id, state: "unconfirmed"); return
                                }
                                self.finishPublish(id, state: result)
                            }
                        }
                    })
                } else if case .failed = state {
                    self.finishPublish(id, state: "unconfirmed")
                }
            }
        }
        c.start(queue: .main)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(115))
            self?.finishPublish(id, state: "unconfirmed")
        }
    }

    func publish(_ review: JARVISReviewArticle) {
        guard canPublish, foreground,
              projectSnapshot?.reviews?.contains(where: { $0.slug == review.slug && $0.rev == review.rev }) == true else { return }
        let id = UUID().uuidString
        publishRequestID = id
        publishing = true
        publishStatus = "발행 요청 전송 중"
        if !connected {
            publishRemotely(review, id: id)
            return
        }
        guard let peer = trustedPeer, session.connectedPeers.contains(peer) else {
            finishPublish(id, state: "unconfirmed"); return
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: [
                "kind":"publishKnowledge", "requestID":id, "slug":review.slug,
                "rev":review.rev, "ownerApproved":true
            ])
            try session.send(data, toPeers:[peer], with:.reliable)
            Task { [weak self] in
                try? await Task.sleep(for:.seconds(90))
                guard let self, self.publishRequestID == id else { return }
                self.publishRequestID = nil
                self.publishing = false
                self.publishStatus = "응답 없음 · 공개 목록을 새로고침해 실제 상태를 확인하세요."
                self.publishRevision += 1
            }
        } catch {
            publishRequestID = nil
            publishing = false
            publishStatus = "발행 요청 전송 실패"
        }
    }


    func refreshProjects() {
        guard connected, let peer = trustedPeer, session.connectedPeers.contains(peer) else {
            if remembered { readRemoteProjects() } else { projectStatus = "Mac 연결 전 · 마지막 확인값" }
            return
        }
        let id = UUID().uuidString
        projectRequestID = id
        projectStatus = "Mac 작업 기록 확인 중"
        do {
            let data = try JSONSerialization.data(withJSONObject: ["kind": "projectSnapshotRequest", "requestID": id])
            try session.send(data, toPeers: [peer], with: .reliable)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard let self, self.projectRequestID == id else { return }
                self.projectRequestID = nil
                self.projectStatus = "Mac 프로젝트 응답 없음 · 마지막 확인값"
            }
        } catch {
            projectRequestID = nil
            projectStatus = "Mac 프로젝트 조회 실패"
        }
    }

    // MARK: - SNS (아이폰 SNS 화면) -------------------------------------------
    // Knowledge와 같은 기기 인증·암호화 통로를 그대로 쓰고, 메시지 종류만 다르다.
    //   socialSnapshotRequest → socialSnapshot        (채널 수치 + 검토 대기 캐러셀 미리보기)
    //   approveSocialPost     → socialApprovalResult  (본 버전 digest와 같을 때만 승인/반려 기록)
    // Mac 쪽 처리: macos/Sources/EidisMac/JarvisSocialRemote.swift

    @Published private(set) var socialSnapshot: JARVISSocialSnapshot?
    @Published private(set) var socialStatus = "Mac SNS 현황 확인 전"
    @Published private(set) var socialLoading = false
    @Published private(set) var socialDeciding = false
    @Published private(set) var socialDecisionStatus: String?
    /// 응답을 기다리는 요청들 (requestID → 완료 처리). 근거리 응답은 receive()에서 여기로 전달된다.
    private var macReplies: [String: (Data?) -> Void] = [:]

    /// 방의 책 "이디스의 하루": 맥이 지금 하는 일 (읽기 전용 · 근거리 또는 Tailscale)
    func workSnapshot(completion: @escaping (Data?) -> Void) {
        let id = UUID().uuidString
        sendToMac(["kind": "workSnapshotRequest", "requestID": id], id: id, expect: "workSnapshot", timeout: 12, completion: completion)
    }

    func refreshSocial() {
        guard !socialLoading else { return }
        guard connected || remembered else { socialStatus = "Mac 기기 등록 필요"; return }
        let id = UUID().uuidString
        socialLoading = true
        socialStatus = "Mac SNS 현황 확인 중"
        let object: [String: Any] = ["kind": "socialSnapshotRequest", "requestID": id]
        sendToMac(object, id: id, expect: "socialSnapshot", timeout: 15) { [weak self] data in
            guard let self else { return }
            self.socialLoading = false
            guard let data, let snapshot = try? JSONDecoder().decode(JARVISSocialSnapshot.self, from: data) else {
                self.socialStatus = "Mac SNS 응답 없음 · 마지막 확인값"
                return
            }
            self.socialSnapshot = snapshot
            self.socialStatus = self.connected ? "근거리 Mac SNS 현황" : "Tailscale 원격 SNS 현황"
            // 홈·잠금화면 위젯 갱신 (App Group에 요약 저장 → 위젯 다시 그리기)
            snapshot.widgetSummary.save()
            WidgetCenter.shared.reloadAllTimelines()
            self.registerPushIfNeeded()
        }
    }

    // MARK: 기억 탭 · 주식 (Mac: JarvisStockBoard.phoneSnapshot · 읽기 전용)

    @Published private(set) var stockSnapshot: JARVISStockSnapshot?
    @Published private(set) var stockStatus = "주식 확인 전"
    @Published private(set) var stockLoading = false

    func refreshStocks() {
        guard !stockLoading else { return }
        guard connected || remembered else { stockStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let id = UUID().uuidString
        stockLoading = true
        stockStatus = "주식 불러오는 중"
        sendToMac(["kind": "stockSnapshotRequest", "requestID": id], id: id, expect: "stockSnapshot", timeout: 30) { [weak self] data in
            guard let self else { return }
            self.stockLoading = false
            guard let data, let snapshot = try? JSONDecoder().decode(JARVISStockSnapshot.self, from: data) else {
                self.stockStatus = self.stockSnapshot == nil ? "맥북이 연결되면 주식을 받아올게요" : "맥북 응답 없음 · 마지막으로 받은 시세"
                return
            }
            if let problem = snapshot.problem {
                self.stockStatus = problem
                return
            }
            self.stockSnapshot = snapshot
            self.stockStatus = "토스증권 \(snapshot.metric ?? "거래대금") TOP 10 · \(snapshot.checkedLabel)"
        }
    }

    // MARK: 레터 탭 (Mac: JarvisLetterRemote.swift · 읽기 전용)

    @Published private(set) var letterSnapshot: JARVISLetterSnapshot? = JARVISLetterCache.load()?.snapshot
    @Published private(set) var letterReceivedAt: Date? = JARVISLetterCache.load()?.receivedAt
    @Published private(set) var letterLoading = false
    @Published private(set) var letterStatus = JARVISLetterCache.load().map {
        "폰에 저장된 레터 현황 · \($0.receivedAt.formatted(.dateTime.month().day().hour().minute()))"
    } ?? "레터 현황 확인 전"

    func refreshLetter(force: Bool = false) {
        guard !letterLoading else { return }
        guard connected || remembered else { letterStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let id = UUID().uuidString
        letterLoading = true
        letterStatus = "레터 현황 불러오는 중"
        sendToMac(["kind": "letterSnapshotRequest", "requestID": id], id: id, expect: "letterSnapshot", timeout: 35) { [weak self] data in
            guard let self else { return }
            self.letterLoading = false
            guard let data, let snapshot = try? JSONDecoder().decode(JARVISLetterSnapshot.self, from: data) else {
                if let at = self.letterReceivedAt {
                    self.letterStatus = "맥 응답 없음 · 폰에 저장된 현황 (\(at.formatted(.dateTime.month().day().hour().minute())))"
                } else {
                    self.letterStatus = "맥북이 연결되면 레터 현황을 받아올게요"
                }
                return
            }
            let now = Date()
            self.letterSnapshot = snapshot
            self.letterReceivedAt = now
            JARVISLetterCache.save(snapshot, at: now)
            self.letterStatus = "맥 이디스 레터 보드 · \(now.formatted(.dateTime.hour().minute())) 받음"
        }
    }

    // MARK: 레터 탭 · 초안 승인·보류·프리뷰, 구독자 전체 명단·해지 (Mac: JarvisLetterPhone.swift)

    @Published private(set) var letterDrafts: [JARVISLetterDraft] = JARVISLetterDraftStore.load()?.items ?? []
    @Published private(set) var letterDraftNote: String?
    @Published private(set) var letterDraftsLoading = false
    /// 승인·보류·해지를 처리 중인 항목 (slug 또는 구독자 id)
    @Published private(set) var letterActing: String?
    @Published var letterMessage: String?
    /// [id, 전체 이메일, 가입일]
    @Published private(set) var letterSubscriberRows: [[String]]?
    @Published private(set) var letterSubscribersLoading = false
    @Published private(set) var letterEngagement: [JARVISLetterEngagement]? = JARVISLetterEngagementStore.load()?.items
    @Published private(set) var letterEngagementLoading = false
    @Published private(set) var letterEngagementNote: String?
    @Published private(set) var letterPreview: JARVISLetterPreview?
    @Published private(set) var letterPreviewLoading: String?

    private func letterSend(_ fields: [String: Any], timeout: Double,
                            completion: @escaping (JARVISLetterReply?) -> Void) {
        guard connected || remembered else { letterMessage = "맥북을 먼저 한 번 등록해 주세요"; completion(nil); return }
        let id = UUID().uuidString
        var object = fields
        object["kind"] = "letterRequest"
        object["requestID"] = id
        sendToMac(object, id: id, expect: "letterReply", timeout: timeout) { data in
            completion(data.flatMap { try? JSONDecoder().decode(JARVISLetterReply.self, from: $0) })
        }
    }

    func refreshLetterDrafts() {
        guard !letterDraftsLoading else { return }
        letterDraftsLoading = true
        letterSend(["action": "list"], timeout: 60) { [weak self] reply in
            guard let self else { return }
            self.letterDraftsLoading = false
            guard let reply else {
                // 2026-12-04: 맥이 꺼져 있어도 마지막으로 받은 초안·미리보기로 보고 승인 (승인은 폰에 담았다가 맥이 켜지면 보낸다)
                if let saved = JARVISLetterDraftStore.load() {
                    if self.letterDrafts.isEmpty { self.letterDrafts = saved.items }
                    self.letterDraftNote = "맥이 꺼져 있어요 · \(Self.letterTime(saved.savedAt))에 받은 초안이에요. 승인은 담아 뒀다가 맥이 켜지면 보내요"
                } else {
                    self.letterDraftNote = "맥 응답 없음 · 맥북이 켜져 있는지 확인해 주세요"
                }
                return
            }
            let items = reply.items ?? []
            self.letterDrafts = items
            self.letterDraftNote = reply.note
            JARVISLetterDraftStore.save(items)
            self.prefetchLetterPreviews(items)
        }
    }

    private static func letterTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = Calendar.current.isDateInToday(date) ? "a h:mm" : "M/d a h:mm"
        return f.string(from: date)
    }

    /// 맥이 켜져 있을 때 결정이 필요한 기사의 미리보기(사진 포함)를 하나씩 받아 폰에 저장해 둔다.
    private func prefetchLetterPreviews(_ items: [JARVISLetterDraft]) {
        let open = items.filter { $0.type == "article" && $0.status != "approved" }
        JARVISLetterDraftStore.prune(keeping: open)
        var queue = open.filter { JARVISLetterDraftStore.preview(for: $0) == nil }
        func next() {
            guard !queue.isEmpty else { return }
            let draft = queue.removeFirst()
            letterSend(["action": "preview", "date": draft.date, "slug": draft.slug], timeout: 45) { reply in
                if let preview = reply?.preview { JARVISLetterDraftStore.savePreview(preview) }
                next()
            }
        }
        next()
    }

    /// 승인·보류. 폰이 본 버전(digest)에만 묶인다.
    func decideLetter(_ draft: JARVISLetterDraft, approve: Bool) {
        guard letterActing == nil else { return }
        letterActing = draft.slug
        letterMessage = approve ? "'\(draft.title)' 게시하는 중… (빌드·업로드 30초쯤)" : "보류를 맥으로 보내는 중…"
        let fields: [String: Any] = ["action": approve ? "approve" : "hold", "type": draft.type, "date": draft.date,
                                     "slug": draft.slug, "digest": draft.digest, "ownerApproved": true]
        letterSend(fields, timeout: 300) { [weak self] reply in
            guard let self else { return }
            self.letterActing = nil
            guard let reply else {
                var queued = fields
                queued["kind"] = "letterRequest"
                self.queueDecision(queued, expect: "letterReply", label: "레터 " + (approve ? "게시" : "보류") + " · " + draft.title)
                self.letterMessage = Self.queuedNote
                return
            }
            if let items = reply.items { self.letterDrafts = items }
            self.letterMessage = reply.message
            if approve { self.refreshLetter(force: true) }
        }
    }

    func loadLetterPreview(_ draft: JARVISLetterDraft) {
        guard letterPreviewLoading == nil else { return }
        // 저장해 둔 같은 버전이 있으면 맥 없이 바로 연다
        if let saved = JARVISLetterDraftStore.preview(for: draft) { letterPreview = saved; return }
        letterPreviewLoading = draft.slug
        letterSend(["action": "preview", "date": draft.date, "slug": draft.slug], timeout: 45) { [weak self] reply in
            guard let self else { return }
            self.letterPreviewLoading = nil
            if let preview = reply?.preview {
                JARVISLetterDraftStore.savePreview(preview)
                self.letterPreview = preview
            } else if let old = JARVISLetterDraftStore.preview(for: draft, anyVersion: true) {
                self.letterPreview = old
                self.letterMessage = "맥이 꺼져 있어 저장해 둔 미리보기예요. 그사이 원고가 바뀌었으면 승인이 거절되고 새로 보여 드려요"
            } else {
                self.letterMessage = reply?.message ?? "미리보기를 받지 못했어요 · 맥이 켜져 있을 때 한 번 열면 저장돼요"
            }
        }
    }

    func closeLetterPreview() { letterPreview = nil }

    func refreshLetterSubscribers() {
        guard !letterSubscribersLoading else { return }
        letterSubscribersLoading = true
        letterSend(["action": "subscribers"], timeout: 40) { [weak self] reply in
            guard let self else { return }
            self.letterSubscribersLoading = false
            if let rows = reply?.subscribers { self.letterSubscriberRows = rows }
            else { self.letterMessage = reply?.subscribersError ?? "구독자 명단을 받지 못했어요" }
        }
    }

    /// 메일 반응: 맥이 꺼져 있으면 마지막으로 받은 숫자를 보여 준다.
    func refreshLetterEngagement() {
        guard !letterEngagementLoading else { return }
        letterEngagementLoading = true
        letterSend(["action": "engagement"], timeout: 40) { [weak self] reply in
            guard let self else { return }
            self.letterEngagementLoading = false
            if let items = reply?.engagement {
                self.letterEngagement = items
                self.letterEngagementNote = nil
                JARVISLetterEngagementStore.save(items)
            } else if let saved = JARVISLetterEngagementStore.load() {
                self.letterEngagement = saved.items
                self.letterEngagementNote = "\(Self.letterTime(saved.savedAt)) 기준"
            } else {
                self.letterEngagementNote = reply?.engagementError ?? "맥 응답 없음"
            }
        }
    }

    /// 해지: 폰에서 본 id와 주소를 함께 보낸다 (맥이 지금 명단과 같은지 확인한 뒤 해지).
    func unsubscribeLetter(id: String, email: String) {
        guard letterActing == nil else { return }
        letterActing = id
        letterMessage = "\(email) 해지하는 중…"
        letterSend(["action": "unsubscribe", "id": id, "email": email, "ownerApproved": true], timeout: 45) { [weak self] reply in
            guard let self else { return }
            self.letterActing = nil
            self.letterMessage = reply?.message ?? "맥북 답을 못 받았어요. 새로고침해서 확인해 주세요"
            if let rows = reply?.subscribers { self.letterSubscriberRows = rows }
            self.refreshLetter(force: true)
        }
    }

    // MARK: 승인 탭 · 기억 후보 (Mac: JarvisPhoneLearning.swift · P7 M3)

    @Published private(set) var learningPending: [JARVISLearningCandidate] = []
    @Published private(set) var routeProposals: [JARVISRouteProposal] = []
    @Published private(set) var learningStatus = "기억 후보 확인 전"
    @Published private(set) var learningBusy = false

    /// action: "list" | "approve" | "reject"
    func refreshLearning(action: String = "list", id: Int? = nil) {
        guard !learningBusy else { return }
        guard connected || remembered else { learningStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let requestID = UUID().uuidString
        var object: [String: Any] = ["kind": "learningRequest", "requestID": requestID, "action": action]
        if let id { object["id"] = id }
        learningBusy = true
        sendToMac(object, id: requestID, expect: "learningReply", timeout: 30) { [weak self] data in
            guard let self else { return }
            self.learningBusy = false
            guard let data, let reply = try? JSONDecoder().decode(JARVISLearningReply.self, from: data) else {
                if action != "list", data == nil {
                    self.queueDecision(object, expect: "learningReply", label: "기억 후보 " + (action == "approve" ? "승인" : "결정"))
                    self.learningStatus = Self.queuedNote
                    return
                }
                self.learningStatus = "맥북이 연결되면 기억 후보를 받아올게요"; return
            }
            if action == "list" { JARVISReplyCache.save(data, as: "learning") }
            self.learningPending = reply.pending
            self.routeProposals = reply.routes ?? []
            self.learningStatus = reply.pending.isEmpty
                ? "기억할 후보 없음 · 확정된 기억 \(reply.approvedCount)개"
                : "기억 후보 \(reply.pending.count)개 · 승인한 것만 기억해요"
        }
    }

    // MARK: 승인 탭 · Wiki (Mac: JarvisWikiApprovals.swift)

    @Published private(set) var wikiItems: [JARVISWikiDraft] = []
    /// 다음 위키 주제 (맨 앞이 01:00에 쓸 주제)
    @Published private(set) var wikiNextTopics: [JARVISWikiNextTopic] = []
    private var wikiPickTopic: String?
    @Published private(set) var wikiStatus = "위키 초안 확인 전"
    /// 목록 새로고침 중(미리보기 ~430KB라 느릴 수 있다). 승인·보류 버튼은 이걸로 잠그지 않는다.
    @Published private(set) var wikiBusy = false
    /// 승인·보류·다시 하기를 보내는 중인 묶음 slug
    @Published private(set) var wikiActing: String?

    /// action: "list" | "approve" | "reject" | "retry". 승인은 폰이 본 버전(digest)에만 묶인다.
    /// 2026-12-02: 목록을 받는 동안 누른 승인이 소리 없이 버려지던 문제 → 목록과 결정을 따로 보낸다.
    func refreshWiki(action: String = "list", item: JARVISWikiDraft? = nil) {
        let isList = action == "list"
        if isList { guard !wikiBusy else { return } } else { guard wikiActing == nil else { return } }
        guard connected || remembered else { wikiStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let requestID = UUID().uuidString
        var object: [String: Any] = ["kind": "wikiRequest", "requestID": requestID, "action": action]
        if let item {
            object["slug"] = item.slug
            object["digest"] = item.digest
            object["ownerApproved"] = true
        }
        if action == "pickTopic", let topic = wikiPickTopic {
            object["topic"] = topic
            object["ownerApproved"] = true
        }
        if isList { wikiBusy = true } else {
            wikiActing = item?.slug ?? (action == "pickTopic" ? "topic" : nil)
            wikiStatus = action == "approve" ? "승인을 맥으로 보내는 중…" : action == "retry" ? "다시 하기를 보내는 중…"
                : action == "pickTopic" ? "다음 주제를 맥으로 보내는 중…" : "보류를 보내는 중…"
        }
        sendToMac(object, id: requestID, expect: "wikiReply", timeout: isList ? 30 : 45) { [weak self] data in
            guard let self else { return }
            if isList { self.wikiBusy = false } else { self.wikiActing = nil }
            guard let data, let reply = try? JSONDecoder().decode(JARVISWikiReply.self, from: data) else {
                if !isList, data == nil {
                    self.queueDecision(object, expect: "wikiReply",
                                       label: "위키 " + (action == "approve" ? "승인" : ["reject", "hold"].contains(action) ? "보류" : action == "retry" ? "다시 하기" : "주제")
                                           + (item.map { " · " + $0.title } ?? ""))
                    self.wikiStatus = Self.queuedNote
                    return
                }
                self.wikiStatus = isList ? "맥이 꺼져 있어요 · 마지막으로 받은 목록이에요"
                    : "맥북 답을 못 받았어요. 새로고침해서 승인됐는지 확인해 주세요"
                return
            }
            if isList { JARVISReplyCache.save(data, as: "wiki") }
            self.wikiItems = reply.items
            if let topics = reply.nextTopics { self.wikiNextTopics = topics }
            let waiting = reply.items.filter { $0.status == "ready" }.count
            let failed = reply.items.filter { $0.status == "makeFailed" }.count
            self.wikiStatus = reply.message ?? (failed > 0 ? "제작 실패 \(failed)건 · 다시 하기를 누르면 이어서 만들어요"
                : waiting == 0 ? "승인 대기 중인 위키 글 없음" : "승인 대기 \(waiting)편 · 승인하면 다음 00:00 발행 (맥이 꺼져 있어도 담아 둬요)")
        }
    }

    /// 2026-12-08 Knowledge·AI Update 원고 보류: 위키와 같은 통로로 맥에 기록하고 목록을 다시 받는다 (꺼져 있으면 담아 둠)
    func holdReview(_ review: JARVISReviewArticle) {
        guard connected || remembered else { publishStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let requestID = UUID().uuidString
        let object: [String: Any] = ["kind": "wikiRequest", "requestID": requestID, "action": "holdReview",
                                     "slug": review.slug, "ownerApproved": true]
        publishStatus = "보류를 맥으로 보내는 중…"
        sendToMac(object, id: requestID, expect: "wikiReply", timeout: 30) { [weak self] data in
            guard let self else { return }
            guard let data else {
                self.queueDecision(object, expect: "wikiReply", label: "보류 · " + review.title)
                self.publishStatus = Self.queuedNote
                return
            }
            let reply = try? JSONDecoder().decode(JARVISWikiReply.self, from: data)
            self.publishStatus = reply?.message ?? "보류했어요."
            self.refreshProjects()
        }
    }

    /// 폰에서 다음 위키 주제를 고른다 (Mac이 목록 맨 앞에 고정).
    func pickWikiTopic(_ title: String) {
        wikiPickTopic = title
        refreshWiki(action: "pickTopic")
    }

    // MARK: 승인 탭 · SNS 긴급 정지 (Mac: JarvisSNSPause · P6 A1)

    @Published private(set) var snsPaused: Bool?

    /// 승인 탭 오류 → 맥에 "그 Knowledge를 승인 탭에 다시 올려" (비공개 검토 초안까지만 · 공개 아님)
    func restageKnowledge(_ slug: String, area: String = "Knowledge", completion: @escaping (Bool, String) -> Void) {
        guard connected || remembered else { completion(false, "Mac 연결 필요"); return }
        let id = UUID().uuidString
        sendToMac(["kind": "knowledgeRestage", "requestID": id, "slug": slug, "area": area], id: id, expect: "knowledgeRestageReply", timeout: 90) { data in
            let reply = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            DispatchQueue.main.async {
                completion(reply?["ok"] as? Bool ?? false, reply?["message"] as? String ?? "맥이 답하지 않았어요")
            }
        }
    }

    func refreshSNSPause(set value: Bool? = nil) {
        guard connected || remembered else { return }
        let requestID = UUID().uuidString
        var object: [String: Any] = ["kind": "snsPauseRequest", "requestID": requestID]
        if let value { object["set"] = value }
        sendToMac(object, id: requestID, expect: "snsPauseReply", timeout: 20) { [weak self] data in
            guard let data, let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let paused = reply["paused"] as? Bool else { return }
            self?.snsPaused = paused
        }
    }

    // MARK: 코어 탭 대화창 → 맥에 상주 중인 Qwen (Mac: JarvisPhoneChat.swift)

    /// 답을 받으면 (text, true), 맥이 답하지 못했으면 (안내 문구, false), 연결 실패면 (nil, false).
    /// 2026-12-06: image = 붙인 사진 (JPEG base64, 460KB 안). 답한 머리(Opus·Sonnet·Qwen)도 같이 돌려준다.
    func sendChat(_ text: String, history: [[String: String]], image: String? = nil,
                  completion: @escaping (String?, Bool, String?) -> Void) {
        guard connected || remembered else { completion(nil, false, nil); return }
        let id = UUID().uuidString
        var object: [String: Any] = ["kind": "chatRequest", "requestID": id,
                                     "text": String(text.prefix(1500)), "history": Array(history.suffix(8))]
        if let image { object["image"] = image }
        sendToMac(object, id: id, expect: "chatReply", timeout: 90) { data in
            guard let data,
                  let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let answer = reply["text"] as? String else { completion(nil, false, nil); return }
            // 2026-12-06: 이번 달 크레딧 사용량 → 채팅방 맨 위 (JARVISChatSpend)
            if let spend = reply["spend"] as? [String: Any] {
                JARVISDirectClaude.saveMacSpend(spend)
                let d = UserDefaults.standard
                d.set(spend["usd"] as? Double ?? 0, forKey: "eidis.chat.spend.usd")
                d.set(spend["calls"] as? Int ?? 0, forKey: "eidis.chat.spend.calls")
                d.set(spend["model"] as? String ?? "", forKey: "eidis.chat.spend.model")
                d.set(spend["month"] as? String ?? "", forKey: "eidis.chat.spend.month")
                d.set(Date().timeIntervalSince1970, forKey: "eidis.chat.spend.at")
            }
            completion(answer, reply["ok"] as? Bool ?? false, reply["engine"] as? String)
        }
    }

    // MARK: 맥 없이 채팅 (2026-12-06 DECHIVE "밖에서 맥북이 꺼져도 채팅")

    /// 맥이 켜져 있을 때 기억 묶음(성격·기억·오늘 한 일)을 받아 폰에 저장해 둔다 (10분에 한 번까지).
    func refreshChatContext(force: Bool = false) {
        guard connected || remembered else { return }
        if !force, let at = JARVISDirectClaude.contextAt, Date().timeIntervalSince(at) < 600 { return }
        let id = UUID().uuidString
        sendToMac(["kind": "chatRequest", "requestID": id, "op": "context"], id: id, expect: "chatReply", timeout: 40) { data in
            guard let data, let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let context = reply["context"] as? [String: Any] else { return }
            JARVISDirectClaude.saveContext(context)
            if let spend = reply["spend"] as? [String: Any] { JARVISDirectClaude.saveMacSpend(spend) }
        }
    }

    /// 맥이 꺼져 있던 동안 폰에서 Claude와 한 대화를 맥으로 보낸다 (맥 대화 기록·오늘 요약·이번 달 장부).
    func syncOfflineChats() {
        let turns = JARVISDirectClaude.unsynced()
        guard !turns.isEmpty, connected || remembered else { return }
        let id = UUID().uuidString
        sendToMac(["kind": "chatRequest", "requestID": id, "op": "sync", "turns": turns], id: id, expect: "chatReply", timeout: 40) { data in
            guard let data, let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let ids = reply["synced"] as? [String] else { return }
            JARVISDirectClaude.markSynced(ids)
            if let spend = reply["spend"] as? [String: Any] { JARVISDirectClaude.saveMacSpend(spend) }
        }
    }

    // MARK: 기억 탭 · 프로젝트 기획서 (Mac: JarvisPlanRemote.swift · 읽기 전용)

    // 마지막으로 받은 기획서는 폰에 저장해 둔다 → 맥과 연결이 끊겨도(밖·맥 잠자기) 기억 탭에서 읽을 수 있다.
    @Published private(set) var planDocs: [JARVISPlanDoc] = JARVISPlanCache.load()?.docs ?? []
    @Published private(set) var planStatus = JARVISPlanCache.load().map {
        "폰에 저장된 기획서 · \($0.receivedAt.formatted(.dateTime.month().day().hour().minute()))"
    } ?? "Mac 기획서 확인 전"
    @Published private(set) var planLoading = false
    @Published private(set) var planReceivedAt: Date? = JARVISPlanCache.load()?.receivedAt

    func refreshPlans() {
        guard !planLoading else { return }
        guard connected || remembered else { planStatus = "맥북을 먼저 한 번 등록해 주세요"; return }
        let id = UUID().uuidString
        planLoading = true
        planStatus = "기획서 불러오는 중"
        sendToMac(["kind": "planDocsRequest", "requestID": id], id: id, expect: "planDocs", timeout: 15) { [weak self] data in
            guard let self else { return }
            self.planLoading = false
            guard let data, let reply = try? JSONDecoder().decode(JARVISPlanDocsReply.self, from: data) else {
                if let at = self.planReceivedAt {
                    self.planStatus = "맥 연결 없음 · 폰에 저장된 기획서 (\(at.formatted(.dateTime.month().day().hour().minute())))"
                } else {
                    self.planStatus = "맥북이 연결되면 기획서를 받아올게요"
                }
                return
            }
            self.planDocs = reply.docs
            self.planReceivedAt = Date()
            JARVISPlanCache.save(reply.docs, at: Date())
            self.planStatus = reply.docs.isEmpty ? "맥북에 기획서가 없어요" : "기획서 \(reply.docs.count)개"
        }
    }

    /// 사용자가 미리보기로 본 바로 그 버전(digest)에 대한 승인/반려. 게시는 Mac에서 별도로 진행된다.
    func decideSocial(_ carousel: JARVISSocialCarousel, approve: Bool) {
        guard !socialDeciding, carousel.status == "review" else { return }
        let id = UUID().uuidString
        socialDeciding = true
        socialDecisionStatus = approve ? "승인 전송 중" : "반려 전송 중"
        let object: [String: Any] = ["kind": "approveSocialPost", "requestID": id,
                                     "runID": carousel.runID, "digest": carousel.digest,
                                     "decision": approve ? "approve" : "reject", "ownerApproved": true]
        sendToMac(object, id: id, expect: "socialApprovalResult", timeout: 20) { [weak self] data in
            guard let self else { return }
            self.socialDeciding = false
            let reply = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            switch reply?["status"] as? String {
            case "approved": self.socialDecisionStatus = "승인 완료 · Mac에 게시 대기로 기록됨"
            case "rejected": self.socialDecisionStatus = "반려 완료 · 게시하지 않음"
            case "changed": self.socialDecisionStatus = "미리보기 이후 결과물이 바뀌었어요. 새로 불러온 뒤 다시 확인하세요."
            case "notReviewable": self.socialDecisionStatus = "이미 처리된 캐러셀이에요."
            case "bundled": self.socialDecisionStatus = "위키 묶음이에요. 승인 탭 Wiki에서 함께 승인해 주세요."
            case "notFound": self.socialDecisionStatus = "Mac에서 캐러셀을 찾지 못했어요."
            case "invalid": self.socialDecisionStatus = "승인 정보가 올바르지 않아요."
            default:
                if data == nil {
                    self.queueDecision(object, expect: "socialApprovalResult",
                                       label: "캐러셀 " + (approve ? "승인" : "반려") + " · " + carousel.title)
                    self.socialDecisionStatus = Self.queuedNote
                    return
                }
                self.socialDecisionStatus = "응답 없음 · 새로고침해 실제 상태를 확인하세요."
            }
            self.refreshSocial()
        }
    }

    /// 500자를 넘어 줄인 Threads 글만 따로 승인/반려한다 (인스타 승인은 그대로).
    func decideThreadFix(_ fix: JARVISThreadFix, approve: Bool) {
        guard !socialDeciding else { return }
        let id = UUID().uuidString
        socialDeciding = true
        socialDecisionStatus = approve ? "Threads 글 승인 전송 중" : "Threads 글 버리는 중"
        let object: [String: Any] = ["kind": "approveSocialPost", "requestID": id, "target": "threadsFix",
                                     "runID": fix.runID, "digest": fix.digest,
                                     "decision": approve ? "approve" : "reject", "ownerApproved": true]
        sendToMac(object, id: id, expect: "socialApprovalResult", timeout: 20) { [weak self] data in
            guard let self else { return }
            self.socialDeciding = false
            let reply = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            switch reply?["status"] as? String {
            case "approved": self.socialDecisionStatus = "줄인 Threads 글 승인 · 다음 06시에 게시돼요"
            case "rejected": self.socialDecisionStatus = "줄인 Threads 글을 버렸어요 · 이 글은 Threads에 안 올라가요"
            case "changed": self.socialDecisionStatus = "그 사이 글이 바뀌었어요. 새로고침 후 다시 확인하세요."
            case "notReviewable", "notFound": self.socialDecisionStatus = "이미 처리된 글이에요."
            default:
                if data == nil {
                    self.queueDecision(object, expect: "socialApprovalResult", label: "줄인 Threads 글 " + (approve ? "승인" : "버리기"))
                    self.socialDecisionStatus = Self.queuedNote
                    return
                }
                self.socialDecisionStatus = "응답 없음 · 새로고침해 실제 상태를 확인하세요."
            }
            self.refreshSocial()
        }
    }

    /// 잠금화면 알림용 기기 토큰을 Mac에 한 번 등록한다 (토큰이 바뀌면 다시 등록).
    func registerPushIfNeeded() {
        let defaults = UserDefaults.standard
        guard let token = defaults.string(forKey: JARVISPushAppDelegate.tokenKey),
              defaults.string(forKey: "jarvis.push.registeredToken") != token else { return }
        let id = UUID().uuidString
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        let object: [String: Any] = ["kind": "registerPushToken", "requestID": id, "token": token, "environment": environment]
        sendToMac(object, id: id, expect: "pushRegistered", timeout: 15) { data in
            let reply = data.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
            if reply?["status"] as? String == "registered" { defaults.set(token, forKey: "jarvis.push.registeredToken") }
        }
    }

    private func deliverMacReply(_ id: String, _ data: Data?) {
        macReplies.removeValue(forKey: id)?(data)
    }

    /// 근거리 연결이 살아 있으면 근거리로, 아니면 등록된 키로 Tailscale 원격 요청을 보낸다.
    /// completion은 정확히 한 번, 메인 스레드에서 호출된다 (응답 또는 nil = 실패/시간 초과).
    private func sendToMac(_ object: [String: Any], id: String, expect: String, timeout: Double,
                           completion: @escaping (Data?) -> Void) {
        macReplies[id] = completion
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            self?.deliverMacReply(id, nil)
        }
        if connected, let peer = trustedPeer, session.connectedPeers.contains(peer) {
            guard let data = try? JSONSerialization.data(withJSONObject: object) else { deliverMacReply(id, nil); return }
            do { try session.send(data, toPeers: [peer], with: .reliable) } catch { deliverMacReply(id, nil) }
            return
        }
        // 원격(Tailscale)으로 보내는 요청은 성공·실패를 기록해 코어 탭 연결 표시에 쓴다.
        let original = macReplies[id]
        macReplies[id] = { [weak self] data in
            if data != nil { self?.lastRemoteReplyAt = Date() } else { self?.lastRemoteFailureAt = Date() }
            original?(data)
        }
        var remote = object
        remote["sentAt"] = Date().timeIntervalSince1970   // Mac은 60초 이내 요청만 받는다
        guard foreground, remembered, let secret = savedSecret, let mac = JARVISRemoteWire.mac,
              let frame = try? JARVISRemoteWire.encode(remote, secret: secret, response: false) else {
            deliverMacReply(id, nil); return
        }
        let c = NWConnection(host: NWEndpoint.Host(mac), port: JARVISRemoteWire.port, using: .tcp)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let c else { return }
            Task { @MainActor in
                guard let self else { c.cancel(); return }
                if case .ready = state {
                    c.stateUpdateHandler = nil
                    c.send(content: frame, completion: .contentProcessed { error in
                        guard error == nil else {
                            c.cancel()
                            Task { @MainActor in self.deliverMacReply(id, nil) }
                            return
                        }
                        JARVISRemoteWire.read(c) { data in
                            c.cancel()
                            Task { @MainActor in
                                guard let data, let clear = try? JARVISRemoteWire.decode(data, secret: secret, response: true),
                                      let reply = (try? JSONSerialization.jsonObject(with: clear)) as? [String: Any],
                                      reply["kind"] as? String == expect, reply["requestID"] as? String == id else {
                                    self.deliverMacReply(id, nil); return
                                }
                                self.deliverMacReply(id, clear)
                            }
                        }
                    })
                } else if case .failed = state {
                    c.cancel()
                    self.deliverMacReply(id, nil)
                }
            }
        }
        c.start(queue: .main)
        // 2026-12-06: 맥이 꺼져 있으면 Tailscale 연결이 '준비 중'에 오래 머문다 → 10초 안에 안 붙으면 실패로 보고
        // (채팅은 그 즉시 폰이 Claude에 직접 묻는다). 붙은 뒤의 답 기다리기는 원래 timeout 그대로.
        Task { @MainActor [weak self, weak c] in
            try? await Task.sleep(for: .seconds(10))
            guard let c, c.state != .ready, c.state != .cancelled else { return }
            c.cancel()
            self?.deliverMacReply(id, nil)
        }
    }

    init(calendar: JARVISCalendarStore) {
        self.calendar = calendar
        super.init()
        Self.current = self
        // 맥이 꺼져 있어도 마지막으로 받은 승인 목록은 보이게 (2026-12-04)
        if let data = JARVISReplyCache.load("wiki"), let reply = try? JSONDecoder().decode(JARVISWikiReply.self, from: data) {
            wikiItems = reply.items
            if let topics = reply.nextTopics { wikiNextTopics = topics }
        }
        if let data = JARVISReplyCache.load("learning"), let reply = try? JSONDecoder().decode(JARVISLearningReply.self, from: data) {
            learningPending = reply.pending
            routeProposals = reply.routes ?? []
        }
        session = MCSession(peer: localPeer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        browser = MCNearbyServiceBrowser(peer: localPeer, serviceType: "jarvis-cal-v1")
        browser.delegate = self
    }

    func startSearch() {
        peers = []
        if !remoteOnly && !searching && !connected {
            searching = true
            status = "근처 Mac 검색 중"
            browser.startBrowsingForPeers()
        }
    }

    func stopSearch() {
        browser.stopBrowsingForPeers()
        searching = false
    }

    func invite(_ peer: MCPeerID, code: String) {
        let pin = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remembered, invitedPeer == nil, pin.count == 12 && pin.allSatisfy(\.isNumber), peers.contains(peer) else {
            status = "맥에 표시된 숫자 12자리를 입력해 주세요."
            return
        }
        invitedPeer = peer
        pairingCode = pin
        let nonce = UUID().uuidString
        clientNonce = nonce
        serverNonce = nil
        status = "Mac 보안 확인 중"
        armHandshakeTimeout(nonce)
        // Do NOT send the PIN. Only an unpredictable nonce goes in context.
        browser.invitePeer(peer, to: session, withContext: Data(nonce.utf8), timeout: 25)
    }

    func disconnect() {
        guard !publishing else { return }
        guard JARVISRememberedPeer.forget() else {
            status = "기기 등록 삭제 실패 · 키체인을 확인하세요."
            return
        }
        stopRemoteRead()
        remoteOnly = false
        remoteStatus = "원격 조회 전"
        savedSecret = nil
        remembered = false
        retryTask?.cancel()
        retryTask = nil
        clearHandshake()
        timeoutTask?.cancel()
        requestID = nil
        syncing = false
        calendar.setSyncing(false)
        trustedPeer = nil
        pairingCode = nil
        clientNonce = nil
        serverNonce = nil
        invitedPeer = nil
        session.disconnect()
        connected = false
        stopSearch()
        status = "연결 해제됨"
    }

    func sync() {
        guard connected, !syncing, let trustedPeer,
              session.connectedPeers.contains(trustedPeer) else { return }
        let operations: [[String: Any]]
        do {
            operations = try calendar.outgoingOperations()
        } catch {
            status = error.localizedDescription
            return
        }
        let id = UUID()
        let object: [String: Any] = [
            "kind": "sync", "requestID": id.uuidString,
            "operations": operations
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: object)
            guard data.count < 320_000 else {
                status = "동기화할 일정이 많아요. 일부만 보내도록 조정해야 해요."
                return
            }
            calendar.setSyncing(true)
            syncing = true
            requestID = id
            status = "일정 확인 중"
            try session.send(data, toPeers: [trustedPeer], with: .reliable)
            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, let self, self.requestID == id else { return }
                self.finishSync()
                self.status = "Mac 응답 지연 · 아이폰 일정은 그대로 보관 중"
            }
        } catch {
            finishSync()
            status = "동기화 전송 실패 · 아이폰 일정은 그대로 보관 중"
        }
    }

    private func sendPairProof(_ proof: String, phoneKey: String?, to peer: MCPeerID) {
        var message = ["kind": "pairProof", "proof": proof]
        if let phoneKey { message["phoneKey"] = phoneKey }
        guard session.connectedPeers.contains(peer),
              let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        do {
            try session.send(data, toPeers: [peer], with: .reliable)
        } catch {
            status = "Mac 보안 확인 실패"
            clearHandshake()
            session.disconnect()
        }
    }

    private func finishSync() {
        timeoutTask?.cancel()
        timeoutTask = nil
        requestID = nil
        syncing = false
        calendar.setSyncing(false)
    }

    private func receive(_ data: Data, from peer: MCPeerID) {
        guard !remoteOnly, session.connectedPeers.contains(peer),
              data.count <= 500_000,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kind = object["kind"] as? String else { return }

        if kind == "pairChallenge" {
            guard invitedPeer == peer,
                  let client = clientNonce, let pin = pairingCode,
                  object["clientNonce"] as? String == client,
                  let server = object["serverNonce"] as? String,
                  UUID(uuidString: server) != nil else { return }
            serverNonce = server
            var phoneKey: String?
            if resuming {
                guard object["mode"] as? String == "resume" else { return }
                boundClient = client
                boundServer = server
            } else {
                guard object["mode"] as? String == "register", let macKey = object["macKey"] as? String else { return }
                let key = Curve25519.KeyAgreement.PrivateKey()
                let pub = key.publicKey.rawRepresentation.base64EncodedString()
                guard let derived = JARVISRememberedPeer.derive(privateKey: key, remote: macKey, client: client, server: server) else { return }
                nextSecret = derived
                phoneKey = pub
                boundClient = client + "|" + pub
                boundServer = server + "|" + macKey
            }
            guard let bc = boundClient, let bs = boundServer else { return }
            let proof = JARVISPairProof.hex(code: pin, role: "phone", client: bc, server: bs)
            sendPairProof(proof, phoneKey: phoneKey, to: peer)
            return
        }
        if kind == "pairAccepted" {
            guard invitedPeer == peer,
                  let client = boundClient, let server = boundServer,
                  let pin = pairingCode,
                  let macProof = object["proof"] as? String,
                  JARVISPairProof.verify(macProof, code: pin,
                      role: "mac", client: client, server: server) else {
                status = "맥 신원 검증 실패 · 일정을 전송하지 않았어요."
                clearHandshake()
                session.disconnect()
                return
            }
            if let nextSecret {
                guard JARVISRememberedPeer.save(nextSecret) else {
                    status = "기기 등록 저장 실패"
                    clearHandshake()
                    session.disconnect()
                    return
                }
                savedSecret = nextSecret
                remembered = true
            }
            stopRemoteRead()
            remoteStatus = "근거리 연결 사용 중 · 원격 조회 대기"
            trustedPeer = peer
            connected = true
            clearHandshake()
            setForeground(foreground)
            status = "Mac 연결됨"
            sync()
            refreshProjects()
            return
        }
        guard connected, trustedPeer == peer else { return }
        // SNS 응답: 기다리던 requestID일 때만 전달한다.
        if kind == "socialSnapshot" || kind == "socialApprovalResult" || kind == "pushRegistered" || kind == "planDocs" || kind == "chatReply" || kind == "stockSnapshot" || kind == "learningReply" || kind == "snsPauseReply" || kind == "wikiReply" || kind == "letterSnapshot" || kind == "letterReply" {
            if let id = object["requestID"] as? String { deliverMacReply(id, data) }
            return
        }
        if kind == "publishResult" {
            guard let id = publishRequestID, object["requestID"] as? String == id else { return }
            finishPublish(id, state: object["status"] as? String ?? "unconfirmed")
            return
        }
        if kind == "projectSnapshot" {
            guard let id = projectRequestID, object["requestID"] as? String == id else { return }
            projectRequestID = nil
            do {
                projectSnapshot = try JSONDecoder().decode(JARVISProjectSnapshot.self, from: data)
                projectStatus = "근거리 Mac 작업 기록 확인"
            } catch { projectStatus = "Mac 프로젝트 응답 해석 실패" }
            return
        }
        if kind == "changed" {
            if !syncing { sync() }
            return
        }
        guard let replyID = object["requestID"] as? String,
              let requestID, replyID.lowercased() == requestID.uuidString.lowercased() else {
            return
        }
        defer { finishSync() }
        if kind == "syncError" {
            status = object["error"] as? String ?? "동기화 오류"
            return
        }
        guard kind == "syncResult" else { return }
        do {
            let result = try calendar.acceptSync(object)
            lastSync = Date()
            status = result.conflicts > 0
                ? "변경 충돌 \(result.conflicts)건 · 아이폰 원본 보존"
                : "일정 동기화 완료"
        } catch {
            status = "병합 실패 · 아이폰 일정 보존: \(error.localizedDescription)"
        }
    }
}

extension JARVISMobileNearbyCalendar: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID,
                             withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in
            guard !remoteOnly, !peers.contains(peerID) else { return }
            peers.append(peerID)
            peers.sort { $0.displayName < $1.displayName }
            if remembered { resume(peerID) }
            else { status = "연결할 Mac을 선택해 주세요." }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in
            peers.removeAll { $0 == peerID }
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser,
                             didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in
            searching = false
            status = "기기 검색을 시작하지 못했어요. 로컬 네트워크 권한을 확인해 주세요."
        }
    }
}

extension JARVISMobileNearbyCalendar: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID,
                              didChange state: MCSessionState) {
        Task { @MainActor in
            guard !remoteOnly else { return }
            switch state {
            case .connected:
                // Encrypted transport alone does not prove Mac identity.
                // Wait for BOTH HMAC proofs before any calendar transfer.
                stopSearch()
                status = "Mac 보안 확인 중"
            case .notConnected:
                guard trustedPeer == peerID || invitedPeer == peerID else { return }
                connected = false
                trustedPeer = nil
                clearHandshake()
                finishSync()
                status = "근거리 연결 끊김 · 아이폰 일정 보관 중"
                if !remoteProjectVerified { projectStatus = "근거리 연결 끊김 · 원격 조회 시도" }
                readRemoteProjects()
            case .connecting:
                status = "Mac 연결 중"
            @unknown default: break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data,
                              fromPeer peerID: MCPeerID) {
        Task { @MainActor in receive(data, from: peerID) }
    }
    nonisolated func session(_ session: MCSession, didReceive stream: InputStream,
                              withName streamName: String, fromPeer peerID: MCPeerID) { }
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String,
                              fromPeer peerID: MCPeerID, with progress: Progress) { }
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String,
                              fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) { }
}


// Shared proof format for Mac and iPhone builds (compiled separately).
// PIN is never transmitted over the invitation context or peer session.
// MARK: - 보내기 대기함 (2026-12-04 DECHIVE: "맥이 꺼져 있어도 폰에서 승인할 수 있게")

/// 맥은 09시 뒤 꺼져 있을 수 있다. 그때 누른 승인·보류는 폰에 모아 두었다가 맥이 켜져 있을 때 보낸다:
/// 앱을 열 때, 그리고 맥이 밤 사슬 직전(23:56 · 00:01)과 깨어날 때 보내는 조용한 푸시("flushOutbox")를 받을 때.
/// 누른 시각(decidedAt)을 같이 보내 맥은 그 시각 기준으로 발행일을 정한다. 7일 지난 것은 버린다.
/// 폰이 본 버전(digest)에 묶인 그대로 보내므로, 그 사이 맥에서 바뀌었으면 맥이 "바뀌었어요"로 거절한다.
enum JARVISOutbox {
    struct Entry: Codable, Identifiable, Equatable {
        let id: String
        let key: String
        let label: String
        let expect: String
        let object: Data
        let createdAt: Double
    }

    static let maxAge: Double = 7 * 24 * 3600
    static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("eidis-outbox.json")
    }

    static func load() -> [Entry] {
        let all = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        return all.filter { Date().timeIntervalSince1970 - $0.createdAt < maxAge }
    }

    static func save(_ entries: [Entry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// 같은 대상(같은 묶음·같은 캐러셀)에 대한 결정은 마지막 것만 남긴다.
    static func key(of object: [String: Any]) -> String {
        ["kind", "target", "slug", "runID", "id", "type", "date"].map { "\(object[$0] ?? "")" }.joined(separator: "|")
    }

    static func add(_ object: [String: Any], expect: String, label: String) {
        var clean = object
        clean.removeValue(forKey: "requestID")
        clean.removeValue(forKey: "sentAt")
        if clean["decidedAt"] == nil { clean["decidedAt"] = Date().timeIntervalSince1970 }
        guard let data = try? JSONSerialization.data(withJSONObject: clean) else { return }
        let k = key(of: clean)
        var entries = load().filter { $0.key != k }
        entries.append(Entry(id: UUID().uuidString, key: k, label: label, expect: expect, object: data,
                             createdAt: Date().timeIntervalSince1970))
        save(entries)
    }

    static func contains(key k: String) -> Bool { load().contains { $0.key == k } }

    private static var flushing = false

    /// 모아 둔 걸 차례로 보낸다. 하나라도 닿지 않으면 멈춘다(맥이 아직 꺼져 있다). completion(보낸 수, 남은 수).
    @MainActor
    static func flush(completion: @escaping (Int, Int) -> Void) {
        guard !flushing else { completion(0, load().count); return }
        let pending = load()
        guard !pending.isEmpty, let secret = JARVISRememberedPeer.load(), let mac = JARVISRemoteWire.mac else {
            completion(0, pending.count); return
        }
        flushing = true
        var sent = 0
        func next(_ rest: [Entry]) {
            guard let entry = rest.first,
                  var object = (try? JSONSerialization.jsonObject(with: entry.object)) as? [String: Any] else {
                flushing = false
                completion(sent, load().count)
                return
            }
            let id = UUID().uuidString
            object["requestID"] = id
            object["sentAt"] = Date().timeIntervalSince1970   // 맥은 60초 이내 요청만 받는다
            send(object, id: id, expect: entry.expect, secret: secret, mac: mac) { ok in
                guard ok else { flushing = false; completion(sent, load().count); return }
                sent += 1
                save(load().filter { $0.id != entry.id })
                next(Array(rest.dropFirst()))
            }
        }
        next(pending)
    }

    @MainActor
    private static func send(_ object: [String: Any], id: String, expect: String, secret: String, mac: String,
                             done: @escaping (Bool) -> Void) {
        guard let frame = try? JARVISRemoteWire.encode(object, secret: secret, response: false) else { done(false); return }
        var finished = false
        func finish(_ ok: Bool) { guard !finished else { return }; finished = true; done(ok) }
        let c = NWConnection(host: NWEndpoint.Host(mac), port: JARVISRemoteWire.port, using: .tcp)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(20))
            if !finished { c.cancel(); finish(false) }
        }
        c.stateUpdateHandler = { [weak c] state in
            guard let c else { return }
            Task { @MainActor in
                if case .ready = state {
                    c.stateUpdateHandler = nil
                    c.send(content: frame, completion: .contentProcessed { error in
                        guard error == nil else { c.cancel(); Task { @MainActor in finish(false) }; return }
                        JARVISRemoteWire.read(c) { data in
                            c.cancel()
                            Task { @MainActor in
                                guard let data, let clear = try? JARVISRemoteWire.decode(data, secret: secret, response: true),
                                      let reply = (try? JSONSerialization.jsonObject(with: clear)) as? [String: Any],
                                      reply["kind"] as? String == expect, reply["requestID"] as? String == id else {
                                    finish(false); return
                                }
                                finish(true)
                            }
                        }
                    })
                } else if case .failed = state {
                    c.cancel(); finish(false)
                }
            }
        }
        c.start(queue: .main)
    }
}

/// 맥이 꺼져 있어도 마지막으로 받은 승인 목록을 보여 주기 위한 응답 저장 (위키·기억 후보).
enum JARVISReplyCache {
    static func url(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("eidis-reply-\(name).json")
    }
    static func save(_ data: Data, as name: String) {
        try? data.write(to: url(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func load(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }
}

private enum JARVISPairProof {
    private static func message(_ role: String, _ client: String, _ server: String) -> Data {
        Data("\(role)|\(client)|\(server)".utf8)
    }
    static func hex(code: String, role: String, client: String, server: String) -> String {
        let key = SymmetricKey(data: Data(code.utf8))
        let digest = HMAC<SHA256>.authenticationCode(for: message(role, client, server), using: key)
        return Data(digest).map { String(format: "%02x", $0) }.joined()
    }
    static func verify(_ hex: String, code: String, role: String, client: String, server: String) -> Bool {
        let utf8 = Array(hex.utf8)
        guard utf8.count == 64 else { return false }
        func nibble(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 97...102: return byte - 87
            default: return nil
            }
        }
        var digest = Data()
        for index in stride(from: 0, to: 64, by: 2) {
            guard let h = nibble(utf8[index]), let l = nibble(utf8[index + 1]) else { return false }
            digest.append((h << 4) | l)
        }
        return HMAC<SHA256>.isValidAuthenticationCode(digest,
            authenticating: message(role, client, server),
            using: SymmetricKey(data: Data(code.utf8)))
    }
}

/// One remembered peer per installation. Key material never goes into defaults,
/// discovery info, logs or the invitation. A fresh proof is required each time.
private enum JARVISRememberedPeer {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.dechive.jarvis.nearby.v2",
        kSecAttrAccount as String: "owner-pairing"
    ]
    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data, data.count == 32 else { return nil }
        return data.base64EncodedString()
    }
    static func save(_ secret: String) -> Bool {
        guard let data = Data(base64Encoded: secret), data.count == 32 else { return false }
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(q as CFDictionary, nil)
        if status == errSecDuplicateItem {
            return SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary) == errSecSuccess
        }
        return status == errSecSuccess
    }
    static func forget() -> Bool {
        let result = SecItemDelete(query as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
    static func derive(privateKey: Curve25519.KeyAgreement.PrivateKey, remote: String,
                       client: String, server: String) -> String? {
        guard let bytes = Data(base64Encoded: remote),
              let publicKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: bytes),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: publicKey) else { return nil }
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self,
            salt: Data((client + "|" + server).utf8),
            sharedInfo: Data("JARVIS remembered peer v2".utf8), outputByteCount: 32)
        return key.withUnsafeBytes { Data($0).base64EncodedString() }
    }
}

private enum JARVISRemoteWire {
    static let mac = configuredAddress("JARVISRemoteMac")
    static let phone = configuredAddress("JARVISRemotePhone")
    private static func configuredAddress(_ key: String) -> String? {
        guard let address = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { UInt8($0) }
        guard parts.count == 4, numbers.count == 4, numbers[0] == 100,
              (64...127).contains(numbers[1]),
              numbers.map({ String($0) }).joined(separator: ".") == address else { return nil }
        return address
    }
    static let port = NWEndpoint.Port(rawValue: 48765)!
    static let maxBytes = 500_000
    static func key(_ secret: String, response: Bool) throws -> SymmetricKey {
        guard let bytes = Data(base64Encoded: secret), bytes.count == 32 else { throw URLError(.userAuthenticationRequired) }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes),
            salt: Data("JARVIS remote projects v1".utf8),
            info: Data((response ? "mac-response" : "phone-request").utf8), outputByteCount: 32)
    }
    static func encode(_ object: [String: Any], secret: String, response: Bool) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: object)
        let box = try AES.GCM.seal(data, using: key(secret, response: response))
        guard let sealed = box.combined, sealed.count <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        var n = UInt32(sealed.count).bigEndian
        return Data(bytes: &n, count: 4) + sealed
    }
    static func decode(_ data: Data, secret: String, response: Bool) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(secret, response: response))
    }
    static func read(_ c: NWConnection, completion: @escaping (Data?) -> Void) {
        c.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
            guard error == nil, let header, header.count == 4 else { completion(nil); return }
            let count = header.reduce(0) { ($0 << 8) | Int($1) }
            guard count >= 28, count <= maxBytes else { completion(nil); return }
            c.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                guard error == nil, let data, data.count == count else { completion(nil); return }
                completion(data)
            }
        }
    }
}
