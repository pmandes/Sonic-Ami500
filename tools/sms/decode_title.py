"""Ekran tytulowy SMS: kafle tla, mapa nazw, paleta, sprite'y dloni Sonica, animacja i napis PRESS BUTTON.

Zrodla (dezasemblacja s1smsdisasm-gm, tylko referencja; adresy jako odnosniki):
  run_title_screen 00:1287: tlo ART_09_2000 (VRAM $0000, offset ROM $24000 + $2000), sprite'y ART_09_4B0A (VRAM $2000),
    mapa nazw ARTMAP_05_6000 (RLE unpack_art_tilemap_into_vram 00:0501, bc = $012E, atrybut 0), paleta PAL3_title_screen 00:13E1
    (32 B: 16 tla + 16 sprite'ow), muzyka $06;
  petla 00:12EA: licznik napisu tmp_08 0..99 (< $40: sprtext_show_press_button 00:1352, inaczej sprtext_hide 00:1362; napis to
    kafle wpisywane wprost do mapy nazw przez print_positioned_FF_string 00:05AF: bajt 0 = kolumna, bajt 1 = wiersz, dalej kafle do $FF),
    animacja dloni LUT_title_screen_sonic_hand_anim 00:1372 (wpisy: slowo mapy sprite'ow + czas; 22 x 8 ramek, 2 x 255, wpis z czasem 0 =
    koniec animacji = timeout 687 iteracji), mapy sprite'ow SPRTAB_title_screen_sonic_hand_1/_2 00:13BD / 00:13CF (3 wiersze x 6 B,
    kafel 8x16 albo $FE/$FF = brak; $FF na poczatku wiersza = koniec mapy), rysowane draw_sprite_string 00:350F w (x = $80, y = $18),
    wiersz ekranu = y + 1 (sprite'y SMS), przycisk 1 albo 2 (bit 5 g_inputs_player_1) konczy ekran.
Adaptacja extract_ekrany.py portu Atari (kod uzytkownika), tylko ekran tytulowy.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .decode_screens import unpack_tilemap
from .rom import Rom

ART_TITLE_BG = 0x24000 + 0x2000
ART_TITLE_SPR = 0x24000 + 0x4B0A
NT_TITLE = (0x14000 + 0x6000 - 0x4000, 0x012E, 0x00)
PAL_TITLE = 0x13E1
LUT_ANIM = 0x1372
SPRTAB_HAND = (0x13BD, 0x13CF)
SPRTEXT_SHOW = 0x1352
SPRTEXT_HIDE = 0x1362
HAND_X, HAND_Y = 0x0080, 0x0018
TITLE_TIMEOUT_ITERS = 687              # 22 * 8 + 2 * 255 + 1 (iteracja z wpisem czasu 0 konczy ekran)
TEXT_BLINK_PERIOD, TEXT_SHOW_LT = 100, 0x40


@dataclass
class Title:
    bg_tiles: np.ndarray                # uint8 [256, 8, 8] kafle tla (indeksy 0-15)
    spr_tiles: np.ndarray               # uint8 [N, 8, 8] kafle sprite'ow (indeksy 0-15; numer kafla = indeks)
    tile: np.ndarray                    # uint8 [24, 32] mapa nazw
    attr: np.ndarray                    # uint8 [24, 32]
    mask: np.ndarray                    # bool  [24, 32]
    pal: bytes                          # 32 B SMS
    hands: list                         # 2 x [3][6] numerow kafli (None = brak sprite'a)
    anim: list                          # [(numer mapy dloni 0/1, czas)] bez wpisu koncowego
    text_show: tuple                    # (kolumna, wiersz, [kafle])
    text_hide: tuple
    rle_len: int = 0
    rom_offset: int = 0


def _text(rom: Rom, addr: int) -> tuple:
    b = bytearray()
    a = addr + 2
    while rom.data[a] != 0xFF:
        b.append(rom.data[a])
        a += 1
    return rom.data[addr], rom.data[addr + 1], list(b)


def _hand(rom: Rom, addr: int) -> list:
    rows = []
    for r in range(3):
        row = list(rom.data[addr + 6 * r: addr + 6 * r + 6])
        if row[0] == 0xFF:
            break
        rows.append([None if t >= 0xFE else t for t in row])
    return rows


def decode_title(rom: Rom) -> Title:
    vdp = decode_hy_art(rom.data, ART_TITLE_BG)
    bg = np.zeros((256, 8, 8), np.uint8)
    k = min(256, len(vdp) // 32)
    bg[:k] = planar_to_idx(vdp, k)
    sv = decode_hy_art(rom.data, ART_TITLE_SPR)
    spr = planar_to_idx(sv, len(sv) // 32)
    off, ln, attr = NT_TITLE
    nt, at, wr, cells = unpack_tilemap(rom.data, off, ln, attr)
    if cells != 768:
        raise ValueError("mapa tytulu: %d komorek zamiast 768" % cells)
    hands = [_hand(rom, a) for a in SPRTAB_HAND]
    ptr = {SPRTAB_HAND[0]: 0, SPRTAB_HAND[1]: 1}
    anim, a = [], LUT_ANIM
    while True:
        p = rom.data[a] | rom.data[a + 1] << 8
        t = rom.data[a + 2]
        if t == 0:
            break
        anim.append((ptr[p], t))
        a += 3
    return Title(bg, spr, nt, at, wr, bytes(rom.data[PAL_TITLE:PAL_TITLE + 32]), hands, anim,
                 _text(rom, SPRTEXT_SHOW), _text(rom, SPRTEXT_HIDE), ln, off)


# ----------------------------------------------------------------------------------------------------------------
# model obrazu (wzorzec hosta, zgodny z Mesenem)
# ----------------------------------------------------------------------------------------------------------------
def base_image(t: Title, text: str = "show") -> np.ndarray:
    """Tlo 256x192 (indeksy 0-15) z mapy nazw; napis PRESS BUTTON wpisany jak print_positioned_FF_string (text = show | hide | none)."""
    tile = t.tile.copy()
    if text != "none":
        col, row, tl = t.text_show if text == "show" else t.text_hide
        for i, v in enumerate(tl):
            tile[row, col + i] = v
    img = np.zeros((192, 256), np.uint8)
    for r in range(24):
        for c in range(32):
            img[8 * r:8 * r + 8, 8 * c:8 * c + 8] = t.bg_tiles[int(tile[r, c])]
    return img


def hand_sprites(t: Title, which: int) -> list:
    """Sprite'y dloni jako lista (x, y_sat, kafel) w kolejnosci SAT (draw_sprite_string: wiersze, kolumny)."""
    out = []
    for r, row in enumerate(t.hands[which]):
        for c, tl in enumerate(row):
            if tl is not None:
                out.append((HAND_X + 8 * c, HAND_Y + 16 * r, tl))
    return out


def overlay_sprites(t: Title, img: np.ndarray, sprites: list) -> np.ndarray:
    """Nakladka sprite'ow 8x16 (kafel & $FE, Y + 1, pierwszy w SAT wygrywa, kolor 0 przezroczysty) -> indeksy 0-31."""
    out = img.astype(np.uint8).copy()
    done = np.zeros(img.shape, bool)
    for x, y, tl in sprites:
        sp = np.concatenate([t.spr_tiles[tl & 0xFE], t.spr_tiles[(tl & 0xFE) | 1]])
        for dy in range(16):
            yy = y + 1 + dy
            if not 0 <= yy < 192:
                continue
            for dx in range(8):
                xx = x + dx
                if 0 <= xx < 256 and not done[yy, xx] and sp[dy, dx]:
                    done[yy, xx] = True
                    out[yy, xx] = 16 + int(sp[dy, dx])
    return out


def iter_state(t: Title, n: int) -> tuple:
    """Stan petli tytulu w iteracji n (1..687): (licznik napisu tmp_08, mapa dloni 0/1 albo None gdy koniec animacji)."""
    c = 0
    for _ in range(n):
        c = c + 1
        if c >= TEXT_BLINK_PERIOD:
            c = 0
    left, idx, cur = 1, 0, None
    for _ in range(n):
        left -= 1
        if left == 0:
            if idx >= len(t.anim):                  # wpis z czasem 0: koniec animacji (timeout)
                return c, None
            cur, left = t.anim[idx]
            idx += 1
    return c, cur
