#!/usr/bin/env python3
"""Generate the six bundled SFX cues in assets/audio/sfx/*.ogg.

History (F3): the shipped .ogg cues were byte-identical copies of the
BGM track assets/audio/bgm/gameplay_01_observing.ogg (~230 KB, tens of
seconds), so one-shot SFX voices stayed occupied for a whole music
excerpt per cue. These replacements are short (<= 0.6 s), synthesized
deterministically with the Python standard library, and encoded to
Ogg Vorbis with soundfile (libsndfile):

    python3 -m venv /tmp/sfvenv
    /tmp/sfvenv/bin/pip install soundfile
    /tmp/sfvenv/bin/python tools/generate_sfx_cues.py

Filenames and pubspec.yaml asset entries are unchanged, so
LiveAudioGateway's resolver and BGM isolation are untouched. The
details are in README.md / docs/05.
"""

import hashlib
import math
import random
from pathlib import Path

SR = 44100
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "audio" / "sfx"


def blank(duration: float) -> list[float]:
    return [0.0] * int(duration * SR)


def add_tone(buf, start, dur, freq_fn, amp, decay, harmonics=(1.0,)):
    i0 = int(start * SR)
    n = int(dur * SR)
    for i in range(n):
        idx = i0 + i
        if idx >= len(buf):
            break
        t = i / SR
        freq = freq_fn(t)
        phase = 2.0 * math.pi * freq * t
        value = 0.0
        for h_idx, weight in enumerate(harmonics, start=1):
            value += weight * math.sin(phase * h_idx)
        buf[idx] += amp * math.exp(-decay * t) * value


def add_noise(buf, start, dur, amp, decay, seed):
    rng = random.Random(seed)
    i0 = int(start * SR)
    n = int(dur * SR)
    prev = 0.0
    for i in range(n):
        idx = i0 + i
        if idx >= len(buf):
            break
        t = i / SR
        white = rng.uniform(-1.0, 1.0)
        prev = 0.6 * prev + 0.4 * white  # gentle crude low-pass
        buf[idx] += amp * math.exp(-decay * t) * prev


def glide(f1, f2, dur):
    return lambda t: f1 + (f2 - f1) * (t / dur if dur else 0.0)


def finish(buf, peak=0.85):
    fade = int(0.003 * SR)
    for i in range(fade):
        g = i / fade
        buf[i] *= g
        buf[-1 - i] *= g
    m = max((abs(x) for x in buf), default=0.0)
    if m > 0:
        scale = peak / m
        buf = [x * scale for x in buf]
    return buf


def make_click():
    buf = blank(0.08)
    add_noise(buf, 0.0, 0.06, 0.7, 90.0, seed=42)
    add_tone(buf, 0.0, 0.05, lambda t: 2400.0, 0.25, 120.0)
    return finish(buf)


def make_correct():
    buf = blank(0.30)
    add_tone(buf, 0.0, 0.18, lambda t: 659.25, 0.50, 18.0, (1.0, 0.35, 0.12))
    add_tone(buf, 0.09, 0.20, lambda t: 987.77, 0.50, 14.0, (1.0, 0.35, 0.12))
    return finish(buf)


def make_wrong():
    buf = blank(0.32)
    n = len(buf)
    for i in range(n):
        t = i / SR
        freq = 196.0 + (130.0 - 196.0) * (t / 0.32)
        phase = 2.0 * math.pi * freq * t
        squareish = math.sin(phase) + 0.5 * math.sin(3 * phase)
        buf[i] += 0.55 * math.exp(-5.0 * t) * math.tanh(1.5 * squareish)
    return finish(buf)


def make_breach():
    buf = blank(0.48)
    add_noise(buf, 0.0, 0.14, 0.80, 30.0, seed=7)
    add_tone(
        buf, 0.0, 0.42, glide(330.0, 85.0, 0.42), 0.50, 6.0,
        (1.0, 0.55, 0.30, 0.18),
    )
    add_tone(buf, 0.02, 0.38, lambda t: 82.41, 0.35, 7.0)
    return finish(buf)


def make_case_cleared():
    buf = blank(0.60)
    for k, freq in enumerate((523.25, 659.25, 783.99, 1046.50)):
        add_tone(
            buf, 0.11 * k, 0.26, lambda t, f=freq: f, 0.45, 10.0,
            (1.0, 0.40, 0.15),
        )
    return finish(buf)


def make_gift():
    buf = blank(0.50)
    for k, freq in enumerate((880.00, 1174.66, 1567.98)):
        add_tone(
            buf, 0.08 * k, 0.34, lambda t, f=freq: f, 0.42, 8.0,
            (1.0, 0.45, 0.20, 0.08),
        )
        add_noise(buf, 0.08 * k, 0.05, 0.18, 80.0, seed=100 + k)
    return finish(buf)


CUES = {
    "click": make_click,
    "correct": make_correct,
    "wrong": make_wrong,
    "breach": make_breach,
    "caseCleared": make_case_cleared,
    "gift": make_gift,
}


def main() -> None:
    import soundfile as sf

    OUT.mkdir(parents=True, exist_ok=True)
    bgm = ROOT / "assets" / "audio" / "bgm" / "gameplay_01_observing.ogg"
    bgm_md5 = hashlib.md5(bgm.read_bytes()).hexdigest() if bgm.exists() else "-"
    print(f"BGM gameplay_01 md5: {bgm_md5}")
    for name, make in CUES.items():
        samples = make()
        data = samples
        out = OUT / f"{name}.ogg"
        sf.write(str(out), data, SR, format="OGG", subtype="VORBIS")
        digest = hashlib.md5(out.read_bytes()).hexdigest()
        print(
            f"{name:12s} dur={len(data) / SR:.2f}s bytes={out.stat().st_size:6d} "
            f"md5={digest} identical_to_bgm={digest == bgm_md5}"
        )


if __name__ == "__main__":
    main()
