import unittest
from pathlib import Path

SRC = Path(__file__).resolve().parents[1] / "macos/Sources/EidisMac"


class EidisHoldSwitch(unittest.TestCase):
    """2026-12-07: ~/.jarvis-lab/hold 하나로 시간 맞춰 도는 일을 전부 멈춘다."""

    def test_hold_file(self):
        self.assertIn('".jarvis-lab/hold"', (SRC / "EidisHold.swift").read_text())

    def test_every_scheduled_entry_checks_hold(self):
        for name in ["EidisNightChain", "JarvisWikiNightShift", "JarvisCarouselRunner", "JarvisAIUpdateDaily",
                     "JarvisThreadsPublisher", "JarvisInstagramPublisher", "JarvisAgentTerminalBay"]:
            self.assertIn("EidisHold.active()", (SRC / f"{name}.swift").read_text(), name)

    def test_workroom_auto_checks_hold(self):
        text = (SRC.parents[2] / "jarvis/workroom.py").read_text()
        self.assertIn('HOLD_FILE = Path.home() / ".jarvis-lab" / "hold"', text)


if __name__ == "__main__":
    unittest.main()
