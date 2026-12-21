"""Glify HUD-u 8x16 i ikony -> 4 plany w formacie par sprite'ow attached (plan-platforma par. 6.6).

Format glifu (64 B): 16 wierszy x 4 bajty = (plan0, plan1, plan2, plan3), kazdy bajt = 8 pikseli (bit 7 = lewy).
Sprite parzysty pary niesie plany 0-1 (DATA, DATB), nieparzysty plany 2-3; kolor = 16 + wartosc 0..15 (paleta sprite'ow).
CPU wpisuje glif do kanwy sprite'a w lewy albo prawy bajt slowa. Ikony szersze niz 8 px = ciag glifow (kolumny).
"""
from __future__ import annotations

import numpy as np

from .model import Model

# Uklad HUD-u wg oryginalu (00:2E52-2F4A, opis w model.json["hud"]; pozycje y PRZED dodaniem +1 VDP):
#   ikona pierscieni = kafle $A6 $A8 (16 px) na (20,0); cyfry pierscieni na x=40 i 48 (y = 0);
#   czas na y=16: minuta x=24, dwukropek $B0 x=32, dziesiatki sekund x=40, jednosci x=48;
#   zycia: ikona $A0 $A2 $A4 (24 px) na (16,172), cyfra na x=40 (zycia obcinane do 9, 00:2E6C).
# Glif = para kafli wspolnych $80+2n (numer glifu n = (kafel - $80) / 2): cyfry 0-9, $A0.. = 16, $B0 = 24.
# Stale liczone z model.json["hud"] (funkcja layout_consts), nie wpisane na sztywno.
COLON_TILE = 0xB0               # "$B0 (dwukropek)" - time_chars w model.json["hud"]
LIVES_MAX = 9                   # 00:2E6C: zycia obcinane do 9


def glyph_id(tile: int, base: int = 0x80, step: int = 2) -> int:
    return (tile - base) // step


def _tiles(hexstr: str) -> list[int]:
    out = []
    for b in bytes.fromhex(hexstr):
        if b == 0xFF:
            break
        out.append(b)
    return out


def layout_consts(h: dict) -> dict[str, int]:
    """Stale HUD do assets.i z model.json["hud"]."""
    base, step = h["digit_tile_base"], h["digit_tile_step"]
    ring = _tiles(h["ring_text"]["hex"])
    lives = _tiles(h["lives_template"]["hex"])[:-1]      # ostatni bajt szablonu (00) = miejsce na cyfre zyc
    pos = h["positions"]
    c = {
        "HUD_RING_ICON_X": pos["ring_icon"][0], "HUD_RING_ICON_Y": pos["ring_icon"][1], "HUD_RING_ICON_N": len(ring),
        "HUD_RING_DIGITS_X": pos["ring_digits"][0], "HUD_RING_DIGITS_Y": pos["ring_digits"][1],
        "HUD_TIME_X": pos["time"][0], "HUD_TIME_Y": pos["time"][1],
        "HUD_LIVES_X": pos["lives"][0], "HUD_LIVES_Y": pos["lives"][1], "HUD_LIVES_ICON_N": len(lives),
        "HUD_COLON_GLYPH": glyph_id(COLON_TILE, base, step), "HUD_LIVES_MAX": LIVES_MAX,
    }
    for i, t in enumerate(ring):
        c["HUD_RING_GLYPH_%d" % i] = glyph_id(t, base, step)
    for i, t in enumerate(lives):
        c["HUD_LIVES_GLYPH_%d" % i] = glyph_id(t, base, step)
    return c


def glyph_bytes(img: np.ndarray) -> bytes:
    """Obraz [16, 8] (0..15) -> 64 B (wiersz: 4 bajty planow)."""
    assert img.shape == (16, 8)
    w = (1 << (7 - np.arange(8))).astype(np.uint32)
    out = bytearray()
    for y in range(16):
        for p in range(4):
            out.append(int((((img[y] >> p) & 1).astype(np.uint32) * w).sum()))
    return bytes(out)


def glyph_pixels(data: bytes) -> np.ndarray:
    """Odwrotnosc glyph_bytes: 64 B -> [16, 8]."""
    a = np.frombuffer(data, np.uint8).reshape(16, 4)
    out = np.zeros((16, 8), np.uint8)
    for p in range(4):
        out |= (((a[:, p, None] >> (7 - np.arange(8))) & 1) << p).astype(np.uint8)
    return out


def icon_to_glyphs(img: np.ndarray) -> list[bytes]:
    """Ikona [16, 8n] -> n glifow (kolumny po 8 px)."""
    return [glyph_bytes(img[:, 8 * i:8 * i + 8]) for i in range(img.shape[1] // 8)]


def to_attached(img: np.ndarray) -> list[tuple[bytes, bytes]]:
    """Obraz [h, 16n] (0..15) -> n par (sprite parzysty, nieparzysty); kazda linia = 2 slowa: parzysty plany 0,1,
    nieparzysty plany 2,3 (big endian). Gotowe do wpisania w dane kanalow SPRx."""
    h, w = img.shape
    assert w % 16 == 0
    wt = (1 << (15 - np.arange(16))).astype(np.uint32)
    res = []
    for c in range(w // 16):
        col = img[:, 16 * c:16 * c + 16]
        planes = [(((col >> p) & 1).astype(np.uint32) * wt).sum(axis=1).astype(">u2") for p in range(4)]
        ev = b"".join(planes[0][y:y + 1].tobytes() + planes[1][y:y + 1].tobytes() for y in range(h))
        od = b"".join(planes[2][y:y + 1].tobytes() + planes[3][y:y + 1].tobytes() for y in range(h))
        res.append((ev, od))
    return res


def from_attached(ev: bytes, od: bytes) -> np.ndarray:
    """Odwrotnosc to_attached dla jednej pary -> [h, 16]."""
    h = len(ev) // 4
    e = np.frombuffer(ev, ">u2").reshape(h, 2)
    o = np.frombuffer(od, ">u2").reshape(h, 2)
    sh = (15 - np.arange(16)).astype(np.uint16)
    out = np.zeros((h, 16), np.uint8)
    for p, arr in enumerate((e[:, 0], e[:, 1], o[:, 0], o[:, 1])):
        out |= (((arr[:, None] >> sh) & 1) << p).astype(np.uint8)
    return out


N_GLYPHS = 25                   # pary kafli $80..$B1 (cyfry, ikony, dwukropek)


def model_glyphs(m: Model) -> list[np.ndarray]:
    """Lista glifow [16,8]: z modelu (hud_glyphs.npy) albo pary kafli wspolnych $80+2n (n = 0..24)."""
    if m.hud_glyphs is not None:
        return [g for g in m.hud_glyphs]
    return [np.vstack([m.spr_common[2 * n], m.spr_common[2 * n + 1]]) for n in range(N_GLYPHS)]


def hud_bin(m: Model) -> bytes:
    return b"".join(glyph_bytes(g) for g in model_glyphs(m))


def digits_of(v: int, n: int) -> list[int]:
    return [(v // 10 ** (n - 1 - i)) % 10 for i in range(n)]
