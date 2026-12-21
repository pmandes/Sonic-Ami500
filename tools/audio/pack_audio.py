#!/usr/bin/env python3
"""Skladanie zasobow audio: muzyka (SID), efekty (PSG), pula fal -> pliki w build/<profil>/assets/ (poza gitem).

Wyjscie (docs/audio.md):
  waves.bin        dane fal (Chip), tylko uzyte fale (--all-waves: caly katalog)
  waves_tab.bin    naglowek 12 B ("WTAB", pool_id.l, count.w, pad.w) + deskryptory fal: ptr.l (offset w waves.bin),
                   len_words.w, pad.w (8 B na fale; indeks * 8 w strumieniu). pool_id jest tez w .spm i sfx.bin
  music_XX.spm     strumienie muzyki; XX = najnizszy numer muzyki SMS utworu (bossy $0B-$0D = jeden plik music_0b.spm); AB_MUSIC
                   w banku audio jest indeksowany numerem SMS ($00-$14), wiele numerow moze wskazywac jeden plik
  sfx.bin          bank 35 efektow
  audio_manifest.json  rozmiary, petle, bledy stroju, ostrzezenia (do raportu)
  audio.i          stale dla asemblera (vasm, Motorola)

Kazdy zapisany plik jest od razu dekodowany i porownywany z wejsciem (dekoder kontrolny); niezgodnosc = blad.
"""
from __future__ import annotations

import json
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from tools.audio import psg2paula, sid2paula, spm, waves    # noqa: E402

SALVADOR = ROOT / ".toolchain" / "bin" / "salvador.exe"
PREBUILT = ROOT / "music"       # gotowy wynik konwersji SID/PSG -> Paula (w repo; zrodla SID i slad PSG sa tylko lokalnie)
PREBUILT_BANK = ("waves.bin", "waves_tab.bin", "sfx.bin", "audio_manifest.json", "audio.i")   # plus music_*.spm


def zx0_size(data: bytes) -> int | None:
    """Rozmiar po ZX0 (salvador -c: kompresja z kontrola strumienia); None, gdy brak narzedzia."""
    if not SALVADOR.is_file():
        return None
    with tempfile.TemporaryDirectory() as td:
        src, dst = Path(td) / "in.bin", Path(td) / "out.zx0"
        src.write_bytes(data)
        r = subprocess.run([str(SALVADOR), "-c", str(src), str(dst)], capture_output=True, text=True)
        if r.returncode or not dst.is_file():
            return None
        return dst.stat().st_size


def check_tracks(name: str, a: list, b: list) -> None:
    na, nb = spm.normalize(a), spm.normalize(b)
    if na != nb:
        i = next(k for k in range(len(na)) if na[k] != nb[k])
        raise RuntimeError(f"{name}: dekoder kontrolny != wejscie w ramce {i}: {na[i]} vs {nb[i]}")


def music_streams(sid_path, filt: bool, env_mode: str, subtunes=None) -> list:
    loops = sid2paula.load_loops()
    out = []
    for sub, nrs in sorted(sid2paula.music_files().items(), key=lambda kv: kv[1][0]):
        nr = nrs[0]                          # plik music_<najnizszy numer>.spm; pozostale numery (bossy $0B-$0D) wskazuja ten sam plik
        if subtunes is not None and sub not in subtunes:
            continue
        fr, loop_frame, source = sid2paula.tune_frames(sub, sid_path, loops)
        res = sid2paula.convert_frames(fr, filt=filt, env_mode=env_mode, loop_frame=loop_frame)
        out.append({"nr": nr, "nrs": nrs, "subtune": sub, "title": sid2paula.MUSIC_NAMES[sub], "res": res,
                    "loop_frame": loop_frame, "source": source})
    return out


def build_audio(out_dir, sid_path=None, ref=None, filt=True, env_mode="mean", prune=True, with_sfx=True, with_music=True,
                subtunes=None) -> dict:
    music = music_streams(sid_path, filt, env_mode, subtunes) if with_music else []
    effects = psg2paula.convert_all(ref) if with_sfx else []
    return write_assets(out_dir, music, effects, prune)


WAVES_MAX_BYTES = 65536     # bank fal musi miescic sie w jednym bloku 64 KiB (AERR_POOL64K w player.s)
HT_MUSIC_NR = 0x04          # numer muzyki SMS granej w hacktro (Scrap Brain Zone); tylko pakiet hacktro, nie bank gry
HT_FILES = (("htmus", "music_04.spm", 0), ("htwaves", "waves.bin", 1), ("htwtab", "waves_tab.bin", 0))   # nazwa zasobu, plik, Chip


def hacktro_item(sid_path, filt: bool = True, env_mode: str = "mean") -> dict:
    """Utwor hacktro (podutwor SID 6 = SMS $04, Scrap Brain Zone) jako element listy `music` dla write_assets."""
    sub = sid2paula.HACKTRO_SUBTUNE
    fr, loop_frame, source = sid2paula.tune_frames(sub, sid_path, sid2paula.load_loops())
    res = sid2paula.convert_frames(fr, filt=filt, env_mode=env_mode, loop_frame=loop_frame)
    return {"nr": HT_MUSIC_NR, "subtune": sub, "title": sid2paula.MUSIC_NAMES[sub], "res": res, "loop_frame": loop_frame, "source": source}


def write_hacktro(out_dir, item: dict) -> dict:
    """Pakiet audio hacktro: WLASNA pula fal (tylko fale tego utworu, wlasny pool_id), strumien i tablica fal.

    Wyjscie w <out_dir>/ht/ (pliki jak w write_assets, bez efektow) i kopie pod nazwami zasobow w <out_dir>:
    htmus.spm (pamiec ogolna, POOL_DATA), htwtab.bin (POOL_DATA), htwaves.bin (Chip, POOL_WAVES). Zwraca slownik:
    {'man': manifest write_assets, 'files': [{'name', 'path', 'chip', 'size'}]}. Pakiet jest wczytywany przed hacktro do pul,
    ktore sa wtedy puste (src/platform/hacktro.s), i nadpisywany przez zasoby gry."""
    out = Path(out_dir)
    man = write_assets(out / "ht", [item], [], prune=True)
    man.pop("pool", None)
    files = []
    for name, src, chip in HT_FILES:
        dst = out / (name + Path(src).suffix)
        shutil.copyfile(out / "ht" / src, dst)
        files.append({"name": dst.name, "path": dst, "chip": chip, "size": dst.stat().st_size})
    return {"man": man, "files": files}


def prebuilt_available(src=None) -> bool:
    """Czy katalog gotowych danych (domyslnie music/) ma komplet: bank gry, muzyke i pakiet hacktro (ht/)."""
    d = Path(src or PREBUILT)
    return (all((d / n).is_file() for n in PREBUILT_BANK) and any(d.glob("music_*.spm"))
            and all((d / "ht" / n).is_file() for n in ("waves.bin", "waves_tab.bin", "music_04.spm", "audio_manifest.json")))


def load_prebuilt(out_dir, src=None) -> tuple:
    """Zamiast konwersji: kopiuje gotowe pliki z music/ do <out_dir> (tak jak zapisalyby build_audio + write_hacktro).

    Zwraca (man, ht) jak build_audio / write_hacktro: manifesty z audio_manifest.json (bez klucza pool), pliki hacktro
    jako [{'name', 'path', 'chip', 'size'}]. Dane musza byc zgodne ze zrodlami (odswieza je tools/update_prebuilt.py)."""
    d, out = Path(src or PREBUILT), Path(out_dir)
    (out / "ht").mkdir(parents=True, exist_ok=True)
    for f in list(PREBUILT_BANK) + [p.name for p in sorted(d.glob("music_*.spm"))]:
        shutil.copyfile(d / f, out / f)
    for f in sorted((d / "ht").iterdir()):
        shutil.copyfile(f, out / "ht" / f.name)
    files = []
    for name, srcname, chip in HT_FILES:
        dst = out / (name + Path(srcname).suffix)
        shutil.copyfile(out / "ht" / srcname, dst)
        files.append({"name": dst.name, "path": dst, "chip": chip, "size": dst.stat().st_size})
    man = json.loads((d / "audio_manifest.json").read_text(encoding="utf-8"))
    hman = json.loads((d / "ht" / "audio_manifest.json").read_text(encoding="utf-8"))
    return man, {"man": hman, "files": files}


def export_prebuilt(dest, sid_path=None, ref=None) -> None:
    """Konwersja ze zrodel (SID + slad PSG + ROM SMS) do <dest> w ukladzie music/ (tools/update_prebuilt.py)."""
    dest = Path(dest)
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        build_audio(tmp, sid_path, ref)
        write_hacktro(tmp, hacktro_item(sid_path))
        if dest.exists():
            shutil.rmtree(dest)
        dest.mkdir(parents=True)
        for f in list(PREBUILT_BANK) + [p.name for p in sorted(tmp.glob("music_*.spm"))]:
            shutil.copyfile(tmp / f, dest / f)
        (dest / "ht").mkdir()
        for f in sorted((tmp / "ht").iterdir()):
            shutil.copyfile(f, dest / "ht" / f.name)


def write_assets(out_dir, music: list, effects: list, prune: bool = True) -> dict:
    """Zapisuje komplet plikow (patrz naglowek modulu); music = [{nr, subtune, title, res, loop_frame, source}]."""
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    used = set()
    for m in music:
        used |= set(m["res"].waves_used)
    used |= psg2paula.used_waves(effects)
    names = sorted(used, key=waves.sort_key) if prune else None
    pool = waves.build_pool(names)
    idx = pool["index"]
    inv = {i: n for n, i in idx.items()}
    (out / "waves.bin").write_bytes(pool["blob"])
    (out / "waves_tab.bin").write_bytes(pool["table"])
    man = {"waves": {"count": len(idx), "bytes": len(pool["blob"]), "table_bytes": len(pool["table"]), "pool_id": "%08X" % pool["pool_id"],
                     "pruned": prune},
           "music": [], "sfx": {}}
    if prune and used and len(pool["blob"]) == 0:
        raise RuntimeError("pusta pula fal")
    if len(pool["blob"]) > WAVES_MAX_BYTES:
        raise RuntimeError("pula fal %d B > 64 KiB (AUDxLCH to jedno slowo wyzszego adresu: caly bank w jednym bloku 64 KiB)" % len(pool["blob"]))
    # rozmiar pelny (kazda uzyta fala osobno) i po deduplikacji tresci (build_pool kopiuje identyczne fale raz): do raportu pul Chip
    full_bytes = sum(len(waves.wave_data(n)) for n in idx)
    man["waves"]["full_bytes"] = full_bytes
    man["waves"]["dedup_bytes"] = len(pool["blob"])
    # muzyka
    files = []
    for m in music:
        res = m["res"]
        data = spm.write_spm(res.tracks, m["loop_frame"], idx, pool["pool_id"])
        name = f"music_{m['nr']:02x}.spm"
        (out / name).write_bytes(data)
        rd = spm.read_spm(data, [inv[i] for i in range(len(idx))])
        for v in range(3):
            check_tracks(f"{name} glos {v}", res.tracks[v], rd["tracks"][v])
        if m["loop_frame"] is not None:                       # petla: ramki po koncu = ramki od loop_frame
            n, lf = res.frames, m["loop_frame"]
            for v in range(3):
                full = spm.decode_voice(data, rd["ofs"][v], rd["loop_ofs"][v], n + (n - lf), [inv[i] for i in range(len(idx))])
                check_tracks(f"{name} petla glos {v}", res.tracks[v][lf:], full[n:])
        files.append(name)
        man["music"].append({
            "file": name, "sms_nr": m["nr"], "sms_nrs": m.get("nrs", [m["nr"]]), "subtune": m["subtune"], "title": m["title"], "source": m["source"],
            "frames": res.frames, "loop_frame": m["loop_frame"], "bytes": len(data), "voice_bytes": rd["voice_bytes"],
            "zx0_bytes": zx0_size(data), "cents_max": round(res.cents_max, 2),
            "cents_mean": round(res.cents_sum / max(1, res.cents_n), 2),
            "filtered_frames": res.filtered_frames, "filter_unsupported_frames": res.filter_unsupported,
            "warnings": dict(res.warnings),
            "waves_used": len(res.waves_used)})
    # efekty
    if effects:
        data = spm.write_sfx_bank(effects, idx, pool["pool_id"])
        (out / "sfx.bin").write_bytes(data)
        rd = spm.read_sfx_bank(data, [len(e["track"]) for e in effects], [inv[i] for i in range(len(idx))])
        for e, r in zip(effects, rd):
            check_tracks(f"sfx {e['nr']:02X}", e["track"], r["track"])
            if r["prio"] != e["prio"]:
                raise RuntimeError("priorytet SFX po zapisie inny")
        man["sfx"] = {"file": "sfx.bin", "count": len(effects), "bytes": len(data), "zx0_bytes": zx0_size(data),
                      "effects": [{"nr": e["nr"], "prio": e["prio"], "channel": e["channel"], "frames": len(e["track"]),
                                   "loop_frame": e["loop_frame"], "bytes": r["bytes"], "warnings": e["warnings"]}
                                  for e, r in zip(effects, rd)]}
    man["waves"]["zx0_bytes"] = zx0_size(pool["blob"])
    (out / "audio_manifest.json").write_bytes((json.dumps(man, indent=1) + "\n").encode("utf-8"))     # LF takze na Windows
    inc = ["; audio.i - generowany przez tools/audio/pack_audio.py; nie edytowac",
           f"AUD_NWAVES        = {len(idx)}", f"AUD_WAVES_BYTES   = {len(pool['blob'])}",
           f"AUD_NSFX          = {len(effects)}", f"AUD_NMUSIC        = {len(music)}"]
    for i, m in enumerate(man["music"]):
        inc.append(f"AUD_MUSIC{i}_BYTES   = {m['bytes']}")
    if effects:
        inc.append(f"AUD_SFX_BYTES     = {man['sfx']['bytes']}")
    (out / "audio.i").write_bytes(("\n".join(inc) + "\n").encode("ascii"))
    man["pool"] = pool
    return man


def report_lines(man: dict) -> list:
    w = man["waves"]
    L = [f"fale: {w['count']} szt., {w['bytes']} B w Chip (ZX0 {w.get('zx0_bytes')}), tablica {w['table_bytes']} B"
         f" (bez deduplikacji tresci {w.get('full_bytes')} B; limit bloku 64 KiB = 65536 B)", "muzyka:"]
    for m in man["music"]:
        loop = f"petla od {m['loop_frame']}" if m["loop_frame"] is not None else "bez petli"
        nrs = "/".join("$%02X" % n for n in m.get("sms_nrs", [m["sms_nr"]]))
        L.append(f"  {nrs} {m['title']:<20} {m['frames']:5d} ramek ({m['frames'] / 50:5.1f} s, {loop}): "
                 f"{m['bytes']:6d} B, ZX0 {m['zx0_bytes']} B; glosy {m['voice_bytes']}; blad stroju maks {m['cents_max']} ct "
                 f"(sr. {m['cents_mean']}); filtr: {m['filtered_frames']} ramek, bez obslugi {m['filter_unsupported_frames']}; "
                 f"ostrzezenia {m['warnings'] or '-'}")
    s = man.get("sfx")
    if s:
        warn = sum(1 for e in s["effects"] if e["warnings"])
        L.append(f"efekty: {s['count']} szt., {s['bytes']} B, ZX0 {s['zx0_bytes']} B, z ostrzezeniami: {warn}")
    return L


def print_report(man: dict) -> None:
    print(chr(10).join(report_lines(man)))


def main_music(args, sid) -> int:
    """Wejscie z `sid2paula.py` (konwersja samej muzyki)."""
    if args.dump:
        fr = sid2paula.parse_dump(args.dump)
        res = sid2paula.convert_frames(fr, filt=args.filter == "on", env_mode=args.env)
        names = sorted(res.waves_used, key=waves.sort_key)
        pool = waves.build_pool(names)
        data = spm.write_spm(res.tracks, 0, pool["index"])
        out = Path(args.out)
        out.mkdir(parents=True, exist_ok=True)
        (out / f"{args.name}.spm").write_bytes(data)
        print(f"{args.name}: {res.frames} ramek, {len(data)} B (ZX0 {zx0_size(data)}), blad stroju maks "
              f"{res.cents_max:.2f} ct, ostrzezenia {dict(res.warnings) or '-'}")
        return 0
    man = build_audio(args.out, sid, filt=args.filter == "on", env_mode=args.env, with_sfx=False)
    print_report(man)
    return 0


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser(description="Muzyka + efekty + fale do jednego katalogu")
    ap.add_argument("--out", default=str(ROOT / "build" / "ocs" / "assets"))
    ap.add_argument("--sid")
    ap.add_argument("--ref")
    ap.add_argument("--filter", choices=("on", "off"), default="on")
    ap.add_argument("--env", choices=("mean", "end"), default="mean")
    ap.add_argument("--all-waves", action="store_true")
    a = ap.parse_args()
    man = build_audio(a.out, sid2paula.sid_file(a.sid), a.ref, a.filter == "on", a.env, not a.all_waves)
    print_report(man)
