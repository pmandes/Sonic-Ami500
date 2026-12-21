"""Komorki 16x16, maski priorytetu, bity pierscieni i lata (plan-platforma par. 5.3-5.5, 6.4, 10.2).

Komorka = 2x2 kafle SMS, 16 wierszy x 5 slow (p0..p4, p4 = 0 dla tla) = 160 B. Blok 32x32 = 2x2 komorki
(kolejnosc TL, TR, BL, BR = (R&1)*2 + (C&1)), 4 slowa na blok w blk2cell.
Deduplikacja po pikselach; komorka lezaca w bloku z priorytetem (b7 flag) i zawierajaca piksele != 0 dostaje
OSOBNY identyfikator (klucz = piksele + znacznik priorytetu), zeby cellprio[id] byl jednoznaczny.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field

import numpy as np

from .model import Model
from .planar import pix_to_words, words_to_bytes

CELL_BYTES = 160
PATCHTAB_ENT = 12                          # wpis patchtab: klucz 8 B (4 kafle + 4 atrybuty), patch_id.w, klatka priorytetu.w (0 = brak)
ATTR_SPR_TILE, ATTR_SPR_PAL, ATTR_PRIO = 0x01, 0x08, 0x10     # atrybuty kafla lat (wysoki bajt wpisu nazwy VDP, rs_patch_attr)
PATCH_SPR_SET = 3                          # kafle z atrybutem b0 pochodza z zestawu 3 (grafika zwierzat i kapsuly, rs_art_set 3)
RING_TILES = (0xFC, 0xFD, 0xFE, 0xFF)      # kafle pierscienia: FC FD / FE FF (animowany wzorzec, w bg_tiles puste)
PATCH_RING0, PATCH_EMPTY = 0, 6            # patch_id: 0..5 klatki pierscienia, 6 pusta, 7.. czworki kwiatow


def cell_image(bg_tiles: np.ndarray, quad: tuple[int, int, int, int]) -> np.ndarray:
    """Obraz 16x16 z czworki kafli (TL, TR, BL, BR)."""
    t = [bg_tiles[i] for i in quad]
    return np.vstack([np.hstack([t[0], t[1]]), np.hstack([t[2], t[3]])]).astype(np.uint8)


def quad_pens(m: Model, key: tuple) -> tuple[np.ndarray, np.ndarray]:
    """Obraz lata 16x16 i maska priorytetu z klucza lata (4 kafle TL TR BL BR + 4 atrybuty): (piksele 0..31, maska bool).

    Kafel: b0 atrybutu = 1 -> kafel `n` zestawu sprite'ow 3 (spr_set3; kapsula), inaczej kafel tla; b3 = paleta sprite'ow: piksele
    16 + indeks (takze indeks 0 daje kolor 16 = CRAM 16, jak na VDP, gdzie zero w palecie sprite'ow to nie przezroczystosc kafla tla);
    b4 = priorytet: piksele o indeksie != 0 leza NAD sprite'ami (maska). Atrybuty zerowe daja dokladnie cell_image(bg_tiles, kafle)."""
    tiles, attrs = key[:4], key[4:8]
    spr3 = m.spr_set3
    out = np.zeros((16, 16), np.uint8)
    prio = np.zeros((16, 16), bool)
    for i in range(4):
        t, a = int(tiles[i]), int(attrs[i])
        if a & ATTR_SPR_TILE:
            src = spr3[t] if (spr3 is not None and t < len(spr3)) else np.zeros((8, 8), np.uint8)
        else:
            src = m.bg_tiles[t]
        y, x = 8 * (i // 2), 8 * (i % 2)
        out[y:y + 8, x:x + 8] = src + 16 if a & ATTR_SPR_PAL else src
        if a & ATTR_PRIO:
            prio[y:y + 8, x:x + 8] = src != 0
    return out, prio


def cell_bytes(img16: np.ndarray) -> bytes:
    """Obraz 16x16 (0..15) -> 160 B planarnych przeplecionych."""
    return words_to_bytes(pix_to_words(img16))


def mask_bytes(img16: np.ndarray) -> bytes:
    """Maska priorytetu komorki: (piksel != 0) powtorzone na wszystkie 5 planow = 160 B."""
    m = (img16 != 0).astype(np.uint8) * 31
    return words_to_bytes(pix_to_words(m))


@dataclass
class CellSet:
    images: list[np.ndarray] = field(default_factory=list)      # unikalne komorki [16,16]
    prio: list[bool] = field(default_factory=list)              # czy komorka priorytetowa
    blk2cell: np.ndarray = None                                  # [N,4] id komorek
    block_prio: np.ndarray = None                                # [N] bool: blok ma komorke priorytetowa
    ring_bits: np.ndarray = None                                 # [256] uint8: b0 pierscien lewy (x 0..15), b1 prawy (16..31)
    cellprio: np.ndarray = None                                  # [ncells] uint8: numer maski 1.. albo 0
    prio_cells: list[int] = field(default_factory=list)         # id komorek priorytetowych w kolejnosci masek
    prio_cols: bytes = b""                                       # bitmapa kolumn blokow z priorytetem (bit7 bajtu 0 = kolumna 0)
    patch_images: list[np.ndarray] = field(default_factory=list)
    patch_names: list[str] = field(default_factory=list)
    patch_tab: list[tuple[tuple[int, ...], int]] = field(default_factory=list)       # (klucz 8: kafle + atrybuty, patch_id)
    patch_prio: dict[int, np.ndarray] = field(default_factory=dict)                  # patch_id -> maska priorytetu 16x16 (tylko lata z priorytetem)
    window: tuple | None = None                                  # okno ukladu (bx0, bx1, by0, by1) uzyte do liczenia komorek albo None
    runtime_extra: list[int] = field(default_factory=list)       # bloki spoza ukladu zapisywane przez gre w trakcie (most BRI: $89, $8A)
    xor_extra: list[int] = field(default_factory=list)           # bloki spoza ukladu dodane przez domkniecie XOR pierscienia

    @property
    def n(self) -> int:
        return len(self.images)


def ring_blocks_xor_closure(m: Model, blocks: set[int]) -> set[int]:
    """Bloki osiagalne przez zebranie pierscienia (01:4E21: nowy blok = blok XOR (1 << polowa), polowa 0 = lewa, 1 = prawa)
    - np. 123 -> 122/121 -> 120. Zbior zamkniety wzgledem tej operacji."""
    out = set(blocks)
    todo = list(blocks)
    while todo:
        b = todo.pop()
        blk = m.blocks[b]
        for half in range(2):
            c0 = 2 * half
            if tuple(blk[1, c0:c0 + 2]) == RING_TILES[:2] and tuple(blk[2, c0:c0 + 2]) == RING_TILES[2:]:
                nb = b ^ (1 << half)
                if nb not in out:
                    out.add(nb)
                    todo.append(nb)
    return out


WINDOW_PAD = (288, 224)      # ekran 256x192 + margines 32 px (przewijanie po kafelkach, wiersz nad / kolumna za oknem)


def camera_window(m: Model) -> tuple[int, int, int, int] | None:
    """Okno ukladu (bx0, bx1, by0, by1 wlacznie, w blokach) osiagalne przez kamere wg naglowka poziomu: [x_min, x_max + ekran] x
    [y_min, y_max + ekran]. W poziomach $12, $1C-$23 (i $1F/$23 o ukladzie 16x256 z resztkami JUN2 od wiersza 88) uklad jest wiekszy niz
    okno kamery - komorki liczymy tylko z okna. Brak kamery w modelu (fixture) = None (caly uklad)."""
    cam = m.meta.get("camera")
    if not cam:
        return None
    h, w = m.layout.shape
    return (max(0, cam["x_min"] // 32), min(w - 1, (cam["x_max"] + WINDOW_PAD[0] - 1) // 32),
            max(0, cam["y_min"] // 32), min(h - 1, (cam["y_max"] + WINDOW_PAD[1] - 1) // 32))


def build_cells(m: Model, scope: str = "used", prio_split: bool = True, use_window: bool = True) -> CellSet:
    """scope 'zone' = wszystkie bloki strefy (id stabilne w calej strefie), 'used' = tylko bloki z ukladu.
    prio_split=False (tylko do porownan z planem: 174 komorki) scala komorki o tych samych pikselach niezaleznie od
    priorytetu - wtedy cellprio bywa niejednoznaczny, nie uzywac do renderu."""
    cs = CellSet()
    nb = m.n_blocks
    if scope == "used":
        win = camera_window(m) if use_window else None
        lay = m.layout if win is None else m.layout[win[2]:win[3] + 1, win[0]:win[1] + 1]
        in_layout = set(np.unique(lay).tolist())
        rt = set(int(b) for b in (m.meta.get("obj_catalog") or {}).get("runtime_blocks", []) if b < nb)   # bloki zapisywane w ukladzie w grze (most BRI)
        cs.runtime_extra = sorted(rt - in_layout)
        used = ring_blocks_xor_closure(m, in_layout | rt)
        # bloki podmieniane po zebraniu pierscienia (120-123 w GHZ1) sa w GHZ1 w ukladzie; w innych poziomach (np. GHZ2: 120, 122)
        # moga lezec poza ukladem - dostaja komorki, bo pierscien je podstawia (cs.xor_extra = bloki dodane przez domkniecie)
        cs.xor_extra = sorted(used - in_layout - rt)
    else:
        used = set(range(nb))
    index: dict[tuple[bytes, bool], int] = {}
    cs.blk2cell = np.zeros((nb, 4), np.uint16)
    cs.block_prio = np.zeros(nb, bool)
    cs.ring_bits = np.zeros(256, np.uint8)
    for b in range(nb):
        if b not in used:
            continue
        blk = m.blocks[b]
        flag_prio = bool(m.block_flags[b] & 0x80)
        for q in range(4):
            cr, cc = divmod(q, 2)
            quad = (int(blk[2 * cr, 2 * cc]), int(blk[2 * cr, 2 * cc + 1]),
                    int(blk[2 * cr + 1, 2 * cc]), int(blk[2 * cr + 1, 2 * cc + 1]))
            img = cell_image(m.bg_tiles, quad)
            pr = flag_prio and bool(img.any())
            key = (img.tobytes(), pr if prio_split else False)
            if key not in index:
                index[key] = len(cs.images)
                cs.images.append(img)
                cs.prio.append(pr)
            cs.prio[index[key]] |= pr
            cs.blk2cell[b, q] = index[key]
            cs.block_prio[b] |= pr
        # pierscien w bloku: kafle FC FD / FE FF w wierszach 1-2, kolumny 0-1 (lewy) albo 2-3 (prawy)
        for half in range(2):
            c0 = 2 * half
            if (tuple(blk[1, c0:c0 + 2]) == RING_TILES[:2]) and (tuple(blk[2, c0:c0 + 2]) == RING_TILES[2:]):
                cs.ring_bits[b] |= 1 << half
    # maski priorytetu
    cs.cellprio = np.zeros(len(cs.images), np.uint8)
    for cid, pr in enumerate(cs.prio):
        if pr:
            cs.prio_cells.append(cid)
            cs.cellprio[cid] = len(cs.prio_cells)       # numery masek od 1
    # bitmapa kolumn blokow z priorytetem
    w = m.layout.shape[1]
    cols = np.zeros(w, bool)
    for x in range(w):
        cols[x] = bool(cs.block_prio[m.layout[:, x]].any())
    cs.prio_cols = np.packbits(cols).tobytes()
    cs.window = camera_window(m) if (scope == "used" and use_window) else None
    _build_patches(m, cs)
    return cs


def _build_patches(m: Model, cs: CellSet) -> None:
    """Komorki lat: 6 klatek pierscienia (0..5), pusta (6), unikalne czworki kwiatow, kapsuly i szyby (7..) + tablica klucz -> patch_id.
    Klucz = 4 kafle + 4 atrybuty (rs_patch_tiles + rs_patch_attr): kwiaty i pierscienie maja atrybuty 0."""
    for i in range(m.ring_frames.shape[0]):
        cs.patch_images.append(m.ring_frames[i].astype(np.uint8))
        cs.patch_names.append(f"RING_{i}")
    seen: dict[tuple, int] = {}
    empty = tuple(m.ring_blank) + (0,) * 4          # lata wygaszenia pierscienia (01:595D; w GHZ1 4 x kafel 0)
    cs.patch_images.append(quad_pens(m, empty)[0])
    cs.patch_names.append("EMPTY")
    seen[empty] = PATCH_EMPTY
    cs.patch_tab.append((empty, PATCH_EMPTY))
    oc = m.meta.get("obj_catalog")
    quads = [tuple(q) + (0,) * 4 for q in m.flower_quads] if (oc is None or oc.get("flower_patches")) else []   # kwiaty tylko w aktach z obiektem $50
    quads += [tuple(q) for q in (oc or {}).get("patch_quads", [])]                         # kapsula, szyba SKY3 (obj_catalog.level_tile_patches)
    for q in quads:
        if q in seen:
            continue
        pid = len(cs.patch_images)
        seen[q] = pid
        img, prio = quad_pens(m, q)
        cs.patch_images.append(img)
        if prio.any():
            cs.patch_prio[pid] = prio
        cs.patch_names.append("PATCH_%d" % (len(cs.patch_images) - 7))
        cs.patch_tab.append((q, pid))


# ---------------------------------------------------------------------------------------------------------------
# serializacja
# ---------------------------------------------------------------------------------------------------------------
def cells_bin(cs: CellSet) -> bytes:
    return b"".join(cell_bytes(i) for i in cs.images)


def blk2cell_bin(cs: CellSet) -> bytes:
    return struct.pack(">%dH" % cs.blk2cell.size, *cs.blk2cell.reshape(-1).tolist())


def prio_masks_bin(cs: CellSet) -> bytes:
    return b"".join(mask_bytes(cs.images[c]) for c in cs.prio_cells)


def patches_bin(cs: CellSet) -> bytes:
    return b"".join(cell_bytes(i) for i in cs.patch_images)


def patchtab_bin(cs: CellSet, prio_frames: dict | None = None) -> bytes:
    """Wpis 12 B (PATCHTAB_ENT): klucz = kafle t0..t3 (TL TR BL BR) + atrybuty a0..a3 (bajty), patch_id.w, klatka BOB-a priorytetu.w
    (0 = lata bez priorytetu). prio_frames: klucz lata -> id klatki (bobs.FrameSet.patch_prio). Wyszukiwanie liniowe (<= 16 wpisow)."""
    pf = prio_frames or {}
    return b"".join(bytes(q) + struct.pack(">HH", pid, pf.get(q, 0)) for q, pid in cs.patch_tab)


def blocks_pixels(m: Model, cs: CellSet, block: int) -> np.ndarray:
    """Obraz 32x32 bloku zlozony z komorek (do podgladow i testow)."""
    out = np.zeros((32, 32), np.uint8)
    for q in range(4):
        cr, cc = divmod(q, 2)
        out[16 * cr:16 * cr + 16, 16 * cc:16 * cc + 16] = cs.images[cs.blk2cell[block, q]]
    return out
