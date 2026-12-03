from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
DASH = (ROOT/'macos/Sources/EidisMac/JarvisOverlayDashboard.swift').read_text()
CHAT = (ROOT/'macos/Sources/EidisMac/JarvisOverlayConversation.swift').read_text()
OVERLAY = (ROOT/'macos/Sources/EidisMac/JarvisFullscreenOverlay.swift').read_text()
VOICE = (ROOT/'macos/Sources/EidisMac/ElevenLabsVoiceService.swift').read_text()
VOICE_UI = (ROOT/'macos/Sources/EidisMac/NativeSpeech.swift').read_text()

class OnDemandDashboard(unittest.TestCase):
    def test_voice_request_cap_removed_without_removing_safety(self):
        self.assertNotIn('private static let maxRequests = 5', VOICE)
        self.assertNotIn('guard remaining > 0', VOICE)
        self.assertNotIn('remaining == 0', VOICE_UI)
        self.assertNotIn('/5회', VOICE)
        self.assertNotIn('/5회', VOICE_UI)
        self.assertIn('attempts += 1', VOICE)
        self.assertIn('guard !isBusy else', VOICE)
        self.assertIn('guard phrase.count <= Self.maxCharacters', VOICE)
        self.assertIn('guard (enabled || explicitlyPreviewed) && keyPresent', VOICE)
        self.assertIn('case 402, 429: throw ElevenLabsVoiceError.limitOrCredits', VOICE)
        self.assertIn('guard !Task.isCancelled, generation == speechGeneration', VOICE)

if __name__ == '__main__': unittest.main()
