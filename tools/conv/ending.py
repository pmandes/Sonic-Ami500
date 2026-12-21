"""Ekrany zakonczenia gry (E8): obrazy tla, dane sprite'ow i nakladek -> pliki zasobow (docs/pelna-gra.md par. 2.13).

Pliki (build/<profil>/assets):
  scr_end.bin   obraz konca (rs_screen 6): kafle ART_0C_0000 + mapa 05:6830, 34 560 B w ukladzie bufora przewijanego (jak scr_score.bin; ZX0 "keep")
  scr_endb.bin  obraz konca po bieli (rs_screen 7): ta sama grafika + mapa 05:69A9 (ZX0 "keep")
  scr_cred.bin  obraz napisow (rs_screen 8): kafle ART_0C_1801 + mapa 05:6C61 (ZX0 "keep")
  end_gfx.bin   dane dodatkowe (ZX0 "keep", rozpakowywane do bufora scroll_clean przy wejsciu w zakonczenie; wszystkie liczby big endian):
      +0  .w EG_EMER   przesuniecie danych szmaragdu (wyrownane do slowa): maska A (320 B) i dane B (320 B) pod blitter, kazdy z 16 wierszy x 5 planow x
                       2 slowa (slowo 0 = 16 px ikony, slowo 1 = 0 na przesuniecie); plany 0-3 = bity indeksu, plan 4 = maska nieprzezroczystosci;
                       maska A = ta sama dla wszystkich planow (kolory sprite'ow 16 + indeks)
      +2  .w EG_CGLY   glify sprite'ow napisow: tablica 64 B (kafel / 2 -> numer glifu albo $FF), potem glify po 64 B (16 wierszy x 4 plany, jak hud.bin)
      +4  .w EG_TB0    kafle tla nakladek wyniku (ART_0C_0000): tablica 256 B (kafel -> numer albo $FF), potem kafle po 32 B (8 wierszy x 4 plany)
      +6  .w EG_TB1    kafle tla napisow (ART_0C_1801): j.w.
      +8  .w EG_STR[3] przesuniecia list nakladek etapow 1, 2, 3: wpis {kolumna.b, wiersz.b, n.b, n kafli}, koniec = kolumna $FF
"""
from __future__ import annotations

import numpy as np

from . import hud, screens


def _be(words: list[int]) -> bytes:
    return b"".join(w.to_bytes(2, "big") for w in words)


def emerald_blit(icon: np.ndarray) -> bytes:
    """Ikona [16,16] (indeksy 0-15) -> maska A + dane B (po 320 B): wiersz, plan 0-4, 2 slowa (slowo 1 = 0)."""
    a = bytearray()
    b = bytearray()
    for r in range(16):
        row = icon[r]
        mask = 0
        bits = [0, 0, 0, 0]
        for x in range(16):
            v = int(row[x])
            if v:
                mask |= 0x8000 >> x
                for p in range(4):
                    if (v >> p) & 1:
                        bits[p] |= 0x8000 >> x
        for p in range(5):
            a += _be([mask, 0])
            b += _be([(bits[p] if p < 4 else mask), 0])
    return bytes(a) + bytes(b)


def script_chars(script: bytes) -> set[int]:
    """Znaki (kafle) skryptu napisow: 2 bajty startowe, $FE x y, $FD n.w, $FC n, $FF koniec."""
    out: set[int] = set()
    i = 2
    while i < len(script):
        b = script[i]
        i += 1
        if b == 0xFF:
            break
        if b == 0xFE:
            i += 2
        elif b == 0xFD:
            i += 2
        elif b == 0xFC:
            i += 1
        else:
            out.add(b)
    return out


def tile_bank(tiles: np.ndarray, used: set[int]) -> bytes:
    """Tablica 256 B + kafle (8 wierszy x 4 plany bajtowo) tylko dla uzytych numerow."""
    order = sorted(used)
    idx = bytearray([0xFF] * 256)
    body = bytearray()
    w = (1 << (7 - np.arange(8))).astype(np.uint32)
    for n, t in enumerate(order):
        idx[t] = n
        for y in range(8):
            for p in range(4):
                body.append(int((((tiles[t][y] >> p) & 1).astype(np.uint32) * w).sum()))
    return bytes(idx) + bytes(body)


def build_gfx(e) -> bytes:
    """end_gfx.bin (opis w docstringu modulu)."""
    emer = emerald_blit(e.emerald)
    used = sorted({t for (_x, _y, rows) in e.cred_maps.values() for r in rows for t in r if t < 0xFE})
    cg = bytearray([0xFF] * 64)
    gl = bytearray()
    for n, t in enumerate(used):
        assert t % 2 == 0 and t // 2 < 64, "kafel sprite'ow napisow $%02X" % t
        cg[t // 2] = n
        img = np.zeros((16, 8), np.uint8)
        img[0:8] = e.tiles_spr[t]
        img[8:16] = e.tiles_spr[t + 1]
        gl += hud.glyph_bytes(img)
    cglyphs = bytes(cg) + bytes(gl)
    ov = {t for lst in e.strings.values() for (_x, _y, ts) in lst for t in ts}
    tb0 = tile_bank(e.tiles_end, ov)
    tb1 = tile_bank(e.tiles_cred, script_chars(e.script))
    strs = []
    for st in (1, 2, 3):
        b = bytearray()
        for (x, y, ts) in e.strings[st]:
            b += bytes([x, y, len(ts)]) + ts
        b.append(0xFF)
        strs.append(bytes(b))
    hdr_len = 8 + 6
    parts = [emer, cglyphs, tb0, tb1] + strs
    offs = []
    pos = hdr_len
    body = bytearray()
    for p in parts:
        if pos & 1:
            body.append(0)
            pos += 1
        offs.append(pos)
        body += p
        pos += len(p)
    return _be(offs[:4] + offs[4:7]) + bytes(body)


def build(assets: str, rom_path=None) -> tuple[dict[str, bytes], object]:
    """Pliki zasobow zakonczenia (docstring modulu). Zwraca (pliki, End)."""
    from ..sms import decode_ending as de  # noqa: PLC0415
    if assets == "fixture":
        e = de.synthetic_ending()
    else:
        from ..sms.rom import Rom  # noqa: PLC0415
        e = de.decode_ending(Rom.load(rom_path))
    files = {
        "scr_end.bin": screens.image_bin(screens.index_image(e.tiles_end, e.map_end)),
        "scr_endb.bin": screens.image_bin(screens.index_image(e.tiles_end, e.map_end_b)),
        "scr_cred.bin": screens.image_bin(screens.index_image(e.tiles_cred, e.map_cred)),
        "end_gfx.bin": build_gfx(e),
    }
    return files, e
