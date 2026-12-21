#!/usr/bin/env python3
"""Konwerter sladow PSG SMS (35 efektow) -> strumienie SFX na AUD3 (docs/plan-platforma.md par. 8.6, docs/audio.md).

Wejscie: build/m5sfx/sfx_ref_pal.json z portu Atari (lokalnie, poza repo): dla kazdego efektu lista ramek
  [okres0, tlum0, okres1, tlum1, okres2, tlum2, szum_sterowanie, szum_tlum, priorytet]   (tlumienie 0 = glosno, 15 = cisza)
oraz ROM SMS (tablica sound_effect_ptr_table 03:4740: priorytet i kanal PSG efektu; kanal 3 = szum, inaczej ton 2).

Przeliczenie (ten sam takt: PSG SMS PAL = 3 546 893 Hz ~ Paula 3 546 895 Hz):
  ton: okres PSG N (10 bit) -> prostokat o L probkach, okres Pauli = 32 N / L DOKLADNIE:
       N >= 124: L = 32, okres N;  62..123: L = 16, 2N;  31..61: L = 8, 4N;  16..30: L = 4, 8N;  8..15: L = 2, 16N;
       N < 8 (powyzej slyszalnosci): cisza (liczone w ostrzezeniach).
  szum: sterowanie & 3 = 0/1/2 -> okres Pauli 512 / 1024 / 2048 (jedna probka tablicy LFSR PSG na przesuniecie);
       3 (takt z tonu 2) -> 16 N, minimum 124 (nie wystepuje w 35 efektach). Szum zawsze bialy (bit 2 sterowania).
  glosnosc: vol = round(64 * 10^(-tlum/10)) (2 dB na krok, amplituda), tlum 15 -> 0.
  petla: efekty, ktorych nagranie doszlo do limitu 1500 ramek ($0B, $0D, $0E), graja w petli: najwczesniejsza
       okresowosc na koncu nagrania (>= 3 okresy), jak pack_sfx.py portu Atari.
  priorytet: z ROM (1 wazniejszy, 2 zwykly) - przyjmowanie efektow jak snddrv_play_sound (03:4171).

Uzycie: python tools/audio/psg2paula.py [--ref JSON] [--rom SMS] [--out DIR] [--report]
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from tools import localpaths                              # noqa: E402
from tools.audio import spm, waves                       # noqa: E402

N_SFX = 0x23
LIMIT = 1500             # nagranie efektu dochodzace do tylu ramek = efekt w petli
TONE_LEN = ((124, 32, 1), (62, 16, 2), (31, 8, 4), (16, 4, 8), (8, 2, 16))   # (N >=, L, mnoznik okresu)
VOL = [round(64 * 10 ** (-a / 10)) for a in range(15)] + [0]


class SfxError(Exception):
    pass


def rom_table(rom=None) -> list:
    """(priorytet, kanal PSG) dla 35 efektow z tablicy 03:4740 ROM-u SMS."""
    from tools.sms.rom import Rom
    rom = rom or Rom.load()
    base = 3 * 0x4000 + (0x4740 - 0x4000)
    out = []
    for i in range(N_SFX):
        e = rom.data[base + 4 * i: base + 4 * i + 4]
        ptr = e[0] | e[1] << 8
        out.append((e[2], rom.data[3 * 0x4000 + ptr - 0x4000]))
    return out


def tone_frame(N: int, att: int):
    """(okres Pauli, nazwa fali, vol) dla tonu PSG albo (None, None, 0), ostrzezenie."""
    vol = VOL[att]
    if vol == 0:
        return (None, None, 0), None
    for lim, L, mul in TONE_LEN:
        if N >= lim:
            name = ("sq", waves.LENGTHS.index(L), 8) if L in waves.LENGTHS else ("sq50", L)
            return (N * mul, name, vol), None
    return (None, None, 0), f"ton N={N} < 8 (cisza)"


def noise_frame(ctl: int, att: int, n2: int, k: int = 0):
    vol = VOL[att]
    if vol == 0:
        return (None, None, 0), None
    if not ctl & 4:
        raise SfxError(f"szum periodyczny (sterowanie {ctl}) nie jest obslugiwany")
    rate = ctl & 3
    per = (512, 1024, 2048)[rate] if rate < 3 else max(waves.PER_MIN, 32 * n2)      # taktowanie tonem 2: okres[3] = 2 * okres[2] (MAME sn76496)
    return (per, waves.noise_segment("psg", 1, per, k), vol), None


def find_loop(r: list, limit: int = LIMIT):
    """(poczatek, okres) najkrotszej petli na koncu nagrania, ktore doszlo do limitu; None, gdy nagranie krotsze."""
    if len(r) < limit:
        return None
    best = None
    for p in range(1, len(r) // 3):
        s = len(r) - p
        while s > 0 and r[s - 1] == r[s - 1 + p]:
            s -= 1
        if len(r) - s < 3 * p:
            continue
        if best is None or s < best[0]:
            best = (s, p)
    if best is None:
        raise SfxError("nagranie doszlo do limitu, ale nie znaleziono petli")
    return best


def convert_effect(frames: list, channel: int, prio: int) -> dict:
    track = []
    warn: list = []
    for f in frames:
        if channel == 3:
            st, w = noise_frame(f[6], f[7], f[4], len(track))
            if f[5] != 15:
                warn.append("ton glosny w efekcie szumowym")
        else:
            st, w = tone_frame(f[4], f[5])
            if f[7] != 15:
                warn.append("szum glosny w efekcie tonowym")
        if w:
            warn.append(w)
        track.append(st)
    lp = find_loop(track)
    if lp:
        s, p = lp
        track = track[:s + p]
        loop_frame = s
    else:
        while track and track[-1][2] == 0:
            track.pop()
        loop_frame = None
    waves.limit_noise(track, loop_frame)
    if not track:
        raise SfxError("efekt calkowicie cichy")
    return {"prio": prio, "channel": channel, "track": track, "loop_frame": loop_frame, "warnings": sorted(set(warn)),
            "recorded": len(frames)}


def sfx_ref(path=None) -> Path | None:
    """Slad PSG efektow: argument, potem SONIC_SFX_REF / klucz sfx_ref w local/paths.json; None, gdy brak pliku."""
    for c in (path, localpaths.get("sfx_ref")):
        if c and Path(c).is_file():
            return Path(c)
    return None


def convert_all(ref_path=None, rom=None) -> list:
    ref = sfx_ref(ref_path)
    if ref is None:
        raise SfxError("brak sladu PSG (SONIC_SFX_REF / sfx_ref w local/paths.json / --ref)")
    data = json.loads(ref.read_text(encoding="utf-8"))
    tab = rom_table(rom)
    out = []
    for n in range(N_SFX):
        prio, ch = tab[n]
        e = convert_effect(data[str(n)], ch, prio)
        e["nr"] = n
        out.append(e)
    return out


def used_waves(effects: list) -> set:
    return {st[1] for e in effects for st in e["track"] if st[1] is not None}


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--ref")
    ap.add_argument("--rom")
    ap.add_argument("--out", default=str(ROOT / "build" / "audio"))
    ap.add_argument("--report", action="store_true")
    a = ap.parse_args(argv)
    from tools.sms.rom import Rom
    rom = Rom.load(a.rom) if a.rom else None
    effects = convert_all(a.ref, rom)
    pool = waves.build_pool(sorted(used_waves(effects), key=waves.sort_key))
    blob = spm.write_sfx_bank(effects, pool["index"])
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "sfx.bin").write_bytes(blob)
    if a.report:
        for e in effects:
            print(f"SFX ${e['nr']:02X}: kanal {e['channel']}, prio {e['prio']}, ramek {len(e['track']):4d}"
                  + (f", petla od {e['loop_frame']}" if e["loop_frame"] is not None else "")
                  + (f"  [{'; '.join(e['warnings'])}]" if e["warnings"] else ""))
    print(f"efekty: {len(effects)}, {len(blob)} B -> {out / 'sfx.bin'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
