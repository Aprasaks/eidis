import unittest, json, subprocess, shutil, re
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
M=(ROOT/"macos/Sources/EidisMac/JarvisMacNearbyCalendar.swift").read_text()
V=(ROOT/"ios/JARVIS/Sources/JARVISMobileDashboardView.swift").read_text()
P=Path.home()/"Documents/ChatGPT/Dechive Site/scripts/jarvis-knowledge-publish-approved.mjs"
class PublishOrder(unittest.TestCase):
    def test_display_order_and_guard(self):
        self.assertIn('"topicNumber":topic.number',M)
        self.assertIn("if a != b { return a < b }",M)
        self.assertIn("guard isFirstReview(review) else { return }",V)
        self.assertIn("발행 대기 순서",V)
        self.assertIn("review.numberedTitle",V)
    # 2026-12-08: 569 목록(docs/knowledge/knowledge-catalog.json)을 없애서 목록 순서 발행 가짜 CMS 시험도 뺐다.
if __name__=="__main__": unittest.main()
