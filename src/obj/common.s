; =====================================================================
; common.s - wspolne procedury obiektow - WP-R6
;
; Przeklad check_collision_with_sonic 00:3956, enemy_touched_sonic 00:35E5, explode_object_IX 00:36BE,
; add_CHL_points_to_score_in_BCD 00:39D8, do_framed_animation 01:7C41, spawn_object 01:7C7B,
; put_sonic_y_pos_on_platform 01:7CC1 i calc_level_offset_HL_and_mask_C 00:0C02 (dezasemblacja s1smsdisasm-gm; tylko odnosniki).
;
; KONWENCJA: a2 = IX, a5 = baza stanu, a4 = baza obrazu ROM. Rejestry Z80 -> 68k: A = d0.b, BC = d1.w (C = d1.b),
;   DE = d2.w (D = starszy bajt, E = mlodszy), HL = d3.w / wskaznik a0. Wynik "C jak w Z80" = flaga C po rts.
;   Procedury niszcza d0-d4/a0(/a1 w spawn_object) (opisane w naglowkach), d5-d7/a2/a3 zachowane.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    check_collision_with_sonic
        xdef    enemy_touched_sonic
        xdef    explode_object
        xdef    add_points
        xdef    do_framed_animation
        xdef    put_sonic_on_platform
        xdef    spawn_object
        xdef    level_mask
        xref    snd_event                       ; snd.s (makra SFX)
        xref    damage_sonic                    ; sonic_dmg.s (WP-R4b)

        section code,code

; ---------------------------------------------------------------------
; check_collision_with_sonic - kolizja prostokata obiektu z prostokatem Sonica
;   Wejscie : a2 = IX, tmp_06 = przesuniecie X prostokata obiektu (bajt), tmp_07 = przesuniecie Y (bajt),
;             OB_W/OB_H obiektu = prawy/dolny brzeg wzgledem pozycji, a5
;   Wyjscie : C = 1 BRAK trafienia (takze gdy Sonic umiera - iy_05 b0), C = 0 trafienie (bcs po wywolaniu)
;   Niszczy : d0-d2, flagi
;   Oryginal: check_collision_with_sonic 00:3956-00:39AB
; Algorytm (sumy 16-bit z zawijaniem, porownania bez znaku, kolejnosc jak w oryginale):
;   brak, gdy x + szer < sonic_x  albo  sonic_x + sonic_szer < x + tmp_06  albo
;             y + wys  < sonic_y  albo  sonic_y + sonic_wys  < y + tmp_07.   Ostatnie porownanie daje wynik w C.
; ---------------------------------------------------------------------
check_collision_with_sonic:
        btst    #0,iy_05(a5)
        beq.s   .alive
        SETC                                    ; scf / ret nz: Sonic umiera
        rts
.alive: moveq   #0,d0
        move.b  OB_W(a2),d0                     ; C = szerokosc obiektu
        move.w  OB_X(a2),d1
        add.w   d0,d1                           ; HL = x + szer
        cmp.w   sonic_x(a5),d1                  ; xor a / sbc hl,de (de = sonic_x): C = HL < sonic_x
        bcs.s   .ret
        move.w  OB_X(a2),d2
        moveq   #0,d0
        move.b  tmp_06(a5),d0
        add.w   d0,d2                           ; DE = x + tmp_06
        moveq   #0,d0
        move.b  sonic_size_x(a5),d0
        move.w  sonic_x(a5),d1
        add.w   d0,d1                           ; HL = sonic_x + sonic_szer
        cmp.w   d2,d1                           ; C = HL < DE
        bcs.s   .ret
        moveq   #0,d0
        move.b  OB_H(a2),d0
        move.w  OB_Y(a2),d1
        add.w   d0,d1                           ; HL = y + wys
        cmp.w   sonic_y(a5),d1
        bcs.s   .ret
        move.w  OB_Y(a2),d2
        moveq   #0,d0
        move.b  tmp_07(a5),d0
        add.w   d0,d2                           ; DE = y + tmp_07
        moveq   #0,d0
        move.b  sonic_size_y(a5),d0
        move.w  sonic_y(a5),d1
        add.w   d0,d1                           ; HL = sonic_y + sonic_wys
        cmp.w   d2,d1                           ; wynik w C
.ret:   rts

; ---------------------------------------------------------------------
; enemy_touched_sonic - kontakt wroga ze Sonikiem
;   Wejscie : a2 = IX (wrog), a5; tmp_00/tmp_01 = przesuniecie wybuchu (bajty) dla explode_object
;   Wyjscie : Sonic umiera (iy_05 b0) -> nic; niesmiertelnosc (iy_08 b0), toczenie (flagi Sonica b0) albo
;             skok/toczenie w powietrzu (b2) -> explode_object; inaczej damage_sonic (ogonowo)
;   Niszczy : jak explode_object / damage_sonic
;   Oryginal: enemy_touched_sonic 00:35E5-00:35FC
; Uwaga: po rrca w oryginale "and $02" testuje dawny bit 2 flag (w powietrzu).
; ---------------------------------------------------------------------
enemy_touched_sonic:
        btst    #0,iy_05(a5)
        bne.s   .ret
        btst    #0,iy_08(a5)
        bne.s   explode_object
        btst    #0,sonic_flags_ix_24(a5)
        bne.s   explode_object
        btst    #2,sonic_flags_ix_24(a5)
        bne.s   explode_object
        bra     damage_sonic
.ret:   rts

; ---------------------------------------------------------------------
; explode_object - zamiana obiektu w eksplozje ($0A) i 100 punktow
;   Wejscie : a2 = IX, tmp_00 = przesuniecie X (bajt bez znaku), tmp_01 = przesuniecie Y (bajt bez znaku), a5
;   Wyjscie : typ = $0A, x += tmp_00, y += tmp_01 (16-bit, subpiksele bez zmian), mapa = 0, efekt dzwiekowy 1,
;             wynik + 100 (add_points); pozostale pola slotu bez zmian
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: explode_object_IX 00:36BE-00:36F8
; ---------------------------------------------------------------------
explode_object:
        move.b  #$0A,OB_TYPE(a2)
        moveq   #0,d0
        move.b  tmp_00(a5),d0
        add.w   d0,OB_X(a2)
        moveq   #0,d0
        move.b  tmp_01(a5),d0
        add.w   d0,OB_Y(a2)
        clr.w   OB_SPRITE(a2)
        SFX     1                               ; rst $28: wybuch
        moveq   #0,d1                           ; C = 0
        move.w  #$0100,d2                       ; DE = $0100: 100 punktow BCD
        ; ciag dalszy: add_points (bez rts)

; ---------------------------------------------------------------------
; add_points - dodaje C:D:E (BCD) do wyniku; zycie co 50000 pkt
;   Wejscie : d1.b = C (setki tysiecy/dziesiatki tysiecy BCD), d2.w = DE (D = starszy, E = mlodszy bajt BCD), a5;
;             operandy musza byc poprawnym BCD
;   Wyjscie : g_score_BCD (4 B, bajt 0 najstarszy) += C:D:E; gdy nowy bajt g_score_BCD+1 >= bonus
;             (g_next_life_bonus_10000s_BCD): bonus += 5 (BCD), g_lives + 1, efekt dzwiekowy $09
;   Niszczy : d0-d4/a0, flagi (X po abcd)
;   Oryginal: add_CHL_points_to_score_in_BCD 00:39D8-00:3A02
; Algorytm: lancuch abcd od najmlodszego bajtu (00:39D8 add+daa = abcd z X = 0, dalej adc+daa = abcd z X).
;   Przeniesienie X przezywa move.b/moveq (nie zmieniaja X); shifty zmieniajace X wykonane przed lancuchem.
; ---------------------------------------------------------------------
add_points:
        move.b  d2,d0                           ; E
        lsr.w   #8,d2                           ; D (przed CLRX: lsr zmienia X)
        lea     g_score_BCD(a5),a0
        move.b  3(a0),d3
        CLRX                                    ; add a,(hl) = bez przeniesienia
        abcd    d0,d3                           ; (D2BD) += E
        move.b  d3,3(a0)
        move.b  2(a0),d3
        abcd    d2,d3                           ; (D2BC) += D + X
        move.b  d3,2(a0)
        move.b  1(a0),d3
        abcd    d1,d3                           ; (D2BB) += C + X
        move.b  d3,1(a0)
        move.b  d3,d4                           ; ld c,a: nowy bajt dziesiatek tysiecy
        moveq   #0,d0
        move.b  (a0),d3
        abcd    d0,d3                           ; (D2BA) += 0 + X
        move.b  d3,(a0)
        move.b  g_next_life_bonus_10000s_BCD(a5),d0
        cmp.b   d0,d4                           ; cp (hl): C = nowy bajt < bonus
        bcs.s   .ret
        moveq   #5,d1
        CLRX
        abcd    d1,d0                           ; bonus + 5 (daa)
        move.b  d0,g_next_life_bonus_10000s_BCD(a5)
        addq.b  #1,g_lives(a5)
        SFX     9                               ; rst $28: dodatkowe zycie
.ret:   rts

; ---------------------------------------------------------------------
; do_framed_animation - animacja klatkowa obiektu: klatka trwa czas + 1 tickow
;   Wejscie : a2 = IX, d1.w = BC = adres SMS sekwencji (pary: klatka, czas; $FF = od poczatku),
;             d2.w = DE = adres SMS bazy map sprite'ow (mapa = baza + klatka * 18), a4, a5
;   Wyjscie : OB_SPRITE = mapa biezacej klatki; OB_P22 = licznik klatki + 1; gdy czas < licznik: OB_P22 = 0 i
;             OB_P23 += 2 (wskaznik pary); koniec sekwencji ($FF) zeruje OB_P23
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: do_framed_animation 01:7C41-01:7C7A (rejestry BC/HL po powrocie niewykorzystywane w GHZ1)
; ---------------------------------------------------------------------
do_framed_animation:
        moveq   #0,d3
        move.b  OB_P23(a2),d3                   ; L = indeks pary
        lea     (a4,d1.w),a0                    ; sekwencja w obrazie ROM
.find:  move.b  (a0,d3.w),d0
        cmp.b   #$FF,d0
        bne.s   .found
        moveq   #0,d3                           ; koniec sekwencji: indeks 0
        clr.b   OB_P23(a2)
        bra.s   .find
.found: move.b  1(a0,d3.w),d4                   ; czas klatki
        moveq   #0,d1                           ; BC juz niepotrzebne (sekwencja w a0)
        move.b  d0,d1                           ; klatka
        move.w  d1,d0
        add.w   d0,d0                           ; klatka * 2
        lsl.w   #4,d1                           ; klatka * 16
        add.w   d0,d1                           ; klatka * 18
        add.w   d2,d1                           ; + baza map
        move.w  d1,OB_SPRITE(a2)
        addq.b  #1,OB_P22(a2)
        cmp.b   OB_P22(a2),d4                   ; cp (ix+22): ret nc gdy czas >= licznik
        bcc.s   .ret
        clr.b   OB_P22(a2)
        addq.b  #2,OB_P23(a2)
.ret:   rts

; ---------------------------------------------------------------------
; put_sonic_on_platform - Sonic stoi na platformie IX
;   Wejscie : a2 = platforma, d1.w = BC (wysokosc wierzchu, zwykle $0010), d2.w = DE (przesuniecie Y ze znakiem,
;             w subpikselach: pozycja po ruchu w tym ticku), a5
;   Wyjscie : nic, gdy Sonic ogluszony (iy_06 b6). Inaczej sonic_y = ((Y platformy 24-bit + DE) >> 8) + BC -
;             sonic_wys (subpiksel Sonica bez zmian), OB_VY Sonica = g_sonic_bounce_vel_y, flagi Sonica b7
;   Niszczy : d0-d3, flagi
;   Oryginal: put_sonic_y_pos_on_platform 01:7CC1-01:7CF5
; ---------------------------------------------------------------------
put_sonic_on_platform:
        btst    #6,iy_06(a5)
        bne.s   .ret
        move.l  OB_Y(a2),d0                     ; piksele.w, sub.b, 0.b
        move.w  d2,d3
        ext.l   d3
        lsl.l   #8,d3                           ; DE ze znakiem w skali p24
        add.l   d3,d0                           ; Y + DE (24-bit z zawijaniem)
        swap    d0                              ; d0.w = nowe piksele (l = h, h = A)
        add.w   d1,d0                           ; + BC
        moveq   #0,d3
        move.b  sonic_size_y(a5),d3
        sub.w   d3,d0
        move.w  d0,sonic_y(a5)
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)
        bset    #7,sonic_flags_ix_24(a5)
.ret:   rts

; ---------------------------------------------------------------------
; spawn_object - szuka wolnego slotu 1..31 (typ $FF); NIE czysci slotu (stare bajty prywatne i flagi zostaja)
;   Wejscie : a5
;   Wyjscie : C = 0 -> a0 = a1 = wolny slot (rekord natywny); C = 1 -> brak miejsca (a0/a1 nieokreslone)
;             (a1 dla kontraktu z damage_sonic, R4b; a0 = HL oryginalu). a2/a4/a5 zachowane
;   Niszczy : d0/a0/a1, flagi
;   Oryginal: spawn_object 01:7C7B-01:7C8B (zwraca HL = slot). Wolajacy: move.l a2,-(sp) / movea.l a1,a2 ... movea.l (sp)+,a2
; Slot NIE jest czyszczony: wolajacy ustawia typ i pola, reszta (Vx, flagi, sub-piksele, mapa, P19-P25) jest stara.
; ---------------------------------------------------------------------
spawn_object:
        lea     object_list+OB_SIZE(a5),a0      ; object_list_past_sonic
        moveq   #31-1,d0                        ; b = $1F
.find:  cmp.b   #$FF,OB_TYPE(a0)                ; C = 0, Z = 1 gdy wolny
        beq.s   .found
        lea     OB_SIZE(a0),a0                  ; lea nie zmienia flag
        dbf     d0,.find
        SETC                                    ; scf: brak wolnego slotu
        rts
.found: movea.l a0,a1                           ; movea nie zmienia flag: C = 0 z cmp
        rts

; level_mask - bajt i maska bitu numeru poziomu (g_level) w tablicy bitowej
;   Wejscie : a0 = poczatek tablicy bitowej (HL), a5
;   Wyjscie : a0 += g_level >> 3; d1.b = 1 << (g_level & 7) (C); d0.b = g_level & 7 (B w oryginale)
;   Niszczy : d0-d1, flagi
;   Oryginal: calc_level_offset_HL_and_mask_C 00:0C02-00:0C1C
; ---------------------------------------------------------------------
level_mask:
        moveq   #0,d0
        move.b  g_level(a5),d0
        move.w  d0,d1
        lsr.w   #3,d1
        adda.w  d1,a0                           ; HL += poziom / 8
        and.w   #7,d0
        moveq   #1,d1
        lsl.b   d0,d1                           ; rlca x (poziom & 7)
        rts
