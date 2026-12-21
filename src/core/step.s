; =====================================================================
; step.s - iteracja petli poziomu (docs/plan-rdzen.md 1.2)
; WLASCICIEL: WP-R2 (start poziomu i petla).
;
; Oryginal: load_and_run_level@each_level_warmup_frame 00:1D42 (rozgrzewka 16 klatek, kroki -15..0) i
; @main_level_loop 00:1DAE-00:1E75 (tick, kroki 1..). step_main wolane po irq_run (czesc IRQ jest w irq.s).
;
; Kolejnosc ticku (plan 1.2, wiazaca):
;   2 update_ring_tiles (iy_05 b2)   3 tick_game_time (iy_06 b3)
;   4 licznik parzysty: update_signpost_timer (gdy D289 != 0); nieparzysty: restart timer, palette flashing, SKY1
;   5 handle_level_finishing (iy_06 b1)   6 demo: wyjscie przyciskiem / update_demo_inputs
;   7 licznik tickow + 1, autoscroll i zapadka   8 update_palette_cycle, update_ring_tile_art_timer_and_index
;   9 reset tablicy sprite'ow (override Sonica, frontmost)   10 draw_HUD_sprites (HUD, kamera, aktywacja, obiekty, Sonic)
;   11 update_active_scroll_pos_and_ptrs   12 obraz wlaczony, pauza.
; dbg_tr_in: w kroku ticku rdzen zapisuje wejscie PRZED obj_run_all; obj_run_all (Sonic/obiekty) moze je nadpisac - kontrakt
; rekordu sladu: dbg_tr_in = wejscie widziane przez Sonica po obj_run_all, dbg_tr_int = zamiar po obsludze dema.
; Wyjscie z poziomu (krok 4 lub 6) konczy krok BEZ licznika tickow, rysowania i rekordu: core_status != 0.
;
; Przejscia: handle_level_restart_countdown_timer, wyjscie z dema i pauza sa w flow.s (WP-R8, d0.w = 0 gra trwa, inaczej status
; przejscia ST_*). Gdy flow_phase != 0 (wygaszanie, przerwa, ladowanie, ekrany, pauza), step_main oddaje tick flow_tick (flow.s):
; bez licznika krokow, rekordu i rysowania (core_status ustawia flow_tick). update_signpost_timer jest w objs_sign.s (WP-R7e;
; przy liczniku 0 wola flow_level_end z flow.s).
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    step_main
        xref    update_signpost_timer           ; objs_sign.s (WP-R7e): 00:1FA9, d0.w = 0 gra trwa, inaczej ST_*
        xref    handle_level_restart_countdown_timer    ; flow.s (WP-R8): 00:2067
        xref    sky_lightning                   ; sky.s (E7)
        xref    flow_tick                       ; flow.s: tick fazy przejscia / ekranu / pauzy
        xref    flow_pause_edge                 ; flow.s: zbocze pauzy (NMI) -> iy_07 b3
        xref    flow_pause_enter                ; flow.s: handle_game_paused 00:1E9E (wejscie)
        xref    flow_demo_exit                  ; flow.s: fade_out_and_stop_level 00:20B8 (przycisk w demie)
        xref    rings_update_tiles
        xref    rings_art_timer
        xref    time_tick
        xref    palette_cycle
        xref    palette_flash
        xref    level_finishing                 ; objs_sign.s (WP-R7e): handle_level_finishing 00:1E78
        xref    hud_draw
        xref    scroll_step                   ; camera.s (WP-R5)

        section code,code

; ---------------------------------------------------------------------
; step_main - czesc "iteracja petli" ticku (po irq_run)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM; g_inputs_player_1 ustawione przez irq_run
;   Wyjscie : core_step + 1 (nasycenie $7FFF), core_status (0 gra, inaczej przejscie), pola dbg_tr_*, rs_*
;   Niszczy : d0-d7/a0-a3; flagi
;   Oryginal: 00:1D42-00:1D9D (rozgrzewka) i 00:1DAE-00:1E75 (tick)
;   core_step <= 0: rozgrzewka (kroki -15..0: wejscie $FF, bez czasu, bez cyklu palety, bez resetu tablicy sprite'ow).
;   dbg_tr_fl: b0 Sonic uruchomiony (typ slotu 0 != $FF po obiektach), b2 rozgrzewka, b3 demo.
; ---------------------------------------------------------------------
step_main:
        bsr     flow_pause_edge                 ; NMI SMS (00:0066) przelacza iy_07 b3; tu: zbocze pauzy z input_snapshot (b8)
        tst.b   flow_phase(a5)
        beq.s   .play
        bra     flow_tick                       ; WP-R8: przejscie / ekran / pauza zamiast ticku gry
.play:  move.w  core_step(a5),d0
        cmpi.w  #$7FFF,d0                       ; nasycenie licznika krokow (jak w porcie Atari: po 32768 krokach)
        beq     .stepok
        addq.w  #1,d0
        move.w  d0,core_step(a5)
.stepok:
        move.b  #$FF,dbg_tr_in(a5)              ; step_record_defaults
        move.b  #$FF,dbg_tr_int(a5)
        moveq   #0,d1
        btst    #0,core_flags+1(a5)
        beq     .nd
        moveq   #8,d1                           ; b3 = demo
.nd:    move.b  d1,dbg_tr_fl(a5)
        clr.w   core_status(a5)
        tst.w   d0
        bgt     .tick

; ===== rozgrzewka (00:1D42) ===================================================================================
        bset    #2,dbg_tr_fl(a5)
        move.b  #$FF,g_inputs_player_1(a5)      ; 00:1D4A: wejscie $FF niezaleznie od portu
        addq.w  #1,g_global_tick_counter(a5)    ; 00:1D4E-00:1D52
        btst    #2,iy_05(a5)
        beq     .w_noring
        bsr     rings_update_tiles              ; 00:1D5D
.w_noring:
        move.w  #$0060,g_camera_sonic_bounds_x0(a5)   ; 00:1D64-00:1D79: okno Sonica
        move.w  #$0088,g_camera_sonic_bounds_x1(a5)
        move.w  #$0060,g_camera_sonic_bounds_y0(a5)
        move.w  #$0070,g_camera_sonic_bounds_y1(a5)
        bsr     rings_art_timer                 ; 00:1D7C: zawsze (takze bez pierscieni)
        move.b  g_inputs_player_1(a5),dbg_tr_in(a5)
        bsr     hud_draw                        ; 00:1D8F
        bsr     scroll_step                   ; 00:1D92
        bsr     publish_cam
        bset    #5,iy_00(a5)                    ; 00:1D98
        bsr     mark_sonic_run
        tst.w   core_step(a5)
        bne     .end
        btst    #1,iy_05(a5)                    ; 00:1D9F: po rozgrzewce w demie wskaznik dema od poczatku
        beq     .end
        clr.w   g_demo_next_input_relptr(a5)
        bra     .end

; ===== tick (00:1DAE) ========================================================================================
.tick:
        btst    #2,iy_05(a5)                    ; 00:1DBD
        beq     .noring
        bsr     rings_update_tiles
.noring:
        btst    #3,iy_06(a5)                    ; 00:1DC4
        beq     .notime
        bsr     time_tick
.notime:
        btst    #0,g_global_tick_counter+1(a5)  ; 00:1DCB: parzystosc licznika PRZED zwiekszeniem
        bne     .odd
        tst.b   g_signpost_tickdown_counter(a5) ; parzysty: tylko timer tabliczki
        beq     .finish
        bsr     update_signpost_timer           ; 00:1DD6
        tst.w   d0
        bne     .exit                           ; wyjscie z poziomu
        bra     .finish                         ; 00:1DD9: bez flashu i SKY1 (@continue_from_level_ending_timers)
.odd:   tst.b   g_level_restart_countdown_timer(a5)
        beq     .noresume
        bsr     handle_level_restart_countdown_timer   ; 00:1DDF (jp - po nim wraca do 00:1DE2)
        tst.w   d0
        bne     .exit                           ; wyjscie z poziomu: bez licznika, rysowania i rekordu
.noresume:
        tst.b   g_pal_flash_countdown_timer(a5) ; 00:1DE2
        beq     .noflash
        bsr     palette_flash
.noflash:
        btst    #1,iy_07(a5)                    ; 00:1DE9: blyskawice SKY1 - poza Etapem 1
        beq     .finish
        bsr     sky_lightning                   ; handle_SKY1_lightning_timer 00:1F49 (sky.s, E7)
.finish:
        btst    #1,iy_06(a5)                    ; 00:1DF0
        beq     .nofin
        bsr     level_finishing
.nofin:
        btst    #1,iy_05(a5)                    ; 00:1DF7: demo?
        beq     .nodemo
        btst    #5,g_inputs_player_1(a5)        ; 00:1DFD: przycisk 2 (b5 = 0) = wyjscie z dema (fade_out_and_stop_level)
        bne     .demoinp
        ifd     FLOW_TITLE
        bset    #7,core_flags+1(a5)             ; (FLOW_TITLE) znacznik: demo przerwane PRZYCISKIEM (platforma dodaje wtedy 2 IRQ do ladowania tytulu, nie 1)
        endc
        bsr     flow_demo_exit                  ; 00:1E01: jp z,fade_out_and_stop_level (WP-R8); kod 0 = pelny reset
        move.w  #ST_TRANSITION,core_status(a5)
        rts
.demoinp:
        bsr     update_demo_inputs              ; 00:1E04
.nodemo:
        move.b  g_inputs_player_1(a5),dbg_tr_int(a5)   ; 00:1E07: "zamiar" po obsludze dema
        addq.w  #1,g_global_tick_counter(a5)    ; 00:1E0B
        btst    #3,iy_05(a5)                    ; 00:1E0E: autoscroll w prawo
        beq     .noas1
        bsr     advance_right_autoscroll
.noas1: btst    #4,iy_05(a5)                    ; 00:1E15: autoscroll w gore (VESTIGIAL)
        beq     .noas2
        bsr     advance_bottom_up_autoscroll
.noas2: btst    #7,iy_05(a5)                    ; 00:1E1C: zapadka
        beq     .noas3
        bsr     apply_bottom_up_scroll_ratchet
.noas3: bsr     palette_cycle                   ; 00:1E23
        btst    #2,iy_05(a5)                    ; 00:1E26
        beq     .noart
        bsr     rings_art_timer
.noart: clr.b   g_sonic_sprite_index_override(a5)   ; 00:1E2D-00:1E3B: reset tablicy sprite'ow
        clr.b   g_frontmost_sprite_table_offs(a5)   ; (licznik 21 i wskaznik: pola pochodne harnessu)
        move.b  g_inputs_player_1(a5),dbg_tr_in(a5) ; wejscie widziane przez Sonica (obj_run_all moze nadpisac)
        bsr     hud_draw                        ; 00:1E60
        bsr     scroll_step                   ; 00:1E63
        bsr     publish_cam
        ori.w   #RSF_ON,rs_flags(a5)            ; 00:1E69: obraz wlaczony od 1. ticku
        bsr     mark_sonic_run
        btst    #3,iy_07(a5)                    ; 00:1E6E: pauza
        beq     .end
        bsr     flow_pause_enter                ; 00:1E72: call nz,handle_game_paused (WP-R8)
.end:   rts
.exit:  move.w  d0,core_status(a5)
        rts

; ---------------------------------------------------------------------
; mark_sonic_run - dbg_tr_fl b0 gdy funkcja Sonica zostala uruchomiona w tym kroku (slot 0 ma typ != $FF)
;   Wejscie : a5; Wyjscie : dbg_tr_fl; Niszczy : flagi
; ---------------------------------------------------------------------
mark_sonic_run:
        cmpi.b  #$FF,sonic_type(a5)
        beq     .no
        bset    #0,dbg_tr_fl(a5)
.no:    rts

; ---------------------------------------------------------------------
; publish_cam - rs_cam_x/y = pozycja kamery (piksele swiata) po kroku 11
;   Wejscie : a5; Wyjscie : rs_cam_x, rs_cam_y; Niszczy : flagi
; ---------------------------------------------------------------------
publish_cam:
        move.w  g_level_scroll_x(a5),rs_cam_x(a5)
        move.w  g_level_scroll_y(a5),rs_cam_y(a5)
        rts

; ---------------------------------------------------------------------
; update_demo_inputs - wejscie dema z ARRAY_demo_inputs[wskaznik], wskaznik + 1 co 32 ticki
;   Wejscie : a5, a4; Wyjscie : g_inputs_player_1; g_demo_next_input_relptr + 1 gdy (licznik tickow & $1F) = 0
;   Niszczy : d0-d1/a0; flagi
;   Oryginal: update_demo_inputs 00:1BAD (ARRAY_demo_inputs 00:1BC6)
; ---------------------------------------------------------------------
update_demo_inputs:
        move.w  g_demo_next_input_relptr(a5),d0
        lea     ROM_DEMO_INPUTS(a4),a0
        move.b  (a0,d0.w),g_inputs_player_1(a5)
        move.w  g_global_tick_counter(a5),d1
        andi.w  #$1F,d1
        bne     .ret
        addq.w  #1,g_demo_next_input_relptr(a5)
.ret:   rts

; ---------------------------------------------------------------------
; advance_right_autoscroll - co drugi tick granice poziomu x0 = x1 = x0 + 1 (autoscroll w prawo, BRI2)
;   Wejscie : a5; Wyjscie : g_level_limit_x0/x1; Niszczy : d0; flagi
;   Oryginal: advance_right_autoscroll 00:1EE2 (rrca / ret nc: tylko gdy licznik tickow nieparzysty)
; ---------------------------------------------------------------------
advance_right_autoscroll:
        btst    #0,g_global_tick_counter+1(a5)
        beq     .ret
        addq.w  #1,g_level_limit_x0(a5)
        move.w  g_level_limit_x0(a5),g_level_limit_x1(a5)
.ret:   rts

; advance_bottom_up_autoscroll - co drugi tick dolna granica y1 - 1 (VESTIGIAL, 00:1EF2)
advance_bottom_up_autoscroll:
        btst    #0,g_global_tick_counter+1(a5)
        beq     .ret
        subq.w  #1,g_level_limit_y1(a5)
.ret:   rts

; apply_bottom_up_scroll_ratchet - dolna granica y1 = kamera Y (zapadka, 00:1EFF)
apply_bottom_up_scroll_ratchet:
        move.w  g_level_scroll_y(a5),g_level_limit_y1(a5)
        rts
