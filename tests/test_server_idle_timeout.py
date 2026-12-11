"""2026-12-11: 조용한 연결 하나가 단일 스레드 로컬 서버 전체를 멈추게 하지 않는다."""
import socket
import threading
import time
import unittest
import urllib.request
from http.server import HTTPServer

from jarvis.server import JarvisHandler


class Probe(JarvisHandler):
    def do_GET(self):  # noqa: N802
        self._json(200, {"ok": True})

    def log_message(self, *args):
        pass


class IdleConnectionTest(unittest.TestCase):
    def test_handler_has_timeout(self):
        self.assertTrue(0 < JarvisHandler.timeout <= 15)

    def test_idle_socket_does_not_block_next_request(self):
        Probe.timeout = 1
        server = HTTPServer(("127.0.0.1", 0), Probe)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            idle = socket.create_connection(server.server_address)   # 연결만 하고 아무것도 안 보낸다
            time.sleep(0.2)
            port = server.server_address[1]
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=5) as r:
                self.assertEqual(r.status, 200)
            idle.close()
        finally:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
