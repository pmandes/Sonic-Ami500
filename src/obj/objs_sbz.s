; =====================================================================
; objs_sbz.s - strefa SBZ (Scrap Brain): korytarz $13, miotacze ognia $14 $15, plomien sufitowy $16, drzwi $17 $18 $19 $1E,
;              zapper $1A, Ballhog $1B i jego bomba $1C, Caterkiller $1F, scenka SBZ3 $22, teleport (blok 0B i @do_teleport) - E6
;
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA prediet.asm; tylko odnosniki): objfunc_13_level_change_corridor
; 02:9B75, objfunc_14/15_SCR_flamer 02:9BE8/02:9C70 (+ @common_entry 02:9BFC), objfunc_16_SCR_ceiling_flamer 02:9C8E,
; objfunc_17/18/19_SCR_door_* 02:9DFA/02:9F62/02:A025 (+ door_common_prep 02:9ED4, door_opening 02:9EB4, door_closing 02:9EC4,
; door_common_epilogue 02:9E7E), objfunc_1A_SCR_zapper 02:A0E8, objfunc_1B_badnik_ballhog 02:A1AA, objfunc_1C_badnik_ballhog_bomb
; 02:A33C, objfunc_1E_SCR_door_from_button 02:A4AB, objfunc_1F_badnik_caterkiller 02:A551, objfunc_22_SCR_boss 02:A7ED,
; objfunc_00_sonic@special_0B_teleport 01:55EB (+ tablica 01:5643) i @do_teleport 01:5142.
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Rejestry Z80: A = d0.b, BC = d1.w,
; DE = d2.w, HL = d3.w (jak w common.s). Pola prywatne SMS +17..+23 = OB_P17..OB_P23 pod nieparzystymi adresami natywnymi
; (OB_P18 = 23, OB_P20 = 25, ...): slowa LE bajtami (LDW_LEB / STW_LEB), nigdy move.w.
; Pozycje i predkosci 24-bit = long wyrownany do lewej (hi:lo:sub:0), np. Vx = sub $80, lo $01 = $00018000.
; Dane banku 2 (adresy SMS >= $8000) czytane przez lea (ADRES-$10000)(a4),an albo (a4,dn.w) ze slowem ze znakiem
; (docs/pelna-gra.md 1.4). Mapy sprite'ow sa tylko wskaznikami SMS w OB_SPRITE (rysuje dyspozytor).
; tmp_06/tmp_07 = slowo LE (L, H) wejscia check_collision_with_sonic: "ld hl,$HHLL / ld (tmp_06),hl" = tmp_06 = LL, tmp_07 = HH.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_13_level_change_corridor
        xdef    obj_14_SCR_flamer_firing_right
        xdef    obj_15_SCR_flamer_firing_left
        xdef    obj_16_SCR_ceiling_flamer
        xdef    obj_17_SCR_door_open_on_left
        xdef    obj_18_SCR_door_open_on_right
        xdef    obj_19_SCR_door_open_on_both_sides
        xdef    obj_1A_SCR_zapper
        xdef    obj_1B_badnik_ballhog
        xdef    obj_1C_badnik_ballhog_bomb
        xdef    obj_1E_SCR_door_from_button
        xdef    obj_1F_badnik_caterkiller
        xdef    obj_22_SCR_boss
        xdef    spx_0B_teleport
        xdef    sonic_do_teleport
        xref    check_collision_with_sonic      ; common.s
        xref    enemy_touched_sonic             ; common.s
        xref    do_framed_animation             ; common.s
        xref    spawn_object                    ; common.s
        xref    level_mask                      ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    random_A                        ; irq.s
        xref    obj_tile_ptr                    ; motion.s
        xref    draw_sprite                     ; dispatch.s
        xref    draw_sprite_string              ; dispatch.s
        xref    palette_signal                  ; palette.s
        xref    set_locked_camera_target        ; boss.s
        xref    art_load_common                 ; boss.s
        xref    snd_event                       ; snd.s (makra SFX / MUSIC)

; --- dane w ROM-ie (adresy SMS) ---
COR_TAB         equ     $9BD9                   ; 02:9BD9 LUT_corridor_data (5 x (blok X, blok Y, poziom docelowy))
FLR_MAP         equ     $9C69                   ; 02:9C69 SPRTAB_SCR_flame_right
FLL_MAP         equ     $9C87                   ; 02:9C87 SPRTAB_SCR_flame_left
CF_PTRLUT       equ     $9D4A                   ; 02:9D4A PTRLUT_ceiling_flame_sprite_sequences (16 slow)
CF_HEIGHTS      equ     $9D6A                   ; 02:9D6A LUT_ceiling_flame_collision_heights (16 B)
DOOR_L_MAP      equ     $9F2B                   ; 02:9F2B SPRTAB_SCR_door_open_on_left (3 klatki po 18 B + 1 B)
DOOR_R_MAP      equ     $9FEE                   ; 02:9FEE SPRTAB_SCR_door_open_on_right
DOOR_B_MAP      equ     $A0B1                   ; 02:A0B1 SPRTAB_SCR_door_open_on_both_sides
DOOR_BTN_MAP    equ     $A51A                   ; 02:A51A SPRTAB_SCR_door_from_button
ZAP_ANIM_ON     equ     $A167                   ; 02:A167 LUT_zapper_anim_zapping
ZAP_ANIM_WARN   equ     $A16E                   ; 02:A16E LUT_zapper_anim_warning
ZAP_MAP         equ     $A173                   ; 02:A173 SPRTAB_SCR_zapper
BH_ANIM_HOP     equ     $A2D2                   ; 02:A2D2 LUT_ballhog_anim_hopping
BH_ANIM_ATT     equ     $A2D7                   ; 02:A2D7 LUT_ballhog_anim_attack
BH_MAP_L        equ     $A2DA                   ; 02:A2DA SPRTAB_ballhog_left
BH_MAP_R        equ     $A30B                   ; 02:A30B SPRTAB_ballhog_right
BB_ANIM_N       equ     $A3B1                   ; 02:A3B1 LUT_ballhog_bomb_anim_normal
BB_ANIM_X       equ     $A3B4                   ; 02:A3B4 LUT_ballhog_bomb_anim_explosion
BB_MAP          equ     $A3BB                   ; 02:A3BB SPRTAB_ballhog_bomb
CK_DX_L         equ     $A6B9                   ; 02:A6B9 LUT_caterkiller_x_delta_going_left (22 slow)
CK_DY           equ     $A6E5                   ; 02:A6E5 LUT_caterkiller_y_out_of_line_double_delta (22 slow)
CK_OFS_L        equ     $A711                   ; 02:A711 LUT_caterkiller_x_offsets_going_left (4 x 22 B)
CK_DX_R         equ     $A769                   ; 02:A769 LUT_caterkiller_x_delta_going_right
CK_OFS_R        equ     $A795                   ; 02:A795 LUT_caterkiller_x_offsets_going_right
SCR_RUN_ANIM    equ     $A9B7                   ; 02:A9B7 LUT_SCR_boss_anim_running
SCR_PLAT_MAP    equ     $A9C0                   ; 02:A9C0 SPRTAB_SCR_boss_platform
ROBO_MAP        equ     $BAF9                   ; 02:BAF9 SPRTAB_robotnik_idling
TELE_SPECS      equ     $5643                   ; 01:5643 @special_0B_teleport_specs (5 x (blok X, blok Y, cel X, cel Y, poziom))

        section code,code

; ---------------------------------------------------------------------
; obj_13_level_change_corridor - niewidoczny korytarz: przejscie do innego podpoziomu SBZ2 (albo SKY2 -> $1A)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; po trafieniu we wlasny blok: g_next_level_override_target = poziom z tablicy, licznik tabliczki = 1,
;             iy_06 b4 = 1 (przejscie robi flow.s: wygaszanie, ladowanie naglowka z override). OB_SPRITE = 0
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_13_level_change_corridor 02:9B75-02:9BD8, LUT_corridor_data 02:9BD9
; Algorytm: b5 (bez kolizji z mapa), W/H = $1E x $60, tmp_06/07 = 0. Kolizja z Sonikiem (brak -> koniec). Blok obiektu
;   (X >> 5, Y >> 5; bajty) szukany w 5 wpisach tablicy (bx, by, poziom): (125, 26) -> $15, (125, 1) -> $14, (1, 60) -> $18,
;   (1, 2) -> $19, (20, 15) -> $1A. Trafiony wpis: override, licznik = 1, iy_06 b4.
; ---------------------------------------------------------------------
obj_13_level_change_corridor:
        bset    #5,OB_FLAGS(a2)
        move.b  #$1E,OB_W(a2)
        move.b  #$60,OB_H(a2)
        clr.w   tmp_06(a5)                      ; hl = 0
        bsr     check_collision_with_sonic
        bcs.s   .fin                            ; brak kolizji
        move.w  OB_X(a2),d1
        lsr.w   #5,d1                           ; E = (x << 3) >> 8 = x >> 5 (bajt)
        move.w  OB_Y(a2),d2
        lsr.w   #5,d2                           ; D = y >> 5 (bajt)
        lea     (COR_TAB-$10000)(a4),a0
        moveq   #5-1,d3                         ; b = 5
.each:  cmp.b   (a0)+,d1                        ; cp e (a0 -> blok Y)
        bne.s   .next
        cmp.b   (a0),d2                         ; cp d
        bne.s   .next
        move.b  1(a0),g_next_level_override_target(a5)
        move.b  #1,g_signpost_tickdown_counter(a5)
        bset    #4,iy_06(a5)
        bra.s   .fin
.next:  addq.l  #2,a0                           ; inc hl / inc hl (z bloku Y na nastepny wpis)
        dbf     d3,.each
.fin:   clr.w   OB_SPRITE(a2)                   ; (ix+15), (ix+16) = 0
        rts

; ---------------------------------------------------------------------
; obj_14_SCR_flamer_firing_right / obj_15_SCR_flamer_firing_left - miotacze ognia (rura strzela kula ognia w prawo / w lewo)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; wspolna czesc flamer_common (konczy sie rts)
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_14_SCR_flamer_firing_right 02:9BE8 (@common_entry 02:9BFC), objfunc_15 02:9C70
; Algorytm: co tick Vx = +$0180 (prawo) / -$0180 (lewo) i mapa kuli ($9C69 / $9C87); potem czesc wspolna (nizej).
; ---------------------------------------------------------------------
obj_14_SCR_flamer_firing_right:
        move.l  #$00018000,OB_VX(a2)            ; (ix+7..9) = $80, $01, $00
        move.w  #FLR_MAP,OB_SPRITE(a2)
        bra.s   flamer_common

obj_15_SCR_flamer_firing_left:
        move.l  #$FFFE8000,OB_VX(a2)            ; (ix+7..9) = $80, $FE, $FF
        move.w  #FLL_MAP,OB_SPRITE(a2)

; flamer_common - czesc wspolna miotaczy (@common_entry 02:9BFC)
;   Pola: P17/P18 = X poczatkowe (lo, hi), P19 = licznik cyklu ($F0 ticki), flagi b0 = zainicjowane.
;   Algorytm: b5; pierwszy tick: P17/P18 = X, SFX $18, b0. W/H = $06 x $08. P19 < $64: kolizja (offs 0/4) -> damage_sonic.
;   ++P19: < $64 -> koniec; < $F0 -> niewidoczny (mapa 0, Vx = 0); >= $F0 -> reset: sub X = 0, P19 = 0, X = P17/P18, SFX $18.
flamer_common:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.b  OB_X+1(a2),OB_P17(a2)           ; (ix+17) = (ix+2): X lo
        move.b  OB_X(a2),OB_P18(a2)             ; (ix+18) = (ix+3): X hi
        SFX     $18
        bset    #0,OB_FLAGS(a2)
.inited:
        move.b  #$06,OB_W(a2)
        move.b  #$08,OB_H(a2)
        cmp.b   #$64,OB_P19(a2)
        bcc.s   .imm                            ; P19 >= $64: niematerialny
        clr.b   tmp_06(a5)                      ; hl = $0400
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .imm
        bsr     damage_sonic
.imm:   addq.b  #1,OB_P19(a2)
        move.b  OB_P19(a2),d0
        cmp.b   #$64,d0
        bcs.s   .ret                            ; ret c
        cmp.b   #$F0,d0
        bcs.s   .invis
        clr.b   OB_X+2(a2)                      ; (ix+1) = 0
        clr.b   OB_P19(a2)
        move.b  OB_P17(a2),OB_X+1(a2)
        move.b  OB_P18(a2),OB_X(a2)
        SFX     $18
.ret:   rts
.invis: clr.w   OB_SPRITE(a2)                   ; @reset_x_pos_and_be_invisible 02:9C58
        clr.l   OB_VX(a2)
        rts

; ---------------------------------------------------------------------
; obj_16_SCR_ceiling_flamer - plomien z sufitu (4 sprite'y + kolizja o zmiennej wysokosci)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_00 = X, tmp_02 = Y, tmp_04 = 0 (LE), tmp_06 = ostatni dy / $0202; OB_SPRITE = 0
;   Niszczy : d0-d7/a0/a1/a3, flagi
;   Oryginal: objfunc_16_SCR_ceiling_flamer 02:9C8E-02:9D49 (+ dane 02:9D4A-02:9DF9)
; Pola: P17 = faza (licznik cyklu 256 tickow), flagi b0 = zainicjowane (X += $0C, Y += $12, faza = random_A).
; Algorytm: c = P17 >> 4 (0..15): wysokosc kolizji = tab[c]; wskaznik sekwencji = PTRLUT[c] (0 = nic nie rysuj i bez kolizji);
;   w sekwencji (32 B = 4 zestawy po 8 B) zestaw nr (P17 * 8) & $1F: 4 x (kafel, dy), kazdy przez draw_sprite (tmp_04 = 0,
;   tmp_06 = dy). Wysokosc != 0: kolizja (offs 2/2) -> damage_sonic. ++P17, SFX $17 przy P17 = $70.
; ---------------------------------------------------------------------
obj_16_SCR_ceiling_flamer:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        add.w   #$000C,OB_X(a2)                 ; X px += $0C (sub bez zmian)
        add.w   #$0012,OB_Y(a2)                 ; Y px += $12
        bsr     random_A
        move.b  d0,OB_P17(a2)                   ; faza
        bset    #0,OB_FLAGS(a2)
.inited:
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = X (LE)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = Y
        clr.w   tmp_04(a5)                      ; hl = 0
        moveq   #0,d1
        move.b  OB_P17(a2),d1
        lsr.b   #4,d1                           ; c = P17 >> 4
        lea     (CF_HEIGHTS-$10000)(a4),a0
        move.b  (a0,d1.w),OB_H(a2)              ; (ix+14) = wysokosc kolizji
        move.b  #$06,OB_W(a2)
        add.w   d1,d1                           ; e = 2c
        lea     (CF_PTRLUT-$10000)(a4),a0
        adda.w  d1,a0
        RDW_ROM a0,d3                           ; hl = PTRLUT[c]
        tst.w   d3
        beq.s   .skip                           ; 0: pomin rysowanie i kolizje
        move.b  OB_P17(a2),d0
        lsl.b   #3,d0
        and.w   #$1F,d0                         ; e = (P17 * 8) & $1F
        add.w   d0,d3
        lea     (a4,d3.w),a3                    ; wskaznik na pary (kafel, dy)
        moveq   #4-1,d5
.each:  move.b  (a3)+,d0                        ; kafel
        moveq   #0,d1
        move.b  (a3)+,d1                        ; dy (d = 0)
        move.b  d1,tmp_06(a5)                   ; (tmp_06) = de
        clr.b   tmp_07(a5)
        bsr     draw_sprite                     ; niszczy d0-d4/a0-a1; d5, a3 zachowane
        dbf     d5,.each
        tst.b   OB_H(a2)
        beq.s   .skip
        move.b  #$02,tmp_06(a5)                 ; hl = $0202
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .skip
        bsr     damage_sonic
.skip:  addq.b  #1,OB_P17(a2)
        clr.w   OB_SPRITE(a2)                   ; (ix+15), (ix+16) = 0
        cmp.b   #$70,OB_P17(a2)
        bne.s   .ret
        SFX     $17
.ret:   rts

; ---------------------------------------------------------------------
; Drzwi $17 / $18 / $19 / $1E (SBZ): wspolne procedury door_prep, door_push, door_window, door_opening, door_closing, door_epilogue.
; Pola: P17 = otwarcie (0 = zamkniete .. $30 = otwarte), P18/P19 = Y poczatkowe (LE), flagi b0 = zainicjowane, b1 = drzwi
;   "odwrocone" (blok nad drzwiami != $A3: tylko dla $1E, odwraca warunek przycisku).
; ---------------------------------------------------------------------

; ---------------------------------------------------------------------
; door_prep - W/H i pierwsza inicjacja drzwi
;   Wejscie : a2 = drzwi, a5, a4;  Wyjscie : OB_W = 4, OB_H = (3 - ((P17 >> 4) & 3)) * 16; pierwszy tick: X += $14 (blok $A3 nad
;             drzwiami) albo X += 4 i flagi b1; P18/P19 = Y (LE), flagi b0
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: door_common_prep 02:9ED4-02:9F2A
; ---------------------------------------------------------------------
door_prep:
        move.b  #$04,OB_W(a2)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        lsr.b   #4,d0
        and.w   #$0003,d0
        moveq   #3,d1
        sub.b   d0,d1
        lsl.b   #4,d1                           ; (3 - klatka) * 16
        move.b  d1,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .ret                            ; ret nz
        moveq   #0,d1                           ; BC = 0
        move.w  #$FFF0,d2                       ; DE = -16
        bsr     obj_tile_ptr                    ; a0 = blok nad drzwiami (niszczy d0, d3)
        moveq   #$14,d3                         ; DE = $0014
        cmp.b   #$A3,(a0)
        beq.s   .a3
        moveq   #$04,d3                         ; DE = $0004
        bset    #1,OB_FLAGS(a2)
.a3:    add.w   d3,OB_X(a2)                     ; X px += DE
        move.b  OB_Y+1(a2),OB_P18(a2)           ; (ix+18) = (ix+5)
        move.b  OB_Y(a2),OB_P19(a2)             ; (ix+19) = (ix+6)
        bset    #0,OB_FLAGS(a2)
.ret:   rts

; ---------------------------------------------------------------------
; door_push - pchniecie Sonica przez zamkniete (P17 < $28) drzwi
;   Wejscie : a2 = drzwi, a5;  Wyjscie : kolizja (offs 5/0): sonic_x = X + 5 (Sonic szedl w lewo) albo X - 20, Vx Sonica = 0;
;             tmp_06 = 5, tmp_07 = 0
;   Niszczy : d0-d2, flagi
;   Oryginal: fragment 02:9E01-02:9E32 (identyczny w $17, $18, $19, $1E)
; ---------------------------------------------------------------------
door_push:
        cmp.b   #$28,OB_P17(a2)
        bcc.s   .ret                            ; otwarte: bez kolizji
        move.b  #$05,tmp_06(a5)                 ; hl = $0005
        clr.b   tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret
        moveq   #$05,d0                         ; DE = 5
        tst.b   sonic_vel_x_hi(a5)
        bmi.s   .left                           ; jp m: Sonic szedl w lewo
        moveq   #-$14,d0                        ; DE = $FFEC
.left:  add.w   OB_X(a2),d0
        move.w  d0,sonic_x(a5)                  ; sub X Sonica bez zmian (zapis slowa hl)
        clr.l   sonic_vel_x(a5)                 ; sub, lo, hi = 0
.ret:   rts

; ---------------------------------------------------------------------
; door_window - otwiera drzwi, gdy Sonic jest w oknie; inaczej zamyka
;   Wejscie : a2 = drzwi, d5.w = przesuniecie lewej granicy (dodane do X), d6.w = przesuniecie prawej granicy, a5
;   Wyjscie : door_opening albo door_closing (P17, SFX $19)
;   Niszczy : d0-d1, flagi
;   Oryginal: fragmenty 02:9E33-02:9E78 ($17), 02:9F9C-02:9FE5 ($18), 02:A05F-02:A0A8 ($19)
; Warunek otwarcia (porownania 16-bit bez znaku): X + d5 < sonic_x <= X + d6 oraz Y - 32 < sonic_y <= Y + $50.
; ---------------------------------------------------------------------
door_window:
        move.w  OB_X(a2),d0
        add.w   d5,d0
        cmp.w   sonic_x(a5),d0
        bcc.s   .close                          ; hl >= de: zamykanie (jr nc)
        move.w  OB_X(a2),d0
        add.w   d6,d0
        cmp.w   sonic_x(a5),d0
        bcs.s   .close                          ; hl < de
        move.w  OB_Y(a2),d0
        sub.w   #$20,d0
        cmp.w   sonic_y(a5),d0
        bcc.s   .close
        move.w  OB_Y(a2),d0
        add.w   #$50,d0
        cmp.w   sonic_y(a5),d0
        bcs.s   .close
        bra.s   door_opening
.close: bra.s   door_closing

; door_opening - ++P17 do $30; SFX $19 przy starcie otwierania (02:9EB4)
door_opening:
        move.b  OB_P17(a2),d0
        cmp.b   #$30,d0
        bcc.s   .ret                            ; ret nc
        addq.b  #1,d0
        move.b  d0,OB_P17(a2)
        subq.b  #1,d0                           ; dec a
        bne.s   .ret
        SFX     $19
.ret:   rts

; door_closing - --P17 do 0; SFX $19 przy P17 = $2F (02:9EC4)
door_closing:
        move.b  OB_P17(a2),d0
        beq.s   .ret                            ; ret z
        subq.b  #1,d0
        move.b  d0,OB_P17(a2)
        cmp.b   #$2F,d0
        bne.s   .ret
        SFX     $19
.ret:   rts

; ---------------------------------------------------------------------
; door_epilogue - Y drzwi = Y poczatkowe - (P17 & $0F), mapa = baza + 18 * ((P17 >> 4) & 3)
;   Wejscie : a2 = drzwi, d2.w = baza map SMS, a5;  Wyjscie : OB_Y (sub bez zmian), OB_SPRITE
;   Niszczy : d0-d3, flagi
;   Oryginal: door_common_epilogue 02:9E7E-02:9EB3
; Uwaga: klatka 3 (drzwi calkiem otwarte) = baza + 54: tabele maja po 55 B, wiec 17 bajtow mapy to kod nastepnej funkcji
;   obiektu - model sprite'ow musi czytac prawdziwe bajty ROM spod tego adresu (docs/pelna-gra.md 2.8).
; ---------------------------------------------------------------------
door_epilogue:
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        move.w  d0,d1
        and.w   #$000F,d1                       ; c = P17 & $0F
        LDW_LEB OB_P18,a2,d3                    ; hl = P18/P19
        sub.w   d1,d3
        move.w  d3,OB_Y(a2)                     ; (ix+5), (ix+6)
        lsr.b   #4,d0
        and.w   #$0003,d0                       ; klatka
        move.w  d0,d1
        lsl.w   #4,d0
        add.w   d1,d1
        add.w   d1,d0                           ; 18 * klatka
        add.w   d2,d0
        move.w  d0,OB_SPRITE(a2)
        rts

; ---------------------------------------------------------------------
; obj_17_SCR_door_open_on_left / obj_18_SCR_door_open_on_right / obj_19_SCR_door_open_on_both_sides - drzwi otwierane
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; patrz procedury wspolne
;   Niszczy : d0-d6/a0, flagi
;   Oryginal: objfunc_17_SCR_door_open_on_left 02:9DFA, objfunc_18_SCR_door_open_on_right 02:9F62,
;             objfunc_19_SCR_door_open_on_both_sides 02:A025
; Algorytm: b5, door_prep, door_push, okno otwarcia (lewa/prawa granica X: $17 = X-$38..X, $18 = X-$10..X+$24,
;   $19 = X-$38..X+$24), epilog z mapa drzwi ($9F2B / $9FEE / $A0B1).
; ---------------------------------------------------------------------
obj_17_SCR_door_open_on_left:
        bset    #5,OB_FLAGS(a2)
        bsr     door_prep
        bsr     door_push
        move.w  #-$38,d5                        ; X + $FFC8
        moveq   #0,d6                           ; X
        bsr     door_window
        move.w  #DOOR_L_MAP,d2
        bra     door_epilogue

obj_18_SCR_door_open_on_right:
        bset    #5,OB_FLAGS(a2)
        bsr     door_prep
        bsr     door_push
        moveq   #-$10,d5                        ; X + $FFF0
        moveq   #$24,d6
        bsr     door_window
        move.w  #DOOR_R_MAP,d2
        bra     door_epilogue

obj_19_SCR_door_open_on_both_sides:
        bset    #5,OB_FLAGS(a2)
        bsr     door_prep
        bsr     door_push
        move.w  #-$38,d5
        moveq   #$24,d6
        bsr     door_window
        move.w  #DOOR_B_MAP,d2
        bra     door_epilogue

; ---------------------------------------------------------------------
; obj_1E_SCR_door_from_button - drzwi sterowane przyciskiem (g_level_button_toggled_on_mask, bit numeru poziomu)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_1E_SCR_door_from_button 02:A4AB-02:A519
; Algorytm: b5, door_prep, door_push. Bit przycisku (level_mask) & flagi b1 (odwrocone): b1 = 0: bit = 0 -> zamykanie, bit = 1 ->
;   otwieranie; b1 = 1: odwrotnie. Otwieranie: P17 < $30 -> P17 += 2; zamykanie: P17 != 0 -> P17 -= 2 (bez SFX). Epilog z mapa $A51A.
; ---------------------------------------------------------------------
obj_1E_SCR_door_from_button:
        bset    #5,OB_FLAGS(a2)
        bsr     door_prep
        bsr     door_push
        lea     g_level_button_toggled_on_mask(a5),a0
        bsr     level_mask                      ; a0 = bajt, d1.b = maska bitu poziomu
        move.b  (a0),d0
        and.b   d1,d0                           ; Z = bit przycisku zgaszony
        btst    #1,OB_FLAGS(a2)
        beq.s   .normal
        tst.b   d0                              ; b1 = 1: bit ustawiony -> zamykanie, zgaszony -> otwieranie
        bne.s   .closing
        bra.s   .opening
.normal:
        tst.b   d0                              ; b1 = 0: bit zgaszony -> zamykanie
        beq.s   .closing
.opening:
        move.b  OB_P17(a2),d0
        cmp.b   #$30,d0
        bcc.s   .epi                            ; >= $30: bez zmian
        addq.b  #2,d0
        move.b  d0,OB_P17(a2)
        bra.s   .epi
.closing:
        move.b  OB_P17(a2),d0
        beq.s   .epi
        subq.b  #2,d0
        move.b  d0,OB_P17(a2)
.epi:   move.w  #DOOR_BTN_MAP,d2
        bra     door_epilogue

; ---------------------------------------------------------------------
; obj_1A_SCR_zapper - zapper (luk elektryczny): cykl $A0 tickow, w fazie $64..$9F rani
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_1A_SCR_zapper 02:A0E8-02:A166 (dane 02:A167-02:A1A9)
; Pola: P17 = faza (0..$9F), flagi b0 = zainicjowane (X += $18, Y += $10).
; Algorytm: b5, W/H = $30 x $10. P17 >= $64: SFX $13 dokladnie przy $64, kolizja (offs 0/0) -> damage_sonic, animacja "zapping"
;   ($A167). P17 < $46: mapa 0; $46..$63: animacja "warning" ($A16E). ++P17, przy >= $A0: 0. Mapy $A173 (4 klatki).
; ---------------------------------------------------------------------
obj_1A_SCR_zapper:
        bset    #5,OB_FLAGS(a2)
        move.b  #$30,OB_W(a2)
        move.b  #$10,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        add.w   #$0018,OB_X(a2)
        add.w   #$0010,OB_Y(a2)
        bset    #0,OB_FLAGS(a2)
.inited:
        move.b  OB_P17(a2),d0
        cmp.b   #$64,d0
        bcs.s   .nodmg
        bne.s   .nosfx
        SFX     $13
.nosfx: clr.w   tmp_06(a5)                      ; hl = 0
        bsr     check_collision_with_sonic
        bcs.s   .noh
        bsr     damage_sonic
.noh:   move.w  #ZAP_ANIM_ON,d1
        bra.s   .anim
.nodmg: cmp.b   #$46,d0
        bcc.s   .warn
        clr.w   OB_SPRITE(a2)                   ; za wczesnie na ostrzezenie: niewidoczny
        bra.s   .upd
.warn:  move.w  #ZAP_ANIM_WARN,d1
.anim:  move.w  #ZAP_MAP,d2
        bsr     do_framed_animation
.upd:   addq.b  #1,OB_P17(a2)
        cmp.b   #$A0,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_1B_badnik_ballhog - Ballhog: skacze, rzuca bomby ($1C)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_00 = 0, tmp_01 = $0E (przesuniecie wybuchu), tmp_06/07 = $03/$08
;   Niszczy : d0-d7/a0-a1, flagi
;   Oryginal: objfunc_1B_badnik_ballhog 02:A1AA-02:A2D1 (dane 02:A2D2-02:A33B)
; Pola: P17 = licznik (mod 256): $EB = animacja ataku (P22 = 0), $ED = rzut bomby; P22/P23 = animacja.
; Algorytm: W/H = $0A x $20, kolizja (offs 3/8) -> enemy_touched_sonic (wybuch o (0, $0E)). Vy = +1 px. Sonic z prawej, gdy
;   sonic_x + $0C >= X + $0A. Animacja: P17 < $EB skoki ($A2D2), inaczej atak ($A2D7); mapy lewa $A2DA / prawa $A30B.
;   P17 = $ED: spawn_object -> bomba $1C (X, Y + 6, Vx = -1 / +1 px, Vy = +1 px, P17/P22/P23 = 0). ++P17.
; Rejestry: d5 = baza map, d6 = Vx bomby (long).
; ---------------------------------------------------------------------
obj_1B_badnik_ballhog:
        move.b  #$0A,OB_W(a2)
        move.b  #$20,OB_H(a2)
        move.b  #$03,tmp_06(a5)                 ; hl = $0803
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d7                              ; C przed zapisem tmp_00 (clr zmienia flagi)
        clr.b   tmp_00(a5)                      ; hl = $0E00
        move.b  #$0E,tmp_01(a5)
        tst.b   d7
        bne.s   .nohit
        bsr     enemy_touched_sonic
.nohit: move.l  #$00010000,OB_VY(a2)            ; (ix+10..12) = $00, $01, $00
        move.w  OB_X(a2),d2
        add.w   #$000A,d2                       ; de = X + $0A
        move.w  sonic_x(a5),d3
        add.w   #$000C,d3                       ; hl = sonic_x + $0C
        cmp.w   d2,d3
        bcc.s   .right                          ; hl >= de: Sonic z prawej
        move.w  #BH_MAP_L,d5
        move.l  #$FFFF0000,d6                   ; Vx bomby = -1 px
        bra.s   .common
.right: move.w  #BH_MAP_R,d5
        move.l  #$00010000,d6                   ; Vx bomby = +1 px
.common:
        move.w  #BH_ANIM_HOP,d1
        move.b  OB_P17(a2),d0
        cmp.b   #$EB,d0
        bcs.s   .sel                            ; < $EB: skoki
        bne.s   .att
        clr.b   OB_P22(a2)                      ; == $EB: animacja ataku od poczatku
.att:   move.w  #BH_ANIM_ATT,d1
.sel:   move.w  d5,d2
        bsr     do_framed_animation             ; niszczy d0-d4/a0 (d5, d6 zachowane)
        cmp.b   #$ED,OB_P17(a2)
        bne.s   .inc
        bsr     spawn_object                    ; C = 1: brak miejsca; inaczej a1 = slot
        bcs.s   .inc
        move.b  #$1C,OB_TYPE(a1)
        clr.b   OB_X+2(a1)                      ; (ix+1) = 0
        move.w  OB_X(a2),OB_X(a1)
        clr.b   OB_Y+2(a1)                      ; (ix+4) = 0
        move.w  OB_Y(a2),d0
        addq.w  #6,d0
        move.w  d0,OB_Y(a1)                     ; Y + 6
        clr.b   OB_P17(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        move.l  d6,OB_VX(a1)
        move.l  #$00010000,OB_VY(a1)
.inc:   addq.b  #1,OB_P17(a2)
        rts

; ---------------------------------------------------------------------
; obj_1C_badnik_ballhog_bomb - bomba Ballhoga: leci, odbija sie od ziemi, wybucha po $82 tickach
;   Wejscie : a2 = rekord (slot utworzony przez $1B), a5, a4
;   Wyjscie : a2 bez zmian; po $A5 tickach typ $FF
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_1C_badnik_ballhog_bomb 02:A33C-02:A3B0 (dane 02:A3B1-02:A3F7)
; Algorytm: b5 skasowany (kolizja z mapa), W/H = $0A x $0F, kolizja (offs 1/1) -> damage_sonic. Na ziemi (flagi b7): Vy = -3 px.
;   Vy += $001F (grawitacja). P17 < $82: animacja lotu ($A3B1); $82: P22 = 0 i SFX 1, potem animacja wybuchu ($A3B4).
;   ++P17; P17 >= $A5: typ $FF.
; ---------------------------------------------------------------------
obj_1C_badnik_ballhog_bomb:
        bclr    #5,OB_FLAGS(a2)
        move.b  #$0A,OB_W(a2)
        move.b  #$0F,OB_H(a2)
        move.b  #$01,tmp_06(a5)                 ; hl = $0101
        move.b  #$01,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nodmg
        bsr     damage_sonic
.nodmg: btst    #7,OB_FLAGS(a2)
        beq.s   .noground
        move.l  #$FFFD0000,OB_VY(a2)            ; (ix+10..12) = $00, $FD, $FF
.noground:
        add.l   #$00001F00,OB_VY(a2)            ; hl + $001F, adc a,0
        move.b  OB_P17(a2),d0
        cmp.b   #$82,d0
        bcc.s   .explode
        move.w  #BB_ANIM_N,d1
        bra.s   .anim
.explode:
        bne.s   .nosfx
        clr.b   OB_P22(a2)
        SFX     $01
.nosfx: move.w  #BB_ANIM_X,d1
.anim:  move.w  #BB_MAP,d2
        bsr     do_framed_animation
        addq.b  #1,OB_P17(a2)
        cmp.b   #$A5,OB_P17(a2)
        bcs.s   .ret
        move.b  #$FF,OB_TYPE(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_1F_badnik_caterkiller - Caterkiller: 4 czlony rysowane draw_sprite, wijacy sie ruch
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_00 = X (LE) albo 0, tmp_02 = Y (LE), tmp_04/06 = parametry ostatniego draw_sprite / kolizji
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_1F_badnik_caterkiller 02:A551-02:A6B8 (dane 02:A6B9-02:A7EC)
; Pola: P17 = indeks fazy (0..$15, w tabelach slowa: *2), P18..P20 = 24-bit akumulator Y czlonow "poza linia" (P19/P20 =
;   przesuniecie Y: LE), P21 = licznik okresow (zwrot co $14), flagi b1 = jedzie w prawo.
; Algorytm: W/H = $06 x $10. W parzystym ticku (g_global_tick_counter & 1 = 0): X (24-bit, w 1/256 px) += dx[P17] (tabela wg zwrotu),
;   akumulator Y += dy[P17]; P20 = znak. Potem tmp_00/02 = X/Y, 4 x draw_sprite (czlony naprzemian "poza linia" z dy = P19/P20 i "w linii"
;   z dy = 0; tmp_04 = przesuniecie X z tablicy offs + 22 * numer czlonu): lewo kafle $24 $26 $26 $26, prawo $2A $28 $28 $28.
;   Lewo: kolizja glowy (offs 2/8, W $06): trafienie -> enemy_touched_sonic (wybuch (0,0)); inaczej kolizja ciala (W $16, offs 6/8) ->
;   damage_sonic. Prawo: kolizja glowy (W $10, offs 1/4) -> damage_sonic; inaczej kolizja ciala (W $16, offs $10/4) -> enemy_touched_sonic.
;   Vy lo = 1. W parzystym ticku ++P17 (>= $16: 0, ++P21 >= $14: 0 i flagi b1 ^= 1).
; ---------------------------------------------------------------------
obj_1F_badnik_caterkiller:
        move.b  #$06,OB_W(a2)
        move.b  #$10,OB_H(a2)
        btst    #0,g_global_tick_counter_lo(a5)
        bne     .notick
        lea     (CK_DX_L-$10000)(a4),a0
        btst    #1,OB_FLAGS(a2)
        beq.s   .tl
        lea     (CK_DX_R-$10000)(a4),a0
.tl:    moveq   #0,d2
        move.b  OB_P17(a2),d2
        add.b   d2,d2                           ; sla e (8 bitow)
        adda.w  d2,a0
        RDW_ROM a0,d1                           ; bc = dx (slowo ze znakiem, jednostka 1/256 px)
        move.w  d1,d3
        ext.l   d3
        lsl.l   #8,d3                           ; do skali p24 w longu
        add.l   d3,OB_X(a2)                     ; 24-bit: sub, lo, hi += znak-rozszerzone bc
        lea     (CK_DY-$10000)(a4),a0
        adda.w  d2,a0
        RDW_ROM a0,d1                           ; de = podwojona delta Y
        LDW_LEB OB_P18,a2,d3                    ; hl = (ix+18, ix+19)
        add.w   d1,d3
        STW_LEB d3,OB_P18,a2
        moveq   #0,d4
        tst.w   d3
        bpl.s   .ypos
        moveq   #-1,d4
.ypos:  move.b  d4,OB_P20(a2)                   ; (ix+20) = znak
.notick:
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        btst    #1,OB_FLAGS(a2)
        bne     .right
        lea     (CK_OFS_L-$10000)(a4),a3
        adda.w  d0,a3
        moveq   #$24,d0
        bsr     ck_draw_out
        moveq   #$26,d0
        bsr     ck_draw_in
        moveq   #$26,d0
        bsr     ck_draw_out
        moveq   #$26,d0
        bsr     ck_draw_in
        move.b  #$06,OB_W(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0802
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d7
        clr.w   tmp_00(a5)                      ; hl = 0
        tst.b   d7
        bne.s   .lnt
        bsr     enemy_touched_sonic
        bra.s   .upd
.lnt:   move.b  #$16,OB_W(a2)
        move.b  #$06,tmp_06(a5)                 ; hl = $0806
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .upd
        bsr     damage_sonic
        bra.s   .upd
.right: lea     (CK_OFS_R-$10000)(a4),a3
        adda.w  d0,a3
        moveq   #$2A,d0
        bsr     ck_draw_out
        moveq   #$28,d0
        bsr     ck_draw_in
        moveq   #$28,d0
        bsr     ck_draw_out
        moveq   #$28,d0
        bsr     ck_draw_in
        move.b  #$10,OB_W(a2)
        move.b  #$01,tmp_06(a5)                 ; hl = $0401
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .rnt
        bsr     damage_sonic
        bra.s   .upd
.rnt:   move.b  #$16,OB_W(a2)
        move.b  #$10,tmp_06(a5)                 ; hl = $0410
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d7
        clr.w   tmp_00(a5)                      ; hl = 0
        tst.b   d7
        bne.s   .upd
        bsr     enemy_touched_sonic
.upd:   move.b  #$01,OB_VY+1(a2)                ; (ix+11) = 1
        btst    #0,g_global_tick_counter_lo(a5)
        bne.s   .ret
        addq.b  #1,OB_P17(a2)
        cmp.b   #$16,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
        addq.b  #1,OB_P21(a2)
        cmp.b   #$14,OB_P21(a2)
        bcs.s   .ret
        clr.b   OB_P21(a2)
        eor.b   #$02,OB_FLAGS(a2)               ; zmiana zwrotu
.ret:   rts

; ck_draw_out / ck_draw_in - czlon Caterkillera: kafel d0.b, przesuniecie X z (a3), potem a3 += $16
;   Wejscie : d0.b = kafel, a3 = wskaznik na bajt tablicy offsetow (obraz ROM), a2, a5, tmp_00/02 = pozycja
;   Wyjscie : tmp_04 = (a3) (LE), tmp_06 = (P19, P20) "poza linia" albo 0 "w linii"; a3 += $16
;   Niszczy : d0-d4/a0-a1, flagi (d5-d7 zachowane przez draw_sprite)
;   Oryginal: @fn_draw_sprite_out_of_line 02:A688, @fn_draw_sprite_in_line 02:A6A2
ck_draw_out:
        move.b  (a3),tmp_04(a5)                 ; e = (hl), d = 0
        clr.b   tmp_05(a5)
        move.b  OB_P19(a2),tmp_06(a5)           ; (tmp_06) = (ix+19, ix+20)
        move.b  OB_P20(a2),tmp_07(a5)
        bsr     draw_sprite
        lea     $16(a3),a3
        rts
ck_draw_in:
        move.b  (a3),tmp_04(a5)
        clr.b   tmp_05(a5)
        clr.w   tmp_06(a5)                      ; hl = 0
        bsr     draw_sprite
        lea     $16(a3),a3
        rts

; ---------------------------------------------------------------------
; obj_22_SCR_boss - scenka SBZ3: Robotnik ucieka na platforme-winde, Sonic wjezdza za nim, koniec aktu
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; stan wg faz (flagi b0..b4): kamera, wejscie wymuszone ($FF), pozycje Sonica, licznik tabliczki
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_22_SCR_boss 02:A7ED-02:A9B6 (dane 02:A9B7-02:A9C6)
; Pola: P17 = licznik (wjazd/zjazd platformy, $C0), flagi: b0 = zainicjowane, b1 = Robotnik dobiegl do platformy, b2 = platforma
;   wjechala (P17 = $C0), b3 = platforma zjechala (P17 = 0), b4 = Sonic na platformie i koniec aktu.
; Algorytm: W/H = $1E x $2F.
;   Start: limity kamery X $0340/$0540, Y = biezaca kamera Y, cel kamery Y $0220, grafika Robotnika (art_load_common ARTK_ROBO),
;     paleta bossa (ROM_PAL2_BOSS), muzyka $0B.
;   Faza 1 (b1 = 0): limit X0 = kamera X; animacja biegu ($A9B7, mapy Robotnika $BAF9); Vx = Vx Sonica + 1 px (gdy Robotnik < $40 px
;     przed nim i Sonic nie biegnie w lewo) albo +0,5 px. X >= $05A0: stoi, Vx Sonica = 0, b1.
;   Faza 2 (b2 = 0): cel kamery ($0530, $0220), wejscie $FF, X = $05A0, mapa Robotnika, ++P17 do $C0 -> b2.
;   Faza 3 (b3 = 0): wejscie $FF, mapa 0 (Robotnik znika), --P17 do 0 -> b3.
;   Faza 4 (b4 = 0): Sonic w oknie X ($0596..$05C0] (przy P17 = 0 dodatkowo Y >= $028D): przyklejony do platformy (flagi $80,
;     X = $05A0, Y = $028E - P17, Vy = odbicie), ++P17; P17 = $C0: Sonic X = kamera X + $100, b4, muzyka $09, licznik tabliczki $A0,
;     iy_06 b1 (koniec aktu, bez rysowania). Po b4: --P17 do 0.
;   Rysowanie platformy ($A9C0, draw_sprite_string): Y = $0280 - P17 (w obiekcie), ekran = ($02AF - P17 - kamera Y, $05A0 - kamera X);
;     SFX $19 gdy (P17 & $1F) = $0F.
; ---------------------------------------------------------------------
obj_22_SCR_boss:
        move.b  #$1E,OB_W(a2)
        move.b  #$2F,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.w  #$0340,g_level_limit_x0(a5)
        move.w  #$0540,g_level_limit_x1(a5)
        move.w  g_level_scroll_y_pix_lo(a5),d0
        move.w  d0,g_level_limit_y0(a5)
        move.w  d0,g_level_limit_y1(a5)
        move.w  #$0220,g_level_camera_lock_towards_y(a5)
        moveq   #ARTK_ROBO,d0
        bsr     art_load_common                 ; load_art ART_0C_EF3F (w funkcji obiektu: IRQ jak boss)
        moveq   #2,d0                           ; paleta sprite'ow
        move.w  #ROM_PAL2_BOSS,d1
        bsr     palette_signal
        MUSIC   $0B
        bset    #0,OB_FLAGS(a2)
.inited:
        btst    #1,OB_FLAGS(a2)
        bne     .fin
        move.w  g_level_scroll_x_pix_lo(a5),g_level_limit_x0(a5)
        move.w  #SCR_RUN_ANIM,d1
        move.w  #ROBO_MAP,d2
        bsr     do_framed_animation
        move.w  OB_X(a2),d3
        sub.w   sonic_x(a5),d3                  ; hl = X Robotnika - X Sonica
        move.b  sonic_vel_x_sub(a5),d1          ; c
        move.b  sonic_vel_x_lo(a5),d4           ; b
        bmi.s   .left                           ; bit 7,b: Sonic biegnie w lewo
        cmp.w   #$0040,d3                       ; xor a / sbc hl,de(=$40): C gdy hl < $40
        bcs.s   .keep
.left:  move.b  #$80,d1                         ; bc = $FF80
        moveq   #-1,d4
.keep:  addq.b  #1,d4                           ; inc b
        move.b  d1,OB_VX+2(a2)                  ; (ix+7) = c
        move.b  d4,OB_VX+1(a2)                  ; (ix+8) = b
        clr.b   OB_VX(a2)                       ; (ix+9) = a = 0
        cmp.w   #$05A0,OB_X(a2)
        bcs     .draw                           ; X < $05A0: biegnie dalej
        clr.b   OB_VX+2(a2)                     ; (ix+7) = 0
        clr.b   OB_VX+1(a2)                     ; (ix+8) = 0
        clr.l   sonic_vel_x(a5)                 ; Vx Sonica = 0 (sub, lo, hi)
        bset    #1,OB_FLAGS(a2)
        bra     .draw
.fin:   btst    #2,OB_FLAGS(a2)
        bne.s   .rode
        move.w  #$0530,d3                       ; hl: cel X kamery
        move.w  #$0220,d2                       ; de: cel Y kamery
        bsr     set_locked_camera_target
        move.b  #$FF,g_inputs_player_1(a5)
        clr.b   OB_X+2(a2)                      ; (ix+1) = 0
        move.w  #$05A0,OB_X(a2)
        move.w  #ROBO_MAP,OB_SPRITE(a2)
        addq.b  #1,OB_P17(a2)
        cmp.b   #$C0,OB_P17(a2)
        bcs     .draw
        bset    #2,OB_FLAGS(a2)
        bra     .draw
.rode:  btst    #3,OB_FLAGS(a2)
        bne.s   .lowered
        move.b  #$FF,g_inputs_player_1(a5)
        clr.w   OB_SPRITE(a2)
        subq.b  #1,OB_P17(a2)
        bne     .draw
        bset    #3,OB_FLAGS(a2)
        bra     .draw
.lowered:
        btst    #4,OB_FLAGS(a2)
        bne     .landed
        move.w  sonic_x(a5),d2
        move.w  #$0596,d0
        cmp.w   d2,d0
        bcc     .draw                           ; $0596 >= sonic_x: poza oknem
        move.w  #$05C0,d0
        cmp.w   d2,d0
        bcs     .draw                           ; $05C0 < sonic_x
        move.b  OB_P17(a2),d0
        bne.s   .notbot                         ; or (ix+17)
        cmp.w   #$028D,sonic_y(a5)              ; platforma na dole: Sonic musi byc nisko
        bcs     .draw
        clr.l   sonic_vel_x(a5)
.notbot:
        move.b  #$80,sonic_flags_ix_24(a5)
        move.w  #$05A0,sonic_x(a5)
        move.b  #$FF,g_inputs_player_1(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        move.w  #$028E,d1
        sub.w   d0,d1
        clr.b   sonic_y_sub(a5)
        move.w  d1,sonic_y(a5)
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)
        addq.b  #1,OB_P17(a2)
        cmp.b   #$C0,OB_P17(a2)
        bne.s   .draw
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   #$0100,d0                       ; inc h
        move.w  d0,sonic_x(a5)
        bset    #4,OB_FLAGS(a2)
        MUSIC   $09
        move.b  #$A0,g_signpost_tickdown_counter(a5)
        bset    #1,iy_06(a5)                    ; koniec aktu: Sonic idzie w prawo
        rts
.landed:
        tst.b   OB_P17(a2)
        beq.s   .draw
        subq.b  #1,OB_P17(a2)
.draw:  moveq   #0,d0
        move.b  OB_P17(a2),d0
        move.w  #$0280,d1
        sub.w   d0,d1
        clr.b   OB_Y+2(a2)                      ; (ix+4) = 0
        move.w  d1,OB_Y(a2)
        move.w  #$02AF,d2
        sub.w   d0,d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; DE = Y ekranowe
        move.w  #$05A0,d3
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; HL = X ekranowe
        move.w  #SCR_PLAT_MAP,d1
        bsr     draw_sprite_string
        move.b  OB_P17(a2),d0
        and.b   #$1F,d0
        cmp.b   #$0F,d0
        bne.s   .ret
        SFX     $19
.ret:   rts

; ---------------------------------------------------------------------
; spx_0B_teleport - blok specjalny 0B (SBZ2: $14/$15, SKY3): rozpoczyna teleport Sonica
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : gdy iy_06 b4 = 0, Sonic na srodkowej polowie bloku ((x + $0C) & $1F w [8, $18)) i blok ((x + $0C) >> 5, (y + $10) >> 5)
;             na liscie: g_teleport_spec_dest_ptr = adres SMS pola "cel X" wpisu, g_teleport_start_countdown_timer = $50, SFX 6
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_00_sonic@special_0B_teleport 01:55EB-01:5642, tablica 01:5643 (5 x (bx, by, cel X, cel Y, poziom))
; Tablica: (52, 60) -> (52, 47) ten sam; (25, 58) -> (25, 4) ten sam; (14, 58) -> $16; (27, 50) -> $17; (47, 12) -> $FF (nast. poziom).
; ---------------------------------------------------------------------
spx_0B_teleport:
        btst    #4,iy_06(a5)
        bne.s   .ret                            ; teleport w toku
        move.b  sonic_x_lo(a5),d0
        add.b   #$0C,d0
        and.b   #$1F,d0
        cmp.b   #$08,d0
        bcs.s   .ret
        cmp.b   #$18,d0
        bcc.s   .ret
        move.w  sonic_x(a5),d1
        add.w   #$000C,d1
        lsr.w   #5,d1                           ; e = (x + $0C) >> 5
        move.w  sonic_y(a5),d2
        add.w   #$0010,d2
        lsr.w   #5,d2                           ; d = (y + $10) >> 5
        lea     TELE_SPECS(a4),a0
        move.w  #TELE_SPECS,d3                  ; hl (adres SMS) do zapisu wskaznika
        moveq   #5-1,d0
.find:  cmp.b   (a0),d1
        bne.s   .not
        cmp.b   1(a0),d2
        bne.s   .not
        addq.w  #2,d3                           ; hl za (bx, by)
        move.w  d3,g_teleport_spec_dest_ptr(a5)
        move.b  #$50,g_teleport_start_countdown_timer(a5)
        SFX     $06
.ret:   rts
.not:   addq.l  #5,a0
        addq.w  #5,d3
        dbf     d0,.find
        rts

; ---------------------------------------------------------------------
; sonic_do_teleport - @do_teleport: koniec odliczania teleportu Sonica (wolane z funkcji Sonica, potem rts funkcji)
;   Wejscie : a2 = Sonic, a5, a4; g_teleport_spec_dest_ptr = adres SMS wpisu (cel X, cel Y, poziom)
;   Wyjscie : poziom 0 (ten sam): sonic_x = cel X * 32 + 8, sonic_y = cel Y * 32, subpiksele 0;
;             poziom > 0 i < $80: g_next_level_override_target = poziom, iy_06 b4, licznik tabliczki = 1;
;             poziom >= $80 ($FF): iy_0D b2 (nastepny g_level), licznik tabliczki = 1
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_00_sonic@do_teleport 01:5142-01:5192
; ---------------------------------------------------------------------
sonic_do_teleport:
        move.w  g_teleport_spec_dest_ptr(a5),d0
        lea     (a4,d0.w),a0                    ; slowo ze znakiem: adres < $8000
        moveq   #0,d1
        move.b  (a0)+,d1                        ; b = cel X
        moveq   #0,d2
        move.b  (a0)+,d2                        ; c = cel Y
        move.b  (a0),d0                         ; a = poziom
        beq.s   .same
        bmi.s   .next
        move.b  d0,g_next_level_override_target(a5)
        bset    #4,iy_06(a5)
        bra.s   .tick
.next:  bset    #2,iy_0D(a5)
.tick:  move.b  #$01,g_signpost_tickdown_counter(a5)
        rts
.same:  lsl.w   #5,d1                           ; x = cel X * 32 (b < 256: 16-bitowo)
        addq.w  #8,d1
        move.w  d1,sonic_x(a5)
        lsl.w   #5,d2
        move.w  d2,sonic_y(a5)
        clr.b   sonic_x_sub(a5)
        clr.b   sonic_y_sub(a5)
        rts
