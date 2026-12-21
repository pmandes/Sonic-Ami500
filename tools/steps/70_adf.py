"""Krok 70 - obraz ADF: bootblock + program (+ zasoby z ctx.out['disk_files']) -> ADF, walidacja hunkow.

Zasoby (krok 60, WP-P2) przekazywane jako lista slownikow {id, data, codec, memclass, unpacked, delta}.
Gra: sprawdza, ze DIR_BYTES + program >= POOL_CHIPX_SIZE (bufor bootblocka = pula POOL_CHIPX po disk_init).
Wyjscie: ctx.adf_path (gra: dist/<profil>/SonicAmi500-<profil>.adf; test: build/tests/NAZWA.adf).
"""
from __future__ import annotations

NAME = "obraz ADF"


def run(ctx) -> None:
    import tools.adf as adf  # noqa: PLC0415
    from build import BuildError  # noqa: PLC0415

    for k in ("bootblock", "program"):
        if k not in ctx.out:
            raise BuildError("brak artefaktu '%s' (kroki 40/50)" % k)
    try:
        img = adf.build_adf(ctx.out["bootblock"].read_bytes(), ctx.out["program"].read_bytes(),
                            ctx.out.get("disk_files", []),
                            # gra: bufor bootblocka (katalog + program) staje sie POOL_CHIPX (include/pools.i); programy testowe jej nie uzywaja
                            min_buf=None if ctx.test or ctx.low512 else adf.pools_const("POOL_CHIPX_SIZE"))
    except adf.AdfError as e:
        raise BuildError("ADF: %s" % e) from e
    ctx.adf_path.parent.mkdir(parents=True, exist_ok=True)
    ctx.adf_path.write_bytes(img)
    ctx.out["adf"] = ctx.adf_path
    info = adf.parse_adf(img)
    b = info["bootblock"]
    ctx.log("      %s: suma bootblocka %s, kod bootblocka %d B, program %d B (%d sektorow)" % (
        ctx.adf_path.name, "OK" if b["valid"] else "ZLA", b["code_bytes"], b["prog_len"], b["prog_len"] // adf.SECTOR))
    if not (b["valid"] and b["sum_ok"]):
        raise BuildError("ADF: niepoprawna suma bootblocka lub obrazu programu")
