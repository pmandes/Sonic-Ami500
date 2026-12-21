#!/usr/bin/env python3
"""zx0.py - kompresja ZX0 (salvador, format V2) + dekoder referencyjny w Pythonie + obliczanie delty (WP-P2).

Dekoder Pythona daje to samo WYJSCIE co src/lib/zx0.s (unzx0_68000 E. Marty'ego, format ZX0 V2, salvador BEZ -classic), ale nie
jest jego dokladnym przekladem: Python doladowuje bajt kolejki bitow przy kazdym odczycie bitu, a asm dopiero gdy kolejka jest pusta
(add.b/addx.b z wartownikiem). Kolejnosc odczytow bajtow wejscia jest ta sama z wlasnosci formatu (bity i bajty literalow/offsetow
tworza jeden strumien) - wyjscie zgadza sie z symulacja asm (asm_decode) na losowych danych. Dzieki temu mozna
policzyc `delta` dla dekompresji W MIEJSCU.

Dekompresja w miejscu (plan-platforma.md par. 2.5): dane spakowane leza na koncu bufora docelowego, przesuniete tak,
by zapis wyjscia nigdy nie dogonil nieodczytanych jeszcze bajtow wejscia:
    adres_wejscia = dst + unpacked + delta - stored   (zaokraglone w gore do parzystego)
Warunek bezpieczenstwa dla kazdego zapisywanego bajtu wyjscia o indeksie W (po zapisie wyjscie ma W+1 bajtow),
gdy dekoder zuzyl juz R bajtow wejscia:   adres_wejscia + R >= W + 1   (rowne dopuszczalne: literal czyta przed zapisem).
Stad  delta = max(0, stored - unpacked + max(0, max_W(W + 1 - R))) (dodatkowo start >= dst).  Pojemnosc bufora >= unpacked + delta + 2.

API:
    compress(data, salvador=None) -> bytes          (salvador -c; wynik sprawdzony dekoderem Pythona)
    decompress(packed) -> bytes
    analyze(packed) -> (unpacked_len, delta)
    pack(data, salvador=None, threshold=0.6) -> dict(codec, data, unpacked, delta, ratio)   regula wyboru kodeka (par. 2.5)
CLI:  python tools/zx0.py pack|unpack|info <wejscie> [<wyjscie>]
"""
from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RATIO_THRESHOLD = 0.6      # pakowac, gdy stored/unpacked < 0.6 (par. 2.5)


class Zx0Error(Exception):
    """Blad kompresji lub dekompresji ZX0."""


def _find_salvador() -> Path:
    env = os.environ.get("SALVADOR")
    if env:
        return Path(env)
    for ext in (".exe", ""):
        p = ROOT / ".toolchain" / "bin" / ("salvador" + ext)
        if p.is_file():
            return p
    import shutil
    w = shutil.which("salvador")
    if not w:
        raise Zx0Error("brak salvador (zmienna SALVADOR, .toolchain/bin albo PATH)")
    return Path(w)


def _decode(packed: bytes, trace: bool = False):
    """Dekoder: przeklad zx0.s (68000). Zwraca (wyjscie, max(W+1-R)) - drugi element tylko przy trace."""
    ip = 0
    out = bytearray()
    cur = 0
    mask = 0            # maska biezacego bajtu kolejki bitow (0 = pusta -> pobierz nowy bajt przy nastepnym bicie)
    worst = -(1 << 30)

    def bit() -> int:
        nonlocal ip, cur, mask
        if mask == 0:
            if ip >= len(packed):
                raise Zx0Error("dane spakowane urwane (odczyt poza koncem)")
            cur = packed[ip]
            ip += 1
            mask = 0x80
        b = 1 if cur & mask else 0
        mask >>= 1
        return b

    def note_write():
        nonlocal worst
        if trace:
            worst = max(worst, len(out) - ip)    # po zapisie: W+1 = len(out), R = ip

    def elias(v: int) -> int:
        while True:
            if bit():
                return v
            v = ((v << 1) | bit()) & 0xFFFFFFFF

    d2 = 0xFFFFFFFF                               # rep-offset = -1 (32-bit, jak w rejestrze)
    while True:
        # literaly: dlugosc elias od 1, kopia bajtow z wejscia
        n = elias(1)
        for _ in range(n):
            if ip >= len(packed):
                raise Zx0Error("dane spakowane urwane (literaly)")
            out.append(packed[ip])
            ip += 1
            note_write()
        newoff = bit()
        while True:
            if not newoff:
                n = elias(1)                      # rep-match: dlugosc elias od 1
                count = n
            else:
                d0 = elias(0xFFFFFFFE)            # bajt starszy offsetu (odwrocony): 32-bit jak d0
                d0 = (d0 & 0xFFFFFF00) | ((d0 + 1) & 0xFF)
                if (d0 & 0xFF) == 0:
                    return bytes(out), worst      # znacznik konca (EOD)
                d2w = ((d0 & 0xFFFF) << 8) & 0xFFFF
                if ip >= len(packed):
                    raise Zx0Error("dane spakowane urwane (offset)")
                d2w = (d2w & 0xFF00) | packed[ip]
                ip += 1
                d2 = 0xFFFF0000 | d2w
                carry = d2 & 1
                d2 = (d2 >> 1) | 0x80000000       # asr.l #1 (znak 1)
                if carry:
                    count = 2                     # bit dlugosci = 1: dlugosc 1 + 1
                else:
                    count = elias((1 << 1) | bit()) + 1   # elias_bt: pierwszy bit to bit DANYCH (kontrolny byl bit dlugosci = 0);
                                                      # +1: petla dbf wykonuje d0+1 razy
            off = (d2 & 0xFFFFFFFF) - (1 << 32)  # ujemne
            if -off > len(out):
                raise Zx0Error("odwolanie przed poczatek wyjscia")
            for _ in range(count):
                out.append(out[off + len(out)])
                note_write()
            if bit():
                newoff = 1
                continue
            break


def decompress(packed: bytes) -> bytes:
    return _decode(packed)[0]


def analyze(packed: bytes) -> tuple[int, int]:
    """Zwraca (rozmiar po rozpakowaniu, delta) dla dekompresji w miejscu."""
    out, worst = _decode(packed, trace=True)
    unpacked, stored = len(out), len(packed)
    # worst < 0 = zapas; start nie moze lezec przed buforem (start >= 0), wiec delta >= stored - unpacked
    return unpacked, max(0, stored - unpacked + max(worst, 0))


def compress(data: bytes, salvador: Path | str | None = None) -> bytes:
    """Pakuje salvadorem (V2, -c = kontrola po kompresji) i sprawdza wynik dekoderem Pythona."""
    if not data:
        raise Zx0Error("pusty plik")
    exe = str(salvador or _find_salvador())
    with tempfile.TemporaryDirectory() as td:
        src, dst = Path(td) / "in.bin", Path(td) / "out.zx0"
        src.write_bytes(data)
        r = subprocess.run([exe, "-c", str(src), str(dst)], capture_output=True, text=True)
        if r.returncode != 0 or not dst.is_file():
            raise Zx0Error("salvador zakonczony kodem %d: %s" % (r.returncode, (r.stdout + r.stderr).strip()))
        packed = dst.read_bytes()
    if decompress(packed) != data:
        raise Zx0Error("round-trip dekoderem referencyjnym nie zgadza sie")
    return packed


def pack(data: bytes, salvador: Path | str | None = None, threshold: float = RATIO_THRESHOLD) -> dict:
    """Regula wyboru kodeka: ZX0, gdy stored/unpacked < threshold (i oczywiscie stored < unpacked), inaczej raw."""
    packed = compress(data, salvador)
    if len(packed) / len(data) < threshold:
        unpacked, delta = analyze(packed)
        assert unpacked == len(data)
        return {"codec": 1, "data": packed, "unpacked": unpacked, "delta": delta, "ratio": len(packed) / len(data)}
    return {"codec": 0, "data": bytes(data), "unpacked": len(data), "delta": 0, "ratio": 1.0}


def main(argv: list[str] | None = None) -> int:
    a = list(sys.argv[1:] if argv is None else argv)
    if len(a) < 2 or a[0] not in ("pack", "unpack", "info"):
        print(__doc__)
        return 2
    try:
        if a[0] == "pack":
            res = pack(Path(a[1]).read_bytes())
            Path(a[2]).write_bytes(res["data"])
            print("%s: %d -> %d B (%.1f %%), kodek %s, delta %d" % (
                a[1], res["unpacked"], len(res["data"]), 100 * res["ratio"], "ZX0" if res["codec"] else "raw", res["delta"]))
        elif a[0] == "unpack":
            Path(a[2]).write_bytes(decompress(Path(a[1]).read_bytes()))
        else:
            u, d = analyze(Path(a[1]).read_bytes())
            print("unpacked %d B, delta %d" % (u, d))
    except Zx0Error as e:
        print("BLAD: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
