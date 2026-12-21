"""Parser zrzutow SIDDump (sid-register-dumps/NN_*.txt) -> stan rejestrow SID na ramke.

Format pliku (docs/audio.md): 6 wierszy naglowka, potem tabela - jeden wiersz na wywolanie procedury play (50 Hz PAL):
  | Frame | Freq Note/Abs WF ADSR Pul | (glos 2) | (glos 3) | FCut RC Typ V |
Kropki = brak zmiany wzgledem poprzedniej ramki (wiersz 0 zawiera stan poczatkowy, same zera).
Zrzut to stan PO ramce (zapisy w srodku ramki, np. twardy restart, nie sa widoczne).
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from pathlib import Path

_VOICE = re.compile(r"^(\S{4})\s+(\(.*?\)|\S+\s\S+)\s+(\S\S)\s+(\S{4})\s+(\S{3})$")
_GLOBAL = re.compile(r"^(\S{4})\s+(\S\S)\s+(\S{3})\s+(\S)$")


@dataclass
class VoiceState:
    freq: int = 0          # 16 bit rejestr czestotliwosci
    wf: int = 0            # rejestr sterujacy (nibble gorny = fala, bit3 test, bit2 ring, bit1 sync, bit0 gate)
    ad: int = 0
    sr: int = 0
    pul: int = 0           # 12 bit

    def key(self):
        return (self.freq, self.wf, self.ad, self.sr, self.pul)


@dataclass
class Frame:
    voices: list = field(default_factory=lambda: [VoiceState(), VoiceState(), VoiceState()])
    fcut: int = 0          # wartosc z kolumny FCut (starszy bajt = $D416, mlodszy = $D415)
    res_route: int = 0     # RC: starszy nibble rezonans, mlodszy routing (bit0..2 glosy, bit3 EXT)
    ftype: str = "Off"     # Off / Low / Bnd / Hi / ... (jak w zrzucie)
    vol: int = 0           # 0..15


def _upd(old: int, tok: str) -> int:
    return old if set(tok) <= {"."} else int(tok, 16)


def parse_dump(path) -> list:
    """Zwraca liste Frame (po jednym na wiersz tabeli), kropki wypelnione poprzednim stanem."""
    frames: list = []
    cur = Frame()
    for line in Path(path).read_text(encoding="ascii", errors="replace").splitlines():
        if not line.startswith("|"):
            continue
        parts = [p.strip() for p in line.strip().strip("|").split("|")]
        if len(parts) != 5 or not parts[0].isdigit():
            continue
        if int(parts[0]) != len(frames):
            raise ValueError(f"{path}: numer ramki {parts[0]} zamiast {len(frames)}")
        new = Frame(voices=[VoiceState(**vars(v)) for v in cur.voices], fcut=cur.fcut,
                    res_route=cur.res_route, ftype=cur.ftype, vol=cur.vol)
        for vi in range(3):
            m = _VOICE.match(parts[1 + vi])
            if not m:
                raise ValueError(f"{path}: nie rozpoznano pola glosu '{parts[1 + vi]}'")
            fr, _note, wf, adsr, pul = m.groups()
            v = new.voices[vi]
            v.freq = _upd(v.freq, fr)
            v.wf = _upd(v.wf, wf)
            if not set(adsr) <= {"."}:
                v.ad, v.sr = int(adsr[:2], 16), int(adsr[2:], 16)
            v.pul = _upd(v.pul, pul)
        m = _GLOBAL.match(parts[4])
        if not m:
            raise ValueError(f"{path}: nie rozpoznano pola globalnego '{parts[4]}'")
        fc, rc, typ, vol = m.groups()
        new.fcut = _upd(new.fcut, fc)
        new.res_route = _upd(new.res_route, rc)
        if typ != "...":
            new.ftype = typ
        new.vol = _upd(new.vol, vol)
        frames.append(new)
        cur = new
    if not frames:
        raise ValueError(f"{path}: pusty zrzut")
    return frames
