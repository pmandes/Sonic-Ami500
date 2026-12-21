#!/usr/bin/env python3
"""gen_htgfx.py - grafika hacktro (zasob htgfx): font scrollera 16x16 i logo 192x64 w 16 kolorach.

Uklad pliku (big-endian, docs/plan-hacktro.md "Kontrakt: zasob htgfx"):
  0      4416 B  font: 69 glifow (kody 32-100) x 64 B; glif = 16 slow planu 1, potem 16 slow planu 2,
                 poziom krycia 0-3 = plan1 + 2*plan2, bit 15 = lewy piksel.
  4416     32 B  paleta logo: 16 slow $0RGB (kolor 0 = $000 = przezroczysty, widac gwiazdy)
  4448   6144 B  logo 192x64: plany 1..4 (24 B x 64 kazdy), indeks koloru = p1 + 2*p2 + 4*p3 + 8*p4.

Logo: z lokalnego pliku (SONIC_HT_LOGO / klucz hacktro_logo w local/paths.json, domyslnie assets/hacktro/logo.webp; 330x128 RGBA,
poza gitem; zrodlo: fanowskie logo), z odcietym znaczkiem TM, skalowane z alfa do 192x64. Bez pliku: gotowy wynik konwersji
z repo (tools/data/htlogo.bin = paleta 32 B + plany 6144 B; odswieza go tools/update_prebuilt.py), a gdy i jego brak - wlasny
rysunek SONIC / THE HEDGEHOG (draw_own_logo, tylko test i przypadek awaryjny). Paleta 15 kolorow
dobrana pod obraz, dithering: szachownica miedzy pelnymi kolorami tylko na gradientach (zolto-pomaranczowy, czerwony); biel, granat, czern
i drobny napis zostaja czyste. Bez dyfuzji bledu. Font i uklad glifow: wlasne, rysowane wektorowo (bez fontow systemowych).
Wynik deterministyczny. Tylko Pillow i numpy.

Uzycie (z korzenia repo):
  python tools/gen_htgfx.py WYJSCIE.bin [--bez-pliku]            zapis zasobu
  python tools/gen_htgfx.py --preview PODGLAD.png [--bez-pliku]  podglad PNG (logo 3x na tle z gwiazdami, font)
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

FONT_FIRST = 32
FONT_COUNT = 69
GLYPH_BYTES = 64
FONT_BYTES = FONT_COUNT * GLYPH_BYTES      # 4416
LOGO_W, LOGO_H = 192, 64
LOGO_PLANE = (LOGO_W // 8) * LOGO_H         # 1536
LOGO_BYTES = 4 * LOGO_PLANE                 # 6144
PAL_BYTES = 32
TOTAL_BYTES = FONT_BYTES + PAL_BYTES + LOGO_BYTES       # 10592
ROOT = Path(__file__).resolve().parents[1]
PREBUILT_LOGO = ROOT / "tools" / "data" / "htlogo.bin"      # gotowe logo (paleta + plany), wynik konwersji z logo.webp

# ---------------------------------------------------------------------------------------------------------------------
# Paleta fontu (12-bitowe RGB Amigi); paleta logo jest w zasobie (offset 4416)
# ---------------------------------------------------------------------------------------------------------------------
# gradient fontu scrollera (pelna jasnosc = COLOR03); COLOR01/02 = 1/3 i 2/3 tej wartosci
FONT_GRAD_STOPS = [(0.00, 0x23A), (0.22, 0x56D), (0.34, 0xFE3), (0.54, 0xFE3), (0.70, 0xFA0), (0.85, 0xE70), (1.00, 0xE70)]


def lerp_stops(stops, t: float) -> tuple[int, int, int]:
    """Interpolacja liniowa kolorow $RGB (4 bity na skladowa) po stopach (pozycja 0..1, kolor)."""
    t = min(1.0, max(0.0, t))
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if t <= p1:
            u = 0.0 if p1 == p0 else (t - p0) / (p1 - p0)
            ch = lambda c, s: (c >> s) & 15      # noqa: E731
            return tuple(round(ch(c0, s) + (ch(c1, s) - ch(c0, s)) * u) for s in (8, 4, 0))
    c = stops[-1][1]
    return (c >> 8) & 15, (c >> 4) & 15, c & 15


def rgb12(c: int) -> tuple[int, int, int]:
    return tuple(((c >> s) & 15) * 17 for s in (8, 4, 0))


# ---------------------------------------------------------------------------------------------------------------------
# Font 16x16: szkielety kresek (srodki kresek) w jednostkach pikseli, rysowane okraglym piorem
# ---------------------------------------------------------------------------------------------------------------------
SS = 8                  # nadprobkowanie fontu
SW = 2.7                # grubosc kreski (px)
X0, Y0 = 1.4, 2.2       # lewy gorny rog szkieletu liter w komorce 16x16 (srodek kreski)
CH = 10.4               # wysokosc wersalika po osi kreski (ink: ~1.25 .. 12.95)
W = 8.0                 # standardowa szerokosc litery po osi kreski


def arc(cx, cy, rx, ry, a0, a1, n=24, p=2.0):
    """Luk (super)elipsy: kat w stopniach, 0 = prawo, 90 = gora (os Y w dol); p > 2 daje zaokraglony prostokat."""
    pts = []
    for i in range(n + 1):
        t = math.radians(a0 + (a1 - a0) * i / n)
        c, s = math.cos(t), math.sin(t)
        pts.append((cx + rx * math.copysign(abs(c) ** (2 / p), c), cy - ry * math.copysign(abs(s) ** (2 / p), s)))
    return pts


def ell(w, h, a0=0, a1=360, p=2.3, ox=0.0, oy=0.0):
    return arc(ox + w / 2, oy + h / 2, w / 2, h / 2, a0, a1, 40, p)


def _glyph_defs() -> dict[str, list]:
    """Definicje szkieletow: klucz = znak, wartosc = lista elementow ('P', punkty) kreska lamana albo ('D', x, y) kropka.
    Wspolrzedne po osi kreski, x od 0, y od 0 (gora wersalika) do CH (linia bazowa); y > CH = zejscie pod linie."""
    H = CH
    m = H / 2
    d: dict[str, list] = {}
    P = lambda *pts: ("P", list(pts))      # noqa: E731
    D = lambda x, y: ("D", x, y)           # noqa: E731
    d["A"] = [P((0, H), (W / 2, 0), (W, H)), P((1.5, H * 0.66), (W - 1.5, H * 0.66))]
    d["B"] = [P((0, 0), (0, H)), P((0, 0), (4.6, 0), *arc(4.6, 2.2, 2.4, 2.2, 90, -90, 10), (0, m)),
              P((0, m), (5.0, m), *arc(5.0, m + 2.25, 2.6, 2.25, 90, -90, 10), (0, H))]
    d["C"] = [P(*arc(W / 2 + .2, m, W / 2 + .2, m, 40, 320, 40, 2.6))]
    d["D"] = [P((0, 0), (0, H), (3.8, H), *arc(3.8, m, 3.8, m, -90, 90, 14, 2.4), (0, 0))]
    d["E"] = [P((W, 0), (0, 0), (0, H), (W, H)), P((0, m), (W - 1.4, m))]
    d["F"] = [P((W, 0), (0, 0), (0, H)), P((0, m), (W - 1.6, m))]
    d["G"] = [P(*arc(W / 2 + .2, m, W / 2 + .2, m, 40, 330, 40, 2.6), (W + .2, m + 1.4), (W / 2 + .4, m + 1.4))]
    d["H"] = [P((0, 0), (0, H)), P((W, 0), (W, H)), P((0, m), (W, m))]
    d["I"] = [P((W / 2, 0), (W / 2, H)), P((1.6, 0), (W - 1.6, 0)), P((1.6, H), (W - 1.6, H))]
    d["J"] = [P((W, 0), (W, H - 3), *arc(W - 3.4, H - 3, 3.4, 3, 0, -110, 10, 2.2))]
    d["K"] = [P((0, 0), (0, H)), P((W, 0), (0.6, m + .6), (W, H))]
    d["L"] = [P((0, 0), (0, H), (W, H))]
    d["M"] = [P((0, H), (0, 0), (W / 2 + .5, H * .62), (W + 1, 0), (W + 1, H))]
    d["N"] = [P((0, H), (0, 0), (W, H), (W, 0))]
    d["O"] = [P(*ell(W + .4, H, p=2.6))]
    d["P"] = [P((0, H), (0, 0), (4.8, 0), *arc(4.8, 2.4, 2.6, 2.4, 90, -90, 10), (0, 4.8))]
    d["Q"] = [P(*ell(W + .4, H, p=2.6)), P((W - 2.4, H - 2.4), (W + .8, H + .6))]
    d["R"] = [P((0, H), (0, 0), (4.8, 0), *arc(4.8, 2.4, 2.6, 2.4, 90, -90, 10), (0, 4.8)), P((3.4, 4.8), (W, H))]
    d["S"] = [P(*arc(W / 2 + .2, 2.25, W / 2 + .2 - .3, 2.25, 25, 270, 24, 2.2), *arc(W / 2 + .2, H - 2.25, W / 2 + .2 - .3, 2.25, 90, -155, 24, 2.2))]
    d["T"] = [P((0, 0), (W, 0)), P((W / 2, 0), (W / 2, H))]
    d["U"] = [P((0, 0), (0, H - 3.4), *arc(W / 2, H - 3.4, W / 2, 3.4, 180, 360, 14, 2.2), (W, 0))]
    d["V"] = [P((0, 0), (W / 2, H), (W, 0))]
    d["W"] = [P((0, 0), (1.9, H), (W / 2 + .9, H * .38), (W - .1 + 1, H), (W + 2.9, 0))]
    d["X"] = [P((0, 0), (W, H)), P((W, 0), (0, H))]
    d["Y"] = [P((0, 0), (W / 2, m), (W, 0)), P((W / 2, m), (W / 2, H))]
    d["Z"] = [P((0, 0), (W, 0), (0, H), (W, H))]
    d["0"] = [P(*ell(W, H, p=2.7)), P((W - 1.8, 2.4), (1.8, H - 2.4))]
    d["1"] = [P((1.2, 2.2), (W / 2 + .8, 0), (W / 2 + .8, H)), P((1.2, H), (W - .5, H))]
    d["2"] = [P(*arc(W / 2, 2.6, W / 2, 2.6, 160, -20, 16, 2.2), (0, H), (W, H))]
    d["3"] = [P(*arc(W / 2, 2.2, W / 2 - .2, 2.2, 150, -90, 16, 2.2), *arc(W / 2, H - 2.5, W / 2, 2.5, 90, -150, 16, 2.2))]
    d["4"] = [P((W - 2, H), (W - 2, 0), (0, H * .68), (W, H * .68))]
    d["5"] = [P((W, 0), (.6, 0), (.2, m - .4), *arc(W / 2 - .2, H - 2.9, W / 2 + .2, 3.0, 100, -150, 20, 2.2)[:])]
    d["6"] = [P(*ell(W, 6.2, oy=H - 6.2)), P(*arc(W, H - 3.1, W, H - 3.1, 180, 98, 16))]
    d["7"] = [P((0, 0), (W, 0), (W / 2 - .6, H))]
    d["8"] = [P(*ell(W - 1.0, 5.4, ox=.5)), P(*ell(W, 6.2, oy=H - 6.2))]
    d["9"] = [P(*ell(W, 6.2)), P(*arc(0, 3.1, W, H - 3.1, 0, -82, 16))]
    d[" "] = []
    d["!"] = [P((1, 0), (1, H - 3.6)), D(1, H)]
    d['"'] = [P((0.6, 0), (0.6, 2.4)), P((3.6, 0), (3.6, 2.4))]
    d["#"] = [P((2.2, 0), (1.4, H)), P((5.6, 0), (4.8, H)), P((0, 3.2), (W - .2, 3.2)), P((0, 5.9), (W - .2, 5.9))]
    d["$"] = [P(*arc(W / 2, 2.0, W / 2 - .4, 2.0, 25, 270, 20, 2.2), *arc(W / 2, H - 2.0, W / 2 - .4, 2.0, 90, -155, 20, 2.2)),
              P((W / 2, -.5), (W / 2, H + .5))]
    d["%"] = [P((W, 0), (0, H)), P(*ell(2.6, 2.6, ox=0, oy=-.2)), P(*ell(2.6, 2.6, ox=W - 2.6, oy=H - 2.4))]
    d["&"] = [P((W, H), (.8, 3.0), *arc(2.5, 1.9, 1.6, 1.9, 200, -20, 8), (W - 3.4, 4.2), (0, H - 2.0), *arc(2.0, H - 1.8, 1.9, 1.8, 180, 270, 6), (W - 1.4, 5.6))]
    d["'"] = [P((1, 0), (1, 2.8))]
    d["("] = [P(*arc(4.2, m, 3.2, m + .8, 95, 265, 14))]
    d[")"] = [P(*arc(0.4, m, 3.2, m + .8, 85, -85, 14))]
    d["*"] = [("P", [(W / 2, m - 3.4), (W / 2, m + 3.4)], 2.0), ("P", [(W / 2 - 3.0, m - 1.7), (W / 2 + 3.0, m + 1.7)], 2.0),
              ("P", [(W / 2 + 3.0, m - 1.7), (W / 2 - 3.0, m + 1.7)], 2.0)]
    d["+"] = [P((W / 2, 1.4), (W / 2, H - 1.4)), P((.6, m), (W - .6, m))]
    d[","] = [P((1.5, H - .5), (1.5, H + .2), (.2, H + 2.8))]
    d["-"] = [P((.4, m + .4), (W - .4, m + .4))]
    d["."] = [D(1, H)]
    d["/"] = [P((W - .4, 0), (.4, H))]
    d[":"] = [D(1, 2.6), D(1, H)]
    d[";"] = [D(1.5, 2.6), P((1.5, H - .5), (1.5, H + .2), (.2, H + 2.8))]
    d["<"] = [P((W - .6, .8), (.6, m), (W - .6, H - .8))]
    d["="] = [P((.4, m - 1.6), (W - .4, m - 1.6)), P((.4, m + 1.8), (W - .4, m + 1.8))]
    d[">"] = [P((.6, .8), (W - .6, m), (.6, H - .8))]
    d["?"] = [P(*arc(W / 2, 2.5, W / 2 - .2, 2.5, 160, -50, 16, 2.2), (W / 2, m + .6), (W / 2, m + 1.4)), D(W / 2, H)]
    d["@"] = [P(*ell(W + 1.6, H, 25, 335, 2.4, ox=-.8)), P(*ell(3.0, 3.2, p=2.2, ox=2.3, oy=2.8))]
    d["["] = [P((3.2, 0), (0.4, 0), (0.4, H), (3.2, H))]
    d["\\"] = [P((.4, 0), (W - .4, H))]
    d["]"] = [P((0.4, 0), (3.2, 0), (3.2, H), (0.4, H))]
    d["^"] = [P((.4, 3.4), (W / 2, .2), (W - .4, 3.4))]
    d["_"] = [P((0, H + 1.4), (W, H + 1.4))]
    # 96-100: strzalki gora, dol, lewo, prawo i znak (c)
    d["\x60"] = [P((W / 2, 0), (W / 2, H)), P((.4, 3.6), (W / 2, 0), (W - .4, 3.6))]          # ^ gora (kod 96)
    d["\x61"] = [P((W / 2, 0), (W / 2, H)), P((.4, H - 3.6), (W / 2, H), (W - .4, H - 3.6))]  # dol (97)
    d["\x62"] = [P((0, m), (W + .6, m)), P((3.4, m - 3.4), (0, m), (3.4, m + 3.4))]           # lewo (98)
    d["\x63"] = [P((-.6, m), (W, m)), P((W - 3.4, m - 3.4), (W, m), (W - 3.4, m + 3.4))]      # prawo (99)
    d["\x64"] = [("P", ell(W + 5.0, H + 1.8, p=2.0, ox=-2.5, oy=-.9), 1.5), ("P", arc(W / 2, m, 2.1, 2.2, 40, 320, 16), 1.5)]   # (c)
    return d


def _render_glyph(items: list) -> np.ndarray:
    """Rysuje szkielet z nadprobkowaniem; zwraca pokrycie 16x16 (float 0..1) z nadanym przesunieciem X0/Y0."""
    n = 16 * SS
    img = Image.new("L", (n, n), 0)
    dr = ImageDraw.Draw(img)
    r = SW * SS / 2

    def pt(p):
        return ((X0 + p[0]) * SS, (Y0 + p[1]) * SS)

    for it in items:
        if it[0] == "D":
            cx, cy = pt((it[1], it[2]))
            dr.ellipse([cx - r * 1.05, cy - r * 1.05, cx + r * 1.05, cy + r * 1.05], fill=255)
            continue
        sw = it[2] if len(it) > 2 else SW           # opcjonalna wlasna grubosc kreski
        rr = sw * SS / 2
        pts = [pt(p) for p in it[1]]
        if len(pts) > 1:
            dr.line(pts, fill=255, width=round(sw * SS), joint="curve")
        for (x, y) in pts:                          # kola w wierzcholkach: okragle konce i wygladzone zalamania
            dr.ellipse([x - rr, y - rr, x + rr, y + rr], fill=255)
    a = np.asarray(img, dtype=np.float32) / 255.0
    return a.reshape(16, SS, 16, SS).mean(axis=(1, 3))


def font_glyph_levels(code: int) -> np.ndarray:
    """Poziomy krycia 0..3 glifu `code` (32..100) jako tablica 16x16; ink wysrodkowany w komorce poziomo."""
    key = chr(code)
    items = _glyph_defs().get(key, [])
    cov = _render_glyph(items)
    lv = np.zeros((16, 16), dtype=np.uint8)
    lv[cov >= 1 / 6] = 1
    lv[cov >= 0.5] = 2
    lv[cov >= 5 / 6] = 3
    cols = np.where(lv.any(axis=0))[0]
    if len(cols):
        # srodkowanie: lewy margines = prawy margines (z zaokragleniem w dol), bez wyjscia poza 0..15
        left, right = cols[0], 15 - cols[-1]
        shift = (right - left) // 2
        if shift:
            lv = np.roll(lv, shift, axis=1)
    return lv


def build_font() -> bytes:
    out = bytearray()
    for code in range(FONT_FIRST, FONT_FIRST + FONT_COUNT):
        lv = font_glyph_levels(code)
        for plane in (0, 1):
            for y in range(16):
                w = 0
                for x in range(16):
                    w = (w << 1) | ((int(lv[y, x]) >> plane) & 1)
                out += w.to_bytes(2, "big")
    assert len(out) == FONT_BYTES
    return bytes(out)


# ---------------------------------------------------------------------------------------------------------------------
# Logo 192x64, 4 plany, paleta 16 kolorow (0 = przezroczysty), dithering: szachownica miedzy pelnymi kolorami
# ---------------------------------------------------------------------------------------------------------------------
LOGO_FILE = "assets/hacktro/logo.webp"       # fanowskie logo (330x128 RGBA), poza gitem; sciezka wzgledem korzenia repo
LS = 4                       # nadprobkowanie rysunku zastepczego
SONIC_STROKE = 9.0
SHEAR = 0.26
LETTER_GAP = 6               # odstep wypelnien sasiednich liter (px jednostek rysunku)
TM_X, TM_Y = 312, 18         # prawy gorny rog pliku zrodlowego z znaczkiem TM (x >= TM_X, y < TM_Y)
TM_PIX = ("###.#...#", ".#..##.##", ".#..#.#.#", ".#..#...#", ".#..#...#")   # bialy znaczek TM 9x5 px
ALPHA_CUT = 0.5              # prog alfy: ponizej kolor 0 (przezroczysty, widac gwiazdy)
GROUP_COUNTS = {"yellow": 6, "red": 4, "navy": 2}   # liczba kolorow palety na grupy; reszta: biel, szary, czern
BAYER4 = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], dtype=np.float32)
BAYER4 = (BAYER4 + 0.5) / 16.0               # progi 0..1


def _sonic_skeletons() -> list[tuple[float, list]]:
    """Litery SONIC (rysunek zastepczy): (szerokosc wypelnienia, kreski); wsp. po osi kreski."""
    s = SONIC_STROKE
    hh = 34 - s
    m = hh / 2
    letters = []
    ws = 44.0
    rx = (ws - s) / 2
    ry = hh / 4
    S = arc(rx, ry, rx, ry, 18, 270, 40, 2.15) + arc(rx, hh - ry, rx, ry, 90, -162, 40, 2.15)[1:]
    letters.append((ws, [S]))
    wo = 46.0
    letters.append((wo, [arc((wo - s) / 2, m, (wo - s) / 2, m, 0, 360, 80, 2.7)]))
    wn = 44.0
    letters.append((wn, [[(0, hh), (0, 0), (wn - s, hh), (wn - s, 0)]]))
    letters.append((s + 1.0, [[(0.5, 0), (0.5, hh)]]))
    wc = 44.0
    letters.append((wc, [arc((wc - s) / 2, m, (wc - s) / 2, m, 38, 322, 60, 2.7)]))
    return letters


def _dilate(mask: np.ndarray, radius: int) -> np.ndarray:
    """Dylatacja dyskiem o promieniu `radius` (piksele nadprobkowane)."""
    h, w = mask.shape
    out = np.zeros_like(mask)
    for dy in range(-radius, radius + 1):
        for dx in range(-radius, radius + 1):
            if dx * dx + dy * dy > radius * radius + 1:
                continue
            sh = np.zeros_like(mask)
            ys = slice(max(0, dy), min(h, h + dy))
            yd = slice(max(0, -dy), min(h, h - dy))
            xs = slice(max(0, dx), min(w, w + dx))
            xd = slice(max(0, -dx), min(w, w - dx))
            sh[yd, xd] = mask[ys, xs]
            out |= sh
    return out


_SMALL = {
    "T": ["#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."],
    "H": ["#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"],
    "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
    "G": [".####", "#....", "#....", "#.###", "#...#", "#...#", ".####"],
    "D": ["####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."],
    "O": [".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."],
}


def _lerp_rgb(stops, t):
    t = min(1.0, max(0.0, t))
    for (p0, c0), (p1, c1) in zip(stops, stops[1:]):
        if t <= p1:
            u = 0.0 if p1 == p0 else (t - p0) / (p1 - p0)
            return tuple(c0[i] + (c1[i] - c0[i]) * u for i in range(3))
    return stops[-1][1]


def draw_own_logo() -> Image.Image:
    """Wlasny rysunek logo (gdy brak pliku): SONIC z zoltopomaranczowym gradientem, granatowym konturem i biala obwodka
    oraz czerwona tabliczka z napisem THE HEDGEHOG. RGBA 192x64, bez pasow na szerokosc ekranu."""
    W4, H4 = 192 * LS, LOGO_H * LS
    # --- litery w jednostkach rysunku (nadprobkowane LS), potem skalowanie niejednorodne do docelowego rozmiaru
    letters = _sonic_skeletons()
    s = SONIC_STROKE
    ux = sum(w for w, _ in letters) + LETTER_GAP * (len(letters) - 1) + SHEAR * 34 + 2
    uw, uh = int(ux) + 2, 34 + 2
    mimg = Image.new("L", (uw * LS, uh * LS), 0)
    dr = ImageDraw.Draw(mimg)
    r = s * LS / 2
    x = 1.0
    for wl, strokes in letters:
        for pts in strokes:
            sp = []
            for px, py in pts:
                gx = x + s / 2 + px
                gy = 1 + s / 2 + py
                gx += (35 - gy) * SHEAR
                sp.append((gx * LS, gy * LS))
            dr.line(sp, fill=255, width=round(s * LS), joint="curve")
            for (a, b) in sp:
                dr.ellipse([a - r, b - r, a + r, b + r], fill=255)
        x += wl + LETTER_GAP
    tw, th = int(uw * 0.76 * LS), int(uh * LS)               # litery wezsze w poziomie (0.76), pion bez zmian
    fill = np.asarray(mimg.resize((tw, th), Image.BICUBIC)) > 127
    # --- kompozycja na plotnie 4x
    canvas = np.zeros((H4, W4, 4), dtype=np.float32)
    ox, oy = (W4 - tw) // 2, 6 * LS
    full = np.zeros((H4, W4), dtype=bool)
    full[oy:oy + th, ox:ox + tw] = fill[:H4 - oy, :W4 - ox][:th, :tw]
    navy = _dilate(full, 2 * LS)
    white = _dilate(navy, 2 * LS)
    # tabliczka z napisem: czerwona, pod literami
    lab = np.zeros_like(full)
    ly0, ly1 = oy + th - 2 * LS, oy + th + 14 * LS
    lx0, lx1 = 8 * LS, W4 - 8 * LS
    lab[ly0:ly1, lx0:lx1] = True
    white |= _dilate(lab, 2 * LS)
    yy = np.arange(H4)[:, None]
    ft = np.clip((yy - oy) / max(1, th), 0, 1)
    for yv in range(H4):
        t = float(ft[yv, 0])
        c = _lerp_rgb([(0.0, (245, 170, 30)), (0.55, (255, 225, 50)), (1.0, (255, 245, 90))], t)
        canvas[yv, full[yv]] = (*c, 255)
    # kontur granatowy i biala obwodka (pod wypelnieniem)
    under = np.zeros((H4, W4, 4), dtype=np.float32)
    under[white] = (255, 255, 255, 255)
    under[navy & ~lab] = (30, 50, 130, 255)
    labrows = np.zeros((H4, W4, 4), dtype=np.float32)
    for yv in range(ly0, ly1):
        t = (yv - ly0) / max(1, ly1 - ly0)
        c = _lerp_rgb([(0.0, (230, 40, 50)), (1.0, (150, 15, 25))], t)
        labrows[yv, lab[yv]] = (*c, 255)
    out = under
    out[lab] = labrows[lab]
    out[full] = canvas[full]
    # napis THE HEDGEHOG: 5x7 skalowany 2x, bialy z czarnym cieniem (1 px w prawo-dol)
    text = "THE HEDGEHOG"
    cell, gap, k = 5, 6, 1
    tot = sum((6 if c == " " else cell) + gap for c in text) - gap
    tx0 = (W4 // LS - tot * k) // 2
    ty0 = (ly0 + ly1) // (2 * LS) - (7 * k) // 2 + 1
    for dx, dy, col in ((1, 1, (0, 0, 0, 255)), (0, 0, (255, 255, 255, 255))):
        x0 = tx0
        for ch in text:
            if ch == " ":
                x0 += (6 + gap) * k
                continue
            for gy, row in enumerate(_SMALL[ch]):
                for gx, c in enumerate(row):
                    if c == "#":
                        a, b = (x0 + gx * k + dx) * LS, (ty0 + gy * k + dy) * LS
                        out[b:b + k * LS, a:a + k * LS] = col
            x0 += (cell + gap) * k
    img = Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGBA")
    return img.convert("RGBa").resize((192, LOGO_H), Image.LANCZOS).convert("RGBA")


def strip_white_outline(a: np.ndarray) -> np.ndarray:
    """Usuwa biala obwodke: biel polaczona z przezroczystym tlem znika (biel wewnatrz, np. litery napisu, zostaje), a w polcieniach
    przy krawedzi biel jest odejmowana (kolor = alfa * wlasciwy + (1 - alfa) * biel), zeby nie zostala jasna poswiata."""
    low = a[:, :, :3].min(axis=2).astype(np.float64)
    passable = np.pad((a[:, :, 3] < 128) | (low > 170), 1, constant_values=True)
    mask = Image.fromarray(np.where(passable, 255, 0).astype(np.uint8)).copy()      # copy: floodfill wymaga obrazu do zapisu
    ImageDraw.floodfill(mask, (0, 0), 128)
    outside = np.array(mask) == 128
    near = np.asarray(Image.fromarray(np.where(outside, 255, 0).astype(np.uint8)).filter(ImageFilter.MaxFilter(5))) > 0
    outside, near = outside[1:-1, 1:-1], near[1:-1, 1:-1]
    alpha = np.where(near, np.clip((255.0 - low) / 200.0, 0.0, 1.0), 1.0)
    alpha[outside] = 0.0
    rgb = a[:, :, :3].astype(np.float64)
    safe = np.maximum(alpha, 0.05)[:, :, None]
    out = np.zeros_like(a)
    out[:, :, :3] = np.clip((rgb - 255.0 * (1.0 - safe)) / safe, 0, 255).round()
    out[:, :, 3] = (alpha * 255).round()
    return out


def _hsv(rgb: np.ndarray):
    r, g, b = [rgb[:, i] / 255.0 for i in range(3)]
    mx, mn = np.maximum(np.maximum(r, g), b), np.minimum(np.minimum(r, g), b)
    d = mx - mn
    h = np.zeros_like(mx)
    nz = d > 1e-6
    rm, gm, bm = nz & (mx == r), nz & (mx == g) & (mx != r), nz & (mx == b) & (mx != r) & (mx != g)
    h[rm] = ((g - b)[rm] / d[rm]) % 6
    h[gm] = (b - r)[gm] / d[gm] + 2
    h[bm] = (r - g)[bm] / d[bm] + 4
    return h * 60, np.where(mx > 0, d / np.maximum(mx, 1e-6), 0), mx


def _classify(rgb: np.ndarray) -> np.ndarray:
    """Grupy: 0 biel/szarosc, 1 czern, 2 granat/niebieski, 3 zolty-pomaranczowy, 4 czerwony."""
    h, s, v = _hsv(rgb)
    g = np.zeros(len(rgb), dtype=np.uint8)
    g[(s < 0.3) & (v < 0.3)] = 1
    g[(s >= 0.3) & (v < 0.25)] = 1
    col = (s >= 0.3) & (v >= 0.25)
    g[col & (h >= 180) & (h < 280)] = 2
    g[col & (h >= 20) & (h < 75)] = 3
    g[col & ((h < 20) | (h >= 330))] = 4
    return g


def _q444(c: np.ndarray) -> np.ndarray:
    return np.clip(np.round(c / 17.0), 0, 15).astype(np.int32)


def _cluster_luma(rgb: np.ndarray, n: int) -> list[np.ndarray]:
    """Deterministyczny podzial po luminancji (kwantyle + 8 iteracji Lloyda); zwraca n srednich kolorow (RGB 0..255)."""
    luma = rgb @ np.array([0.30, 0.59, 0.11])
    order = np.argsort(luma, kind="stable")
    cent = [rgb[order[int((i + 0.5) * len(order) / n)]] for i in range(n)]
    cent = np.array(cent, dtype=np.float64)
    for _ in range(8):
        d = ((rgb[:, None, :] - cent[None]) ** 2).sum(axis=2)
        lab = d.argmin(axis=1)
        for i in range(n):
            if (lab == i).any():
                cent[i] = rgb[lab == i].mean(axis=0)
    return sorted(cent, key=lambda c: float(c @ np.array([0.30, 0.59, 0.11])))


def quantize_logo(img: Image.Image) -> tuple[np.ndarray, list[int]]:
    """Zwraca (indeksy 64x192, paleta 16 x $0RGB). Kolor 0 = przezroczysty ($000); czern cienia = osobny kolor ($111)."""
    arr = np.array(img)
    alpha = arr[:, :, 3] / 255.0
    solid = alpha >= ALPHA_CUT
    rgb = arr[:, :, :3].astype(np.float64).reshape(-1, 3)
    solid_f = solid.reshape(-1)
    px = rgb[solid_f]
    grp = _classify(px)
    pal: list[tuple[int, int, int]] = [(0, 0, 0)]                     # 0 przezroczysty
    groups: list[tuple[str, list[int]]] = []
    def add(color):
        c = tuple(int(v) for v in _q444(np.array(color)))
        for d in ((0, 0, 0), (1, 1, 0), (0, 1, 0), (1, 0, 0), (0, 0, 1), (1, 1, 1), (-1, -1, 0), (-1, 0, 0), (0, -1, 0)):
            cand = tuple(min(15, max(0, c[i] + d[i])) for i in range(3))
            if cand not in pal and cand != (0, 0, 0):             # kolory palety musza byc rozne (i rozne od koloru 0)
                c = cand
                break
        pal.append(c)
        return len(pal) - 1
    white = add((255, 255, 255))
    gray = add(px[grp == 0].mean(axis=0) if (grp == 0).any() else (170, 170, 190))
    black = add((17, 17, 17))
    navy = [add(c) for c in _cluster_luma(px[grp == 2], GROUP_COUNTS["navy"])] if (grp == 2).any() else []
    yel = [add(c) for c in _cluster_luma(px[grp == 3], GROUP_COUNTS["yellow"])]
    red = [add(c) for c in _cluster_luma(px[grp == 4], GROUP_COUNTS["red"])]
    # szary wybieramy sposrod polowicznych tonow bieli: srednia pikseli z grupy 0 o jasnosci < 230 (polcienie krawedzi)
    mid = px[(grp == 0) & (px.mean(axis=1) < 235)]
    if len(mid):
        pal[gray] = tuple(int(v) for v in _q444(mid.mean(axis=0)))
    assert len(pal) == 16, len(pal)
    palc = np.array([[c * 17 for c in p] for p in pal], dtype=np.float64)
    idx = np.zeros(len(rgb), dtype=np.uint8)
    h, w = img.height, img.width
    yy, xx = np.divmod(np.arange(h * w), w)
    thr = BAYER4[yy % 4, xx % 4]
    luma = palc @ np.array([0.30, 0.59, 0.11])
    ramps = [sorted(yel, key=lambda i: luma[i]), sorted(red, key=lambda i: luma[i])]
    sel = np.where(solid_f)[0]
    d = ((rgb[sel][:, None, :] - palc[None, 1:, :]) ** 2).sum(axis=2)
    is_red = np.zeros(h * w, dtype=bool)
    is_red[sel] = np.isin(d.argmin(axis=1) + 1, red)
    bar = is_red.reshape(h, w).mean(axis=1) > 0.25                       # wiersze czerwonej belki; poza nia czerwien to tylko
    d[np.ix_(~bar[yy[sel]], [i - 1 for i in red])] = np.inf              # przypadkowe polcienie krawedzi zolty/granat
    near = d.argmin(axis=1) + 1                                          # najblizszy kolor bez ditheru (1..15)
    out = near.copy()
    lum_px = rgb[sel] @ np.array([0.30, 0.59, 0.11])
    for ramp in ramps:
        rl = np.array([luma[i] for i in ramp])
        inr = np.isin(near, ramp)
        for k in np.where(inr)[0]:
            L = lum_px[k]
            j = int(np.searchsorted(rl, L))
            if j <= 0:
                out[k] = ramp[0]
            elif j >= len(ramp):
                out[k] = ramp[-1]
            else:
                f = (L - rl[j - 1]) / max(1e-6, rl[j] - rl[j - 1])
                out[k] = ramp[j] if f > thr[sel[k]] else ramp[j - 1]
    idx[sel] = out
    return idx.reshape(h, w), [(r << 8) | (g << 4) | b for r, g, b in pal]


# Napis na belce: wlasne litery 8 x 11 px (kreska 3 px), rysowane recznie; skalowane z pliku sa nierowne
def _bar_letters() -> dict[str, list[str]]:
    v, f, left = "###..###", "########", "###....."
    return {"T": [f] * 3 + ["..####.."] * 8, "H": [v] * 4 + [f] * 3 + [v] * 4,
            "E": [f] * 3 + [left] + ["#######."] * 3 + [left] + [f] * 3,
            "D": ["######..", "#######."] + [f] + [v] * 5 + [f] + ["#######.", "######.."],
            "O": [".######."] + [f] * 2 + [v] * 5 + [f] * 2 + [".######."],
            "G": [".######."] + [f] * 2 + [left, left, "###.####", "###.####", v] + [f] * 2 + [".######."]}


BAR_STEP, BAR_SPACE = 13, 9                  # krok litery i dodatkowy odstep miedzy wyrazami (px)

# Paleta pikselowa logo z pliku: 0 przezroczysty, potem grupy
PX_PAL = [0x000, 0xFFF, 0x001, 0xFF9, 0xFE3, 0xFC1, 0xFA0, 0xE70, 0xA40, 0x56D, 0x23A, 0x125, 0xF65, 0xD22, 0xA11, 0x611]
PX_WHITE, PX_BLACK, PX_Y_HI, PX_Y_LO = 1, 2, 3, 8
PX_Y_RAMP = (7, 6, 5, 4)                     # gora (pomaranczowy) -> dol (zolty)
PX_N_HI, PX_NAVY, PX_N_LO = 9, 10, 11
PX_R_HI, PX_R_RAMP, PX_R_LO = 12, (13, 14), 15


def _shift(m: np.ndarray, dx: int, dy: int) -> np.ndarray:
    """Maska przesunieta o (dx, dy); poza polem False."""
    p = np.pad(m, 1)
    return np.roll(p, (dy, dx), (0, 1))[1:-1, 1:-1]


def _dither_rows(idx: np.ndarray, m: np.ndarray, ramp) -> None:
    """Pionowy gradient po kolorach ramp w masce m, dithering: szachownica miedzy pelnymi kolorami."""
    ys = np.where(m.any(axis=1))[0]
    y0, y1 = int(ys[0]), int(ys[-1])
    yy, xx = np.indices(m.shape)
    t = np.clip((yy - y0) / max(1, y1 - y0), 0, 1) * (len(ramp) - 1)
    k = np.minimum(np.floor(t).astype(int), len(ramp) - 2)
    # tylko pelny kolor albo szachownica: rzadsze wzory Bayera daja samotne kropki
    f = t - k
    k = k + ((f > 2 / 3) | ((f > 1 / 3) & ((yy + xx) % 2 == 0)))
    idx[m] = np.array(ramp, dtype=np.uint8)[k][m]


def _clean(m: np.ndarray) -> np.ndarray:
    """Wygladza maske: usuwa wystajace pojedyncze piksele (<= 1 sasiad) i zalewa dziurki (>= 3 sasiadow z 4)."""
    for _ in range(4):
        n = sum(_shift(m, dx, dy).astype(int) for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
        m = (m & (n >= 2)) | (~m & (n >= 3))
    return m


def _edge(m: np.ndarray, d: int) -> np.ndarray:
    """Krawedz 1 px maski: d = 1 z gory i lewej, d = -1 z dolu i prawej; bez pikseli, ktore nie maja sasiada w tej krawedzi."""
    e = m & ~(_shift(m, 0, d) & _shift(m, d, 0))
    n = sum(_shift(e, dx, dy).astype(int) for dx in (-1, 0, 1) for dy in (-1, 0, 1) if dx or dy)
    return e & (n > 0)


def pixel_logo(path: Path) -> np.ndarray:
    """Pixel art z pliku: z obrazu pochodza tylko KSZTALTY (maski 1-bitowe w 64 liniach, twarde krawedzie), kolory sa kladzione
    od nowa: gradient z szachownica, swiatlo z lewej-gory i cien z prawej-dolu po 1 px. Zwraca indeksy LOGO_H x LOGO_W (PX_PAL)."""
    a = np.array(Image.open(path).convert("RGBA"))
    a[:TM_Y, TM_X:, 3] = 0
    a = strip_white_outline(a)
    ys, xs = np.where(a[:, :, 3] > 127)
    a = a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h, w = a.shape[:2]
    grp = _classify(a[:, :, :3].reshape(-1, 3).astype(np.float64)).reshape(h, w)
    body = a[:, :, 3] > 127
    nw = round(w * LOGO_H / h)
    off = (LOGO_W - nw) // 2

    def mask(m: np.ndarray, cut: float = 0.5) -> np.ndarray:
        small = Image.fromarray((m * 255).astype(np.uint8)).resize((nw, LOGO_H), Image.BOX)
        out = np.zeros((LOGO_H, LOGO_W), dtype=bool)
        out[:, off:off + nw] = np.asarray(small) >= cut * 255
        return out

    red_rows = ((grp == 4) & body).mean(axis=1) > 0.25
    bar_top = int(np.where(red_rows)[0][0])
    rows = np.arange(h)[:, None]
    shape = _clean(mask(body & (rows < bar_top)))
    yellow = _clean(mask(body & (grp == 3) & (rows < bar_top)) & shape)
    bar = mask(body & (rows >= bar_top))
    text = np.zeros_like(bar)
    by, bx = np.where(bar)
    tx = (int(bx.min()) + int(bx.max()) + 1 - (11 * BAR_STEP + BAR_SPACE - 5)) // 2
    ty = (int(by.min()) + int(by.max()) + 1 - 11) // 2
    letters = _bar_letters()
    for c in "THE HEDGEHOG":
        if c == " ":
            tx += BAR_SPACE
            continue
        text[ty:ty + 11, tx:tx + 8] = np.array([[q == "#" for q in row] for row in letters[c]])
        tx += BAR_STEP
    idx = np.zeros((LOGO_H, LOGO_W), dtype=np.uint8)
    # granatowa podstawa: jasna krawedz u gory / z lewej, ciemna u dolu / z prawej
    idx[shape] = PX_NAVY
    idx[_edge(shape, 1)] = PX_N_HI
    idx[_edge(shape, -1)] = PX_N_LO
    # cien liter na granacie, potem litery z gradientem i fazka 1 px
    idx[_shift(yellow, 1, 1) & shape & ~yellow] = PX_N_LO
    _dither_rows(idx, yellow, PX_Y_RAMP)
    idx[_edge(yellow, -1)] = PX_Y_LO
    idx[_edge(yellow, 1)] = PX_Y_HI
    # belka: gradient, jasna linia u gory, ciemna u dolu; napis bialy z cieniem 1 px
    _dither_rows(idx, bar, PX_R_RAMP)
    idx[_edge(bar, 1)] = PX_R_HI
    idx[_edge(bar, -1)] = PX_R_LO
    idx[_shift(text, 1, 1) & bar] = PX_BLACK
    idx[text] = PX_WHITE
    for y, row in enumerate(TM_PIX):
        for x, c in enumerate(row):
            if c == "#":
                idx[y, off + nw + 2 + x] = PX_WHITE
    return idx


def logo_source(root: Path | None = None) -> Path | None:
    """Lokalny plik logo (SONIC_HT_LOGO / hacktro_logo / assets/hacktro/logo.webp) albo None."""
    from tools import localpaths  # noqa: PLC0415
    for c in (localpaths.get("hacktro_logo"), Path(root or ROOT) / LOGO_FILE):
        if c and Path(c).is_file():
            return Path(c)
    return None


def convert_logo(path: Path) -> tuple[bytes, bytes]:
    """(paleta 32 B, 4 plany logo 6144 B) z pliku obrazu."""
    return _pack_logo(pixel_logo(path), PX_PAL)


def _pack_logo(idx: np.ndarray, pal: list[int]) -> tuple[bytes, bytes]:
    palb = b"".join(c.to_bytes(2, "big") for c in pal)
    planes = bytearray()
    for plane in range(4):
        planes += np.packbits(((idx >> plane) & 1).astype(np.uint8), axis=1).tobytes()
    assert len(palb) == PAL_BYTES and len(planes) == LOGO_BYTES
    return palb, bytes(planes)


def build_logo(root: Path | None = None, use_file: bool = True) -> tuple[bytes, bytes, str]:
    """(paleta 32 B, 4 plany logo 6144 B, opis zrodla). Kolejnosc: plik zrodlowy -> gotowe tools/data/htlogo.bin -> rysunek.

    use_file=False pomija oba pierwsze (test deterministycznego rysunku)."""
    path = logo_source(root) if use_file else None
    if path is not None:
        palb, planes = convert_logo(path)
        return palb, planes, "plik %s" % path.name
    if use_file and PREBUILT_LOGO.is_file():
        data = PREBUILT_LOGO.read_bytes()
        if len(data) != PAL_BYTES + LOGO_BYTES:
            raise RuntimeError("%s: zly rozmiar %d" % (PREBUILT_LOGO, len(data)))
        return data[:PAL_BYTES], data[PAL_BYTES:], "gotowe %s" % PREBUILT_LOGO.relative_to(ROOT).as_posix()
    palb, planes = _pack_logo(*quantize_logo(draw_own_logo()))
    return palb, planes, "wlasny rysunek (brak pliku %s i %s)" % (LOGO_FILE, PREBUILT_LOGO.name)


LAST_SOURCE = ""


def build(root: Path | None = None, use_file: bool = True) -> bytes:
    global LAST_SOURCE
    palb, planes, LAST_SOURCE = build_logo(root, use_file)
    data = build_font() + palb + planes
    assert len(data) == TOTAL_BYTES
    return data


# ---------------------------------------------------------------------------------------------------------------------
# Podglad
# ---------------------------------------------------------------------------------------------------------------------
def _decode_font(data: bytes, code: int) -> np.ndarray:
    base = (code - FONT_FIRST) * GLYPH_BYTES
    lv = np.zeros((16, 16), dtype=np.uint8)
    for plane in (0, 1):
        for y in range(16):
            w = int.from_bytes(data[base + plane * 32 + y * 2: base + plane * 32 + y * 2 + 2], "big")
            for x in range(16):
                lv[y, x] |= ((w >> (15 - x)) & 1) << plane
    return lv


def _decode_pal(data: bytes) -> list[int]:
    return [int.from_bytes(data[FONT_BYTES + 2 * i: FONT_BYTES + 2 * i + 2], "big") for i in range(16)]


def _decode_logo(data: bytes) -> np.ndarray:
    idx = np.zeros((LOGO_H, LOGO_W), dtype=np.uint8)
    base = FONT_BYTES + PAL_BYTES
    for plane in range(4):
        raw = np.frombuffer(data[base + plane * LOGO_PLANE: base + (plane + 1) * LOGO_PLANE], dtype=np.uint8)
        idx |= (np.unpackbits(raw.reshape(LOGO_H, LOGO_W // 8), axis=1) << plane).astype(np.uint8)
    return idx


def render_text(data: bytes, text: str, width: int = 320) -> np.ndarray:
    """Przykladowa linia tekstu: gradient fontu w pionie (rgb 16 x width x 3), czarne tlo."""
    img = np.zeros((16, width, 3), dtype=np.uint8)
    for y in range(16):
        r, g, b = lerp_stops(FONT_GRAD_STOPS, y / 15)
        full = np.array([r, g, b], dtype=np.float32) * 17
        for i, ch in enumerate(text):
            code = ord(ch)
            if not FONT_FIRST <= code < FONT_FIRST + FONT_COUNT or i * 16 + 16 > width:
                continue
            lv = _decode_font(data, code)
            for x in range(16):
                if lv[y, x]:
                    img[y, i * 16 + x] = np.round(full * lv[y, x] / 3)
    return img


def preview(path: str, use_file: bool = True) -> None:
    data = build(use_file=use_file)
    sc = 3
    logo = _decode_logo(data)
    pal = np.array([rgb12(c) for c in _decode_pal(data)], dtype=np.uint8)
    rgb = pal[logo]
    rng = np.random.RandomState(7)
    bgc = np.zeros((90, 320, 3), dtype=np.uint8)            # czarne tlo z gwiazdami (widoczne przez kolor 0)
    for _ in range(120):
        bgc[rng.randint(0, 90), rng.randint(0, 320)] = (70, 70, 70) if rng.rand() < .6 else (190, 190, 190)
    top = bgc.copy()
    ox = (320 - LOGO_W) // 2
    sub = top[5:5 + LOGO_H, ox:ox + LOGO_W]
    sub[logo != 0] = rgb[logo != 0]
    chars = "".join(chr(c) for c in range(FONT_FIRST, FONT_FIRST + FONT_COUNT))
    rows = [render_text(data, chars[i:i + 20]) for i in range(0, len(chars), 20)]
    for t in ["SONIC THE HEDGEHOG 1991!", "(C) 1991 SEGA - 512 KB, 1 FLOPPY"]:
        rows.append(render_text(data, t.replace("(C)", "\x64")))
    sep = np.zeros((2, 320, 3), dtype=np.uint8)
    pieces = [top, sep]
    for r in rows:
        pieces += [r, sep]
    canvas = np.concatenate(pieces, axis=0)
    big = np.kron(canvas, np.ones((sc, sc, 1), dtype=np.uint8))
    Image.fromarray(big, "RGB").save(path)
    print("podglad: %s (%dx%d), zrodlo logo: %s" % (path, big.shape[1], big.shape[0], LAST_SOURCE))


def main(argv: list[str]) -> int:
    nofile = "--bez-pliku" in argv
    argv = [a for a in argv if a != "--bez-pliku"]
    if len(argv) >= 3 and argv[1] == "--preview":
        Path(argv[2]).parent.mkdir(parents=True, exist_ok=True)
        preview(argv[2], not nofile)
        return 0
    if len(argv) == 2:
        dst = Path(argv[1])
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.write_bytes(build(use_file=not nofile))
        print("zapisano %s (%d B), logo: %s" % (dst, TOTAL_BYTES, LAST_SOURCE))
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
