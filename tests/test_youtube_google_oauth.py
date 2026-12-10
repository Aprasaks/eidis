"""Contract tests for local-only YouTube authorization and failure boundaries."""
import tempfile
from pathlib import Path
import json
import unittest
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

from jarvis import google_youtube as yt


class GoogleYouTubeContract(unittest.TestCase):
    def test_scopes_read_required_write_optional(self):
        # 2026-12-03 DECHIVE: 제목 실험용 쓰기 권한 추가. 읽기 둘은 필수, force-ssl은 선택.
        self.assertEqual(yt.READ_SCOPES, (
            "https://www.googleapis.com/auth/youtube.readonly",
            "https://www.googleapis.com/auth/yt-analytics.readonly",
        ))
        self.assertEqual(yt.WRITE_SCOPE, "https://www.googleapis.com/auth/youtube.force-ssl")
        self.assertEqual(yt.SCOPES, yt.READ_SCOPES + (yt.WRITE_SCOPE,))
        src = (Path(__file__).resolve().parents[1] / "jarvis/google_youtube.py").read_text()
        self.assertIn("if not token or not set(READ_SCOPES).issubset(granted):", src)
        for scope in ("youtube.upload", "auth/youtube\"", "youtubepartner"):
            self.assertNotIn(scope, src)

    def test_transient_network_error_retried(self):
        # 2026-12-10: 깨어난 직후 한 번의 망 오류로 수집이 실패하지 않게.
        from urllib.error import URLError, HTTPError

        class Ok:
            status = 200
            def __enter__(self): return self
            def __exit__(self, *a): return False
            def read(self, n): return b'{"ok": true}'

        with patch.object(yt, "time") as fake_time, \
             patch.object(yt, "urlopen", side_effect=[URLError("down"), Ok()]) as http:
            self.assertEqual(yt._request_json("https://example.invalid"), {"ok": True})
        self.assertEqual(http.call_count, 2)
        fake_time.sleep.assert_called_once()

        with patch.object(yt, "time"), \
             patch.object(yt, "urlopen", side_effect=URLError("down")) as http:
            with self.assertRaisesRegex(yt.YouTubeConnectionError, r"\(network\)"):
                yt._request_json("https://example.invalid")
        self.assertEqual(http.call_count, 3)

        # 400 같은 확정 오류와 인증 코드 교환은 다시 하지 않는다.
        bad = HTTPError("u", 400, "bad", {}, None)
        with patch.object(yt, "time"), patch.object(yt, "urlopen", side_effect=bad) as http:
            with self.assertRaisesRegex(yt.YouTubeConnectionError, r"\(400\)"):
                yt._request_json("https://example.invalid")
        self.assertEqual(http.call_count, 1)
        with patch.object(yt, "time"), \
             patch.object(yt, "urlopen", side_effect=URLError("down")) as http:
            with self.assertRaises(yt.YouTubeConnectionError):
                yt._request_json("https://example.invalid",
                                 post={"grant_type": "authorization_code"})
        self.assertEqual(http.call_count, 1)

    def test_pkce_state_and_local_loopback(self):
        connector = yt.GoogleYouTubeConnection()
        fake = {"client_id": "test-client", "client_secret": "not-a-real-secret"}
        with patch.object(yt, "_client", return_value=fake):
            result = connector.begin(8765)
        uri = urlsplit(result["authorization_url"])
        self.assertEqual(uri.scheme, "https")
        self.assertEqual(uri.netloc, "accounts.google.com")
        args = parse_qs(uri.query)
        self.assertEqual(args["code_challenge_method"], ["S256"])
        self.assertEqual(args["access_type"], ["offline"])
        self.assertEqual(args["response_type"], ["code"])
        self.assertEqual(args["redirect_uri"],
                         ["http://127.0.0.1:8765/api/youtube/oauth/callback"])
        self.assertNotIn("client_secret", args)
        self.assertTrue(len(args["state"][0]) > 20)

    def test_invalid_state_never_calls_token_endpoint(self):
        connector = yt.GoogleYouTubeConnection()
        fake = {"client_id": "test-client", "client_secret": "not-a-real-secret"}
        with patch.object(yt, "_client", return_value=fake):
            connector.begin(8765)
        with patch.object(yt, "_request_json") as remote:
            with self.assertRaises(yt.YouTubeConnectionError):
                connector.finish({"code": ["fake-code"], "state": ["wrong"]})
            remote.assert_not_called()

    def test_rejected_refresh_token_says_reconnect(self):
        # 2026-12-11: 토큰 갱신 400(invalid_grant)은 '연결 실패 (400)' 대신 재연결 안내로
        connector = yt.GoogleYouTubeConnection()
        fake = {"client_id": "test-client", "client_secret": "not-a-real-secret"}
        with patch.object(yt, "_client", return_value=fake), \
             patch.object(yt, "_find_token", return_value="old-refresh"), \
             patch.object(yt, "_request_json",
                          side_effect=yt.YouTubeConnectionError("Google API 연결 실패 (400).")):
            with self.assertRaises(yt.YouTubeConnectionError) as caught:
                connector._access()
        self.assertIn("다시 연결", str(caught.exception))
        with patch.object(yt, "_client", return_value=fake), \
             patch.object(yt, "_find_token", return_value="old-refresh"), \
             patch.object(yt, "_request_json",
                          side_effect=yt.YouTubeConnectionError("Google API 연결 실패 (network).")):
            with self.assertRaises(yt.YouTubeConnectionError) as caught:
                connector._access()
        self.assertIn("(network)", str(caught.exception))

    def test_unconfigured_credentials_have_safe_status(self):
        with tempfile.TemporaryDirectory() as d, patch.object(
            yt, "CONFIG", Path(d) / "no-config.json"
        ):
            status = yt.GoogleYouTubeConnection().status()
            self.assertFalse(status["connected"])
            self.assertEqual(status["status"], "needs_setup")

    def test_client_file_requires_private_permissions(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "client.json"
            path.write_text(json.dumps({"installed": {
                "project_id": "dechive-jarvis",
                "client_id": "test", "client_secret": "test"}}))
            path.chmod(0o644)
            with patch.object(yt, "CONFIG", path):
                with self.assertRaises(yt.YouTubeConnectionError):
                    yt._client()
            path.chmod(0o600)
            with patch.object(yt, "CONFIG", path):
                self.assertEqual(yt._client()["project_id"], "dechive-jarvis")

    def test_native_ui_decodes_google_authorization_url(self):
        root = Path(__file__).resolve().parents[1]
        ui = (root / "macos/Sources/EidisMac/JarvisLiveDashboard.swift").read_text()
        self.assertIn("decoder.keyDecodingStrategy = .convertFromSnakeCase", ui)
        self.assertIn('decoder.decode(LiveYouTubeAuthReply.self, from: data)', ui)
        self.assertIn('browserURL.host == "accounts.google.com"', ui)
        self.assertIn('importYouTubeClient()', ui)

    def test_cached_summary_avoids_external_calls(self):
        connector = yt.GoogleYouTubeConnection()
        connector.cache = {"channel_title": "test"}
        connector.cache_at = yt.time.monotonic()
        with patch.object(connector, "_access") as remote:
            self.assertEqual(connector.summary()["channel_title"], "test")
            remote.assert_not_called()


if __name__ == "__main__":
    unittest.main()
