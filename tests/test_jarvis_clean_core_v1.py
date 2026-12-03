"""UI contract: default resting surface is a core with spoken captions only."""
from pathlib import Path
import unittest
ROOT=Path(__file__).resolve().parents[1]
UI=(ROOT/"macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text()
CHAT=(ROOT/"macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text()
PANEL=(ROOT/"macos/Sources/EidisMac/JarvisLiveDialoguePanel.swift").read_text()
class CleanCoreTests(unittest.TestCase):


    def test_diagnostics_still_available_in_workspace_logic(self):
        self.assertIn("private var diagnosticsPanel", UI)
        self.assertIn("Text(dialogue.status)", UI)
        self.assertIn("voicePauseMenu", UI)
        self.assertIn("dialogue.prepareHomeStandby()", UI)
        self.assertIn("func showSummonCaption()", CHAT)

if __name__=="__main__": unittest.main()
