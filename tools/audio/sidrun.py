"""Uruchamianie pliku PSID na emulatorze 6502 (py65) -> stan rejestrow SID na ramke + migawki RAM do szukania petli.

Odpowiednik SIDDump (zrzut stanu po kazdym wywolaniu procedury play, 50 Hz PAL), ale dowolnie dlugi. Uzywany przez
`sid2paula.py --find-loop`. Plik SID jest tylko lokalny (poza repo, AGENTS.md par. 5); wynik trafia do build/ i do
tools/audio/loops.json (same metadane).

Kontrola poprawnosci: wynik dla pierwszych ramek musi byc zgodny ze zrzutem tekstowym (`compare_with_dump`).
"""
from __future__ import annotations

import hashlib
import struct
from pathlib import Path

from py65.devices.mpu6502 import MPU
from py65.memory import ObservableMemory

STUB = 0x0334            # bufor kasety C64: wolny, tu stoi `JSR adres : JMP *`


def parse_psid(data: bytes) -> dict:
    if data[:4] not in (b"PSID", b"RSID"):
        raise ValueError("to nie jest plik PSID")
    ver, off, load, init, play, songs, start = struct.unpack_from(">HHHHHHH", data, 4)
    speed = struct.unpack_from(">L", data, 18)[0]
    payload = data[off:]
    if load == 0:
        load = payload[0] | payload[1] << 8
        payload = payload[2:]
    return {"version": ver, "load": load, "init": init, "play": play, "songs": songs, "start": start,
            "speed": speed, "payload": payload, "sha256": hashlib.sha256(data).hexdigest()}


class SidRun:
    """Maszyna 6502 z podpietym 'SID' (zapisy do $D400-$D41C trafiaja do tablicy rejestrow)."""

    def __init__(self, psid: dict):
        self.psid = psid
        self.regs = bytearray(32)
        mem = ObservableMemory()
        mem.subscribe_to_write(range(0xD400, 0xD420), self._sid_write)
        mem.subscribe_to_read(range(0xD400, 0xD420), self._sid_read)
        self.mem = mem
        self.mpu = MPU(memory=mem)
        self.log: list = []                       # zapisy w biezacej ramce: (rejestr, wartosc)
        for i in range(0x10000):
            mem._subject[i] = 0
        p = psid["payload"]
        for i, b in enumerate(p):
            mem._subject[psid["load"] + i] = b

    def _sid_write(self, addr, val):
        self.regs[addr - 0xD400] = val
        self.log.append((addr - 0xD400, val))

    def _sid_read(self, addr, _val=None):
        return 0

    def _call(self, addr: int, a: int = 0, limit: int = 3_000_000) -> None:
        m = self.mem._subject
        m[STUB:STUB + 6] = bytes([0x20, addr & 0xFF, addr >> 8, 0x4C, (STUB + 3) & 0xFF, (STUB + 3) >> 8])
        mpu = self.mpu
        mpu.pc = STUB
        mpu.a, mpu.x, mpu.y = a, 0, 0
        mpu.sp = 0xFF
        mpu.p = 0x04
        n = 0
        while mpu.pc != STUB + 3:
            mpu.step()
            n += 1
            if n > limit:
                raise RuntimeError(f"procedura ${addr:04X} nie wraca")

    def init(self, subtune: int) -> None:
        """subtune liczony od 1 (jak w subtunes.json); SID dostaje A = subtune - 1."""
        self._call(self.psid["init"], subtune - 1)

    def play_frame(self) -> None:
        self.log = []
        self._call(self.psid["play"])

    def ram_hash(self) -> bytes:
        m = self.mem._subject
        return hashlib.blake2b(bytes(m[0:0xD000]), digest_size=12).digest()


def run_tune(sid_path, subtune: int, frames: int, keep_hashes: bool = False):
    """Zwraca (lista 25-bajtowych stanow rejestrow SID po kazdej ramce, lista skrotow RAM albo None)."""
    psid = parse_psid(Path(sid_path).read_bytes())
    r = SidRun(psid)
    r.init(subtune)
    states = [bytes(r.regs[:25])]                     # ramka 0 zrzutu = stan po init (ramka 0 zrzutu; patrz compare_with_dump)
    hashes = [r.ram_hash()] if keep_hashes else None
    for _ in range(frames):
        r.play_frame()
        states.append(bytes(r.regs[:25]))
        if keep_hashes:
            hashes.append(r.ram_hash())
    return states, hashes


def regs_to_voice(regs: bytes, v: int) -> dict:
    o = 7 * v
    return {"freq": regs[o] | regs[o + 1] << 8, "pul": (regs[o + 2] | regs[o + 3] << 8) & 0xFFF, "wf": regs[o + 4],
            "ad": regs[o + 5], "sr": regs[o + 6]}
