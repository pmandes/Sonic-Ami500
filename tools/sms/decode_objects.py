"""Dane obiektow GHZ1: zakresy danych (OBJ_SPANS), katalog map sprite'ow, ikony monitorow, grafika sprite'ow i tabliczki.

Mapa sprite'ow (draw_sprite_string 00:350F): do 3 wierszy po 6 bajtow (= 18 B), wiersz = 6 kafli sprite'ow 8x16 co 8 px,
wiersze co 16 px; bajt = kafel parzysty (sprite 8x16 = kafle n, n+1), $FE/$FF w wierszu = brak sprite'a w kolumnie,
$FF na poczatku wiersza konczy mape (w tym przypadku gra czyta tylko ten jeden bajt). Katalog normalizuje kazda mape do
18 B: bajty faktycznie czytane przez gre, reszta dopelniona $FF (znacznik konca).

Zrodla adresow map: sekwencje animacji (do_framed_animation 01:7C41: pary (klatka, czas) do $FF, mapa = baza + klatka*18),
mapy stale (monitor, platforma, szmaragd), tabliczka (sekwencje signpost_anim_*, klatka na tick do $FF, mapa =
SPRITEMAP_signpost 01:61DC + klatka*18), rozsypane pierscienie (PTRTAB_thrown_ring_spriteptrs_and_sonicarts 01:7C17),
mapy Sonica 01:591D (decode_sonic).
Adaptacja OBJ_SPANS, bounds_unique, objart_bank i dekodera map z narzedzi portu Atari (bez pakowania bankow Atari).
"""
from __future__ import annotations

import struct
from dataclasses import dataclass

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .decode_sonic import SONIC_MAPS
from .rom import Rom

# --- zakresy DANYCH obiektow GHZ1 w banku 1 (adres SMS, dlugosc, opis); kod Z80 nie jest kopiowany ---
OBJ_SPANS = [
    (0x5BBF, 0x5BD9 - 0x5BBF, "SPRITEMAP_monitor_noise, SPRITEMAP_monitor_unnoisy_surrounds"),
    (0x5F10, 0x5F17 - 0x5F10, "SPRITEMAP_monitor_image (szmaragd $06)"),
    (0x6157, 0x627C - 0x6157, "tabliczka $07: signpost_anim_* (6), SPRITEMAP_signpost, PAL2_signpost (01:626C)"),
    (0x66C5, 0x673C - 0x66C5, "Crabmeat $08: sekwencja stanow, wskazniki animacji, animacje, SPRITEMAP_crabmeat_frames"),
    (0x682F, 0x693F - 0x682F, "wahadlo $09: LUT_swing_xy_table; SPRITEMAP_platform_GHZ/JUN/BRI ($09, $0B, $0F)"),
    (0x69B7, 0x69E9 - 0x69B7, "eksplozja $0A: LUT_explosion_state_sequence, SPRITEMAP_explosion_frames"),
    (0x6B70, 0x6B74 - 0x6B70, "kula ognia $0D: LUT_fireball_main, LUT_fireball_BRI3_LAB3 (kafle)"),
    (0x6CD7, 0x6D65 - 0x6CD7, "Buzz Bomber $0E: sekwencja stanow, wskazniki animacji, animacje, SPRITEMAP_buzz_bomber_frames"),
    (0x6E96, 0x6F08 - 0x6E96, "Motobug $10: sekwencja stanow, wskazniki animacji, animacje, SPRITEMAP_motobug_frames"),
    (0x7B5D, 0x7B95 - 0x7B5D, "kwiaty $50: dane lat kafli (01:7B5D, 01:7B85)"),
    (0x7C17, 0x7C41 - 0x7C17, "rozsypane pierscienie $55: PTRTAB_thrown_ring_spriteptrs_and_sonicarts, SPRITEMAP_thrown_ring_*"),
]
OBJ_BOUNDS = 0x2BA2         # 00:2BA2 LUT_object_offscreen_activation_bounds: 86 typow x 8 B (slowa L, R, T, B)
OBJ_FUNCS = 0x2AF6          # 00:2AF6 LUT_object_functions (86 slow)
OBJ_TYPES = 86
MONART = 0x15180            # 05:5180 ikony monitorow: 8 x 128 B (4 kafle 4 bpp: $5C $5D lewa kolumna, $5E $5F prawa)
MONART_N = 8
SIGNPOST_ART = 0x28294      # ART_09_4294 (HY): grafika tabliczki pod kafle sprite'ow $00-$7F
SPR_COMMON_ART = 0x24000 + 0xB92E   # ART_09_B92E (HY, 64 kafle) pod kafle sprite'ow $80+ (HUD, iskra, nozki sprezyny)
SIGNPOST_PAL = 0x626C
SIGN_MAP_BASE = 0x61DC      # SPRITEMAP_signpost
THROWN_RINGS = 0x7C17       # PTRTAB_thrown_ring_spriteptrs_and_sonicarts (6 x 3 B: mapa lo, hi, klatka grafiki Sonica)
MAP_LEN = 18
THROWN_RING_SONIC_DIR = 1   # 1 = grafika w lewo ($7000 + klatka*$120 = sonic_l)

TYPE_NAMES = {0x01: "monitor pierscieni", 0x02: "monitor szybkosci", 0x03: "monitor zycia", 0x04: "monitor ?",
              0x05: "monitor tarczy", 0x06: "monitor szmaragdu", 0x07: "tabliczka", 0x08: "Crabmeat",
              0x09: "wahadlo", 0x0A: "eksplozja", 0x0B: "platforma", 0x0D: "kula ognia", 0x0E: "Buzz Bomber",
              0x0F: "platforma opadajaca", 0x10: "Motobug", 0x50: "kwiat", 0x51: "monitor", 0x55: "rozsypane pierscienie"}

# sekwencje animacji: nazwa -> (baza map, (adres tablicy wskaznikow sekwencji, liczba), [sekwencje pojedyncze], typy)
ANIMATIONS = {
    "crabmeat": (0x66F9, (0x66E0, 5), [], [0x08]),
    "buzz_bomber": (0x6CF9, (0x6CE2, 4), [], [0x0E]),
    "motobug": (0x6ECB, (0x6EB1, 5), [], [0x10]),
    "explosion": (0x69BE, None, [0x69B7], [0x0A]),
}
SIGN_SEQUENCES = (0x6157, 0x6171, 0x6174, 0x618E, 0x61A8, 0x61C2)
# mapy stale: adres -> (nazwa grupy, typy obiektow, strefa)
FIXED_MAPS = {
    0x5BBF: ("monitor_noise", [0x01, 0x02, 0x03, 0x04, 0x05, 0x51, 0x52], "GHZ"),
    0x5BCC: ("monitor_unnoisy", [0x01, 0x02, 0x03, 0x04, 0x05, 0x51, 0x52], "GHZ"),
    0x5F10: ("monitor_emerald", [0x06], "GHZ"),
    0x6911: ("platform_ghz", [0x09, 0x0B, 0x0F], "GHZ"),
    0x6923: ("platform_jun", [0x09, 0x0B, 0x0F], "JUN"),
    0x6931: ("platform_bri", [0x09, 0x0B, 0x0F], "BRI"),
}


@dataclass
class MapEntry:
    addr: int
    data: bytes          # 18 B znormalizowane ($FF po bajtach czytanych przez gre)
    used: int            # bajty faktycznie czytane przez draw_sprite_string
    rows: int            # liczba wierszy mapy przed znacznikiem konca (0-3; wiersz zaczynajacy sie od $FE tez sie liczy)
    group: str
    types: list[int]
    art_set: int         # 0 = grafika strefy ($00-$7F), 1 = grafika tabliczki
    zone: str


def map_used_bytes(rom: Rom, addr: int) -> int:
    """Liczba bajtow mapy czytanych przez draw_sprite_string: wiersze po 6 B do wiersza zaczynajacego sie od $FF
    (z nim czytany jest jeden bajt) albo 3 wiersze."""
    for r in range(3):
        if rom.byte(addr + 6 * r) == 0xFF:
            return 6 * r + 1          # r pelnych wierszy + bajt znacznika konca
    return 18


def normalize_map(rom: Rom, addr: int) -> tuple[bytes, int, int]:
    """(18 B znormalizowane, used, rows)."""
    used = map_used_bytes(rom, addr)
    raw = rom.read(addr, used)
    rows = sum(1 for r in range(3) if 6 * r < used and raw[6 * r] != 0xFF)
    return raw + b"\xff" * (MAP_LEN - used), used, rows


def _sequence_frames(rom: Rom, addr: int) -> list[int]:
    """Klatki z sekwencji (pary klatka, czas) do $FF."""
    out, i = [], 0
    while rom.byte(addr + i) != 0xFF:
        out.append(rom.byte(addr + i))
        i += 2
    return out


def _sign_frames(rom: Rom, addr: int) -> list[int]:
    out, i = [], 0
    while rom.byte(addr + i) != 0xFF:
        out.append(rom.byte(addr + i))
        i += 1
    return out


def thrown_ring_table(rom: Rom) -> list[tuple[int, int]]:
    """6 par (adres mapy, numer klatki grafiki Sonica) z 01:7C17. Przy g_sonic_sprite_index_override != 0 gra bierze grafike
    z $7000 (fn_use_left_facing_sonic_sprites 01:4E48), wiec klatka dotyczy sonic_l (SONIC_DIR_LEFT), nie sonic_r."""
    raw = rom.read(THROWN_RINGS, 18)
    return [(raw[3 * i] | raw[3 * i + 1] << 8, raw[3 * i + 2]) for i in range(6)]


def build_map_catalog(rom: Rom) -> list[MapEntry]:
    """Katalog map sprite'ow GHZ1: mapy obiektow z zakresow OBJ_SPANS + mapy Sonica. Posortowany po adresie."""
    cat: dict[int, MapEntry] = {}

    def add(addr: int, group: str, types: list[int], art_set: int = 0, zone: str = "GHZ"):
        if addr in cat:                       # ten sam adres w kilku grupach: scal typy
            for t in types:
                if t not in cat[addr].types:
                    cat[addr].types.append(t)
            return
        data, used, rows = normalize_map(rom, addr)
        cat[addr] = MapEntry(addr, data, used, rows, group, list(types), art_set, zone)

    for addr, (grp, types, zone) in FIXED_MAPS.items():
        add(addr, grp, types, 0, zone)
    for name, (base, tab, seqs, types) in ANIMATIONS.items():
        addrs = list(seqs)
        if tab:
            addrs += rom.words(tab[0], tab[1])
        frames = sorted({f for s in addrs for f in _sequence_frames(rom, s)})
        for f in frames:
            add(base + MAP_LEN * f, name, types)
    sign_frames = sorted({f for s in SIGN_SEQUENCES for f in _sign_frames(rom, s)})
    for f in sign_frames:
        add(SIGN_MAP_BASE + MAP_LEN * f, "signpost", [0x07], 1)
    for a, _ in thrown_ring_table(rom):
        add(a, "thrown_ring", [0x55])
    for a, n, name in SONIC_MAPS:
        add(a, "sonic_" + name, [0x00])
    return sorted(cat.values(), key=lambda e: e.addr)


def map_tiles(e: MapEntry) -> list[int]:
    """Wszystkie kafle (parzyste) mapy (bez $FE/$FF)."""
    return [t for t in e.data if t < 0xFE]


def span_coverage(rom: Rom, e: MapEntry, extra_ranges: list[tuple[int, int]]) -> bool:
    """Czy wszystkie bajty czytane przez gre dla mapy lezą w zakresach danych (OBJ_SPANS + region Sonica)."""
    spans = [(a, a + n) for a, n, _ in OBJ_SPANS] + extra_ranges
    return all(any(a <= x < b for a, b in spans) for x in range(e.addr, e.addr + e.used))


def decode_activation(rom: Rom) -> tuple[np.ndarray, list[int]]:
    """Granice aktywacji [86, 4] uint16 (L, R, T, B) i funkcje obiektow (86 adresow SMS, 0 = ENTRY_RESET)."""
    b = np.array(rom.words(OBJ_BOUNDS, 4 * OBJ_TYPES), np.uint16).reshape(OBJ_TYPES, 4)
    return b, rom.words(OBJ_FUNCS, OBJ_TYPES)


def decode_icons(rom: Rom) -> np.ndarray:
    """8 ikon monitorow 16x16 [8, 16, 16] (indeksy 0-15, 0 = przezroczysty): 4 kafle $5C $5D (lewa kolumna: gora,
    dol) i $5E $5F (prawa kolumna)."""
    t = planar_to_idx(rom.at(MONART, 128 * MONART_N), 4 * MONART_N).reshape(MONART_N, 4, 8, 8)
    out = np.zeros((MONART_N, 16, 16), np.uint8)
    out[:, 0:8, 0:8] = t[:, 0]
    out[:, 8:16, 0:8] = t[:, 1]
    out[:, 0:8, 8:16] = t[:, 2]
    out[:, 8:16, 8:16] = t[:, 3]
    return out


def decode_sprite_art(rom: Rom, hdr_bank: int, hdr_addr: int) -> dict[str, np.ndarray]:
    """Kafle sprite'ow: strefa ($00-$7F, 128), wspolne ($80+, 64), tabliczka ($00-$7F, 128). Offset grafiki w ROM-ie
    = bank*$4000 + adres (load_art 00:0405 traktuje adres jak przesuniecie od poczatku banku, ciagly ROM)."""
    def tiles(off: int, n: int) -> np.ndarray:
        vdp = decode_hy_art(rom.data, off)
        out = np.zeros((n, 8, 8), np.uint8)
        k = min(n, len(vdp) // 32)
        out[:k] = planar_to_idx(vdp, k)
        return out
    return {"zone": tiles(hdr_bank * 0x4000 + hdr_addr, 128),
            "common": tiles(SPR_COMMON_ART, 64),
            "sign": tiles(SIGNPOST_ART, 128)}


# --- lata kafli tla (IRQ apply_screen_tilemap_patch 00:38B0: 2 x 2 kafle tablicy nazw, kafel + atrybut) ---
FLOWER_PATCHES = 0x7B5D     # 01:7B5D: 5 lat po 8 B (4 x (kafel, atrybut)) - klatki kwiatow tla ($50)
FLOWER_SEQUENCE = 0x7B85    # 01:7B85: 4 wpisy po 4 B (klatka gora, klatka dol, czas, ...) - sekwencja animacji kwiatu
RING_BLANKING = 0x595D      # 01:595D TILEREPLACE_ring_blanking: 4 x (kafel 0, atrybut 0) po zebraniu pierscienia


def decode_tile_patches(rom: Rom) -> dict:
    """Dane lat kafli tla: czworki kafli kwiatow, sekwencja i lata wygaszenia pierscienia (surowe bajty + rozbicie)."""
    fl = rom.read(FLOWER_PATCHES, 40)
    seq = rom.read(FLOWER_SEQUENCE, 16)
    ring = rom.read(RING_BLANKING, 8)
    return {
        "flower_patches": {"addr": FLOWER_PATCHES, "hex": fl.hex(),
                           "patches": [[[fl[8 * k + 2 * j], fl[8 * k + 2 * j + 1]] for j in range(4)] for k in range(5)]},
        "flower_sequence": {"addr": FLOWER_SEQUENCE, "hex": seq.hex(), "entries": [list(seq[4 * k:4 * k + 4]) for k in range(4)]},
        "ring_blanking": {"addr": RING_BLANKING, "hex": ring.hex(), "tiles": [[ring[2 * j], ring[2 * j + 1]] for j in range(4)]},
    }


# --- HUD (draw_HUD_sprites 00:2E5A): teksty sprite'owe draw_sprite_text 00:35CC, znak $FF konczy, $FE pusty ---
HUD_RING_TEXT = 0x2E52      # 00:2E52 ikona i znak pierscienia: kafle A6 A8, FF
HUD_LIVES_TEMPLATE = 0x2E55  # 00:2E55 szablon zyc: A0 A2 A4 <cyfra> FF (bajt cyfry nadpisywany: kafel $80 + 2n)
HUD_DIGIT_BASE = 0x80       # cyfra n = kafel $80 + 2n


def decode_hud(rom: Rom) -> dict:
    ring = rom.read(HUD_RING_TEXT, 3)
    lives = rom.read(HUD_LIVES_TEMPLATE, 5)
    return {"ring_text": {"addr": HUD_RING_TEXT, "hex": ring.hex()},
            "lives_template": {"addr": HUD_LIVES_TEMPLATE, "hex": lives.hex()},
            "digit_tile_base": HUD_DIGIT_BASE, "digit_tile_step": 2,
            "positions": {"lives": [16, 172], "ring_icon": [20, 0], "ring_digits": [40, 0], "time": [24, 16],
                          "time_special_stage": [112, 56]},
            "time_chars": "min digit, $B0 (dwukropek), sekundy: dziesiatki, jednosci"}


def sign_hy_header(rom: Rom) -> dict:
    """Co load_art (00:043A-00:0451) zostawia po wczytaniu grafiki tabliczki ART_09_4294 w tmp_00 / tmp_02: slowa +4 i +6
    naglowka HY (wartosci z ROM, trafiaja do coredata.i - kod rdzenia nie wpisuje ich recznie)."""
    return {"rom_offset": SIGNPOST_ART, "sms_addr": SIGNPOST_ART - 0x24000,
            "word4": rom.data[SIGNPOST_ART + 4] | rom.data[SIGNPOST_ART + 5] << 8,
            "word6": rom.data[SIGNPOST_ART + 6] | rom.data[SIGNPOST_ART + 7] << 8}
