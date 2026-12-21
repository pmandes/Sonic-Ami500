"""Walidacja rzeczywistego ukladu zasobow wariantu A500 512 KiB.

Rozmiary pochodza z kroku 60 po kompresji. Stale i kolejnosc odpowiadaja
assets.s oraz titleflow.s; zmiana tych kontraktow wymaga zmiany tego modulu.
"""
from __future__ import annotations

import re

GFX = 28160
DATA = 11488
WAVES = 11120
ACT = 151000
HT_POOL = 37000      # bufor puli muzyki i grafiki hacktro w pool_act_mem; musi zgadzac sie z low_hacktro_begin (src/platform/assets.s)
END_START = 137152

# Id sa istotne: assets_load_list pomija zakresy 18..23 i 27..31.
PHASE_IDS = {
    "scr_title": 18, "title": 19, "scr_map": 20, "map": 21,
    "scr_map2": 22, "map2": 23, "scr_robo": 27, "scr_end": 28,
    "scr_endb": 29, "scr_cred": 30, "end_gfx": 31,
}
PHASE_SLOTS = {
    "tytul": [("scr_title", 0, 5000), ("title", 5000, 20000)],
    "mapa 1": [("scr_map", 0, 11904), ("map", 11912, 11248), ("scr_robo", 23160, 1840)],
    "mapa 2": [("scr_map2", 0, 6000), ("map2", 6000, 19000)],
    "zakonczenie": [("scr_end", 137152, 5336), ("scr_endb", 142488, 4456),
                    ("scr_cred", 146944, 2472), ("end_gfx", 149416, 1584)],
}


def _align(n: int, alignment: int = 8) -> int:
    return (n + alignment - 1) & -alignment


def _cap(f: dict) -> int:
    return _align(f["unpacked"] + (f["delta"] + 2 if f["codec"] else 0), 2)


def _constant(source: str, name: str) -> int:
    m = re.search(r"^\s*" + re.escape(name) + r"\s+equ\s+(\$[\da-fA-F]+|\d+)", source, re.M | re.I)
    if not m:
        raise ValueError("brak stalej " + name + " w coredata.i")
    s = m.group(1)
    return int(s[1:], 16) if s.startswith("$") else int(s)


def _sequence(label: str, seq: list[dict], capacity: int, base: int = 0, no64k: bool = False) -> dict:
    pos = peak = 0
    entries = []
    for f in seq:
        need = _cap(f)
        addr = base + pos
        if no64k and (addr >> 16) != ((addr + need - 1) >> 16):
            pos = ((addr + need - 1) & ~0xffff) - base
        peak = max(peak, pos + need)
        if pos + need > capacity:
            raise ValueError("%s: %s wymaga %d B przy offset %d, limit %d" % (label, f["name"], need, pos, capacity))
        entries.append({"id": f["id"], "name": f["name"], "offset": pos, "cap": need})
        pos += _align(f["unpacked"])
        peak = max(peak, pos)
        if pos > capacity:
            raise ValueError("%s: wskaznik po wyrownaniu wykracza poza pule" % label)
    return {"pool": label, "used": pos, "peak": peak, "cap": capacity, "files": entries}


def validate(files: list[dict], manifest: list[dict], table: dict, info: dict, coredata: str, layout: list[dict]) -> dict:
    """Sprawdz pule, wspoldzielone obszary faz i rozmiary kazdego aktu."""
    by_id = {f["id"]: f for f in files}
    by_name = {f["name"]: f for f in files}
    for name, fid in PHASE_IDS.items():
        if name not in by_name or by_name[name]["id"] != fid:
            raise ValueError("niezgodny identyfikator %s: oczekiwano %d" % (name, fid))
    sections = {r["section"]: r for r in layout}
    try:
        gfxbase = sections["pool_gfx"]["start"]
        if sections["pool_gfx"]["bytes"] != GFX + WAVES:
            raise ValueError("niezgodny rozmiar hunka pool_gfx")
        if sections["pool_data"]["bytes"] != DATA:
            raise ValueError("niezgodny rozmiar hunka pool_data")
        if sections["pool_rom"]["bytes"] != 0x10000 + 64:
            raise ValueError("niezgodny rozmiar hunka pool_rom")
        clean_size = sections["scr_clean"]["bytes"]
        if clean_size < 25000 + 13312:
            raise ValueError("scr_clean: bufor MFM konczy sie na +38312, hunk ma %d B" % clean_size)
        if sections["pool_act"]["end"] != sections["pool_act2"]["start"]:
            raise ValueError("hunki aktu nie sa sasiednie")
        if sections["pool_act"]["bytes"] + sections["pool_act2"]["bytes"] != ACT:
            raise ValueError("niezgodny rozmiar hunkow aktu")
    except KeyError as e:
        raise ValueError("brak sekcji w ukladzie linkera: %s" % e) from e
    robo = by_name["scr_robo"]
    if "orig" not in robo:
        raise ValueError("scr_robo: brak rozmiaru orig po rozpakowaniu ZX0 keep")
    if robo["orig"] != 11712:
        raise ValueError("scr_robo: rozpakowane %d B zamiast oczekiwanych 11712 B" % robo["orig"])
    if 4 + robo["orig"] + 192 > 11912:
        raise ValueError("scr_robo i maska widocznosci przekraczaja poczatek latek +11912")
    rb = _constant(coredata, "CORE_ROM_BASE")
    r2b = _constant(coredata, "CORE_ROM2_BASE") - 0x8000
    r2s = _constant(coredata, "CORE_ROM2_SIZE")
    hole = 0x8000 + (rb & ~7) - _align(r2b + r2s + 32)
    if hole < 0:
        raise ValueError("ujemny rozmiar dziury w pool_rom")
    resident = [m for m in manifest if not m.get("ht") and not m.get("act") and m.get("pool") is not None
                and not (18 <= m["id"] <= 23 or 27 <= m["id"] <= 31)]
    ht = [m for m in manifest if m.get("ht")]
    def selected(items, pool):
        return [by_id[m["id"]] for m in items if m["pool"] == pool]
    # Numery pul pochodza z pools.i i listy ladowania generowanej przez krok 35.
    pools = [
        _sequence("POOL_GFX", selected(resident, 0), GFX),
        _sequence("POOL_WAVES", selected(resident, 3), WAVES, gfxbase + GFX, True),
        _sequence("POOL_ROM", selected(resident, 5), 0x10000 + 64 - 0x8000 - rb),
        _sequence("POOL_ROM2", selected(resident, 6), r2s + 32),
        _sequence("HT POOL_DATA", selected(ht, 1), HT_POOL),
        _sequence("HT POOL_WAVES", selected(ht, 3), WAVES, gfxbase + GFX, True),
    ]
    # assets_load probuje hunk, a dopiero potem dziure; kazdy kolejny plik
    # ponownie zaczyna od hunka, takze po poprzednim przejsciu do dziury.
    data_files = selected(resident, 1)
    seg = [[], []]
    pos = [0, 0]
    for f in data_files:
        need = _cap(f)
        for i, size in enumerate((DATA, hole)):
            if pos[i] + need <= size:
                seg[i].append(f)
                pos[i] += _align(f["unpacked"])
                break
        else:
            raise ValueError("POOL_DATA: %s nie miesci sie w zadnym segmencie" % f["name"])
    pools.extend((_sequence("POOL_DATA", seg[0], DATA), _sequence("POOL_DATAX (dziura ROM)", seg[1], hole)))
    unexpected = [m for m in resident if m["pool"] not in (0, 1, 3, 5, 6)]
    if unexpected:
        raise ValueError("nieobslugiwana pula rezydentna: %s" % unexpected[0]["name"])

    acts = []
    for level, ids in sorted(table.items()):
        if not ids[0]:
            continue
        try:
            sizes = [_align(_cap(by_id[i])) if i else 0 for i in ids[:5]]
        except KeyError as e:
            raise ValueError("akt $%02X: brak pliku %s" % (level, e)) from e
        act, cells, bobs = sizes[0] + sizes[3] + sizes[4], sizes[1], sizes[2]
        total = act + cells + bobs
        limit = END_START if level == 0x12 else ACT
        if total > limit:
            raise ValueError("akt $%02X: %d B > %d B" % (level, total, limit))
        acts.append({"level": level, "name": info.get(level, {}).get("name", "$%02X" % level),
                     "act": act, "cells": cells, "bobs": bobs, "total": total, "limit": limit})
    if not acts:
        raise ValueError("brak tabeli aktow")

    phases = []
    for phase, slots in PHASE_SLOTS.items():
        bound = ACT if phase == "zakonczenie" else 25000
        previous_end = 0
        for name, offset, capacity in slots:
            f = by_name[name]
            need = _cap(f)
            if offset < previous_end or offset + capacity > bound or need > capacity:
                raise ValueError("%s: %s offset %d, potrzeba %d B, przedzial %d B, limit %d" %
                                 (phase, name, offset, need, capacity, bound))
            phases.append({"phase": phase, "name": name, "id": f["id"], "offset": offset,
                           "used": f["unpacked"], "peak": need, "cap": capacity})
            previous_end = offset + capacity
    return {"pools": pools, "acts": acts, "phases": phases, "gfx_base": gfxbase,
            "waves_base": gfxbase + GFX, "act_capacity": ACT, "end_start": END_START,
            "scr_clean": {"size": clean_size, "mfm_end": 38312, "robo_start": 4,
                          "robo_unpacked": robo["orig"], "visibility_mask": 192,
                          "map1_patches_start": 11912}}
