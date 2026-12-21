"""Krok 50 - linker (vlink): obiekty hunk -> program w formacie Amiga Hunk + mapa.

vlink -bamigahunk -Rstd -s -M ... : bez symboli (-s), standardowe relokacje 32-bit (-Rstd), mapa (-M) na
stderr/stdout zapisywana do <program>.map. Po linkowaniu program jest walidowany przez tools/adf.py (check_hunks),
zeby blad formatu wyszedl od razu, a nie dopiero w bootblocku na emulatorze.
Wyniki do ctx.out: 'program' (Path), 'map' (Path), 'hunks' (lista slownikow check_hunks).
"""
from __future__ import annotations

NAME = "link (vlink)"


def run(ctx) -> None:
    import tools.adf as adf  # noqa: PLC0415
    from build import BuildError  # noqa: PLC0415

    vlink = ctx.tool("vlink")
    prog = ctx.build_dir / ("SonicAmi500" if not ctx.test else ctx.test)
    mapf = prog.with_name(prog.name + ".map")
    objs = ctx.out.get("objects")
    if not objs:
        raise BuildError("brak obiektow z kroku 40")
    r = ctx.run([vlink, "-bamigahunk", "-Rstd", "-s", "-M", "-o", prog] + objs)
    mapf.write_text(r.combined, encoding="utf-8", newline="\n")
    ctx.out["program"] = prog
    ctx.out["map"] = mapf
    try:
        hunks = adf.check_hunks(prog.read_bytes())
    except adf.HunkError as e:
        raise BuildError("program %s niezgodny z mini-loaderem: %s" % (prog.name, e)) from e
    ctx.out["hunks"] = hunks
    ctx.log("      %s: %d B, %d hunkow, mapa %s" % (prog.name, prog.stat().st_size, len(hunks), mapf.name))
