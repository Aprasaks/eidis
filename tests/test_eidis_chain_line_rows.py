"""2026-12-16: 자정 줄을 건너뛴 날(일시정지·맥 꺼짐) 낮 줄이 잘 끝나도 레터·위키 초안이
"이유 없는 실패"로 오류함에 올라가고, 수리공이 빈 이유를 거절해 2분마다 헛돌던 문제."""
import re
import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "macos" / "Sources" / "EidisMac"


class ChainLineRowsTest(unittest.TestCase):
    def test_rows_read_the_same_line_as_done(self):
        s = (SRC / "EidisWorkroom.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisWikiNightShift.record(EidisNightChain.lineDay())", s)
        self.assertIn("JarvisLetterDaily.record(EidisNightChain.lineDay())", s)
        self.assertNotIn("JarvisWikiNightShift.record(day)", s)
        self.assertNotIn("JarvisLetterDaily.record(day)", s)
        chain = (SRC / "EidisNightChain.swift").read_text(encoding="utf-8")
        self.assertIn('JarvisWikiNightShift.record(lineDay())["draft"]', chain)
        self.assertIn('JarvisLetterDaily.record(lineDay())["state"]', chain)

    def test_repair_never_sends_an_empty_detail(self):
        s = (SRC / "EidisRepair.swift").read_text(encoding="utf-8")
        self.assertIn("static func repairDetail(name: String, detail: String)", s)
        self.assertIn('"detail": detail, "day": day', s)
        self.assertNotIn('"detail": p.detail, "day": day', s)

    def test_failed_repair_call_counts_so_it_cannot_loop(self):
        s = (SRC / "EidisRepair.swift").read_text(encoding="utf-8")
        block = s[s.index("EIDIS repair not started"):]
        block = block[: block.index("return")]
        self.assertIn('forKey: key + ".errors"', block)


if __name__ == "__main__":
    unittest.main()
