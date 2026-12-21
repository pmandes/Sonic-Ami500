; =====================================================================
; flow.s - automat przebiegu aktu: przejscia, restart po smierci, game over, pauza (WP-R8)
; Zastepuje blokujace petle SMS (main@run_this_level 00:1CBD, fade_screen_to_black 00:0A40, load_and_run_level 00:1CED,
; handle_game_paused 00:1E9E) automatem tickowym: jedna faza = kilka wywolan core_tick, kazde z jednym IRQ (RNG w irq_run).
; step_main (step.s) oddaje tick do flow_tick, gdy flow_phase != FP_PLAY.
;
; KONTRAKT z platforma (core_status, rs_screen):
;   ST_PLAY 0 gra (takze pauza: obraz zamrozony, rdzen zmienia tylko RNG, pierscienie i palete cyklu);
;   ST_TRANSITION 2 wygaszanie / przerwa / ladowanie (rs_screen 1 po wygaszeniu = czarny ekran; palete wygasza rdzen w rs_palette);
;   ST_TALLY 3 ekran wyniku (rs_screen 2, cyfry w rs_main), ST_GAMEOVER 4 ekran game over (rs_screen 3);
;   ST_LEVEL_READY 1 w ticku, w ktorym rdzen wykonal core_init_level (stan kroku -16 nowego zycia/aktu).
;   Pauza: input_snapshot b8 = zbocze (jedno na nacisniecie P); zdarzenia audio PAUSE / RESUME.
; KONTRAKT z WP-R7e: update_signpost_timer przy liczniku = 0 (@go_to_next_level 00:1FC4) robi: bsr/bra flow_level_end i zwraca
;   d0.w = ST_TRANSITION (krok wyjscia z poziomu bez rekordu). Po stronie R7e zostaje nagroda przy liczniku $88.
; Stale i fazy: flow.i. Pola: flow_* (tools/core/fields/80_flow.py).
; FLOW_ACTS (-DFLOW_ACTS=1, gra): po wyniku nastepny akt wg oryginalu (g_level + 1, etap specjalny przy iy_07 b0 i g_level < $1A,
;   powrot z niego do g_level + 1), teleporty (iy_0D b2: g_level + 1; iy_06 b4: akt z g_next_level_override_target), bez wyniku
;   po SKY3. Rdzen konczy sekwencje statusem ST_NEXTLEVEL (flow_act, flow_map; docs/pelna-gra.md 1.7); bez FLOW_ACTS zostaje
;   zachowanie Etapu 1 (GHZ1 od nowa), a teleport = zaslepka TODO 301.
; E8 (zakonczenie gry): teleport z poziomu $12 (iy_0D b2) -> g_level = $13 = LEVEL_ENDING; po drugim wygaszaniu i przerwie 60 (jak kazdy
;   teleport) zamiast ladowania poziomu flow_phase = FP_END (ending.s: obraz konca, wynik koncowy, napisy, oczekiwanie na przycisk).
; Odstepstwa (Etap 1 bez mapy i tytulu): po wyniku GHZ1 od nowa (FA_NEXTACT), po game over pelny reset z biezacym ziarnem RNG
;   (FA_NEWGAME); po tych ekranach dodane wygaszanie 41 + przerwa 60 + ladowanie 28 jak run_this_level.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "core/flow.i"
        include "gen/state.i"

        xdef    flow_tick
        xdef    flow_start
        xdef    flow_pause_edge
        xdef    flow_pause_enter
        xdef    flow_demo_exit
        xdef    flow_level_end
        ifd     FLOW_ACTS
        xdef    flow_next_act
        xdef    flow_continue_go
        endc
        xdef    flow_disable_waterline
        xdef    handle_level_restart_countdown_timer
        xref    snd_event
        xref    palette_cycle
        xref    rings_update_tiles
        xref    rings_art_timer
        xref    core_reset_game
        xref    core_init_level
        xref    tally_enter
        xref    tally_tick
        xref    go_enter
        xref    go_tick
        ifd     FLOW_ACTS
        xref    ending_enter                    ; ending.s (E8): run_ending_and_credits 00:258B
        xref    ending_tick
        endc

        section code,code

; ---------------------------------------------------------------------
; handle_level_restart_countdown_timer - licznik restartu po smierci (nieparzyste ticki, gdy D287 != 0)
;   Wejscie : a5
;   Wyjscie : d0.w = 0 licznik biegnie (tick idzie dalej) albo ST_TRANSITION (wyjscie z poziomu; flow_phase = FP_FADE)
;   Niszczy : d0-d1; flagi
;   Oryginal: handle_level_restart_countdown_timer 00:2067. Wygasniecie: demo -> fade_out_and_stop_level (kod 0); wyjscie z
;   teleportu (iy_0C b4) -> iy_06 b4; woda wylaczona; zycia > 0 -> kod 2 (restart), 0 -> ekran game over.
; ---------------------------------------------------------------------
handle_level_restart_countdown_timer:
        subq.b  #1,g_level_restart_countdown_timer(a5)  ; 00:2067-00:206B
        beq.s   .expired
        moveq   #0,d0                           ; jp nz,@return_from_restart_timer_nonexpiry
        rts
.expired:
        btst    #1,iy_05(a5)                    ; 00:206E: demo?
        bne     flow_demo_exit
        btst    #4,iy_0C(a5)                    ; 00:2074: poziom wszedl przez teleport?
        beq.s   .notele
        bset    #4,iy_06(a5)
.notele:
        btst    #7,iy_06(a5)                    ; 00:207E
        beq.s   .nowater
        bsr     flow_disable_waterline
.nowater:
        moveq   #FA_RESTART,d0
        tst.b   g_lives(a5)                     ; 00:2085: zycia
        bne     flow_start                      ; kod 2
        moveq   #FA_GAMEOVER,d0                 ; 00:208C: wygaszenie, ekran game over
        bra     flow_start

; ---------------------------------------------------------------------
; flow_start - rozpoczyna przejscie: wygaszanie 41 tickow, potem wg flow_after
;   Wejscie : d0.b = FA_*; Wyjscie : d0.w = ST_TRANSITION, flow_phase = FP_FADE, flow_cnt = 0; Niszczy : flagi
;   Oryginal: fade_screen_to_black 00:0A40 (wywolane z 00:1CBD / 00:208C / 00:1FC4 / 00:20C6)
; ---------------------------------------------------------------------
flow_start:
        move.b  d0,flow_after(a5)
        move.b  #FP_FADE,flow_phase(a5)
        clr.w   flow_cnt(a5)
        moveq   #ST_TRANSITION,d0
        rts

; ---------------------------------------------------------------------
; flow_demo_exit - wyjscie z dema (przycisk 00:1E01 albo koniec licznika restartu 00:206E): fade_out_and_stop_level 00:20B8
;   Wyjscie : d0.w = ST_TRANSITION; zdarzenie FADE_OUT muzyki, wygaszanie, potem pelny reset gry (FA_NEWGAME)
;   Niszczy : d0; flagi
; ---------------------------------------------------------------------
flow_demo_exit:
        FADEOUT
        ifd     FLOW_TITLE
        moveq   #FA_TITLE,d0                    ; fade_out_and_stop_level 00:20B8 konczy sie wygaszaniem, dalej main@reset_game_state
        else
        moveq   #FA_NEWGAME,d0                  ; Etap 1 (testy bez tytulu): pelny reset i GHZ1 od nowa
        endc
        bra     flow_start

; ---------------------------------------------------------------------
; flow_level_end - koniec aktu: wygaszanie, potem ekran wyniku (R7e: update_signpost_timer przy liczniku 0)
;   Wyjscie : d0.w = ST_TRANSITION; Niszczy : d0; flagi
;   Oryginal: update_signpost_timer@go_to_next_level 00:1FC4 (kod 1). Teleporty (iy_0D b2, iy_06 b4, kod $FF) poza Etapem 1.
; ---------------------------------------------------------------------
flow_level_end:
        ifd     FLOW_ACTS
        btst    #2,iy_0D(a5)
        beq.s   .nt
        addq.b  #1,g_level(a5)                  ; @teleport_to_next 00:201C: g_level++ i kod $FF
        bra.s   .tp
.nt:    btst    #4,iy_06(a5)
        bne.s   .tp                             ; @teleport_to_given 00:2020: kod $FF (akt z g_next_level_override_target)
        cmpi.b  #LEVEL_SKY3,g_level(a5)
        beq.s   .go2                            ; SKY3: bez ekranu wyniku, od razu nastepny akt (zakonczenie gry)
        moveq   #FA_TALLY,d0
        bra     flow_start
.go2:   moveq   #FA_NEXTACT,d0
        bra     flow_start
.tp:    bclr    #5,iy_00(a5)                    ; res 5,(iy+iy_00) 00:1FC8 (E6: znika w kroku -16 nowego poziomu)
        moveq   #FA_TELE,d0                     ; $FF -> main@run_this_level: drugie wygaszanie 41, przerwa 60 (pomijana przy b4)
        bra     flow_start
        else
        btst    #2,iy_0D(a5)
        bne.s   .tele
        btst    #4,iy_06(a5)
        beq.s   .go
.tele:  TODO    301                             ; id 301: @teleport_to_next/given 00:1FD0 (nie w GHZ1); dalej jak zwykly koniec aktu
.go:    moveq   #FA_TALLY,d0
        bra     flow_start
        endc

; ---------------------------------------------------------------------
; flow_disable_waterline - disable_waterline_for_level_end_or_restart 00:20A4 (bez petli czekania na IRQ linii: brak VDP)
;   Wyjscie : iy_06 b7 = 0, g_water_onscreen_y = g_water_level_onscreen_y = 0; Niszczy : flagi
; ---------------------------------------------------------------------
flow_disable_waterline:
        bclr    #7,iy_06(a5)
        clr.b   g_water_onscreen_y(a5)
        clr.b   g_water_level_onscreen_y(a5)
        rts

; ---------------------------------------------------------------------
; flow_tick - tick fazy przejscia / ekranu / pauzy (wolane z step_main po irq_run, gdy flow_phase != 0)
;   Wejscie : a5, a4; Wyjscie : core_status (ST_*); Niszczy : d0-d7/a0-a3; flagi
;   Oryginal: main@run_this_level 00:1CBD-00:1CE5, load_and_run_level (czesc IRQ), handle_game_paused 00:1E9E
; ---------------------------------------------------------------------
flow_tick:
        move.w  #ST_TRANSITION,core_status(a5)
        moveq   #0,d0
        move.b  flow_phase(a5),d0
        ifd     FLOW_ACTS
        cmpi.b  #FP_FADEUP,d0
        beq     fl_fadeup
        cmpi.b  #FP_END,d0
        FBEQ    ending_tick                     ; E8: zakonczenie gry (przerwa po poziomie $12 skonczona w fl_delay)
        endc
        subq.b  #FP_FADE,d0
        beq.s   fl_fade
        subq.b  #1,d0
        beq     fl_delay
        subq.b  #1,d0
        beq     fl_load
        subq.b  #1,d0
        bne.s   .n1
        bra     tally_tick
.n1:    subq.b  #1,d0
        bne.s   .n2
        bra     go_tick
.n2:    bra     fl_pause

; --- fade_screen_to_black: tick 1 = IRQ wstepny, krok palety widoczny w tickach 2, 12, 22, 32 (4 x 10 IRQ) ---
fl_fade:
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        cmpi.w  #FLOW_FADE_TICKS,d0
        beq.s   fl_fade_end
        subq.w  #2,d0
        bmi.s   .r
        beq.s   .step
        cmpi.w  #10,d0
        beq.s   .step
        cmpi.w  #20,d0
        beq.s   .step
        cmpi.w  #30,d0
        bne.s   .r
.step:  lea     rs_palette(a5),a0               ; palette_fade_to_black 00:0A90: kazda skladowa 2-bitowa - 1 (min 0)
        moveq   #31-0,d1
.l:     move.b  (a0),d0
        move.b  d0,d2
        lsr.b   #1,d2                           ; rrca
        or.b    d0,d2                           ; or (hl)
        andi.b  #$15,d2                         ; skladowa != 0 -> 1
        sub.b   d2,d0
        move.b  d0,(a0)+
        dbf     d1,.l
        ori.w   #RSF_PALETTE,rs_flags(a5)
.r:     rts

; koniec wygaszania: clear_sprite_table, potem wg flow_after
fl_fade_end:
        clr.w   flow_cnt(a5)
        move.b  #RSCR_BLACK,rs_screen(a5)                ; czarny ekran
        clr.b   rs_n_sonic(a5)
        clr.b   rs_n_main(a5)
        clr.b   rs_n_front(a5)
        clr.b   rs_hud_flags(a5)
        moveq   #0,d0
        move.b  flow_after(a5),d0
        ifd     FLOW_ACTS
        cmpi.b  #FA_TELE,d0
        bne.s   .nta
        move.b  #FA_TELE2,flow_after(a5)        ; 2. wygaszanie (fade_screen_to_black z @run_this_level): faza FP_FADE trwa
        rts
.nta:   cmpi.b  #FA_NEXTACT,d0
        beq     flow_next_act
        cmpi.b  #FA_CONTINUE,d0
        beq     flow_continue_go
        endc
        cmpi.b  #FA_TALLY,d0
        bne.s   .n1
        bra     tally_enter
.n1:    cmpi.b  #FA_GAMEOVER,d0
        bne.s   .n2
        bra     go_enter
.n2:
        ifd     FLOW_TITLE
        cmpi.b  #FA_TITLE,d0
        bne.s   .n3
        clr.b   flow_phase(a5)                  ; FP_PLAY: nic wiecej do robienia w rdzeniu; platforma przejmuje (ST_TITLE)
        move.w  #ST_TITLE,core_status(a5)
        rts
.n3:
        endc
        move.b  #FP_DELAY,flow_phase(a5)        ; 00:1CC3: przerwa 60 IRQ gdy Sonic umarl (iy_05 b0) lub nowy start
        ifd     FLOW_ACTS
        cmpi.b  #FA_TELE2,d0
        bne.s   .nt2
        btst    #0,iy_05(a5)
        bne.s   .r
        btst    #4,iy_06(a5)                    ; 00:1CC9: teleport do podanego aktu: bez przerwy
        beq.s   .r
        move.b  #FP_LOAD,flow_phase(a5)
        rts
.nt2:
        endc
        tst.b   d0
        bne.s   .r                              ; FA_NEWGAME / FA_NEXTACT: zawsze przerwa
        btst    #0,iy_05(a5)
        bne.s   .r
        btst    #4,iy_06(a5)                    ; 00:1CC9: teleport bez przerwy i bez rst $20
        beq.s   .r
        move.b  #FP_LOAD,flow_phase(a5)
.r:     rts

; --- przerwa 60 IRQ, na koncu rst $20 (00:1CDA) ---
fl_delay:
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        cmpi.w  #FLOW_DELAY_TICKS,d0
        bne.s   .r
        MSTOP
        clr.w   flow_cnt(a5)
        ifd     FLOW_ACTS
        cmpi.b  #FA_TELE2,flow_after(a5)
        bne.s   .nend
        cmpi.b  #LEVEL_ENDING,g_level(a5)
        FBEQ    ending_enter                    ; load_and_run_level 00:1D0E: naglowek poziomu $13 = 0 -> run_ending_and_credits 00:258B
.nend:
        endc
        move.b  #FP_LOAD,flow_phase(a5)
.r:     rts

; --- ladowanie poziomu 28 IRQ, potem start (stan kroku -16): load_and_run_level 00:1CED ---
fl_load:
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        bsr     fl_load_limit                   ; d1.w = FLOW_LOAD_TICKS + poprawka poziomu (czas ladowania zalezy od poziomu)
        cmp.w   d1,d0
        bne.s   .r
        moveq   #0,d0
        moveq   #0,d1
        move.b  flow_after(a5),d2
        ifd     FLOW_ACTS
        cmpi.b  #FA_NEXTACT,d2
        beq.s   .nxt
        cmpi.b  #FA_TELE2,d2
        bne.s   .nonx
.nxt:   clr.b   flow_phase(a5)                  ; sekwencja przejscia policzona: dalej platforma (act_load + core_init_level)
        clr.w   flow_cnt(a5)
        clr.b   flow_map(a5)                    ; bez mapy: tu trafiaja tylko teleporty i etapy specjalne (mape wlacza flow_next_act .inc,
                                                ; ktore nie przechodzi przez FP_LOAD); bez tego zostawaloby 1 z poprzedniego aktu
        bsr     flow_publish_act
        move.w  #ST_NEXTLEVEL,core_status(a5)
        rts
.nonx:
        endc
        cmpi.b  #FA_NEWGAME,d2
        bne.s   .n1
        move.w  g_random_seed(a5),d0            ; rst $00: pelny reset gry, ziarno biezace (Etap 1: bez tytulu)
        bsr     core_reset_game                 ; poziom 0, 3 zycia, wynik 0
        moveq   #0,d0
        moveq   #0,d1                           ; d1 zniszczone przez ABI; b0 = flaga dema dla core_init_level
        bra.s   .init
.n1:    cmpi.b  #FA_NEXTACT,d2
        bne.s   .restart
        clr.b   g_level(a5)                     ; Etap 1: GHZ1 od nowa (bez mapy i GHZ2)
        bclr    #0,g_level_has_checkpoint_mask(a5)  ; punkt kontrolny poziomu 0 skasowany
        bra.s   .init
.restart:
        move.b  g_level(a5),d0                  ; kod 2: ten sam poziom, punkt kontrolny uzyty w core_init_level
        ifd     FLOW_ACTS
        btst    #4,iy_06(a5)                    ; 00:1CF8: teleport -> naglowek z g_next_level_override_target (g_level bez zmian)
        beq.s   .init
        move.b  g_next_level_override_target(a5),d0
        endc
.init:  bsr     core_init_level                 ; d0.b poziom, d1 = 0 (bez dema); czysci flow_phase
        move.w  #ST_LEVEL_READY,core_status(a5)
.r:     rts

; ---------------------------------------------------------------------
; flow_pause_edge - zbocze pauzy: NMI SMS przelacza iy_07 b3 (00:0066), niezaleznie od dema; tu tylko w grze i w pauzie
;   Wejscie : a5, core_input b8; Wyjscie : iy_07 b3 zmienione; Niszczy : d0; flagi
; ---------------------------------------------------------------------
flow_pause_edge:
        btst    #IN_PAUSE_EDGE-8,core_input(a5)               ; bit 8 slowa (BE: starszy bajt pod +0)
        beq.s   .r
        move.b  flow_phase(a5),d0
        beq.s   .tog
        cmpi.b  #FP_PAUSE,d0
        bne.s   .r
.tog:   bchg    #3,iy_07(a5)
.r:     rts

; ---------------------------------------------------------------------
; flow_pause_enter - koniec ticku z iy_07 b3 = 1: handle_game_paused 00:1E9E (poczatek)
;   Wyjscie : poza demem zdarzenie PAUSE i flow_phase = FP_PAUSE; Niszczy : flagi (d0 zachowany przez makro)
; ---------------------------------------------------------------------
flow_pause_enter:
        btst    #1,iy_05(a5)                    ; demo: ret nz
        bne.s   .r
        SNDPAUSE                                ; rst $20
        move.b  #FP_PAUSE,flow_phase(a5)
.r:     rts

; --- petla pauzy (00:1EA4-00:1ED7): w kazdym IRQ kafle pierscieni, cykl palety, timer pierscieni; potem wznowienie ---
fl_pause:
        clr.w   core_status(a5)                 ; ST_PLAY: obraz stoi
        btst    #2,iy_05(a5)
        beq.s   .nr
        bsr     rings_update_tiles              ; 00:1EBD
.nr:    bsr     palette_cycle                   ; 00:1EC0
        bsr     rings_art_timer                 ; 00:1EC3 (bez warunku iy_05 b2)
        btst    #3,iy_07(a5)
        bne.s   .r
        SNDRESUME                               ; 00:1ED4 snddrv_resume_music
        clr.b   flow_phase(a5)
.r:     rts

        ifd     FLOW_ACTS
; ---------------------------------------------------------------------
; flow_publish_act - ustawia flow_act (aktu do zaladowania przez platforme) wg iy_06 b4 / g_level
;   Wyjscie : flow_act = g_next_level_override_target (iy_06 b4) albo g_level;  Niszczy : d0; flagi
;   Oryginal: load_and_run_level 00:1CF5-00:1D01 (wybor numeru naglowka)
; ---------------------------------------------------------------------
flow_publish_act:
        move.b  g_level(a5),d0
        btst    #4,iy_06(a5)
        beq.s   .n
        move.b  g_next_level_override_target(a5),d0
.n:     move.b  d0,flow_act(a5)
        rts

; ---------------------------------------------------------------------
; flow_next_act - po wygaszeniu przed nastepnym aktem (flow_after = FA_NEXTACT): wybor aktu wg oryginalu
;   Wejscie : a5; Wyjscie : jak ponizej; Niszczy : d0-d1; flagi
;   Oryginal: update_signpost_timer@go_to_next_level 00:1FE6-00:2014 (wyjscie z handle_level_score_screen), main 00:1C9F
; Algorytm:
;   g_level >= $1A (etap specjalny albo poziom pomocniczy $1A/$1B): @level_was_bonus 00:2015 - iy_07 b0 = 0, powrot do poziomu
;     sprzed etapu (flow_ret_level), potem jak zwykly akt (g_level + 1).
;   g_level < $1A i iy_07 b0 = 1: palette_fade_up (FP_FADEUP), flow_ret_level = g_level, g_level = g_next_bonus_level++,
;     bez mapy (flow_map = 0), potem FP_LOAD i ST_NEXTLEVEL.
;   Zwykly akt: g_level + 1; flow_map = 1 (platforma pokazuje mape i odlicza reszte: wygaszanie, przerwa, ladowanie).
;   Etap specjalny (g_level >= $1C): ekran wyniku etapu zrobil tally.s (rs_screen 4); tu powrot do aktu (E2: @level_was_bonus 00:2015).
;   Wejscie w etap specjalny robi tally_tick (FS_END .finish) BEZ wygaszania do czerni: ekran wyniku rozjasnia sie do bieli (FP_FADEUP).
; ---------------------------------------------------------------------
flow_next_act:
        cmpi.b  #$1A,g_level(a5)
        bcs.s   .normal
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .rt                             ; $1A/$1B: poziom pomocniczy, nie etap
.rt:    bclr    #0,iy_07(a5)                    ; @level_was_bonus 00:2015
        move.b  flow_ret_level(a5),g_level(a5)  ; pop af / ld (g_level),a 00:200A
        bra.s   .inc
.normal:
        btst    #0,iy_07(a5)
        beq.s   .inc
        move.b  g_level(a5),flow_ret_level(a5)  ; push af 00:1FF9
        move.b  g_next_bonus_level(a5),g_level(a5)
        addq.b  #1,g_next_bonus_level(a5)       ; 00:2003
        clr.b   flow_map(a5)
        move.b  #FP_FADEUP,flow_phase(a5)
        clr.w   flow_cnt(a5)
        rts
.inc:   addq.b  #1,g_level(a5)                  ; 00:2011 (inc (hl))
        move.b  #1,flow_map(a5)
        clr.b   flow_phase(a5)                  ; platforma przejmuje: mapa, wyjscie, ladowanie
        clr.w   flow_cnt(a5)
        bsr     flow_publish_act
        move.w  #ST_NEXTLEVEL,core_status(a5)
        rts

; ---------------------------------------------------------------------
; flow_continue_go - po wygaszeniu ekranu game over z kontynuacja: ten sam akt od poczatku (mapa swiata, potem ladowanie)
;   Wejscie : a5; Wyjscie : flow_phase = FP_PLAY, flow_map = 1, flow_act = g_level, core_status = ST_NEXTLEVEL; Niszczy : d0; flagi
;   Oryginal: run_game_over_screen@clear_level_checkpoint_and_continue 00:14CC (g_continues - 1, punkt kontrolny aktu skasowany; wykonuje
;   go_tick) i handle_level_restart_countdown_timer 00:209C (zycia = 3, kod 1 -> main_loop: mapa tego samego g_level, potem 41 + 60 + 28).
; ---------------------------------------------------------------------
flow_continue_go:
        move.b  #1,flow_map(a5)
        clr.b   flow_phase(a5)                  ; platforma przejmuje: mapa, wyjscie, ladowanie
        clr.w   flow_cnt(a5)
        bsr     flow_publish_act
        move.w  #ST_NEXTLEVEL,core_status(a5)
        rts

; --- palette_fade_up 00:0B60 przed etapem specjalnym: FLOW_FADEUP_TICKS = 50 IRQ (1 + 9 + 4 x 10), potem ladowanie (bez przerwy i wygaszania) ---
; Ekran wyniku zostaje widoczny (rs_screen i rs_main bez zmian), rdzen rozjasnia rs_palette do bieli: krok w tickach 11, 21, 31, 41
; (pierwszy IRQ po signal_load_palettes). Krok (00:0BB7-00:0BC3): skladowa 2-bitowa palety +1, gdy rozna od celu (3 = $7F & 3), tj.
; c = ((x ^ $7F) | ((x ^ $7F) >> 1)) & $15, x += c (po 3 krokach bialy; 4. krok = nic nie zmienia).
fl_fadeup:
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        cmpi.w  #FLOW_FADEUP_TICKS,d0
        beq.s   .end
        andi.l  #$FFFF,d0
        subi.w  #FLOW_FADEUP_FIRST,d0
        bmi.s   .r
        divu    #10,d0                          ; kroki co 10 ticki od ticku 11 (max 3 kroki po kroku 0: tick 11, 21, 31, 41)
        swap    d0
        tst.w   d0
        bne.s   .r                              ; reszta != 0: nie jest to tick kroku
        lea     rs_palette(a5),a0
        moveq   #31,d1
.l:     move.b  (a0),d0
        moveq   #$7F,d2
        eor.b   d0,d2                           ; x ^ $7F (cel = $7F)
        move.b  d2,d3
        lsr.b   #1,d3
        or.b    d3,d2
        andi.b  #$15,d2                         ; skladowa rozna od celu -> 1
        add.b   d2,d0
        move.b  d0,(a0)+
        dbf     d1,.l
        ori.w   #RSF_PALETTE,rs_flags(a5)
.r:     rts
.end:   clr.w   flow_cnt(a5)
        move.b  #FP_LOAD,flow_phase(a5)
        rts
        endc

; ---------------------------------------------------------------------
; fl_load_limit - liczba IRQ ladowania poziomu: FLOW_LOAD_TICKS + poprawka z tabeli wg numeru naglowka
;   Wejscie : a5; Wyjscie : d1.w = limit; Niszczy : d1, d2, a0; flagi (d0 zachowany)
;   Oryginal: load_and_run_level 00:1CED - rozpakowanie grafiki i ukladu trwa rozna liczbe ramek (IRQ), zaleznie od poziomu;
;   poprawki = irqs_to_level z .json sladow Mesena (550 dla GHZ1) minus 550. Poziomy bez pomiaru ($14-$1B): 0.
;   Numer naglowka = g_next_level_override_target przy iy_06 b4, inaczej g_level.
; ---------------------------------------------------------------------
fl_load_limit:
        moveq   #0,d2
        move.b  g_level(a5),d2
        btst    #4,iy_06(a5)
        beq.s   .n
        move.b  g_next_level_override_target(a5),d2
.n:     moveq   #FLOW_LOAD_TICKS,d1
        ifd     FLOW_ACTS
        cmpi.b  #$13,d2
        bcs.s   .main
        cmpi.b  #$1B,d2
        bcc.s   .r                              ; poza $13..$1A: bez poprawki
        subi.b  #$13,d2                         ; E6: pod-poziomy SBZ2 $13..$1A: poprawka zalezy od drogi (teleport / ponowny start)
        lea     fl_tele_delta(pc),a0
        cmpi.b  #FA_TELE2,flow_after(a5)
        beq.s   .sub
        lea     fl_rest_delta(pc),a0
.sub:   move.b  (a0,d2.w),d2
        ext.w   d2
        add.w   d2,d1
        rts
        endc
.main:  cmpi.b  #LOAD_DELTA_N,d2
        bcc.s   .r                              ; poza tabela: bez poprawki
        lea     fl_load_delta(pc),a0
        move.b  (a0,d2.w),d2
        ext.w   d2                              ; poprawka ze znakiem
        add.w   d2,d1
.r:     rts

fl_load_delta:                                  ; poprawka IRQ ladowania wg poziomu $00..$12 (irqs_to_level - 550; LAB1 = 0: po smierci 550, pomiar m68-restart-lab1)
        dc.b    0,-1,-2,-1,-1,-2,0,-1,-2,0,1,-2,-1,0,0,-1,-2,-1,0
LOAD_DELTA_N    equ     *-fl_load_delta
        ifd     FLOW_ACTS
; E6: pod-poziomy SBZ2 $13..$1A (pomiar z m69-korytarz-*, m69-teleport-*, m69-restart-1x; PAL): poprawka IRQ ladowania
fl_tele_delta:                                  ; po teleporcie / korytarzu (flow_after = FA_TELE2); $13 bez pomiaru, $1A = 1 (E7, m610-korytarz-sky2)
        dc.b    0,2,1,2,2,2,2,1
fl_rest_delta:                                  ; po smierci w pod-poziomie (ponowny start); $16..$19 bez pomiaru, $1A = -1 (E7, m610-restart-1a)
        dc.b    0,0,-1,0,0,0,0,-1
        endc
        even
