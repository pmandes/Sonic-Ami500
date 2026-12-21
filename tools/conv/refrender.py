"""Renderer referencyjny hosta (plan-platforma par. 10.2, ANALIZA.md par. 4): tlo -> BOB-y (od konca listy, jak VDP)
-> piksele priorytetowe -> HUD, wynik PNG 256x192 do porownan ze zrzutami WinUAE.

Czyta WYNIKOWE pliki binarne konwerterow (build/<profil>/assets/*.bin + assets.i), nie model - dzieki temu testuje tez
konwersje. Scena (JSON):
  cam [x, y]            kamera (piksele swiata)
  art_set 0-3           zestaw grafiki sprite'ow (strefa / tabliczka / boss / zapas; lut_zone, lut_sign, lut_boss, lut_spare, lut_spr 4 x 256 B)
  ring_frame 0-5        klatka animacji pierscienia (rs_ring_frame)
  sonic_art             b15 = w lewo, b0-7 = klatka Sonica (rs_sonic_art)
  icon_id 0-7           ikona monitora (rs_icon_id)
  palette               null albo 32 bajty SMS (lista); domyslnie pal_sms.bin
  water_line, water_cram (E5) podzial palety wody: wiersze ekranu >= water_line (1..191; -1/brak = bez podzialu) dostaja kolory z
                        water_cram (32 B SMS) zamiast z palette; drawables zawieraja tez rs_front (nad Sonikiem, na poczatku listy)
  patches               [{x, y, tiles[4], attr[4]}] lata tla (pozycje swiata, rs_patch); klucz (kafle + atrybuty, domyslnie 0) -> patch_id
                        przez patchtab.bin (wpis 12 B: klucz 8 B, patch_id, klatka priorytetu); zamiast "tiles" mozna podac "id" (patch_id
                        wprost; WP-P6). Lata z klatka priorytetu (kapsula, szyba SKY3) jest rysowana jeszcze raz jako BOB NAD sprite'ami
                        (piksele kafli z bitem priorytetu); kolejnosc listy "patches" = kolejnosc zgloszen, ostatni wpis pozycji wygrywa
  layout_edits          [[bx, by, blok]] zmiany zywego ukladu (zebrane pierscienie)
  drawables             [{kind, art, id, x, y}] w kolejnosci tablicy SMS (indeks 0 na wierzchu); zamiast kind/art/id mozna
                        podac "frame" (frame_id wprost; WP-P6); kind 1: id = adres mapy SMS
                        (K1), kind 2: id = numer kafla sprite'a 8x16 (art 2 = kafle ikony $5C/$5E)
  hud                   {rings, time [m, s], lives, show_rings, show_time}
Odstepstwa (udokumentowane w planie): brak limitu 8 sprite'ow w linii, plynne przycinanie na krawedziach okna (K5),
lewa kolumna 8 px ukryta (SMS_LEFT_BLANK), HUD nad kaflami priorytetu (K6, rysowany na koncu).
Uzycie: python -m tools.conv.refrender --assets build/ocs/assets --scene scene.json --out ref.png
"""
from __future__ import annotations

import argparse
import json
import re
import struct
from pathlib import Path

import numpy as np

from . import hud, palette
from .planar import bytes_to_words, words_to_pix

SCR_W, SCR_H = 256, 192
SMS_Y_BIAS = 1            # VDP rysuje sprite'a linie nizej (plan-rdzen par. 4.2)
SMS_LEFT_BLANK = 8        # lewa kolumna 8 px ukryta (DIWSTRT $4CA9)


class Assets:
    """Wczytane wyniki konwertera."""

    def __init__(self, d: str | Path):
        d = Path(d)
        self.dir = d
        self.c = {k: int(v) for k, v in re.findall(r"^(\w+)\s+equ\s+(-?\d+)", (d / "assets.i").read_text(encoding="utf-8"), re.M)}
        rd = lambda n: (d / n).read_bytes()      # noqa: E731
        c = self.c
        self.cells = rd("cells.bin")
        self.blk2cell = np.frombuffer(rd("blk2cell.bin"), ">u2")[: c["NBLOCKS"] * 4].astype(np.int32)
        self.layout = np.frombuffer(rd("layout.bin"), np.uint8)[: c["LAYOUT_W"] * c["LAYOUT_H"]].reshape(c["LAYOUT_H"], c["LAYOUT_W"]).copy()
        self.cellprio = np.frombuffer(rd("cellprio.bin"), np.uint8)
        self.prio_masks = rd("prio_masks.bin")
        self.ringbits = np.frombuffer(rd("ringbits.bin"), np.uint8)
        self.patches = rd("patches.bin")
        pt = rd("patchtab.bin")
        pe = c.get("PATCHTAB_ENTRY", 12)
        self.patchtab = {tuple(pt[pe * i:pe * i + 8]): struct.unpack(">H", pt[pe * i + 8:pe * i + 10])[0] for i in range(c["PATCHTAB_N"])}
        self.patchprio = {tuple(pt[pe * i:pe * i + 8]): struct.unpack(">H", pt[pe * i + 10:pe * i + 12])[0] for i in range(c["PATCHTAB_N"])}
        self.pal_sms = list(rd("pal_sms.bin"))
        self.fr = [struct.unpack(">HHhhHHI", rd("frames.bin")[16 * i:16 * i + 16]) for i in range(c["NFRAMES"])]
        self.bobdata, self.sonic = rd("bobdata.bin"), rd("sonic.bin")
        self.lut = {k: (rd("lut_%s.bin" % k), c["LUT_%s_BASE" % k.upper()], c["LUT_%s_LEN" % k.upper()]) for k in ("zone", "sign")}
        for k in ("boss", "spare"):                         # zestawy 2 i 3 (tylko akt z bossem; stary uklad GHZ1: brak plikow = zestaw pusty)
            self.lut[k] = ((d / ("lut_%s.bin" % k)).read_bytes(), c["LUT_%s_BASE" % k.upper()], c["LUT_%s_LEN" % k.upper()]) \
                if (d / ("lut_%s.bin" % k)).exists() else (b"\0", 0, 0)
        self.lut_spr = rd("lut_spr.bin")
        # lut_pair.bin: [zestaw 0-3][kafel t1] -> klatka 16x16 pary sprite'ow 8x16 (t1 w x, t1 + 2 w x + 8, ten sam y); 0 = brak (E7: scalanie par, glue.s .spr)
        self.lut_pair = (d / "lut_pair.bin").read_bytes() if (d / "lut_pair.bin").exists() else bytes(1024)
        self.sonic_lut = np.frombuffer(rd("sonic_lut.bin"), ">u2").reshape(4, 2, c["N_SONIC_FRAMES"])
        self.sonic_maps = list(struct.unpack(">4H", rd("sonic_maps.bin")))
        th = rd("thrown.bin")
        self.thrown = [struct.unpack(">HHH", th[6 * i:6 * i + 6]) for i in range(c["N_THROWN"])]
        self.glyphs = [hud.glyph_pixels(rd("hud.bin")[64 * i:64 * i + 64]) for i in range(c["NGLYPHS"])]

    # --- komorki ---
    def cell_pix(self, cid: int) -> np.ndarray:
        return words_to_pix(bytes_to_words(self.cells[160 * cid:160 * cid + 160], 16, 1))

    def patch_pix(self, pid: int) -> np.ndarray:
        return words_to_pix(bytes_to_words(self.patches[160 * pid:160 * pid + 160], 16, 1))

    def prio_mask(self, n: int) -> np.ndarray:           # numer maski od 1; zwraca [16,16] bool
        w = bytes_to_words(self.prio_masks[160 * (n - 1):160 * n], 16, 1)
        return words_to_pix(w) != 0

    def frame_pixels(self, fid: int):
        w, h, ox, oy, wpx, flags, off = self.fr[fid]
        if not w:
            return None
        n = h * 5 * w * 2
        src = self.sonic if flags & 1 else self.bobdata
        data = src[off:off + n]
        pix = words_to_pix(bytes_to_words(data, h, w))
        if not flags & 1:                                 # maska z puli (dane + maska); Sonic: maska z planu 4 danych
            m = words_to_pix(bytes_to_words(src[off + n:off + 2 * n], h, w)) != 0
            assert np.array_equal(m, pix != 0), "maska != piksele niezerowe"
        return pix, ox, oy

    def lookup(self, kind: str, addr: int) -> int:
        data, base, ln = self.lut[kind]
        if not ln or addr < base or addr - base >= ln:
            return 0
        return data[addr - base]


def resolve_frame(a: Assets, scene: dict, dw: dict) -> int:
    """Drawable -> frame_id (K1). kind 1 (mapa): art 0 = tablica strefy/tabliczki wg art_set; art 1 = Sonic / rozsypane
    pierscienie. kind 2 (pojedynczy sprite 8x16, id = numer kafla): art 2 = ikona monitora
    ICON_BASE + rs_icon_id*2 + (kafel - $5C)/2; art 0 = tablica lut_spr [zestaw][kafel]."""
    art, addr = dw.get("art", 0), dw["id"]
    if dw.get("kind", 1) == 2:
        if art == 2:
            return a.c["ICON_BASE"] + scene.get("icon_id", 0) * 2 + (addr - a.c["ICON_TILE0"]) // 2
        k = 256 * scene.get("art_set", 0) + addr
        return a.lut_spr[k] if k < len(a.lut_spr) else 0
    if art == 0:
        return a.lookup(("zone", "sign", "boss", "spare")[scene.get("art_set", 0)], addr)
    sa = scene.get("sonic_art", 0)
    frame, left = sa & 0xFF, (sa >> 15) & 1
    for (ma, sf, fid) in a.thrown:
        if ma == addr and sf == frame:
            return fid
    if addr in a.sonic_maps:
        return int(a.sonic_lut[a.sonic_maps.index(addr), left, frame])
    return 0


def merge_pairs(a: Assets, scene: dict, dws: list[dict]) -> list[dict]:
    """Lista drawables JEDNEJ listy (rs_front / rs_sonic / rs_main) po scaleniu par sprite'ow: dwa kolejne drawables kind 2 art 0, kafle t i t + 2, ten sam y,
    x drugiego = x + 8, a tablica par zestawu ma wpis dla t -> jeden drawable z gotowa klatka ("frame"). Wzorzec glue.s .spr (E7). Obraz identyczny co do piksela."""
    out, i, n = [], 0, len(dws)
    st = scene.get("art_set", 0)
    while i < n:
        d = dws[i]
        if i + 1 < n and d.get("kind", 1) == 2 and d.get("art", 0) == 0 and d["id"] < 256:
            nx = dws[i + 1]
            if (nx.get("kind", 1) == 2 and nx.get("art", 0) == 0 and nx["id"] == d["id"] + 2 and nx["y"] == d["y"] and nx["x"] == d["x"] + 8):
                pf = a.lut_pair[256 * st + d["id"]]
                if pf:
                    out.append({"kind": 2, "art": 0, "id": d["id"], "x": d["x"], "y": d["y"], "frame": pf})
                    i += 2
                    continue
        out.append(d)
        i += 1
    return out


def expand_frames(a: Assets, scene: dict, dw: dict) -> list[tuple[int, int]]:
    """Drawable -> lista (frame_id, przesuniecie x) BOB-ow. Zwykle jeden BOB (przesuniecie 0); mapa szmaragdu $5F10 (kind 1, art 2) to dwa sprite'y 8x16
    ikony (kafle $5C, $5E): lewa polowa w x i prawa w x + 8, klatki jak kind 2 art 2 z rs_icon_id (glue.s .gem)."""
    if "frame" in dw:
        return [(dw["frame"], 0)]
    if dw.get("kind", 1) == 1 and dw.get("art", 0) == 2:
        base = a.c["ICON_BASE"] + scene.get("icon_id", 0) * 2
        return [(base, 0), (base + 1, 8)]
    return [(resolve_frame(a, scene, dw), 0)]


def render_indexed(a: Assets, scene: dict) -> np.ndarray:
    """Obraz 256x192 z indeksami kolorow 0..31."""
    cam_x, cam_y = scene["cam"]
    layout = a.layout.copy()
    for bx, by, blk in scene.get("layout_edits", []):
        layout[by, bx] = blk
    # --- tlo: okno komorek + animowane pierscienie + lata (w pikselach swiata) ---
    c0, r0 = cam_x >> 4, cam_y >> 4
    ncol, nrow = 17 + 1, 12 + 1
    clean = np.zeros((nrow * 16, ncol * 16), np.uint8)       # okno [r0.., c0..] w pikselach
    W, H = layout.shape[1], layout.shape[0]
    wx0, wy0 = c0 * 16, r0 * 16
    for r in range(nrow):
        for c in range(ncol):
            cr, cc = r0 + r, c0 + c
            if cr < 0 or cc < 0 or cr >= 2 * H or cc >= 2 * W:
                continue
            blk = int(layout[cr >> 1, cc >> 1])
            cid = int(a.blk2cell[blk * 4 + (cr & 1) * 2 + (cc & 1)])
            clean[16 * r:16 * r + 16, 16 * c:16 * c + 16] = a.cell_pix(cid)

    def put_patch(x: int, y: int, pix: np.ndarray) -> None:
        # pozycja swiata -> okno; przytnij
        px, py = x - wx0, y - wy0
        h, w = pix.shape
        sx0, sy0 = max(0, -px), max(0, -py)
        sx1, sy1 = min(w, clean.shape[1] - px), min(h, clean.shape[0] - py)
        if sx1 > sx0 and sy1 > sy0:
            clean[py + sy0:py + sy1, px + sx0:px + sx1] = pix[sy0:sy1, sx0:sx1]
    ring_pid = scene.get("ring_frame", 0)
    for by in range(max(0, (cam_y >> 5) - 1), min(H, ((cam_y + SCR_H) >> 5) + 2)):
        for bx in range(max(0, (cam_x >> 5) - 1), min(W, ((cam_x + SCR_W) >> 5) + 2)):
            bits = int(a.ringbits[layout[by, bx]])
            for half in range(2):
                if bits >> half & 1:
                    put_patch(bx * 32 + 16 * half, by * 32 + 8, a.patch_pix(ring_pid))
    for p in scene.get("patches", []):
        pid = p["id"] if "id" in p else a.patchtab[tuple(p["tiles"]) + tuple(p.get("attr", (0, 0, 0, 0)))]
        put_patch(p["x"], p["y"], a.patch_pix(pid))
    ox, oy = cam_x - wx0, cam_y - wy0
    bg = clean[oy:oy + SCR_H, ox:ox + SCR_W].copy()
    img = bg.copy()
    # --- BOB-y: od konca listy (tyl -> przod), cookie-cut ---
    for dw in reversed(merge_pairs(a, scene, scene.get("drawables", []))):      # pary kafli jak w glue.s (E7)
        for fid, dx in expand_frames(a, scene, dw):
            fp = a.frame_pixels(fid) if fid else None
            if fp is None:
                continue
            pix, fox, foy = fp
            x, y = dw["x"] + dx + fox, dw["y"] + SMS_Y_BIAS + foy
            h, w = pix.shape
            sx0, sy0 = max(0, -x), max(0, -y)
            sx1, sy1 = min(w, SCR_W - x), min(h, SCR_H - y)
            if sx1 <= sx0 or sy1 <= sy0:
                continue
            sub = pix[sy0:sy1, sx0:sx1]
            dst = img[y + sy0:y + sy1, x + sx0:x + sx1]
            dst[sub != 0] = sub[sub != 0]
    # --- lata z priorytetem (kapsula, szyba SKY3): piksele kafli z bitem priorytetu NAD sprite'ami (BOB z klatki patchtab) ---
    last: dict[tuple[int, int], tuple] = {}
    for p in scene.get("patches", []):
        last[(p["x"], p["y"])] = (tuple(p.get("tiles", ())) + tuple(p.get("attr", (0, 0, 0, 0))), p)
    for (px_, py_), (key, p) in last.items():
        fid = a.patchprio.get(key, 0) if "id" not in p else 0
        fp = a.frame_pixels(fid) if fid else None
        if fp is None:
            continue
        pix, fox, foy = fp
        x, y = px_ - cam_x + fox, py_ - cam_y + foy
        h, w = pix.shape
        sx0, sy0 = max(0, -x), max(0, -y)
        sx1, sy1 = min(w, SCR_W - x), min(h, SCR_H - y)
        if sx1 > sx0 and sy1 > sy0:
            sub = pix[sy0:sy1, sx0:sx1]
            dst = img[y + sy0:y + sy1, x + sx0:x + sx1]
            dst[sub != 0] = sub[sub != 0]
    # --- priorytet: piksele komorek z maska nad BOB-ami (maska z konwertera, kolory z czystego tla) ---
    for r in range(nrow):
        for c in range(ncol):
            cr, cc = r0 + r, c0 + c
            if cr < 0 or cc < 0 or cr >= 2 * H or cc >= 2 * W:
                continue
            blk = int(layout[cr >> 1, cc >> 1])
            cid = int(a.blk2cell[blk * 4 + (cr & 1) * 2 + (cc & 1)])
            pn = int(a.cellprio[cid])
            if not pn:
                continue
            mk = a.prio_mask(pn)
            x, y = 16 * c - ox, 16 * r - oy
            sx0, sy0 = max(0, -x), max(0, -y)
            sx1, sy1 = min(16, SCR_W - x), min(16, SCR_H - y)
            if sx1 <= sx0 or sy1 <= sy0:
                continue
            m = mk[sy0:sy1, sx0:sx1]
            src = bg[y + sy0:y + sy1, x + sx0:x + sx1]
            dst = img[y + sy0:y + sy1, x + sx0:x + sx1]
            dst[m] = src[m]
    # --- HUD: glify jako sprite'y (kolor 16 + wartosc); uklad ze stalych HUD_* (z model.json["hud"]), y + 1 jak VDP.
    #     Na SMS Sonic lezy nad HUD-em; tu HUD (sprite'y sprzetowe Amigi) jest zawsze na wierzchu (odstepstwo K6). ---
    h = scene.get("hud")
    if h:
        c = a.c

        def glyph(g: int, x: int, y: int) -> None:
            px = a.glyphs[g]
            y += SMS_Y_BIAS
            sub = img[y:y + 16, x:x + 8]
            sub[px != 0] = 16 + px[px != 0]
        if h.get("show_rings", True):
            for i in range(c["HUD_RING_ICON_N"]):
                glyph(c["HUD_RING_GLYPH_%d" % i], c["HUD_RING_ICON_X"] + 8 * i, c["HUD_RING_ICON_Y"])
            for i, d in enumerate(hud.digits_of(h.get("rings", 0), 2)):
                glyph(d, c["HUD_RING_DIGITS_X"] + 8 * i, c["HUD_RING_DIGITS_Y"])
        if h.get("show_time", True):
            mn, sc = h.get("time", [0, 0])
            seq = [mn % 10, c["HUD_COLON_GLYPH"]] + hud.digits_of(sc, 2)
            for i, g in enumerate(seq):
                glyph(g, c["HUD_TIME_X"] + 8 * i, c["HUD_TIME_Y"])
        for i in range(c["HUD_LIVES_ICON_N"]):
            glyph(c["HUD_LIVES_GLYPH_%d" % i], c["HUD_LIVES_X"] + 8 * i, c["HUD_LIVES_Y"])
        glyph(min(h.get("lives", 0), c["HUD_LIVES_MAX"]), c["HUD_LIVES_X"] + 8 * c["HUD_LIVES_ICON_N"], c["HUD_LIVES_Y"])
    img[:, :SMS_LEFT_BLANK] = 0
    return img


def render(assets_dir: str | Path, scene: dict, out_png: str | Path | None = None) -> np.ndarray:
    """RGB [192, 256, 3]; zapisuje PNG, jesli podano. Kolory przez palette.sms2ami (jak na Amidze)."""
    a = Assets(assets_dir)
    idx = render_indexed(a, scene)
    rgb = palette.palette_rgb(scene.get("palette") or a.pal_sms)
    out = rgb[idx]
    wl = scene.get("water_line", -1)
    if wl is not None and 0 < wl < SCR_H and scene.get("water_cram"):
        out[wl:] = palette.palette_rgb(scene["water_cram"])[idx[wl:]]     # Copper: 32 kolorow od linii wody w dol
    if out_png:
        from PIL import Image
        Image.fromarray(out).save(out_png)
    return out


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--assets", required=True, help="katalog build/<profil>/assets")
    ap.add_argument("--scene", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--scale", type=int, default=1)
    a = ap.parse_args(argv)
    scene = json.loads(Path(a.scene).read_text(encoding="utf-8"))
    rgb = render(a.assets, scene)
    from PIL import Image
    im = Image.fromarray(rgb)
    if a.scale > 1:
        im = im.resize((im.width * a.scale, im.height * a.scale), Image.NEAREST)
    im.save(a.out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
