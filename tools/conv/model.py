"""Model logiczny zasobow (wejscie konwerterow). Ten sam format zapisuje fixture.py i tools/sms/build_model.py
(opis: docs/zasoby-sms.md): katalog z model.json + plikami .npy.

Pola potrzebne konwerterom:
  bg_tiles [256,8,8]  blocks [N,4,4]  layout [H,W]  block_flags [256]  sonic_r/sonic_l [42,32,24]  ring_frames [6,16,16]
  mon_icons [8,16,16]  sign_tiles [128,8,8]  spr_tiles_zone [128,8,8]  spr_tiles_common [64,8,8]  palettes.npz (start)
  model.json: map_catalog, thrown_rings, sonic.maps, (opcjonalnie) flower_quads, hud_glyphs
Wszystko poza modelem fixture pochodzi z ROM-u i lezy tylko w build/ (poza gitem).
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
SONIC_MAP_NAMES = ("normal", "hflip", "upspring_right", "upspring_left")


@dataclass
class MapEntry:
    addr: int
    data: bytes          # 18 B
    group: str
    art_set: int = 0     # zestaw kafli: 0 strefa, 1 tabliczka, 2 boss, 3 zapas (tools/sms/obj_catalog.py)
    zone: str = ""       # "ALL" = wpis dopisany przez tools/sms/obj_catalog.py (poza katalogiem GHZ1 z 0.1)


@dataclass
class Model:
    name: str
    bg_tiles: np.ndarray
    blocks: np.ndarray
    layout: np.ndarray
    block_flags: np.ndarray
    sonic_r: np.ndarray
    sonic_l: np.ndarray
    ring_frames: np.ndarray
    mon_icons: np.ndarray
    sign_tiles: np.ndarray
    spr_zone: np.ndarray
    spr_common: np.ndarray
    pal_start: list[int]
    catalog: list[MapEntry]
    thrown: list[tuple[int, int]]            # (adres mapy, klatka Sonica)
    thrown_dir: list[int]                    # kierunek grafiki Sonica dla kazdego wpisu (1 = lewa; gra uzywa lewej 01:4E48)
    flower_quads: list[tuple[int, int, int, int]]
    ring_blank: tuple[int, int, int, int]    # czworka kafli lata wygaszenia pierscienia (01:595D)
    hud: dict                                # model.json["hud"] (00:2E52..2F4A)
    hud_glyphs: np.ndarray | None            # [n,16,8] indeksy 0-15 albo None (wtedy z kafli wspolnych)
    meta: dict = field(default_factory=dict)
    screens: dict | None = None              # ekrany statyczne: bg_tiles, score_tile, game_over_tile (screens.npz) albo None
    pal_score: list[int] | None = None       # paleta ekranu wyniku (32 B SMS) - tylko podglady/testy
    pal_game_over: list[int] | None = None
    spr_set2: np.ndarray | None = None       # [128,8,8] grafika bossa (zestaw 2) albo None, gdy akt nie ma bossa
    spr_set3: np.ndarray | None = None       # [128,8,8] grafika zapasowa (zestaw 3: zwierzeta, kapsula) albo None

    @property
    def n_blocks(self) -> int:
        return int(self.blocks.shape[0])

    @property
    def level_flags(self) -> bytes:
        """Bajty +$20..+$24 naglowka poziomu (flagi i muzyka); pusty model fixture = 5 zer."""
        return bytes.fromhex(self.meta.get("level_flags_hex", "0000000000"))

    def sonic_map_addrs(self) -> list[int]:
        """Adresy 4 map Sonica w kolejnosci normal, hflip, upspring_right, upspring_left (0 = brak w katalogu)."""
        by = {e.group: e.addr for e in self.catalog if e.group.startswith("sonic_")}
        return [by.get("sonic_" + n, 0) for n in SONIC_MAP_NAMES]


def _quads_from_meta(m: dict) -> tuple[list[tuple[int, int, int, int]], tuple[int, int, int, int]]:
    """Czworki kafli kwiatow i czworka lata wygaszenia pierscienia z model.json["tile_patches"] (WP-R0: czworka = 4 pary
    [kafel, atrybut], kolejnosc TL TR BL BR). Fixture ma plaskie "flower_quads". Dla modelu z ROM-u brak albo pusta lista = blad."""
    tp = m.get("tile_patches")
    if tp:
        fq = [tuple(int(t[0]) for t in q) for q in tp["flower_patches"]["patches"]]
        rb = tuple(int(t[0]) for t in tp["ring_blanking"]["tiles"])
    else:
        fq = [tuple(q) for q in m.get("flower_quads", [])]
        rb = (0, 0, 0, 0)
    if not fq and not m.get("synthetic"):
        raise ValueError("model.json bez tile_patches.flower_patches (WP-R0) - brak czworek kafli kwiatow")
    return fq, rb


def load_model(path: str | Path) -> Model:
    p = Path(path)
    m = json.loads((p / "model.json").read_text(encoding="utf-8"))
    npy = lambda n: np.load(p / (n + ".npy"))   # noqa: E731
    pal = np.load(p / "palettes.npz")["start"].tolist()
    cat = [MapEntry(e["addr"], bytes.fromhex(e["bytes"]), e["group"], e["art_set"] if "art_set" in e else 0, e.get("zone", "")) for e in m["map_catalog"]]
    thrown = [(t["map"], t["sonic_frame"]) for t in m.get("thrown_rings", [])]
    tdir = [t.get("sonic_dir", 1) for t in m.get("thrown_rings", [])]
    fq, rb = _quads_from_meta(m)
    if "hud" not in m:
        raise ValueError("model.json bez sekcji hud (WP-R0)")
    hud = np.load(p / "hud_glyphs.npy") if (p / "hud_glyphs.npy").exists() else None
    scr = None
    if (p / "screens.npz").exists():
        z = np.load(p / "screens.npz")
        scr = {k: z[k] for k in ("bg_tiles", "score_tile", "game_over_tile")}
    pz = np.load(p / "palettes.npz")
    pscore = pz["score"].tolist() if "score" in pz.files else None
    pover = pz["game_over"].tolist() if "game_over" in pz.files else None
    s2 = np.load(p / "spr_tiles_set2.npy") if (p / "spr_tiles_set2.npy").exists() else None
    s3 = np.load(p / "spr_tiles_set3.npy") if (p / "spr_tiles_set3.npy").exists() else None
    return Model(
        spr_set2=s2, spr_set3=s3, name=m.get("level", p.name), bg_tiles=npy("bg_tiles"), blocks=npy("blocks"), layout=npy("layout"),
        block_flags=npy("block_flags"), sonic_r=npy("sonic_r"), sonic_l=npy("sonic_l"), ring_frames=npy("ring_frames"),
        mon_icons=npy("mon_icons"), sign_tiles=npy("sign_tiles"), spr_zone=npy("spr_tiles_zone"),
        spr_common=npy("spr_tiles_common"), pal_start=[int(x) for x in pal], catalog=cat, thrown=thrown, thrown_dir=tdir,
        flower_quads=fq, ring_blank=rb, hud=m["hud"], hud_glyphs=hud, meta=m, screens=scr, pal_score=pscore, pal_game_over=pover)
