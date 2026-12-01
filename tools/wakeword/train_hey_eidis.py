"""Offline synthetic "Hey EIDIS" (헤이 이디스) wake word classifier on openWakeWord features (2026-12-01).

예전 train_eidis.py("EIDIS" 한 단어)는 Eddie·Edith·it is 같은 비슷한 소리에 자주 반응했다(가짜 5% 이상, 탐지 65%).
이번에는 "Hey EIDIS" 두 단어만 양성으로 학습하고, 헷갈리는 "Hey ○○"와 이디스가 스스로 하는 말("I'm EIDIS" 등)을
음성(정답 아님)으로 넣는다. 데몬에서는 Whisper 확인(2단계)을 한 번 더 거친다.

- 학습 음성: 로컬 Kokoro(영어 목소리 여러 개, 127.0.0.1:8792, EIDIS 발음 /ˈidɪs/ 고정) + macOS say (영어, 한국어 유나).
- 검증은 학습에 쓰지 않은 목소리·속도·문장으로만 한다 (합성 음성 기준 · 실제 마이크 정확도 보장 아님).
- 2026-12-01: DECHIVE 본인 녹음(record_hey_eidis.py → ~/.jarvis-lab/wakeword/voice-hey-eidis/)이 있으면 함께 학습한다.
  본인 "Hey EIDIS"는 8배, 본인 헷갈리는 말은 3배로 늘려 넣고, 자유 대화·타자 소리는 3초씩 잘라 음성으로 쓴다.
  holdout 표시된 본인 녹음은 학습에 쓰지 않고 실제 목소리 정확도(report의 me_th*)를 잰다.
- 결과: ~/.jarvis-lab/wakeword/hey_eidis_wake.onnx + hey_eidis_report.json
Run: ~/.jarvis-lab/wakeword/venv/bin/python -I tools/wakeword/train_hey_eidis.py
"""
import json, pathlib, sys, tempfile, time

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import numpy as np
from sklearn.neural_network import MLPClassifier
from openwakeword.utils import AudioFeatures
from openwakeword.model import Model
import train_ko_prototype as trainer
import train_eidis as base
from benchmark import score

ROOT = pathlib.Path.home() / ".jarvis-lab/wakeword"
trainer.DEST = ROOT / "hey_eidis_wake.onnx"

POS = ["Hey EIDIS.", "Hey EIDIS!", "Hey, EIDIS.", "Hey EIDIS?", "Hey Eedis."]
POS_KO = ["헤이 이디스", "헤이, 이디스"]
NEG = [
    # 헷갈리는 호출
    "Hey Eddie.", "Hey Edith.", "Hey Jarvis.", "Hey Siri.", "Hey Idris.", "Hey Ethan.", "Hey this.", "Hey, easy.",
    "Hey Edison.", "Hey, it is.", "Hey, eat this.", "Hey there.", "Hey, these.", "Hey Eden.", "Hey Indie.",
    "Hey, I need this.", "Hey Didi.", "Hey, see this.", "Hey Kids.", "Hey Elise.",
    # "Hey" 없는 이름 · 이디스가 스스로 하는 말 (자기 목소리로 깨지 않게)
    "EIDIS.", "I'm EIDIS, your personal assistant.", "My name is EIDIS.", "EIDIS online.",
    "Welcome home, DECHIVE.", "Opening YouTube.", "Opening social.", "What can I help you with?",
    "Opening your dashboard, DECHIVE.",
    # 일상 문장
    "Eddie", "Edith.", "it is.", "eat this", "this", "easy", "needs", "editor", "these days", "radish", "Paris",
    "what's the weather today", "open the dashboard", "I need this", "see this", "Edison", "Indies", "Eddy",
    "aid us", "eighties", "please", "is it", "okay", "hey", "hey hey", "high this", "Haydn", "hey, is it done?",
]
NEG_KO = ["이디스", "헤이 자비스", "이거", "이따가", "디스", "있지", "이디야", "오늘 날씨 알려줘", "이제 그만",
          "헤이 딜러", "헤이 이리 와", "네, 이디스예요"]
PERSONAL = ROOT / "voice-hey-eidis"


def personal(holdout):
    """DECHIVE's own recordings: (pcm, positive, phrase). Background takes are cut into 3 s negatives."""
    manifest = PERSONAL / "manifest.json"
    if not manifest.exists():
        return
    for c in json.loads(manifest.read_text()):
        if bool(c.get("holdout")) != holdout:
            continue
        f = PERSONAL / f"{c['id']:04d}.npy"
        if not f.exists():
            continue
        pcm = np.load(f).astype(np.int16)
        if c.get("kind") == "background":
            for i in range(0, len(pcm) - 16000, 48000):
                yield pcm[i:i + 48000], False, c["phrase"]
        else:
            yield pcm, bool(c["label"]), c["phrase"]


HOLDOUT_NEG = ["Hey Lydia.", "Hey, edit this.", "Hey Kitty.", "Hey Ida.", "Hey Adidas.", "Hey, read this.",
               "Hey Eddie said so.", "Hey, it's me.", "Eddie said", "he did this", "I'm EIDIS.", "Hey, ease up."]


def clips(holdout):
    """(source, voice, phrase, rate/speed, positive)"""
    k = base.KOKORO_HOLDOUT if holdout else base.KOKORO_TRAIN
    s = base.SAY_HOLDOUT if holdout else base.SAY_TRAIN
    ko = base.KO_HOLDOUT if holdout else base.KO_TRAIN
    neg = NEG + (HOLDOUT_NEG if holdout else [])
    for v in k:
        for p in POS:
            for sp in ((0.85, 1.15) if holdout else (0.9, 1.0, 1.12)):
                yield ("kokoro", v, p, sp, True)
        for p in neg:
            for sp in ((0.85, 1.15) if holdout else (1.0,)):
                yield ("kokoro", v, p, sp, False)
    for v in s:
        for p in POS + neg:
            for r in ((155, 210) if holdout else (170, 200)):
                yield ("say", v, p, r, p in POS)
    for v in ko:
        for p in POS_KO + NEG_KO:
            for r in ((155, 210) if holdout else (180,)):
                yield ("say", v, p, r, p in POS_KO)


def main():
    start = time.monotonic()
    features = AudioFeatures(inference_framework="onnx")
    x, y, n = [], [], 0
    with tempfile.TemporaryDirectory(prefix="hey-eidis-") as td:
        clip = pathlib.Path(td) / "clip"
        for src, voice, phrase, rate, positive in clips(False):
            try:
                pcm = base.synth(src, voice, phrase, rate, clip)
            except Exception as e:
                print("SKIP", src, voice, phrase, e, flush=True); continue
            for augment in (False, True, True, True) if positive else (False, True):
                a, b = trainer.inputs(features, pcm, positive, augment)
                x.extend(a); y.extend(b)
            n += 1
            if n % 100 == 0: print("clips", n, round(time.monotonic() - start), "s", flush=True)
        mine = 0
        for pcm, positive, _ in personal(False):
            for augment in (False,) + (True,) * (7 if positive else 2):
                a, b = trainer.inputs(features, pcm, positive, augment)
                x.extend(a); y.extend(b)
            mine += 1
        print("personal clips", mine, flush=True)
        X = np.asarray(x, dtype=np.float32); Y = np.asarray(y)
        pos_idx = np.flatnonzero(Y == 1); neg_idx = np.flatnonzero(Y == 0)
        rep = np.random.default_rng(5).choice(pos_idx, size=max(0, len(neg_idx) // 2 - len(pos_idx)))
        idx = np.concatenate([neg_idx, pos_idx, rep])
        clf = MLPClassifier(hidden_layer_sizes=(96,), alpha=2e-3, max_iter=400, early_stopping=True, random_state=7)
        clf.fit(X[idx], Y[idx])
        base.trainer.DEST = trainer.DEST
        base.export_mlp(clf, X.shape[1])
        print("EXPORTED", trainer.DEST, "rows", len(y), "positives", int(sum(y)), flush=True)

        m = Model(wakeword_models=[str(trainer.DEST)], inference_framework="onnx")
        rows = []
        for src, voice, phrase, rate, positive in clips(True):
            try:
                pcm = base.synth(src, voice, phrase, rate, clip)
            except Exception:
                continue
            peak, _, _ = score(m, trainer.trim(pcm))
            rows.append(dict(src=src, voice=voice, phrase=phrase, rate=rate, positive=positive, score=round(float(peak), 4)))
        me = [dict(phrase=ph, positive=pos, score=round(float(score(m, trainer.trim(pcm))[0]), 4))
              for pcm, pos, ph in personal(True)]
        report = dict(scope="synthetic voice-disjoint holdout + DECHIVE holdout (me_*)", train_clips=n,
                      personal_train_clips=mine, train_frames=len(y), me_rows=me,
                      elapsed=round(time.monotonic() - start, 1), rows=rows)
        pos = [r for r in rows if r["positive"]]; neg = [r for r in rows if not r["positive"]]
        for th in (0.5, 0.6, 0.7, 0.8, 0.9, 0.95):
            report[f"th{th}"] = dict(detected=f'{sum(r["score"] >= th for r in pos)}/{len(pos)}',
                                     false=f'{sum(r["score"] >= th for r in neg)}/{len(neg)}',
                                     false_phrases=sorted({r["phrase"] for r in neg if r["score"] >= th}))
        for th in (0.5, 0.6, 0.7, 0.8, 0.9, 0.95):
            mp = [r for r in me if r["positive"]]; mn = [r for r in me if not r["positive"]]
            report[f"me_th{th}"] = dict(detected=f'{sum(r["score"] >= th for r in mp)}/{len(mp)}',
                                        false=f'{sum(r["score"] >= th for r in mn)}/{len(mn)}',
                                        false_phrases=sorted({r["phrase"] for r in mn if r["score"] >= th}))
        (ROOT / "hey_eidis_report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
        print("REPORT", json.dumps({k: v for k, v in report.items() if k not in ("rows", "me_rows")}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
