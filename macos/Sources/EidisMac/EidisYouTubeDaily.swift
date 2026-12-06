import Foundation

/// 2026-12-06 DECHIVE: 아이폰 유튜브 화면의 하루 조회수 막대 (칠판 자리, "섞기").
///
/// - 확정: 밤 ⑥ YouTube 수집이 남긴 분석 자료(~/.jarvis-lab/youtube/snapshots/날짜.json 의 detail.daily).
///   YouTube가 이틀쯤 늦게 줘서 최근 이틀은 비어 있다.
/// - 잠정: 그 뒤 날짜는 맥 성장 기록(JarvisGrowthLog, 1시간마다 총 조회수)의 하루 차이로 채운다. 오늘은 진행 중.
/// 읽기만 한다 (YouTube에 묻지 않음).
@MainActor
enum EidisYouTubeDaily {
    private static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".jarvis-lab/youtube/snapshots", isDirectory: true)

    /// [{"day": "2026-12-03", "views": 2318, "state": "final"|"provisional"|"today"}], 오래된 날부터, 최대 28일
    static func series(limit: Int = 28) -> [[String: Any]] {
        var rows: [String: (Int, String)] = [:]   // "yyyy-MM-dd" → (views, state)

        // 1) 확정: 가장 최근 분석 자료
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for file in files.prefix(3) {
            guard let data = try? Data(contentsOf: file),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let detail = object["detail"] as? [String: Any],
                  let daily = detail["daily"] as? [[String: Any]], !daily.isEmpty else { continue }
            for item in daily {
                if let day = item["day"] as? String, let views = item["views"] as? Int { rows[day] = (views, "final") }
            }
            break
        }

        // 2) 잠정: 분석 자료 뒤의 날짜는 성장 기록의 총 조회수 하루 차이
        let compact = JarvisGrowthLog.formatter()            // yyyyMMdd
        let dash = DateFormatter()
        dash.locale = Locale(identifier: "en_US_POSIX"); dash.timeZone = .current; dash.dateFormat = "yyyy-MM-dd"
        let lastFinal = rows.keys.max() ?? ""
        let days = JarvisGrowthLog.shared.days
        let today = Calendar.current.startOfDay(for: Date())
        for back in stride(from: limit - 1, through: 0, by: -1) {
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: today),
                  let before = Calendar.current.date(byAdding: .day, value: -1, to: date) else { continue }
            let key = dash.string(from: date)
            guard key > lastFinal, rows[key] == nil,
                  let total = days[compact.string(from: date)]?["youtubeViews"],
                  let previous = days[compact.string(from: before)]?["youtubeViews"], total >= previous else { continue }
            rows[key] = (total - previous, back == 0 ? "today" : "provisional")
        }

        return rows.keys.sorted().suffix(limit).map { ["day": $0, "views": rows[$0]!.0, "state": rows[$0]!.1] }
    }
}
