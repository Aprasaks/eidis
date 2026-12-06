import Foundation

/// User-owned JARVIS alarm specification, separate from Apple Clock and Calendar.
struct JARVISAlarmRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var hour: Int
    var minute: Int
    /// Gregorian weekday numbers (Sunday=1, Monday=2 ... Saturday=7).
    /// Empty array means the *next* occurrence, exactly once.
    var weekdays: [Int]
    var isEnabled: Bool
    var createdAt: Date
    /// 2026-12-07 알람마다 소리 고르기 (JARVISAlarmSound.id). nil = 예전 알람 → 모닝콜(점호)
    var sound: String?

    init(id: UUID = UUID(), title: String = "좋은 아침이에요, 주인님",
         hour: Int = 7, minute: Int = 0, weekdays: [Int] = [],
         isEnabled: Bool = true, createdAt: Date = Date(), sound: String? = nil) {
        self.id = id
        self.title = title
        self.hour = hour
        self.minute = minute
        self.weekdays = weekdays
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.sound = sound
    }

    func validate() throws {
        guard (0...23).contains(hour), (0...59).contains(minute) else {
            throw JARVISAlarmError.invalid("시간이 올바르지 않아요.")
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, cleanTitle.count <= 60 else {
            throw JARVISAlarmError.invalid("알람 이름은 1~60자로 입력해 주세요.")
        }
        guard weekdays.count == Set(weekdays).count,
              weekdays.allSatisfy({ (1...7).contains($0) }) else {
            throw JARVISAlarmError.invalid("반복 요일을 다시 확인해 주세요.")
        }
    }

    func nextFire(after now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        let matching = DateComponents(hour: hour, minute: minute, second: 0)
        guard let next = calendar.nextDate(after: now, matching: matching,
                                           matchingPolicy: .nextTime,
                                           repeatedTimePolicy: .first,
                                           direction: .forward) else { return nil }
        if weekdays.isEmpty { return next }

        // Compare Gregorian user-selected weekdays to local calendar weekdays.
        for offset in 0...7 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: next),
                  let occurrence = calendar.nextDate(after: date.addingTimeInterval(-1),
                    matching: matching, matchingPolicy: .nextTime,
                    repeatedTimePolicy: .first, direction: .forward) else { continue }
            if weekdays.contains(calendar.component(.weekday, from: occurrence)) {
                return occurrence
            }
        }
        return nil
    }

    var timeLabel: String {
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%@ %d:%02d", hour < 12 ? "오전" : "오후", hour12, minute)
    }

    var recurrenceLabel: String {
        guard !weekdays.isEmpty else { return "한 번만" }
        if Set(weekdays) == Set(1...7) { return "매일" }
        if Set(weekdays) == Set(2...6) { return "평일" }
        if Set(weekdays) == Set([1, 7]) { return "주말" }
        let names = [1: "일", 2: "월", 3: "화", 4: "수", 5: "목",
                     6: "금", 7: "토"]
        return weekdays.sorted().compactMap { names[$0] }.joined(separator: "·") + "요일"
    }
}

enum JARVISAlarmError: LocalizedError {
    case invalid(String)
    case storage(String)
    case unsupported
    case denied
    case system(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message), .storage(let message), .system(let message):
            message
        case .unsupported:
            "이디스 알람은 iOS 26 이상에서 사용할 수 있어요."
        case .denied:
            "알람 권한이 필요해요. iPhone 설정에서 EIDIS의 알람 접근을 허용해 주세요."
        }
    }
}

/// 2026-12-07 주인님 "알람에 소리 설정할 수 있게": 앱 안에 넣은 소리들 (모두 30초 안쪽, 파일은 맥에만 · 공개 저장소에 안 올림)
enum JARVISAlarmSound {
    struct Option: Identifiable, Hashable { let id: String; let label: String; let line: String }
    static let systemDefault = "default"
    static let options: [Option] = [
        Option(id: "luna_0600.caf", label: "루나 · 6시", line: "주인님 6시에요. 일어나실 시간이에요."),
        Option(id: "luna_0630.caf", label: "루나 · 6시 30분", line: "주인님 벌써 6시 30분이에요. 이젠 진짜 일어나야 돼요."),
        Option(id: "eidis_wake.caf", label: "모닝콜 · 점호", line: "현재 시간 6시 30분 · 일어났어? 빨리 일어나"),
        Option(id: systemDefault, label: "아이폰 기본 알람음", line: "")
    ]
    static let fallback = "eidis_wake.caf"

    /// 알람 시각에 맞는 처음 소리: 6:00 → 루나 6시, 6:30 → 루나 6시 30분
    static func suggested(hour: Int, minute: Int) -> String {
        if hour == 6 && minute == 0 { return "luna_0600.caf" }
        if hour == 6 && minute == 30 { return "luna_0630.caf" }
        return fallback
    }

    static func resolved(_ id: String?) -> String {
        let id = id ?? fallback
        guard id != systemDefault, options.contains(where: { $0.id == id }),
              Bundle.main.url(forResource: id, withExtension: nil) != nil else { return systemDefault }
        return id
    }

    static func label(_ id: String?) -> String {
        options.first { $0.id == (id ?? fallback) }?.label ?? "아이폰 기본 알람음"
    }
}
