"""Record DECHIVE's own voice for the "Hey EIDIS" wake word (2026-12-01).

The synthetic-only model (train_hey_eidis.py) also fires on "Hey Eddie", "Hey Edith" and similar
calls, so the daemon needs a 0.95 threshold and real speech often misses it. This script records about
5 minutes of DECHIVE's own voice so the next training run can learn the real "Hey EIDIS".

- Saved only on this Mac: ~/.jarvis-lab/wakeword/voice-hey-eidis/ (folder mode 700, int16 .npy + manifest.json).
  Nothing is uploaded. Delete the folder to remove every recording.
- The wake daemon is paused while recording (otherwise every "Hey EIDIS" would open the dashboard)
  and is started again at the end, even on Ctrl+C.
- Clips marked "holdout" are never trained on; they measure real-voice accuracy afterwards.
- Run again to add more takes; existing clips are kept and numbering continues.

Run: ~/.jarvis-lab/wakeword/venv/bin/python -I tools/wakeword/record_hey_eidis.py
"""
import json
import os
import pathlib
import subprocess
import sys
import time

import numpy as np
import sounddevice as sd

RATE = 16000
OUT = pathlib.Path.home() / ".jarvis-lab/wakeword/voice-hey-eidis"
AGENT = "dev.dechive.jarvis.wake"
AGENT_PLIST = pathlib.Path.home() / "Library/LaunchAgents" / f"{AGENT}.plist"

# (phrase, how to say it, label 1=Hey EIDIS, count, holdout count)
POSITIVE = [
    ("Hey EIDIS", "평소처럼, 맥 앞에서", 12, 3),
    ("Hey EIDIS", "작게 / 조용히", 7, 2),
    ("Hey EIDIS", "1~2m 떨어져서 (일어서거나 뒤로 물러나서)", 7, 2),
    ("Hey EIDIS", "빠르게 / 대충", 7, 2),
    ("Hey EIDIS", "부르듯이 조금 크게", 5, 1),
    ("헤이 이디스", "한국어 발음으로", 4, 1),
]
NEGATIVE = [
    ("Hey Eddie", "", 1), ("Hey Edith", "", 1), ("Hey Jarvis", "", 1), ("Hey Siri", "", 1),
    ("Hey, it is", "", 1), ("Hey, easy", "", 1), ("Hey Edison", "", 1), ("Hey, these", "", 1),
    ("Hey Ida", "", 1), ("Hey Lydia", "", 1), ("EIDIS", "이름만", 1), ("이디스", "이름만, 한국어", 1),
    ("헤이 이리 와", "", 1), ("이거 봐봐", "", 1), ("오늘 날씨 어때", "", 1), ("Hey, edit this", "", 1),
]
FREE_TALK = [
    ("자유롭게 말하기", "아무 얘기나 평소 목소리로 계속 말해 주세요 (오늘 한 일, 아무 문장이나)", 30),
    ("조용히 있기 + 타자", "말하지 말고 키보드를 평소처럼 두드려 주세요", 15),
]


def pause_daemon():
    subprocess.run(["/bin/launchctl", "bootout", f"gui/{os.getuid()}/{AGENT}"], capture_output=True)


def resume_daemon():
    if AGENT_PLIST.exists():
        subprocess.run(["/bin/launchctl", "bootstrap", f"gui/{os.getuid()}", str(AGENT_PLIST)], capture_output=True)


def mic():
    for index, device in enumerate(sd.query_devices()):
        name = device["name"]
        if device["max_input_channels"] > 0 and "MacBook" in name and ("마이크" in name or "Microphone" in name):
            return index, name
    return None, "기본 입력"


def record(seconds, device):
    for n in (3, 2, 1):
        print(f"  {n}…", end=" ", flush=True)
        time.sleep(0.35)
    print("🎙  지금!", flush=True)
    data = sd.rec(int(seconds * RATE), samplerate=RATE, channels=1, dtype="int16", blocking=True, device=device)
    return data.reshape(-1).copy()


def check(pcm):
    rms = float(np.sqrt(np.mean(pcm.astype(np.float32) ** 2)))
    peak = int(np.max(np.abs(pcm.astype(np.int32))))
    if peak >= 32760:
        return "소리가 너무 커서 잘렸어요. 조금 떨어져서 다시."
    if peak < 600 or rms < 40:
        return "소리가 거의 안 들렸어요. 다시."
    return None


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    os.chmod(OUT, 0o700)
    manifest_path = OUT / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else []
    next_id = max((c["id"] for c in manifest), default=0) + 1
    device, name = mic()

    plan = []
    for phrase, how, count, hold in POSITIVE:
        plan += [(phrase, how, 1, i >= count - hold, 2.5) for i in range(count)]
    for phrase, how, hold in NEGATIVE:
        plan += [(phrase, how, 0, False, 2.5)] + ([(phrase, how, 0, True, 2.5)] if hold else [])
    total = len(plan) + len(FREE_TALK)

    print("\n=== EIDIS · 'Hey EIDIS' 내 목소리 녹음 ===")
    print(f"마이크: {name}")
    print(f"총 {total}개, 약 5분. 녹음은 이 맥에만 저장돼요: {OUT}")
    print("녹음하는 동안 호출어 감지는 잠시 꺼져요 (끝나면 다시 켜져요).")
    print("각 항목: Enter → 3·2·1 → '지금!'에서 말하기 · 다시 하려면 r + Enter · 그만두려면 Ctrl+C\n")
    if input("시작할까요? (Enter) ").strip().lower() in ("n", "no", "아니"):
        return
    pause_daemon()
    saved = 0
    try:
        idx = 0
        for phrase, how, label, holdout, seconds in plan:
            idx += 1
            while True:
                tag = "✅ 호출어" if label else "❌ 헷갈리는 말"
                hint = f" ({how})" if how else ""
                answer = input(f"\n[{idx}/{total}] {tag} · 「{phrase}」{hint} · Enter ").strip().lower()
                if answer == "s":
                    break
                pcm = record(seconds, device)
                problem = check(pcm)
                if problem:
                    print("  ⚠️ ", problem)
                    continue
                if input("  저장했어요. 다시 하려면 r, 넘어가려면 Enter: ").strip().lower() == "r":
                    continue
                cid = next_id; next_id += 1
                np.save(OUT / f"{cid:04d}.npy", pcm)
                manifest.append(dict(id=cid, phrase=phrase, how=how, label=label, holdout=holdout,
                                     seconds=seconds, kind="clip", at=time.strftime("%Y-%m-%d %H:%M")))
                manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=1))
                saved += 1
                break
        for phrase, how, seconds in FREE_TALK:
            idx += 1
            input(f"\n[{idx}/{total}] ❌ {phrase} · {seconds}초 · {how} · Enter ")
            pcm = record(seconds, device)
            cid = next_id; next_id += 1
            np.save(OUT / f"{cid:04d}.npy", pcm)
            manifest.append(dict(id=cid, phrase=phrase, how=how, label=0, holdout=False,
                                 seconds=seconds, kind="background", at=time.strftime("%Y-%m-%d %H:%M")))
            manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=1))
            saved += 1
            print("  저장했어요.")
    except KeyboardInterrupt:
        print("\n중단했어요. 지금까지 녹음한 건 저장돼 있어요.")
    finally:
        resume_daemon()
    pos = sum(1 for c in manifest if c["label"] == 1)
    print(f"\n끝! 이번에 {saved}개 저장 · 전체 'Hey EIDIS' {pos}개. 호출어 감지를 다시 켰어요.")
    print("Claude에게 '녹음 끝났어'라고 말하면 학습을 시작해요.")


if __name__ == "__main__":
    try:
        main()
    except sd.PortAudioError:
        resume_daemon()
        sys.exit("마이크를 열 수 없어요. 시스템 설정 → 개인정보 보호 → 마이크에서 터미널을 허용해 주세요.")
