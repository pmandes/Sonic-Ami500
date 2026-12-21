"""Lista poziomow gry ($00-$23) i modele logiczne wszystkich poziomow w build/sms/<nazwa> (z cache).

Model poziomu (tools/sms/build_model.py) powstaje z ROM-u w ~0,3 s, ale pelna budowa nie powinna liczyc go od nowa bez potrzeby:
katalog modelu dostaje plik `.stamp` (JSON) z numerem poziomu, SHA-256 ROM-u i skrotem zrodel tools/sms/*.py. Gdy znacznik sie zgadza
i istnieje model.json, model jest uzywany bez przeliczania (ensure_model zwraca False), w przeciwnym razie budowany od nowa.

Numeracja (g_level, indeks naglowka 05:5580): $00-$02 GHZ1-3, $03-$05 BRI1-3, $06-$08 JUN1-3, $09-$0B LAB1-3, $0C-$0E SBZ1-3,
$0F-$11 SKY1-3, $12 zakonczenie, $14-$19 pod-poziomy SBZ2, $1A wyjscie SKY2, $1C-$23 etapy specjalne (nazwy: KNOWN_NAMES). Poziom $13 to nie poziom (naglowek-smiec: szerokosc 28416), $1B
to kopia $1A (pomijany zgodnie z zadaniem), wiec LEVELS = $00-$12, $14-$1A, $1C-$23.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path

from .rom import REPO_ROOT, Rom

# nazwy katalogow build/sms/<nazwa>; poziomy bez znanej nazwy: lvlXX (XX = numer szesnastkowo, male litery)
KNOWN_NAMES = {
    0x00: "ghz1", 0x01: "ghz2", 0x02: "ghz3", 0x03: "bri1", 0x04: "bri2", 0x05: "bri3",
    0x06: "jun1", 0x07: "jun2", 0x08: "jun3", 0x09: "lab1", 0x0A: "lab2", 0x0B: "lab3",
    0x0C: "sbz1", 0x0D: "sbz2", 0x0E: "sbz3", 0x0F: "sky1", 0x10: "sky2", 0x11: "sky3", 0x12: "end",
    # pod-poziomy SBZ2 (komentarz dezasemblacji: "$14-$19 various SCR2 sublevels"); $14/$17 maja te same bloki i grafike co SBZ1 (flagi 4),
    # $16/$18/$19 te same co SBZ2 ($0D); $1A (i jej kopia $1B) to wyjscie z SKY2; $1C-$23 to etapy specjalne 1-8
    0x14: "sbz2_14", 0x15: "sbz2_15", 0x16: "sbz2_16", 0x17: "sbz2_17", 0x18: "sbz2_18", 0x19: "sbz2_19", 0x1A: "sky2_1a",
    0x1C: "ss1", 0x1D: "ss2", 0x1E: "ss3", 0x1F: "ss4", 0x20: "ss5", 0x21: "ss6", 0x22: "ss7", 0x23: "ss8",
}
# poziomy gry objete budowa (pomijane: $13 = smiec w tablicy naglowkow, $1B = kopia $1A)
LEVELS = [n for n in range(0x24) if n not in (0x13, 0x1B)]
MODEL_ROOT = REPO_ROOT / "build" / "sms"
# poziomy budowane do plikow aktu (krok 20). Etap pierwszy pakietu E0-A: GHZ1-GHZ3; kolejne dolaczane razem z katalogiem obiektow.
# Zmienna srodowiskowa SONIC_ACT_LEVELS: "all" (wszystkie LEVELS, bledy modelu = blad budowy) albo lista numerow "0,1,2,0x1c".
ACT_LEVELS_DEFAULT = None        # None = wszystkie poziomy (LEVELS); SONIC_ACT_LEVELS ogranicza (np. testy, szybkie przebiegi)
STAMP_FILE = ".stamp"


def level_name(level: int) -> str:
    """Nazwa katalogu modelu: ghz1, bri2, ..., lvl0c."""
    return KNOWN_NAMES.get(level, "lvl%02x" % level)


def model_dir(level: int, root: Path | None = None) -> Path:
    return (root or MODEL_ROOT) / level_name(level)


def _sources_hash() -> str:
    """Skrot zrodel tools/sms/*.py: zmiana dekodera uniewaznia cache modeli."""
    h = hashlib.sha256()
    for p in sorted(Path(__file__).resolve().parent.glob("*.py")):
        h.update(p.name.encode("ascii"))
        h.update(p.read_bytes().replace(b"\r\n", b"\n"))
    return h.hexdigest()[:16]


def ensure_model(rom: Rom, level: int, root: Path | None = None, force: bool = False) -> bool:
    """Gwarantuje model poziomu `level` w build/sms/<nazwa>. Zwraca True, gdy model zbudowano (False = cache)."""
    from . import build_model                     # import tutaj: build_model importuje to samo drzewo pakietu
    out = model_dir(level, root)
    stamp = {"level": level, "rom": rom.sha256, "src": _sources_hash(), "format": build_model.FORMAT_VERSION}
    sp = out / STAMP_FILE
    if not force and (out / "model.json").is_file() and sp.is_file():
        try:
            if json.loads(sp.read_text(encoding="utf-8")) == stamp:
                return False
        except ValueError:
            pass
    build_model.build(rom, out, level, level_name(level))
    sp.write_text(json.dumps(stamp, sort_keys=True), encoding="utf-8", newline="\n")
    return True


def ensure_models(rom: Rom, levels: list[int], root: Path | None = None, log=print) -> list[int]:
    """Buduje brakujace modele dla listy poziomow; zwraca poziomy, ktore trzeba bylo przeliczyc."""
    built = []
    for lv in levels:
        if ensure_model(rom, lv, root):
            built.append(lv)
    if built:
        log("  modele SMS: zbudowano %s (reszta z cache)" % ", ".join(level_name(x) for x in built))
    return built


def act_levels() -> list[int]:
    """Poziomy, dla ktorych budowa wytwarza pliki aktu (zmienna SONIC_ACT_LEVELS albo ACT_LEVELS_DEFAULT)."""
    import os
    v = os.environ.get("SONIC_ACT_LEVELS", "").strip().lower()
    if not v:
        return list(LEVELS if ACT_LEVELS_DEFAULT is None else ACT_LEVELS_DEFAULT)
    if v == "all":
        return list(LEVELS)
    out = [int(x, 0) for x in v.split(",") if x.strip()]
    bad = [x for x in out if x not in LEVELS]
    if bad:
        raise ValueError("SONIC_ACT_LEVELS: nieznany poziom %s" % ", ".join("$%02X" % x for x in bad))
    return out
