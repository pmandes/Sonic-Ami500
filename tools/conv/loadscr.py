"""Ekran ladowania (issue #3): obraz 320 x LS_H, 2 plany (4 odcienie szarosci), kompresja ZX0 -> build/<profil>/loadscr.zx0
oraz include/gen/loadscr.i (stale dla src/platform/loadscr.s).

Zawartosc: napis "LOADING..." (czcionka z ekranu game over: kafle tla ART_09_351F, litery 16 x 16 px, biel z szarym cieniem),
pasek postepu z 34 prazkow w zaokraglonej ramce (jak wskaznik baterii) i napis "PLEASE WAIT".

DANE CHRONIONE: glify z ROM-u powstaja wylacznie w czasie budowy z modelu logicznego (build/sms/ghz1/screens.npz) i trafiaja do
build/ i include/gen/ (poza gitem). Przy --assets fixture (bez ROM-u) czcionke daje WLASNA czcionka blokowa 5 x 7 zdefiniowana
ponizej (nie jest to czcionka SMS).

Uklad bitmapy (plan po planie, bez przeplotu): plan 0 (40 * LS_H B), potem plan 1 (40 * LS_H B); piksel = bit0 + 2 * bit1:
  0 = tlo (czern), 1 = prazek zgaszony (ciemna szarosc), 2 = ramka i cien liter (jasna szarosc), 3 = biel (litery, prazek zapalony).
Zapalenie prazka = OR bajtu LS_STRIPE_PAT w planie 1 w wierszach prazka (plan 0 ma juz bit prazka) -> kolor 1 -> 3.

Uzycie: python -m tools.conv.loadscr [--assets fixture|sms]   (podglad PNG w build/loadscr/loadscr_preview.png)
"""
from __future__ import annotations

from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]

# --- uklad (piksele lores; 320 px = 40 B na wiersz) ---
W = 320
ROW = W // 8                      # 40 B
GLYPH_H = 16                      # wysokosc liter
GAP_LETTER = 2                    # odstep miedzy literami (px)
GAP_WORD = 12                     # spacja (px)
DOT = 3                           # bok kropki (px); kropka stoi na linii bazowej liter
GAP_DOT = 3
Y_TEXT1 = 1
FRAME_Y = Y_TEXT1 + GLYPH_H + 20  # 37
FRAME_H = 26
FRAME_X0, FRAME_X1 = 16, 304      # ramka: x 16..303 (288 px)
FRAME_R = 8                       # promien rogow zewnetrznych (px)
FRAME_T = 2                       # grubosc obrysu
Y_TEXT2 = FRAME_Y + FRAME_H + 20  # 83
H = Y_TEXT2 + GLYPH_H + 1         # 100
N_STRIPES = 34
STRIPE_BYTE0 = 3                  # pierwszy bajt prazkow (x = 24)
STRIPE_PITCH = 1                  # bajtow na prazek (8 px: 6 px prazek + 2 px przerwy)
STRIPE_PAT = 0x7E                 # wzorzec bajtu prazka
STRIPE_Y0 = FRAME_Y + 5           # pierwszy wiersz prazka
STRIPE_H = 16
PALETTE = (0x000, 0x333, 0x999, 0xFFF)   # COLOR00..03 (0RGB)
SHADE_SMS = {0: 0, 12: 2, 15: 3}  # indeks kafla SMS (czcionka uzywa tylko 0, 12 i 15) -> odcien Amigi

# --- rozmieszczenie kafli liter w ART_09_351F: litera n (A=0): wiersz-pary n // 8, kolumna n % 8; lewa gorna polowka = tile 0x20 * (n // 8) + 2 * (n % 8) ... ---
# Para wierszy kafli: A..G w tilach 0x02..0x0F (A zaczyna sie od kolumny 1), H..O od 0x20, P..W od 0x40, X..Z od 0x60. Dolna polowka = +0x10.
LETTER_TILE = {c: t for c, t in zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ",
                                    [0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C, 0x0E, 0x20, 0x22, 0x24, 0x26, 0x28, 0x2A, 0x2C, 0x2E,
                                     0x40, 0x42, 0x44, 0x46, 0x48, 0x4A, 0x4C, 0x4E, 0x60, 0x62, 0x64])}

# --- czcionka zastepcza fixture: 5 x 7, skalowana x2 (10 x 14) + cien o 1 px (11 x 15 w polu 16 x ...) ---
BLOCK_FONT = {
    "L": ["X....", "X....", "X....", "X....", "X....", "X....", "XXXXX"],
    "O": [".XXX.", "X...X", "X...X", "X...X", "X...X", "X...X", ".XXX."],
    "A": [".XXX.", "X...X", "X...X", "XXXXX", "X...X", "X...X", "X...X"],
    "D": ["XXXX.", "X...X", "X...X", "X...X", "X...X", "X...X", "XXXX."],
    "I": ["XXXXX", "..X..", "..X..", "..X..", "..X..", "..X..", "XXXXX"],
    "N": ["X...X", "XX..X", "X.X.X", "X.X.X", "X..XX", "X...X", "X...X"],
    "G": [".XXXX", "X....", "X....", "X.XXX", "X...X", "X...X", ".XXX."],
    "P": ["XXXX.", "X...X", "X...X", "XXXX.", "X....", "X....", "X...."],
    "E": ["XXXXX", "X....", "X....", "XXXX.", "X....", "X....", "XXXXX"],
    "S": [".XXXX", "X....", "X....", ".XXX.", "....X", "....X", "XXXX."],
    "W": ["X...X", "X...X", "X...X", "X.X.X", "X.X.X", "XX.XX", "X...X"],
    "T": ["XXXXX", "..X..", "..X..", "..X..", "..X..", "..X..", "..X.."],
}


def glyphs_block() -> dict[str, np.ndarray]:
    """Zastepcza czcionka blokowa: [16, w] odcieni 0/2/3 (biel + cien 1 px w dol i w prawo, linia bazowa w wierszu 14)."""
    out = {}
    for ch, rows in BLOCK_FONT.items():
        bm = np.array([[1 if c == "X" else 0 for c in r] for r in rows], np.uint8)
        big = np.kron(bm, np.ones((2, 2), np.uint8))             # 14 x 10
        g = np.zeros((GLYPH_H, big.shape[1] + 1), np.uint8)
        sh = np.zeros_like(g)
        sh[1:15, 1:11] = big
        g[sh > 0] = 2
        g[0:14, 0:10][big > 0] = 3
        out[ch] = g
    return out


def glyphs_sms(bg_tiles: np.ndarray) -> dict[str, np.ndarray]:
    """Litery z kafli tla ART_09_351F: [16, w] odcieni 0/2/3, przyciete poziomo do tuszu."""
    out = {}
    for ch in "LOADINGPEWST":
        t = LETTER_TILE[ch]
        g = np.vstack([np.hstack([bg_tiles[t], bg_tiles[t + 1]]), np.hstack([bg_tiles[t + 16], bg_tiles[t + 17]])])
        bad = set(np.unique(g).tolist()) - set(SHADE_SMS)
        if bad:
            raise ValueError("litera %s: nieoczekiwane indeksy kafli %s" % (ch, sorted(bad)))
        lut = np.zeros(16, np.uint8)
        for k, v in SHADE_SMS.items():
            lut[k] = v
        out[ch] = lut[g]
    return out


def trim(g: np.ndarray) -> np.ndarray:
    cols = np.where(g.any(axis=0))[0]
    return g[:, cols.min():cols.max() + 1]


def line_width(items: list[np.ndarray | int]) -> int:
    return sum(i if isinstance(i, int) else i.shape[1] for i in items)


def draw_text(img: np.ndarray, y: int, text: str, glyphs: dict[str, np.ndarray], dots: int = 0) -> None:
    """Rysuje wiersz tekstu wysrodkowany w poziomie; opcjonalnie `dots` kwadratowych kropek na linii bazowej (po tekscie)."""
    items: list[np.ndarray | int] = []
    for i, ch in enumerate(text):
        if ch == " ":
            items.append(GAP_WORD - GAP_LETTER)
        else:
            items.append(trim(glyphs[ch]))
        if i != len(text) - 1:
            items.append(GAP_LETTER)
    base = max(int(np.where((g == 3).any(axis=1))[0].max()) for g in glyphs.values())   # linia bazowa = ostatni wiersz bieli liter
    dot = np.zeros((GLYPH_H, DOT), np.uint8)
    dot[base - DOT + 1:base + 1, :] = 3                   # biala kropka stoi na linii bazowej
    dot[base + 1:base + 2, :] = 2                         # cien pod kropka (jak pod stopkami szeryfow)
    for k in range(dots):
        items.append(GAP_DOT + (GAP_LETTER if k == 0 else 0))
        items.append(dot)
    x = (W - line_width(items)) // 2
    for it in items:
        if isinstance(it, int):
            x += it
            continue
        reg = img[y:y + GLYPH_H, x:x + it.shape[1]]
        np.copyto(reg, it, where=it > 0)
        x += it.shape[1]


def rounded(h: int, w: int, r: int) -> np.ndarray:
    """Maska prostokata h x w z zaokraglonymi rogami o promieniu r: obejmuje wiersze 0..h-1 i kolumny 0..w-1 (rogi symetryczne)."""
    yy, xx = np.mgrid[0:h, 0:w]
    cx = np.clip(xx, r, w - 1 - r)
    cy = np.clip(yy, r, h - 1 - r)
    return (xx - cx) ** 2 + (yy - cy) ** 2 <= r * r if r else np.ones((h, w), bool)   # srodki pikseli; zajmuje cale h x w (0..h-1, 0..w-1)


def build_index(glyphs: dict[str, np.ndarray]) -> np.ndarray:
    """Obraz indeksow [H, 320] (0-3) z wszystkimi prazkami zgaszonymi."""
    img = np.zeros((H, W), np.uint8)
    draw_text(img, Y_TEXT1, "LOADING", glyphs, dots=3)
    draw_text(img, Y_TEXT2, "PLEASE WAIT", glyphs)
    fw = FRAME_X1 - FRAME_X0
    outer = rounded(FRAME_H, fw, FRAME_R)
    inner = np.zeros_like(outer)
    inner[FRAME_T:FRAME_H - FRAME_T, FRAME_T:fw - FRAME_T] = rounded(FRAME_H - 2 * FRAME_T, fw - 2 * FRAME_T, FRAME_R - FRAME_T)
    reg = img[FRAME_Y:FRAME_Y + FRAME_H, FRAME_X0:FRAME_X1]
    reg[outer & ~inner] = 2
    for i in range(N_STRIPES):
        x0 = (STRIPE_BYTE0 + i * STRIPE_PITCH) * 8
        for b in range(8):
            if STRIPE_PAT >> (7 - b) & 1:
                img[STRIPE_Y0:STRIPE_Y0 + STRIPE_H, x0 + b] = 1
    return img


def to_planes(idx: np.ndarray) -> bytes:
    p0 = np.packbits(idx & 1, axis=1)
    p1 = np.packbits(idx >> 1, axis=1)
    return p0.tobytes() + p1.tobytes()


def diw(h: int) -> tuple[int, int]:
    """DIWSTRT/DIWSTOP: okno h linii wysrodkowane pionowo na ekranie PAL (srodek = linia $ac), poziom jak STD_DIW (320 px)."""
    top = 0xAC - h // 2
    bot = top + h
    assert top >= 0x2C and bot <= 0x12C
    return (top << 8) | 0x81, ((bot & 0xFF) << 8) | 0xC1   # V8 STOP wynika z V7 (bot < $100 -> bit 8 = 0)


def render_preview(idx: np.ndarray, lit: int = 0) -> np.ndarray:
    img = idx.copy()
    for i in range(lit):
        x0 = (STRIPE_BYTE0 + i * STRIPE_PITCH) * 8
        for b in range(8):
            if STRIPE_PAT >> (7 - b) & 1:
                img[STRIPE_Y0:STRIPE_Y0 + STRIPE_H, x0 + b] = 3
    pal = np.array([[(c >> 8 & 15) * 17, (c >> 4 & 15) * 17, (c & 15) * 17] for c in PALETTE], np.uint8)
    return pal[img]


def build(bg_tiles: np.ndarray | None, build_dir: Path, inc_dir: Path, preview: Path | None = None) -> dict:
    """Generuje loadscr.zx0 (build_dir) i loadscr.i (inc_dir). bg_tiles None = czcionka zastepcza (fixture)."""
    from tools import zx0  # noqa: PLC0415
    glyphs = glyphs_block() if bg_tiles is None else glyphs_sms(bg_tiles)
    idx = build_index(glyphs)
    raw = to_planes(idx)
    packed = zx0.compress(raw)
    if len(packed) & 1:
        packed += b"\0"
    build_dir.mkdir(parents=True, exist_ok=True)
    inc_dir.mkdir(parents=True, exist_ok=True)
    (build_dir / "loadscr.zx0").write_bytes(packed)
    ds, de = diw(H)
    consts = {
        "LS_H": H, "LS_ROW": ROW, "LS_PLANE": ROW * H, "LS_SIZE": 2 * ROW * H, "LS_PACKED": len(packed),
        "LS_NSTRIPE": N_STRIPES, "LS_STRIPE_PAT": STRIPE_PAT, "LS_STRIPE_X": STRIPE_BYTE0, "LS_STRIPE_PITCH": STRIPE_PITCH,
        "LS_STRIPE_Y": STRIPE_Y0, "LS_STRIPE_H": STRIPE_H, "LS_DIWSTRT": ds, "LS_DIWSTOP": de,
        "LS_COL1": PALETTE[1], "LS_COL2": PALETTE[2], "LS_COL3": PALETTE[3],
    }
    txt = ["; loadscr.i - GENEROWANY przez tools/conv/loadscr.py (nie edytowac, poza gitem)", ""]
    txt += ["%-18s equ $%x" % (k, v) if k.startswith("LS_DIW") or k.startswith("LS_COL") or k == "LS_STRIPE_PAT" else "%-18s equ %d" % (k, v)
            for k, v in consts.items()]
    (inc_dir / "loadscr.i").write_text("\n".join(txt) + "\n", encoding="utf-8", newline="\n")
    if preview is not None:
        from PIL import Image  # noqa: PLC0415
        preview.parent.mkdir(parents=True, exist_ok=True)
        pv = np.vstack([render_preview(idx, 0), render_preview(idx, N_STRIPES // 2)])
        Image.fromarray(np.kron(pv, np.ones((3, 3, 1), np.uint8))).save(preview)
    return {"raw": len(raw), "packed": len(packed), "h": H}


def main(argv: list[str] | None = None) -> int:
    import argparse  # noqa: PLC0415
    import sys  # noqa: PLC0415
    sys.path.insert(0, str(ROOT))
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--assets", choices=("fixture", "sms"), default="fixture")
    ap.add_argument("--out", default=str(ROOT / "build" / "loadscr"))
    a = ap.parse_args(argv)
    bg = None
    if a.assets == "sms":
        z = np.load(ROOT / "build" / "sms" / "ghz1" / "screens.npz")
        bg = z["bg_tiles"]
    out = Path(a.out)
    res = build(bg, out, out, out / "loadscr_preview.png")
    print(res)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
