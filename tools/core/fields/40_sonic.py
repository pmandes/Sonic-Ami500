# Fragment 40_sonic: pola TYLKO NATYWNE funkcji Sonica (WP-R4a, docs/plan-rdzen.md 7).
# Pola SMS (Sonic, fizyka, liczniki) sa juz w 00_base.py - tu tylko dane, ktorych w RAM SMS nie ma.

# Znacznik "tempo muzyki przyspieszone przez buty": sonic_objfunc zglasza zdarzenie TEMPO 1 tylko przy przejsciu
# 0 -> 1 i TEMPO 0 przy 1 -> 0 (oryginal wpisuje snd_music_tick_tempo co tick; platforma dostaje zdarzenia zboczowe).
N("sonic_tempo_fast", "u8", group="core",
  uwaga="1 = zgloszono TEMPO 1 (buty); wraca na 0 z TEMPO 0")
