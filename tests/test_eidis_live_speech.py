"""2026-12-02 대화 속도: 문장 단위로 바로 말하기, 지시문 순서, 목소리 확인 상주, 짧은 침묵 대기."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "macos/Sources/EidisMac"
CHAT = (SRC / "JarvisOverlayConversation.swift").read_text()
LIVE = (SRC / "JarvisLiveSpeech.swift").read_text()
VOICE = (SRC / "JarvisVoiceService.swift").read_text()
IDENT = (SRC / "JarvisVoiceIdentity.swift").read_text()
GATE = (ROOT / "tools/speaker/voice_gate.py").read_text()
SUMMARY = (SRC / "JarvisDaySummary.swift").read_text()


class LiveSentenceSpeech(unittest.TestCase):
    def test_stream_feeds_sentences_to_voice_queue(self):
        self.assertIn("struct JarvisSpeechChunker", LIVE)
        self.assertIn("func enqueue(_ text: String)", VOICE)
        # 큐에 붙일 때는 앞 문장을 끊지 않는다
        enqueue = VOICE.split("func enqueue(_ text: String)")[1].split("func stop()")[0]
        self.assertNotIn("stopSpeaking", enqueue)
        self.assertEqual(CHAT.count("self.feedLiveSpeech(partial, final: false, token: token)"), 2)
        self.assertIn("feedLiveSpeech(output, final: true, token: token)", CHAT)
        self.assertIn("feedLiveSpeech(result, final: true, token: token)", CHAT)

    def test_whole_reply_is_not_spoken_twice(self):
        self.assertIn("if liveSpokenCount == 0 && !silentOpen {\n                noteSpokenForBargeIn(speechText)", CHAT)
        self.assertIn("startBargeListening(token: token)\n                await elevenLabs.speak(spoken, fallback: macVoice)", CHAT)

    def test_only_korean_mac_voice_and_not_silent_text_chat(self):
        self.assertIn("!JarvisConversationLanguage.english && JarvisKokoroVoice.shared.isPrimary", CHAT)
        self.assertIn("!(typed && (casualChatMode || textChatSilent)) && Self.liveSpeechAvailable", CHAT)

    def test_promise_sentences_are_dropped_per_sentence(self):
        self.assertIn("static func tidySentence", LIVE)
        self.assertIn("JarvisPhoneChat.tidySentence(sentence)", CHAT)


class PromptCacheOrder(unittest.TestCase):
    def test_system_prompt_has_nothing_that_changes_every_turn(self):
        system = CHAT.split("static func stableSystem(fast: Bool, profileContext: String) -> String {")[1].split("\n    }")[0]
        for moving in ("JarvisLocalClock", "recalledContext", "reasoningGuidance", "panelContext"):
            self.assertNotIn(moving, system)
        self.assertIn("JarvisLocalClock.context()", CHAT.split("let turnContext")[1].split("let userTurn")[0])
        casual = CHAT.split('var messages: [[String: String]] = [["role": "system"')[1].split("let casualTurn")[0]
        self.assertNotIn("JarvisLocalClock", casual)
        self.assertNotIn("related", casual)

    def test_first_question_is_prewarmed_without_touching_screens(self):
        warm = CHAT.split("func prewarmConversation()")[1].split("private func planAndRespond")[0]
        self.assertIn("guard conversation.isEmpty", warm)
        self.assertIn("Self.stableSystem(fast: true, profileContext: profile)", warm)
        for forbidden in ("browser.", "dashboard.", "execute("):
            self.assertNotIn(forbidden, warm)
        self.assertIn("self.prewarmConversation()", CHAT)

    def test_history_keeps_exactly_what_was_sent(self):
        self.assertIn('conversation.append(["role": "user", "content": userTurn])', CHAT)
        self.assertIn('conversation.append(["role": "user", "content": casualTurn])', CHAT)
        self.assertIn("conversation.removeFirst(conversation.count - 6)", CHAT)

    def test_day_summary_waits_for_quiet(self):
        self.assertIn("Task.sleep(for: .seconds(40))", SUMMARY)
        self.assertIn("pendingUpdate?.cancel()", SUMMARY)


class FastTurnTaking(unittest.TestCase):
    def test_voice_gate_stays_loaded(self):
        self.assertIn('def serve(model,owner):', GATE)
        self.assertIn('"serve"]', IDENT)
        self.assertIn("JarvisVoiceGateServer.shared.verify(bytes)", IDENT)
        self.assertIn("JarvisVoiceIdentity.prewarm()", CHAT)

    def test_default_pause_is_shorter(self):
        self.assertIn('"jarvis.dialogue.fastPauseV2"', CHAT)
        self.assertIn("if abs(pause - 1.8) < 0.01 { pause = 1.2 }", CHAT)


if __name__ == "__main__":
    unittest.main()


class VoiceBargeIn(unittest.TestCase):
    """2026-12-02 말로 끊기: 말하는 동안 듣고, 답에 없는 말이면 멈추고 같은 마이크로 이어 듣는다."""
    def test_listens_while_speaking_and_takes_over(self):
        self.assertIn("enum JarvisBargeIn", LIVE)
        self.assertIn("if liveSpokenCount == 1 { startBargeListening(token: token) }", CHAT)
        self.assertIn("noteSpokenForBargeIn(speechText)\n                startBargeListening(token: token)", CHAT)
        take = CHAT.split("private func takeOverFromBargeIn")[1].split("static var liveSpeechAvailable")[0]
        for must in ("macVoice.stop()", "elevenLabs.stopSpeakingNow()", "dialogueTask?.cancel()",
                     "isListening = true", "startSilenceDetection(token: generation)"):
            self.assertIn(must, take)
        self.assertNotIn("listener.cancel()", take)   # 같은 마이크 그대로 → 첫마디를 놓치지 않는다

    def test_echo_is_stripped_and_stop_word_alone_is_not_a_question(self):
        self.assertIn("JarvisBargeIn.userWords(heard: questionText, speaking: echo)", CHAT)
        self.assertIn("if JarvisBargeIn.isOnlyStop(questionText) { questionText = \"\" }", CHAT)
        self.assertIn("JarvisBargeIn.userWords(heard: partial, speaking: $0)", CHAT)

    def test_closed_after_normal_end_and_can_be_turned_off(self):
        self.assertIn("stopBargeListening()\n            isSpeaking = false", CHAT)
        self.assertIn('"jarvis.dialogue.bargeIn"', CHAT)
        self.assertIn("self.listener.requiresOwnerVoice = false", CHAT)
