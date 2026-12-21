"""Mapa swiata (ekran przed poziomem, issue #6): obraz tla 256x192 + lata (napis strefy, cyfry zyc, stany znacznika aktu) + paleta
-> pliki zasobow Amigi. Mechanizm jak w ekranie tytulowym (tools/conv/title.py, src/render/title.s): tlo = obraz w ukladzie bufora,
elementy zmienne = LATY (prostokaty obrazu w formacie bufora, pre-kompozytowane z priorytetem tla), kopiowane zaraz po VBlanku
(tryb wczesny title.s), a gdy sie nie zmieszcza przed wiazka - za nia.

Pliki (build/<profil>/assets/, poza gitem; w grze: pamiec ogolna):
  scr_map.bin   obraz tla BEZ napisu strefy, zyc i znacznika, 34 560 B w ukladzie bufora przewijanego (jak scr_title.bin); na dyskietce
                spakowany ZX0 (tryb "keep": program rozpakowuje go wprost do bufora tylnego, screen_load_zx0)
  map.bin       paleta, tablice poziomow i zyc, lata (wszystko big endian)

Uklad map.bin:
  +0   32 B  paleta SMS (--BBGGRR): tlo 0-15, sprite'y 16-31 (format screen_palette)
  +32  .w    NLEV = liczba poziomow tablicy (poziomy 0..NLEV-1 mapy 1)
  +34  .w    przesuniecie tablicy zyc: 20 x .w przesuniecie latki (cyfra DZIESIATEK 0..9, potem cyfra JEDNOSCI 0..9; 1 B szerokosci)
  +36  .w    przesuniecie tablicy poziomow: NLEV x 4 B = latka napisu strefy .w, lista znacznika .w (0 = poziom bez znacznika: akcje mapy)
  lista znacznika: n.w, potem n x (przesuniecie latki.w, czas.w) - stany po kolei, po ostatnim wraca do pierwszego (jak skok czas 0
                 w level_map_XX_chunks); latka stanu = prostokat znacznika (ten sam dla wszystkich stanow poziomu), stan pusty = tlo
  latka: yrow.w (pierwszy wiersz obrazu), xbyte.w (kolumna bajtowa), w.w (szerokosc w bajtach), h.w (wiersze), dane h x 5 planow x w B
         (wiersz po wierszu: plany 0-4 jednego wiersza obok siebie) - identycznie jak latki title.bin (title_patch_a1 kopiuje je wprost)
Latki sa PRE-KOMPOZYTOWANE z tlem i napisem strefy (latki zyc i znacznika), wiec wyswietlenie = kopia bajtow; prostokaty napisu, zyc
i znacznika nie zachodza na siebie (sprawdzane przy budowie), a napis jest nakladany jako pierwszy (przed petla mapy).

DANE CHRONIONE: z ROM-u (tools/sms/decode_map.py) powstaja tylko w build/ (poza gitem). Przy --assets fixture obraz jest WLASNY
(syntetyczny, bez danych gry).
"""
from __future__ import annotations

import struct
from pathlib import Path

import numpy as np

from . import screens
from . import title as ctitle
from ..sms import decode_map as dm


BACKDROP_ALT = 18          # indeks zastepczy dla koloru 0 tla: ma TEN SAM kolor co 0 w palecie mapy (sprawdzane), a COLOR00 Amigi dostaje kolor 16


def backdrop_remap(idx: np.ndarray) -> np.ndarray:
    """Indeks 0 obrazu -> BACKDROP_ALT, a lewa kolumna 8 px (maska VDP: SMS pokazuje tam kolor ekranu) -> 0.
    COLOR00 Amigi = kolor 16 (backdrop SMS: rejestr VDP 7 wybiera kolor 16 palety sprite'ow), wiec ramka i lewa kolumna maja kolor 16 jak w SMS,
    a piksele tla o indeksie 0 zachowuja wlasny kolor przez indeks 18 (kolory 0 i 18 sa rowne w kazdym kroku rozjasniania i wygaszania)."""
    out = np.where(idx == 0, BACKDROP_ALT, idx).astype(np.uint8)
    out[:, :8] = 0
    return out


def choose_backdrop_alt(wm: dm.WorldMap) -> None:
    """Ustala BACKDROP_ALT dla mapy (E0-D): 18, gdy kolor 18 = kolor 0 (mapa 1); inaczej pierwszy indeks 17-31 nieuzywany przez sprite'y mapy
    (znaczniki, cyfry zyc), a jego kolor w palecie (wm.pal, modyfikowanej w miejscu) = kolor 0: funkcje rozjasniania i wygaszania liczone sa na
    skladnikach koloru, wiec dwa indeksy o tym samym kolorze docelowym maja ten sam kolor w kazdym kroku."""
    global BACKDROP_ALT
    if wm.pal[0] == wm.pal[18]:
        BACKDROP_ALT = 18
        return
    used = {16}
    tiles = set(range(dm.DIGIT_BASE, dm.DIGIT_BASE + 20))
    for lv in wm.levels:
        for rows, _, _, _ in (lv.marker or []):
            tiles |= {t for row in rows for t in row if t is not None}
    for t in tiles:
        for half in (t & 0xFE, (t & 0xFE) | 1):
            used |= {16 + int(p) for p in np.unique(wm.spr_tiles[half]) if p}
    for j in range(17, 32):
        if j not in used:
            pal = bytearray(wm.pal)
            pal[j] = pal[0]
            wm.pal = bytes(pal)
            BACKDROP_ALT = j
            return
    raise AssertionError("mapa: brak wolnego indeksu palety sprite'ow na zastepczy kolor tla")


def _bbox(sprites: list) -> tuple:
    """Prostokat (x0, y0, x1, y1) [x1, y1 wylacznie] obrazu zajmowany przez sprite'y 8x16 (wiersz ekranu = y + 1)."""
    x0 = min(x for x, _, _ in sprites)
    x1 = max(x for x, _, _ in sprites) + 8
    y0 = min(y for _, y, _ in sprites) + 1
    y1 = max(y for _, y, _ in sprites) + 17
    return x0, y0, x1, y1


def _rect_bytes(x0: int, y0: int, x1: int, y1: int) -> tuple:
    """Prostokat w pikselach -> (yrow, xbyte, w, h) wyrownany na zewnatrz do bajtow."""
    xb0, xb1 = x0 // 8, (x1 + 7) // 8
    return y0, xb0, xb1 - xb0, y1 - y0


def _overlap(a: tuple, b: tuple) -> bool:
    ya, xa, wa, ha = a
    yb, xb, wb, hb = b
    return ya < yb + hb and yb < ya + ha and xa < xb + wb and xb < xa + wa


def compose(wm: dm.WorldMap) -> dict:
    """Obraz tla + latki z modelu mapy. Zwraca {"image": bytes, "map": bytes, ...}."""
    # --- napis strefy: wspolny prostokat dla wszystkich napisow (kolumna, wiersz, dlugosc) ---
    # (E0: mapa 2 ma napisy o innej dlugosci i kolumnie - prostokat latki = suma prostokatow wszystkich napisow; wszystkie w jednym wierszu)
    # napis = (kolumna, wiersz, kafle) jak w print_positioned_FF_string 00:05AF (bajt 0 = kolumna, bajt 1 = wiersz); prostokat latki = (y, xbajt, w, h)
    # (E1M: poprawka - po E0-D indeksy byly zamienione i latka napisu lezala w zlym miejscu obrazu)
    t0 = wm.titles[0]
    for t in wm.titles:
        assert t[1] == t0[1], "napisy stref musza lezec w tym samym wierszu"
    col0 = min(t[0] for t in wm.titles)
    col1 = max(t[0] + len(t[2]) for t in wm.titles)
    title_rect = (8 * t0[1], col0, col1 - col0, 8)
    choose_backdrop_alt(wm)
    assert wm.pal[0] == wm.pal[BACKDROP_ALT], "paleta mapy: kolory 0 i %d musza byc rowne (zastepczy indeks tla)" % BACKDROP_ALT
    base = backdrop_remap(dm.render(wm, None, []))
    body = bytearray()
    # offsety licza sie od poczatku pliku: naglowek 38 B + tablica zyc 40 B + tablica poziomow nlev * 4 B
    nlev = len(wm.levels)
    head_size = 32 + 6 + 40 + 4 * nlev
    patch_off: dict = {}

    def add_patch(key, rect, idx) -> int:
        if key in patch_off:
            return patch_off[key]
        y, xb, w, h = rect
        off = head_size + len(body)
        body.extend(ctitle._patch(backdrop_remap(idx), y, xb, w, h))
        if len(body) % 2:
            body.append(0)                                 # kazda latka od parzystego adresu (title_patch_a1 czyta naglowek slowami)
        patch_off[key] = off
        return off

    zone_off = []
    for zi, t in enumerate(wm.titles):
        idx = dm.render(wm, t, [])
        zone_off.append(add_patch(("zone", zi), title_rect, idx))
    # --- zycia: kazda cyfra 0-9 na pozycji dziesiatek i jednosci; prostokat 1 B x 16 wierszy ---
    lives_rects = []
    for pos in (0, 1):
        x = dm.LIVES_X + 8 * pos
        lives_rects.append(_rect_bytes(x, dm.LIVES_Y + 1, x + 8, dm.LIVES_Y + 17))
    lives_off = []
    for pos in (0, 1):
        for digit in range(10):
            spr = [(dm.LIVES_X + 8 * pos, dm.LIVES_Y, dm.DIGIT_BASE + 2 * digit)]
            lives_off.append(add_patch(("lives", pos, digit), lives_rects[pos], dm.render(wm, None, spr)))
    # --- znaczniki aktow ---
    lev_tab = []
    marker_off = []
    for li, lv in enumerate(wm.levels):
        rects = [title_rect] + lives_rects
        if lv.marker is None:
            marker_off.append(0)
            lev_tab.append((zone_off[lv.zone], 0))
            continue
        allspr = [s for rows, x, y, _ in lv.marker for s in dm.marker_sprites(rows, x, y)]
        # prostokat = suma stanow (znacznik schodzi sie ze wszystkich stanow poziomu); pusty stan nie ma sprite'ow
        rect = _rect_bytes(*_bbox(allspr))
        for r in rects:
            assert not _overlap(rect, r), "poziom %d: prostokat znacznika zachodzi na napis albo zycia" % li
        zt = wm.titles[lv.zone]
        entries = []
        for si, (rows, x, y, tm) in enumerate(lv.marker):
            spr = dm.marker_sprites(rows, x, y)
            key = ("mark", li, tuple(spr))
            entries.append((add_patch(key, rect, dm.render(wm, zt, spr)), tm))
        mlist = struct.pack(">H", len(entries)) + b"".join(struct.pack(">HH", o, t) for o, t in entries)
        off = head_size + len(body)
        body.extend(mlist)
        marker_off.append(off)
        lev_tab.append((zone_off[lv.zone], off))
    head = bytes(wm.pal) + struct.pack(">HHH", nlev, 32 + 6, 32 + 6 + 40)
    head += struct.pack(">20H", *lives_off)
    head += b"".join(struct.pack(">HH", z, m) for z, m in lev_tab)
    assert len(head) == head_size
    data = head + bytes(body)
    assert len(data) < 32768, "map.bin przekracza 32 KiB (przesuniecia .w)"
    return {"image": screens.image_bin(base), "map": data if len(data) % 2 == 0 else data + b"\0", "base": base}


# ----------------------------------------------------------------------------------------------------------------
# Robotnik w akcjach mapy (E1M): ramki 32x32 px jako dane BLITTERA + maska priorytetu tla (plik scr_robo.bin, ZX0 "keep")
# ----------------------------------------------------------------------------------------------------------------
ROBO_ADDRS = (0x1129, 0x113B, 0x114D, 0x115F, 0x1183)   # map_SPRTAB_robotnik_left_1, left_2, right_1, right_2, front (00:1129..00:1183)
ROBO_FRAME_B = 32 * 5 * 6                                # ramka: 32 wiersze x 5 planow x 3 slowa (2 slowa danych + slowo zerowe na przesuniecie)
ROBO_NP_OFF = 5 * ROBO_FRAME_B                           # maska priorytetu za ramkami
ROBO_NP_STRIDE = 36                                      # wiersz maski: 18 slow (jak plan bufora: 16 slow obrazu + 2 ochronne)
ROBO_SIZE = ROBO_NP_OFF + 192 * ROBO_NP_STRIDE           # 4800 + 6912 = 11 712 B
# fixture: wlasne ramki z kafli syntetycznej mapy (bez danych gry); wiersze mapy sprite'ow jak _sprite_rows (do 6 kolumn, None = brak)
ROBO_SYNTH_ROWS = [[[16 * i + 2 * c for c in range(4)], [16 * i + 8 + 2 * c for c in range(4)]] if i < 4
                   else [[64, 66, 68, None], [72, 74, 76, None]] for i in range(5)]


# tory akcji Robotnika (titleflow.s tf_act_ph): poziom -> lista prostokatow [x0, x1) x [y0, y1) obrazu (wysokosc 32, linia = y + 1; szerokosc ramki:
# lewo/prawo 32 px, przod 24 px); do asercji przeciec z latkami napisu i zyc (latki sa kopiowane takze do bufora tylnego, wiec przeciecie jest dozwolone
# tylko dla napisu poziomu 5, ktorego tekst jest w masce priorytetu NP)
ROBO_PATHS = {2: [(-36, 252, 61, 93), (-40, 119, 89, 121)],
              5: [(128, 152, 73 + 1, 192 + 33)],
              8: [(120, 144, 1, 48 + 33)]}


def robo_check_paths(wm: dm.WorldMap, title_rect: tuple, lives_rects: list) -> int | None:
    """Asercje geometryczne torow Robotnika; zwraca poziom, ktorego tor przecina napis strefy (None gdy zaden)."""
    hit = None
    for lv, boxes in ROBO_PATHS.items():
        for (x0, x1, y0, y1) in boxes:
            r = (y0, max(x0, 0) // 8, (min(x1, 256) + 7) // 8 - max(x0, 0) // 8, y1 - y0)
            for lr in lives_rects:
                assert not _overlap(r, lr), "tor Robotnika (poziom %d) przecina cyfry zyc" % lv
            if _overlap(r, title_rect):
                assert hit in (None, lv), "napis przecinaja tory dwoch poziomow"
                hit = lv
    return hit


def robo_frame_idx(wm: dm.WorldMap, rows: list) -> np.ndarray:
    """Mapa sprite'ow Robotnika (wiersze po 6 kolumn, kafle 8x16) -> indeksy koloru sprite'a 0-15 [32, 32] (0 = przezroczysty)."""
    img = np.zeros((32, 32), np.uint8)
    for r, row in enumerate(rows):
        for c, t in enumerate(row):
            if t is None:
                continue
            assert c < 4 and r < 2, "ramka Robotnika wieksza niz 32x32"
            img[16 * r:16 * r + 16, 8 * c:8 * c + 8] = np.concatenate([wm.spr_tiles[t & 0xFE], wm.spr_tiles[(t & 0xFE) | 1]])
    return img


def robo_bin(wm: dm.WorldMap, rows_list: list, title: tuple | None = None) -> bytes:
    """scr_robo.bin (rozpakowany; ROBO_SIZE B): 5 ramek (wiersz = 5 planow x 3 slowa BE; plan 4 = maska nieprzezroczystych pikseli, bo kolor sprite'a
    16 + v ma plan 4 = 1), potem maska priorytetu tla NP [192 wiersze x 36 B] (bit 1 = sprite moze byc widoczny: NIE ma piksela tla != 0 z atrybutem
    priorytetu $10 - jak w decode_map.render: tlo z priorytetem zaslania sprite'a tylko tam, gdzie jego piksel jest niezerowy)."""
    out = bytearray()
    for rows in rows_list:
        img = robo_frame_idx(wm, rows)
        fr = np.zeros((32, 5, 6), np.uint8)
        for p in range(4):
            fr[:, p, :4] = np.packbits(((img >> p) & 1).astype(np.uint8), axis=1)
        fr[:, 4, :4] = np.packbits((img != 0).astype(np.uint8), axis=1)
        out += fr.tobytes()
    assert len(out) == ROBO_NP_OFF
    tile, attr = wm.tile.copy(), wm.attr.copy()
    if title is not None:                                   # napis strefy poziomu z akcja przecinajaca tor (akcja 2) tez zaslania sprite'a (atrybut $10)
        col, row, tl = title
        for i, v in enumerate(tl):
            tile[row, col + i] = v
            attr[row, col + i] = dm.TITLE_ATTR
    pix = np.zeros((192, 256), np.uint8)
    prio = np.zeros((192, 256), bool)
    for r in range(24):
        for c in range(32):
            pix[8 * r:8 * r + 8, 8 * c:8 * c + 8] = wm.bg_tiles[int(tile[r, c])]
            prio[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bool(attr[r, c] & 0x10)
    np_mask = ~(prio & (pix != 0))
    npb = np.zeros((192, ROBO_NP_STRIDE), np.uint8)
    npb[:, :32] = np.packbits(np_mask.astype(np.uint8), axis=1)
    npb[:, 32:] = 0xFF
    out += npb.tobytes()
    assert len(out) == ROBO_SIZE
    return bytes(out)


def robo_compose(wm: dm.WorldMap, rows_list: list, frame: int, x: int, y: int, base: np.ndarray, title: tuple | None = None) -> np.ndarray:
    """Model hosta jednej klatki akcji: tlo (indeksy 0-31 jak base) + Robotnik w (x, y) wg draw_sprite_string 00:350F: kafle 8x16 per kolumna,
    kolumny poza 0..255 (x + 8c) pominiete, linia = y + 1, wiersz sprite'a 16 px; priorytet tla jak w decode_map.render."""
    out = base.copy()
    rows = rows_list[frame]
    tile, attr = wm.tile.copy(), wm.attr.copy()
    if title is not None:
        col, row_, tl = title
        for i, v in enumerate(tl):
            tile[row_, col + i] = v
            attr[row_, col + i] = dm.TITLE_ATTR
    pix = np.zeros((192, 256), np.uint8)
    prio = np.zeros((192, 256), bool)
    for r in range(24):
        for c in range(32):
            pix[8 * r:8 * r + 8, 8 * c:8 * c + 8] = wm.bg_tiles[int(tile[r, c])]
            prio[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bool(attr[r, c] & 0x10)
    for r, row in enumerate(rows):
        yy0 = y + 16 * r + 1
        for c, t in enumerate(row):
            xx0 = x + 8 * c
            if t is None or not 0 <= xx0 <= 255:
                continue
            sp = np.concatenate([wm.spr_tiles[t & 0xFE], wm.spr_tiles[(t & 0xFE) | 1]])
            for dy in range(16):
                yy = yy0 + dy
                if not 0 <= yy < 192:
                    continue
                for dx in range(8):
                    xx = xx0 + dx
                    if xx > 255 or sp[dy, dx] == 0 or (prio[yy, xx] and pix[yy, xx] != 0):
                        continue
                    out[yy, xx] = 16 + int(sp[dy, dx])
    return out


def synthetic_map() -> dm.WorldMap:
    """Wlasna, syntetyczna mapa fixture (bez danych gry): ramka, pasy, 3 napisy stref, cyfry zyc, 6 znacznikow, 3 poziomy akcji."""
    from . import fixture
    yy, xx = np.mgrid[0:8, 0:8]
    bg = np.zeros((256, 8, 8), np.uint8)
    for k in range(1, 16):
        bg[k] = k
    bg[16] = np.where((xx == 0) | (yy == 0), 15, 2)
    bg[17] = np.where((xx + yy) & 1, 9, 6)
    bg[18] = np.where(xx == yy, 14, 3)
    bg[19] = np.where(yy < 4, 7, 0)
    for i in range(12):
        bg[0x40 + i] = np.where(((xx + yy + i) % 3) == 0, 15, 12)            # kafle napisow (rozne wzory)
    bg[0xEB] = 0
    tile = np.zeros((24, 32), np.uint8)
    attr = np.zeros((24, 32), np.uint8)
    for r in range(24):
        for c in range(32):
            tile[r, c] = 16 if (r in (0, 23) or c in (0, 31)) else (17 if (r // 3 + c // 3) % 2 else (18 if (r + c) % 5 == 0 else 19))
    attr[:, :8] = 0x10                                                      # pas z priorytetem (sprawdza zaslanianie sprite'ow)
    attr[17:20, 18:22] = 0x10
    spr = np.zeros((256, 8, 8), np.uint8)
    for k in range(0, 128, 2):
        spr[k] = np.where(yy < 6, 1 + (k // 2) % 15, 0)
        spr[k + 1] = np.where(xx > 1, 1 + (k // 2 + 5) % 15, 0)
    for d in range(10):                                                     # cyfry zyc: kafle $80 + 2d, kazda inna
        spr[128 + 2 * d] = np.where((xx + yy + d) % 4 != 0, 1 + d, 0)
        spr[129 + 2 * d] = np.where((xx * (d + 1) + yy) % 5 != 0, 15 - d, 0)
    pal = bytearray(fixture.PAL_BG + fixture.PAL_SPR)
    pal[BACKDROP_ALT] = pal[0]                                              # zastepczy indeks tla ma kolor 0 (patrz backdrop_remap)
    pal = bytes(pal)
    titles = [(16, 19, [0x40 + i for i in range(12)]), (16, 19, [0x40 + (i * 5) % 12 for i in range(12)]),
              (16, 19, [0x40 + (i * 7 + 3) % 12 for i in range(12)])]
    mk = lambda tiles, x, y: [(tiles, x, y, 30), ([], x, y, 30)]                 # noqa: E731 - widoczny / pusty
    levels = []
    for lv in range(9):
        zone = lv // 3
        if lv in (2, 5, 8):                                                 # poziom akcji: znacznik = Robotnik stojacy po akcji (jak oryginal)
            levels.append(dm.MapLevel(zone, 1 + (lv // 3), mk([[0, 2, 4, None, None, None], [8, 10, 12, None, None, None]], 88 + 8 * (lv // 3), 88)))
            continue
        rows = [[0, 2, None, None, None, None], [None, 34, 36, 38, None, None]][:1 + (lv % 2)]
        levels.append(dm.MapLevel(zone, 0, mk(rows, 80 + 8 * (lv % 4), 48 + 8 * lv)))
    return dm.WorldMap(bg, spr, tile, attr, pal, titles, levels)


def build(assets: str, out: Path, rom_path=None) -> dict:
    """assets = "fixture" | "sms"; zapisuje scr_map.bin i map.bin (mapa 1, poziomy 0-8) oraz scr_map2.bin i map2.bin (mapa 2, poziomy 9-17)
    w `out`. Zwraca {"map": WorldMap (mapa 1), "map2": WorldMap, "files": {...}, "composed": {...}, "composed2": {...}}.
    Fixture: mapa 2 = ta sama synteza (poziomy 9-17 -> te same wpisy), tylko by miec komplet plikow."""
    from ..sms.rom import Rom
    if assets == "fixture":
        wm = wm2 = synthetic_map()
    else:
        rom = Rom.load(rom_path)
        wm = dm.decode_map(rom, 1)
        wm2 = dm.decode_map(rom, 2)
    global BACKDROP_ALT
    robo_rows = ROBO_SYNTH_ROWS
    if assets != "fixture":
        # poziomy z akcja mapy (2, 5, 8): decode_map zostawia marker = None; po akcji Robotnik stoi w miejscu (lista znacznika 00:0FDE, 00:107E, 00:1088)
        for first, w_ in ((0, wm), (9, wm2)):
            for i, lv in enumerate(w_.levels):
                if lv.marker is None:
                    lv.marker = dm._marker(rom.data, first + i)
        d = rom.data
        robo_rows = [dm._sprite_rows(d, a) for a in ROBO_ADDRS]
    c = compose(wm)
    c2 = compose(wm2)
    robo_title = None
    if assets != "fixture":
        t0_ = wm.titles[0]
        c0_ = min(t[0] for t in wm.titles)
        c1_ = max(t[0] + len(t[2]) for t in wm.titles)
        lives_r = [_rect_bytes(dm.LIVES_X + 8 * p_, dm.LIVES_Y + 1, dm.LIVES_X + 8 * p_ + 8, dm.LIVES_Y + 17) for p_ in (0, 1)]
        hit = robo_check_paths(wm, (8 * t0_[1], c0_, c1_ - c0_, 8), lives_r)
        if hit is not None:
            robo_title = wm.titles[wm.levels[hit].zone]       # tekst napisu w masce priorytetu (Robotnik nie moze go zaslaniac)
    BACKDROP_ALT = 18                      # mapa 1 (domyslna wartosc dla testow, ktore importuja stala)
    out.mkdir(parents=True, exist_ok=True)
    files = {"scr_map.bin": c["image"], "map.bin": c["map"], "scr_map2.bin": c2["image"], "map2.bin": c2["map"],
             "scr_robo.bin": robo_bin(wm, robo_rows, robo_title)}
    for k, v in files.items():
        (out / k).write_bytes(v)
    return {"map": wm, "map2": wm2, "files": files, "composed": c, "composed2": c2}


def preview(wm: dm.WorldMap, path: Path, level: int = 0, lives: int = 3, marker: bool = True) -> None:
    """Podglad PNG stanu petli mapy: napis strefy, zycia, znacznik (kolory przez sms2ami jak na Amidze)."""
    from PIL import Image
    from . import palette
    lv = wm.levels[level]
    spr = dm.lives_sprites(lives)
    if marker and lv.marker:
        rows, x, y, _ = lv.marker[0]
        spr = spr + dm.marker_sprites(rows, x, y)
    idx = dm.render(wm, wm.titles[lv.zone], spr)
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(palette.palette_rgb(wm.pal)[idx]).save(path)
