"""2026-12-14 DECHIVE 아침 알람·브리핑: 06:00 맥 알람(루나 6시) → "일어났어" → 브리핑(뉴스·군산 날씨·승인 몇 개).
폰은 06:30 예비 알람만, 맥에서 깨면 조용한 푸시로 그날 것만 취소."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos" / "Sources" / "EidisMac"
IOS = ROOT / "ios" / "JARVIS" / "Sources"


class MorningAlarm(unittest.TestCase):
    def setUp(self):
        self.m = (MAC / "EidisMorning.swift").read_text(encoding="utf-8")
        self.n = (MAC / "EidisMorningNews.swift").read_text(encoding="utf-8")

    def test_times_and_saved_sound(self):
        self.assertIn("prepareMinute = 5 * 60 + 30", self.m)
        self.assertIn("alarmMinute = 6 * 60", self.m)
        self.assertIn("lastRingMinute = 6 * 60 + 27", self.m)
        self.assertIn("closeMinute = 12 * 60", self.m)
        self.assertIn(".jarvis-lab/alarm/luna_0600.caf", self.m)
        self.assertIn("일어나세요, 주인님", self.m)
        self.assertIn("6시에요", self.m)

    def test_answer_then_briefing(self):
        self.assertIn('"아침 브리핑 시작할게요."', self.m)
        self.assertIn("sendCancelMorningBackup", self.m)
        for word in ['"일어났"', '"응"', '"알아"']:
            self.assertIn(word, self.m)
        self.assertIn('s.contains("일어나실")', self.m)   # 알람 말 자체는 대답이 아니다

    def test_rings_once_and_waits_for_confirm(self):
        # 2026-12-16 DECHIVE: 폰 알림과 상관없이 6시에 딱 한 번만 · 맥에서 확인 누르면 브리핑
        self.assertNotIn("repeatSeconds", self.m)
        self.assertIn('"eidis.morning.rang."', self.m)
        self.assertIn("!UserDefaults.standard.bool(forKey: rangKey)", self.m)
        self.assertIn("UserDefaults.standard.set(true, forKey: rangKey)", self.m)
        self.assertNotIn("self.listen?()", self.m)
        self.assertIn('Text("확인")', self.m)
        self.assertIn('self?.answered(how: "button")', self.m)
        conv = (MAC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("EidisMorning.shared.ringing, EidisMorning.isAwakeAnswer(questionText)", conv)
        self.assertNotIn("heard something else while ringing", conv)

    def test_room_picture_untouched(self):
        self.assertNotIn("eidis-room", self.m)
        self.assertNotIn("FIXED_HOUR", self.m)

    def test_briefing_contents(self):
        self.assertIn("35.9675", self.m)           # 군산 날씨
        self.assertIn("승인 기다리는", self.m)
        self.assertNotIn("yna.co.kr", self.n)      # 연합뉴스: AI 활용 금지
        self.assertIn("EidisClaudeChat.ask", self.n)  # DECHIVE: Claude API(매달 $100 크레딧)
        self.assertIn("주식 시세·증시 기사는 넣지 않는다", self.n)
        self.assertIn("allowed.contains(link)", self.n)

    def test_conversation_hook(self):
        conv = (MAC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        self.assertIn("EidisMorning.shared.ringing", conv)
        self.assertIn("EidisMorning.isAwakeAnswer(questionText)", conv)
        self.assertIn("func speakMorningBriefing", conv)
        server = (MAC / "JarvisBundledServer.swift").read_text(encoding="utf-8")
        self.assertIn("EidisMorning.shared.start()", server)


class PhoneBackup(unittest.TestCase):
    def test_backup_alarm(self):
        b = (IOS / "JARVISMorningBackup.swift").read_text(encoding="utf-8")
        self.assertIn("static let hour = 6", b)
        self.assertIn("static let minute = 30", b)
        self.assertIn('sound: "luna_0630.caf"', b)
        self.assertIn(".fixed(date)", b)
        # 2026-12-16 DECHIVE "예비 알람 끄기": 꺼 두고, 이미 걸린 것은 지운다
        self.assertIn("static let enabled = false", b)
        self.assertIn("guard enabled else { removeAll(); return }", b)
        push = (IOS / "JARVISPush.swift").read_text(encoding="utf-8")
        self.assertIn('userInfo["cancelMorningBackup"]', push)
        self.assertIn("JARVISMorningBackup.cancel(day: day)", push)
        proj = (ROOT / "ios" / "JARVIS.xcodeproj" / "project.pbxproj").read_text(encoding="utf-8")
        self.assertIn("JARVISMorningBackup.swift in Sources", proj)


if __name__ == "__main__":
    unittest.main()
