"""Zapis i odczyt klasycznych ikon Amigi (.info, DiskObject WB 1.x-3.x) dla pakietu WHDLoad (issue #35, etap W2).

Biblioteka + CLI:
    python tools/whd_icon.py --preview KATALOG     # renderuje wszystkie ikony pakietu do PNG (tylko biblioteka standardowa)
    python tools/whd_icon.py --write KATALOG       # zapisuje trzy pliki .info (diagnostyka)

Format pliku .info (wszystko big-endian), kolejnosc elementow:
    DiskObject (78 B): do_Magic $E310, do_Version 1, do_Gadget (struct Gadget, 44 B), do_Type, pad, do_DefaultTool (wskaznik),
        do_ToolTypes (wskaznik), do_CurrentX/Y (LONG), do_DrawerData (wskaznik), do_ToolWindow, do_StackSize (LONG)
    DrawerData (56 B: NewWindow 48 B + dd_CurrentX/Y)       - tylko gdy do_DrawerData != 0 (ikona szuflady)
    Image 1 (naglowek 20 B + dane planarne)                 - GadgetRender (obraz normalny)
    Image 2                                                 - SelectRender (obraz wybrany), gdy niezerowy
    DefaultTool: ULONG dlugosc (z NUL), tekst               - gdy do_DefaultTool != 0
    ToolTypes: ULONG (liczba*4+4), potem dla kazdego ULONG dlugosc (z NUL) + tekst - gdy do_ToolTypes != 0
Wskazniki w pliku to tylko znaczniki "niezerowe" (zapisujemy 1); wlasciwe adresy tworzy icon.library przy wczytaniu.
Obrazy: glebokosc 2 (4 kolory palety Workbench 2.x/3.x: 0 szary, 1 czarny, 2 bialy, 3 niebieski), plaszczyzny po kolei,
kazdy wiersz dopelniony do pelnego slowa; PlanePick 3, PlaneOnOff 0. Fakty o strukturach z workbench.i i intuition.i (NDK).

Grafika: tools/whd_icons.txt (oryginalna, patrz nagluwek tamtego pliku).
"""
from __future__ import annotations

import argparse
import struct
import sys
import zlib
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ART_FILE = ROOT / "tools" / "whd_icons.txt"

WB_DISKMAGIC = 0xE310
WB_DISKVERSION = 1
WBDISK, WBDRAWER, WBTOOL, WBPROJECT = 1, 2, 3, 4
NO_ICON_POSITION = 0x80000000
# Gadget: GFLG_GADGIMAGE (4) | GFLG_GADGHIMAGE (2) = obraz + podmiana obrazu przy zaznaczeniu
GFLG_GADGIMAGE, GFLG_GADGHIMAGE = 0x0004, 0x0002
GACT_RELVERIFY, GACT_IMMEDIATE = 0x0001, 0x0002
GTYP_BOOLGADGET = 0x0001
# okno szuflady (NewWindow): rozmiar, flagi WFLG_SIZEGADGET|DRAGBAR|DEPTHGADGET|CLOSEGADGET|SIMPLE_REFRESH? (jak typowe szuflady)
WFLG_DRAWER = 0x0001 | 0x0002 | 0x0004 | 0x0008 | 0x0040 | 0x0200   # size, drag, depth, close, simple refresh, report mouse
IDCMP_DRAWER = 0x00000002 | 0x00000008 | 0x00000010 | 0x00000100 | 0x00000200   # NEWSIZE|MOUSEBUTTONS|MOUSEMOVE|MENUPICK|CLOSEWINDOW
WBENCHSCREEN = 1
DISKOBJECT_SIZE = 78
GADGET_SIZE = 44
DRAWERDATA_SIZE = 56
IMAGE_HDR = 20
PALETTE = ((0xAA, 0xAA, 0xAA), (0x00, 0x00, 0x00), (0xFF, 0xFF, 0xFF), (0x66, 0x88, 0xBB))   # szary, czarny, bialy, niebieski WB
CHARS = ".#ob"


@dataclass
class Bitmap:
    """Obraz 2-bitowy: pixels[y][x] w 0..3."""
    width: int
    height: int
    pixels: list = field(repr=False)

    def planar(self) -> bytes:
        """Dane planarne: plaszczyzna 0, potem 1; wiersz = ((w+15)//16) slow."""
        words = (self.width + 15) // 16
        out = bytearray()
        for plane in range(2):
            for y in range(self.height):
                row = self.pixels[y]
                for wi in range(words):
                    v = 0
                    for b in range(16):
                        x = wi * 16 + b
                        bit = (row[x] >> plane) & 1 if x < self.width else 0
                        v = (v << 1) | bit
                    out += struct.pack(">H", v)
        return bytes(out)

    @staticmethod
    def from_planar(width: int, height: int, data: bytes) -> "Bitmap":
        words = (width + 15) // 16
        px = [[0] * width for _ in range(height)]
        for plane in range(2):
            for y in range(height):
                for wi in range(words):
                    off = (plane * height + y) * words * 2 + wi * 2
                    v = struct.unpack_from(">H", data, off)[0]
                    for b in range(16):
                        x = wi * 16 + b
                        if x < width:
                            px[y][x] |= ((v >> (15 - b)) & 1) << plane
        return Bitmap(width, height, px)

    def remapped(self, table) -> "Bitmap":
        return Bitmap(self.width, self.height, [[table[p] for p in row] for row in self.pixels])


@dataclass
class Icon:
    type: int
    image: Bitmap
    selected: Bitmap | None = None
    default_tool: str | None = None
    tooltypes: list = field(default_factory=list)
    stack: int = 0
    drawer_window: tuple | None = None        # (left, top, width, height) okna szuflady; tylko dla WBDRAWER
    pos: tuple = (NO_ICON_POSITION, NO_ICON_POSITION)


def _image(bm: Bitmap) -> bytes:
    """Struct Image (20 B) + dane: LeftEdge, TopEdge, Width, Height, Depth, ImageData(znacznik), PlanePick, PlaneOnOff, NextImage."""
    return struct.pack(">hhhhhIBBI", 0, 0, bm.width, bm.height, 2, 1, 3, 0, 0) + bm.planar()


def write_icon(ic: Icon) -> bytes:
    """Serializuje ikone do bajtow pliku .info."""
    w, h = ic.image.width, ic.image.height
    flags = GFLG_GADGIMAGE | (GFLG_GADGHIMAGE if ic.selected else 0)
    gadget = struct.pack(">IhhhhHHHIIIIIHI", 0, 0, 0, w, h, flags, GACT_RELVERIFY | GACT_IMMEDIATE, GTYP_BOOLGADGET,
                         1, 1 if ic.selected else 0, 0, 0, 0, 0, 0)
    assert len(gadget) == GADGET_SIZE
    head = struct.pack(">HH", WB_DISKMAGIC, WB_DISKVERSION) + gadget
    head += struct.pack(">BBIIiiIIi", ic.type, 0, 1 if ic.default_tool is not None else 0, 1 if ic.tooltypes else 0,
                        ic.pos[0] - (1 << 32) if ic.pos[0] >= 1 << 31 else ic.pos[0],
                        ic.pos[1] - (1 << 32) if ic.pos[1] >= 1 << 31 else ic.pos[1],
                        1 if ic.drawer_window else 0, 0, ic.stack)
    assert len(head) == DISKOBJECT_SIZE, len(head)
    out = bytearray(head)
    if ic.drawer_window:
        left, top, ww, wh = ic.drawer_window
        # NewWindow: Left, Top, Width, Height, DetailPen, BlockPen, IDCMP, Flags, FirstGadget, CheckMark, Title, Screen, BitMap,
        # MinW, MinH, MaxW, MaxH, Type;  potem dd_CurrentX/Y (poczatek widoku)
        out += struct.pack(">hhhhbbIIIIIIIHHHHH", left, top, ww, wh, -1, -1, IDCMP_DRAWER, WFLG_DRAWER, 0, 0, 0, 0, 0,
                           90, 40, 0xFFFF, 0xFFFF, WBENCHSCREEN)
        out += struct.pack(">ii", 0, 0)
    out += _image(ic.image)
    if ic.selected:
        out += _image(ic.selected)
    if ic.default_tool is not None:
        s = ic.default_tool.encode("ascii") + b"\0"
        out += struct.pack(">I", len(s)) + s
    if ic.tooltypes:
        out += struct.pack(">I", (len(ic.tooltypes) + 1) * 4)
        for t in ic.tooltypes:
            s = t.encode("ascii") + b"\0"
            out += struct.pack(">I", len(s)) + s
    return bytes(out)


def read_icon(data: bytes) -> Icon:
    """Parsuje plik .info (waliduje magic, wersje, rozmiary i brak nadmiarowych bajtow); ValueError przy bledzie."""
    try:
        return _read_icon(data)
    except (IndexError, struct.error, UnicodeDecodeError) as e:      # plik ucity lub zepsuty
        raise ValueError("uszkodzony plik .info: %s" % e) from e


def _read_icon(data: bytes) -> Icon:
    if len(data) < DISKOBJECT_SIZE:
        raise ValueError("plik krotszy niz DiskObject")
    magic, ver = struct.unpack_from(">HH", data, 0)
    if magic != WB_DISKMAGIC or ver != WB_DISKVERSION:
        raise ValueError("zly magic/wersja: $%04X/%d" % (magic, ver))
    (_nxt, _le, _te, gw, gh, gflags, _act, gtype, grender, gselect, _gtext, _mx, _spec, gid, _ud) = struct.unpack_from(
        ">IhhhhHHHIIIIIHI", data, 4)
    typ, _pad, deftool, ttypes, cx, cy, drawer, toolwin, stack = struct.unpack_from(">BBIIiiIIi", data, 4 + GADGET_SIZE)
    if _pad or toolwin or gtype != GTYP_BOOLGADGET or not grender:
        raise ValueError("niespojny naglowek (pad/ToolWindow/GadgetType/GadgetRender)")
    if bool(gselect) != bool(gflags & GFLG_GADGHIMAGE) or not gflags & GFLG_GADGIMAGE:
        raise ValueError("flagi gadzetu niezgodne z obrazami: $%04X" % gflags)
    pos = DISKOBJECT_SIZE
    win = None
    if drawer:
        (left, top, ww, wh, _dp, _bp, _idcmp, _wf, *_rest) = struct.unpack_from(">hhhhbbIIIIIIIHHHHH", data, pos)
        pos += 48 + 8
        win = (left, top, ww, wh)
    elif typ == WBDRAWER:
        raise ValueError("szuflada bez DrawerData")

    def image(p: int):
        le, te, w, h, depth, imgdata, ppick, ponoff, nxt = struct.unpack_from(">hhhhhIBBI", data, p)
        if (le, te, depth, ppick, ponoff, nxt) != (0, 0, 2, 3, 0, 0) or not imgdata:
            raise ValueError("nietypowy naglowek Image")
        size = (depth * h * ((w + 15) // 16)) * 2
        return Bitmap.from_planar(w, h, data[p + IMAGE_HDR:p + IMAGE_HDR + size]), p + IMAGE_HDR + size
    img, pos = image(pos)
    if (img.width, img.height) != (gw, gh):
        raise ValueError("rozmiar gadzetu != rozmiar obrazu")
    sel = None
    if gselect:
        sel, pos = image(pos)
    tool = None
    if deftool:
        (n,) = struct.unpack_from(">I", data, pos)
        tool = data[pos + 4:pos + 4 + n - 1].decode("ascii")
        if data[pos + 3 + n] != 0:
            raise ValueError("DefaultTool bez NUL")
        pos += 4 + n
    tts = []
    if ttypes:
        (tsize,) = struct.unpack_from(">I", data, pos)
        pos += 4
        for _ in range(tsize // 4 - 1):
            (n,) = struct.unpack_from(">I", data, pos)
            if data[pos + 3 + n] != 0:
                raise ValueError("ToolType bez NUL")
            tts.append(data[pos + 4:pos + 4 + n - 1].decode("ascii"))
            pos += 4 + n
    if pos != len(data):
        raise ValueError("%d nadmiarowych bajtow na koncu pliku" % (len(data) - pos))
    return Icon(typ, img, sel, tool, tts, stack, win, (cx & 0xFFFFFFFF, cy & 0xFFFFFFFF))


# ---------------------------------------------------------------- grafika z tekstu ----

def load_art(path: Path = ART_FILE) -> dict:
    """Czyta whd_icons.txt: slownik nazwa -> Bitmap (bloki '@Nazwa' i opcjonalne '@Nazwa.sel')."""
    art: dict = {}
    name = None
    rows: list = []

    def flush():
        if name and rows:
            wd = {len(r) for r in rows}
            if len(wd) != 1:
                raise ValueError("%s: wiersze o roznej dlugosci" % name)
            art[name] = Bitmap(wd.pop(), len(rows), [[CHARS.index(c) for c in r] for r in rows])
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("#"):
            continue
        if line.startswith("@"):
            flush()
            name, rows = line[1:].strip(), []
        elif line.strip() == "":
            flush()
            name, rows = None, []
        elif name:
            rows.append(line.strip())
    flush()
    return art


def _selected(art: dict, name: str) -> Bitmap:
    """Obraz wybrany: jawny blok '@Nazwa.sel' albo odwrocenie kolorow (szary <-> niebieski)."""
    return art.get(name + ".sel") or art[name].remapped((3, 1, 2, 0))


def build_icons(art: dict | None = None, tool: str = "WHDLoad") -> dict:
    """Trzy ikony pakietu: nazwa pliku (wzgledna w archiwum) -> Icon."""
    art = art or load_art()
    return {
        "SonicAmi500.info": Icon(WBDRAWER, art["Drawer"], _selected(art, "Drawer"), drawer_window=(60, 50, 320, 120)),
        "SonicAmi500/SonicAmi500.info": Icon(WBPROJECT, art["Project"], _selected(art, "Project"), default_tool=tool,
                                              tooltypes=["SLAVE=SonicAmi500.Slave", "PRELOAD"], stack=4096),
        "SonicAmi500/ReadMe.info": Icon(WBPROJECT, art["ReadMe"], _selected(art, "ReadMe"),
                                         default_tool="SYS:Utilities/MultiView", stack=4096),
    }


def icon_bytes(tool: str = "WHDLoad") -> dict:
    """Nazwa -> bajty pliku .info (dla kroku 75)."""
    return {k: write_icon(v) for k, v in build_icons(tool=tool).items()}


# ---------------------------------------------------------------- podglad PNG ----

def png(width: int, height: int, rgb_rows: list) -> bytes:
    """Minimalny koder PNG RGB 8-bit (zlib + struct)."""
    raw = b"".join(b"\0" + bytes(r) for r in rgb_rows)

    def chunk(t: bytes, d: bytes) -> bytes:
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def preview(icons: dict, scale_x: int = 6, scale_y: int = 6) -> bytes:
    """Arkusz: dla kazdej ikony obraz normalny i wybrany obok siebie, powiekszone."""
    pad = 8
    cells = []
    for ic in icons.values():
        cells.append(ic.image)
        cells.append(ic.selected or ic.image)
    cw = max(b.width for b in cells) * scale_x
    ch = max(b.height for b in cells) * scale_y
    cols, rows = 2, len(icons)
    wpx, hpx = pad + cols * (cw + pad), pad + rows * (ch + pad)
    bg = (0x55, 0x55, 0x55)
    canvas = [[bg] * wpx for _ in range(hpx)]
    for i, bm in enumerate(cells):
        ox = pad + (i % cols) * (cw + pad) + (cw - bm.width * scale_x) // 2
        oy = pad + (i // cols) * (ch + pad) + (ch - bm.height * scale_y) // 2
        for y in range(bm.height):
            for x in range(bm.width):
                col = PALETTE[bm.pixels[y][x]]
                for dy in range(scale_y):
                    row = canvas[oy + y * scale_y + dy]
                    for dx in range(scale_x):
                        row[ox + x * scale_x + dx] = col
    return png(wpx, hpx, [[c for px in r for c in px] for r in canvas])


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--preview", metavar="KATALOG", help="zapisz podglad PNG wszystkich ikon (i zwaliduj odczytem)")
    ap.add_argument("--write", metavar="KATALOG", help="zapisz pliki .info")
    a = ap.parse_args(argv)
    icons = build_icons()
    for name, ic in icons.items():
        back = read_icon(write_icon(ic))
        assert back == ic, name
    if a.write:
        for name, data in icon_bytes().items():
            p = Path(a.write) / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_bytes(data)
            print("%s: %d B" % (p, len(data)))
    if a.preview:
        out = Path(a.preview)
        out.mkdir(parents=True, exist_ok=True)
        # hi-res PAL ma wysokie piksele: powiekszenie 6x7 imituje proporcje, 6x6 pokazuje surowa siatke
        (out / "icons.png").write_bytes(preview(icons, 6, 6))
        (out / "icons_wb.png").write_bytes(preview(icons, 4, 6))
        print("podglad: %s" % out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
