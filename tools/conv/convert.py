"""Konwersja modelu logicznego -> pliki zasobow Amigi build/<profil>/assets/*.bin + include/gen/assets.i + raport + podglady.

Uzycie: python -m tools.conv.convert --assets fixture|sms [--profile ocs] [--model DIR] [--sonic-variants plausible]
Wywolywane tez z tools/steps/20_gfx.py (run(ctx)).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import numpy as np

from . import bobs, cells, hud, palette, screens
from .model import ROOT, Model, load_model

# Manifest plikow: (plik, klasa pamieci: 1 = Chip, 0 = dowolna). Identyfikatory plikow na dysku nadaje tools/build.py.
MANIFEST = [
    ("cells.bin", 1), ("patches.bin", 1), ("prio_masks.bin", 1), ("bobdata.bin", 1),
    ("blk2cell.bin", 0), ("cellprio.bin", 0), ("prio_cols.bin", 0), ("ringbits.bin", 0), ("patchtab.bin", 0),
    ("layout.bin", 0), ("pal_sms.bin", 0), ("pal_ami.bin", 0), ("sms2ami.bin", 0), ("fade.bin", 0), ("hud.bin", 0),
    ("frames.bin", 0), ("sonic.bin", 0), ("lut_zone.bin", 0), ("lut_sign.bin", 0), ("lut_spr.bin", 0),
    ("sonic_lut.bin", 0), ("sonic_maps.bin", 0), ("thrown.bin", 0),
    ("scr_score.bin", 0, "keep"), ("scr_over.bin", 0, "keep"),     # ekrany wyniku i game over (WP-P9): pamiec ogolna, trzymane spakowane ZX0 (flaga "keep packed" - ustali P8a), rozpakowanie do bufora tylnego (screen_load_zx0)
]


def _even(b: bytes) -> bytes:
    return b + b"\0" if len(b) & 1 else b


def convert(m: Model, out: Path, asm_inc: Path | None, cells_scope: str = "used", sonic_variants: str = "exact") -> dict:
    out.mkdir(parents=True, exist_ok=True)
    cs = cells.build_cells(m, cells_scope)
    fs = bobs.build_frames(m, sonic_variants)
    chip, son = fs.pools()
    files: dict[str, bytes] = {
        "cells.bin": cells.cells_bin(cs), "patches.bin": cells.patches_bin(cs), "prio_masks.bin": cells.prio_masks_bin(cs),
        "bobdata.bin": chip, "blk2cell.bin": cells.blk2cell_bin(cs), "cellprio.bin": cs.cellprio.tobytes(),
        "prio_cols.bin": cs.prio_cols, "ringbits.bin": cs.ring_bits.tobytes(), "patchtab.bin": cells.patchtab_bin(cs, fs.patch_prio),
        "layout.bin": m.layout.astype(np.uint8).tobytes(), "pal_sms.bin": bytes(m.pal_start),
        "pal_ami.bin": palette.pal_ami_bytes(m.pal_start), "sms2ami.bin": palette.sms2ami_bytes(),
        "fade.bin": palette.fade_bytes(), "hud.bin": hud.hud_bin(m), "frames.bin": fs.table_bin(), "sonic.bin": son,
        "lut_spr.bin": fs.spr_bin(), "sonic_lut.bin": fs.sonic_lut_bin(), "sonic_maps.bin": fs.sonic_maps_bin(), "thrown.bin": fs.thrown_bin(),
    }
    if m.screens is None:
        raise ValueError("model bez screens.npz (ekrany wyniku / game over, WP-P9)")
    files.update(screens.build_all(m.screens))
    consts: dict[str, int] = {"SCR_IMG_SIZE": screens.IMG_SIZE, "SCR_IMG_ROW": screens.ROW_BYTES}
    for kind in ("zone", "sign"):
        data, base, ln = fs.lut_bin(kind)
        files["lut_" + kind + ".bin"] = data
        consts["LUT_%s_BASE" % kind.upper()] = base
        consts["LUT_%s_LEN" % kind.upper()] = ln
    for k in list(files):
        files[k] = _even(files[k])
        (out / k).write_bytes(files[k])
    # pliki pomocnicze testow (poza manifestem dysku): palety ekranow wyniku i game over (w grze palete daje rdzen w rs_palette)
    for k, pal in (("pal_score.bin", m.pal_score), ("pal_over.bin", m.pal_game_over)):
        if pal is not None:
            (out / k).write_bytes(bytes(pal))
    # test sciezki ZX0 (WP-P9): prawdziwe strumienie ZX0 (salvador, ten sam format co loader); poza manifestem dysku
    from tools import zx0
    for src, dst in (("scr_score.bin", "scr_score_zx0.bin"), ("scr_over.bin", "scr_over_zx0.bin")):
        (out / dst).write_bytes(_even(zx0.compress(files[src])))
    names = [k for k, _, *__ in MANIFEST]
    assert set(names) == set(files), set(names) ^ set(files)
    (out / "manifest.json").write_text(json.dumps([{"file": k, "chip": c, "size": len(files[k])} for k, c, *__ in MANIFEST], indent=1),
                                       encoding="utf-8", newline="\n")
    # --- stale ---
    consts.update({
        "CELL_BYTES": cells.CELL_BYTES, "NCELLS": cs.n, "NBLOCKS": m.n_blocks, "LAYOUT_W": int(m.layout.shape[1]),
        "LAYOUT_H": int(m.layout.shape[0]), "NPRIO": len(cs.prio_cells), "PRIOCOLS_BYTES": len(cs.prio_cols),
        "NPATCH": len(cs.patch_images), "PATCHTAB_N": len(cs.patch_tab), "PATCHTAB_ENTRY": cells.PATCHTAB_ENT,
        "NFRAMES": len(fs.frames), "FRAME_ENTRY": 16, "BOBDATA_SIZE": len(chip), "SONICDATA_SIZE": len(son),
        "SONIC_LUT_N": int(fs.sonic_lut.size), "N_THROWN": len(fs.thrown), "N_SONIC_FRAMES": bobs.N_SONIC,
        "NGLYPHS": len(hud.model_glyphs(m)), "GLYPH_BYTES": 64, "ICON_BASE": fs.icon_base,
        "SPR_LUT_ZONE": 0, "SPR_LUT_SIGN": 256,        # lut_spr.bin: [zestaw][kafel] -> frame_id (kind 2, art 0)
        "ICON_TILE0": 0x5C,                            # kind 2, art 2: id = ICON_BASE + rs_icon_id*2 + (kafel - ICON_TILE0)/2
    })
    consts.update(hud.layout_consts(m.hud))
    consts.update(fs.stats())
    for i, nm in enumerate(cs.patch_names):
        consts["PATCH_" + nm] = i
    for nm, fid in fs.names.items():
        consts["FRAME_" + re.sub(r"\W", "_", nm)] = fid
    sizes = {"SZ_" + k.split(".")[0].upper(): len(v) for k, v in files.items()}   # rozmiary pul zawieraja +2 B zapasu na koncu
    consts.update(sizes)
    if asm_inc is not None:
        asm_inc.parent.mkdir(parents=True, exist_ok=True)
        txt = write_assets_i(consts, m)
        asm_inc.write_text(txt, encoding="utf-8", newline="\n")
        (out / "assets.i").write_text(txt, encoding="utf-8", newline="\n")
    else:
        (out / "assets.i").write_text(write_assets_i(consts, m), encoding="utf-8", newline="\n")
    rep = make_report(m, cs, fs, files)
    (out / "report.md").write_text(rep, encoding="utf-8", newline="\n")
    return {"cells": cs, "frames": fs, "files": files, "consts": consts, "report": rep}


def write_assets_i(consts: dict[str, int], m: Model) -> str:
    """include/gen/assets.i (generowany; poza gitem). Skladnia vasm Motorola."""
    lines = ["; assets.i - GENEROWANY przez tools/conv/convert.py (nie edytowac, poza gitem)",
             "; model: %s ; cell/frame/patch id wg docs/plan-platforma.md par. 5.5, 6.2" % m.name, ""]
    for k, v in consts.items():
        lines.append("%-28s equ %d" % (k, v))
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------------------------------------------
# raport i podglady
# ---------------------------------------------------------------------------------------------------------------
def make_report(m: Model, cs: cells.CellSet, fs: bobs.FrameSet, files: dict[str, bytes]) -> str:
    z = cells.build_cells(m, "zone")
    zn = cells.build_cells(m, "zone", False)
    un = cells.build_cells(m, "used", False)
    sg = fs.sign_garbage
    L = ["# Raport konwersji grafiki (%s)" % m.name, "",
         "## Komorki", "",
         "- komorki uzyte (bloki z ukladu + osiagalne przez XOR 01:4E21): **%d** (plan: 115 dla GHZ1), w tym priorytetu (maski): **%d**"
         % (cs.n, len(cs.prio_cells)),
         "- te same bloki bez rozdzielania komorek wg priorytetu (jak w planie): **%d**; cala strefa (%d blokow): %d bez rozdzielenia"
         " / %d z rozdzieleniem, priorytet w strefie: %d (plan: 174 / ~31)"
         % (un.n, m.n_blocks, zn.n, z.n, len(z.prio_cells)),
         "- bloki z priorytetem: %d; kolumny ukladu z priorytetem: %d z %d"
         % (int(cs.block_prio.sum()), int(np.unpackbits(np.frombuffer(cs.prio_cols, np.uint8))[:m.layout.shape[1]].sum()),
            m.layout.shape[1]),
         "- bloki z pierscieniem: %d" % int((cs.ring_bits != 0).sum()),
         "- lata: %d komorek (6 klatek pierscienia + pusta + %d czworek kwiatow)" % (len(cs.patch_images), len(cs.patch_tab) - 1),
         "", "## Klatki BOB", "", bobs.report(fs), "",
         "- obiekty strefy rysowane kaflami tabliczki (po 01:5F2D): %d nowych klatek, %d B Chip -> %s" % (
             sg[0], sg[1], "zlozone (limit %d B)" % bobs.SIGN_GARBAGE_LIMIT if sg[2] else
             "NIE zlozone (> %d B): odstepstwo, w tym stanie obiekty zostaja bez klatki" % bobs.SIGN_GARBAGE_LIMIT),
         "- maksima: " + ", ".join("%s=%d" % kv for kv in fs.stats().items()),
         "", "## Odstepstwa (do K6)", "",
         "- Kolejnosc warstw: na SMS Sonic jest nad HUD-em, a HUD nad obiektami; na Amidze HUD (sprite'y sprzetowe) jest zawsze "
         "na wierzchu, a refrender rysuje HUD na koncu - obiekty i Sonic nie moga go zaslonic.",
         "- Brak limitu 8 sprite'ow w linii; plynne przycinanie na krawedziach okna (K5).",
         "", "## Pliki", "", "| plik | B |", "| --- | ---: |"]
    for k, _, *__ in MANIFEST:
        L.append("| %s | %d |" % (k, len(files[k])))
    L.append("| razem | %d |" % sum(len(v) for v in files.values()))
    chip = sum(len(files[k]) for k, c, *__ in MANIFEST if c)
    slow = sum(len(files[k]) for k, c, *__ in MANIFEST if not c)
    L.append("")
    L.append("Chip (cells + patches + prio_masks + bobdata): %d B = %.1f KiB; pamiec ogolna (reszta, w tym klatki Sonica): %d B = %.1f KiB"
             % (chip, chip / 1024, slow, slow / 1024))
    return "\n".join(L) + "\n"


def previews(m: Model, res: dict, out_png: Path) -> None:
    """Arkusze kontrolne: komorki, klatki (PNG w build/<profil>/preview)."""
    from PIL import Image
    out_png.mkdir(parents=True, exist_ok=True)
    rgb = palette.palette_rgb(m.pal_start)
    cs, fs = res["cells"], res["frames"]
    cols = 16
    rows = (cs.n + cols - 1) // cols
    sheet = np.full((rows * 18 + 2, cols * 18 + 2, 3), 40, np.uint8)
    for i, im in enumerate(cs.images):
        r, c = divmod(i, cols)
        sheet[2 + r * 18:2 + r * 18 + 16, 2 + c * 18:2 + c * 18 + 16] = rgb[im]
    Image.fromarray(sheet).resize((sheet.shape[1] * 2, sheet.shape[0] * 2), Image.NEAREST).save(out_png / "cells.png")
    fr = [f for f in fs.frames[1:] if f.w]
    cellw, cellh = 52, 36
    cols = 20
    rows = (len(fr) + cols - 1) // cols
    sheet = np.full((rows * cellh + 2, cols * cellw + 2, 3), 40, np.uint8)
    for i, f in enumerate(fr):
        px = bobs.decode_frame(f)
        r, c = divmod(i, cols)
        y0, x0 = 2 + r * cellh, 2 + c * cellw
        sub = sheet[y0:y0 + min(px.shape[0], cellh - 2), x0:x0 + min(px.shape[1], cellw - 2)]
        pxs = px[:sub.shape[0], :sub.shape[1]]
        sub[:] = np.where((pxs != 0)[..., None], rgb[pxs], sub)
    Image.fromarray(sheet).resize((sheet.shape[1] * 2, sheet.shape[0] * 2), Image.NEAREST).save(out_png / "frames.png")


def model_dir_for(assets: str, root: Path = ROOT) -> Path:
    return root / "build" / ("fixture" / Path("model") if assets == "fixture" else Path("sms") / "ghz1")


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--assets", choices=("fixture", "sms"), default="fixture")
    ap.add_argument("--profile", default="ocs")
    ap.add_argument("--model", default=None, help="katalog modelu (domyslnie wg --assets)")
    ap.add_argument("--sonic-variants", choices=bobs.VARIANTS, default="exact")
    ap.add_argument("--cells-scope", choices=("zone", "used"), default="used")
    a = ap.parse_args(argv)
    if hasattr(sys.stdout, 'reconfigure'):
        sys.stdout.reconfigure(encoding='utf-8')
    md = Path(a.model) if a.model else model_dir_for(a.assets)
    if a.assets == "fixture":
        from . import fixture
        fixture.main(["--out", str(md)])
    m = load_model(md)
    out = ROOT / "build" / a.profile / "assets"
    res = convert(m, out, ROOT / "include" / "gen" / "assets.i", a.cells_scope, a.sonic_variants)
    previews(m, res, ROOT / "build" / a.profile / "preview")
    print(res["report"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
