"""Dostep do ROM-u Sonic the Hedgehog (SMS): kontrola rozmiaru i SHA-256, odczyt z modelem mapera Sega.

Adresacja ROM-u (notacja dezasemblacji `bank:adres`):
  offset w pliku = bank * $4000 + (adres & $3FFF)
Model mapera (stan petli poziomu): slot 0 ($0000-$3FFF) = bank 0, slot 1 ($4000-$7FFF) = rompage_1 (domyslnie 1),
slot 2 ($8000-$BFFF) = rompage_2 (domyslnie 2). Adresy $C000+ to RAM SMS - w tablicy ROM to blad.
Adaptacja `sms_read` i stalych z narzedzi portu Atari (kod uzytkownika).
"""
from __future__ import annotations

import hashlib
import os
from pathlib import Path

ROM_SIZE = 262144
ROM_SHA256 = "6ad738965ece231427ee046b9905cfee470d5c01220afdd934da4673e4a2458b"
REPO_ROOT = Path(__file__).resolve().parents[2]
ROM_DIR = REPO_ROOT / "assets" / "rom" / "sms"
CANONICAL_ROM = ROM_DIR / "Sonic The Hedgehog (USA, Europe, Brazil) (En).sms"


def find_rom() -> Path | None:
    """ROM SMS o wlasciwej sumie: zmienna SONIC_ROM, nazwa kanoniczna, potem dowolny *.sms z assets/rom/sms (rozpoznany po SHA-256).
    Zwraca None, gdy zadnego nie ma (komunikat i stop robi bootstrap albo Rom.load)."""
    env = os.environ.get("SONIC_ROM")
    cands = [Path(env)] if env else []
    cands.append(CANONICAL_ROM)
    if ROM_DIR.is_dir():
        cands.extend(sorted(ROM_DIR.glob("*.sms")))
    for c in cands:
        try:
            if c.is_file() and c.stat().st_size == ROM_SIZE and hashlib.sha256(c.read_bytes()).hexdigest() == ROM_SHA256:
                return c
        except OSError:
            pass
    return None


DEFAULT_ROM = find_rom() or CANONICAL_ROM


class RomError(Exception):
    """Blad wejscia: zly rozmiar lub suma ROM-u, adres poza ROM-em."""


def phys(bank: int, addr: int) -> int:
    """Offset w pliku dla pary bank:adres (adres w slocie 1 lub 2, tylko mlodsze 14 bitow sie liczy)."""
    return bank * 0x4000 + (addr & 0x3FFF)


class Rom:
    """ROM SMS w pamieci + odczyty wg modelu mapera. `data` jest tylko do odczytu (bytes)."""

    def __init__(self, data: bytes):
        if len(data) != ROM_SIZE:
            raise RomError(f"rozmiar ROM {len(data)} B zamiast {ROM_SIZE} B")
        self.sha256 = hashlib.sha256(data).hexdigest()
        if self.sha256 != ROM_SHA256:
            raise RomError(f"suma SHA-256 ROM {self.sha256} inna niz oczekiwana {ROM_SHA256}")
        self.data = bytes(data)

    @classmethod
    def load(cls, path: str | Path | None = None) -> "Rom":
        """Wczytuje plik ROM (domyslnie assets/rom/sms/...) i sprawdza rozmiar oraz SHA-256."""
        p = Path(path) if path else DEFAULT_ROM
        if not p.is_file():
            raise RomError(f"brak pliku ROM: {p}")
        return cls(p.read_bytes())

    def read(self, addr: int, n: int, page1: int = 1, page2: int = 2) -> bytes:
        """n bajtow spod adresu CPU SMS (slot 0 = bank 0, slot 1 = page1, slot 2 = page2); adres zawija sie do 16 bit."""
        out = bytearray()
        for a in range(addr, addr + n):
            a &= 0xFFFF
            if a < 0x4000:
                out.append(self.data[a])
            elif a < 0x8000:
                out.append(self.data[page1 * 0x4000 + (a & 0x3FFF)])
            elif a < 0xC000:
                out.append(self.data[page2 * 0x4000 + (a & 0x3FFF)])
            else:
                raise RomError(f"adres RAM SMS ${a:04X} w tablicy ROM")
        return bytes(out)

    def byte(self, addr: int, **kw) -> int:
        return self.read(addr, 1, **kw)[0]

    def word(self, addr: int, **kw) -> int:
        """Slowo little endian spod adresu CPU SMS."""
        b = self.read(addr, 2, **kw)
        return b[0] | b[1] << 8

    def words(self, addr: int, n: int, **kw) -> list[int]:
        b = self.read(addr, 2 * n, **kw)
        return [b[2 * i] | b[2 * i + 1] << 8 for i in range(n)]

    def at(self, offset: int, n: int) -> bytes:
        """Surowy odczyt po offsecie w pliku (bez mapera)."""
        if offset < 0 or offset + n > ROM_SIZE:
            raise RomError(f"offset ${offset:X}+{n} poza ROM-em")
        return self.data[offset:offset + n]
