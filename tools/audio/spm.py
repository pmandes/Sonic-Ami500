"""Format strumieni audio .spm (muzyka, 3 glosy) i banku SFX (jeden glos): zapis, odczyt, dekoder kontrolny.

Wszystko big-endian, wyrownane do slowa (docs/plan-platforma.md par. 8.4, docs/audio.md).

Stan glosu w ramce = (per, wave, vol):
  per  - okres Pauli (124..65535) albo None (bez znaczenia, gdy vol == 0),
  wave - numer fali w tablicy deskryptorow (indeks; w strumieniu zapisany jako indeks * 8) albo None,
  vol  - glosnosc 0..64.
Tor (track) = lista takich stanow, jeden na ramke 50 Hz.

Zetony strumienia (slowo 16 bit, bity 15-14 = rodzaj):
  00 + n (14 bit)                    czekaj n ramek bez zmian (n >= 1)
  01 + b13 PER, b12 WAVE, b6-0 VOL  ustaw glosnosc; gdy PER - nastepne slowo = okres; gdy WAVE - nastepne slowo
                                     (po okresie) = indeks fali * 8; trwa 1 ramke
  10 + b13-7 (n-1), b6-0 VOL         sama glosnosc, trzymana n ramek (1..128)
  11 + 0                             koniec (cisza, stop)
  11 + 1                             skok do punktu petli (nie zuzywa ramki)

Plik .spm: 'SPM2', frames.w, loop_frame.w ($FFFF = bez petli), ofs_v0.l, ofs_v1.l, ofs_v2.l (od poczatku pliku),
loop_ofs_v0..2.l (od poczatku pliku, 0 gdy brak petli), pool_id.l (identyfikator puli fal z tego samego builda:
crc32(waves.bin + deskryptory), sprawdzany przez odtwarzacz w trybie debug). Naglowek 36 B.

Bank SFX: 'SFX2', n.w, pad.w, pool_id.l, n x ofs.l (od poczatku pliku), potem efekty. Efekt: priorytet.b, flagi.b (bit0 = petla),
loop_ofs.w (od poczatku efektu, $FFFF = brak), zetony. Priorytet jak sterownik SMS: 1 wazniejszy, 2 zwykly.
"""
from __future__ import annotations

import struct

MAGIC_SPM = b"SPM2"
MAGIC_SFX = b"SFX2"
HEADER_LEN = 36
SFX_TAB_OFS = 12
NO_LOOP = 0xFFFF
PER_MIN = 124            # najmniejszy okres Pauli uzywany przez projekt (docs/plan-platforma.md par. 8.2)
PER_MAX = 0xFFFF
VOL_MAX = 64
WAIT_MAX = 0x3FFF        # zeton 00: n w 14 bitach
HOLD_MAX = 128           # zeton 10: n-1 w 7 bitach

T_END = 0xC000
T_LOOP = 0xC001

# stan = (per, wave, vol); None = bez znaczenia (tylko gdy vol == 0)


def _same(a, b) -> bool:
    return a == b


def encode_voice(track: list, loop_frame: int | None = None, wave_index=None) -> tuple[bytes, int]:
    """Koduje tor jednego glosu. Zwraca (bajty strumienia, offset punktu petli w strumieniu lub -1).

    wave_index: slownik id fali -> indeks w tablicy deskryptorow (None = id jest juz indeksem).
    Gdy loop_frame != None, stan w tej ramce jest zapisany jawnie (okres i fala, o ile vol > 0), a na koncu stoi skok
    do petli; w przeciwnym razie zeton konca. Ramki ciszy (vol == 0) zachowuja poprzedni okres i fale.
    """
    n = len(track)
    words: list[int] = []
    cur_per = None
    cur_wave = None
    cur_vol = -1          # glosnosc jawnie od pierwszej ramki (efekt zastepujacy grajacy nie moze odziedziczyc starej)
    loop_ofs = -1
    resync = False        # po punkcie petli pierwszy dzwiekowy zeton zapisuje okres i fale jawnie
    i = 0

    def widx(w):
        return wave_index[w] if wave_index is not None else w

    while i < n:
        if loop_frame is not None and i == loop_frame:
            loop_ofs = 2 * len(words)
            resync = True
            cur_vol = -1          # glosnosc tez jawnie (stan na koncu przebiegu moze byc inny)
        per, wave, vol = track[i]
        forced = resync
        need_per = need_wave = False
        if vol > 0:
            if per is None or wave is None:
                raise ValueError(f"ramka {i}: vol {vol} > 0 bez okresu/fali")
            if not (PER_MIN <= per <= PER_MAX):
                raise ValueError(f"ramka {i}: okres {per} poza zakresem")
            need_per = forced or per != cur_per
            need_wave = forced or wave != cur_wave
        # granica kolejnej ramki z punktem petli nie moze byc przekroczona przez zeton zbiorczy
        limit = n if (loop_frame is None or i >= loop_frame) else loop_frame
        if need_per or need_wave:
            words.append(0x4000 | (0x2000 if need_per else 0) | (0x1000 if need_wave else 0) | vol)
            if need_per:
                words.append(per)
                cur_per = per
            if need_wave:
                words.append(widx(wave) * 8)
                cur_wave = wave
            cur_vol = vol
            if vol > 0:
                resync = False
            i += 1
            continue
        # stan niezmieniony poza ewentualnie glosnoscia
        j = i + 1
        while j < limit and _eq_state(track[j], vol, cur_per, cur_wave) and not (resync and track[j][2] > 0):
            j += 1
        # j = pierwsza ramka, ktora sie roznia (albo granica)
        run = j - i
        if vol != cur_vol:
            run = min(run, HOLD_MAX)
            words.append(0x8000 | ((run - 1) << 7) | vol)
            cur_vol = vol
            i += run
        else:
            run = min(run, WAIT_MAX)
            words.append(run)
            i += run
    words.append(T_LOOP if loop_frame is not None else T_END)
    return struct.pack(f">{len(words)}H", *words), loop_ofs


def _eq_state(st, vol, cur_per, cur_wave) -> bool:
    """Czy stan ramki jest identyczny jak biezacy (glosnosc vol, okres i fala po ewentualnym ustawieniu)."""
    per, wave, v = st
    if v != vol:
        return False
    if v == 0:
        return True                       # cisza: okres i fala bez znaczenia
    return per == cur_per and wave == cur_wave


def decode_voice(data: bytes, start: int, loop_ofs: int | None, nframes: int, wave_ids=None) -> list:
    """Dekoder kontrolny: czyta strumien od offsetu start, zwraca nframes stanow (per, wave, vol).

    wave_ids: slownik indeks -> id fali (odwrotnosc wave_index); None = indeks bez zmiany.
    Po zetonie konca - cisza (vol 0); skok do petli bez zuzycia ramki. Stan poczatkowy: per/wave None, vol 0.
    """
    out: list = []
    pos = start
    per = None
    wave = None
    vol = 0
    jumps_without_frame = 0
    while len(out) < nframes:
        (w,) = struct.unpack_from(">H", data, pos)
        pos += 2
        kind = w >> 14
        if kind == 0:
            n = w & 0x3FFF
            if n == 0:
                raise ValueError("zeton oczekiwania n = 0")
            out.extend([(per, wave, vol)] * n)
            jumps_without_frame = 0
        elif kind == 1:
            vol = w & 0x7F
            if w & 0x2000:
                (per,) = struct.unpack_from(">H", data, pos)
                pos += 2
            if w & 0x1000:
                (idx,) = struct.unpack_from(">H", data, pos)
                pos += 2
                if idx % 8:
                    raise ValueError("indeks fali nie jest wielokrotnoscia 8")
                idx //= 8
                wave = wave_ids[idx] if wave_ids is not None else idx
            out.append((per, wave, vol))
            jumps_without_frame = 0
        elif kind == 2:
            vol = w & 0x7F
            n = ((w >> 7) & 0x7F) + 1
            out.extend([(per, wave, vol)] * n)
            jumps_without_frame = 0
        else:
            if w & 1:
                if loop_ofs is None or loop_ofs < 0:
                    raise ValueError("skok do petli bez punktu petli")
                jumps_without_frame += 1
                if jumps_without_frame > 2:
                    raise ValueError("petla bez ramek")
                pos = loop_ofs
            else:
                # koniec: cisza do konca
                vol = 0
                out.extend([(per, wave, 0)] * (nframes - len(out)))
    return out[:nframes]


def normalize(track: list) -> list:
    """Postac porownywalna: w ramkach ciszy okres/fala = None."""
    return [(p, w, v) if v > 0 else (None, None, 0) for (p, w, v) in track]


# ---------------------------------------------------------------- plik .spm

def write_spm(tracks: list, loop_frame: int | None, wave_index=None, pool_id: int = 0) -> bytes:
    """tracks: 3 tory o rownej dlugosci. Zwraca zawartosc pliku .spm."""
    if len(tracks) != 3 or len({len(t) for t in tracks}) != 1:
        raise ValueError("oczekiwano 3 torow o rownej dlugosci")
    frames = len(tracks[0])
    if frames > 0xFFFE:
        raise ValueError("za duzo ramek")
    if loop_frame is not None and not (0 <= loop_frame < frames):
        raise ValueError("loop_frame poza zakresem")
    body = bytearray()
    ofs = []
    lofs = []
    for t in tracks:
        data, lo = encode_voice(t, loop_frame, wave_index)
        ofs.append(HEADER_LEN + len(body))
        lofs.append(ofs[-1] + lo if lo >= 0 else 0)
        body += data
    hdr = MAGIC_SPM + struct.pack(">HH", frames, NO_LOOP if loop_frame is None else loop_frame)
    hdr += struct.pack(">3L3LL", *ofs, *lofs, pool_id)
    assert len(hdr) == HEADER_LEN
    return bytes(hdr + body)


def read_spm(data: bytes, wave_ids=None) -> dict:
    """Dekoduje plik .spm do {frames, loop_frame, tracks (3 x lista stanow), voice_bytes}."""
    if data[:4] != MAGIC_SPM:
        raise ValueError("zly znacznik pliku .spm")
    frames, loop = struct.unpack_from(">HH", data, 4)
    ofs = struct.unpack_from(">3L", data, 8)
    lofs = struct.unpack_from(">3L", data, 20)
    loop_frame = None if loop == NO_LOOP else loop
    tracks = []
    for v in range(3):
        lo = lofs[v] if loop_frame is not None else None
        tracks.append(decode_voice(data, ofs[v], lo, frames, wave_ids))
    ends = list(ofs[1:]) + [len(data)]
    pool_id = struct.unpack_from(">L", data, 32)[0]
    return {"frames": frames, "loop_frame": loop_frame, "tracks": tracks, "pool_id": pool_id,
            "voice_bytes": [e - s for s, e in zip(ofs, ends)], "ofs": ofs, "loop_ofs": lofs}


# ---------------------------------------------------------------- bank SFX

def write_sfx_bank(effects: list, wave_index=None, pool_id: int = 0) -> bytes:
    """effects: lista slownikow {prio, track, loop_frame (lub None)}; kazdy efekt = jeden glos."""
    n = len(effects)
    head = MAGIC_SFX + struct.pack(">HHL", n, 0, pool_id)
    table_len = 4 * n
    blobs = []
    pos = len(head) + table_len
    ofs = []
    for e in effects:
        data, lo = encode_voice(e["track"], e.get("loop_frame"), wave_index)
        looped = lo >= 0
        blob = struct.pack(">BBH", e["prio"], 1 if looped else 0, (4 + lo) if looped else NO_LOOP) + data
        ofs.append(pos)
        pos += len(blob)
        blobs.append(blob)
    return head + struct.pack(f">{n}L", *ofs) + b"".join(blobs)


def read_sfx_bank(data: bytes, frames: list, wave_ids=None) -> list:
    """Dekoduje bank; frames = liczba ramek do odczytu dla kazdego efektu (dlugosc toru wejsciowego)."""
    if data[:4] != MAGIC_SFX:
        raise ValueError("zly znacznik banku SFX")
    n = struct.unpack_from(">H", data, 4)[0]
    ofs = struct.unpack_from(f">{n}L", data, SFX_TAB_OFS)
    out = []
    for k in range(n):
        prio, flags, lo = struct.unpack_from(">BBH", data, ofs[k])
        loop_ofs = ofs[k] + lo if lo != NO_LOOP else None
        end = ofs[k + 1] if k + 1 < n else len(data)
        trk = decode_voice(data, ofs[k] + 4, loop_ofs, frames[k], wave_ids)
        out.append({"prio": prio, "flags": flags, "loop_ofs": lo, "track": trk, "bytes": end - ofs[k]})
    return out
