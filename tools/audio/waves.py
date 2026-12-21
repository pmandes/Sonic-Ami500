"""Pula krotkich, zapetlonych fal 8-bit signed dla Pauli (docs/plan-platforma.md par. 8.3, docs/audio.md).

Katalog fal ma stale, nazwane identyfikatory (krotki: ('sq', li, k) itd.). Konwertery pracuja na nazwach; pula
na dysk zawiera tylko uzyte fale (albo wszystkie: --all), a strumienie dostaja indeksy z tablicy deskryptorow.

Fale (wszystkie dlugosci parzyste, wartosci -127..127, bez skladowej stalej):
  ('sil',)               cisza, 4 B (2 slowa)
  ('sq', li, k)          prostokat o dlugosci LENGTHS[li], wypelnienie k/16 (k = 1..8; symetria d <-> 1-d, wiec 8 wariantow),
                         faza WYSOKA na poczatku (zmiana wypelnienia bez trzasku); liczba probek wysokich = max(1, round(L*k/16))
  ('sq50', L)            prostokat 50% L = 2 (dla SFX; L = 4..32 to ('sq', li, 8))
  ('tri', li), ('saw', li)   trojkat i pila
  ('noise', dec)         szum SID (LFSR 23 bit, 8 odczepow jak w SID), dec = 1, 2, 4 -> 4096 / 2048 / 1024 B (tylko katalog --all)
  ('psgnoise',)          szum bialy PSG SMS (LFSR 16 bit, odczepy 0 i 3), 4096 B, jedna probka na przesuniecie (tylko --all)
  ('nseg', 'sid'|'psg', dec, L, k)   SEGMENT szumu: L probek (parzyste) z tablicy szumu od przesuniecia (k mod NSEG_K)*L.
                         Paula przelacza AUDxLC/LEN dopiero po koncu biezacej petli, wiec dluga tablica szumu grala by
                         po przejsciu szum -> ton nawet pol sekundy z okresem tonu; segment trwa <= 1 ramki
                         (L * okres <= NSEG_CCK), a konwertery wybieraja co ramke szumu kolejne k.
  ('flt', lev, 'sq', li, k)   prostokat po filtrze dolnoprzepustowym 12 dB/okt (przyblizenie filtra SID, glos z routingiem),
                         lev 1 = odciecie 5 x czestotliwosc podstawowa, lev 2 = 2 x
"""
from __future__ import annotations

import os
import struct
import zlib

import numpy as np

TAB_MAGIC = b"WTAB"            # naglowek waves_tab.bin: "WTAB", pool_id.l, count.w, pad.w (12 B), potem 8 B na fale
TAB_HEADER = 12
PAULA_CLK_PAL = 3546895          # takt kolorow PAL (okres Pauli liczony w tych taktach)
PER_MIN = 124
LENGTHS = (256, 128, 64, 32, 16, 8, 4)
PREFERRED_PER = 220              # preferowany okres minimalny: blad kwantyzacji okresu <= 0,5/220 = 0,23 %
FLT_RATIO = {1: 5.0, 2: 2.0}     # odciecie filtra / czestotliwosc podstawowa dla wariantow filtrowanych
AMP = 127
NSEG_CCK = 70000                 # maks. czas petli fali szumu w taktach koloru (ramka PAL = 313 * 227 = 71051)
# liczba roznych segmentow na kombinacje (dec, L): rozmiar puli vs powtarzalnosc szumu. Pomiar calego banku gry (wszystkie utwory + SFX,
# docs/audio.md): K=4 -> 11098 B, K=3 -> 9834 B, K=2 -> 7930 B. Domyslnie 4 (brzmienie zaakceptowane przez uzytkownika): caly bank x 2
# (pesymistyczny zapas przesuniecia o granice 64 KiB, PTF_NO64K) = 22 196 B miesci sie w POOL_WAVES 23 KiB (include/pools.i).
NSEG_K = int(os.environ.get("SONIC_NSEG_K", "4"))
_NSEG_LADDER = (2, 4, 8, 16, 24, 32, 48, 64, 96, 128, 192, 256, 384, 512, 768, 1024, 1536, 2048, 4096)


# ------------------------------------------------------------------ generatory

def square(L: int, high: int) -> np.ndarray:
    """Prostokat: `high` probek wysokich (+127) na poczatku, reszta niska tak, by srednia byla 0."""
    lo = -round(AMP * high / (L - high))
    w = np.full(L, lo, dtype=np.int16)
    w[:high] = AMP
    return w


def high_count(L: int, k: int) -> int:
    return max(1, min(L // 2, round(L * k / 16)))


def triangle(L: int) -> np.ndarray:
    ph = (np.arange(L) + 0.5) / L
    return np.round(AMP * (1 - 4 * np.abs(ph - 0.5))).astype(np.int16)


def sawtooth(L: int) -> np.ndarray:
    ph = (np.arange(L) + 0.5) / L
    return np.round(AMP * (2 * ph - 1)).astype(np.int16)


def sid_noise(n: int = 4096) -> np.ndarray:
    """Szum SID: LFSR 23 bit (zasilanie 0x7FFFF8, sprzezenie bity 22 i 17), wyjscie z bitow 22,20,16,13,11,7,4,2."""
    reg = 0x7FFFF8
    out = np.empty(n, dtype=np.int16)
    taps = (22, 20, 16, 13, 11, 7, 4, 2)
    for i in range(n):
        reg = ((reg << 1) | (((reg >> 22) ^ (reg >> 17)) & 1)) & 0x7FFFFF
        v = 0
        for t in taps:
            v = (v << 1) | ((reg >> t) & 1)
        out[i] = max(-AMP, min(AMP, v - 128))
    return out


def psg_noise(n: int = 4096) -> np.ndarray:
    """Szum bialy PSG SMS: LFSR 16 bit, sprzezenie = parzystosc bitow 0 i 3, wejscie w bit 15, wyjscie bit 0."""
    reg = 0x8000
    out = np.empty(n, dtype=np.int16)
    for i in range(n):
        out[i] = AMP if reg & 1 else -AMP
        fb = (reg ^ (reg >> 3)) & 1
        reg = (reg >> 1) | (fb << 15)
    return out


def lowpass(w: np.ndarray, ratio: float) -> np.ndarray:
    """Filtr dolnoprzepustowy 12 dB/okt (Butterworth, zero fazowy) dla jednego okresu fali; ratio = fc / f0."""
    L = len(w)
    spec = np.fft.rfft(w.astype(float))
    n = np.arange(len(spec))
    spec *= 1.0 / np.sqrt(1.0 + (n / ratio) ** 4)
    spec[0] = 0.0
    y = np.fft.irfft(spec, L)
    peak = np.max(np.abs(y))
    if peak > AMP:
        y *= AMP / peak                     # tylko tlumienie: przesterowanie zabronione, glosnosc spada jak w filtrze
    return np.round(y).astype(np.int16)


# ------------------------------------------------------------------ katalog

def _build_catalog() -> list:
    names = [("sil",)]
    names += [("sq", li, k) for li in range(len(LENGTHS)) for k in range(1, 9)]
    names += [("sq50", 2)]
    names += [("tri", li) for li in range(len(LENGTHS))]
    names += [("saw", li) for li in range(len(LENGTHS))]
    names += [("noise", d) for d in (1, 2, 4)]
    names += [("psgnoise",)]
    names += [("flt", lev, "sq", li, k) for lev in (1, 2) for li in range(len(LENGTHS)) for k in range(1, 9)]
    return names


CATALOG = _build_catalog()
ID = {name: i for i, name in enumerate(CATALOG)}          # nazwa -> stabilny numer w katalogu

_NOISE_CACHE: dict = {}


def wave_data(name: tuple) -> bytes:
    """Zawartosc fali (signed 8-bit) dla nazwy z katalogu."""
    kind = name[0]
    if kind == "sil":
        w = np.zeros(4, dtype=np.int16)
    elif kind == "sq":
        L = LENGTHS[name[1]]
        w = square(L, high_count(L, name[2]))
    elif kind == "sq50":
        w = square(name[1], name[1] // 2)
    elif kind == "tri":
        w = triangle(LENGTHS[name[1]])
    elif kind == "saw":
        w = sawtooth(LENGTHS[name[1]])
    elif kind == "noise":
        if "sid" not in _NOISE_CACHE:
            _NOISE_CACHE["sid"] = sid_noise()
        w = _NOISE_CACHE["sid"][:: name[1]]
    elif kind == "psgnoise":
        if "psg" not in _NOISE_CACHE:
            _NOISE_CACHE["psg"] = psg_noise()
        w = _NOISE_CACHE["psg"]
    elif kind == "nseg":
        _, src, dec, L, k = name
        if src == "sid":
            if "sid" not in _NOISE_CACHE:
                _NOISE_CACHE["sid"] = sid_noise()
            base = _NOISE_CACHE["sid"][::dec]
        else:
            if "psg" not in _NOISE_CACHE:
                _NOISE_CACHE["psg"] = psg_noise()
            base = _NOISE_CACHE["psg"]
        start = (k % NSEG_K) * L % len(base)
        w = np.roll(base, -start)[:L]
    elif kind == "flt":
        L = LENGTHS[name[3]]
        w = lowpass(square(L, high_count(L, name[4])), FLT_RATIO[name[1]])
    else:
        raise KeyError(name)
    if len(w) % 2:
        raise AssertionError(f"fala {name} ma nieparzysta dlugosc")
    return w.astype(np.int8).tobytes()


# ------------------------------------------------------------------ dobor dlugosci i okresu

def choose_length(freq_hz: float, prev_li: int | None = None) -> int:
    """Indeks dlugosci fali (czas petli L * okres = takt / f jest niezalezny od L; dla f < ~51 Hz petla jest
    dluzsza niz ramka - nieuniknione): najwieksza L z okresem >= PREFERRED_PER; histereza: poprzednia dlugosc zostaje, gdy okres
    miesci sie w 190..600 (blad <= 0,26 %)."""
    if prev_li is not None:
        p = PAULA_CLK_PAL / (freq_hz * LENGTHS[prev_li])
        if 190 <= p <= 600 and p >= PER_MIN:
            return prev_li
    for li, L in enumerate(LENGTHS):
        if PAULA_CLK_PAL / (freq_hz * L) >= PREFERRED_PER:
            return li
    return len(LENGTHS) - 1


def sort_key(name: tuple):
    """Kolejnosc fal w puli: fale katalogowe wg numeru, segmenty szumu (spoza katalogu) po nich, leksykograficznie."""
    return (ID.get(name, len(ID)), repr(name))


def noise_segment(src: str, dec: int, per: int, k: int) -> tuple:
    """Nazwa segmentu szumu dla okresu `per`: dlugosc L z drabinki, L * per <= NSEG_CCK i L <= tablica (po decymacji)."""
    n = 4096 // dec if src == "sid" else 4096
    lim = min(n, NSEG_CCK // per)
    L = max(l for l in _NSEG_LADDER if l <= max(lim, 2))
    return ("nseg", src, dec, L, k % NSEG_K)


def limit_noise(track: list, loop_frame: int | None = None) -> None:
    """Skraca segmenty szumu z podgladem nastepnej ramki (w miejscu).

    Zeton nastepnej ramki moze zmienic okres od razu, a falę dopiero po koncu petli, wiec stary segment gra z NOWYM okresem:
    wymagane L_stara * max(okres_stara, okres_nowa) <= NSEG_CCK. Dla ostatniej ramki z petla nastepna = ramka loop_frame.
    """
    n = len(track)
    for i, (per, name, vol) in enumerate(track):
        if vol == 0 or name is None or name[0] != "nseg":
            continue
        nxt = track[i + 1] if i + 1 < n else (track[loop_frame] if loop_frame is not None else None)
        worst = per
        if nxt is not None and nxt[2] > 0 and nxt[0] is not None:
            worst = max(per, nxt[0])
        _, src, dec, _, k = name
        track[i] = (per, noise_segment(src, dec, worst, k), vol)


def period_for(freq_hz: float, L: int) -> int:
    """Okres Pauli dla fali o dlugosci L i czestotliwosci freq_hz (zaokraglony, ograniczony do 124..65535)."""
    p = round(PAULA_CLK_PAL / (freq_hz * L))
    return max(PER_MIN, min(65535, p))


def cents(f_real: float, f_ideal: float) -> float:
    return 1200.0 * float(np.log2(f_real / f_ideal))


# ------------------------------------------------------------------ pula

def build_pool(names: list | None = None) -> dict:
    """Buduje pule: names = lista uzytych fal (kolejnosc = indeksy w tablicy deskryptorow); None = caly katalog.

    Zwraca {blob, desc (lista (ofs, len_words)), index (nazwa -> indeks), pool_id, table (bytes: naglowek 12 B +
    ptr.l, len_words.w, pad.w na fale)}.
    Identyczne fale dziela dane (deduplikacja). ptr = offset od poczatku blob (loader dodaje adres w Chip).
    """
    names = list(CATALOG if names is None else names)
    if names and names[0] != ("sil",):
        names = [("sil",)] + [n for n in names if n != ("sil",)]     # indeks 0 = cisza (domyslna fala)
    blob = bytearray()
    seen: dict = {}
    desc = []
    for n in names:
        d = wave_data(n)
        if d not in seen:
            seen[d] = len(blob)
            blob += d
        desc.append((seen[d], len(d) // 2))
    entries = b"".join(struct.pack(">LHH", o, lw, 0) for o, lw in desc)
    pool_id = zlib.crc32(bytes(blob) + entries) & 0xFFFFFFFF
    table = TAB_MAGIC + struct.pack(">LHH", pool_id, len(desc), 0) + entries
    return {"blob": bytes(blob), "desc": desc, "index": {n: i for i, n in enumerate(names)}, "table": table,
            "pool_id": pool_id}
