"""Mapa swiata SMS (ekran przed poziomem; mapa 1: poziomy 0-8, mapa 2: poziomy 9-17, E0-D): kafle tla i sprite'ow, dwie warstwy map nazw, paleta, napisy stref,
znaczniki aktow (migajace sprite'y) i cyfry zyc (issue #6).

Zrodla (dezasemblacja s1smsdisasm-gm, tylko referencja; adresy jako odnosniki):
  run_world_map 00:0C52: tlo ART_0C_0000 (VRAM $0000), sprite'y ART_09_526B (VRAM $2000), cyfry zyc ART_09_B92E (VRAM $3000 = kafle
    sprite'ow $80+), warstwy map nazw ARTMAP_05_627E (atrybut $10 = priorytet, bc = $0178) i ARTMAP_05_63F6 (atrybut $00, bc = $0145;
    bajt $FF = komorka pominieta, wiec warstwa B nadpisuje A tylko tam, gdzie ma kafel), paleta PAL3_world_map_0 00:0F0E (32 B:
    tlo 0-15, sprite'y 16-31), muzyka $07, napis strefy z LUT_level_titles 00:1209 (print_positioned_FF_string 00:05AF: bajt 0 =
    kolumna, bajt 1 = wiersz, dalej kafle do $FF; atrybut $10), petla 300 ramek (render_world_map_sprites 00:0E86: zycia jako
    draw_sprite_text w (x = $28, y = $A7), calc_lives_output: dwie cyfry, kafle $80 + 2 * cyfra; znacznik aktu z level_map_XX_chunks
    LUT_level_map_info 00:0F4E: wpisy {mapa sprite'ow.w, x.b, y.b, czas.b}, czas 0 = skok do listy; dla poziomow 2, 5, 8 bajt akcji
    mapy != 0 (Robotnik: akcje mapy, poza zakresem tego etapu).
  Kolejnosc sprite'ow w tablicy SAT: najpierw zycia, potem znacznik (pierwszy wygrywa; sprite'y w linii: maks. 8 - tu <= 7).
Mapa 2 (run_world_map 00:0CDC, poziomy 9-17 = LAB, SBZ, SKY): tlo ART_0C_1801 (VRAM $0000), sprite'y ART_09_5942 (VRAM $2000), cyfry zyc
  jak w mapie 1, warstwy map nazw ARTMAP_05_653B (bc = $0170, atrybut $10) i ARTMAP_05_66AB (bc = $0153, atrybut $00), paleta PAL3_world_map_1
  00:0F2E. LUT_level_titles i LUT_level_map_info indeksowane numerem poziomu (g_level) jak w mapie 1.
Model obrazu (render): kopia extract_ekrany.py portu Atari (kod uzytkownika) - sprite'y 8x16 (kafel & $FE, Y + 1), kolor 0 przezroczysty,
priorytet tla (atrybut $10) zaslania piksel sprite'a, gdy piksel tla != 0 (sprite i tak zajmuje piksel: nizszy sprite nie przebija).
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .decode_screens import unpack_tilemap
from .rom import Rom

ART_BG = 0x30000 + 0x0000                 # ART_0C_0000 -> VRAM $0000
ART_SPR = 0x24000 + 0x526B                # ART_09_526B -> VRAM $2000
ART_HUD = 0x24000 + 0xB92E                # ART_09_B92E -> VRAM $3000 (kafle sprite'ow $80+)
NT_LAYERS = [(0x14000 + 0x627E - 0x4000, 0x0178, 0x10),     # ARTMAP_05_627E (00:0CB2), atrybut $10 = priorytet
             (0x14000 + 0x63F6 - 0x4000, 0x0145, 0x00)]     # ARTMAP_05_63F6 (00:0CC3)
PAL_MAP = 0x0F0E                          # PAL3_world_map_0
LUT_LEVEL_MAP_INFO = 0x0F4E               # 3 B na poziom: slowo level_map_XX_chunks, bajt akcji mapy
LUT_LEVEL_TITLES = 0x1209                 # slowo na poziom: adres napisu strefy
LEVELS = range(0, 9)                      # mapa 1: poziomy 0-8
MAP2 = dict(art_bg=0x30000 + 0x1801,      # ART_0C_1801 (00:0CEB)
            art_spr=0x24000 + 0x5942,     # ART_09_5942 (00:0CF6)
            layers=[(0x14000 + 0x653B - 0x4000, 0x0170, 0x10),     # ARTMAP_05_653B (00:0D14)
                    (0x14000 + 0x66AB - 0x4000, 0x0153, 0x00)],    # ARTMAP_05_66AB (00:0D25)
            pal=0x0F2E,               # PAL3_world_map_1 (00:0D36)
            levels=range(9, 18))
MAP1 = dict(art_bg=ART_BG, art_spr=ART_SPR, layers=NT_LAYERS, pal=PAL_MAP, levels=LEVELS)
LIVES_X, LIVES_Y = 0x28, 0xA7             # render_world_map_sprites 00:0EC5
DIGIT_BASE = 0x80                         # kafel cyfry = $80 + 2 * cyfra
TITLE_ATTR = 0x10                         # napis strefy z priorytetem


@dataclass
class MapLevel:
    zone: int                             # indeks napisu strefy (patrz WorldMap.titles)
    action: int                           # bajt akcji mapy (0 = zwykly znacznik)
    marker: list | None                   # [(wiersze mapy sprite'ow [[kafel|None]*6]*n, x, y, czas)] albo None (akcje mapy: poza zakresem)


@dataclass
class WorldMap:
    bg_tiles: np.ndarray                  # uint8 [256, 8, 8] kafle tla (0-15)
    spr_tiles: np.ndarray                 # uint8 [256, 8, 8]: 0-127 sprite'y mapy, 128-191 cyfry
    tile: np.ndarray                      # uint8 [24, 32] polaczone warstwy
    attr: np.ndarray                      # uint8 [24, 32] atrybut komorki (0 / $10)
    pal: bytes                            # 32 B SMS (--BBGGRR)
    titles: list = field(default_factory=list)   # [(kolumna, wiersz, [kafle])] - rozne napisy stref
    levels: list = field(default_factory=list)   # [MapLevel] dla poziomow LEVELS


def _sprite_rows(d: bytes, addr: int) -> list:
    """Mapa sprite'ow draw_sprite_string 00:350F: do 3 wierszy po 6 B, $FF na poczatku wiersza konczy mape, $FE/$FF w kolumnie = brak."""
    rows = []
    for r in range(3):
        row = list(d[addr + 6 * r: addr + 6 * r + 6])
        if row[0] == 0xFF:
            break
        rows.append([None if t >= 0xFE else t for t in row])
    return rows


def _marker(d: bytes, lv: int) -> list:
    """Lista znacznika poziomu: wpisy {mapa, x, y, czas}; czas 0 = skok (musi wracac na poczatek listy)."""
    start = struct.unpack_from("<H", d, LUT_LEVEL_MAP_INFO + 3 * lv)[0]
    p, out = start, []
    while True:
        m, x, y, t = struct.unpack_from("<HBBB", d, p)
        if t == 0:
            if m != start:
                raise ValueError("poziom %d: skok znacznika nie na poczatek listy" % lv)
            return out
        out.append((_sprite_rows(d, m), x, y, t))
        p += 5


def decode_map(rom: Rom, which: int = 1) -> WorldMap:
    """which = 1: mapa 1 (poziomy 0-8), 2: mapa 2 (poziomy 9-17); WorldMap.levels indeksowane (g_level - pierwszy poziom mapy)."""
    cfg = MAP1 if which == 1 else MAP2
    d = rom.data
    vdp = decode_hy_art(d, cfg["art_bg"])
    bg = np.zeros((256, 8, 8), np.uint8)
    k = min(256, len(vdp) // 32)
    bg[:k] = planar_to_idx(vdp, k)
    spr = np.zeros((256, 8, 8), np.uint8)
    sv = decode_hy_art(d, cfg["art_spr"])
    k = min(128, len(sv) // 32)
    spr[:k] = planar_to_idx(sv, k)
    hv = decode_hy_art(d, ART_HUD)
    k = min(64, len(hv) // 32)
    spr[128:128 + k] = planar_to_idx(hv, k)
    tile = np.zeros((24, 32), np.uint8)
    attr = np.zeros((24, 32), np.uint8)
    for off, ln, at in cfg["layers"]:            # warstwa A potem B: B nadpisuje komorki, ktore zapisuje ($FF = pominiete)
        nt, a, wr, cells = unpack_tilemap(d, off, ln, at)
        if cells != 768:
            raise ValueError("mapa swiata: %d komorek zamiast 768" % cells)
        tile = np.where(wr, nt, tile).astype(np.uint8)
        attr = np.where(wr, a, attr).astype(np.uint8)
    titles, levels = [], []
    for lv in cfg["levels"]:
        a = struct.unpack_from("<H", d, LUT_LEVEL_TITLES + 2 * lv)[0]
        s, i = [], a + 2
        while d[i] != 0xFF:
            s.append(d[i])
            i += 1
        t = (d[a], d[a + 1], s)
        if t not in titles:
            titles.append(t)
        act = d[LUT_LEVEL_MAP_INFO + 3 * lv + 2]
        levels.append(MapLevel(titles.index(t), act, _marker(d, lv) if act == 0 else None))
    return WorldMap(bg, spr, tile, attr, bytes(d[cfg["pal"]:cfg["pal"] + 32]), titles, levels)


# ----------------------------------------------------------------------------------------------------------------
# model obrazu (wzorzec hosta, zgodny z Mesenem)
# ----------------------------------------------------------------------------------------------------------------
def lives_sprites(lives: int) -> list:
    """Zycia: dwie cyfry (kafle $80 + 2 * cyfra) od (x, y) = (LIVES_X, LIVES_Y): lista (x, y, kafel) w kolejnosci SAT."""
    lives = max(0, min(99, lives))
    return [(LIVES_X, LIVES_Y, DIGIT_BASE + 2 * (lives // 10)), (LIVES_X + 8, LIVES_Y, DIGIT_BASE + 2 * (lives % 10))]


def marker_sprites(rows: list, x: int, y: int) -> list:
    """draw_sprite_string: lista (x, y, kafel) wierszami; wiersz r w y + 16 * r, kolumna c w x + 8 * c."""
    return [(x + 8 * c, y + 16 * r, t) for r, row in enumerate(rows) for c, t in enumerate(row) if t is not None]


def render(wm: WorldMap, title: tuple | None, sprites: list) -> np.ndarray:
    """Obraz 192x256 indeksow 0-31 (tlo 0-15, sprite'y 16 + kolor): tlo z mapy nazw (+ napis strefy title = (kolumna, wiersz, kafle)
    z atrybutem $10), sprite'y z priorytetem tla. Kolumna 0-7 jak reszta (maskowanie lewej kolumny robi porownanie)."""
    tile, attr = wm.tile.copy(), wm.attr.copy()
    if title is not None:
        col, row, tl = title
        for i, v in enumerate(tl):
            tile[row, col + i] = v
            attr[row, col + i] = TITLE_ATTR
    pix = np.zeros((192, 256), np.uint8)
    prio = np.zeros((192, 256), bool)
    for r in range(24):
        for c in range(32):
            pix[8 * r:8 * r + 8, 8 * c:8 * c + 8] = wm.bg_tiles[int(tile[r, c])]
            prio[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bool(attr[r, c] & 0x10)
    img = pix.copy()
    done = np.zeros((192, 256), bool)
    for (x, y, t) in sprites:
        top = (y + 1) & 0xFF
        sp = np.concatenate([wm.spr_tiles[t & 0xFE], wm.spr_tiles[(t & 0xFE) | 1]])
        for dy in range(16):
            yy = (top + dy) & 0xFF
            if yy >= 192:
                continue
            for dx in range(8):
                xx = x + dx
                if xx >= 256 or done[yy, xx]:
                    continue
                p = sp[dy, dx]
                if p == 0:
                    continue
                done[yy, xx] = True
                if prio[yy, xx] and pix[yy, xx] != 0:
                    continue
                img[yy, xx] = 16 + int(p)
    return img
