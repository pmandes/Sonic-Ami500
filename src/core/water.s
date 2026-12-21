; =====================================================================
; water.s - woda Labiryntu: powietrze, tonienie, stan pod woda, babelki Sonica - E5
;
; Linia wody (obiekt $40), babelki ($41/$42/$20) i spawn_bubble sa w src/obj/objs_lab.s; paleta pod woda i model IRQ linii w palette.s
; (pal_water). Procedury tu sa wolane z sonic.s (bsr); zachowuja a2/a4/a5, niszcza d0-d7/a0-a1/a3 (jak funkcje obiektow).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"

        xdef    water_air_timer
        xdef    water_underwater_state
        xdef    water_bubble
        xref    spawn_bubble                    ; objs_lab.s
        xref    sp_08                           ; sonic_spec.s (special_08_underwater)
        xref    draw_sprite_front               ; dispatch.s
        xref    snd_event                       ; snd.s (SFX / MUSIC)

BEEP_MASKS      equ     $5097                   ; 01:5097 @beep_period_masks_per_air_countdown (6 B: $01,$07,$0F,$1F,$3F,$7F)
DIGIT_ENTRY     equ     20                      ; wpis tablicy sprite'ow SMS cyfry odliczania (g_sprite_table_20 = $D03C)

        section code,code

; ---------------------------------------------------------------------
; water_air_timer - reszta @fn_handle_air_timer_and_drowning: licznik powietrza pod woda, cyfra odliczania, sygnal i utoniecie
;   Wejscie : a2 = Sonic, a5, a4 (sonic.s wola ja tylko pod woda i gdy g_tile_flags_index = 3 - wczesniejsza czesc 01:5009-01:500E)
;   Wyjscie : g_sonic_underwater_countup_timer + 1; po $0300 tickow odliczanie 5..0 (cyfra w g_HUD_FFstr_buf, sprite cyfry w rs_front pod
;             wpisem 20 co drugi tick, sygnal SFX $1A z okresem zalezna od cyfry); po 6 cyfrach (h > 5): utoniecie - iy_06 b5/b6 = 0, iy_08 b0 = 0,
;             iy_08 b3 = 1, iy_05 b0 = 1 (umiera), g_level_restart_countdown_timer = $C0, MUSIC $0A, 4 babelki
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: @fn_handle_air_timer_and_drowning 01:5012-01:5096 (maski sygnalu 01:5097)
; Algorytm: poziom $0B (cala pod woda) - bez odliczania. timer++ ; timer < $0300 - koniec. A = 5 - (timer - $0300) >> 8; A < 0 -> utoniecie, A = 0.
;   Sygnal: (tick & maska[A]) == 0 -> SFX $1A. Parzyste ticki: bez cyfry. Nieparzyste: sprite cyfry ($80 + 2A) w (Sonic X - kamera X + 8,
;   Sonic Y - kamera Y + $EC), obie wspolrzedne tylko mlodsze bajty (draw_sprite_text nie odcina: bajt Y >= $F0 = wiersz ujemny).
; ---------------------------------------------------------------------
water_air_timer:
        cmp.b   #$0B,g_level(a5)                ; 01:500F: poziom $0B = brak licznika
        beq     .ret
        move.w  g_sonic_underwater_countup_timer(a5),d3
        addq.w  #1,d3
        move.w  d3,g_sonic_underwater_countup_timer(a5)
        sub.w   #$0300,d3
        bcs     .ret                            ; timer < $0300
        lsr.w   #8,d3                           ; h
        moveq   #5,d0
        sub.b   d3,d0                           ; A = 5 - h; C gdy h > 5
        bcc.s   .dontdrown
        bclr    #5,iy_06(a5)
        bclr    #6,iy_06(a5)
        bclr    #0,iy_08(a5)
        bset    #3,iy_08(a5)
        bset    #0,iy_05(a5)                    ; Sonic umiera
        move.b  #$C0,g_level_restart_countdown_timer(a5)
        MUSIC   $0A
        bsr     spawn_bubble
        bsr     spawn_bubble
        bsr     spawn_bubble
        bsr     spawn_bubble
        moveq   #0,d0                           ; A = 0
.dontdrown:
        and.w   #$00FF,d0
        move.w  d0,d2                           ; e = A
        add.b   d0,d0
        add.b   #$80,d0
        move.b  d0,g_HUD_FFstr_buf(a5)          ; kafel cyfry $80 + 2A
        move.b  #$FF,g_HUD_FFstr_buf+1(a5)
        lea     BEEP_MASKS(a4),a0
        move.b  g_global_tick_counter_lo(a5),d1
        and.b   (a0,d2.w),d1                    ; tick & maska[A]
        bne.s   .nobeep
        SFX     $1A
.nobeep:
        btst    #0,g_global_tick_counter_lo(a5) ; rrca / ret nc: cyfra tylko w nieparzystych tickach
        beq.s   .ret
        move.w  sonic_x(a5),d0
        sub.w   g_level_scroll_x_pix_lo(a5),d0
        add.b   #$08,d0
        and.w   #$00FF,d0                       ; x ekranowe (bajt)
        move.w  sonic_y(a5),d1
        sub.w   g_level_scroll_y_pix_lo(a5),d1
        add.b   #$EC,d1
        and.w   #$00FF,d1                       ; y ekranowe (bajt)
        cmp.b   #$F0,d1
        bcs.s   .ypos
        or.w    #$FF00,d1                       ; wiersze $F0-$FF = ujemne (draw_sprite_text nie odcina; model hosta tak)
.ypos:  move.w  g_level_scroll_x_pix_lo(a5),d2
        STW_LE  d2,tmp_00(a5)                   ; draw_sprite: x = tmp_00 + tmp_04 - kamera X
        STW_LE  d0,tmp_04(a5)
        move.w  g_level_scroll_y_pix_lo(a5),d2
        STW_LE  d2,tmp_02(a5)
        STW_LE  d1,tmp_06(a5)
        move.b  #DIGIT_ENTRY+1,dl_front_ent(a5) ; wpis 20 tablicy sprite'ow (model hosta)
        moveq   #0,d0
        move.b  g_HUD_FFstr_buf(a5),d0          ; kafel cyfry
        bsr     draw_sprite_front
.ret:   rts

; ---------------------------------------------------------------------
; water_underwater_state - @fn_set_underwater_state_based_on_water_level: Sonic pod linia wody? (wolane na ziemi i w locie, gdy iy_06 b7)
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : g_water_level_y < sonic_y (bez znaku): skok do special_08_underwater (sp_08: flaga pod woda b4, SFX $12 przy wejsciu);
;             inaczej g_sonic_underwater_countup_timer = 0 i flaga Sonica b4 = 0
;   Niszczy : d0, flagi; d1-d7/a0-a1 ZACHOWANE (sonic.s trzyma w d3 licznik nudy
;             g_sonic_bored_anim_countup_timer przez to wywolanie)
;   Oryginal: @fn_set_underwater_state_based_on_water_level 01:50E8-01:50FF
; ---------------------------------------------------------------------
water_underwater_state:
        move.w  g_water_level_y(a5),d0
        cmp.w   sonic_y(a5),d0
        bcc.s   .above
        bra     sp_08                           ; hl - de: C gdy Y wody < Y Sonica -> pod woda (ogonowo)
.above: clr.w   g_sonic_underwater_countup_timer(a5)
        bclr    #4,OB_FLAGS(a2)
        rts

; ---------------------------------------------------------------------
; water_bubble - @fn_blow_a_bubble_periodically: pod woda (flaga Sonica b4) co 256 tickow babel z pozycji Sonica
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : tick lo = 0 i flaga b4: spawn_bubble (C = 1 przy braku slotu)
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: @fn_blow_a_bubble_periodically 01:5224-01:5230
; ---------------------------------------------------------------------
water_bubble:
        btst    #4,OB_FLAGS(a2)
        beq.s   .ret
        tst.b   g_global_tick_counter_lo(a5)
        bne.s   .ret
        bra     spawn_bubble
.ret:   rts
