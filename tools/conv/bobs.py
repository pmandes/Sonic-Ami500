"""Klatki BOB prekomponowane z map sprite'ow SMS (plan-platforma par. 6.1-6.3, plan-etap1 K1; plan-rdzen par. 4.2).

Mapa SMS = 3 wiersze x 6 kolumn sprite'ow 8x16 (18 B: kafel parzysty n -> kafle n, n+1; $FE/$FF = brak, $FF na poczatku
wiersza konczy mape). Pozycja drawable = lewy gorny rog mapy (renderer dodaje y+1: VDP rysuje linie nizej).
Klatka = obraz mapy przyciety do zawartosci (lewa krawedz na bicie 15 slowa), punkt odniesienia = rog mapy,
dane = wiersze p0..p3 = kolor c (1..15), p4 = maska; kolor indeksu 16+c (paleta sprite'ow). Maska = p4 x 5.

Zestawy grafiki (K1): kafle strefy ($00-$7F), tabliczka (zastepuje $00-$7F), wspolne ($80-$BF), klatka Sonica ($B4-$BF),
ikona monitora ($5C-$5F). Gesta tablica bajtow "adres mapy - baza -> frame_id" osobno dla: strefy, tabliczki, ikon
(16 klatek: ICON_BASE + rs_icon_id*2 + (kafel - $5C)/2); Sonic: tablica slow [mapa 0..3][kierunek][klatka 0..41]; rozsypane
pierscienie: wpisy (mapa, klatka Sonica, frame_id).
"""
from __future__ import annotations

import struct
from dataclasses import dataclass, field

import numpy as np

from . import cells
from .model import MapEntry, Model, SONIC_MAP_NAMES
from .planar import pix_to_words, words_to_bytes

N_SONIC = 42
ICON_TILES = range(0x5C, 0x60)
SONIC_TILES = range(0xB4, 0xC0)
VARIANTS = ("exact", "normal", "plausible", "all")


@dataclass
class Frame:
    name: str
    w: int = 0
    h: int = 0
    ox: int = 0
    oy: int = 0
    wpx: int = 0
    flags: int = 0          # b0: klatka Sonica (dane poza Chip)
    data: bytes = b""
    mask: bytes = b""
    group: str = ""
    off: int = 0            # offset danych w puli (Chip albo Sonic)

    @property
    def wp(self) -> int:    # pozycje slowa: (w+1) slow x h wierszy (najgorszy przypadek z dodatkowym slowem przesuniecia)
        return (self.w + 1) * self.h if self.w else 0


# ---------------------------------------------------------------------------------------------------------------
# skladanie obrazu mapy
# ---------------------------------------------------------------------------------------------------------------
def _tile(m: Model, n: int, art_set: int) -> np.ndarray:
    """Kafel 8x8 sprite'u n wg zestawu: 0 strefa, 1 tabliczka, 2 boss, 3 zapas ($00-$7F; $80-$BF wspolne). Brak grafiki zestawu = puste kafle."""
    if n < 0x80:
        art = (m.spr_zone, m.sign_tiles, m.spr_set2, m.spr_set3)[art_set]
        return art[n] if art is not None else np.zeros((8, 8), np.uint8)
    if n < 0xC0:
        return m.spr_common[n - 0x80]
    return np.zeros((8, 8), np.uint8)


def _pair(m: Model, t: int, art_set: int, sonic: np.ndarray | None, icon: np.ndarray | None) -> np.ndarray:
    """Obraz 16x8 sprite'u (kafle t, t+1)."""
    if sonic is not None and t in SONIC_TILES:
        k = (t - 0xB4) // 2
        return sonic[16 * (k // 3):16 * (k // 3) + 16, 8 * (k % 3):8 * (k % 3) + 8]
    if icon is not None and t in ICON_TILES:
        c = (t - 0x5C) // 2
        return icon[:, 8 * c:8 * c + 8]
    return np.vstack([_tile(m, t, art_set), _tile(m, t + 1, art_set)])


def compose_map(m: Model, data: bytes, art_set: int = 0, sonic: np.ndarray | None = None,
                icon: np.ndarray | None = None) -> np.ndarray:
    """Obraz mapy 48x48 (0 = przezroczysty)."""
    img = np.zeros((48, 48), np.uint8)
    for r in range(3):
        if data[6 * r] == 0xFF:
            break
        for c in range(6):
            t = data[6 * r + c]
            if t >= 0xFE:
                continue
            img[16 * r:16 * r + 16, 8 * c:8 * c + 8] = _pair(m, t, art_set, sonic, icon)
    return img


def map_tiles(data: bytes) -> set[int]:
    out = set()
    for r in range(3):
        if data[6 * r] == 0xFF:
            break
        out.update(t for t in data[6 * r:6 * r + 6] if t < 0xFE)
    return out


# ---------------------------------------------------------------------------------------------------------------
# kodowanie klatki
# ---------------------------------------------------------------------------------------------------------------
def mirror_image(img: np.ndarray) -> np.ndarray:
    """Odbicie poziome (blitter nie odbija: konwerter robi osobne klatki)."""
    return img[:, ::-1].copy()


def crop_bbox(img: np.ndarray):
    ys, xs = np.nonzero(img)
    if ys.size == 0:
        return None
    return int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1


def encode_frame(img: np.ndarray, name: str = "", group: str = "", sonic: bool = False, pens: bool = False) -> Frame:
    """Obraz (0 = przezroczysty, 1..15 = kolor) -> Frame. Pusty obraz daje klatke w = h = 0.
    pens=True: obraz niesie gotowe pisaki 1..31 (np. kafle tla z paleta tla 1..15 albo sprite'ow 17..31), bez dodawania 16 (klatki priorytetu lat)."""
    bb = crop_bbox(img)
    f = Frame(name=name, group=group, flags=1 if sonic else 0)
    if bb is None:
        return f
    x0, y0, x1, y1 = bb
    wpx, h = x1 - x0, y1 - y0
    w = (wpx + 15) // 16
    canvas = np.zeros((h, 16 * w), np.uint8)
    canvas[:, :wpx] = img[y0:y1, x0:x1]
    val = canvas.copy() if pens else np.where(canvas != 0, 16 + canvas.astype(np.int32), 0).astype(np.uint8)    # p4 = 1 i p0..p3 = kolor
    f.w, f.h, f.ox, f.oy, f.wpx = w, h, x0, y0, wpx
    f.data = words_to_bytes(pix_to_words(val))
    f.mask = words_to_bytes(pix_to_words(np.where(canvas != 0, 31, 0).astype(np.uint8)))
    return f


def decode_frame(f: Frame) -> np.ndarray:
    """Odwrotnosc encode_frame do kolorow 0..31 (0 = przezroczysty): [h, 16*w] (do testow i refrender)."""
    from .planar import bytes_to_words, words_to_pix
    if not f.w:
        return np.zeros((0, 0), np.uint8)
    return words_to_pix(bytes_to_words(f.data, f.h, f.w))


# ---------------------------------------------------------------------------------------------------------------
# zestaw klatek i tablice wyszukiwania
# ---------------------------------------------------------------------------------------------------------------
# Mapy wykluczone z puli Chip: monitor szmaragdu 01:5F10 (rysowany pojedynczymi sprite'ami 8x16, kind 2). Opcja include_all_maps wlacza go z powrotem.
# (Do E9 byly tu tez platformy JUN / BRI z czasow katalogu tylko-GHZ1: w BRI1, JUN1 i JUN2 byly przez to niewidoczne; dzis katalog jest osobny dla aktu.)
EXCLUDE_GROUPS = {"monitor_emerald"}
# Pojedyncze sprite'y 8x16 (drawable kind 2, art 0): kafle parzyste. 01:4E71/4E82 iskra pierscienia $B2/$5A,
# 01:4EB2 iskra nietykalnosci $94/$96, 01:6B30 pociski obiektu $0D $06/$08, cyfry tabeli wyniku $80+2n.
SPRITE_TILES = [0x06, 0x08, 0x5A, 0x94, 0x96, 0xB2] + [0x80 + 2 * n for n in range(10)]
SIGN_GARBAGE_LIMIT = 8192       # B Chip: ile wolno wydac na klatki obiektow strefy rysowane kaflami tabliczki
SONIC_ALL = tuple(range(N_SONIC))


def sonic_plan(variants: str, hflip: bool = False) -> list[tuple[int, int, tuple[int, ...]]]:
    """Lista (indeks mapy Sonica, kierunek 0 prawo / 1 lewo, klatki) do wygenerowania.
    'exact' (domyslny): mapa 591D (normal) - wszystkie 42 klatki w obu kierunkach; mapy sprezyny tylko tam, gdzie gra je
    wybiera: (5939 upspring_right, prawo, klatka $26) i (594B upspring_left, lewo, klatka $26) - 01:4CAF-4CC8, 01:4C87,
    animacja $13 (01:4C1E); mapa 592B (hflip) nie wystepuje w GHZ1 (wymaga iy_06 b0, naglowek GHZ1 +$21 = 0)."""
    if variants == "exact":
        plan = [(0, 0, SONIC_ALL), (0, 1, SONIC_ALL), (2, 0, (0x26,)), (3, 1, (0x26,))]
        if hflip:                    # naglowek poziomu +$21 b0 (iy_06 b0): mapa 592B w obu kierunkach (zadnemu poziomowi ROM-u nie jest potrzebna)
            plan += [(1, 0, SONIC_ALL), (1, 1, SONIC_ALL)]
        return plan
    if variants == "normal":
        return [(0, 0, SONIC_ALL), (0, 1, SONIC_ALL)]
    if variants == "plausible":
        return [(0, 0, SONIC_ALL), (0, 1, SONIC_ALL), (2, 0, SONIC_ALL), (3, 1, SONIC_ALL)]
    return [(i, d, SONIC_ALL) for i in range(4) for d in (0, 1)]


@dataclass
class FrameSet:
    frames: list[Frame] = field(default_factory=lambda: [Frame("NONE")])     # id 0 = brak
    lut: dict[str, dict[int, int]] = field(default_factory=lambda: {"zone": {}, "sign": {}, "boss": {}, "spare": {}})
    spr: dict[int, dict[int, int]] = field(default_factory=lambda: {0: {}, 1: {}, 2: {}, 3: {}})   # kind 2: [zestaw][kafel] -> id
    icon_base: int = 0                                                       # id ikony 0 kafla $5C; +icon*2 + (kafel-$5C)/2
    sonic_lut: np.ndarray = None                                             # [4,2,42] uint16
    sonic_maps: list[int] = field(default_factory=list)                      # 4 adresy (0 = brak)
    thrown: list[tuple[int, int, int]] = field(default_factory=list)         # (adres mapy, klatka Sonica, id)
    names: dict[str, int] = field(default_factory=dict)                      # nazwa -> id (takze po deduplikacji)
    sign_garbage: tuple[int, int, bool] = (0, 0, False)                      # (klatek, bajtow Chip, zlozone?)
    pair: dict[int, dict[int, int]] = field(default_factory=lambda: {0: {}, 1: {}, 2: {}, 3: {}})   # E7: [zestaw][t1] -> klatka 16x16 pary sprite'ow (t1 w x, t1 + 2 w x + 8)
    patch_prio: dict[tuple, int] = field(default_factory=dict)               # klucz lata (4 kafle + 4 atrybuty) -> klatka BOB-a priorytetu
    n_object_frames: int = 0                                                 # liczba klatek (z klatka 0) przed klatkami Sonica
    _dedupe: dict[bytes, int] = field(default_factory=dict)

    @staticmethod
    def _key(f: Frame) -> bytes:
        return struct.pack(">6H", f.w, f.h, f.ox & 0xFFFF, f.oy & 0xFFFF, f.wpx, f.flags) + f.data

    def add(self, img: np.ndarray, name: str = "", group: str = "", sonic: bool = False, dedupe: bool = True, pens: bool = False) -> int:
        f = encode_frame(img, name, group, sonic, pens)
        key = None
        if dedupe and f.w:
            key = self._key(f)
            if key in self._dedupe:
                fid = self._dedupe[key]
                if name:
                    self.names[name] = fid            # stala FRAME_<nazwa> takze dla zdeduplikowanej mapy
                return fid
        self.frames.append(f)
        fid = len(self.frames) - 1
        if key is not None:
            self._dedupe[key] = fid
        if name:
            self.names[name] = fid
        return fid

    # --- pule danych: Chip (dane + maska) i Sonic (same dane); +2 B zapasu na koncu (blit z modulo -2 czyta slowo za maska) ---
    def pools(self) -> tuple[bytes, bytes]:
        chip, son = bytearray(), bytearray()
        for f in self.frames:
            if not f.w:
                f.off = 0
            elif f.flags & 1:
                f.off = len(son)
                son += f.data
            else:
                f.off = len(chip)
                chip += f.data + f.mask
        return bytes(chip) + b"\0\0", bytes(son) + b"\0\0"

    def stats(self) -> dict[str, int]:
        """Maksima do assets.i: Sonic (w slowach, h wierszy, bajty danych) i pozostale klatki BOB."""
        out = {}
        for tag, sel in (("SONIC", lambda f: f.flags & 1), ("BOB", lambda f: not f.flags & 1)):
            fr = [f for f in self.frames[1:] if f.w and sel(f)]
            out[tag + "_MAX_W"] = max((f.w for f in fr), default=0)
            out[tag + "_MAX_H"] = max((f.h for f in fr), default=0)
            out[tag + "_MAX_DATA"] = max((len(f.data) for f in fr), default=0)
        out["SONIC_SLOT_DATA"] = out["SONIC_MAX_DATA"] + 2          # gniazdo Chip: dane + 2 B zapasu
        out["SONIC_SLOT_BYTES"] = 2 * out["SONIC_MAX_DATA"] + 2     # gniazdo Chip: dane + maska x5 + 2 B zapasu
        return out

    def table_bin(self) -> bytes:
        """16 B/klatke: w, h, ox, oy, wpx, flags (word), data (long)."""
        return b"".join(struct.pack(">HHhhHHI", f.w, f.h, f.ox, f.oy, f.wpx, f.flags, f.off) for f in self.frames)

    def lut_bin(self, kind: str) -> tuple[bytes, int, int]:
        """Gesta tablica bajtow adres - baza -> id (kind: zone/sign). Zwraca (dane, baza, dlugosc)."""
        d = self.lut[kind]
        if not d:
            return b"\0\0", 0, 0
        base = min(d)
        ln = max(d) - base + 1
        arr = bytearray(ln + (ln & 1))
        for a, i in d.items():
            assert i <= 255, "frame_id > 255 w tablicy bajtow (%s)" % kind
            arr[a - base] = i
        return bytes(arr), base, ln

    def spr_bin(self) -> bytes:
        """Tablica pojedynczych sprite'ow 8x16: 2 x 256 B (zestaw 0 = strefa, zestaw 1 = tabliczka), indeks = numer kafla."""
        arr = bytearray(512)
        for st in (0, 1):
            for t, i in self.spr[st].items():
                assert i <= 255
                arr[256 * st + t] = i
        return bytes(arr)

    def pair_bin(self) -> bytes:
        """Tablica par sprite'ow: 4 x 256 B (zestaw 0-3), indeks = kafel t1, wartosc = klatka 16x16 (0 = brak)."""
        arr = bytearray(1024)
        for st in range(4):
            for t, i in self.pair[st].items():
                assert i <= 255
                arr[256 * st + t] = i
        return bytes(arr)

    def sonic_lut_bin(self) -> bytes:
        return struct.pack(">%dH" % self.sonic_lut.size, *self.sonic_lut.reshape(-1).tolist())

    def sonic_maps_bin(self) -> bytes:
        return struct.pack(">4H", *self.sonic_maps)

    def thrown_bin(self) -> bytes:
        return b"".join(struct.pack(">HHH", *t) for t in self.thrown) or b"\0\0"


def _group_name(e: MapEntry) -> str:
    return e.group.upper()


SET_KINDS = ("zone", "sign", "boss", "spare")          # nazwy tablic fs.lut wg numeru zestawu kafli sprite'ow (0..3)


def build_frames(m: Model, variants: str = "exact", include_all_maps: bool = False) -> FrameSet:
    """Buduje wszystkie klatki. variants: patrz sonic_plan ('exact' domyslnie; 'normal', 'plausible', 'all' jako opcje).

    Kolejnosc id (kontrakt docs/pelna-gra.md par. 1.2: id klatek obiektow <= 255, klatki Sonica PO nich): 0 = brak, mapy katalogu poziomu
    (kolejnosc katalogu), pojedyncze sprite'y, ikony monitorow, rozsypane pierscienie, klatki "smieci" obiektow strefy rysowanych kaflami
    tabliczki (tylko w akcie z tabliczka), na koncu klatki Sonica. Wpis katalogu o zestawie 0..3 trafia do tablicy fs.lut[SET_KINDS[zestaw]];
    mapa bez kafli $00-$7F (same wspolne $80+) jest identyczna w kazdym zestawie, wiec dostaje wpis we wszystkich (jedna klatka)."""
    assert variants in VARIANTS
    fs = FrameSet()
    fs.sonic_lut = np.zeros((4, 2, N_SONIC), np.uint16)
    counters: dict[str, int] = {}
    sonic_maps = m.sonic_map_addrs()
    fs.sonic_maps = list(sonic_maps)
    thrown_addrs = {a for a, _ in m.thrown}
    skip = set() if include_all_maps else EXCLUDE_GROUPS
    present = {e.art_set for e in m.catalog}
    # --- klatki map katalogu (zestawy: strefa / tabliczka / boss / zapas) ---
    # Kolejnosc: najpierw wpisy "legacy" (katalog GHZ1 z 0.1, zone != "ALL"), potem pojedyncze sprite'y, ikony, rozsypane pierscienie i
    # "smieci" tabliczki, NA KONCU wpisy dopisane przez obj_catalog (zone == "ALL"): dzieki temu klatki z 0.1 maja te same id i dane Chip
    # (bobdata nowego GHZ1 = bobdata 0.1 + dopisane klatki), a nowe tylko je poszerzaja.
    garbage = []                                   # obiekty strefy rysowane kaflami tabliczki (po 01:5F2D): (wpis, nazwa, z_dopisanych)

    def add_catalog(entries: list, extra: bool) -> None:
        for e in entries:
            g = e.group
            if g.startswith("sonic_") or e.addr in thrown_addrs or g in skip:
                continue
            tiles = map_tiles(e.data)
            low = any(t < 0x80 for t in tiles)
            name = "%s_%d" % (_group_name(e), counters.get(g, 0))
            counters[g] = counters.get(g, 0) + 1
            for s, kind in enumerate(SET_KINDS):
                if e.art_set != s and (low or s not in present):
                    continue
                if s in (2, 3) and e.art_set != s:        # zestawy boss / zapas: tylko mapy, ktore w nich sa rysowane
                    continue
                fs.lut[kind][e.addr] = fs.add(compose_map(m, e.data, s), name, _group_name(e))
            if e.art_set == 0 and low:
                garbage.append((e, name, extra))

    ext_entries = [e for e in m.catalog if e.zone == "ALL"]
    add_catalog([e for e in m.catalog if e.zone != "ALL"], False)
    # --- pojedyncze sprite'y 8x16 (kind 2) ---
    for st in (0, 1):
        for t in SPRITE_TILES:
            # zestaw 1 (tabliczka): po load_art kafle $00-$7F to grafika tabliczki, wiec sprite'y $06/$08/$5A (pociski, iskra
            # pierscienia) pokazuja kafle tabliczki (01:5F2D) - klatki powstaja jak dla zestawu 0 (WP-P8b2 review)
            img = _pair(m, t, st, None, None)
            if img.any():
                fs.spr[st][t] = fs.add(img, "SPR_%02X" % t if st == 0 else "", "SPRITE")
    # ikony monitorow: 8 ikon x 2 kafle ($5C lewy, $5E prawy), kolejne id (bez deduplikacji): ICON_BASE + ikona*2 + (kafel-$5C)/2
    first = None
    for i in range(m.mon_icons.shape[0]):
        for c in range(2):
            fid = fs.add(m.mon_icons[i][:, 8 * c:8 * c + 8], "ICON_%d_%d" % (i, c), "ICON", dedupe=False)
            first = fid if first is None else first
    fs.icon_base = first
    # --- rozsypane pierscienie: pary (mapa, klatka Sonica), grafika wg kierunku z modelu (gra: LEWA, 01:4E48) ---
    by_addr = {e.addr: e for e in m.catalog}
    for i, (addr, sf) in enumerate(m.thrown):
        e = by_addr[addr]
        fid = fs.add(compose_map(m, e.data, 0, sonic=(m.sonic_l if m.thrown_dir[i] else m.sonic_r)[sf]), "THROWN_%d" % i, "THROWN")
        fs.thrown.append((addr, sf, fid))
    # --- obiekty strefy po wczytaniu grafiki tabliczki: skladamy wiernie, jesli koszt Chip <= SIGN_GARBAGE_LIMIT; tylko w akcie z tabliczka ---
    # (koszt liczony lacznie dla wpisow legacy i dopisanych, ale dopisane klatki "smieci" dochodza dopiero po dopisanych mapach)
    # kandydaci wsrod dopisanych map: nazwy jak dla add_catalog (licznik grup), wiec nazwy "smieci" liczymy po ich dodaniu - tu tylko klucze kosztu
    cand_ext = [(e, "", True) for e in ext_entries
                if e.art_set == 0 and not e.group.startswith("sonic_") and e.addr not in thrown_addrs and e.group not in skip
                and any(t < 0x80 for t in map_tiles(e.data))]
    garbage_all = (garbage + cand_ext) if 1 in present else []
    new_keys, cost = set(), 0
    for e, nm, extra in garbage_all:
        f = encode_frame(compose_map(m, e.data, 1))
        k = FrameSet._key(f)
        if f.w and k not in fs._dedupe and k not in new_keys:
            new_keys.add(k)
            cost += len(f.data) * 2
    ok = cost <= SIGN_GARBAGE_LIMIT
    if ok:
        for e, nm, extra in garbage_all:
            if not extra:
                fs.lut["sign"][e.addr] = fs.add(compose_map(m, e.data, 1), nm + "_SIGN", "SIGNSET")
    n_before = len(garbage)
    add_catalog(ext_entries, True)                 # nowe mapy obiektow (bossy, zwierzeta, bomby, ...) po wszystkim, co bylo w 0.1
    if ok and 1 in present:
        for e, nm, extra in garbage[n_before:]:
            fs.lut["sign"][e.addr] = fs.add(compose_map(m, e.data, 1), nm + "_SIGN", "SIGNSET")
    fs.sign_garbage = (len(new_keys), cost, ok)
    # --- pojedyncze sprite'y obiektow bez map 18 B (obj_catalog.TILE_SPECS): kafle per zestaw, jak SPRITE_TILES ---
    for sk, tl in sorted((m.meta.get("obj_catalog", {}).get("tiles") or {}).items()):
        st = int(sk)
        for t in tl:
            if t in fs.spr[st]:
                continue
            img = _pair(m, t, st, None, None)
            if img.any():
                fs.spr[st][t] = fs.add(img, "SPR_%02X_S%d" % (t, st), "SPRITE")
    # --- E7: pary sprite'ow 8x16 (kafle t1 i t1 + 2 obok siebie, ten y) scalane przez glue.s w jedna klatke 16x16 (limit 24 BOB-ow; zappery SKY3, linia wody LAB) ---
    for sk, tl in sorted((m.meta.get("obj_catalog", {}).get("pairs") or {}).items()):
        st = int(sk)
        for t in tl:
            img = np.hstack([_pair(m, t, st, None, None), _pair(m, t + 2, st, None, None)])
            if img.any():
                fs.pair[st][t] = fs.add(img, "PAIR_%02X_S%d" % (t, st), "PAIR")
    # --- lata tla z priorytetem (kapsula, szyba SKY3): BOB z pikselami priorytetowymi rysowany NAD wszystkim (glue.s, tablica gl_pp) ---
    for q in (m.meta.get("obj_catalog") or {}).get("patch_quads", []):
        key = tuple(q)
        img, prio = cells.quad_pens(m, key)
        if prio.any() and key not in fs.patch_prio:
            fs.patch_prio[key] = fs.add(np.where(prio, img, 0).astype(np.uint8), "PATCHPRIO_%d" % len(fs.patch_prio), "PATCHPRIO", pens=True)
    fs.n_object_frames = len(fs.frames)            # id klatek obiektow < n_object_frames; dalej tylko klatki Sonica
    # --- klatki Sonica (dane w rezydentnym sonic.bin, id po klatkach obiektow) ---
    hflip = bool(m.level_flags[1] & 1)
    for mi, d, frames in sonic_plan(variants, hflip):
        addr = sonic_maps[mi]
        if not addr:
            continue
        data = by_addr[addr].data
        art = m.sonic_l if d else m.sonic_r
        for f in frames:
            img = compose_map(m, data, 0, sonic=art[f])
            if not img.any():
                continue
            fs.sonic_lut[mi, d, f] = fs.add(img, "", "SONIC_" + SONIC_MAP_NAMES[mi].upper(), sonic=True)
    return fs


# ---------------------------------------------------------------------------------------------------------------
# raport rozmiarow i wp
# ---------------------------------------------------------------------------------------------------------------
def report(fs: FrameSet) -> str:
    chip, son = fs.pools()
    rows: dict[str, list[int]] = {}
    for f in fs.frames[1:]:
        if not f.w:
            continue
        r = rows.setdefault(f.group, [0, 0, 0, 0, 0])
        size = len(f.data) if f.flags & 1 else len(f.data) + len(f.mask)
        r[0] += 1
        r[1] += size
        r[2] += f.wp
        r[3] = max(r[3], f.wp)
        r[4] += f.w * f.h
    lines = ["| grupa | klatek | bajty | wp suma | wp max | wp bez dod. slowa suma |", "| --- | ---: | ---: | ---: | ---: | ---: |"]
    for g, r in sorted(rows.items()):
        lines.append("| %s | %d | %d | %d | %d | %d |" % (g, r[0], r[1], r[2], r[3], r[4]))
    n_ns = sum(1 for f in fs.frames[1:] if f.w and not f.flags & 1)
    lines.append("")
    lines.append("Pula Chip (dane + maska x5): %d B = %.1f KiB (%d klatek); klatki Sonica (same dane, pamiec ogolna): %d B = %.1f KiB"
                 % (len(chip), len(chip) / 1024, n_ns, len(son), len(son) / 1024))
    lines.append("Tablica klatek: %d x 16 B = %d B; id max %d." % (len(fs.frames), 16 * len(fs.frames), len(fs.frames) - 1))
    return "\n".join(lines)
