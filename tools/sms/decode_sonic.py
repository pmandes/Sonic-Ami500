"""Dane Sonica: klatki grafiki 24x32 (w prawo i w lewo), klatki pierscienia, fizyka, kody blokow specjalnych.

  - Grafika Sonica: klatka = 12 kafli x 8 wierszy x 3 B (3 bitplany, czwarty = 0) = 288 B ($120). Adres obrazu
    g_new_sonic_sprite_ptr = $4000 + klatka*$120 (w prawo) / $7000 + klatka*$120 (w lewo) przy bankach 8/9 w slotach
    1/2 = ciagly ROM od $20000 / $23000; 42 klatki na kierunek (animacje uzywaja 0-38, oslona $18). Kafel k (0-11) klatki
    trafia do kafla sprite'ow $B4 + k; sprite 8x16 nr m = kafle $B4 + 2m, $B5 + 2m = kolumna m % 3, wiersz m // 3.
  - Pierscien: 0B:7CF0 (ROM $2FCF0), 6 klatek x 4 kafle ($FC $FD nad $FE $FF) x 32 B; kolejnosc animacji wg
    LUT_ring_tile_index_map 00:23F9 (6 B).
  - Fizyka: 01:4DCB, 4 zestawy po 9 B (zwykly, etap specjalny w powietrzu, pod woda, buty); limity $0300/$FC80/$0038 sa
    stalymi w kodzie.
  - Kody blokow specjalnych: 0F:B9ED = tablica wskaznikow WZGLEDNYCH (do $B9ED) na 256-bajtowe tablice stref, indeks =
    numer bloku, kod < $1C = indeks CODEPTRTAB_sonic_tile_specials 01:58E5 (00 nic, 01 kolce, 02 koniec rampy,
    03/05 sprezyna w lewo/prawo, 04/09 w gore ...).
  - Region danych Sonica 01:591D-01:5B08: 4 mapy sprite'ow (591D normalna 14 B, 592B odbita 14 B, 5939 sprezyna w prawo
    18 B, 594B sprezyna w lewo 18 B), TILEREPLACE_ring_blanking 01:595D, LUT_sonic_anim_ptrs 01:5965 (26 slow) i sekwencje.
Adaptacja sonic_tables / sonic_art / sonic_frame / ring_frames z narzedzi portu Atari.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .decode_art import planar_to_idx, sms_3bpp_to_4bpp
from .rom import Rom

ART_RIGHT = 0x20000
ART_LEFT = 0x23000
FRAME_BYTES = 0x120
N_FRAMES = 42
RING_ART_ADDR = 0x7CF0           # 0B:7CF0
RING_ART_BANK = 0x0B
N_RING_FRAMES = 6
LUT_RING_MAP = 0x23F9            # 00:23F9
PHYSICS_ADDR = 0x4DCB            # 01:4DCB, 4 x 9 B
SPECIALS_ADDR = 0xB9ED           # 0F:B9ED
SPECIALS_BANK = 15
REGION_FROM = 0x591D             # 01:591D
REGION_TO = 0x5B09               # koniec danych Sonica (01:5B09 = objfunc_01)
ANIM_PTRS = 0x5965               # LUT_sonic_anim_ptrs (26 slow)
N_ANIMS = 26
# mapy sprite'ow Sonica: (adres, rozmiar ZNAMY z ROM, nazwa)
SONIC_MAPS = ((0x591D, 14, "normal"), (0x592B, 14, "hflip"), (0x5939, 18, "upspring_right"),
              (0x594B, 18, "upspring_left"))
# kody blokow specjalnych (indeks CODEPTRTAB_sonic_tile_specials 01:58E5), tylko znane w GHZ1
SPECIAL_NAMES = {0: "nic", 1: "kolce", 2: "koniec rampy", 3: "sprezyna w lewo", 4: "sprezyna w gore",
                 5: "sprezyna w prawo", 8: "woda", 9: "sprezyna w gore (2)", 10: "kod 0A"}


@dataclass
class SonicData:
    right: np.ndarray        # uint8 [42, 32, 24] indeksy palety sprite'ow 0-7 (0 = przezroczysty)
    left: np.ndarray         # uint8 [42, 32, 24]
    left_own: list[int]      # numery klatek "w lewo" bedacych NIE lustrem prawych (8-12, 24-32)
    ring_frames: np.ndarray  # uint8 [6, 16, 16] indeksy 0-15
    ring_map: bytes          # 6 B: indeks animacji -> klatka grafiki (kolejnosc 5,4,3,2,1,0)
    physics: bytes           # 36 B: 4 zestawy x 9 B
    special_codes: bytes     # 256 B: kod bloku specjalnego wg numeru bloku (strefa GHZ)
    region: bytes            # 01:591D..01:5B08 surowo
    anim_ptrs: list[int]     # 26 adresow SMS sekwencji animacji
    maps: dict[int, bytes]   # adres SMS -> surowe bajty mapy (rozmiar jak w SONIC_MAPS)


def sonic_frame(rom: Rom, base: int, d: int) -> np.ndarray:
    """Klatka Sonica [32, 24] (indeksy 0..7, 0 = przezroczysty): kafel t (0..11) = sprite 8x16 nr t // 2 w mapie
    ($B4 + 2 * (3 * wiersz + kolumna)), gorna (t parzyste) lub dolna polowa."""
    raw = rom.at(base + d * FRAME_BYTES, FRAME_BYTES)
    t = planar_to_idx(sms_3bpp_to_4bpp(raw), 12)
    img = np.zeros((32, 24), np.uint8)
    for k in range(12):
        h, c, part = k // 6, (k % 6) // 2, k % 2
        img[h * 16 + part * 8: h * 16 + part * 8 + 8, c * 8: c * 8 + 8] = t[k]
    return img


def ring_frames(rom: Rom) -> np.ndarray:
    """6 klatek pierscienia [6, 16, 16] (indeksy 0..15): kafle $FC $FD nad $FE $FF."""
    raw = rom.read(RING_ART_ADDR, N_RING_FRAMES * 128, page1=RING_ART_BANK)
    t = planar_to_idx(raw, N_RING_FRAMES * 4).reshape(N_RING_FRAMES, 2, 2, 8, 8)
    return t.transpose(0, 1, 3, 2, 4).reshape(N_RING_FRAMES, 16, 16)


def decode_sonic(rom: Rom, flags_idx: int = 0) -> SonicData:
    right = np.stack([sonic_frame(rom, ART_RIGHT, d) for d in range(N_FRAMES)])
    left = np.stack([sonic_frame(rom, ART_LEFT, d) for d in range(N_FRAMES)])
    own = [d for d in range(N_FRAMES) if not np.array_equal(left[d], right[d][:, ::-1])]
    p = rom.word(SPECIALS_ADDR + 2 * flags_idx, page2=SPECIALS_BANK)
    codes = rom.read((p + SPECIALS_ADDR) & 0xFFFF, 256, page2=SPECIALS_BANK)
    return SonicData(
        right=right, left=left, left_own=own, ring_frames=ring_frames(rom),
        ring_map=rom.read(LUT_RING_MAP, 6), physics=rom.read(PHYSICS_ADDR, 36), special_codes=codes,
        region=rom.read(REGION_FROM, REGION_TO - REGION_FROM), anim_ptrs=rom.words(ANIM_PTRS, N_ANIMS),
        maps={a: rom.read(a, n) for a, n, _ in SONIC_MAPS})


def special_codes(rom: Rom, flags_idx: int) -> bytes:
    """256 B kodow blokow specjalnych strefy `flags_idx` (0F:B9ED + 2 * idx -> wzgledny wskaznik na tablice); bez grafiki Sonica."""
    p = rom.word(SPECIALS_ADDR + 2 * flags_idx, page2=SPECIALS_BANK)
    return rom.read((p + SPECIALS_ADDR) & 0xFFFF, 256, page2=SPECIALS_BANK)
