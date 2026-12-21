"""Krok 80 - raport kosztow (plan-platforma.md par. 10.3, AGENTS.md par. 7): build/<profil>/report.md + report.json.

Sekcje: Pamiec (hunki z naglowka programu i mapy linkera, szczyt Chip w chwili bootblocka), Pule (zajetosc, szczyt, zapas od zajetosci),
Dysk (z ADF; suma z kompresja i bez), Ladowanie i Ramka (z logu szeregowego ostatniego zimnego startu gry: build/<profil>/boot.log,
opcjonalny plik pomiarow; brak pliku = 'brak danych'). Liczby pochodza z buildu i pomiarow, nie z szacunkow.
"""
from __future__ import annotations

import json
import re

NAME = "raport kosztow"

# Limity (ANALIZA.md par. 5 / plan-platforma.md par. 1.1, 1.2, 1.4)
LIMIT_HUNK = 96 * 1024            # twardy limit hunka (loader, par. 1.4)
LIMIT_CHIP_TOTAL = 353 * 1024      # cel ANALIZA par. 5 (Chip)
LIMIT_GENERAL_TOTAL = 352 * 1024   # cel ANALIZA par. 5 (pamiec ogolna)
LIMIT_PROGRAM_FILE = 96 * 1024     # bufor tymczasowy bootblocka (par. 1.4)


def _stat_rows(txt: str) -> list[dict]:
    """Wiersze `STAT t=N klucz=wartosc ... h=a.b.c...` z logu szeregowego gry (DEBUG) -> lista slownikow."""
    out = []
    for line in txt.splitlines():
        if not line.startswith("STAT "):
            continue
        d: dict = {}
        for tok in line.split()[1:]:
            k, _, v = tok.partition("=")
            if k == "h":
                d[k] = [int(x) for x in v.split(".") if x != ""][:8]
            elif v.isdigit():
                d[k] = int(v)
        if "t" in d:
            out.append(d)
    return out


def _map_names(mapfile) -> list[tuple[str, int]]:
    """Z mapy vlink: sekcje wyjsciowe w kolejnosci hunkow -> [(nazwa, rozmiar)]; pusta lista gdy brak."""
    if not mapfile or not mapfile.is_file():
        return []
    txt = mapfile.read_text(encoding="utf-8", errors="replace")
    return [(m.group(1), int(m.group(2), 16)) for m in re.finditer(r"^\s+[0-9a-fA-F]{8}\s+(\w+)\s+\(size ([0-9a-fA-F]+)[,)]", txt, re.M)]


def run(ctx) -> None:
    import tools.adf as adf  # noqa: PLC0415

    hunks = ctx.out.get("hunks")
    rep: dict = {"profile": ctx.profile, "debug": ctx.debug, "test": ctx.test, "assets": ctx.assets}
    md = ["# Raport budowy SonicAmi500", "",
          "Profil `%s`, assets `%s`, debug `%s`, test `%s`." % (ctx.profile, ctx.assets, ctx.debug, ctx.test or "-"), ""]

    md += ["## Pamiec (mapa linkera)", "", "| Sekcja | Klasa | Rozmiar B | Limit B | Zapas |", "| --- | --- | ---: | ---: | ---: |"]
    mem_rows = []
    if hunks and ctx.low512:
        layout = ctx.out["low512_layout"]
        md[-2:] = ["| Sekcja | Rodzaj | Poczatek | Koniec (wylacznie) | Rozmiar B |", "| --- | --- | ---: | ---: | ---: |"]
        for r in layout:
            md.append("| %s | %s | $%05X | $%05X | %d |" % (r["section"], r["kind"], r["start"], r["end"], r["bytes"]))
        end = layout[-1]["end"]
        md += ["", "Hunki od $00800, wyrownanie 8 B; koniec $%05X, limit $7F000, zapas %d B. CODE/DATA ponizej $61000." % (end, 0x7f000 - end),
               "Obszar $7F000-$80000: tymczasowy katalog. Cala pamiec programu znajduje sie w Chip RAM."]
        rep["memory"] = {"layout": layout, "start": 0x800, "end": end, "limit": 0x7f000,
                         "slack": 0x7f000 - end, "code_data_limit": 0x61000,
                         "program_file": ctx.out["program"].stat().st_size}
    elif hunks:
        whd_media = ctx.media == "whd"
        names = _map_names(ctx.out.get("map"))
        use_names = len(names) == len(hunks)
        chip_total = gen_total = 0
        for h in hunks:
            name = names[h["index"]][0] if use_names else "hunk%d" % h["index"]
            cls = "Chip" if h["chip"] else "ogolna"
            if h["chip"]:
                chip_total += h["bytes"]
            else:
                gen_total += h["bytes"]
            row = {"section": name, "kind": h["kind"], "class": cls, "bytes": h["bytes"], "relocs": h["relocs"]}
            if not whd_media:
                row.update(limit=LIMIT_HUNK, slack=LIMIT_HUNK - h["bytes"])
            mem_rows.append(row)
            md.append("| %s (%s) | %s | %d | %s | %s |" % (name, h["kind"], cls, h["bytes"], "-" if whd_media else LIMIT_HUNK, "-" if whd_media else LIMIT_HUNK - h["bytes"]))
        md.append("| **suma Chip** | Chip | %d | %s | %s |" % (chip_total, "-" if whd_media else LIMIT_CHIP_TOTAL, "-" if whd_media else LIMIT_CHIP_TOTAL - chip_total))
        md.append("| **suma ogolna** | ogolna | %d | %s | %s |" % (gen_total, "-" if whd_media else LIMIT_GENERAL_TOTAL, "-" if whd_media else LIMIT_GENERAL_TOTAL - gen_total))
        prog = ctx.out["program"].stat().st_size
        md.append("| plik programu%s | - | %d | %s | %s |" % ("" if whd_media else " (bufor bootblocka)", prog, "-" if whd_media else LIMIT_PROGRAM_FILE, "-" if whd_media else LIMIT_PROGRAM_FILE - prog))
        # Chip po starcie programu: bufor bootblocka (katalog DIR_BYTES 4096 B + plik programu dopelniony do 512 B) jest alokowany w Chip
        # i NIE jest zwalniany (BI_BUF), a hunki Chip programu leza obok - sumujemy hunki Chip + bufor (WP-P2b)
        buf = ((prog + 511) // 512) * 512 + adf.DIR_BYTES
        chip_boot = chip_total + buf
        rep["memory"] = {"rows": mem_rows, "chip_total": chip_total, "general_total": gen_total, "program_file": prog}
        if not whd_media:
            md.append("| **Chip po starcie** (hunki Chip + niezwalniany bufor bootblocka %d B = katalog 4096 + program dopelniony do 512 B; po disk_init to pula POOL_CHIPX) | Chip | %d | %d | %d |" % (buf, chip_boot, LIMIT_CHIP_TOTAL, LIMIT_CHIP_TOTAL - chip_boot))
            rep["memory"]["chip_boot_peak"] = chip_boot
    else:
        md.append("| brak danych (krok 50 nie uruchomiony) | | | | |")
    if ctx.out.get("sonic_defines"):
        md += ["", "**UWAGA: build testowy, SONIC_DEFINES=%s** (nie do dist/)." % ctx.out["sonic_defines"]]
        rep["sonic_defines"] = ctx.out["sonic_defines"]
    bb = ctx.out.get("bootblock")
    if bb and ctx.media != "whd":
        code = bb.stat().st_size - adf.BB_CODE
        md += ["", "Bootblock: %d B pliku (%d B kodu po naglowku $%X) z limitu %d B." % (bb.stat().st_size, code, adf.BB_CODE, adf.BB_SIZE)]
        rep["bootblock_bytes"] = bb.stat().st_size

    md += ["", "## Pule", ""]
    low = ctx.out.get("low512_pools") if ctx.low512 else None
    if low:
        md += ["Wariant 512 KiB: rzeczywisty uklad po kompresji; HT uzywa tych samych obszarow przed gra.", "",
               "| Pula | Zajete B | Szczyt B | Pojemnosc B | Zapas od szczytu B |",
               "| --- | ---: | ---: | ---: | ---: |"]
        for r in low["pools"]:
            md.append("| %s | %d | %d | %d | %d |" % (r["pool"], r["used"], r["peak"], r["cap"], r["cap"] - r["peak"]))
        md += ["", "Fale: adres $%05X, polozenie sprawdzone wzgledem granicy 64 KiB." % low["waves_base"],
               "", "### Wspolny obszar aktu", "",
               "| Akt | g_level | Dane i muzyka B | Komorki B | BOB B | Razem B | Limit B |",
               "| --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
        for r in low["acts"]:
            md.append("| %s | $%02X | %d | %d | %d | %d | %d |" %
                      (r["name"], r["level"], r["act"], r["cells"], r["bobs"], r["total"], r["limit"]))
        md += ["", "Rozmiary rol uwzgledniaja bufor ZX0 i wyrownanie do 8 B; limit aktu $12 zostawia miejsce na ekrany koncowe.",
               "", "### Zasoby fazowe", "",
               "| Faza | Plik | Offset B | Zajete B | Szczyt B | Pojemnosc B |",
               "| --- | --- | ---: | ---: | ---: | ---: |"]
        for r in low["phases"]:
            md.append("| %s | %s | %d | %d | %d | %d |" %
                      (r["phase"], r["name"], r["offset"], r["used"], r["peak"], r["cap"]))
        md.append("Offsety tytulu i map odnosza sie do low_clean; offsety zakonczenia do obszaru aktu.")
        rep["low512_pools"] = low
    pr = ctx.out.get("pool_report")
    if pr:
        md += ["Pule zasobow gry (include/pools.i): zajetosc po zaladowaniu zestawu %s (wyrownanie 8 B)." % ("z Disk.1" if ctx.media == "whd" else "z dyskietki"), "",
               "| Pula | Zajete B | Pojemnosc B | Zapas B (od zajetosci) | Szczyt z buforem dekompresji B |", "| --- | ---: | ---: | ---: | ---: |"]
        for r in pr:
            md.append("| %s | %d | %d | %d | %d |" % (r["pool"], r["used"], r["cap"], r["cap"] - r["used"], r["peak"]))
        if any(r["pool"].startswith("HT ") for r in pr):
            md += ["", "Wiersze `HT ...`: pakiet muzyki hacktro (hacktro.s wczytuje go PRZED zestawem gry do pustych pul i po hacktro zeruje je z powrotem; "
                   "nie zmniejsza zapasu pul gry)."]
        rep["pools"] = pr
    elif not low:
        md.append("brak danych (build bez zasobow gry)")
    ar = ctx.out.get("act_pool_report")
    if ar:
        md += ["", "### Pule per akt (act_load: POOL_ACT = dane + muzyka, POOL_CHIPGFX = komorki + BOB-y; rozmiary po rozpakowaniu)", "",
               "| Akt | g_level | dane B | muzyka B | komorki B | BOB B | POOL_ACT szczyt B | POOL_CHIPGFX szczyt B |",
               "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
        for r in ar:
            md.append("| %s | $%02X | %d | %d | %d | %d | %d | %d |" % (r["name"], r["level"], r["data"], r["music"], r["cells"], r["bobs"],
                                                                     r["act_peak"], r["chip_peak"]))
        wa, wc = max(ar, key=lambda r: r["act_peak"]), max(ar, key=lambda r: r["chip_peak"])
        md += ["", "Najgorszy akt: POOL_ACT $%02X %s (%d B), POOL_CHIPGFX $%02X %s (%d B)%s." % (
            wa["level"], wa["name"], wa["act_peak"], wc["level"], wc["name"], wc["chip_peak"],
            "; tryb zgodnosci SONIC_LEGACY_ASSETS: pule aktu liczone osobno od starych plikow GHZ1" if ctx.out.get("legacy_assets") else "")]
        sk = ctx.out.get("act_levels_skipped")
        if sk:
            md.append("Pominiete w trybie zgodnosci (katalog obrazu pelny): %s." % ", ".join("$%02X" % x for x in sk))
        rep["pools_per_act"] = ar
    w = ctx.out.get("whd")
    if w:                                       # --media whd: pamiec pod WHDLoad (krok 75)
        md += ["", "## WHDLoad (pakiet SonicAmi500)", "",
               "| Wielkosc | B |", "| --- | ---: |",
               "| BaseMem (ws_BaseMemSize, Chip od $0) | %d |" % w["basemem"], "| ExpMem (ws_ExpMem) | %d |" % w["expmem"],
               "| bufor katalog + program (POOL_CHIPX) | %d |" % w["buffer"], "| hunki Chip programu | %d |" % w["chip_hunks"],
               "| hunki pamieci ogolnej programu | %d |" % w["general_hunks"], "| Slave (plik) | %d |" % w["slave_bytes"],
               "| program na Disk.1 (sektory x 512) | %d |" % w["prog_len"]]
        if "archive_bytes" in w:                # archiwum LhA z kroku 75 (rozmiar pakietu bez kompresji i z kompresja)
            md += ["| pakiet katalogu (suma plikow, bez kompresji) | %d |" % w["package_bytes"],
                   "| archiwum %s (LhA, -lh5-, naglowek poziomu 2) | %d |" % (w["archive"].name, w["archive_bytes"])]
        rep["whd"] = {k: v for k, v in w.items() if isinstance(v, int)}
    md += ["", "## Geometria obrazu Disk.1" if ctx.media == "whd" else "## Dysk", ""]
    if ctx.out.get("adf"):
        drep = adf.adf_report(ctx.out["adf"].read_bytes())
        if ctx.low512:
            originals = {f["id"]: f["orig"] for f in ctx.out.get("disk_files", [])}
            for row in drep["rows"]:
                if row.get("id") in originals:
                    row["orig"] = originals[row["id"]]
        md.append(adf.report_markdown(drep, whd=ctx.media == "whd"))
        rep["disk"] = drep
        df = ctx.out.get("disk_files")
        if df:
            comp = sum(f["unpacked"] if f["codec"] == 0 else len(f["data"]) for f in df)
            stored = sum(len(f["data"]) for f in df)
            orig = sum(f.get("orig", f["unpacked"]) for f in df)
            md += ["", "Zasoby (%d plikow): w obrazie %d B (z kompresja), po rozpakowaniu %d B (bez kompresji); stosunek %.1f %%." % (
                len(df), stored, orig, 100.0 * stored / max(1, orig))]
            rep["disk_assets"] = {"files": len(df), "stored": stored, "uncompressed": orig}
    else:
        md.append("brak danych (krok 70 nie uruchomiony)")
    log = ctx.build_dir / "boot.log"
    load_ms = tick_max = None
    if log.is_file():
        txt = log.read_text(encoding="utf-8", errors="replace")
        m = re.search(r"loaded (\d+) files, ms=(\d+)", txt)
        t = re.search(r"TICK max=(\d+) lines", txt)
        slow = sorted(((int(x.group(3)), int(x.group(1)), int(x.group(2))) for x in re.finditer(r"asset id=(\d+) size=(\d+) ms=(\d+)", txt)), reverse=True)[:3]
        if m:
            load_ms = (int(m.group(1)), int(m.group(2)))
        if t:
            tick_max = int(t.group(1))
        else:                                   # nowy format: wiersze STAT ... tick=N (najdluzszy core_tick okna, linie rastra)
            ticks = [int(x) for x in re.findall(r"STAT.*?tick=(\d+)", txt)]
            tick_max = max(ticks) if ticks else None
    md += ["", "## Ladowanie (log %s)" % (log.name if log.is_file() else "brak"), ""]
    if load_ms:
        md.append("Zestaw: %d plikow w %.1f s." % (load_ms[0], load_ms[1] / 1000.0))
        md.append("Najdluzsze pliki: " + ", ".join("id %d (%d B) %d ms" % (i, s, ms) for ms, i, s in slow) + ".")
        rep["loading"] = {"files": load_ms[0], "ms": load_ms[1]}
    else:
        md.append("brak danych (brak logu rozruchu)")
    md += ["", "## Ramka (petla gry: wiersze STAT z logu szeregowego, linie rastra od obudzenia po VBlanku; ramka PAL = 312,5 linii)", ""]
    if log.is_file():                           # zrodlo danych Ramka: naglowek `# SRC` z run.py i tozsamosc rdzenia z wiersza CORE
        t_log = log.read_text(encoding="utf-8", errors="replace")
        src = re.search(r"^# SRC (.*)$", t_log, re.M)
        core = re.search(r"^CORE sum=(\w+) id=(\w+)", t_log, re.M)
        cid = re.search(r"CORE_BUILD_ID\s+equ\s+\$(\w+)", (ctx.root / "include" / "gen" / "coreid.i").read_text(encoding="utf-8"))             if (ctx.root / "include" / "gen" / "coreid.i").is_file() else None
        md.append("Zrodlo logu: %s; CORE id logu %s." % (src.group(1) if src else "BRAK naglowka `# SRC` (log nie z run.py --boot-log)",
                                                           core.group(2) if core else "?"))
        if core and cid and core.group(2).upper() != cid.group(1).upper():
            md.append("**OSTRZEZENIE: log pochodzi z innego rdzenia (id %s) niz biezacy build (%s) - dane Ramka nieaktualne.**" % (
                core.group(2), cid.group(1)))
            ctx.log("      UWAGA: boot.log z innego rdzenia niz build")
        md.append("")
    stat = _stat_rows(log.read_text(encoding="utf-8", errors="replace")) if log.is_file() else []
    if stat:
        mx = lambda k: max(r.get(k, 0) for r in stat)          # noqa: E731
        sm = lambda k: sum(r.get(k, 0) for r in stat)          # noqa: E731
        hist = [sum(r.get("h", [0] * 8)[i] for r in stat) for i in range(8)]
        ticks = max(r["t"] for r in stat)
        md += ["Log: %d wierszy STAT, %d tickow. Maksima po oknach 50 tickow:" % (len(stat), ticks), "",
               "| Wielkosc | Wartosc |", "| --- | ---: |",
               "| core_tick maks. (linie) | %d |" % mx("tick"), "| sam render maks. (linie) | %d |" % mx("rnd"),
               "| koniec ramki maks. (ticki + render, linie) | %d |" % mx("end"), "| koniec CPU przed drain maks. (linie) | %d |" % mx("cpu"),
               "| blity maks. / sloty maks. | %d / %d |" % (mx("blk"), mx("slots")), "| BOB-y maks. / pierscienie w oknie maks. | %d / %d |" % (mx("bobs"), mx("rings")),
               "| spoznione ramki (late) / zwolnienia (slow) | %d / %d |" % (sm("late"), mx("slow")),
               "| histogram linii konca (kubelki po 40 linii) | %s |" % ".".join(map(str, hist)),
               "| liczniki bledow: unm, punm, drop, pto, rlo, skip, ae, odl (maks.) | %s |" % ", ".join(
                   "%s=%d" % (k, mx(k)) for k in ("unm", "punm", "drop", "pto", "rlo", "skip", "ae", "odl"))]
        rep["frame"] = {"tick_max_lines": mx("tick"), "render_max_lines": mx("rnd"), "end_max_lines": mx("end"), "late": sm("late"),
                        "slots_max": mx("slots"), "stat_rows": len(stat)}
    elif tick_max is not None:
        md.append("Najdluzszy core_tick: %d linii rastra (%.2f ms; ramka PAL = 312,5 linii)." % (tick_max, tick_max * 0.064))
        rep["frame"] = {"tick_max_lines": tick_max}
    else:
        md.append("brak danych (brak logu rozruchu)")
    md.append("")

    ctx.build_dir.mkdir(parents=True, exist_ok=True)
    (ctx.build_dir / "report.md").write_text("\n".join(md), encoding="utf-8", newline="\n")
    (ctx.build_dir / "report.json").write_text(json.dumps(rep, indent=1, sort_keys=True, default=str), encoding="utf-8", newline="\n")
    ctx.out["report"] = ctx.build_dir / "report.md"
    ctx.log("      %s" % (ctx.build_dir / "report.md").relative_to(ctx.root))
