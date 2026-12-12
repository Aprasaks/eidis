"""자비스 단일 목소리(Kokoro Heart)·영어 대화 계약."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
MAC = ROOT / "macos/Sources/EidisMac"


def read(name):
    return (MAC / name).read_text(encoding="utf-8")


class VoiceEnglish(unittest.TestCase):
    def test_single_voice_route(self):
        kokoro = read("JarvisKokoroVoice.swift")
        self.assertIn('static let voice = "af_heart"', kokoro)
        self.assertIn('env["HF_HUB_OFFLINE"] = "1"', kokoro)
        voice = read("JarvisVoiceService.swift")
        self.assertIn("if JarvisKokoroVoice.shared.isPrimary && JarvisConversationLanguage.english {", voice)
        self.assertIn("JarvisKokoroVoice.shared.isPlaying", voice)
        eleven = read("ElevenLabsVoiceService.swift")
        self.assertIn("if JarvisKokoroVoice.shared.isPrimary && !explicitlyPreviewed {", eleven)
        server = (ROOT / "tools/kokoro/jarvis_tts_server.py").read_text(encoding="utf-8")
        self.assertIn('HOST, PORT = "127.0.0.1", 8792', server)
        self.assertIn("def log_message(self, *args):", server)

    def test_english_conversation(self):
        lang = read("JarvisConversationLanguage.swift")
        self.assertIn('Locale(identifier: english ? "en-US" : "ko-KR")', lang)
        self.assertIn("Always reply in natural, concise English as EIDIS", lang)
        # 2026-12-02: 전부 한국어가 기본, "en"으로 둘 때만 영어. 폰 문자 대화도 한국어.
        self.assertIn('string(forKey: "jarvis.conversation.language") == "en"', lang)
        self.assertIn("JarvisConversationLanguage.koreanDirective", read("JarvisPhoneChat.swift"))
        convo = read("JarvisOverlayConversation.swift")
        self.assertEqual(convo.count("JarvisConversationLanguage.finalDirective"), 2)
        self.assertIn('text.contains("dashboard")', read("JarvisLiveDashboard.swift"))


class DechiveName(unittest.TestCase):
    def test_address_and_pronunciation(self):
        lang = read("JarvisConversationLanguage.swift")
        self.assertIn('Address the user as "DECHIVE"', lang)
        self.assertIn('"Welcome back, DECHIVE. How can I help?"', lang)
        server = (ROOT / "tools/kokoro/jarvis_tts_server.py").read_text(encoding="utf-8")
        self.assertIn('DECHIVE_IPA = "dɛkˈIv"', server)
        self.assertIn("text = pronounce(text)", server)
        self.assertIn('with: "Deh-kive"', read("JarvisVoiceService.swift"))


if __name__ == "__main__":
    unittest.main()


class ElevenLabsIsDefaultVoice(unittest.TestCase):
    """2026-12-12 DECHIVE: 이디스는 ElevenLabs(형이 고른 여자 목소리)로 말한다. Kokoro는 직접 고를 때만."""
    def test_elevenlabs_default(self):
        kokoro = (MAC / "JarvisKokoroVoice.swift").read_text(encoding="utf-8")
        self.assertIn('var isPrimary: Bool { UserDefaults.standard.string(forKey: "jarvis.voice.engine") == "kokoro" }', kokoro)
        overlay = (MAC / "JarvisFullscreenOverlay.swift").read_text(encoding="utf-8")
        self.assertIn("JarvisConversationLanguage.english, JarvisKokoroVoice.shared.isPrimary, await JarvisKokoroVoice.shared.speak(line)", overlay)


class WakeGreetingMaster(unittest.TestCase):
    """2026-12-12 DECHIVE: 키면 항상 '어서 오세요, 주인님.' 하고 나서 듣는다."""
    def test_wake_greets_then_listens(self):
        self.assertIn('"어서 오세요, 주인님."', (MAC / "EidisWakeGreeting.swift").read_text(encoding="utf-8"))
        self.assertIn("EidisWakeGreeting.line(english: english)", (MAC / "JarvisConversationLanguage.swift").read_text(encoding="utf-8"))
        chat = (MAC / "JarvisOverlayConversation.swift").read_text(encoding="utf-8")
        body = chat.split("func listenAfterRewake() {")[1].split("\n    }\n")[0]
        self.assertIn("speakWakeAcknowledgment(fallback: self.macVoice)", body)
        self.assertLess(body.index("waitForOutputToFinish"), body.index("self.activateListening()"))
