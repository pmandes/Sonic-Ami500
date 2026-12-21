; =====================================================================
; objs_b.s - obiekty GHZ1: $09 platforma-wahadlo, $0B platforma opadajaca, $0F platforma pozioma - WP-R7b
;
; Przeklad objfunc_09_platform_swing 01:673C, objfunc_0B_platform_semilowering 01:69E9,
; objfunc_0F_platform_horizontal 01:6D65 (dezasemblacja s1smsdisasm-gm - wersja ORYGINALNA, w ktorej kazde
; wywolanie ustawia b5 flag, rozmiar 26 x 16 i mape; tylko odnosniki).
;
; KONWENCJA (kontrakt funkcji obiektu R6): a2 = IX (rekord obiektu), a5 = baza stanu, a4 = baza obrazu ROM,
;   koniec przez rts, a2 zachowane (platforma nie przelacza slotu). Funkcja nie wola obj_motion ani rysowania.
;   Niszcza d0-d4/a0 (wolane procedury wspolne d0-d3). Rejestry Z80: A = d0.b, BC = d1.w, DE = d2.w.
;   Pola prywatne SMS +17..+21 = OB_P17..OB_P21 (adresy nieparzyste - dostep tylko bajtami).
;
; Wspolne cechy: platforma nie koliduje z mapa (b5 flag), kolizja z Soniciem tylko przy jego Vy >= 0 (od dolu
;   przenikalna), prostokat testu przesuniety o tmp_06 = $06, tmp_07 = $08, Sonic stawiany przez put_sonic_on_platform
;   w TYM SAMYM ticku (pola Sonica D3FC-D415 zmieniaja sie wiec w wywolaniu platformy).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    obj_09_swing
        xdef    obj_0B_falling
        xdef    obj_0F_horiz
        xref    check_collision_with_sonic      ; common.s
        xref    put_sonic_on_platform           ; common.s

LUT_SWING_XY    equ     $682F                   ; 01:682F LUT_swing_xy_table: 113 par (dx, dy) bajtow ze znakiem
SPR_PLAT_GHZ    equ     $6911                   ; 01:6911 SPRITEMAP_platform_GHZ
SPR_PLAT_JUN    equ     $6923                   ; 01:6923 SPRITEMAP_platform_JUN
SPR_PLAT_BRI    equ     $6931                   ; 01:6931 SPRITEMAP_platform_BRI

        section code,code

; ---------------------------------------------------------------------
; plat_cam_targets - cele granic okna kamery Sonica: x0 = $20, x1 = $48, y0 = y1 = $30
;   Wejscie : a5
;   Wyjscie : g_camera_sonic_bounds_*_target ustawione (kamera uzyje ich w nastepnym ticku; cam_tick zeruje cele)
;   Niszczy : nic (flagi zmienione)
;   Oryginal: cztery pary ld hl / ld (g_camera_sonic_bounds_*_target),hl w 01:6740-01:6755 i 01:6D70-01:6D85
; ---------------------------------------------------------------------
plat_cam_targets:
        move.l  #$00200048,g_camera_sonic_bounds_x0_target(a5)  ; x0, x1 (sasiednie pola)
        move.l  #$00300030,g_camera_sonic_bounds_y0_target(a5)  ; y0, y1
        rts

; ---------------------------------------------------------------------
; plat_hit - wspolny wstep platform: kolizja z Soniciem tylko gdy jego Vy >= 0
;   Wejscie : a2 = platforma, a5
;   Wyjscie : C = 1 brak trafienia (Vy Sonica < 0 albo brak kolizji), C = 0 trafienie
;   Niszczy : d0-d2; tmp_06/tmp_07 zapisane tylko gdy Vy >= 0 (jak w oryginale)
;   Oryginal: ld a,(sonic_vel_y_hi) / and a / jp m ... ld hl,$0806 / ld (tmp_06),hl / call check_collision_with_sonic
; ---------------------------------------------------------------------
plat_hit:
        tst.b   sonic_vel_y_hi(a5)              ; bajt hi Vy Sonica: znak
        bpl.s   .test
        SETC                                    ; Vy < 0: pomijamy kolizje (C = 1)
        rts
.test:  move.b  #$06,tmp_06(a5)                 ; hl = $0806: L = 6 -> tmp_06, H = 8 -> tmp_07
        move.b  #$08,tmp_07(a5)
        bra     check_collision_with_sonic      ; wynik w C

; ---------------------------------------------------------------------
; obj_09_swing - platforma-wahadlo: pozycja = srodek + (dx, dy) z tabliczki wg indeksu (OB_P17)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0
;   Oryginal: objfunc_09_platform_swing 01:673C
; Algorytm: b5 flag; cele kamery. Pierwsze wywolanie (b0 flag = 0): srodek wahadla P18/P19 = X (px), P20/P21 = Y (px),
;   indeks P17 = $E0, flagi b0 i b1 (b1 = indeks maleje). Co tick: W/H = 26 x 16; X = srodek X + dx[indeks],
;   Y = srodek Y + dy[indeks] (bajty ze znakiem, sub-piksele nie zmieniane); d4 = nowe X - stare X (tmp_00, LE).
;   Sonic spadajacy (Vy >= 0) i w kolizji: sonic_x += d4 i put_sonic (BC $10, DE 0). Mapa GHZ (g_tile_flags_index = 0)
;   albo JUN. Indeks +2 az do $E0 (wtedy b1 = 1), potem -2 az do 0 (wtedy b1 = 0).
; ---------------------------------------------------------------------
obj_09_swing:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        bsr     plat_cam_targets
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.b  OB_X+1(a2),OB_P18(a2)           ; srodek X = X (slowo LE w P18/P19: lo, hi)
        move.b  OB_X(a2),OB_P19(a2)
        move.b  OB_Y+1(a2),OB_P20(a2)           ; srodek Y = Y (px) w P20/P21
        move.b  OB_Y(a2),OB_P21(a2)
        move.b  #$E0,OB_P17(a2)                 ; indeks poczatkowy
        or.b    #$03,OB_FLAGS(a2)               ; set 0 i set 1 (indeks maleje)
.inited:
        move.b  #$1A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.w  OB_X(a2),d3                     ; stare X (do tmp_00 = roznica)
        lea     LUT_SWING_XY(a4),a0
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        adda.w  d0,a0                           ; para (dx, dy) pod indeksem
        move.b  (a0)+,d1
        ext.w   d1                              ; dx ze znakiem (jp p / dec d)
        move.b  OB_P19(a2),d2
        lsl.w   #8,d2
        move.b  OB_P18(a2),d2                   ; srodek X
        add.w   d1,d2
        move.w  d2,OB_X(a2)
        sub.w   d3,d2                           ; d2 = nowe X - stare X
        move.w  d2,d4                           ; zachowaj roznice dla Sonica (put_sonic niszczy d0-d3)
        move.b  d2,tmp_00(a5)                   ; tmp_00 LE: lo, hi
        lsr.w   #8,d2
        move.b  d2,tmp_01(a5)
        move.b  (a0),d1
        ext.w   d1                              ; dy ze znakiem
        move.b  OB_P21(a2),d2
        lsl.w   #8,d2
        move.b  OB_P20(a2),d2                   ; srodek Y
        add.w   d1,d2
        move.w  d2,OB_Y(a2)
        bsr     plat_hit
        bcs.s   .nohit
        add.w   d4,sonic_x(a5)                  ; Sonic jedzie z platforma
        moveq   #$10,d1                         ; BC = $0010
        moveq   #0,d2                           ; DE = 0
        bsr     put_sonic_on_platform
.nohit: move.w  #SPR_PLAT_GHZ,d0
        tst.b   g_tile_flags_index(a5)
        beq.s   .spr
        move.w  #SPR_PLAT_JUN,d0
.spr:   move.w  d0,OB_SPRITE(a2)
        btst    #1,OB_FLAGS(a2)
        bne.s   .dec
        move.b  OB_P17(a2),d0                   ; indeks rosnie o 2
        addq.b  #2,d0
        move.b  d0,OB_P17(a2)
        cmp.b   #$E0,d0
        bcs.s   .ret                            ; ret c
        bset    #1,OB_FLAGS(a2)                 ; dojscie do $E0: zawracamy
.ret:   rts
.dec:   subq.b  #2,OB_P17(a2)                   ; indeks maleje o 2; Z = 0 -> ret nz
        bne.s   .ret
        bclr    #1,OB_FLAGS(a2)                 ; dojscie do 0: znow rosnie
        rts

; ---------------------------------------------------------------------
; obj_0B_falling - platforma opadajaca pod Soniciem (polowa piksela/tick) i wracajaca w gore (-0,25 px/tick)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3
;   Oryginal: objfunc_0B_platform_semilowering 01:69E9
; Algorytm: b5 flag, W/H = 26 x 16, mapa GHZ. Sonic w kolizji (Vy >= 0): Vy platformy = $000080 gdy (Y & 31) < 16, inaczej 0;
;   put_sonic z DE = to samo ($0080 / 0). Bez Sonica: Vy platformy = 0 gdy (Y & 31) = 0 (gora), inaczej $FFFFC0 (-0,25 px/tick).
;   Vy (p24 SMS: sub, lo, hi) = natywny long hi:lo:sub:0.
; ---------------------------------------------------------------------
obj_0B_falling:
        bset    #5,OB_FLAGS(a2)
        move.b  #$1A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        move.w  #SPR_PLAT_GHZ,OB_SPRITE(a2)
        bsr     plat_hit
        bcs.s   .nohit
        moveq   #0,d2                           ; DE = 0
        move.b  OB_Y+1(a2),d0                   ; Y px lo (SMS +5)
        and.b   #$1F,d0
        cmp.b   #$10,d0
        bcc.s   .notbot                         ; (Y & 31) >= 16
        move.w  #$0080,d2                       ; E = $80
.notbot:
        move.l  d2,d3
        lsl.l   #8,d3                           ; sub = E, lo = D (= 0), hi = 0
        move.l  d3,OB_VY(a2)
        moveq   #$10,d1                         ; BC = $0010
        bra     put_sonic_on_platform
.nohit: moveq   #0,d3                           ; Vy = 0 (platforma na gorze)
        move.b  OB_Y+1(a2),d0
        and.b   #$1F,d0
        beq.s   .top
        move.l  #$FFFFC000,d3                   ; Vy = $FFFFC0 (24 bit): hi $FF, lo $FF, sub $C0
.top:   move.l  d3,OB_VY(a2)
        rts

; ---------------------------------------------------------------------
; obj_0F_horiz - platforma pozioma: kroki +-1 px, zmiana kierunku co $A0 tickow (P18/P19 = licznik, P20 b0 = kierunek)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4
;   Oryginal: objfunc_0F_platform_horizontal 01:6D65
; Algorytm: b5 flag; poza g_level = 7 cele kamery jak $09. W/H = 26 x 16. Sonic w kolizji (Vy >= 0): put_sonic (BC $10, DE 0)
;   i znacznik c = 1. Licznik (slowo LE) +1; po osiagnieciu $A0 zerowany, a P20 zwiekszane (zmiana kierunku). Krok DE = +1
;   (P20 b0 = 0) albo -1; X += DE, a przy c = 1 tez sonic_x += DE. Mapa: indeks 0 GHZ, 1 BRI, inaczej JUN.
; ---------------------------------------------------------------------
obj_0F_horiz:
        bset    #5,OB_FLAGS(a2)
        cmp.b   #$07,g_level(a5)
        beq.s   .nocam                          ; JUN2: nie ruszamy kamery
        bsr     plat_cam_targets
.nocam: move.b  #$1A,OB_W(a2)
        move.b  #$10,OB_H(a2)
        moveq   #0,d4                           ; c = 0
        bsr     plat_hit
        bcs.s   .nohit
        moveq   #$10,d1                         ; BC = $0010
        moveq   #0,d2                           ; DE = 0
        bsr     put_sonic_on_platform
        moveq   #1,d4                           ; c = 1
.nohit: move.b  OB_P19(a2),d0
        lsl.w   #8,d0
        move.b  OB_P18(a2),d0                   ; licznik (LE)
        addq.w  #1,d0
        move.b  d0,OB_P18(a2)                   ; zapis lo
        ror.w   #8,d0
        move.b  d0,OB_P19(a2)                   ; zapis hi
        ror.w   #8,d0                           ; d0.w = licznik po zwiekszeniu
        cmp.w   #$00A0,d0                       ; licznik < $A0 -> pomin (C = pozyczka)
        bcs.s   .skipc
        clr.b   OB_P18(a2)
        clr.b   OB_P19(a2)
        addq.b  #1,OB_P20(a2)                   ; zmiana kierunku
.skipc: moveq   #1,d2                           ; DE = +1
        btst    #0,OB_P20(a2)
        beq.s   .dirp
        moveq   #-1,d2                          ; DE = -1
.dirp:  add.w   d2,OB_X(a2)
        tst.b   d4
        beq.s   .nomove
        add.w   d2,sonic_x(a5)                  ; Sonic jedzie z platforma
.nomove:
        move.w  #SPR_PLAT_GHZ,d0
        move.b  g_tile_flags_index(a5),d1
        beq.s   .spr
        move.w  #SPR_PLAT_BRI,d0
        subq.b  #1,d1
        beq.s   .spr
        move.w  #SPR_PLAT_JUN,d0
.spr:   move.w  d0,OB_SPRITE(a2)
        rts
