"""Krok 60 - pakowanie zasobow na dyskietke (WP-P2): manifest -> ZX0 / raw -> ctx.out['disk_files'] (dla 70_adf.py).

Manifest to lista slownikow:
    {id: int, name: str, data: bytes | path: Path, memclass: 0|1 (1 = Chip), pack: 'auto' | 'zx0' | 'raw' | 'keep'}
Zrodla manifestu:
  - test (--test NAZWA): tests/platform/NAZWA/assets.py, funkcja manifest(ctx) -> lista (opcjonalna);
  - gra: ctx.out['disk_manifest'] (wypelniany przez kroki WP-P4/P5/P6; do czasu ich dostarczenia pusty).
Regula 'auto' (plan-platforma.md par. 2.5): ZX0, gdy stored/unpacked < 0,6, inaczej raw. 'zx0' wymusza ZX0 (test dekodera).
'keep': plik kompresowany ZX0 na hoscie, ale zapisany z kodekiem 0 (raw): loader kopiuje strumien bez dekompresji, a program
rozpakowuje go sam (np. obrazy scr_* trzymane spakowane w pamieci ogolnej); unpacked = dlugosc strumienia, orig = rozmiar po rozpakowaniu.
Kompresja ZX0 ma cache po sha256 tresci (build/cache/zx0/<sha256 tresci>-<sha256 salvadora>.zx0): ponowna budowa nie uruchamia salvadora
dla niezmienionych plikow (strumien z cache jest kontrolowany przy zapisie do cache, przy odczycie sprawdzana jest tylko sciezka dekodera
rozmiaru: zx0.analyze musi zwrocic dlugosc pliku).
Pliki aktow (wpis manifestu z flaga "act", krok 35) NIE wchodza do zajetosci zestawu rezydentnego: dla kazdego aktu (wiersz
ctx.out['act_table']) liczone sa dwie pule, tak jak laduje je act_load (docs/pelna-gra.md par. 1.5): POOL_ACT = dane aktu + muzyka,
POOL_CHIPGFX = komorki + BOB-y; w trybie bez zgodnosci (ctx.out['legacy_assets'] = False) na zestawie rezydentnym (znak wody puli).
Najgorszy akt idzie do wiersza raportu; przekroczenie znanej pojemnosci = blad budowy. ctx.out['act_pool_report'] = lista wierszy per akt.
Wynik: ctx.out['disk_files'] = [{id, data (zapisane bajty), codec, memclass, unpacked, delta}] + raport w logu.
"""
from __future__ import annotations

import hashlib
import importlib.util
import os
import sys
from pathlib import Path

NAME = "pakowanie zasobow (ZX0 / raw)"
RUN_IN_TEST = True


def _load_manifest(ctx) -> list[dict]:
    if ctx.test:
        p = ctx.root / "tests" / "platform" / ctx.test / "assets.py"
        if not p.is_file():
            return []
        spec = importlib.util.spec_from_file_location("test_assets_" + ctx.test, p)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return list(mod.manifest(ctx))
    return list(ctx.out.get("disk_manifest", []))


_SALV_HASH: dict[str, str] = {}


def _compress_cached(ctx, zx0, data: bytes) -> bytes:
    """zx0.compress z cache na dysku (klucz: sha256 tresci i sha256 pliku salvador - zmiana narzedzia uniewaznia cache)."""
    exe = Path(ctx.tool("salvador"))
    sh = _SALV_HASH.get(str(exe))
    if sh is None:
        sh = _SALV_HASH[str(exe)] = hashlib.sha256(exe.read_bytes()).hexdigest()[:16]
    d = ctx.root / "build" / "cache" / "zx0"
    f = d / ("%s-%s.zx0" % (hashlib.sha256(data).hexdigest(), sh))
    if f.is_file():
        packed = f.read_bytes()
        try:
            if zx0.analyze(packed)[0] == len(data):
                return packed
        except zx0.Zx0Error:
            pass
    packed = zx0.compress(data, exe)
    d.mkdir(parents=True, exist_ok=True)
    f.write_bytes(packed)
    return packed


def _pack_cached(ctx, zx0, data: bytes) -> dict:
    """zx0.pack (regula 'auto') z cache kompresji."""
    packed = _compress_cached(ctx, zx0, data)
    if len(packed) / len(data) < zx0.RATIO_THRESHOLD:
        unpacked, delta = zx0.analyze(packed)
        return {"codec": 1, "data": packed, "unpacked": unpacked, "delta": delta, "ratio": len(packed) / len(data)}
    return {"codec": 0, "data": bytes(data), "unpacked": len(data), "delta": 0, "ratio": 1.0}


def _seq_peak(start: int, files: list[tuple[int, int, int]], no64k: bool = False) -> tuple[int, int]:
    """Ladowanie plikow po kolei do puli od znaku wody `start`: [(unpacked, codec, delta)] -> (zajete, szczyt z buforem dekompresji)."""
    used, peak = start, start
    for unp, codec, delta in files:
        need = unp + (delta + 2 if codec else 0)
        if no64k:
            need *= 2
        peak = max(peak, used + need + (need & 1))
        used += (unp + 7) & ~7                                     # POOL_ALIGN = 8
    return used, peak


def _cap(f: dict) -> int:
    """Pojemnosc bufora pliku jak file_cap w assets.s: raw = unpacked, ZX0 = unpacked + delta + 2; parzysta."""
    c = f["unpacked"] + (f["delta"] + 2 if f["codec"] else 0)
    return (c + 1) & ~1


def _act_pools(ctx, files_by_id: dict[int, dict], caps: dict, pool_use: dict) -> list[dict]:
    """Zajetosc POOL_ACT i POOL_CHIPGFX dla kazdego aktu z ctx.out['act_table'] (kolejnosc plikow wiersza: data, cells, bobs, mus0, mus1)."""
    from build import BuildError  # noqa: PLC0415
    table = ctx.out.get("act_table") or {}
    pids = ctx.out.get("pool_ids") or {}
    if not table or not pids:
        return []
    legacy = bool(ctx.out.get("legacy_assets"))
    info = ctx.out.get("act_info", {})
    rows = []
    for lv, ids in sorted(table.items()):
        def seq(sel):
            return [(files_by_id[i]["unpacked"], files_by_id[i]["codec"], files_by_id[i]["delta"]) for i in sel if i]
        # znak wody puli po zestawie rezydentnym: tylko poza trybem zgodnosci (w nim pule aktu leza obok starych plikow GHZ1)
        w_act = 0 if legacy else pool_use.get((False, pids["act"]), [0, 0])[0]
        w_chip = 0 if legacy else pool_use.get((False, pids["chipgfx"]), [0, 0])[0]
        w_x = 0 if legacy else pool_use.get((False, pids.get("chipx")), [0, 0])[0]
        # act_load (src/platform/assets.s): POOL_ACT = DATA od znaku wody w gore + MUS0 i MUS1 od konca w dol (kazdy ZX0 z buforem unpacked+delta+2,
        # adres w dol zaokraglony do 8 B); POOL_CHIPX = CELLS od bazy; POOL_CHIPGFX = BOBS od konca w dol
        cap = lambda i: _cap(files_by_id[i]) if i else 0                    # noqa: E731
        a_peak = w_act + cap(ids[0]) + sum((cap(i) + 7) & ~7 for i in (ids[3], ids[4]) if i)
        a_used = w_act + ((files_by_id[ids[0]]["unpacked"] + 7) & ~7) + sum((cap(i) + 7) & ~7 for i in (ids[3], ids[4]) if i)
        x_peak = w_x + cap(ids[1])
        c_peak = w_chip + ((cap(ids[2]) + 7) & ~7)
        rows.append({"level": lv, "name": info.get(lv, {}).get("name", "$%02X" % lv), "act_used": a_used, "act_peak": a_peak,
                     "chip_used": c_peak, "chip_peak": c_peak, "chipx_peak": x_peak,
                     "data": files_by_id[ids[0]]["unpacked"], "cells": files_by_id[ids[1]]["unpacked"], "bobs": files_by_id[ids[2]]["unpacked"],
                     "music": sum(files_by_id[i]["unpacked"] for i in ids[3:5] if i)})
    over = []
    for key, nm in (("act_peak", "act"), ("chipx_peak", "chipx"), ("chip_peak", "chipgfx")):
        cap_name, cap = caps.get(pids[nm], ("pool%d" % pids[nm], 0, False))[:2]
        w = max(rows, key=lambda r: r[key])
        ctx.log("      %-12s najgorszy akt $%02X %-7s %7d B (szczyt)%s" % (cap_name, w["level"], w["name"], w[key],
                                                                        (" z %d B (%.1f %%)" % (cap, 100.0 * w[key] / cap)) if cap else " (pojemnosc nieznana)"))
        if cap and not legacy:
            over += [(cap_name, r, key, cap) for r in rows if r[key] > cap]
    if over:
        # NIE ucinamy po cichu: wszystkie akty ponad pojemnoscia z rozmiarem i propozycja (docs/pelna-gra.md par. 2)
        msg = ["akt $%02X %s: %s %d B > %d B (nadmiar %d B; dane %d, komorki %d, BOB %d, muzyka %d)" % (
            r["level"], r["name"], nm, r[key], cap, r[key] - cap, r["data"], r["cells"], r["bobs"], r["music"]) for nm, r, key, cap in over]
        hint = ("Propozycje: (1) klatki bossa (SPRTAB_boss_generic_fly_out = 11 klatek x ~2,8 KiB) tylko w pliku BOB bossa ladowanym w chwili walki "
                "(drugi plik bob), (2) zestawy 2/3 (boss, zwierzeta) tylko w akcie 3, (3) odbicia hflip / ikony liczone w locie, (4) wieksza pula.")
        ctx.out["pool_overflow"] = msg
        if os.environ.get("SONIC_POOL_REPORT_ONLY", "").strip() not in ("", "0"):
            for m_ in msg:
                ctx.log("      !!! PRZEPELNIENIE (SONIC_POOL_REPORT_ONLY): " + m_)
            ctx.log("      " + hint)
        else:
            raise BuildError("pule aktow za male:\n  " + "\n  ".join(msg) + "\n" + hint)
    return rows


def run(ctx) -> None:
    sys.path.insert(0, str(ctx.root))
    from tools import zx0  # noqa: PLC0415
    from build import BuildError  # noqa: PLC0415

    manifest = _load_manifest(ctx)
    files = []
    pool_use: dict = {}
    seg_use: dict = {}                                            # POOL_DATA: zajetosc segmentow
    caps = ctx.out.get("pool_caps", {})
    ids = set()
    tot_unp = tot_stored = 0
    low_game = bool(getattr(ctx, "low512", False) and not ctx.test)
    for m in manifest:
        fid = int(m["id"])
        if fid in ids or not (0 < fid < 0x10000):
            raise BuildError("manifest: zly lub powtorzony id %s" % fid)
        ids.add(fid)
        data = Path(m["path"]).read_bytes() if "path" in m else bytes(m["data"])
        mode = m.get("pack", "auto")
        try:
            if mode == "raw":
                r = {"codec": 0, "data": data, "unpacked": len(data), "delta": 0, "ratio": 1.0}
            elif mode == "keep":
                packed = _compress_cached(ctx, zx0, data)
                r = {"codec": 0, "data": packed, "unpacked": len(packed), "delta": 0, "ratio": len(packed) / len(data), "orig": len(data)}
            elif mode == "zx0":
                packed = _compress_cached(ctx, zx0, data)
                u, d = zx0.analyze(packed)
                r = {"codec": 1, "data": packed, "unpacked": u, "delta": d, "ratio": len(packed) / len(data)}
            else:
                r = _pack_cached(ctx, zx0, data)
        except zx0.Zx0Error as e:
            raise BuildError("plik %d (%s): %s" % (fid, m.get("name", "?"), e)) from e
        ukey = (bool(m.get("ht")), m.get("pool"))                  # pakiet hacktro (flaga ht) liczony osobno: laduje sie przed zestawem gry
        if not low_game and m.get("pool") is not None and not m.get("act"):  # 512 ma inne pule i czasy zycia
            used = pool_use.setdefault(ukey, [0, 0])
            need = r["unpacked"] + (r["delta"] + 2 if r["codec"] else 0)
            segs = (ctx.out.get("pool_segments") or {}).get(m["pool"])
            if segs:                                              # POOL_DATA: dwa segmenty, plik nie dzieli sie (assets_load: pierwszy, w ktorym sie miesci)
                need += need & 1
                st = seg_use.setdefault(ukey, [0] * len(segs))
                for k, (sname, ssize) in enumerate(segs):
                    if st[k] + need <= ssize:
                        st[k] += (r["unpacked"] + 7) & ~7
                        used[0] += (r["unpacked"] + 7) & ~7
                        used[1] = max(used[1], used[0])
                        break
                else:
                    raise BuildError("plik %d (%s): %d B nie miesci sie w zadnym segmencie %s (zajete: %s)" % (
                        fid, m.get("name", ""), need, m["pool"], ", ".join("%s %d/%d" % (n, u, z) for (n, z), u in zip(segs, st))))
                need = -1
            else:
                pass
            if need >= 0:
                if caps.get(m["pool"], ("", 0, False))[2]:
                    need *= 2                                     # PTF_NO64K: najgorzej wskaznik skacze o cale 'need' (granica 64 KiB)
                used[1] = max(used[1], used[0] + need + (need & 1))   # szczyt: pula + bufor tego pliku
                used[0] += (r["unpacked"] + 7) & ~7               # POOL_ALIGN = 8
        files.append({"id": fid, "data": r["data"], "codec": r["codec"], "memclass": int(m.get("memclass", 0)),
                      "unpacked": r["unpacked"], "delta": r["delta"], "orig": r.get("orig", r["unpacked"]), "name": m.get("name", "")})
        tot_unp += r["unpacked"]
        tot_stored += len(r["data"])
        ctx.log("      plik %3d %-14s %-4s %7d -> %7d B (%5.1f %%) delta %d%s" % (
            fid, m.get("name", ""), "ZX0" if r["codec"] else ("keep" if mode == "keep" else "raw"), r["unpacked"], len(r["data"]),
            100.0 * len(r["data"]) / max(1, r["unpacked"]), r["delta"], " Chip" if m.get("memclass") else ""))
    ctx.out["disk_files"] = files
    if low_game:
        from tools.low512_pools import validate  # noqa: PLC0415
        try:
            low = validate(files, manifest, ctx.out.get("act_table") or {}, ctx.out.get("act_info") or {},
                           (ctx.root / "include" / "gen" / "coredata.i").read_text(encoding="utf-8"),
                           ctx.out["low512_layout"])
        except ValueError as e:
            raise BuildError("pule A500 512 KiB: %s" % e) from e
        ctx.out["low512_pools"] = low
        for row in low["pools"]:
            ctx.log("      512 %-22s %7d B (szczyt %7d) z %7d B" % (row["pool"], row["used"], row["peak"], row["cap"]))
        worst = max(low["acts"], key=lambda r: r["total"])
        ctx.log("      512 najwiekszy akt $%02X %s: %d / %d B" % (worst["level"], worst["name"], worst["total"], worst["limit"]))
        ctx.log("      razem %d plikow: %d -> %d B" % (len(files), tot_unp, tot_stored))
        return
    rows = []
    for (is_ht, pid), (used, peak) in sorted((k, v) for k, v in pool_use.items() if k[1] is not None):
        name, cap = caps.get(pid, ("pool%s" % pid, 0, False))[:2]
        name = ("HT " + name) if is_ht else name                   # "HT <pula>" = pakiet muzyki hacktro (puste pule przed zestawem gry)
        rows.append({"pool": name, "used": used, "peak": peak, "cap": cap})
        ctx.log("      pula %-13s %7d B (szczyt %7d) z %7d B (%4.1f %%)" % (name, used, peak, cap, 100.0 * peak / cap if cap else 0))
        if cap and peak > cap:
            raise BuildError("pula %s za mala: wymagane %d B, pojemnosc %d B (include/pools.i)" % (name, peak, cap))
    for (is_ht, pid), st in sorted(seg_use.items()):
        segs = ctx.out["pool_segments"][pid]
        ctx.log("      segmenty %s%s: %s" % ("HT " if is_ht else "", caps[pid][0], ", ".join("%s %d z %d B" % (n, u, z) for (n, z), u in zip(segs, st))))
    arows = _act_pools(ctx, {f["id"]: f for f in files}, caps, pool_use)
    if arows:
        w = max(arows, key=lambda r: r["act_peak"])
        rows.append({"pool": "POOL_ACT (najgorszy akt $%02X %s)" % (w["level"], w["name"]), "used": w["act_used"], "peak": w["act_peak"],
                     "cap": caps.get((ctx.out.get("pool_ids") or {}).get("act"), ("", 0, False))[1]})
        w = max(arows, key=lambda r: r["chipx_peak"])
        rows.append({"pool": "POOL_CHIPX (najgorszy akt $%02X %s)" % (w["level"], w["name"]), "used": w["chipx_peak"], "peak": w["chipx_peak"],
                     "cap": caps.get((ctx.out.get("pool_ids") or {}).get("chipx"), ("", 0, False))[1]})
        w = max(arows, key=lambda r: r["chip_peak"])
        rows.append({"pool": "POOL_CHIPGFX (najgorszy akt $%02X %s)" % (w["level"], w["name"]), "used": w["chip_used"], "peak": w["chip_peak"],
                     "cap": caps.get((ctx.out.get("pool_ids") or {}).get("chipgfx"), ("", 0, False))[1]})
    ctx.out["act_pool_report"] = arows
    ctx.out["pool_report"] = rows
    if files:
        ctx.log("      razem %d plikow: %d -> %d B" % (len(files), tot_unp, tot_stored))
    else:
        ctx.log("      brak manifestu zasobow - pusty katalog")
