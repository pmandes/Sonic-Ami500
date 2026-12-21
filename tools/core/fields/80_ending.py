# Fragment 80_ending: pola TYLKO NATYWNE zakonczenia gry (E8, src/core/ending.s; docs/pelna-gra.md "2.11 E8").
# Stan automatu zakonczenia: flow_phase = FP_END (8), flow_sub = ES_* (podfaza), flow_cnt = licznik ticków podfazy.
# Pola SMS uzywane przez logike (tmp_08 = ekran wyniku koncowego 0..2, g_ending_special_bonus_BCD_big_endian, g_good_ending_*) sa w 00_base.py.

N("end_good", "u8", group="flow",
  uwaga="1 = dobre zakonczenie (szmaragdy >= 6 przy obrazie konca, 00:25E3); wybiera dlugosc ladowania napisow (20 zamiast 19 IRQ)")
N("end_ss", "u8", group="flow",
  uwaga="etap liczenia wyniku koncowego 0..8 (handle_final_score_screen 00:172F: oczekiwania 180, 60*, 180, 180, 30*, 180, 180, 30*, 480; * = petla)")
N("end_rel", "u8", group="flow",
  uwaga="1 = przycisk puszczony po koncu napisow (dodatek portu, D4): dopiero potem kolejne wcisniecie wraca do tytulu")
N("end_cptr", "u16", group="flow",
  uwaga="adres SMS nastepnego bajtu skryptu napisow (credits_text_sequence_script_data 00:2905)")
N("end_cwait", "u16", group="flow",
  uwaga="pozostale ticki biezacego oczekiwania skryptu napisow (znak 8, przewiniecie 12, $FD n)")
N("end_ckind", "u8", group="flow",
  uwaga="rodzaj biezacego oczekiwania skryptu: 0 znak (po nim druk), 1 czekanie $FD, 2 krok przewiniecia $FC")
N("end_cscr", "u8", group="flow", uwaga="pozostale kroki przewiniecia ($FC n)")
N("end_cx", "u8", group="flow", uwaga="kolumna nastepnego znaku napisow (g_HUD_FFstr_buf[0])")
N("end_cy", "u8", group="flow", uwaga="wiersz napisow (g_HUD_FFstr_buf[1])")
N("end_cch", "u8", group="flow", uwaga="znak oczekujacy na druk (g_HUD_FFstr_buf_2)")
N("end_spr", "raw", 16, group="flow",
  uwaga="4 animowane sprite'y napisow: po 4 B (wskaznik SMS wpisu animacji w.BE, licznik klatki b, wypelnienie); g_credits_sprites 00:D322")

# --- render_state: kontrakt dla ekranow zakonczenia (docs/pelna-gra.md 2.11) ---
N("rs_end_stage", "u8", group="render",
  uwaga="ekran wyniku koncowego: 0 brak nakladki, 1 ramki + naglowek CHAOS EMERALD, 2 + naglowek SONIC LEFT, 3 + naglowek SPECIAL BONUS i usuniecie X (kumulatywnie)")
N("rs_end_txt_seq", "u8", group="render",
  uwaga="napisy: licznik zdarzen druku znaku (zmiana = platforma drukuje kafel rs_end_txt_ch w komorce (rs_end_txt_x, rs_end_txt_y) mapy nazw)")
N("rs_end_txt_x", "u8", group="render", uwaga="napisy: kolumna komorki mapy nazw SMS (0-31)")
N("rs_end_txt_y", "u8", group="render", uwaga="napisy: wiersz komorki mapy nazw SMS (0-27)")
N("rs_end_txt_ch", "u8", group="render", uwaga="napisy: kafel (bajt skryptu) do wpisania w komorke")
N("rs_end_scroll_seq", "u8", group="render",
  uwaga="napisy: licznik krokow przewiniecia (zmiana = platforma kopiuje 10 komorek kolumn 18-27 wierszy 11-19 o wiersz wyzej, 9 wierszy)")
