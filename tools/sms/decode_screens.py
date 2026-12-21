"""Ekrany wyniku aktu i game over: kafle tla 8x8, mapy nazw 32x24 (kafel + atrybut), palety.

Grafika tla ekranow wyniku i game over: ART_09_351F (HY, 256 kafli, ROM $2751F, wspolna dla obu ekranow).
Mapy: RLE unpack_art_tilemap_into_vram (00:0501) - bajt rozny od poprzedniego = kafel, bajt rowny poprzedniemu =
znacznik serii (nastepny bajt = liczba dodatkowych kopii, 0 = 256), $FF = komorka pominieta (tez w serii); wynik 32 x 24
komorek, atrybut = stala dla mapy (0 albo $10 = priorytet). Dlugosci RLE z rejestru bc w kodzie:
  wynik aktu ARTMAP_05_612E (ROM $1612E, 187 B, 00:1593), wynik etapu specjalnego ARTMAP_05_61E9 (ROM $161E9, 149 B),
  game over ARTMAP_05_67FE (ROM $167FE, 50 B, 00:1424).
Cyfry i napisy wyniku to sprite'y (kafle $80+2n z ART_09_B92E, pozycje jak draw_sprite_text) - po stronie rdzenia
(rs_main, kind 2) i platformy; tlo statyczne jest tu.
Adaptacja extract_ekrany.py portu Atari (tylko ekrany wyniku i game over).
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .rom import Rom

ART_SCORE_BG = 0x24000 + 0x351F
# (offset ROM, dlugosc RLE, atrybut)
NT_SCORE = (0x14000 + 0x612E - 0x4000, 0x00BB, 0x00)
NT_SCORE_SP = (0x14000 + 0x61E9 - 0x4000, 0x0095, 0x00)
NT_GAME_OVER = (0x14000 + 0x67FE - 0x4000, 0x0032, 0x00)
CELLS = 32 * 24


@dataclass
class Screen:
    name: str
    rom_offset: int
    rle_len: int
    cells: int            # liczba zdekodowanych komorek (zapisanych i pominietych)
    tile: np.ndarray      # uint8 [24, 32] numer kafla (0 w komorkach pominietych)
    attr: np.ndarray      # uint8 [24, 32] atrybut (0 albo $10)
    mask: np.ndarray      # bool [24, 32] komorka zapisana (nie pominieta)


def unpack_tilemap(data: bytes, off: int, size: int, attr: int):
    """Rozpakowanie mapy RLE ekranu (opis w docstringu modulu). Zwraca (kafle, atrybuty, maska, liczba komorek)."""
    nt = [0] * 4096
    at = [0] * 4096
    wr = [False] * 4096
    i, end, cell = off, off + size, 0
    prev = (~data[i]) & 0xFF
    while i < end:
        v = data[i]
        if v != prev:                         # kafel literalny
            if v != 0xFF:
                nt[cell], at[cell], wr[cell] = v, attr, True
            cell += 1
            prev = v
            i += 1
            continue
        i += 1                                # znacznik serii (v == prev)
        if i >= end:
            break
        n = data[i] or 256
        for _ in range(n):
            if v != 0xFF:
                nt[cell], at[cell], wr[cell] = v, attr, True
            cell += 1
        i += 1
        if i < end:
            prev = (~data[i]) & 0xFF
    f = lambda a, dt: np.array(a[:CELLS], dt).reshape(24, 32)
    return f(nt, np.uint8), f(at, np.uint8), f(wr, bool), cell


def decode_screens(rom: Rom) -> dict:
    """Ekrany wyniku i game over + wspolne kafle tla [256, 8, 8]."""
    vdp = decode_hy_art(rom.data, ART_SCORE_BG)
    bg = np.zeros((256, 8, 8), np.uint8)
    k = min(256, len(vdp) // 32)
    bg[:k] = planar_to_idx(vdp, k)
    screens = {}
    for name, (off, ln, attr) in (("score", NT_SCORE), ("score_special", NT_SCORE_SP), ("game_over", NT_GAME_OVER)):
        nt, at, wr, cells = unpack_tilemap(rom.data, off, ln, attr)
        if cells != CELLS:
            raise ValueError(f"mapa ekranu {name}: {cells} komorek zamiast {CELLS}")
        screens[name] = Screen(name, off, ln, cells, nt, at, wr)
    return {"bg_tiles": bg, "screens": screens, "bg_art_off": ART_SCORE_BG}


def render_screen(bg_tiles: np.ndarray, s: Screen, palette_rgb: np.ndarray) -> np.ndarray:
    """Podglad tla ekranu [192, 256, 3] (bez sprite'ow) - tylko kontrola wzrokowa; atrybut priorytetu pomijany."""
    img = np.zeros((192, 256), np.uint8)
    for r in range(24):
        for c in range(32):
            img[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bg_tiles[s.tile[r, c]]
    return palette_rgb[img]
