"""Pliki aktu na dyskietce: act_XX.bin, cel_XX.bin, bob_XX.bin (docs/pelna-gra.md par. 1.1, 1.2; include/act.i).

Jeden poziom (g_level $00-$23) = jedna trojka plikow:
  act_XX.bin  (pamiec ogolna)  naglowek ACT_* + dane poziomu dla rdzenia (LV_*, tools.core.pack_coredata.build_level)
              + tablice "adres mapy -> klatka" (ACT_LUT/ACT_SPR) + frames, sonic_lut, thrown, blk2cell, cellprio, prio_cols,
              ringbits, patchtab (kazdy blok wyrownany do 4 B; dane bloku = dokladnie dawne pliki GHZ1 z wersji 0.1)
  cel_XX.bin  (Chip)           cells.bin + patches.bin + prio_masks.bin
  bob_XX.bin  (Chip)           bobdata.bin (klatki BOB: dane + maska x5, +2 B zapasu)
Klatki Sonica nie leza w pliku aktu: dane klatek ma rezydentny plik sonic.bin (jedna pula dla wszystkich aktow, identyczna dla
kazdego poziomu), a tablica klatek aktu (frames) wskazuje w niego offsetami. Identycznosc puli Sonica sprawdza wywolujacy.

Offsety i rozmiary pol naglowka czyta ten modul z include/act.i regexem (jedyne zrodlo, bez kopii liczb).
Zestawy kafli sprite'ow (ACT_NSETS = 4): 0 strefa, 1 tabliczka, 2 boss, 3 zapas (zwierzeta, scenka); dla kazdego dwa zakresy adresow
map (ponizej $8000 i od $8000) oraz tablica pojedynczych sprite'ow 8x16. Zestawy 2 (boss) i 3 (zapas) zapelnia tools/sms/obj_catalog.py
(tylko akt z bossem); brak = dlugosc 0, offset sprite'ow $FFFFFFFF.
"""
from __future__ import annotations

import re
import struct
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

from . import bobs, cells
from .model import ROOT, Model

ACT_I = ROOT / "include" / "act.i"
MAX_CELLS = 204                 # limit komorek tla na akt (renderer; docs/pelna-gra.md, issue pelnej gry)


def read_act_consts(path: Path = ACT_I) -> dict[str, int]:
    """Stale `NAZWA equ liczba` z include/act.i (dziesietne albo $hex)."""
    out: dict[str, int] = {}
    for m in re.finditer(r"^(\w+)\s+equ\s+(\$[0-9A-Fa-f]+|\d+)\s*(?:;.*)?$", path.read_text(encoding="utf-8"), re.M):
        v = m.group(2)
        out[m.group(1)] = int(v[1:], 16) if v.startswith("$") else int(v)
    return out


def _even(b: bytes) -> bytes:
    return b + b"\0" if len(b) & 1 else b


def _align4(n: int) -> int:
    return (n + 3) & ~3


@dataclass
class ActFiles:
    """Wynik build_act: trzy pliki i dane pomocnicze (do raportu i testow)."""
    level: int
    act: bytes
    cel: bytes
    bob: bytes
    sonic_pool: bytes                                   # dane klatek Sonica (powinny byc takie same dla kazdego aktu)
    parts: dict[str, bytes] = field(default_factory=dict)       # bloki aktu w kolejnosci (nazwa -> bajty po _even)
    offsets: dict[str, int] = field(default_factory=dict)       # nazwa bloku -> offset w act (ACT_O_*) / cel (ACT_C_*)
    n_cells: int = 0
    n_prio: int = 0
    n_patch: int = 0
    n_frames: int = 0
    n_object_frames: int = 0


# ---------------------------------------------------------------------------------------------------------------
# tablice map -> klatka (ACT_LUT, ACT_SPR)
# ---------------------------------------------------------------------------------------------------------------
def lut_sets(fs: bobs.FrameSet, extra: dict[int, dict[int, int]] | None = None) -> list[dict[int, int]]:
    """Cztery zestawy kafli sprite'ow: [slownik adres mapy -> id klatki]. 0 = strefa, 1 = tabliczka (z FrameSet), 2/3 z `extra`
    (obj_catalog; tu puste)."""
    sets = [dict(fs.lut[k]) for k in bobs.SET_KINDS]
    for s, d in (extra or {}).items():
        sets[s].update(d)
    return sets


def page_table(d: dict[int, int]) -> bytes | None:
    """Tablica stron zestawu (ACT_LUT w include/act.i): 256 B indeksowanych starszym bajtem adresu SMS mapy (0 = brak, p = numer strony),
    potem strony po 256 B (strona p pod tablica + 256 * p) indeksowane mlodszym bajtem adresu: 0 = brak klatki, inaczej id klatki.
    Zestaw pusty -> None. Dlugosc zawsze parzysta (wielokrotnosc 256)."""
    if not d:
        return None
    pages: dict[int, int] = {}
    top = bytearray(256)
    body = bytearray()
    for a in sorted(d):
        i = d[a]
        if not 0 < i <= 255:
            raise ValueError("id klatki %d poza 1..255 w tablicy stron (adres mapy $%04X)" % (i, a))
        hi = a >> 8
        if hi not in pages:
            pages[hi] = len(pages) + 1
            if pages[hi] > 127:
                raise ValueError("wiecej niz 127 stron w tablicy map")
            top[hi] = pages[hi]
            body += bytes(256)
        body[(pages[hi] - 1) * 256 + (a & 255)] = i
    return bytes(top) + bytes(body)


def spr_tables(fs: bobs.FrameSet, extra: dict[int, dict[int, int]] | None = None) -> list[bytes | None]:
    """Cztery tablice sprite'ow zestawow 0-3 albo None, gdy zestaw nie ma ani pojedynczych sprite'ow, ani par. Tablica = 512 B (E7):
    [0..255] pojedyncze sprite'y 8x16 (indeks = numer kafla), [256..511] pary (indeks = t1; klatka 16x16 kafli t1 i t1 + 2; glue.s .spr)."""
    out: list[bytes | None] = [None] * 4
    for s in (0, 1, 2, 3):
        if fs.spr[s] or fs.pair[s]:
            arr = bytearray(512)
            for t, i in fs.spr[s].items():
                assert i <= 255
                arr[t] = i
            for t, i in fs.pair[s].items():
                assert i <= 255
                arr[256 + t] = i
            out[s] = bytes(arr)
    for s, d in (extra or {}).items():
        arr = bytearray(out[s] or 512)
        for t, i in d.items():
            arr[t] = i
        out[s] = bytes(arr)
    return out


def build_luts(fs: bobs.FrameSet, c: dict[str, int], extra_lut=None, extra_spr=None) -> tuple[bytes, bytes, bytes]:
    """(blok ACT_LUTS z tablicami, bajty pola ACT_LUT, bajty pola ACT_SPR). Offsety w polach wzgledem poczatku bloku ACT_O_LUTS.
    Identyczne tablice (stron albo sprite'ow) maja jeden offset (deduplikacja tresci)."""
    blob = bytearray()
    placed: dict[bytes, int] = {}

    def put(t: bytes | None) -> int:
        if t is None:
            return 0xFFFFFFFF
        if t not in placed:
            placed[t] = len(blob)
            blob.extend(t)
        return placed[t]

    lut_field = bytearray(c["ACT_SPR"] - c["ACT_LUT"])
    spr_field = bytearray(c["ACT_O_LEVEL"] - c["ACT_SPR"])
    sets = lut_sets(fs, extra_lut)
    for s in range(c["ACT_NSETS"]):
        struct.pack_into(">I", lut_field, 4 * s, put(page_table(sets[s])))
    for s, t in enumerate(spr_tables(fs, extra_spr)):
        struct.pack_into(">I", spr_field, 4 * s, put(t))
    return bytes(blob), bytes(lut_field), bytes(spr_field)


# ---------------------------------------------------------------------------------------------------------------
# skladanie plikow aktu
# ---------------------------------------------------------------------------------------------------------------
def build_act(m: Model, level: int, level_bytes: bytes, music: list[tuple[int, int]], layout_hw: tuple[int, int],
              sonic_variants: str = "exact", extra_lut=None, extra_spr=None, cells_scope: str = "used") -> ActFiles:
    """Sklada act_XX / cel_XX / bob_XX poziomu.

    m            model logiczny poziomu (build/sms/<nazwa>)
    level_bytes  dane poziomu rdzenia, zwrocone przez tools.core.pack_coredata.build_level (wklejane bez zmian)
    music        lista (numer muzyki SMS, rola 0 = AF_MUS0 / 1 = AF_MUS1), co najwyzej ACT_MUS_N pozycji
    layout_hw    (szerokosc, wysokosc) ukladu w blokach z naglowka poziomu
    """
    c = read_act_consts()
    cs = cells.build_cells(m, cells_scope)
    if cs.n > MAX_CELLS:
        raise ValueError("poziom $%02X: %d komorek tla > limit %d na akt" % (level, cs.n, MAX_CELLS))
    fs = bobs.build_frames(m, sonic_variants)
    chip, son = fs.pools()                              # ustawia f.off klatek (Chip i Sonic)
    if fs.n_object_frames > 256:
        raise ValueError("poziom $%02X: %d klatek obiektow > 256 (id klatki w bajcie)" % (level, fs.n_object_frames))
    luts, lut_field, spr_field = build_luts(fs, c, extra_lut, extra_spr)
    parts_in_order = [   # (stala offsetu ACT_O_*, bajty) w kolejnosci ulozenia w pliku
        ("ACT_O_LEVEL", level_bytes),
        ("ACT_O_LUTS", luts),
        ("ACT_O_FRAMES", fs.table_bin()),
        ("ACT_O_SONICLUT", fs.sonic_lut_bin()),
        ("ACT_O_THROWN", fs.thrown_bin()),
        ("ACT_O_BLK2CELL", cells.blk2cell_bin(cs)),
        ("ACT_O_CELLPRIO", cs.cellprio.tobytes()),
        ("ACT_O_PRIOCOLS", cs.prio_cols),
        ("ACT_O_RINGBITS", cs.ring_bits.tobytes()),
        ("ACT_O_PATCHTAB", cells.patchtab_bin(cs, fs.patch_prio)),
    ]
    hdr = bytearray(c["ACT_SIZE"])
    struct.pack_into(">HH", hdr, c["ACT_MAGIC"], c["ACT_MAGIC_VAL"], level)
    struct.pack_into(">HH", hdr, c["ACT_LAYOUT_W"], layout_hw[0], layout_hw[1])
    struct.pack_into(">HHHH", hdr, c["ACT_NBLOCKS"], m.n_blocks, cs.n, len(cs.patch_images), len(cs.patch_tab))
    struct.pack_into(">HHH", hdr, c["ACT_NFRAMES"], len(fs.frames), len(fs.thrown), fs.icon_base)
    if len(music) > c["ACT_MUS_N"]:
        raise ValueError("za duzo pozycji muzyki aktu: %d" % len(music))
    mus = bytearray(b"\xff" * 16)
    for i, (num, role) in enumerate(music):
        struct.pack_into(">HH", mus, 4 * i, num, role)
    hdr[c["ACT_MUS"]:c["ACT_MUS"] + 16] = mus
    hdr[c["ACT_LUT"]:c["ACT_LUT"] + len(lut_field)] = lut_field
    hdr[c["ACT_SPR"]:c["ACT_SPR"] + len(spr_field)] = spr_field
    act = bytearray(hdr)
    parts: dict[str, bytes] = {}
    offsets: dict[str, int] = {}
    for key, data in parts_in_order:
        data = _even(bytes(data))
        act += b"\0" * (_align4(len(act)) - len(act))
        offsets[key] = len(act)
        struct.pack_into(">I", act, c[key], len(act))
        parts[key] = data
        act += data
    act += b"\0" * (_align4(len(act)) - len(act))
    # --- cel_XX ---
    cel = bytearray()
    for key, data in (("ACT_C_CELLS", cells.cells_bin(cs)), ("ACT_C_PATCHES", cells.patches_bin(cs)),
                      ("ACT_C_PRIOMASK", cells.prio_masks_bin(cs))):
        cel += b"\0" * (_align4(len(cel)) - len(cel))
        offsets[key] = len(cel)
        struct.pack_into(">I", act, c[key], len(cel))
        parts[key] = data
        cel += data
    return ActFiles(level=level, act=bytes(act), cel=bytes(cel), bob=chip, sonic_pool=son, parts=parts, offsets=offsets,
                    n_cells=cs.n, n_prio=len(cs.prio_cells), n_patch=len(cs.patch_images), n_frames=len(fs.frames),
                    n_object_frames=fs.n_object_frames)
