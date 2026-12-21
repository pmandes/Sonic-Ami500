; =====================================================================
; objs_jun.s - strefa JUN (Jungle): platforma spadajaca $0C, Newtron $11, platformy w dol $27/$28, kloda $29,
;              bomba $2B i boss JUN3 $2C - E4
;
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA prediet.asm; tylko odnosniki): objfunc_0C_platform_fall_on_touch
; 01:6A47, objfunc_11_badnik_newtron 01:6F08, objfunc_27_platform_downwards_tall 01:7E02 (+ platform_downwards_common 01:7E3C),
; objfunc_28_platform_downwards_wide 01:7E9B, objfunc_29_log 01:7EE6 (+ log_obj_continue 02:8003), objfunc_2C_JUN3_boss 02:8053
; i objfunc_2B_JUN3_boss_bomb 02:8218. Chopper $26 (objs_bri.s), kapsula i zwierzeta (objs_ghz.s) sa gotowe.
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Rejestry Z80: A = d0.b, BC = d1.w,
; DE = d2.w, HL = d3.w (jak w common.s). Pola prywatne SMS +17..+23 = OB_P17..OB_P23 pod nieparzystymi adresami natywnymi
; (OB_P18 = 23, OB_P20 = 25, ...): slowa LE bajtami (LDW_LEB / STW_LEB), nigdy move.w.
; Predkosci i pozycje 24-bit = long wyrownany do lewej (hi:lo:sub:0), np. Vy = +$000080 (sub $80) = $00008000.
; Dane banku 2 (adresy SMS >= $8000: kloda, boss, bomba) czytane przez (a4,dn.w) ze slowem ze znakiem albo
; lea (ADRES-$10000)(a4),an (docs/pelna-gra.md 1.4). Mapy sprite'ow sa tylko wskaznikami SMS w OB_SPRITE.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_0C_platform_fall_on_touch
        xdef    obj_11_badnik_newtron
        xdef    obj_27_platform_downwards_tall
        xdef    obj_28_platform_downwards_wide
        xdef    obj_29_log
        xdef    obj_2B_JUN3_boss_bomb
        xdef    obj_2C_JUN3_boss
        xref    check_collision_with_sonic      ; common.s
        xref    enemy_touched_sonic             ; common.s
        xref    do_framed_animation             ; common.s
        xref    put_sonic_on_platform           ; common.s
        xref    spawn_object                    ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    random_A                        ; irq.s
        xref    obj_tile_ptr                    ; motion.s
        xref    palette_signal                  ; palette.s
        xref    set_locked_camera_target        ; boss.s
        xref    move_locked_camera_towards_target ; boss.s
        xref    art_load_common                 ; boss.s
        xref    boss_generic_update_8hp         ; boss.s
        xref    boss_render_jet_engine_flame    ; boss.s
        xref    snd_event                       ; snd.s (makra SFX / MUSIC)

; --- dane w ROM-ie (adresy SMS) ---
JP_MAP_GHZ      equ     $6911                   ; 01:6911 SPRITEMAP_platform_GHZ
JP_MAP_JUN      equ     $6923                   ; 01:6923 SPRITEMAP_platform_JUN
NT_MAP          equ     $6FED                   ; 01:6FED SPRITEMAP_newtron
PDT_MAP         equ     $7E89                   ; 01:7E89 SPRITEMAP_platform_downwards_tall
PDW_MAP         equ     $7ED9                   ; 01:7ED9 SPRITEMAP_platform_downwards_wide
LOG_OFFS        equ     $8019                   ; 02:8019 OFFSTAB_log_frame_offsets (9 B)
LOG_MAP         equ     $8022                   ; 02:8022 SPRITEMAP_log (3 klatki po 18 B)
BOSS_MAP_L      equ     $81F4                   ; 02:81F4 SPRTAB_JUN3_boss_facing_left
BOSS_MAP_R      equ     $8206                   ; 02:8206 SPRTAB_JUN3_boss_facing_right
BOMB_SEQ_N      equ     $82C1                   ; 02:82C1 LUT_JUN3_boss_bomb_anim_sequence_normal
BOMB_SEQ_X      equ     $82C6                   ; 02:82C6 LUT_JUN3_boss_bomb_anim_sequence_explosion
BOMB_MAP        equ     $82CD                   ; 02:82CD SPRTAB_JUN3_boss_bomb
BOMB_MAP_X      equ     $A3BB                   ; 02:A3BB SPRTAB_ballhog_bomb (klatki wybuchu)

        section code,code

; ---------------------------------------------------------------------
; obj_0C_platform_fall_on_touch - platforma, ktora spada po dotknieciu (JUN2; mapa wg strefy)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_0C_platform_fall_on_touch 01:6A47-01:6AC0
; Pola: P22 = 1 po pierwszym dotknieciu (do konca zycia obiektu), P23 = licznik opoznienia (P23 += P22 co tick).
; Algorytm: b5 (bez kolizji z mapa), W/H = $1A x $10. P23 += P22; gdy P23 >= $18: Vy += $0040 (24 bity, spadanie
;   przyspiesza). Gdy Vy Sonica >= 0 i kolizja (offs +6/+8): P22 = 1 i Sonic na platformie (BC = $10, DE = Vy lo:sub).
;   Mapa: g_tile_flags_index = 0 -> GHZ, inaczej JUN. Usuniecie (typ $FF), gdy kamera Y + $C0 < Y platformy.
; ---------------------------------------------------------------------
obj_0C_platform_fall_on_touch:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        move.b  OB_P22(a2),d0
        add.b   d0,OB_P23(a2)                   ; P23 += P22 (pozniej testowane jako A)
        cmpi.b  #$18,OB_P23(a2)
        bcs.s   .nofall                         ; P23 < $18: opoznienie trwa
        add.l   #$00004000,OB_VY(a2)            ; Vy += $0040 (sub += $40; przeniesienie do lo/hi jak adc a,d)
.nofall:
        move.b  #$1A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .sprite                         ; Sonic leci w gore: bez kolizji
        move.b  #$06,tmp_06(a5)                 ; hl = $0806: L = 6 -> tmp_06, H = 8 -> tmp_07
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .sprite                         ; C = 1: brak kolizji
        move.b  #$01,OB_P22(a2)                 ; dotkniecie: odliczanie opoznienia rusza
        moveq   #$10,d1                         ; BC = $0010
        move.l  OB_VY(a2),d2
        lsr.l   #8,d2                           ; DE = (ix+10, ix+11) = lo:sub Vy
        bsr     put_sonic_on_platform
.sprite:
        move.w  #JP_MAP_GHZ,d0                  ; hl = SPRITEMAP_platform_GHZ
        tst.b   g_tile_flags_index(a5)
        beq.s   .setmap
        move.w  #JP_MAP_JUN,d0                  ; strefy inne niz GHZ: mapa JUN
.setmap:
        move.w  d0,OB_SPRITE(a2)
        move.w  g_level_scroll_y_pix_lo(a5),d0
        add.w   #$00C0,d0                       ; hl = kamera Y + $C0
        cmp.w   OB_Y(a2),d0                     ; and a / sbc hl,de: C gdy hl < Y
        bcc.s   .ret                            ; ret nc: platforma jeszcze w oknie
        move.b  #$FF,OB_TYPE(a2)                ; spadla pod ekran: slot wolny
.ret:   rts

; ---------------------------------------------------------------------
; obj_11_badnik_newtron - Newtron: chowa sie, pojawia, strzela kula ognia i znika (bez kolizji z mapa)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_11_badnik_newtron 01:6F08-01:6FEC
; Pola: P17 = stan (0 i 2: czekanie z miganiem mapy co tick, 1: widoczny i strzal, 3: ukryty), P23 = licznik stanu.
; Algorytm: b5, W/H = $0C x $14. Stany 0 i 2: mapa $6FED w parzystych tickach (inaczej 0), ++P23, po $3C: P23 = 0, ++stan.
;   Stan 1: mapa $6FED, ++P23; przy $64 kula ognia $0D (X, Y + 6, Vx = -2 px, Vy = 0, P17/P19..P23 = 0; reszta slotu
;   nie ruszana), SFX $0A; przy P23 >= $78: P23 = 0, ++stan. Stan 3: mapa 0, ++P23, po zawinieciu (0) stan 0. Kolizja
;   (offs 2/2), brak trafienia -> enemy_touched_sonic (tmp_00/01 = 0).
; Uwaga: w oryginale BC (mapa) dla stanow >= 4 jest smieciem z dyspozytora; stany > 3 nie wystepuja (stan 3 zawija sie
;   do 0), tu mapa 0. Po spawnie (udanym lub nie) A < $78, wiec bez przejscia do nastepnego stanu.
; Rejestry: d4 = mapa (BC w oryginale).
; ---------------------------------------------------------------------
obj_11_badnik_newtron:
        bset    #5,OB_FLAGS(a2)
        move.b  #$0C,OB_W(a2)
        move.b  #$14,OB_H(a2)
        moveq   #0,d4                           ; BC = 0 (mapa)
        move.b  OB_P17(a2),d0
        cmp.b   #$02,d0
        beq.s   .s02
        tst.b   d0
        bne.s   .not0
.s02:   btst    #0,g_global_tick_counter_lo(a5)
        bne.s   .odd                            ; tick nieparzysty: mapa 0
        move.w  #NT_MAP,d4
.odd:   addq.b  #1,OB_P23(a2)
        cmpi.b  #$3C,OB_P23(a2)
        bcs     .cont                           ; P23 < $3C
        clr.b   OB_P23(a2)
        addq.b  #1,OB_P17(a2)                   ; nastepny stan
        bra     .cont
.not0:  cmp.b   #$01,d0
        bne.s   .not1
        addq.b  #1,OB_P23(a2)
        move.b  OB_P23(a2),d0                   ; A = P23
        cmp.b   #$64,d0
        bne.s   .nospawn
        bsr     spawn_object
        bcs.s   .failed                         ; brak miejsca: A = typ ostatniego slotu (< $78)
        move.b  #$0D,OB_TYPE(a1)                ; kula ognia (pocisk Newtrona)
        clr.w   OB_X+2(a1)                      ; (ix+1) = 0: subpiksel X; slot nie jest czyszczony poza polami nizej
        move.w  OB_X(a2),OB_X(a1)               ; X = X Newtrona
        clr.w   OB_Y+2(a1)                      ; (ix+4) = 0
        move.w  OB_Y(a2),d0
        addq.w  #6,d0                           ; Y + 6
        move.w  d0,OB_Y(a1)
        clr.b   OB_P17(a1)
        clr.l   OB_P19(a1)                      ; P19..P22 = 0 (brak grawitacji pocisku)
        clr.b   OB_P23(a1)
        move.l  #$FFFE0000,OB_VX(a1)            ; Vx = $FFFE00 (-2 px)
        clr.l   OB_VY(a1)
        SFX     $0A                             ; po rst $28 w A zostaje wartosc < $78 (jak w porcie Atari)
.failed:
        moveq   #0,d0                           ; A < $78: bez przejscia do nastepnego stanu
.nospawn:
        move.w  #NT_MAP,d4
        cmp.b   #$78,d0
        bcs.s   .cont
        clr.b   OB_P23(a2)
        addq.b  #1,OB_P17(a2)                   ; po $78 tickach: stan 2
        bra.s   .cont
.not1:  cmp.b   #$03,d0
        bne.s   .cont
        addq.b  #1,OB_P23(a2)                   ; stan 3: mapa 0
        bne.s   .cont
        clr.b   OB_P17(a2)                      ; po zawinieciu P23: stan 0 (c = 0)
.cont:  move.w  d4,OB_SPRITE(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0202
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; C = 1 brak trafienia (clr nizej kasuje C)
        clr.w   tmp_00(a5)                      ; hl = 0: przesuniecie wybuchu
        tst.b   d3
        bne.s   .ret
        bra     enemy_touched_sonic             ; call nc,enemy_touched_sonic / ret
.ret:   rts

; ---------------------------------------------------------------------
; obj_27_platform_downwards_tall / obj_28_platform_downwards_wide - platformy zjezdzajace w dol (JUN1)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; pdn_common (wspolna czesc, nizej) konczy sie rts
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_27_platform_downwards_tall 01:7E02-01:7E88, objfunc_28_platform_downwards_wide 01:7E9B-01:7ED8
; Pola: P17 = licznik cyklu (co 4 ticki), P18/P19 = Y poczatkowe (slowo LE), P20 = dlugosc cyklu ($C0 wysoka, $C6 szeroka),
;   flagi b0 = zainicjowane.
; Algorytm (wspolny): b5; cele okna kamery Sonica x0 = $0030, x1 = $0058 (co tick); W/H = $0C x $10 (wysoka) albo $1A x $10
;   (szeroka); mapa $7E89 / $7ED9. Pierwszy tick: P18/19 = Y, P20, b0. Potem pdn_common: Vy = +$000080 (0,5 px/tick);
;   Vy Sonica >= 0 i kolizja (offs +6/+8): Sonic na platformie (BC = $10, DE = $0080); co 4. tick ++P17, przy P17 >= P20:
;   P17 = 0, Y = P18/19 (sub 0) - powrot na gore. UWAGA: (ix+22) NIE jest ustawiane (to tylko platforma $0C).
; ---------------------------------------------------------------------
obj_27_platform_downwards_tall:
        bset    #5,OB_FLAGS(a2)
        move.w  #$0030,g_camera_sonic_bounds_x0_target(a5)
        move.w  #$0058,g_camera_sonic_bounds_x1_target(a5)
        move.b  #$0C,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.w  #PDT_MAP,OB_SPRITE(a2)
        moveq   #-64,d1                         ; P20 = $C0
        bra.s   pdn_first

obj_28_platform_downwards_wide:
        bset    #5,OB_FLAGS(a2)
        move.w  #$0030,g_camera_sonic_bounds_x0_target(a5)
        move.w  #$0058,g_camera_sonic_bounds_x1_target(a5)
        move.b  #$1A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.w  #PDW_MAP,OB_SPRITE(a2)
        move.b  #$C6,d1                         ; P20 = $C6

; pdn_first - pierwszy tick: zapamietuje Y poczatkowe, dlugosc cyklu (d1.b) i ustawia b0; potem pdn_common
pdn_first:
        btst    #0,OB_FLAGS(a2)
        bne.s   pdn_common                      ; juz zainicjowane
        move.w  OB_Y(a2),d0
        STW_LEB d0,OB_P18,a2                    ; P18/P19 = Y poczatkowe (slowo LE)
        move.b  d1,OB_P20(a2)
        bset    #0,OB_FLAGS(a2)

; pdn_common - platform_downwards_common 01:7E3C
pdn_common:
        move.l  #$00008000,OB_VY(a2)            ; Vy = $000080
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .tick                           ; Sonic leci w gore
        move.b  #$06,tmp_06(a5)                 ; hl = $0806
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .tick
        moveq   #$10,d1                         ; BC = $0010
        move.w  #$0080,d2                       ; DE = (ix+10, ix+11) = $0080
        bsr     put_sonic_on_platform
.tick:  move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$03,d0
        bne.s   .ret                            ; tylko co 4. tick
        addq.b  #1,OB_P17(a2)
        move.b  OB_P17(a2),d0
        cmp.b   OB_P20(a2),d0                   ; C gdy P17 < P20
        bcs.s   .ret
        clr.b   OB_P17(a2)
        clr.b   OB_Y+2(a2)                      ; (ix+4) = 0: subpiksel Y
        LDW_LEB OB_P18,a2,d0
        move.w  d0,OB_Y(a2)                     ; Y = Y poczatkowe
.ret:   rts

; ---------------------------------------------------------------------
; obj_29_log - kloda na wodzie: kolysze sie, obraca pod biegnacym Sonikiem i przesuwa go
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: objfunc_29_log 01:7EE6-01:7FD9 (+ log_obj_continue 02:8003-02:8018, OFFSTAB 02:8019, SPRITEMAP_log 02:8022)
; Pola: P17 = faza kolysania (0..$27), P18/P19 = faza obrotu (slowo LE; bajt hi = indeks klatki), flagi b0 = zainicjowane.
; Algorytm: b5, W/H = $0A x $10. Pierwszy tick: Y -= $18, b0. Vy = +$000040 (P17 < $14) albo -$000040 (P17 >= $14).
;   Vy Sonica >= 0 i kolizja (offs +6/+8): Sonic na kloAdzie (BC = $10, DE = Vy lo:sub). Predkosc X Sonica (word lo:sub) != 0:
;   sprawdzany blok obok (X + $12 gdy lo >= 0 albo X - 2, Y + 0); flagi bloku & $3F != 0 -> kloda sie nie przesuwa; inaczej
;   (tez dla Vx = 0) kloda i Sonic przesuwaja sie o Vx/2 (24 bity, przesuniecie arytmetyczne): X klody += Vx/2,
;   sonic_x = X klody - 4. Faza obrotu += |lo:sub Vx|, bajt hi - 9 gdy >= 9, mapa = $8022 + OFFSTAB[bajt hi]. Brak kolizji
;   albo Sonic w gore: mapa $8022. Na koncu ++P17, po $28 P17 = 0.
; Uwaga: znak Vx w tescie biegu i obrotu to bit 7 bajtu LO predkosci (nie hi) - jak w oryginale.
; ---------------------------------------------------------------------
obj_29_log:
        bset    #5,OB_FLAGS(a2)
        move.b  #$0A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        subi.w  #$18,OB_Y(a2)                   ; Y += $FFE8 (subpiksel bez zmian)
        bset    #0,OB_FLAGS(a2)
.inited:
        move.l  #$00004000,OB_VY(a2)            ; Vy = +$000040 (kolysanie w dol)
        cmpi.b  #$14,OB_P17(a2)
        bcs.s   .down
        move.l  #$FFFFC000,OB_VY(a2)            ; Vy = $FFFFC0 (w gore)
.down:  tst.b   sonic_vel_y_hi(a5)
        bmi     .nomap                          ; Sonic leci w gore
        move.b  #$06,tmp_06(a5)                 ; hl = $0806
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs     .nomap
        moveq   #$10,d1                         ; BC = $0010
        move.l  OB_VY(a2),d2
        lsr.l   #8,d2                           ; DE = lo:sub Vy
        bsr     put_sonic_on_platform
        move.l  sonic_vel_x(a5),d0
        lsr.l   #8,d0                           ; d0.w = HL = (sonic_vel_x_sub): H = lo, L = sub
        tst.w   d0
        beq.s   .still                          ; or h / jr z: Sonic stoi
        moveq   #$12,d1                         ; BC = $0012 (bieg w prawo)
        tst.w   d0
        bpl.s   .right                          ; bit 7,h = 0
        moveq   #-2,d1                          ; BC = $FFFE (bieg w lewo)
.right: moveq   #0,d2                           ; DE = 0
        bsr     obj_tile_ptr                    ; a0 = blok przed Sonikiem (a2 = kloda)
        moveq   #0,d0
        move.b  (a0),d0                         ; e = numer bloku
        movea.l nat_flags_ptr(a5),a1            ; flagi blokow poziomu (PTRLUT_level_tile_flags[g_tile_flags_index])
        move.b  (a1,d0.w),d0
        and.b   #$3F,d0
        beq.s   .still                          ; flagi = 0: tak jak przy Sonicu stojacym
        moveq   #0,d0                           ; blok przeszkadza: A = 0, DE = 0 (kloda sie nie przesuwa)
        bra.s   .xmove
.still: move.l  sonic_vel_x(a5),d0              ; hi:lo:sub:0
        asr.l   #1,d0                           ; sra d / rr e / rra: 24-bit przesuniecie arytmetyczne w prawo
        and.l   #$FFFFFF00,d0                   ; bajt dopelnienia (bit 0 sub) odpada
.xmove: add.l   d0,OB_X(a2)                     ; add a,(ix+1) / adc hl,de: X klody (px:sub) += d0
        move.b  OB_X+2(a2),sonic_x_sub(a5)      ; subpiksel Sonica = subpiksel klody
        move.w  OB_X(a2),d0
        subq.w  #4,d0                           ; hl + $FFFC
        move.w  d0,sonic_x(a5)
        move.l  sonic_vel_x(a5),d2
        lsr.l   #8,d2                           ; DE = (sonic_vel_x_sub) = lo:sub
        tst.w   d2
        bpl.s   .abs                            ; bit 7,d = 0
        neg.w   d2                              ; cpl e / cpl d / inc de
.abs:   LDW_LEB OB_P18,a2,d3                    ; HL = faza obrotu
        add.w   d2,d3
        move.w  d3,d0
        lsr.w   #8,d0                           ; a = h
        cmp.b   #$09,d0
        bcs.s   .nowrap
        sub.b   #9,d0                           ; sub $09
        sub.w   #$0900,d3                       ; h = a
.nowrap:
        STW_LEB d3,OB_P18,a2
        and.w   #$00FF,d0                       ; e = a, d = 0
        lea     (LOG_OFFS-$10000)(a4),a0
        moveq   #0,d1
        move.b  (a0,d0.w),d1                    ; e = OFFSTAB_log_frame_offsets[a]
        add.w   #LOG_MAP,d1
        move.w  d1,OB_SPRITE(a2)                ; mapa = SPRITEMAP_log + e
        bra.s   .tick                           ; jr log_obj_continue@sprite_was_set
.nomap: move.w  #LOG_MAP,OB_SPRITE(a2)          ; log_obj_continue 02:8003
.tick:  addq.b  #1,OB_P17(a2)
        cmpi.b  #$28,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_2C_JUN3_boss - boss JUN3 (Robotnik w statku): wjazd z gory, patrol lewo-prawo, zrzut bomb, 8 trafien
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_2C_JUN3_boss 02:8053-02:81F3
; Pola: P17 = b0 wjazd zakonczony, b1 kierunek patrolu (0 w lewo, 1 w prawo; zmieniany przy zrzucie bomby); P18 = licznik
;   fazy pionowej (0 = patrol poziomy, $67 = start fazy pionowej); flagi b0 = zainicjowany, b1 = kierunek mapy (dla wspolnej czesci).
; Algorytm: b5, W/H = $20 x $1C. Start (flagi b0 = 0) dopiero gdy Y Sonica < $E0 i Sonic na ziemi (flagi Sonica b7): grafika
;   bossa (art_load_common ARTK_BOSS: 6 IRQ + 1 pozne), paleta PAL2_boss, muzyka $0B, trafienia = 0, kamera -> ($01F0, $0048).
;   Co tick: kamera dojezdza do celu. Wjazd (P17 b0 = 0): mapa lewa, Vy = +$000080, dopoki Y < $58 (return bez czesci wspolnej);
;   potem Vy = 0, P17 b0. Patrol (P18 = 0): lewo (P17 b1 = 0): mapa lewa, Vx = -1 px, gdy X < $021C: P18 = $67; prawo: mapa
;   prawa, Vx = +1 px, gdy X >= $02AA: P18 = $67. Faza pionowa (P18 > 0): Vx = 0, --P18; P18 = 0: Vy = 0; P18 >= $40: Vy = +1 px
;   (opadanie); P18 < $28: Vy = -1 px (wzlot); $28 <= P18 < $40 (poza $34): Vy = 0; P18 = $34: zrzut bomby ($2B w
;   (X + $0B, Y + $30), P18 bomby = $64 + (random & $3F)), P17 ^= 2 (Vy bez zmian; bez bomby przy >= 8 trafieniach; brak
;   miejsca w slotach = return bez czesci wspolnej). Czesc wspolna: tmp_08 = $005A, boss_generic_update_8hp,
;   boss_render_jet_engine_flame.
; ---------------------------------------------------------------------
obj_2C_JUN3_boss:
        bset    #5,OB_FLAGS(a2)
        move.b  #$20,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        cmpi.w  #$00E0,sonic_y(a5)              ; sbc hl,de: C gdy sonic_y < $E0
        bcc     .ret                            ; ret nc
        btst    #7,sonic_flags_ix_24(a5)        ; rlca / ret nc: Sonic na ziemi
        beq     .ret
        moveq   #ARTK_BOSS,d0
        bsr     art_load_common                 ; load_art ART_09_AEB1 -> $2000
        moveq   #2,d0                           ; signal_load_palettes: paleta sprite'ow
        move.w  #ROM_PAL2_BOSS,d1
        bsr     palette_signal
        MUSIC   $0B
        clr.b   g_boss_hits_taken(a5)
        move.w  #$01F0,d3                       ; HL = cel X kamery
        move.w  #$0048,d2                       ; DE = cel Y kamery
        bsr     set_locked_camera_target
        bset    #0,OB_FLAGS(a2)
.inited:
        bsr     move_locked_camera_towards_target
        btst    #0,OB_P17(a2)
        bne.s   .entered
        move.w  #BOSS_MAP_L,OB_SPRITE(a2)
        move.l  #$00008000,OB_VY(a2)            ; Vy = +$000080 (wjazd w dol)
        cmpi.w  #$0058,OB_Y(a2)                 ; xor a / sbc hl,de: C gdy Y < $58
        bcs     .ret                            ; ret c: jeszcze wjezdza (bez czesci wspolnej)
        clr.l   OB_VY(a2)                       ; Vy = 0
        bset    #0,OB_P17(a2)
.entered:
        tst.b   OB_P18(a2)
        bne     .vertical
        move.w  OB_X(a2),d3                     ; HL = X
        btst    #1,OB_P17(a2)
        bne.s   .right
        move.w  #BOSS_MAP_L,OB_SPRITE(a2)       ; patrol w lewo
        bclr    #1,OB_FLAGS(a2)
        move.l  #$FFFF0000,OB_VX(a2)            ; Vx = $FFFF00 (-1 px)
        cmp.w   #$021C,d3                       ; C gdy X < $021C
        bcc     .common
        move.b  #$67,OB_P18(a2)                 ; koniec patrolu: faza pionowa
        bra     .common
.right: move.w  #BOSS_MAP_R,OB_SPRITE(a2)       ; patrol w prawo
        bset    #1,OB_FLAGS(a2)
        move.l  #$00010000,OB_VX(a2)            ; Vx = +1 px
        cmp.w   #$02AA,d3
        bcs     .common                         ; X < $02AA: dalej w prawo
        move.b  #$67,OB_P18(a2)
        bra     .common
.vertical:
        clr.l   OB_VX(a2)                       ; Vx = 0
        moveq   #1,d3                           ; HL = $0001 (Vy = +1 px)
        subq.b  #1,OB_P18(a2)
        beq.s   .yzero
        move.b  OB_P18(a2),d0                   ; A = P18
        cmp.b   #$40,d0
        bcc.s   .setvy                          ; P18 >= $40: opadanie
        moveq   #-1,d3                          ; HL = $FFFF (Vy = -1 px)
        cmp.b   #$28,d0
        bcs.s   .setvy                          ; P18 < $28: wzlot
        cmp.b   #$34,d0
        beq.s   .drop                           ; P18 = $34: zrzut bomby (Vy bez zmian)
.yzero: moveq   #0,d3                           ; HL = 0 (Vy = 0)
.setvy: swap    d3
        clr.w   d3                              ; d3 = hl << 16 = hi:lo:0:0 (Vy: (ix+12) = h, (ix+11) = l, (ix+10) = 0)
        move.l  d3,OB_VY(a2)
        bra.s   .common
.drop:  eori.b  #$02,OB_P17(a2)                 ; zmiana kierunku patrolu
        cmpi.b  #$08,g_boss_hits_taken(a5)
        bcc.s   .common                         ; >= 8 trafien: bez bomby
        bsr     spawn_object                    ; a1 = slot
        bcs.s   .ret                            ; ret c: brak miejsca (bez czesci wspolnej)
        move.b  #$2B,OB_TYPE(a1)                ; bomba bossa
        clr.w   OB_X+2(a1)                      ; (ix+1) = 0
        move.w  OB_X(a2),d0
        add.w   #$000B,d0
        move.w  d0,OB_X(a1)                     ; X + $0B
        clr.w   OB_Y+2(a1)                      ; (ix+4) = 0
        move.w  OB_Y(a2),d0
        add.w   #$0030,d0
        move.w  d0,OB_Y(a1)                     ; Y + $30
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        bsr     random_A
        and.b   #$3F,d0
        add.b   #$64,d0
        move.b  d0,OB_P18(a1)                   ; czas do wybuchu bomby: $64 + (random & $3F)
.common:
        move.b  #$5A,tmp_08(a5)                 ; hl = $005A: przesuniecie map w SPRTAB_boss_generic_fly_out
        clr.b   tmp_09(a5)
        bsr     boss_generic_update_8hp
        bra     boss_render_jet_engine_flame    ; call / ret
.ret:   rts

; ---------------------------------------------------------------------
; obj_2B_JUN3_boss_bomb - bomba zrzucana przez bossa JUN3: spada, rani Sonica, po czasie wybucha
;   Wejscie : a2 = rekord (utworzony przez boss: P17 = P22 = P23 = 0, P18 = czas wybuchu, Vx = Vy = 0), a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: objfunc_2B_JUN3_boss_bomb 02:8218-02:82C0 (sekwencje 02:82C1/82C6, mapy 02:82CD i SPRTAB_ballhog_bomb 02:A3BB)
; Algorytm: b5 = 0 (kolizja z mapa), W/H = $0C x $10. Kolizja (offs 2/2) -> damage_sonic. Vx zbiega do 0 o 2 sub/tick
;   (24 bity: dodaje -2 gdy hi >= 0, +2 gdy hi < 0). Vy += $0020 (24 bity); gdy bajt lo >= 3: Vy = $000300. P17 += tick & 1.
;   P17 < P18: animacja normalna ($82C1, mapy $82CD). P17 = P18: w nieparzystym ticku P22 = 0, SFX 1 (w parzystym return);
;   P17 >= P18: Vx = 0, animacja wybuchu ($82C6, mapy $A3BB); typ $FF, gdy P18 + $12 < P17.
; ---------------------------------------------------------------------
obj_2B_JUN3_boss_bomb:
        bclr    #5,OB_FLAGS(a2)                 ; res 5,(ix+24): z kolizja z mapa
        move.b  #$0C,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0202
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic                    ; call nc,damage_sonic
.nohit: tst.b   OB_VX(a2)                       ; (ix+9): bajt hi Vx (and a / jp m)
        bmi.s   .xneg
        add.l   #$FFFFFE00,OB_VX(a2)            ; hi >= 0: de = $FFFE, c = $FF (24 bity: Vx -= 2 sub)
        bra.s   .xdone
.xneg:  add.l   #$00000200,OB_VX(a2)            ; hi < 0: de = 2, c = 0
.xdone: move.l  OB_VY(a2),d0
        add.l   #$00002000,d0                   ; Vy += $0020 (24 bity)
        move.l  d0,d1
        swap    d1                              ; d1.b = bajt lo (h w oryginale)
        cmp.b   #$03,d1
        bcs.s   .noclamp
        move.l  #$00030000,d0                   ; hl = $0300, c = 0
.noclamp:
        move.l  d0,OB_VY(a2)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$01,d0
        add.b   d0,OB_P17(a2)                   ; P17 += tick & 1
        move.b  OB_P17(a2),d0
        cmp.b   OB_P18(a2),d0                   ; C gdy P17 < P18
        bcc.s   .expl
        move.w  #BOMB_SEQ_N,d1
        move.w  #BOMB_MAP,d2
        bra     do_framed_animation             ; call / ret
.expl:  bne.s   .nosfx                          ; P17 > P18: bez dzwieku (flagi z cmp)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$01,d0
        beq.s   .ret                            ; ret z: parzysty tick, czekamy
        clr.b   OB_P22(a2)
        SFX     $01
.nosfx: clr.l   OB_VX(a2)                       ; Vx = 0
        move.w  #BOMB_SEQ_X,d1
        move.w  #BOMB_MAP_X,d2
        bsr     do_framed_animation
        move.b  OB_P18(a2),d0
        add.b   #$12,d0
        cmp.b   OB_P17(a2),d0                   ; C gdy P18 + $12 < P17
        bcc.s   .ret                            ; ret nc
        move.b  #$FF,OB_TYPE(a2)                ; po animacji wybuchu: slot wolny
.ret:   rts
