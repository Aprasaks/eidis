"""2026-11-27 전면 UI 점검 수정 계약 (소스 텍스트 기준)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"
IOS = ROOT / "ios/JARVIS/Sources"


def read(path):
    return path.read_text(encoding="utf-8")


class UiAuditFixes(unittest.TestCase):


    def test_system_noise_hidden(self):
        bay = read(MAC / "JarvisAgentTerminalBay.swift")
        self.assertIn('guard item["subtype"] as? String == "init" else { return "" }', bay)

    def test_iphone_back_and_connect(self):
        home = read(IOS / "JARVISHomeView.swift")
        # 2026-12-03: 뒤로 가기는 아래 코어 버튼과 왼쪽 가장자리 밀기
        self.assertIn('accessibilityLabel("코어 · 첫 화면")', home)
        self.assertIn("value.startLocation.x < 40", home)
        self.assertIn('Label("Mac 연결하기 · 12자리 코드", systemImage: "link")', read(IOS / "JARVISMobileSocialView.swift"))

    def test_team_id_not_committed(self):
        project = read(ROOT / "ios/JARVIS.xcodeproj/project.pbxproj")
        self.assertNotIn("Z63TP6ZRVH", project)
        self.assertIn('#include? "JARVISRemote.local.xcconfig"', read(ROOT / "ios/JARVISRemote.xcconfig"))


if __name__ == "__main__":
    unittest.main()
