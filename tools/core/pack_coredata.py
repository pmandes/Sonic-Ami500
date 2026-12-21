#!/usr/bin/env python3
"""Pakuje dane rdzenia (68000, big endian tam gdzie to tablice gorace) do build/core/ i generuje include/gen/coredata.i.

Uzycie:
  python tools/core/pack_coredata.py --sms-rom "<.sms>" [--model build/sms/ghz1] [--out build/core] [--inc include/gen/coredata.i]

Pliki (docs/zasoby-sms.md, docs/plan-rdzen.md par. 4.4):
  core_rom.bin     obraz danych banków 0 i 1 "pod adresem SMS": bajt w bajt (kolejnosc ROM, little endian danych), okno
                   od CORE_ROM_BASE, reszta zera; tylko zakresy danych (tools/sms/core_spans.py), bez kodu Z80
  core_rom2.bin    to samo dla banku 2 (adresy $8000-$BFFF; okno od CORE_ROM2_BASE); rdzen czyta go przez a4 + SLOWO ZE ZNAKIEM
  core_tabs.bin    tablice gorace BE wspolne dla wszystkich poziomow: wspolczynniki kolizji (3 x 64 B), wskazniki profili
                   (4 x 64 slowa BE = BAJTOWE offsety wzgledem TABS_PROFILES), profile (N x 32 B), granice aktywacji
                   86 x 4 slowa BE (L, R, T, B)
  level_XX.bin     dla kazdego poziomu $00-$23 bez $13 (docs/pelna-gra.md par. 1.3; STALY uklad LV_*, ten sam dla kazdego
                   poziomu): naglowek 40 B surowy, meta 16 B, lista obiektow surowa (96 B), flagi blokow strefy (256 B),
                   kody blokow specjalnych strefy (256 B), 1 KiB ROM 02:BC00-BFFF (wiersze nad ukladem), uklad 4096 B
                   rozpakowany (uklad lezy TUZ po 1 KiB - odczyt bloku z y < 0 daje bajty ROM jak w oryginale)
  level_ghz1.bin  kopia level_00.bin (zgodnosc ze starym krokiem 35: core_bind +8)
Wszystko w build/ i include/gen/ (poza gitem).
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from tools.sms import decode_level as dlv      # noqa: E402
from tools.sms import decode_objects as dob    # noqa: E402
from tools.sms import decode_phys as dph       # noqa: E402
from tools.sms import decode_sonic as dso      # noqa: E402
from tools.sms.core_spans import core_spans, core_spans2, window, window2  # noqa: E402
from tools.sms.rom import DEFAULT_ROM, Rom, RomError  # noqa: E402


def build_core_rom(rom: Rom) -> tuple[bytes, int]:
    """Obraz okna danych pod adresami SMS; zwraca (obraz, adres bazowy)."""
    w0, w1 = window()
    img = bytearray(w1 - w0)
    for a, n, _ in core_spans():
        img[a - w0:a - w0 + n] = rom.read(a, n)        # slot 0 = bank 0, slot 1 = bank 1
    if len(img) & 1:                 # rozmiar parzysty (dopelnienie zerem na koncu) - kopiowanie slowami
        img.append(0)
    return bytes(img), w0


def build_core_rom2(rom: Rom) -> tuple[bytes, int]:
    """Obraz okna banku 2 pod adresami SMS $8000-$BFFF; zwraca (obraz, adres bazowy)."""
    w0, w1 = window2()
    img = bytearray(w1 - w0)
    for a, n, _ in core_spans2():
        img[a - w0:a - w0 + n] = rom.read(a, n)        # slot 2 = bank 2 (rompage_2 = 2)
    if len(img) & 1:
        img.append(0)
    return bytes(img), w0


def lv_tf_addr(rom: Rom, flags_idx: int) -> int:
    """Adres SMS (bank 0) tablicy flag blokow strefy (GHZ: $3A75)."""
    return dlv.tile_flags_table(rom, flags_idx)[0]


def build_core_tabs(rom: Rom, flags_idx: int | None = None) -> tuple[bytes, dict]:
    """core_tabs.bin + slownik offsetow (nazwa -> offset w pliku). `flags_idx` jest ignorowany (flagi i kody blokow
    specjalnych sa od E0 w danych poziomu: LV_FLAGS, LV_SPECIALS)."""
    ph = dph.decode_phys(rom)
    n_prof = len(ph.profiles)
    off = {}
    buf = bytearray()
    off["TABS_VSLIDE"] = len(buf); buf += ph.vslide.tobytes()
    off["TABS_HSLIDE"] = len(buf); buf += ph.hslide.tobytes()
    off["TABS_YMAGNET"] = len(buf); buf += ph.ymagnet.tobytes()
    off["TABS_PROF_PTRS"] = len(buf)
    prof_start = len(buf) + 4 * 64 * 2                 # profile zaraz po tablicach wskaznikow
    for t in range(4):
        for i in range(64):
            # offset wzgledem TABS_PROFILES; wpisy RAM i wpisy 47-63 spoza obszaru profili -> profil "brak" (none_index)
            buf += struct.pack(">H", int(ph.profile_index[t, i]) * dph.PROFILE_LEN)
    off["TABS_PROFILES"] = len(buf)
    assert len(buf) == prof_start
    buf += ph.profiles.tobytes()
    off["TABS_BOUNDS"] = len(buf)
    bounds, _ = dob.decode_activation(rom)
    for row in bounds:
        for v in row:
            buf += struct.pack(">H", int(v))
    off["TABS_SIZE"] = len(buf)
    off["TABS_NPROFILES"] = n_prof
    off["TABS_NONE_PROFILE"] = ph.none_index
    return bytes(buf), off


# Staly uklad danych poziomu (docs/pelna-gra.md par. 1.3) - TEN SAM dla kazdego poziomu; 5784 B.
LV_LAYOUT_CONST = {
    "LV_HDR": 0, "LV_HDR_SIZE": 40,
    "LV_META": 40, "LV_META_SIZE": 16, "LV_META_LASTRLE": 4,
    "LV_OBJ": 56, "LV_OBJ_SIZE": 96,
    "LV_FLAGS": 152, "LV_FLAGS_SIZE": 256,
    "LV_SPECIALS": 408, "LV_SPECIALS_SIZE": 256,
    "LV_ABOVE": 664, "LV_ABOVE_SIZE": 1024,
    "LV_LAYOUT": 1688, "LV_LAYOUT_SIZE": 4096,
    "LV_SIZE": 5784,
}


def build_level(rom: Rom, level: int = 0) -> tuple[bytes, dict]:
    """Dane poziomu `level` ($00-$23 bez $13) w stalym ukladzie LV_* (docs/pelna-gra.md par. 1.3).
    Zwraca (bajty, slownik offsetow LV_*); slownik jest taki sam dla kazdego poziomu."""
    lv = dlv.decode_core_level(rom, level)
    L = LV_LAYOUT_CONST
    buf = bytearray(L["LV_SIZE"])
    raw = lv.header.raw
    assert len(raw) == L["LV_HDR_SIZE"]
    buf[L["LV_HDR"]:L["LV_HDR"] + len(raw)] = raw
    # meta: +0 slowo BE adres SMS tablicy flag blokow (dawne LV_TILEFLAGS_SMS), +2 slowo BE numer poziomu,
    # +4 bajt g_last_rle_byte ($D201 po rozpakowaniu ukladu; core_init_level go ustawia - stan jest porownywany ze sladem)
    struct.pack_into(">HHB", buf, L["LV_META"], lv.tile_flags_addr, level, dlv.rle_last_byte(rom, level))
    if len(lv.objects_raw) > L["LV_OBJ_SIZE"]:
        raise ValueError(f"poziom ${level:02X}: lista obiektow {len(lv.objects_raw)} B > {L['LV_OBJ_SIZE']}")
    buf[L["LV_OBJ"]:L["LV_OBJ"] + len(lv.objects_raw)] = lv.objects_raw
    assert len(lv.tile_flags) == L["LV_FLAGS_SIZE"]
    buf[L["LV_FLAGS"]:L["LV_FLAGS"] + 256] = lv.tile_flags
    buf[L["LV_SPECIALS"]:L["LV_SPECIALS"] + 256] = dso.special_codes(rom, lv.header.flags_idx)
    assert len(lv.rows_above) == L["LV_ABOVE_SIZE"] and len(lv.layout) == L["LV_LAYOUT_SIZE"]
    buf[L["LV_ABOVE"]:L["LV_ABOVE"] + 1024] = lv.rows_above
    buf[L["LV_LAYOUT"]:L["LV_LAYOUT"] + 4096] = lv.layout
    return bytes(buf), dict(L)


def write_inc(path: Path, core_base: int, core_size: int, base2: int, size2: int, tabs: dict, lvl: dict, extra: dict) -> None:
    L = ["; coredata.i - WYGENEROWANE przez tools/core/pack_coredata.py, nie edytowac (poza gitem)",
         "; offsety i rozmiary plikow build/core/*.bin dla asemblera (vasm, Motorola)", "",
         "; core_rom.bin: dane bankow 0 i 1 pod adresem SMS; a4 = baza obrazu - CORE_ROM_BASE",
         f"CORE_ROM_BASE      equ ${core_base:04x}",
         f"CORE_ROM_SIZE      equ {core_size}", f"CORE_ROM_END       equ ${core_base + core_size:04x}",
         "",
         "; core_rom2.bin: dane banku 2 pod adresami SMS $8000-$BFFF; bajt spod adresu SMS A lezy pod a4 + (A - $10000)",
         "; (adres SMS to SLOWO ZE ZNAKIEM, wiec obraz jest PRZED a4: a4-$8000...a4-$4001)",
         f"CORE_ROM2_BASE     equ ${base2:04x}",
         f"CORE_ROM2_SIZE     equ {size2}", f"CORE_ROM2_END      equ ${base2 + size2:04x}"]
    L += ["", "; core_tabs.bin (big endian): offsety w pliku"]
    for k, v in tabs.items():
        L.append(f"{k:<18} equ {v}")
    L += ["", "; level_XX.bin: STALY uklad dla kazdego poziomu (docs/pelna-gra.md par. 1.3); uklad tuz po LV_ABOVE (1024 B ROM)"]
    for k, v in lvl.items():
        L.append(f"{k:<18} equ {v}")
    L += ["", "; adresy i dane z ROM-u dla rdzenia (nie wpisywac recznie do .s)"]
    for k, v in extra.items():
        L.append(f"{k:<18} equ {v}")
    text = "\n".join(L) + "\n"
    text.encode("ascii")                      # .i tylko ASCII (AGENTS.md par. 2) - blad, gdy wejdzie polski znak
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8", newline="\n")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Dane rdzenia GHZ1 z modelu SMS")
    ap.add_argument("--sms-rom", default=str(DEFAULT_ROM))
    ap.add_argument("--model", default=str(ROOT / "build" / "sms" / "ghz1"))
    ap.add_argument("--out", default=str(ROOT / "build" / "core"))
    ap.add_argument("--inc", default=str(ROOT / "include" / "gen" / "coredata.i"))
    a = ap.parse_args(argv)
    try:
        rom = Rom.load(a.sms_rom)
    except RomError as e:
        print(f"BLAD: {e}", file=sys.stderr)
        return 1
    mj = Path(a.model) / "model.json"
    if mj.is_file():                                      # model z innego ROM-u = niespojny build
        if json.loads(mj.read_text(encoding="utf-8"))["rom"]["sha256"] != rom.sha256:
            print("BLAD: model.json z innego ROM-u", file=sys.stderr)
            return 1
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    img, base = build_core_rom(rom)
    img2, base2 = build_core_rom2(rom)
    tabs, toff = build_core_tabs(rom)
    (out / "core_rom.bin").write_bytes(img)
    (out / "core_rom2.bin").write_bytes(img2)
    (out / "core_tabs.bin").write_bytes(tabs)
    sizes = {}
    for lv in dlv.LEVELS_ALL:                         # level_XX.bin dla wszystkich poziomow
        data, loff = build_level(rom, lv)
        (out / f"level_{lv:02x}.bin").write_bytes(data)
        sizes[lv] = len(data)
    (out / "level_ghz1.bin").write_bytes((out / "level_00.bin").read_bytes())   # zgodnosc: krok 35, core_bind +8
    flags_idx = dlv.parse_header(rom, 0).flags_idx
    sh = dob.sign_hy_header(rom)
    extra = {"LV_TILEFLAGS_SMS": f"${lv_tf_addr(rom, flags_idx):04x}",       # flagi blokow GHZ (SMS, bank 0), tylko dla GHZ
             "SIGN_ART_ROM": f"${sh['rom_offset']:05x}",                      # ART_09_4294 (HY): offset w pliku ROM
             "SIGN_ART_SMS": f"${sh['sms_addr']:04x}",                        # adres z naglowka (przesuniecie od banku 9)
             "SIGN_HY_W4": f"${sh['word4']:04x}",                             # slowo +4 naglowka HY (load_art -> tmp_00)
             "SIGN_HY_W6": f"${sh['word6']:04x}"}                             # slowo +6 naglowka HY (load_art -> tmp_02)
    write_inc(Path(a.inc), base, len(img), base2, len(img2), toff, LV_LAYOUT_CONST, extra)
    print(f"core_rom.bin {len(img)} B (okno ${base:04X}-${base + len(img):04X}), core_rom2.bin {len(img2)} B "
          f"(okno ${base2:04X}-${base2 + len(img2):04X}), core_tabs.bin {len(tabs)} B, "
          f"level_XX.bin {len(sizes)} x {LV_LAYOUT_CONST['LV_SIZE']} B; {a.inc}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
