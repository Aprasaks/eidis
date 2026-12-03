from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
S=ROOT/'macos/Sources/EidisMac'
M=(S/'JarvisLiveDashboard.swift').read_text()
V=""  # 지운 예전 대시보드 (2026-12-03)
P=(S/'JarvisKnowledgeMidnightNavigation.swift').read_text()

class MidnightNavigation(unittest.TestCase):
    def test_kst_daily_once(self):
        self.assertIn('TimeZone(identifier: "Asia/Seoul")',P)
        self.assertIn('parts.hour == 0, parts.minute == 0',P)
        self.assertIn('lastOpenedDay != dayKey',P)
        self.assertIn('defaults.set(day, forKey: key)',M)
if __name__=='__main__':unittest.main()
