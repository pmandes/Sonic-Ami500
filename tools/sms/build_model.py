#!/usr/bin/env python3
"""Buduje model logiczny zasobow poziomu (domyslnie GHZ1) z ROM-u SMS do katalogu build/sms/<nazwa> (poza gitem).

Cache i budowa wielu poziomow: tools/sms/levels.py (ensure_model). Parametr --level przyjmuje numer g_level ($00-$23).

Uzycie:
  python tools/sms/build_model.py --sms-rom "<sciezka do .sms>" [--level 0x01] [--out build/sms/ghz1]

Wynik (opis formatow: docs/zasoby-sms.md):
  model.json            wersja formatu, SHA ROM-u, adresy zrodlowe, wymiary, kamera, start, cykl palety, obiekty, katalog map,
                        sumy SHA-256 plikow
  bg_tiles.npy          uint8 [256, 8, 8]   kafle tla, indeksy 0-15
  spr_tiles_zone.npy    uint8 [128, 8, 8]   kafle sprite'ow strefy ($00-$7F)
  spr_tiles_common.npy  uint8 [64, 8, 8]    wspolne kafle sprite'ow ($80-$BF; $B4-$BF nadpisuje klatka Sonica)
  sign_tiles.npy        uint8 [128, 8, 8]   grafika tabliczki (zastepuje $00-$7F)
  layout.npy            uint8 [16, 256]     uklad (numery blokow)       layout.bin = to samo, 4096 B
  blocks.npy            uint8 [184, 4, 4]   numery kafli bloku 32x32
  block_flags.npy       uint8 [256]         flagi blokow strefy (typ & $3F, b7 = priorytet)
  phys.npz              kolizje: vslide, hslide, ymagnet, ptr_sms, ptr_is_ram, ptr_none, profile_index, profiles, none_index
  sonic_r.npy, sonic_l.npy  uint8 [42, 32, 24]; ring_frames.npy uint8 [6, 16, 16]; special_codes.bin 256 B
  mon_icons.npy         uint8 [8, 16, 16]
  palettes.npz          start, cycle, sign, game_over, score (bajty SMS) oraz *_rgb
  screens.npz           kafle i mapy ekranow wyniku i game over
  *.bin                 header.bin (40 B), objects.bin, rows_above.bin (1 KiB), obj_bounds.npy, sonic_region.bin
  level.png, sonic.png, sprites.png  podglady kontrolne
"""
from __future__ import annotations

import argparse
import hashlib
import json
import platform
import sys
import time
from pathlib import Path

import numpy as np
from PIL import Image

if __package__ in (None, ""):      # uruchomienie jako skrypt: dodaj korzen repo do sciezki
    sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
    __package__ = "tools.sms"

from . import obj_catalog as ocat                    # noqa: E402
from . import decode_level as dlv                     # noqa: E402
from . import decode_objects as dob                   # noqa: E402
from . import decode_palettes as dpl                  # noqa: E402
from . import decode_phys as dph                      # noqa: E402
from . import decode_screens as dsc                   # noqa: E402
from . import decode_sonic as dso                     # noqa: E402
from .core_spans import core_spans, window            # noqa: E402
from .rom import DEFAULT_ROM, REPO_ROOT, ROM_SHA256, Rom, RomError  # noqa: E402

FORMAT_VERSION = 1


# ---------------------------------------------------------------------------------------------------------------
# podglady
# ---------------------------------------------------------------------------------------------------------------
def _sonic_tile_pair(sonic_frame: np.ndarray, t: int) -> np.ndarray:
    """Sprite 8x16 z kafli $B4+2m, $B5+2m klatki Sonica [32, 24]."""
    m = (t - 0xB4) // 2
    return sonic_frame[16 * (m // 3): 16 * (m // 3) + 16, 8 * (m % 3): 8 * (m % 3) + 8]


def _tile_pair(t: int, art_set: int, zone: np.ndarray, common: np.ndarray, sign: np.ndarray,
               sonic_frame: np.ndarray) -> np.ndarray:
    """Obraz 16x8 sprite'u (kafle t, t+1) wg pamieci kafli sprite'ow VDP: $00-$7F strefa albo tabliczka,
    $80-$BF wspolne, $B4-$BF klatka Sonica."""
    if 0xB4 <= t <= 0xBF:
        return _sonic_tile_pair(sonic_frame, t)

    def tile(n: int) -> np.ndarray:
        if n < 0x80:
            return (sign if art_set else zone)[n]
        if n < 0xC0:
            return common[n - 0x80]
        return np.zeros((8, 8), np.uint8)
    return np.vstack([tile(t), tile(t + 1)])


def render_map(e: dob.MapEntry, zone, common, sign, sonic_frame) -> np.ndarray:
    """Obraz mapy 48x48 (indeksy 0-15, 0 = przezroczysty)."""
    img = np.zeros((48, 48), np.uint8)
    for r in range(3):
        if e.data[6 * r] == 0xFF:
            break
        for c in range(6):
            t = e.data[6 * r + c]
            if t >= 0xFE:
                continue
            img[16 * r:16 * r + 16, 8 * c:8 * c + 8] = _tile_pair(t, e.art_set, zone, common, sign, sonic_frame)
    return img


def _sheet(images: list[np.ndarray], cols: int, cell: tuple[int, int], pal_rgb: np.ndarray, scale: int = 1) -> Image.Image:
    """Arkusz obrazow indeksowanych (0 = tlo w szachownicy) w siatce `cols` kolumn."""
    h, w = cell
    rows = (len(images) + cols - 1) // cols
    pad = 2
    out = np.zeros((rows * (h + pad) + pad, cols * (w + pad) + pad, 3), np.uint8)
    out[:] = (40, 40, 48)
    for i, im in enumerate(images):
        r, c = divmod(i, cols)
        y0, x0 = pad + r * (h + pad), pad + c * (w + pad)
        sub = np.zeros((h, w, 3), np.uint8)
        yy, xx = np.mgrid[0:h, 0:w]
        sub[:] = np.where(((yy // 4 + xx // 4) % 2)[..., None] == 0, 70, 90)
        ih, iw = im.shape
        px = pal_rgb[im]
        sub[:ih, :iw] = np.where((im != 0)[..., None], px, sub[:ih, :iw])
        out[y0:y0 + h, x0:x0 + w] = sub
    img = Image.fromarray(out)
    if scale > 1:
        img = img.resize((img.width * scale, img.height * scale), Image.NEAREST)
    return img


# ---------------------------------------------------------------------------------------------------------------
# glowna procedura
# ---------------------------------------------------------------------------------------------------------------
def build(rom: Rom, out: Path, level_index: int = 0, name: str = "ghz1") -> dict:
    """Dekoduje wszystkie zasoby, zapisuje pliki do `out`, zwraca slownik model.json."""
    out.mkdir(parents=True, exist_ok=True)
    sums: dict[str, dict] = {}
    written: list[str] = []          # jawna lista zapisanych plikow (sumy tylko z niej, nie z calego katalogu)

    def save_bytes(fname: str, data: bytes) -> None:
        (out / fname).write_bytes(data)
        written.append(fname)

    def save_npy(fname: str, arr: np.ndarray) -> None:
        np.save(out / fname, np.ascontiguousarray(arr))
        written.append(fname)

    lv = dlv.decode_level(rom, level_index)
    h = lv.header
    phys = dph.decode_phys(rom)
    sonic = dso.decode_sonic(rom, h.flags_idx)
    pal = dpl.decode_palettes(rom, h.pal_idx, h.cycle_index, h.cycle_count)
    art = dob.decode_sprite_art(rom, h.objart_bank, h.objart_addr)
    icons = dob.decode_icons(rom)
    bounds, funcs = dob.decode_activation(rom)
    catalog, cat_info = ocat.level_catalog(rom, [t for t, _, _ in lv.objects], h.flags_idx, level_index,
                                           objects=[(t, bx * 32, by * 32) for t, bx, by in lv.objects])   # mapy obiektow TEGO aktu
    legacy_addrs = {e.addr for e in dob.build_map_catalog(rom)}
    # grafika zestawow 2 (boss) i 3 (zapas): tylko gdy akt ma bossa (kod bossa wczytuje ja przez load_art)
    art2 = ocat.decode_art_at(rom, ocat.ARTS[cat_info["boss_arts"][0]]) if cat_info["boss_arts"] else None
    art3 = ocat.decode_art_at(rom, ocat.ARTS["spare"]) if cat_info["has_boss"] else None
    scr = dsc.decode_screens(rom)

    # --- kontrole spojnosci ---
    sonic_range = [(dso.REGION_FROM, dso.REGION_TO)]
    bad = [hex(e.addr) for e in catalog if e.addr in legacy_addrs and not dob.span_coverage(rom, e, sonic_range)]
    if bad:
        raise SystemExit(f"mapy sprite'ow czytane poza zakresami danych: {bad}")
    ring_tbl = dob.thrown_ring_table(rom)

    # --- pliki danych ---
    save_npy("bg_tiles.npy", lv.bg_tiles)
    save_npy("spr_tiles_zone.npy", art["zone"])
    save_npy("spr_tiles_common.npy", art["common"])
    save_npy("sign_tiles.npy", art["sign"])
    if art2 is not None:
        save_npy("spr_tiles_set2.npy", art2)             # zestaw 2: grafika bossa (load_art w kodzie bossa)
    if art3 is not None:
        save_npy("spr_tiles_set3.npy", art3)             # zestaw 3: grafika zapasowa (zwierzeta, kapsula) po smierci bossa
    save_npy("layout.npy", lv.layout)
    save_bytes("layout.bin", lv.layout.tobytes())
    save_npy("blocks.npy", lv.block_tiles)
    save_npy("block_flags.npy", np.frombuffer(lv.tile_flags, np.uint8))
    written.append("phys.npz")
    np.savez(out / "phys.npz", vslide=phys.vslide, hslide=phys.hslide, ymagnet=phys.ymagnet, ptr_sms=phys.ptr_sms,
             ptr_is_ram=phys.ptr_is_ram, ptr_none=phys.ptr_none, profile_index=phys.profile_index, profiles=phys.profiles,
             none_index=np.uint16(phys.none_index), profile_sms_addr=np.array(phys.profile_sms_addr, np.int32))
    save_npy("sonic_r.npy", sonic.right)
    save_npy("sonic_l.npy", sonic.left)
    save_npy("ring_frames.npy", sonic.ring_frames)
    save_bytes("special_codes.bin", sonic.special_codes)
    save_bytes("sonic_region.bin", sonic.region)
    save_npy("mon_icons.npy", icons)
    save_npy("obj_bounds.npy", bounds)
    save_bytes("header.bin", h.raw)
    save_bytes("objects.bin", lv.objects_raw)
    save_bytes("rows_above.bin", lv.rows_above)
    cyc = b"".join(pal["cycle"])
    written.append("palettes.npz")
    np.savez(out / "palettes.npz", start=np.frombuffer(pal["start"], np.uint8), cycle=np.frombuffer(cyc, np.uint8).reshape(-1, 16),
             sign=np.frombuffer(pal["sign"], np.uint8), game_over=np.frombuffer(pal["game_over"], np.uint8),
             score=np.frombuffer(pal["score"], np.uint8),
             start_rgb=dpl.pal_to_rgb(pal["start"]), sign_rgb=dpl.pal_to_rgb(pal["sign"]),
             cycle_rgb=dpl.pal_to_rgb(cyc).reshape(-1, 16, 3), game_over_rgb=dpl.pal_to_rgb(pal["game_over"]),
             score_rgb=dpl.pal_to_rgb(pal["score"]))
    sc_args = {"bg_tiles": scr["bg_tiles"]}
    for k, s in scr["screens"].items():
        sc_args[f"{k}_tile"], sc_args[f"{k}_attr"], sc_args[f"{k}_mask"] = s.tile, s.attr, s.mask
    written.append("screens.npz")
    np.savez(out / "screens.npz", **sc_args)

    # --- podglady (tylko build/, *.png w .gitignore) ---
    bg_rgb = dpl.pal_to_rgb(pal["start"][:16])
    Image.fromarray(dlv.render_level(lv, bg_rgb)).save(out / "level.png")
    written += ["level.png", "sonic.png", "sprites.png"]
    spr_rgb = dpl.pal_to_rgb(pal["start"][16:32])
    frames = list(sonic.right) + list(sonic.left)
    _sheet(frames, 14, (32, 24), spr_rgb, 2).save(out / "sonic.png")
    sign_rgb = dpl.pal_to_rgb(pal["sign"])
    ring_frame = {m: f for m, f in reversed(ring_tbl)}           # mapa -> klatka grafiki Sonica (pierwszy wpis tabeli)
    imgs = [render_map(e, art["zone"], art["common"], art["sign"],
                       sonic.left[ring_frame[e.addr]] if e.group == "thrown_ring" else sonic.right[0]) for e in catalog]
    # paleta sprite'ow: dla map tabliczki paleta tabliczki, dla reszty startowa; dwa przebiegi w jednym arkuszu
    rgbs = [sign_rgb if e.art_set else spr_rgb for e in catalog]
    sheet = _sheet(imgs, 10, (48, 48), spr_rgb, 2)
    # nadpisanie komorek tabliczki wlasna paleta
    for i, e in enumerate(catalog):
        if e.art_set:
            r, c = divmod(i, 10)
            sub = _sheet([imgs[i]], 1, (48, 48), rgbs[i], 2)
            sheet.paste(sub, (2 * (2 + c * 50) - 4, 2 * (2 + r * 50) - 4))
    sheet.save(out / "sprites.png")

    # --- model.json ---
    for fn in sorted(set(written)):
        b = (out / fn).read_bytes()
        sums[fn] = {"size": len(b), "sha256": hashlib.sha256(b).hexdigest()}
    w0, w1 = window()
    model = {
        "format_version": FORMAT_VERSION,
        "level": name,
        "rom": {"sha256": rom.sha256, "size": len(rom.data)},
        "tools": {"python": platform.python_version(), "numpy": np.__version__, "pillow": Image.__version__},
        "sources": {
            "header_table": "05:5580 (ROM $15580)", "header_rom_offset": h.rom_offset,
            "layout_rle_rom_offset": dlv.LAYOUT_BASE + h.layout_rel, "layout_rle_size": h.layout_size,
            "block_mapping_rom_offset": dlv.TILEMAP_BASE + h.tilemap_rel, "bg_art_rom_offset": lv.bg_art_off,
            "tile_flags_sms_addr": lv.tile_flags_addr, "object_list_rom_offset": dlv.OBJLIST_BASE + h.objlist_rel,
            "rows_above_rom_offset": dlv.ROWS_ABOVE_ROM,
            "sprite_art_zone_rom_offset": h.objart_bank * 0x4000 + h.objart_addr,
            "sprite_art_common_rom_offset": dob.SPR_COMMON_ART, "sign_art_rom_offset": dob.SIGNPOST_ART,
            "monitor_icons_rom_offset": dob.MONART, "sonic_art_right_rom_offset": dso.ART_RIGHT,
            "sonic_art_left_rom_offset": dso.ART_LEFT, "ring_art_sms_addr": f"0B:{dso.RING_ART_ADDR:04X}",
            "physics_sms_addr": dso.PHYSICS_ADDR, "obj_bounds_sms_addr": dob.OBJ_BOUNDS,
            "collision_profile_tables_sms_addr": list(dph.LUT_PUSH),
            "palette_start_sms_addr": pal["start_addr"], "palette_cycle_sms_addr": pal["cycle_addr"],
            "palette_sign_sms_addr": pal["sign_addr"],
        },
        "dimensions": {"layout_width": h.width, "layout_height": h.height, "n_blocks": lv.n_blocks,
                       "block_px": 32, "level_px": [h.width * 32, h.height * 32]},
        "camera": {"x_min": h.cam_x_min, "x_max": h.cam_x_max, "y_min": h.cam_y_min, "y_max": h.cam_y_max},
        "sonic_start": {"block": [h.start_bx, h.start_by], "px": [h.start_bx * 32, h.start_by * 32]},
        "header_hex": h.raw.hex(),
        "level_flags_hex": h.level_flags.hex(),
        "palette_cycle": {"every_frames": h.cycle_speed, "steps": h.cycle_count, "index": h.cycle_index,
                          "changed_entries": dpl.cycle_changed_entries(pal["start"], pal["cycle"]),
                          "start_hex": pal["start"].hex(), "cycle_hex": [c.hex() for c in pal["cycle"]],
                          "sign_hex": pal["sign"].hex(), "game_over_hex": pal["game_over"].hex(),
                          "score_hex": pal["score"].hex()},
        "obj_catalog": {"types": cat_info["types"], "boss_arts": cat_info["boss_arts"], "has_boss": cat_info["has_boss"],
                        "without_maps": cat_info["none"], "tiles": cat_info["tiles"], "pairs": cat_info["pairs"], "max_sprites": cat_info["max_sprites"],
                        "patch_quads": cat_info["patch_quads"], "runtime_blocks": cat_info["runtime_blocks"],
                        "flower_patches": cat_info["flower_patches"]},
        "objects": [{"slot": i + 1, "type": t, "type_name": dob.TYPE_NAMES.get(t, "?"), "bx": bx, "by": by,
                     "x": bx * 32, "y": by * 32} for i, (t, bx, by) in enumerate(lv.objects)],
        "object_count_with_sonic": lv.objects_raw[0],
        "object_spans_note": "OBJ_SPANS = zakresy danych GHZ1 w rdzeniu; mapy innych obiektow: tools/sms/obj_catalog.py",
        "object_spans": [{"addr": a, "len": n, "desc": d} for a, n, d in dob.OBJ_SPANS],
        "map_catalog": [{"addr": e.addr, "bytes": e.data.hex(), "used": e.used, "rows": e.rows, "group": e.group,
                         "types": e.types, "art_set": e.art_set, "zone": e.zone} for e in catalog],
        "thrown_rings": [{"map": m, "sonic_frame": f, "sonic_dir": dob.THROWN_RING_SONIC_DIR} for m, f in ring_tbl],
        "tile_patches": dob.decode_tile_patches(rom),
        "hud": dob.decode_hud(rom),
        "sign_art_header": dob.sign_hy_header(rom),
        "sonic": {"frames": dso.N_FRAMES, "left_own_frames": sonic.left_own, "physics_hex": sonic.physics.hex(),
                  "ring_map": list(sonic.ring_map), "anim_ptrs": sonic.anim_ptrs,
                  "special_codes_used": sorted({int(c) for c in sonic.special_codes}),
                  "maps": [{"addr": a, "len": n, "name": nm} for a, n, nm in dso.SONIC_MAPS]},
        "phys": {"profiles": int(len(phys.profiles)), "none_index": phys.none_index,
                 "ram_pointers": int(phys.ptr_is_ram.sum()), "none_pointers": int(phys.ptr_none.sum()), "tables": list(dph.PUSH_NAMES)},
        "screens": {k: {"rom_offset": s.rom_offset, "rle_len": s.rle_len, "cells": s.cells,
                        "written_cells": int(s.mask.sum())} for k, s in scr["screens"].items()},
        "core_rom": {"window": [w0, w1], "spans": [{"addr": a, "len": n, "desc": d} for a, n, d in core_spans()]},
        "files": sums,
    }
    (out / "model.json").write_text(json.dumps(model, indent=1, ensure_ascii=True) + "\n", encoding="utf-8", newline="\n")
    return model


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Model logiczny zasobow GHZ1 z ROM-u SMS (WP-R0)")
    ap.add_argument("--sms-rom", default=str(DEFAULT_ROM), help="plik ROM SMS (262144 B, SHA-256 6ad73896...a2458b)")
    ap.add_argument("--level", type=lambda x: int(x, 0), default=0, help="numer poziomu g_level $00-$23 (domyslnie 0 = GHZ1)")
    ap.add_argument("--out", default=None, help="katalog wyjsciowy (poza gitem; domyslnie build/sms/<nazwa poziomu>)")
    a = ap.parse_args(argv)
    t0 = time.perf_counter()
    try:
        rom = Rom.load(a.sms_rom)
    except RomError as e:
        print(f"BLAD: {e}", file=sys.stderr)
        return 1
    from . import levels                                  # noqa: PLC0415
    out = Path(a.out) if a.out else levels.model_dir(a.level)
    model = build(rom, out, a.level, levels.level_name(a.level))
    dt = time.perf_counter() - t0
    tot = sum(v["size"] for v in model["files"].values())
    print(f"model {levels.level_name(a.level).upper()} gotowy: {out} ({len(model['files'])} plikow, {tot} B) w {dt:.2f} s; "
          f"katalog map: {len(model['map_catalog'])}, obiektow: {len(model['objects'])}, blokow: {model['dimensions']['n_blocks']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
