; =====================================================================
; titleflow.s - przebieg od zimnego startu / game over / konca dema do pierwszego ticku poziomu (issue #5, #6):
;   main@reset_game_state 00:1C4E -> run_title_screen 00:1287 -> run_world_map 00:0C52 (mapa swiata, issue #6) -> fade_screen_to_black
;   00:0A40 + przerwa 60 + load_and_run_level 00:1CED -> poziom (stan kroku -16 z core_init_level).
;
; Rdzen NIE jest tickowany w tym czasie, wiec generator liczb losowych (random_A wolane w KAZDYM IRQ SMS, 00:00D8) przesuwamy
; stalymi liczbami IRQ z pomiarow Mesena (docs/plan-rdzen.md, ekran tytulowy): core_rng_skip(n). Ziarno na starcie poziomu =
; T + M + 225 wywolan z ziarna 0 (T = iteracja tytulu z przyciskiem albo 687, M = iteracja mapy z przyciskiem albo 300;
; demo: 687 + 300 + 225 = 1212). Skladniki (IRQ liczone od wejscia do run_title_screen; zimny start dodaje 1 IRQ od wlaczenia):
;   tytul   20 + T          wait 1 + ladowanie 19 + T iteracji (kazda iteracja ma wlasny wait; ta z przyciskiem tez)
;   mapa    24 + 50 + 1 + M ladowanie 1 + 23, rozjasnianie 50, render sprite'ow 1 (napis strefy), M iteracji petli
;   wyjscie 41 + 60 + 28    wygaszanie (mapa), przerwa, ladowanie poziomu do kroku -16
; Ladowanie z dysku nie wplywa na ziarno: liczby sa stale, czas rzeczywisty (VBlanki) tylko pilnuje tempa (1 iteracja = 1 VBlank PAL).
; Mapa swiata (tf_map_run, src/render/worldmap.s): obraz tla + latki (napis strefy, zycia, znacznik aktu) + paleta w krokach SMS;
;   uklad czasu (k = numer ramki od wejscia w mape): patrz naglowek tf_map_run i docs/plan-platforma.md (sekcja "Mapa swiata").
;
; Publiczne:
;   game_enter   core_reset_game, tytul, mapa swiata, wygaszanie i czekanie jak w oryginale, core_init_level; po powrocie platforma wola
;                level_enter. Wejscie: a6 = CUSTOM, rdzen zwiazany, renderer zainicjowany (frame_init). Niszczy: d0-d1/a0-a1.
; Definicje buildu (DEBUG): MAP_ACT_PRESS=N (wymuszone wejscie w ramce N akcji Robotnika), MAP_SHOTS=1 (lista ramek mapy build/ocs/map_shots.i: wiersz "MSHOT kkkk" i przytrzymanie obrazu 250 VBlankow; k = numer
;   ramki od wejscia w mape, zrzut po pracy ramki k), TITLE_JOY=T / MAP_JOY=M / MAP_JOY_PASS=P / JOY_FIRE=1 (przycisk przez sprzet: input_poll -> FIFO; patrz plan-platforma.md, runda 2), TITLE_FAST=1 (przyciski w 1. iteracji tytulu i mapy, bez pomijania hacktro), TITLE_PRESS=N (przycisk w iteracji N tytulu; wejscie z portu ignorowane; 0 = nigdy), MAP_PRESS=M (jw. mapa),
;   TITLE_SHOTS=1 (lista iteracji tytulu build/ocs/title_shots.i: wiersz "SHOT nnnn" i przytrzymanie obrazu 250 VBlankow).
; Dziennik (DEBUG): "PASS T= M= BTN= DEMO=" po kazdym przejsciu tytul + mapa; "TITLE T=hhhh M=hhhh DEMO=hhhh SEED=hhhh" tuz przed core_init_level
;   (ziarno po wszystkich przesunieciach); "TFRAME txt= hand= all= late= defer=" (czas ramki tytulu, patrz tf_meas), "MFRAME map= late=" (czas ramki mapy: maksimum i liczba pomiarow >= 300).
; =====================================================================

        ifd     MAP_JOY
        ifnd    MAP_JOY_PASS
MAP_JOY_PASS equ 1
        endc
        endc
; TITLE_FAST (DEBUG, NIE pomija hacktro): przycisk wymuszony w 1. iteracji tytulu i mapy - test hacktro/wejscia przechodzi do gry
        ifd     TITLE_FAST
        ifnd    TITLE_PRESS
TITLE_PRESS equ 1
        endc
        ifnd    MAP_PRESS
MAP_PRESS equ 1
        endc
        endc
        include "platform.i"
        include "macros.i"
        include "render.i"
        include "audio_hw.i"
        include "gen/assets.i"
        include "gen/assetids.i"
        include "gen/state.i"
        include "core/macros.i"
        include "core/flow.i"                   ; RSCR_BLACK (rs_screen 1 = czarny ekran; fr_prev_screen != 0: level_enter robi screen_leave)

        xref    vbl_count, asset_ptr, core_state
        ifd     A500_512
        xref    low_clean, low_phase_load, disk_motor_off, disk_cache_inval
        endc
        xref    frame_wait, frame_wait_n, fifo_get, fifo_clear, fr_seen, fr_prev_screen
        xref    core_reset_game, core_init_level, core_rng_skip
        xref    title_init, title_load, title_patch, title_patch_a1, title_palette, title_anim, screen_show
        xref    ttl_early, ttl_nonearly, ttl_minmar
        xref    wm_init, wm_select, wm_pal_black, wm_pal_in, wm_pal_out, wm_zone, wm_lives, wm_marker, wm_marker_get, wm_marker_n
        xref    wm_robo_init, wm_robo_draw, wm_robo_clear, wm_patch_back
        xref    bgl_start, bgl_active, bgl_result, act_bind, act_fatal
        xref    aud_vars, audio_events, trainer_get_level, trainer_apply, fr_in_edge, fr_in_n
        ifd     TITLE_JOY
        xref    in_test_btn
        else
        ifd     MAP_JOY
        xref    in_test_btn
        endc
        endc
        xref    dbg_putc, dbg_puts, dbg_hex16, dbg_nl, now_lines
        xdef    game_enter, level_next
        ifd     DEMO_JOY
        xref    dj_cnt
        endc

TF_TITLE_PRE    equ 20                  ; IRQ przed iteracja 1 bez jej wlasnego waita: wait 1 + ladowanie 19 (zimny start i po game over: dokladnie 20)
; Dodatkowe IRQ w przebiegu tytulu wg powodu wejscia (STALE EMPIRYCZNE, Mesen 2: logs/mesen/r1_demo.lua, r2_again.lua, r4_press.lua; liczone jako
; (IRQ mapy - IRQ wejscia w run_title_screen) - T - 20). Hipoteza (niezweryfikowana): obciazenie IRQ sterownikiem dzwieku podczas ladowania
; tytulu, zalezne od stanu muzyki / wygaszania po poprzedniej rozgrywce. Zimny start: 0 ladowania, ale 1 IRQ PRZED wejsciem (Mesen: TITLE irq=1).
TF_EX_COLD      equ 1                   ; zimny start: IRQ od wlaczenia do run_title_screen (tytul laduje sie 20 IRQ)
TF_EX_DEMO      equ 1                   ; po naturalnym koncu dema (licznik): ladowanie 21 IRQ
TF_EX_DEMO_BTN  equ 2                   ; po demie przerwanym przyciskiem: ladowanie 22 IRQ (stale dla przerwania w ticku 17, 100, 300 i 900)
TF_EX_AGAIN     equ 1                   ; powtorzony tytul (.again: demo + przycisk na mapie): ladowanie 21 IRQ (po 1. tytule i po demie)
TF_MAP_PRE      equ 24+50+1             ; mapa: wait + ladowanie 23, rozjasnianie 50, render sprite'ow 1
TF_LEAVE        equ 41+60+28            ; wygaszanie, przerwa, ladowanie poziomu GHZ1 (inne poziomy: tf_leave_tab = 41 + 60 + K_LLOAD wg poziomu)
TF_TEXT_PERIOD  equ 100                 ; tmp_08 liczy 0..99
TF_TEXT_SHOW    equ $40                 ; napis widoczny, gdy licznik < $40
TF_SPECIAL      equ $1c                 ; pierwszy etap specjalny (g_level $1C-$23): bez mapy swiata
TF_MAP_MAX      equ 300                 ; iteracji petli mapy bez przycisku
TF_BTN_MASK     equ (1<<IN_BTN1)|(1<<IN_BTN2)
TF_HOLD         equ 250                 ; przytrzymanie obrazu przy zrzucie testowym (VBlanki)
TF_FADE_STEP    equ 10                  ; ramek na krok rozjasniania / wygaszania (SMS 00:0A7B, 00:0BED)
TF_FADE_STEPS   equ 4                   ; liczba krokow (4; trzeci doprowadza do celu / czerni, czwarty bez zmiany)
TF_FADE_FIRST   equ 34                  ; k, po ktorym wchodzi krok 1 rozjasniania (czern 25..34: 1 + 9 oczekiwan + k = 24 ladowania)
TF_PEND_MAX     equ 6                   ; pojemnosc kolejki latek oczekujacych (zycia 2 + znacznik 1 + zapas na odlozone)

        ifd     DEBUG
TF_MK   set     1                               ; licznik k (oczekiwan na ramke mapy) istnieje w DEBUG (MFRAME at=) i z MAP_SHOTS
        endc
        ifd     MAP_SHOTS
TF_MK   set     1
        endc

; MWAIT - oczekiwanie na ramke mapy (frame_wait) z licznikiem k (DEBUG, MAP_SHOTS) i znacznikiem poczatku pracy ramki (DEBUG)
MWAIT   macro
        bsr     frame_wait
        ifd     TF_MK
        addq.w  #1,tf_mk
        endc
        ifd     DEBUG
        bsr     tf_mark
        endc
        endm
; MSHOT - koniec pracy ramki mapy: pomiar czasu (DEBUG, rodzaj 3) i punkt zrzutu (MAP_SHOTS); NISZCZY d0 (d1-d7/a0-a6 zachowane)
MSHOT   macro
        ifd     DEBUG
        moveq   #3,d0
        bsr     tf_meas
        endc
        ifd     MAP_SHOTS
        bsr     tf_mshot
        endc
        endm

        section code,code

; ----------------------------------------------------------------------
; game_enter - patrz naglowek pliku
;   Wyjscie : rdzen w stanie kroku -16 poziomu 0 (tryb gry albo demo), kolejka audio rdzenia z MUSIC poziomu; fr_prev_screen != 0
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
game_enter:
        movem.l d2-d7/a2-a5,-(sp)
        lea     CUSTOM,a6
        lea     core_state,a2
        move.l  vbl_count,fr_seen
        ifd     DEBUG
        clr.l   tf_lmax                         ; pomiar ramki tytulu liczony od tego wejscia w gre (patrz tf_meas)
        clr.l   tf_lmax+4
        clr.l   tf_lmax+8
        clr.l   tf_lmax+12
        clr.w   tf_late
        clr.w   tf_mlate
        clr.w   ttl_nonearly
        move.w  #$7fff,ttl_minmar
        clr.w   tf_defer
        endc
        ifd     DEMO_JOY
        clr.w   dj_cnt                          ; test: licznik ticki dema liczone od tego wejscia w gre
        endc
        btst    #0,core_flags+1(a2)             ; powrot z DEMA (core_flags b0, jeszcze przed core_reset_game): dodatkowe IRQ ladowania tytulu zalezy
        beq.s   .nodemo                         ; od powodu wejscia (tabela TF_EX_*): naturalny koniec 1, przerwanie przyciskiem (core_flags b7) 2;
        moveq   #TF_EX_DEMO,d0                  ; po game over (go-pal) i przy zimnym starcie ladowanie ma dokladnie 20 IRQ
        btst    #7,core_flags+1(a2)
        beq.s   .dx
        moveq   #TF_EX_DEMO_BTN,d0
.dx:    move.b  d0,tf_cold                      ; tf_cold = dodatkowe IRQ nastepnego przebiegu tytulu (zimny start: 1 = TF_EX_COLD)
.nodemo:
        move.w  g_random_seed(a2),d0            ; reset_game_state nie rusza generatora: biezace ziarno (zimny start: 0)
        bsr     core_reset_game
        bsr     trainer_apply                   ; jednorazowo na start gry: licznik etapow specjalnych z wyboru trainera (hacktro.s)
        ifnd    A500_512
        lea     asset_ptr,a0
        movea.l ASSET_TITLE*4(a0),a0
        bsr     title_init
        bsr     tf_wm_init                      ; latki i paleta map swiata (map.bin, map2.bin)
        endc
.again:
        ifd     A500_512
        bsr     tf_low_title
        endc
        bsr     tf_title                        ; d0.w = T, d1.b = 1 gdy koniec animacji (tryb demo)
        move.w  d0,d4                           ; d4 = T
        move.b  d1,d5                           ; d5 = demo (tytul bez przycisku)
        add.w   #TF_TITLE_PRE,d0
        moveq   #0,d1
        move.b  tf_cold,d1                      ; dodatkowe IRQ tego przebiegu (tabela TF_EX_*)
        clr.b   tf_cold
        add.w   d1,d0
        bsr     core_rng_skip
        moveq   #0,d0                           ; poziom mapy: demo ROM zawsze poziom 0; gra - poziom wybrany w trainerze (jak core_init_level nizej)
        tst.b   d5
        bne.s   .maplv
        jsr     trainer_get_level               ; d0.w = g_level (numer poziomu = wiersz act_files_tab)
.maplv: move.w  d0,d7                           ; d7 = poziom (mapa, akt, core_init_level)
        cmp.w   #TF_SPECIAL,d7
        blo.s   .map
        lea     tf_q_stop(pc),a0                ; start z trainera od etapu specjalnego: oryginal nie ma dla niego mapy
        bsr     audio_events                    ; (przejscie po akcie tez jest bez mapy, patrz level_next); cisza przed wymiana puli
        move.w  d7,d0
        bsr     tf_load_black
        moveq   #0,d6                           ; M = 0: mapy nie bylo
        bra.s   .game
.map:   move.w  d7,d0
        bsr     tf_map_run                      ; d0.w = poziom -> d0.w = M, d1.b = 1 gdy przycisk; akt (act_load) wczytany w tle mapy
        move.w  d0,d6                           ; d6 = M
        move.b  d1,d3                           ; d3 = przycisk na mapie
        ifd     DEBUG
        move.w  d0,-(sp)
        bsr     tf_pass_log                     ; wiersz PASS (ziarno testu = suma przejsc tytul + mapa); niszczy d0
        move.w  (sp)+,d0
        endc
        add.w   #TF_MAP_PRE,d0
        add.w   tf_act_irqs,d0                  ; + ramki akcji mapy (Robotnik przed poziomami 2, 5, 8; 0 bez akcji)
        bsr     core_rng_skip
        tst.b   d5
        beq.s   .game                           ; tytul z przyciskiem: zawsze do poziomu
        tst.b   d3
        beq.s   .game
        move.b  #TF_EX_AGAIN,tf_cold            ; .again: powtorzony tytul laduje sie 21 IRQ (Mesen r2_again.lua: 22 IRQ do mapy przy T = 1)
        bra     .again                          ; demo + przycisk na mapie: main@reset_game_state (00:1CBA), tytul bez wygaszania
.game:  ifd     TITLE_JOY
        tst.b   d5
        bne.s   .keepb                          ; demo: przycisk zostaje (ST_TITLE po demie, jak w scenariuszach Mesena); gra: patrz nizej
        clr.b   in_test_btn                     ; test: przycisk puszczony na czas wygaszania (do konca TF_LEAVE FIFO dostaje probki bez niego)
.keepb:
        else
        ifd     MAP_JOY
        tst.b   d5
        bne.s   .keepb
        clr.b   in_test_btn
.keepb:
        endc
        endc
        cmp.w   #TF_SPECIAL,d7
        bhs.s   .nomap                          ; bez mapy nie ma czego wygaszac
        bsr     tf_exit_map                     ; wygaszanie mapy, czern, przerwa 60, STOP muzyki, RNG: 41 + 60 + K_LLOAD(poziom d7)
.nomap:
        ifd     DEBUG
        lea     t_title(pc),a0
        bsr     dbg_puts
        move.w  d4,d0
        bsr     dbg_hex16
        lea     t_m(pc),a0
        bsr     dbg_puts
        move.w  d6,d0
        bsr     dbg_hex16
        lea     t_demo(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.b  d5,d0
        bsr     dbg_hex16
        lea     t_seed(pc),a0
        bsr     dbg_puts
        move.w  g_random_seed(a2),d0
        bsr     dbg_hex16
        bsr     dbg_nl
        lea     t_tfr(pc),a0                    ; czas ramki tytulu: maksima w liniach rastra od VBlanku (patrz tf_meas)
        bsr     dbg_puts
        move.l  tf_lmax,d0
        bsr     dbg_hex16
        lea     t_tfh(pc),a0
        bsr     dbg_puts
        move.l  tf_lmax+4,d0
        bsr     dbg_hex16
        lea     t_tfa(pc),a0
        bsr     dbg_puts
        move.l  tf_lmax+8,d0
        bsr     dbg_hex16
        lea     t_tfl(pc),a0
        bsr     dbg_puts
        move.w  tf_late,d0
        bsr     dbg_hex16
        lea     t_tfd(pc),a0
        bsr     dbg_puts
        move.w  tf_defer,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        lea     t_mfr(pc),a0                    ; czas ramki mapy (rodzaj 3: praca po oczekiwaniu: latki, palety, znacznik; maksimum, bezwzgledna linia)
        bsr     dbg_puts
        move.l  tf_lmax+12,d0
        bsr     dbg_hex16
        lea     t_tfl(pc),a0
        bsr     dbg_puts
        move.w  tf_mlate,d0
        bsr     dbg_hex16
        lea     t_mnr(pc),a0                    ; kopie latek, ktore w trybie wczesnym musialy czekac za wiazke (ma byc 0)
        bsr     dbg_puts
        move.w  ttl_nonearly,d0
        bsr     dbg_hex16
        lea     t_mat(pc),a0                    ; k ramki z maksimum czasu pracy i najmniejszy zapas linii miedzy koncem kopii (wczesnej) a gora prostokata
        bsr     dbg_puts
        move.w  tf_mkmax,d0
        bsr     dbg_hex16
        lea     t_mmar(pc),a0
        bsr     dbg_puts
        move.w  ttl_minmar,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        endc
        clr.b   ae_n(a2)                        ; zdarzenia dzwiekowe z ticku ST_TITLE nie moga trafic do audio_events po wejsciu w gre
        bsr     act_bind                        ; renderer, audio i rdzen zwiazane z aktem (actbind.s); niszczy d0-d1/a0-a1
        move.w  d7,d0                           ; poziom: gra = trainer (g_level), demo ROM = zawsze 0 (patrz wyzej); akt wczytany w tle mapy
        moveq   #0,d1
        move.b  d5,d1                           ; b0 = tryb demo (wejscie z dema ROM); dopiero po act_bind, ktore niszczy d1
        bsr     core_init_level
        bsr     tf_finish_enter
        movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; tf_finish_enter - po core_init_level: wejscie z wygaszania/ladowania do poziomu (wspolne dla game_enter i level_next)
;   Wyjscie : fr_prev_screen = RSCR_BLACK (level_enter zrobi screen_leave: HUD, listy, bufory przewijane); FIFO wejscia puste, bez zbocza pauzy
;   Niszczy : d0-d1/a0
; ----------------------------------------------------------------------
tf_finish_enter:
        bsr     tf_drain_input                  ; probki wejscia z czasu wygaszania/ladowania nie trafiaja do pierwszych tickow poziomu
        move.w  sr,-(sp)
        move.w  #SR_SUPER_NOINT,sr
        clr.w   fr_in_edge                      ; zbocze pauzy z czasu wygaszania/ladowania: oryginal je gubi (00:1D25)
        move.w  (sp)+,sr
        move.b  #RSCR_BLACK,fr_prev_screen    ; level_enter zrobi screen_leave (HUD, listy, bufory przewijane)
        rts

; ----------------------------------------------------------------------
; tf_exit_map - wyjscie z mapy do poziomu: fade_screen_to_black 00:0A40 (41 ramek), czarny ekran, przerwa 60, rst $20 (STOP muzyki),
;   ladowanie poziomu (tu tylko odliczanie: akt jest juz wczytany), przesuniecie RNG o 41 + 60 + K_LLOAD(poziom)
;   Wejscie : d7.w = poziom, a6 = CUSTOM, a2 = core_state   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
tf_exit_map:
        move.l  vbl_count,-(sp)                 ; poczatek wyjscia: fade_screen_to_black + 60 + load_and_run_level, czas rzeczywisty jak w oryginale
        bsr     tf_map_fade                     ; wygaszanie mapy: 41 ramek (stan oczekujacy + 4 kroki palety), na koncu czern
        moveq   #RSCR_BLACK,d0
        bsr     screen_show                     ; czarny ekran bez planow (clear_sprite_table + przerwa 60); blokuje 2-3 ramki (kompensuje czas ponizej)
        move.l  (sp),d0
        addi.l  #41+60,d0                       ; przerwa 60 ramek po wygaszaniu (41)
        bsr     tf_wait_until
        lea     tf_q_stop(pc),a0
        bsr     audio_events                    ; rst $20 (STOP): muzyka mapy zatrzymana przed load_and_run_level (STOP w 00:1CDA, po wygaszeniu i przerwie 60)
        move.w  d7,d0
        bsr     tf_leave
        move.w  d0,-(sp)                        ; 41 + 60 + K_LLOAD
        move.l  2(sp),d1                        ; vbl_count z poczatku wyjscia
        moveq   #0,d0
        move.w  (sp),d0
        add.l   d1,d0                           ; do konca wejscia: ladowanie poziomu (K_LLOAD ramek PAL, zalezne od poziomu)
        bsr     tf_wait_until
        move.w  (sp)+,d0
        addq.l  #4,sp
        bra     core_rng_skip

; ----------------------------------------------------------------------
; tf_leave - d0.w = poziom -> d0.w = 41 + 60 + K_LLOAD(poziom) = irqs_to_level - 421 (referencje Mesena: GHZ1 550 -> 129 ... patrz tf_leave_tab)
;   Poziom spoza tablicy (etapy specjalne, bez mapy): TF_LEAVE.   Niszczy: d0/a0
; ----------------------------------------------------------------------
tf_leave:
        cmp.w   #TF_LEAVE_N,d0
        bhs.s   .def
        add.w   d0,d0
        lea     tf_leave_tab(pc),a0
        move.w  0(a0,d0.w),d0
        rts
.def:   move.w  #TF_LEAVE,d0
        rts

; tf_leave_tab - 41 (wygaszanie) + 60 (przerwa) + K_LLOAD(poziom) = irqs_to_level - 421; irqs_to_level PAL z pola .json sladow Mesena
;   (slady referencyjne SMS, lokalnie poza repo; GHZ1 550): GHZ 550 549 548, BRI 549 549 548, JUN 550 549 548, LAB 549 551 548, SBZ 549 550 550,
;   SKY 549 548 549 (poziomy $00-$11). Etapy specjalne ($12+): bez mapy, IRQ liczy rdzen.
TF_LEAVE_N      equ 18
tf_leave_tab:
        dc.w    129,128,127, 128,128,127, 129,128,127, 128,130,127, 128,129,129, 128,127,128
        even

; ----------------------------------------------------------------------
; tf_load_black - wczytanie aktu przy czarnym ekranie, bez mapy swiata (etapy specjalne, teleport)
;   Wejscie : d0.w = poziom (wiersz act_files_tab), a6 = CUSTOM   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Blad odczytu: act_fatal (nie wraca).
; ----------------------------------------------------------------------
tf_load_black:
        move.w  d0,-(sp)
        moveq   #RSCR_BLACK,d0
        bsr     screen_show                     ; czarny ekran (obraz nie moze byc czytany z puli aktu podczas wymiany)
        move.w  (sp)+,d0
        bsr     bgl_start                       ; ladowanie w tle (jak przy mapie), tu bez mapy: czekamy z oddawaniem sterowania
.bw:    tst.b   bgl_active
        beq.s   .bd
        bsr     frame_wait
        bra.s   .bw
.bd:    move.l  bgl_result,d0
        bmi     act_fatal
        rts

; ----------------------------------------------------------------------
; level_next - ST_NEXTLEVEL (pelna-gra.md par. 1.7): rdzen ustawil g_level (nastepny poziom) i czeka
;   flow_map = 1: mapa swiata (tf_map_run; akt wczytywany w tle), wygaszanie, przerwa; flow_map = 0: czarny ekran, akt wczytywany z oczekiwaniem
;   (animacja nie jest potrzebna). Potem act_bind, core_init_level(g_level, 0), tf_finish_enter. Wolane z frame_run po zdarzeniu blokujacym.
;   RNG: flow_map = 1: platforma odlicza mape (TF_MAP_PRE + M) i wyjscie (tf_exit_map); flow_map = 0: wszystko policzyl rdzen.
;   Wejscie : a2 = core_state, rdzen w stanie ST_NEXTLEVEL   Wyjscie: rdzen w kroku -16 nowego poziomu, fr_prev_screen != 0 (patrz tf_finish_enter)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
level_next:
        movem.l d2-d7/a2-a5,-(sp)
        lea     CUSTOM,a6
        lea     core_state,a2
        move.l  vbl_count,fr_seen
        lea     tf_q_stop(pc),a0
        bsr     audio_events                    ; STOP: muzyka starego aktu (POOL_ACT) nie moze grac po wymianie puli
        ifnd    A500_512
        bsr     tf_wm_init
        endc
        moveq   #0,d7
        move.b  g_level(a2),d7                  ; d7 = nastepny poziom (rdzen)
        move.b  flow_map(a2),d0
        beq.s   .black
        move.w  d7,d0
        bsr     tf_map_run                      ; d0.w = M (przycisk lub 300); akt wczytany
        add.w   #TF_MAP_PRE,d0
        add.w   tf_act_irqs,d0                  ; + ramki akcji mapy (Robotnik przed poziomami 2, 5, 8)
        bsr     core_rng_skip
        bsr     tf_exit_map
        bra.s   .init
.black: moveq   #0,d0
        move.b  flow_act(a2),d0                 ; flow_map = 0: akt wg flow_act (teleport iy_06 b4: != g_level)
        bsr     tf_load_black
.init:  moveq   #0,d7
        move.b  flow_act(a2),d7                 ; akt do wczytania (przy teleporcie iy_06 b4 rozni sie od g_level)
        move.w  d7,-(sp)
        bsr     act_bind
        clr.b   ae_n(a2)
        ; teleport do podanego aktu (00:1CC3-00:1CCD): oryginal pomija rst $20, wiec muzyka gra dalej. Tu STOP wyzej byl konieczny
        ; (plik muzyki lezy w wymienianej puli), dlatego wznawiamy ja od poczatku, jesli start poziomu nie zglosil wlasnej.
        btst    #0,iy_05(a2)                    ; b0: przerwa 60 ramek mimo teleportu = rst $20 (cisza)
        seq     d7
        btst    #4,iy_06(a2)                    ; b4: teleport (stan sprzed core_init_level, ktore przepisuje flagi z naglowka)
        sne     d0
        and.b   d0,d7                           ; d7.b = $FF: muzyka gra dalej
        moveq   #0,d0
        move.w  (sp)+,d0
        moveq   #0,d1                           ; tryb gry
        bsr     core_init_level
        tst.b   d7
        beq.s   .nomus
        tst.b   ae_n(a2)
        bne.s   .nomus                          ; poziom zglosil wlasna muzyke
        move.b  g_current_music(a2),d0
        bmi.s   .nomus                          ; $FF: nic nie gralo
        move.b  #SND_MUSIC,ae_q(a2)             ; kolejka {komenda.b, argument.b}: MUSIC g_current_music
        move.b  d0,ae_q+1(a2)
        move.b  #1,ae_n(a2)
.nomus: bsr     tf_finish_enter
        movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; tf_wm_init - wskazniki map swiata (map.bin, map2.bin) do worldmap.s   Niszczy: d0/a0-a1
; ----------------------------------------------------------------------
tf_wm_init:
        lea     asset_ptr,a1
        movea.l ASSET_MAP*4(a1),a0
        movea.l ASSET_MAP2*4(a1),a1
        bra     wm_init

        ifd     A500_512
; tf_low_title - czyta tytul do tymczasowego obszaru tla i wiaze animacje.
; Wejscie/wyjscie: brak. Niszczy: d0-d1/a0-a1. Oryginal SMS: brak.
tf_low_title:
        moveq   #RSCR_BLACK,d0
        bsr     screen_show             ; publikacja listy bez planow przed uzyciem wspolnej pamieci
        move.w  #ASSET_SCR_TITLE,d0
        lea     low_clean,a0
        move.l  #5000,d1
        bsr     low_phase_load
        bne     act_fatal
        move.w  #ASSET_TITLE,d0
        lea     low_clean+5000,a0
        move.l  #20000,d1
        bsr     low_phase_load
        bne     act_fatal
        bsr     disk_motor_off
        bsr     disk_cache_inval
        lea     asset_ptr,a0
        movea.l ASSET_TITLE*4(a0),a0
        bra     title_init

; tf_low_map - czyta obraz, latki i opcjonalnie Robotnika dla wybranej mapy.
; Wejscie: d3.w = poziom. Wyjscie: wskazniki map zwiazane w wm_init.
; Niszczy: d0-d1/a0-a1. Oryginal SMS: brak.
tf_low_map:
        cmp.w   #9,d3
        bhs.s   .map2
        move.w  #ASSET_SCR_MAP,d0
        lea     low_clean,a0
        move.l  #11904,d1
        bsr     low_phase_load
        bne     act_fatal
        move.w  #ASSET_MAP,d0
        lea     low_clean+11912,a0
        move.l  #11248,d1                ; bufor ZX0: rozpakowane + delta + 2
        bsr     low_phase_load
        bne     act_fatal
        move.w  #ASSET_SCR_ROBO,d0
        lea     low_clean+23160,a0
        move.l  #1840,d1
        bsr     low_phase_load
        bne     act_fatal
        lea     low_clean+11912,a0
        movea.l a0,a1
        bra.s   .done
.map2:  move.w  #ASSET_SCR_MAP2,d0
        lea     low_clean,a0
        move.l  #6000,d1
        bsr     low_phase_load
        bne     act_fatal
        move.w  #ASSET_MAP2,d0
        lea     low_clean+6000,a0
        move.l  #19000,d1
        bsr     low_phase_load
        bne     act_fatal
        lea     low_clean+6000,a0
        movea.l a0,a1
.done:  movem.l a0-a1,-(sp)
        bsr     disk_motor_off
        bsr     disk_cache_inval
        movem.l (sp)+,a0-a1
        bra     wm_init
        endc

; ----------------------------------------------------------------------
; tf_drain_input - wyczerpuje FIFO wejscia (fifo_get az fr_in_n = 0): fr_in_last = najnowsza probka (stan przyciskow teraz), stare nie wracaja
;   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
tf_drain_input:
.d:     tst.w   fr_in_n
        beq.s   .e
        bsr     fifo_get
        bra.s   .d
.e:     rts

; ----------------------------------------------------------------------
; tf_pressed - przycisk 1 albo 2 (bit 5 g_inputs_player_1 = 0 po @fn_pretend_button_2_pressed 00:00F2: przycisk 1 zeruje tez b5)
;   Wyjscie : d0.b = 1 gdy wcisniety, inaczej 0   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
tf_pressed:
        bsr     fifo_get                        ; d0.w = migawka wejscia (b0-5 aktywne zerem)
        andi.w  #TF_BTN_MASK,d0
        cmpi.w  #TF_BTN_MASK,d0
        sne     d0
        andi.w  #1,d0
        rts

; ----------------------------------------------------------------------
; tf_wait_until - czeka (frame_wait), az vbl_count >= d0.l   Niszczy: d0
; ----------------------------------------------------------------------
tf_wait_until:
        move.l  d2,-(sp)
        move.l  d0,d2
.w:     cmp.l   vbl_count,d2
        bls.s   .ok
        bsr     frame_wait
        bra.s   .w
.ok:    move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; tf_title - run_title_screen 00:1287: ladowanie, petla do przycisku albo konca animacji
;   Wyjscie : d0.w = T (liczba iteracji petli, razem z ta z przyciskiem), d1.b = 1 gdy koniec animacji (bez przycisku)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Rejestry petli: d7 = n (iteracja), d6 = licznik napisu tmp_08, d5 = pozostaly czas wpisu (tmp_01), d4 = indeks nastepnego wpisu
;     (tmp_02), d3 = numer dloni zapisany w SAT w poprzedniej iteracji (-1 brak): w VDP trafia do tablicy sprite'ow w nastepnym IRQ,
;     wiec widac ja o iteracje pozniej niz napis; d2 = latka napisu widoczna na ekranie (-1 brak); a3 = wpisy animacji.
;   Zmienne: tf_hand_shown (latka dloni widoczna: -1 brak), tf_nanim (N wpisow).
;   Algorytm iteracji (kolejnosc z 00:12EA-00:134C): wait; licznik napisu +1 (>= 100 -> 0); napis (licznik < $40 widoczny) - latka
;     tylko przy zmianie; dlon z poprzedniej iteracji - latka tylko przy zmianie; tmp_01--: 0 -> kolejny wpis (brak wpisu = czas 0 =
;     koniec animacji, wyjscie BEZ przycisku); przycisk. Latki sa pre-kompozytowane, wiec brak zmiany = brak kopiowania (obraz trwa).
; ----------------------------------------------------------------------
tf_title:
        movem.l d2-d7/a2-a5,-(sp)
        move.l  vbl_count,tf_t0
        lea     asset_ptr,a0
        movea.l ASSET_SCR_TITLE*4(a0),a0
        bsr     title_load                      ; obraz tla (czarna paleta); blokuje kilka ramek
        bsr     title_anim                      ; a0 = wpisy, d0 = N
        movea.l a0,a3
        move.w  d0,tf_nanim
        move.l  tf_t0,d0
        addi.l  #TF_TITLE_PRE,d0                ; pierwsza ramka tytulu po wait + ladowaniu (20 VBlankow od wejscia)
        bsr     tf_wait_until
        bsr     title_palette                   ; PAL3_title_screen (00:12CC), obraz widoczny bez rozjasniania
        BTMARK  "title_first"                   ; (BOOT_TIME) pierwsza ramka tytulu z paleta (przy FLOW_TITLE "first_frame" wypada dopiero po grze)
        lea     tf_q_music(pc),a0
        bsr     audio_events                    ; rst $18: muzyka $06
        bsr     tf_drain_input                  ; jw.: stan przyciskow z chwili startu petli
        moveq   #0,d7
        moveq   #0,d6
        moveq   #1,d5                           ; tmp_01 = 1: pierwsza iteracja pobiera wpis 0
        moveq   #0,d4
        moveq   #-1,d3
        moveq   #-1,d2
        move.w  #-1,tf_hand_shown
.loop:  bsr     frame_wait                      ; wait_until_irq_ticked
        ifd     DEBUG
        bsr     tf_mark                         ; poczatek pracy ramki (linie rastra, DEBUG)
        endc
        addq.w  #1,d7
        addq.w  #1,d6                           ; tmp_08: 0..99 (00:12F9-00:1302)
        cmpi.w  #TF_TEXT_PERIOD,d6
        blo.s   .tc
        moveq   #0,d6
.tc:    moveq   #0,d0                           ; latka 0 = PRESS BUTTON (licznik < $40), 1 = ukryty (00:1305-00:130F)
        cmpi.w  #TF_TEXT_SHOW,d6
        blo.s   .tp
        moveq   #1,d0
.tp:    cmp.w   d2,d0
        beq.s   .notxt
        move.w  d0,d2
        bsr     title_patch                     ; print_positioned_FF_string 00:05AF (wprost do mapy nazw); d0 = 1: odlozona (straznik rastra)
        tst.w   d0
        beq.s   .tdone
        moveq   #-1,d2                          ; kopia za pozno w ramce: ponow w nastepnej iteracji (obraz w normalnym przebiegu bez zmian)
        ifd     DEBUG
        addq.w  #1,tf_defer
        endc
.tdone:
        ifd     DEBUG
        moveq   #0,d0
        bsr     tf_meas                         ; latka napisu: koniec kopiowania vs linia wiersza napisu
        endc
.notxt: tst.w   d3                              ; dlon z poprzedniej iteracji (iteracja 1: brak)
        bmi.s   .nohand
        cmp.w   tf_hand_shown,d3
        beq.s   .nohand
        move.w  d3,d0
        addq.w  #2,d0                           ; latki 2 i 3
        bsr     title_patch
        tst.w   d0
        beq.s   .hdone
        ifd     DEBUG
        addq.w  #1,tf_defer                     ; odlozona: tf_hand_shown bez zmiany, ponowienie w nastepnej iteracji
        endc
        bra.s   .nohand
.hdone: move.w  d3,tf_hand_shown
        ifd     DEBUG
        moveq   #1,d0
        bsr     tf_meas                         ; latka dloni
        endc
.nohand:
        subq.w  #1,d5                           ; tmp_01-- (00:1316)
        bne.s   .nonew
        cmp.w   tf_nanim,d4
        bhs     .timeout                        ; wpis z czasem 0: stop_music_and_return z C = 0 (demo)
        move.w  d4,d0
        add.w   d0,d0
        moveq   #0,d3
        move.b  (a3,d0.w),d3                    ; dlon nowego wpisu: do SAT w tej iteracji, widoczna od nastepnej
        moveq   #0,d5
        move.b  1(a3,d0.w),d5                   ; czas wpisu (255 = 255 iteracji)
        addq.w  #1,d4
.nonew:
        ifd     DEBUG
        moveq   #2,d0
        bsr     tf_meas                         ; cala praca ramki
        endc
        ifd     TITLE_SHOTS
        bsr     tf_shot
        endc
        ifd     TITLE_JOY
        cmp.w   #TITLE_JOY,d7                   ; test: przycisk 2 joysticka od iteracji TITLE_JOY (ISR podaje go przez input_poll,
        bne.s   .nj                             ; widoczny w tf_pressed od nastepnej iteracji)
        move.b  #1,in_test_btn
.nj:
        endc
        ifd     TITLE_PRESS
        cmp.w   #TITLE_PRESS,d7                 ; test: przycisk wymuszony w iteracji TITLE_PRESS (0 = nigdy)
        seq     d0
        andi.w  #1,d0
        else
        bsr     tf_pressed                      ; bit 5 g_inputs_player_1 (00:1348), bez zbocza
        endc
        tst.b   d0
        beq     .loop
        moveq   #0,d1                           ; wyjscie z przyciskiem (C = 1)
        ifd     TITLE_JOY
        if      TITLE_JOY>0
        ifd     MAP_JOY
        if      MAP_JOY>0
        clr.b   in_test_btn                     ; test: przycisk tytulu puszczony; mapa dostaje go dopiero w iteracji MAP_JOY (MAP_JOY = 0: zostaje wcisniety)
        endc
        endc
        endc
        endc
        bra.s   .out
.timeout:
        moveq   #1,d1
.out:   move.l  d1,-(sp)
        lea     tf_q_stop(pc),a0
        bsr     audio_events                    ; rst $20 (00:1350)
        move.l  (sp)+,d1
        move.w  d7,d0
        movem.l (sp)+,d2-d7/a2-a5
        rts

        ifd     DEBUG
; ----------------------------------------------------------------------
; tf_pass_log - (DEBUG) wiersz "PASS T=hhhh M=hhhh BTN=hhhh DEMO=hhhh" po kazdym przejsciu tytul + mapa (d4 = T, d6 = M, d3 = przycisk mapy, d5 = demo)
;   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
tf_pass_log:
        lea     t_pass(pc),a0
        bsr     dbg_puts
        move.w  d4,d0
        bsr     dbg_hex16
        lea     t_m(pc),a0
        bsr     dbg_puts
        move.w  d6,d0
        bsr     dbg_hex16
        lea     t_btn(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.b  d3,d0
        bsr     dbg_hex16
        lea     t_demo(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.b  d5,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        rts

; ----------------------------------------------------------------------
; tf_mark / tf_meas - (DEBUG) czas pracy ramki tytulu w liniach rastra, licznik od POCZATKU ramki (linia VPOS 0 = VBlank)
;   tf_mark : zapamietuje poczatek biezacej ramki (ramki * 313; powrot z frame_wait: kilka linii po VBlanku)
;   tf_meas : d0.w = rodzaj (0 latka napisu, 1 latka dloni, 2 cala ramka tytulu, 3 cala ramka mapy: tf_mlate): koniec pracy jako BEZWZGLEDNA linia od poczatku ramki
;     znacznika (313 * ramki + linia) - maksimum w tf_lmax[rodzaj]; tf_late++ przy KAZDYM POMIARZE z linia >= 300 (praca nie miesci
;     sie w ramce PAL 313 linii; do 3 pomiarow na ramke, wiec tf_late liczy pomiary, nie ramki; 0 = brak spoznienia).
;     tf_defer = ile razy title_patch odlozyl kopie do nastepnej ramki (straznik; w normalnym przebiegu 0). Brak rozdarcia obrazu nie zalezy od tego pomiaru: gwarantuje go title_patch (czeka na VPOS >= DIW_V0 + yrow + h,
;     czyli 149 dla dloni i 228 dla napisu, i dopiero kopiuje).
;   Liczniki (tf_lmax, tf_late) zeruje game_enter na poczatku: maksimum / suma po przejsciach tytulu jednego wejscia w gre.
;   Zachowuje wszystkie rejestry.
; ----------------------------------------------------------------------
tf_mark:
        movem.l d0-d1/a0-a1,-(sp)
        bsr     now_lines
        move.l  d0,tf_tl0                       ; ramki * 313 + linia
        move.l  VPOSR(a6),d1
        lsr.l   #8,d1
        andi.l  #$1ff,d1
        sub.l   d1,tf_tl0                       ; tf_tl0 = poczatek biezacej ramki (ramki * 313)
        movem.l (sp)+,d0-d1/a0-a1
        rts

tf_meas:
        movem.l d0-d2/a0,-(sp)
        move.w  d0,d2
        bsr     now_lines
        sub.l   tf_tl0,d0                       ; d0 = bezwzgledna linia od poczatku ramki znacznika
        add.w   d2,d2
        add.w   d2,d2                           ; d2 = rodzaj * 4
        lea     tf_lmax,a0
        cmp.l   0(a0,d2.w),d0
        bls.s   .nm
        move.l  d0,0(a0,d2.w)
        cmpi.w  #12,d2
        bne.s   .nm
        move.w  tf_mk,tf_mkmax                  ; k ramki mapy z maksimum czasu pracy (MFRAME at=)
.nm:    cmp.l   #300,d0
        blo.s   .nl
        cmpi.w  #12,d2                          ; rodzaj 3 (ramka mapy): osobny licznik
        beq.s   .ml
        addq.w  #1,tf_late
        bra.s   .nl
.ml:    addq.w  #1,tf_mlate
.nl:    movem.l (sp)+,d0-d2/a0
        rts
        endc

; ----------------------------------------------------------------------
; tf_map_run - run_world_map 00:0C52: mapa swiata (issue #6): ladowanie, rozjasnianie, napis strefy, petla do przycisku albo 300 iteracji
;   Wejscie : d0.w = numer poziomu (0 = GHZ akt 1; demo ROM zawsze 0; maks. 8 - mapa 1; wiecej obcinane w wm_*); a2 = core_state (g_lives)
;   Wyjscie : d0.w = M (iteracje petli, z ta z przyciskiem; 300 bez przycisku), d1.b = 1 gdy przycisk
;             (stan oczekujacy: kolejka latek tf_pend / tf_npend zostaje dla tf_map_fade - patrz nizej)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Czas (k = liczba oczekiwan na ramke od wejscia; SMS: 1 ramka = 1 IRQ; liczby IRQ jak w oryginale, stale TF_MAP_PRE / TF_MAP_MAX):
;     k = 1..24    ladowanie (wait + 23): czern, obraz tla do bufora tylnego (title_load: ZX0, czarna paleta), czekanie do k = 34
;     k = 34, 44, 54, 64   kroki rozjasniania (palette_fade_in_banks_01_02 00:0B50: czern 25..34, potem 4 kroki co 10 ramek, 3. = paleta
;                  docelowa, 4. bez zmiany); krok ustawiony po oczekiwaniu k jest widoczny od ramki k + 1
;     k = 74       muzyka $07 (00:0D3C rst $18), k = 75: napis strefy (print_positioned_FF_string 00:0D56, wprost do mapy nazw = widoczny od razu)
;     k = 75 + m   iteracja m petli (00:0D89): wait; stan oczekujacy z iteracji m - 1 (latki) trafia na ekran, potem licznik znacznika i
;                  przycisk. Sprite'y SMS (zycia: stan oczekujacy od wejscia w petle, znacznik: wpis pobrany w iteracji m) trafiaja do VDP
;                  dopiero w nastepnym IRQ, wiec latki sa kopiowane o iteracje pozniej niz je pobiera oryginal (zycia widac od iteracji 1,
;                  pierwszy stan znacznika od iteracji 2; Mesen: rekordy mapa_it 1 i 2). Wejscie z przyciskiem w iteracji M zostawia
;                  stan oczekujacy (tf_map_fade kopiuje go w 1. ramce wygaszania: sprite'y z iteracji M widac w 1. ramce fade_screen_to_black).
;   Znacznik: lista czasow wpisow {stan, czas} z map.bin (level_map_XX_chunks 00:0F84...): licznik = 1 na starcie, -1 co iteracje, 0 -> nastepny
;     wpis (czas > 0 -> licznik, po ostatnim znowu pierwszy). GHZ1: widoczny 30 ramek, pusty 30 (pobrany w iteracji 1, 31, 61...).
;   Rejestry petli: d2 = k0 (vbl_count przy wejsciu), d3 = poziom, d4 = licznik znacznika (tmp_00), d5 = indeks wpisu listy, d7 = m,
;     a3 = lista znacznika (0 = brak; poziomy z akcja mapy 2, 5, 8 maja liste Robotnika stojacego po akcji).
;   Oryginal: run_world_map 00:0C52 (mapa 1: ladowanie 00:0C66-00:0CC3, palette_fade_in_banks_01_02, petla 00:0D80-00:0DB2).
; ----------------------------------------------------------------------
tf_map_run:
        movem.l d2-d7/a2-a5,-(sp)
        ifd     MAP_JOY
        addq.w  #1,tf_mpass                     ; numer przebiegu mapy (test MAP_JOY_PASS)
        endc
        move.w  d0,d3                           ; d3 = poziom
        ifd     A500_512
        bsr     tf_low_map
        move.w  d3,d0
        endc
        bsr     wm_select                       ; mapa 1 (poziomy 0-8) albo 2 (9-17): dane i obraz
        move.b  d0,tf_mapno
        move.l  vbl_count,d2                    ; k0: oczekiwanie k konczy sie przy vbl_count = k0 + k
        ifd     TF_MK
        clr.w   tf_mk
        endc
        moveq   #0,d0
        move.b  g_lives(a2),d0                  ; zycia z rdzenia (core_reset_game: 3; trainer: nieskonczone zycia nie zmieniaja liczby na mapie)
        bsr     wm_lives                        ; d0.l / d1.l = latki cyfr dziesiatek i jednosci
        lea     tf_pend,a0
        move.l  d0,(a0)+
        move.l  d1,(a0)
        move.w  #2,tf_npend                     ; zycia: stan oczekujacy od wejscia w petle (render przed petla, widoczne od iteracji 1)
        move.w  d3,d0
        bsr     wm_marker
        movea.l a0,a3                           ; lista znacznika albo 0
        moveq   #1,d4                           ; tmp_00 = 1: pierwsza iteracja pobiera wpis 0
        moveq   #0,d5
        bsr     wm_pal_black                    ; paleta czarna przed pokazaniem obrazu (nie miga kolor 0 palety tytulu)
        lea     asset_ptr,a0
        movea.l ASSET_SCR_MAP*4(a0),a1
        cmpi.b  #2,tf_mapno
        bne.s   .img1
        movea.l ASSET_SCR_MAP2*4(a0),a1
.img1:  movea.l a1,a0
        bsr     title_load                      ; ZX0 -> bufor tylny, czarna paleta, pokazanie (0 planow, potem 5 planow); blokuje kilka ramek
        move.w  d3,d0
        bsr     bgl_start                       ; ladowanie aktu w tle mapy (obraz mapy rozpakowany przed startem; bgload.s): rusza w pierwszym MWAIT
        moveq   #TF_FADE_FIRST,d0
        add.l   d2,d0
        bsr     tf_wait_until                   ; k = 34 (ladowanie najwyzej ok. 10 ramek)
        ifd     TF_MK
        move.w  #TF_FADE_FIRST,tf_mk
        endc
        ifd     DEBUG
        bsr     tf_mark
        endc
        moveq   #TF_FADE_STEPS-1,d6
.fi:    bsr     wm_pal_in                       ; krok rozjasniania n (po oczekiwaniu 24 + 10 n)
        MSHOT
        moveq   #TF_FADE_STEP-2,d7
.fw:    MWAIT
        MSHOT
        dbf     d7,.fw
        MWAIT                                   ; ostatnie oczekiwanie grupy: nastepny krok (jego MSHOT po kroku) albo k = 74
        dbf     d6,.fi                          ; po 4 krokach k = 74
        MSHOT
        lea     tf_q_map(pc),a0
        bsr     audio_events                    ; rst $18: muzyka $07 (mapa)
        MWAIT                                   ; k = 75: render_world_map_sprites przed petla
.tp:    move.w  d3,d0
        bsr     wm_zone                         ; a1 = latka napisu strefy
        st      ttl_early                       ; tryb wczesny: kopia zaraz po VBlanku, przed dojsciem wiazki do prostokata (patrz title.s)
        bsr     title_patch_a1                  ; napis (print_positioned_FF_string; SMS: zapis do mapy nazw w ramce k, widoczny w ramce k)
        clr.b   ttl_early
        tst.w   d0
        beq.s   .tpd
        ifd     DEBUG
        addq.w  #1,tf_defer
        endc
        MWAIT                                   ; kopia odlozona (straznik rastra): ponow w nastepnej ramce
        bra.s   .tp
.tpd:   MSHOT
        bsr     tf_drain_input                  ; fr_in_last = biezacy stan przyciskow (oryginal czyta g_inputs_player_1 na zywo; fifo_clear zostawialby stary)
        move.w  d3,d0
        bsr     tf_robo_action                  ; akcja mapy (Robotnik) przed poziomami 2, 5, 8: tf_act_irqs ramek (= IRQ) przed petla; 0 = brak (00:0D71-00:0D7F)
        moveq   #0,d7                           ; m
.ml:    MWAIT
        addq.w  #1,d7
        ifd     MAP_JOY
        cmp.w   #MAP_JOY,d7                     ; test: jak TITLE_JOY, dla mapy: przycisk wcisniety w iteracji MAP_JOY (widoczny od nastepnej)
        bne.s   .mj                             ; w przebiegu mapy MAP_JOY_PASS (domyslnie 1); zostaje wcisniety do konca testu
        move.w  tf_mpass,d0
        cmp.w   #MAP_JOY_PASS,d0
        bne.s   .mj
        move.b  #1,in_test_btn
.mj:
        endc
        ifd     DEBUG
        cmpi.w  #5,d7                           ; dziennik: numer muzyki odtwarzanej na mapie (AV_CUR; ma byc $07)
        bne.s   .nomu
        lea     t_mmus(pc),a0
        bsr     dbg_puts
        lea     aud_vars,a0
        moveq   #0,d0
        move.b  AV_CUR(a0),d0
        bsr     dbg_hex16
        bsr     dbg_nl
.nomu:
        endc
        bsr     tf_mstep                        ; latki z poprzedniej iteracji + licznik znacznika (00:0D8F)
        MSHOT
        ifd     MAP_PRESS
        cmp.w   #MAP_PRESS,d7
        seq     d0
        andi.w  #1,d0
        else
        bsr     tf_pressed
        endc
        tst.b   d0
        bne.s   .btn
        cmpi.w  #TF_MAP_MAX,d7
        blo     .ml
        bra.s   .tmo
.btn:   cmpi.w  #TF_MAP_MAX,d7                  ; 300. iteracja: oryginal robi dec bc / ret z (00:0DCA-00:0DCE) PRZED bit 5 (00:0DCF) -
        bhs.s   .tmo                            ; przycisk jest pomijany, powrot jak po timeoucie (demo, nie .again); Mesen: przycisk w 300 = demo
        moveq   #1,d1
.mo:    move.w  d1,-(sp)                        ; (przycisk) - tu M jest juz ustalone: czekanie na koniec ladowania go nie zmienia (ziarno RNG ze stalych)
.wl:    tst.b   bgl_active                      ; akt jeszcze sie laduje: mapa dalej sie animuje (znacznik), M zamrozone, bez czytania przycisku
        beq.s   .wd
        MWAIT                                   ; oddaje sterowanie ladowaniu (bgl_sleep w frame_wait)
        bsr     tf_mstep
        MSHOT
        bra.s   .wl
.wd:    move.l  bgl_result,d0
        bmi     act_fatal                       ; blad ladowania (jak dzis: czerwony ekran, id pliku w logu)
        move.w  (sp)+,d1
        move.w  d7,d0
        movem.l (sp)+,d2-d7/a2-a5
        rts
.tmo:   moveq   #0,d1                           ; koniec po 300 iteracjach (bez przycisku)
        bra.s   .mo

; ----------------------------------------------------------------------
; tf_robo_action - akcje mapy (Robotnik leci po mapie przed poziomami 2, 5, 8): run_world_map 00:0D71-00:0D7F (bajt akcji z LUT_level_map_info,
;   CODEPTRLUT_initial_map_actions 00:1201 = {1, 2, 3, 1}), @map_action_01 00:0DD9, @map_action_02 00:0E24, @map_action_03 00:0E4B
;   Wejscie : d0.w = poziom (g_level), a6 = CUSTOM, mapa narysowana, napis strefy skopiowany (k = 75)
;   Wyjscie : tf_act_irqs = liczba ramek akcji (= IRQ SMS: kazda ramka to render_world_map_sprites = wait_until_irq_ticked; ramka, w ktorej wykryto
;             wejscie, tez jest liczona); 0 gdy poziom bez akcji
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: poziom -> bajt akcji (tf_act_level); opis faz w tf_act_ph (12 B: anim, x0, y0, dx, dy, licznik; licznik 0 = koniec): akcja 1 = w lewo
;     256 ramek od (220, 60), potem w prawo 128 ramek od (-40, 88); akcja 2 = w gore 120 ramek od (128, 192); akcja 3 = w dol 48 ramek od (120, 0).
;     Ramka: MWAIT (render_world_map_sprites), zycia (tf_map_flush), wejscie (dowolny bit 0-5 g_inputs_player_1 = 0, tf_any_input) -> przerwanie
;     akcji i przywrocenie tla; inaczej rysowanie Robotnika (wm_robo_draw; animacja jak draw_current_world_map_sprite 00:0EDD: tf_anim) i krok
;     o (dx, dy). Po normalnym koncu ostatnia pozycja zostaje do ramki, w ktorej tf_map_flush wpisuje pierwsza latke petli (zycia / znacznik): tam wm_robo_clear
;     przywraca tlo z bufora tylnego tuz przed latka (w oryginale sprite akcji znika z lista sprite'ow razem z pojawieniem sie znacznika).
; ----------------------------------------------------------------------
tf_robo_action:
        movem.l d2-d7/a2-a5,-(sp)
        clr.w   tf_act_irqs
        clr.b   tr_state
        move.w  d0,tf_lvl_save
        cmpi.w  #TF_ACT_LEVELS,d0
        bhs     .none                           ; poziom spoza mapy 1 / 2
        lea     tf_act_level(pc),a0
        moveq   #0,d1
        move.b  (a0,d0.w),d1                    ; bajt akcji poziomu (0 = brak)
        beq     .none
        subq.w  #1,d1                           ; 0..2 (sma_tab: akcja 4 = akcja 1; w danych nie wystepuje)
        add.w   d1,d1
        lea     tf_act_ptr(pc),a0
        move.w  (a0,d1.w),d1
        lea     tf_act_ph(pc),a2
        adda.w  d1,a2                           ; a2 = opis pierwszej fazy
        move.w  tf_lvl_save,d0                  ; (poziom zachowany przy wejsciu; wm_zone / wm_patch_back niszcza a0, wiec przed ladowaniem a0)
        bsr     wm_zone                         ; a1 = latka napisu strefy (skopiowana do wyswietlanego w k = 75)
        bsr     wm_patch_back                   ; ... i do bufora tylnego: stad przywracane jest tlo pod Robotnikiem (nie moze skasowac napisu)
        ifd     DEBUG
        clr.l   tf_lmax+12                      ; pomiar czasu ramki akcji (rodzaj 3) liczony od poczatku akcji
        endc
        move.b  #1,tr_state                     ; 1 = akcja trwa: tf_map_flush kopiuje latki (zycia) takze do bufora tylnego
        lea     asset_ptr,a0
        movea.l ASSET_SCR_ROBO*4(a0),a0
        bsr     wm_robo_init                    ; ramki i maska priorytetu do scroll_clean (kilka ramek czasu rzeczywistego; liczone sa wywolania MWAIT)
.phase: move.w  10(a2),d6                       ; licznik ramek fazy (b: 0 = 256 w oryginale; tu 256)
        beq     .done
        clr.w   tr_tt                           ; sma_zero: tmp_00 = tmp_01 = 0
        clr.w   tr_te
        move.w  0(a2),tr_anim                   ; przesuniecie zestawu animacji w tf_anim
        move.w  2(a2),d3                        ; x
        move.w  4(a2),d4                        ; y
        move.w  6(a2),d5                        ; dx
        move.w  8(a2),d7                        ; dy
.fr:    MWAIT                                   ; render_world_map_sprites: 1 IRQ na ramke akcji
        addq.w  #1,tf_act_irqs
        bsr     tf_map_flush                    ; zycia z kolejki stanu oczekujacego (sprite'y SMS od pierwszego renderu)
        bsr     tf_any_input                    ; g_inputs_player_1 != $FF
        ifd     MAP_ACT_PRESS
        cmpi.w  #MAP_ACT_PRESS,tf_act_irqs      ; (DEBUG, test) wymuszone wejscie w ramce numer MAP_ACT_PRESS akcji
        bne.s   .nap
        moveq   #1,d0
.nap:
        endc
        tst.b   d0
        bne.s   .abort
        bsr     tf_anim_step                    ; d0.w = ramka do narysowania (draw_current_world_map_sprite 00:0EDD)
        move.w  d3,d1
        move.w  d4,d2
        bsr     wm_robo_draw
        MSHOT
        add.w   d5,d3
        add.w   d7,d4
        subq.w  #1,d6
        bne.s   .fr
        lea     12(a2),a2
        bra.s   .phase
.abort: bsr     wm_robo_clear                   ; @return_from_map_action: nastepny render nie ma sprite'a Robotnika
        clr.b   tr_state
        bra.s   .none
.done:  move.b  #2,tr_state                    ; normalny koniec: tlo pod ostatnia pozycja zostanie przywrocone w ramce pierwszej latki znacznika (tf_map_flush)
        ifd     DEBUG
        lea     t_afr(pc),a0                    ; dziennik: maksimum czasu pracy ramki akcji (bezwzgledna linia od poczatku ramki) i numer ramki
        bsr     dbg_puts
        move.l  tf_lmax+12,d0
        bsr     dbg_hex16
        lea     t_afk(pc),a0
        bsr     dbg_puts
        move.w  tf_mkmax,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        endc
.none:  movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; tf_anim_step - jeden krok animacji Robotnika (draw_current_world_map_sprite 00:0EDD): wpis (ramka, czas, nastepny) numer tr_te zestawu tr_anim;
;   rysowana jest ramka AKTUALNEGO wpisu; gdy tr_tt >= czas wpisu: tr_te = nastepny, tr_tt = 0 (nowy wpis dopiero od nastepnej ramki); tr_tt + 1
;   Wyjscie : d0.w = ramka 0-4   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
tf_anim_step:
        lea     tf_anim(pc),a0
        adda.w  tr_anim,a0
        move.w  tr_te,d1
        add.w   d1,d1
        add.w   tr_te,d1                        ; d1 = 3 * tr_te
        adda.w  d1,a0                           ; a0 = wpis
        moveq   #0,d0
        move.b  (a0),d0                         ; ramka aktualnego wpisu (rysowana w tej ramce)
        move.w  tr_tt,d1
        cmp.b   1(a0),d1
        blo.s   .nsw                            ; czas jeszcze nie minal
        moveq   #0,d1
        move.b  2(a0),d1
        move.w  d1,tr_te                        ; nastepny wpis
        clr.w   tr_tt
.nsw:   addq.w  #1,tr_tt
        rts

; ----------------------------------------------------------------------
; tf_any_input - czy jakikolwiek bit 0-5 wejscia gracza 1 jest wcisniety (g_inputs_player_1 != $FF: gora, dol, lewo, prawo, przycisk 1, 2)
;   Wyjscie : d0.b = 1 gdy wejscie, inaczej 0   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
tf_any_input:
        bsr     fifo_get                        ; d0.w = migawka wejscia (b0-5 aktywne zerem)
        andi.w  #$3f,d0
        cmpi.w  #$3f,d0
        sne     d0
        andi.w  #1,d0
        rts

; ----------------------------------------------------------------------
; tf_mstep - praca petli mapy po oczekiwaniu: kopiuje latki stanu oczekujacego (tf_map_flush) i posuwa licznik znacznika (tmp_00--, 00:0D8F)
;   Wejscie : d4 = licznik znacznika, d5 = indeks wpisu, a3 = lista znacznika (0 = poziom bez znacznika)   Wyjscie: d4, d5
;   Niszczy : d0-d1/a0-a1 (d2-d3/d6-d7/a2-a5 zachowane)
; ----------------------------------------------------------------------
tf_mstep:
        bsr     tf_map_flush                    ; latki z poprzedniej iteracji (sprite'y SMS wchodza do VDP o IRQ pozniej)
        move.l  a3,d0
        beq.s   .nm                             ; poziom bez znacznika
        subq.w  #1,d4                           ; tmp_00-- (00:0D8F)
        bne.s   .nm
        movea.l a3,a0
        move.w  d5,d0
        bsr     wm_marker_get                   ; d0.l = latka stanu, d1.w = czas
        move.w  d1,d4                           ; tmp_00 = czas wpisu
        bsr     tf_pend_add                     ; stan do pokazania w nastepnej iteracji
        addq.w  #1,d5
        movea.l a3,a0
        bsr     wm_marker_n
        cmp.w   d0,d5
        blo.s   .nm
        moveq   #0,d5                           ; po ostatnim wpisie znowu pierwszy (skok czas 0)
.nm:    rts

; ----------------------------------------------------------------------
; tf_pend_add - dopisuje latke do kolejki stanu oczekujacego (kopiowanej przez tf_map_flush w nastepnej ramce)
;   Wejscie : d0.l = adres latki   Niszczy: d1/a0
; ----------------------------------------------------------------------
tf_pend_add:
        moveq   #0,d1
        move.w  tf_npend,d1
        cmpi.w  #TF_PEND_MAX,d1
        bhs.s   .full                           ; (nie powinno sie zdarzyc: kolejka oprozniana co ramke)
        lsl.w   #2,d1
        lea     tf_pend,a0
        move.l  d0,0(a0,d1.w)
        addq.w  #1,tf_npend
.full:  rts

; ----------------------------------------------------------------------
; tf_map_flush - kopiuje do bufora wyswietlanego latki z kolejki stanu oczekujacego (title_patch_a1 w trybie wczesnym: kopia przed wiazka,
;   a gdy sie nie miesci - za wiazka; straznik rastra moze odlozyc kopie: wtedy ta i dalsze latki zostaja w kolejce do nastepnego wywolania)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
tf_map_flush:
        movem.l d2/a2,-(sp)
        move.w  tf_npend,d2
        beq.s   .out
        cmpi.b  #2,tr_state
        bne.s   .nocl
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        bsr     wm_robo_clear                   ; koniec akcji: tlo pod Robotnikiem przed pierwsza latka petli (latki nie kasowane: przywracany jest prostokat ostatniej klatki)
        movea.l (sp)+,a6
        clr.b   tr_state
        move.w  tf_npend,d2                     ; wm_robo_clear niszczy d2: licznik latek ponownie
.nocl:  st      ttl_early                       ; tryb wczesny (title.s): kopia przed wiazka, gdy sie zmiesci; inaczej za wiazka (1 ramka pozniej)
        lea     tf_pend,a2
        subq.w  #1,d2                           ; licznik dbf: liczba latek - 1
.l:     movea.l (a2),a1
        bsr     title_patch_a1                  ; d0.w = 0 gotowe, 1 odlozona
        tst.w   d0
        bne.s   .defer
        cmpi.b  #1,tr_state
        bne.s   .nb
        movea.l (a2),a1                         ; akcja trwa: ta sama latka (zycia) takze do bufora tylnego
        bsr     wm_patch_back
.nb:
        addq.l  #4,a2
        dbf     d2,.l
        clr.w   tf_npend
        bra.s   .out
.defer: ifd     DEBUG
        addq.w  #1,tf_defer
        endc
        lea     tf_pend,a1                      ; nieskopiowane (od a2, d2 + 1 sztuk) na poczatek kolejki
        move.w  d2,d0
        addq.w  #1,d0
        move.w  d0,tf_npend
.c:     move.l  (a2)+,(a1)+
        dbf     d2,.c
.out:   clr.b   ttl_early
        movem.l (sp)+,d2/a2
        rts

; ----------------------------------------------------------------------
; tf_map_fade - fade_screen_to_black 00:0A40 (po wyjsciu z petli mapy): 1 oczekiwanie, potem 4 razy {krok wygaszania palety, 10 oczekiwan} = 41 ramek
;   (TF_LEAVE zawiera te 41). W 1. ramce trafia na ekran stan oczekujacy z iteracji M (SAT SMS laduje w VDP w IRQ 1. oczekiwania). Kroki palety
;   (wm_pal_out) dzialaja na sprite'y i tlo; 3. krok daje czern, 4. bez zmiany. Wolane tylko po wyjsciu do poziomu (nie przy .again: powrot do tytulu bez wygaszania).
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
tf_map_fade:
        movem.l d2-d3,-(sp)
        MWAIT                                   ; W1 (pierwsze oczekiwanie fade_screen_to_black)
        moveq   #TF_FADE_STEPS-1,d2
.st:    bsr     tf_map_flush                    ; stan oczekujacy (pusty po 1. ramce)
        bsr     wm_pal_out
        MSHOT
        moveq   #TF_FADE_STEP-2,d3
.w:     MWAIT
        bsr     tf_map_flush
        MSHOT
        dbf     d3,.w
        MWAIT                                   ; ostatnie oczekiwanie grupy (nastepny krok po nim ustawia palete przed swoim MSHOT)
        dbf     d2,.st
        bsr     tf_map_flush
        MSHOT
        movem.l (sp)+,d2-d3
        rts

        ifd     TITLE_SHOTS
; ----------------------------------------------------------------------
; tf_shot - punkt zrzutu: gdy iteracja d7 = biezacy wpis listy title_shots (build/ocs/title_shots.i), wiersz "SHOT nnnn" i przytrzymanie
;   obrazu TF_HOLD (250) VBlankow (runner robi zrzut). Zachowuje d0-d7/a2-a5.
; ----------------------------------------------------------------------
tf_shot:
        movem.l d0-d1/a0,-(sp)
        movea.l tf_shot_ptr,a0
        move.w  (a0),d0
        beq.s   .no
        cmp.w   d7,d0
        bne.s   .no
        addq.l  #2,tf_shot_ptr
        lea     t_shot(pc),a0
        bsr     dbg_puts
        move.w  d7,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        lea     t_state(pc),a0                  ; stan petli: napis widoczny (d2), dlon widoczna, dlon w SAT (d3), licznik napisu (d6)
        bsr     dbg_puts
        move.w  d2,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  tf_hand_shown,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  d3,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  d6,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        move.w  #TF_HOLD,d0
        bsr     frame_wait_n
        bsr     fifo_clear
.no:    movem.l (sp)+,d0-d1/a0
        rts
        endc

        ifd     MAP_SHOTS
; ----------------------------------------------------------------------
; tf_mshot - punkt zrzutu mapy: gdy k (tf_mk) = biezacy wpis listy map_shots (build/ocs/map_shots.i), wiersz "MSHOT kkkk" i przytrzymanie obrazu
;   TF_HOLD (250) VBlankow (runner robi zrzut). Zrzut = stan USTALONY po pracy ramki k (latki skopiowane, paleta ustawiona w ramce k juz widoczna).
;   Zachowuje d0-d7/a2-a5.
; ----------------------------------------------------------------------
tf_mshot:
        movem.l d0-d1/a0,-(sp)
        movea.l tf_mshot_ptr,a0
        move.w  (a0),d0
        beq.s   .no
        cmp.w   tf_mk,d0
        bne.s   .no
        addq.l  #2,tf_mshot_ptr
        lea     t_mshot(pc),a0
        bsr     dbg_puts
        move.w  tf_mk,d0
        bsr     dbg_hex16
        bsr     dbg_nl
        move.w  #TF_HOLD,d0
        bsr     frame_wait_n
        bsr     fifo_clear
.no:    movem.l (sp)+,d0-d1/a0
        rts
        endc

; ----------------------------------------------------------------------
; Dane stale
; ----------------------------------------------------------------------
; --- akcje mapy (Robotnik) ---
TF_ACT_LEVELS   equ 18                          ; poziomy 0-17 (mapa 1: 0-8, mapa 2: 9-17)
; bajt akcji wg poziomu (LUT_level_map_info 00:0F4E, trzeci bajt wpisu): tylko poziomy 2, 5, 8 (GHZ3, BRI3, JUN3) maja akcje 1, 2, 3
tf_act_level:   dc.b    0,0,1,0,0,2,0,0,3, 0,0,0,0,0,0,0,0,0
; wskazniki do list faz akcji 1..3 (wzgledem tf_act_ph)
tf_act_ptr:     dc.w    0, 36, 60
; fazy: anim (przesuniecie zestawu w tf_anim), x0, y0, dx, dy, licznik ramek (0 = koniec listy); wartosci z 00:0DD9-00:0E6F
tf_act_ph:      dc.w    0,   220, 60,  -1, 0, 256       ; akcja 1: w lewo ze 256 ramek od x = $DC, y = $3C (robotnik_left)
                dc.w    6,   -40, 88,   1, 0, 128       ;          w prawo 128 ramek od x = $FFD8, y = $58 (robotnik_right)
                dc.w    0,     0,  0,   0, 0, 0
                dc.w    12,  128, 192,  0, -1, 120      ; akcja 2: w gore 120 ramek od y = $C0, x = $80 (robotnik_front)
                dc.w    0,     0,  0,   0, 0, 0
                dc.w    12,  120, 0,    0,  1, 48       ; akcja 3: w dol 48 ramek od y = 0, x = $78
                dc.w    0,     0,  0,   0, 0, 0
; zestawy animacji (mapsprite_robotnik_left/right/front 00:0E72, 00:0E7A, 00:0E82): wpis = ramka.b, czas.b, nastepny.b (2 wpisy po 3 B na zestaw)
tf_anim:        dc.b    0,4,1, 1,4,0                    ; lewo: ramki 0 (left_1) i 1 (left_2)
                dc.b    2,4,1, 3,4,0                    ; prawo: ramki 2 i 3
                dc.b    4,4,0, 4,4,0                    ; przod: ramka 4 (jeden wpis)
tf_q_music:     dc.b    1,0,AEV_MUSIC,6         ; kolejka audio_events: liczba, rezerwa, {komenda, argument}: MUSIC $06 (tytul)
tf_q_stop:      dc.b    1,0,AEV_STOP,0
tf_q_map:       dc.b    1,0,AEV_MUSIC,7         ; MUSIC $07 (mapa swiata, subtune 16 SID)
        ifd     DEBUG
t_title:        dc.b    'TITLE T=',0
t_m:            dc.b    ' M=',0
t_demo:         dc.b    ' DEMO=',0
t_seed:         dc.b    ' SEED=',0
t_pass:         dc.b    'PASS T=',0
t_btn:          dc.b    ' BTN=',0
t_tfr:          dc.b    'TFRAME txt=',0
t_tfh:          dc.b    ' hand=',0
t_tfa:          dc.b    ' all=',0
t_tfl:          dc.b    ' late=',0
t_tfd:          dc.b    ' defer=',0
t_mfr:          dc.b    'MFRAME map=',0
t_afr:          dc.b    'AFRAME max=',0
t_afk:          dc.b    ' at=',0
t_mmus:         dc.b    'MAPMUS cur=',0
t_mnr:          dc.b    ' nonearly=',0
t_mat:          dc.b    ' at=',0
t_mmar:         dc.b    ' margin=',0
        endc
        ifd     TITLE_SHOTS
t_shot:         dc.b    'SHOT ',0
t_state:        dc.b    'TSTATE ',0
        endc
        ifd     MAP_SHOTS
t_mshot:        dc.b    'MSHOT ',0
        endc
        even

        section data,data
        even
        ifd     NO_TITLE_START
tf_cold:        dc.b    0                       ; test poziomu zaczyna od poziomu: pierwszy tytul to powrot (bez TF_EX_COLD)
        else
tf_cold:        dc.b    TF_EX_COLD              ; dodatkowe IRQ nastepnego przebiegu tytulu (poczatkowo zimny start: TF_EX_COLD)
        endc
        even
        ifd     TITLE_SHOTS
tf_shot_ptr:    dc.l    title_shots
        include "title_shots.i"
        endc
        ifd     MAP_SHOTS
tf_mshot_ptr:   dc.l    map_shots
        include "map_shots.i"
        endc

        section bss,bss
        even
        ifd     DEBUG
tf_tl0:         ds.l    1
tf_lmax:        ds.l    4                       ; maksima: napis, dlon, cala ramka tytulu, ramka mapy (rodzaj 3)
tf_late:        ds.w    1
tf_mkmax:       ds.w    1                       ; k ramki z maksimum czasu pracy mapy
tf_mlate:       ds.w    1                       ; pomiary ramki mapy konczace sie w linii >= 300
        endc
tf_t0:          ds.l    1
tf_act_irqs:    ds.w    1                       ; liczba ramek (IRQ) akcji mapy ostatniego przebiegu (0 = brak akcji); dodawana do przesuniecia RNG
tr_state:       ds.b    1                       ; akcja Robotnika: 0 brak, 1 trwa (latki takze do bufora tylnego), 2 skonczona (przywrocenie tla przy pierwszej latce)
                even
tf_lvl_save:    ds.w    1                       ; poziom przekazany do tf_robo_action
tr_tt:          ds.w    1                       ; Robotnik: tmp_00 (licznik czasu wpisu animacji)
tr_te:          ds.w    1                       ; Robotnik: tmp_01 (numer wpisu animacji)
tr_anim:        ds.w    1                       ; Robotnik: przesuniecie zestawu animacji
tf_mapno:       ds.b    1                       ; numer mapy swiata biezacego przebiegu (1 / 2)
        even
tf_hand_shown:  ds.w    1
        ifd     MAP_JOY
tf_mpass:       ds.w    1
        endc
        ifd     DEBUG
tf_defer:       ds.w    1
        endc
tf_nanim:       ds.w    1
tf_npend:       ds.w    1                       ; liczba latek w kolejce stanu oczekujacego mapy (tf_pend)
tf_pend:        ds.l    TF_PEND_MAX             ; adresy latek do skopiowania w nastepnej ramce (tf_map_flush)
        ifd     TF_MK
tf_mk:          ds.w    1                       ; k: liczba oczekiwan na ramke mapy od wejscia (do punktow zrzutu i MFRAME at=)
        endc
