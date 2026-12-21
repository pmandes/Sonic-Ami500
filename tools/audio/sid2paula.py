#!/usr/bin/env python3
"""Konwerter SID -> strumien .spm dla Pauli (docs/plan-platforma.md par. 8.2, docs/audio.md).

Wejscie: stan rejestrow SID na ramke 50 Hz PAL - z emulacji pliku PSID (`sidrun.py`, domyslnie, dowolnie dlugo; plik
SID tylko lokalnie) albo ze zrzutu tekstowego SIDDump (`--dump`, tylko ramki ze zrzutu).

Model konwersji (jedna ramka, jeden glos):
  1. Obwiednia ADSR liczona na hoscie wg modelu generatora obwiedni SID (jak reSID: okresy licznika tempa
     9..31251 taktow na krok, zanik i wybrzmienie dodatkowo spowolnione wykladniczo: x1 powyzej 93, x2 do 54, x4 do 26,
     x8 do 14, x16 do 6, x30 ponizej; atak liniowy 0..255). Symulacja zdarzeniowa w taktach C64 (19656 na ramke PAL);
     poziom ramki = SREDNIA obwiedni w ramce (opcja --env end = wartosc na koncu ramki).
  2. Glosnosc Pauli: vol = round(env/255 * V/15 * 64 * gain_glosu), 0..64. Bit test (WF bit 3), brak bitow fali,
     czestotliwosc 0 -> vol 0.
  3. Czestotliwosc: f = Freq * 985248 / 2^24. Fala o L probkach: okres = round(3546895 / (f * L)); L = najwieksza z
     {256..4} z okresem >= 220 (blad stroju <= 0,23 %), z histereza w trakcie nuty (okres 190..600 zostaje).
  4. Fala: prostokat -> wypelnienie Pul/4096 zlozone do <= 50 % i skwantowane do k/16 (k = 1..8); trojkat; pila;
     szum -> tablica LFSR SID, okres = 3546895 * dec / (16 f), dec = 1/2/4 (najmniejsze, przy ktorym okres >= 124).
     Mieszane fale (poza testem) -> przyblizenie: pierwszenstwo prostokat > pila > trojkat > szum; zgloszone w ostrzezeniach.
  5. Filtr: tylko dolnoprzepustowy (Low), tylko prostokat na glosach z routingiem: odciecie fc = 30 + 5,86 * FCut11 Hz,
     iloraz r = fc / f wybiera wariant fali: r >= 8 bez filtra, 3,5..8 wariant 1 (odciecie 5 x f0), < 3,5 wariant 2
     (2 x f0). Rezonans pominiety. Szum, trojkat i pila z routingiem: bez filtra (liczone w statystyce).
  6. Ring / sync: brak w materiale; gdy wystapia przy dzwieku - ostrzezenie w raporcie (efekt pominiety).

Uzycie:
  python tools/audio/sid2paula.py --out build/audio [--sid SID] [--filter on|off] [--env mean|end]
  python tools/audio/sid2paula.py --dump zrzut.txt --name test --out build/audio
  python tools/audio/sid2paula.py --find-loop [--write]      (wyznacza petle z emulacji, patrz loops.json)
  python tools/audio/sid2paula.py --verify-dump              (emulacja == zrzuty tekstowe)
"""
from __future__ import annotations

import argparse
import collections
import json
import os
import sys
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from tools import localpaths                              # noqa: E402
from tools.audio import spm, waves                       # noqa: E402
from tools.audio.sidparse import Frame, VoiceState, parse_dump   # noqa: E402

SID_CLK_PAL = 985248
FRAME_CYCLES = 19656                        # 312 linii x 63 cykle (PAL C64)
SID_SHA256 = "dd363ea67a4da28fab3c016ef4a2b7cb4d796569e4e88449da53817ebee5e249"
LOOPS_JSON = Path(__file__).with_name("loops.json")

# numer muzyki SMS (rst $18) -> podutwor C64 (docs/plan-platforma.md par. 8.1, plan-m5.md portu Atari). Wszystkie utwory gry:
# $00-$05 strefy GHZ, BRI, JUN, LAB, SBZ ($04 gra tez hacktro), SKY; $06 tytul; $07 mapa swiata; $08 niezwyciezonosc; $09 koniec aktu;
# $0A game over; $0B-$0D bossy (JEDEN utwor C64, jeden plik); $0E napisy koncowe; $10 etap specjalny; $13 dobre zakonczenie;
# $14 szmaragd. Numery $0F, $11, $12 nie maja muzyki ($0F/$11/$12 nie sa w tablicy). Pozostale nieuzywane numery - bez wpisu.
MUSIC_MAP = {0x00: 1, 0x01: 2, 0x02: 3, 0x03: 5, 0x04: 6, 0x05: 7, 0x06: 8, 0x07: 16, 0x08: 9, 0x09: 11, 0x0A: 12,
             0x0B: 13, 0x0C: 13, 0x0D: 13, 0x0E: 14, 0x10: 4, 0x13: 15, 0x14: 10}
# podutwor muzyki hacktro (SMS $04 = Scrap Brain Zone; tylko pakiet hacktro, nie bank gry - docs/audio.md "Muzyka hacktro")
HACKTRO_SUBTUNE = 6
MUSIC_NAMES = {1: "Green Hill Zone", 2: "Bridge Zone", 3: "Jungle Zone", 4: "Special Stage Theme", 5: "Labyrinth Zone",
               6: "Scrap Brain Zone", 7: "Sky Base Zone", 8: "Title Screen", 9: "Invincibility Theme", 10: "Chaos Emerald Jingle",
               11: "Act Complete", 12: "Game Over", 13: "Boss Theme", 14: "End Credits", 15: "Good Ending (Untitled 15)",
               16: "Map Screen (Untitled 16)"}
STEMS = {1: "01_Green_Hill_Zone", 2: "02_Bridge_Zone", 3: "03_Jungle_Zone", 4: "04_Special_Stage_Theme", 5: "05_Labyrinth_Zone",
         6: "06_Scrap_Brain_Zone", 7: "07_Sky_Base_Zone", 8: "08_Title_Screen", 9: "09_Invincibility_Theme",
         10: "10_Chaos_Emerald_Jingle", 11: "11_Act_Complete", 12: "12_Game_Over", 13: "13_Boss_Theme", 14: "14_End_Credits",
         15: "15_Untitled_15", 16: "16_Untitled_16"}


def music_file_nr(nr: int) -> int:
    """Numer pliku music_XX.spm dla numeru muzyki SMS (bossy $0B-$0D -> $0B)."""
    return music_files()[MUSIC_MAP[nr]][0]


def music_files() -> dict:
    """Plik muzyki = podutwor SID: {podutwor: [numery SMS, rosnaco]}. Numer pliku (music_XX.spm) = najnizszy numer SMS podutworu
    (bossy $0B-$0D -> music_0b.spm). Plik jest jeden na podutwor, a w banku audio (AB_MUSIC) wszystkie numery wskazuja ten sam plik."""
    out: dict = {}
    for nr, sub in sorted(MUSIC_MAP.items()):
        out.setdefault(sub, []).append(nr)
    return out


ATTACK_RATE = (9, 32, 63, 95, 149, 220, 267, 313, 392, 977, 1954, 3126, 3907, 11720, 19532, 31251)

RELEASE, ATTACK, DECAY = 0, 1, 2


class ConvertError(Exception):
    pass


# ------------------------------------------------------------------ obwiednia ADSR

def exp_factor(env: int) -> int:
    """Mnoznik okresu przy zejsciu Z poziomu env (krzywa wykladnicza odcinkami jak w SID/reSID)."""
    if env > 93:
        return 1
    if env > 54:
        return 2
    if env > 26:
        return 4
    if env > 14:
        return 8
    if env > 6:
        return 16
    return 30


class Envelope:
    """Generator obwiedni jednego glosu SID; frame() przesuwa czas o jedna ramke i zwraca sredni poziom 0..255."""

    def __init__(self):
        self.env = 0
        self.state = RELEASE
        self.acc = 0                       # takty od ostatniego kroku licznika tempa
        self.gate = 0

    def frame(self, gate: int, ad: int, sr: int, cycles: int = FRAME_CYCLES, mode: str = "mean") -> float:
        a, d, s, r = ad >> 4, ad & 15, (sr >> 4) * 17, sr & 15
        if gate and not self.gate:
            self.state, self.acc = ATTACK, 0
        elif not gate and self.gate:
            self.state, self.acc = RELEASE, 0
        self.gate = gate
        t = 0
        integral = 0.0
        while t < cycles:
            if self.state == ATTACK:
                period = ATTACK_RATE[a]
            elif self.state == DECAY:
                if self.env <= s:
                    integral += self.env * (cycles - t)
                    break
                period = ATTACK_RATE[d] * exp_factor(self.env)
            else:
                if self.env == 0:
                    break
                period = ATTACK_RATE[r] * exp_factor(self.env)
            remaining = period - self.acc
            if t + remaining > cycles:
                self.acc += cycles - t
                integral += self.env * (cycles - t)
                t = cycles
                break
            integral += self.env * remaining
            t += remaining
            self.acc = 0
            if self.state == ATTACK:
                self.env += 1
                if self.env >= 255:
                    self.env = 255
                    self.state = DECAY
            else:
                self.env -= 1
        if mode == "end":
            return float(self.env)
        return integral / cycles


# ------------------------------------------------------------------ wejscie: ramki

def frames_from_regs(states: list) -> list:
    """Lista 25-bajtowych stanow rejestrow SID (po kazdym play) -> lista Frame (jak parse_dump)."""
    out = []
    for r in states:
        f = Frame()
        for v in range(3):
            o = 7 * v
            vs = f.voices[v]
            vs.freq = r[o] | r[o + 1] << 8
            vs.pul = (r[o + 2] | r[o + 3] << 8) & 0xFFF
            vs.wf, vs.ad, vs.sr = r[o + 4], r[o + 5], r[o + 6]
        f.fcut = r[22] << 8 | r[21]                     # jak kolumna FCut w SIDDump: $D416:$D415
        f.res_route = r[23]
        mode = r[24]
        f.ftype = "Low" if mode & 0x10 else ("Bnd" if mode & 0x20 else ("Hi" if mode & 0x40 else "Off"))
        f.vol = mode & 15
        out.append(f)
    return out


def load_frames_sid(sid_path, subtune: int, nframes: int) -> list:
    from tools.audio.sidrun import run_tune
    states, _ = run_tune(sid_path, subtune, nframes)
    return frames_from_regs(states[1:])                 # wiersz N zrzutu = stan po N-tym wywolaniu play


def fcut11(f: Frame) -> int:
    return ((f.fcut >> 8) << 3) | (f.fcut & 7)


# ------------------------------------------------------------------ konwersja

@dataclass
class Result:
    tracks: list                                   # 3 x lista (per, nazwa_fali, vol)
    frames: int
    cents_max: float = 0.0
    cents_sum: float = 0.0
    cents_n: int = 0
    warnings: collections.Counter = field(default_factory=collections.Counter)
    waves_used: collections.Counter = field(default_factory=collections.Counter)
    filtered_frames: int = 0
    filter_unsupported: int = 0


def choose_wave_bits(wf: int, warn: collections.Counter) -> int:
    """Z bitow fali (b4 trojkat, b5 pila, b6 prostokat, b7 szum) zostaje jeden; 0 = brak dzwieku."""
    bits = wf & 0xF0
    if bits & (bits - 1) == 0:
        return bits
    warn[f"mieszana fala ${bits:02X}"] += 1
    for b in (0x40, 0x20, 0x10, 0x80):
        if bits & b:
            return b
    return 0


def convert_frames(frames: list, gain=(1.0, 1.0, 1.0), filt: bool = True, env_mode: str = "mean",
                   loop_frame: int | None = None) -> Result:
    n = len(frames)
    res = Result(tracks=[[], [], []], frames=n)
    envs = [Envelope() for _ in range(3)]
    prev_li = [None, None, None]
    nk = [0, 0, 0]                                       # licznik ramek szumu na glos (wybor segmentu)
    for fr in frames:
        for v in range(3):
            vs = fr.voices[v]
            gate = vs.wf & 1
            e = envs[v].frame(gate, vs.ad, vs.sr, mode=env_mode)
            bits = vs.wf & 0xF0
            test = vs.wf & 8
            audible_src = bits and not test and vs.freq
            if audible_src and (vs.wf & 6):
                res.warnings["ring/sync przy dzwieku (pominiete)"] += 1
            vol = round(e / 255.0 * fr.vol / 15.0 * 64 * gain[v])
            vol = max(0, min(64, vol))
            if not audible_src or vol == 0:
                res.tracks[v].append((None, None, 0))
                prev_li[v] = None
                continue
            bit = choose_wave_bits(vs.wf, res.warnings)
            f_hz = vs.freq * SID_CLK_PAL / float(1 << 24)
            if bit == 0x80:                                                  # szum
                dec = 1
                while dec < 4 and waves.PAULA_CLK_PAL * dec / (16 * f_hz) < waves.PER_MIN + 1:
                    dec *= 2
                per = max(waves.PER_MIN, min(65535, round(waves.PAULA_CLK_PAL * dec / (16 * f_hz))))
                name = waves.noise_segment("sid", dec, per, nk[v])
                nk[v] += 1
                if filt and fr.ftype == "Low" and fr.res_route & (1 << v):
                    res.filter_unsupported += 1
                prev_li[v] = None
            else:
                li = waves.choose_length(f_hz, prev_li[v])
                prev_li[v] = li
                L = waves.LENGTHS[li]
                per = waves.period_for(f_hz, L)
                err = waves.cents(waves.PAULA_CLK_PAL / (per * L), f_hz)
                res.cents_max = max(res.cents_max, abs(err))
                res.cents_sum += abs(err)
                res.cents_n += 1
                if bit == 0x40:
                    d = vs.pul / 4096.0
                    d = min(d, 1.0 - d)
                    k = max(1, min(8, round(d * 16)))
                    name = ("sq", li, k)
                    if filt and fr.ftype == "Low" and fr.res_route & (1 << v):
                        fc = 30.0 + 5.86 * fcut11(fr)
                        r = fc / f_hz
                        lev = 0 if r >= 8 else (1 if r >= 3.5 else 2)
                        if lev:
                            name = ("flt", lev, "sq", li, k)
                            res.filtered_frames += 1
                elif bit == 0x20:
                    name = ("saw", li)
                else:
                    name = ("tri", li)
                if filt and fr.ftype == "Low" and fr.res_route & (1 << v) and bit != 0x40:
                    res.filter_unsupported += 1
            res.tracks[v].append((per, name, vol))
    for v in range(3):                                   # segmenty szumu z podgladem nastepnej ramki (B5)
        waves.limit_noise(res.tracks[v], loop_frame)
        for st in res.tracks[v]:
            if st[2] > 0:
                res.waves_used[st[1]] += 1
    return res


# ------------------------------------------------------------------ petle (loops.json)

def load_loops() -> dict:
    if LOOPS_JSON.is_file():
        return json.loads(LOOPS_JSON.read_text(encoding="utf-8"))
    return {"tunes": {}}


def find_loop(sid_path, subtune: int, hvsc_frames: int) -> dict:
    """Wyznacza petle z emulacji: najmniejszy okres P, dla ktorego stan nutowy (czestotliwosc, WF, ADSR - bez PWM i
    filtra) powtarza sie az do konca nagrania. Zwraca {frames, loop_frame, period, ...} (bez petli: loop_frame = None)."""
    import numpy as np
    n = max(3 * hvsc_frames, 2400)
    frames = load_frames_sid(sid_path, subtune, n)
    a = np.array([[v.freq, v.wf, v.ad << 8 | v.sr] for f in frames for v in f.voices], dtype=np.int32).reshape(n, 9)
    found = None
    for P in range(60, n // 2):
        eq = (a[P:] == a[:-P]).all(axis=1)
        if not eq[-1]:
            continue
        # poczatek ostatniego ciaglego odcinka rownosci (do konca nagrania)
        bad = np.where(~eq)[0]
        s = int(bad[-1] + 1) if len(bad) else 0
        if len(eq) - s >= P:                      # co najmniej jedno pelne powtorzenie sprawdzone
            gates = a[s:s + P][:, [1, 4, 7]] & 1
            if gates.any():                       # okres ciszy (zamarznieta koncowka) to nie petla muzyczna
                found = (P, s)
                break
    # koniec dzwieku (dla utworow bez petli): ostatnia ramka z dzwiekiem
    res = convert_frames(frames, filt=False)
    last = max((i for i in range(n) if any(res.tracks[v][i][2] > 0 for v in range(3))), default=0)
    out = {"title": MUSIC_NAMES.get(subtune, ""), "hvsc_frames": hvsc_frames, "emulated_frames": n}
    if found:
        P, s = found
        out.update({"loop_frame": s, "period": P, "frames": s + P})
    else:
        out.update({"loop_frame": None, "period": None, "frames": last + 1})
    return out


def sid_file(path=None) -> Path | None:
    """Plik PSID: argument, potem SONIC_SID / klucz sonic_sid w local/paths.json (tools/localpaths.py); None, gdy brak."""
    for c in (path, localpaths.get("sonic_sid")):
        if c and Path(c).is_file():
            return Path(c)
    return None


def dump_dir() -> Path | None:
    """Katalog zrzutow tekstowych SIDDump (SONIC_SID_DUMPS / sonic_sid_dumps); tylko --verify-dump."""
    return localpaths.get("sonic_sid_dumps")


def tune_frames(subtune: int, sid_path, loops: dict) -> tuple:
    """Ramki do konwersji + loop_frame: z emulacji SID wg loops.json. Bez pliku SID blad: budowa uzywa wtedy gotowych danych
    z repo (music/, pack_audio.load_prebuilt), a nie konwersji."""
    info = loops.get("tunes", {}).get(str(subtune))   # loop_frame: null = bez petli
    if not (sid_path and info):
        raise ConvertError(f"podutwor {subtune}: brak pliku SID (SONIC_SID / sonic_sid w local/paths.json) albo wpisu w loops.json")
    fr = load_frames_sid(sid_path, subtune, info["frames"])
    return fr, info.get("loop_frame"), "sid"


# ------------------------------------------------------------------ CLI

def verify_dump(sid_path) -> int:
    """Emulacja musi dawac dokladnie te same rejestry co zrzuty tekstowe (wszystkie ramki zrzutu)."""
    bad = 0
    if dump_dir() is None:
        raise ConvertError("brak katalogu zrzutow (SONIC_SID_DUMPS / sonic_sid_dumps w local/paths.json)")
    for sub, stem in STEMS.items():
        d = parse_dump(dump_dir() / f"{stem}.txt")
        e = load_frames_sid(sid_path, sub, len(d))
        diff = 0
        for i, (x, y) in enumerate(zip(d, e)):
            for v in range(3):
                if x.voices[v].key() != y.voices[v].key():
                    diff += 1
            if (x.fcut, x.res_route, x.ftype, x.vol) != (y.fcut, y.res_route, y.ftype, y.vol):
                diff += 1                                # pola globalne: FCut, RC (rezonans/routing), Typ, V
        print(f"podutwor {sub:2d} {stem}: {len(d)} ramek, rozbieznych pol glosow: {diff}")
        bad += diff
    return 1 if bad else 0


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--sid", help="plik PSID (domyslnie SONIC_SID lub sonic_sid z local/paths.json)")
    ap.add_argument("--dump", help="zrzut tekstowy SIDDump (zamiast SID)")
    ap.add_argument("--name", default="tune")
    ap.add_argument("--out", default=str(ROOT / "build" / "audio"))
    ap.add_argument("--filter", choices=("on", "off"), default="on")
    ap.add_argument("--env", choices=("mean", "end"), default="mean")
    ap.add_argument("--find-loop", action="store_true")
    ap.add_argument("--write", action="store_true", help="z --find-loop: zapisz loops.json")
    ap.add_argument("--verify-dump", action="store_true")
    a = ap.parse_args(argv)
    sid = sid_file(a.sid)
    if a.verify_dump or a.find_loop:
        if not sid:
            print("brak pliku SID (--sid / SONIC_SID)", file=sys.stderr)
            return 2
    if a.verify_dump:
        return verify_dump(sid)
    if a.find_loop:
        sub = json.loads((sid.parent / "subtunes.json").read_text(encoding="utf-8"))   # metadane obok pliku SID
        cnt = {x["subtune"]: x["frames"] for x in sub}
        tunes = {}
        for s in sorted(set(MUSIC_MAP.values()) | {HACKTRO_SUBTUNE}):
            tunes[str(s)] = find_loop(sid, s, cnt[s])
            print(s, tunes[str(s)])
        if a.write:
            LOOPS_JSON.write_text(json.dumps({
                "_opis": "Punkty petli utworow muzyki (metadane, bez danych gry). loop_frame = ramka, do ktorej skacze "
                         "strumien po ramce frames-1; null = bez petli. Wyznaczone przez sid2paula.py --find-loop.",
                "sid_sha256": SID_SHA256, "tunes": tunes}, indent=2, ensure_ascii=True) + "\n", encoding="utf-8", newline="\n")
            print("zapisano", LOOPS_JSON)
        return 0
    # konwersja
    from tools.audio import pack_audio
    return pack_audio.main_music(a, sid)


if __name__ == "__main__":
    sys.exit(main())
