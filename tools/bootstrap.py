"""Bootstrap budowy od zera: sprawdza narzedzia, brakujace pobiera do .toolchain/ (z kontrola SHA-256), przygotowuje .venv.

Uzycie (zwykle przez tools\\build.cmd):
    python tools/bootstrap.py [--check] [--no-rom] [cel]
    cel: release (domyslnie: ADF 1 MiB + ADF 512 KiB + LHA WHDLoad), adf, adf512, whd, albo 'tools' (tylko bootstrap)
    --check   tylko sprawdz i pokaz, co jest/czego brakuje (bez pobierania i budowy)
    --no-rom  nie wymagaj ROM-u SMS (sam bootstrap narzedzi)

Czego NIE pobiera: ROM-u Sega Master System. Uzytkownik kladzie go w assets/rom/sms/ pod dowolna nazwa *.sms; plik jest
rozpoznawany po SHA-256 (ROM_SHA256 ponizej), a jego sciezka trafia do budowy w zmiennej SONIC_ROM (tools/sms/rom.py).
Brak ROM-u albo zla suma = komunikat i stop (przed jakimkolwiek pobieraniem).
Komunikaty dla uzytkownika sa po angielsku (repo publiczne); komentarze i docstringi po polsku, ASCII.

Narzedzia i kolejnosc szukania (pierwsze znalezione wygrywa):
    zmienne srodowiskowe (VASM, VLINK, SALVADOR, WHDLOAD_DEV, NDK_INCLUDE_I)
    -> local/paths.json (repo deweloperskie; klucze vasm, vlink, salvador, whdload_dev, ndk_include_i)
    -> .toolchain/ (pobrane przez bootstrap; w .gitignore)
    -> PATH (tylko vasm, vlink, salvador).
Pobrania trafiaja do .toolchain/dl/ (kazde pod przypieta suma), rozpakowane narzedzia do .toolchain/bin/, naglowki
do .toolchain/whdload/ i .toolchain/ndk/, przenosny Python (gdy brak odpowiedniego) do .toolchain/python/.
Rozpakowane pliki sa rejestrowane w .toolchain/manifest.json (suma SHA-256); drugie uruchomienie nie laczy sie z siecia.

vasm i vlink: oficjalne binarki autora. Gdy ich suma jest inna niz przypieta (autor wydal nowa wersje; host trzyma tylko
najnowsza) albo ustawiono SONIC_BOOTSTRAP_FROM_SOURCE=1, bootstrap buduje je ze zrodel przypietych w commitach lusterek
GitHub (vasm 2.0b, vlink 0.17a) przenosnym kompilatorem w64devkit (gcc + make, 7z SFX z GitHub Releases, przypieta suma).
Wynik budowy jest bajt w bajt ten sam co z binarkami (sprawdzone na ADF wydania 1.0).
SONIC_BOOTSTRAP_ACCEPT_HASH=1 przyjmuje pobrany plik o innej sumie (reczna furtka, na wlasne ryzyko).

Modul uzywa wylacznie biblioteki standardowej (dziala pod dowolnym Pythonem 3.9+), poza budowa wlasciwa.
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLCHAIN = ROOT / ".toolchain"
DL = TOOLCHAIN / "dl"
BIN = TOOLCHAIN / "bin"
SRC = TOOLCHAIN / "src"
MANIFEST = TOOLCHAIN / "manifest.json"
VENV = ROOT / ".venv"
REQUIREMENTS = ROOT / "requirements.txt"

ROM_DIR = ROOT / "assets" / "rom" / "sms"
ROM_SIZE = 262144
ROM_SHA256 = "6ad738965ece231427ee046b9905cfee470d5c01220afdd934da4673e4a2458b"

PY_MIN, PY_MAX = (3, 11), (3, 14)         # przetestowany zakres Pythona (numpy 2.5.5 ma do niego kola)

# --- przypiete pobrania: nazwa -> (url, SHA-256, plik w dl/, opis) ---
PINS = {
    "python": ("https://api.nuget.org/v3-flatcontainer/python/3.14.3/python.3.14.3.nupkg",
               "ef63a18b486268cbfd1fa59e7b6094c42521b25f0184af8b267e1718dd0cb3a5", "python.3.14.3.nupkg",
               "portable CPython 3.14.3 from python.org (NuGet package, includes pip and venv)"),
    "vasm": ("http://sun.hasenbraten.de/vasm/bin/rel/vasmm68k_mot_win32.zip",
             "47fd3c4691f87932f45b5cdd664ac64d160b8f051862932e8d7c8f3d0826604a", "vasmm68k_mot_win32.zip",
             "official vasm 2.0f binary from the author"),
    "vlink": ("http://sun.hasenbraten.de/vlink/bin/rel/vlink_Win64.zip",
              "9480899e4fe5a0bc5d120dc1fbe2b4a244ae0a92dab5105a3c4019e9c855f24b", "vlink_Win64.zip",
              "official vlink 0.18a binary from the author"),
    "salvador": ("https://github.com/emmanuel-marty/salvador/releases/download/1.4.2/salvador_win64_1.4.2.zip",
                 "50f20b55cea86b101d2c04006674c3b4067bdd37a36cf829174db4675d200d0e", "salvador_win64_1.4.2.zip",
                 "salvador 1.4.2 (ZX0 compressor) from GitHub releases"),
    "whdload": ("https://whdload.de/whdload/WHDLoad_dev.lha",
                "f43ca6e5abc228f37d561d3772aa0fa791e900a90a39a0e87b3f78711448d1f4", "WHDLoad_dev.lha",
                "WHDLoad DEV 20.1 (only Include/ is used; license: All Rights Reserved, not redistributed)"),
    "ndk": ("https://aminet.net/dev/misc/NDK3.2.lha",
            "96cabd4ad683dced632e147bf86dee0f50dcb1254386216c25c362916a6409bb", "NDK3.2.lha",
            "AmigaOS NDK 3.2 R4 from Aminet (only Include_I/ is used)"),
    # zrodla i kompilator dla sciezki awaryjnej (vasm/vlink ze zrodel)
    "vasm_src": ("https://github.com/mheyer32/vasm/archive/bb048d9d3cf54d5e38c643182a0ff55b552f65be.zip",
                 "709026f3657ca4fabc72050c423a17e9923c586ed8ddfb99cb0ffb2c942bfad6", "vasm-bb048d9.zip",
                 "vasm 2.0b sources (GitHub mirror mheyer32/vasm, commit bb048d9d)"),
    "vlink_src": ("https://github.com/Leffmann/vlink/archive/d78459de313df5fd850f4c240aad8b00b65526ac.zip",
                  "eca994897c6fbaff95379ee08f3e1cd4a886dcefcd0e723110f99e815125d5ca", "vlink-d78459d.zip",
                  "vlink 0.17a sources (GitHub mirror Leffmann/vlink, commit d78459de)"),
    "w64devkit": ("https://github.com/skeeto/w64devkit/releases/download/v2.12.1/w64devkit-x64-2.12.1.7z.exe",
                  "4b83a2d99084cd47a63d7845cfcf6cb21423a2b941ef59f7b17d152d82e3333a", "w64devkit-x64-2.12.1.7z.exe",
                  "portable C compiler w64devkit 2.12.1 (gcc + make), about 70 MB"),
}
# Adresy zapasowe (ten sam plik, ta sama przypieta suma), gdy serwer z PINS nie odpowiada
MIRRORS = {
    "ndk": ("https://ftp.fau.de/aminet/dev/misc/NDK3.2.lha",),
}

# Plik wykonywalny w archiwum -> nazwa docelowa w .toolchain/bin
EXE = {"vasm": ("vasmm68k_mot.exe", "vasmm68k_mot.exe"), "vlink": ("vlink.exe", "vlink.exe"),
       "salvador": ("salvador.exe", "salvador.exe")}
ENV_NAMES = {"vasm": "VASM", "vlink": "VLINK", "salvador": "SALVADOR"}
PATH_NAMES = {"vasm": "vasmm68k_mot", "vlink": "vlink", "salvador": "salvador"}
# Budowa ze zrodel: (argumenty make, plik wynikowy)
SRC_BUILD = {"vasm": (["CPU=m68k", "SYNTAX=mot"], "vasmm68k_mot.exe"),
             "vlink": (["CONFIG=-include sys/stat.h -include io.h"], "vlink.exe")}


class BootstrapError(Exception):
    """Blad przygotowania srodowiska (komunikat dla uzytkownika, po angielsku)."""


class HashMismatch(BootstrapError):
    """Pobrany plik ma inna sume SHA-256 niz przypieta (u zrodla pojawila sie inna wersja)."""


def say(msg: str) -> None:
    print("[bootstrap] " + msg, flush=True)


# ------------------------------------------------------------------------------------------- pomocnicze

def sha256_file(p: Path) -> str:
    """SHA-256 pliku (bloki 1 MiB)."""
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_manifest() -> dict:
    """Wczytuje rejestr rozpakowanych plikow (pusty slownik, gdy brak lub uszkodzony)."""
    try:
        return json.loads(MANIFEST.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_manifest(m: dict) -> None:
    TOOLCHAIN.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(m, indent=1, sort_keys=True) + "\n", encoding="utf-8", newline="\n")


def paths_json() -> dict:
    """local/paths.json (repo deweloperskie) albo {}."""
    try:
        return json.loads((ROOT / "local" / "paths.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def download(key: str) -> Path:
    """Zwraca sciezke pliku z dl/; pobiera, jesli go nie ma (lub ma zla sume). Kontrola przypietej sumy SHA-256.

    Inna suma u zrodla = HashMismatch (wywolujacy moze przejsc na budowe ze zrodel); SONIC_BOOTSTRAP_ACCEPT_HASH=1
    przyjmuje taki plik z ostrzezeniem.
    """
    url, want, name, note = PINS[key]
    DL.mkdir(parents=True, exist_ok=True)
    dest = DL / name
    if dest.is_file():
        if sha256_file(dest) == want:
            return dest
        say("%s: checksum of the file in dl/ differs from the pinned one, downloading again" % name)
        dest.unlink()
    say("downloading %s (%s)" % (name, note))
    part = dest.with_name(name + ".part")
    last = None
    for n, src in enumerate((url,) + MIRRORS.get(key, ())):     # najpierw adres glowny, potem lustra
        if n:
            say("  trying a mirror: %s" % src)
        for attempt in range(1, 4):
            try:
                req = urllib.request.Request(src, headers={"User-Agent": "sonic-ami500-bootstrap"})
                with urllib.request.urlopen(req, timeout=60) as r, open(part, "wb") as f:
                    shutil.copyfileobj(r, f, 1 << 20)
                last = None
                break
            except (urllib.error.URLError, OSError, TimeoutError) as e:
                last = e
                say("  attempt %d failed: %s" % (attempt, e))
                time.sleep(2 * attempt)
        if last is None:
            break
    if last is not None:
        raise BootstrapError("cannot download %s: %s\n  Download it manually and put it into %s as %s (SHA-256 %s)."
                             % (" or ".join((url,) + MIRRORS.get(key, ())), last, DL, name, want))
    got = sha256_file(part)
    if got != want:
        if os.environ.get("SONIC_BOOTSTRAP_ACCEPT_HASH") == "1":
            say("WARNING: %s has SHA-256 %s instead of the pinned %s (accepted by SONIC_BOOTSTRAP_ACCEPT_HASH)" % (name, got, want))
        else:
            part.unlink()
            raise HashMismatch("%s has an unexpected SHA-256:\n  got      %s\n  expected %s" % (name, got, want))
    part.replace(dest)
    say("  %s: %d bytes, SHA-256 OK" % (name, dest.stat().st_size))
    return dest


def run_quiet(cmd: list, timeout: int = 60, env: dict | None = None) -> str:
    """Uruchamia program (np. `vasm` bez argumentow) i zwraca polaczone wyjscie; '' przy bledzie uruchomienia."""
    try:
        r = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, timeout=timeout,
                           encoding="utf-8", errors="replace", stdin=subprocess.DEVNULL, env=env)
        return (r.stdout or "") + (r.stderr or "")
    except (OSError, subprocess.SubprocessError):
        return ""


# -------------------------------------------------------------------------------------------- ROM SMS

def find_rom() -> Path | None:
    """Plik w assets/rom/sms/ (dowolna nazwa *.sms) albo SONIC_ROM o rozmiarze i SHA-256 wlasciwego ROM-u."""
    cands = []
    if os.environ.get("SONIC_ROM"):
        cands.append(Path(os.environ["SONIC_ROM"]))
    if ROM_DIR.is_dir():
        cands.extend(sorted(ROM_DIR.glob("*.sms")))
    for c in cands:
        if c.is_file() and c.stat().st_size == ROM_SIZE and sha256_file(c) == ROM_SHA256:
            return c.resolve()
    return None


def check_rom() -> Path:
    """Zwraca sciezke ROM-u albo BootstrapError z opisem (jak check_rom.py w porcie Atari)."""
    rom = find_rom()
    if rom is not None:
        say("SMS ROM OK: %s" % rom.name)
        return rom
    lines = ["Sega Master System ROM of Sonic The Hedgehog not found.",
             "  Put your own ROM dump (*.sms, any file name) into: %s" % ROM_DIR,
             "  Expected ROM: Sonic The Hedgehog (USA, Europe, Brazil), %d bytes" % ROM_SIZE,
             "  Expected SHA-256: %s" % ROM_SHA256,
             "  The ROM is not included in this repository and is never downloaded."]
    for p in (sorted(ROM_DIR.glob("*.sms")) if ROM_DIR.is_dir() else []):
        lines.append("  %s: SHA-256 %s - wrong ROM version" % (p.name, sha256_file(p)))
    raise BootstrapError("\n".join(lines))


# --------------------------------------------------------------------------------------- narzedzia exe

def find_exe(name: str) -> tuple[Path | None, str]:
    """Szuka narzedzia (vasm/vlink/salvador). Zwraca (sciezka, zrodlo). Zmienna srodowiskowa z blednym plikiem = blad."""
    env = os.environ.get(ENV_NAMES[name])
    if env:
        p = Path(env)
        if not p.is_file():
            raise BootstrapError("environment variable %s points to a missing file: %s" % (ENV_NAMES[name], env))
        return p.resolve(), "variable %s" % ENV_NAMES[name]
    pj = paths_json().get(name)
    if pj and Path(pj).is_file():
        return Path(pj).resolve(), "local/paths.json"
    p = BIN / EXE[name][1]
    if p.is_file():
        return p, ".toolchain/bin"
    w = shutil.which(PATH_NAMES[name])
    return (Path(w), "PATH") if w else (None, "")


def ensure_compiler(man: dict) -> Path:
    """Katalog bin przenosnego kompilatora w64devkit (gcc, make); pobiera i rozpakowuje (SFX 7z), jesli go brak."""
    kit = TOOLCHAIN / "w64devkit"
    gcc = kit / "bin" / "gcc.exe"
    if gcc.is_file() and man.get("w64devkit", {}).get("archive_sha256") == PINS["w64devkit"][1]:
        return kit / "bin"
    arc = download("w64devkit")
    if kit.exists():
        shutil.rmtree(kit)
    say("unpacking the portable C compiler (w64devkit) into %s" % kit)
    r = subprocess.run([str(arc), "-o" + str(TOOLCHAIN), "-y"], stdout=subprocess.DEVNULL, stdin=subprocess.DEVNULL)
    if r.returncode or not gcc.is_file():
        raise BootstrapError("unpacking w64devkit failed (exit code %d)" % r.returncode)
    man["w64devkit"] = {"archive_sha256": PINS["w64devkit"][1], "files": {}}
    save_manifest(man)
    return kit / "bin"


def build_from_source(name: str, man: dict) -> Path:
    """Buduje vasm albo vlink ze zrodel przypietego commitu przenosnym gcc; zwraca sciezke pliku w .toolchain/bin."""
    args, out = SRC_BUILD[name]
    key = name + "_src"
    say("building %s from source (pinned GitHub mirror commit) with the portable C compiler" % name)
    gccbin = ensure_compiler(man)
    arc = download(key)
    dest = SRC / name
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    with zipfile.ZipFile(arc) as z:                   # archiwum GitHub ma jeden katalog nadrzedny: zdejmij go
        for info in z.infolist():
            parts = Path(info.filename).parts[1:]
            if not parts or info.is_dir():
                continue
            tgt = dest.joinpath(*parts)
            tgt.parent.mkdir(parents=True, exist_ok=True)
            tgt.write_bytes(z.read(info))
    env = dict(os.environ)
    env["PATH"] = str(gccbin) + os.pathsep + env.get("PATH", "")
    r = subprocess.run([str(gccbin / "make.exe"), *args], cwd=str(dest), env=env, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, errors="replace")
    if r.returncode or not (dest / out).is_file():
        raise BootstrapError("building %s from source failed (exit code %d):\n%s" % (name, r.returncode, r.stdout[-3000:]))
    BIN.mkdir(parents=True, exist_ok=True)
    dst = BIN / EXE[name][1]
    shutil.copyfile(dest / out, dst)
    man[name] = {"archive_sha256": PINS[key][1], "built_from_source": True, "files": {"bin/" + EXE[name][1]: sha256_file(dst)}}
    save_manifest(man)
    return dst


def install_exe(name: str, man: dict) -> Path:
    """Instaluje narzedzie: oficjalna binarka; przy innej sumie (albo SONIC_BOOTSTRAP_FROM_SOURCE=1) budowa ze zrodel."""
    if name in SRC_BUILD and os.environ.get("SONIC_BOOTSTRAP_FROM_SOURCE") == "1":
        say("SONIC_BOOTSTRAP_FROM_SOURCE=1: %s will be built from source" % name)
        return build_from_source(name, man)
    try:
        arc = download(name)
    except HashMismatch as e:
        if name not in SRC_BUILD:
            raise BootstrapError("%s\n  The upstream file changed. Check the new version and update PINS in tools/bootstrap.py." % e)
        say("the official %s binary changed upstream (new release), so the pinned checksum no longer matches:\n  %s" %
            (name, str(e).replace("\n", "\n  ")))
        say("falling back to building %s from the pinned source commit (same output as the pinned release)" % name)
        return build_from_source(name, man)
    member, target = EXE[name]
    BIN.mkdir(parents=True, exist_ok=True)
    dst = BIN / target
    with zipfile.ZipFile(arc) as z:
        names = {Path(n).name: n for n in z.namelist()}
        if member not in names:
            raise BootstrapError("%s: %s not found in the archive" % (arc.name, member))
        dst.write_bytes(z.read(names[member]))
    man[name] = {"archive_sha256": PINS[name][1], "files": {"bin/" + target: sha256_file(dst)}}
    save_manifest(man)
    return dst


def ensure_exe(name: str, man: dict, check_only: bool) -> Path | None:
    """Zapewnia narzedzie: znalezione gdziekolwiek wg kolejnosci szukania, inaczej (bez --check) pobrane."""
    p, src = find_exe(name)
    if p is not None:
        if src == ".toolchain/bin":                      # nasz plik: kontrola sumy z rejestru (gdy zarejestrowany)
            rec = man.get(name, {}).get("files", {}).get("bin/" + EXE[name][1])
            if rec and sha256_file(p) != rec:
                say("%s: checksum differs from the manifest, installing again" % p.name)
                p = None
            elif name in SRC_BUILD and os.environ.get("SONIC_BOOTSTRAP_FROM_SOURCE") == "1" \
                    and not man.get(name, {}).get("built_from_source"):
                p = None                                 # wymuszona sciezka ze zrodel ma zastapic binarke
        if p is not None:
            ver = run_quiet([p]).strip().splitlines()
            say("%s: %s [%s] %s" % (name, p, src, ver[0] if ver else ""))
            return p
    if check_only:
        say("%s: MISSING (will be downloaded: %s)" % (name, PINS[name][0]))
        return None
    p = install_exe(name, man)
    ver = run_quiet([p]).strip().splitlines()
    say("%s: installed %s %s" % (name, p, ver[0] if ver else ""))
    return p


# ----------------------------------------------------------------------------------- naglowki Amigi

def _lha_extract(key: str, dest: Path, prefix: str, man: dict) -> None:
    """Rozpakowuje z archiwum LHA (wlasny dekoder tools/lha.py) wpisy z prefiksem do dest i rejestruje sumy."""
    sys.path.insert(0, str(ROOT))
    from tools import lha  # noqa: PLC0415
    arc = download(key)
    if dest.exists():
        shutil.rmtree(dest)
    names = lha.extract(arc, dest, (prefix,))
    if not names:
        raise BootstrapError("%s: no entries '%s'" % (arc.name, prefix))
    files = {}
    for n in names:
        files[str((dest / n).relative_to(TOOLCHAIN).as_posix())] = sha256_file(dest / n)
    man[key] = {"archive_sha256": PINS[key][1], "files": files}
    save_manifest(man)
    say("%s: %d files -> %s" % (key, len(names), dest))


def _manifest_ok(key: str, man: dict) -> bool:
    """Wszystkie pliki z rejestru istnieja i maja zapisana sume, a archiwum bylo przypietym."""
    rec = man.get(key)
    if not rec or rec.get("archive_sha256") != PINS[key][1] or not rec.get("files"):
        return False
    return all((TOOLCHAIN / rel).is_file() and sha256_file(TOOLCHAIN / rel) == s for rel, s in rec["files"].items())


def find_whdload_dev() -> Path | None:
    """Katalog 'WHDLoad' z pakietu DEV (zawiera Include/whdload.i): env WHDLOAD_DEV, paths.json, .toolchain."""
    cands = []
    if os.environ.get("WHDLOAD_DEV"):
        cands.append(Path(os.environ["WHDLOAD_DEV"]))
    if paths_json().get("whdload_dev"):
        cands.append(Path(paths_json()["whdload_dev"]))
    cands.append(TOOLCHAIN / "whdload" / "WHDLoad")
    for c in cands:
        if (c / "Include" / "whdload.i").is_file():
            return c
    return None


def find_ndk_include() -> Path | None:
    """Katalog Include_I z NDK 3.2 (zawiera exec/types.i): env NDK_INCLUDE_I, paths.json, .toolchain."""
    cands = []
    if os.environ.get("NDK_INCLUDE_I"):
        cands.append(Path(os.environ["NDK_INCLUDE_I"]))
    if paths_json().get("ndk_include_i"):
        cands.append(Path(paths_json()["ndk_include_i"]))
    cands.append(TOOLCHAIN / "ndk" / "Include_I")
    for c in cands:
        if (c / "exec" / "types.i").is_file():
            return c
    return None


def ensure_includes(man: dict, check_only: bool) -> tuple[Path | None, Path | None]:
    """Naglowki WHDLoad i NDK (tylko wariant WHDLoad). Zwraca (whdload_dev, ndk_include_i)."""
    whd = find_whdload_dev()
    if whd is None or (whd == TOOLCHAIN / "whdload" / "WHDLoad" and not _manifest_ok("whdload", man)):
        if check_only:
            say("WHDLoad DEV: MISSING (will be downloaded: %s)" % PINS["whdload"][0])
        else:
            _lha_extract("whdload", TOOLCHAIN / "whdload", "WHDLoad/Include/", man)
            whd = find_whdload_dev()
    if whd is not None:
        say("WHDLoad DEV: %s" % whd)
    ndk = find_ndk_include()
    if ndk is None or (ndk == TOOLCHAIN / "ndk" / "Include_I" and not _manifest_ok("ndk", man)):
        if check_only:
            say("NDK 3.2 Include_I: MISSING (will be downloaded: %s)" % PINS["ndk"][0])
        else:
            _lha_extract("ndk", TOOLCHAIN / "ndk", "Include_I/", man)
            ndk = find_ndk_include()
    if ndk is not None:
        say("NDK Include_I: %s" % ndk)
    return whd, ndk


# --------------------------------------------------------------------------------- Python i srodowisko

def _py_ok(exe: str, extra: list[str] | None = None) -> bool:
    """Czy interpreter istnieje, ma wersje z zakresu PY_MIN..PY_MAX i modul venv."""
    out = run_quiet([exe, *(extra or []), "-c",
                     "import sys,venv;print(sys.version_info[0],sys.version_info[1])"], 30).split()
    try:
        v = (int(out[0]), int(out[1]))
    except (IndexError, ValueError):
        return False
    return PY_MIN <= v <= PY_MAX


def base_python(man: dict, check_only: bool) -> list[str] | None:
    """Interpreter do utworzenia .venv: biezacy (jesli w zakresie), PYTHON, py -3, python, wreszcie .toolchain/python."""
    if PY_MIN <= sys.version_info[:2] <= PY_MAX and sys.executable:
        return [sys.executable]
    for cand in (os.environ.get("PYTHON"), "py", "python", "python3"):
        if not cand:
            continue
        extra = ["-3"] if cand == "py" else []
        w = shutil.which(cand) or (cand if Path(cand).is_file() else None)
        if w and _py_ok(w, extra):
            return [w, *extra]
    local = TOOLCHAIN / "python" / "tools" / "python.exe"
    if local.is_file() and _py_ok(str(local)):
        return [str(local)]
    if check_only:
        say("Python %d.%d-%d.%d: MISSING (will be downloaded: %s)" % (*PY_MIN, *PY_MAX, PINS["python"][0]))
        return None
    arc = download("python")
    dest = TOOLCHAIN / "python"
    if dest.exists():
        shutil.rmtree(dest)
    with zipfile.ZipFile(arc) as z:                   # .nupkg to zwykly zip
        z.extractall(dest)
    if not _py_ok(str(local)):
        raise BootstrapError("the downloaded Python does not work: %s" % local)
    man["python"] = {"archive_sha256": PINS["python"][1], "files": {"python/tools/python.exe": sha256_file(local)}}
    save_manifest(man)
    say("Python installed in %s" % dest)
    return [str(local)]


def venv_python() -> Path:
    return VENV / "Scripts" / "python.exe"


def ensure_venv(base: list[str]) -> Path:
    """Tworzy .venv (jesli brak lub zepsuty) i instaluje requirements.txt (gdy zmienil sie od ostatniej instalacji)."""
    vp = venv_python()
    if vp.is_file() and not run_quiet([vp, "-c", "import sys;print(sys.version_info[0])"], 30).strip():
        say(".venv is broken (for example copied from another place), recreating it")
        shutil.rmtree(VENV)
    if not vp.is_file():
        say("creating .venv (%s)" % " ".join(base))
        r = subprocess.run([*base, "-m", "venv", str(VENV)])
        if r.returncode:
            raise BootstrapError("python -m venv failed with exit code %d" % r.returncode)
    stamp = VENV / ".requirements.sha256"
    want = hashlib.sha256(REQUIREMENTS.read_bytes()).hexdigest()
    if stamp.is_file() and stamp.read_text().strip() == want:
        say("Python packages are up to date (requirements.txt unchanged)")
        return vp
    say("installing Python packages from requirements.txt (pip)")
    r = subprocess.run([str(vp), "-m", "pip", "install", "--disable-pip-version-check", "-r", str(REQUIREMENTS)])
    if r.returncode:
        raise BootstrapError("pip install failed with exit code %d" % r.returncode)
    stamp.write_text(want + "\n")
    return vp


# --------------------------------------------------------------------------------------------- budowa

TARGETS = {
    "release": ["--release-all"],
    "adf": ["--media", "adf", "--assets", "sms"],
    "adf512": ["--a500-512", "--assets", "sms"],
    "whd": ["--media", "whd", "--assets", "sms"],
}


def main(argv: list[str]) -> int:
    check_only = "--check" in argv
    need_rom = "--no-rom" not in argv
    rest = [a for a in argv if not a.startswith("--")]
    target = rest[0] if rest else "release"
    if target not in TARGETS and target != "tools":
        print("Unknown target '%s' (use: release, adf, adf512, whd, tools)" % target, file=sys.stderr)
        return 2
    need_whd = target in ("release", "whd")
    t0 = time.time()
    rom = None
    try:
        if need_rom and target != "tools":
            rom = check_rom()                             # najpierw ROM: brak = stop przed pobieraniem
        man = load_manifest()
        tools = {n: ensure_exe(n, man, check_only) for n in ("vasm", "vlink", "salvador")}
        whd = ndk = None
        if need_whd:
            whd, ndk = ensure_includes(man, check_only)
        base = base_python(man, check_only)
        if check_only:
            say("check finished")
            return 0
        vp = ensure_venv(base)
    except BootstrapError as e:
        print("\n[bootstrap] ERROR: %s" % e, file=sys.stderr)
        return 1
    say("environment ready (%.1f s)" % (time.time() - t0))
    if target == "tools":
        return 0
    env = dict(os.environ)
    for n, p in tools.items():
        env[ENV_NAMES[n]] = str(p)
    if whd:
        env["WHDLOAD_DEV"] = str(whd)
    if ndk:
        env["NDK_INCLUDE_I"] = str(ndk)
    if rom:
        env["SONIC_ROM"] = str(rom)
    env["PYTHONUTF8"] = "1"
    cmd = [str(vp), str(ROOT / "tools" / "build.py"), *TARGETS[target], *[a for a in argv if a.startswith("--") and a not in ("--check", "--no-rom")]]
    say("building: " + " ".join(cmd[1:]))
    t1 = time.time()
    rc = subprocess.run(cmd, cwd=str(ROOT), env=env).returncode
    say("build finished with exit code %d (%.0f s)" % (rc, time.time() - t1))
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
