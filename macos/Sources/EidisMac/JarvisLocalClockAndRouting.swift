import Foundation

/// Local system clock is the source of truth for "today / weekday / current time".
/// No LLM, network, project notes or previously cached chat replies are used.
enum JarvisLocalClock {
    enum Intent: Equatable { case date, time, both }

    static func parse(_ utterance: String) -> Intent? {
        let withoutWake = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(이디스|자비스|jarvis|eidis)[,，.!！?？\s]*"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .lowercased()
        let clean=withoutWake.replacingOccurrences(of: #"[ \t\n\r.!,，?？!！]+"#,
                                                    with: "", options: .regularExpression)
        if Set(["오늘은무슨요일이야","오늘무슨요일이야","오늘무슨요일",
                "오늘은무슨요일","오늘요일","오늘요일은","오늘의요일",
                "지금무슨요일이야","지금무슨요일","오늘이무슨요일이야",
                "오늘이몇월며칠이야","오늘몇월며칠","오늘은몇월며칠",
                "오늘은몇월며칠이야","오늘며칠이야","오늘며칠",
                "오늘날짜","오늘날짜는","오늘날짜뭐야","오늘날짜알려줘",
                "오늘의날짜","오늘이몇일이야","지금날짜","지금날짜알려줘",
                "현재날짜","현재날짜알려줘","올해몇년도야","올해몇년이야",
                "오늘이몇월몇일이야","오늘몇월몇일이야"]).contains(clean) {
            return .date
        }
        if Set(["지금몇시야","현재몇시야","지금몇시","지금몇시인지알려줘",
                "지금시간","지금시간알려줘","현재시간","현재시간알려줘",
                "지금몇시몇분","지금몇시몇분이야","몇시야","지금시각",
                "현재시각"]).contains(clean) { return .time }
        if Set(["오늘날짜와시간","오늘날짜와시간알려줘",
                "지금날짜와시간","현재날짜와시간",
                "지금몇월몇일몇시야","날짜랑시간알려줘"]).contains(clean) {
            return .both
        }
        return nil
    }

    static func context(now:Date=Date(),zone:TimeZone = .current) -> String {
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.calendar=Calendar(identifier:.gregorian)
        formatter.timeZone=zone
        formatter.dateFormat="yyyy-MM-dd HH:mm Z"
        return formatter.string(from:now)
    }

    static func answer(_ intent: Intent, now: Date = Date(),
                       zone: TimeZone = .current) -> String {
        let formatter=DateFormatter()
        formatter.calendar=Calendar(identifier: .gregorian)
        formatter.timeZone=zone
        formatter.locale=Locale(identifier:"ko_KR")
        let result: String
        switch intent {
        case .date:
            formatter.dateFormat="yyyy년 M월 d일 EEEE"
            result=formatter.string(from:now)
        case .time:
            formatter.dateFormat="a h시 m분"
            result=formatter.string(from:now)
        case .both:
            formatter.dateFormat="yyyy년 M월 d일 EEEE a h시 m분"
            result=formatter.string(from:now)
        }
        let label=zone.abbreviation(for: now) ?? zone.identifier
        return "DECHIVE, Mac 시스템 시각 기준 \(result)입니다. (\(zone.identifier), \(label))"
    }
}

/// Strip only an explicit standalone addressing prefix, never DECHIVE or
/// a substring of an ordinary word. Preserve the original transcript in UI.
enum JarvisDialogueInput {
    static func command(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            // 2026-12-07: "헤이 이디스 …", "헤이 예스 …"처럼 받아 적힌 호출어도 앞에서 뗀다
            .replacingOccurrences(of: #"^(?:헤이|해이|hey)(?=$|[\s,，.!！?？])[,，.!！?？\s]*(?:예스(?=$|[\s,，.!！?？])[,，.!！?？\s]*)?"#,
                                  with: "", options: [.regularExpression,.caseInsensitive])
            .replacingOccurrences(of: #"^(?:hey\s+)?(이디스|에이디스|에디스|아이디스|자비스|데카|jarvis|eidis|edith|eddis|edis|idis|aidis)(?=$|[\s,，.!！?？])[,，.!！?？\s]*"#,
                                  with: "", options: [.regularExpression,.caseInsensitive])
    }
    // Only an isolated personal wake phrase is a greeting. A following
    // command such as "자비스, 오늘 날씨" must still be routed normally.
    static func personalWakeGreeting(_ text:String) -> (reply:String, end:Bool)? {
        let compact = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"[,，.!！?？\s]+"#, with: "", options: .regularExpression)
        // 영어 음성 인식은 "이디스"를 Edith·Eddis 등으로 받아 적는다. 이름만 불렀을 때만 인사한다.
        let names = ["이디스", "이디스야", "자비스", "자비스야", "eidis", "edith", "eddis", "edis", "idis", "aidis",
                     "jarvis", "heyeidis", "heyedith", "heyjarvis"]
        guard names.contains(compact.lowercased()) else { return nil }
        // 2026-12-07: 설정이 비어 있으면 영어로 인사하던 것을 대화 언어 설정과 맞춘다 ("en"일 때만 영어, 한글로 부르면 한국어)
        let english = JarvisConversationLanguage.english && !compact.contains("이디스") && !compact.contains("자비스")
        return (english ? "What can I help you with?" : "네, DECHIVE. 뭘 도와드릴까요?", false)
    }
    /// 2026-12-07 DECHIVE "헤이 이디스를 잘 못 받아적네": 호출 직후 받아쓰기에 호출어가 조각으로 남는다
    /// ("헤이", "예스", "이디스", "헤이 예스"). 이런 조각만 있는 문장은 질문으로 받지 않고 다시 듣는다.
    /// "예스"·이름만은 호출 직후(justWoken)에만 조각으로 본다 — 평소의 "예스"는 대답일 수 있다.
    static func isWakeFragment(_ text: String, justWoken: Bool) -> Bool {
        let words = text.lowercased()
            .replacingOccurrences(of: #"[,，.!！?？~…]+"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty, words.count <= 3 else { return false }
        let hey: Set<String> = ["헤이", "해이", "hey", "hay", "에이"]
        let names: Set<String> = ["이디스", "이디스야", "에이디스", "에디스", "아이디스", "헤이디스", "이디쓰",
                                  "eidis", "edith", "eddis", "edis", "idis", "aidis"]
        let tails: Set<String> = ["예스", "yes", "이스", "디스"]
        let compact = words.joined()
        if ["헤이이디스", "헤이에디스", "헤이디스", "헤이예스", "heyeidis", "heyedith", "heyyes"].contains(compact) { return true }
        if words.allSatisfy({ hey.contains($0) }) { return true }
        if hey.contains(words[0]), words.dropFirst().allSatisfy({ names.contains($0) || tails.contains($0) }) { return true }
        if justWoken, words.allSatisfy({ names.contains($0) || tails.contains($0) || hey.contains($0) }) { return true }
        return false
    }
    static func presenceOrEnd(_ text:String) -> (reply:String, end:Bool)? {
        let compact=command(text).filter{!$0.isWhitespace}.trimmingCharacters(in:CharacterSet(charactersIn:".!?？!！"))
        if compact.isEmpty || ["있어","거기있어","깨어있어","듣고있어","듣고있니","거기있니","깨어있니","자니","안녕","안녕하세요","내말들려","잘들려"].contains(compact) {
            return ("네, DECHIVE. 듣고 있어요.",false)
        }
        if ["이제쉬어","대화끝","대화종료","대기해","이제대기해","잠깐쉬어","나중에얘기하자","나중에이야기하자","그만듣고있어","그만들어"].contains(compact) {
            return ("네, 필요하면 다시 불러 주세요.",true)
        }
        if stopsListening(text) { return (stopListeningReply,true) }
        return nil
    }

    /// 2026-12-03 DECHIVE: "듣기 꺼줘" → 지금 듣고 있는 마이크를 끈다 (대시보드가 열려 있어도 다시 듣지 않는다).
    /// "Hey EIDIS" 호출은 그대로 살아 있어서, 다시 부르면 다시 듣는다.
    static let stopListeningReply = "네, 듣기 끌게요. 필요하면 Hey EIDIS로 불러 주세요."
    static func stopsListening(_ text: String) -> Bool {
        var compact = command(text).filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: ".!?？!！~"))
        if compact.hasSuffix("요") { compact.removeLast() }
        return ["듣기꺼줘","듣기꺼","듣기꺼봐","듣기꺼라","듣기끄기","듣기끄자","듣기꺼주세","듣기멈춰","듣기중지","듣기종료","듣기그만",
                "듣는거꺼줘","듣는거꺼","듣고있는거꺼줘","듣고있는거꺼","이제듣지마","듣지마","그만들어줘",
                "마이크꺼줘","마이크꺼","마이크끄기","음성인식꺼줘","음성인식꺼"].contains(compact)
    }

    static func asksTodayTasks(_ text: String) -> Bool {
        let compact = command(text).filter { !$0.isWhitespace }.trimmingCharacters(in: CharacterSet(charactersIn: ".!?？!！요"))
        return ["오늘할일", "오늘할일알려줘", "오늘할일뭐야", "오늘할일보여줘",
                "오늘해야할일", "오늘해야할일알려줘", "오늘뭐해야돼", "오늘뭐해야해",
                "오늘할일이뭐야", "오늘할일정리해줘"].contains(compact)
    }
}

/// Conservative routing: action-like language retains the existing audited
/// tool registry. Ordinary conversation can stream without invoking a tool
/// selector, making the first visible answer appear sooner.
enum JarvisConversationSpeedRoute {
    static func shouldStreamWithoutTools(_ utterance: String) -> Bool {
        let compact=utterance.lowercased().replacingOccurrences(of:" ",with:"")
        if compact.isEmpty || compact.count>500 { return false }
        let actionTriggers=[
            "브라우저","웹에서","웹검색","사이트","페이지",
            "네이버","구글","google","github","깃허브","vercel",
            "검색","조회","수집","조사","현황","대시보드",
            "저장","기억","기록","수정","삭제","변경","추가",
            "실행","조작","클릭","전송","발행","게시","설정",
            "열어","켜줘","켜봐","띄워","닫아","꺼줘","접속",
            "보여줘","보여줄","화면","링크","파일","폴더",
            "작업","프로젝트","유튜브","youtube",
            "일정","캘린더","메일","이메일","날씨","실시간",
            "재생","업로드","다운로드","배포","종료",
            "자동화","접근","결제","구매","스크롤",
            "외부","내컴퓨터","내맥","내부기억","내자료","내정보"
        ]
        return !actionTriggers.contains(where: {compact.contains($0)})
    }
}
