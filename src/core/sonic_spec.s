; =====================================================================
; sonic_spec.s - Sonic: bloki specjalne, zbieranie pierscieni, liczniki, iskry
; WP-R4b (docs/plan-rdzen.md 1.3, 1.7, 7). Oryginal: CODEPTRTAB_sonic_tile_specials 01:58E5 (procedury
; 01:54BC-01:58E4), @fn_try_collect_ring_in_ring_tile 01:4DEF, liczniki 01:4FEC/01:4FF5, iskry 01:4E51/01:4E8D.
;
; KONWENCJA (jak sonic.s): a2 = IX = rekord Sonica (slot 0), a5 = IY = baza stanu, a4 = baza obrazu ROM.
; Procedury niszcza d0-d7/a0-a1/a3 i flagi; a2/a4/a5 zachowuja. Wynik tylko w stanie.
;
; PREDKOSCI I POZYCJE 24-bit jako LONG wyrownany do lewej (hi:lo:sub:0), np. "ld (ix+10),0 / (ix+11),$F4 /
; (ix+12),$FF" (vy = $FFF400) = move.l #$FFF40000,OB_VY(a2). Dodanie 24-bit = jeden add.l.
;
; ZDARZENIA DZWIEKOWE: SFX/MUSICD z macros.i (kolejka audio_events, snd_event).
;
; ISKRY (draw_sprite 00:3581): wolaja draw_sprite z obj/dispatch.s (R6): d0.b = kafel, tmp_00/02 pozycja, tmp_04/06
; przesuniecie, a2 = Sonic -> drawable kind 2 trafia do rs_sonic (przepelnienie liczy obj_dl_over). Iskry sa wpisami 12..
; tablicy SMS, PRZED mapa Sonica. draw_sprite niszczy d0-d4/a0-a1 (d5-d7/a3 zachowane).
;
; BANK $0F (uwaga z review): sonic_objfunc przelacza slot 2 mapera na bank $0F (01:49E7-01:49EC) przed odczytem
; tablicy kodow 0F:B9ED, a bank 2 przywraca dopiero 01:4A1E - tylko gdy kod < $1C (galaz "kod >= $1C" omija
; przywrocenie). Skutki: (a) obj_tile_ptr z 01:49F5 (y + $10 < 0) czytalby 0F:BC00 zamiast 02:BC00, (b) przy kodzie
; >= $1C obj_motion Sonica dla y < 0 tez. W GHZ1 NIEOSIAGALNE: TABS_SPECIALS ma kody 0..10 (najwiekszy 10 = $0A),
; a Sonic ma y >= $10 po przycieciu (01:4D18; min y w refach = 15, furtka: powrot z toczenia przy y w [0,7]). Rdzen nie modeluje banku; przy
; wlaczeniu stref z kodami >= $1C (kontrola) trzeba dodac stan "wiersze ujemne = bank $0F" w obj_tile_ptr.
; Bloki bez przekladu maja wlasne etykiety spx_* w plikach stref (id $60B, $611, $615, $616, $618-$61A): teleport 0B
; (objs_sbz.s), bumpery/belka etapu specjalnego 11/15/16 (objs_ss.s), mosty 18-1A (objs_bri.s). Kody >= $1C: brak procedury.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    sonic_specials
        xdef    sonic_ring_tile
        xdef    sonic_invincible_tick
        xdef    sonic_shoes_tick
        xdef    sonic_sparkle_invinc
        xdef    sonic_sparkle_ring
        xdef    sp_08                           ; special_08_underwater 01:55A8 (woda: water.s)
        xref    damage_sonic            ; sonic_dmg.s
        xref    add_A_rings             ; rings.s (WP-R2)
        xref    random_A                ; irq.s
        xref    snd_event               ; snd.s
        xref    draw_sprite             ; obj/dispatch.s (R6): drawable kind 2 do rs_sonic (a2 = Sonic)
        xref    so_enforce_dir          ; sonic.s (01:568F)
        xref    spx_0B_teleport         ; objs_sbz.s (E6)
        xref    spx_11_ss_bumper        ; objs_ss.s (E2)
        xref    spx_15_ss_bumper
        xref    spx_16_ss_beam
        xref    spx_18_bridge           ; objs_bri.s (E3)
        xref    spx_19_bridge
        xref    spx_1A_bridge

        section code,code

; ---------------------------------------------------------------------
; sonic_specials - blok specjalny pod srodkiem Sonica (x+12, y+16): kolce, sprezyny, rampa, tasmociagi, poslizgi
;   Wejscie : d0.b = kod bloku 0..$1B (z TABS_SPECIALS; sonic_objfunc sam obsluguje kod 0 i >= $1C), a2 = Sonic,
;             a4/a5 jak wyzej
;   Wyjscie : stan zmieniony wg procedury kodu (predkosci, flagi, licznik tlumienia wejscia, dzwiek, damage_sonic)
;   Niszczy : d0-d1/a0-a1, flagi (damage_sonic: d0-d3/a0-a1)
;   Oryginal: CODEPTRTAB_sonic_tile_specials 01:58E5, skok 01:4A27 (jp (hl)); powrot = rts do sonic_objfunc
;   Algorytm: tablica przesuniec (dc.w cel-tablica) + jmp; kazdy kod = osobna procedura jak @special_NN.
;   Kolejnosc faz pozycji: faza = (x_lo + $0C) and $1F (8-bitowo, bez wplywu bajtu hi) liczona przez sp_phase.
; ---------------------------------------------------------------------
sonic_specials:
        cmp.b   #$1C,d0
        bcc   sp_rts                          ; kod >= $1C: brak procedury (zabezpieczenie, nie wolane)
        and.w   #$00FF,d0
        add.w   d0,d0
        move.w  sp_tab(pc,d0.w),d0
        jmp     sp_tab(pc,d0.w)

sp_tab:
        dc.w    sp_00-sp_tab,sp_01-sp_tab,sp_02-sp_tab,sp_03-sp_tab
        dc.w    sp_04-sp_tab,sp_05-sp_tab,sp_06-sp_tab,sp_07-sp_tab
        dc.w    sp_08-sp_tab,sp_09-sp_tab,sp_0A-sp_tab,sp_0B-sp_tab
        dc.w    sp_0C-sp_tab,sp_0D-sp_tab,sp_0E-sp_tab,sp_0F-sp_tab
        dc.w    sp_10-sp_tab,sp_11-sp_tab,sp_12-sp_tab,sp_13-sp_tab
        dc.w    sp_14-sp_tab,sp_15-sp_tab,sp_16-sp_tab,sp_17-sp_tab
        dc.w    sp_18-sp_tab,sp_19-sp_tab,sp_1A-sp_tab,sp_1B-sp_tab

sp_rts: rts

; ---------------------------------------------------------------------
; sp_phase - faza pozycji X w kafelku 32 px: d0.b = ((x_lo + $0C) and $1F)
;   Oryginal: ld a,(ix+2) / add a,$0C / and $1F (wspolny poczatek sprezyn i rampy)
;   Niszczy : d0; flagi wg and.b
; ---------------------------------------------------------------------
sp_phase:
        move.b  OB_X+1(a2),d0                   ; (ix+2) = bajt lo pikseli X
        add.b   #$0C,d0
        and.b   #$1F,d0
        rts

; --- 00: nic - 01:54BC (sonic_objfunc robi to sam inline; tu dla kompletu tablicy) ---
sp_00:  btst    #7,iy_06(a5)
        bne   sp_rts
        bclr    #4,OB_FLAGS(a2)                 ; res 4,(ix+24): poza woda
        rts

; --- 01: kolce 01:54C6 - rana, gdy Sonic zyje (iy_05 b0 = 0); jp z,damage_sonic ---
sp_01:  btst    #0,iy_05(a5)
        bne   sp_rts
        bra     damage_sonic

; --- 02: koniec rampy 01:54CE - wybicie w gore przy Vx > $0300 ---
;   Warunki: faza >= $1A; toczenie (b0) albo w powietrzu (b2: po rrca bit 1 = dawny bit 2); Vx hi >= 0;
;   lo:sub >= $0301. Vy = -(2 * Vx(hi:lo)) (16-bit: add hl,hl / cpl / inc), sub = 0. Dzwiek 5.
sp_02:  bsr     sp_phase
        cmp.b   #$1A,d0
        bcs   sp_rts                          ; cp $1A / ret c
        btst    #0,OB_FLAGS(a2)                 ; rrca / jr c (b0 = toczenie)
        bne.s   .cont
        btst    #2,OB_FLAGS(a2)                 ; and $02 po rrca = dawny bit 2 (w powietrzu); ret z
        beq   sp_rts
.cont:  btst    #7,OB_VX(a2)                    ; bit 7,(ix+9): Vx ujemny -> ret
        bne   sp_rts
        move.l  OB_VX(a2),d0
        lsr.l   #8,d0                           ; d0.w = HL = (ix+8):(ix+7) = lo:sub
        cmp.w   #$0301,d0                       ; sbc hl,de: C gdy hl < $0301 -> ret c
        bcs   sp_rts
        move.w  OB_VX(a2),d0                    ; hl = (ix+9):(ix+8) = hi:lo
        add.w   d0,d0                           ; add hl,hl
        neg.w   d0                              ; cpl l / cpl h / inc hl = neg
        move.w  d0,OB_VY(a2)                    ; (ix+12):(ix+11) = hi:lo predkosci Y
        clr.b   OB_VY+2(a2)                     ; (ix+10) = 0 (czesc ulamkowa)
        SFX     $05
        rts

; --- 03: sprezyna w lewo 01:550F - faza >= $10: Vx = -8 px, zwrot w lewo (b1), dzwiek 4 ---
sp_03:  bsr     sp_phase
        cmp.b   #$10,d0
        bcs   sp_rts                          ; cp $10 / ret c
        move.l  #$FFF80000,OB_VX(a2)            ; sub 0, lo $F8, hi $FF
        bset    #1,OB_FLAGS(a2)
        SFX     $04
        rts

; --- 04: sprezyna w gore 01:552D - faza >= $10, na ziemi, nie z kopii flag b7: Vy = -12 px ---
sp_04:  bsr     sp_phase
        cmp.b   #$10,d0
        bcs   sp_rts
        btst    #7,OB_FLAGS(a2)                 ; bit 7,(ix+24) / ret z: tylko na ziemi
        beq   sp_rts
        btst    #7,g_sonic_flags_copy(a5)       ; and $80 / ret nz
        bne   sp_rts
        bclr    #6,iy_06(a5)                    ; res 6: koniec ogluszenia
        move.l  #$FFF40000,OB_VY(a2)            ; lo $F4, hi $FF
        SFX     $04
        rts

; --- 05: sprezyna w prawo 01:5556 - faza < $10: Vx = +8 px, zwrot w prawo, dzwiek 4 ---
sp_05:  bsr     sp_phase
        cmp.b   #$10,d0
        bcc   sp_rts                          ; cp $10 / ret nc
        bclr    #6,iy_06(a5)
        move.l  #$00080000,OB_VX(a2)
        bclr    #1,OB_FLAGS(a2)
        SFX     $04
        rts

; --- 06/07: tasmociag w lewo/prawo 01:5578/01:5590 - tylko na ziemi: X += -1,5 / +2 px (24-bit) ---
sp_06:  btst    #7,OB_FLAGS(a2)
        beq   sp_rts
        add.l   #$FFFE8000,OB_X(a2)             ; hl + $FE80, hi + $FF + C
        rts
sp_07:  btst    #7,OB_FLAGS(a2)
        beq   sp_rts
        add.l   #$00020000,OB_X(a2)             ; hl + $0200, hi + $00 + C
        rts

; --- 08: woda 01:55A8 - plusk (SFX $12) przy wejsciu, flaga b4 ---
sp_08:  btst    #4,OB_FLAGS(a2)
        bne.s   .set
        SFX     $12
.set:   bset    #4,OB_FLAGS(a2)
        rts

; --- 09: sprezyna w gore 01:55B6 - wezsza strefa (faza $08..$17), reszta jak 04 ---
sp_09:  bsr     sp_phase
        cmp.b   #$08,d0
        bcs   sp_rts                          ; cp $08 / ret c
        cmp.b   #$18,d0
        bcc   sp_rts                          ; cp $18 / ret nc
        btst    #7,OB_FLAGS(a2)
        beq   sp_rts
        btst    #7,g_sonic_flags_copy(a5)
        bne   sp_rts
        bclr    #6,iy_06(a5)
        move.l  #$FFF40000,OB_VY(a2)
        SFX     $04
        rts

; --- 0A: GHZ2 - dzwiek spadania 01:55E2 (tylko gdy Vy hi >= 0) ---
sp_0A:  btst    #7,OB_VY(a2)                    ; bit 7,(ix+12) / ret nz
        bne   sp_rts
        SFX     $05
        rts

; --- 0B: teleport 01:55EB - poza GHZ1 (tablica regionow 01:5643 nie jest w obrazie danych rdzenia) ---
sp_0B:  bra     spx_0B_teleport                 ; objs_sbz.s (E6)

; --- 0C: podwodne przyspieszenie w lewo 01:565C: Vx += -8 sub-px (24-bit) + plusk jak 08 ---
sp_0C:  add.l   #$FFFFF800,OB_VX(a2)            ; hl + $FFF8, hi + $FF + C
        bra     sp_08

; --- 0D..10: poslizgi 01:567C/01:56A6/01:56B6/01:56C6 - stala Vx, zwrot, tlumienie wejscia 6 tickow ---
sp_0D:  move.l  #$00050000,OB_VX(a2)            ; +5 px
        bclr    #1,OB_FLAGS(a2)
        bra.s   sp_supp
sp_0E:  move.l  #$00060000,OB_VX(a2)            ; +6 px
        bclr    #1,OB_FLAGS(a2)
        bra.s   sp_supp
sp_0F:  move.l  #$FFFB0000,OB_VX(a2)            ; -5 px
        bset    #1,OB_FLAGS(a2)
        bra.s   sp_supp
sp_10:  move.l  #$FFFA0000,OB_VX(a2)            ; -6 px
        bset    #1,OB_FLAGS(a2)
sp_supp:                                        ; @set_directional_input_suppression 01:568A
        move.b  #$06,g_directional_input_suppression_timer(a5)
        bra     so_enforce_dir                  ; 01:568F (sonic.s): wejscie |= $0F, Vy = 4, flagi b0/b2 = 0

; --- 11/15/16: bumpery etapu specjalnego 01:56D6/01:5791/01:57CD - poza GHZ1 ---
sp_11:  bra     spx_11_ss_bumper                ; objs_ss.s (E2)
sp_15:  bra     spx_15_ss_bumper
sp_16:  bra     spx_16_ss_beam

; --- 12..14: sprezyny w gore w etapie specjalnym 01:5761/01:5771/01:5781: Vy = -10/-12/-14 px, dzwiek 4 ---
sp_12:  move.l  #$FFF60000,OB_VY(a2)
        bra.s   sp_spr
sp_13:  move.l  #$FFF40000,OB_VY(a2)
        bra.s   sp_spr
sp_14:  move.l  #$FFF20000,OB_VY(a2)
sp_spr: SFX     $04
        rts

; --- 17: blyskawica SKY1 01:57F6 - gdy g_lightning_timer >= $82 i Sonic zyje: rana ---
sp_17:  move.w  g_lightning_timer(a5),d0
        cmp.w   #$0082,d0                       ; sbc hl,de / ret c
        bcs   sp_rts
        btst    #0,iy_05(a5)
        bne   sp_rts
        bra     damage_sonic

; --- 18..1A: mosty rozpadajace sie 01:5808/01:584B/01:5883 (spawn obiektu $2E, lata ukladu) - poza GHZ1 ---
sp_18:  bra     spx_18_bridge                   ; objs_bri.s (E3)
sp_19:  bra     spx_19_bridge
sp_1A:  bra     spx_1A_bridge

; --- 1B: blokada wejscia przy wyjsciu w gore poza ekran 01:58D0 ---
sp_1B:  btst    #7,OB_FLAGS(a2)                 ; tylko na ziemi
        beq   sp_rts
        move.w  OB_Y(a2),d0
        cmp.w   g_level_scroll_y(a5),d0         ; sbc hl,de: C gdy y < scroll_y; ret nc
        bcc   sp_rts
        move.b  #$FF,g_inputs_player_1(a5)
        rts

; ---------------------------------------------------------------------
; sonic_ring_tile - zebranie pierscienia z bloku ukladu (x+12, y+8): XOR bitu bloku, lata kafla, iskra, licznik
;   Wejscie : a0 = wskaznik NATYWNY na bajt ukladu (obj_tile_ptr dla bc=$0C, de=$08), a2 = Sonic, a4/a5
;             d0.b = numer bloku and $7F ($79..$7F; procedura sama czyta pelny bajt spod a0)
;   Wyjscie : jesli zebrano: bajt ukladu ^= bit (1 albo 2 wg bitu 4 pozycji X), g_screen_tile_replace_x/y/_data_ptr
;             (lata, jedna na tick), g_ring_sparkle_sprite_x/y i licznik 6, add_A_rings(1)
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: @fn_try_collect_ring_in_ring_tile 01:4DEF (wolane z 01:4C36; potem ret do 01:4C39)
;   Algorytm: warunek: y - scroll_y >= $10 (bez znaku, 16-bit). Bit bloku b = ((x+12) >> 4 and 1) + 1; blok and b = 0
;   -> nic. Inaczej lata w (x+12) and $FFF0, ((y+8) and $E0) + 8 (tylko bajt lo; bajt hi bez zmian).
; ---------------------------------------------------------------------
sonic_ring_tile:
        move.w  OB_Y(a2),d0
        sub.w   g_level_scroll_y(a5),d0         ; hl = y - scroll_y; ret c (pozyczka)
        bcs     .r
        cmp.w   #$0010,d0                       ; sbc hl,bc ($10); ret c
        bcs     .r
        move.w  OB_X(a2),d1
        add.w   #$000C,d1                       ; hl = x + $0C
        move.b  (a0),d2                         ; c = bajt bloku (z bitem 7 priorytetu)
        move.w  d1,d0
        lsr.w   #4,d0                           ; rrca x 4 / and 1: bit 4 pozycji
        and.w   #$0001,d0
        addq.b  #1,d0                           ; b = 1 albo 2
        move.b  d2,d3
        and.b   d0,d3                           ; a = c and b; ret z
        beq     .r
        and.w   #$FFF0,d1                       ; l and $F0 (bajt hi bez zmian)
        move.w  d1,g_screen_tile_replace_x(a5)
        move.w  d1,g_ring_sparkle_sprite_x(a5)
        eor.b   d0,d2                           ; xor b: pierscien zebrany
        cmpa.l  layout_ptr(a5),a0               ; wiersze ujemne = kopia ROM przed buforem (zapis w ROM SMS bez skutku)
        bcs.s   .norw
        move.b  d2,(a0)
.norw:
        move.w  OB_Y(a2),d1
        addq.w  #8,d1                           ; hl = y + 8
        move.b  d1,d3
        and.b   #$E0,d3
        add.b   #$08,d3                         ; add a,8 (8-bitowo; bez przeniesienia do h)
        and.w   #$FF00,d1
        move.b  d3,d1                           ; l = a
        move.w  d1,g_screen_tile_replace_y(a5)
        move.w  d1,g_ring_sparkle_sprite_y(a5)
        move.b  #$06,g_ring_sparkle_sprite_countdown_timer(a5)
        move.w  #TILEREPLACE_RING,g_screen_tile_replace_data_ptr(a5)
        moveq   #1,d0                           ; a = 1: jeden pierscien
        bsr     add_A_rings
.r:     rts

; ---------------------------------------------------------------------
; sonic_invincible_tick - licznik niesmiertelnosci co 4. tick; po wygasnieciu res iy_08 b0 i muzyka poziomu
;   Wejscie : a5 (wolane, gdy iy_08 b0 = 1)
;   Wyjscie : g_invincibility_countdown_timer - 1 (tick and 3 = 0); 0 -> iy_08 b0 = 0, zdarzenie MUSIC g_level_music
;   Niszczy : d0, flagi
;   Oryginal: @fn_handle_invincibility 01:4FF5
; ---------------------------------------------------------------------
sonic_invincible_tick:
        move.b  g_global_tick_counter+1(a5),d0  ; a = (g_global_tick_counter) = mlodszy bajt
        and.b   #3,d0
        bne.s   .r                              ; ret nz
        subq.b  #1,g_invincibility_countdown_timer(a5)
        bne.s   .r                              ; dec (hl) / ret nz
        bclr    #0,iy_08(a5)
        move.b  g_level_music(a5),d0            ; ld a,(g_level_music) / rst $18
        MUSICD
.r:     rts

; ---------------------------------------------------------------------
; sonic_shoes_tick - licznik butow: dec (ix+21) (wolane co 4. tick z sonic_objfunc)
;   Wejscie : a2 = Sonic;  Wyjscie : OB_P21(a2) - 1;  Niszczy : flagi
;   Oryginal: @fn_handle_speed_shoes_timer 01:4FEC
; ---------------------------------------------------------------------
sonic_shoes_tick:
        subq.b  #1,OB_P21(a2)
        rts

; ---------------------------------------------------------------------
; sonic_sparkle_ring - iskra zebranego pierscienia (licznik 6..1): 1 albo 2 sprite'y
;   Wejscie : a5 (wolane, gdy g_ring_sparkle_sprite_countdown_timer != 0), a2 = Sonic
;   Wyjscie : licznik - 1; tmp_00 = x iskry, tmp_02 = y iskry, tmp_04/06 = przesuniecia ostatniego sprite'a
;             (druga iskra: 8, 2; pierwsza: 0, -2); drawables w rs_sonic (przez draw_sprite): kafel $B2 (gdy licznik >= 3), potem $5A
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: @fn_handle_ring_sparkle_sprites 01:4E51 (kafle 01:4E71 $B2, 01:4E82 $5A)
; ---------------------------------------------------------------------
sonic_sparkle_ring:
        move.b  g_ring_sparkle_sprite_countdown_timer(a5),d4
        subq.b  #1,d4                           ; dec a
        move.b  d4,g_ring_sparkle_sprite_countdown_timer(a5)
        move.w  g_ring_sparkle_sprite_x(a5),d1
        STW_LE  d1,tmp_00(a5)
        move.w  g_ring_sparkle_sprite_y(a5),d1
        STW_LE  d1,tmp_02(a5)
        clr.w   tmp_04(a5)                      ; hl = 0
        move.w  #$FEFF,tmp_06(a5)               ; hl = $FFFE (bajty LE: FE FF)
        cmp.b   #$03,d4
        bcs.s   .second                         ; cp 3 / jr c: tylko jedna iskra
        moveq   #$B2-256,d0                     ; ld a,$B2 (moveq: znak, maskowane w draw_sprite)
        bsr     draw_sprite
        move.w  #$0800,tmp_04(a5)               ; hl = 8 (bajty LE: 08 00)
        move.w  #$0200,tmp_06(a5)               ; hl = 2 (bajty LE: 02 00)
.second:
        moveq   #$5A,d0
        bsr     draw_sprite
        rts

; ---------------------------------------------------------------------
; sonic_sparkle_invinc - iskra niesmiertelnosci: sprite przy Sonicu + co 8 tickow nowe przesuniecia z RNG
;   Wejscie : a5 (wolane, gdy iy_08 b0 = 1)
;   Wyjscie : tmp_00 = sonic_x, tmp_02 = sonic_y, tmp_04..07 = bufor przesuniec (buf0 gdy bit 1 licznika tickow
;             = 0, inaczej buf1); rs_sonic: kafel $94 (bit 2 = 0) albo $96; gdy tick and 7 = 0: 2 x random_A and $0F
;             do bufora (bit 3 ticku wybiera bufor), bajt wyzszy 0
;   Niszczy : d0-d5/a0-a1, flagi
;   Oryginal: @fn_handle_invincibility_sparkle_sprite 01:4E8D (RNG 01:4ECF); bufory $D2F3/$D2F7 (2 x 2 slowa)
;   Uwaga  : rrca x 3 oryginalu = bity 1 (bufor) i 2 (kafel) licznika; ldi nie zmienia C ani A.
; ---------------------------------------------------------------------
sonic_sparkle_invinc:
        move.w  sonic_x(a5),d1
        STW_LE  d1,tmp_00(a5)                   ; tmp_00 = sonic_x
        move.w  sonic_y(a5),d1
        STW_LE  d1,tmp_02(a5)                   ; tmp_02 = sonic_y
        move.b  g_global_tick_counter+1(a5),d4  ; a = (g_global_tick_counter)
        lea     g_invincibility_sparkle_position_buffer_0(a5),a0
        btst    #1,d4                           ; rrca x 2: C = bit 1 -> bufor 1
        beq.s   .b0
        lea     g_invincibility_sparkle_position_buffer_1(a5),a0
.b0:    move.b  (a0)+,tmp_04(a5)                ; ldi x 4: tmp_04..07 = bufor
        move.b  (a0)+,tmp_05(a5)
        move.b  (a0)+,tmp_06(a5)
        move.b  (a0)+,tmp_07(a5)
        moveq   #$94-256,d0                     ; ld a,$94 ... $96 gdy bit 2 licznika
        btst    #2,d4
        beq.s   .draw
        moveq   #$96-256,d0
.draw:  bsr     draw_sprite
        move.b  g_global_tick_counter+1(a5),d4  ; ld a,(tick) / ld c,a
        move.b  d4,d5                           ; c = tick
        and.b   #$07,d4
        bne.s   .r                              ; ret nz: nowe przesuniecia co 8 tickow
        lea     g_invincibility_sparkle_position_buffer_0(a5),a0
        btst    #3,d5                           ; bit 3,c: bufor 1
        beq.s   .l0
        lea     g_invincibility_sparkle_position_buffer_1(a5),a0
.l0:    moveq   #1,d4                           ; b = 2 (djnz)
.lp:    bsr     random_A                        ; zachowuje a0 (oryginal: push/pop hl)
        and.b   #$0F,d0
        move.b  d0,(a0)+                        ; slowo LE: bajt lo = losowy, hi = 0
        clr.b   (a0)+
        dbf     d4,.lp
.r:     rts
