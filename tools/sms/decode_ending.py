"""Zakonczenie gry (E8): grafika, mapy nazw, palety, sprite'y napisow i nakladki wyniku koncowego z ROM-u SMS.

Zrodla (dezasemblacja run_ending_and_credits 00:258B-00:2715, handle_final_score_screen 00:172F, draw_credits_sprite 00:275A):
  obraz konca     kafle ART_0C_0000 (ROM $30000, HY, 256 kafli), mapa nazw ARTMAP_05_6830 (377 B RLE), po bieli ARTMAP_05_69A9 (325 B), paleta PAL3_ending_tally 00:2828
  napisy          kafle tla ART_0C_1801 (ROM $31801, 256 kafli), kafle sprite'ow ART_09_4B0A (ROM $28B0A, 128 kafli = 64 pary 8x16), mapa ARTMAP_05_6C61 (393 B),
                  paleta PAL3_credits 00:2AD6, skrypt 00:2905 (465 B), 4 animacje sprite'ow 00:2848-00:2904 (wpisy [czas, adres mapy LE], czas $FF = skok)
  wynik koncowy   nakladki (ciagi FF: x, y, kafle, $FF) w kaflach ART_0C_0000: naglowki 00:1907 / 191C / 1931, ramki 00:1946 / 1953 / 1960 / 196D,
                  CHAOS EMERALD 00:197E, SONIC LEFT 00:198E, SPECIAL BONUS 00:199E, usuniecie "x" 00:197A
  szmaragd        ikona monitora numer 5 (decode_objects.decode_icons), kafle $5C (lewa kolumna) i $5E (prawa), kolory sprite'ow 16 + indeks
  obrot           LUT 00:241D: 61 kroków x 3 pary (dx, dy), pozycje (x, y) = (70 + dx, 60 + dy) i (70 - dx, 60 - dy) (bajtowo)
Mapa nazw ekranu 32 x 24 komorek (rzedy 24-27 nie sa widoczne). Mapy sprite'ow napisow (draw_sprite_string): x, y, potem wiersze po 6 kafli
(8x16, $FF = brak, $FE = pominiety), wiersz zaczynajacy sie od $FF konczy mape.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .decode_objects import decode_icons
from .decode_screens import unpack_tilemap
from .rom import Rom, phys

ART_END = 0x30000                        # ART_0C_0000
ART_CRED_BG = 0x30000 + 0x1801           # ART_0C_1801
ART_CRED_SPR = 0x24000 + 0x4B0A          # ART_09_4B0A
NT_END = (phys(5, 0x6830), 0x179)
NT_END_B = (phys(5, 0x69A9), 0x145)
NT_CRED = (phys(5, 0x6C61), 0x189)
PAL_END = 0x2828
PAL_CRED = 0x2AD6
SCRIPT = 0x2905
SCRIPT_LEN = 465
SPIN = 0x241D
SPIN_STEPS = 61
CRED_SPRITES = (0x2848, 0x2857, 0x2869, 0x2872)
EMERALD_ICON = 5
# nakladki wyniku koncowego wg etapu (rs_end_stage): druk wykonuje sie raz przy wejsciu w etap (kumulatywnie, 00:1785-00:17B2, 00:17E8, 00:181D-00:1826)
STRINGS = {
    1: (0x1907, 0x191C, 0x1931, 0x1946, 0x1953, 0x1960, 0x196D, 0x197E),
    2: (0x198E,),
    3: (0x199E, 0x197A),
}


@dataclass
class End:
    tiles_end: np.ndarray                  # [256, 8, 8] kafle tla obrazu konca (0-15)
    tiles_cred: np.ndarray                 # [256, 8, 8] kafle tla napisow
    tiles_spr: np.ndarray                  # [128, 8, 8] kafle sprite'ow napisow (pary 8x16 = kafel n, n+1)
    map_end: np.ndarray                    # [24, 32] numery kafli
    map_end_b: np.ndarray
    map_cred: np.ndarray
    pal_end: bytes                         # 32 B SMS
    pal_cred: bytes
    script: bytes                          # 465 B skryptu napisow
    spin: np.ndarray                       # [61, 3, 2] (dx, dy) bajtowo
    emerald: np.ndarray                    # [16, 16] indeksy 0-15 (0 = przezroczysty)
    strings: dict[int, list[tuple[int, int, bytes]]]   # etap -> [(kolumna, wiersz, kafle)]
    cred_anims: list[list[tuple[int, int]]] = field(default_factory=list)   # 4 animacje: [(czas, adres mapy)] bez skokow ($FF zwija petle)
    cred_maps: dict[int, tuple[int, int, list[list[int]]]] = field(default_factory=dict)   # adres SMS -> (x, y, wiersze po 6 kafli)
    synthetic: bool = False


def _tiles(rom: Rom, off: int, n: int) -> np.ndarray:
    """Pierwsze n kafli grafiki HY spod offsetu w pliku (reszta zerami)."""
    vdp = decode_hy_art(rom.data, off)
    out = np.zeros((n, 8, 8), np.uint8)
    k = min(n, len(vdp) // 32)
    out[:k] = planar_to_idx(vdp, k)
    return out


def read_map(d: bytes, a: int) -> tuple[int, int, list[list[int]]]:
    """Mapa sprite'ow napisow pod adresem a (bank 0): x, y, wiersze po 6 kafli, koniec = wiersz zaczynajacy sie od $FF."""
    x, y = d[a], d[a + 1]
    rows = []
    p = a + 2
    while d[p] != 0xFF:
        rows.append(list(d[p:p + 6]))
        p += 6
    return x, y, rows


def read_anim(d: bytes, a: int) -> list[tuple[int, int]]:
    """Animacja sprite'a napisow: [(czas, adres mapy)] az do skoku ($FF, adres LE) - wpisy za skokiem sa osiagalne tylko petla."""
    out: list[tuple[int, int]] = []
    seen: set[int] = set()
    while a not in seen:
        seen.add(a)
        if d[a] == 0xFF:
            a = d[a + 1] | d[a + 2] << 8
            continue
        out.append((d[a], d[a + 1] | d[a + 2] << 8))
        a += 3
    return out


def read_ffstr(d: bytes, a: int) -> tuple[int, int, bytes]:
    """Ciag FF druku (print_positioned_FF_string 00:05AF): kolumna, wiersz, kafle do $FF."""
    p = a + 2
    q = p
    while d[q] != 0xFF:
        q += 1
    return d[a], d[a + 1], bytes(d[p:q])


def decode_ending(rom: Rom) -> End:
    d = rom.data
    maps = []
    for off, ln in (NT_END, NT_END_B, NT_CRED):
        nt, _at, _wr, cells = unpack_tilemap(d, off, ln, 0)
        if cells != 768:
            raise ValueError("mapa napisow/konca $%X: %d komorek zamiast 768" % (off, cells))
        maps.append(nt)
    anims = [read_anim(d, a) for a in CRED_SPRITES]
    cmaps = {}
    for an in anims:
        for _t, m in an:
            cmaps[m] = read_map(d, m)
    strs = {st: [read_ffstr(d, a) for a in addrs] for st, addrs in STRINGS.items()}
    return End(_tiles(rom, ART_END, 256), _tiles(rom, ART_CRED_BG, 256), _tiles(rom, ART_CRED_SPR, 128), maps[0], maps[1], maps[2],
               bytes(d[PAL_END:PAL_END + 32]), bytes(d[PAL_CRED:PAL_CRED + 32]), bytes(d[SCRIPT:SCRIPT + SCRIPT_LEN]),
               np.frombuffer(d[SPIN:SPIN + SPIN_STEPS * 6], np.uint8).reshape(SPIN_STEPS, 3, 2).copy(),
               decode_icons(rom)[EMERALD_ICON], strs, anims, cmaps)


def synthetic_ending() -> End:
    """Syntetyczne dane (fixture, bez ROM-u): tylko ksztalt struktury, by krok 20 zlozyl pliki zasobow."""
    yy, xx = np.mgrid[0:8, 0:8]
    tiles = np.zeros((3, 256, 8, 8), np.uint8)
    for k in range(3):
        for t in range(256):
            tiles[k, t] = ((xx * 3 + yy * 5 + t * 7 + k) % 16) * (((t + k) % 3) != 0)
    spr = tiles[2][:128].copy()
    maps = [np.fromfunction(lambda r, c, k=k: (r * 32 + c + k * 5) % 240, (24, 32), dtype=int).astype(np.uint8) for k in range(3)]
    pal = bytes((i * 3) & 0x3F for i in range(32))
    script = bytes([0x14, 0x03, 0x01, 0x02, 0x03, 0xFC, 0x01, 0xFD, 0x10, 0x00, 0xFF]) + bytes(SCRIPT_LEN - 11)
    spin = np.zeros((SPIN_STEPS, 3, 2), np.uint8)
    for i in range(SPIN_STEPS):
        for k in range(3):
            spin[i, k] = (i + k * 3, (i * 2 + k) & 0x3F)
    em = np.where(((xx.repeat(2, 0)[:16, :8].repeat(2, 1))[:16, :16] + np.arange(16)[:, None]) % 5 > 1, 3, 0).astype(np.uint8)
    cm = {0x289F: (0x40, 0x48, [[0x0A, 0x0C, 0xFF, 0xFF, 0xFF, 0xFF]])}
    strs = {1: [(7, 9, bytes([0xDA, 0xDB, 0xDC]))], 2: [(12, 12, bytes([0xEA, 0xEB]))], 3: [(8, 14, bytes([0xFB, 0xFC]))]}
    return End(tiles[0], tiles[1], spr, maps[0], maps[1], maps[2], pal, pal, script, spin, em, strs, [[(10, 0x289F)]], cm, True)
