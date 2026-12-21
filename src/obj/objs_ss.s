; =====================================================================
; objs_ss.s - etapy specjalne $1C-$23: odbijacz ($21), flipper ($4C), bloki zderzakow i belek (11, 15, 16),
;             pulsowanie okraglego zderzaka - E2
;
; Przeklad (ROM, prediet.asm): objfunc_21_special_stage_bouncer 02:9AFB, objfunc_4C_flipper 02:9866 (+ compute_flipper_y_offset
; 02:9AAF, tablice 02:999E-02:9AAE, mapy 02:9A7E-02:9AA2 i 02:9B6E), @special_11/15/16 01:56D6/01:5791/01:57CD (+
; @fn_apply_special_stage_bouncies_x_vel 01:5727, @continue_from_other_bouncies 01:57BE), @fn_handle_round_bumper_throbbing_effect
; 01:5231 (+ mapa 01:526E). Odnosniki do oryginalu tylko jako etykiety i adresy w komentarzach.
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Niszczy d0-d7/a0-a1/a3. Procedury spx_* i sonic_bumper_throb: a2 = Sonic (slot 0).
;
; KONWENCJE 68k: predkosci 24-bit jako LONG hi:lo:sub:0 (np. -1 px/tick = $FFFF0000); arytmetyka 24-bit z oryginalu
;   (cpl + add + adc) to zwykle neg.l / eor.l #$FFFFFF00 + add.l - bajt najmlodszy longa zostaje 0. Dane z banku 2 ROM-u
;   (adresy SMS >= $8000) czytane przez (a4,dn.w) z dn.w = adres SMS (slowo ze znakiem, patrz docs/pelna-gra.md 1.4).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"

        xdef    obj_21_special_stage_bouncer
        xdef    obj_4C_flipper
        xdef    spx_11_ss_bumper
        xdef    spx_15_ss_bumper
        xdef    spx_16_ss_beam
        xdef    sonic_bumper_throb
        xref    check_collision_with_sonic              ; common.s
        xref    draw_sprite_string_front                ; dispatch.s
        xref    snd_event                               ; snd.s

; --- adresy SMS danych (obraz ROM rdzenia; bank 2 = adresy >= $8000) ---
SS_YOFS0        equ     $999E   ; LUT_flipper_y_offsets_00 (32 B ze znakiem); _01 = +$20, _02 = +$40
SS_VXADD        equ     $99FE   ; LUT_flipper_y_vel_additions_01: 32 slowa LE, dodatek do Vx Sonica (bajt hi = $FF)
SS_VYADD        equ     $9A3E   ; LUT_flipper_y_vel_additions_02: 32 slowa LE, dodatek do dopelnienia Vy (bajt hi = $FF)
SS_FSPR0        equ     $9A7E   ; SPRTAB_flipper_00 (schowany)
SS_FSPR1        equ     $9A90   ; SPRTAB_flipper_01 (w ruchu)
SS_FSPR2        equ     $9AA2   ; SPRTAB_flipper_02 (wysuniety)
SS_BOUNCER_MAP  equ     $9B6E   ; SPRTAB_special_stage_bouncer
SS_THROB_MAP    equ     $526E   ; SPRTAB_round_bumper_throbbing (01:526E)

        section code,code

; ---------------------------------------------------------------------
; obj_21_special_stage_bouncer - typ $21: odbijacz etapow $20-$23 (poziomo oscylujaca belka 28 x 6)
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : flagi b5 = 1 (bez kolizji z mapa), rozmiar $1C x $06, mapa SS_BOUNCER_MAP. Vx = -1 px/tick dla P18 < $60, inaczej +1 px/tick;
;             P18 + 1, od $C0 -> 0 (okres 192 ticki). P17 != 0: P17 - 1 (przerwa po odbiciu). P17 = 0 i kolizja (tmp_06 = $02, tmp_07 = $06):
;             Vy Sonica = g_sonic_bounce_vel_y - Vy (24 bity), P17 = 8, SFX $07
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_21_special_stage_bouncer 02:9AFB-02:9B6D (etykieta @selected_moving_left oznacza w istocie ruch w prawo)
; ---------------------------------------------------------------------
obj_21_special_stage_bouncer:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        move.b  #$1C,OB_W(a2)
        move.b  #$06,OB_H(a2)
        move.w  #SS_BOUNCER_MAP,OB_SPRITE(a2)   ; (ix+15/16)
        move.b  OB_P18(a2),d2                   ; a = faza ruchu
        move.l  #$00010000,d0                   ; hl = $0001: +1 px
        cmp.b   #$60,d2
        bcc.s   .vx                             ; a >= $60: w prawo
        move.l  #$FFFF0000,d0                   ; hl = $FFFF: -1 px
.vx:    move.l  d0,OB_VX(a2)                    ; (ix+7) = 0, (ix+8) = l, (ix+9) = h
        addq.b  #1,d2                           ; inc a
        cmp.b   #$C0,d2
        bcs.s   .nowrap
        moveq   #0,d2                           ; xor a
.nowrap:
        move.b  d2,OB_P18(a2)
        tst.b   OB_P17(a2)
        bne.s   .cool                           ; przerwa po odbiciu
        move.b  #$02,tmp_06(a5)                 ; hl = $0602: tmp_06 = $02, tmp_07 = $06
        move.b  #$06,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret                            ; ret c: brak kolizji
        move.l  g_sonic_bounce_vel_y(a5),d0     ; Vy = (~Vy) + bounce + 1 = bounce - Vy (24 bity)
        sub.l   sonic_vel_y(a5),d0
        move.l  d0,sonic_vel_y(a5)
        move.b  #$08,OB_P17(a2)                 ; przerwa 8 ticki
        SFX     $07
.ret:   rts
.cool:  subq.b  #1,OB_P17(a2)                   ; @handle_hit_cooldown_counter
        rts

; ---------------------------------------------------------------------
; obj_4C_flipper - typ $4C: flipper etapow $1F i $23 (przycisk 2 wysuwa lape: P17 0..5)
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : flagi b5 = 1, rozmiar $1E x $16. Przycisk 2 wcisniety (g_inputs_player_1 b5 = 0): P18 = P17 (stan sprzed ticku), P17 + 1 do 5;
;             puszczony: P17 - 1 do 0. Wg P17:
;               0     - mapa SS_FSPR0, kolizja tmp_06/07 = $0C/$14; Sonic na lapie (ss4c_yofs, tablica 0): Vy = bounce, Vx - 4 (24 bity)
;               1..3  - mapa SS_FSPR1, kolizja $0F/$08; Sonic na lapie (tablica 1) i P18 < P17 (lapa sie wysuwa): Vx + $FF:LUT1[i],
;                       Vy = (~Vy) + $FF:LUT2[i], i = (sonic_x + $0C) & $1F
;               4..5  - mapa SS_FSPR2, kolizja $1A/$02; Sonic na lapie (tablica 2): Vy = bounce, Vx + $1A
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_4C_flipper 02:9866-02:999D
; ---------------------------------------------------------------------
obj_4C_flipper:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        move.w  #SS_FSPR0,OB_SPRITE(a2)
        btst    #5,g_inputs_player_1(a5)        ; aktywne zerem: bit 5 = 0 -> przycisk wcisniety
        bne.s   .retract
        move.b  OB_P17(a2),OB_P18(a2)           ; (ix+18) = (ix+17)
        cmp.b   #$05,OB_P17(a2)
        bcc.s   .shape                          ; cp $05 / jr nc
        addq.b  #1,OB_P17(a2)
        bra.s   .shape
.retract:                                       ; @retract_flipper
        tst.b   OB_P17(a2)
        beq.s   .shape
        subq.b  #1,OB_P17(a2)
.shape: move.b  #$1E,OB_W(a2)                   ; rozmiar identyczny we wszystkich ksztaltach
        move.b  #$16,OB_H(a2)
        move.b  OB_P17(a2),d0
        bne.s   .not00
; --- ksztalt 0: lapa schowana ---
        move.b  #$0C,tmp_06(a5)                 ; hl = $140C
        move.b  #$14,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs     .ret
        moveq   #0,d1                           ; LUT_flipper_y_offsets_00
        bsr     ss4c_yofs
        bcc     .ret                            ; ret nc
        move.l  #$FFFFFC00,d1                   ; Vx + $FFFFFC
        bra     ss4c_kick
.not00: cmp.b   #$04,d0
        bcc.s   .not01
; --- ksztalt 1: lapa w ruchu (1..3) ---
        move.w  #SS_FSPR1,OB_SPRITE(a2)
        move.b  #$0F,tmp_06(a5)                 ; hl = $080F
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret
        moveq   #$20,d1                         ; LUT_flipper_y_offsets_01
        bsr     ss4c_yofs
        bcc.s   .ret
        move.b  OB_P18(a2),d0                   ; ld a,(ix+18) / cp (ix+17) / ret nc: tylko gdy lapa sie wysuwa
        cmp.b   OB_P17(a2),d0
        bcc.s   .ret
        move.b  sonic_x_lo(a5),d0               ; bc = 2 * ((sonic_x + $0C) & $1F)
        add.b   #$0C,d0
        and.w   #$001F,d0
        add.w   d0,d0
        move.w  #SS_VXADD,d1
        add.w   d0,d1
        lea     (a4,d1.w),a0                    ; adres SMS >= $8000: slowo ze znakiem (bank 2)
        RDW_ROM a0,d2                           ; de = LUT1[i]
        moveq   #-1,d3
        move.w  d2,d3
        lsl.l   #8,d3                           ; 24 bity $FF:de w skali hi:lo:sub:0
        add.l   d3,sonic_vel_x(a5)              ; Vx + ($FF, de)
        move.w  #SS_VYADD,d1
        add.w   d0,d1
        lea     (a4,d1.w),a0
        RDW_ROM a0,d2                           ; de = LUT2[i]
        moveq   #-1,d3
        move.w  d2,d3
        lsl.l   #8,d3
        move.l  sonic_vel_y(a5),d0              ; cpl l,h,a / add hl,de / adc a,$FF
        eor.l   #$FFFFFF00,d0
        add.l   d3,d0
        move.l  d0,sonic_vel_y(a5)
.ret:   rts
; --- ksztalt 2: lapa wysunieta (4..5) ---
.not01: move.w  #SS_FSPR2,OB_SPRITE(a2)
        move.b  #$1A,tmp_06(a5)                 ; hl = $021A
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret
        moveq   #$40,d1                         ; LUT_flipper_y_offsets_02
        bsr     ss4c_yofs
        bcc.s   .ret
        move.l  #$00001A00,d1                   ; Vx + $00001A
        ; (dalej ss4c_kick)

; ---------------------------------------------------------------------
; ss4c_kick - wspolny koniec ksztaltow 0 i 2 flippera: Vy Sonica = g_sonic_bounce_vel_y, Vx Sonica += d1 (24 bity w skali long)
;   Wejscie : d1.l = dodatek do Vx (hi:lo:sub:0), a5
;   Niszczy : flagi
;   Oryginal: 02:98B4-02:98D2 i 02:997F-02:999D (dwie kopie w oryginale)
; ---------------------------------------------------------------------
ss4c_kick:
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)
        add.l   d1,sonic_vel_x(a5)
        rts

; ---------------------------------------------------------------------
; ss4c_yofs - compute_flipper_y_offset: ustawia Sonica na profilu lapy i rozstrzyga, czy lezy na niej
;   Wejscie : d1.w = przesuniecie tablicy od SS_YOFS0 (0 / $20 / $40), a2 = flipper, a5, a4
;   Wyjscie : Vy Sonica hi < 0 (leci w gore): C = 0, bez zmian. Inaczej sonic_y = y lapy + tablica[(sonic_x + $0C) & $1F] (bajt ze znakiem,
;             podpiksel bez zmian); bajt lo Vy < 3 -> C = 1 (Sonic lezy: wolajacy zmienia predkosci); >= 3 -> Vy = -Vy / 2 (24 bity,
;             zaokraglenie w dol) i C = 0
;   Niszczy : d0-d2, flagi
;   Oryginal: compute_flipper_y_offset 02:9AAF-02:9AFA
; ---------------------------------------------------------------------
ss4c_yofs:
        tst.b   sonic_vel_y_hi(a5)
        bpl.s   .down
        CLRC                                    ; and a / ret m: C = 0
        rts
.down:  move.b  sonic_x_lo(a5),d0
        add.b   #$0C,d0
        and.w   #$001F,d0                       ; l = (sonic_x + $0C) & $1F
        add.w   d1,d0
        add.w   #SS_YOFS0,d0                    ; hl = bc + l: adres SMS bajtu tablicy (>= $8000)
        move.b  (a4,d0.w),d2                    ; c = tablica[l]
        ext.w   d2                              ; b = $FF, gdy c ujemne (bit 7)
        add.w   OB_Y(a2),d2                     ; hl = (ix+5/6) + bc
        move.w  d2,sonic_y(a5)                  ; (podpiksel Sonica nietkniety)
        cmp.b   #$03,sonic_vel_y_lo(a5)         ; ld a,(sonic_vel_y) / cp $03 / jr nc
        bcc.s   .bounce
        SETC                                    ; scf / ret
        rts
.bounce:                                        ; @bounce_sonic_up_slightly: (hl, a) = -Vy, sra a / rr h / rr l
        move.l  sonic_vel_y(a5),d0
        neg.l   d0                              ; ~V + 1 (24 bity w skali long)
        asr.l   #1,d0                           ; polowa z zaokragleniem w dol; mlodszy bajt longa dostaje bit 0 -> maska
        and.l   #$FFFFFF00,d0
        move.l  d0,sonic_vel_y(a5)
        CLRC                                    ; and a / ret
        rts

; ---------------------------------------------------------------------
; ss_x_bounce - @fn_apply_special_stage_bouncies_x_vel 01:5727: Vx Sonica := 1,5 * (Vx lub -Vx) zaleznie od strony zderzaka
;   Wejscie : a5; Wyjscie : sonic_vel_x. Strona: bit 7 Vx hi porownany z bitem 7 ((sonic_x + $0C) & $1F) - $10 (Sonic w lewej polowie
;             kafla 32 px: ujemny); rozne -> inwersja (~V), potem +1 (adc 0), wynik X = V' + 1; Vx = X + X/2 (sra 24 bity)
;   Niszczy : d0-d2, flagi
; ---------------------------------------------------------------------
ss_x_bounce:
        move.l  sonic_vel_x(a5),d0              ; hl, c = Vx (hi:lo:sub:0)
        move.b  sonic_vel_x_hi(a5),d1
        and.b   #$80,d1                         ; b = znak Vx
        move.b  sonic_x_lo(a5),d2
        add.b   #$0C,d2
        and.b   #$1F,d2
        sub.b   #$10,d2
        and.b   #$80,d2                         ; znak polozenia w kaflu
        cmp.b   d1,d2
        beq.s   .same
        eor.l   #$FFFFFF00,d0                   ; cpl l / h / c
.same:  add.l   #$00000100,d0                   ; add hl,de (de = 1) / adc a,0: X = V' + 1
        move.l  d0,d1
        asr.l   #1,d1                           ; sra c / rr d / rr e
        and.l   #$FFFFFF00,d1
        add.l   d1,d0                           ; add hl,de / adc a,c
        move.l  d0,sonic_vel_x(a5)
        rts

; ---------------------------------------------------------------------
; ss_y_flip - wspolna czesc @special_11 i @special_16: Vy := -Vy, gdy wynik ujemny (Sonic spadal): dodatkowo - $38 (podbicie)
;   Wejscie : a5; Wyjscie : sonic_vel_y; Niszczy : d0, flagi
; ---------------------------------------------------------------------
ss_y_flip:
        move.l  sonic_vel_y(a5),d0
        neg.l   d0                              ; cpl + add hl,de (de = 1) + adc a,0
        bpl.s   .up                             ; and a / jp p: dodatnie (Sonic leciala w gore) zostaje
        add.l   #$FFFFC800,d0                   ; de = $FFC8: + $FFFFC8 (24 bity)
.up:    move.l  d0,sonic_vel_y(a5)
        rts

; ---------------------------------------------------------------------
; spx_11_ss_bumper - blok 11: okragly zderzak etapu specjalnego
;   Wejscie : a2 = Sonic, a5, a4 (wolane przez bra z sp_11)
;   Wyjscie : timer przerwy >= 8: brak skutku. Inaczej Vx (ss_x_bounce) i Vy (ss_y_flip) odbite; pozycja animacji = ((sonic_x + $0C) & $FFE0,
;             (sonic_y + $10) & $FFE0); timer przerwy = $10; SFX $07
;   Niszczy : d0-d2, flagi
;   Oryginal: @special_11_bumper_special_stage 01:56D6-01:5726
; ---------------------------------------------------------------------
spx_11_ss_bumper:
        cmp.b   #$08,g_special_stage_round_bumper_cooldown_timer(a5)
        bcc.s   .ret                            ; ret nc
        bsr     ss_x_bounce
        bsr     ss_y_flip
        move.w  sonic_x(a5),d0
        add.w   #$000C,d0
        and.w   #$FFE0,d0                       ; l & $E0
        move.w  d0,g_special_stage_round_bumper_anim_sprite_x(a5)
        move.w  sonic_y(a5),d0
        add.w   #$0010,d0
        and.w   #$FFE0,d0
        move.w  d0,g_special_stage_round_bumper_anim_sprite_y(a5)
        move.b  #$10,g_special_stage_round_bumper_cooldown_timer(a5)
        SFX     $07
.ret:   rts

; ---------------------------------------------------------------------
; spx_15_ss_bumper - blok 15: srodek belki (bez skutku, gdy trwa miganie)
;   Wejscie : a2 = Sonic, a5; Wyjscie : g_pal_flash_countdown_timer != 0: brak skutku. Inaczej Vx := -Vx, potem +-1 px (kierunek wg znaku wyniku:
;             ujemny -1 px, dodatni +1 px), miganie palety (licznik 4, indeks $0E, wartosc $3F), SFX $07
;   Niszczy : d0, flagi
;   Oryginal: @special_15_bouncebar_middle_special_stage 01:5791-01:57CC
; ---------------------------------------------------------------------
spx_15_ss_bumper:
        tst.b   g_pal_flash_countdown_timer(a5)
        bne.s   .ret                            ; ret nz
        move.l  sonic_vel_x(a5),d0
        neg.l   d0                              ; -V
        bmi.s   .neg
        add.l   #$00010000,d0                   ; de = $0100, c = 0
        bra.s   .st
.neg:   add.l   #$FFFF0000,d0                   ; de = $FF00, c = $FF
.st:    move.l  d0,sonic_vel_x(a5)
        bra.s   ss_flash
.ret:   rts

; ---------------------------------------------------------------------
; spx_16_ss_beam - blok 16: koniec belki: odbicie X (ss_x_bounce) i Y (ss_y_flip) jak zderzak, miganie palety
;   Wejscie : a2 = Sonic, a5; Niszczy : d0-d2, flagi
;   Oryginal: @special_16_bouncebar_end_special_stage 01:57CD-01:57F5
; ---------------------------------------------------------------------
spx_16_ss_beam:
        bsr     ss_x_bounce
        bsr     ss_y_flip
        ; (dalej ss_flash)

; ss_flash - @continue_from_other_bouncies 01:57BE: licznik migania 4, indeks $0E, kolor $3F, SFX $07
ss_flash:
        move.b  #$04,g_pal_flash_countdown_timer(a5)
        move.b  #$0E,g_pal_flash_idx(a5)
        move.b  #$3F,g_pal_flash_color_value(a5)
        SFX     $07
        rts

; ---------------------------------------------------------------------
; sonic_bumper_throb - pulsowanie okraglego zderzaka (wolane z sonic_objfunc, gdy timer przerwy != 0)
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : timer - 1; dla timera 0..5 i >= $0A (nie 6..9): mapa SS_THROB_MAP w pozycji (anim_x - kamera_x, anim_y - kamera_y) jako
;             sprite'y NAD Sonikiem (rs_front; oryginal pisze je od poczatku tablicy sprite'ow i potem przywraca wskaznik i licznik)
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: @fn_handle_round_bumper_throbbing_effect 01:5231-01:526D
; ---------------------------------------------------------------------
sonic_bumper_throb:
        move.b  g_special_stage_round_bumper_cooldown_timer(a5),d0
        subq.b  #1,d0                           ; dec a
        move.b  d0,g_special_stage_round_bumper_cooldown_timer(a5)
        cmp.b   #$06,d0
        bcs.s   .show                           ; a < 6: pokaz
        cmp.b   #$0A,d0
        bcs.s   .ret                            ; 6..9: ret c
.show:  move.w  g_special_stage_round_bumper_anim_sprite_y(a5),d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; de = y ekranowe
        move.w  g_special_stage_round_bumper_anim_sprite_x(a5),d3
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; hl = x ekranowe
        move.w  #SS_THROB_MAP,d1                ; bc = mapa
        bra     draw_sprite_string_front
.ret:   rts
