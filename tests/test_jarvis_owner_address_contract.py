"""Keep all live JARVIS utterances and system instructions on the owner-approved address."""
from pathlib import Path
import unittest  # 2026-11-27: 영어 대화·Kokoro Heart 음성으로 갱신 (사용자 요청)

ROOT = Path(__file__).resolve().parents[1]


class OwnerAddressContract(unittest.TestCase):
    def test_old_address_absent_from_live_sources(self):
        # Historical markdown notes and archived user records are not rewritten.
        for directory in ('macos/Sources/EidisMac', 'jarvis', 'web'):
            for path in (ROOT / directory).rglob('*'):
                if not path.is_file() or path.suffix not in ('.swift', '.py', '.html', '.js'):
                    continue
                # 2026-12-06 DECHIVE: 아이폰 대화에서는 '주인님'이라고 불러 달라고 직접 정함 (폰 대화 파일만 예외)
                if path.name == 'JarvisPhoneChat.swift':
                    continue
                # 2026-12-11 DECHIVE: 일 끝 알림 "주인님 낮에 할 일을 끝냈어요! 쓰담쓰담해주세요" — 폰 알림 문구로 직접 정함
                if path.name == 'EidisPatDone.swift':
                    continue
                # 2026-12-12 DECHIVE: 깨우면 항상 "어서 오세요, 주인님." — 호출 인사로 직접 정함
                if path.name in ('EidisWakeGreeting.swift', 'EidisMorning.swift', 'EidisMorningNews.swift'):  # 2026-12-14 아침 알람·브리핑 (DECHIVE 지정 호칭)
                    continue
                with self.subTest(file=str(path.relative_to(ROOT))):
                    self.assertNotIn('주인님', path.read_text(encoding='utf-8'))

    def test_known_greetings_and_fixed_address(self):
        sources = ROOT / 'macos/Sources/EidisMac'
        eleven = (sources / 'ElevenLabsVoiceService.swift').read_text()
        dialogue = (sources / 'JarvisOverlayConversation.swift').read_text()
        command = (sources / 'JarvisCommandEngine.swift').read_text()
        profile = (sources / 'JarvisPersonalProfile.swift').read_text()
        panel = (sources / 'JarvisLiveDialoguePanel.swift').read_text()
        self.assertIn('JarvisConversationLanguage.summonGreeting', eleven)
        self.assertIn('answer = "네, DECHIVE."', dialogue)
        self.assertIn('answer = "DECHIVE, 뭘 도와드릴까요?"', dialogue)
        self.assertIn("'DECHIVE'(데카이브)라는 호칭", command)
        self.assertIn('"DECHIVE라고 부를게요."', profile)
        self.assertIn('"LIVE · 음성 받아쓰기"', panel)


if __name__ == '__main__':
    unittest.main()
