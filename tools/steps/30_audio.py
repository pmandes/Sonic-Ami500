"""Krok 30 buildu: audio (docs/plan-platforma.md par. 10.1) - fale, muzyka .spm, bank SFX.

Wejscie: --assets sms: albo konwersja ze zrodel lokalnych (plik SID i slad PSG poza repo: SONIC_SID / SONIC_SFX_REF albo klucze
sonic_sid / sfx_ref w local/paths.json, tools/localpaths.py; do tego ROM SMS w assets/rom/sms), albo - gdy zrodel brak albo
ustawiono SONIC_PREBUILT=1 - gotowy wynik konwersji z katalogu music/ (tools/update_prebuilt.py odswieza go ze zrodel; wynik
bajt w bajt ten sam). --assets fixture: dane syntetyczne, bez ROM-u.
Wyjscie (build/<profil>/assets/): waves.bin (Chip), waves_tab.bin, music_XX.spm (XX = najnizszy numer SMS utworu; bossy $0B-$0D = jeden plik music_0b), sfx.bin,
pakiet hacktro: htmus.spm, htwtab.bin, htwaves.bin (Chip), htgfx.bin (tools/gen_htgfx.py) + podkatalog ht/ (ctx.out['ht_files']),
audio_manifest.json, include/gen/audio.i. ctx.out['audio_files'] = [{'name', 'path', 'chip' (0/1), 'size'}],
ctx.out['audio_manifest'] = slownik z rozmiarami i bledami stroju (dla raportu kroku 80).

Uzycie samodzielne: python tools/steps/30_audio.py [--assets sms|fixture] [--out DIR]
"""
from __future__ import annotations

import os
import shutil
import sys
from pathlib import Path

NAME = "audio (fale, muzyka SID -> .spm, efekty PSG -> SFX)"
RUN_IN_TEST = True

ROOT = Path(__file__).resolve().parents[2]
CHIP_FILES = {"waves.bin"}


def run(ctx) -> None:
    root = Path(getattr(ctx, "root", ROOT))
    sys.path.insert(0, str(root))
    from tools.audio import fixture, pack_audio, sid2paula  # noqa: PLC0415
    profile = getattr(ctx, "profile", "ocs")
    kind = getattr(ctx, "assets", "sms")
    out = Path(getattr(ctx, "assets_dir", None) or root / "build" / profile / "assets")
    log = getattr(ctx, "log", print)
    sid = None
    prebuilt = None                                          # (man, ht) z music/, gdy zrodel brak
    if kind == "fixture":
        man = fixture.build(out)
    else:
        from tools.audio import psg2paula  # noqa: PLC0415
        sid = sid2paula.sid_file()
        forced = os.environ.get("SONIC_PREBUILT", "").strip() not in ("", "0", "no", "false")
        if sid is not None and psg2paula.sfx_ref() is not None and not forced:
            log("  audio: konwersja ze zrodel lokalnych (SID, slad PSG)")
            man = pack_audio.build_audio(out, sid)
        elif pack_audio.prebuilt_available():
            log("  audio: gotowe dane z music/ (brak zrodel SID/PSG albo SONIC_PREBUILT=1)")
            prebuilt = pack_audio.load_prebuilt(out)
            man = prebuilt[0]
        else:
            raise RuntimeError("brak zrodel audio (SONIC_SID, SONIC_SFX_REF) i kompletnych gotowych danych music/")
    ht = None
    if not getattr(ctx, "test", None):                       # pakiet muzyki hacktro (poza bankiem gry): tylko budowa gry
        if prebuilt:
            ht = prebuilt[1]
        else:
            ht = pack_audio.write_hacktro(out, fixture.hacktro_item() if kind == "fixture" else pack_audio.hacktro_item(sid))
        from tools import gen_htgfx  # noqa: PLC0415
        gfx = out / "htgfx.bin"                              # grafika hacktro (font scrollera + logo), wlasna, deterministyczna
        gfx.write_bytes(gen_htgfx.build(root))
        log("  htgfx: logo z zrodla: %s" % gen_htgfx.LAST_SOURCE)
        ht["files"].append({"name": gfx.name, "path": gfx, "chip": 0, "size": gfx.stat().st_size})
    man.pop("pool", None)
    gen = root / "include" / "gen"
    gen.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(out / "audio.i", gen / "audio.i")
    names = ["waves.bin", "waves_tab.bin", "sfx.bin"] + [m["file"] for m in man["music"]]
    files = []
    for n in names:
        p = out / n
        if p.is_file():
            files.append({"name": n, "path": p, "chip": 1 if n in CHIP_FILES else 0, "size": p.stat().st_size})
    if hasattr(ctx, "out"):
        ctx.out["audio_files"] = files
        ctx.out["audio_manifest"] = man
        ctx.out["ht_files"] = ht["files"] if ht else []
    for line in pack_audio.report_lines(man):
        log("  " + line)
    if ht:
        log("  pakiet hacktro (poza bankiem gry):")
        for line in pack_audio.report_lines(ht["man"]):
            log("    " + line)


if __name__ == "__main__":
    import argparse

    class _Ctx:
        root = ROOT
        profile = "ocs"
        assets = "sms"
        out: dict = {}

    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--assets", choices=("sms", "fixture"), default="sms")
    ap.add_argument("--out")
    a = ap.parse_args()
    c = _Ctx()
    c.assets = a.assets
    if a.out:
        c.assets_dir = a.out
    c.out = {}
    run(c)
