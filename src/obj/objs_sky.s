; =====================================================================
; objs_sky.s - strefa SKY (Sky Base): chmury $30, smiglo $31, Bomb $32, armata $33 i jej pocisk $34, obrotowe dzialo $37, platforma
;              $38, sciana kolcow $39, stale dzialo $3A, boss SKY3 $4A (+ zappery pionowe $46 i kula elektryczna $47) - E7
;
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA prediet.asm; tylko odnosniki): objfunc_30_moving_cloud 02:A9C7,
; objfunc_31_SKY2_propeller 02:AA6A, objfunc_32_badnik_bomb 02:AB21 (+ init_fireball_object 02:AC96), objfunc_33_SKY2_cannon 02:AD6C,
; objfunc_34_SKY2_cannon_shell 02:AE35, objfunc_37_SKY2_turning_gun 02:B16C, objfunc_38_SKY_platform_right 02:B297,
; objfunc_39_SKY2_spike_wall_right 02:B398, objfunc_3A_SKY_fixed_gun 02:B46D, shoot_straight_fireball 02:B5C2,
; objfunc_4A_SKY3_boss 02:B634 (+ @fn_update_damage 02:B7E6, @fn_update_main_anim 02:B99F), objfunc_46_SKY3_vertical_zappers 02:BB84,
; objfunc_47_SKY3_electric_ball 02:BCDF.
; $35/$36 (Orbinaut) pisze E5 w objs_lab.s, $3B (platforma w Y) jest w objs_bri.s (E3).
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Rejestry Z80: A = d0.b, BC = d1.w,
; DE = d2.w, HL = d3.w (jak w common.s). Pola prywatne SMS +17..+23 = OB_P17..OB_P23 pod nieparzystymi adresami natywnymi:
; slowa LE bajtami (LDW_LEB / STW_LEB), nigdy move.w. Pozycje i predkosci 24-bit = long wyrownany do lewej (hi:lo:sub:0),
; np. Vx = sub $80, lo $01 = $00018000. tmp_00..tmp_07 = pary bajtow LE pod parzystymi adresami (makro TMPW zapisuje stala).
; Dane banku 2 (adresy SMS >= $8000) czytane przez lea (ADRES-$10000)(a4,...) albo (a4,dn.w) ze slowem ze znakiem (pelna-gra.md 1.4).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_30_moving_cloud
        xdef    obj_31_SKY2_propeller
        xdef    obj_32_badnik_bomb
        xdef    obj_33_SKY2_cannon
        xdef    obj_34_SKY2_cannon_shell
        xdef    obj_37_SKY2_turning_gun
        xdef    obj_38_SKY_platform_right
        xdef    obj_39_SKY2_spike_wall_right
        xdef    obj_3A_SKY_fixed_gun
        xdef    obj_46_SKY3_vertical_zappers
        xdef    obj_47_SKY3_electric_ball
        xdef    obj_4A_SKY3_boss
        xref    check_collision_with_sonic      ; common.s
        xref    do_framed_animation             ; common.s
        xref    spawn_object                    ; common.s
        xref    put_sonic_on_platform           ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    random_A                        ; irq.s
        xref    obj_tile_ptr                    ; motion.s
        xref    draw_sprite                     ; dispatch.s
        xref    draw_sprite_string_front        ; dispatch.s
        xref    set_locked_camera_target        ; boss.s
        xref    move_locked_camera_towards_target ; boss.s
        xref    art_load_common                 ; boss.s
        xref    snd_event                       ; snd.s (makra SFX / MUSIC)

; --- dane w ROM-ie (adresy SMS, bank 2) ---
CLOUD_MAP       equ     $AA63                   ; 02:AA63 SPRTAB_moving_cloud
PROP_PTRTAB     equ     $AB01                   ; 02:AB01 PTRTAB_SKY2_propeller_sprites_xyn (4 wskazniki)
BOMB_ANIM_LW    equ     $ACF1                   ; 02:ACF1 LUT_badnik_bomb_anim_left_walking
BOMB_ANIM_LS    equ     $ACF6                   ; 02:ACF6 left_standing
BOMB_ANIM_RW    equ     $ACF9                   ; 02:ACF9 right_walking
BOMB_ANIM_RS    equ     $ACFE                   ; 02:ACFE right_standing
BOMB_ANIM_FL    equ     $AD01                   ; 02:AD01 exploding_flashing
BOMB_MAP        equ     $AD0B                   ; 02:AD0B SPRTAB_badnik_bomb_normal (klatki po 18 B)
BOMB_MAP_EXPL   equ     $AD53                   ; 02:AD53 SPRTAB_badnik_bomb_exploding
PUFF_ANIM       equ     $ADFD                   ; 02:ADFD LUT_SKY2_cannon_shot_puff
PUFF_MAP        equ     $AE04                   ; 02:AE04 SPRTAB_SKY2_cannon_shot_puff
SHELL_MAP       equ     $AE81                   ; 02:AE81 SPRTAB_SKY2_cannon_shell
TGUN_INFO       equ     $B227                   ; 02:B227 LUT_SKY2_turning_gun_sprite_info (8 B na kierunek)
TGUN_DIRS       equ     $B267                   ; 02:B267 LUT_SKY2_turning_gun_bullet_directions (6 B na kierunek)
PLAT_MAP        equ     $B37B                   ; 02:B37B SPRTAB_SKY_platform
PLAT_PROP       equ     $B388                   ; 02:B388 LUT_SKY_platform_right_propeller_sprites (4 B na klatke)
SPIKE_MAP       equ     $B45B                   ; 02:B45B SPRTAB_SKY2_spike_wall_right
FGUN_DIRS       equ     $B4E6                   ; 02:B4E6 LUT_SKY_fixed_gun_dir_setup (10 B na kierunek)
ROBO_ANIM       equ     $BA1C                   ; 02:BA1C LUT_robotnik_main_anim (4 B: dx, dy, mapa)
ROBO_RUN        equ     $BA28                   ; 02:BA28 LUT_robotnik_running_anim
BTN_UP          equ     $BA31                   ; 02:BA31 SKY3_boss_spritespec_button_up (8 B tmp + 2 kafle)
BTN_DOWN        equ     $BA3B                   ; 02:BA3B SKY3_boss_spritespec_button_pressed
CRACK_TAB       equ     $BA45                   ; 02:BA45 LUT_SKY3_boss_glass_crack_tile_anim (15 x 12 B)
ROBO_IDLE       equ     $BAF9                   ; 02:BAF9 SPRTAB_robotnik_idling
ROBO_JUMP       equ     $BB1D                   ; 02:BB1D SPRTAB_SKY3_boss_jumping
ROBO_TELE       equ     $BB77                   ; 02:BB77 SPRTAB_SKY3_boss_teleporting
VZAP_TILES      equ     $BCC7                   ; 02:BCC7 LUT_SKY3_vertical_zapper_vzap_sprites
TRACK_TILES     equ     $BCDD                   ; 02:BCDD LUT_SKY3_vertical_zapper_track_ball_sprites
BALL_ANIM       equ     $BDC7                   ; 02:BDC7 LUT_SKY3_electric_ball_anim
BALL_MAP        equ     $BDCE                   ; 02:BDCE SPRTAB_SKY3_electric_ball
SKY3_FLAGS      equ     $3F28                   ; 00:3F28 LVTILEFLAGS_SKY_3 (czytane wprost z ROM-u jak w oryginale, 02:B8CD)

; TMPW tmp_n,wartosc - zapis slowa Z80 (LE) do pary bajtow tmp_n (adres parzysty): ld hl,wartosc / ld (tmp_n),hl
TMPW    macro
        move.w  #(((\2)&$FF)<<8)|(((\2)>>8)&$FF),\1(a5)
        endm

        section code,code

; ---------------------------------------------------------------------
; obj_30_moving_cloud - chmura SKY2: rysowana w "przednich" wpisach tablicy sprite'ow (nad Sonikiem), dryfuje w lewo
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; OB_SPRITE = 0, Vx = -3 px; g_frontmost_sprite_table_offs += $0C po kazdej narysowanej chmurze
;             (maks. 3: dopoki < $24); drawable w rs_front (draw_sprite_string_front); za lewa krawedzia (x < kamera_x - 32):
;             x = kamera_x + $1B4 + 2 * random_A (RNG!)
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_30_moving_cloud 02:A9C7-02:AA62 (mapa 02:AA63)
; Algorytm: b5. Gdy offs < $24: Y ekranowe = (Y24 + kolysanie24) >> 8 - kamera_y (suma 24-bitowa: piksele.w:sub.b), X ekranowe =
;   X - kamera_x; mapa $AA63 jako sprite'y NAD Sonikiem. (Oryginal zapisuje je od wpisu offs tablicy, a potem przywraca wskaznik
;   i licznik; rdzen tylko dopisuje do rs_front, a numer wpisu podaje modelowi hosta przez dl_front_ent, jak E5.)
; ---------------------------------------------------------------------
obj_30_moving_cloud:
        bset    #5,OB_FLAGS(a2)
        move.b  g_frontmost_sprite_table_offs(a5),d0
        cmp.b   #$24,d0
        bcc.s   .skip                           ; @skip_drawing_cloud
        move.l  OB_Y(a2),d0
        lsr.l   #8,d0                           ; Y 24-bit (piksele << 8 | sub)
        moveq   #0,d1
        move.w  g_y_oscillate_pix(a5),d1
        lsl.l   #8,d1
        move.b  g_y_oscillate_sub(a5),d1
        add.l   d1,d0                           ; add hl,de / adc a,c
        lsr.l   #8,d0                           ; l = h, h = a: piksele
        move.w  d0,d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; de = Y ekranowe
        move.w  OB_X(a2),d3
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; hl = X ekranowe
        move.w  #CLOUD_MAP,d1                   ; bc = mapa
        moveq   #0,d0                           ; numer wpisu tablicy SMS + 1 = offs / 3 + 1 (3 B na wpis); tylko model sprite'ow hosta
        move.b  g_frontmost_sprite_table_offs(a5),d0
        divu    #3,d0
        addq.b  #1,d0
        move.b  d0,dl_front_ent(a5)
        bsr     draw_sprite_string_front
        add.b   #$0C,g_frontmost_sprite_table_offs(a5)
.skip:  move.w  g_level_scroll_x_pix_lo(a5),d0
        sub.w   #$20,d0                         ; de = kamera_x - 32 ($FFE0)
        move.w  OB_X(a2),d1
        cmp.w   d0,d1                           ; x - de: C gdy x < kamera_x - 32
        bcc.s   .keep
        bsr     random_A                        ; d0.b = A
        and.w   #$00FF,d0
        add.w   d0,d0                           ; bc = 2 * A (9 bitow: rl b)
        add.w   g_level_scroll_x_pix_lo(a5),d0
        add.w   #$01B4,d0
        move.w  d0,OB_X(a2)
.keep:  move.l  #$FFFD0000,OB_VX(a2)            ; (ix+7..9) = $00, $FD, $FF: -3 px
        clr.w   OB_SPRITE(a2)
        rts

; ---------------------------------------------------------------------
; obj_31_SKY2_propeller - smiglo SKY2 (kolizja 5 x $14), 4 klatki x 2 sprite'y
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_00/02 = X/Y, tmp_04/06 = ostatni sprite (potem tmp_06 = $0202), OB_SPRITE = 0, P17 += 2 (0..6)
;   Niszczy : d0-d5/a0-a1/a3, flagi
;   Oryginal: objfunc_31_SKY2_propeller 02:AA6A-02:AB00 (dane 02:AB01-02:AB20)
; Algorytm: b5, W/H = $05 x $14. Pierwszy tick: X += 15, Y -= 6 (b0). tmp_00/02 = X/Y; wskaznik klatki z PTRTAB[P17]; 2 x (dx, dy, kafel):
;   kafel >= $80 pomija; draw_sprite. Kolizja (offs 2/2) -> damage_sonic. P17 += 2, od 8: 0.
; ---------------------------------------------------------------------
obj_31_SKY2_propeller:
        bset    #5,OB_FLAGS(a2)
        move.b  #$05,OB_W(a2)
        move.b  #$14,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        add.w   #$000F,OB_X(a2)
        sub.w   #$0006,OB_Y(a2)                 ; de = $FFFA
        bset    #0,OB_FLAGS(a2)
.init:  move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        lea     (PROP_PTRTAB-$10000)(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d1                           ; adres klatki (slowo LE)
        lea     (a4,d1.w),a3                    ; a3 = klatka w obrazie ROM (adres SMS >= $8000: slowo ze znakiem)
        moveq   #2-1,d5
.spr:   moveq   #0,d0
        move.b  (a3)+,d0
        STW_LE  d0,tmp_04(a5)                   ; dx (h = 0)
        move.b  (a3)+,d0
        STW_LE  d0,tmp_06(a5)                   ; dy (h = 0)
        move.b  (a3)+,d0                        ; kafel
        bmi.s   .nospr                          ; and a / jp m
        bsr     draw_sprite                     ; niszczy d0-d4/a0-a1 (a3, d5 zachowane)
.nospr: dbf     d5,.spr
        move.w  #$0202,tmp_06(a5)               ; hl = $0202
        bsr     check_collision_with_sonic
        bcs.s   .nodmg
        bsr     damage_sonic
.nodmg: clr.w   OB_SPRITE(a2)
        move.b  OB_P17(a2),d0
        addq.b  #2,d0
        move.b  d0,OB_P17(a2)
        cmp.b   #$08,d0
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; sky_init_fireball - init_fireball_object: kula ognia $0D w slocie a1 wzgledem rodzica a2 (Bomb)
;   Wejscie : a1 = nowy slot, a2 = rodzic, d2.w = DE (dx), d1.w = BC (dy), tmp_04/tmp_06 = predkosci (slowa LE, piksele)
;   Wyjscie : slot: typ $0D, X/Y = rodzic + (dx, dy) (subpiksele 0), P17 = 0, P19 = $24, P20..P23 = 0, Vx/Vy = tmp_04/06 pikseli
;             (sub = 0); inne pola slotu nietkniete (flagi, mapa, P18)
;   Niszczy : d0/d3, flagi
;   Oryginal: init_fireball_object 02:AC96-02:ACF0
; ---------------------------------------------------------------------
sky_init_fireball:
        move.w  OB_X(a2),d3
        add.w   d2,d3                           ; de = X rodzica + DE
        move.w  OB_Y(a2),d0
        add.w   d1,d0                           ; bc = Y rodzica + BC
        move.b  #$0D,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        move.w  d3,OB_X(a1)
        clr.b   OB_Y+2(a1)
        move.w  d0,OB_Y(a1)
        clr.b   OB_P17(a1)
        move.b  #$24,OB_P19(a1)
        clr.b   OB_P20(a1)
        clr.b   OB_P21(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        LDW_LE  tmp_04(a5),d0
        swap    d0
        clr.w   d0                              ; Vx = (tmp_04 << 16): hi, lo = slowo, sub = 0
        move.l  d0,OB_VX(a1)
        LDW_LE  tmp_06(a5),d0
        swap    d0
        clr.w   d0
        move.l  d0,OB_VY(a1)
        rts

; ---------------------------------------------------------------------
; obj_32_badnik_bomb - Bomb: chodzi, gdy Sonic blisko - zapala sie i rozpryskuje 4 kule ognia
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; P17 = faza (0..$45, +1 co 64 ticki); Vy = +$80 sub (grawitacja) poza wybuchem; tmp_04/06 = ostatnia kula;
;             po wybuchu typ $FF + SFX $1B. tmp_06/07 = $02/$02 (kolizja)
;   Niszczy : d0-d5/a0-a1/a3, flagi
;   Oryginal: objfunc_32_badnik_bomb 02:AB21-02:AC95 (dane 02:ACF1-02:AD6B)
; Algorytm: W/H = $0C x $10. P17 < $64 i Sonic w x in [X - 56, X + 44) -> P17 = $64. P17 < $1E: Vx = -8 sub, chodzenie w lewo;
;   $64..: Vx = 0; < $66 miganie, >= $66 mapa wybuchu, = $67: 4 kule (spawn_object, kazda z wlasnym tmp_04/06 i przesunieciem), obiekt znika;
;   $1E..$22: stoi w lewo; $23..$40: idzie w prawo (Vx = +8 sub); $41..: stoi w prawo. Potem (nie przy wybuchu): Vy = $80 sub.
;   Kolizja (offs 2/2) -> damage_sonic. Co 64 ticki (licznik & $3F = 0): P17 + 1, przy $46: 0.
; ---------------------------------------------------------------------
obj_32_badnik_bomb:
        move.b  #$0C,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.b  OB_P17(a2),d0
        cmp.b   #$64,d0
        bcc.s   .go
        move.w  OB_X(a2),d1
        sub.w   #56,d1                          ; de = X - 56 ($FFC8)
        move.w  sonic_x(a5),d2
        cmp.w   d1,d2                           ; sonic_x - de: C gdy sonic_x < X - 56
        bcs.s   .go
        move.w  OB_X(a2),d1
        add.w   #$002C,d1
        cmp.w   d1,d2                           ; bez pozyczki (sonic_x >= X + 44): poza zasiegiem
        bcc.s   .go
        move.b  #$64,OB_P17(a2)
.go:    move.b  OB_P17(a2),d0
        cmp.b   #$1E,d0
        bcc.s   .notlw
        move.l  #$FFFFF800,OB_VX(a2)            ; (ix+7..9) = $F8, $FF, $FF
        move.w  #BOMB_ANIM_LW,d1
        bra     .anim
.notlw: cmp.b   #$64,d0
        bcs.s   .noexp
        clr.l   OB_VX(a2)
        cmp.b   #$66,d0
        bcc.s   .final
        move.w  #BOMB_ANIM_FL,d1
        bra     .anim
.final: move.w  #BOMB_MAP_EXPL,OB_SPRITE(a2)
        cmp.b   #$67,d0
        bne     .grav
        lea     .fbtab(pc),a3                   ; 4 x (vx, vy, dx, dy) bajty ze znakiem
        moveq   #4-1,d5
.fb:    move.b  (a3)+,d0
        ext.w   d0
        STW_LE  d0,tmp_04(a5)                   ; tmp_04 = predkosc X kuli (piksele)
        move.b  (a3)+,d0
        ext.w   d0
        STW_LE  d0,tmp_06(a5)                   ; tmp_06 = predkosc Y
        moveq   #0,d2
        move.b  (a3)+,d2                        ; DE = dx (0 / 8)
        moveq   #0,d1
        move.b  (a3)+,d1                        ; BC = dy
        bsr     spawn_object                    ; d0/a0/a1 niszczone; brak miejsca: C = 1
        bcs     .nograv                         ; jp c, @finish_without_gravity
        bsr     sky_init_fireball
        dbf     d5,.fb
        move.b  #$FF,OB_TYPE(a2)
        SFX     $1B
        bra.s   .nograv
.noexp: cmp.b   #$23,d0
        bcc.s   .right
        clr.l   OB_VX(a2)
        move.w  #BOMB_ANIM_LS,d1
        bra.s   .anim
.right: cmp.b   #$41,d0
        bcc.s   .rstand
        move.l  #$00000800,OB_VX(a2)            ; (ix+7..9) = $08, $00, $00
        move.w  #BOMB_ANIM_RW,d1
        bra.s   .anim
.rstand:
        clr.l   OB_VX(a2)
        move.w  #BOMB_ANIM_RS,d1
.anim:  move.w  #BOMB_MAP,d2
        bsr     do_framed_animation             ; niszczy d0-d4/a0
.grav:  move.l  #$00008000,OB_VY(a2)            ; (ix+10..12) = $80, $00, $00
.nograv:
        move.w  #$0202,tmp_06(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nodmg
        bsr     damage_sonic
.nodmg: move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$3F,d0
        bne.s   .ret
        addq.b  #1,OB_P17(a2)
        cmp.b   #$46,OB_P17(a2)
        bne.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts
.fbtab: dc.b    -2,-4,0,0, 3,-4,8,0, -2,-2,0,8, 3,-2,8,8
        even

; ---------------------------------------------------------------------
; obj_33_SKY2_cannon - armata SKY2: co $100 tickow (faza random_A) wystrzeliwuje pocisk $34 z kloem dymu
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; P17 = licznik (+1 co tick), P18 = pozostale ticki dymu ($18 po strzale), P22/P23 = animacja dymu
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_33_SKY2_cannon 02:AD6C-02:ADFC (dane 02:ADFD-02:AE34)
; Algorytm: b5. Pierwszy tick: X -= 4, P17 = random_A (b0). P17 = $64: spawn_object -> pocisk $34 (X + 4, Y + $10, subpiksele 0),
;   SFX $1C, P18 = $18, P22 = P23 = 0. P18 != 0: animacja dymu (mapy $AE04), P18 - 1; inaczej mapa 0. P17 + 1.
; ---------------------------------------------------------------------
obj_33_SKY2_cannon:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        sub.w   #$0004,OB_X(a2)
        bsr     random_A
        move.b  d0,OB_P17(a2)
        bset    #0,OB_FLAGS(a2)
.init:  cmp.b   #$64,OB_P17(a2)
        bne.s   .noshot
        bsr     spawn_object                    ; a1 = slot, C = 1 brak
        bcs.s   .noshot
        move.w  OB_X(a2),d1
        move.w  OB_Y(a2),d2
        move.b  #$34,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        addq.w  #4,d1
        move.w  d1,OB_X(a1)                     ; X + 4
        clr.b   OB_Y+2(a1)
        add.w   #$0010,d2
        move.w  d2,OB_Y(a1)                     ; Y + $10
        SFX     $1C
        move.b  #$18,OB_P18(a2)
        clr.b   OB_P22(a2)
        clr.b   OB_P23(a2)
.noshot:
        move.b  OB_P18(a2),d0
        beq.s   .nopuff
        move.w  #PUFF_ANIM,d1
        move.w  #PUFF_MAP,d2
        bsr     do_framed_animation
        subq.b  #1,OB_P18(a2)
        addq.b  #1,OB_P17(a2)
        rts
.nopuff:
        clr.w   OB_SPRITE(a2)
        addq.b  #1,OB_P17(a2)
        rts

; ---------------------------------------------------------------------
; obj_34_SKY2_cannon_shell - pocisk armaty: leci w prawo 2,5 px/tick, rani Sonica, znika za prawa krawedzia ekranu
;   Wejscie : a2 = rekord (slot z $33), a5, a4
;   Wyjscie : a2 bez zmian; typ $FF gdy X > kamera_x + $110; Vx = +$0280 sub, Vy = 0; OB_SPRITE = $AE81
;   Niszczy : d0-d2, flagi
;   Oryginal: objfunc_34_SKY2_cannon_shell 02:AE35-02:AE80 (mapa 02:AE81)
; ---------------------------------------------------------------------
obj_34_SKY2_cannon_shell:
        bset    #5,OB_FLAGS(a2)
        move.b  #$0C,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   #$0110,d0
        cmp.w   OB_X(a2),d0                     ; hl - X: C gdy kamera_x + $110 < X
        bcc.s   .nodel
        move.b  #$FF,OB_TYPE(a2)
.nodel: move.w  #$0202,tmp_06(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nodmg
        bsr     damage_sonic
.nodmg: move.l  #$00028000,OB_VX(a2)            ; (ix+7..9) = $80, $02, $00
        clr.l   OB_VY(a2)
        move.w  #SHELL_MAP,OB_SPRITE(a2)
        rts

; ---------------------------------------------------------------------
; sky_fireball - shoot_straight_fireball: kula ognia $0D lecaca wg tmp_04 / tmp_06 (predkosci w 1/256 px, slowa LE ze znakiem)
;   Wejscie : a2 = strzelec, d2.w = DE (dx), d1.w = BC (dy), tmp_04/tmp_06 = Vx/Vy; a5
;   Wyjscie : C = 1 brak slotu (nic nie zrobione); inaczej slot: typ $0D, X/Y = strzelec + (dx, dy), subpiksele 0, P17 = P19..P23 = 0,
;             Vx/Vy = slowa rozszerzone znakiem do 24 bitow (hi:lo:sub), SFX 1
;   Niszczy : d0/d3-d4/a0-a1, flagi (d1, d2 zachowane)
;   Oryginal: shoot_straight_fireball 02:B5C2-02:B633
; ---------------------------------------------------------------------
sky_fireball:
        bsr     spawn_object                    ; a1 = slot
        bcs.s   .ret                            ; ret c
        move.w  OB_X(a2),d3
        add.w   d2,d3
        move.w  OB_Y(a2),d4
        add.w   d1,d4
        move.b  #$0D,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        move.w  d3,OB_X(a1)
        clr.b   OB_Y+2(a1)
        move.w  d4,OB_Y(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_P19(a1)
        clr.b   OB_P20(a1)
        clr.b   OB_P21(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        LDW_LE  tmp_04(a5),d3
        ext.l   d3
        lsl.l   #8,d3                           ; (ix+7..9) = l, h, znak
        move.l  d3,OB_VX(a1)
        LDW_LE  tmp_06(a5),d3
        ext.l   d3
        lsl.l   #8,d3
        move.l  d3,OB_VY(a1)
        SFX     $01
        CLRC
.ret:   rts

; ---------------------------------------------------------------------
; obj_37_SKY2_turning_gun - obrotowe dzialo: 8 kierunkow (start random_A & 7), obrot co 64 ticki, co $1A ticki strzal kula
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; OB_SPRITE = 0; P17 = kierunek (0..7), P18 = licznik strzalu; tmp_00/02 = X/Y, tmp_04/06 = ostatni sprite
;             albo (przy strzale) predkosc kuli
;   Niszczy : d0-d5/a0-a1/a3, flagi
;   Oryginal: objfunc_37_SKY2_turning_gun 02:B16C-02:B226 (dane 02:B227-02:B296)
; Algorytm: b5; b0: P17 = random_A & 7. Rysuje 2 sprite'y z LUT (dx, dy ze znakiem, kafel; $FF pomija; 4 B na sprite, 8 B na kierunek).
;   Licznik & $3F = 0: P17 = (P17 + 1) & 7. P18 + 1; przy $1A: P18 = 0 i shoot_straight_fireball wg LUT (6 B na kierunek: Vx, Vy
;   (slowa LE), dx, dy (bajty ze znakiem)).
; ---------------------------------------------------------------------
obj_37_SKY2_turning_gun:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        bsr     random_A
        and.b   #$07,d0
        move.b  d0,OB_P17(a2)
        bset    #0,OB_FLAGS(a2)
.init:  clr.w   OB_SPRITE(a2)
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        lsl.w   #3,d0                           ; * 8 B
        lea     (TGUN_INFO-$10000)(a4),a3
        adda.w  d0,a3
        moveq   #2-1,d5
.spr:   move.b  (a3)+,d0                        ; dx (bajt ze znakiem -> slowo)
        ext.w   d0
        STW_LE  d0,tmp_04(a5)
        move.b  (a3)+,d0                        ; dy
        ext.w   d0
        STW_LE  d0,tmp_06(a5)
        move.b  (a3)+,d0                        ; kafel
        addq.l  #1,a3                           ; bajt dopelnienia (inc hl x2)
        cmp.b   #$FF,d0
        beq.s   .skip
        bsr     draw_sprite                     ; a3, d5 zachowane
.skip:  dbf     d5,.spr
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$3F,d0
        bne.s   .noturn
        move.b  OB_P17(a2),d0
        addq.b  #1,d0
        and.b   #$07,d0
        move.b  d0,OB_P17(a2)
.noturn:
        addq.b  #1,OB_P18(a2)
        cmp.b   #$1A,OB_P18(a2)
        bne.s   .ret
        clr.b   OB_P18(a2)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        move.w  d0,d1
        add.w   d1,d1                           ; e = 2a
        add.w   d0,d0
        add.w   d0,d0                           ; a = 4a
        add.w   d0,d1                           ; d1 = 6a (offset wpisu)
        lea     (TGUN_DIRS-$10000)(a4),a0
        adda.w  d1,a0
        move.b  (a0)+,tmp_04(a5)                ; Vx (slowo LE przepisane bajtami)
        move.b  (a0)+,tmp_05(a5)
        move.b  (a0)+,tmp_06(a5)                ; Vy
        move.b  (a0)+,tmp_07(a5)
        move.b  (a0)+,d2                        ; DE = dx ze znakiem
        ext.w   d2
        move.b  (a0),d1                         ; BC = dy ze znakiem
        ext.w   d1
        bra     sky_fireball
.ret:   rts

; ---------------------------------------------------------------------
; obj_38_SKY_platform_right - platforma SKY (SKY1, SKY2): kolysze sie w Y razem z kamera, wiezie Sonica w prawo
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; Y = baza (P18..P20) + g_y_oscillate (24 bity); gdy Sonic stoi (Vy >= 0, kolizja offs 2/$0A, W/H $1E x $10):
;             kamera Sonica y0/y1 cel = $30, Sonic postawiony na platformie, platforma i Sonic + 0,5 px w prawo; OB_SPRITE = $B37B;
;             2 sprite'y smigla (draw_sprite; tmp_04 = $FFF8); P17 += 4 (0..$0C)
;   Niszczy : d0-d5/a0-a1/a3, flagi
;   Oryginal: objfunc_38_SKY_platform_right 02:B297-02:B37A (dane 02:B37B-02:B397)
; ---------------------------------------------------------------------
obj_38_SKY_platform_right:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        move.b  OB_Y+2(a2),OB_P18(a2)           ; baza Y (sub, lo, hi)
        move.b  OB_Y+1(a2),OB_P19(a2)
        move.b  OB_Y(a2),OB_P20(a2)
        bset    #0,OB_FLAGS(a2)
.init:  moveq   #0,d0
        move.b  OB_P20(a2),d0
        lsl.w   #8,d0
        move.b  OB_P19(a2),d0
        lsl.l   #8,d0
        move.b  OB_P18(a2),d0                   ; baza 24-bit (piksele << 8 | sub)
        moveq   #0,d1
        move.w  g_y_oscillate_pix(a5),d1
        lsl.l   #8,d1
        move.b  g_y_oscillate_sub(a5),d1
        add.l   d1,d0                           ; add hl,de / adc a,c
        move.b  d0,OB_Y+2(a2)
        lsr.l   #8,d0
        move.b  d0,OB_Y+1(a2)
        lsr.l   #8,d0
        move.b  d0,OB_Y(a2)
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .nopl                           ; jp m: Sonic leci w gore
        move.b  #$1E,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0A02
        move.b  #$0A,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nopl
        move.w  #$0030,g_camera_sonic_bounds_y0_target(a5)
        move.w  #$0030,g_camera_sonic_bounds_y1_target(a5)
        moveq   #$10,d1                         ; bc = $0010
        moveq   #0,d2                           ; de = 0
        bsr     put_sonic_on_platform
        add.l   #$00008000,OB_X(a2)             ; + $80 sub (24-bit)
        add.l   #$00008000,sonic_x(a5)
.nopl:  move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        TMPW    tmp_04,$FFF8
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        lea     (PLAT_PROP-$10000)(a4),a3
        adda.w  d0,a3
        moveq   #2-1,d5
.spr:   moveq   #0,d0
        move.b  (a3)+,d0                        ; dy (h = 0)
        STW_LE  d0,tmp_06(a5)
        move.b  (a3)+,d0                        ; kafel
        cmp.b   #$FF,d0
        beq.s   .skip
        bsr     draw_sprite
.skip:  dbf     d5,.spr
        move.w  #PLAT_MAP,OB_SPRITE(a2)
        move.b  OB_P17(a2),d0
        addq.b  #4,d0
        move.b  d0,OB_P17(a2)
        cmp.b   #$10,d0
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_39_SKY2_spike_wall_right - sciana kolcow SKY2: rani, rusza w prawo (0,5 px), gdy Sonic w jej pasie Y; wraca na start nad kamera
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; P17/P18 = start X (LE); OB_SPRITE = $B45B; W/H = $0C x $2E; Vx = 0 albo +$0080 sub; 2 sprite'y ($16, $18)
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_39_SKY2_spike_wall_right 02:B398-02:B45A (mapa 02:B45B)
; Algorytm: kolizja (offs 2/2) -> damage_sonic. Sprite'y w (X + 0,5 px zaokraglone, Y) z dy = -16, kolumny 0 i 8. Vx = 0; X >= $580: koniec.
;   Y + $40 < kamera_y: X = start. Sonic w pasie Y in [Y - $20, Y + $2C): Vx = $80 sub.
; ---------------------------------------------------------------------
obj_39_SKY2_spike_wall_right:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        move.w  OB_X(a2),d0
        STW_LEB d0,OB_P17,a2
        bset    #0,OB_FLAGS(a2)
.init:  move.b  #$0C,OB_W(a2)
        move.b  #$2E,OB_H(a2)
        move.w  #SPIKE_MAP,OB_SPRITE(a2)
        move.w  #$0202,tmp_06(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nodmg
        bsr     damage_sonic
.nodmg: move.l  OB_X(a2),d0
        add.l   #$00008000,d0                   ; + $0080 (sub), przeniesienie do pikseli
        swap    d0                              ; l = h, h = a: piksele
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        clr.w   tmp_04(a5)
        TMPW    tmp_06,$FFF0
        moveq   #$16,d0
        bsr     draw_sprite
        TMPW    tmp_04,$0008
        moveq   #$18,d0
        bsr     draw_sprite
        clr.l   OB_VX(a2)                       ; (ix+7..9) = 0
        move.w  OB_X(a2),d1
        cmp.w   #$0580,d1
        bcc.s   .ret                            ; X >= $580: ret nc
        move.w  OB_Y(a2),d2                     ; bc
        move.w  d2,d1
        add.w   #$0040,d1
        cmp.w   g_level_scroll_y_pix_lo(a5),d1  ; hl - kamera_y: C gdy nad kamera
        bcc.s   .nor
        LDW_LEB OB_P17,a2,d0
        move.w  d0,OB_X(a2)
.nor:   move.w  sonic_y(a5),d3                  ; de
        move.w  d2,d1
        sub.w   #$0020,d1                       ; hl = Y - $20
        cmp.w   d3,d1
        bcc.s   .ret                            ; bez pozyczki: Sonic nad pasem
        move.w  d2,d1
        add.w   #$002C,d1
        cmp.w   d3,d1
        bcs.s   .ret                            ; ret c: Sonic pod pasem
        move.l  #$00008000,OB_VX(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_3A_SKY_fixed_gun - stale dzialo SKY1: kierunek z bloku pod nim ($3C-$3F), strzela, gdy Sonic jest na linii
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; P17 = kierunek 0..3 (b0), P18 = licznik; strzal: kula $0D wg LUT (10 B na kierunek)
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_3A_SKY_fixed_gun 02:B46D-02:B4E5 (dane 02:B4E6-02:B50D)
; Algorytm: b5. Przed zainicjowaniem: blok pod obiektem (obj_tile_ptr, przesuniecia 0/0) - $3C = numer kierunku 0..3, inaczej obiekt nic
;   nie robi (ret nc). P18 + 1: bit 6 = 1 albo mlodsze 4 bity != 0 -> koniec (strzal co 16 ticki w polowie okresu 128). LUT: tmp_04, tmp_06
;   (slowa LE), DE, BC (dx, dy), bajty (hi bajt sonic_x - X, hi bajt sonic_y - Y) - musza sie zgadzac, wtedy shoot_straight_fireball.
; ---------------------------------------------------------------------
obj_3A_SKY_fixed_gun:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        moveq   #0,d1
        moveq   #0,d2
        bsr     obj_tile_ptr                    ; a0 = blok pod obiektem
        move.b  (a0),d0
        sub.b   #$3C,d0
        cmp.b   #$04,d0
        bcc.s   .ret                            ; ret nc
        move.b  d0,OB_P17(a2)
        bset    #0,OB_FLAGS(a2)
.init:  addq.b  #1,OB_P18(a2)
        move.b  OB_P18(a2),d0
        btst    #6,d0
        bne.s   .ret
        and.b   #$0F,d0
        bne.s   .ret
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        move.w  d0,d1
        add.w   d1,d1                           ; 2a
        lsl.w   #3,d0                           ; 8a
        add.w   d1,d0                           ; 10a
        lea     (FGUN_DIRS-$10000)(a4),a0
        adda.w  d0,a0
        move.b  (a0)+,tmp_04(a5)                ; tmp_04 = Vx (slowo LE przepisane)
        move.b  (a0)+,tmp_05(a5)
        move.b  (a0)+,tmp_06(a5)                ; tmp_06 = Vy
        move.b  (a0)+,tmp_07(a5)
        RDW_ROM a0,d2                           ; DE = dx
        addq.l  #2,a0
        RDW_ROM a0,d1                           ; BC = dy
        addq.l  #2,a0
        move.w  sonic_x(a5),d0
        sub.w   OB_X(a2),d0
        lsr.w   #8,d0                           ; a = h
        cmp.b   (a0)+,d0
        bne.s   .ret
        move.w  sonic_y(a5),d0
        sub.w   OB_Y(a2),d0
        lsr.w   #8,d0
        cmp.b   (a0),d0
        bne.s   .ret
        bra     sky_fireball
.ret:   rts

; ---------------------------------------------------------------------
; sky_vel_add - predkosc += DE (24 bity, jednostka 1/256 px)
;   Wejscie : d3.l = predkosc (hi:lo:sub:0), d2.w = DE (ze znakiem)
;   Wyjscie : d3.l = predkosc + DE rozszerzone znakiem (c = $00 / $FF)
;   Niszczy : d2, flagi
; ---------------------------------------------------------------------
sky_vel_add:
        ext.l   d2
        lsl.l   #8,d2
        add.l   d2,d3
        rts

; ---------------------------------------------------------------------
; sky_fall_vy - Vy += $0E z ograniczeniem w dol (boss SKY3: skok / opadanie / ucieczka)
;   Wejscie : a2 = obiekt; Wyjscie : Vy = Vy + $0E (24 bity); dla wyniku nieujemnego i bajtu lo >= 2: lo:sub = $0200 (hi bez zmian)
;   Niszczy : d0-d1, flagi
;   Oryginal: fragmenty 02:B705-02:B726 (stan 2) i 02:B92D-02:B94E (ucieczka) - ten sam kod
; ---------------------------------------------------------------------
sky_fall_vy:
        move.l  OB_VY(a2),d0
        lsr.l   #8,d0                           ; hl = lo:sub, a = hi
        add.l   #$0E,d0
        and.l   #$00FFFFFF,d0
        btst    #23,d0
        bne.s   .store                          ; jp m: bez ograniczenia
        move.w  d0,d1
        lsr.w   #8,d1                           ; h
        cmp.b   #$02,d1
        bcs.s   .store                          ; h < 2
        and.l   #$00FF0000,d0                   ; hi (c) zostaje
        or.l    #$00000200,d0                   ; hl = $0200
.store: lsl.l   #8,d0
        move.l  d0,OB_VY(a2)
        rts

; ---------------------------------------------------------------------
; sky_robo_anim - @fn_update_main_anim: mapa i pozycja Robotnika wg P23 (wpisy 4 B: dx, dy, mapa; baza P17/18, P19/20)
;   Wejscie : a2; Wyjscie : OB_SPRITE = mapa, X = P17/18 + dx, Y = P19/20 + dy (subpiksele bez zmian)
;   Niszczy : d0-d2/a0, flagi
;   Oryginal: @fn_update_main_anim 02:B99F-02:B9D4 (dane 02:BA1C)
; ---------------------------------------------------------------------
sky_robo_anim:
        moveq   #0,d0
        move.b  OB_P23(a2),d0
        lsl.w   #2,d0
        lea     (ROBO_ANIM-$10000)(a4),a0
        adda.w  d0,a0
        moveq   #0,d1
        move.b  (a0)+,d1                        ; c = dx
        moveq   #0,d2
        move.b  (a0)+,d2                        ; e = dy
        RDW_ROM a0,d0
        move.w  d0,OB_SPRITE(a2)
        LDW_LEB OB_P17,a2,d0
        add.w   d1,d0
        move.w  d0,OB_X(a2)
        LDW_LEB OB_P19,a2,d0
        add.w   d2,d0
        move.w  d0,OB_Y(a2)
        rts

; ---------------------------------------------------------------------
; sky_boss_damage - @fn_update_damage: trafienie bossa SKY3 przez Sonica w kuli / skoku
;   Wejscie : a2 = boss, a5
;   Wyjscie : bez migniecia palety, Sonic zywy, flagi Sonica b0 (toczenie) albo b2 (skok), sonic_x >= $0410: Vx Sonica = -3 px
;             ($FFFD0000), miganie ($18 ticki, indeks $0C, kolor $3F), SFX 1, g_boss_hits_taken + 1
;   Niszczy : d0, flagi
;   Oryginal: @fn_update_damage 02:B7E6-02:B820
; ---------------------------------------------------------------------
sky_boss_damage:
        tst.b   g_pal_flash_countdown_timer(a5)
        bne.s   .ret
        btst    #0,iy_05(a5)
        bne.s   .ret
        btst    #0,sonic_flags_ix_24(a5)        ; rrca: C = b0; potem and $02 = dawny b2
        bne.s   .hit
        btst    #2,sonic_flags_ix_24(a5)
        beq.s   .ret
.hit:   cmp.w   #$0410,sonic_x(a5)
        bcs.s   .ret
        move.l  #$FFFD0000,sonic_vel_x(a5)      ; (sub, lo, hi) = $00, $FD, $FF
        move.b  #$18,g_pal_flash_countdown_timer(a5)
        move.b  #$0C,g_pal_flash_idx(a5)
        move.b  #$3F,g_pal_flash_color_value(a5)
        SFX     $01
        addq.b  #1,g_boss_hits_taken(a5)
.ret:   rts

; ---------------------------------------------------------------------
; sky_spawn_ball - @fn_spawn_electric_ball_at_fixed_pos: kula elektryczna $47 w ($0420, $012F), jesli jeszcze zadnej nie ma (iy_08 b5)
;   Wejscie : a2 = boss, a5; Wyjscie : slot: typ $47, X/Y z subpikselami 0, P17 = 0, flagi = 0, Vx = Vy = 0; inne pola bez zmian
;   Niszczy : d0/a0-a1, flagi
;   Oryginal: @fn_spawn_electric_ball_at_fixed_pos 02:B9D5-02:BA1A
; ---------------------------------------------------------------------
sky_spawn_ball:
        btst    #5,iy_08(a5)
        bne.s   .ret
        bsr     spawn_object
        bcs.s   .ret
        move.b  #$47,OB_TYPE(a1)
        clr.b   OB_X+2(a1)
        move.w  #$0420,OB_X(a1)
        clr.b   OB_Y+2(a1)
        move.w  #$012F,OB_Y(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_FLAGS(a1)
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
.ret:   rts

; ---------------------------------------------------------------------
; obj_4A_SKY3_boss - boss SKY3 (Robotnik w arenie z przyciskiem i szyba): skok, wciskanie przycisku (kula elektryczna), 12 trafien
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian. Flagi OB_FLAGS: b0 = zainicjowany, b1 = przycisk wcisniety, b2 = ucieczka (po 12 trafieniach), b3 = scenka
;             teleportu, b5 = bez kolizji z mapa (kasowany w ucieczce), b7 = na ziemi (ustawia ruch). Pola: P17/18 = baza X, P19/20 = baza Y,
;             P21 = stan (0 jalowy, 1 skok, 2 opadanie, 3 przycisk), P22 = licznik, P23 = klatka animacji.
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_4A_SKY3_boss 02:B634-02:B99E (dane 02:BA1C-02:BB83)
; Algorytm: W/H = $1E x $2F, b5. Gdy b2: cz. ucieczki (nizej). move_locked_camera_towards_target; sky_boss_damage. Pierwszy tick: cel kamery
;   ($0350, $0120) (set_locked_camera_target), X + 8, Y + $10 (baza), trafienia = 0, MUSIC $0D, iy_08 b4 (b0). Stany jak wyzej; przycisk
;   (kafle $20 $22 albo $24 $26 w ($0430, $01A0)) rysowany co tick. Przy trafieniach >= $0C: P17 = P22 = P23 = 0, b2, iy_08 b4 = 0, MUSIC $04, SFX $21.
;   Ucieczka (b2): szyba pekajaca 15 latami w kolejnych tickach (P17 = indeks; po 15. iy_00 b5, iy_02 b1 = 0, limit x1 = $0550),
;   Vx wg odleglosci od Sonica, skoki przy przeszkodzie (flagi bloku SKY3 przez ROM 00:3F28), blok $49 = teleporter: scena (b3, Sonic bez
;   wejscia: g_inputs_player_1 = $FF; migotanie P22 do $30, potem zniknieciE po $70 tickach).
; ---------------------------------------------------------------------
obj_4A_SKY3_boss:
        move.b  #$1E,OB_W(a2)
        move.b  #$2F,OB_H(a2)
        bset    #5,OB_FLAGS(a2)
        btst    #2,OB_FLAGS(a2)
        bne     .runaway
        FCALL   move_locked_camera_towards_target
        bsr     sky_boss_damage
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.w  #$0350,d3                       ; hl = cel X kamery
        move.w  #$0120,d2                       ; de = cel Y kamery
        FCALL   set_locked_camera_target
        move.w  OB_X(a2),d0
        addq.w  #8,d0
        move.w  d0,OB_X(a2)
        STW_LEB d0,OB_P17,a2
        move.w  OB_Y(a2),d0
        add.w   #$0010,d0
        move.w  d0,OB_Y(a2)
        STW_LEB d0,OB_P19,a2
        clr.b   g_boss_hits_taken(a5)
        MUSIC   $0D
        bset    #4,iy_08(a5)
        bset    #0,OB_FLAGS(a2)
.inited:
        move.b  OB_P21(a2),d0
        bne.s   .st1
        ; --- stan 0: animacja jalowa ---
        bsr     sky_robo_anim
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$07,d0
        bne     .cont
        cmp.b   #$1C,OB_P22(a2)
        bcc.s   .s0z
        addq.b  #1,OB_P23(a2)
        cmp.b   #$02,OB_P23(a2)
        bcs.s   .s0n
.s0z:   clr.b   OB_P23(a2)
.s0n:   addq.b  #1,OB_P22(a2)
        cmp.b   #$28,OB_P22(a2)
        bcs     .cont
        clr.b   OB_P22(a2)
        addq.b  #1,OB_P21(a2)
        bra     .cont
.st1:   subq.b  #1,d0
        bne.s   .st2
        ; --- stan 1: poczatek skoku ---
        move.l  #$FFFE4000,OB_VY(a2)            ; (ix+10..12) = $40, $FE, $FF
        addq.b  #1,OB_P21(a2)
        LDW_LEB OB_P17,a2,d0
        addq.w  #4,d0
        move.w  d0,OB_X(a2)
        move.w  #ROBO_JUMP,OB_SPRITE(a2)
        bra     .cont
.st2:   subq.b  #1,d0
        bne.s   .st3
        ; --- stan 2: opadanie ---
        bsr     sky_fall_vy
        move.w  #ROBO_JUMP,OB_SPRITE(a2)
        move.w  OB_Y(a2),d0
        subq.w  #1,d0                           ; dec hl
        LDW_LEB OB_P19,a2,d1                    ; de = baza Y
        cmp.w   d1,d0                           ; hl - de: C gdy Y - 1 < baza
        bcs     .cont
        move.w  d1,OB_Y(a2)                     ; (ix+5), (ix+6) = baza (sub bez zmian)
        clr.b   OB_P22(a2)
        clr.l   OB_VY(a2)
        addq.b  #1,OB_P21(a2)
        bra     .cont
.st3:   subq.b  #1,d0
        bne     .cont
        ; --- stan 3: wcisniecie przycisku ---
        LDW_LEB OB_P17,a2,d0
        move.w  d0,OB_X(a2)
        tst.b   OB_P22(a2)
        bne.s   .nob
        bsr     sky_spawn_ball                  ; call z
.nob:   move.b  #$02,OB_P23(a2)
        bset    #1,OB_FLAGS(a2)
        bsr     sky_robo_anim
        addq.b  #1,OB_P22(a2)
        cmp.b   #$12,OB_P22(a2)
        bcs.s   .cont
        bclr    #1,OB_FLAGS(a2)
        clr.b   OB_P21(a2)
        clr.b   OB_P22(a2)
.cont:  lea     (BTN_UP-$10000)(a4),a0          ; @continue_after_state_execution
        btst    #1,OB_FLAGS(a2)
        beq.s   .bu
        lea     (BTN_DOWN-$10000)(a4),a0
.bu:    lea     tmp_00(a5),a1
        moveq   #8-1,d1
.cp:    move.b  (a0)+,(a1)+                     ; ldi x 8: tmp_00..tmp_07
        dbf     d1,.cp
        movea.l a0,a3                           ; a3 = para kafli przycisku
        move.b  (a3),d0
        bsr     draw_sprite
        LDW_LE  tmp_04(a5),d0
        addq.w  #8,d0
        STW_LE  d0,tmp_04(a5)
        move.b  1(a3),d0
        bsr     draw_sprite
        cmp.b   #$0C,g_boss_hits_taken(a5)
        bcs.s   .ret
        clr.b   OB_P17(a2)
        clr.b   OB_P22(a2)
        clr.b   OB_P23(a2)
        bset    #2,OB_FLAGS(a2)
        bclr    #4,iy_08(a5)
        MUSIC   $04
        SFX     $21
.ret:   rts

; --- ucieczka Robotnika (flagi b2) ---
.runaway:
        btst    #3,OB_FLAGS(a2)
        bne     .exit                           ; scena teleportu
        bclr    #5,OB_FLAGS(a2)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        cmp.b   #$0F,d0
        bcc.s   .nocrack
        move.w  d0,d1
        lsl.w   #2,d1                           ; 4a
        move.w  d1,d2
        add.w   d1,d1                           ; 8a
        add.w   d2,d1                           ; 12a: wpis tablicy peknieczen
        lea     (CRACK_TAB-$10000)(a4),a0
        adda.w  d1,a0
        RDW_ROM a0,d2
        move.w  d2,g_screen_tile_replace_x(a5)  ; x lat (natywnie u16)
        addq.l  #2,a0
        RDW_ROM a0,d2
        move.w  d2,g_screen_tile_replace_y(a5)
        add.w   #CRACK_TAB+4,d1
        move.w  d1,g_screen_tile_replace_data_ptr(a5)   ; adres SMS 8 B kafli (para: kafel, atrybut x 4)
        addq.b  #1,OB_P17(a2)
        cmp.b   #$0F,OB_P17(a2)
        bne.s   .nocrack
        bset    #5,iy_00(a5)
        bclr    #1,iy_02(a5)
        move.w  #$0550,g_level_limit_x1(a5)
.nocrack:
        move.w  OB_X(a2),d1
        moveq   #0,d0                           ; przy teleporterze Vx = 0
        cmp.w   #$05E0,d1
        bhi.s   .setvx                          ; X > $05E0
        move.w  d1,d3
        sub.w   sonic_x(a5),d3                  ; hl = X - sonic_x
        move.l  #$00008000,d0                   ; domyslnie bc = $FF80 + inc b = $0080
        tst.b   sonic_vel_x_lo(a5)
        bmi.s   .setvx                          ; Vx Sonica ujemna
        cmp.w   #$0040,d3
        bcc.s   .setvx                          ; daleko (hl - $40 bez pozyczki)
        moveq   #0,d0
        move.b  sonic_vel_x_lo(a5),d0
        addq.b  #1,d0                           ; inc b
        lsl.l   #8,d0
        move.b  sonic_vel_x_sub(a5),d0
        lsl.l   #8,d0                           ; hi = 0, lo = Vx Sonica + 1, sub = Vx Sonica
.setvx: move.l  d0,OB_VX(a2)
        cmp.b   #$06,OB_P23(a2)
        bne.s   .nj1
        cmp.b   #$01,OB_P22(a2)
        bne.s   .nj1
        btst    #7,OB_FLAGS(a2)
        beq.s   .nj1
        move.l  #$FFFF0000,OB_VY(a2)            ; (ix+10..12) = $00, $FF, $FF
.nj1:   move.w  #$0036,d1                       ; bc = $0036 (przesuniecie X)
        move.w  #$0017,d2                       ; de = $0017 (przesuniecie Y)
        bsr     obj_tile_ptr
        moveq   #0,d0
        move.b  (a0),d0                         ; blok
        lea     SKY3_FLAGS(a4),a1
        move.b  (a1,d0.w),d0
        and.b   #$3F,d0
        beq.s   .nj2
        btst    #7,OB_FLAGS(a2)
        beq.s   .nj2
        move.l  #$FFFD8000,OB_VY(a2)            ; (ix+10..12) = $80, $FD, $FF
.nj2:   moveq   #8,d1                           ; bc = 8
        moveq   #0,d2                           ; de = 0
        bsr     obj_tile_ptr
        cmp.b   #$49,(a0)                       ; teleporter?
        bne.s   .nolock
        btst    #7,OB_FLAGS(a2)
        beq.s   .nolock
        clr.b   OB_P22(a2)
        clr.b   OB_P23(a2)
        clr.l   OB_VX(a2)
        move.w  #$05E0,d0
        STW_LEB d0,OB_P17,a2
        move.w  #$0160,d0
        STW_LEB d0,OB_P19,a2
        move.w  #$0550,d3
        move.w  #$0120,d2
        FCALL   set_locked_camera_target
        bset    #3,OB_FLAGS(a2)
        bra.s   .exit
.nolock:
        bsr     sky_fall_vy
        move.w  #ROBO_RUN,d1
        move.w  #ROBO_IDLE,d2
        bra     do_framed_animation             ; tail: ret

; --- @suppress_inputs_and_let_robotnik_exit ---
.exit:  move.b  #$FF,g_inputs_player_1(a5)
        bsr     sky_robo_anim
        move.b  OB_P22(a2),d0
        cmp.b   #$30,d0
        bcc.s   .despawn
        move.b  d0,d4                           ; c = P22 sprzed zmiany
        move.b  g_global_tick_counter_lo(a5),d1
        and.b   #$07,d1
        bne.s   .nd8
        move.b  OB_P23(a2),d1
        addq.b  #1,d1
        and.b   #$01,d1
        move.b  d1,OB_P23(a2)
        addq.b  #1,OB_P22(a2)
.nd8:   cmp.b   #$2C,d4
        bcs.s   .ret2
        move.w  #ROBO_TELE,OB_SPRITE(a2)
.ret2:  rts
.despawn:
        clr.w   OB_SPRITE(a2)
        addq.b  #1,OB_P22(a2)
        cmp.b   #$70,OB_P22(a2)
        bcs.s   .ret2
        move.b  #$FF,OB_TYPE(a2)
        rts

; ---------------------------------------------------------------------
; sky_zap_pair - @fn_draw_sprite_pair: dwa kafle obok siebie (draw_sprite; tmp_04 + 8 dla drugiego, potem przywrocone)
;   Wejscie : a3 = dwa bajty kafli (obraz ROM), d5.w = Y (-> tmp_02), tmp_00 / tmp_04 / tmp_06 ustawione; a5
;   Wyjscie : a3 += 2; tmp_02 = Y, tmp_04 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi (d5-d7/a3 zachowane po stronie draw_sprite)
;   Oryginal: @fn_draw_sprite_pair 02:BCA5-02:BCC6
; ---------------------------------------------------------------------
sky_zap_pair:
        STW_LE  d5,tmp_02(a5)
        move.b  (a3)+,d0
        bsr     draw_sprite
        LDW_LE  tmp_04(a5),d3
        move.w  d3,-(sp)
        addq.w  #8,d3
        STW_LE  d3,tmp_04(a5)
        move.b  (a3)+,d0
        bsr     draw_sprite
        move.w  (sp)+,d3
        STW_LE  d3,tmp_04(a5)
        rts

; ---------------------------------------------------------------------
; sky_zap_arc - luk zapperow: 10 par kafli (20 drawables) wpisanych wprost do rs_main (K4, E9-W)
;   Wejscie : a3 = 20 bajtow kafli (ROM 02:BCC7 + (tick & 2)), tmp_00 / tmp_04 / tmp_06 ustawione jak dla sky_zap_pair, a5
;   Wyjscie : jak 10 x (sky_zap_pair; d5 += 16) od d5 = $0130: 20 wpisow kind 2 art 0 w rs_main (kafel, x, y), licznik rs_n_main
;             zwiekszony o liczbe wpisow, ktore sie zmiescily; przepelnienie rs_main = obj_dl_over + 1 na wpis (jak dl_put);
;             tmp_02 = $01C0 (y ostatniej pary, jak po ostatnim STW_LE w sky_zap_pair); tmp_00 / tmp_04 / tmp_06 bez zmian;
;             a3 += 20.   Niszczy: d0-d7/a0-a1, flagi
;   Oryginal: petla 02:BC13.. (@fn_draw_sprite_pair x 10) objfunc_46_SKY3_vertical_zappers
;   Algorytm: zamiast draw_sprite + dl_put (ok. 50-60 instrukcji na kafel) stale czesci wpisu liczone raz:
;     x lewego kafla = tmp_00 + tmp_04 - kamera X (prawy: + 8), y pary = $0130 + tmp_06 - kamera Y + 16 k; kind 2 art 0 (kafle luku
;     $36 $38 $56 $58 < $5C: draw_sprite nie nadaje im art 1 ani 2 - ROM jest staly, SHA sprawdzane w buildzie).
;     Tryb dl_front != 0 (nigdy w obiektach strefy, ale dla zgodnosci z dl_put) -> wolna droga (10 x sky_zap_pair).
;   Koszt   : ok. 120 cykli na kafel (poprzednio ok. 800): 20 kafli ok. 2,5 tys. cykli (ok. -30 linii rastra w ticku z lukiem).
; ---------------------------------------------------------------------
sky_zap_arc:
        tst.b   dl_front(a5)
        bne     .slow
        LDW_LEB tmp_00,a5,d3
        LDW_LEB tmp_04,a5,d4
        add.w   d4,d3
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; d3 = x lewego kafla pary
        LDW_LEB tmp_06,a5,d4
        move.w  #$0130,d2
        add.w   d4,d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; d2 = y pierwszej pary
        moveq   #0,d4
        move.b  rs_n_main(a5),d4                ; d4 = licznik wpisow
        lea     rs_main(a5),a0
        move.w  d4,d0
        lsl.w   #3,d0
        adda.w  d0,a0                           ; a0 = pierwszy wolny wpis (8 B)
        moveq   #rs_main_N/8,d7                 ; limit (DL_MAIN_MAX)
        moveq   #10-1,d6
.pair:  moveq   #0,d1
        move.b  (a3)+,d1                        ; kafel lewy (id.w = kafel)
        bsr.s   .put
        addq.w  #8,d3
        moveq   #0,d1
        move.b  (a3)+,d1                        ; kafel prawy, x + 8
        bsr.s   .put
        subq.w  #8,d3
        add.w   #16,d2                          ; nastepna para o 16 nizej
        dbf     d6,.pair
        move.b  d4,rs_n_main(a5)
        move.w  #$01C0,d5
        STW_LE  d5,tmp_02(a5)                   ; jak po ostatnim sky_zap_pair
        rts
; .put - wpis kind 2 art 0, id d1, x d3, y d2 (jak dl_put dla rs_main)
.put:   cmp.b   d4,d7
        bls.s   .full                           ; licznik >= limit
        addq.b  #1,d4
        move.w  #(2<<8),(a0)+
        move.w  d1,(a0)+
        move.w  d3,(a0)+
        move.w  d2,(a0)+
        rts
.full:  addq.b  #1,obj_dl_over(a5)
        rts
.slow:  moveq   #10-1,d6                        ; tryb front: oryginalna petla
        move.w  #$0130,d5
.sv:    bsr     sky_zap_pair
        add.w   #$0010,d5
        dbf     d6,.sv
        rts

; ---------------------------------------------------------------------
; obj_46_SKY3_vertical_zappers - zappery pionowe areny SKY3: kule torow (dolny i gorny tor), luk 10 par kafli, szkoda dla Sonica w kolumnie
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; granica kamery y0 (cel) = 8; pierwszy tick: grafika Robotnika (art_load_common ARTK_ROBO; IRQ + pozne IRQ
;             jak scenka SBZ3), P18 = 1, b0. P17 = przesuniecie X zapperow (0..$80), b1 = luk wlaczony.
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_46_SKY3_vertical_zappers 02:BB84-02:BCC6 (dane 02:BCC7-02:BCDE)
; Algorytm: kule torow: 2 pary kafli ($40 $42) w (tmp_00 = $0390 + P17, Y = $011A i $01D2). Gdy iy_08 b4 (walka) i b1: co drugi tick
;   10 par kafli luku w Y od $0130 co 16 (kafle z $BCC7 + (tick & 2)); Sonic w pasie X in [$0390 + P17 - $0E, + $0C] i zywy -> damage_sonic.
;   Faza 1 (trafienia < 6): P17 + 1 do $80, potem (parzysty tick) b1; z b1: SFX $13 co 16 ticki, P17 - 1 do 0, wtedy b1 = 0.
;   Faza 2 (>= 6): P17 podaza za Sonikiem (+-1 w [0, $80]), b1 wlaczone gdy (tick & $40) = 0 i trafienia != 6, SFX $13 co 32 ticki.
; ---------------------------------------------------------------------
obj_46_SKY3_vertical_zappers:
        bset    #5,OB_FLAGS(a2)
        move.w  #$0008,g_camera_sonic_bounds_y0_target(a5)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init
        moveq   #ARTK_ROBO,d0
        FCALL   art_load_common
        move.b  #$01,OB_P18(a2)
        bset    #0,OB_FLAGS(a2)
.init:  TMPW    tmp_00,$0390
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        STW_LE  d0,tmp_04(a5)
        clr.w   tmp_06(a5)
        move.w  #$011A,d5
        lea     (TRACK_TILES-$10000)(a4),a3
        bsr     sky_zap_pair
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        STW_LE  d0,tmp_04(a5)
        move.w  #$01D2,d5
        lea     (TRACK_TILES-$10000)(a4),a3
        bsr     sky_zap_pair
        btst    #4,iy_08(a5)
        beq     .ret
        btst    #1,OB_FLAGS(a2)
        beq     .endv
        move.b  g_global_tick_counter_lo(a5),d0
        btst    #0,d0
        bne     .ret
        and.w   #$0002,d0
        lea     (VZAP_TILES-$10000)(a4),a3
        adda.w  d0,a3
        bsr     sky_zap_arc                     ; K4 (E9-W): 10 par kafli luku jednym przebiegiem (zamiast 10 x sky_zap_pair)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        add.w   #$0390,d0                       ; bc = $0390 + P17
        move.w  d0,d1
        add.w   #$000C,d1                       ; hl = bc + $0C
        move.w  sonic_x(a5),d2
        cmp.w   d2,d1                           ; hl - sonic_x: C -> poza kolumna
        bcs.s   .endv
        move.w  d2,d3
        add.w   #$000E,d3                       ; hl = sonic_x + $0E
        cmp.w   d0,d3                           ; hl - bc: C -> poza kolumna
        bcs.s   .endv
        btst    #0,iy_05(a5)
        bne.s   .endv
        bsr     damage_sonic
.endv:  cmp.b   #$06,g_boss_hits_taken(a5)
        bcc.s   .part2
        btst    #1,OB_FLAGS(a2)
        bne.s   .pt1
        move.b  OB_P17(a2),d0
        addq.b  #1,d0
        move.b  d0,OB_P17(a2)
        cmp.b   #$80,d0
        bcs.s   .ret
        btst    #0,g_global_tick_counter_lo(a5)
        bne.s   .ret
        bset    #1,OB_FLAGS(a2)
.ret:   rts
.pt1:   move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$0F,d0
        bne.s   .nosfx
        SFX     $13
.nosfx: subq.b  #1,OB_P17(a2)
        bne.s   .ret
        clr.b   OB_P17(a2)
        bclr    #1,OB_FLAGS(a2)
        rts
.part2: move.w  sonic_x(a5),d0
        cmp.w   OB_X(a2),d0                     ; sonic_x - X: C gdy Sonic na lewo
        bcc.s   .right
        move.b  OB_P17(a2),d0
        beq.s   .aft
        subq.b  #1,OB_P17(a2)
        bra.s   .aft
.right: cmp.b   #$80,OB_P17(a2)
        bcc.s   .aft
        addq.b  #1,OB_P17(a2)
.aft:   bclr    #1,OB_FLAGS(a2)
        move.b  g_global_tick_counter_lo(a5),d4
        btst    #6,d4
        bne.s   .ret
        cmp.b   #$06,g_boss_hits_taken(a5)
        beq.s   .ret
        bset    #1,OB_FLAGS(a2)
        and.b   #$1F,d4
        bne.s   .ret
        SFX     $13
        rts

; ---------------------------------------------------------------------
; obj_47_SKY3_electric_ball - kula elektryczna bossa SKY3: laduje sie $C8 ticki, potem goni Sonica (przyspieszenie wg polozenia)
;   Wejscie : a2 = rekord (slot z bossa), a5, a4
;   Wyjscie : a2 bez zmian; iy_08 b5 = 1 (kula istnieje); P17 = licznik ladowania; typ $FF i iy_08 b5 = 0 po trafieniu Sonica, wyjsciu poza
;             ekran albo koncu walki (iy_08 b4 = 0)
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_47_SKY3_electric_ball 02:BCDF-02:BDC6 (dane 02:BDC7-02:BDF8)
; Algorytm: b5, iy_08 b5. Kolizja (offs 2/2): trafienie -> damage_sonic (gdy Sonic zywy) i zniszczenie. P17 < $C8: ++P17. Potem: poza oknem
;   kamery X (kamera_x - 12 .. kamera_x + 256) albo Y (kamera_y - 12) -> zniszczenie. Vx += $0C (Sonic na prawo; ale $18, gdy Vx < 0) albo
;   -$0C (-$18 gdy Vx >= 0); Vy += $0A / $05 albo -$0A... ($FFF6 / $FFFB) analogicznie. Animacja $BDC7 na mapach $BDCE.
; Uwaga: warunek Y "kamera_y + Y < Y" w oryginale (add hl,de / sbc hl,de) nigdy nie zachodzi (poza przepelnieniem 16 bitow) - odtworzony.
; ---------------------------------------------------------------------
obj_47_SKY3_electric_ball:
        bset    #5,OB_FLAGS(a2)
        bset    #5,iy_08(a5)
        move.w  #$0202,tmp_06(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nocol
        btst    #0,iy_05(a5)
        bne   .destroy
        bsr     damage_sonic
        bra   .destroy
.nocol: cmp.b   #$C8,OB_P17(a2)
        bcs     .charge
        move.w  OB_X(a2),d1                     ; de = X
        move.w  g_level_scroll_x_pix_lo(a5),d0
        sub.w   #12,d0
        cmp.w   d1,d0                           ; hl - de: bez pozyczki (X <= kamera_x - 12) -> zniszcz
        bcc   .destroy
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   #$0100,d0                       ; inc h
        cmp.w   d1,d0
        bcs   .destroy                        ; kamera_x + 256 < X
        move.l  OB_VX(a2),d3                    ; hl, a = Vx
        move.w  sonic_x(a5),d0
        cmp.w   d1,d0                           ; sonic_x - X: C gdy Sonic na lewo
        bcc.s   .xright
        move.w  #$FFF4,d2
        tst.l   d3
        bmi.s   .xs                             ; Vx ujemna: -12
        move.w  #$FFE8,d2                       ; Vx >= 0: -24
        bra.s   .xs
.xright:
        move.w  #$000C,d2
        tst.l   d3
        bpl.s   .xs
        move.w  #$0018,d2
.xs:    bsr     sky_vel_add
        move.l  d3,OB_VX(a2)
        move.w  OB_Y(a2),d1                     ; de = Y
        move.w  g_level_scroll_y_pix_lo(a5),d0
        sub.w   #12,d0
        cmp.w   d1,d0
        bcc   .destroy                        ; Y <= kamera_y - 12
        move.w  g_level_scroll_y_pix_lo(a5),d0
        add.w   d1,d0                           ; add hl,de ... sbc hl,de: pozyczka tylko przy przepelnieniu sumy
        bcs   .destroy
        move.l  OB_VY(a2),d3                    ; hl, a = Vy
        move.w  sonic_y(a5),d0
        cmp.w   d1,d0                           ; sonic_y - Y: C gdy Sonic nad kula
        bcc.s   .below
        move.w  #$FFF6,d2
        tst.l   d3
        bmi.s   .ys
        move.w  #$FFFB,d2
        bra.s   .ys
.below: move.w  #$000A,d2
        tst.l   d3
        bpl.s   .ys
        move.w  #$0005,d2
.ys:    bsr     sky_vel_add
        move.l  d3,OB_VY(a2)
        bra.s   .anim
.charge:
        addq.b  #1,OB_P17(a2)
.anim:  move.w  #BALL_ANIM,d1
        move.w  #BALL_MAP,d2
        bsr     do_framed_animation
        btst    #4,iy_08(a5)
        bne.s   .ret
.destroy:
        move.b  #$FF,OB_TYPE(a2)
        bclr    #5,iy_08(a5)
.ret:   rts
