"""Minimalna obsluga archiwow LHA w czystym Pythonie (bez zewnetrznego lha.exe).

Zakres:
  * czytanie: naglowki poziomu 0, 1 i 2; metody -lh0- (przechowanie), -lh5-, -lh6-, -lh7-, -lhd- (katalog);
    wystarcza do pakietow WHDLoad DEV (-lh6-) i NDK 3.2 z Aminetu (-lh0-, -lh5-, naglowki poziomu 1);
  * pisanie: archiwum jak z `lha c -2 -o5` (LhA for UNIX): naglowek poziomu 2, metoda -lh5- (albo -lh0-, gdy kompresja
    nie oplaca sie), rozszerzenia 0x00 (CRC naglowka), 0x01 (nazwa), 0x02 (katalog), 0x50 (prawa Unix), 0x51 (gid/uid).
    Archiwum rozpakowuje sie `lha x` na Amidze (format identyczny z tym z LhA for UNIX, poza strumieniem skompresowanym:
    ten koder jest wlasny, wiec bajty strumienia moga sie roznic od lha.exe, a po rozpakowaniu dane sa identyczne).

Format skompresowanego strumienia -lh5- (jak w ar002 / lhasa): bloki, a w bloku: licznik symboli (16 bit), tablica
dlugosci kodow pomocniczych (NT=19), tablica dlugosci kodow znakow/dlugosci dopasowan (NC=510), tablica kodow
odleglosci (NP=14), potem symbole. Znak < 256 = bajt; znak 256+n = dopasowanie dlugosci n+3 (3..256); odleglosc
kodowana klasa (liczba bitow) i bitami nizszymi.
"""
from __future__ import annotations

import heapq
import struct
from pathlib import Path

NC = 510          # liczba znakow: 256 bajtow + 254 dlugosci dopasowan (3..256)
NT = 19           # znaki kodu pomocniczego (kodowanie tablicy NC)
TBIT = 5
CBIT = 9
THRESHOLD = 3
MAXMATCH = 256
# metoda -> (dicbit, NP, PBIT)
METHODS = {b"-lh5-": (13, 14, 4), b"-lh6-": (15, 16, 5), b"-lh7-": (16, 17, 5)}


class LhaError(Exception):
    """Blad formatu lub danych archiwum LHA."""


def crc16(data: bytes, crc: int = 0) -> int:
    """CRC-16/ARC (wielomian 0xA001 odbity, start 0) - CRC pliku i naglowka w LHA."""
    return _crc16(data, crc)


def _make_crc_table() -> list[int]:
    t = []
    for i in range(256):
        c = i
        for _ in range(8):
            c = (c >> 1) ^ 0xA001 if c & 1 else c >> 1
        t.append(c)
    return t


_CRC_TAB = _make_crc_table()


def _crc16(data: bytes, crc: int = 0) -> int:
    tab = _CRC_TAB
    for b in data:
        crc = (crc >> 8) ^ tab[(crc ^ b) & 0xFF]
    return crc


# --------------------------------------------------------------------------------------------- dekoder

class _Bits:
    """Czytnik bitow MSB-first z podgladem 16 bitow."""

    def __init__(self, data: bytes) -> None:
        self.d = data
        self.pos = 0          # pozycja w bitach

    def peek16(self) -> int:
        p = self.pos >> 3
        chunk = self.d[p:p + 3]
        chunk += b"\0" * (3 - len(chunk))
        v = (chunk[0] << 16) | (chunk[1] << 8) | chunk[2]
        return (v >> (8 - (self.pos & 7))) & 0xFFFF

    def get(self, n: int) -> int:
        if n == 0:
            return 0
        v = self.peek16() >> (16 - n)
        self.pos += n
        return v


def _canon(lens: list[int]):
    """Tablice dekodowania kanonicznego: (limit[L], base[L], symbole posortowane) dla L=1..16."""
    cnt = [0] * 18
    for l in lens:
        cnt[l] += 1
    cnt[0] = 0
    syms = sorted((i for i, l in enumerate(lens) if l), key=lambda i: (lens[i], i))
    first = [0] * 18      # pierwszy kod danej dlugosci
    index = [0] * 18      # indeks pierwszego symbolu danej dlugosci w syms
    code = 0
    idx = 0
    for l in range(1, 17):
        code = (code + cnt[l - 1]) << 1 if l > 1 else 0
        first[l] = code
        index[l] = idx
        idx += cnt[l]
    return cnt, first, index, syms


def _decode_sym(br: _Bits, tab) -> int:
    cnt, first, index, syms = tab
    v = br.peek16()
    for l in range(1, 17):
        code = v >> (16 - l)
        off = code - first[l]
        if 0 <= off < cnt[l]:
            br.pos += l
            return syms[index[l] + off]
    raise LhaError("nieprawidlowy kod Huffmana")


def _read_pt_len(br: _Bits, nn: int, nbit: int, i_special: int):
    """Tablica dlugosci (kody pomocnicze albo odleglosci). Zwraca (dlugosci, pojedynczy symbol lub None)."""
    n = br.get(nbit)
    lens = [0] * nn
    if n == 0:
        return lens, br.get(nbit)
    if n > nn:
        raise LhaError("tablica dlugosci za duza")
    i = 0
    while i < n:
        c = br.get(3)
        if c == 7:
            while br.get(1):
                c += 1
        lens[i] = c
        i += 1
        if i == i_special:
            i += br.get(2)
    return lens, None


def _decode_block_tables(br: _Bits, np_: int, pbit: int):
    tl, tsingle = _read_pt_len(br, NT, TBIT, 3)
    ttab = None if tsingle is not None else _canon(tl)
    n = br.get(CBIT)
    clen = [0] * NC
    csingle = None
    if n == 0:
        csingle = br.get(CBIT)
    else:
        i = 0
        while i < n:
            c = tsingle if ttab is None else _decode_sym(br, ttab)
            if c <= 2:
                c = 1 if c == 0 else (br.get(4) + 3 if c == 1 else br.get(CBIT) + 20)
                i += c
            else:
                clen[i] = c - 2
                i += 1
    pl, psingle = _read_pt_len(br, np_, pbit, -1)
    return (None if csingle is not None else _canon(clen)), csingle, (None if psingle is not None else _canon(pl)), psingle


def lzh_decode(packed: bytes, orig_size: int, method: bytes) -> bytes:
    """Dekoduje strumien -lh5-/-lh6-/-lh7- do orig_size bajtow."""
    dicbit, np_, pbit = METHODS[method]
    br = _Bits(packed)
    out = bytearray()
    while len(out) < orig_size:
        blocksize = br.get(16)
        ctab, csingle, ptab, psingle = _decode_block_tables(br, np_, pbit)
        for _ in range(blocksize):
            c = csingle if ctab is None else _decode_sym(br, ctab)
            if c < 256:
                out.append(c)
            else:
                ln = c - 256 + THRESHOLD
                pc = psingle if ptab is None else _decode_sym(br, ptab)
                off = pc if pc <= 1 else (1 << (pc - 1)) + br.get(pc - 1)
                dist = off + 1
                if dist > len(out):
                    raise LhaError("odleglosc poza poczatkiem danych")
                start = len(out) - dist
                if dist >= ln:
                    out += out[start:start + ln]
                else:                      # nakladanie: powtarzanie wzorca
                    for k in range(ln):
                        out.append(out[start + k])
            if len(out) >= orig_size:
                break
    return bytes(out[:orig_size])


# ------------------------------------------------------------------------------------ czytanie archiwum

def _parse_ext(buf: bytes, pos: int, first_size: int, ext: dict) -> int:
    """Czyta lancuch naglowkow rozszerzonych od pos (rozmiar pierwszego juz znany). Zwraca pozycje za lancuchem."""
    size = first_size
    while size:
        if pos + size > len(buf):
            raise LhaError("naglowek rozszerzony poza archiwum")
        body = buf[pos:pos + size - 2]
        ext[body[0]] = body[1:]
        nxt = struct.unpack_from("<H", buf, pos + size - 2)[0]
        pos += size
        size = nxt
    return pos


def read_entries(archive: Path | bytes) -> list[dict]:
    """Lista wpisow: name (z '/'), is_dir, method, packed_size, orig_size, crc, mtime, data_offset (w pliku), unix_mode."""
    buf = archive if isinstance(archive, bytes) else Path(archive).read_bytes()
    pos = 0
    entries = []
    while pos < len(buf) and buf[pos] != 0:
        level = buf[pos + 20] if pos + 20 < len(buf) else -1
        method = buf[pos + 2:pos + 7]
        ext: dict = {}
        if level == 2:
            hsize = struct.unpack_from("<H", buf, pos)[0]
            packed, orig, mtime = struct.unpack_from("<III", buf, pos + 7)
            crc = struct.unpack_from("<H", buf, pos + 21)[0]
            nxt = struct.unpack_from("<H", buf, pos + 24)[0]
            _parse_ext(buf, pos + 26, nxt, ext)
            name = ""
            data_off = pos + hsize
        elif level in (0, 1):
            hsize = buf[pos] + 2
            packed, orig, mtime = struct.unpack_from("<III", buf, pos + 7)
            namelen = buf[pos + 21]
            name = buf[pos + 22:pos + 22 + namelen].decode("latin-1")
            crc = struct.unpack_from("<H", buf, pos + 22 + namelen)[0]
            data_off = pos + hsize
            if level == 1:
                nxt = struct.unpack_from("<H", buf, pos + 22 + namelen + 3)[0]
                endext = _parse_ext(buf, pos + 22 + namelen + 5, nxt, ext)
                packed -= endext - data_off      # rozmiar pakietu w poziomie 1 obejmuje naglowki rozszerzone
                data_off = endext
        else:
            raise LhaError("nieobslugiwany poziom naglowka %d" % level)
        if 0x01 in ext:
            name = ext[0x01].decode("latin-1")
        directory = ext[0x02].decode("latin-1").replace("\xff", "/") if 0x02 in ext else ""
        full = (directory + name).replace("\\", "/")
        mode = struct.unpack("<H", ext[0x50])[0] if 0x50 in ext else None
        entries.append({"name": full, "is_dir": method == b"-lhd-", "method": method, "packed_size": packed,
                        "orig_size": orig, "crc": crc, "mtime": mtime, "data_offset": data_off, "unix_mode": mode})
        pos = data_off + packed
    return entries


def read_member(buf: bytes, e: dict) -> bytes:
    """Dane wpisu (po rozpakowaniu i kontroli CRC-16)."""
    raw = buf[e["data_offset"]:e["data_offset"] + e["packed_size"]]
    if e["method"] == b"-lh0-":
        data = raw
    elif e["method"] in METHODS:
        data = lzh_decode(raw, e["orig_size"], e["method"])
    else:
        raise LhaError("nieobslugiwana metoda %r (%s)" % (e["method"], e["name"]))
    if len(data) != e["orig_size"]:
        raise LhaError("zly rozmiar po rozpakowaniu: %s" % e["name"])
    if crc16(data) != e["crc"]:
        raise LhaError("zly CRC-16: %s" % e["name"])
    return data


def extract(archive: Path, dest: Path, prefixes: tuple[str, ...] = ()) -> list[str]:
    """Rozpakowuje wpisy, ktorych nazwa zaczyna sie od jednego z prefixes (puste = wszystkie). Zwraca nazwy plikow."""
    buf = Path(archive).read_bytes()
    done = []
    dest = Path(dest).resolve()
    for e in read_entries(buf):
        if e["is_dir"] or (prefixes and not e["name"].startswith(prefixes)):
            continue
        target = (dest / e["name"]).resolve()
        if dest not in target.parents:          # ochrona przed sciezkami typu ../
            raise LhaError("niedozwolona sciezka w archiwum: %s" % e["name"])
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(read_member(buf, e))
        done.append(e["name"])
    return done


# ------------------------------------------------------------------------------------------- koder

class _BitWriter:
    def __init__(self) -> None:
        self.out = bytearray()
        self.acc = 0
        self.n = 0

    def put(self, nbits: int, value: int) -> None:
        if nbits == 0:
            return
        self.acc = (self.acc << nbits) | (value & ((1 << nbits) - 1))
        self.n += nbits
        while self.n >= 8:
            self.n -= 8
            self.out.append((self.acc >> self.n) & 0xFF)
        self.acc &= (1 << self.n) - 1

    def finish(self) -> bytes:
        if self.n:
            self.out.append((self.acc << (8 - self.n)) & 0xFF)
            self.acc = 0
            self.n = 0
        return bytes(self.out)


def _huff_lengths(freq: list[int], limit: int) -> list[int]:
    """Dlugosci kodow Huffmana ograniczone do limit (pusty symbol = 0). Co najwyzej jeden uzywany symbol -> dlugosc 1."""
    used = [i for i, f in enumerate(freq) if f]
    lens = [0] * len(freq)
    if not used:
        return lens
    if len(used) == 1:
        lens[used[0]] = 1
        return lens
    heap = [(freq[i], i, i) for i in used]       # (waga, klucz stabilizujacy, id wezla)
    heapq.heapify(heap)
    parent: dict[int, int] = {}
    nxt = len(freq)
    while len(heap) > 1:
        w1, _, a = heapq.heappop(heap)
        w2, _, b = heapq.heappop(heap)
        parent[a] = nxt
        parent[b] = nxt
        heapq.heappush(heap, (w1 + w2, nxt, nxt))
        nxt += 1
    for i in used:
        d, n = 0, i
        while n in parent:
            n = parent[n]
            d += 1
        lens[i] = d
    if max(lens) > limit:
        for i in used:
            lens[i] = min(lens[i], limit)
        kraft = sum(1 << (limit - lens[i]) for i in used)
        while kraft > (1 << limit):              # przepelnienie: wydluz najkrotszy kod z najdluzszych dozwolonych
            cand = [i for i in used if lens[i] < limit]
            i = max(cand, key=lambda k: (lens[k], -freq[k]))
            kraft -= 1 << (limit - lens[i] - 1)
            lens[i] += 1
        while kraft < (1 << limit):              # niepelny kod: lha.exe go odrzuca, wiec skracaj kody do pelnego drzewa
            gap = (1 << limit) - kraft
            cand = [i for i in used if lens[i] > 1 and (1 << (limit - lens[i])) <= gap]
            if not cand:
                break
            i = max(cand, key=lambda k: (freq[k], -lens[k]))
            kraft += 1 << (limit - lens[i])
            lens[i] -= 1
    return lens


def _codes(lens: list[int]) -> list[int]:
    """Kody kanoniczne (rosnaco wg dlugosci, potem numeru symbolu)."""
    codes = [0] * len(lens)
    code = 0
    prev = 0
    for l, s in sorted((l, i) for i, l in enumerate(lens) if l):
        code <<= (l - prev)
        codes[s] = code
        code += 1
        prev = l
    return codes


def _write_pt_len(bw: _BitWriter, lens: list[int], nbit: int, i_special: int) -> None:
    n = len(lens)
    while n > 0 and lens[n - 1] == 0:
        n -= 1
    used = [i for i in range(n) if lens[i]]
    if len(used) <= 1:                           # brak lub jeden symbol: n=0 i numer symbolu (bez bitow w strumieniu)
        bw.put(nbit, 0)
        bw.put(nbit, used[0] if used else 0)
        return
    bw.put(nbit, n)
    i = 0
    while i < n:
        k = lens[i]
        i += 1
        if k <= 6:
            bw.put(3, k)
        else:
            bw.put(k - 3, (1 << (k - 3)) - 2)
        if i == i_special:
            j = i
            while j < 6 and lens[j] == 0:
                j += 1
            bw.put(2, j - 3)
            i = j


def _lz77(data: bytes, dic: int):
    """Strumien symboli: lista (c, p): c<256 bajt (p=0), c>=256 dopasowanie (p = odleglosc-1)."""
    n = len(data)
    head: dict[int, list[int]] = {}
    out = []
    i = 0
    maxdist = dic
    depth = 24
    while i < n:
        best_len = 0
        best_pos = 0
        if i + 3 <= n:
            key = data[i] << 16 | data[i + 1] << 8 | data[i + 2]
            lst = head.get(key)
            if lst:
                limit = min(MAXMATCH, n - i)
                tried = 0
                for j in reversed(lst):
                    if i - j > maxdist:
                        break
                    tried += 1
                    if tried > depth:
                        break
                    if best_len and best_len < limit and data[j + best_len] != data[i + best_len]:
                        continue                      # nie poprawi obecnego najlepszego
                    ln = 3
                    while ln < limit and data[j + ln] == data[i + ln]:
                        ln += 1
                    if ln > best_len:
                        best_len, best_pos = ln, i - j
                        if ln == limit:
                            break
        if best_len >= THRESHOLD:
            out.append((256 + best_len - THRESHOLD, best_pos - 1))
            step = best_len
        else:
            out.append((data[i], 0))
            step = 1
        for k in range(i, min(i + step, n - 2)):
            key = data[k] << 16 | data[k + 1] << 8 | data[k + 2]
            lst = head.setdefault(key, [])
            lst.append(k)
            if len(lst) > 64:
                del lst[:32]
        i += step
    return out


def _pclass(p: int) -> int:
    """Klasa odleglosci (0 dla p=0, inaczej liczba bitow p)."""
    return p.bit_length()


def lh5_encode(data: bytes, method: bytes = b"-lh5-") -> bytes:
    """Strumien -lh5- (dla -lh6- i -lh7- ten sam koder z innym oknem i NP/PBIT)."""
    dicbit, np_, pbit = METHODS[method]
    syms = _lz77(data, 1 << dicbit)
    bw = _BitWriter()
    BLOCK = 32768
    for b0 in range(0, len(syms), BLOCK):
        blk = syms[b0:b0 + BLOCK]
        cf = [0] * NC
        pf = [0] * np_
        for c, p in blk:
            cf[c] += 1
            if c >= 256:
                pf[_pclass(p)] += 1
        clen = _huff_lengths(cf, 16)
        plen = _huff_lengths(pf, 16)
        # kodowanie tablicy dlugosci znakow za pomoca kodu pomocniczego (znaki 0..18)
        n = NC
        while n > 0 and clen[n - 1] == 0:
            n -= 1
        csingle = sum(1 for l in clen if l) <= 1
        tokens: list[tuple[int, int, int]] = []        # (symbol pomocniczy, bity dodatkowe, ich liczba)
        if not csingle:
            i = 0
            while i < n:
                k = clen[i]
                i += 1
                if k == 0:
                    c = 1
                    while i < n and clen[i] == 0:
                        i += 1
                        c += 1
                    if c <= 2:
                        tokens.extend([(0, 0, 0)] * c)
                    elif c <= 18:
                        tokens.append((1, c - 3, 4))
                    elif c == 19:
                        tokens.append((0, 0, 0))
                        tokens.append((1, 15, 4))
                    else:
                        tokens.append((2, c - 20, CBIT))
                else:
                    tokens.append((k + 2, 0, 0))
        tf = [0] * NT
        for t, _, _ in tokens:
            tf[t] += 1
        tlen = _huff_lengths(tf, 7)
        tcode = _codes(tlen)
        tsingle = sum(1 for l in tlen if l) <= 1
        bw.put(16, len(blk))
        _write_pt_len(bw, tlen, TBIT, 3)
        if csingle:
            bw.put(CBIT, 0)
            bw.put(CBIT, next((i for i, l in enumerate(clen) if l), 0))
        else:
            bw.put(CBIT, n)
            for t, ex, exn in tokens:
                if not tsingle:
                    bw.put(tlen[t], tcode[t])
                bw.put(exn, ex)
        _write_pt_len(bw, plen, pbit, -1)
        ccode = _codes(clen)
        pcode = _codes(plen)
        psingle = sum(1 for l in plen if l) <= 1
        for c, p in blk:
            if not csingle:
                bw.put(clen[c], ccode[c])
            if c >= 256:
                k = _pclass(p)
                if not psingle:
                    bw.put(plen[k], pcode[k])
                if k > 1:
                    bw.put(k - 1, p - (1 << (k - 1)))
    return bw.finish()


def _header(method: bytes, packed: int, orig: int, mtime: int, crc: int, name: str, dirname: str, mode: int) -> bytes:
    """Naglowek poziomu 2 w ukladzie LhA for UNIX (rozszerzenia 0x00, 0x01, 0x02, 0x50, 0x51; OS 'U')."""
    exts = [(0x00, b"\0\0"), (0x01, name.encode("latin-1"))]
    if dirname:
        exts.append((0x02, dirname.encode("latin-1")))
    exts.append((0x50, struct.pack("<H", mode)))
    exts.append((0x51, struct.pack("<HH", 0, 0)))
    sizes = [len(body) + 3 for _, body in exts]                 # typ(1) + dane + pole rozmiaru nastepnego(2)
    blob = b""
    for i, (t, body) in enumerate(exts):
        nxt = sizes[i + 1] if i + 1 < len(exts) else 0
        blob += bytes([t]) + body + struct.pack("<H", nxt)
    first = sizes[0]
    hsize = 26 + len(blob)                                      # 24 B stalych + pole rozmiaru pierwszego + rozszerzenia
    hdr = bytearray(struct.pack("<H5sIIIBBHBH", hsize, method, packed, orig, mtime, 0x20, 2, crc, ord("U"), first))
    hdr += blob
    if len(hdr) != hsize:
        raise LhaError("wewnetrzny blad rozmiaru naglowka (%d != %d)" % (len(hdr), hsize))
    crc_off = 26 + 1                                            # za polem 'typ' pierwszego rozszerzenia
    struct.pack_into("<H", hdr, crc_off, crc16(bytes(hdr)))
    return bytes(hdr)


def write_archive(path: Path, entries: list[dict], mtime: int) -> None:
    """Zapisuje archiwum. entries (w tej kolejnosci): {'name': 'A/B/c.ext', 'data': bytes} albo {'name': 'A/B/', 'dir': True}.
    Wszystkie wpisy dostaja ten sam czas mtime (UNIX, UTC). Prawa: pliki 0100666, katalogi 040777 (jak lha -2 na Windows)."""
    out = bytearray()
    for e in entries:
        name = e["name"]
        if e.get("dir"):
            parts = name.rstrip("/").split("/")
            out += _header(b"-lhd-", 0, 0, mtime, 0, "", "/".join(parts).replace("/", "\xff") + "\xff", 0o40777)
            continue
        data = e["data"]
        parts = name.split("/")
        dirname = "\xff".join(parts[:-1]) + "\xff" if len(parts) > 1 else ""
        packed = lh5_encode(data) if data else b""
        method = b"-lh5-"
        if not data or len(packed) >= len(data):
            packed, method = data, b"-lh0-"
        out += _header(method, len(packed), len(data), mtime, crc16(data), parts[-1], dirname, 0o100666) + packed
    out.append(0)
    Path(path).write_bytes(bytes(out))
