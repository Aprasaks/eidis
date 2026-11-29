"""Knowledge covers: the two brand marks are stamped by EIDIS, never drawn by the image model (2026-11-29)."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
AGENT = (ROOT / "macos/Sources/EidisMac/JarvisAgentTerminalBay.swift").read_text()
TOOL = (ROOT / "tools/knowledge/brand_stamp.swift").read_text()
RULES = (ROOT / "docs/knowledge/KNOWLEDGE_IMAGE_RULES_GENERAL.md").read_text()


class BrandStamp(unittest.TestCase):
    def test_prompt_forbids_drawing_the_marks_and_keeps_zones_empty(self):
        self.assertIn("필기체 DECHIVE 서명은 절대 그리지 않는다", AGENT)
        self.assertIn("x 0–660, y 30–150", AGENT)
        self.assertIn("x 1400–1672, y 780–941", AGENT)
        self.assertIn("절대 직접 그리거나 조판하지 않는다", RULES)

    def test_eidis_stamps_and_checks_before_the_run_can_pass(self):
        self.assertIn("Self.stampKnowledgeBrand(run.directory)", AGENT)
        self.assertIn("run.hasPassingImageReview() && repairPreserved && brandStamped", AGENT)
        self.assertIn('run(["stamp", raw.path, cover.path, brand]) && run(["check", cover.path, brand])', AGENT)
        self.assertIn('"cover-raw.png"', AGENT)
        self.assertIn("protected != nil ||", AGENT)  # repair runs keep the already-stamped cover

    def test_tool_uses_fixed_positions_and_strict_check(self):
        self.assertIn('Mark(name: "brand-top", x: 38, y: 60, w: 534, h: 54)', TOOL)
        self.assertIn('Mark(name: "brand-signature", x: 1466, y: 824, w: 170, h: 78)', TOOL)
        self.assertIn("if ratio < 0.98 { ok = false }", TOOL)
        for f in ("brand-top.png", "brand-signature.png"):
            self.assertTrue((ROOT / "tools/knowledge/brand" / f).is_file())


if __name__ == "__main__":
    unittest.main()
