import SwiftUI
import PhotosUI

/// First native iPhone companion to the current macOS JARVIS.
/// The primary Mac golden core video is real; Mac remote control is not yet paired.
struct JARVISHomeView: View {
    /// 2026-12-03 DECHIVE: 아래에는 코어 하나만. 첫 화면(코어)은 세로 방 그림 한 장이고,
    /// 방에 걸린 달력·시계·유튜브 액자와 방 안 물건을 누르면 그 화면이 열린다. 코어를 누르면 언제든 첫 화면으로.
    static let youtubeStudio = URL(string: "https://studio.youtube.com")!
    /// 코어 탭의 프로젝트 사이트 (맥 대시보드 사이트 카드와 같은 목록)
    static let sites: [(title: String, domain: String, url: String, symbol: String)] = [
        ("DECHIVE.DEV", "dechive.dev", "https://dechive.dev", "book.closed"),
        ("DECHIVE.APP", "dechive.app", "https://dechive.app", "square.stack.3d.up"),
        ("GUNSAN.COM", "군산.com", "https://xn--6e0b287a.com", "map"),
        ("GUNSAN TABLE TENNIS", "gunsan-table-tennis-association.vercel.app", "https://gunsan-table-tennis-association.vercel.app", "figure.table.tennis")
    ]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @StateObject private var voice = JARVISVoice()
    @AppStorage(JARVISWakeConfirmation.timestampKey) private var lastWakeConfirmedAt = 0.0
    @StateObject private var alarms = JARVISAlarmStore()
    @StateObject private var calendar: JARVISCalendarStore
    @StateObject private var nearby: JARVISMobileNearbyCalendar

    init() {
        let calendar = JARVISCalendarStore(notifications: .current())
        _calendar = StateObject(wrappedValue: calendar)
        _nearby = StateObject(wrappedValue: JARVISMobileNearbyCalendar(calendar: calendar))
    }
    @State private var selectedPage: JARVISMobilePage = JARVISMobilePage.initialPageForVerification
    @State private var prompt = ""
    /// 2026-12-06: 대화창에 붙일 사진 (보내면 비운다)
    @State private var photoItem: PhotosPickerItem?
    @State private var attachedPhoto: UIImage?
    @State private var messages: [JARVISChatLine] = JARVISChatLine.load()
    @State private var showingPairing = false
    /// 마지막 입력이 마이크였을 때만 답을 소리 내어 읽는다.
    @State private var speakReplies = false
    @State private var proposedEvent: JARVISCalendarDraft?
    @State private var showingCalendarManualEntry = false
    @State private var showingAlarmManualEntry = false
    @FocusState private var inputFocused: Bool
    /// 첫 화면에서 대화를 크게 펼쳤는지 (입력창을 누르거나 마지막 답을 누르면 펼친다)
    @State private var chatOpen = false
    @State private var showingSites = false

    private var active: Bool {
        scenePhase == .active && !reduceMotion
    }

    var body: some View {
        ZStack {
            // 2026-12-03: 화면 전체가 EIDIS의 방. 탭마다 방 안의 다른 자리를 본다.
            JARVISRoomBackdrop(page: selectedPage, dimmed: chatOpen, active: active)

            VStack(spacing: 0) {
                header
                    .padding(.top, 12)
                    .padding(.horizontal, 23)
                    .opacity(selectedPage == .core && !chatOpen ? 0 : 1)

                GeometryReader { screen in
                ScrollViewReader { scroller in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        if selectedPage == .core {
                            // 첫 화면은 방만: 인사는 대화를 펼쳤을 때만, 방에서는 맥북 연결 상태만 작게
                            // 방에는 글씨를 얹지 않는다. 맥북 연결 상태는 대화를 펼치면 인사 아래에 보인다.
                            if chatOpen { greeting }
                            // 첫 화면은 방만 (물건은 아래 JARVISRoomScene). 노트북을 누르면 대화가 펼쳐진다.
                            if chatOpen {
                                chatSection
                                    .padding(.top, 22)
                            }
                        } else if selectedPage == .memory {
                            JARVISMemoryTabView(calendar: calendar, nearby: nearby)
                        } else if selectedPage == .calendar {
                            // 2026-12-03 DECHIVE: 일정(달력)과 알람(시계)은 따로 연다
                            JARVISCalendarView(store: calendar, nearby: nearby)
                        } else if selectedPage == .alarm {
                            JARVISAlarmView(store: alarms)
                        } else if selectedPage == .youtube {
                            JARVISYouTubeView(nearby: nearby)
                        } else if selectedPage == .tableTennis {
                            JARVISTableTennisView()
                        } else if selectedPage == .traffic {
                            JARVISTrafficView()
                        } else if selectedPage == .gunsan {
                            JARVISGunsanFieldView()
                        } else if selectedPage == .eidisday {
                            JARVISEidisDayView(nearby: nearby)
                        } else if selectedPage == .letter {
                            JARVISLetterTabView(nearby: nearby)
                        } else if selectedPage == .dashboard {
                            JARVISMobileDashboardView(calendar: calendar, nearby: nearby) { destination in
                                selectedPage = destination
                            }
                        } else {
                            // 다른 화면은 아래 코어 버튼이나 왼쪽 가장자리 밀기로 첫 화면에 돌아간다.
                            JARVISMobileDataPageView(page: selectedPage, calendar: calendar, nearby: nearby)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, selectedPage == .core ? 12 : 32)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: screen.size.height, alignment: .top)
                }
                .id(selectedPage)
                // 2026-12-06 DECHIVE: 대화방은 들어갈 때마다 맨 아래(최근 말)부터. 다른 화면은 맨 위부터.
                .defaultScrollAnchor(selectedPage == .core && chatOpen ? .bottom : .top)
                .transition(.opacity)
                .scrollDismissesKeyboard(.interactively)
                .simultaneousGesture(backGesture)
                // 2026-12-03 DECHIVE: 채팅을 치면 알아서 맨 아래(새 말)를 본다.
                // 내가 보낸 말, "생각 중…", 이디스 답이 올 때마다 · 입력창을 누를 때 · 코어 탭에 들어올 때.
                .onChange(of: messages.last?.id) { _, _ in scrollChatToBottom(scroller) }
                .onChange(of: inputFocused) { _, focused in
                    if focused { withAnimation(.easeOut(duration: 0.3)) { chatOpen = true }; scrollChatToBottom(scroller, delay: 0.3) }
                }
                .onChange(of: chatOpen) { _, open in if open { scrollChatToBottom(scroller, animated: false, delay: 0.05) } }
                .onChange(of: selectedPage) { _, page in if page == .core { scrollChatToBottom(scroller, animated: false, delay: 0.05) } }
                .onAppear { scrollChatToBottom(scroller, animated: false, delay: 0.05) }
                }
                }

                // 입력창은 첫 화면에서만, 코어 버튼 바로 위에. 키보드가 올라오면 코어 버튼은 숨긴다.
                if selectedPage == .core && chatOpen { composer }
                if !inputFocused { coreButton }
            }

            // 방에 걸린 것·놓인 것 (빈 곳은 눌리지 않아서 아래 화면을 가리지 않는다)
            if selectedPage == .core && !chatOpen {
                JARVISRoomScene(open: openSpot)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(JARVISPalette.white)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showingSites) {
            sitesSheet
                .presentationDetents([.medium])
                .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showingPairing) {
            JARVISCalendarPairingView(nearby: nearby)
        }
        .sheet(item: $proposedEvent) { proposal in
            JARVISCalendarEditor(store: calendar, proposal: proposal, selectedDate: proposal.startAt)
        }
        .sheet(isPresented: $showingCalendarManualEntry) {
            JARVISCalendarEditor(store: calendar)
        }
        .sheet(isPresented: $showingAlarmManualEntry) {
            JARVISAlarmEditor(store: alarms)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                voice.cancel()
                voice.stopSpeaking()
            }
        }
        .onDisappear {
            voice.cancel()
            voice.stopSpeaking()
        }
        .task {
            nearby.setForeground(scenePhase == .active)
            await calendar.rescheduleUpcomingReminders()
            alarms.refresh()
            if #available(iOS 26.0, *) { await JARVISMorningBackup.topUp() }   // 2026-12-14 06:30 예비 알람 7일치
        }
        .onChange(of: messages.count) { _, _ in JARVISChatLine.save(messages) }
        .onChange(of: calendar.localRevision) { _, _ in
            nearby.sync()
        }
        .onOpenURL { url in
            // 위젯을 누르면 SNS 화면으로 (jarvis://social)
            if url.scheme == "jarvis", let host = url.host, let page = JARVISMobilePage(rawValue: host) { selectedPage = page }
        }
        .onChange(of: scenePhase) { _, phase in
            nearby.setForeground(phase == .active)
            // 앱을 열 때마다 SNS 요약을 받아 위젯도 최신으로 맞춘다 (연결된 Mac이 있을 때만).
            if phase == .active { Task { try? await Task.sleep(for: .seconds(2)); nearby.refreshSocial() } }
            if phase == .active {
                nearby.sync()
                alarms.refresh()
                if #available(iOS 26.0, *) { Task { await JARVISMorningBackup.topUp() } }
                // 2026-12-06: 맥이 켜져 있으면 맥 없이 쓸 기억 묶음을 받아 두고, 밖에서 한 대화는 맥으로
                Task { try? await Task.sleep(for: .seconds(3)); nearby.refreshChatContext(); nearby.syncOfflineChats() }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            Text("EIDIS")
                .font(.system(size: 22, weight: .semibold, design: .monospaced))
                .tracking(4)
                .shadow(color: Color(red: 1, green: 0.9, blue: 0.75).opacity(0.6), radius: 9)
            Spacer()
            // 2026-12-06 DECHIVE: 크레딧 사용량은 스크롤 안 해도 보이게 EIDIS 오른쪽에 (대화방에서만)
            if selectedPage == .core && chatOpen { JARVISChatSpend() }
        }
        .frame(height: 58)
    }

    private var greeting: some View {
        VStack(spacing: 10) {
            Text("안녕하세요 주인님")
                .font(JARVISRoom.hand(46))
                .multilineTextAlignment(.center)
                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                .shadow(color: .black.opacity(0.35), radius: 14)
            macLinkLine
            if lastWakeConfirmedAt > 0,
               Calendar.current.isDateInToday(Date(timeIntervalSince1970: lastWakeConfirmedAt)) {
                Label("기상 확인 완료", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(JARVISPalette.gold)
            }
            if voice.isListening {
                Text("듣고 있어요")
                    .font(.system(size: 12))
                    .foregroundStyle(JARVISPalette.gold)
            }
        }
        .padding(.top, selectedPage == .core && !chatOpen ? 18 : 54)
    }

    /// 맥북과는 한 번만 등록한다. 등록 뒤에는 "동기화 완료"를 두고 지금 연결 방법만 바꿔 보여준다.
    @ViewBuilder private var macLinkLine: some View {
        let link = nearby.macLink
        let color: Color = switch link {
        case .nearby, .remote: Color(red: 0.42, green: 0.86, blue: 0.55)
        case .offline: JARVISPalette.muted
        case .checking, .unpaired: JARVISPalette.goldDim
        }
        Button {
            if link == .unpaired { showingPairing = true }
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: link == .offline ? "moon.fill" : link == .unpaired ? "link" : "circle.fill")
                        .font(.system(size: link == .offline || link == .unpaired ? 10 : 7))
                        .foregroundStyle(color)
                    Text(link.routeLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(link == .unpaired ? JARVISPalette.gold : JARVISPalette.white.opacity(0.82))
                }
                if let detail = link.detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(JARVISPalette.muted)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(link != .unpaired)
        .accessibilityLabel(link.routeLabel)
    }

    private var sitesSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("사이트")
                .font(JARVISRoom.hand(32))
            sitesSection
            Spacer(minLength: 0)
        }
        .padding(22)
        .foregroundStyle(JARVISPalette.white)
        .preferredColorScheme(.dark)
    }

    private func openSpot(_ spot: JARVISRoomSpot) {
        inputFocused = false
        let page: JARVISMobilePage?
        switch spot {
        case .calendar: page = .calendar
        case .clock: page = .alarm
        case .tableTennis: page = .tableTennis   // 방문자 수를 먼저 보고, 거기서 사이트로
        case .traffic: page = .traffic           // 오른쪽 모니터: 내 사이트 전부의 방문자
        case .letter: page = .letter
        case .book: page = .eidisday             // 편지 옆 책: 이디스의 하루 시간표 + 지금 하는 일
        case .approval: page = .approval
        case .stocks: page = .stocks
        case .social: page = .social
        case .chat: withAnimation(.easeOut(duration: 0.3)) { chatOpen = true }; return
        case .youtube: page = .youtube
        case .tea: page = .gunsan               // 탁자 찻잔: 군산닷컴 답사 수첩 (2026-12-10)
        }
        if let page { withAnimation(.easeInOut(duration: 0.35)) { selectedPage = page } }
    }

    /// 코어: 어디서든 첫 화면으로. 첫 화면에서 대화를 펼쳐 둔 상태면 접는다.
    private func goHome() {
        inputFocused = false
        withAnimation(.easeInOut(duration: 0.35)) {
            chatOpen = false
            selectedPage = .core
        }
    }

    private var sitesSection: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 9) {
            ForEach(Self.sites, id: \.url) { site in
                if let url = URL(string: site.url) {
                    Link(destination: url) {
                        HStack(spacing: 9) {
                            Image(systemName: site.symbol)
                                .font(.system(size: 14, weight: .light))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(site.title)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Text(site.domain)
                                    .font(.system(size: 10))
                                    .opacity(0.7)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(JARVISPalette.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 54)
                        .roomGlass(RoundedRectangle(cornerRadius: 16))
                    }
                    .accessibilityHint("Safari에서 사이트를 엽니다")
                }
            }
        }
    }

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if messages.isEmpty {
                Text("이디스에게 말을 걸어 보세요. 알람·일정을 말로 잡거나 화면을 열 수 있어요.")
                    .font(.system(size: 13))
                    .foregroundStyle(JARVISPalette.white.opacity(0.75))
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .roomGlass(RoundedRectangle(cornerRadius: 16))
            }
            ForEach(messages) { line in
                HStack {
                    if line.fromOwner { Spacer(minLength: 40) }
                    VStack(alignment: line.fromOwner ? .trailing : .leading, spacing: 3) {
                        Text(line.fromOwner ? "주인님" : (line.engine.map { "EIDIS · \($0)" } ?? "EIDIS"))
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(JARVISPalette.white.opacity(0.7))
                        if let data = line.image, let photo = UIImage(data: data) {
                            Image(uiImage: photo)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 168, height: 168)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .accessibilityLabel("보낸 사진")
                        }
                        if !line.text.isEmpty {
                        Text(line.text)
                            .font(.system(size: 14))
                            .foregroundStyle(line.pending ? JARVISPalette.muted : JARVISPalette.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .roomGlass(RoundedRectangle(cornerRadius: 16),
                                       tint: line.fromOwner ? Color(red: 1, green: 0.84, blue: 0.59) : .white)
                        }
                    }
                    if !line.fromOwner { Spacer(minLength: 40) }
                }
            }
            if voice.isListening {
                Text("듣고 있어요…")
                    .font(.system(size: 12))
                    .foregroundStyle(JARVISPalette.gold)
            }
            Color.clear.frame(height: 1).id(Self.chatBottomID)
        }
    }

    private static let chatBottomID = "eidis.chat.bottom"

    private func scrollChatToBottom(_ scroller: ScrollViewProxy, animated: Bool = true, delay: Double = 0) {
        guard selectedPage == .core, chatOpen else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if animated {
                withAnimation(.easeOut(duration: 0.3)) { scroller.scrollTo(Self.chatBottomID, anchor: .bottom) }
            } else {
                scroller.scrollTo(Self.chatBottomID, anchor: .bottom)
            }
        }
        // 펼치는 애니메이션(0.3초)·사진 썸네일이 자리 잡은 뒤 한 번 더: 들어가자마자 맨 위가 보이던 문제
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.45) {
            guard selectedPage == .core, chatOpen else { return }
            scroller.scrollTo(Self.chatBottomID, anchor: .bottom)
        }
    }

    /// 아래에는 코어 하나만. 누르면 첫 화면.
    private var coreButton: some View {
        Button(action: goHome) {
            // 2026-12-04 DECHIVE: 기계 고리(HUD) 대신 방 조명과 같은 결의 따뜻한 빛 하나.
            // 촛불처럼 천천히 숨 쉬고, 이디스가 듣거나 생각할 때만 조금 더 밝아진다.
            JARVISHearthLight(active: active,
                              awake: voice.isListening || messages.last?.pending == true)
                .allowsHitTesting(false)
            .frame(width: 72, height: 72)
            .contentShape(Circle())
        }
        .buttonStyle(JARVISPressStyle())
        .accessibilityLabel("코어 · 첫 화면")
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
        if let photo = attachedPhoto {
            HStack(spacing: 10) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Text("사진을 같이 보내요")
                    .font(.system(size: 12))
                    .foregroundStyle(JARVISPalette.white.opacity(0.8))
                Spacer()
                Button {
                    attachedPhoto = nil
                    photoItem = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(JARVISPalette.white.opacity(0.7))
                }
                .accessibilityLabel("사진 빼기")
            }
            .padding(8)
            .roomGlass(RoundedRectangle(cornerRadius: 16))
        }
        HStack(spacing: 10) {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Image(systemName: "photo")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(JARVISPalette.white.opacity(0.9))
                    .frame(width: 44, height: 48)
                    .roomGlass(Capsule())
            }
            .accessibilityLabel("사진 붙이기")
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let photo = UIImage(data: data) {
                        attachedPhoto = photo
                    }
                }
            }
            TextField("이디스에게 말하기…", text: $prompt)
                .font(.system(size: 14))
                .submitLabel(.send)
                .focused($inputFocused)
                .onSubmit(submitPrompt)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .roomGlass(Capsule())
                .accessibilityLabel("이디스 텍스트 명령")

            if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || attachedPhoto != nil {
                Button(action: submitPrompt) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 39))
                        .foregroundStyle(Color(red: 1, green: 0.86, blue: 0.64))
                        .shadow(color: Color(red: 1, green: 0.84, blue: 0.59).opacity(0.6), radius: 10)
                }
                .accessibilityLabel("메시지 전송")
            } else {
                Button {
                    toggleMicrophone()
                } label: {
                    Image(systemName: voice.isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Color(red: 0.16, green: 0.1, blue: 0.02))
                        .frame(width: 48, height: 48)
                        .background(RadialGradient(colors: [.white, Color(red: 1, green: 0.88, blue: 0.69), Color(red: 0.91, green: 0.71, blue: 0.42)],
                                                   center: UnitPoint(x: 0.5, y: 0.4), startRadius: 0, endRadius: 30), in: Circle())
                        .shadow(color: Color(red: 1, green: 0.84, blue: 0.59).opacity(0.55), radius: 12)
                }
                .disabled(voice.busy)
                .accessibilityLabel(voice.isListening ? "음성 인식 완료" : "음성 인식 시작")
            }
        }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    /// 왼쪽 가장자리에서 오른쪽으로 밀면 첫 화면으로 (아이폰 뒤로 가기와 같은 손짓).
    private var backGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                guard selectedPage != .core || chatOpen else { return }
                if value.startLocation.x < 40, value.translation.width > 80,
                   abs(value.translation.height) < abs(value.translation.width) { goHome() }
            }
    }

    private func toggleMicrophone() {
        inputFocused = false
        if voice.isListening {
            Task {
                if let text = await voice.finish() {
                    dispatch(text, spoken: true)
                }
            }
        } else {
            Task { await voice.start() }
        }
    }

    private func submitPrompt() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let photo = attachedPhoto {
            // 사진이 붙으면 화면 이동·알람 해석 없이 바로 이디스에게 묻는다
            prompt = ""
            inputFocused = false
            attachedPhoto = nil
            photoItem = nil
            sendPhoto(photo, text: text)
            return
        }
        guard !text.isEmpty else { return }
        prompt = ""
        inputFocused = false
        // 2026-12-06: 대화창에 Claude 키(sk-ant-…)를 붙여 넣으면 키체인에만 저장한다. 대화 기록·맥으로는 보내지 않는다.
        if JARVISDirectClaude.looksLikeKey(text) {
            if selectedPage == .core { withAnimation(.easeOut(duration: 0.3)) { chatOpen = true } }
            let saved = JARVISDirectClaude.saveKey(text)
            messages.append(JARVISChatLine(fromOwner: false, text: saved
                ? "Claude 키를 이 아이폰 키체인에만 저장했어요. 이제 맥북이 꺼져 있어도 제가 직접 답할게요, 주인님."
                : "키를 키체인에 저장하지 못했어요. 한 번만 다시 붙여 넣어 주세요."))
            return
        }
        dispatch(text, spoken: false)
    }

    /// 대화 기록에 남기고 말한다 (코어 탭 대화창).
    /// 글자로 친 대화는 조용히, 마이크로 말한 대화만 소리 내어 답한다 (맥과 같은 규칙).
    private func reply(_ answer: String, for input: String, engine: String? = nil) {
        messages.append(JARVISChatLine(fromOwner: false, text: answer, engine: engine))
        if messages.count > 40 { messages.removeFirst(messages.count - 40) }
        if speakReplies { voice.speak(answer, for: input) }
    }

    private func dispatch(_ input: String, spoken: Bool) {
        if selectedPage == .core { withAnimation(.easeOut(duration: 0.3)) { chatOpen = true } }
        speakReplies = spoken
        messages.append(JARVISChatLine(fromOwner: true, text: input))
        let compact = input.lowercased().replacingOccurrences(of: " ", with: "")
        if (["알람", "모닝콜", "깨워"].contains { compact.contains($0) }) &&
           (["맞춰", "설정", "추가", "등록", "깨워"].contains { compact.contains($0) }) {
            selectedPage = .alarm
            showingAlarmManualEntry = true
            reply("주인님, 이디스 알람 작성 화면을 열었어요. 시간을 확인하고 저장을 눌러 주세요.", for: input)
            return
        }
        if let proposal = JARVISCalendarSpeechParser.parse(input) {
            selectedPage = .calendar
            proposedEvent = proposal
            reply("주인님, \(proposal.evidence)으로 이해했어요. 내용을 확인하고 저장을 눌러 주세요.", for: input)
            return
        }
        if JARVISCalendarSpeechParser.requestsCreation(input) {
            selectedPage = .calendar
            showingCalendarManualEntry = true
            reply("주인님, 날짜나 오전·오후가 불분명해요. 일정 확인 화면에서 정확한 시간을 지정해 주세요.", for: input)
            return
        }
        if let page = JARVISMobilePage.requestedPage(for: input) {
            selectedPage = page
            reply(page.spokenStatus, for: input)
            return
        }
        askQwen(input)
    }

    /// 화면 이동·알람·일정이 아닌 말은 맥에 상주 중인 Qwen에게 보낸다 (기획서 P7 M1).
    /// 맥이 연결되지 않았으면 폰 안의 간단한 응답으로 대신한다.
    /// 2026-12-06: 사진 + 글 → 맥 (Claude가 사진을 본다)
    private func sendPhoto(_ photo: UIImage, text: String) {
        if selectedPage == .core { withAnimation(.easeOut(duration: 0.3)) { chatOpen = true } }
        speakReplies = false
        messages.append(JARVISChatLine(fromOwner: true, text: text, image: JARVISChatPhoto.thumbnail(photo)))
        guard nearby.macLink != .unpaired, let encoded = JARVISChatPhoto.encode(photo) else {
            reply("사진을 맥으로 보내지 못했어요. 맥북 연결을 먼저 확인해 주세요.", for: text)
            return
        }
        askQwen(text, image: encoded)
    }

    private func askQwen(_ input: String, image: String? = nil) {
        // 이번 질문 앞까지의 대화만 함께 보낸다 (최근 8개).
        let history: [[String: String]] = messages.dropLast().filter { !$0.pending }.suffix(8).map {
            ["role": $0.fromOwner ? "user" : "assistant", "content": $0.text]
        }
        // 2026-12-06: 맥이 없거나 방금 연결이 안 됐으면 기다리지 않고 바로 폰이 Claude에 묻는다
        guard nearby.macLink != .unpaired, nearby.macLink != .offline else {
            askDirect(input, history: history, image: image)
            return
        }
        let pendingID = UUID()
        messages.append(JARVISChatLine(id: pendingID, fromOwner: false, text: "생각 중…", pending: true))
        nearby.sendChat(input, history: history, image: image) { answer, _, engine in
            messages.removeAll { $0.id == pendingID }
            if let answer {
                reply(answer, for: input, engine: engine)
                nearby.refreshChatContext()
                nearby.syncOfflineChats()
            } else {
                askDirect(input, history: history, image: image)
            }
        }
    }

    /// 맥 없이 폰이 Claude에 직접 묻는다 (맥에서 받아 둔 기억 묶음 사용, 대화는 맥이 켜지면 맥으로 보냄)
    private func askDirect(_ input: String, history: [[String: String]], image: String?) {
        let pendingID = UUID()
        messages.append(JARVISChatLine(id: pendingID, fromOwner: false, text: "맥 없이 생각 중…", pending: true))
        Task { @MainActor in
            let result = await JARVISDirectClaude.ask(input, history: history, image: image)
            messages.removeAll { $0.id == pendingID }
            switch result {
            case .success(let r): reply(r.text, for: input, engine: r.engine)
            case .failure(.noKey):
                reply(nearby.macLink == .unpaired ? JARVISCommand.response(to: input)
                      : "맥북이 지금 답하지 않아요. 대화창에 Claude 키(sk-ant-…)를 한 번 붙여 넣어 주시면, 맥이 꺼져 있어도 제가 직접 답할게요.", for: input)
            case .failure(.budget): reply("이번 달 Claude 크레딧을 거의 다 써서 맥 없이 답하는 건 쉬고 있어요. 맥이 켜지면 맥에서 답할게요.", for: input)
            case .failure(.network(let why)): reply("맥북도 Claude도 지금 닿지 않아요. \(why)", for: input)
            }
        }
    }
}

/// 코어 탭 한 줄 연결 표시
enum JARVISMacLink {
    case unpaired, nearby, remote, offline, checking

    var routeLabel: String {
        switch self {
        case .unpaired: "맥북 등록하기"
        case .nearby: "맥북 동기화 완료 · 같은 Wi-Fi"
        case .remote: "맥북 동기화 완료 · Tailscale 원격"
        case .offline: "맥북 동기화 완료 · 지금은 연결 안 됨"
        case .checking: "맥북 동기화 완료 · 연결 확인 중"
        }
    }
    var detail: String? {
        self == .offline ? "맥북이 자고 있거나 꺼져 있어요" : nil
    }
}

struct JARVISChatLine: Identifiable, Codable {
    var id = UUID()
    let fromOwner: Bool
    let text: String
    /// 맥 Qwen의 답을 기다리는 동안 보여주는 임시 말풍선
    var pending = false
    /// 2026-12-06: 보낸 사진 썸네일(작은 JPEG, 이 아이폰 안에만), 답한 머리(Opus·Sonnet·Qwen)
    var image: Data? = nil
    var engine: String? = nil

    /// 앱을 껐다 켜도 최근 대화 40개는 이 아이폰 안에 남긴다 (어디로도 보내지 않음).
    private static let storeKey = "eidis.chat.history.v1"
    static func load() -> [JARVISChatLine] {
        guard let data = UserDefaults.standard.data(forKey: storeKey),
              let lines = try? JSONDecoder().decode([JARVISChatLine].self, from: data) else { return [] }
        return lines.filter { !$0.pending }
    }
    static func save(_ lines: [JARVISChatLine]) {
        let kept = Array(lines.filter { !$0.pending }.suffix(40))
        if let data = try? JSONEncoder().encode(kept) { UserDefaults.standard.set(data, forKey: storeKey) }
    }
}

#Preview {
    JARVISHomeView()
}

/// 누르면 살짝 작아지는 버튼 (방 안 물건·코어)
struct JARVISPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 2026-12-06: 대화창 사진. 맥으로 보낼 때는 긴 변 1280px JPEG (원격 통로 500KB 안),
/// 말풍선에 남길 때는 긴 변 360px 썸네일.
enum JARVISChatPhoto {
    static func resized(_ photo: UIImage, longest: CGFloat) -> UIImage {
        let size = photo.size
        let scale = min(1, longest / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// base64가 340KB를 넘지 않게 화질을 낮춰 가며 만든다.
    static func encode(_ photo: UIImage) -> String? {
        for (longest, quality) in [(1280.0, 0.72), (1024.0, 0.6), (800.0, 0.5)] {
            if let data = resized(photo, longest: longest).jpegData(compressionQuality: quality) {
                let text = data.base64EncodedString()
                if text.count <= 340_000 { return text }
            }
        }
        return nil
    }

    static func thumbnail(_ photo: UIImage) -> Data? {
        resized(photo, longest: 360).jpegData(compressionQuality: 0.6)
    }
}

/// 2026-12-06 DECHIVE: 채팅방 맨 위 크레딧 사용량. 맥이 답할 때마다 같이 보내 준 이번 달 값 (이디스 채팅이 쓴 몫).
struct JARVISChatSpend: View {
    @AppStorage("eidis.chat.spend.usd") private var usd = 0.0
    @AppStorage("eidis.chat.spend.calls") private var calls = 0
    @AppStorage("eidis.chat.spend.model") private var model = ""
    @AppStorage("eidis.chat.spend.month") private var month = ""
    @AppStorage("eidis.chat.spend.at") private var at = 0.0
    private let budget = 100.0

    private var thisMonth: Bool {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM"
        return month == f.string(from: Date())
    }

    var body: some View {
        let spent = thisMonth ? usd : 0
        let ratio = min(1, spent / budget)
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "creditcard")
                    .font(.system(size: 10, weight: .semibold))
                Text(String(format: "$%.2f / $%.0f", spent, budget))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
            }
            .foregroundStyle(JARVISPalette.white.opacity(0.92))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(ratio >= 0.8 ? Color.orange : Color(red: 1, green: 0.84, blue: 0.59))
                    .frame(width: max(3, 96 * ratio))
            }
            .frame(width: 96, height: 3)
            Text(detail(spent: spent))
                .font(.system(size: 9))
                .foregroundStyle(JARVISPalette.white.opacity(0.6))
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .roomGlass(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(format: "이번 달 크레딧 %.2f달러 사용, 100달러 중", spent))
    }

    private func detail(spent: Double) -> String {
        guard at > 0, thisMonth else { return "이번 달 크레딧" }
        let head = model.isEmpty ? "" : "\(model) · "
        return head + "대화 \(calls)번"
    }
}
