"""Palety: SMS --BBGGRR -> Amiga $0RGB (12 bit), tablica sms2ami, krzywa wygaszania (plan-platforma par. 4.2)."""
from __future__ import annotations

import struct

import numpy as np

# Skladowa 2-bitowa SMS (0..3) -> 4-bitowa Amigi: c * 5 = 0, 5, 10, 15 (rowno rozlozone).
COMP = (0, 5, 10, 15)


def sms_to_ami(b: int) -> int:
    """Bajt koloru SMS (--BBGGRR; bity 6-7 ignorowane) -> slowo Amigi $0RGB."""
    r, g, bl = b & 3, (b >> 2) & 3, (b >> 4) & 3
    return (COMP[r] << 8) | (COMP[g] << 4) | COMP[bl]


def sms2ami_table() -> list[int]:
    """Tablica 64 slow: sms2ami[b] dla b = 0..63."""
    return [sms_to_ami(b) for b in range(64)]


def fade_table() -> list[list[int]]:
    """Krzywa wygaszania 16-stopniowa dla przejsc platformy: comp(c, L) = (c*5*L + 7) / 15, c = 0..3, L = 0..15.
    Wiersz L = 4 bajty (wartosci skladowej 0..15 dla c = 0..3) -> tablica 16 x 4 B, w asm bez mulu."""
    return [[(c * 5 * lv + 7) // 15 for c in range(4)] for lv in range(16)]


def ami_palette(pal32: list[int] | bytes) -> list[int]:
    """32 bajty SMS -> 32 slowa Amigi (tlo 0-15, sprite'y 16-31 = COLOR00-31)."""
    return [sms_to_ami(b) for b in pal32]


def ami_to_rgb(w: int) -> tuple[int, int, int]:
    """Slowo $0RGB -> RGB 8 bit (n * 17) do podgladow PNG."""
    return (((w >> 8) & 15) * 17, ((w >> 4) & 15) * 17, (w & 15) * 17)


def palette_rgb(pal32: list[int] | bytes) -> np.ndarray:
    """Tablica [32, 3] uint8 do podgladow, liczona przez sms2ami (nie z RGB SMS: tak widac to na Amidze)."""
    return np.array([ami_to_rgb(w) for w in ami_palette(pal32)], np.uint8)


def sms2ami_bytes() -> bytes:
    return struct.pack(">64H", *sms2ami_table())


def fade_bytes() -> bytes:
    return bytes(v for row in fade_table() for v in row)


def pal_ami_bytes(pal32: list[int] | bytes) -> bytes:
    return struct.pack(">32H", *ami_palette(pal32))
