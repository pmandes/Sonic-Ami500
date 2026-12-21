"""Tablice kolizji z mapa (return_from_objfunc 00:32E2, docs/plan-rdzen.md par. 1.3).

Typ kolizji bloku = flagi bloku & $3F (0..63). Dane:
  - wspolczynniki (po 64 B, ze znakiem): 00:3F90 LUT_vertical_hslide_factors (dodawany do Vx po kolizji pionowej),
    00:3FBF LUT_horizontal_vslide_factors_VESTIGIAL (do Vy po kolizji poziomej), 00:3FF0 LUT_y_magnet_factors
    (16 B w banku 0, dalsze pozycje czytane z poczatku banku 1 - ciaglosc fizyczna $3FF0..$402F);
  - 4 tablice wskaznikow profili po 64 slowa (slot 1 = bank 1): 01:4020 push_right, 01:411E push_left,
    01:41EC push_down, 01:448A push_up (nazwy w dezasemblacji bywaja odwrocone - zrodlem prawdy jest kod);
    zdefiniowanych jest 47 pozycji, gra indeksuje 64; wskaznik >= $C000 (RAM SMS) albo wpis 47-63 poza obszarem profili
    (smiec) -> profil "brak powierzchni";
  - profil = 32 B: dla kazdej z 32 kolumn/wierszy bloku polozenie powierzchni (ze znakiem) albo $80 = brak.
Adaptacja phys_tables z narzedzi portu Atari.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from .rom import Rom

LUT_VERTICAL_HSLIDE = 0x3F90
LUT_HORIZONTAL_VSLIDE = 0x3FBF
LUT_Y_MAGNET = 0x3FF0
LUT_PUSH = (0x4020, 0x411E, 0x41EC, 0x448A)      # right, left, down, up
PUSH_NAMES = ("push_right", "push_left", "push_down", "push_up")
N_TYPES = 64
N_DEFINED = 47               # zdefiniowane pozycje tablic wskaznikow
PROFILE_LEN = 32
NO_SURFACE = 0x80


@dataclass
class Phys:
    vslide: np.ndarray        # int8 [64]
    hslide: np.ndarray        # int8 [64]
    ymagnet: np.ndarray       # int8 [64]
    ptr_sms: np.ndarray       # uint16 [4, 64] - oryginalne wskazniki (adresy SMS, bank 1)
    ptr_is_ram: np.ndarray    # bool [4, 64] - wskaznik do RAM SMS (smiec) -> profil "brak"
    ptr_none: np.ndarray      # bool [4, 64] - profil "brak": RAM albo wpis >= 47 poza obszarem profili
    profile_index: np.ndarray  # uint16 [4, 64] - numer profilu w `profiles`
    profiles: np.ndarray      # uint8 [N, 32]; indeks `none_index` = same $80
    none_index: int
    profile_sms_addr: list[int]  # adres SMS kazdego profilu (-1 = "brak")


def decode_phys(rom: Rom) -> Phys:
    """Tablice kolizji. Profile numerowane w kolejnosci pierwszego uzycia (tablica 0, wpis 0, ...)."""
    vs = np.frombuffer(rom.read(LUT_VERTICAL_HSLIDE, N_TYPES), np.int8).copy()
    hs = np.frombuffer(rom.read(LUT_HORIZONTAL_VSLIDE, N_TYPES), np.int8).copy()
    ym = np.frombuffer(rom.read(LUT_Y_MAGNET, N_TYPES), np.int8).copy()
    ptr = np.zeros((4, N_TYPES), np.uint16)
    isram = np.zeros((4, N_TYPES), bool)
    pidx = np.zeros((4, N_TYPES), np.uint16)
    order: dict[int, int] = {}          # adres SMS (lub -1) -> numer profilu
    # obszar profili = zakres adresow zdefiniowanych wpisow (0-46) wszystkich 4 tablic (+32 B ostatniego profilu);
    # wpisy 47-63 spoza tego obszaru to smiec (inne dane/kod) -> profil "brak"
    defined = [w for base in LUT_PUSH for w in rom.words(base, N_DEFINED)]
    lo, hi = min(defined), max(defined) + PROFILE_LEN
    none = np.zeros((4, N_TYPES), bool)
    for t, base in enumerate(LUT_PUSH):
        for i, p in enumerate(rom.words(base, N_TYPES)):
            ptr[t, i] = p
            key = p
            if p >= 0xC000:
                isram[t, i] = True
            if p >= 0xC000 or (i >= N_DEFINED and not lo <= p < hi):
                none[t, i] = True
                key = -1
            if key not in order:
                order[key] = len(order)
            pidx[t, i] = order[key]
    if -1 not in order:                  # "brak" zawsze obecny (rdzen uzywa go jako profilu zapasowego)
        order[-1] = len(order)
    profs = np.zeros((len(order), PROFILE_LEN), np.uint8)
    addr = [0] * len(order)
    for key, k in order.items():
        addr[k] = key
        profs[k] = NO_SURFACE if key < 0 else np.frombuffer(rom.read(key, PROFILE_LEN), np.uint8)
    return Phys(vs, hs, ym, ptr, isram, none, pidx, profs, order[-1], addr)
