; =====================================================================
; objs_lab.s - strefa LAB (Labyrinth): woda, bable, szczeki, wlocznie, gargulec, kula z kolcami, przycisk w podlodze,
;              Burrobot, platforma wyplywajaca, Orbinaut i boss LAB3 z rakieta - E5
;
; Przeklad z dezasemblacji (wersja ORYGINALNA prediet.asm; tylko odnosniki): objfunc_1D_floorbutton 02:A3F8, objfunc_20_air_bubble 02:96F8,
; objfunc_3C_badnik_jaws 02:8837, objfunc_3D_spinning_spike_ball 02:88FB, objfunc_3E_giant_spear 02:8AF6, objfunc_3F_fireball_gargoyle 02:8C16,
; objfunc_40_waterline 02:8D48, objfunc_41_air_bubble_spawner 02:8E56, objfunc_42_small_bubble 02:8ECA, objfunc_44_badnik_burrobot 02:8F6D,
; objfunc_45_LAB_float_up_platform 02:90C0, spawn_bubble 02:91EB, objfunc_35_badnik_orbinaut 02:AE88, objfunc_36_badnik_orbinaut_ejected_ball 02:B0F4,
; objfunc_49_LAB3_boss 02:9267, objfunc_2F_LAB3_boss_rocket 02:94A5, objfunc_2A_LAB3_boss_rocket_puff 02:96A8.
;
; KONTRAKT funkcji obiektu: a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch (obj_motion) i rysowanie robi
; dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Rejestry Z80: A = d0.b, BC = d1.w, DE = d2.w, HL = d3.w.
; Pola prywatne SMS +17..+23 = OB_P17..OB_P23 (kolejnosc bajtow SMS); slowa LE: LDW_LE/STW_LE pod adresem parzystym, LDW_LEB/STW_LEB
; pod dowolnym. Predkosci i pozycje 24-bit = long hi:lo:sub:0 (OB_X/OB_Y = px.w + sub.b). Dane banku 2 (adres SMS >= $8000) czytane przez
; lea (ADRES-$10000)(a4),an (docs/pelna-gra.md 1.4).
;
; SPRITE'Y NAD SONIKIEM (docs/pelna-gra.md 2.7): linia wody, duze bable i cyfra tonienia ida do rs_front przez draw_sprite_front; w oryginale
; pisza pod konkretny wpis tablicy sprite'ow (0-7, g_frontmost_sprite_table_offs / 3, 20) - numer wpisu + 1 przekazuje sie w dl_front_ent
; (0 = kolejny wpis; zapisuje go dl_put do dbg_front_ent - tylko model sprite'ow hosta).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_1D_floorbutton
        xdef    obj_20_air_bubble
        xdef    obj_2A_LAB3_boss_rocket_puff
        xdef    obj_2F_LAB3_boss_rocket
        xdef    obj_35_badnik_orbinaut
        xdef    obj_36_badnik_orbinaut_ejected_ball
        xdef    obj_3C_badnik_jaws
        xdef    obj_3D_spinning_spike_ball
        xdef    obj_3E_giant_spear
        xdef    obj_3F_fireball_gargoyle
        xdef    obj_40_waterline
        xdef    obj_41_air_bubble_spawner
        xdef    obj_42_small_bubble
        xdef    obj_43_nothing_UNUSED_MAYBE
        xdef    obj_44_badnik_burrobot
        xdef    obj_45_LAB_float_up_platform
        xdef    obj_49_LAB3_boss
        xdef    spawn_bubble
        xref    check_collision_with_sonic      ; common.s
        xref    enemy_touched_sonic             ; common.s
        xref    do_framed_animation             ; common.s
        xref    put_sonic_on_platform           ; common.s
        xref    spawn_object                    ; common.s
        xref    level_mask                      ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    random_A                        ; irq.s
        xref    obj_tile_ptr                    ; motion.s
        xref    palette_signal                  ; palette.s
        xref    draw_sprite                     ; dispatch.s
        xref    draw_sprite_front               ; dispatch.s
        xref    set_locked_camera_target        ; boss.s
        xref    move_locked_camera_towards_target ; boss.s
        xref    art_load_common                 ; boss.s
        xref    boss_generic_update_8hp         ; boss.s
        xref    snd_event                       ; snd.s (SFX / MUSIC)

; --- dane w ROM-ie (adresy SMS, bank 2) ---
BTN_SCR_DN      equ     $A48B                   ; 02:A48B SPRTAB_floorbutton_SCR_down
BTN_SCR_UP      equ     $A493                   ; 02:A493 SPRTAB_floorbutton_SCR_up
BTN_LAB_DN      equ     $A49B                   ; 02:A49B SPRTAB_floorbutton_LAB_down
BTN_LAB_UP      equ     $A4A3                   ; 02:A4A3 SPRTAB_floorbutton_LAB_up
JAWS_SEQ_R      equ     $88B4                   ; 02:88B4 LUT_jaws_anim_sequence_right
JAWS_SEQ_L      equ     $88B9                   ; 02:88B9 LUT_jaws_anim_sequence_left
JAWS_MAP        equ     $88BE                   ; 02:88BE SPRTAB_jaws
SPIKE_MAP       equ     $8987                   ; 02:8987 SPRTAB_spinning_spike_ball
SPIKE_LUT       equ     $898E                   ; 02:898E LUT_spinning_spike_ball_xy_positions (180 par dx, dy)
SPEAR_INC       equ     $8BBC                   ; 02:8BBC LUT_inc_00_through_07
SPEAR_DEC       equ     $8BC4                   ; 02:8BC4 LUT_dec_07_through_00
SPEAR_ST0       equ     $8BCC                   ; 02:8BCC LUT_stay_at_00
SPEAR_ST8       equ     $8BCD                   ; 02:8BCD LUT_stay_at_08
SPEAR_FRM       equ     $8BCE                   ; 02:8BCE LUT_giant_spear_anim_frames_n_y (9 x 8 B)
GARG_MAP_L      equ     $8D39                   ; 02:8D39 SPRTAB_gargoyle_fireball_left
GARG_MAP_R      equ     $8D41                   ; 02:8D41 SPRTAB_gargoyle_fireball_right
WL_XPOS         equ     $8E16                   ; 02:8E16 LUT_waterline_onscreen_x_positions (32 B)
WL_YVEL         equ     $8E36                   ; 02:8E36 LUT_waterline_y_vel_steps (32 B, bajty ze znakiem)
BSP_ANIM        equ     $8EB6                   ; 02:8EB6 LUT_air_bubble_spawner_anim_xy (6 par)
BSP_CHANCE      equ     $8EC2                   ; 02:8EC2 LUT_air_bubble_spawner_initial_chance (8 B)
BUR_SEQ_WR      equ     $9045                   ; 02:9045 LUT_burrobot_anim_sequence_walk_right
BUR_SEQ_WL      equ     $904A                   ; 02:904A LUT_burrobot_anim_sequence_walk_left
BUR_SEQ_JR      equ     $904F                   ; 02:904F LUT_burrobot_anim_sequence_jump_right
BUR_SEQ_JL      equ     $9054                   ; 02:9054 LUT_burrobot_anim_sequence_jump_left
BUR_MAP         equ     $9059                   ; 02:9059 SPRTAB_badnik_burrobot
FLT_MAP         equ     $91DE                   ; 02:91DE SPRTAB_LAB_float_up_platform
BUB_SEL         equ     $9257                   ; 02:9257 spawn_bubble@LUT_bubble_type_select (16 B)

        section code,code

; ---------------------------------------------------------------------
; obj_1D_floorbutton - przycisk w podlodze (LAB: mapy $A49B/$A4A3; inne strefy, np. SBZ: $A48B/$A493): przelacza bit poziomu
;   w g_level_button_toggled_on_mask
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_1D_floorbutton 02:A3F8-02:A48A (mapy 02:A48B-02:A4AA)
; Pola: flagi b0 = zainicjowany (X += 8), b1 = przycisk wcisniety (zbocze: bit maski przelaczany raz na wcisniecie).
; Algorytm: W/H = $0A x $11 (bez b5: obj_motion dociska obiekt do podlogi). Kolizja (offs 1/0): trafienie i Vy Sonica >= 0
;   -> mapa "w dol", Sonic staje na przycisku (BC = 6, DE = 0); przy pierwszym wcisnieciu bit maski poziomu ^= 1 i SFX $1A. Inaczej mapa "w gore".
;   Na koncu Vy = $000200 (2 px). Wariant: g_tile_flags_index = 3 (LAB) -> mapy LAB, inaczej mapy SCR/SBZ.
; ---------------------------------------------------------------------
obj_1D_floorbutton:
        move.b  #$0A,OB_W(a2)
        move.b  #$11,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        addq.w  #8,OB_X(a2)                     ; X += 8 (subpiksel bez zmian)
        bset    #0,OB_FLAGS(a2)
.init:  move.b  #$01,tmp_06(a5)                 ; hl = $0001
        clr.b   tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .up                             ; brak trafienia: przycisk w gore
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .up                             ; Sonic leci w gore: w gore
        move.w  #BTN_SCR_DN,d4
        cmp.b   #$03,g_tile_flags_index(a5)
        bne.s   .dn
        move.w  #BTN_LAB_DN,d4                  ; LAB
.dn:    move.w  d4,OB_SPRITE(a2)
        moveq   #6,d1                           ; BC = 6
        moveq   #0,d2                           ; DE = 0
        bsr     put_sonic_on_platform
        btst    #1,OB_FLAGS(a2)
        bne.s   .epi                            ; juz wcisniety
        bset    #1,OB_FLAGS(a2)
        lea     g_level_button_toggled_on_mask(a5),a0
        bsr     level_mask                      ; a0 = bajt maski poziomu, d1.b = bit (calc_level_offset_HL_and_mask_C)
        eor.b   d1,(a0)                         ; przelacz bit
        SFX     $1A
        bra.s   .epi
.up:    bclr    #1,OB_FLAGS(a2)
        move.w  #BTN_SCR_UP,d4
        cmp.b   #$03,g_tile_flags_index(a5)
        bne.s   .upset
        move.w  #BTN_LAB_UP,d4
.upset: move.w  d4,OB_SPRITE(a2)
.epi:   move.l  #$00020000,OB_VY(a2)            ; Vy = $000200: sub 0, lo 2, hi 0
        rts

; ---------------------------------------------------------------------
; spawn_bubble - tworzy babel w pierwszym wolnym slocie (wolane przez $3C Jaws, $41 zrodlo, tonienie, Sonica co 256 tickow)
;   Wejscie : a2 = IX zrodla (Sonic, Jaws, zrodlo $41), a5, a4
;   Wyjscie : C = 1 brak slotu (nic). Inaczej slot (typ $42 albo, dla zrodla $41, wg LUT: 25% $42, 75% $20): X = X zrodla + (0..15),
;             Y = Y zrodla + (0..15), subpiksele 0, P17 = P18 = 0, flagi = 0, Vx = 0; reszta slotu (Vy, W/H, mapa, P19..) bez zmian
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: spawn_bubble 02:91EB-02:9256 (+ LUT 02:9257)
; Uwaga: kolejnosc random_A: typ (tylko zrodlo $41), potem X, potem Y (jak w oryginale; random_A zachowuje d1-d7).
; Rejestry: d1.b = C (typ), d2 = DE (X zrodla), d3 = BC (Y zrodla), a1 = nowy slot.
; ---------------------------------------------------------------------
spawn_bubble:
        bsr     spawn_object                    ; C = 1 brak miejsca, inaczej a1 = slot
        bcs.s   .ret
        moveq   #$42,d1                         ; c = $42
        cmp.b   #$41,OB_TYPE(a2)                ; zrodlo = typ $41?
        bne.s   .not41
        bsr     random_A
        and.w   #$000F,d0
        lea     (BUB_SEL-$10000)(a4),a0
        move.b  (a0,d0.w),d1                    ; c = LUT_bubble_type_select[rand & $F]
.not41: move.w  OB_X(a2),d2                     ; DE
        move.w  OB_Y(a2),d3                     ; BC
        move.b  d1,OB_TYPE(a1)
        clr.b   OB_X+2(a1)                      ; (ix+1) = 0
        bsr     random_A
        and.w   #$000F,d0
        add.w   d2,d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)                      ; (ix+4) = 0
        bsr     random_A
        and.w   #$000F,d0
        add.w   d3,d0
        move.w  d0,OB_Y(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_P18(a1)
        clr.b   OB_FLAGS(a1)
        clr.l   OB_VX(a1)                       ; (ix+7..9) = 0
        CLRC
.ret:   rts

; ---------------------------------------------------------------------
; obj_3C_badnik_jaws - Szczeki (Jaws): plywa w prawo (P17 < $80) albo w lewo, co 8 tickow losowo wypuszcza babel
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_3C_badnik_jaws 02:8837-02:88B3 (sekwencje 02:88B4/02:88B9, mapy 02:88BE)
; Pola: P17 = licznik (bit 7 = kierunek), P22/P23 = animacja (do_framed_animation).
; Algorytm: b5. Prawo: Vx = +$20 sub, W/H = $14 x $0C, kolizja (offs 2/$0A), wybuch (8, 0); lewo: Vx = -$20, W/H = $0C x $0C, kolizja (2/2),
;   wybuch (0, 0). Animacja klatkowa. Co 8 tickow: ++P17; random_A & $1E == 0 -> spawn_bubble.
; ---------------------------------------------------------------------
obj_3C_badnik_jaws:
        bset    #5,OB_FLAGS(a2)
        cmp.b   #$80,OB_P17(a2)
        bcc.s   .left
        move.l  #$00002000,OB_VX(a2)            ; Vx = $000020
        move.b  #$14,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0A02
        move.b  #$0A,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; d3 = $FF: brak trafienia (CCR gubi sie przy zapisach tmp)
        move.b  #$08,tmp_00(a5)                 ; hl = $0008: przesuniecie wybuchu
        clr.b   tmp_01(a5)
        tst.b   d3
        bne.s   .rok
        bsr     enemy_touched_sonic
.rok:   move.w  #JAWS_SEQ_R,d1
        bra.s   .anim
.left:  move.l  #$FFFFE000,OB_VX(a2)            ; Vx = $FFFFE0
        move.b  #$0C,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0202
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3
        clr.b   tmp_00(a5)                      ; hl = 0
        clr.b   tmp_01(a5)
        tst.b   d3
        bne.s   .lok
        bsr     enemy_touched_sonic
.lok:   move.w  #JAWS_SEQ_L,d1
.anim:  move.w  #JAWS_MAP,d2
        bsr     do_framed_animation
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$07,d0
        bne.s   .ret                            ; tylko co 8. tick
        addq.b  #1,OB_P17(a2)
        bsr     random_A
        and.b   #$1E,d0
        bne.s   .ret
        bra     spawn_bubble                    ; call z,spawn_bubble / ret
.ret:   rts

; ---------------------------------------------------------------------
; obj_3D_spinning_spike_ball - obracajaca sie kula z kolcami (180 pozycji z tablicy wokol punktu (X + 8, Y + 8))
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_3D_spinning_spike_ball 02:88FB-02:8986 (mapa 02:8987, tablica 02:898E)
; Pola: P17 = indeks pozycji (0..$B3), P18/P19 = srodek X, P20/P21 = srodek Y (slowa LE pod nieparzystymi adresami), flagi b0 = zainicjowany.
; Algorytm: b5, W/H = 8 x $0C. Pierwszy tick: srodek = (X + 8, Y + 8). Pozycja = srodek + (dx, dy) (bajty ze znakiem; tylko slowa pikseli,
;   subpiksele bez zmian), kolizja (offs 4/2) -> damage_sonic, mapa $8987, ++P17, po $B4 -> 0.
; ---------------------------------------------------------------------
obj_3D_spinning_spike_ball:
        bset    #5,OB_FLAGS(a2)
        move.b  #$08,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        move.w  OB_X(a2),d0
        addq.w  #8,d0
        STW_LEB d0,OB_P18,a2                    ; P18/P19 = X + 8
        move.w  OB_Y(a2),d0
        addq.w  #8,d0
        STW_LEB d0,OB_P20,a2                    ; P20/P21 = Y + 8
        bset    #0,OB_FLAGS(a2)
.init:  moveq   #0,d0
        move.b  OB_P17(a2),d0
        add.w   d0,d0                           ; indeks * 2
        lea     (SPIKE_LUT-$10000)(a4),a0
        move.b  (a0,d0.w),d1                    ; e = dx
        move.b  1(a0,d0.w),d2                   ; c = dy
        ext.w   d1                              ; de = dx ze znakiem
        ext.w   d2                              ; bc = dy ze znakiem
        LDW_LEB OB_P18,a2,d0
        add.w   d1,d0
        move.w  d0,OB_X(a2)
        LDW_LEB OB_P20,a2,d0
        add.w   d2,d0
        move.w  d0,OB_Y(a2)
        move.b  #$04,tmp_06(a5)                 ; hl = $0204
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: move.w  #SPIKE_MAP,OB_SPRITE(a2)
        addq.b  #1,OB_P17(a2)
        cmp.b   #$B4,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_3E_giant_spear - wlocznia wysuwana ze sciany w cyklu 256 tickow (faza z g_global_tick_counter): 3 sprite'y i prostokat kolizji
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d6/a0/a3, flagi
;   Oryginal: objfunc_3E_giant_spear 02:8AF6-02:8BBB (tablice 02:8BBC-02:8C15)
; Pola: flagi b0 = zainicjowany (X += $0C). Mapa obiektu = 0 (rysuja tylko draw_sprite).
; Algorytm: b5; faza = (tick >> 6) & 3: 0 wysuwanie (klatka = tick & $3F gdy < 8, inaczej 8), 1 klatka 8, 2 wsuwanie (7..0 gdy tick & $3F < 8,
;   inaczej 0), 3 klatka 0. Wpis klatki (8 B): 3 x (kafel, dy; kafel >= $80 = pomin) + 2 bajty prostokata kolizji (przesuniecie Y = bajt 6,
;   wysokosc = bajt 7; offs X = 4, W = 1). Kolizja -> damage_sonic. Przy tick = $80 SFX $1D.
; Rejestry: a3 = wskaznik wpisu klatki, d6 = licznik 3 sprite'ow (draw_sprite zachowuje d5-d7/a3).
; ---------------------------------------------------------------------
obj_3E_giant_spear:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        add.w   #$0C,OB_X(a2)
        bset    #0,OB_FLAGS(a2)
.init:  move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = Y
        clr.w   tmp_04(a5)                      ; tmp_04 = 0
        moveq   #0,d1
        move.b  g_global_tick_counter_lo(a5),d1
        move.b  d1,d0
        rol.b   #2,d0                           ; rlca x 2
        and.w   #$0003,d0                       ; faza
        bne.s   .not0
        lea     (SPEAR_INC-$10000)(a4),a3       ; faza 0: LUT_inc_00_through_07, e = tick & $3F
        and.w   #$003F,d1
        cmp.w   #$0008,d1
        bcs.s   .got
        lea     (SPEAR_ST8-$10000)(a4),a3       ; LUT_stay_at_08, e = 0
        moveq   #0,d1
        bra.s   .got
.not0:  cmp.b   #$01,d0
        bne.s   .not1
        lea     (SPEAR_ST8-$10000)(a4),a3       ; faza 1: stale 8
        moveq   #0,d1
        bra.s   .got
.not1:  cmp.b   #$02,d0
        bne.s   .not2
        lea     (SPEAR_DEC-$10000)(a4),a3       ; faza 2: LUT_dec_07_through_00, e = tick & $3F
        and.w   #$003F,d1
        cmp.w   #$0008,d1
        bcs.s   .got
        lea     (SPEAR_ST0-$10000)(a4),a3       ; LUT_stay_at_00, e = 0
        moveq   #0,d1
        bra.s   .got
.not2:  lea     (SPEAR_ST0-$10000)(a4),a3       ; faza 3: stale 0
        moveq   #0,d1
.got:   moveq   #0,d0
        move.b  (a3,d1.w),d0                    ; a = numer klatki
        lsl.w   #3,d0                           ; * 8 B
        lea     (SPEAR_FRM-$10000)(a4),a3
        adda.w  d0,a3                           ; a3 = wpis klatki
        moveq   #3-1,d6                         ; b = 3 sprite'y
.each:  move.b  (a3)+,d0                        ; kafel
        moveq   #0,d1
        move.b  (a3)+,d1                        ; e = dy (d = 0)
        tst.b   d0
        bmi.s   .skip                           ; kafel >= $80: bez rysowania
        STW_LE  d1,tmp_06(a5)                   ; tmp_06 = dy (slowo)
        bsr     draw_sprite
.skip:  dbf     d6,.each
        clr.w   OB_SPRITE(a2)                   ; (ix+15/16) = 0
        move.b  (a3)+,tmp_07(a5)                ; d = bajt 6 (przesuniecie Y prostokata)
        move.b  #$04,tmp_06(a5)                 ; e = 4 (przesuniecie X)
        move.b  (a3),d0                         ; a = bajt 7 (wysokosc)
        move.b  #$01,OB_W(a2)
        move.b  d0,OB_H(a2)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: cmp.b   #$80,g_global_tick_counter_lo(a5)
        bne.s   .ret
        SFX     $1D
.ret:   rts

; ---------------------------------------------------------------------
; obj_3F_fireball_gargoyle - kula ognia wypluwana przez gargulca: odliczanie $96, lot w poziomie, powrot do punktu startu
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_3F_fireball_gargoyle 02:8C16-02:8D38 (mapy 02:8D39/02:8D41)
; Pola: P17 = licznik odliczania, P18/P19 = X startu, P20/P21 = Y startu (slowa LE pod nieparzystymi adresami), flagi b0 = zainicjowany,
;   b1 = leci w prawo (blok pod (X, Y) != $52 przy starcie). Flaga b5 KASOWANA (obiekt zderza sie z mapa; b6/b7 = kontakt = reset).
; Algorytm: W/H = 4 x $0A. Start: X += $0A, Y += 8, zapamietaj, P17 = $96, kierunek z bloku. Odliczanie: bez mapy i Vx = 0; po wyzerowaniu SFX $18.
;   Potem Vx = -1 / +1 px, Vy = 0, mapa lewa / prawa; kontakt z mapa (b6 / b7) albo wyjscie poza okno ekranu (X: -$10/$110, Y: -$10/$D0)
;   -> reset do punktu startu i P17 = $96. Kolizja (offs 2/4) -> damage_sonic.
; ---------------------------------------------------------------------
obj_3F_fireball_gargoyle:
        bclr    #5,OB_FLAGS(a2)
        move.b  #$04,OB_W(a2)
        move.b  #$0A,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne     .init
        add.w   #$0A,OB_X(a2)
        move.w  OB_X(a2),d0
        STW_LEB d0,OB_P18,a2                    ; P18/P19 = X
        add.w   #$08,OB_Y(a2)
        move.w  OB_Y(a2),d0
        STW_LEB d0,OB_P20,a2                    ; P20/P21 = Y
        move.b  #$96,OB_P17(a2)
        bset    #0,OB_FLAGS(a2)
        moveq   #0,d1                           ; BC = 0
        moveq   #0,d2                           ; DE = 0
        bsr     obj_tile_ptr
        cmp.b   #$52,(a0)
        beq.s   .init
        bset    #1,OB_FLAGS(a2)
.init:  tst.b   OB_P17(a2)
        beq.s   .expired
        subq.b  #1,OB_P17(a2)
        beq.s   .justexp
.still: clr.w   OB_SPRITE(a2)                   ; @ensure_spriteless_and_unmoving: mapa 0, Vx = 0
        clr.l   OB_VX(a2)
        rts
.justexp:
        SFX     $18
.expired:
        btst    #1,OB_FLAGS(a2)
        bne.s   .right
        move.l  #$FFFF0000,OB_VX(a2)            ; Vx = $FFFF00
        move.w  #GARG_MAP_L,OB_SPRITE(a2)
        bra.s   .dir
.right: move.l  #$00010000,OB_VX(a2)            ; Vx = $000100
        move.w  #GARG_MAP_R,OB_SPRITE(a2)
.dir:   clr.l   OB_VY(a2)
        btst    #6,OB_FLAGS(a2)
        bne.s   .reset
        btst    #7,OB_FLAGS(a2)
        bne.s   .reset
        move.b  #$02,tmp_06(a5)                 ; hl = $0402
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: move.w  OB_X(a2),d2                     ; DE = X
        move.w  g_level_scroll_x_pix_lo(a5),d3
        sub.w   #$0010,d3                       ; hl = kamera X - $10
        cmp.w   d2,d3
        bcc.s   .reset                          ; hl >= X: poza lewa krawedzia
        move.w  g_level_scroll_x_pix_lo(a5),d3
        add.w   #$0110,d3
        cmp.w   d2,d3
        bcs.s   .reset                          ; hl < X: poza prawa krawedzia
        move.w  OB_Y(a2),d2                     ; DE = Y
        move.w  g_level_scroll_y_pix_lo(a5),d3
        sub.w   #$0010,d3
        cmp.w   d2,d3
        bcc.s   .reset
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$00D0,d3
        cmp.w   d2,d3
        bcs.s   .reset
        rts
.reset: LDW_LEB OB_P18,a2,d0
        move.w  d0,OB_X(a2)                     ; tylko slowa pikseli (subpiksele bez zmian)
        LDW_LEB OB_P20,a2,d0
        move.w  d0,OB_Y(a2)
        move.b  #$96,OB_P17(a2)
        bra     .still

; ---------------------------------------------------------------------
; obj_40_waterline - linia wody: faluje (okres 512 tickow), wyznacza wiersz podzialu palety i rysuje 8 sprite'ow powierzchni
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : g_water_level_y (slowo pikseli Y obiektu), g_water_level_onscreen_y ($D2DB): 0 = linia pod ekranem (brak wody), $FF = cala
;             scena pod woda (Y wody <= kamera Y + $0C), inaczej Y wody - kamera Y (13..$B4); sprite'y powierzchni w rs_front (wpisy
;             tablicy 0..7) tylko przy wartosci 13..$B4; tmp_00..tmp_06 jak w oryginale
;   Niszczy : d0-d6/a0/a3, flagi
;   Oryginal: objfunc_40_waterline 02:8D48-02:8E15 (tablice 02:8E16 / 02:8E36)
; Pola: P17 = indeks kroku fali (0..$1F, ++ co 16 tickow). b5.
; Algorytm: Y (24 bity) += krok ze znakiem z LUT_waterline_y_vel_steps[P17] (jednostki 1/256 px); g_water_level_y = piksele Y;
;   d = Y wody - kamera Y: d < 0 albo d <= $0C -> $FF; d > $B4 -> 0; inaczej d. Sprite'y (gdy d != 0, $FF): tmp_06 = d + 9 (Y), tmp_00/02 = kamera,
;   4 grupy po 2 kafle ($00 i $02, X + 8) z LUT_waterline_onscreen_x_positions[(tick & 3) * 4 + i] + (tick & $0F), od wpisu 0 tablicy.
; Rejestry: a3 = wskaznik tablicy X, d5 = licznik grup, d6 = (tick & $0F). draw_sprite_front zachowuje d5-d7/a3.
; ---------------------------------------------------------------------
obj_40_waterline:
        bset    #5,OB_FLAGS(a2)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        lea     (WL_YVEL-$10000)(a4),a0
        move.b  (a0,d0.w),d1                    ; e = krok
        ext.w   d1
        ext.l   d1
        lsl.l   #8,d1                           ; krok ze znakiem w skali p24 (px.w : sub.b)
        add.l   d1,OB_Y(a2)                     ; OB_Y = px.w + sub.b: dodanie w skali 1/256 px
        move.w  OB_Y(a2),d3                     ; HL = piksele Y wody
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$0F,d0
        bne.s   .nostep
        addq.b  #1,OB_P17(a2)
        cmp.b   #$20,OB_P17(a2)
        bcs.s   .nostep
        clr.b   OB_P17(a2)
.nostep:
        move.w  d3,g_water_level_y(a5)
        move.w  d3,d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; d = Y wody - kamera Y
        bcs.s   .full                           ; Y wody < kamera Y: caly ekran pod woda
        cmp.w   #$000C,d2
        bls.s   .full                           ; d <= $0C
        cmp.w   #$00B4,d2
        bhi.s   .none                           ; d > $B4: bez wody
        move.b  d2,d0                           ; a = e = d
        bra.s   .set
.full:  moveq   #-1,d0                          ; a = $FF
        bra.s   .set
.none:  moveq   #0,d0
.set:   move.b  d0,g_water_level_onscreen_y(a5)
        tst.b   d0
        beq     .ret                            ; a = 0: bez sprite'ow
        cmp.b   #$FF,d0
        beq     .ret
        add.b   #$09,d0                         ; l = a + 9, h = 0
        and.w   #$00FF,d0
        STW_LE  d0,tmp_06(a5)                   ; tmp_06 = d + 9
        move.w  g_level_scroll_x_pix_lo(a5),d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = kamera X
        move.w  g_level_scroll_y_pix_lo(a5),d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = kamera Y
        moveq   #0,d1
        move.b  g_global_tick_counter_lo(a5),d1
        and.w   #$0003,d1
        lsl.w   #2,d1                           ; (tick & 3) * 4
        lea     (WL_XPOS-$10000)(a4),a3
        adda.w  d1,a3                           ; a3 = grupa 4 pozycji X
        moveq   #0,d6
        move.b  g_global_tick_counter_lo(a5),d6
        and.b   #$0F,d6                         ; d6 = tick & $0F
        moveq   #4-1,d5                         ; b = 4 grupy
        move.b  #1,dl_front_ent(a5)             ; pierwszy sprite = wpis 0 tablicy (oryginal przestawia wskaznik na poczatek tablicy)
.each:  moveq   #0,d0
        move.b  (a3)+,d0                        ; c
        add.b   d6,d0                           ; a = (tick & $0F) + c (8 bitow)
        and.w   #$00FF,d0
        STW_LE  d0,tmp_04(a5)                   ; tmp_04 = x
        moveq   #$00,d0                         ; kafel $00
        bsr     draw_sprite_front
        LDW_LE  tmp_04(a5),d0
        addq.w  #8,d0
        STW_LE  d0,tmp_04(a5)                   ; x + 8
        moveq   #$02,d0                         ; kafel $02
        bsr     draw_sprite_front
        dbf     d5,.each
.ret:   rts

; ---------------------------------------------------------------------
; obj_41_air_bubble_spawner - zrodlo babli (niewidoczne; rysuje animowany "wyciek" i losowo wypuszcza babel)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_41_air_bubble_spawner 02:8E56-02:8EB5 (tablice 02:8EB6, 02:8EC2)
; Pola: P17 = klatka animacji (0..5, ++ co 8 tickow), P18 = licznik (bity 0..6 = okres losowania). b5.
; Algorytm: gdy (P18 & $7F) == 0: random_A & 7 -> LUT_initial_chance; bit 0 -> spawn_bubble. Sprite $0C w (X + dx, Y + dy) z
;   LUT_air_bubble_spawner_anim_xy[P17]; ++P18; co 8 tickow ++P17, po 6 -> 0.
; ---------------------------------------------------------------------
obj_41_air_bubble_spawner:
        bset    #5,OB_FLAGS(a2)
        move.b  OB_P18(a2),d0
        and.b   #$7F,d0
        bne.s   .nospawn
        bsr     random_A
        and.w   #$0007,d0
        lea     (BSP_CHANCE-$10000)(a4),a0
        btst    #0,(a0,d0.w)
        beq.s   .nospawn
        bsr     spawn_bubble
.nospawn:
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        add.w   d0,d0                           ; indeks * 2
        lea     (BSP_ANIM-$10000)(a4),a0
        moveq   #0,d1
        move.b  (a0,d0.w),d1                    ; e = dx (d = 0)
        STW_LE  d1,tmp_04(a5)
        moveq   #0,d1
        move.b  1(a0,d0.w),d1                   ; e = dy
        STW_LE  d1,tmp_06(a5)
        moveq   #$0C,d0
        bsr     draw_sprite
        addq.b  #1,OB_P18(a2)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$07,d0
        bne.s   .ret
        addq.b  #1,OB_P17(a2)
        cmp.b   #$06,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; bub_destroy_check - warunki usuniecia babla (wspolne dla $42 i $20): poza oknem w X, nad linia wody, poza oknem w Y
;   Wejscie : a2, a5; d2.w = X obiektu
;   Wyjscie : typ $FF, gdy usuniety; dla typu $42 tmp_02 = Y (zapis przy sprawdzeniu Y, jak 02:8F32; typ $20 nie zapisuje tmp)
;   Niszczy : d0, d2-d3, flagi
;   Oryginal: 02:8F0D-02:8F59 (maly babel) / 02:9818-02:9861 (duzy babel)
; ---------------------------------------------------------------------
bub_destroy_check:
        move.w  g_level_scroll_x_pix_lo(a5),d3
        subq.w  #8,d3                           ; xor a / sbc hl,bc: C = pozyczka -> hl = 0
        bcc.s   .xl
        moveq   #0,d3
.xl:    cmp.w   d2,d3                           ; hl - de: bez pozyczki (hl >= X): usun
        bcc.s   .kill
        move.w  g_level_scroll_x_pix_lo(a5),d3
        add.w   #$0100,d3
        cmp.w   d2,d3
        bcs.s   .kill                           ; kamera X + $100 < X
        move.w  OB_Y(a2),d2                     ; DE = Y
        cmp.b   #$42,OB_TYPE(a2)
        bne.s   .nosave
        move.w  d2,d0
        STW_LE  d0,tmp_02(a5)                   ; maly babel: tmp_02 = Y
.nosave:
        move.w  g_water_level_y(a5),d3
        cmp.w   d2,d3
        bcc.s   .kill                           ; Y wody >= Y babla: nad woda
        move.w  g_level_scroll_y_pix_lo(a5),d3
        sub.w   #$0010,d3
        cmp.w   d2,d3
        bcc.s   .kill
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$00C0,d3
        cmp.w   d2,d3
        bcc.s   .ret                            ; kamera Y + $C0 >= Y: zostaje
.kill:  move.b  #$FF,OB_TYPE(a2)
.ret:   rts

; ---------------------------------------------------------------------
; bub_random_vx - wspolny wybor kierunku poziomego babla: Vx = +$20 (random_A & $3F < $20) albo -$20 (sub)
;   Wejscie : a2, a5
;   Wyjscie : OB_VX(a2) ustawione
;   Niszczy : d0-d1, flagi (random_A zachowuje d1-d7)
;   Oryginal: 02:8EDC-02:8EF5 / 02:97F6-02:9811
; ---------------------------------------------------------------------
bub_random_vx:
        bsr     random_A
        and.b   #$3F,d0
        move.l  #$00002000,d1                   ; Vx = +$20 sub
        cmp.b   #$20,d0
        bcs.s   .set
        move.l  #$FFFFE000,d1                   ; Vx = -$20 sub
.set:   move.l  d1,OB_VX(a2)
        rts

; ---------------------------------------------------------------------
; obj_42_small_bubble - maly babel: unosi sie (Vy = -$60 sub), co 16 tickow losuje kierunek poziomy, znika nad linia wody i poza oknem
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; typ $FF, gdy poza oknem / nad linia wody
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_42_small_bubble 02:8ECA-02:8F6B
; Pola: P17 = licznik (okres 16 tickow). b5, mapa obiektu = 0 (rysuje draw_sprite $0C w pozycji obiektu).
; ---------------------------------------------------------------------
obj_42_small_bubble:
        bset    #5,OB_FLAGS(a2)
        clr.w   OB_SPRITE(a2)
        move.b  OB_P17(a2),d0
        and.b   #$0F,d0
        bne.s   .same
        bsr     bub_random_vx
.same:  move.l  #$FFFFA000,OB_VY(a2)            ; Vy = $FFFFA0 (-$60 sub)
        move.w  OB_X(a2),d2                     ; DE = X
        move.w  d2,d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X
        bsr     bub_destroy_check               ; (zapisuje tez tmp_02 = Y)
        clr.l   tmp_04(a5)                      ; tmp_04 = tmp_06 = 0
        moveq   #$0C,d0
        bsr     draw_sprite
        addq.b  #1,OB_P17(a2)
        rts

; ---------------------------------------------------------------------
; obj_20_air_bubble - duzy babel powietrza: unosi sie, Sonic go zbiera (oddech); rysuje 2 sprite'y NAD Sonikiem (rs_front)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; typ $FF po zebraniu (po 16 tickach) albo poza oknem / nad linia wody
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_20_air_bubble 02:96F8-02:9865
; Pola: P17 = licznik (okres 16 tickow), P18 = odliczanie po zebraniu ($10 -> 0). b5, mapa 0.
; Algorytm: rysowanie od wpisu tablicy g_frontmost_sprite_table_offs / 3 (gdy < $24; po rysowaniu +6): P18 = 1..7 -> 1 maly sprite $0C (x + 4),
;   inaczej 2 sprite'y $40/$42 (x, x + 8). W/H = $0A x $0C. Po zebraniu (P18 != 0): Vy = Vx = 0, --P18, przy 0 usuniecie. Inaczej: kolizja (offs 6/2)
;   i Y Sonica w (Y - 8, Y + 6]: Vy Sonica = 0, jump_countdown = 0, licznik powietrza = 0, iy_08 b2, consume_air = $20, P18 = $10, SFX $22.
;   Wznoszenie Vy = -$68 sub, co 16 tickow nowy kierunek Vx.
; ---------------------------------------------------------------------
obj_20_air_bubble:
        bset    #5,OB_FLAGS(a2)
        clr.w   OB_SPRITE(a2)
        moveq   #0,d0
        move.b  g_frontmost_sprite_table_offs(a5),d0
        cmp.b   #$24,d0
        bcc     .skipdraw                       ; tablica sprite'ow nad Sonikiem pelna (limit $24 = 12 wpisow)
        divu    #3,d0                           ; wpis = offs / 3 (offs rosnie co 6)
        addq.b  #1,d0
        move.b  d0,dl_front_ent(a5)             ; numer wpisu + 1 (model hosta)
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        clr.l   tmp_04(a5)                      ; tmp_04 = tmp_06 = 0
        move.b  OB_P18(a2),d0
        beq.s   .big
        cmp.b   #$08,d0
        bcc.s   .big
        move.w  #$0004,d0                       ; maly sprite: tmp_04 = 4
        STW_LE  d0,tmp_04(a5)
        moveq   #$0C,d0
        bra.s   .small
.big:   moveq   #$40,d0
        bsr     draw_sprite_front
        LDW_LE  tmp_04(a5),d0
        addq.w  #8,d0
        STW_LE  d0,tmp_04(a5)
        moveq   #$42,d0
.small: bsr     draw_sprite_front
        addq.b  #6,g_frontmost_sprite_table_offs(a5)
.skipdraw:
        move.b  #$0A,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        tst.b   OB_P18(a2)
        beq.s   .notcol
        clr.l   OB_VY(a2)                       ; zebrany: Vy = 0 i Vx = 0 (c = b = d = 0)
        clr.l   OB_VX(a2)
        subq.b  #1,OB_P18(a2)
        bne.s   .common
        move.b  #$FF,OB_TYPE(a2)
        bra.s   .common
.notcol:
        move.b  #$06,tmp_06(a5)                 ; hl = $0206
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .cont
        move.w  OB_Y(a2),d2                     ; DE = Y babla
        move.w  d2,d3
        subq.w  #8,d3                           ; hl = Y - 8
        cmp.w   sonic_y(a5),d3
        bcc.s   .cont                           ; Y - 8 >= Y Sonica
        move.w  d2,d3
        addq.w  #6,d3                           ; hl = Y + 6
        cmp.w   sonic_y(a5),d3
        bcs.s   .cont                           ; Y + 6 < Y Sonica
        tst.b   OB_P18(a2)
        bne.s   .cont
        clr.l   sonic_vel_y(a5)                 ; Vy Sonica = 0 (3 bajty)
        clr.b   g_sonic_jump_countdown_timer(a5)
        clr.w   g_sonic_underwater_countup_timer(a5)
        bset    #2,iy_08(a5)
        move.b  #$20,g_sonic_consume_air_bubble_countdown_timer(a5)
        move.b  #$10,OB_P18(a2)
        SFX     $22
.cont:  move.l  #$FFFF9800,OB_VY(a2)            ; Vy = $FFFF98
        move.b  OB_P17(a2),d0
        and.b   #$0F,d0
        bne.s   .common
        bsr     bub_random_vx
.common:
        move.w  OB_X(a2),d2
        bsr     bub_destroy_check
        addq.b  #1,OB_P17(a2)
        rts

; ---------------------------------------------------------------------
; obj_43_nothing_UNUSED_MAYBE - typ $43: pusta funkcja (ret)
;   Oryginal: objfunc_43_nothing_UNUSED_MAYBE 02:8F6C
; ---------------------------------------------------------------------
obj_43_nothing_UNUSED_MAYBE:
        rts

; ---------------------------------------------------------------------
; obj_44_badnik_burrobot - Burrobot (LAB2): idzie ku Sonicowi i skacze (Vy = -$0280), gdy Sonic w odleglosci (-$30, +$30] w X
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_44_badnik_burrobot 02:8F6D-02:9044 (sekwencje 02:9045-02:9058, mapy 02:9059)
; Pola: flagi b0 = w skoku, b1 = zwrocony w lewo (b7 = na ziemi, ustawia obj_motion). Bez b5 (zderza sie z mapa).
; Algorytm: W/H = $0C x $20. Kolizja (offs 2/2), wybuch (0, 8). Vy += $10 sub (24 bity); gdy >= 0 i lo >= 4: Vy = $000300. Poza skokiem:
;   Sonic w (X - $30, X + $30] -> skok (b0, Vy = $FFFD80). Vx = -$40 (Sonic z lewej, b1 = 1) albo +$40 (b1 = 0), animacja chodu. W skoku:
;   animacja skoku, po wyladowaniu (b7) b0 = 0.
; ---------------------------------------------------------------------
obj_44_badnik_burrobot:
        move.b  #$0C,OB_W(a2)
        move.b  #$20,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0202
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; d3 = $FF: brak trafienia
        clr.b   tmp_00(a5)                      ; hl = $0800: przesuniecie wybuchu (0, 8)
        move.b  #$08,tmp_01(a5)
        tst.b   d3
        bne.s   .nohit
        bsr     enemy_touched_sonic
.nohit: move.l  OB_VY(a2),d0
        add.l   #$00001000,d0                   ; Vy += $0010 sub
        bmi.s   .setvy                          ; jp m: ujemna - bez ograniczenia
        move.l  d0,d1
        swap    d1                              ; d1.b = bajt lo predkosci
        cmp.b   #$04,d1
        bcs.s   .setvy
        move.l  #$00030000,d0                   ; Vy = $000300
.setvy: move.l  d0,OB_VY(a2)
        btst    #0,OB_FLAGS(a2)
        bne     .jumping
        move.w  OB_X(a2),d3
        sub.w   #$0030,d3                       ; hl = X - $30
        cmp.w   sonic_x(a5),d3
        bcc.s   .nojump                         ; hl >= sonic_x
        move.w  OB_X(a2),d3
        add.w   #$0030,d3
        cmp.w   sonic_x(a5),d3
        bcs.s   .nojump                         ; X + $30 < sonic_x
        bset    #0,OB_FLAGS(a2)
        move.l  #$FFFD8000,OB_VY(a2)            ; Vy = $FFFD80
.nojump:
        move.w  OB_X(a2),d3
        cmp.w   sonic_x(a5),d3
        bcs.s   .toright                        ; X < sonic_x: Sonic z prawej
        move.l  #$FFFFC000,OB_VX(a2)            ; Vx = -$40
        move.w  #BUR_SEQ_WL,d1
        move.w  #BUR_MAP,d2
        bsr     do_framed_animation
        bset    #1,OB_FLAGS(a2)
        rts
.toright:
        move.l  #$00004000,OB_VX(a2)            ; Vx = +$40
        move.w  #BUR_SEQ_WR,d1
        move.w  #BUR_MAP,d2
        bsr     do_framed_animation
        bclr    #1,OB_FLAGS(a2)
        rts
.jumping:
        move.w  #BUR_SEQ_JL,d1
        btst    #1,OB_FLAGS(a2)
        bne.s   .jl
        move.w  #BUR_SEQ_JR,d1
.jl:    move.w  #BUR_MAP,d2
        bsr     do_framed_animation
        btst    #7,OB_FLAGS(a2)
        beq.s   .ret                            ; jeszcze w powietrzu
        bclr    #0,OB_FLAGS(a2)                 ; wyladowal
.ret:   rts

; ---------------------------------------------------------------------
; obj_45_LAB_float_up_platform - platforma wyplywajaca ku gorze (Vy -> -1 px), dopoki Sonic na niej stoi; wraca do punktu startu
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_45_LAB_float_up_platform 02:90C0-02:91DD (mapa 02:91DE)
; Pola: P17/P18 = X startu, P19/P20 = Y startu (Y - 1), flagi b1 = zainicjowany, b0 = Sonic stal na platformie.
; Algorytm: b5, W/H = $1E x $1C. Blok pod (X + $10, Y + $20): flagi & $3F = $1E: Vy = 0; inaczej, gdy b0: Vy -= 8 sub (24 bity), gdy bajt lo Vy
;   poza {0, $FF}: Vy = $FFFF00. Poza oknem (X: -$20/+$100, Y: -$20/+$E0) reset: X, Y startu, subpiksele i Vy = 0, b0 = 0.
;   Kolizja (offs 2/$0E): b0 = 1; Sonic stoi (lo Vy Sonica >= 0 albo |lo| < 2) -> put_sonic_on_platform (BC = $10, DE = lo:sub Vy).
; ---------------------------------------------------------------------
obj_45_LAB_float_up_platform:
        bset    #5,OB_FLAGS(a2)
        move.b  #$1E,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        move.w  #FLT_MAP,OB_SPRITE(a2)
        btst    #1,OB_FLAGS(a2)
        bne.s   .init
        move.w  OB_X(a2),d0
        STW_LE  d0,OB_P17(a2)                   ; P17/P18 = X startu
        move.w  OB_Y(a2),d0
        subq.w  #1,d0                           ; Y - 1
        move.w  d0,OB_Y(a2)
        STW_LE  d0,OB_P19(a2)                   ; P19/P20 = Y startu
        bset    #1,OB_FLAGS(a2)
.init:  moveq   #$10,d1                         ; BC = $0010
        moveq   #$20,d2                         ; DE = $0020
        bsr     obj_tile_ptr
        moveq   #0,d0
        move.b  (a0),d0                         ; e = numer bloku
        movea.l nat_flags_ptr(a5),a1
        move.b  (a1,d0.w),d0
        and.b   #$3F,d0
        cmp.b   #$1E,d0
        beq.s   .zerovy                         ; blok $1E: Vy = 0
        btst    #0,OB_FLAGS(a2)
        beq.s   .skipvy                         ; Sonic jeszcze nie stanal
        move.l  OB_VY(a2),d0
        add.l   #$FFFFF800,d0                   ; Vy -= 8 sub
        move.l  d0,d1
        swap    d1                              ; d1.b = lo
        cmp.b   #$FF,d1
        beq.s   .keepvy                         ; lo = $FF: ok
        tst.b   d1
        beq.s   .keepvy                         ; lo = 0: ok
        move.l  #$FFFF0000,d0                   ; Vy = $FFFF00
.keepvy:
        move.l  d0,OB_VY(a2)
        bra.s   .skipvy
.zerovy:
        clr.l   OB_VY(a2)
.skipvy:
        move.w  OB_X(a2),d2                     ; DE = X
        move.w  g_level_scroll_x_pix_lo(a5),d3
        sub.w   #$0020,d3
        cmp.w   d2,d3
        bcc.s   .reset                          ; kamera X - $20 >= X
        move.w  g_level_scroll_x_pix_lo(a5),d3
        add.w   #$0100,d3                       ; inc h
        cmp.w   d2,d3
        bcs.s   .reset                          ; kamera X + $100 < X
        move.w  OB_Y(a2),d2
        move.w  g_level_scroll_y_pix_lo(a5),d3
        sub.w   #$0020,d3
        cmp.w   d2,d3
        bcc.s   .reset
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$00E0,d3
        cmp.w   d2,d3
        bcc.s   .noreset                        ; kamera Y + $E0 >= Y: zostaje
.reset: LDW_LE  OB_P17(a2),d0
        move.w  d0,OB_X(a2)
        LDW_LE  OB_P19(a2),d0
        move.w  d0,OB_Y(a2)
        clr.b   OB_X+2(a2)
        clr.b   OB_Y+2(a2)
        clr.l   OB_VY(a2)
        bclr    #0,OB_FLAGS(a2)
        rts
.noreset:
        move.b  #$02,tmp_06(a5)                 ; hl = $0E02
        move.b  #$0E,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret
        bset    #0,OB_FLAGS(a2)
        move.b  sonic_vel_y_lo(a5),d0           ; ld a,(sonic_vel_y) = bajt lo Vy Sonica
        bpl.s   .put
        neg.b   d0
        cmp.b   #$02,d0
        bcc.s   .ret                            ; |lo| >= 2: leci w gore za szybko
.put:   move.l  OB_VY(a2),d2
        lsr.l   #8,d2                           ; DE = lo:sub Vy
        moveq   #$10,d1
        bsr     put_sonic_on_platform
.ret:   rts

; ---------------------------------------------------------------------
; obj_35_badnik_orbinaut - Orbinaut (LAB): wrog z 4 obracajacymi sie kulami; wolno plynie ku Sonicowi, wyrzuca kule przy Sonicu w oknie Y
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d6/a0-a1/a3, flagi
;   Oryginal: objfunc_35_badnik_orbinaut 02:AE88-02:AF97 (LUT pozycji kul 02:B031, mapy bazowe 02:B0D5 / 02:B0E7)
; Pola: P17..P20 = katy 4 kul (indeksy parzyste w LUT_orbinaut_ball_xy_positions 2 B/wpis, $FE = kula wyrzucona), P21 = licznik gotowosci
;   (0..$C8), P22 = kierunek obrotu ($01 / $FF), flagi b0 = zainicjowany. b5.
; Algorytm: pierwszy tick: katy 0 / $2A / $52 / $7C. Sonic z prawej (X < sonic_x): Vx = +$08 sub, mapa prawa, tmp_08 = $0080 (predkosc wyrzutu),
;   P22 = $FF; inaczej Vx = -$08 sub, mapa lewa, tmp_08 = $FF80, P22 = $01; w obu: orb_jettison, W/H = $1C, kolizja (offs $12/$12, wybuch $10/$10).
;   Kule: sprite $24 w (X + dx, Y + dy), kolizja punktowa (W/H = dx/dy + 6) -> damage_sonic; kat += P22 ($FF -> $A3, $A4 -> 0). Co tick & 7 != 0
;   (az do $C8) ++P21.
; ---------------------------------------------------------------------
ORB_LUT         equ     $B031                   ; 02:B031 LUT_orbinaut_ball_xy_positions (2 B na kat, kat parzysty)
ORB_MAP_L       equ     $B0D5                   ; 02:B0D5 SPRTAB_orbinaut_base_left
ORB_MAP_R       equ     $B0E7                   ; 02:B0E7 SPRTAB_orbinaut_base_right

obj_35_badnik_orbinaut:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        clr.b   OB_P17(a2)
        move.b  #$2A,OB_P18(a2)
        move.b  #$52,OB_P19(a2)
        move.b  #$7C,OB_P20(a2)
        bset    #0,OB_FLAGS(a2)
.init:  move.w  OB_X(a2),d3
        cmp.w   sonic_x(a5),d3                  ; hl - de: C gdy X < sonic_x (Sonic z prawej)
        bcs.s   .right
        move.l  #$FFFFF800,OB_VX(a2)            ; Vx = $FFFFF8
        move.w  #ORB_MAP_L,OB_SPRITE(a2)
        move.b  #$80,tmp_08(a5)                 ; tmp_08 = $FF80
        move.b  #$FF,tmp_09(a5)
        bsr     orb_jettison
        move.b  #$01,OB_P22(a2)
        bra.s   .both
.right: move.l  #$00000800,OB_VX(a2)            ; Vx = $000008
        move.w  #ORB_MAP_R,OB_SPRITE(a2)
        move.b  #$80,tmp_08(a5)                 ; tmp_08 = $0080
        clr.b   tmp_09(a5)
        bsr     orb_jettison
        move.b  #$FF,OB_P22(a2)
.both:  move.b  #$1C,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        move.b  #$12,tmp_06(a5)                 ; hl = $1212
        move.b  #$12,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; d3 = $FF: brak trafienia
        move.b  #$10,tmp_00(a5)                 ; hl = $1010: przesuniecie wybuchu
        move.b  #$10,tmp_01(a5)
        tst.b   d3
        bne.s   .nt
        bsr     enemy_touched_sonic
.nt:    move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        lea     OB_P17(a2),a3                   ; a3 = kat kuli (4 kolejne bajty)
        moveq   #4-1,d6
.ball:  move.b  (a3),d0
        cmp.b   #$FE,d0
        beq     .nocoll                         ; kula wyrzucona
        moveq   #0,d1
        move.b  d0,d1
        and.b   #$FE,d1                         ; e = kat & $FE
        lea     (ORB_LUT-$10000)(a4),a0
        adda.w  d1,a0                           ; a0 = wpis (dx, dy)
        moveq   #0,d0
        move.b  (a0),d0
        STW_LE  d0,tmp_04(a5)                   ; tmp_04 = dx
        moveq   #0,d0
        move.b  1(a0),d0
        STW_LE  d0,tmp_06(a5)                   ; tmp_06 = dy
        moveq   #$24,d0
        bsr     draw_sprite                     ; (draw_sprite zachowuje d5-d7/a3)
        moveq   #0,d1
        move.b  (a3),d1
        and.b   #$FE,d1
        lea     (ORB_LUT-$10000)(a4),a0
        adda.w  d1,a0
        move.b  (a0),d0
        addq.b  #2,d0
        move.b  d0,tmp_06(a5)                   ; offs X kolizji = dx + 2
        addq.b  #4,d0
        move.b  d0,OB_W(a2)                     ; W = dx + 6
        move.b  1(a0),d0
        addq.b  #2,d0
        move.b  d0,tmp_07(a5)                   ; offs Y = dy + 2
        addq.b  #4,d0
        move.b  d0,OB_H(a2)                     ; H = dy + 6
        bsr     check_collision_with_sonic
        bcs.s   .nocoll
        bsr     damage_sonic
.nocoll:
        move.b  (a3),d0
        cmp.b   #$FE,d0
        beq.s   .store
        add.b   OB_P22(a2),d0                   ; kat += kierunek obrotu
        cmp.b   #$FF,d0
        bne.s   .l1
        move.b  #$A3,d0
        bra.s   .store
.l1:    cmp.b   #$A4,d0
        bne.s   .store
        moveq   #0,d0
.store: move.b  d0,(a3)+
        dbf     d6,.ball
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$07,d0
        beq.s   .ret
        cmp.b   #$C8,OB_P21(a2)
        bcc.s   .ret                            ; ret nc
        addq.b  #1,OB_P21(a2)
.ret:   rts

; ---------------------------------------------------------------------
; orb_jettison - @fn_maybe_jettison_balls: gdy P21 = $C8, poziom LAB i Sonic w oknie Y (Y - $30, Y + $2C], wyrzuca kule o kacie $4A
;   Wejscie : a2 = Orbinaut, a5, tmp_08/09 = predkosc wyrzutu (slowo LE ze znakiem)
;   Wyjscie : kula o kacie $4A -> kat $FE i nowy obiekt $36 (orb_eject)
;   Niszczy : d0-d1/d3/d6/a0-a1/a3, flagi
;   Oryginal: @fn_maybe_jettison_balls 02:AF98-02:AFDA
; ---------------------------------------------------------------------
orb_jettison:
        cmp.b   #$C8,OB_P21(a2)
        bne.s   .ret
        cmp.b   #$03,g_tile_flags_index(a5)
        bne.s   .ret
        move.w  OB_Y(a2),d3
        sub.w   #$0030,d3                       ; hl = Y + $FFD0
        cmp.w   sonic_y(a5),d3
        bcc.s   .ret                            ; hl >= sonic_y: Sonic za wysoko
        move.w  OB_Y(a2),d3
        add.w   #$002C,d3
        cmp.w   sonic_y(a5),d3
        bcs.s   .ret                            ; hl < sonic_y: Sonic za nisko
        lea     OB_P17(a2),a3
        moveq   #4-1,d6
.each:  cmp.b   #$4A,(a3)
        bne.s   .next
        bsr     orb_eject
.next:  addq.l  #1,a3
        dbf     d6,.each
.ret:   rts

; ---------------------------------------------------------------------
; orb_eject - @fn_jettison_ball: kula (a3) -> $FE i nowy obiekt $36 w (X + $12, Y + $1E) z Vx = tmp_08/09
;   Wejscie : a2 = Orbinaut, a3 = bajt kata kuli, a5; tmp_08/09
;   Wyjscie : brak slotu: nic (kula i tak stracona). Inaczej slot: typ $36, subpiksele 0, Vx = tmp_08/09 rozszerzone znakiem, Vy = 0;
;             flagi, W/H, mapa i P17.. bez zmian (stare)
;   Niszczy : d0/a0-a1, flagi
;   Oryginal: @fn_jettison_ball 02:AFDB-02:B030
; ---------------------------------------------------------------------
orb_eject:
        move.b  #$FE,(a3)
        bsr     spawn_object
        bcs.s   .ret
        move.b  #$36,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        move.w  OB_X(a2),d0
        add.w   #$0012,d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)
        move.w  OB_Y(a2),d0
        add.w   #$001E,d0
        move.w  d0,OB_Y(a1)
        move.b  tmp_08(a5),OB_VX+2(a1)          ; sub
        move.b  tmp_09(a5),OB_VX+1(a1)          ; lo
        move.b  tmp_09(a5),d0
        ext.w   d0
        lsr.w   #8,d0
        move.b  d0,OB_VX(a1)                    ; hi = znak (bit 7 h ? $FF : 0)
        clr.b   OB_VX+3(a1)
        clr.l   OB_VY(a1)
.ret:   rts

; ---------------------------------------------------------------------
; obj_36_badnik_orbinaut_ejected_ball - wyrzucona kula Orbinauta: leci poziomo, rani Sonica, znika poza oknem
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; typ $FF poza oknem (X: -$10/+$110, Y: -$10/+$D0)
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_36_badnik_orbinaut_ejected_ball 02:B0F4-02:B16B
; ---------------------------------------------------------------------
obj_36_badnik_orbinaut_ejected_ball:
        bset    #5,OB_FLAGS(a2)
        clr.w   OB_SPRITE(a2)
        move.b  #$04,OB_W(a2)
        move.b  #$0A,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0602
        move.b  #$06,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: move.w  OB_X(a2),d2                     ; DE = X
        move.w  d2,d0
        STW_LE  d0,tmp_00(a5)
        move.w  g_level_scroll_x_pix_lo(a5),d3
        sub.w   #$0010,d3
        cmp.w   d2,d3
        bcc.s   .kill                           ; kamera X - $10 >= X
        move.w  g_level_scroll_x_pix_lo(a5),d3
        add.w   #$0110,d3
        cmp.w   d2,d3
        bcs.s   .kill                           ; kamera X + $110 < X
        move.w  OB_Y(a2),d2
        move.w  d2,d0
        STW_LE  d0,tmp_02(a5)
        move.w  g_level_scroll_y_pix_lo(a5),d3
        sub.w   #$0010,d3
        cmp.w   d2,d3
        bcc.s   .kill
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$00D0,d3
        cmp.w   d2,d3
        bcs.s   .kill
        clr.l   tmp_04(a5)                      ; tmp_04 = tmp_06 = 0
        moveq   #$24,d0
        bra     draw_sprite
.kill:  move.b  #$FF,OB_TYPE(a2)
        rts

; ---------------------------------------------------------------------
; lab3_fire - wystrzeliwuje kule ognia bossa (typ $0D) w pierwszym wolnym slocie (wspolne z bri3_fire; tu wlasna kopia)
;   Wejscie : d1.b = C (P19 pocisku, tu $04), tmp_00 = X, tmp_02 = Y (slowa LE, piksele), tmp_04 = Vx, tmp_06 = Vy (slowa LE ze znakiem:
;             sub, lo), a5
;   Wyjscie : brak miejsca: nic. Inaczej slot: typ $0D, X/Y = tmp_00/tmp_02 (subpiksele 0), P17 = 0, P19 = d1.b, P20..P23 = 0,
;             Vx/Vy = slowa tmp rozszerzone znakiem do 24 bitow; reszta slotu (flagi, W/H, mapa) bez zmian
;   Niszczy : d0/a0-a1 (d1 zachowane), flagi
;   Oryginal: boss_fire_fireball_pallet 02:85D1-02:8631
; ---------------------------------------------------------------------
lab3_fire:
        bsr     spawn_object                    ; C = 1 brak miejsca, inaczej a1 = slot
        bcs.s   .ret
        move.b  #$0D,OB_TYPE(a1)
        LDW_LE  tmp_00(a5),d0
        move.w  d0,OB_X(a1)
        clr.w   OB_X+2(a1)                      ; sub 0
        LDW_LE  tmp_02(a5),d0
        move.w  d0,OB_Y(a1)
        clr.w   OB_Y+2(a1)
        clr.b   OB_P17(a1)
        move.b  d1,OB_P19(a1)
        clr.b   OB_P20(a1)
        clr.b   OB_P21(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        LDW_LE  tmp_04(a5),d0
        ext.l   d0                              ; hi = znak
        lsl.l   #8,d0                           ; (sub, lo) = slowo, hi = znak
        move.l  d0,OB_VX(a1)
        LDW_LE  tmp_06(a5),d0
        ext.l   d0
        lsl.l   #8,d0
        move.l  d0,OB_VY(a1)
.ret:   rts

; ---------------------------------------------------------------------
; lab3_vclamp - ogranicza predkosc 24-bit (long hi:lo:sub:0) do +-1 px (+-$0100 jednostek 1/256 px), jak @skip_clamp_*_vel
;   Wejscie : d0.l = predkosc po przyspieszeniu
;   Wyjscie : d0.l = predkosc ograniczona: >= $00010000 -> $00010000, <= $FFFF0000 -> $FFFF0000
;   Niszczy : flagi
;   Oryginal: 02:956C-02:9582 (X), 02:95C9-02:95DF (Y)
; ---------------------------------------------------------------------
lab3_vclamp:
        cmp.l   #$00010000,d0
        blt.s   .neg
        move.l  #$00010000,d0
        rts
.neg:   cmp.l   #$FFFF0000,d0
        bgt.s   .ok
        move.l  #$FFFF0000,d0
.ok:    rts

; ---------------------------------------------------------------------
; obj_49_LAB3_boss - boss LAB3 (Robotnik w statku): wynurzanie / zanurzanie, rakiety lub kule ognia, trzy pozycje (P19)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_49_LAB3_boss 02:9267-02:9478 (tablice 02:947B / 02:9487 / 02:948D, mapa 02:9493)
; Pola: P17 = stan (0 wejscie, 1 wynurzanie do Y celu, 2 oczekiwanie i ostrzal, 3 wyjscie), P18 = licznik oczekiwania, P19 = pozycja 0..2,
;   flagi b0 = zainicjowany. b5, W/H = $20 x $1C.
; Algorytm: pierwszy tick: cel blokady kamery (X $02D0, Y $0290), iy_09 b1, grafika ARTK_BOSS3 (1 IRQ), paleta bossa, trafienia 0, muzyka $0B.
;   Stan 0: pozycja (X, Y) z tablicy wejsc wg P19. Stan 1: Vy = -$80 sub (P19 = 0) albo +$80 sub, az Y = cel (tablica celow); P18 = 0.
;   Stan 2: Vy = 0, po $64 tickach: P19 = 0 - 2 kule ognia (P19 pocisku = 4, SFX 1), P19 != 0 i < 8 trafien - rakieta $2F w (X + $0F, Y + $22).
;   Stan 3: Vy przeciwna, az Y = Y wyjscia; potem P17 = 0, ++P19 (po 3: 0). Na koncu wspolna mechanika bossa (tmp_08 = $00A2) i plomien
;   silnika (przy < 8 trafien i ruchu w gore: sprite tick & 2 w (X + $10, Y + $30)).
; ---------------------------------------------------------------------
LAB3_ENTR       equ     $947B                   ; 02:947B LUT_LAB3_boss_entrance_positions_xy (3 x (X.w, Y.w))
LAB3_TARGY      equ     $9487                   ; 02:9487 LUT_LAB3_boss_target_y_positions (3 x w)
LAB3_EXITY      equ     $948D                   ; 02:948D LUT_LAB3_boss_exit_y_positions (3 x w)
LAB3_MAP        equ     $9493                   ; 02:9493 SPRTAB_LAB3_boss
ROCK_MAP_R      equ     $9688                   ; 02:9688 SPRTAB_LAB3_boss_rocket_right
ROCK_MAP_L      equ     $9698                   ; 02:9698 SPRTAB_LAB3_boss_rocket_left
PUFF_LUT        equ     $96F5                   ; 02:96F5 LUT_LAB3_boss_rocket_puff_anim_sprites (3 B: $1C, $1E, $5E)
LAB3_PAL        equ     $731C                   ; 01:731C PAL2_boss

obj_49_LAB3_boss:
        bset    #5,OB_FLAGS(a2)
        move.b  #$20,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        bsr     move_locked_camera_towards_target
        move.w  #LAB3_MAP,OB_SPRITE(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.w  #$02D0,d3                       ; HL = cel X kamery
        move.w  #$0290,d2                       ; DE = cel Y kamery
        bsr     set_locked_camera_target
        bset    #1,iy_09(a5)                    ; load_art z wylaczonymi przerwaniami (1 IRQ)
        moveq   #ARTK_BOSS3,d0
        bsr     art_load_common
        moveq   #2,d0                           ; paleta sprite'ow
        move.w  #LAB3_PAL,d1
        bsr     palette_signal
        clr.b   g_boss_hits_taken(a5)
        MUSIC   $0B
        bset    #0,OB_FLAGS(a2)
.inited:
        moveq   #0,d4
        move.b  OB_P19(a2),d4                   ; d4 = P19 (pozycja 0..2)
        move.b  OB_P17(a2),d0
        bne.s   .not0
        move.w  d4,d0                           ; stan 0: pozycja wejscia
        lsl.w   #2,d0                           ; 4 B na wpis
        lea     (LAB3_ENTR-$10000)(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d1
        move.w  d1,OB_X(a2)                     ; X px (sub bez zmian)
        lea     2(a0),a1
        RDW_ROM a1,d1
        move.w  d1,OB_Y(a2)                     ; Y px
        addq.b  #1,OB_P17(a2)
        bra     .common
.not0:  subq.b  #1,d0
        bne.s   .not1
        tst.b   d4
        bne.s   .up1
        move.l  #$FFFF8000,OB_VY(a2)            ; P19 = 0: Vy = $FFFF80 (w gore)
        bra.s   .tgt
.up1:   move.l  #$00008000,OB_VY(a2)            ; Vy = $000080 (w dol)
.tgt:   move.w  d4,d0
        add.w   d0,d0
        lea     (LAB3_TARGY-$10000)(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d3                           ; hl = Y celu
        cmp.w   OB_Y(a2),d3
        bne     .common
        addq.b  #1,OB_P17(a2)
        clr.b   OB_P18(a2)
        bra     .common
.not1:  subq.b  #1,d0
        bne     .not2
        clr.l   OB_VY(a2)                       ; stan 2: Vy = 0
        addq.b  #1,OB_P18(a2)
        cmp.b   #$64,OB_P18(a2)
        bne     .common
        addq.b  #1,OB_P17(a2)
        move.w  OB_X(a2),d0
        add.w   #$000F,d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X + $0F
        move.w  OB_Y(a2),d0
        add.w   #$0022,d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = Y + $22
        tst.b   d4
        beq     .fire
        cmp.b   #$08,g_boss_hits_taken(a5)
        bcc     .common                         ; >= 8 trafien: bez rakiety
        bsr     spawn_object
        bcs     .common
        move.b  #$2F,OB_TYPE(a1)                ; rakieta $2F
        clr.b   OB_X+2(a1)
        LDW_LE  tmp_00(a5),d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)
        LDW_LE  tmp_02(a5),d0
        move.w  d0,OB_Y(a1)
        clr.b   OB_FLAGS(a1)
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
        bra     .common
.not2:  tst.b   d4                              ; stan 3: wyjscie
        bne.s   .dn3
        move.l  #$00008000,OB_VY(a2)            ; P19 = 0: Vy = $000080 (w dol)
        bra.s   .ex
.dn3:   move.l  #$FFFF8000,OB_VY(a2)            ; Vy = $FFFF80 (w gore)
.ex:    move.w  d4,d0
        add.w   d0,d0
        lea     (LAB3_EXITY-$10000)(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d3                           ; hl = Y wyjscia
        cmp.w   OB_Y(a2),d3
        bne.s   .common
        clr.b   OB_P17(a2)
        addq.b  #1,OB_P19(a2)
        cmp.b   #$03,OB_P19(a2)
        bcs.s   .common
        clr.b   OB_P19(a2)
.common:
        move.b  #$A2,tmp_08(a5)                 ; hl = $00A2 -> tmp_08 = $A2, tmp_09 = 0
        clr.b   tmp_09(a5)
        bsr     boss_generic_update_8hp
        cmp.b   #$08,g_boss_hits_taken(a5)
        bcc.s   .ret                            ; >= 8 trafien: bez plomienia
        btst    #7,OB_VY(a2)
        beq.s   .ret                            ; leci w dol / stoi: bez plomienia
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        move.w  #$0010,d0
        STW_LE  d0,tmp_04(a5)                   ; tmp_04 = $0010
        move.w  #$0030,d0
        STW_LE  d0,tmp_06(a5)                   ; tmp_06 = $0030
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$02,d0                         ; kafel 0 albo 2
        bra     draw_sprite
.ret:   rts
.fire:  move.w  OB_X(a2),d0                     ; P19 = 0: 2 kule ognia
        addq.w  #4,d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X + 4
        move.w  OB_Y(a2),d0
        subq.w  #6,d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = Y - 6
        clr.b   tmp_04(a5)                      ; tmp_04 = $FF00
        move.b  #$FF,tmp_05(a5)
        clr.b   tmp_06(a5)                      ; tmp_06 = $FF00
        move.b  #$FF,tmp_07(a5)
        moveq   #$04,d1                         ; C = 4
        bsr     lab3_fire
        move.w  OB_X(a2),d0
        add.w   #$0020,d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X + $20
        clr.b   tmp_04(a5)                      ; tmp_04 = $0100
        move.b  #$01,tmp_05(a5)
        moveq   #$04,d1
        bsr     lab3_fire
        SFX     1
        bra     .common

; ---------------------------------------------------------------------
; obj_2F_LAB3_boss_rocket - rakieta bossa LAB3: spada, po starcie goni Sonica (przyspieszenie +-2/4 sub, limit +-1 px), zostawia dym $2A
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; typ $FF poza oknem (X: -$10/+$100, Y: -$10/+$C0)
;   Niszczy : d0-d5/a0-a1, flagi
;   Oryginal: objfunc_2F_LAB3_boss_rocket 02:94A5-02:9687 (mapy 02:9688 / 02:9698)
; Pola: P17/P18 = faza animacji (slowo LE, suma |Vx|), flagi b0 = rocket wystartowal, b1 = zainicjowany, b2 = Sonic z prawej (rakieta w prawo).
; Algorytm: b5, W/H = 8 x $0A, kolizja (offs 4/4) -> damage_sonic. Pierwszy tick: b2 = (X + 8) < (sonic_x + $0C). Przed startem: Vy = +$40 sub,
;   mapa wg b2, start (b0), gdy sonic_y < Y. Po starcie: odciecie poza oknem; Vx += +-2 sub (wg b2), Vy += +-2/4 sub (do Sonica: cel Y = sonic_y + $10 - 8),
;   obie z limitem +-$0100; mapa wg znaku Vx (+ (suma >> 8 & 8)); co 16 tickow dym $2A za rakieta (X - 7 albo X + 15).
; ---------------------------------------------------------------------
obj_2F_LAB3_boss_rocket:
        bset    #5,OB_FLAGS(a2)
        move.b  #$08,OB_W(a2)
        move.b  #$0A,OB_H(a2)
        move.b  #$04,tmp_06(a5)                 ; hl = $0404
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: btst    #1,OB_FLAGS(a2)
        bne.s   .inited
        bset    #1,OB_FLAGS(a2)
        move.w  sonic_x(a5),d3
        add.w   #$000C,d3                       ; de = sonic_x + $0C
        move.w  OB_X(a2),d2
        addq.w  #8,d2                           ; hl = X + 8
        cmp.w   d3,d2
        bcc.s   .inited                         ; hl >= de: Sonic z lewej
        bset    #2,OB_FLAGS(a2)
.inited:
        btst    #0,OB_FLAGS(a2)
        bne     .started
        move.l  #$00004000,OB_VY(a2)            ; Vy = $000040
        move.w  #ROCK_MAP_L,d0
        btst    #2,OB_FLAGS(a2)
        beq.s   .ml
        move.w  #ROCK_MAP_R,d0
.ml:    move.w  d0,OB_SPRITE(a2)
        move.w  sonic_y(a5),d3
        cmp.w   OB_Y(a2),d3                     ; hl - de: C gdy sonic_y < Y
        bcc     .ret                            ; ret nc
        bset    #0,OB_FLAGS(a2)
.ret:   rts
.started:
        move.w  OB_X(a2),d1                     ; bc = X
        move.w  d1,d3
        sub.w   #$0010,d3                       ; hl = X - $10
        cmp.w   g_level_scroll_x_pix_lo(a5),d3
        bcs.s   .kill                           ; X - $10 < kamera X
        move.w  g_level_scroll_x_pix_lo(a5),d3
        add.w   #$0100,d3
        cmp.w   d3,d1                           ; hl = X - (kamera X + $100)
        bcc.s   .kill                           ; X >= kamera X + $100
        move.w  OB_Y(a2),d2                     ; bc = Y
        move.w  d2,d3
        sub.w   #$0010,d3
        cmp.w   g_level_scroll_y_pix_lo(a5),d3
        bcs.s   .kill
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$00C0,d3
        cmp.w   d2,d3                           ; hl = kamera Y + $C0 - Y
        bcc.s   .alive                          ; nc: w oknie
.kill:  move.b  #$FF,OB_TYPE(a2)
.alive: move.l  OB_VX(a2),d0                    ; --- predkosc X: +-2 sub (wg b2) i limit +-$0100 ---
        btst    #2,OB_FLAGS(a2)
        bne.s   .xr
        sub.l   #$00000200,d0
        bra.s   .xc
.xr:    add.l   #$00000200,d0
.xc:    bsr     lab3_vclamp
        move.l  d0,OB_VX(a2)
        move.w  sonic_y(a5),d2                  ; --- predkosc Y ---
        add.w   #$0010,d2                       ; de = sonic_y + $10
        move.w  OB_Y(a2),d3
        addq.w  #8,d3                           ; hl = Y + 8
        cmp.w   d2,d3                           ; C gdy Y + 8 < sonic_y + $10 (rakieta nad celem)
        bcs.s   .ypos
        move.l  #-$200,d1                       ; w gore: -2 sub (Vy < 0), -4 sub (Vy >= 0)
        btst    #7,OB_VY(a2)
        bne.s   .ydo
        move.l  #-$400,d1
        bra.s   .ydo
.ypos:  move.l  #$200,d1                        ; w dol: +2 sub (Vy >= 0), +4 sub (Vy < 0)
        btst    #7,OB_VY(a2)
        beq.s   .ydo
        move.l  #$400,d1
.ydo:   move.l  OB_VY(a2),d0
        add.l   d1,d0
        bsr     lab3_vclamp
        move.l  d0,OB_VY(a2)
        move.w  #ROCK_MAP_R,d4                  ; --- mapa: wg znaku Vx ---
        btst    #7,OB_VX(a2)
        beq.s   .mr
        move.w  #ROCK_MAP_L,d4
.mr:    move.l  OB_VX(a2),d0
        lsr.l   #8,d0                           ; d0.w = lo:sub (hl)
        tst.w   d0
        bpl.s   .pos
        neg.w   d0                              ; |Vx|
.pos:   LDW_LE  OB_P17(a2),d1
        add.w   d1,d0
        STW_LE  d0,OB_P17(a2)                   ; suma faz
        lsr.w   #8,d0
        and.w   #$0008,d0                       ; (h & 8)
        add.w   d4,d0
        move.w  d0,OB_SPRITE(a2)
        move.w  OB_X(a2),d0                     ; --- dym ---
        move.w  #$FFF9,d1
        btst    #7,OB_VX(a2)
        beq.s   .px
        move.w  #$000F,d1
.px:    add.w   d1,d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$0F,d0
        bne     .ret
        bsr     spawn_object
        bcs     .ret
        move.b  #$2A,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        LDW_LE  tmp_00(a5),d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)
        LDW_LE  tmp_02(a5),d0
        move.w  d0,OB_Y(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_P18(a1)
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
        rts

; ---------------------------------------------------------------------
; obj_2A_LAB3_boss_rocket_puff - dym rakiety bossa LAB3: 3 klatki po 12 tickow (kafle $1C, $1E, $5E), potem znika
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; typ $FF po 36 tickach
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_2A_LAB3_boss_rocket_puff 02:96A8-02:96F4 (LUT 02:96F5)
; Pola: P17 = licznik klatki (0..$0B), P18 = numer klatki (0..2). b5, mapa 0.
; ---------------------------------------------------------------------
obj_2A_LAB3_boss_rocket_puff:
        bset    #5,OB_FLAGS(a2)
        clr.w   OB_SPRITE(a2)
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        clr.l   tmp_04(a5)                      ; tmp_04 = tmp_06 = 0
        moveq   #0,d1
        move.b  OB_P18(a2),d1
        lea     (PUFF_LUT-$10000)(a4),a0
        move.b  (a0,d1.w),d0                    ; kafel klatki
        bsr     draw_sprite
        addq.b  #1,OB_P17(a2)
        cmp.b   #$0C,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
        addq.b  #1,OB_P18(a2)
        cmp.b   #$03,OB_P18(a2)
        bcs.s   .ret
        move.b  #$FF,OB_TYPE(a2)
.ret:   rts
