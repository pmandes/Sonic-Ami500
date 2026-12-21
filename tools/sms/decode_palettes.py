"""Palety SMS: startowa (tlo 16 + sprite'y 16), cykl palety tla, paleta tabliczki, palety ekranow.

Kolor SMS = 1 bajt --BBGGRR (2 bity na skladowa) -> RGB 8 bit = x * 85. Indeksy 0-15 tlo, 16-31 sprite'y.
  - 01:627C LUT_base_PAL3s: 8 slow (wskazniki na 32 B); GHZ: naglowek +$1A = 0 -> $629E, kolor 0 tla = $38 (blekit nieba);
  - 01:628C LUT_PAL1_cycles: 9 wskaznikow na palety cykliczne tla (krok = 16 B, GHZ 3 kroki, ten sam indeks co naglowek
    +$1D); update_palette_cycle 00:23C9 co `cycle_speed` ramek (GHZ 10) wpisuje kolejny krok do palety tla;
    rotuja wpisy 10-12 (polysk wody);
  - 01:626C PAL2_signpost: 16 B, paleta sprite'ow podmieniana przez tabliczke;
  - ekrany: 00:14FC PAL3_game_over (32 B), 00:1B8D PAL3_score_tally (32 B).
Adaptacja sms_rgb i wskaznikow palet z narzedzi portu Atari.
"""
from __future__ import annotations

import numpy as np

from .rom import Rom

PAL3_PTRS = 0x627C
PALCYC_PTRS = 0x628C
N_PALCYC = 9
SIGN_PAL = 0x626C
PAL_GAME_OVER = 0x14FC
PAL_SCORE_TALLY = 0x1B8D


def sms_rgb(v: int) -> tuple[int, int, int]:
    """Kolor SMS --BBGGRR -> RGB 8 bit."""
    return ((v & 3) * 85, ((v >> 2) & 3) * 85, ((v >> 4) & 3) * 85)


def pal_to_rgb(pal: bytes) -> np.ndarray:
    """Palete SMS (bajty) -> uint8 [n, 3]."""
    return np.array([sms_rgb(v) for v in pal], np.uint8)


def decode_palettes(rom: Rom, pal_idx: int, cycle_index: int, cycle_count: int) -> dict:
    """Wszystkie palety modelu poziomu i ekranow jako surowe bajty SMS (+ adresy)."""
    start_addr = rom.words(PAL3_PTRS, 8)[pal_idx]
    cyc_addr = rom.words(PALCYC_PTRS, N_PALCYC)[cycle_index]
    return {
        "start_addr": start_addr, "start": rom.read(start_addr, 32),
        "cycle_addr": cyc_addr, "cycle": [rom.read(cyc_addr + 16 * i, 16) for i in range(cycle_count)],
        "sign_addr": SIGN_PAL, "sign": rom.read(SIGN_PAL, 16),
        "game_over_addr": PAL_GAME_OVER, "game_over": rom.read(PAL_GAME_OVER, 32),
        "score_addr": PAL_SCORE_TALLY, "score": rom.read(PAL_SCORE_TALLY, 32),
    }


def cycle_changed_entries(start: bytes, cycle: list[bytes]) -> list[int]:
    """Wpisy palety tla zmieniane przez kroki cyklu (wzgledem palety startowej i miedzy krokami)."""
    seq = [start[:16]] + list(cycle)
    return [i for i in range(16) if len({s[i] for s in seq}) > 1]
