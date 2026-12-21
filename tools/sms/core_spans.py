"""Zakresy DANYCH ROM-u SMS dla rdzenia (docs/plan-rdzen.md par. 4.4, docs/pelna-gra.md par. 1.4): obrazy "pod adresem SMS".

Tylko dane (bez kodu Z80). Dwa obrazy (adres SMS = adres CPU w stanie petli poziomu: slot 0 = bank 0, slot 1 = bank 1,
slot 2 = bank 2):
  - `core_rom.bin`  : banki 0 i 1 (adresy $0000-$7FFF). Zaczyna sie od `CORE_ROM_BASE` (pierwszy zakres), konczy na koncu
                      ostatniego zakresu; bajt spoza zakresow = 0. Rdzen trzyma w `a4` baze pomniejszona o `CORE_ROM_BASE`.
  - `core_rom2.bin` : bank 2 (adresy $8000-$BFFF), te same zasady (`CORE_ROM2_BASE`). Rdzen czyta go przez `(a4,dn.w)` -
                      adres SMS >= $8000 jest SLOWEM ZE ZNAKIEM (a4-$8000...a4-$4001); obraz lezy w pamieci przed `a4`.

Zakresy wyprowadza tools/core/derive_rom_spans.py z lokalnej dezasemblacji (dopelnienie kodu Z80 w bankach 0 od $0E72,
1 i 2: wszystkie dane obiektow, map sprite'ow, animacji, palet, ekranow, tablic, etapow specjalnych, kontynuacji, tytulu,
napisow koncowych). Wynik (same liczby) jest tu wklejony, wiec build nie zalezy od dezasemblacji. Zakresy nazwane (BANK0_SPANS,
BANK1_SPANS, OBJ_SPANS) zostaja jako dokumentacja i dla testow - sa podzbiorem wyprowadzonych. Dane innych banków mapowanych
w slotach 1-2 (np. $0F:B9ED kody blokow specjalnych, bank $0B grafika) rdzen dostaje inna droga (poziom: LV_*).
"""
from __future__ import annotations

from .decode_objects import OBJ_SPANS

# bank 0: 77 zakresow, 6512 B (luka kodu <= 8 B sklejana)
DERIVED_BANK0 = [
    (0x024A, 66),                                       # E5: PAL2_lv_lab_under_water + PAL2_lv_lab_3_under_water ($024B + $026B, 2 x 32 B; start parzysty)
    (0x0E72, 20), (0x0E98, 49), (0x0F0E, 889), (0x12AC, 8), (0x1352, 175), (0x141C, 8),
    (0x14DE, 128), (0x158B, 8), (0x1711, 8), (0x1907, 173), (0x19EB, 45), (0x1A31, 4),
    (0x1A4A, 4), (0x1AA5, 4), (0x1ABF, 71), (0x1B34, 9), (0x1B51, 248), (0x1C5D, 42),
    (0x1CA2, 4), (0x1CB1, 12), (0x1CDF, 3), (0x1CEF, 6), (0x1D57, 56), (0x1DB7, 6),
    (0x1E52, 14), (0x1EB3, 6), (0x1ECE, 6), (0x1F0E, 14), (0x1F9D, 12), (0x1FF3, 3),
    (0x2011, 1), (0x2023, 10), (0x2047, 32), (0x20BA, 6), (0x2213, 48), (0x227F, 14),
    (0x22A6, 12), (0x22BF, 14), (0x22E2, 36), (0x2315, 12), (0x2330, 3), (0x2340, 3),
    (0x234C, 77), (0x23C9, 23), (0x23F9, 402), (0x25B4, 8), (0x25DB, 8), (0x266B, 18),
    (0x26C1, 8), (0x26D9, 35), (0x2715, 3), (0x27A2, 47), (0x2825, 1629), (0x2E9C, 26),
    (0x2EC3, 28), (0x2F04, 4), (0x2F11, 4), (0x2F33, 11), (0x2F4A, 15), (0x312D, 9),
    (0x314B, 9), (0x3176, 3), (0x31D7, 4), (0x32E2, 58), (0x334F, 14), (0x3366, 2),
    (0x3427, 14), (0x343E, 2), (0x3516, 12), (0x3616, 2), (0x36F9, 231), (0x38D1, 13),
    (0x3904, 13), (0x3923, 6), (0x39AC, 44), (0x3A62, 1438),
]

# bank 1: 61 zakresow, 6403 B (luka kodu <= 8 B sklejana)
DERIVED_BANK1 = [
    (0x4000, 2248), (0x48E5, 4), (0x49E9, 6), (0x4A20, 6), (0x4CA7, 2), (0x4DCB, 36),
    (0x4F1E, 10), (0x4F8B, 18), (0x5097, 6), (0x50A6, 9), (0x526E, 18), (0x5643, 25),
    (0x58E5, 556), (0x5BBF, 34), (0x5C05, 8), (0x5C1A, 4), (0x5CD1, 14), (0x5CFF, 8),
    (0x5D2F, 8), (0x5D80, 8), (0x5EDE, 5), (0x5F10, 7), (0x6076, 8), (0x60FA, 28),
    (0x6157, 1183), (0x66C5, 123), (0x6776, 20), (0x682F, 272), (0x698E, 18), (0x69B2, 75),
    (0x6A47, 4), (0x6A6F, 8), (0x6ABC, 17), (0x6B6B, 13), (0x6BAB, 8), (0x6C65, 18),
    (0x6CD7, 146), (0x6D88, 8), (0x6E0C, 12), (0x6E62, 12), (0x6E96, 126), (0x6F84, 18),
    (0x6FED, 43), (0x7021, 16), (0x704B, 11), (0x724B, 263), (0x74B1, 5), (0x750E, 146),
    (0x7624, 129), (0x7752, 108), (0x7922, 216), (0x7AED, 22), (0x7B5D, 56), (0x7C17, 42),
    (0x7C7B, 17), (0x7CF6, 12), (0x7DDC, 38), (0x7E89, 18), (0x7ED9, 51), (0x7F63, 14),
    (0x7FD9, 39),
]

# bank 2: 81 zakresow, 4260 B (luka kodu <= 8 B sklejana)
DERIVED_BANK2 = [
    (0x8000, 3), (0x8019, 70), (0x808E, 30), (0x81F4, 48), (0x82BC, 42), (0x8374, 89),
    (0x8462, 5), (0x8481, 21), (0x84A5, 8), (0x85F9, 18), (0x8632, 92), (0x8830, 7),
    (0x88B4, 83), (0x8931, 13), (0x8987, 397), (0x8BA5, 4), (0x8BBC, 102), (0x8C2E, 10),
    (0x8C44, 20), (0x8D39, 15), (0x8E16, 64), (0x8EB6, 20), (0x8F56, 4), (0x9045, 123),
    (0x910C, 14), (0x91DE, 13), (0x91F8, 15), (0x9257, 16), (0x947B, 42), (0x954F, 4),
    (0x9688, 32), (0x96F0, 8), (0x978D, 10), (0x985E, 4), (0x993F, 31), (0x999E, 273),
    (0x9B6E, 19), (0x9B8A, 2), (0x9BCA, 30), (0x9BFC, 4), (0x9C19, 8), (0x9C69, 7),
    (0x9C87, 11), (0x9CF4, 4), (0x9D4A, 180), (0x9E98, 17), (0x9ED4, 25), (0x9F2B, 59),
    (0x9FEE, 59), (0xA0B1, 67), (0xA167, 75), (0xA23A, 9), (0xA2AF, 9), (0xA2D2, 118),
    (0xA3AC, 84), (0xA48B, 36), (0xA51A, 55), (0xA6B9, 316), (0xA9B7, 16), (0xAA63, 61),
    (0xAB01, 32), (0xAC15, 4), (0xACC3, 19), (0xACF1, 123), (0xADFD, 56), (0xAE53, 4),
    (0xAE81, 37), (0xB031, 195), (0xB167, 5), (0xB227, 112), (0xB37B, 29), (0xB45B, 18),
    (0xB4E6, 40), (0xB5B5, 13), (0xB5F7, 18), (0xB99A, 5), (0xBA00, 388), (0xBCC7, 24),
    (0xBDBE, 59), (0xBF21, 43), (0xBFF1, 15),
]


# zakresy nazwane (dokumentacja; adres SMS, dlugosc, opis)
BANK0_SPANS = [
    (0x14FC, 0x155E - 0x14FC, "00:14FC PAL3_game_over (32 B), 00:151C premie za pierscienie, 00:153E granice premii czasu, "
                              "00:154E LUT_time_bonus_scores"),
    (0x2E52, 8, "00:2E52 napis pierscienia (A6 A8 FF), 00:2E55 szablon zyc (A0 A2 A4 00 FF)"),
    (0x1B51, 0x1BAD - 0x1B51, "00:1B51 kafle numeru aktu, 00:1B69 przesuniecia, 00:1B8D PAL3_score_tally (32 B)"),
    (0x1BC6, 131, "00:1BC6 ARRAY_demo_inputs"),
    (0x23F9, 0x2408 - 0x23F9, "00:23F9 LUT_ring_tile_index_map (6 B), 00:23FF/2402/2405 czasy startu"),
]
BANK1_SPANS = [
    (0x4DCB, 36, "01:4DCB fizyka Sonica (4 x 9 B)"),
    (0x591D, 0x5B09 - 0x591D, "01:591D-01:5B08 mapy sprite'ow Sonica, lata pierscienia, animacje (dane Sonica)"),
] + list(OBJ_SPANS) + [
    (0x626C, 0x6500 - 0x626C, "01:626C-01:64FF palety (tabliczka, wskazniki, startowe, cykliczne)"),
]


def _opis(b: int) -> str:
    return f"{b:02X} dane (derive_rom_spans.py)"


def core_spans() -> list[tuple[int, int, str]]:
    """Zakresy banków 0 i 1 (adresy < $8000) posortowane po adresie (moga na siebie nachodzic - sumowane przy budowie obrazu)."""
    wyp = [(a, n, _opis(0)) for a, n in DERIVED_BANK0] + [(a, n, _opis(1)) for a, n in DERIVED_BANK1]
    return sorted(BANK0_SPANS + BANK1_SPANS + wyp, key=lambda s: (s[0], -s[1]))


def core_spans2() -> list[tuple[int, int, str]]:
    """Zakresy banku 2 (adresy $8000-$BFFF) posortowane po adresie."""
    return sorted(((a, n, _opis(2)) for a, n in DERIVED_BANK2), key=lambda s: (s[0], -s[1]))


def _merged(spans: list[tuple[int, int, str]]) -> list[tuple[int, int]]:
    out: list[list[int]] = []
    for a, n, _ in sorted(spans, key=lambda s: s[0]):
        if out and a <= out[-1][1]:
            out[-1][1] = max(out[-1][1], a + n)
        else:
            out.append([a, a + n])
    return [(a, b) for a, b in out]


def merged_ranges() -> list[tuple[int, int]]:
    """Zakresy banków 0-1 [od, do) po scaleniu nachodzacych i stykajacych sie."""
    return _merged(core_spans())


def merged_ranges2() -> list[tuple[int, int]]:
    """Zakresy banku 2 [od, do) po scaleniu."""
    return _merged(core_spans2())


def window() -> tuple[int, int]:
    """(poczatek, koniec wylacznie) okna obrazu core_rom.bin (banki 0-1)."""
    r = merged_ranges()
    return r[0][0], r[-1][1]


def window2() -> tuple[int, int]:
    """(poczatek, koniec wylacznie) okna obrazu core_rom2.bin (bank 2)."""
    r = merged_ranges2()
    return r[0][0], r[-1][1]
