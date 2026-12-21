# Fragment 01_native: pola TYLKO NATYWNE rdzenia (bez odpowiednika w RAM SMS): kontekst, render_state,
# audio_events, dbg_*. Wlasciciel: WP-R1 (docs/plan-rdzen.md 4.2, 4.3, 2.3).
# Pola natywne nie biora udzialu w from_sms/to_sms; render/audio zrzuca core_run do pliku pobocznego <nazwa>.rs.

# --- kontekst rdzenia (grupa "core") ---
N("layout_ptr", "u32", group="core", uwaga="adres bufora ukladu poziomu (4096 B; 1 KiB wierszy ROM tuz przed nim) - ustawia core_bind")
N("nat_rom_a4", "u32", group="core", uwaga="wartosc a4: adres obrazu core_rom minus CORE_ROM_BASE (core_bind +0); CORE_ENTER laduje a4 stad")
N("nat_tabs_ptr", "u32", group="core", uwaga="adres core_tabs.bin (BE; offsety TABS_* z coredata.i) - core_bind +4; LEA_TABS")
N("nat_level_ptr", "u32", group="core", uwaga="adres level_XX.bin (dane poziomu, uklad LV_* z coredata.i; kopia wzorcowa) - core_bind +8 albo core_bind_level")
N("nat_flags_ptr", "u32", group="core", uwaga="adres LV_FLAGS biezacego poziomu (256 B flag blokow strefy) - ustawia core_bind_level")
N("nat_specials_ptr", "u32", group="core", uwaga="adres LV_SPECIALS biezacego poziomu (256 B kodow blokow specjalnych) - ustawia core_bind_level")
N("core_input", "u16", group="core", uwaga="input_snapshot biezacego ticku (core_tick, d0.w)")
N("core_status", "u16", group="core", uwaga="status zwracany przez core_tick: 0 gra, 1 poziom gotowy, 2 przejscie, 3 wynik, 4 game over, 5 tytul (ST_TITLE, tylko FLOW_TITLE)")
N("core_step", "s16", group="core", uwaga="numer kroku (-16..), prowadzi step.s (WP-R2); w R1 nieuzywany")
N("core_flags", "u16", group="core", uwaga="b0 tryb demo, b1 rozgrzewka (WP-R2), b7 demo przerwane przyciskiem (tylko FLOW_TITLE: step.s)")

# --- render_state (docs/plan-rdzen.md 4.2) - grupa "render", zrzucana do .rs ---
N("rs_flags", "u16", group="render", uwaga="b0 obraz wl., b1 paleta, b2 klatka pierscienia, b3 grafika Sonica, b4 lata, b5 zestaw grafiki, b6 ikona")
N("rs_screen", "u8", group="render", uwaga="0 poziom, 1 czarny ekran, 2 wynik aktu, 3 game over, 4 wynik etapu specjalnego, 5 game over z kontynuacja")
N("rs_ring_frame", "u8", group="render", uwaga="klatka grafiki pierscienia 0-5")
N("rs_cam_x", "u16", group="render", uwaga="g_level_scroll_x (piksele swiata) po kroku 11")
N("rs_cam_y", "u16", group="render")
N("rs_sonic_art", "u16", group="render", uwaga="b15 w lewo, b0-7 klatka 0-41")
N("rs_art_set", "u8", group="render", uwaga="kafle sprite'ow $00-$7F: 0 strefa, 1 tabliczka, 2 boss, 3 zapas (docs/pelna-gra.md 1.2)")
N("rs_icon_id", "u8", group="render")
N("rs_icon_slice", "u8", group="render")
N("rs_n_sonic", "u8", group="render", uwaga="liczba drawables Sonica (iskry, mapa)")
N("rs_n_main", "u8", group="render", uwaga="liczba drawables obiektow")
N("rs_hud_flags", "u8", group="render", uwaga="b0 pierscienie (iy_05 b2), b1 czas (iy_07 b5)")
N("rs_hud_lives", "u8", group="render")
N("rs_hud_rings_bcd", "u8", group="render")
N("rs_hud_min", "u8", group="render")
N("rs_hud_sec_bcd", "u8", group="render")
N("rs_patch_kind", "u8", group="render", uwaga="1 pierscien, 2 kafle (kwiat), 0 brak")
N("rs_patch_x", "u16", group="render", uwaga="lata 2x2 kafle tla, piksele swiata")
N("rs_patch_y", "u16", group="render")
N("rs_patch_tiles", "raw", 4, group="render")
N("rs_palette", "raw", 32, group="render", uwaga="wynikowa paleta SMS --BBGGRR (0-15 tlo, 16-31 sprite'y)")
N("rs_sonic", "raw", 32, group="render", uwaga="4 drawables po 8 B: kind.b, art.b, id.w, x.w, y.w")
N("rs_main", "raw", 320, group="render", uwaga="40 drawables po 8 B (R-7: harness sprawdza przepelnienie)")
N("rs_n_front", "u8", group="render", uwaga="liczba drawables NAD Sonikiem (rs_front); zerowane co tick, tylko z ticku (docs/pelna-gra.md 1.7)")
N("rs_front", "raw", 128, group="render", uwaga="16 drawables po 8 B (format jak rs_main) rysowane nad Sonikiem; pierwszy wpis na samej gorze")

# --- audio_events (docs/plan-rdzen.md 4.3) - grupa "audio" ---
N("ae_n", "u8", group="audio", uwaga="liczba wpisow kolejki (zerowana na poczatku ticku), max 8")
N("ae_lost", "u8", group="audio", uwaga="licznik utraconych zdarzen (przepelnienie kolejki)")
N("ae_q", "u16", 8, group="audio", uwaga="8 wpisow po 2 B: cmd.b, arg.b (1 MUSIC, 2 STOP, 3 SFX, 4 FADE_OUT, 5 PAUSE, 6 RESUME, 7 TEMPO)")

# --- dbg_* (6 B, zawsze kompilowane; naglowek rekordu sladu) - grupa "dbg" ---
N("dbg_tr_in", "u8", group="dbg", uwaga="wejscie widziane przez Sonica (zapis PO obiektach)")
N("dbg_tr_int", "u8", group="dbg", uwaga="zamiar: wejscie po obsludze dema ($FF w rozgrzewce)")
N("dbg_tr_fl", "u8", group="dbg", uwaga="flagi rekordu: b0 Sonic uruchomiony, b1 IRQ przed Sonikiem, b2 rozgrzewka, b3 demo")
N("dbg_tr_irq", "u8", group="dbg", uwaga="IRQ kroku: 1 + dodatkowe")
N("dbg_todo", "u16", group="dbg", uwaga="licznik wejsc w zaslepki TODO")
N("dbg_todo_id", "u16", group="dbg", uwaga="id ostatniej zaslepki TODO (makro TODO id)")
N("dbg_oob", "u8", group="dbg", uwaga="licznik odczytow bloku spoza ukladu (R-2); bramki wymagaja 0")
