"""Body diagram layout gate catches the overlaps seen in K03-14..17 (2026-11-30)."""
import json, struct, tempfile, unittest, zlib, importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("layout_check", ROOT / "tools/knowledge/layout_check.py")
lc = importlib.util.module_from_spec(spec); spec.loader.exec_module(lc)


def png(path, w=1672, h=941):
    raw = b"".join(b"\x00" + b"\x00\x00\x00" * w for _ in range(h))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


GOOD = {"canvas": {"w": 1672, "h": 941},
        "boxes": [{"id": "a", "x": 100, "y": 300, "w": 400, "h": 200}, {"id": "b", "x": 1100, "y": 300, "w": 400, "h": 200}],
        "texts": [{"id": "t1", "text": "입력", "x": 150, "y": 360, "w": 200, "h": 60, "box": "a"},
                  {"id": "t2", "text": "출력", "x": 1150, "y": 360, "w": 200, "h": 60, "box": "b"},
                  {"id": "t3", "text": "변환", "x": 740, "y": 330, "w": 120, "h": 40}],
        "lines": [{"id": "l1", "points": [[500, 400], [1100, 400]], "from": "a", "to": "b"}]}


class LayoutGate(unittest.TestCase):
    def run_with(self, manifest):
        d = Path(tempfile.mkdtemp()); png(d / "body-01.png")
        (d / "body-01.layout.json").write_text(json.dumps(manifest))
        return lc.check(d)

    def test_clean_layout_passes(self):
        self.assertEqual(self.run_with(GOOD), [])

    def test_arrow_through_label_fails(self):   # K03-15 / K03-17
        m = json.loads(json.dumps(GOOD)); m["texts"][2]["y"] = 385
        self.assertTrue(any("지나가" in p for p in self.run_with(m)))

    def test_arrow_through_unrelated_box_fails(self):   # K03-16
        m = json.loads(json.dumps(GOOD)); m["boxes"].append({"id": "mid", "x": 650, "y": 330, "w": 60, "h": 140})
        self.assertTrue(any("관통" in p for p in self.run_with(m)))

    def test_text_cut_by_box_fails(self):   # K03-14 "…다음 상황을 만들"
        m = json.loads(json.dumps(GOOD)); m["texts"][1]["w"] = 400
        self.assertTrue(any("안쪽 여백" in p for p in self.run_with(m)))

    def test_missing_manifest_fails(self):
        d = Path(tempfile.mkdtemp()); png(d / "body-01.png")
        self.assertTrue(lc.check(d))


if __name__ == "__main__":
    unittest.main()


class LayoutGateWiring(unittest.TestCase):
    AGENT = (ROOT / "macos/Sources/EidisMac/JarvisAgentTerminalBay.swift").read_text()

    def test_night_run_must_pass_the_layout_gate(self):
        self.assertIn("&& brandStamped && layoutPassed", self.AGENT)
        self.assertIn("Self.checkKnowledgeLayout(run.directory)", self.AGENT)
        self.assertIn("body-01.layout.json으로 함께 저장한다", self.AGENT)

    def test_layout_failures_go_to_body_only_repair(self):
        self.assertIn("|| Self.layoutCheckFailed(folder)", self.AGENT)
        self.assertIn('"body-01.layout.json","layout-check.txt"]', self.AGENT)
        self.assertIn("layout-check.txt가 있으면 이디스의 좌표 검사에서 떨어진 것이다", self.AGENT)
