"""EIDIS 유튜브 밤 실행 — 맥 앱의 밤 사슬(EidisNightChain ⑤)이 차례를 주면 한 번에 차례로 돈다.

2026-12-04 DECHIVE: "자동화는 자정부터 아침 6시까지 싹 정리." 맥은 09시 뒤에 꺼져 있을 수 있다.
그래서 따로따로 시각을 보고 돌던 유튜브 일(06시 수집, 07시 제안, 08시 판정, 09시 라디오 추천)을
여기 하나로 모아, 레터가 끝난 뒤 한 줄로 돌린다:

  ① 하루 수집 → ② 제목 판정 → ③ 제목 제안(3일마다, 제안이 생기면 판정 한 번 더) → ④ 라디오 주제 추천

- 하루 한 번. 기록은 ~/.jarvis-lab/youtube/night.json ({day, state, steps, ...}).
  맥 앱은 이 파일로 "유튜브 차례가 끝났는지"를 본다.
- 6시간마다 가벼운 수집(light)은 그대로 수집기가 알아서 돈다 (읽기만).
- 손으로 부르는 길("제목 제안해 줘", /api/youtube/*/run)은 그대로 쓸 수 있다.
"""
from __future__ import annotations

import logging
import threading
import time
from pathlib import Path

from .youtube_collector import ROOT, _now_kst, _read_json, _write_json


def _today() -> str:
    return _now_kst().date().isoformat()


class YouTubeNight:
    def __init__(self, collector, judge, proposer, radio, root: Path | None = None):
        self.collector, self.judge, self.proposer, self.radio = collector, judge, proposer, radio
        self.root = root or ROOT
        self.lock = threading.Lock()
        self.running = False

    @property
    def path(self) -> Path:
        return self.root / "night.json"

    def status(self) -> dict:
        s = _read_json(self.path, {}) or {}
        s["running"] = self.running
        return s

    def _save(self, **changes) -> dict:
        s = _read_json(self.path, {}) or {}
        s.update(changes)
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        _write_json(self.path, s)
        return s

    def start(self) -> bool:
        """오늘 아직 안 돌았으면 시작한다. 이미 돌았거나 도는 중이면 False."""
        with self.lock:
            if self.running or (_read_json(self.path, {}) or {}).get("day") == _today():
                return False
            self.running = True
        threading.Thread(target=self._run_safely, daemon=True, name="eidis-youtube-night").start()
        return True

    @staticmethod
    def _wait(flag, limit: float = 50 * 60) -> None:
        end = time.time() + limit
        while flag() and time.time() < end:
            time.sleep(2)

    def _claim(self, worker, flag: str = "running") -> bool:
        """다른 길(손으로 부른 실행)이 돌고 있으면 끝날 때까지 기다렸다가 내 차례로 잡는다."""
        self._wait(lambda: getattr(worker, flag))
        with worker.lock:
            if getattr(worker, flag):
                return False
            setattr(worker, flag, True)
        return True

    def _run_safely(self) -> None:
        day = _today()
        steps: dict = {}
        self._save(day=day, state="running", started_epoch=time.time(), steps=steps, error=None)
        try:
            if not self.collector.enabled or not self.collector.yt.status().get("connected"):
                self._save(state="skipped", reason="YouTube 연결 안 됨", finished_epoch=time.time())
                return
            # ① 하루 수집 (오늘 이미 했으면 건너뜀)
            if self.collector.state().get("last_daily") != day and self._claim(self.collector):
                self.collector._run_safely("daily")
            steps["collect"] = "done" if self.collector.state().get("last_daily") == day else "failed"
            self._save(steps=steps)
            # ② 제목 판정 (적용 판정 + 7일 지난 실험 유지/되돌리기)
            if self.judge.state().get("last_day") != day and self.collector.latest() and self._claim(self.judge):
                self.judge._run_safely()
            steps["judge"] = "done" if self.judge.state().get("last_day") == day else "skipped"
            self._save(steps=steps)
            # ③ 제목 제안 (3일마다 · 대기 제안이 적을 때만). 제안이 생기면 after_run이 판정을 한 번 더 부른다.
            if self.proposer.due() and self._claim(self.proposer):
                self.proposer._run_safely()
                self._wait(lambda: self.judge.running)
                steps["propose"] = "done"
            else:
                steps["propose"] = "not due"
            self._save(steps=steps)
            # ④ 라디오 주제 추천 (하루 한 번)
            if self.radio is not None and self.radio.due():
                if self.radio.start_recommend():
                    self._wait(lambda: self.radio.recommending)
                steps["radio"] = "done"
            else:
                steps["radio"] = "not due"
            self._save(state="done", steps=steps, finished_epoch=time.time())
        except Exception as exc:
            logging.warning("EIDIS YouTube night run failed")
            self._save(state="failed", steps=steps, error=str(exc)[:200], finished_epoch=time.time())
        finally:
            self.running = False
