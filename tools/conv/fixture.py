"""Dane syntetyczne (fixture) w formacie modelu logicznego (plan-platforma par. 10.2). Bez ROM-u, mozna je wersjonowac
(sa generowane w locie do build/fixture/model; zadnych danych z gry).

Zawartosc:
  - 32 komorki 16x16 (8 kolumn x 4 wiersze): numer kolumny i wiersza (cyfry) + szachownica 1-px na brzegu
    (wykrywa bledy o 1 px i o slowo); komorki 28-31 = priorytetowe (z dziurami = kolor 0),
  - mapa 64x16 blokow: bloki 0-6 = komorki 0-27, blok 7 = priorytet (komorki 28-31), bloki 8-10 = pierscien
    (lewy / prawy / oba), palety 16 + 16 wyraznych kolorow,
  - klatki BOB: kula 32x32, pierscien 16x16 x 6, postac 24x32 (ramka 1 px + strzalka w obu orientacjach + znacznik rogu),
    prostokat 48x24, ikona monitora (8 wariantow), rozsypany pierscien (klatka Sonica 1),
  - glify HUD-u (cyfry, ikony pierscieni i zyc, ':').

Uzycie: python -m tools.conv.fixture [--out build/fixture/model]
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np

from .model import ROOT

FONT = {   # cyfry 3x5
    0: "111101101101111", 1: "010110010010111", 2: "111001111100111", 3: "111001111001111", 4: "101101111001001",
    5: "111100111001111", 6: "111100111101111", 7: "111001010010010", 8: "111101111101111", 9: "111101111001111"}

# palety SMS (--BBGGRR): 0 = kolor tla/przezroczysty
PAL_BG = [0x38, 0x03, 0x0C, 0x30, 0x0F, 0x33, 0x3C, 0x3F, 0x15, 0x2A, 0x01, 0x04, 0x10, 0x07, 0x1B, 0x3D]
PAL_SPR = [0x00, 0x03, 0x0C, 0x30, 0x0F, 0x33, 0x3C, 0x3F, 0x2A, 0x15, 0x07, 0x0B, 0x1D, 0x35, 0x2F, 0x3E]
MAP_BASE = 0x5000


def digit_img(d: int, sx: int, sy: int) -> np.ndarray:
    g = np.array([int(c) for c in FONT[d]], np.uint8).reshape(5, 3)
    return np.kron(g, np.ones((sy, sx), np.uint8))


def make_cell(k: int, prio: bool) -> np.ndarray:
    col, row = k % 8, k // 8
    img = np.full((16, 16), 2 + k % 6, np.uint8)
    dig = np.zeros((16, 16), bool)
    for d, x0 in ((col, 2), (row, 9)):
        g = digit_img(d, 2, 2)                    # 6 x 10
        dig[3:13, x0:x0 + 6] |= g.astype(bool)
    img[dig] = 14
    yy, xx = np.mgrid[0:16, 0:16]
    if prio:                                      # dziury (kolor 0) w wypelnieniu: maska priorytetu nietrywialna
        hole = (((xx >> 1) + (yy >> 1)) & 1 == 0) & ~dig
        img[hole] = 0
    border = (xx == 0) | (xx == 15) | (yy == 0) | (yy == 15)
    img[border] = np.where(((xx + yy) & 1)[border] == 0, 15, 1)
    return img


def make_ring_frames() -> np.ndarray:
    out = np.zeros((6, 16, 16), np.uint8)
    yy, xx = np.mgrid[0:16, 0:16]
    for i, rx in enumerate((7.0, 6.0, 4.0, 2.0, 4.0, 6.0)):
        ex, ey = (xx - 7.5) / rx, (yy - 7.5) / 7.2
        d = ex * ex + ey * ey
        ring = (d <= 1.0) & (d >= ((rx - 2.0) / rx) ** 2 if rx > 2.5 else d >= 0.0)
        out[i][ring] = 9
        out[i][ring & (xx + yy < 14)] = 12            # jasniejsza polowa
    return out


def make_ball() -> np.ndarray:
    yy, xx = np.mgrid[0:32, 0:32]
    d = np.sqrt((xx - 15.5) ** 2 + (yy - 15.5) ** 2)
    img = np.zeros((32, 32), np.uint8)
    ins = d <= 16.0
    img[ins] = (1 + (d[ins] // 1.1).astype(np.int32) % 14).astype(np.uint8)
    img[ins & (np.hypot(xx - 11, yy - 11) < 3)] = 15   # blik
    return img


def make_char_r() -> np.ndarray:
    img = np.zeros((32, 24), np.uint8)
    img[0, :] = img[31, :] = img[:, 0] = img[:, 23] = 1       # ramka 1 px
    img[15:17, 4:20] = 2                                      # trzon strzalki w prawo
    for i in range(7):
        img[16 - i:17 + i, 14 + i] = 2                        # grot
    img[2:5, 2:5] = 4                                         # znacznik lewego gornego rogu
    img[27:30, 18:22] = 5                                     # znacznik prawego dolnego
    return img


def make_rect() -> np.ndarray:
    img = np.full((24, 48), 6, np.uint8)
    img[0, :] = img[23, :] = img[:, 0] = img[:, 47] = 5
    img[8:16, ::4] = 3
    img[2:4, 2:12] = 7
    return img


def make_icons() -> np.ndarray:
    ic = np.zeros((8, 16, 16), np.uint8)
    for i in range(8):
        ic[i, 0, :] = ic[i, 15, :] = ic[i, :, 0] = ic[i, :, 15] = 7
        ic[i, 2:14, 2:14] = 1 + i % 7
        ic[i, 4:12, 4:4 + (i + 1)] = 15
    return ic


def put_pair_tiles(zone: np.ndarray, first: int, img16xN: np.ndarray) -> list[int]:
    """Wpisuje obraz [16, 8*n] jako n sprite'ow 8x16 od kafla `first` (kafle first, first+1 = kolumna 0 ...)."""
    tiles = []
    for c in range(img16xN.shape[1] // 8):
        t = first + 2 * c
        zone[t] = img16xN[0:8, 8 * c:8 * c + 8]
        zone[t + 1] = img16xN[8:16, 8 * c:8 * c + 8]
        tiles.append(t)
    return tiles


def mapbytes(rows: list[list[int]]) -> str:
    b = bytearray()
    for r in range(3):
        if r < len(rows):
            row = rows[r] + [0xFF] * (6 - len(rows[r]))
        else:
            row = [0xFF] * 6
        b += bytes(row)
    return b.hex()


def make_hud_glyphs() -> np.ndarray:
    """25 glifow = pary kafli $80..$B1: cyfry 0-9, ikona pierscieni 2 x 8 px ($A6 $A8 = glify 19, 20), ikona zyc 3 x 8 px
    ($A0 $A2 $A4 = glify 16, 17, 18), dwukropek $B0 = glif 24."""
    gl = np.zeros((25, 16, 8), np.uint8)
    for d in range(10):
        gl[d, 0:15, 1:7] = digit_img(d, 2, 3) * 7              # kolor 7
    yy, xx = np.mgrid[0:16, 0:16]
    dd = np.hypot((xx - 7.5) / 7.5, (yy - 7.5) / 7.5)
    ring = (dd <= 1) & (dd >= 0.6)
    gl[19], gl[20] = np.where(ring, 4, 0)[:, :8], np.where(ring, 4, 0)[:, 8:]
    life = np.zeros((16, 24), np.uint8)
    life[2:14, 1:23] = 3
    life[4:12, 3:21] = 5
    life[7:9, 5:19] = 2
    for i in range(3):
        gl[16 + i] = life[:, 8 * i:8 * i + 8]
    gl[24, 4:7, 2:6] = 7
    gl[24, 9:12, 2:6] = 7
    return gl


def build(out: str | Path) -> Path:
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "hud_glyphs.npy").unlink(missing_ok=True)       # stary format (glify teraz z kafli wspolnych)
    # --- kafle tla i komorki ---
    bg = np.zeros((256, 8, 8), np.uint8)
    for k in range(32):
        c = make_cell(k, k >= 28)
        base = 4 + 4 * k
        bg[base], bg[base + 1], bg[base + 2], bg[base + 3] = c[:8, :8], c[:8, 8:], c[8:, :8], c[8:, 8:]
    # --- bloki ---
    nb = 16
    blocks = np.zeros((nb, 4, 4), np.uint8)
    for b in range(8):
        for q in range(4):
            cr, cc = divmod(q, 2)
            base = 4 + 4 * (4 * b + q)
            blocks[b, 2 * cr:2 * cr + 2, 2 * cc:2 * cc + 2] = [[base, base + 1], [base + 2, base + 3]]
    # bloki pierscieniowe jak w GHZ1 (120-123): numer = 12 + bity (b0 lewy, b1 prawy), zebranie = XOR (1 << polowa)
    blocks[13, 1, 0:2], blocks[13, 2, 0:2] = (0xFC, 0xFD), (0xFE, 0xFF)    # 13 = pierscien lewy (12 = pusty)
    blocks[14, 1, 2:4], blocks[14, 2, 2:4] = (0xFC, 0xFD), (0xFE, 0xFF)    # 14 = prawy
    blocks[15, 1, 0:2], blocks[15, 2, 0:2] = (0xFC, 0xFD), (0xFE, 0xFF)    # 15 = oba
    blocks[15, 1, 2:4], blocks[15, 2, 2:4] = (0xFC, 0xFD), (0xFE, 0xFF)
    flags = np.zeros(256, np.uint8)
    flags[:7] = np.arange(7)
    flags[7] = 0x80
    # --- uklad 64 x 16 ---
    W, H = 64, 16
    layout = np.zeros((H, W), np.uint8)
    for y in range(H):
        for x in range(W):
            layout[y, x] = (x + 2 * y) % 7
            if x % 8 == 3 and 4 <= y <= 9:
                layout[y, x] = 7
            if x % 8 == 6 and 5 <= y <= 7:
                layout[y, x] = 13 + (y - 5)
            if x == 14 and y == 8:
                layout[y, x] = 12                          # pusty blok (cel zebrania pierscienia)
    # --- sprite'y ---
    zone = np.zeros((128, 8, 8), np.uint8)
    ring = make_ring_frames()
    cat = []
    addr = MAP_BASE

    def add_map(group: str, rows: list[list[int]], art_set: int = 0) -> int:
        nonlocal addr
        cat.append({"addr": addr, "bytes": mapbytes(rows), "used": 18, "rows": len(rows), "group": group,
                    "types": [], "art_set": art_set, "zone": "FIX"})
        addr += 18
        return addr - 18

    ball_t = put_pair_tiles(zone, 0x00, np.hstack([make_ball()[0:16, 8 * c:8 * c + 8] for c in range(4)]))
    ball_t2 = put_pair_tiles(zone, 0x08, np.hstack([make_ball()[16:32, 8 * c:8 * c + 8] for c in range(4)]))
    add_map("ball", [ball_t, ball_t2])
    for i in range(6):
        t = put_pair_tiles(zone, 0x10 + 4 * i, ring[i])
        add_map("ring", [t])
    sonic_normal = add_map("sonic_normal", [[0xB4, 0xB6, 0xB8], [0xBA, 0xBC, 0xBE]])
    rect = make_rect()
    rect_full = np.zeros((32, 48), np.uint8)
    rect_full[:24] = rect
    t0 = put_pair_tiles(zone, 0x28, rect_full[0:16])
    t1 = put_pair_tiles(zone, 0x28 + 12, rect_full[16:32])
    add_map("rect", [t0, t1])
    thrown = add_map("thrown_ring", [[0xB4, 0xB6]])
    # --- Sonic: klatka 0 = postac, klatka 1 = pierscien w rogu (rozsypany) ---
    sr = np.zeros((42, 32, 24), np.uint8)
    sr[0] = make_char_r()
    sr[1, 0:16, 0:16] = ring[0]
    sl = sr[:, :, ::-1].copy()
    # --- palety i zapisy ---
    np.save(out / "bg_tiles.npy", bg)
    np.save(out / "blocks.npy", blocks)
    np.save(out / "layout.npy", layout)
    np.save(out / "block_flags.npy", flags)
    np.save(out / "sonic_r.npy", sr)
    np.save(out / "sonic_l.npy", sl)
    np.save(out / "ring_frames.npy", ring)
    np.save(out / "mon_icons.npy", make_icons())
    np.save(out / "sign_tiles.npy", np.zeros((128, 8, 8), np.uint8))
    np.save(out / "spr_tiles_zone.npy", zone)
    common = np.zeros((64, 8, 8), np.uint8)             # kafle wspolne $80+2n = glify HUD (jak w SMS)
    for n, g in enumerate(make_hud_glyphs()):
        common[2 * n], common[2 * n + 1] = g[:8], g[8:]
    np.save(out / "spr_tiles_common.npy", common)
    from .screens import synthetic_screens             # noqa: PLC0415 (ekrany wyniku i game over - syntetyczne)
    scr, scr_pal = synthetic_screens()
    np.savez(out / "palettes.npz", start=np.array(PAL_BG + PAL_SPR, np.uint8), score=np.array(scr_pal["score"], np.uint8),
             game_over=np.array(scr_pal["game_over"], np.uint8))
    np.savez(out / "screens.npz", **scr)
    meta = {
        "format_version": 1, "level": "fixture", "synthetic": True,
        "dimensions": {"layout_width": W, "layout_height": H, "n_blocks": nb, "block_px": 32},
        "map_catalog": cat,
        "hud": {"ring_text": {"addr": 0, "hex": "a6a8ff"}, "lives_template": {"addr": 0, "hex": "a0a2a400ff"},
                "digit_tile_base": 128, "digit_tile_step": 2,
                "positions": {"lives": [16, 172], "ring_icon": [20, 0], "ring_digits": [40, 0], "time": [24, 16],
                              "time_special_stage": [112, 56]}},
        "thrown_rings": [{"map": thrown, "sonic_frame": 1, "sonic_dir": 1}],
        "sonic": {"frames": 42, "maps": [{"addr": sonic_normal, "len": 14, "name": "normal"}]},
        "flower_quads": [[0, 0, 0, 0], [4, 5, 6, 7], [8, 9, 10, 11], [12, 13, 14, 15], [16, 17, 18, 19]],
    }
    (out / "model.json").write_text(json.dumps(meta, indent=1), encoding="utf-8", newline="\n")
    return out


def default_scene(model_dir: str | Path) -> dict:
    """Scena kontrolna: kamera nie na siatce 16 px, BOB-y na kolumnie priorytetu, lata (x = 0 i 8 mod 16), pierscienie."""
    m = json.loads((Path(model_dir) / "model.json").read_text(encoding="utf-8"))
    by = {}
    for e in m["map_catalog"]:
        by.setdefault(e["group"], []).append(e["addr"])
    d = lambda addr, x, y, art=0: {"kind": 1, "art": art, "id": addr, "x": x, "y": y}      # noqa: E731
    return {
        "cam": [37, 21], "art_set": 0, "ring_frame": 2, "sonic_art": 0, "icon_id": 3, "palette": None,
        "patches": [{"x": 96, "y": 72, "tiles": [4, 5, 6, 7], "kind": 2},
                    {"x": 152, "y": 104, "tiles": [8, 9, 10, 11], "kind": 2},
                    {"x": 192 + 16, "y": 168, "tiles": [0, 0, 0, 0], "kind": 1}],
        "layout_edits": [],
        # kolejnosc tablicy SMS: indeks 0 = na wierzchu (rysowane od konca)
        "drawables": [
            d(by["sonic_normal"][0], 56, 118, art=1),           # Sonic nad kula; pod nimi kolumna priorytetu (swiat x 96..127)
            d(by["ball"][0], 66, 132),
            d(by["ring"][0], 150, 40), d(by["ring"][2], 166, 40), d(by["ring"][4], 182, 40),
            d(by["rect"][0], 150, 70),
            {"kind": 2, "art": 2, "id": 0x5C, "x": 24, "y": 100},         # ikona monitora: dwa kafle $5C/$5E
            {"kind": 2, "art": 2, "id": 0x5E, "x": 32, "y": 100},
            {"kind": 2, "art": 0, "id": 0x5A, "x": 60, "y": 60},          # pojedynczy sprite strefy (kafel $5A = pusty w fixture)
            {"kind": 2, "art": 0, "id": 0x84, "x": 70, "y": 40},          # cyfra tabeli wyniku $80+2n (glif HUD)
        ],
        "hud": {"rings": 42, "time": [1, 23], "lives": 3, "show_rings": True, "show_time": True},
    }


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", default=str(ROOT / "build" / "fixture" / "model"))
    a = ap.parse_args(argv)
    p = build(a.out)
    (p.parent / "scene.json").write_text(json.dumps(default_scene(p), indent=1), encoding="utf-8", newline="\n")
    print("fixture:", p)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
