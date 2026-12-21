#!/usr/bin/env python3
"""build.py - budowa SonicAmi500 (plan-platforma.md par. 10.1).

    python tools/build.py --profile ocs --media adf|whd --assets sms|fixture [--debug] [--test NAZWA]

Kroki sa modulami tools/steps/NN_nazwa.py z funkcja run(ctx); wykrywane automatycznie, uruchamiane w kolejnosci
numerow. Brak modulu dla standardowego numeru = krok pominiety z komunikatem (kazdy pakiet pracy dodaje wlasny
plik, bez edycji build.py). Standardowe numery: 10 ekstrakcja, 20 grafika, 30 audio, 40 asembler, 50 link,
60 pakowanie, 70 ADF, 75 pakiet WHDLoad (tylko --media whd), 80 raport.

Opcjonalne atrybuty modulu kroku: NAME (opis do komunikatow), RUN_IN_TEST (domyslnie False dla numerow < 40:
przy --test kroki zasobow sa pomijane, bo program testowy nie uzywa danych gry; ustaw True, jesli test ich
potrzebuje).

--test NAZWA buduje program testowy tests/platform/NAZWA/*.s zamiast gry (ten sam bootblock i platforma) i
ADF build/tests/NAZWA.adf.

Kontekst ctx (obiekt Ctx) dla krokow:
    ctx.root         Path korzenia repo
    ctx.profile      'ocs'                     ctx.media   'adf'
    ctx.assets       'sms' | 'fixture'         ctx.debug   bool (-DDEBUG=1)       ctx.test   nazwa albo None
    ctx.build_dir    build/<profil>/ (przy --test: build/<profil>/test_<NAZWA>/)
    ctx.dist_dir     dist/<profil>/            ctx.adf_path  sciezka wyjsciowego ADF
    ctx.obj_dir, ctx.lst_dir                   podkatalogi build_dir na obiekty i listingi
    ctx.tools        {'vasm','vlink','salvador','lha'} -> Path (env VASM/VLINK/SALVADOR/LHA, potem .toolchain/bin, potem PATH;
                     lha (LhA for UNIX) potrzebny tylko dla --media whd, krok 75; None gdy brak - ADF go nie wymaga)
    ctx.out          slownik artefaktow miedzy krokami: 'bootblock' (bin), 'objects' (lista .o),
                     'program' (plik Hunk), 'map', 'disk_files' (lista slownikow dla adf.build_adf), 'adf'
    ctx.run(cmd)     uruchom proces (BuildError przy kodzie != 0), zwraca CompletedProcess (tekst)
    ctx.log(msg)     komunikat
Cache (par. 10.1) nie jest zaimplementowany w WP-P1: kroki sa szybkie; do dodania wraz z krokami zasobow.
"""
from __future__ import annotations

import argparse
import importlib.util
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.variant import Variant

ROOT = Path(__file__).resolve().parents[1]
STEPS_DIR = ROOT / "tools" / "steps"
STANDARD_STEPS = {
    10: "ekstrakcja modelu",
    20: "konwersja grafiki",
    30: "audio",
    40: "asembler",
    50: "link",
    60: "pakowanie zasobow",
    70: "obraz ADF",
    75: "pakiet WHDLoad",
    80: "raport",
}


class BuildError(Exception):
    """Blad budowy (czytelny komunikat, bez sladu stosu)."""


def select_variant(args: argparse.Namespace) -> Variant:
    """Waliduje wariant takze przy wywolaniu API bez parsera CLI."""
    names = {x.strip().split("=", 1)[0].strip() for x in os.environ.get("SONIC_DEFINES", "").split(",") if x.strip()}
    variant = Variant(args.media, bool(getattr(args, "a500_512", False) or "A500_512" in names))
    if variant.media == "adf" and "WHDLOAD" in names:
        raise ValueError("WHDLOAD w SONIC_DEFINES wymaga --media whd")
    return variant


class Ctx:
    """Kontekst budowy przekazywany krokom."""

    def __init__(self, args: argparse.Namespace):
        self.root = ROOT
        self.profile = args.profile
        self.media = args.media
        self.assets = args.assets
        self.debug = bool(args.debug)
        self.test = args.test
        try:
            self.variant = select_variant(args)
        except ValueError as e:
            raise BuildError(str(e)) from e
        self.low512 = self.variant.low512
        experimental = (os.environ.get("SONIC_ACT_LEVELS", "").strip().lower() not in ("", "all") or
                        os.environ.get("SONIC_LEGACY_ASSETS", "0").strip() not in ("", "0", "no", "false") or
                        any(os.environ.get(k, "").strip() not in ("", "0") for k in
                            ("SONIC_POOL_REPORT_ONLY", "SONIC_IGNORE_DIR_MAX")))
        self.release = (self.assets == "sms" and not self.debug and not self.test and
                        not os.environ.get("SONIC_DEFINES", "").strip() and not experimental)
        self.build_dir = ROOT / "build" / self.variant.dirname
        if self.test:
            self.build_dir = self.build_dir / ("test_" + self.test)
        self.dist_dir = ROOT / "dist" / self.profile
        self.obj_dir = self.build_dir / "obj"
        self.lst_dir = self.build_dir / "lst"
        if self.test:
            self.adf_path = (ROOT / "build" / "ocs-512" / (self.test + ".adf") if self.low512 else
                             ROOT / "build" / "tests" / (self.test + ".adf"))
        elif self.media == "whd" or not self.release:
            self.adf_path = self.variant.test_image(ROOT)
        else:
            self.adf_path = self.dist_dir / ("SonicAmi500-%s.adf" % self.variant.dirname)
        self.tools = {n: find_tool(n) for n in ("vasm", "vlink", "salvador")}
        self.tools["lha"] = find_tool("lha") if self.media == "whd" else None
        self.out: dict = {}
        self.timings: list[tuple[str, float]] = []

    def log(self, msg: str) -> None:
        print(msg, flush=True)

    def tool(self, name: str) -> Path:
        t = self.tools.get(name)
        if t is None:
            raise BuildError("brak narzedzia '%s' (ustaw %s albo zainstaluj w .toolchain/bin)" % (name, name.upper()))
        return t

    def run(self, cmd: list, cwd: Path | None = None) -> subprocess.CompletedProcess:
        """Uruchamia proces; stdout i stderr polaczone. Przy bledzie rzuca BuildError z pelnym wyjsciem."""
        cmd = [str(c) for c in cmd]
        r = subprocess.run(cmd, cwd=str(cwd or ROOT), capture_output=True, text=True, encoding="utf-8", errors="replace")
        r.combined = (r.stdout or "") + (r.stderr or "")
        if r.returncode != 0:
            raise BuildError("polecenie zakonczone kodem %d: %s\n%s" % (r.returncode, " ".join(cmd), r.combined.strip()))
        return r

    def mkdirs(self) -> None:
        for d in (self.build_dir, self.obj_dir, self.lst_dir, self.adf_path.parent):
            d.mkdir(parents=True, exist_ok=True)


def find_tool(name: str) -> Path | None:
    """Narzedzie: zmienna srodowiskowa (VASM/VLINK/SALVADOR/LHA), potem .toolchain/bin, potem PATH."""
    exe = {"vasm": "vasmm68k_mot", "vlink": "vlink", "salvador": "salvador", "lha": "lha"}[name]
    env = os.environ.get(name.upper())
    if env:
        p = Path(env)
        if p.is_file():
            return p.resolve()
        raise BuildError("zmienna %s wskazuje nieistniejacy plik: %s" % (name.upper(), env))
    for ext in (".exe", ""):
        p = ROOT / ".toolchain" / "bin" / (exe + ext)
        if p.is_file():
            return p
    w = shutil.which(exe)
    return Path(w) if w else None


def discover_steps() -> dict[int, tuple[Path, object]]:
    """Wykrywa moduly tools/steps/NN_*.py; zwraca {numer: (sciezka, modul)}."""
    steps: dict[int, tuple[Path, object]] = {}
    if not STEPS_DIR.is_dir():
        return steps
    for p in sorted(STEPS_DIR.glob("[0-9][0-9]_*.py")):
        num = int(p.name[:2])
        if num in steps:
            raise BuildError("dwa moduly kroku %02d: %s i %s" % (num, steps[num][0].name, p.name))
        spec = importlib.util.spec_from_file_location("step_" + p.stem, p)
        mod = importlib.util.module_from_spec(spec)
        try:
            spec.loader.exec_module(mod)
        except Exception as e:  # noqa: BLE001 - modul innego pakietu moze byc niedokonczony
            raise BuildError("nie mozna zaladowac %s: %s: %s" % (p.name, type(e).__name__, e)) from e
        if not callable(getattr(mod, "run", None)):
            raise BuildError("%s: brak funkcji run(ctx)" % p.name)
        steps[num] = (p, mod)
    return steps


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    ap = argparse.ArgumentParser(description="Budowa SonicAmi500 (kroki z tools/steps/NN_*.py)")
    ap.add_argument("--profile", choices=["ocs"], default="ocs", help="profil sprzetowy (Etap 1: tylko ocs)")
    ap.add_argument("--media", choices=["adf", "whd"], default="adf", help="nosnik")
    ap.add_argument("--assets", choices=["sms", "fixture"], default=None, help="zrodlo zasobow: ROM SMS albo dane testowe")
    ap.add_argument("--debug", action="store_true", help="build debug (-DDEBUG=1: DBGPUTS, PROFILE, AvailMem w bootblocku)")
    ap.add_argument("--a500-512", action="store_true", help="wariant A500 z 512 KiB Chip")
    ap.add_argument("--test", metavar="NAZWA", help="program testowy tests/platform/NAZWA/ zamiast gry")
    ap.add_argument("--release-all", action="store_true", help="zbuduj kolejno trzy warianty wydania")
    args = ap.parse_args(argv)
    if args.release_all:
        raw = sys.argv[1:] if argv is None else argv
        if any(x != "--release-all" for x in raw):
            ap.error("--release-all nie laczy sie z opcjami pojedynczej budowy")
        return args
    try:
        low512 = select_variant(args).low512
    except ValueError as e:
        ap.error(str(e))
    if low512 and args.test == "p2_act":
        ap.error("--a500-512 --test p2_act testuje stary loader i wymaga niedostepnego gen/assetids.i; wymiane aktow na 512 sprawdza sie na pelnej grze")
    if args.assets is None:
        args.assets = "sms" if low512 and not args.test else "fixture"
    if low512 and not args.test and args.assets == "fixture":
        ap.error("pelna gra --a500-512 wymaga --assets sms: fixture nie ma tabeli aktow")
    return args


def build(args: argparse.Namespace) -> Ctx:
    ctx = Ctx(args)
    if ctx.test and not (ROOT / "tests" / "platform" / ctx.test).is_dir():
        raise BuildError("brak katalogu tests/platform/%s" % ctx.test)
    if ctx.test and ctx.media == "whd":
        raise BuildError("--media whd dotyczy tylko gry (programy --test uzywaja pelnego disk.s i bootblocka)")
    ctx.mkdirs()
    steps = discover_steps()
    ctx.log("build: profil=%s media=%s assets=%s debug=%s test=%s" % (ctx.profile, ctx.media, ctx.assets, ctx.debug, ctx.test))
    for num in sorted(set(STANDARD_STEPS) | set(steps)):
        label = STANDARD_STEPS.get(num, "krok %02d" % num)
        if num not in steps:
            ctx.log("[%02d] %s: brak modulu - pominiety" % (num, label))
            continue
        path, mod = steps[num]
        if ctx.test and num < 40 and not getattr(mod, "RUN_IN_TEST", False):
            ctx.log("[%02d] %s: pominiety (--test)" % (num, label))
            continue
        t0 = time.perf_counter()
        ctx.log("[%02d] %s (%s)" % (num, getattr(mod, "NAME", label), path.name))
        try:
            mod.run(ctx)
            if num == 50 and ctx.low512:
                from tools.low512 import validate  # noqa: PLC0415
                ctx.out["low512_layout"] = validate(ctx.out["program"].read_bytes(), ctx.out["hunks"],
                                                    ctx.out["map"].read_text(encoding="utf-8"), not ctx.test)
        except BuildError:
            raise
        except Exception as e:  # noqa: BLE001
            raise BuildError("krok %02d (%s) zakonczony wyjatkiem %s: %s" % (num, path.name, type(e).__name__, e)) from e
        ctx.timings.append((path.name, time.perf_counter() - t0))
    return ctx


def main(argv: list[str] | None = None) -> int:
    sys.path.insert(0, str(ROOT))          # import tools.* z krokow
    # Kroki robia 'from build import BuildError' (albo tools.build): ten sam modul, nie druga kopia z __main__.
    sys.modules.setdefault("build", sys.modules[__name__])
    sys.modules.setdefault("tools.build", sys.modules[__name__])
    args = parse_args(argv)
    try:
        if args.release_all:
            from tools.release import release_all  # noqa: PLC0415
            release_all(ROOT, find_tool)
            return 0
        ctx = build(args)
    except BuildError as e:
        print("BLAD BUDOWY: %s" % e, file=sys.stderr)
        return 1
    if "adf" in ctx.out:
        ctx.log("gotowe: %s" % ctx.out["adf"])
    else:
        ctx.log("gotowe (bez obrazu ADF)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
