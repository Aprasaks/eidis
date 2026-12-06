from jarvis.server import make_server
import webbrowser
import threading
import os

if __name__ == "__main__":
    server = make_server()
    # 2026-12-05: @eidis.ai 스레드·인스타 운영 시간표 (jarvis/sns_ops.py). 테스트에서 만든 서버는 돌리지 않는다.
    server.sns_ops.start_loop()
    # 2026-12-06: 만든 것은 구글 드라이브에, 맥에는 코드·기록만 (jarvis/archive.py)
    server.archive.start_loop()
    url = "http://127.0.0.1:8765"
    print("JARVIS Lab v0.1 시작:", url)
    print("종료: 터미널에서 Ctrl+C. 외부 네트워크로 공개되지 않습니다.")
    if os.environ.get("JARVIS_NO_BROWSER") != "1":
        threading.Timer(0.5, lambda: webbrowser.open(url)).start()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        server.RequestHandlerClass.store.close()
