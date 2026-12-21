#!/usr/bin/env python3
"""Serializer i deserializer stanu rdzenia: RAM SMS ($C000-$DFFF, 8192 B) <-> stan natywny (docs/plan-rdzen.md 2.1).

    to_sms(stan, uklad=None, pochodne=None) -> bytearray(8192)
    from_sms(ram8192, stan=None)            -> (stan, uklad)
    maska(pochodne=False)                    -> numpy bool[8192], True = bajt SMS odwzorowany w stanie
    adres_natywny(adres_sms)                 -> offset bajtu natywnego (wzgledem a5) albo None

Mapa pol pochodzi z tools/core/fields/*.py (tools/core/state_fields.py). Poza objptr kazde pole to czysta
permutacja bajtow, wiec konwersja to gather/scatter na tablicach numpy (szybko: ~10 us na rekord).

Test wlasny (`python tools/core/sms_state.py --ref <ref.m3t>`): from_sms -> to_sms na kazdym rekordzie referencji daje
ten sam obraz na masce (pola odwzorowane + uklad + pola pochodne podane z rekordu).
"""
from __future__ import annotations

import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import state_fields as sf  # noqa: E402


class Model:
    """Tablice gather/scatter zbudowane z mapy pol."""

    def __init__(self, mapa: sf.Mapa | None = None) -> None:
        self.mapa = mapa or sf.zaladuj()
        S: list[int] = []        # indeksy w RAM SMS (adres - $C000)
        N: list[int] = []        # indeksy w stanie natywnym
        self.objptr: list[tuple[int, int]] = []   # (indeks SMS dolnego bajtu, offset natywny slowa)
        self.pad: list[int] = []                  # bajty wyrownania p24 (musza byc 0)
        mapa_bajtow = np.full(sf.SMS_LEN, -1, np.int32)
        self.pochodne: dict[str, tuple[int, int]] = {}   # nazwa -> (indeks SMS, dlugosc)
        for p in self.mapa.pola:
            if p.rodzaj == "D":
                self.pochodne[p.nazwa] = (p.sms - sf.SMS_BASE, p.sms_len)
            elif p.rodzaj == "F":
                self._pole(p.typ, p.sms - sf.SMS_BASE, p.offset, p.n, S, N, mapa_bajtow)
        ol = self.mapa.rekord("object_list")
        self.ol_sms = ol.sms
        self.ol_nat = ol.offset
        self.slot_sms = ol.sms_size
        self.slot_nat = ol.native_size
        for r in self.mapa.rekordy:
            for slot in range(r.count):
                for (pn, so, no, typ, n) in r.pola:
                    self._pole(typ, r.sms - sf.SMS_BASE + slot * r.sms_size + so,
                               r.offset + slot * r.native_size + no, n, S, N, mapa_bajtow)
        self.S = np.array(S, np.int32)
        self.N = np.array(N, np.int32)
        self.map = mapa_bajtow
        self._maska = np.zeros(sf.SMS_LEN, bool)
        self._maska[self.S] = True
        for (i, _o) in self.objptr:
            self._maska[i] = self._maska[i + 1] = True
        self._maska[:sf.LAYOUT_LEN] = True            # uklad poziomu: kopiowany wprost
        self._maska_pochodne = self._maska.copy()
        for (i, dl) in self.pochodne.values():
            self._maska_pochodne[i:i + dl] = True
        self.state_size = self.mapa.state_size
        self.objptr_i = np.array([i for i, _ in self.objptr], np.int32)
        self.objptr_o = np.array([o for _, o in self.objptr], np.int32)

    def _pole(self, typ, sms, nat, n, S, N, mapa_bajtow) -> None:
        for k in range(n):
            if typ in ("u8", "s8", "raw"):
                par = [(sms + k, nat + k)]
            elif typ in ("u16", "s16"):
                a, o = sms + 2 * k, nat + 2 * k
                par = [(a, o + 1), (a + 1, o)]
            elif typ == "p24":
                a, o = sms + 3 * k, nat + 4 * k
                par = [(a, o + 2), (a + 1, o + 1), (a + 2, o)]
                self.pad.append(o + 3)
            elif typ == "objptr":
                a, o = sms + 2 * k, nat + 2 * k
                self.objptr.append((a, o))
                mapa_bajtow[a] = o + 1
                mapa_bajtow[a + 1] = o
                continue
            else:
                raise ValueError(typ)
            for (i, j) in par:
                S.append(i)
                N.append(j)
                mapa_bajtow[i] = j


_model: Model | None = None


def model() -> Model:
    global _model
    if _model is None:
        _model = Model()
    return _model


def maska(pochodne: bool = False) -> np.ndarray:
    """Maska bajtow SMS ($C000 + indeks) odwzorowanych w stanie (+ uklad); pochodne=True dodaje pola D."""
    m = model()
    return (m._maska_pochodne if pochodne else m._maska).copy()


def adres_natywny(adres_sms: int) -> int | None:
    """Offset bajtu natywnego (wzgledem a5) dla adresu SMS; None dla ukladu i bajtow bez odpowiednika.
    Dla objptr zwraca bajty slowa (wartosc nie jest adresem - patrz plan 2.1)."""
    i = adres_sms - sf.SMS_BASE
    if not 0 <= i < sf.SMS_LEN:
        raise ValueError(f"adres SMS ${adres_sms:04X} poza $C000-$DFFF")
    o = int(model().map[i])
    return None if o < 0 else o


def from_sms(ram: bytes | bytearray | np.ndarray, stan: bytearray | None = None) -> tuple[bytearray, bytearray]:
    """RAM SMS (8192 B) -> (stan natywny, uklad 4096 B). Gdy podano stan, aktualizuje go w miejscu
    (pola natywne N, np. layout_ptr, zostaja nietkniete)."""
    m = model()
    r = np.frombuffer(bytes(ram), np.uint8) if not isinstance(ram, np.ndarray) else ram.astype(np.uint8, copy=False)
    if r.shape != (sf.SMS_LEN,):
        raise ValueError(f"RAM SMS ma {r.size} B, oczekiwano {sf.SMS_LEN}")
    st = np.zeros(m.state_size, np.uint8) if stan is None else np.frombuffer(stan, np.uint8).copy()
    st[m.N] = r[m.S]
    for (i, o) in m.objptr:
        v = int(r[i]) | int(r[i + 1]) << 8
        if v == 0:
            w = 0
        else:
            d = v - m.ol_sms
            if d < 0 or d % m.slot_sms or d // m.slot_sms >= 32:
                raise ValueError(f"g_object_ptrs: ${v:04X} nie jest adresem slotu obiektu")
            w = m.ol_nat + d // m.slot_sms * m.slot_nat
        st[o] = w >> 8
        st[o + 1] = w & 0xFF
    return bytearray(st.tobytes()), bytearray(r[:sf.LAYOUT_LEN].tobytes())


def to_sms(stan: bytes | bytearray, uklad: bytes | bytearray | None = None,
           pochodne: dict | None = None, sprawdz: bool = True) -> bytearray:
    """Stan natywny (+ uklad, + pola pochodne jako {nazwa: bytes|int}) -> RAM SMS 8192 B (bajty bez pola = 0)."""
    m = model()
    st = np.frombuffer(bytes(stan), np.uint8)
    if st.size < m.state_size:
        raise ValueError(f"stan ma {st.size} B, oczekiwano {m.state_size}")
    if sprawdz and m.pad and st[m.pad].any():
        o = m.pad[int(np.flatnonzero(st[m.pad])[0])]
        raise ValueError(f"bajt wyrownania p24 pod offsetem natywnym {o} <> 0")
    r = np.zeros(sf.SMS_LEN, np.uint8)
    r[m.S] = st[m.N]
    for (i, o) in m.objptr:
        w = int(st[o]) << 8 | int(st[o + 1])
        if w == 0:
            v = 0
        else:
            d = w - m.ol_nat
            if d < 0 or d % m.slot_nat or d // m.slot_nat >= 32:
                raise ValueError(f"wskaznik obiektu {w} (offset natywny) nie jest slotem")
            v = m.ol_sms + d // m.slot_nat * m.slot_sms
        r[i] = v & 0xFF
        r[i + 1] = v >> 8
    if uklad is not None:
        r[:sf.LAYOUT_LEN] = np.frombuffer(bytes(uklad), np.uint8)[:sf.LAYOUT_LEN]
    for nazwa, w in (pochodne or {}).items():
        i, dl = m.pochodne[nazwa]
        b = int(w).to_bytes(dl, "little") if isinstance(w, int) else bytes(w)
        r[i:i + dl] = np.frombuffer(b, np.uint8)
    return bytearray(r.tobytes())


def pochodne_z_sms(ram: bytes | bytearray | np.ndarray) -> dict[str, bytes]:
    """Wartosci pol pochodnych (D) z RAM SMS - do testow tozsamosci i do podstawienia w to_sms."""
    m = model()
    r = bytes(ram)
    return {n: r[i:i + dl] for n, (i, dl) in m.pochodne.items()}


def _selftest(ref: str) -> int:
    sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "test"))
    import m3_trace as mt
    t = mt.Trace(ref)
    m = model()
    mk = maska(pochodne=True)
    zle = 0
    for i in range(len(t)):
        ram = bytes(t.ram(i))
        stan, uklad = from_sms(ram)
        wyj = to_sms(stan, uklad, pochodne_z_sms(ram))
        roznice = np.flatnonzero(np.frombuffer(bytes(wyj), np.uint8)[mk] != np.frombuffer(ram, np.uint8)[mk])
        if len(roznice):
            zle += 1
            if zle <= 3:
                idx = np.flatnonzero(mk)[roznice[:8]]
                print(f"  rekord {i} (krok {int(t.kroki[i])}): {len(roznice)} B rozne, np. " +
                      ", ".join(f"${sf.SMS_BASE + int(x):04X}" for x in idx))
    n = int(mk.sum())
    print(f"from_sms -> to_sms: {len(t)} rekordow, maska {n} B z 8192 "
          f"(pola SMS {int(maska().sum())}, pochodne {n - int(maska().sum())}), "
          f"{'IDENTYCZNE' if not zle else f'ROZNE w {zle} rekordach'}")
    return 1 if zle else 0


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser(description="Test from_sms -> to_sms na rekordach sladu referencyjnego")
    ap.add_argument("--ref", required=True, help="plik .m3t")
    sys.exit(_selftest(ap.parse_args().ref))
