"""EIDIS 뉴런 세포 (2026-12-01): 금빛 코어 대신 뇌 모양 세포, 보드를 열면 세포가 그 보드를 그린다."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"


class NeuronField(unittest.TestCase):
    def setUp(self):
        self.src = (MAC / "JarvisNeuronField.swift").read_text(encoding="utf-8")
        self.overlay = (MAC / "JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")

    def test_runs_on_gpu_not_swiftui_canvas(self):
        # 상시 화면: Canvas 버전은 CPU 9~12%, Metal 버전은 약 1%
        self.assertIn("kernel void stepCells", self.src)
        self.assertIn("MTKViewDelegate", self.src)
        self.assertNotIn("Canvas {", self.src)

    def test_always_on_budget(self):
        self.assertIn("paused: !env.visible", self.src)          # 안 보이면 멈춘다
        self.assertIn("NSWorkspace.screensDidSleepNotification", self.src)
        self.assertIn("target != nil ? 4 : (activity > 0.3 ? 30 : 15)", self.src)
        self.assertIn("env.onPower ? 2600 : 1400", self.src)     # 배터리면 세포 수를 줄인다

    def test_opt_out_keeps_gold_core(self):
        self.assertIn('"eidis.neuron.enabled"', self.src)
        self.assertIn("if neuronMode {", self.overlay)
        self.assertIn("JarvisLoopingCore(videoURL: videoURL, compact: compactCore,", self.overlay)

    def test_board_revealed_after_cells_assemble(self):
        self.assertIn("static let assembleSeconds = 1.15", self.src)
        self.assertIn(".opacity(neuronMode && !boardRevealed ? 0 : 1)", self.overlay)
        self.assertIn(".onChange(of: neuronTarget?.kind)", self.overlay)

    def test_board_test_link_is_allowlisted(self):
        server = (MAC / "JarvisBundledServer.swift").read_text(encoding="utf-8")
        self.assertIn('url.host == "board"', server)
        self.assertIn('guard ["weather", "stocks", "calendar", "close", "unfocus", "focus1", "focus2", "focus3", "focus4", "focus5", "focus6",\n               "dev", "letter", "gunsan", "tableTennis", "wiki", "detail", "detail2", "back", "bargeTest", "dash", "dashClose", "scoutTest"].contains(name)\n                || JarvisOverlayConversation.testPhrases[name] != nil else { return }', self.overlay)


if __name__ == "__main__":
    unittest.main()
