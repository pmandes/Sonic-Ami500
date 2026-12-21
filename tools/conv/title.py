"""Ekran tytulowy: obraz tla 256x192 + lata (napis PRESS BUTTON, dlon Sonica) + paleta + animacja -> pliki zasobow Amigi.

Pliki (build/<profil>/assets/, poza gitem; w grze: pamiec ogolna):
  scr_title.bin   obraz tla BEZ napisu i dloni, 34 560 B w ukladzie bufora przewijanego (jak scr_score.bin, tools/conv/screens.py);
                  na dyskietce spakowany ZX0 (tryb "keep": program rozpakowuje go wprost do bufora tylnego, screen_load_zx0)
  title.bin       paleta, animacja i lata (patrz uklad nizej; wszystko big endian)

Uklad title.bin:
  +0   32 B   paleta SMS (--BBGGRR): tlo 0-15, sprite'y 16-31 (rs_palette-owy format dla screen_palette)
  +32  .w     N = liczba wpisow animacji dloni
  +34  4 x .w przesuniecia latek od poczatku pliku: 0 napis widoczny (PRESS BUTTON), 1 napis ukryty, 2 dlon 1, 3 dlon 2
  +42  N x 2 B  wpisy animacji: bajt 0 = numer latki dloni (0/1 -> latka 2/3), bajt 1 = czas (liczba iteracji petli; 255 = tyle samo)
  dalej: latki; kazda: yrow.w (pierwszy wiersz obrazu), xbyte.w (kolumna bajtowa), w.w (szerokosc w bajtach), h.w (wiersze), dane
         h x 5 planow x w bajtow (wiersz po wierszu: plany 0-4 jednego wiersza obok siebie)
Lata sa PRE-KOMPOZYTOWANE: prostokat obrazu (tlo + napis / dlon jako sprite'y SMS w kolorach 16-31) wprost w formacie bufora, wiec
wyswietlenie = kopia bajtow, bez maskowania i bez przywracania tla (0 px roznicy wzgledem modelu hosta; prostokaty obejmuja caly
obszar, ktory zmienia sie miedzy klatkami). Dlon w SMS widac z opoznieniem 1 iteracji (SAT trafia do VDP w nastepnym IRQ).

DANE CHRONIONE: z ROM-u (tools/sms/decode_title.py) powstaja tylko w build/ (poza gitem). Przy --assets fixture obraz jest WLASNY
(syntetyczny, bez danych gry).
"""
from __future__ import annotations

import struct
from pathlib import Path

import numpy as np

from . import screens
from ..sms import decode_title as dt

HAND_COL0 = dt.HAND_X // 8                # kolumna bajtowa dloni
HAND_W = 6                                # 6 kolumn po 8 px (mapa sprite'ow: do 6 sprite'ow w wierszu)
HAND_ROW0 = dt.HAND_Y + 1                 # pierwszy wiersz obrazu dloni (sprite'y SMS o 1 linie nizej)
HAND_H = 48                               # 3 wiersze sprite'ow 8x16


def _rect(idx: np.ndarray, y: int, xb: int, w: int, h: int) -> bytes:
    """Prostokat obrazu [indeksy 0-31] -> h x 5 planow x w B."""
    out = bytearray()
    for r in range(y, y + h):
        for p in range(5):
            bits = ((idx[r, xb * 8:(xb + w) * 8] >> p) & 1).astype(np.uint8)
            out += np.packbits(bits).tobytes()
    return bytes(out)


def _patch(idx: np.ndarray, y: int, xb: int, w: int, h: int) -> bytes:
    return struct.pack(">4H", y, xb, w, h) + _rect(idx, y, xb, w, h)


def compose(t: dt.Title) -> dict:
    """Obraz tla + latki z modelu tytulu. Zwraca {"image": bytes, "title": bytes, "patches": [...], "idx_*": obrazy kontrolne}."""
    none = dt.base_image(t, "none")
    col, row, tl = t.text_show
    n = len(tl)
    assert len(t.text_hide[2]) == n and t.text_hide[:2] == t.text_show[:2], "napisy show/hide musza miec ten sam obszar"
    patches = [
        _patch(dt.base_image(t, "show"), 8 * row, col, n, 8),
        _patch(dt.base_image(t, "hide"), 8 * row, col, n, 8),
    ]
    for which in (0, 1):
        idx = dt.overlay_sprites(t, none, dt.hand_sprites(t, which))
        patches.append(_patch(idx, HAND_ROW0, HAND_COL0, HAND_W, HAND_H))
    # kontrola: dlon nie wychodzi poza prostokat latki (zmieniony obszar obrazu zawiera sie w prostokacie)
    for which in (0, 1):
        idx = dt.overlay_sprites(t, none, dt.hand_sprites(t, which))
        ys, xs = np.nonzero(idx != none)
        assert ys.min() >= HAND_ROW0 and ys.max() < HAND_ROW0 + HAND_H and xs.min() >= 8 * HAND_COL0 and xs.max() < 8 * (HAND_COL0 + HAND_W), \
            "dlon %d poza prostokatem latki" % which
    off = 32 + 2 + 8 + 2 * len(t.anim)       # poczatek latek: paleta + N + 4 przesuniecia + wpisy animacji
    offs = []
    body = b""
    for p in patches:
        offs.append(off + len(body))
        body += p
    head = bytes(t.pal) + struct.pack(">H4H", len(t.anim), *offs)
    anim = b"".join(struct.pack(">BB", w, tm) for w, tm in t.anim)
    assert all(tm < 256 for _, tm in t.anim)
    title = head + anim + body
    return {"image": screens.image_bin(none), "title": title if len(title) % 2 == 0 else title + b"\0", "patches": patches}


def synthetic_title() -> dt.Title:
    """Wlasny, syntetyczny ekran tytulowy fixture (bez danych gry): ramka, pasy, napis z kafli, dlon z 2 klatek."""
    from . import fixture
    bg = np.zeros((256, 8, 8), np.uint8)
    yy, xx = np.mgrid[0:8, 0:8]
    for k in range(1, 16):
        bg[k] = k
    bg[16] = np.where((xx == 0) | (yy == 0), 15, 2)
    bg[17] = np.where((xx + yy) & 1, 9, 6)
    bg[18] = np.where(xx == yy, 14, 3)
    bg[0xE3:0xE3 + 13] = np.where((xx + yy) % 3 == 0, 15, 12)            # kafle napisu (PRESS BUTTON)
    for i in range(13):
        bg[0xE3 + i][:, 0] = 1 + (i % 14)                                # kazdy kafel inny pasek: widac przesuniecia
    bg[0xF1] = 0                                                         # kafel pusty
    tile = np.zeros((24, 32), np.uint8)
    for r in range(24):
        for c in range(32):
            tile[r, c] = 16 if (r in (0, 23) or c in (0, 31)) else (17 if (r // 4 + c // 4) % 2 else 18)
    spr = np.zeros((128, 8, 8), np.uint8)
    for k in range(0, 10, 2):                                            # kafle sprite'ow 8x16 (pary): rozne kolory 1-15
        spr[k] = np.where(yy < 6, 2 + k, 0)
        spr[k + 1] = np.where(xx > 1, 3 + k, 0)
    pal = bytes(fixture.PAL_BG + fixture.PAL_SPR)
    hands = [[[0, 2, 4, None, None, None], [None, 6, 8, None, None, None], [0, 2, None, None, None, None]],
             [[6, 8, None, None, None, None], [0, 2, 4, None, None, None], [None, None, 6, 8, None, None]]]
    anim = [(i & 1, 8) for i in range(22)] + [(0, 255), (0, 255)]
    show = (9, 18, list(range(0xE3, 0xE3 + 13)))
    hide = (9, 18, [0xF1] * 13)
    return dt.Title(bg, spr, tile, np.zeros((24, 32), np.uint8), np.ones((24, 32), bool), pal, hands, anim, show, hide)


def build(assets: str, out: Path, rom_path=None) -> dict:
    """assets = "fixture" | "sms"; zapisuje scr_title.bin i title.bin w `out`. Zwraca {"title": Title, "files": {...}}."""
    if assets == "fixture":
        t = synthetic_title()
    else:
        from ..sms.rom import Rom
        t = dt.decode_title(Rom.load(rom_path))
    c = compose(t)
    out.mkdir(parents=True, exist_ok=True)
    files = {"scr_title.bin": c["image"], "title.bin": c["title"]}
    for k, v in files.items():
        (out / k).write_bytes(v)
    return {"title": t, "files": files, "composed": c}


def preview(t: dt.Title, path: Path, n: int = 1) -> None:
    """Podglad PNG iteracji n petli (kolory przez sms2ami jak na Amidze)."""
    from PIL import Image
    from . import palette
    c, h = dt.iter_state(t, n)
    idx = dt.base_image(t, "show" if c < dt.TEXT_SHOW_LT else "hide")
    if n > 1 and dt.iter_state(t, n - 1)[1] is not None:
        idx = dt.overlay_sprites(t, idx, dt.hand_sprites(t, dt.iter_state(t, n - 1)[1]))
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(palette.palette_rgb(t.pal)[idx]).save(path)
