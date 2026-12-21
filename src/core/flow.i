; =====================================================================
; flow.i - stale automatu przebiegu aktu (WP-R8): fazy, kody "co dalej", czasy w tickach (PAL)
; Wspolne dla flow.s, tally.s, step.s. Wymaga: core/macros.i (ST_*), gen/state.i. Bezpieczny wielokrotnie.
; Czasy = liczba IRQ SMS (PAL) wyliczona z referencji Mesena (docs/plan-rdzen.md 1.6, 8 R-3):
;   wyjscie z poziomu (rekord-less tick) + 41 + 60 + 28 = 130 wywolan random_A miedzy ostatnim rekordem zycia a krokiem -16
;   (smierc-kolce: 130); ekran wyniku od wejscia do powrotu = 1 + 17 + 120 + liczenie + <=180 (ekrany-pal-...-tabliczka-m10: 618
;   przy 300 iteracjach liczenia); game over = 1 + 14 + 120 + <=180 (go-pal: 315).
; =====================================================================
        ifnd FLOW_I
FLOW_I  equ 1

; --- fazy (flow_phase) ---
FP_PLAY         equ 0           ; gra - step_main wykonuje zwykly tick
FP_FADE         equ 1           ; fade_screen_to_black 00:0A40: 41 IRQ (4 kroki co 10 IRQ + 1 IRQ wstepny)
FP_DELAY        equ 2           ; 60 IRQ przerwy przed ladowaniem (00:1CCF), na koncu rst $20
FP_LOAD         equ 3           ; 28 IRQ ladowania poziomu (load_and_run_level do kroku -16)
FP_TALLY        equ 4           ; ekran wyniku (handle_level_score_screen 00:155E), podfazy flow_sub
FP_GAMEOVER     equ 5           ; ekran game over (run_game_over_screen 00:1401)
FP_PAUSE        equ 6           ; petla pauzy (handle_game_paused 00:1E9E)
FP_FADEUP       equ 7           ; (FLOW_ACTS) palette_fade_up 00:0B60 przed etapem specjalnym, potem FP_LOAD
FP_END          equ 8           ; (FLOW_ACTS) zakonczenie gry: run_ending_and_credits 00:258B (ending.s), podfazy flow_sub = ES_*

; --- co po wygaszeniu (flow_after) ---
FA_RESTART      equ 0           ; smierc: ten sam poziom od punktu kontrolnego (kod 2)
FA_TALLY        equ 1           ; koniec aktu: ekran wyniku (kod 1)
FA_GAMEOVER     equ 2           ; zycia = 0: ekran game over (kod 0 po ekranie)
FA_NEWGAME      equ 3           ; pelny reset gry i GHZ1 (po game over, po wyjsciu z dema)
FA_NEXTACT      equ 4           ; po ekranie wyniku: GHZ1 od nowa bez resetu gry, punkt kontrolny skasowany
FA_TELE         equ 6           ; (FLOW_ACTS) teleport (iy_0D b2 / iy_06 b4): po 1. wygaszaniu drugie wygaszanie (FA_TELE2)
FA_TELE2        equ 7           ; (FLOW_ACTS) 2. wygaszanie z @run_this_level; przerwa 60 pomijana przy iy_06 b4; potem ST_NEXTLEVEL, flow_map = 0
FA_CONTINUE     equ 8           ; (FLOW_ACTS) game over z kontynuacja: wygaszanie 41, potem ST_NEXTLEVEL z tym samym aktem (mapa, flow_map = 1)
FA_TITLE        equ 5           ; (FLOW_TITLE) po wygaszeniu dema: status ST_TITLE (reset_game_state + run_title_screen po stronie platformy)

; --- czasy (ticki = IRQ) ---
FLOW_FADE_TICKS  equ 41         ; 1 + 4 * 10
FLOW_DELAY_TICKS equ 60
FLOW_LOAD_TICKS  equ 28
FLOW_FADEUP_TICKS equ 50        ; palette_fade_up 00:0B60: 1 + 9 + 4 x 10 IRQ; krok palety widoczny w tickach 11, 21, 31, 41 (zmierzone: sp1E-pal.json,
                                ; ram_w_score_ret irqs 1869 -> ram_x05_loadrun irqs 1919 = 50)
FLOW_FADEUP_FIRST equ 11        ; numer ticku (flow_cnt) pierwszego kroku palety; kolejne co 10
TALLY_LOAD_TICKS equ 18         ; 1 (wait 00:1572) + 17 (load_art, tilemapy)
TALLY_LOAD_SS_TICKS equ 17      ; ekran wyniku etapu specjalnego: mapa ARTMAP_05_61E9 ($95 B) o 1 IRQ krotsza (pomiar: sp1E-pal s_score -> s_score_ret = 318)
CONT_DIGIT_TICKS equ 60         ; ekran kontynuacji: 60 IRQ na cyfre odliczania 9..0 (00:1490, b = $3C)
TALLY_SHOW_TICKS equ 120        ; 00:1676 b = $78
TALLY_END_TICKS  equ 180        ; 00:16C2 b = $B4
GO_LOAD_TICKS    equ 15         ; 1 (wait 00:140D) + 14
GO_SHOW_TICKS    equ 120
GO_END_TICKS     equ 180

; --- podfazy ekranow ---
FS_LOAD         equ 0
FS_SHOW         equ 1
FS_COUNT        equ 2           ; tylko ekran wyniku
FS_END          equ 3
FS_CONT         equ 4           ; tylko ekran game over: odliczanie kontynuacji 9..0 (run_game_over_screen@player_has_continues 00:1477)

; --- zakonczenie gry (E8, ending.s; docs/pelna-gra.md 2.11): podfazy flow_sub w FP_END ---
ES_LOAD         equ 0           ; ladowanie obrazu konca: EN_K1 IRQ (00:2597-00:25D8), na koncu obraz wlaczony
ES_GTOG         equ 1           ; dobre zakonczenie: 60 ticki, szmaragd w ($70,$60) (00:25ED)
ES_SPIN         equ 2           ; dobre zakonczenie: 61 x 2 ticki obrotu 3 par szmaragdow (00:2610); muzyka $13
ES_FUP          equ 3           ; palette_fade_up do bieli: 50 ticki
ES_K2           equ 4           ; EN_K2 tick: ARTMAP_05_69A9 przy bialym obrazie (00:267D)
ES_FDOWN        equ 5           ; fade_screen_down_to_palette PAL3_ending_tally: 50 ticki
ES_PRE          equ 6           ; 240 ticki przed wynikiem koncowym (00:2693)
ES_SCORE        equ 7           ; wynik koncowy (handle_final_score_screen 00:172F): etapy end_ss
ES_POST         equ 8           ; 240 ticki po wyniku (00:269C)
ES_FADE         equ 9           ; fade_screen_to_black: 41 ticki
ES_WAIT         equ 10          ; 120 ticki czerni (00:26A5)
ES_K3           equ 11          ; ladowanie napisow: EN_K3 (EN_K3G po dobrym zakonczeniu) ticki (00:26AB-00:2721)
ES_CFADE        equ 12          ; palette_fade_in_banks_01_02 PAL3_credits: 50 ticki, sprite'y bez animacji
ES_CRED         equ 13          ; skrypt napisow (run_credits_text_sequence 00:2795), muzyka $0E
ES_HOLD         equ 14          ; po napisach: oryginal wisi na stale (00:2715); D4: przycisk -> tytul

EN_K1           equ 12          ; IRQ ladowania obrazu konca (PAL; Mesen, SonicA8-dev m6w-k3end-pal; NTSC 15)
EN_K2           equ 1           ; IRQ ARTMAP_05_69A9 po bieli
EN_K3           equ 19          ; IRQ ladowania napisow po zlym zakonczeniu (NTSC 23)
EN_K3G          equ 20          ; jw. po dobrym zakonczeniu (o 1 IRQ dluzej; NTSC 25)
EN_SPIN_STEPS   equ 61          ; kroki obrotu szmaragdow (po 2 ticki)
LEVEL_ENDING    equ $13         ; g_level po teleporcie z poziomu $12: brak naglowka poziomu = run_ending_and_credits
ST_ENDING       equ 7           ; status core_tick w trakcie zakonczenia (ekrany konca: rs_screen RSCR_END*)
RSCR_END        equ 6           ; rs_screen: obraz konca (atlas mapy 1 ART_0C_0000, ARTMAP_05_6830, PAL3_ending_tally); takze tlo wyniku koncowego (zle zakonczenie)
RSCR_END_B      equ 7           ; rs_screen: jw., ale mapa ARTMAP_05_69A9 (po dobrym zakonczeniu: po bieli); tlo wyniku koncowego (dobre zakonczenie)
RSCR_CREDITS    equ 8           ; rs_screen: napisy (atlas mapy 2 ART_0C_1801, kafle sprite'ow ART_09_4B0A, ARTMAP_05_6C61, PAL3_credits)

; --- adresy SMS danych ekranow (obraz ROM rdzenia: a4 + adres) ---
ROM_PAL_GAMEOVER equ $14FC      ; PAL3_game_over 00:14FC (32 B)
ROM_RING_BONUS   equ $151C      ; LUT_normal_stage_ring_bonus_2byte_BCD_big_endian 00:151C ($01 $00)
ROM_TIME_NONE    equ $151E      ; time_bonus_nothing 00:151E (premia zerowa, 4 B)
ROM_TIME_BOUNDS  equ $153E      ; LUT_time_bonus_upper_bounds 00:153E (8 x min, sek BCD)
ROM_TIME_SCORES  equ $154E      ; LUT_time_bonus_scores 00:154E (8 x wskaznik LE na 4 B)
ROM_PAL_TALLY    equ $1B8D      ; PAL3_score_tally 00:1B8D (32 B)

        endif

RSF_ON_BIT      equ 0           ; bit 0 starszego bajtu rs_flags (RSF_ON = $0001 w slowie BE: bajt +1)
RSCR_BLACK      equ 1           ; rs_screen: czarny ekran
RSCR_TALLY      equ 2           ; rs_screen: ekran wyniku
RSCR_GAMEOVER   equ 3           ; rs_screen: ekran game over
RSCR_TALLY_SS   equ 4           ; rs_screen: ekran wyniku etapu specjalnego (ARTMAP_05_61E9: bez numeru aktu; cyfry w rs_main, docs/pelna-gra.md 2.2)
RSCR_CONTINUE   equ 5           ; rs_screen: game over z ekranem kontynuacji (tlo game over + ikona i napis CONTINUE; cyfra odliczania w rs_main)
LEVEL_SKY3      equ $11         ; SKY3: bez ekranu wyniku (FLOW_ACTS)
LEVEL_SPECIAL   equ $1C         ; g_level >= $1C: etapy specjalne (bez premii czasowej)
