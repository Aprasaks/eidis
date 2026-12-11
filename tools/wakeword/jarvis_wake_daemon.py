"""JARVIS background wake listener — "Hey JARVIS" even when the app is closed.

- Runs as a LaunchAgent (dev.dechive.jarvis.wake). Listens to the default microphone locally;
  audio never leaves this Mac and is never written to disk.
- Model: openWakeWord "hey_jarvis_v0.1" (~/.jarvis-lab/wakeword/hey_jarvis_v0.1.onnx).
- On a hit it opens jarvis-mac://wake-dashboard. macOS launches JARVIS if it is not running,
  then JARVIS shows the core, says "Opening your dashboard, DECHIVE." and opens the dashboard.
- Always listens with the MacBook's built-in mic (not AirPods), falling back to the default input.
- Before opening the URL it wakes the displays (caffeinate -u), so a dark screen lights up too.
- 10 s cooldown after a hit so one phrase triggers once.
- CPU saver: the model only runs while there is sound above the room's noise floor.
  The last 1.6 s of audio is kept so the start of "Hey" is not lost when the gate opens.
  After 1 s of quiet the gate closes and the model rests (idle CPU ~1% instead of ~10%).
  2026-12-01: the gate opens only after OPEN_FRAMES loud frames in a row. A lone click
  (typing on the MacBook keyboard right next to its mic) no longer opens it; "Hey" lasts
  longer than 160 ms, and the preroll still gives the model its start.
  Each minute the log shows how much of that minute the gate was open.

- Crash guard: JARVIS sometimes crashes inside SwiftUI's own button handling (no app frames on
  the stack, see DiagnosticReports EidisMac-*.ips). Every 10 s this checks whether JARVIS vanished
  AND a fresh crash report appeared (waits up to 30 s for it); only then it relaunches JARVIS in the background.
  A normal quit (no crash report) is respected and JARVIS stays closed.

- Owner voice (2026-12-11): a wake word only counts when the last ~2.5 s sound like the owner.
  The recent audio is compared in memory with ~/.jarvis-lab/speaker/owner-voice-v1.npz
  (voice_id.py, same model the app uses for commands). TV, videos and other people stay asleep.
  Threshold 0.20: the owner's 42 "Hey EIDIS" clips (2026-12-01) score 0.24–0.45, noise about -0.1.
  If the profile or model can't load, the log says so and wake words work as before.

Run: ~/.jarvis-lab/speaker/venv/bin/python -I jarvis_wake_daemon.py
(voice_id.py must sit next to this file, or in ../speaker as in the repo)
"""
import pathlib
import subprocess
import sys
import time
from collections import deque

import numpy as np
import sounddevice as sd
from openwakeword.model import Model

MODEL = pathlib.Path.home() / ".jarvis-lab/wakeword/hey_jarvis_v0.1.onnx"
# "이디스" 호출어 (tools/wakeword/train_eidis.py · P8 E3). 있으면 같이 듣는다.
EIDIS_MODEL = pathlib.Path.home() / ".jarvis-lab/wakeword/eidis_wake.onnx"
EIDIS_THRESHOLD = 0.8
# "Hey EIDIS" 호출어 (tools/wakeword/train_hey_eidis.py · 2026-12-01). 바탕화면에서도 "Hey JARVIS"처럼 이디스를 켠다.
# 한 프레임 반짝임에 깨지 않게 HEY_EIDIS_FRAMES 연속으로 넘어야 한다.
HEY_EIDIS_MODEL = pathlib.Path.home() / ".jarvis-lab/wakeword/hey_eidis_wake.onnx"
HEY_EIDIS_THRESHOLD = 0.99           # 2026-12-01 본인 녹음 학습 후: 본인 holdout 11/11 탐지 · 헷갈리는 말 1/16
HEY_EIDIS_FRAMES = 3
RATE, CHUNK = 16000, 1280          # 80 ms frames (openWakeWord standard)
THRESHOLD = 0.6
COOLDOWN = 10.0
PREROLL = 20                       # frames kept before the gate opens (1.6 s)
HANGOVER = 12                      # frames the gate stays open after the last loud frame (1 s)
OPEN_FRAMES = 2                    # loud frames in a row needed to open the gate (160 ms)
MIN_LEVEL = 180.0                  # never open below this RMS (int16), even in a silent room
OWNER_THRESHOLD = 0.20             # owner-voice similarity needed to wake (see docstring)
OWNER_FRAMES = 32                  # audio checked for the owner's voice (2.56 s, ends at the hit)


def log(*parts):
    print(time.strftime("%H:%M:%S"), *parts, flush=True)


class OwnerVoice:
    """Is the recent audio the owner's voice? Runs only on a wake-word hit, never stores audio."""

    def __init__(self):
        self.model = self.owner = None
        here = pathlib.Path(__file__).resolve().parent
        for extra in (here, here.parent / "speaker"):
            if (extra / "voice_id.py").exists() and str(extra) not in sys.path:
                sys.path.insert(0, str(extra))
        try:
            from voice_id import VoiceID, load_profile
            self.owner = load_profile()
            self.model = VoiceID()
            log("owner voice check on")
        except Exception as error:  # profile missing / model missing → wake words as before
            log(f"owner voice check off: {type(error).__name__}")

    def check(self, frames):
        """(accepted, score). Too short, clipped or silent audio is not the owner."""
        if self.model is None:
            return True, None
        try:
            from voice_id import similarity
            pcm = np.concatenate(list(frames))
            score = similarity(self.owner, self.model.embed(pcm, min_seconds=0.25))
        except ValueError:
            return False, None
        return bool(np.isfinite(score) and score >= OWNER_THRESHOLD), score


CRASH_DIR = pathlib.Path.home() / "Library/Logs/DiagnosticReports"


def wake_display():
    """Turn the screens back on if they went dark (2026-12-01).

    `caffeinate -u` declares user activity, which wakes sleeping displays the same way a
    key press would. It returns at once (runs 3 s in the background) so the wake URL is not delayed.
    If macOS locked the screen when the display slept, the lock screen comes up first.
    """
    subprocess.Popen(["/usr/bin/caffeinate", "-u", "-t", "3"],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def builtin_mic():
    """Listen with the MacBook's own microphone, not whatever the default input is (2026-12-01).

    When AirPods are connected macOS makes them the default input. Their Bluetooth call-quality
    mic blurs "Hey EIDIS", and keeping it open holds the AirPods in low-quality call mode.
    Falls back to the default input if no built-in mic is found (e.g. a Mac without one).
    """
    for index, device in enumerate(sd.query_devices()):
        name = device["name"]
        if device["max_input_channels"] > 0 and "MacBook" in name and ("마이크" in name or "Microphone" in name):
            return index, name
    return None, "default input"


def jarvis_running():
    return subprocess.run(["/usr/bin/pgrep", "-x", "EidisMac"], capture_output=True).returncode == 0


def latest_crash():
    reports = list(CRASH_DIR.glob("EidisMac-*.ips"))
    return max((r.stat().st_mtime for r in reports), default=0.0)


class CrashGuard:
    """Relaunch JARVIS only when it vanished AND a new crash report shows up (within 30 s)."""
    def __init__(self):
        self.was_running = jarvis_running()
        self.seen_crash = latest_crash()
        self.vanished_at = None
        self.relaunches = []

    def check(self):
        running = jarvis_running()
        if self.was_running and not running:
            self.vanished_at = time.time()          # decide on the next ticks (report is written late)
        if self.vanished_at is not None:
            crash = latest_crash()
            if running:
                self.vanished_at = None             # someone already reopened it
                self.seen_crash = max(self.seen_crash, crash)
            elif crash > self.seen_crash:
                self.seen_crash, self.vanished_at = crash, None
                self.relaunches = [t for t in self.relaunches if time.time() - t < 600]
                if len(self.relaunches) < 3:        # at most 3 relaunches per 10 min
                    self.relaunches.append(time.time())
                    log("JARVIS crashed · relaunching in background")
                    subprocess.run(["/usr/bin/open", "-g", "-b", "dev.dechive.eidis"], check=False)
                    running = True
                else:
                    log("JARVIS crashed 3 times in 10 min · not relaunching")
            elif time.time() - self.vanished_at > 30:
                self.vanished_at = None
                log("JARVIS closed normally · leaving it closed")
        self.was_running = running

    def interval(self):
        return 2 if self.vanished_at is not None else 10


def main():
    models = [str(MODEL)] + ([str(EIDIS_MODEL)] if EIDIS_MODEL.exists() else []) \
        + ([str(HEY_EIDIS_MODEL)] if HEY_EIDIS_MODEL.exists() else [])
    model = Model(wakeword_models=models, inference_framework="onnx")
    owner = OwnerVoice()
    recent = deque(maxlen=OWNER_FRAMES)
    hey_streak = 0
    last_hit = 0.0
    guard = CrashGuard()
    guard_tick = time.time()
    log("listening for 'Hey JARVIS'" + (" + 'EIDIS'" if EIDIS_MODEL.exists() else "")
        + (" + 'Hey EIDIS'" if HEY_EIDIS_MODEL.exists() else ""))
    mic, mic_name = builtin_mic()
    log(f"microphone: {mic_name}")
    with sd.InputStream(device=mic, samplerate=RATE, channels=1, dtype="int16", blocksize=CHUNK) as stream:
        heard = 0.0
        last_minute = 0
        noise = 200.0                  # running estimate of the room's quiet level (RMS)
        preroll = deque(maxlen=PREROLL)
        open_frames = 0                # >0 while the gate is open
        loud_run = 0                   # loud frames in a row while the gate is closed
        frames_seen = frames_open = 0  # per-minute gate statistics
        while True:
            frames, _ = stream.read(CHUNK)
            pcm = frames[:, 0].copy()
            recent.append(pcm)
            heard = max(heard, float(np.abs(pcm).max()))
            rms = float(np.sqrt(np.mean(pcm.astype(np.float32) ** 2)))
            loud = rms > max(MIN_LEVEL, noise * 2.5)
            loud_run = loud_run + 1 if loud else 0
            frames_seen += 1
            if open_frames == 0 and loud_run < OPEN_FRAMES:
                if not loud:
                    noise = noise * 0.98 + rms * 0.02  # learn the quiet level only while quiet
                preroll.append(pcm)
            else:
                frames_open += 1
                if open_frames == 0:                   # gate opens: catch up on the buffered start
                    for old in preroll:
                        model.predict(old)
                    preroll.clear()
                open_frames = HANGOVER if loud else open_frames - 1
                scores = model.predict(pcm)
                jarvis = float(scores.get(MODEL.stem, 0.0))
                eidis = float(scores.get(EIDIS_MODEL.stem, 0.0))
                hey_eidis = float(scores.get(HEY_EIDIS_MODEL.stem, 0.0))
                hey_streak = hey_streak + 1 if hey_eidis >= HEY_EIDIS_THRESHOLD else 0
                now = time.time()
                word = None
                if jarvis >= THRESHOLD and now - last_hit > COOLDOWN:
                    word = "jarvis"
                elif hey_streak >= HEY_EIDIS_FRAMES and now - last_hit > COOLDOWN:
                    word = "hey eidis"
                elif eidis >= EIDIS_THRESHOLD and now - last_hit > COOLDOWN:
                    word = "eidis"
                if word:
                    accepted, score = owner.check(recent)
                    if not accepted:
                        # 형 목소리가 아니면(TV·영상·다른 사람) 켜지지 않는다
                        last_hit, hey_streak = now, 0
                        log(f"{word} ignored · not owner voice ({'-' if score is None else f'{score:.2f}'})")
                        model.reset()
                        word = None
                if word == "jarvis":
                    # "Hey JARVIS" → 흰빛→금빛 코어 · Welcome home · 대시보드
                    last_hit = now
                    log(f"wake {jarvis:.2f}")
                    wake_display()
                    subprocess.run(["/usr/bin/open", "jarvis-mac://wake-dashboard"], check=False)
                    model.reset()
                elif word == "hey eidis":
                    # "Hey EIDIS" → "Hey JARVIS"와 같은 전체 켜기 (코어 생성 · Welcome home · 대시보드)
                    last_hit = now
                    hey_streak = 0
                    log(f"hey eidis {hey_eidis:.2f}")
                    wake_display()
                    subprocess.run(["/usr/bin/open", "jarvis-mac://wake-dashboard"], check=False)
                    model.reset()
                elif word == "eidis":
                    # "이디스" → "What can I help you with?" 후 바로 듣기
                    last_hit = now
                    log(f"eidis {eidis:.2f}")
                    wake_display()
                    subprocess.run(["/usr/bin/open", "jarvis-mac://wake-eidis"], check=False)
                    model.reset()
                if open_frames == 0:
                    model.reset()                      # gate closes: rest the model
                    hey_streak = 0
            now = time.time()
            if now - guard_tick >= guard.interval():
                guard_tick = now
                guard.check()
            # once a minute: show the mic is actually delivering sound (0 = no mic permission)
            minute = int(now // 60)
            if minute != last_minute:
                if last_minute:
                    gate = 100 * frames_open // max(1, frames_seen)
                    log(f"alive · peak level {int(heard)} · noise {int(noise)} · gate open {gate}%")
                last_minute, heard = minute, 0.0
                frames_seen = frames_open = 0

if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit(0)
