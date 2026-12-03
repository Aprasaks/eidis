import SwiftUI

/// First native iPhone companion to the current macOS JARVIS.
/// The primary Mac golden core video is real; Mac remote control is not yet paired.
struct JARVISHomeView: View {
    /// 2026-12-03 DECHIVE: 아래에는 코어 하나만. 첫 화면(코어)은 방 안에 놓인 물건들이고,
    /// 물건을 누르면 그 화면이 열린다. 코어를 누르면 언제든 첫 화면으로.
    enum HomeTarget: Equatable { case page(JARVISMobilePage), sites }
    static let homeObjects: [(title: String, symbol: String, target: HomeTarget)] = [
        ("일정", "calendar", .page(.calendar)),
        ("알람", "alarm", .page(.alarm)),
        ("레터", "envelope.open", .page(.letter)),
        ("승인", "checkmark.seal", .page(.approval)),
        ("기억", "books.vertical", .page(.memory)),
        ("SNS", "person.2", .page(.social)),
        ("주식", "chart.xyaxis.line", .page(.stocks)),
        ("프로젝트", "folder", .page(.projects)),
        ("사이트", "globe.asia.australia", .sites)
    ]
    /// 코어 탭의 프로젝트 사이트 (맥 대시보드 사이트 카드와 같은 목록)
    static let sites: [(title: String, domain: String, url: String, symbol: String)] = [
        ("DECHIVE.DEV", "dechive.dev", "https://dechive.dev", "book.closed"),
        ("DECHIVE.APP", "dechive.app", "https://dechive.app", "square.stack.3d.up"),
        ("GUNSAN.COM", "군산.com", "https://xn--6e0b287a.com", "map"),
        ("GUNSAN TABLE TENNIS", "gunsan-table-tennis-association.vercel.app", "https://gunsan-table-tennis-association.vercel.app", "figure.table.tennis")
    ]
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    /// 일정 탭 안의 일정 | 알람 전환
    @State private var scheduleShowsAlarm = false

    private var active: Bool {
        scenePhase == .active && !reduceMotion
    }

    var body: some View {
        ZStack {
            // 2026-12-03: 화면 전체가 EIDIS의 방. 탭마다 방 안의 다른 자리를 본다.
            JARVISRoomBackdrop(page: selectedPage, drag: 0, active: active)

            VStack(spacing: 0) {
                header
                    .padding(.top, 12)
                    .padding(.horizontal, 23)

                GeometryReader { screen in
                ScrollViewReader { scroller in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        if let place = JARVISRoom.place(for: selectedPage) {
                            Text(place)
                                .font(JARVISRoom.hand(30))
                                .shadow(color: .black.opacity(0.55), radius: 10)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 6)
                                .padding(.bottom, 14)
                        }
                        if selectedPage == .core {
                            greeting
                            if chatOpen {
                                chatSection
                                    .padding(.top, 22)
                            } else {
                                // 인사는 창밖 하늘에, 물건은 방 안에
                                Spacer(minLength: 26)
                                homeObjectField
                                Spacer(minLength: 16)
                                lastReply
                            }
                        } else if selectedPage == .memory {
                            JARVISMemoryTabView(calendar: calendar, nearby: nearby)
                        } else if selectedPage == .calendar || selectedPage == .alarm {
                            scheduleTab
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
                if selectedPage == .core { composer }
                if !inputFocused { coreButton }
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
        }
        .onChange(of: messages.count) { _, _ in JARVISChatLine.save(messages) }
        // 알람은 이제 일정 탭 안에 있다 (말로 "알람 맞춰" 해도 일정 탭의 알람 쪽으로)
        .onChange(of: selectedPage, initial: true) { _, page in
            if page == .alarm { scheduleShowsAlarm = true; selectedPage = .calendar }
        }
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
            if selectedPage != .core {
                Text(selectedPage == .alarm ? "알람" : selectedPage.title)
                    .font(JARVISRoom.hand(26))
                    .shadow(color: .black.opacity(0.5), radius: 8)
            }
        }
        .frame(height: 58)
    }

    /// 일정 · 알람 한 탭. 위의 유리 스위치로 바꾼다.
    private var scheduleTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                ForEach([false, true], id: \.self) { alarm in
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { scheduleShowsAlarm = alarm }
                    } label: {
                        Label(alarm ? "알람" : "일정", systemImage: alarm ? "alarm" : "calendar")
                            .font(.system(size: 13, weight: scheduleShowsAlarm == alarm ? .semibold : .regular))
                            .foregroundStyle(JARVISPalette.white.opacity(scheduleShowsAlarm == alarm ? 1 : 0.6))
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background {
                                if scheduleShowsAlarm == alarm {
                                    Capsule().fill(Color.white.opacity(0.2))
                                        .overlay(Capsule().stroke(Color.white.opacity(0.4), lineWidth: 0.6))
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(scheduleShowsAlarm == alarm ? .isSelected : [])
                }
            }
            .padding(3)
            .roomGlass(Capsule())

            if scheduleShowsAlarm {
                JARVISAlarmView(store: alarms)
            } else {
                JARVISCalendarView(store: calendar, nearby: nearby)
            }
        }
    }

    private var greeting: some View {
        VStack(spacing: 10) {
            Text("안녕하세요 DECHIVE")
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

    /// 방 안에 놓인 물건들. 3줄로 놓되 가운데 줄은 살짝 내려서 선반처럼 보이게.
    private var homeObjectField: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            ForEach(Array(Self.homeObjects.enumerated()), id: \.offset) { index, object in
                Button { openHome(object.target) } label: {
                    VStack(spacing: 7) {
                        Image(systemName: object.symbol)
                            .font(.system(size: 25, weight: .light))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Color(red: 1, green: 0.95, blue: 0.86))
                            .shadow(color: Color(red: 1, green: 0.85, blue: 0.6).opacity(0.75), radius: 9)
                            .frame(width: 64, height: 64)
                            .roomGlass(RoundedRectangle(cornerRadius: 22, style: .continuous),
                                       tint: Color(red: 1, green: 0.9, blue: 0.75))
                        Text(object.title)
                            .font(JARVISRoom.hand(23))
                            .shadow(color: .black.opacity(0.6), radius: 6)
                    }
                    .frame(maxWidth: .infinity)
                    .offset(y: index % 3 == 1 ? 10 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(JARVISPressStyle())
                .accessibilityLabel(object.title)
            }
        }
        .padding(.horizontal, 6)
    }

    /// 첫 화면 아래: 이디스의 마지막 말 한 줄. 누르면 대화를 크게 펼친다.
    private var lastReply: some View {
        Button { withAnimation(.easeOut(duration: 0.3)) { chatOpen = true } } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("EIDIS")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(JARVISPalette.white.opacity(0.7))
                    Text(messages.last(where: { !$0.fromOwner })?.text ?? "이디스에게 말을 걸어 보세요. 알람·일정을 말로 잡거나 무엇이든 물어볼 수 있어요.")
                        .font(.system(size: 13.5))
                        .foregroundStyle(JARVISPalette.white.opacity(0.92))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(JARVISPalette.white.opacity(0.6))
                    .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .roomGlass(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityHint("대화 전체 보기")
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

    private func openHome(_ target: HomeTarget) {
        inputFocused = false
        switch target {
        case .sites: showingSites = true
        case .page(let page): withAnimation(.easeInOut(duration: 0.35)) { selectedPage = page }
        }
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
                        Text(line.fromOwner ? "DECHIVE" : "EIDIS")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(JARVISPalette.white.opacity(0.7))
                        Text(line.text)
                            .font(.system(size: 14))
                            .foregroundStyle(line.pending ? JARVISPalette.muted : JARVISPalette.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .roomGlass(RoundedRectangle(cornerRadius: 16),
                                       tint: line.fromOwner ? Color(red: 1, green: 0.84, blue: 0.59) : .white)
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
    }

    /// 아래에는 코어 하나만. 누르면 첫 화면.
    private var coreButton: some View {
        Button(action: goHome) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [.white, Color(red: 1, green: 0.88, blue: 0.69).opacity(0.95),
                                                  Color(red: 0.91, green: 0.71, blue: 0.42).opacity(0.55), .clear],
                                         center: .center, startRadius: 0, endRadius: 30))
                    .frame(width: 58, height: 58)
                    .shadow(color: Color(red: 1, green: 0.84, blue: 0.59).opacity(selectedPage == .core && !chatOpen ? 0.9 : 0.5), radius: 16)
                Circle()
                    .stroke(Color.white.opacity(0.55), lineWidth: 0.8)
                    .frame(width: 70, height: 70)
            }
            .frame(width: 84, height: 76)
            .contentShape(Circle())
        }
        .buttonStyle(JARVISPressStyle())
        .accessibilityLabel("코어 · 첫 화면")
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField("이디스에게 말하기…", text: $prompt)
                .font(.system(size: 14))
                .submitLabel(.send)
                .focused($inputFocused)
                .onSubmit(submitPrompt)
                .padding(.horizontal, 16)
                .frame(height: 48)
                .roomGlass(Capsule())
                .accessibilityLabel("이디스 텍스트 명령")

            if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        guard !text.isEmpty else { return }
        prompt = ""
        inputFocused = false
        dispatch(text, spoken: false)
    }

    /// 대화 기록에 남기고 말한다 (코어 탭 대화창).
    /// 글자로 친 대화는 조용히, 마이크로 말한 대화만 소리 내어 답한다 (맥과 같은 규칙).
    private func reply(_ answer: String, for input: String) {
        messages.append(JARVISChatLine(fromOwner: false, text: answer))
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
            scheduleShowsAlarm = true
            selectedPage = .calendar
            showingAlarmManualEntry = true
            reply("DECHIVE, 이디스 알람 작성 화면을 열었어요. 시간을 확인하고 저장을 눌러 주세요.", for: input)
            return
        }
        if let proposal = JARVISCalendarSpeechParser.parse(input) {
            selectedPage = .calendar
            proposedEvent = proposal
            reply("DECHIVE, \(proposal.evidence)으로 이해했어요. 내용을 확인하고 저장을 눌러 주세요.", for: input)
            return
        }
        if JARVISCalendarSpeechParser.requestsCreation(input) {
            selectedPage = .calendar
            showingCalendarManualEntry = true
            reply("DECHIVE, 날짜나 오전·오후가 불분명해요. 일정 확인 화면에서 정확한 시간을 지정해 주세요.", for: input)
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
    private func askQwen(_ input: String) {
        guard nearby.macLink != .unpaired else {
            reply(JARVISCommand.response(to: input), for: input)
            return
        }
        // 이번 질문 앞까지의 대화만 맥에 함께 보낸다 (최근 8개).
        let history: [[String: String]] = messages.dropLast().filter { !$0.pending }.suffix(8).map {
            ["role": $0.fromOwner ? "user" : "assistant", "content": $0.text]
        }
        let pendingID = UUID()
        messages.append(JARVISChatLine(id: pendingID, fromOwner: false, text: "생각 중…", pending: true))
        nearby.sendChat(input, history: history) { answer, _ in
            messages.removeAll { $0.id == pendingID }
            if let answer {
                reply(answer, for: input)
            } else {
                reply("맥북이 지금 답하지 않아서 Qwen한테 전하지 못했어요. 맥이 자고 있거나 꺼져 있을 수 있어요. 깨운 뒤 다시 보내 주세요.", for: input)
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
