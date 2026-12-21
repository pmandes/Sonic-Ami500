#!/usr/bin/env python3
"""Mapa pol stanu rdzenia - jedno zrodlo prawdy (docs/plan-rdzen.md 2.1).

Fragmenty tools/core/fields/NN_nazwa.py (ladowane w kolejnosci nazw) opisuja pola za pomoca DSL:

    F(nazwa, adres_sms, typ, n=1, group="sms", alias={...})   pole SMS -> natywne (stan, serializowane)
    D(nazwa, adres_sms, typ, n=1, derive="...")               pole pochodne (liczone przez host, brak w stanie)
    N(nazwa, typ, n=1, group="...")                           pole tylko natywne (render_state, audio, dbg_*)
    REC(nazwa, adres_sms, count, sms_size, native_size, fields, slot_aliases={...})   tablica rekordow (obiekty)

Typy (rozmiar natywny, wyrownanie):
    u8, s8     1 B                       bajt
    u16, s16   2 B, parzysty offset      slowo SMS LE -> natywne BE (offset+0 = hi, offset+1 = lo)
    p24        4 B, parzysty offset      SMS: sub, lo, hi -> natywnie long: piksele.w (hi,lo), sub.b, 0.b
    u32        4 B, parzysty (tylko N)   dlugie slowo natywne BE
    raw        n B                       bajty w kolejnosci SMS (obszary z aliasowaniem, BCD, dane surowe)
    objptr     2 B, parzysty offset      SMS: adres rekordu obiektu ($D3FC + slot * 26) albo 0;
                                         natywnie: offset rekordu wzgledem a5 albo 0

Kazde pole SMS (F, D, REC) zajmuje przedzial adresow SMS $C000-$DFFF; nakladanie sie przedzialow jest bledem.
Kolejnosc natywna = kolejnosc deklaracji (fragmenty w kolejnosci nazw plikow), z wyrownaniem do typu.

Model jest czysto bajtowy: kazde pole SMS ma staly rozklad bajtow (permutacja), poza objptr (przeliczenie adresu).
Dzieki temu from_sms/to_sms to gather/scatter na tablicach numpy (tools/core/sms_state.py).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

SMS_BASE = 0xC000
SMS_LEN = 0x2000
LAYOUT_BASE = 0xC000
LAYOUT_LEN = 0x1000          # uklad poziomu 4096 B (osobny bufor, kopiowany wprost)

# typ -> (rozmiar jednostki natywnej, wyrownanie)
TYPY = {
    "u8": (1, 1), "s8": (1, 1),
    "u16": (2, 2), "s16": (2, 2),
    "p24": (4, 2), "u32": (4, 2),
    "raw": (1, 1), "objptr": (2, 2),
}
# rozmiar jednostki po stronie SMS
SMS_ROZMIAR = {"u8": 1, "s8": 1, "u16": 2, "s16": 2, "p24": 3, "raw": 1, "objptr": 2}


class BladMapy(Exception):
    """Blad opisu mapy pol (nakladanie, parzystosc, rozmiar)."""


@dataclass
class Pole:
    nazwa: str
    rodzaj: str                      # "F", "D", "N"
    sms: int | None                  # adres SMS (F, D)
    typ: str
    n: int = 1
    group: str = "sms"
    derive: str | None = None
    alias: dict = field(default_factory=dict)   # nazwa aliasu -> offset w polu (bajty natywne)
    uwaga: str = ""
    offset: int = -1                 # offset natywny wzgledem a5 (przydzielany przez przydziel())
    zrodlo: str = ""                 # plik fragmentu

    @property
    def sms_len(self) -> int:
        return SMS_ROZMIAR[self.typ] * self.n

    @property
    def nat_len(self) -> int:
        return TYPY[self.typ][0] * self.n


@dataclass
class Rekord:
    nazwa: str
    sms: int
    count: int
    sms_size: int
    native_size: int
    pola: list                       # (nazwa, sms_off, nat_off, typ, n)
    slot_aliases: dict = field(default_factory=dict)   # nazwa aliasu slotu 0 -> (nazwa pola, +bajty)
    offset: int = -1
    uwaga: str = ""
    zrodlo: str = ""


class Mapa:
    """Zbior pol po zaladowaniu wszystkich fragmentow."""

    def __init__(self) -> None:
        self.pola: list[Pole] = []
        self.rekordy: list[Rekord] = []
        self.kolejnosc: list = []     # pola i rekordy w kolejnosci deklaracji
        self.state_size = 0
        self._zrodlo = ""

    # --- DSL ---
    def F(self, nazwa, adres, typ, n=1, group="sms", alias=None, uwaga=""):
        return self._dodaj(Pole(nazwa, "F", adres, typ, n, group, None, dict(alias or {}), uwaga))

    def D(self, nazwa, adres, typ, n=1, derive="", uwaga=""):
        return self._dodaj(Pole(nazwa, "D", adres, typ, n, "pochodne", derive, {}, uwaga))

    def N(self, nazwa, typ, n=1, group="core", alias=None, uwaga=""):
        return self._dodaj(Pole(nazwa, "N", None, typ, n, group, None, dict(alias or {}), uwaga))

    def REC(self, nazwa, adres, count, sms_size, native_size, fields, slot_aliases=None, uwaga=""):
        r = Rekord(nazwa, adres, count, sms_size, native_size, list(fields), dict(slot_aliases or {}),
                   uwaga=uwaga, zrodlo=self._zrodlo)
        self.rekordy.append(r)
        self.kolejnosc.append(r)
        return r

    def _dodaj(self, p: Pole) -> Pole:
        if p.typ not in TYPY:
            raise BladMapy(f"{p.nazwa}: nieznany typ {p.typ!r}")
        if p.rodzaj == "N" and p.typ in ("p24", "objptr"):
            raise BladMapy(f"{p.nazwa}: typ {p.typ} tylko dla pol SMS")
        if p.rodzaj != "N" and p.typ == "u32":
            raise BladMapy(f"{p.nazwa}: u32 tylko dla pol natywnych")
        p.zrodlo = self._zrodlo
        self.pola.append(p)
        if p.rodzaj != "D":
            self.kolejnosc.append(p)
        return p

    # --- ladowanie fragmentow ---
    def laduj(self, katalog: Path) -> "Mapa":
        pliki = sorted(Path(katalog).glob("*.py"))
        for plik in pliki:
            self._zrodlo = plik.name
            ns = {"F": self.F, "D": self.D, "N": self.N, "REC": self.REC, "__file__": str(plik),
                  "__name__": "fragment_" + plik.stem}
            exec(compile(plik.read_text(encoding="utf-8"), str(plik), "exec"), ns)
        self.przydziel()
        self.dodaj_aliasy_u16()
        self.sprawdz()
        return self

    # --- przydzial offsetow natywnych ---
    def przydziel(self) -> None:
        o = 0
        for e in self.kolejnosc:
            if isinstance(e, Rekord):
                o = (o + 1) & ~1
                e.offset = o
                o += e.count * e.native_size
            else:
                al = TYPY[e.typ][1]
                o = (o + al - 1) & ~(al - 1)
                if e.typ == "raw" and e.n >= 2:
                    # raw (obszar z aliasowaniem bajt/slowo): PARZYSTOSC offsetu natywnego = parzystosc adresu SMS, wiec
                    # slowo czytane w oryginale spod parzystego adresu SMS (tmp_00/02/..., naglowek poziomu) lezy pod
                    # parzystym adresem natywnym (move.w bez Address Error). Pola natywne N: wyrownanie do 2.
                    par = (e.sms & 1) if e.sms is not None else 0
                    if o & 1 != par:
                        o += 1
                e.offset = o
                o += e.nat_len
        self.state_size = (o + 1) & ~1

    # --- kontrole ---
    def sprawdz(self) -> None:
        """Nakladanie pol w przestrzeni SMS, parzystosc, rozmiary rekordow, unikalnosc nazw."""
        wlasciciel: dict[int, str] = {}

        def zajmij(a: int, dl: int, kto: str) -> None:
            for x in range(a, a + dl):
                if not SMS_BASE <= x < SMS_BASE + SMS_LEN:
                    raise BladMapy(f"{kto}: adres SMS ${x:04X} poza $C000-$DFFF")
                if x in wlasciciel:
                    raise BladMapy(f"nakladanie pol SMS na ${x:04X}: {wlasciciel[x]} i {kto}")
                wlasciciel[x] = kto

        nazwy: dict[str, str] = {}

        def nazwa(n: str, kto: str) -> None:
            if n in nazwy:
                raise BladMapy(f"zdublowana nazwa {n!r}: {nazwy[n]} i {kto}")
            nazwy[n] = kto

        zajmij(LAYOUT_BASE, LAYOUT_LEN, "uklad poziomu")
        for p in self.pola:
            nazwa(p.nazwa, p.zrodlo)
            if p.rodzaj in ("F", "D"):
                zajmij(p.sms, p.sms_len, p.nazwa)
            if p.rodzaj != "D":
                if TYPY[p.typ][1] == 2 and p.offset % 2:
                    raise BladMapy(f"{p.nazwa}: nieparzysty offset natywny {p.offset} dla typu {p.typ}")
                if p.typ == "raw" and p.n >= 2 and (p.offset & 1) != ((p.sms & 1) if p.sms is not None else 0):
                    raise BladMapy(f"{p.nazwa}: raw ma offset natywny {p.offset} o innej parzystosci niz adres SMS "
                                   f"(slowa z parzystych adresow SMS musza byc parzyste natywnie)")
                for al, off in p.alias.items():
                    nazwa(al, p.zrodlo + ":" + p.nazwa)
                    if not 0 <= off < p.nat_len:
                        raise BladMapy(f"{p.nazwa}: alias {al} poza polem")
            if p.rodzaj == "D" and not p.derive:
                raise BladMapy(f"{p.nazwa}: pole pochodne bez opisu derive")
        for r in self.rekordy:
            nazwa(r.nazwa, r.zrodlo)
            if r.native_size % 2:
                raise BladMapy(f"{r.nazwa}: nieparzysty rozmiar rekordu natywnego")
            zajmij(r.sms, r.count * r.sms_size, r.nazwa)
            sms_zajete: dict[int, str] = {}
            nat_zajete: dict[int, str] = {}
            for (pn, so, no, typ, n) in r.pola:
                if typ not in TYPY or typ in ("u32",):
                    raise BladMapy(f"{r.nazwa}.{pn}: nieobslugiwany typ {typ}")
                if TYPY[typ][1] == 2 and (no % 2 or r.offset % 2):
                    raise BladMapy(f"{r.nazwa}.{pn}: nieparzysty offset natywny {no}")
                for x in range(so, so + SMS_ROZMIAR[typ] * n):
                    if x >= r.sms_size:
                        raise BladMapy(f"{r.nazwa}.{pn}: poza rekordem SMS ({r.sms_size} B)")
                    if x in sms_zajete:
                        raise BladMapy(f"{r.nazwa}: nakladanie SMS +{x}: {sms_zajete[x]} i {pn}")
                    sms_zajete[x] = pn
                for x in range(no, no + TYPY[typ][0] * n):
                    if x >= r.native_size:
                        raise BladMapy(f"{r.nazwa}.{pn}: poza rekordem natywnym ({r.native_size} B)")
                    if x in nat_zajete:
                        raise BladMapy(f"{r.nazwa}: nakladanie natywne +{x}: {nat_zajete[x]} i {pn}")
                    nat_zajete[x] = pn
            for al, (pn, add) in r.slot_aliases.items():
                if pn not in [f[0] for f in r.pola]:
                    raise BladMapy(f"{r.nazwa}: alias {al} wskazuje nieznane pole {pn}")
                nazwa(al, r.zrodlo + ":" + r.nazwa)
        if self.state_size >= 32768:
            raise BladMapy(f"STATE_SIZE {self.state_size} B nie miesci sie w d16(a5)")
        # objptr wymaga rekordu o adresie bazowym D3FC - szukamy rekordu "object_list"
        if any(p.typ == "objptr" for p in self.pola) and not any(r.nazwa == "object_list" for r in self.rekordy):
            raise BladMapy("pole objptr bez rekordu object_list")

    # --- dostep ---
    def dodaj_aliasy_u16(self) -> None:
        """Automatyczne aliasy <pole>_hi (+0) i <pole>_lo (+1) dla pol u16/s16 (n = 1), o ile nazwa jest wolna.
        Odpowiednik Z80: `ld a,(POLE)` (bajt lo) -> `move.b POLE+1(a5)` = POLE_lo; `ld a,(POLE+1)` (hi) = POLE_hi."""
        zajete = {p.nazwa for p in self.pola} | {a for p in self.pola for a in p.alias} |                  {r.nazwa for r in self.rekordy} | {a for r in self.rekordy for a in r.slot_aliases}
        for p in self.pola:
            if p.rodzaj != "D" and p.typ in ("u16", "s16") and p.n == 1:
                for suf, off in (("_hi", 0), ("_lo", 1)):
                    if p.nazwa + suf not in zajete and not any(off == o for al, o in p.alias.items()
                                                                if al.endswith(suf) and al.startswith(p.nazwa)):
                        p.alias[p.nazwa + suf] = off
                        zajete.add(p.nazwa + suf)

    def rekord(self, nazwa: str) -> Rekord:
        for r in self.rekordy:
            if r.nazwa == nazwa:
                return r
        raise KeyError(nazwa)

    def pole(self, nazwa: str) -> Pole:
        for p in self.pola:
            if p.nazwa == nazwa:
                return p
        raise KeyError(nazwa)


def zaladuj(katalog: Path | str | None = None) -> Mapa:
    """Laduje wszystkie fragmenty tools/core/fields/*.py (lub z podanego katalogu)."""
    if katalog is None:
        katalog = Path(__file__).resolve().parent / "fields"
    return Mapa().laduj(Path(katalog))


if __name__ == "__main__":
    m = zaladuj()
    print(f"pol: {len(m.pola)}, rekordow: {len(m.rekordy)}, STATE_SIZE = {m.state_size} B")
