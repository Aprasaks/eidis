import Foundation
import AlarmKit

/// 2026-12-14 DECHIVE 아침 알람: 깨우는 건 맥(EIDIS, 06:00). 폰은 06:30 예비 알람만.
/// - 앞으로 7일치 06:30 알람(루나 6시 30분)을 하루씩 따로 걸어 둔다 (그날 것만 지울 수 있게).
/// - 맥에서 "일어났어" 하면 조용한 푸시 {"cancelMorningBackup": "yyyyMMdd"}가 와서 그날 것만 지운다.
///   푸시를 못 받으면 예비 알람이 그대로 울린다 → 맥이 꺼져 있거나 못 깨운 날의 안전장치.
/// - 앱이 열릴 때 · 푸시가 올 때마다 7일치를 다시 채운다.
@available(iOS 26.0, *)
@MainActor
enum JARVISMorningBackup {
    static let hour = 6
    static let minute = 30
    static let days = 7
    static let enabledKey = "jarvis.morningBackup.enabled"
    static let skippedKey = "jarvis.morningBackup.skipped"
    static let title = "이디스 예비 알람 · 맥에서 못 깨웠어요"

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Seoul")!; return c
    }

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar
        f.timeZone = calendar.timeZone; f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }

    /// 날짜마다 정해진 알람 ID (E1D15063-0000-4000-8000-0000yyyyMMdd)
    static func id(_ day: String) -> UUID? {
        guard day.count == 8, day.allSatisfy(\.isNumber) else { return nil }
        return UUID(uuidString: "E1D15063-0000-4000-8000-0000" + day)
    }

    static var skipped: [String] {
        get { UserDefaults.standard.stringArray(forKey: skippedKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(20)), forKey: skippedKey) }
    }

    /// 앞으로 울릴 06:30들 (지금 이후 · 7일)
    static func upcoming(from now: Date = Date()) -> [Date] {
        let start = calendar.startOfDay(for: now)
        return (0...days).compactMap { offset -> Date? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        }.filter { $0 > now.addingTimeInterval(60) }.prefix(days).map { $0 }
    }

    static func topUp() async {
        guard JARVISAlarmSystem.manager.authorizationState == .authorized else { return }
        guard enabled else { removeAll(); return }
        let installed = Set((try? JARVISAlarmSystem.manager.alarms.map(\.id)) ?? [])
        let skip = Set(skipped)
        for date in upcoming() {
            let day = dayKey(date)
            guard let id = id(day), !skip.contains(day), !installed.contains(id) else { continue }
            try? await JARVISAlarmSystem.scheduleAlarm(id: id, schedule: .fixed(date), title: title, sound: "luna_0630.caf")
        }
    }

    /// 맥이 깨웠다: 그날 예비 알람만 지운다
    static func cancel(day: String) {
        guard let id = id(day) else { return }
        skipped = skipped.filter { $0 != day } + [day]
        try? JARVISAlarmSystem.remove(id)
    }

    static func removeAll() {
        let now = Date()
        for offset in -1...days + 1 {
            guard let d = calendar.date(byAdding: .day, value: offset, to: now), let id = id(dayKey(d)) else { continue }
            try? JARVISAlarmSystem.remove(id)
        }
    }
}
