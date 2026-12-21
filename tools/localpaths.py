"""Lokalne sciezki zrodel poza repo (SID, slad PSG, logo, dezasemblacja): jedno miejsce rozwiazywania.

Kolejnosc: zmienna srodowiskowa -> klucz w local/paths.json (poza gitem) -> None. Zaden z nich nie jest wymagany do budowy:
gdy zrodel brak, budowa uzywa gotowych danych z repo (music/, tools/data/; tools/audio/pack_audio.py, tools/gen_htgfx.py).

Klucze paths.json / zmienne srodowiskowe:
  sonic_sid        SONIC_SID          plik PSID z muzyka (Sonic_the_Hedgehog.sid)
  sonic_sid_dumps  SONIC_SID_DUMPS    katalog zrzutow tekstowych SIDDump (tylko --verify-dump i --dump)
  sfx_ref          SONIC_SFX_REF      slad rejestrow PSG efektow (sfx_ref_pal.json)
  hacktro_logo     SONIC_HT_LOGO      plik logo hacktro (webp); domyslnie assets/hacktro/logo.webp
  sms_disasm       SONIC_SMS_DISASM   dezasemblacja SMS (diet.asm); tylko jednorazowe generatory danych
"""
from __future__ import annotations

import json
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PATHS_FILE = ROOT / "local" / "paths.json"

ENV = {"sonic_sid": "SONIC_SID", "sonic_sid_dumps": "SONIC_SID_DUMPS", "sfx_ref": "SONIC_SFX_REF",
       "hacktro_logo": "SONIC_HT_LOGO", "sms_disasm": "SONIC_SMS_DISASM"}


def get(key: str) -> Path | None:
    """Sciezka dla klucza (zmienna srodowiskowa, potem local/paths.json) albo None; istnienia nie sprawdza."""
    v = os.environ.get(ENV.get(key, ""))
    if not v and PATHS_FILE.is_file():
        try:
            v = json.loads(PATHS_FILE.read_text(encoding="utf-8")).get(key)
        except (OSError, ValueError):
            v = None
    return Path(v) if v else None
