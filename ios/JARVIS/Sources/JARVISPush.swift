import UIKit
import UserNotifications

/// 잠금화면 알림 (APNs). 기기 토큰을 받아 두었다가, 인증된 Mac 연결로 등록한다
/// (JARVISMobileNearbyCalendar.registerPushIfNeeded). 알림을 누르면 해당 화면(SNS)을 연다.
final class JARVISPushAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let tokenKey = "jarvis.push.deviceToken"

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // 2026-12-06 잠금화면 이디스 걷어냄: 남은 활동 내리고 기록 지우기
        Task { @MainActor in JARVISLiveWorkCleanup.run() }
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async { application.registerForRemoteNotifications() }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: Self.tokenKey)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        UserDefaults.standard.removeObject(forKey: Self.tokenKey)
    }

    /// 2026-12-04: 맥이 밤에 켜지면 보내는 조용한 푸시({"flushOutbox": true}).
    /// 맥이 꺼져 있을 때 폰에 담아 둔 승인·보류를 이때 보낸다 (JARVISOutbox). 화면은 띄우지 않는다.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        // 2026-12-14 아침 알람: 맥에서 깼으면 그날 06:30 예비 알람만 지운다 (JARVISMorningBackup)
        if let day = userInfo["cancelMorningBackup"] as? String {
            Task { @MainActor in
                if #available(iOS 26.0, *) {
                    JARVISMorningBackup.cancel(day: day)
                    await JARVISMorningBackup.topUp()
                }
                completionHandler(.newData)
            }
            return
        }
        if #available(iOS 26.0, *) { Task { @MainActor in await JARVISMorningBackup.topUp() } }
        guard userInfo["flushOutbox"] as? Bool == true else { completionHandler(.noData); return }
        Task { @MainActor in
            if let nearby = JARVISMobileNearbyCalendar.current {
                nearby.flushOutbox { completionHandler(.newData) }
            } else {
                JARVISOutbox.flush { sent, _ in completionHandler(sent > 0 ? .newData : .noData) }
            }
        }
    }

    // 앱이 열려 있을 때도 배너로 보여준다.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    // 알림을 누르면 자비스의 해당 화면으로 (jarvis://social)
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let page = response.notification.request.content.userInfo["page"] as? String ?? "social"
        if page.range(of: "^[a-z]{1,20}$", options: .regularExpression) != nil, let url = URL(string: "jarvis://" + page) {
            DispatchQueue.main.async { UIApplication.shared.open(url) }
        }
        completionHandler()
    }
}
