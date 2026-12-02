"""Behavior contract for JARVIS live turn taking; microphone is hardware-tested separately."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
CHAT = (ROOT / "macos/Sources/EidisMac/JarvisOverlayConversation.swift").read_text()
SPEECH = (ROOT / "macos/Sources/EidisMac/NativeSpeech.swift").read_text()
OVERLAY = (ROOT / "macos/Sources/EidisMac/JarvisFullscreenOverlay.swift").read_text()
PANEL = (ROOT / "macos/Sources/EidisMac/JarvisLiveDialoguePanel.swift").read_text()
ROOM = (ROOT / "macos/Sources/EidisMac/JarvisCommandCenterView.swift").read_text()


class JarvisLiveDialogueContract(unittest.TestCase):
    def test_partial_transcription_is_actual_on_device_audio(self):
        for value in ('shouldReportPartialResults = true',
                      'requiresOnDeviceRecognition = true',
                      'self.transcript = self.assembled.receive('):
            self.assertIn(value, SPEECH)
        for value in ('listener.$transcript.sink', 'liveTranscript = String(partial.prefix(6000))',
                      'lastPartialAt = Date()', 'LIVE · 음성 받아쓰기',
                      '받아쓰기 중 · 멈추면 질문 자동 전송'):
            self.assertIn(value, CHAT + PANEL)
        self.assertNotIn('prediction =', PANEL)
        self.assertNotIn('predictedText', CHAT)

    def test_auto_finish_is_bounded_and_can_be_turned_off(self):
        for value in ('startSilenceDetection(token: token)',
                      'self.autoTurnEnabled',
                      'Date().timeIntervalSince(lastPartialAt) >= self.silenceWaitSeconds',
                      'self.completeUtterance()', 'silenceTask?.cancel()',
                      'func pauseMicrophone()', 'listener.cancel()'):
            self.assertIn(value, CHAT)
        self.assertNotIn('Toggle(isOn: $dialogue.autoTurnEnabled)', PANEL)
        self.assertIn('func pauseMicrophone()', CHAT)

    def test_while_speaking_press_space_stops_audio_and_opens_mic(self):
        for value in ('if isThinking || isSpeaking {', 'interruptCurrentReply()',
                      'elevenLabs.stopSpeakingNow()', 'macVoice.stop()',
                      'generation = UUID()', 'dialogueTask?.cancel()',
                      'activateListening()'):
            self.assertIn(value, CHAT)
        self.assertIn('dialogue.toggleMicrophone()', OVERLAY)
        self.assertIn('private func handleMicrophoneShortcut()', OVERLAY)
        self.assertIn('onMicrophone = { [weak self] in self?.handleMicrophoneShortcut() }', OVERLAY)
        self.assertIn('dialogue.isSpeaking ? "끼어들기"', OVERLAY)
        self.assertIn('Label(dialogue.isListening ? "질문 마치기"', OVERLAY)
        self.assertNotIn('.disabled(dialogue.isThinking || dialogue.isSpeaking)', OVERLAY)

    def test_session_context_and_core_dashboard_survive(self):
        for value in ('conversation.suffix(Self.historyLimit)', 'trimConversation()',
                      'dialogueTurns.append(JarvisLiveDialogueTurn(role: "YOU"',
                      'dialogueTurns.append(JarvisLiveDialogueTurn(role: "DECHIVE"',
                      'dialogueTurns.removeAll()', 'private let elevenLabs'):
            self.assertIn(value, CHAT)
        self.assertNotIn('JarvisLiveDialoguePanel(dialogue: dialogue, quiet: true)', OVERLAY)
        self.assertIn('workspaceConversationPanel', OVERLAY)
        self.assertIn('dialogue.liveTranscript', ROOM)
        self.assertIn('jarvis-workroom-center-conversation', ROOM)
        self.assertIn('jarvis-workroom-command-input', ROOM)
        self.assertIn('JarvisLoopingCore(videoURL: videoURL, compact: compactCore,', OVERLAY)
        self.assertIn('jarvis-live-dialogue-panel', PANEL)
        self.assertIn('window.orderOut(nil)', OVERLAY)


if __name__ == "__main__":
    unittest.main()
