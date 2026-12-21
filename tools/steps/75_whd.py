"""Krok 75 - pakiet WHDLoad (issue #35, etap W1): Slave + Data/Disk.1 w dist/<profil>/whd/SonicAmi500/.

Etap W2: ikony (.info, tools/whd_icon.py + tools/whd_icons.txt) i ReadMe (tools/whd/ReadMe.txt, z podstawionymi liczbami).
Aktywny tylko dla --media whd (inaczej od razu wraca). Wejscie: program (krok 50, hunki w ctx.out['hunks']) i obraz ADF z kroku 70
(ctx.adf_path = build/<profil>-whd/Disk.1; obraz zawiera program zlozony z -DWHDLOAD=1).
  1. Rozmiary pamieci z hunkow programu (jak zrobi je mini-loader w src/boot/slave.s):
       bufor  = DIR_BYTES + prog_len (dopelnione do POOL_CHIPX_SIZE), po 8 B  - katalog SA5D + program, potem POOL_CHIPX (Chip)
       BaseMem = SLAVE_BUF ($1000: wektory) + bufor + hunki Chip (po 8 B) + SLAVE_STACKRES ($1000: stos WHDLoad), do $1000
       ExpMem  = hunki pamieci ogolnej (po 8 B), do $1000
  2. Zlozenie slave.s: vasm -Fhunkexe z includami WHDLoad DEV i NDK z local/paths.json (whdload_dev, ndk_include_i); whdload.i
     ma licencje "All Rights Reserved" i NIE trafia do repo ani do pakietu.
  3. Walidacja pliku Slave: jeden hunk CODE, bez HUNK_RELOC32 (WHDLoad laduje go bez relokacji).
  4. Pakiet: <baza>/whd/SonicAmi500/SonicAmi500.Slave i Data/Disk.1; wiersze do logu i report.md (ctx.out['whd']).
     <baza> = dist/<profil> TYLKO dla buildu wydania (bez --debug i bez SONIC_DEFINES); build testowy/debug pisze do
     build/<profil>-whd/dist (package_base), wiec nie nadpisuje wydania. Katalog pakietu (i ikona szuflady obok niego) jest
     za kazdym razem tworzony od zera: krok jest wlascicielem tych plikow, stare pliki nie trafiaja do archiwum.
  5. Archiwum: dist/<profil>/SonicAmi500-<profil>-whd.lha z katalogiem SonicAmi500/ i ikona szuflady SonicAmi500.info
     (jawna lista plikow, patrz PACKAGE_FILES; ikona szuflady jest tez w <baza>/whd/SonicAmi500.info) - uklad
     WHDLoad z Aminetu/whdload.de, do rozpakowania `lha x` na Amidze. Pisane wlasnym kodem (tools/lha.py, Python, bez lha.exe):
     naglowek poziomu 2, metoda -lh5- (jak `lha c -2 -o5`), kolejnosc wpisow jak w LhA for UNIX (ARCHIVE_ORDER).
     mtime wszystkich wpisow = czas ostatniego commita (zapas FALLBACK_MTIME, gdy brak gita), bajt w bajt to samo .lha przy
     tym samym drzewie. Weryfikacja: odczyt zwrotny dekoderem tools/lha.py (CRC-16 kazdego pliku, nazwy, prawa, bajty ==
     pakiet); dodatkowo `lha t`, jesli lha.exe jest dostepny (opcjonalnie, zmienna LHA albo .toolchain/bin).
"""
from __future__ import annotations

import re
import shutil
import struct
import subprocess
from pathlib import Path
from tools.release import FILES as PACKAGE_FILES, DIRS as PACKAGE_DIRS
from tools import lha as lhalib

NAME = "pakiet WHDLoad (Slave + Disk.1)"

SLAVE_BUF = 0x1000              # poczatek bufora w BaseMem (wektory $0-$FFF)
SLAVE_STACKRES = 0x1000         # koniec BaseMem zostawiony na stos nadzorcy WHDLoad (SSP = ws_BaseMemSize)
PAGE = 0x1000                   # ws_BaseMemSize i ws_ExpMem: wielokrotnosc $1000
HUNK_HEADER, HUNK_CODE, HUNK_RELOC32, HUNK_END = 0x3F3, 0x3E9, 0x3EC, 0x3F2
# Kolejnosc wpisow w archiwum (jak lha c z LhA for UNIX): katalogi, potem pliki katalogu, na koncu ikona szuflady
ARCHIVE_ORDER = ("SonicAmi500/", "SonicAmi500/Data/", "SonicAmi500/Data/Disk.1", "SonicAmi500/ReadMe", "SonicAmi500/ReadMe.info",
                 "SonicAmi500/SonicAmi500.Slave", "SonicAmi500/SonicAmi500.info", "SonicAmi500.info")
FALLBACK_MTIME = 1767225600     # 2026-01-01T00:00:00Z: mtime w archiwum, gdy nie ma gita (brak HEAD)


README_SRC = Path("tools") / "whd" / "ReadMe.txt"
README_MAX_LINE = 77


def _build_label(root: Path) -> str:
    """Opis wersji do ReadMe: git describe (tag/commit), bez gita plik VERSION, inaczej 'unknown'. Nie zalezy od czystosci drzewa (deterministyczny)."""
    try:
        r = subprocess.run(["git", "describe", "--tags", "--always"], cwd=str(root), capture_output=True, text=True, timeout=60)
        if r.returncode == 0 and r.stdout.strip():
            return r.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        pass
    try:                                    # bez gita (repo pobrane jako ZIP): plik VERSION w korzeniu (dopisuje go eksport na GitHub)
        v = (root / "VERSION").read_text(encoding="ascii").strip()
        if v:
            return v.splitlines()[0]
    except (OSError, UnicodeDecodeError):
        pass
    return "unknown"


def _readme_text(ctx, basemem: int, expmem: int) -> str:
    """ReadMe z podstawionymi @BASEMEM@, @EXPMEM@, @BUILD@; sprawdza ASCII, dlugosc wierszy i brak nierozwiazanych znacznikow."""
    from build import BuildError  # noqa: PLC0415
    src = ctx.root / README_SRC
    if not src.is_file():
        raise BuildError("brak zrodla ReadMe: %s" % src)
    text = src.read_text(encoding="utf-8")
    text = (text.replace("@BASEMEM@", "%d KB (%d bytes)" % (basemem // 1024, basemem))
                .replace("@EXPMEM@", "%d KB (%d bytes)" % (expmem // 1024, expmem))
                .replace("@BUILD@", _build_label(ctx.root)))
    text = text.replace("\r\n", "\n")
    if re.search(r"@[A-Z]+@", text):
        raise BuildError("ReadMe: nierozwiazany znacznik %s" % re.search(r"@[A-Z]+@", text).group(0))
    try:
        text.encode("ascii")
    except UnicodeEncodeError as e:
        raise BuildError("ReadMe: znak spoza ASCII na pozycji %d" % e.start) from e
    for i, ln in enumerate(text.split("\n"), 1):
        if len(ln) > README_MAX_LINE:
            raise BuildError("ReadMe: wiersz %d ma %d znakow (max %d)" % (i, len(ln), README_MAX_LINE))
    return text


def is_release(ctx) -> bool:
    """Build wydania = dane z ROM-u (--assets sms), bez --debug i bez niepustego SONIC_DEFINES: tylko taki zapisuje do dist/.
    (--assets fixture to dane syntetyczne - domyslne w build.py, wiec nigdy nie moga zastapic paczki wydania; recenzja PR #36)"""
    return ctx.release


def package_base(ctx) -> Path:
    """Katalog bazowy pakietu i archiwum: dist/<profil> (wydanie) albo build/<profil>-whd/dist (test/debug).
    Pakiet: <baza>/whd/SonicAmi500, archiwum: <baza>/SonicAmi500-<profil>-whd.lha (testy: tests/platform/*/run.py)."""
    return ctx.dist_dir if is_release(ctx) else ctx.build_dir / "dist"


def _up(n: int, a: int) -> int:
    return (n + a - 1) // a * a


def _slave_hunks(data: bytes) -> tuple[int, int]:
    """Waliduje Slave (-Fhunkexe): jeden hunk CODE bez relokacji. Zwraca (rozmiar kodu B, liczba hunkow)."""
    from build import BuildError  # noqa: PLC0415
    u = lambda o: struct.unpack_from(">I", data, o)[0]       # noqa: E731
    if len(data) < 28 or u(0) != HUNK_HEADER or u(4) != 0:
        raise BuildError("Slave: to nie plik Hunk")
    n = u(8)
    if n != 1:
        raise BuildError("Slave: %d hunkow zamiast 1" % n)
    pos = 20 + 4 * n                      # za tablica rozmiarow
    t = u(pos) & 0x3FFFFFFF
    if t != HUNK_CODE:
        raise BuildError("Slave: hunk nie jest kodem ($%X)" % t)
    size = u(pos + 4) * 4
    pos += 8 + size
    t = u(pos) & 0x3FFFFFFF
    if t == HUNK_RELOC32:
        raise BuildError("Slave: HUNK_RELOC32 (WHDLoad laduje Slave bez relokacji - uzyj adresowania wzgledem PC)")
    if t != HUNK_END:
        raise BuildError("Slave: nieoczekiwany blok $%X po kodzie" % t)
    return size, n


def _commit_time(root: Path) -> int:
    """Czas ostatniego commita (sekundy UNIX): staly mtime plikow w archiwum. Bez gita - FALLBACK_MTIME."""
    try:
        r = subprocess.run(["git", "log", "-1", "--format=%ct", "HEAD"], cwd=str(root), capture_output=True,
                           text=True, timeout=60)
        if r.returncode == 0 and r.stdout.strip().isdigit():
            return int(r.stdout.strip())
    except (OSError, subprocess.SubprocessError):
        pass
    return FALLBACK_MTIME


def _make_archive(ctx, pkg: Path, lha: Path | None) -> dict:
    """Pakuje pkg jako SonicAmi500/... do dist/<profil>/SonicAmi500-<profil>-whd.lha (tools/lha.py) i sprawdza je.

    Kopia pakietu w build/<profil>-whd/stage_whd/SonicAmi500 sluzy do kontroli zawartosci (jawna lista plikow); wpisy dostaja
    staly czas = czas ostatniego commita. lha (opcjonalny, lha.exe) tylko do dodatkowego `lha t`. Zwraca slownik do ctx.out['whd'].
    """
    from build import BuildError  # noqa: PLC0415

    base = pkg.parent                                   # <baza>/whd (nad katalogiem SonicAmi500)
    expected = sorted([d + "/" for d in PACKAGE_DIRS] + list(PACKAGE_FILES))
    if sorted(ARCHIVE_ORDER) != expected:
        raise BuildError("ARCHIVE_ORDER nie zgadza sie z lista pakietu (release.FILES/DIRS)")
    entries = []
    contents = {}
    for rel in ARCHIVE_ORDER:                           # tylko pliki z jawnej listy; brak pliku = blad
        if rel.endswith("/"):
            entries.append({"name": rel, "dir": True})
            continue
        src = base / rel
        if not src.is_file():
            raise BuildError("pakiet WHDLoad: brak pliku %s" % src)
        contents[rel] = src.read_bytes()
        entries.append({"name": rel, "data": contents[rel]})
    pkg_bytes = sum(len(v) for v in contents.values())
    arc = package_base(ctx) / ("SonicAmi500-%s-whd.lha" % ctx.profile)
    arc.parent.mkdir(parents=True, exist_ok=True)
    if arc.exists():
        arc.unlink()
    lhalib.write_archive(arc, entries, _commit_time(ctx.root))
    if not arc.is_file():
        raise BuildError("nie zapisano archiwum %s" % arc)

    # odczyt zwrotny dekoderem: nazwy == jawna lista, CRC-16, prawa, bajty == pakiet
    blob = arc.read_bytes()
    try:
        got = lhalib.read_entries(blob)
        names = sorted(e["name"] + ("/" if e["is_dir"] and not e["name"].endswith("/") else "") for e in got)
        if names != expected:      # jawna lista, nie zawartosc dysku: nadmiarowy albo brakujacy wpis = blad
            raise BuildError("lista archiwum rozni sie od jawnej listy pakietu: %s != %s" % (names, expected))
        for e in got:
            if e["is_dir"]:
                continue
            if lhalib.read_member(blob, e) != contents[e["name"]]:
                raise BuildError("zawartosc archiwum rozni sie od pakietu: %s" % e["name"])
    except lhalib.LhaError as e:
        raise BuildError("odczyt zwrotny archiwum %s: %s" % (arc, e)) from e
    extra = ""
    if lha is not None:                                 # dodatkowa kontrola niezaleznym lha.exe, jesli jest
        ctx.run([lha, "t", "-q2", arc], cwd=arc.parent)
        extra = ", dodatkowo lha t"

    arc_bytes = arc.stat().st_size
    ratio = arc_bytes * 100.0 / pkg_bytes if pkg_bytes else 0.0
    ctx.log("      archiwum %s: %d B (pakiet %d B bez kompresji, %d plikow + %d katalogow; %.1f %%), odczyt zwrotny i CRC zgodne%s"
            % (arc.name, arc_bytes, pkg_bytes, len(PACKAGE_FILES), len(PACKAGE_DIRS), ratio, extra))
    return {"archive": arc, "archive_bytes": arc_bytes, "package_bytes": pkg_bytes, "archive_ratio": round(ratio, 1),
            "archive_entries": len(expected)}


def _write_icons_readme(ctx, pkg: Path, basemem: int, expmem: int) -> None:
    """Etap W2: ReadMe, ikony .info (szuflada obok katalogu pakietu, projekt i ReadMe w pakiecie)."""
    from build import BuildError  # noqa: PLC0415
    import tools.whd_icon as wi  # noqa: PLC0415
    text = _readme_text(ctx, basemem, expmem)
    (pkg / "ReadMe").write_bytes(text.encode("ascii"))
    sizes = []
    for rel, data in wi.icon_bytes().items():
        dst = pkg.parent / rel
        dst.write_bytes(data)
        back = wi.read_icon(data)               # kontrola: odczyt zwrotny musi przejsc
        if back.type not in (wi.WBDRAWER, wi.WBPROJECT):
            raise BuildError("ikona %s: zly typ %d" % (rel, back.type))
        sizes.append("%s %d B" % (rel, len(data)))
    ctx.out["whd"]["readme_bytes"] = len(text)
    ctx.log("      ReadMe %d B (BaseMem %d, ExpMem %d podstawione); ikony: %s" % (len(text), basemem, expmem, ", ".join(sizes)))


def run(ctx) -> None:
    if ctx.media != "whd":
        return
    import tools.adf as adf  # noqa: PLC0415
    from build import BuildError  # noqa: PLC0415

    lha = ctx.tools.get("lha")                   # opcjonalny (dodatkowe `lha t`); archiwum pisze tools/lha.py
    for k in ("hunks", "adf"):
        if k not in ctx.out:
            raise BuildError("brak artefaktu '%s' (kroki 50/70)" % k)
    from tools.release import whd_includes  # noqa: PLC0415
    whd, ndk = whd_includes(ctx.root)

    info = adf.parse_adf(ctx.out["adf"].read_bytes())
    prog_len = info["bootblock"]["prog_len"]
    buf = _up(max(adf.DIR_BYTES + prog_len, adf.pools_const("POOL_CHIPX_SIZE")), 8)
    chip = sum(_up(h["bytes"], 8) for h in ctx.out["hunks"] if h["chip"])
    gen = sum(_up(h["bytes"], 8) for h in ctx.out["hunks"] if not h["chip"])
    basemem = _up(SLAVE_BUF + buf + chip + SLAVE_STACKRES, PAGE)
    expmem = _up(gen, PAGE)

    src = ctx.root / "src" / "boot" / "slave.s"
    pkg = package_base(ctx) / "whd" / "SonicAmi500"
    if pkg.parent.exists():                     # katalog pakietu i ikona szuflady sa wyjsciem tego kroku: od zera (bez starych plikow)
        shutil.rmtree(pkg.parent)
    (pkg / "Data").mkdir(parents=True)
    slave = pkg / "SonicAmi500.Slave"
    cmd = [ctx.tool("vasm"), "-m68000", "-Fhunkexe", "-nosym", "-quiet",
           "-I", whd / "Include", "-I", ndk, "-I", ctx.root / "include",
           "-DBASEMEM_SIZE=%d" % basemem, "-DEXPMEM_SIZE=%d" % expmem, "-DSLAVE_BUF=%d" % SLAVE_BUF,
           "-DSLAVE_STACKRES=%d" % SLAVE_STACKRES,
           "-L", ctx.lst_dir / "slave.lst", "-o", slave, src]
    r = ctx.run(cmd)
    for line in (r.combined or "").strip().splitlines():
        ctx.log("      vasm: " + line)
    size, _ = _slave_hunks(slave.read_bytes())
    shutil.copyfile(ctx.out["adf"], pkg / "Data" / "Disk.1")
    ctx.out["whd"] = {"package": pkg, "release": is_release(ctx), "slave": slave, "disk": pkg / "Data" / "Disk.1", "basemem": basemem, "expmem": expmem,
                      "slave_bytes": slave.stat().st_size, "code_bytes": size, "buffer": buf, "chip_hunks": chip,
                      "general_hunks": gen, "prog_len": prog_len}
    ctx.log("      %s: %d B (kod %d B, 1 hunk, bez relokacji)" % (slave.name, slave.stat().st_size, size))
    ctx.log("      BaseMem %d B ($%X) = $%X wektory + bufor %d + hunki Chip %d + stos $%X; ExpMem %d B ($%X) z hunkow ogolnych %d" % (
        basemem, basemem, SLAVE_BUF, buf, chip, SLAVE_STACKRES, expmem, expmem, gen))
    _write_icons_readme(ctx, pkg, basemem, expmem)
    ctx.log("      pakiet (%s): %s" % ("wydanie" if is_release(ctx) else "test/debug, nie dist", pkg.relative_to(ctx.root)))
    ctx.out["whd"].update(_make_archive(ctx, pkg, lha))
