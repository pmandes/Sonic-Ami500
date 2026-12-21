"""Dekoder poziomu SMS (domyslnie Green Hill akt 1): naglowek, uklad (RLE), bloki 32x32, flagi bloków, lista obiektow.

Formaty (docs/zasoby-sms.md, tez docs/sms-formaty.md portu Atari):
  - tablica naglowkow 05:5580 (ROM $15580): slowa = offset naglowka wzgledem tablicy; GHZ1 = naglowek 0 ($155CA);
    naglowek ma 37 B (gra kopiuje 40 B = $28 do g_level_header_copy);
  - uklad: RLE (bajt rozny od poprzedniego = literal; bajt rowny poprzedniemu = znacznik serii, nastepny bajt =
    liczba DODATKOWYCH kopii, 0 = 256; po serii "poprzedni" jest kasowany) -> zawsze 4096 B, wiersze po `szerokosc`;
  - blok 32x32 = 4x4 kafli 8x8: 16 B na blok (numery kafli 0-255 wierszami), mapowanie od $10000 + offset z naglowka.
    Tablica nazw SMS dopuszcza flip/paleta/priorytet na kafel, ale ta gra uzywa tylko 8 bitow numeru: flip i paleta = 0,
    a atrybut priorytetu kafla = (flagi_bloku >> 3) & $10, czyli bit 7 flag bloku = priorytet CALEGO bloku nad sprite'ami
    (kod load_scroll_tile_list_buffers 00:06BD);
  - flagi bloków: tablica wskaznikow 00:3A65 (8 slow), tablica strefy ma tyle bajtow, ile jest blokow (GHZ 184);
    bity 0-5 = typ solidnosci (indeks tablic kolizji), bit 6 nie jest interpretowany tu, bit 7 = priorytet;
  - lista obiektów (naglowek +$1E + $15580, GHZ1 05:5AB4): bajt N = liczba obiektow RAZEM z Sonikiem (slot 0),
    potem N-1 trojek (typ, X/32, Y/32) wg load_object_list 00:232B.
Adaptacja decode_layout / level_block z narzedzi portu Atari.
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field

import numpy as np

from .decode_art import decode_hy_art, planar_to_idx
from .rom import Rom

HEADER_TABLE = 0x15580       # 05:5580 - slowa: offset naglowka wzgledem tej tablicy
HEADER_SIZE = 37             # rzeczywisty rozmiar pol naglowka
HEADER_COPY = 0x28           # tyle bajtow kopiuje gra (ldir $28) - surowy naglowek dla rdzenia
TILEFLAGS_PTRS = 0x3A65      # 00:3A65 - 8 wskaznikow (bank 0) na tablice flag bloków stref
LUT_VERTICAL_HSLIDE = 0x3F90  # koniec ostatniej tablicy flag (strefa 7)
LAYOUT_BASE = 0x14000        # uklad: offset z naglowka + $14000
TILEMAP_BASE = 0x10000       # mapowanie blokow: offset z naglowka + $10000
BG_ART_BASE = 0x30000        # grafika tla (VRAM $0000): offset z naglowka + $30000
OBJLIST_BASE = 0x15580       # lista obiektow: offset z naglowka + $15580
ROWS_ABOVE_ROM = 0xBC00      # 02:BC00-BFFF - 1 KiB ROM tuz przed ukladem w RAM ($C000), odczyt bloku z y < 0
ROWS_ABOVE_LEN = 0x400

# numery poziomow gry (indeks naglowka): Green Hill (Etap 1); pelna lista = LEVELS_ALL
LEVELS = {"ghz1": 0, "ghz2": 1, "ghz3": 2}
# Wszystkie poziomy gry z poprawnym naglowkiem: $00-$23 bez $13 (wpis tablicy naglowkow 05:5580 [$13] = 0 wskazuje na
# sama tablice - to nie jest naglowek; ekran koncowy jest w kodzie, nie w poziomie).
LEVEL_COUNT = 0x24
LEVEL_NONE = 0x13
LEVELS_ALL = [n for n in range(LEVEL_COUNT) if n != LEVEL_NONE]
# Poziom $15 (SBZ2, korytarz 32 x 128): RLE rozpakowuje tylko 2048 B; reszte (wiersze 64-127) oryginal zostawia z poprzedniego
# ukladu w RAM $C800-$CFFF = druga polowa ukladu SBZ2 ($0D; `docs/plan-m6.md` par. 14.0 portu Atari) - rdzen dostaje ja jawnie.
LEVEL_SHORT_LAYOUT = {0x15: (2048, 0x0D)}


@dataclass
class Header:
    """Pola naglowka poziomu (offsety wg docs/sms-formaty.md)."""
    rom_offset: int
    raw: bytes                 # HEADER_COPY bajtow (40 B) od poczatku naglowka
    flags_idx: int
    width: int
    height: int
    cam_x_min: int
    cam_x_max: int
    cam_y_min: int
    cam_y_max: int
    start_bx: int
    start_by: int
    layout_rel: int
    layout_size: int
    tilemap_rel: int
    art_rel: int
    objart_bank: int
    objart_addr: int
    pal_idx: int
    cycle_speed: int           # co ile ramek krok cyklu palety
    cycle_count: int           # liczba krokow
    cycle_index: int           # indeks w tablicy 01:628C
    objlist_rel: int
    level_flags: bytes         # bajty +$20..+$24 (flagi poziomu, muzyka)


@dataclass
class Level:
    header: Header
    layout: np.ndarray                 # uint8 [height, width] numery blokow (stride 256 w SMS RAM)
    layout_raw_rle: bytes              # skompresowany uklad (z ROM)
    n_blocks: int
    tile_flags: bytes                  # 256 B od poczatku tablicy strefy (gra indeksuje numerem bloku 0..255)
    tile_flags_addr: int               # adres SMS (bank 0) tablicy flag
    block_tiles: np.ndarray            # uint8 [n_blocks, 4, 4] numery kafli tla
    bg_tiles: np.ndarray               # uint8 [256, 8, 8] indeksy 0-15
    bg_art_off: int
    objects_raw: bytes                 # surowa lista obiektow (N + 3*(N-1) B)
    objects: list[tuple[int, int, int]] = field(default_factory=list)   # (typ, X/32, Y/32) bez Sonica
    rows_above: bytes = b""            # 1 KiB ROM 02:BC00-BFFF
    n_oob: int = 0                     # komorki ukladu z numerem bloku spoza strefy (w modelu zastapione blokiem 0)
    oob_rows: list = field(default_factory=list)   # wiersze ukladu z takimi komorkami
    n_zone_blocks: int = 0             # liczba blokow tablicy strefy (n_blocks moze byc wieksze: bloki za koncem tablicy = bajty ROM)


def parse_header(rom: Rom, level: int) -> Header:
    rel = struct.unpack_from("<H", rom.data, HEADER_TABLE + 2 * level)[0]
    h = HEADER_TABLE + rel
    raw = rom.at(h, HEADER_COPY)
    width, height, x0, x1, y0, y1 = struct.unpack_from("<6H", raw, 1)
    lay_rel, lay_size, tmap_rel, art_rel = struct.unpack_from("<4H", raw, 0x0F)
    return Header(
        rom_offset=h, raw=raw, flags_idx=raw[0], width=width, height=height,
        cam_x_min=x0, cam_x_max=x1, cam_y_min=y0, cam_y_max=y1,
        start_bx=raw[0x0D], start_by=raw[0x0E],
        layout_rel=lay_rel, layout_size=lay_size, tilemap_rel=tmap_rel, art_rel=art_rel,
        objart_bank=raw[0x17], objart_addr=struct.unpack_from("<H", raw, 0x18)[0],
        pal_idx=raw[0x1A], cycle_speed=raw[0x1B], cycle_count=raw[0x1C], cycle_index=raw[0x1D],
        objlist_rel=struct.unpack_from("<H", raw, 0x1E)[0], level_flags=raw[0x20:0x25])


def decode_layout(data: bytes, off: int, size: int, total: int = 4096) -> bytes:
    """RLE ukladu (opis w docstringu modulu). Kontrola: wynik ma dokladnie `total` bajtow."""
    out = bytearray()
    prev = -1
    i, end = off, off + size
    while i < end:
        v = data[i]
        i += 1
        if v != prev:                      # literal
            out.append(v)
            prev = v
        else:                              # znacznik serii: nastepny bajt = liczba dodatkowych kopii
            n = data[i] or 256
            i += 1
            out += bytes([v]) * n
            prev = -1
    if len(out) != total:
        raise ValueError(f"uklad: {len(out)} B zamiast {total} (zuzyto {i - off} z {size})")
    return bytes(out)


def tile_flags_table(rom: Rom, flags_idx: int) -> tuple[int, int, bytes]:
    """(adres tablicy flag, liczba blokow strefy, 256 B od poczatku tablicy). Dlugosc tablicy = odleglosc do
    nastepnego wskaznika (ostatnia strefa: do 00:3F90)."""
    ptrs = struct.unpack_from("<8H", rom.data, TILEFLAGS_PTRS)
    addr = ptrs[flags_idx]
    nxt = next((p for p in sorted(set(ptrs)) if p > addr), LUT_VERTICAL_HSLIDE)
    return addr, nxt - addr, rom.read(addr, 256)


def decode_objects(rom: Rom, objlist_rel: int) -> tuple[bytes, list[tuple[int, int, int]]]:
    """Lista obiektow poziomu: (surowe bajty, [(typ, X/32, Y/32)] bez Sonica). N liczy Sonica."""
    p = OBJLIST_BASE + objlist_rel
    n = rom.data[p]
    if not 1 <= n <= 32:
        raise ValueError(f"lista obiektow: N = {n}")
    raw = rom.at(p, 1 + 3 * (n - 1))
    objs = [tuple(raw[1 + 3 * i: 4 + 3 * i]) for i in range(n - 1)]
    return raw, objs


def decode_level(rom: Rom, level: int = 0) -> Level:
    """Pelny model poziomu (GHZ1 = 0)."""
    hdr = parse_header(rom, level)
    if hdr.width * hdr.height != 4096:
        raise ValueError("nieobslugiwany rozmiar ukladu")
    lay_off = LAYOUT_BASE + hdr.layout_rel
    # layout_bytes: $15 ma w ROM-ie tylko 2048 B ukladu, wiersze 64-127 to resztki ukladu SBZ2 w RAM (jak w rdzeniu)
    layout = np.frombuffer(layout_bytes(rom, level), np.uint8).reshape(hdr.height, hdr.width).copy()
    tf_addr, n_blocks, flags = tile_flags_table(rom, hdr.flags_idx)
    # Numer bloku spoza strefy ($1F, $23: wiersze 252-255 ukladu, blok 131 >= 128): oryginal liczy adres kafli bloku jako
    # baza_tilemapy + 16 * numer, wiec taki blok to po prostu 16 B ROM-u ZA koncem tablicy blokow strefy (a jego flagi to bajt za tablica
    # flag - flags ma 256 B). Model obrazu wiernie rozszerza tablice blokow do najwiekszego uzytego numeru (n_blocks > liczba blokow
    # strefy; n_zone_blocks = oryginalna liczba); te wiersze leza w oknie kamery, wiec ich kafle sa realnie widoczne.
    n_zone_blocks = n_blocks
    oob = layout >= n_zone_blocks
    n_oob = int(oob.sum())
    oob_rows = sorted({int(y) for y in np.nonzero(oob)[0]})
    n_blocks = max(n_zone_blocks, int(layout.max()) + 1)
    tm_off = TILEMAP_BASE + hdr.tilemap_rel
    block_tiles = np.frombuffer(rom.at(tm_off, 16 * n_blocks), np.uint8).reshape(n_blocks, 4, 4).copy()
    art_off = BG_ART_BASE + hdr.art_rel
    vdp = decode_hy_art(rom.data, art_off)
    bg = np.zeros((256, 8, 8), np.uint8)
    k = min(len(vdp) // 32, 256)
    bg[:k] = planar_to_idx(vdp, k)
    raw_obj, objs = decode_objects(rom, hdr.objlist_rel)
    return Level(header=hdr, layout=layout.copy(), layout_raw_rle=rom.at(lay_off, hdr.layout_size),
                 n_blocks=n_blocks, tile_flags=flags, tile_flags_addr=tf_addr, block_tiles=block_tiles,
                 bg_tiles=bg, bg_art_off=art_off, objects_raw=raw_obj, objects=objs,
                 rows_above=rom.at(ROWS_ABOVE_ROM, ROWS_ABOVE_LEN), n_oob=n_oob, oob_rows=oob_rows, n_zone_blocks=n_zone_blocks)


def render_level(lv: Level, palette_rgb: np.ndarray) -> np.ndarray:
    """Podglad calego poziomu (kafle tla bez sprite'ow) jako RGB [h*32, w*32, 3] - tylko kontrola wzrokowa."""
    n = lv.n_blocks
    tm = lv.block_tiles
    blocks = np.zeros((n, 32, 32), np.uint8)
    for ty in range(4):
        for tx in range(4):
            blocks[:, ty * 8:ty * 8 + 8, tx * 8:tx * 8 + 8] = lv.bg_tiles[tm[:, ty, tx]]
    h, w = lv.layout.shape
    idx = blocks[lv.layout].transpose(0, 2, 1, 3).reshape(h * 32, w * 32)
    return palette_rgb[idx]


# ---------------------------------------------------------------------------------------------------------------------
# lekki model poziomu dla rdzenia (bez grafiki): E0-C, docs/pelna-gra.md par. 1.3
# ---------------------------------------------------------------------------------------------------------------------
@dataclass
class CoreLevel:
    """Dane poziomu potrzebne rdzeniowi 68k (bez grafiki tla)."""
    level: int
    header: Header
    layout: bytes              # 4096 B (wiersze po `width`)
    objects_raw: bytes         # surowa lista obiektow (N + 3 * (N - 1) B)
    tile_flags: bytes          # 256 B od poczatku tablicy flag strefy
    tile_flags_addr: int       # adres SMS (bank 0) tablicy flag
    rows_above: bytes          # 1 KiB ROM 02:BC00-BFFF


def decode_layout_any(data: bytes, off: int, size: int) -> bytes:
    """Jak decode_layout, ale zwraca wynik dowolnej dlugosci (poziom $15 daje 2048 B)."""
    out = bytearray()
    prev = -1
    i, end = off, off + size
    while i < end:
        v = data[i]
        i += 1
        if v != prev:
            out.append(v)
            prev = v
        else:
            n = data[i] or 256
            i += 1
            out += bytes([v]) * n
            prev = -1
    return bytes(out)


def layout_bytes(rom: Rom, level: int) -> bytes:
    """Uklad 4096 B poziomu `level` tak, jak lezy w RAM SMS po load_and_init_level_from_header (w tym resztki po poprzednim
    ukladzie dla $15, patrz LEVEL_SHORT_LAYOUT)."""
    hdr = parse_header(rom, level)
    raw = decode_layout_any(rom.data, LAYOUT_BASE + hdr.layout_rel, hdr.layout_size)
    if len(raw) == 4096:
        return raw
    own, donor = LEVEL_SHORT_LAYOUT.get(level, (None, None))
    if len(raw) != own:
        raise ValueError(f"poziom ${level:02X}: uklad {len(raw)} B (oczekiwano 4096)")
    return raw + layout_bytes(rom, donor)[own:]


def decode_core_level(rom: Rom, level: int) -> CoreLevel:
    """Poziom `level` ($00-$23 bez $13) dla rdzenia; sprawdza spojnosc (rozmiar ukladu, numery blokow < dlugosc tablicy flag)."""
    if level not in LEVELS_ALL:
        raise ValueError(f"poziom ${level:02X} nie istnieje (dozwolone $00-$23 bez ${LEVEL_NONE:02X})")
    hdr = parse_header(rom, level)
    if hdr.width * hdr.height != 4096:
        raise ValueError(f"poziom ${level:02X}: nieobslugiwany rozmiar ukladu {hdr.width} x {hdr.height}")
    layout = layout_bytes(rom, level)
    tf_addr, n_blocks, flags = tile_flags_table(rom, hdr.flags_idx)
    raw_obj, _ = decode_objects(rom, hdr.objlist_rel)
    return CoreLevel(level=level, header=hdr, layout=layout, objects_raw=raw_obj, tile_flags=flags,
                     tile_flags_addr=tf_addr, rows_above=rom.at(ROWS_ABOVE_ROM, ROWS_ABOVE_LEN))


def rle_last_byte(rom: Rom, level: int) -> int:
    """Wartosc g_last_rle_byte ($D201) po unpack_level_layout_into_ram 00:0A10: oryginal zapamietuje tam ostatnio przetworzony
    bajt strumienia RLE, czyli OSTATNI bajt rozpakowanego ukladu wlasnego poziomu (potwierdzone na referencjach wszystkich
    poziomow: GHZ2 01, BRI2 43, JUN2 83, LAB2 07, SBZ2 01, etapy specjalne 2C/83; $15 - ostatni bajt swoich 2048 B)."""
    hdr = parse_header(rom, level)
    return decode_layout_any(rom.data, LAYOUT_BASE + hdr.layout_rel, hdr.layout_size)[-1]
