"""Krok 20 - konwersja grafiki: model logiczny -> build/<profil>/assets/*.bin + include/gen/assets.i + raport + podglady.

Wejscie: ctx.out['model_dir'] (z kroku 10) albo domyslnie build/fixture/model (assets=fixture) / build/sms/ghz1 (sms).
Wyjscie: ctx.out['assets_dir'], ctx.out['gfx_files'] = [{'name', 'path', 'chip' (0/1), 'size'}], ctx.out['gfx_report'].
Pliki zawsze w build/<profil>/assets (rowniez przy --test), include/gen/assets.i jest jedynym zrodlem stalych zasobow.
"""
from __future__ import annotations

import sys
from pathlib import Path

NAME = "konwersja grafiki (komorki, BOB-y, HUD, palety)"
RUN_IN_TEST = True


def _build_acts(ctx, out: Path, res: dict) -> list[dict]:
    """Pliki aktow (docs/pelna-gra.md par. 1.1): modele brakujacych poziomow (cache), potem act_XX/cel_XX/bob_XX do `out`.

    Zwraca liste {level, name, act, cel, bob (sciezki), music: [(numer SMS, rola)], stats}. Pula klatek Sonica musi byc taka sama
    w kazdym akcie i w rezydentnym sonic.bin (res['files'])."""
    from tools.conv import actpack  # noqa: PLC0415
    from tools.conv.model import load_model  # noqa: PLC0415
    from tools.core import pack_coredata  # noqa: PLC0415
    from tools.sms import decode_level, levels, obj_catalog  # noqa: PLC0415
    from tools.sms.rom import Rom  # noqa: PLC0415
    rom = Rom.load()
    lvls = levels.act_levels()
    failed: list[tuple[int, str]] = []
    built = []
    for lv in lvls:                                               # poziom bez modelu (decode_level.py, pakiet C) = glosne pominiecie, nie blad
        try:
            if levels.ensure_model(rom, lv):
                built.append(levels.level_name(lv))
        except Exception as e:  # noqa: BLE001
            failed.append((lv, "%s: %s" % (type(e).__name__, e)))
            ctx.log("  !!! UWAGA: poziom $%02X (%s) POMINIETY - model sie nie buduje: %s" % (lv, levels.level_name(lv), failed[-1][1]))
    if built:
        ctx.log("  modele SMS: zbudowano %s (reszta z cache)" % ", ".join(built))
    ctx.out["act_levels_failed"] = failed
    if failed:                                                     # od E0-A krok 3 modele wszystkich poziomow sie buduja: blad modelu = blad budowy
        raise RuntimeError("modele poziomow sie nie buduja: " + "; ".join("$%02X %s" % f for f in failed))
    lvls = [lv for lv in lvls if lv not in {f[0] for f in failed}]
    acts = []
    for lv in lvls:
        m = load_model(levels.model_dir(lv))
        hdr = decode_level.parse_header(rom, lv)
        lvl_bytes, _ = pack_coredata.build_level(rom, lv)          # wlasciciel: pakiet C (uklad danych poziomu wg par. 1.3)
        oc = m.meta.get("obj_catalog", {})                         # typy obiektow aktu (z domknieciem) i znacznik bossa - tools/sms/obj_catalog.py
        music = obj_catalog.act_music(lv, hdr.level_flags[4], set(oc.get("types", [])), bool(oc.get("has_boss")))   # nr SMS: naglowek +$24, boss, szmaragd
        a = actpack.build_act(m, lv, lvl_bytes, music, (hdr.width, hdr.height))
        if a.sonic_pool != res["files"]["sonic.bin"][:len(a.sonic_pool)]:
            raise RuntimeError("akt $%02X: pula klatek Sonica rozna od rezydentnego sonic.bin" % lv)
        e = {"level": lv, "name": levels.level_name(lv), "music": music,
             "stats": {"cells": a.n_cells, "prio": a.n_prio, "patches": a.n_patch, "frames": a.n_frames,
                                  "object_frames": a.n_object_frames, "types": m.meta.get("obj_catalog", {}).get("types", []),
                                  "without_maps": m.meta.get("obj_catalog", {}).get("without_maps", {})}}
        for role, data in (("act", a.act), ("cel", a.cel), ("bob", a.bob)):
            p = out / ("%s_%02x.bin" % (role, lv))
            p.write_bytes(data)
            e[role] = p
        acts.append(e)
    ctx.log("  akty: %s" % ", ".join("%s (komorki %d+%d, klatki obiektow %d)" % (e["name"], e["stats"]["cells"], e["stats"]["prio"], e["stats"]["object_frames"])
                                    for e in acts))
    return acts


def run(ctx) -> None:
    sys.path.insert(0, str(ctx.root))
    from tools.conv import convert  # noqa: PLC0415
    from tools.conv.model import load_model  # noqa: PLC0415
    md = ctx.out.get("model_dir") or convert.model_dir_for(ctx.assets, ctx.root)
    md = Path(md)
    if not (md / "model.json").exists():
        raise RuntimeError("brak modelu logicznego w %s (krok 10 / tools/sms/build_model.py)" % md)
    m = load_model(md)
    out = ctx.root / "build" / ctx.profile / "assets"
    res = convert.convert(m, out, ctx.root / "include" / "gen" / "assets.i")
    convert.previews(m, res, ctx.root / "build" / ctx.profile / "preview")
    # ekran ladowania (issue #3): obraz z glifami z ROM-u (sms) albo z czcionki zastepczej (fixture) -> build/<profil>/loadscr.zx0
    # + include/gen/loadscr.i; oba poza gitem, doczytywane przez src/platform/loadscr.s (incbin przez -I build_dir)
    from tools.conv import loadscr  # noqa: PLC0415
    if ctx.assets != "fixture" and not (m.screens and "bg_tiles" in m.screens):
        raise RuntimeError("model sms bez screens.npz / bg_tiles: ekran ladowania potrzebuje kafli czcionki (tools/sms/build_model.py)")
    ls = loadscr.build(None if ctx.assets == "fixture" else m.screens["bg_tiles"], ctx.build_dir, ctx.root / "include" / "gen",
                       ctx.root / "build" / ctx.profile / "preview" / "loadscr.png")
    ctx.log("  ekran ladowania: %d B obrazu -> %d B ZX0 (%s)" % (ls["raw"], ls["packed"], "czcionka zastepcza" if ctx.assets == "fixture" else "czcionka z ROM"))
    # ekran tytulowy (issue #5): obraz tla (ZX0 "keep") + lata, paleta i animacja (title.bin); z ROM-u (sms) albo wlasny syntetyczny (fixture)
    from tools.conv import title  # noqa: PLC0415
    tt = title.build(ctx.assets, out)
    title.preview(tt["title"], ctx.root / "build" / ctx.profile / "preview" / "title.png", 1)
    ctx.log("  ekran tytulowy: obraz %d B, dane %d B (%s)" % (len(tt["files"]["scr_title.bin"]), len(tt["files"]["title.bin"]),
                                                             "syntetyczny" if ctx.assets == "fixture" else "z ROM"))
    # mapa swiata (issue #6): obraz tla (ZX0 "keep") + lata (napis strefy, cyfry zyc, stany znacznika), paleta, tablice poziomow (map.bin)
    from tools.conv import worldmap  # noqa: PLC0415
    wmr = worldmap.build(ctx.assets, out)
    worldmap.preview(wmr["map"], ctx.root / "build" / ctx.profile / "preview" / "worldmap.png", 0, 3, True)
    ctx.log("  mapa swiata: obraz %d B, dane %d B (%s)" % (len(wmr["files"]["scr_map.bin"]), len(wmr["files"]["map.bin"]),
                                                          "syntetyczna" if ctx.assets == "fixture" else "z ROM"))
    # E1M: ekran wyniku etapu specjalnego, ekran kontynuacji, ikony (szmaragdy / kontynuacje); Robotnik akcji mapy (scr_robo.bin: ramki i maska priorytetu)
    from tools.conv import screens as cscreens  # noqa: PLC0415
    spf, spm = cscreens.build_special(ctx.assets)
    for k, v in spf.items():
        (out / k).write_bytes(v)
    ctx.log("  ekrany E1M: wynik etapu, kontynuacja, ikony (%s)" % ("syntetyczne" if ctx.assets == "fixture" else "z ROM"))
    # E8: ekrany zakonczenia (rs_screen 6-8): 3 obrazy tla ZX0 "keep" + dane sprite'ow / nakladek end_gfx.bin (ZX0 "keep", rozpakowywane do scroll_clean)
    from tools.conv import ending as cending  # noqa: PLC0415
    enf, _ende = cending.build(ctx.assets)
    for k, v in enf.items():
        (out / k).write_bytes(v)
    ctx.log("  ekrany E8: obraz konca (2 mapy), napisy, dane sprite'ow/nakladek %d B (%s)" % (len(enf["end_gfx.bin"]), "syntetyczne" if ctx.assets == "fixture" else "z ROM"))
    ctx.out["assets_dir"] = out
    ctx.out["act_files"] = _build_acts(ctx, out, res) if ctx.assets != "fixture" else []
    ctx.out["gfx_files"] = [{"name": k, "path": out / k, "chip": c, "size": len(res["files"][k]),
                              "pack": (rest[0] if rest else "auto")} for k, c, *rest in convert.MANIFEST]   # krotka (nazwa, chip[, "keep"])
    ctx.out["gfx_files"] += [{"name": "scr_title.bin", "path": out / "scr_title.bin", "chip": 0, "size": len(tt["files"]["scr_title.bin"]), "pack": "keep"},
                             {"name": "title.bin", "path": out / "title.bin", "chip": 0, "size": len(tt["files"]["title.bin"]), "pack": "auto"},
                             {"name": "scr_map.bin", "path": out / "scr_map.bin", "chip": 0, "size": len(wmr["files"]["scr_map.bin"]), "pack": "keep"},
                             {"name": "map.bin", "path": out / "map.bin", "chip": 0, "size": len(wmr["files"]["map.bin"]), "pack": "auto"},
                             # E0-D: mapa swiata 2 (poziomy 9-17): obraz ZX0 "keep" + dane w tym samym formacie co map.bin
                             {"name": "scr_map2.bin", "path": out / "scr_map2.bin", "chip": 0, "size": len(wmr["files"]["scr_map2.bin"]), "pack": "keep"},
                             {"name": "map2.bin", "path": out / "map2.bin", "chip": 0, "size": len(wmr["files"]["map2.bin"]), "pack": "auto"},
                             # E1M: ekrany 4 (wynik etapu specjalnego) i 5 (kontynuacja) = obrazy ZX0 "keep"; ikony 2 x 160 B; Robotnik mapy ZX0 "keep" (do scroll_clean)
                             {"name": "scr_sstally.bin", "path": out / "scr_sstally.bin", "chip": 0, "size": len(spf["scr_sstally.bin"]), "pack": "keep"},
                             {"name": "scr_cont.bin", "path": out / "scr_cont.bin", "chip": 0, "size": len(spf["scr_cont.bin"]), "pack": "keep"},
                             {"name": "icons.bin", "path": out / "icons.bin", "chip": 0, "size": len(spf["icons.bin"]), "pack": "auto"},
                             {"name": "scr_robo.bin", "path": out / "scr_robo.bin", "chip": 0, "size": len(wmr["files"]["scr_robo.bin"]), "pack": "keep"}]
    ctx.out["gfx_files"] += [{"name": k, "path": out / k, "chip": 0, "size": len(v), "pack": "keep"} for k, v in enf.items()]   # E8
    ctx.out["gfx_report"] = out / "report.md"
    cs, fs = res["cells"], res["frames"]
    chip = sum(f["size"] for f in ctx.out["gfx_files"] if f["chip"])
    ctx.log("  komorki: %d (priorytet %d), klatki BOB: %d, Chip: %.1f KiB, razem: %.1f KiB" % (
        cs.n, len(cs.prio_cells), len(fs.frames) - 1, chip / 1024, sum(f["size"] for f in ctx.out["gfx_files"]) / 1024))
