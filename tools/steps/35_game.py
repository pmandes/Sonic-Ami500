"""Krok 35 - manifest gry (WP-P8a): dane rdzenia, lista zasobow, stale id i lista ladowania dla asemblera.

Tylko budowa gry (bez --test). Dziala PRZED asemblerem (40), bo program potrzebuje wygenerowanych include'ow:
  1. stan rdzenia: tools/core/gen_state.py -> include/gen/state.i (+ build/gen/state_map.json)
  2. dane rdzenia: build/core/{core_rom,core_tabs,level_ghz1}.bin + include/gen/coredata.i
     (tools/core/pack_coredata.py; wymaga ROM-u SMS z assets/rom/sms, jesli plikow brak albo ROM nowszy)
  3. manifest: ctx.out['disk_manifest'] = lista {id, name, path, memclass, pack='auto', pool} dla kroku 60
     Kolejnosc = kolejnosc na dyskietce i kolejnosc ladowania: dane rdzenia, audio, grafika (zrodla: ctx.out['audio_files'],
     ctx.out['gfx_files'] z krokow 30 i 20). id nadawane po kolei od 1.
  4. include/gen/assetids.i  (ASSET_<NAZWA> equ id, ASSET_COUNT) i include/gen/assetlist.i (lista {id.b, pula.b}).
Pakiet muzyki hacktro (ctx.out['ht_files'] z kroku 30): id po zasobach gry, wpisy manifestu z flaga "ht", NIE na asset_list;
lista ladowania ht_asset_list w include/gen/htlist.i.
Pule (include/pools.i): POOL_GFX grafika ogolna, POOL_DATA rdzen + audio ogolne (+ obrazy scr_* trzymane spakowane), POOL_CHIPGFX grafika Chip,
POOL_WAVES fale Chip (plik w jednym bloku 64 KiB).
Pliki aktow (docs/pelna-gra.md par. 1.1; wytwarza je krok 20 w ctx.out['act_files']): act_XX/cel_XX/bob_XX + muzyka aktu. Pliki o tej
samej tresci (sha256 + klasa pamieci) maja jedno id (FILE_<NAZWA> w assetids.i, wspolna numeracja z ASSET_*, id po zasobach rezydentnych
i pakiecie hacktro, do 255). include/gen/actsets.i: act_files_tab (36 wierszy g_level $00-$23 po AF_SIZE = 16 B, slowa
data,cells,bobs,mus0,mus1,0,0,0; wiersz zerowy = poziomu nie ma na dyskietce). Pule aktu: POOL_ACT (dane + muzyka), POOL_CHIPGFX
(komorki + BOB-y) - stale POOL_* z include/pools.i, a gdy ich brak (do scalenia pakietu B): POOL_ACT 4, POOL_ROM 5, POOL_ROM2 6, POOL_CHIPX 7.
Zestaw rezydentny nie zawiera plikow nieuzywanych przez kod 68k (pal_sms, pal_ami, fade) ani - poza trybem zgodnosci - plikow, ktore
przejely akty (komorki, BOB-y, tablice klatek, uklad itd., muzyka aktu, level_ghz1 (music_tab.bin zniknal)).
Tryb zgodnosci SONIC_LEGACY_ASSETS (domyslnie 0, "1" wlacza): zostawia na dyskietce i w assetids.i dotychczasowe pliki GHZ1 OBOK nowych
plikow aktu, zeby kod platformy (frame.s, glue.s, hacktro.s, main.s - wlasciciel D) skladal sie i dzialal do scalenia. W tym trybie
pliki aktow dochodza tylko dopoki miesci sie katalog dyskietki (tools/adf.DIR_MAX; cale poziomy, w kolejnosci numerow).

Tryb pakowania 'keep': host kompresuje plik ZX0, na dyskietce lezy strumien jako raw (kodek 0), program trzyma go spakowanego w POOL_DATA
(pamiec ogolna) i rozpakowuje wprost do celu (screens.s). Wlacza go trzeci element krotki convert.MANIFEST: (nazwa, chip, "keep");
rownowaznie wpis manifest.json {"pack": "keep"}. Zgodnie z decyzja orkiestratora pliki scr_* sa 'keep' takze bez tego pola.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

NAME = "manifest gry (rdzen, zasoby, id, lista ladowania)"

CORE_FILES = ["core_rom.bin", "core_tabs.bin", "level_ghz1.bin"]
# --- zestaw rezydentny (poza trybem zgodnosci): nazwy plikow (stem) ladowane raz na starcie ---
DROPPED = {"pal_sms", "pal_ami", "fade"}                      # nieuzywane przez kod 68k (grep ASSET_ w src) - zawsze poza dyskietka
RESIDENT_GFX = {"hud", "sms2ami", "sonic", "sonic_maps", "scr_score", "scr_over", "scr_title", "title", "scr_map", "map", "scr_map2", "map2", "scr_sstally", "scr_cont", "icons", "scr_robo", "scr_end", "scr_endb", "scr_cred", "end_gfx"}
RESIDENT_AUDIO = {"waves", "waves_tab", "sfx"}                # + music_06..music_0a (muzyka wspolna, par. 1.8)
RESIDENT_MUSIC = {"music_%02x" % n for n in range(0x06, 0x0B)}
LEGACY_MUSIC = RESIDENT_MUSIC | {"music_00"}                   # tryb zgodnosci: frame.s wpisuje tez muzyke GHZ1; reszta muzyki to pliki aktow
DEFAULT_POOLS = {"POOL_ACT": 4, "POOL_ROM": 5, "POOL_ROM2": 6, "POOL_CHIPX": 7}   # par. 1.6, gdy pools.i jeszcze ich nie ma


def legacy_assets() -> bool:
    """Tryb zgodnosci z kodem platformy sprzed E0 (SONIC_LEGACY_ASSETS, domyslnie WYLACZONY od E0-D)."""
    return os.environ.get("SONIC_LEGACY_ASSETS", "0").strip() not in ("0", "", "no", "false")


def core_build_id(root: Path) -> int:
    """Tozsamosc rdzenia: crc32 zrodel logiki (src/core/*.s|*.i, src/obj/*.s), include/gen/state.i i danych build/core/*.bin
    (nazwy plikow + bajty, kolejnosc alfabetyczna). Log gry (wiersz 'CORE ID=hhhhhhhh', symbol CORE_BUILD_ID z include/gen/coreid.i)
    pokazuje, z jakich zrodel zbudowano ADF."""
    import zlib  # noqa: PLC0415
    files = sorted(list((root / "src" / "core").glob("*.s")) + list((root / "src" / "core").glob("*.i")) + list((root / "src" / "obj").glob("*.s"))
                   + [root / "include" / "gen" / "state.i"] + [root / "build" / "core" / f for f in CORE_FILES])
    crc = 0
    for f in files:
        if f.is_file():
            crc = zlib.crc32(f.name.encode("ascii"), crc)
            crc = zlib.crc32(f.read_bytes().replace(b"\r\n", b"\n"), crc)
    return crc & 0xFFFFFFFF


def parse_pools(root: Path) -> dict[str, int]:
    """Stale z include/pools.i (wyrazenia typu 80*1024 i liczby) -> slownik nazwa -> wartosc."""
    out: dict[str, int] = {}
    for m in re.finditer(r"^(\w+)\s+equ\s+([0-9*+\- ]+?)\s*(?:;.*)?$", (root / "include" / "pools.i").read_text(encoding="utf-8"), re.M):
        out[m.group(1)] = eval(m.group(2), {"__builtins__": {}})   # tylko liczby i * + -
    return out


def _act_entries(ctx, gen: Path, legacy: bool, P: dict, n_used: int, resident_ids: dict[str, int], ids: list[str]) -> list[dict]:
    """Pliki aktow (ctx.out['act_files'] z kroku 20) -> wpisy manifestu + include/gen/actsets.i (act_files_tab) + stale FILE_* (do `ids`).

    n_used = liczba plikow zestawu rezydentnego i pakietu hacktro (id aktow zaczynaja sie za nimi). Identyczne pliki (sha256 + klasa pamieci)
    dostaja jedno id. Muzyka aktu (numer z naglowka poziomu): plik music_XX; gdy jest w zestawie rezydentnym (tryb zgodnosci: music_00),
    uzywa jego id, inaczej staje sie plikiem aktu w POOL_ACT. Wynik dodatkowo: ctx.out['act_table'] = {g_level: [data, cells, bobs,
    mus0, mus1]}, ctx.out['act_levels_skipped']."""
    import hashlib  # noqa: PLC0415
    from build import BuildError  # noqa: PLC0415
    from tools.audio import sid2paula  # noqa: PLC0415
    from tools import adf  # noqa: PLC0415
    from tools.conv import actpack  # noqa: PLC0415
    c = actpack.read_act_consts()
    acts = ctx.out.get("act_files", [])
    audio = {Path(a["name"]).stem: Path(a["path"]) for a in ctx.out.get("audio_files", [])}
    man: list[dict] = []
    by_key: dict[tuple[str, int], int] = {}
    table: dict[int, list[int]] = {}
    skipped: list[int] = []
    next_id = n_used + 1

    def want(name: str, path: Path, chip: int, pool: int):
        """(id istniejacego pliku albo None, klucz) - bez dodawania."""
        key = (hashlib.sha256(Path(path).read_bytes()).hexdigest(), chip)
        return by_key.get(key), key

    for e in acts:
        needs = [("act_%02x" % e["level"], e["act"], 0, P["act"]), ("cel_%02x" % e["level"], e["cel"], 1, P["chipgfx"]),
                 ("bob_%02x" % e["level"], e["bob"], 1, P["chipgfx"])]
        mus_files = []
        for num, role in e["music"]:
            nm = "music_%02x" % sid2paula.music_file_nr(num)       # bossy $0B-$0D = jeden plik music_0b
            if nm in resident_ids:
                mus_files.append((role, nm, None))
            elif nm in audio:
                needs.append((nm, audio[nm], 0, P["act"]))
                mus_files.append((role, nm, len(needs) - 1))
            else:
                ctx.log("      UWAGA: akt $%02X: brak pliku muzyki %s (AF_MUS%d = 0)" % (e["level"], nm, role))
        fresh = {}
        for name, path, chip, pool in needs:
            fid, key = want(name, path, chip, pool)
            if fid is None:
                fresh[key] = (name, path, chip, pool)
        if legacy and n_used + len(man) + len(fresh) > adf.DIR_MAX:
            skipped.append(e["level"])                 # katalog dyskietki pelny (tryb zgodnosci trzyma jeszcze stare pliki GHZ1)
            continue
        row = [0] * c["AF_N"]
        for i, (name, path, chip, pool) in enumerate(needs):
            fid, key = want(name, path, chip, pool)
            if fid is None:
                fid = next_id
                next_id += 1
                by_key[key] = fid
                man.append({"id": fid, "name": name, "path": Path(path), "memclass": chip, "pack": "auto", "pool": pool, "act": True})
                ids.append("FILE_%-18s equ %d" % (name.upper(), fid))
            man_e = next(m for m in man if m["id"] == fid)
            man_e.setdefault("levels", [])
            if e["level"] not in man_e["levels"]:
                man_e["levels"].append(e["level"])
            if i < 3:
                row[(c["AF_DATA"], c["AF_CELLS"], c["AF_BOBS"])[i] // 2] = fid
            else:
                role = next(r for r, nm, k in mus_files if k == i)
                row[(c["AF_MUS0"], c["AF_MUS1"])[role] // 2] = fid
        for role, nm, k in mus_files:                    # muzyka rezydentna (k None): id z zestawu rezydentnego
            if k is None:
                row[(c["AF_MUS0"], c["AF_MUS1"])[role] // 2] = resident_ids[nm]
        table[e["level"]] = row
    if skipped:
        ctx.log("      UWAGA: tryb zgodnosci (SONIC_LEGACY_ASSETS=1): katalog dyskietki pelny (%d wpisow), bez plikow aktu poziomow %s" % (
            adf.DIR_MAX, ", ".join("$%02X" % x for x in skipped)))
    total = n_used + len(man)
    if total > adf.DIR_MAX and os.environ.get("SONIC_IGNORE_DIR_MAX", "").strip() not in ("", "0"):
        ctx.log("      !!! OSTRZEZENIE (SONIC_IGNORE_DIR_MAX): %d plikow > DIR_MAX %d - ADF sie nie zlozy, raport pul jest tylko pomiarem" % (total, adf.DIR_MAX))
        ctx.out["dir_overflow"] = total
    elif total > adf.DIR_MAX:
        raise BuildError("za duzo plikow na dyskietce: %d > %d (katalog tools/adf.py DIR_MAX); zestaw rezydentny %d + pliki aktow %d" % (
            total, adf.DIR_MAX, n_used, len(man)))
    if total + 1 > 255 and not ctx.out.get("dir_overflow"):
        raise BuildError("id plikow aktow przekraczaja 255: %d" % total)
    lines = ["; actsets.i - GENEROWANE przez tools/steps/35_game.py (nie edytowac, poza gitem): tablica plikow aktu",
             "; wpis = AF_SIZE (16) B: slowa data, cells, bobs, mus0, mus1, 0, 0, 0 (id plikow, 0 = brak); indeks = g_level $00-$23",
             "; stale FILE_<NAZWA> sa w assetids.i (wspolna numeracja z ASSET_*)", "act_files_tab:"]
    for lv in range(c["AF_LEVELS"]):
        row = table.get(lv)
        if row is None:
            lines.append("        dc.w    0,0,0,0,0,0,0,0        ; $%02X: brak" % lv)
        else:
            lines.append("        dc.w    %s,0,0,0        ; $%02X" % (",".join(str(v) for v in row), lv))
    lines += ["act_files_tab_end:", ""]
    (gen / "actsets.i").write_text("\n".join(lines), encoding="utf-8", newline="\n")
    ids.append("")
    ctx.out["act_table"] = table
    ctx.out["act_levels_skipped"] = skipped
    ctx.out["act_info"] = {e["level"]: e for e in acts}
    ctx.log("      pliki aktow: %d akt(ow) -> %d unikalnych plikow, katalog dyskietki %d / %d" % (len(table), len(man), total, adf.DIR_MAX))
    return man


def run(ctx) -> None:
    if ctx.test:
        return
    root = ctx.root
    sys.path.insert(0, str(root))
    sys.path.insert(0, str(root / "tools" / "core"))
    from build import BuildError  # noqa: PLC0415
    import gen_state  # noqa: PLC0415

    if gen_state.main([]) != 0:
        raise BuildError("gen_state.py zakonczony bledem")
    core_dir = root / "build" / "core"
    rom_dir = root / "assets" / "rom" / "sms"
    roms = sorted(rom_dir.glob("*.sms")) if rom_dir.is_dir() else []
    cd = root / "include" / "gen" / "coredata.i"
    missing = [f for f in CORE_FILES if not (core_dir / f).is_file()] or (not cd.is_file())
    if missing or roms:                          # z ROM-em zawsze od nowa (ok. 1 s): inaczej zmiana pack_coredata/core_spans zostawia stare dane i coredata.i
        if not roms:
            raise BuildError("brak danych rdzenia build/core i brak ROM-u SMS w assets/rom/sms (tools/core/pack_coredata.py)")
        r = subprocess.run([sys.executable, str(root / "tools" / "core" / "pack_coredata.py"), "--sms-rom", str(roms[0])],
                           capture_output=True, text=True, cwd=root)
        if r.returncode != 0:
            raise BuildError("pack_coredata: %s" % (r.stdout + r.stderr).strip())
        ctx.log("      dane rdzenia: %s" % ", ".join(CORE_FILES))

    pools = parse_pools(root)
    legacy = legacy_assets()
    for k, v in DEFAULT_POOLS.items():
        pools.setdefault(k, v)
    have_new_pools = "POOL_ACT" in parse_pools(root)           # pools.i pakietu B (po scaleniu); inaczej wartosci domyslne par. 1.6
    P = {"gfx": pools["POOL_GFX"], "data": pools["POOL_DATA"], "chipgfx": pools["POOL_CHIPGFX"], "waves": pools["POOL_WAVES"],
         "act": pools["POOL_ACT"], "rom": pools["POOL_ROM"], "rom2": pools["POOL_ROM2"]}
    # rdzen: w trybie zgodnosci wszystko w POOL_DATA jak dotad; nowy uklad: core_rom/core_rom2 do wlasnych pul bazowych (par. 1.4, 1.6)
    core_pool_rom = P["data"] if (legacy and not have_new_pools) else P["rom"]
    core_pool_rom2 = P["data"] if (legacy and not have_new_pools) else P["rom2"]
    entries: list[tuple[str, Path, int, int, str]] = []     # nazwa, sciezka, memclass, pula, pack
    for f in CORE_FILES:
        stem = f.rsplit(".", 1)[0]
        if stem == "level_ghz1" and not legacy:
            continue                                         # dane poziomu leza w act_XX.bin
        entries.append((stem, core_dir / f, 0, core_pool_rom if stem == "core_rom" else P["data"], "auto"))
    rom2 = core_dir / "core_rom2.bin"                        # dane banku 2 ROM-u (pakiet C); dodawane, gdy plik istnieje
    if rom2.is_file() and (have_new_pools or not legacy):
        entries.append(("core_rom2", rom2, 0, core_pool_rom2, "auto"))

    def resident(stem: str, kind: str) -> bool:
        """Czy plik zostaje w zestawie rezydentnym (poza trybem zgodnosci: tylko lista dozwolonych)."""
        if stem in DROPPED:
            return False
        if legacy:
            return not stem.startswith("music_") or stem in LEGACY_MUSIC    # katalog dyskietki: tylko muzyka uzywana przez frame.s
        return stem in (RESIDENT_GFX if kind == "gfx" else RESIDENT_AUDIO | RESIDENT_MUSIC)

    for a in ctx.out.get("audio_files", []):
        if not resident(Path(a["name"]).stem, "audio"):
            continue
        chip = int(a["chip"])
        entries.append((Path(a["name"]).stem, Path(a["path"]), chip, P["waves"] if chip else P["data"], "auto"))
    for g in ctx.out.get("gfx_files", []):
        stem = Path(g["name"]).stem
        if not resident(stem, "gfx"):
            continue
        keep = g.get("pack") == "keep" or stem.startswith("scr_")   # obrazy ekranow: spakowane ZX0 w pamieci ogolnej
        chip = 0 if keep else int(g["chip"])
        pool = P["data"] if keep else (P["chipgfx"] if chip else P["gfx"])
        entries.append((stem, Path(g["path"]), chip, pool, "keep" if keep else "auto"))
    # pakiet muzyki hacktro (krok 30): osobne id po zasobach gry, POZA asset_list (nie ladowany drugi raz), na poczatku dyskietki;
    # laduje go hacktro_run (src/platform/hacktro.s) do pul POOL_DATA / POOL_WAVES, puste przed zestawem gry (include/gen/htlist.i)
    ht_entries: list[tuple[str, Path, int, int]] = []        # nazwa, sciezka, memclass, pula
    for a in ctx.out.get("ht_files", []):
        chip = int(a["chip"])
        ht_entries.append((Path(a["name"]).stem, Path(a["path"]), chip, P["waves"] if chip else P["data"]))
    max_assets = pools["MAX_ASSETS"]
    if len(entries) + len(ht_entries) >= max_assets:
        raise BuildError("za duzo zasobow: %d >= MAX_ASSETS %d (include/pools.i)" % (len(entries) + len(ht_entries), max_assets))
    manifest = []
    ids = ["; assetids.i - GENEROWANE przez tools/steps/35_game.py (nie edytowac, poza gitem)", ""]
    lst = ["; assetlist.i - GENEROWANE przez tools/steps/35_game.py: lista ladowania {id.b, pula.b} w kolejnosci dyskietki", "asset_list:"]
    for i, (name, path, chip, pool, pack) in enumerate(entries, 1):
        if not Path(path).is_file():
            raise BuildError("brak pliku zasobu %s (%s)" % (name, path))
        manifest.append({"id": i, "name": name, "path": Path(path), "memclass": chip, "pack": pack, "pool": pool})
        ids.append("ASSET_%-18s equ %d" % (name.upper(), i))
        lst.append("        dc.b    %d,%d             ; %s" % (i, pool, name))
    ids += ["ASSET_COUNT                equ %d" % len(entries), ""]
    lst += ["asset_list_end:", "ASSET_LIST_COUNT   equ %d" % len(entries), ""]
    ht_lst = ["; htlist.i - GENEROWANE przez tools/steps/35_game.py: lista ladowania pakietu muzyki hacktro {id.b, pula.b}", "ht_asset_list:"]
    ht_manifest = []
    for j, (name, path, chip, pool) in enumerate(ht_entries, len(entries) + 1):
        if not Path(path).is_file():
            raise BuildError("brak pliku zasobu %s (%s)" % (name, path))
        ht_manifest.append({"id": j, "name": name, "path": Path(path), "memclass": chip, "pack": "auto", "pool": pool, "ht": True})
        ids.append("ASSET_%-18s equ %d" % (name.upper(), j))
        ht_lst.append("        dc.b    %d,%d             ; %s" % (j, pool, name))
    ids += ["ASSET_HT_COUNT             equ %d" % len(ht_entries), ""]
    ht_lst += ["ht_asset_list_end:", "HT_LIST_COUNT   equ %d" % len(ht_entries), ""]
    gen = root / "include" / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    act_manifest = _act_entries(ctx, gen, legacy, P, len(entries) + len(ht_entries), {m["name"]: m["id"] for m in manifest}, ids)
    (gen / "assetids.i").write_text("\n".join(ids), encoding="utf-8", newline="\n")
    (gen / "assetlist.i").write_text("\n".join(lst), encoding="utf-8", newline="\n")
    ctx.out["disk_manifest"] = ht_manifest + manifest + act_manifest   # pakiet hacktro na poczatku dyskietki, pliki aktow na koncu
    (gen / "htlist.i").write_text("\n".join(ht_lst), encoding="utf-8", newline="\n")
    bid = core_build_id(root)
    (gen / "coreid.i").write_text("; coreid.i - GENEROWANE przez tools/steps/35_game.py: tozsamosc rdzenia (crc32 zrodel logiki i danych)\nCORE_BUILD_ID   equ $%08X\n" % bid,
                                  encoding="utf-8", newline="\n")
    ctx.log("      CORE_BUILD_ID = $%08X (include/gen/coreid.i)" % bid)
    # pool_caps: id puli -> (nazwa, pojemnosc, no64k); no64k = flaga PTF_NO64K (pesymistycznie 2 x bufor na przesuniecie o granice 64 KiB)
    ctx.out["pool_caps"] = {pools["POOL_GFX"]: ("POOL_GFX", pools["POOL_GFX_SIZE"], False),
                            pools["POOL_DATA"]: ("POOL_DATA", pools["POOL_DATA_SIZE"], False),
                            pools["POOL_CHIPGFX"]: ("POOL_CHIPGFX", pools["POOL_CHIPGFX_SIZE"], False),
                            pools["POOL_WAVES"]: ("POOL_WAVES", pools["POOL_WAVES_SIZE"], True)}
    for nm in ("POOL_ACT", "POOL_ROM", "POOL_ROM2", "POOL_CHIPX"):   # pule pakietu B: pojemnosc znana tylko, gdy POOL_*_SIZE jest w pools.i (inaczej 0 = bez kontroli)
        ctx.out["pool_caps"][pools[nm]] = (nm, pools.get(nm + "_SIZE", 0) if have_new_pools else 0, False)
    ctx.out["pool_ids"] = {"act": P["act"], "chipgfx": P["chipgfx"], "chipx": pools["POOL_CHIPX"]}   # chipx = role CELLS (act_load)
    # POOL_DATA to dwa segmenty (hunk pool_data + dziura w pool_rom, assets_load: plik nie dzieli sie, trafia do pierwszego, w ktorym sie miesci)
    ctx.out["pool_segments"] = {pools["POOL_DATA"]: [("hunk pool_data", pools["POOL_DATA_HUNK"]), ("dziura pool_rom", pools["POOL_HOLE_MIN"])]}
    ctx.out["legacy_assets"] = legacy
    m_rb = re.search(r"CORE_ROM_BASE\s+equ\s+\$([0-9a-fA-F]+)", cd.read_text(encoding="utf-8"))
    m_r2 = re.search(r"CORE_ROM2_SIZE\s+equ\s+(\d+)", cd.read_text(encoding="utf-8"))
    if m_r2 and have_new_pools:                 # POOL_ROM2: bank 2 + zapas na dekompresje w miejscu (assets.s: ROM2_SIZE + ROM2_SLACK)
        ctx.out["pool_caps"][pools["POOL_ROM2"]] = ("POOL_ROM2", int(m_r2.group(1)) + pools.get("ROM2_SLACK", 32), False)
    if m_rb and have_new_pools:                 # POOL_ROM: od a4 + CORE_ROM_BASE do konca hunka pool_rom (a4 = poczatek hunka + $8000)
        ctx.out["pool_caps"][pools["POOL_ROM"]] = ("POOL_ROM", pools["POOL_ROM_HUNK"] - 0x8000 - int(m_rb.group(1), 16), False)
    ctx.log("      manifest gry: %d plikow (id 1..%d) + pakiet hacktro %d plikow, include/gen/assetids.i, assetlist.i, htlist.i" % (
        len(entries), len(entries), len(ht_entries)))
