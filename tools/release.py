"""Budowa kompletu wydan w odseparowanych, kolejnych procesach."""
from __future__ import annotations

import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

from tools.variant import Variant

EXPERIMENTS = ("SONIC_DEFINES", "SONIC_ACT_LEVELS", "SONIC_LEGACY_ASSETS",
               "SONIC_POOL_REPORT_ONLY", "SONIC_IGNORE_DIR_MAX")
FILES = ("SonicAmi500.info", "SonicAmi500/SonicAmi500.Slave", "SonicAmi500/SonicAmi500.info",
         "SonicAmi500/ReadMe", "SonicAmi500/ReadMe.info", "SonicAmi500/Data/Disk.1")
DIRS = ("SonicAmi500", "SonicAmi500/Data")


def release_environment(source: dict[str, str]) -> dict[str, str]:
    """Usuwa wylacznie przelaczniki eksperymentow, zachowujac sciezki zasobow."""
    return {k: v for k, v in source.items() if k not in EXPERIMENTS}


def whd_includes(root: Path) -> tuple[Path, Path]:
    """Katalogi naglowkow (whdload_dev, ndk_include_i). Kolejnosc: zmienne WHDLOAD_DEV/NDK_INCLUDE_I, local/paths.json,
    .toolchain/ (pobrane przez tools/bootstrap.py). Dziala bez local/paths.json."""
    from tools.build import BuildError
    from tools import bootstrap
    whd = bootstrap.find_whdload_dev()
    ndk = bootstrap.find_ndk_include()
    if whd is None or ndk is None:
        raise BuildError("brak naglowkow WHDLoad DEV (Include/whdload.i) albo NDK 3.2 (Include_I/exec/types.i): "
                         "uruchom tools\\build.cmd (pobierze je do .toolchain) albo ustaw WHDLOAD_DEV i NDK_INCLUDE_I")
    return whd, ndk


def verify_archive(archive: Path, package_parent: Path) -> None:
    """Rozpakowuje archiwum (tools/lha.py, z kontrola CRC-16) i porownuje dokladne nazwy, katalogi i bajty pakietu."""
    from tools.build import BuildError
    from tools import lha
    with tempfile.TemporaryDirectory(prefix="sonic-release-") as temp:
        dst = Path(temp)
        try:
            lha.extract(archive, dst)
        except lha.LhaError as e:
            raise BuildError("rozpakowanie %s nie powiodlo sie: %s" % (archive, e)) from e
        dirs_in_archive = sorted(e["name"].rstrip("/") for e in lha.read_entries(archive) if e["is_dir"])
        for base in (dst, package_parent):
            files = sorted(p.relative_to(base).as_posix() for p in base.rglob("*") if p.is_file())
            if files != sorted(FILES):
                raise BuildError("zawartosc %s rozni sie od listy pakietu: %s" % (base, files))
        if dirs_in_archive != sorted(DIRS):
            raise BuildError("katalogi w archiwum %s != %s" % (dirs_in_archive, sorted(DIRS)))
        for name in FILES:
            if (dst / name).read_bytes() != (package_parent / name).read_bytes():
                raise BuildError("zawartosc LHA rozni sie od pakietu: %s" % name)


def _tree_fingerprint(root: Path) -> str:
    """Odcisk drzewa zrodel bez gita (np. repo pobrane jako ZIP): skrot nazw i tresci plikow src/, include/ (bez gen/) i tools/."""
    h = hashlib.sha256()
    for top in ("src", "include", "tools"):
        base = root / top
        for p in sorted(base.rglob("*")):
            rel = p.relative_to(root).as_posix()
            if not p.is_file() or "__pycache__" in rel or rel.startswith("include/gen/") or rel.endswith(".pyc"):
                continue
            h.update(rel.encode())
            h.update(hashlib.sha256(p.read_bytes()).digest())
    return h.hexdigest()


def _has_git(root: Path) -> bool:
    """Czy root jest roboczym klonem gita i git jest dostepny (inaczej, np. ZIP z GitHuba, uzywany jest odcisk drzewa)."""
    if not (root / ".git").exists():
        return False
    try:
        r = subprocess.run(["git", "rev-parse", "--verify", "HEAD"], cwd=root, capture_output=True)
        return r.returncode == 0
    except OSError:
        return False


def _release_all(root: Path, find_tool) -> None:
    from tools.build import BuildError
    toolset = {name: find_tool(name) for name in ("vasm", "vlink", "salvador")}
    for name, tool in toolset.items():
        if tool is None:
            raise BuildError("brak narzedzia '%s' potrzebnego dla --release-all (uruchom tools\\build.cmd)" % name)
    whd_includes(root)
    env = release_environment(os.environ)

    use_git = _has_git(root)

    def head() -> str:
        if not use_git:
            return "bez-gita"
        try:
            return subprocess.check_output(["git", "rev-parse", "--verify", "HEAD"], cwd=root, text=True).strip()
        except (OSError, subprocess.SubprocessError) as e:
            raise BuildError("nie mozna ustalic HEAD: %s" % e) from e

    def diff_hash() -> str:
        """Odcisk zmian roboczych: git diff albo (bez gita) odcisk drzewa zrodel; sluzy do wykrycia zmian w trakcie budowy."""
        if not use_git:
            return _tree_fingerprint(root)
        try:
            diff = subprocess.check_output(["git", "diff", "--binary", "HEAD", "--"], cwd=root)
            return hashlib.sha256(diff).hexdigest()
        except (OSError, subprocess.SubprocessError) as e:
            raise BuildError("nie mozna sprawdzic zmian roboczych: %s" % e) from e

    revision = head()
    fingerprint = diff_hash()
    if use_git:
        print("Rewizja: %s; SHA-256 zmian sledzonych: %s%s" %
              (revision, fingerprint, " (drzewo zmienione)" if fingerprint != hashlib.sha256(b"").hexdigest() else ""), flush=True)
    else:
        print("Bez gita (np. ZIP z GitHuba); odcisk drzewa zrodel: %s" % fingerprint, flush=True)
    variants = (Variant(), Variant(low512=True), Variant(media="whd"))
    for variant in variants:
        if head() != revision or diff_hash() != fingerprint:
            raise BuildError("HEAD lub zmiany robocze zmienily sie podczas budowy kompletu")
        cmd = [sys.executable, str(root / "tools" / "build.py"), *variant.build_args, "--assets", "sms"]
        result = subprocess.run(cmd, cwd=root, env=env)
        if result.returncode:
            raise BuildError("budowa %s zakonczona kodem %d" % (variant.dirname, result.returncode))
        if head() != revision or diff_hash() != fingerprint:
            raise BuildError("HEAD lub zmiany robocze zmienily sie podczas budowy kompletu")
    out = root / "dist" / "ocs"
    archive = out / "SonicAmi500-ocs-whd.lha"
    verify_archive(archive, out / "whd")
    for variant, artifact in zip(variants, (out / "SonicAmi500-ocs.adf", out / "SonicAmi500-ocs-512.adf", archive)):
        report = root / "build" / variant.dirname / "report.json"
        data = json.loads(report.read_text(encoding="utf-8"))
        if (data.get("profile") != "ocs" or data.get("assets") != "sms" or data.get("debug") or
                data.get("test") or data.get("sonic_defines") or ("whd" in data) != (variant.media == "whd")):
            raise BuildError("raport nie odpowiada wydaniu %s: %s" % (variant.dirname, report))
        mem, disk, assets = data["memory"], data["disk"], data["disk_assets"]
        print("%s: %s (%d B), SHA-256 %s" % (variant.dirname, artifact, artifact.stat().st_size, hashlib.sha256(artifact.read_bytes()).hexdigest()))
        print("  raport: %s; sektory %d/%d; program %d B; zasoby %d/%d B (kompresja/oryginal)" %
              (report, disk["used_sectors"], disk["total_sectors"], mem["program_file"], assets["stored"], assets["uncompressed"]))
        if variant.low512:
            print("  Chip koniec %d B, zapas %d B" % (mem["end"], mem["slack"]))
        elif variant.media == "whd":
            whd = data["whd"]
            print("  Chip %d B, ogolna %d B; BaseMem %d B, ExpMem %d B; Slave %d B, LHA %d B" %
                  (mem["chip_total"], mem["general_total"], whd["basemem"], whd["expmem"], whd["slave_bytes"], whd["archive_bytes"]))
        else:
            print("  Chip %d B, ogolna %d B, Chip po starcie %d B" % (mem["chip_total"], mem["general_total"], mem["chip_boot_peak"]))
        print("  czas ramki i ladowania: brak aktualnego pomiaru wydania")
    if head() != revision or diff_hash() != fingerprint:
        raise BuildError("HEAD lub zmiany robocze zmienily sie podczas weryfikacji kompletu")


def release_all(root: Path, find_tool) -> None:
    from tools.build import BuildError
    try:
        _release_all(root, find_tool)
    except (OSError, ValueError, KeyError, TypeError) as e:
        raise BuildError("blad danych lub plikow kompletu wydan: %s" % e) from e
