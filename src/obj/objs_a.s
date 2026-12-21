; =====================================================================
; objs_a.s - obiekty $10 Motobug, $0A eksplozja, $55 rozsypane pierscienie - WP-R7a
;
; Przeklad objfunc_10_badnik_motobug 01:6E0C, objfunc_0A_explosion 01:693F i
; objfunc_55_thrown_ring_on_sonic_damage 01:7B95 (dezasemblacja s1smsdisasm-gm; tylko odnosniki).
; Dane (sekwencje, mapy, tablica pierscieni) czytane z obrazu ROM pod a4 (adresy SMS < $8000).
;
; KONWENCJA: a2 = IX, a5 = baza stanu, a4 = baza obrazu ROM. Funkcje koncza sie rts (albo bra do
; procedury wspolnej); a2 zwracaja bez zmian; ruch i rysowanie robi dyspozytor (dispatch.s).
; Rejestry Z80 -> 68k: A = d0.b, BC = d1.w, DE = d2.w, HL = d3.w / wskaznik a0.
; Pola prywatne: OB_P17 = (ix+17), OB_P18 = (ix+18), OB_P21 = (ix+21) itd. (bajty, kolejnosc SMS).
; Predkosci OB_VX/OB_VY = long hi:lo:sub:0 (p24 wyrownany do lewej).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    obj_10_motobug
        xdef    obj_0A_explosion
        xdef    obj_55_rings
        xref    do_framed_animation             ; common.s
        xref    check_collision_with_sonic
        xref    enemy_touched_sonic

; adresy danych w obrazie ROM SMS (bank 1)
ROM_MOTOBUG_SEQ   equ   $6E96                   ; LUT_motobug_state_sequence (stan na 32 ticki, 0 = od poczatku)
ROM_MOTOBUG_ANIM  equ   $6EB1                   ; LUT_motobug_state_anim_ptrs (5 slow LE)
ROM_MOTOBUG_MAPS  equ   $6ECB                   ; SPRITEMAP_motobug_frames (klatka = 18 B)
ROM_EXPL_SEQ      equ   $69B7                   ; LUT_explosion_state_sequence
ROM_EXPL_MAPS     equ   $69BE                   ; SPRITEMAP_explosion_frames
ROM_RING_PTRS     equ   $7C17                   ; PTRTAB_thrown_ring_spriteptrs_and_sonicarts: 6 x (mapa LE, klatka Sonica)

        section code,code

; ---------------------------------------------------------------------
; obj_10_motobug - Motobug: stan z sekwencji (zmiana co 32 ticki), jazda, animacja, kolizja z Sonikiem
;   Wejscie : a2 = IX, a4, a5
;   Wyjscie : flagi b5 = 0, W = $0A, H = $10; Vx wg stanu (1: -1 px, 2: +1 px, inne 0), Vy = +2 px;
;             (P17:P18) += 8 (P18 = indeks stanu); mapa i licznik klatek z do_framed_animation;
;             tmp_06 = 3, tmp_07 = 2 (przesuniecie prostokata), tmp_00 = tmp_01 = 0;
;             przy trafieniu enemy_touched_sonic (wybuch w miejscu albo obrazenia Sonica); a2 bez zmian
;   Niszczy : d0-d5/a0-a1, flagi
;   Oryginal: objfunc_10_badnik_motobug 01:6E0C-01:6E95
; Algorytm: e = P18; stan = SEQ[e]; stan 0 -> P18 = 0 i od nowa (koniec tablicy). Stan 1 = jazda w lewo,
;   2 = w prawo, 3/4 = postoj (animacja tylko zwrot). P17:P18 to licznik 16-bit (+8 na tick = P18 + 1 co 32 ticki).
;   Pomijamy posredni zapis tmp_06 = SEQ + e (zawsze nadpisany $0203 przed jakimkolwiek odczytem).
; ---------------------------------------------------------------------
obj_10_motobug:
        bclr    #5,OB_FLAGS(a2)                 ; res 5,(ix+24): kolizje z mapa wlaczone
        move.b  #$0A,OB_W(a2)                   ; szerokosc 10
        move.b  #$10,OB_H(a2)                   ; wysokosc 16
        lea     ROM_MOTOBUG_SEQ(a4),a0          ; HL = LUT_motobug_state_sequence
        moveq   #0,d2
        move.b  OB_P18(a2),d2                   ; DE = e
.find:  moveq   #0,d3
        move.b  (a0,d2.w),d3                    ; a = stan
        bne.s   .found
        clr.b   OB_P18(a2)                      ; koniec tablicy: P18 = 0, od poczatku
        moveq   #0,d2
        bra.s   .find
.found: moveq   #0,d1                           ; Vx = 0 (stan >= 3)
        cmp.b   #1,d3
        bne.s   .not1
        move.l  #$FFFF0000,d1                   ; stan 1: Vx = $FF:FF:00 = -1 px
        bra.s   .cont
.not1:  cmp.b   #2,d3
        bne.s   .cont
        move.l  #$00010000,d1                   ; stan 2: Vx = +1 px
.cont:  move.l  d1,OB_VX(a2)                    ; (ix+7..9)
        moveq   #8,d0                           ; (P17:P18) += 8 jako 16 bit (add do pamieci: C przezywa)
        add.b   d0,OB_P17(a2)
        bcc.s   .noc
        addq.b  #1,OB_P18(a2)
.noc:   move.l  #$00020000,OB_VY(a2)            ; (ix+10..12) = 00 02 00: Vy = +2 px
        add.b   d3,d3                           ; stan * 2 (add a,a: 8 bitow, zawija)
        lea     ROM_MOTOBUG_ANIM(a4),a0
        adda.w  d3,a0
        moveq   #0,d1
        RDW_ROM a0,d1                           ; BC = sekwencja animacji stanu
        move.w  #ROM_MOTOBUG_MAPS,d2            ; DE = mapy klatek
        bsr     do_framed_animation
        move.b  #3,tmp_06(a5)                   ; tmp_06/07 = $0203 (przesuniecie x 3, y 2)
        move.b  #2,tmp_07(a5)
        clr.b   tmp_00(a5)                      ; tmp_00/01 = 0 (wybuch w miejscu); przed kolizja - clr zmienia flagi
        clr.b   tmp_01(a5)
        bsr     check_collision_with_sonic      ; C = 1 brak trafienia
        bcs.s   .ret
        bra     enemy_touched_sonic             ; call nc, enemy_touched_sonic
.ret:   rts

; ---------------------------------------------------------------------
; obj_0A_explosion - eksplozja po zniszczeniu wroga (powstaje w explode_object)
;   Wejscie : a2 = IX, a4, a5
;   Wyjscie : flagi b5 = 1 (bez kolizji z mapa); pierwszy tick (P21 != $AA): P17 = P22 = P23 = 0, P21 = $AA
;             i odbicie Sonica (patrz nizej); Vx = Vy = 0; animacja 3 klatek; P17 + 1, przy >= $18 typ = $FF
;   Niszczy : d0-d5/a0, flagi
;   Oryginal: objfunc_0A_explosion 01:693F-01:69B6
; Odbicie (gdy iy_00 b5, g_level != $12, Sonic w powietrzu (flagi b7 = 0), Vy hi >= 0):
;   Vy(24) = ~Vy + ((bounce_lo:sub + 1) mod 65536) + (bounce_hi << 16); inc de nie przenosi do bajtu hi,
;   a adc a,c dodaje przeniesienie z add hl,de - w 68k: dolne 16 bitow (lo:sub) zwiniete osobno, add.l z zawinieciem.
;   Znacznik P21 = $AA zostaje w nieczyszczonym slocie (spawn_object nie czysci) - wiernie jak w oryginale.
; ---------------------------------------------------------------------
obj_0A_explosion:
        bset    #5,OB_FLAGS(a2)
        cmp.b   #$AA,OB_P21(a2)
        beq.s   .main                           ; inicjalizacja juz byla
        clr.b   OB_P17(a2)
        move.b  #$AA,OB_P21(a2)
        clr.b   OB_P22(a2)
        clr.b   OB_P23(a2)
        btst    #5,iy_00(a5)
        beq.s   .main
        cmp.b   #$12,g_level(a5)
        beq.s   .main
        btst    #7,sonic_flags_ix_24(a5)        ; rlca / jr c: na ziemi - bez odbicia
        bne.s   .main
        tst.b   sonic_vel_y(a5)                 ; hi < 0 (jp m) - bez odbicia
        bmi.s   .main
        move.l  g_sonic_bounce_vel_y(a5),d1     ; bounce: hi:lo:sub:0
        move.l  d1,d2
        add.l   #$100,d2                        ; inc de (lo:sub + 1), bez przeniesienia do hi
        and.l   #$00FFFF00,d2
        and.l   #$FF000000,d1
        or.l    d1,d2                           ; d2 = bounce z lo:sub + 1
        move.l  sonic_vel_y(a5),d0
        not.l   d0                              ; cpl x3: ~Vy
        and.l   #$FFFFFF00,d0
        add.l   d2,d0                           ; add hl,de / adc a,c
        move.l  d0,sonic_vel_y(a5)
.main:  clr.l   OB_VX(a2)                       ; (ix+7..12) = 0
        clr.l   OB_VY(a2)
        move.w  #ROM_EXPL_SEQ,d1                ; BC = sekwencja
        move.w  #ROM_EXPL_MAPS,d2               ; DE = mapy
        bsr     do_framed_animation
        addq.b  #1,OB_P17(a2)
        cmp.b   #$18,OB_P17(a2)
        bcs.s   .ret                            ; ret c
        move.b  #$FF,OB_TYPE(a2)                ; zwolnienie slotu
.ret:   rts

; ---------------------------------------------------------------------
; obj_55_rings - rozsypane pierscienie po obrazeniach Sonica (jeden obiekt, rysowany klatkami Sonica)
;   Wejscie : a2 = IX (P17 = 6, P18 = 0 z damage_sonic), a4, a5
;   Wyjscie : flagi b5 = 1; iy_09 b0 = 1 (nietykalnosc Sonica: czyta go damage_sonic 00:35FD); tick nieparzysty: mapa i klatka
;             Sonica (g_sonic_sprite_index_override) z PTRTAB[P18], parzysty: mapa 0; Vy += $20 (24-bit);
;             pod dolem ekranu (cam_y + 256 < y): typ $FF i iy_09 b0 = 0; inaczej Vx = 0 i co 6 ticki P18 + 1 (mod 6)
;   Niszczy : d0-d1/a0, flagi
;   Oryginal: objfunc_55_thrown_ring_on_sonic_damage 01:7B95-01:7C16
; ---------------------------------------------------------------------
obj_55_rings:
        bset    #5,OB_FLAGS(a2)
        bset    #0,iy_09(a5)
        btst    #0,g_global_tick_counter_lo(a5)
        beq.s   .even
        moveq   #0,d0
        move.b  OB_P18(a2),d0
        move.w  d0,d1
        add.b   d0,d0
        add.b   d1,d0                           ; BC = P18 * 3 (8 bitow jak add a,a / add a,c)
        lea     ROM_RING_PTRS(a4),a0
        adda.w  d0,a0
        moveq   #0,d1
        RDW_ROM a0,d1                           ; DE = mapa
        move.w  d1,OB_SPRITE(a2)
        move.b  2(a0),g_sonic_sprite_index_override(a5)
        bra.s   .vy
.even:  clr.w   OB_SPRITE(a2)                   ; mapa 0 (A = 0 po and $01)
.vy:    add.l   #$00002000,OB_VY(a2)            ; Vy += $20 (sub), przeniesienie do lo/hi
        move.w  g_level_scroll_y_pix_lo(a5),d0
        add.w   #$100,d0                        ; inc h
        cmp.w   OB_Y(a2),d0
        bcc.s   .keep                           ; HL >= y: nie znika
        move.b  #$FF,OB_TYPE(a2)
        bclr    #0,iy_09(a5)
        rts
.keep:  clr.l   OB_VX(a2)                       ; Vx = 0
        subq.b  #1,OB_P17(a2)
        bne.s   .ret
        move.b  #6,OB_P17(a2)                   ; co 6 ticki nastepna klatka
        move.b  OB_P18(a2),d0
        addq.b  #1,d0
        cmp.b   #6,d0
        bcs.s   .st
        moveq   #0,d0
.st:    move.b  d0,OB_P18(a2)
.ret:   rts
