#!/usr/bin/env python3
"""adf.py - budowa i inspekcja obrazow ADF SonicAmi500 (plan-platforma.md par. 2.1-2.3).

Uklad ADF (sektor logiczny s = (cyl*2 + strona)*11 + sektor, 512 B, 1760 sektorow = 901120 B):
    0-1  bootblock (1024 B)         2-9  katalog SA5D (DIR_SECTORS = 8, 4096 B, do 203 wpisow)
    10.. program glowny (plik Hunk, ciagly, zaokraglony do sektora)
    dalej pliki zasobow od granicy sektora, w kolejnosci ladowania, UPAKOWANE bez wyrownania do sektora (WP-P2b): kazdy plik
    zaczyna sie na granicy 16 B (katalog fmt 3: start16 = bajt / 16), czyli pliki dziela sektory i sciezki.
Bootblock czyta katalog i program jednym odczytem (od sektora 2), program dostaje wskaznik na katalog.

Polecenia (python tools/adf.py <polecenie> ...):
    build        bootblock + program + zasoby -> ADF (lata parametry i sume bootblocka)
    check-hunks  walidacja pliku Hunk dla mini-loadera bootblocka (typy, limity par. 1.4 i 2.2)
    list         bootblock, katalog, program, zasoby
    extract      wyciaga program albo zasob (--id N)
    corrupt      psuje sektor (test bledu odczytu: bootblock zglasza czerwony ekran)
    report       zajetosc dysku: sektory/sciezki na plik, z kompresja i bez (tekst lub --json)

Wyjscie jest deterministyczne (bez dat); build_id = crc32 programu i zasobow.
Biblioteka: funkcje build_adf, check_hunks, parse_adf, corrupt_sector, adf_report, bootblock_checksum.
"""
from __future__ import annotations

import argparse
import json
import struct
import sys
import zlib
from pathlib import Path

SECTOR = 512
SECTORS_PER_TRACK = 11
DISK_SECTORS = 1760
DISK_SIZE = DISK_SECTORS * SECTOR
BB_SIZE = 1024
DIR_SEC = 2
DIR_SECTORS = 8      # sektorow katalogu (platform.i: DIR_SECTORS)
PROG_SEC = DIR_SEC + DIR_SECTORS
assert PROG_SEC == 10, "bootblock czyta katalog i program jednym DoIO od DIR_SEC"
MAX_FILE_BYTES = 256 * 1024 - 4   # disk_sum_rol: licznik dbf .w (maks. 65535 dlugich slow)
DIR_MAGIC = b"SA5D"
DIR_FMT = 3          # fmt 2 (WP-P2b): wpis ma start16 (poczatek pliku w jednostkach 16 B); fmt 3: katalog 8 sektorow (pelna gra)
FILE_ALIGN = 16
DIR_BYTES = DIR_SECTORS * SECTOR
DIR_HDR = 32
DIR_ENTRY = 20
DIR_MAX = (DIR_BYTES - DIR_HDR) // DIR_ENTRY   # 203
assert DIR_MAX == 203
# Pola bootblocka (zgodne z BB_* w include/platform.i)
BB_PROG_OFFSET = 0x0E
BB_PROG_LEN = 0x12
BB_BUILD_ID = 0x16
BB_PROG_SUM = 0x1A
BB_CODE = 0x1E
# Limity programu (plan-platforma.md par. 1.4)
MAX_HUNKS = 16
MAX_HUNK_BYTES = 96 * 1024
MAX_PROG_BYTES = 96 * 1024
# Typy hunkow dozwolone w programie
HUNK_CODE, HUNK_DATA, HUNK_BSS, HUNK_RELOC32, HUNK_END, HUNK_HEADER = 0x3E9, 0x3EA, 0x3EB, 0x3EC, 0x3F2, 0x3F3
TYPE_MASK = 0x3FFFFFFF
HUNK_NAMES = {HUNK_CODE: "CODE", HUNK_DATA: "DATA", HUNK_BSS: "BSS"}


class AdfError(Exception):
    """Blad budowy lub walidacji ADF."""


class HunkError(AdfError):
    """Plik Hunk niezgodny z wymaganiami mini-loadera."""


# ----------------------------------------------------------------------------------------------
# Sumy kontrolne
# ----------------------------------------------------------------------------------------------
def sum_longs(data: bytes) -> int:
    """Suma dlugich slow big-endian mod 2^32 (dane dopelnione zerami do 4 B) - suma obrazu programu."""
    if len(data) % 4:
        data += b"\0" * (4 - len(data) % 4)
    n = len(data) // 4
    return sum(struct.unpack(">%dI" % n, data)) & 0xFFFFFFFF


def sum_rol_longs(data: bytes) -> int:
    """Suma pliku w katalogu (par. 2.3, zmiana WP-P2): s = rol.l #1,s; s += dlugie slowo big-endian (add.l, bez
    przeniesienia), dane dopelnione zerami do wielokrotnosci 4 B. Ok. 16 cykli/slowo na 68000."""
    if len(data) % 4:
        data += b"\0" * (4 - len(data) % 4)
    s = 0
    for (w,) in struct.iter_unpack(">I", data):
        s = ((s << 1) | (s >> 31)) & 0xFFFFFFFF
        s = (s + w) & 0xFFFFFFFF
    return s


sum_rol_words = sum_rol_longs      # zgodnosc wsteczna nazwy (od WP-P2 suma jest po dlugich slowach)


def bootblock_sum_raw(bb: bytes) -> int:
    """Suma 256 dlugich slow z przeniesieniem zawijanym (add.l, przy C addq.l #1)."""
    s = 0
    for (w,) in struct.iter_unpack(">I", bb):
        s += w
        if s > 0xFFFFFFFF:
            s = (s & 0xFFFFFFFF) + 1
    return s


def bootblock_checksum(bb: bytes) -> int:
    """Wartosc pola sumy (offset 4): not(suma z polem = 0), tak aby cala suma dawala $FFFFFFFF."""
    if len(bb) != BB_SIZE:
        raise AdfError("bootblock musi miec %d B (jest %d)" % (BB_SIZE, len(bb)))
    tmp = bb[:4] + b"\0\0\0\0" + bb[8:]
    return (~bootblock_sum_raw(tmp)) & 0xFFFFFFFF


def bootblock_valid(bb: bytes) -> bool:
    return len(bb) == BB_SIZE and bb[:3] == b"DOS" and bootblock_sum_raw(bb) == 0xFFFFFFFF


# ----------------------------------------------------------------------------------------------
# Walidacja pliku Hunk
# ----------------------------------------------------------------------------------------------
def check_hunks(data: bytes) -> list[dict]:
    """Waliduje plik Hunk pod mini-loader (par. 2.2 i 1.4). Zwraca liste hunkow:
    {index, kind, bytes, chip, relocs} (kind = CODE/DATA/BSS); przy bledzie rzuca HunkError."""
    pos = 0

    def u32() -> int:
        nonlocal pos
        if pos + 4 > len(data):
            raise HunkError("niespodziewany koniec pliku (offset %d)" % pos)
        (v,) = struct.unpack_from(">I", data, pos)
        pos += 4
        return v

    if len(data) > MAX_PROG_BYTES:
        raise HunkError("program %d B przekracza limit bufora bootblocka %d B" % (len(data), MAX_PROG_BYTES))
    if u32() != HUNK_HEADER:
        raise HunkError("brak HUNK_HEADER ($3F3) na poczatku pliku")
    if u32() != 0:
        raise HunkError("HUNK_HEADER: nazwy bibliotek nieobslugiwane (musi byc 0)")
    n = u32()
    first = u32()
    last = u32()
    if n < 1 or n > MAX_HUNKS:
        raise HunkError("liczba hunkow %d poza zakresem 1..%d" % (n, MAX_HUNKS))
    if first != 0 or last != n - 1:
        raise HunkError("HUNK_HEADER: first/last = %d/%d (oczekiwane 0/%d)" % (first, last, n - 1))
    sizes = []
    for i in range(n):
        v = u32()
        if (v >> 30) == 3:
            raise HunkError("hunk %d: rozszerzony typ pamieci (oba bity 30 i 31) nieobslugiwany" % i)
        words = v & TYPE_MASK
        if words == 0:
            raise HunkError("hunk %d ma rozmiar 0 (AllocMem(0) zwraca NULL)" % i)
        if words * 4 > MAX_HUNK_BYTES:
            raise HunkError("hunk %d: %d B przekracza limit %d B" % (i, words * 4, MAX_HUNK_BYTES))
        sizes.append((words * 4, bool(v & (1 << 30))))
    out = []
    for i in range(n):
        size, chip = sizes[i]
        kind = None
        relocs = 0
        have_end = False
        while not have_end:
            t = u32() & TYPE_MASK
            if t in (HUNK_CODE, HUNK_DATA, HUNK_BSS):
                if kind is not None:
                    raise HunkError("hunk %d: wiecej niz jeden blok CODE/DATA/BSS" % i)
                kind = HUNK_NAMES[t]
                lw = u32()
                if lw & ~TYPE_MASK & 0xFFFFFFFF:
                    raise HunkError("hunk %d: flagi w dlugosci bloku $%08X nieobslugiwane (bootblock ich nie maskuje)" % (i, lw))
                words = lw
                if words * 4 > size:
                    raise HunkError("hunk %d: blok %s (%d B) wiekszy niz rozmiar hunka (%d B)" % (i, kind, words * 4, size))
                if t != HUNK_BSS:
                    if pos + words * 4 > len(data):
                        raise HunkError("hunk %d: dane %s wychodza poza plik" % (i, kind))
                    pos += words * 4
            elif t == HUNK_RELOC32:
                if kind is None:
                    raise HunkError("hunk %d: RELOC32 przed blokiem danych" % i)
                if kind == "BSS":
                    raise HunkError("hunk %d: RELOC32 w hunku BSS" % i)
                while True:
                    cnt = u32()
                    if cnt == 0:
                        break
                    target = u32()
                    if target >= n:
                        raise HunkError("hunk %d: relokacja do nieistniejacego hunka %d" % (i, target))
                    if pos + cnt * 4 > len(data):
                        raise HunkError("hunk %d: RELOC32 wychodzi poza plik" % i)
                    for k in range(cnt):
                        (off,) = struct.unpack_from(">I", data, pos + 4 * k)
                        if off + 4 > size:
                            raise HunkError("hunk %d: offset relokacji $%X poza hunkiem (%d B)" % (i, off, size))
                        if off & 1:
                            raise HunkError("hunk %d: nieparzysty offset relokacji $%X (Address Error na 68000)" % (i, off))
                    pos += cnt * 4
                    relocs += cnt
            elif t == HUNK_END:
                have_end = True
            else:
                raise HunkError("hunk %d: niedozwolony typ bloku $%X (dozwolone: $3E9 $3EA $3EB $3EC $3F2)" % (i, t))
        if kind is None:
            raise HunkError("hunk %d: brak bloku CODE/DATA/BSS" % i)
        if i == 0 and kind != "CODE":
            raise HunkError("hunk 0 musi byc CODE (wejscie programu), jest %s" % kind)
        out.append({"index": i, "kind": kind, "bytes": size, "chip": chip, "relocs": relocs})
    if pos != len(data):
        raise HunkError("%d B nadmiarowych po ostatnim HUNK_END" % (len(data) - pos))
    return out


# ----------------------------------------------------------------------------------------------
# Budowa ADF
# ----------------------------------------------------------------------------------------------
def _pad(data: bytes, unit: int = SECTOR) -> bytes:
    rem = len(data) % unit
    return data if rem == 0 else data + b"\0" * (unit - rem)


def patch_bootblock(code: bytes, prog_offset: int, prog_len: int, build_id: int, prog_sum: int) -> bytes:
    """Dopelnia bootblock zerami do 1024 B, wpisuje parametry (par. 2.1) i sume kontrolna."""
    if len(code) > BB_SIZE:
        raise AdfError("bootblock %d B przekracza %d B" % (len(code), BB_SIZE))
    if code[:4] != b"DOS\0":
        raise AdfError("bootblock musi zaczynac sie od 'DOS',0")
    bb = bytearray(code + b"\0" * (BB_SIZE - len(code)))
    struct.pack_into(">I", bb, BB_PROG_OFFSET, prog_offset)
    struct.pack_into(">I", bb, BB_PROG_LEN, prog_len)
    struct.pack_into(">I", bb, BB_BUILD_ID, build_id)
    struct.pack_into(">I", bb, BB_PROG_SUM, prog_sum)
    bb[4:8] = b"\0\0\0\0"
    struct.pack_into(">I", bb, 4, bootblock_checksum(bytes(bb)))
    return bytes(bb)


def pools_const(name: str, root: Path | None = None) -> int:
    """Wartosc stalej liczbowej z include/pools.i (wyrazenia z liczb i * +, np. 40*1024); AdfError, gdy brak."""
    import re  # noqa: PLC0415
    root = root or Path(__file__).resolve().parents[1]
    txt = (root / "include" / "pools.i").read_text(encoding="utf-8")
    m = re.search(r"^%s\s+equ\s+([0-9*+\- ]+?)\s*(?:;.*)?$" % re.escape(name), txt, re.M)
    if not m:
        raise AdfError("brak stalej %s w include/pools.i" % name)
    return int(eval(m.group(1), {"__builtins__": {}}))   # tylko liczby i operatory


def check_chipx_buffer(prog_len: int, min_buf: int | None = None) -> int:
    """POOL_CHIPX to bufor bootblocka (katalog + program, AllocMem Chip): musi miec co najmniej POOL_CHIPX_SIZE bajtow.
    Zwraca rozmiar bufora (DIR_BYTES + prog_len); AdfError, gdy za maly (min_buf = POOL_CHIPX_SIZE z pools.i, gdy None)."""
    need = pools_const("POOL_CHIPX_SIZE") if min_buf is None else min_buf
    buf = DIR_BYTES + prog_len
    if buf < need:
        raise AdfError("bufor bootblocka (katalog %d B + program %d B = %d B) mniejszy niz POOL_CHIPX_SIZE %d B (include/pools.i)" % (
            DIR_BYTES, prog_len, buf, need))
    return buf


def build_adf(bootblock: bytes, program: bytes, files: list[dict] | None = None, disk_no: int = 0, disks: int = 1,
              min_buf: int | None = None) -> bytes:
    """Sklada ADF. files: lista slownikow {id, data (bajty zapisane), codec=0, memclass=0, unpacked=len(data), delta=0}.
    min_buf: wymagany minimalny bufor bootblocka (DIR_BYTES + program) = POOL_CHIPX_SIZE; None = bez kontroli (testy, programy testowe)."""
    files = list(files or [])
    check_hunks(program)
    if len(files) > DIR_MAX:
        raise AdfError("za duzo plikow w katalogu: %d > %d" % (len(files), DIR_MAX))
    prog_pad = _pad(program)
    if min_buf is not None:
        check_chipx_buffer(len(prog_pad), min_buf)
    base = (PROG_SEC * SECTOR) + len(prog_pad)     # poczatek zasobow (granica sektora), bajty
    entries = []
    body = bytearray()
    for f in files:
        data = bytes(f["data"])
        unpacked = int(f.get("unpacked", len(data)))
        codec = int(f.get("codec", 0))
        memclass = int(f.get("memclass", 0))
        delta = int(f.get("delta", 0))
        if codec not in (0, 1) or memclass not in (0, 1):
            raise AdfError("plik id=%s: zly codec/memclass" % f["id"])
        if len(data) == 0:
            raise AdfError("plik id=%s jest pusty" % f["id"])
        if len(data) > MAX_FILE_BYTES:
            raise AdfError("plik id=%s: %d B > %d B (limit disk_sum_rol)" % (f["id"], len(data), MAX_FILE_BYTES))
        body += b"\0" * (-len(body) % FILE_ALIGN)       # kazdy plik od granicy 16 B (bez wyrownania do sektora)
        start16 = (base + len(body)) // FILE_ALIGN
        entries.append((int(f["id"]), codec, memclass, start16, delta, len(data), unpacked, sum_rol_longs(data)))
        body += data
    sec = (base + len(body) + SECTOR - 1) // SECTOR
    if sec > DISK_SECTORS:
        raise AdfError("zawartosc (%d sektorow) nie miesci sie na dyskietce (%d)" % (sec, DISK_SECTORS))
    build_id = zlib.crc32(prog_pad + bytes(body)) & 0xFFFFFFFF

    # katalog
    d = bytearray(DIR_BYTES)
    d[0:4] = DIR_MAGIC
    struct.pack_into(">HHIBBH", d, 4, DIR_FMT, len(entries), build_id, disk_no, disks, 0)
    for i, e in enumerate(entries):
        struct.pack_into(">HBBHHIII", d, DIR_HDR + DIR_ENTRY * i, *e)
    struct.pack_into(">I", d, 16, sum_rol_longs(bytes(d)))   # dir_sum liczone z polem = 0

    bb = patch_bootblock(bootblock, PROG_SEC * SECTOR, len(prog_pad), build_id, sum_rol_longs(prog_pad))
    img = bytearray(bb + bytes(d) + prog_pad + bytes(body))
    img += b"\0" * (DISK_SIZE - len(img))
    return bytes(img)


# ----------------------------------------------------------------------------------------------
# Odczyt ADF
# ----------------------------------------------------------------------------------------------
def parse_adf(adf: bytes) -> dict:
    """Parsuje ADF SonicAmi500: bootblock (parametry, suma), katalog (wpisy, sumy), program. Przy niezgodnosci
    ustawia pola ok_* na False (nie rzuca), zeby 'list' pokazal uszkodzony obraz."""
    if len(adf) != DISK_SIZE:
        raise AdfError("rozmiar ADF %d B (oczekiwane %d)" % (len(adf), DISK_SIZE))
    bb = adf[:BB_SIZE]
    info: dict = {"bootblock": {
        "valid": bootblock_valid(bb),
        "prog_offset": struct.unpack_from(">I", bb, BB_PROG_OFFSET)[0],
        "prog_len": struct.unpack_from(">I", bb, BB_PROG_LEN)[0],
        "build_id": struct.unpack_from(">I", bb, BB_BUILD_ID)[0],
        "prog_sum": struct.unpack_from(">I", bb, BB_PROG_SUM)[0],
        "code_bytes": max((i for i in range(BB_SIZE - 1, BB_CODE - 1, -1) if bb[i]), default=BB_CODE - 1) + 1 - BB_CODE,
    }}
    b = info["bootblock"]
    off, ln = b["prog_offset"], b["prog_len"]
    prog = adf[off:off + ln] if off + ln <= len(adf) else b""
    b["sum_ok"] = len(prog) == ln and sum_rol_longs(prog) == b["prog_sum"]
    info["program"] = prog
    d = adf[DIR_SEC * SECTOR:(DIR_SEC + DIR_SECTORS) * SECTOR]
    dirinfo = {"magic_ok": d[:4] == DIR_MAGIC}
    if dirinfo["magic_ok"]:
        fmt, n, build_id, disk_no, disks, _pad_ = struct.unpack_from(">HHIBBH", d, 4)
        (dsum,) = struct.unpack_from(">I", d, 16)
        tmp = bytearray(d)
        tmp[16:20] = b"\0\0\0\0"
        dirinfo.update(fmt=fmt, count=n, build_id=build_id, disk_no=disk_no, disks=disks, dir_sum=dsum,
                       dir_sum_ok=(sum_rol_longs(bytes(tmp)) == dsum), build_id_ok=(build_id == b["build_id"]))
        entries = []
        for i in range(min(n, DIR_MAX)):
            eid, codec, mem, start16, delta, stored, unpacked, esum = struct.unpack_from(">HBBHHIII", d, DIR_HDR + DIR_ENTRY * i)
            off = start16 * FILE_ALIGN
            data = adf[off:off + stored]
            entries.append({"id": eid, "codec": codec, "memclass": mem, "start_off": off, "start_sec": off // SECTOR, "delta": delta,
                            "stored": stored, "unpacked": unpacked, "sum": esum,
                            "sum_ok": len(data) == stored and sum_rol_longs(data) == esum})
        dirinfo["entries"] = entries
    info["dir"] = dirinfo
    return info


def corrupt_sector(adf: bytes, sector: int, count: int = 16) -> bytes:
    """Psuje sektor: odwraca (XOR $FF) pierwsze `count` bajtow. Bootblock wykryje to sumą obrazu -> czerwony ekran."""
    if not 0 <= sector < DISK_SECTORS:
        raise AdfError("sektor %d poza zakresem 0..%d" % (sector, DISK_SECTORS - 1))
    img = bytearray(adf)
    base = sector * SECTOR
    for i in range(count):
        img[base + i] ^= 0xFF
    return bytes(img)


def adf_report(adf: bytes) -> dict:
    """Zajetosc dysku: wiersze {name, start_sec, sectors, tracks, codec, unpacked, stored, ratio}, suma, wolne."""
    info = parse_adf(adf)
    b = info["bootblock"]
    rows = [
        {"name": "bootblock", "id": None, "codec": "-", "unpacked": BB_SIZE, "stored": BB_SIZE, "start_off": 0},
        {"name": "katalog", "id": None, "codec": "-", "unpacked": DIR_BYTES, "stored": DIR_BYTES, "start_off": DIR_SEC * SECTOR},
    ]
    plen = len(info["program"])
    rows.append({"name": "program", "id": None, "codec": "raw", "unpacked": plen, "stored": plen,
                 "start_off": b["prog_offset"], "delta": 0})
    for e in info["dir"].get("entries", []):
        rows.append({"name": "plik %d" % e["id"], "id": e["id"], "codec": "ZX0" if e["codec"] == 1 else "raw",
                     "unpacked": e["unpacked"], "stored": e["stored"], "start_off": e["start_off"], "delta": e["delta"]})
    for r in rows:
        # sektory i sciezki, ktorych dotyka plik (pliki zasobow dziela sektory: suma wierszy > zajetosc)
        r["start_sec"] = r["start_off"] // SECTOR
        last = (r["start_off"] + max(r["stored"], 1) - 1) // SECTOR
        r["sectors"] = last - r["start_sec"] + 1
        r["tracks"] = last // SECTORS_PER_TRACK - r["start_sec"] // SECTORS_PER_TRACK + 1
        r["pct"] = round(100.0 * r["stored"] / r["unpacked"], 1) if r["unpacked"] else 0.0
    end_sec = max((r["start_off"] + r["stored"] + SECTOR - 1) // SECTOR for r in rows)
    first_trk = min(r["start_sec"] for r in rows if r["id"] is not None) // SECTORS_PER_TRACK if info["dir"].get("entries") else 0
    last_trk = (end_sec - 1) // SECTORS_PER_TRACK
    return {"rows": rows, "used_sectors": end_sec, "end_sector": end_sec, "free_sectors": DISK_SECTORS - end_sec,
            "asset_tracks": last_trk - first_trk + 1 if info["dir"].get("entries") else 0,
            "total_sectors": DISK_SECTORS, "stored_total": sum(r["stored"] for r in rows),
            "unpacked_total": sum(r["unpacked"] for r in rows)}


def report_markdown(rep: dict, whd: bool = False) -> str:
    """Tabela Markdown sekcji 'Dysk' raportu (par. 10.3)."""
    lines = ["| Plik | id | kodek | unpacked | stored | % | sektory | sciezki | delta |", "| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for r in rep["rows"]:
        lines.append("| %s | %s | %s | %d | %d | %.1f | %d | %d | %d |" % (
            r["name"], "-" if r["id"] is None else r["id"], r["codec"], r["unpacked"], r["stored"], r["pct"],
            r["sectors"], r["tracks"], r.get("delta", 0)))
    lines.append("")
    lines.append(("Razem: %d sektorow uzytych z %d (koniec danych: sektor %d), wolne do konca obrazu: %d sektorow (%d B)." if whd else
                  "Razem: %d sektorow uzytych z %d (koniec danych: sektor %d), wolne do konca dyskietki: %d sektorow (%d B).") % (
        rep["used_sectors"], rep["total_sectors"], rep["end_sector"], rep["free_sectors"], rep["free_sectors"] * SECTOR))
    if rep.get("asset_tracks"):
        lines.append(("Zasoby dotykaja %d sciezek obrazu; pliki upakowane co 16 B, " if whd else
                      "Zasoby dotykaja %d sciezek (kazda sciezka = jeden obrot DMA przy ladowaniu); pliki upakowane co 16 B, ")
                     % rep["asset_tracks"] + "sektor/sciezke dziela sasiednie pliki (sektory w wierszach sie nakladaja).")
    return "\n".join(lines)


# ----------------------------------------------------------------------------------------------
# CLI
# ----------------------------------------------------------------------------------------------
def _read(p: str) -> bytes:
    return Path(p).read_bytes()


def _load_files(manifest: str | None) -> list[dict]:
    if not manifest:
        return []
    base = Path(manifest).parent
    items = json.loads(Path(manifest).read_text(encoding="utf-8"))
    out = []
    for it in items:
        p = Path(it["path"])
        if not p.is_absolute():
            p = base / p
        out.append({"id": it["id"], "data": p.read_bytes(), "codec": it.get("codec", 0),
                    "memclass": it.get("memclass", 0), "unpacked": it.get("unpacked"), "delta": it.get("delta", 0)})
        if out[-1]["unpacked"] is None:
            out[-1]["unpacked"] = len(out[-1]["data"])
    return out


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="ADF SonicAmi500 (bootblock, katalog SA5D, program Hunk)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("build", help="zbuduj ADF")
    p.add_argument("--bootblock", required=True, help="bootblock.bin (-Fbin)")
    p.add_argument("--program", required=True, help="plik Hunk programu")
    p.add_argument("--files", help="manifest JSON zasobow: [{id, path, codec, memclass, unpacked, delta}]")
    p.add_argument("-o", "--out", required=True)
    p = sub.add_parser("check-hunks", help="waliduj plik Hunk")
    p.add_argument("file")
    p = sub.add_parser("list", help="wypisz zawartosc ADF")
    p.add_argument("adf")
    p = sub.add_parser("extract", help="wyciagnij program albo zasob")
    p.add_argument("adf")
    p.add_argument("--id", type=int, help="id zasobu (bez: program)")
    p.add_argument("-o", "--out", required=True)
    p = sub.add_parser("corrupt", help="uszkodz sektor")
    p.add_argument("adf")
    p.add_argument("--sector", type=int, required=True)
    p.add_argument("-o", "--out", help="wyjscie (domyslnie: nadpisz wejscie)")
    p = sub.add_parser("report", help="zajetosc dysku")
    p.add_argument("adf")
    p.add_argument("--json", action="store_true")
    a = ap.parse_args(argv)
    try:
        if a.cmd == "build":
            img = build_adf(_read(a.bootblock), _read(a.program), _load_files(a.files))
            Path(a.out).parent.mkdir(parents=True, exist_ok=True)
            Path(a.out).write_bytes(img)
            print("ADF: %s (%d B)" % (a.out, len(img)))
        elif a.cmd == "check-hunks":
            hunks = check_hunks(_read(a.file))
            for h in hunks:
                print("hunk %d: %-4s %7d B  %s  relokacji %d" % (h["index"], h["kind"], h["bytes"], "CHIP" if h["chip"] else "    ", h["relocs"]))
            print("OK: %d hunkow" % len(hunks))
        elif a.cmd == "list":
            info = parse_adf(_read(a.adf))
            b = info["bootblock"]
            print("bootblock: suma %s, kod %d B, program @%d (%d B), suma obrazu %s, build_id %08X" % (
                "OK" if b["valid"] else "ZLA", b["code_bytes"], b["prog_offset"], b["prog_len"],
                "OK" if b["sum_ok"] else "ZLA", b["build_id"]))
            d = info["dir"]
            if not d["magic_ok"]:
                print("katalog: brak magii SA5D")
            else:
                print("katalog: fmt %d, %d wpisow, dysk %d/%d, suma %s, build_id %s" % (
                    d["fmt"], d["count"], d["disk_no"], d["disks"], "OK" if d["dir_sum_ok"] else "ZLA",
                    "zgodny" if d["build_id_ok"] else "NIEZGODNY"))
                for e in d["entries"]:
                    print("  id %5d  %-3s %-5s bajt %7d (sektor %4d+%3d)  stored %7d  unpacked %7d  delta %4d  suma %s" % (
                        e["id"], "ZX0" if e["codec"] else "raw", "Chip" if e["memclass"] else "any", e["start_off"],
                        e["start_sec"], e["start_off"] % SECTOR,
                        e["stored"], e["unpacked"], e["delta"], "OK" if e["sum_ok"] else "ZLA"))
            try:
                for h in check_hunks(_trim_program(info["program"])):
                    print("  hunk %d: %-4s %7d B %s" % (h["index"], h["kind"], h["bytes"], "CHIP" if h["chip"] else ""))
            except AdfError as e:
                print("program: %s" % e)
        elif a.cmd == "extract":
            info = parse_adf(_read(a.adf))
            if a.id is None:
                data = _trim_program(info["program"])
            else:
                adf = _read(a.adf)
                ent = [e for e in info["dir"].get("entries", []) if e["id"] == a.id]
                if not ent:
                    raise AdfError("brak zasobu id %d" % a.id)
                e = ent[0]
                data = adf[e["start_off"]:e["start_off"] + e["stored"]]
            Path(a.out).write_bytes(data)
            print("zapisano %s (%d B)" % (a.out, len(data)))
        elif a.cmd == "corrupt":
            img = corrupt_sector(_read(a.adf), a.sector)
            out = a.out or a.adf
            Path(out).write_bytes(img)
            print("uszkodzono sektor %d -> %s" % (a.sector, out))
        elif a.cmd == "report":
            rep = adf_report(_read(a.adf))
            print(json.dumps(rep, indent=1) if a.json else report_markdown(rep))
    except AdfError as e:
        print("BLAD: %s" % e, file=sys.stderr)
        return 1
    return 0


def _trim_program(prog: bytes) -> bytes:
    """Obraz programu jest dopelniony zerami do sektora; wlasciwy plik konczy sie na ostatnim HUNK_END ($3F2)."""
    # Przechodzimy po strukturze hunkow, zeby znalezc dokladny koniec (bez zgadywania po zerach).
    try:
        return _trim_program_raw(prog)
    except struct.error:
        raise HunkError("obraz programu uszkodzony (struktura hunkow urwana)") from None


def _trim_program_raw(prog: bytes) -> bytes:
    n = struct.unpack_from(">I", prog, 8)[0]
    pos = 20 + 4 * n
    for _ in range(n):
        while True:
            t = struct.unpack_from(">I", prog, pos)[0] & TYPE_MASK
            pos += 4
            if t in (HUNK_CODE, HUNK_DATA):
                pos += 4 + 4 * (struct.unpack_from(">I", prog, pos)[0] & TYPE_MASK)
            elif t == HUNK_BSS:
                pos += 4
            elif t == HUNK_RELOC32:
                while True:
                    c = struct.unpack_from(">I", prog, pos)[0]
                    pos += 4
                    if c == 0:
                        break
                    pos += 4 + 4 * c
            elif t == HUNK_END:
                break
            else:
                raise HunkError("niedozwolony typ $%X" % t)
    return prog[:pos]


if __name__ == "__main__":
    sys.exit(main())
