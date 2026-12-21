"""Ekrany statyczne (wynik aktu, game over): obraz tla 256x192 -> plik w ukladzie bufora wyswietlanego (WP-P9).

Format pliku (scr_score.bin, scr_over.bin): 192 wiersze x 180 B = 34 560 B, DOKLADNIE jak bufor przewijany (plan-platforma par. 5.3,
camX = camY = 0): wiersz piksela = 5 planow po 36 B, z tego 32 B danych (16 slow, piksel 0 = bit 7 pierwszego bajtu), 4 B zerowe
(slowo ochronne i zapas). Tlo ekranow uzywa kolorow 0-15, wiec plan 4 jest zerowy; cyfry (sprite'y SMS, kolory 16-31) platforma
dorysowuje w czasie dzialania (screens.s). Plik jest ladowany/kopiowany wprost do bufora tylnego.

Referencja hosta: tlo + cyfry (kind 2 z rs_main: surowe x, y tablicy sprite'ow SMS, wyswietlane w linii y+1) -> indeksy 0-31 -> RGB.
"""
from __future__ import annotations

import numpy as np

from . import palette

IMG_W, IMG_H = 256, 192
ROW_BYTES, PLANE_STEP, DATA_BYTES, PLANES = 180, 36, 32, 5
IMG_SIZE = IMG_H * ROW_BYTES


def index_image(bg_tiles: np.ndarray, tile_map: np.ndarray) -> np.ndarray:
    """Kafle 8x8 [256,8,8] + mapa [24,32] -> indeksy [192,256] (0-15)."""
    img = np.zeros((IMG_H, IMG_W), np.uint8)
    for r in range(24):
        for c in range(32):
            img[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bg_tiles[int(tile_map[r, c])]
    return img


def image_bin(idx: np.ndarray) -> bytes:
    """Indeksy [192,256] (0-31; mapa swiata uzywa 18 jako zastepczego 0) -> 34 560 B w ukladzie bufora przewijanego."""
    assert idx.shape == (IMG_H, IMG_W) and int(idx.max()) < 32
    out = np.zeros((IMG_H, PLANES, PLANE_STEP), np.uint8)
    for p in range(PLANES):
        bits = ((idx >> p) & 1).astype(np.uint8)
        out[:, p, :DATA_BYTES] = np.packbits(bits, axis=1)
    return out.tobytes()


def image_from_bin(data: bytes) -> np.ndarray:
    """Odwrotnosc image_bin (do testow): 34 560 B -> indeksy [192,256]."""
    a = np.frombuffer(data, np.uint8).reshape(IMG_H, PLANES, PLANE_STEP)
    idx = np.zeros((IMG_H, IMG_W), np.uint8)
    for p in range(PLANES):
        idx |= (np.unpackbits(a[:, p, :DATA_BYTES], axis=1) << p).astype(np.uint8)
    return idx


def build_all(screens: dict) -> dict[str, bytes]:
    """screens: {"bg_tiles": [256,8,8], "score_tile": [24,32], "game_over_tile": [24,32]} -> pliki zasobow."""
    bg = screens["bg_tiles"]
    return {
        "scr_score.bin": image_bin(index_image(bg, screens["score_tile"])),
        "scr_over.bin": image_bin(index_image(bg, screens["game_over_tile"])),
    }


def overlay_digits(idx: np.ndarray, digits: list[tuple[int, int, int]], glyphs: list[np.ndarray]) -> np.ndarray:
    """Nakladka glifow sprite'ow: digits = [(x, y, glif)], x, y SUROWE jak w tablicy sprite'ow SMS (wiersz ekranu y + 1).
    Piksel glifu v != 0 -> indeks 16 + v (paleta sprite'ow). Zwraca kopie [192,256] z wartosciami 0-31."""
    out = idx.copy()
    for x, y, g in digits:
        gl = glyphs[g]
        for r in range(16):
            yy = y + 1 + r
            if not 0 <= yy < IMG_H:
                continue
            for c in range(8):
                xx = x + c
                if 0 <= xx < IMG_W and gl[r, c]:
                    out[yy, xx] = 16 + int(gl[r, c])
    return out


def to_rgb(idx: np.ndarray, pal32: list[int] | bytes) -> np.ndarray:
    """Indeksy 0-31 -> RGB [192,256,3] wg palety (32 bajty SMS) przez tablice sms2ami (to widac na Amidze)."""
    return palette.palette_rgb(pal32)[idx]


def synthetic_screens() -> tuple[dict, dict[str, list[int]]]:
    """Syntetyczne ekrany fixture (bez danych z gry): ramka, szachownica kafli i paski. Zwraca (screens, palety SMS)."""
    bg = np.zeros((256, 8, 8), np.uint8)
    yy, xx = np.mgrid[0:8, 0:8]
    for k in range(1, 16):
        bg[k] = k                                              # kafle jednolite 1-15
    bg[16] = np.where((xx == 0) | (yy == 0), 15, 2)            # kafel z krawedzia (wykrywa przesuniecie o 1 px)
    bg[17] = np.where((xx + yy) & 1, 9, 6)                     # szachownica 1 px
    bg[18] = np.where(xx == yy, 14, 3)                         # przekatna
    score = np.zeros((24, 32), np.uint8)
    over = np.zeros((24, 32), np.uint8)
    for r in range(24):
        for c in range(32):
            score[r, c] = 16 if (r in (0, 23) or c in (0, 31)) else (1 + (r // 3) % 7 if (c // 4) % 2 == 0 else 17)
            over[r, c] = 18 if (r + c) % 5 == 0 else (8 + (c // 8) % 4)
    for r, c0, c1, t in ((6, 6, 26, 15), (10, 6, 26, 15), (14, 6, 26, 15), (18, 6, 26, 15)):   # pola pod cyfry (jasne)
        score[r:r + 2, c0:c1] = 3
    over[10:14, 8:24] = 1
    from .fixture import PAL_BG, PAL_SPR
    pal_score = PAL_BG + PAL_SPR
    pal_over = [(b + 0x11) & 0x3F for b in PAL_BG] + PAL_SPR
    return ({"bg_tiles": bg, "score_tile": score, "game_over_tile": over},
            {"score": pal_score, "game_over": pal_over})


# ----------------------------------------------------------------------------------------------------------------
# E1M: ekran wyniku etapu specjalnego (rs_screen 4), ekran kontynuacji (rs_screen 5) i ikony (szmaragdy, kontynuacje)
# ----------------------------------------------------------------------------------------------------------------
EMERALD_ICON = ((0xAD, 0xAE), (0xBD, 0xBE))    # LUT_chaos_emerald_icon_16x16text 00:1711 (wiersze ekranu $14, $15; kafle tla ART_09_351F)
CONT_ICON = ((0x80, 0x81), (0x90, 0x91))       # LUT_continue_icon_16x16text 00:14DE (wiersze $0F, $10)
CONT_TEXT = ((8, 0x0C, tuple(range(0x67, 0x6F))), (8, 0x0D, tuple(range(0x77, 0x7F))))   # sprtext_game_over_continue_row_0/1 00:14E6, 00:14F1: (kolumna, wiersz, kafle)
ICON_BYTES = 16 * 5 * 2                        # ikona 16x16: 16 wierszy x 5 planow x 2 B (wiersz po wierszu, plany 0-4 jednego wiersza obok siebie)


def icon_bin(bg_tiles: np.ndarray, tiles: tuple) -> bytes:
    """Ikona 16x16 z czterech kafli tla (2 x 2) -> ICON_BYTES B: wiersz piksela r, plan p, 2 bajty (kolumny kafli 0 i 1)."""
    img = np.zeros((16, 16), np.uint8)
    for r in range(2):
        for c in range(2):
            img[8 * r:8 * r + 8, 8 * c:8 * c + 8] = bg_tiles[tiles[r][c]]
    out = np.zeros((16, 5, 2), np.uint8)
    for p in range(4):                          # kafle tla maja kolory 0-15: plan 4 = 0
        out[:, p, :] = np.packbits(((img >> p) & 1).astype(np.uint8), axis=1)
    return out.tobytes()


def special_screens_from_rom(rom) -> dict:
    """Modele ekranow E1M z ROM-u (Rom): bg_tiles, mapy nazw wyniku etapu i game over, palety ekranow (32 B SMS)."""
    from ..sms import decode_screens as dsc  # noqa: PLC0415
    d = dsc.decode_screens(rom)
    sc = d["screens"]
    return {"bg_tiles": d["bg_tiles"], "special_tile": sc["score_special"].tile, "game_over_tile": sc["game_over"].tile,
            "pal_score": bytes(rom.data[0x1B8D:0x1B8D + 32]), "pal_over": bytes(rom.data[0x14FC:0x14FC + 32])}


def special_screens_synthetic() -> dict:
    """Syntetyczne ekrany E1M (fixture): jak synthetic_screens, plus kafle ikon i napisu CONTINUE."""
    scr, pals = synthetic_screens()
    bg = scr["bg_tiles"].copy()
    yy, xx = np.mgrid[0:8, 0:8]
    for t in [t for row in EMERALD_ICON + CONT_ICON for t in row] + [t for _, _, ts in CONT_TEXT for t in ts]:
        bg[t] = np.where(((xx * 3 + yy * 5 + t) % 7) < 4, 1 + t % 15, 0)
    special = scr["score_tile"].copy()
    special[2:5, 4:28] = 7
    return {"bg_tiles": bg, "special_tile": special, "game_over_tile": scr["game_over_tile"],
            "pal_score": bytes(pals["score"]), "pal_over": bytes(pals["game_over"])}


def special_indexes(sp: dict) -> dict[str, np.ndarray]:
    """Obrazy indeksow [192,256] ekranow E1M: wynik etapu (bez ikon szmaragdow) i kontynuacja (z napisem CONTINUE, bez ikon)."""
    bg = sp["bg_tiles"]
    cont = sp["game_over_tile"].copy()
    for col, row, ts in CONT_TEXT:
        for i, t in enumerate(ts):
            cont[row, col + i] = t
    return {"sstally": index_image(bg, sp["special_tile"]), "cont": index_image(bg, cont)}


def build_special(assets: str, rom_path=None) -> tuple[dict[str, bytes], dict]:
    """Pliki zasobow E1M: scr_sstally.bin, scr_cont.bin (obrazy 34 560 B, na dyskietce ZX0 'keep') i icons.bin (ikona szmaragdu, ikona kontynuacji,
    po ICON_BYTES B; platforma kopiuje je w odpowiednie kolumny bufora tylnego). Zwraca (pliki, model ekranow)."""
    if assets == "fixture":
        sp = special_screens_synthetic()
    else:
        from ..sms.rom import Rom  # noqa: PLC0415
        sp = special_screens_from_rom(Rom.load(rom_path))
    idx = special_indexes(sp)
    files = {"scr_sstally.bin": image_bin(idx["sstally"]), "scr_cont.bin": image_bin(idx["cont"]),
             "icons.bin": icon_bin(sp["bg_tiles"], EMERALD_ICON) + icon_bin(sp["bg_tiles"], CONT_ICON)}
    return files, sp


def zx0_literal_stream(data: bytes) -> bytes:
    """Strumien ZX0 V2 zlozony z jednego przebiegu literalow + znacznik konca (bez kompresji; do testow sciezki
    rozpakowania na Amidze, gdy brak salvadora). Dekoduje sie przez tools/zx0.decompress i zx0.s."""
    out = bytearray()
    st = {"pos": -1, "mask": 0}

    def bit(b: int) -> None:
        if st["mask"] == 0:                       # nowy bajt kolejki bitow rezerwowany w strumieniu w chwili pierwszego bitu
            st["pos"] = len(out)
            out.append(0)
            st["mask"] = 0x80
        if b:
            out[st["pos"]] |= st["mask"]
        st["mask"] >>= 1

    def elias(n: int) -> None:                    # bit 1 = koniec; 0 + bit danych = dalsze bity (od drugiego najstarszego)
        for i in range(n.bit_length() - 2, -1, -1):
            bit(0)
            bit((n >> i) & 1)
        bit(1)

    elias(len(data))
    out.extend(data)                              # literaly czytane bezposrednio ze strumienia
    bit(1)                                        # nowy offset
    for _ in range(8):                            # starszy bajt offsetu = 0xFF -> znacznik konca (EOD)
        bit(0)
        bit(1)
    bit(1)
    return bytes(out)
