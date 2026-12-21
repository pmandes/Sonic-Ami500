# Fragment 80_flow: pola TYLKO NATYWNE automatu przebiegu aktu (WP-R8, docs/plan-rdzen.md 4.1, 7).
# Pola SMS (tmp_04..08 = premia i licznik wyniku, g_level_restart_countdown_timer, iy_07 b3 = pauza) sa w 00_base.py.
# Grupa "flow": stan automatu; core_init_level czysci tylko flow_phase (koniec startu poziomu = faza gry).

N("flow_cnt", "u16", group="flow",
  uwaga="licznik tickow biezacej fazy/podfazy (wygaszanie 1..41, przerwa 1..60, ladowanie 1..28, ekrany)")
N("flow_phase", "u8", group="flow",
  uwaga="0 gra, 1 wygaszanie, 2 przerwa, 3 ladowanie, 4 ekran wyniku, 5 game over, 6 pauza (flow.i FP_*)")
N("flow_sub", "u8", group="flow",
  uwaga="podfaza ekranu wyniku / game over: 0 ladowanie, 1 pokaz, 2 liczenie (tylko wynik), 3 oczekiwanie na koniec")
N("flow_after", "u8", group="flow",
  uwaga="co po wygaszeniu: 0 restart po smierci, 1 ekran wyniku, 2 game over, 3 nowa gra, 4 GHZ1 od nowa po wyniku (FA_*)")

# Przepływ aktów (docs/pelna-gra.md 1.7): rdzen ustawia g_level i zglasza ST_NEXTLEVEL; flow_map mowi platformie, co pokazac.
N("flow_act", "u8", group="flow",
  uwaga="przy ST_NEXTLEVEL: numer aktu (indeks naglowka poziomu) do zaladowania: g_next_level_override_target gdy iy_06 b4 (teleport), inaczej g_level")
N("flow_ret_level", "u8", group="flow",
  uwaga="poziom, do ktorego wraca gra po etapie specjalnym (oryginal: push af w 00:1FF9, pop 00:200A)")
N("flow_map", "u8", group="flow",
  uwaga="przy ST_NEXTLEVEL: 1 = platforma pokazuje mape swiata, 0 = czarny ekran (reszta przejscia odliczona juz przez rdzen)")
