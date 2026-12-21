#!/usr/bin/env python3
"""Dane testowe audio (`--assets fixture`): bez ROM-u, SID i sladow PSG - tylko syntetyczne wzorce.

Muzyka (music_00/06/07/08/09/0a.spm: ten sam utwor pod szescioma numerami SMS): gama C-dur w gore i w dol na 3 glosach (prostokat z przemiataniem PWM, trojkat, pila; na koncu
uderzenie szumu), petla od ramki 0 po 8 s. Efekty (sfx.bin): 0 ton opadajacy (prio 2), 1 szum z wygasaniem (prio 2),
2 ton w petli (prio 1). Format binarny identyczny jak dla `--assets sms` (docs/audio.md).
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from tools.audio import pack_audio, sid2paula, waves     # noqa: E402

SCALE = (261.63, 293.66, 329.63, 349.23, 392.00, 440.00, 493.88, 523.25)


def _tone(f: float, name_fn, vol: int, prev=None):
    li = waves.choose_length(f, prev)
    L = waves.LENGTHS[li]
    return (waves.period_for(f, L), name_fn(li), vol), li


def music_result(frames: int = 400) -> sid2paula.Result:
    tracks = [[], [], []]
    res = sid2paula.Result(tracks=tracks, frames=frames)
    li = [None, None, None]
    for fr in range(frames):
        step = (fr // 25) % 16                      # 16 nut po 25 ramek (0,5 s)
        idx = step if step < 8 else 15 - step
        in_note = (fr % 25) < 22
        f0 = SCALE[idx]
        # glos 0: prostokat, PWM przemiata 1/16..8/16
        k = 1 + (fr // 4) % 8
        st, li[0] = _tone(f0, lambda l: ("sq", l, k), 56 if in_note else 0, li[0])
        # glos 1: trojkat oktawe nizej
        st1, li[1] = _tone(f0 / 2, lambda l: ("tri", l), 56 if in_note else 0, li[1])
        # glos 2: pila dwie oktawy nizej co druga nute, na koncu szum
        st2, li[2] = _tone(f0 / 4, lambda l: ("saw", l), 48 if (in_note and step % 2 == 0) else 0, li[2])
        if fr >= frames - 8:
            st2 = (500, waves.noise_segment("sid", 1, 500, fr), 64 - 8 * (fr - (frames - 8)))
        for v, s in enumerate((st, st1, st2)):
            tracks[v].append(s if s[2] > 0 else (None, None, 0))
    for v in range(3):                                   # segmenty szumu z podgladem nastepnej ramki; petla od ramki 0
        waves.limit_noise(tracks[v], 0)
        for st in tracks[v]:
            if st[2] > 0:
                res.waves_used[st[1]] += 1
    return res


def effects() -> list:
    down = [((124 + 6 * i), ("sq", 3, 8), 64 - i * 2) for i in range(30)]
    noise = [(1024, waves.noise_segment("psg", 1, 1024, i), max(0, round(64 * 10 ** (-(i / 3.0) / 10)))) for i in range(40)]
    loop = [(200 if i % 8 < 4 else 300, ("sq", 3, 8), 48) for i in range(32)]
    return [
        {"nr": 0, "prio": 2, "channel": 2, "track": down, "loop_frame": None, "warnings": [], "recorded": len(down)},
        {"nr": 1, "prio": 2, "channel": 3, "track": noise, "loop_frame": None, "warnings": [], "recorded": len(noise)},
        {"nr": 2, "prio": 1, "channel": 2, "track": loop, "loop_frame": 0, "warnings": [], "recorded": len(loop)},
    ]


def hacktro_item() -> dict:
    """Utwor zastepczy hacktro (--assets fixture): ta sama gama, pod numerem SMS $04, petla od ramki 0."""
    return {"nr": pack_audio.HT_MUSIC_NR, "subtune": 0, "title": "fixture: gama (hacktro)", "res": music_result(), "loop_frame": 0,
            "source": "fixture"}


def build(out_dir) -> dict:
    res = music_result()
    # gra (frame.s) wiaze szesc strumieni: muzyki SMS $00, $06, $07, $08, $09, $0A - fixture dostarcza ten sam utwor pod kazdym numerem
    music = [{"nr": nr, "subtune": 0, "title": "fixture: gama" if nr == 0 else "fixture: gama (kopia pod numerem $%02X)" % nr,
              "res": res, "loop_frame": 0, "source": "fixture"} for nr in (0x00, 0x06, 0x07, 0x08, 0x09, 0x0A)]
    return pack_audio.write_assets(out_dir, music, effects(), prune=True)


if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / "build" / "fixture" / "assets")
    pack_audio.print_report(build(out))
