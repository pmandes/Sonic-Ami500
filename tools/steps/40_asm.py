"""Krok 40 - asembler (vasm): bootblock (-Fbin) i program (-Fhunk) -> build/<profil>/obj, lst, bootblock.bin.

Zrodla:
  bootblock : src/boot/bootblock.s
  gra       : src/platform/*.s (startup.s pierwszy), potem src/lib, render, audio, core, obj, na koncu src/main.s
              (wymagany; do czasu WP-P8 uzyj --test NAZWA)
  --test    : src/platform/*.s + tests/platform/NAZWA/*.s
  media whd : jak gra, ale src/whd/*.s zamiast src/platform/disk.s i -DWHDLOAD=1 (slave.s zlozy krok 75)
Wyniki do ctx.out: 'bootblock' (Path .bin), 'objects' (lista Path .o w kolejnosci linkowania).
"""
from __future__ import annotations

from pathlib import Path

NAME = "asembler (vasm)"

GAME_ONLY = {"assets.s", "loadscr.s", "frame.s", "hacktro.s", "titleflow.s", "actbind.s", "bgload.s"}   # moduly platformy tylko dla gry (pule zasobow ~290 KiB); test dolacza je przez modules.txt (platform/assets.s)
GAME_DIRS = ["lib", "render", "audio", "core", "obj"]


def test_modules(ctx, have: list[Path]) -> list[Path]:
    """Dodatkowe moduly testu: tests/platform/NAZWA/modules.txt - wiersze to sciezki lub wzorce glob wzgledem src/
    (np. audio/*.s, render/blit.s); puste wiersze i '#' ignorowane; pliki juz na liscie (platform, lib) pomijane;
    wzorzec bez dopasowania albo plik poza src/ to blad budowy."""
    from build import BuildError  # noqa: PLC0415
    mf = ctx.root / "tests" / "platform" / ctx.test / "modules.txt"
    out: list[Path] = []
    if not mf.is_file():
        return out
    src = ctx.root / "src"
    for raw in mf.read_text(encoding="utf-8").splitlines():
        pat = raw.split("#", 1)[0].strip()
        if not pat:
            continue
        found = sorted(src.glob(pat))
        if not found:
            raise BuildError("modules.txt: brak plikow dla '%s' w src/" % pat)
        for f in found:
            try:
                f.resolve().relative_to(src.resolve())
            except ValueError:
                raise BuildError("modules.txt: '%s' wychodzi poza src/" % pat) from None
            if f.suffix == ".s" and f not in out and f not in have:
                out.append(f)
    return out


def sources(ctx) -> list[Path]:
    """Lista zrodel programu w kolejnosci linkowania (startup.s zawsze pierwszy: hunk 0 = jego kod)."""
    src = ctx.root / "src"
    plat = sorted((src / "platform").glob("*.s"))
    first = [p for p in plat if p.name == "startup.s"]
    if not first:
        from build import BuildError  # noqa: PLC0415
        raise BuildError("brak src/platform/startup.s")
    rest = [p for p in plat if p.name != "startup.s" and not (ctx.test and p.name in GAME_ONLY)]
    if ctx.media == "whd":
        # WHDLoad (issue #35): src/whd/whddisk.s (resload_DiskLoad) zamiast src/platform/disk.s (trackloader), plus whd.s (wyjscie, zrzut)
        rest = [p for p in rest if p.name != "disk.s"] + sorted((src / "whd").glob("*.s"))
    files = first + rest
    if ctx.test:
        files += sorted((src / "lib").glob("*.s"))
        files += test_modules(ctx, files)
        files += sorted((ctx.root / "tests" / "platform" / ctx.test).glob("*.s"))
    else:
        main = src / "main.s"
        if not main.is_file():
            from build import BuildError  # noqa: PLC0415
            raise BuildError("brak src/main.s (pierwsza wersja gry: WP-P8) - zbuduj program testowy: --test NAZWA")
        for d in GAME_DIRS:
            files += sorted((src / d).glob("*.s"))
        # ending.s (E8, zakonczenie gry) na koncu kodu rdzenia/obiektow: wstawiony w srodek wypychal wywolania bsr.w z objs_sky.s
        # do boss.s/camera.s poza +-32 KiB; ostatni modul nie zmienia odleglosci pozostalych (kolejnosc modulow rdzenia)
        # objs_end.s (obiekty $53/$54, E8) tez na koncu: ich rozmiar w srodku wypychal set_locked_camera_target poza zasieg objs_sky.s
        for ogon in (src / "obj" / "objs_end.s", src / "core" / "ending.s"):
            if ogon in files:
                files.remove(ogon)
                files.append(ogon)
        files.append(main)
    return files


def defines(ctx) -> list[str]:
    import os  # noqa: PLC0415
    d = ["-DPROFILE_%s=1" % ctx.profile.upper(), "-DASSETS_%s=1" % ctx.assets.upper()]
    if ctx.debug:
        d.append("-DDEBUG=1")
    if ctx.media == "whd":
        d.append("-DWHDLOAD=1")                     # wersja WHDLoad (issue #35): bloki ifd WHDLOAD w startup.s, input.s, debug.s
    if ctx.test:
        d.append("-DTEST_BUILD=1")                  # programy testowe (--test): startup.s gasi silnik DF0 (bez disk_init)
    if ctx.low512 and not any(x.strip().split("=", 1)[0].strip() == "A500_512" for x in os.environ.get("SONIC_DEFINES", "").split(",")):
        d.append("-DA500_512=1")
    # SONIC_DEFINES="NAZWA=WART,NAZWA2" - dodatkowe definicje (testy gry: DEMO, TICK_END, STRESS_LATE, INPUT_SCRIPT, ...)
    for item in filter(None, (x.strip() for x in os.environ.get("SONIC_DEFINES", "").split(","))):
        d.append("-D" + (item if "=" in item else item + "=1"))
    # przebieg z tytulem (issue #5): FLOW_TITLE = rdzen konczy gre statusem ST_TITLE (game over, koniec dema), main.s zaczyna od tytulu.
    # Testy poziomu (INPUT_SCRIPT / DEMO w SONIC_DEFINES) startuja wprost od poziomu i zachowuja dotychczasowy przebieg po game over
    # (NO_TITLE); TITLE=1 w SONIC_DEFINES wlacza przebieg z tytulem takze w tych testach (start nadal od poziomu: NO_TITLE_START).
    names = {x.split("=")[0].strip() for x in os.environ.get("SONIC_DEFINES", "").split(",") if x.strip()}
    if not ctx.test:
        if "NO_RENDER_OPT" not in names:            # NO_RENDER_OPT=1 w SONIC_DEFINES: stan sprzed par. 2.18 (pomiar porownawczy)
            d.append("-DGLUE_PP_GATE=1")                # glue_build_bobs: BOB lata priorytetu tylko przy nalozeniu innego BOB-a (docs/pelna-gra.md par. 2.18)
            d.append("-DGLUE_PATCH_CACHE=1")            # glue_patch: pomija lata identyczna z ostatnio wyslana na tej pozycji (docs/pelna-gra.md par. 2.18)
        d.append("-DFLOW_ACTS=1")                   # rdzen z przebiegiem aktow (ST_NEXTLEVEL, flow_act); bramki rdzenia buduja bez tego
        level_test = bool(names & {"INPUT_SCRIPT", "DEMO"})
        if not level_test or "TITLE" in names:
            d.append("-DFLOW_TITLE=1")
        if level_test:
            d.append("-DNO_TITLE_START=1")
    extra = os.environ.get("SONIC_DEFINES", "").strip()
    if extra:
        ctx.out["sonic_defines"] = extra            # trafia do report.md (ADF z DEMO/STRESS nie jest wydaniem)
        ctx.log("      UWAGA: SONIC_DEFINES=%s (build testowy, nie do dist/)" % extra)
    return d


def obj_name(ctx, p: Path) -> str:
    return "_".join(p.relative_to(ctx.root).with_suffix("").parts)


def warn(ctx, r) -> None:
    """Wypisuje ostrzezenia vasm (wyjscie procesu), zeby nie ginely w buildzie."""
    out = (r.combined or "").strip()
    if out:
        for line in out.splitlines():
            ctx.log("      vasm: " + line)


def run(ctx) -> None:
    vasm = ctx.tool("vasm")
    inc = ctx.root / "include"
    common = ["-m68000", "-quiet", "-I", inc, "-I", ctx.root / "src", "-I", ctx.build_dir] + defines(ctx)

    # lint ASCII komentarzy (AGENTS.md par. 2): zrodla .s/.i w src/ i include/ (przy --test takze tests/) bez znakow spoza ASCII
    from build import BuildError  # noqa: PLC0415
    zle = []
    pliki = []
    for d in ("src", "include") + (("tests",) if getattr(ctx, "test", None) else ()):
        pliki += list((ctx.root / d).rglob("*.s")) + list((ctx.root / d).rglob("*.i"))
    for f in sorted(pliki):
        for n, line in enumerate(f.read_bytes().split(b"\n"), 1):     # bajty: wykrywa tez niepoprawny UTF-8
            if any(c > 127 for c in line):
                zle.append("%s:%d" % (f.relative_to(ctx.root), n))
    if zle:
        raise BuildError("znaki spoza ASCII w zrodlach asemblera (komentarze po polsku bez polskich znakow): " + ", ".join(zle[:10]))

    bb_src = ctx.root / "src" / "boot" / "bootblock.s"
    bb_bin = ctx.build_dir / "bootblock.bin"
    warn(ctx, ctx.run([vasm] + common + ["-Fbin", "-L", ctx.lst_dir / "bootblock.lst", "-o", bb_bin, bb_src]))
    ctx.out["bootblock"] = bb_bin
    ctx.log("      bootblock.bin: %d B" % bb_bin.stat().st_size)

    objs = []
    for s in sources(ctx):
        o = ctx.obj_dir / (obj_name(ctx, s) + ".o")
        warn(ctx, ctx.run([vasm] + common + ["-Fhunk", "-L", ctx.lst_dir / (obj_name(ctx, s) + ".lst"), "-o", o, s]))
        objs.append(o)
    ctx.out["objects"] = objs
    ctx.log("      %d plikow zrodlowych -> obiekty w %s" % (len(objs), ctx.obj_dir.relative_to(ctx.root)))
