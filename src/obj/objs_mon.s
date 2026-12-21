; =====================================================================
; objs_mon.s - monitory $01 $02 $03 $04 $05 $51 $52, szmaragd $06 i pulapka $4B - WP-R7d + E0-C
;
; Przeklad objfunc_01_monitor_rings 01:5B09, objfunc_02_monitor_speed_shoes 01:5BD9, objfunc_03_monitor_life 01:5C05,
; objfunc_05_monitor_invincibility 01:5CFF, objfunc_51_monitor_checkpoint 01:5D2F oraz wspolnych:
; monitor_common_main 01:5B34, reposition_monitor_on_init 01:5DA8, handle_sonic_monitor_collision 01:5DEB,
; write_partial_monitor_art 00:0C1D (dezasemblacja s1smsdisasm-gm; etykiety i adresy tylko jako odnosniki).
;
; KONTRAKT (R6): a2 = IX (monitor), a5 = baza stanu, a4 = baza obrazu ROM; rts; a2 bez zmian. Funkcja NIE wola
;   obj_motion ani glownego rysowania (robi to dyspozytor), a rysuje tylko ikone (2 x draw_sprite).
; WEWNETRZNIE: d7.b = numer ikony 0-7 (adres grafiki $5180 + 128 * numer w ROM SMS; wylacznie do rs_icon_id).
;   Procedury wewnetrzne (mon_*) niszcza d0-d4/a0-a1 (d7 i a2/a4/a5 zachowane).
; ZDARZENIA DLA PLATFORMY: write_partial_monitor_art (zapis 8 B wzorca kafla ikony, wycinek = tick & 15) to
;   rs_icon_id (0-7), rs_icon_slice (0-15) i rs_flags b6 (RSF_ICON). Platforma (wg plan-etap1 K6) pokazuje ikone
;   jako gotowa klatke ICON_BASE + rs_icon_id * 2 + (kafel - $5C) / 2 i nie odtwarza czesciowego ladowania wzorca.
;   Monitory sa sprite'ami (nie lata mapy). Dzwiek: SFX/MUSIC jak w oryginale; tempo muzyki przy butach
;   zglasza R4a (sonic.s: TEMPO 1 wg licznika butow), monitor ustawia tylko licznik.
; Wyjatki poziomow w monitorze zycia: BRI2 = 4 (E3), LAB1 = 9 (E5), SCR1 = $C (E6), SKY3 = $11 (E7).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"

        xdef    obj_01_mon_rings
        xdef    obj_02_mon_shoes
        xdef    obj_03_mon_life
        xdef    obj_05_mon_invinc
        xdef    obj_51_mon_checkpoint
        xdef    obj_04_mon_shield
        xdef    obj_52_mon_continue
        xdef    obj_06_emerald
        xdef    obj_4B_pit_thrower
        xref    check_collision_with_sonic      ; common.s
        xref    explode_object                  ; common.s
        xref    level_mask                      ; common.s
        xref    draw_sprite                     ; dispatch.s
        xref    obj_tile_ptr                    ; motion.s
        xref    add_A_rings                     ; rings.s
        xref    snd_event                       ; snd.s (makra SFX/MUSIC)

MON_NOISE       equ     $5BBF                   ; SPRITEMAP_monitor_noise 01:5BBF (srodek gornego rzedu = kafel $56: szum zamiast ikony; ramka ta sama)
MON_UNNOISY     equ     $5BCC                   ; SPRITEMAP_monitor_unnoisy_surrounds 01:5BCC (srodek $FE: pusto, na wierzchu 2 sprite'y ikony; 5 z 8 tickow)
MON_TILE_AB     equ     $AB                     ; blok GHZ pod monitorem: korekta pozycji (kludge GHZ)

        section code,code

; ---------------------------------------------------------------------
; obj_01_mon_rings - monitor +10 pierscieni
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Wyjscie : trafienie: g_rings_BCD + $10 (add_A_rings: 100 = zycie), OB_SPRITE = 0, a obiekt jest juz wybuchem $0A
;             (explode_object); inaczej ikona/rysunek wspolny (mon_main). Zbity od spodu: wyskakuje (OB_VY, flagi b1)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Oryginal: objfunc_01_monitor_rings 01:5B09 (@on_hit 01:5B24 wspolne z monitorem zycia, bit 2 flag)
; ---------------------------------------------------------------------
obj_01_mon_rings:
        moveq   #0,d7                           ; ikona 0 ($5180)
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main                        ; C = 1: brak trafienia -> ikona i szum
mon_on_hit_rings:
        moveq   #$10,d0                         ; ld a,$10 (BCD)
        bsr     add_A_rings
        bra     mon_destroy                     ; monitor_common_destroy_after_hit

; ---------------------------------------------------------------------
; obj_02_mon_shoes - monitor butow
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : trafienie: licznik butow Sonica (OB_P21, ix+21) = $F0, SFX 2; OB_SPRITE = 0
;   Oryginal: objfunc_02_monitor_speed_shoes 01:5BD9 (ikona $5200)
; ---------------------------------------------------------------------
obj_02_mon_shoes:
        moveq   #1,d7
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main
        move.b  #$F0,sonic_speed_shoes_countdown_timer_ix_21(a5)
        SFX     2
        bra     mon_destroy

; ---------------------------------------------------------------------
; obj_03_mon_life - monitor zycia (zebrany nie wraca do konca gry: maska $D305 po numerze poziomu)
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : maska zebrana -> typ $FF (slot wolny), OB_SPRITE = 0. Trafienie: g_lives + 1, maska |= bit poziomu,
;             OB_SPRITE = 0, SFX 9, g_level_lives_collected + 1 (poziom < $1C). Bit 2 flag obiektu (monitor ukrytego
;             pierscienia LAB1) zamienia nagrode na +10 pierscieni. Wyjatki poziomow: BRI2 (kolysanie), LAB1 (monitor pierscieni), SCR1 (tasma), SKY3 (ukryty)
;   Oryginal: objfunc_03_monitor_life 01:5C05 (ikona $5280)
; ---------------------------------------------------------------------
obj_03_mon_life:
        moveq   #2,d7
        bsr     mon_init
        lea     g_level_lives_collected_mask(a5),a0
        bsr     level_mask                      ; a0 = bajt, d1.b = maska bitu poziomu
        move.b  (a0),d0
        and.b   d1,d0
        beq.s   .free                           ; jr z @life_not_consumed_yet
        move.b  #$FF,OB_TYPE(a2)                ; zebrane wczesniej: obiekt znika
        bra     mon_destroy
.free:  bsr     mon_hit_test
        bcs.s   .nohit
        btst    #2,OB_FLAGS(a2)
        bne     mon_on_hit_rings                ; jp nz, objfunc_01@on_hit
        addq.b  #1,g_lives(a5)                  ; inc (g_lives)
        lea     g_level_lives_collected_mask(a5),a0
        bsr     level_mask
        or.b    d1,(a0)                         ; maska |= bit poziomu
        clr.w   OB_SPRITE(a2)
        SFX     9
        cmp.b   #$1C,g_level(a5)
        bcc.s   .r                              ; ret nc
        addq.b  #1,g_level_lives_collected(a5)
.r:     rts
.nohit: move.b  g_level(a5),d0                  ; wyjatki poziomow (kludges 01:5C5A)
        cmp.b   #4,d0
        beq.s   .bri2                           ; BRI2: monitor zycia kolysze sie w pionie (E3, 01:5C73)
        cmp.b   #9,d0
        beq.s   .lab1                           ; LAB1: ukryty monitor pierscieni (E5, 01:5C9C)
        cmp.b   #$0C,d0
        beq.s   .scr1                           ; SCR1: monitor zycia jedzie po tasmie (E6, 01:5CB8)
        cmp.b   #$11,d0
        beq.s   .sky3                           ; SKY3: monitor zycia znika, gdy zebrano za malo zyc (E7, 01:5CCA)
        bra     mon_main
; @level_kludge_SKY3_hidden_unless_enough_collected 01:5CCA-01:5CD5: g_level_lives_collected >= $11 -> zwykla sciezka monitora,
; inaczej typ $FF (slot wolny) i dopiero potem sciezka wspolna
.sky3:  cmp.b   #$11,g_level_lives_collected(a5)
        bcc     mon_main
        move.b  #$FF,OB_TYPE(a2)
        bra     mon_main
; @level_kludge_SCR1_moving_on_conveyor 01:5CB8-01:5CC8: flagi b1 (jak na tasmie), Vx = +$0080 (sub; 0,5 px/tick), wspolna sciezka monitora
.scr1:  bset    #1,OB_FLAGS(a2)
        move.l  #$00008000,OB_VX(a2)            ; (ix+7..9) = $80, $00, $00
        bra     mon_main
; @level_kludge_LAB1_hidden_ring_monitor 01:5C9C-01:5CB5: b2 flag = monitor pierscieni (nagroda +10 pierscieni, ikona $5180 = numer 0);
; gdy bit poziomu w g_level_button_toggled_on_mask jest ustawiony (przycisk $1D wcisniety) - zwykly monitor zycia (b2 = 0, ikona $5280).
.lab1:  bset    #2,OB_FLAGS(a2)
        lea     g_level_button_toggled_on_mask(a5),a0
        bsr     level_mask                      ; a0 = bajt maski, d1.b = bit poziomu
        moveq   #0,d7                           ; ikona $5180 (pierscienie)
        and.b   (a0),d1
        beq     mon_main                        ; bit nieustawiony: monitor pierscieni
        bclr    #2,OB_FLAGS(a2)
        moveq   #2,d7                           ; ikona $5280 (zycie)
        bra     mon_main
; @level_kludge_BRI2_bobbing 01:5C73-01:5C9A: Vy = +$0040 (sub; w dol) dla P19 < $3C, inaczej -$0040; potem ++P19 i przy P19 >= $50
; P19 = $28 (okres 56 ticks: licznik P19 = (ix+19), nieparzysty adres natywny - tylko bajty). Wraca do wspolnej sciezki monitora.
.bri2:  move.l  #$00004000,d0
        cmp.b   #$3C,OB_P19(a2)
        bcs.s   .bri2v
        move.l  #$FFFFC000,d0                   ; de = $FFC0, c = $FF
.bri2v: move.l  d0,OB_VY(a2)
        addq.b  #1,OB_P19(a2)
        cmp.b   #$50,OB_P19(a2)
        bcs     mon_main
        move.b  #$28,OB_P19(a2)
        bra     mon_main

; ---------------------------------------------------------------------
; obj_05_mon_invinc - monitor niesmiertelnosci
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : trafienie: iy_08 b0 = 1, g_invincibility_countdown_timer = $F0, muzyka 8 (MUSIC $08), OB_SPRITE = 0
;             (koniec: sonic_invincible_tick, R4b; iskry: R4b)
;   Oryginal: objfunc_05_monitor_invincibility 01:5CFF (ikona $5380)
; ---------------------------------------------------------------------
obj_05_mon_invinc:
        moveq   #4,d7
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main
        bset    #0,iy_08(a5)
        move.b  #$F0,g_invincibility_countdown_timer(a5)
        MUSIC   $08
        bra     mon_destroy

; ---------------------------------------------------------------------
; obj_51_mon_checkpoint - monitor punktu kontrolnego
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : trafienie: maska g_level_has_checkpoint_mask |= bit poziomu; g_per_level_checkpoint_positions[2 * poziom]
;             = (x >> 5) & $FF, [+1] = ((y >> 5) & $FF) - 1 (bloki 32 px; (x * 8) >> 8 w oryginale); OB_SPRITE = 0
;   Oryginal: objfunc_51_monitor_checkpoint 01:5D2F (ikona $5480)
; ---------------------------------------------------------------------
obj_51_mon_checkpoint:
        moveq   #6,d7
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main
        lea     g_level_has_checkpoint_mask(a5),a0
        bsr     level_mask
        or.b    d1,(a0)
        moveq   #0,d0
        move.b  g_level(a5),d0
        add.w   d0,d0                           ; 2 B na poziom
        lea     g_per_level_checkpoint_positions(a5),a0
        adda.w  d0,a0
        move.w  OB_X(a2),d0
        lsr.w   #5,d0                           ; add hl,hl x3 + ld a,h = bity 5..12
        move.b  d0,(a0)+
        move.w  OB_Y(a2),d0
        lsr.w   #5,d0
        subq.b  #1,d0                           ; dec a
        move.b  d0,(a0)
        bra     mon_destroy

; ---------------------------------------------------------------------
; obj_04_mon_shield - monitor tarczy
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : trafienie: iy_06 b5 = 1 (oslona: animacja w sonic.s, utrata przy ranie w sonic_dmg.s), OB_SPRITE = 0.
;             Brak SFX (w oryginale tylko ustawienie flagi)
;   Oryginal: objfunc_04_monitor_shield 01:5CD7 (ikona $5300 = numer 3)
; ---------------------------------------------------------------------
obj_04_mon_shield:
        moveq   #3,d7
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main
        bset    #5,iy_06(a5)
        bra     mon_destroy

; ---------------------------------------------------------------------
; obj_52_mon_continue - monitor dodatkowej kontynuacji (continue)
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/d7/a0-a1, flagi
;   Wyjscie : trafienie: iy_09 b3 = 1 (flaga "zdobyto continue"; wykorzystanie na ekranie kontynuacji: E2), OB_SPRITE = 0
;   Oryginal: objfunc_52_monitor_continue 01:5D80 (ikona $5500 = numer 7)
; ---------------------------------------------------------------------
obj_52_mon_continue:
        moveq   #7,d7
        bsr     mon_init
        bsr     mon_hit_test
        bcs     mon_main
        bset    #3,iy_09(a5)
        bra     mon_destroy

; ---------------------------------------------------------------------
; obj_06_emerald - szmaragd chaosu (zbierany raz na poziom: maska g_level_has_emerald_mask)
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/a0-a1, flagi
;   Wyjscie : maska zebrana -> typ $FF. Inaczej OB_W = $0C, OB_H = $11, OB_SPRITE = 0; brak kolizji (prostokat 2,2):
;             mapa ikony ($5F10) w parzystych tickach, OB_VY += $20 (24 bity; szmaragd opada), zdarzenie ikony 5.
;             Kolizja: maska |= bit poziomu, g_chaos_emeralds_collected + 1, odliczanie muzyki = $FE, MUSIC $14, obiekt znika.
;   Oryginal: objfunc_06_chaos_emerald 01:5EA2-01:5F0F (SPRITEMAP_monitor_image 01:5F10, ikona $5400 = numer 5)
; Uwaga: w oryginale pozycja przed testem jest korygowana (reposition_monitor_on_init) dla rozmiaru szmaragdu.
; ---------------------------------------------------------------------
obj_06_emerald:
        lea     g_level_has_emerald_mask(a5),a0
        bsr     level_mask
        move.b  (a0),d0
        and.b   d1,d0
        bne.s   .free                           ; zebrany wczesniej
        move.b  #$0C,OB_W(a2)
        move.b  #$11,OB_H(a2)
        bsr     mon_repos                       ; reposition_monitor_on_init
        clr.w   OB_SPRITE(a2)                   ; (ix+15,16) = 0
        move.b  #2,tmp_06(a5)
        move.b  #2,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nocol
        lea     g_level_has_emerald_mask(a5),a0
        bsr     level_mask
        or.b    d1,(a0)
        addq.b  #1,g_chaos_emeralds_collected(a5)
        move.b  #$FE,g_chaos_emerald_music_countdown_timer(a5)
        MUSIC   $14
.free:  move.b  #$FF,OB_TYPE(a2)                ; free_object
        rts
.nocol: btst    #0,g_global_tick_counter_lo(a5)
        bne.s   .skip                           ; rrca: C = bit 0 ticku: nieparzyste bez rysunku
        move.w  #$5F10,OB_SPRITE(a2)            ; SPRITEMAP_monitor_image
.skip:  add.l   #$00002000,OB_VY(a2)            ; (ix+10..12) += $0020 (sub)
        ori.w   #RSF_ICON,rs_flags(a5)          ; write_partial_monitor_art z $5400
        move.b  #5,rs_icon_id(a5)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$0F,d0
        move.b  d0,rs_icon_slice(a5)
        rts

; ---------------------------------------------------------------------
; obj_4B_pit_thrower - pulapka "wyrzuc Sonica z dolu" (GHZ2, niewidzialny, 64 x 64)
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Niszczy : d0-d4/a0, flagi
;   Wyjscie : OB_FLAGS b5 = 1, OB_W = OB_H = $40. Gdy Sonic w prostokacie, iy_06 b6 = 0 i Sonic stoi (flagi b7):
;             vy = -5, vx = +3 (24 bity, sub = 0), flagi Sonica b1 = 0, iy_06 b6 = 1 (ogluszenie), wejscie = $FF, SFX $11
;   Oryginal: objfunc_4B_throw_sonic_into_a_pit_GHZ2 01:7AA7-01:7AEC
; ---------------------------------------------------------------------
obj_4B_pit_thrower:
        bset    #5,OB_FLAGS(a2)
        move.b  #$40,OB_W(a2)
        move.b  #$40,OB_H(a2)
        clr.w   tmp_06(a5)
        bsr     check_collision_with_sonic
        bcs.s   .r                              ; brak kolizji
        btst    #6,iy_06(a5)
        bne.s   .r
        btst    #7,sonic_flags_ix_24(a5)
        beq.s   .r                              ; Sonic nie stoi
        move.l  #$FFFB0000,sonic_vel_y(a5)      ; vy: sub 0, lo $FB, hi $FF
        move.l  #$00030000,sonic_vel_x(a5)      ; vx = 3
        bclr    #1,sonic_flags_ix_24(a5)
        bset    #6,iy_06(a5)
        move.b  #$FF,g_inputs_player_1(a5)
        SFX     $11
.r:     rts

; ---------------------------------------------------------------------
; mon_init - poczatek kazdego monitora: rozmiar obiektu i korekta pozycji przy pierwszym wywolaniu
;   Wejscie : a2, a5, a4;  Wyjscie : OB_W = $14, OB_H = $18, pozycja skorygowana (raz, flagi b0)
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: 01:5B09-01:5B11 (ld (ix+13/14)) + reposition_monitor_on_init 01:5DA8-01:5DEA
; Algorytm: po ustawieniu flagi b0 nic wiecej. Poziom z indeksem flag 0 (GHZ): blok ukladu pod punktem (x, y) == $AB
;   -> x += $16, y += $12 (kludge GHZ); inaczej (i dla pozostalych stref) x += 4.
; ---------------------------------------------------------------------
mon_init:
        move.b  #$14,OB_W(a2)
        move.b  #$18,OB_H(a2)
mon_repos:                                      ; reposition_monitor_on_init 01:5DA8 (wejscie dla szmaragdu $06: wlasny rozmiar)
        btst    #0,OB_FLAGS(a2)
        bne.s   .r                              ; bit 0: pozycja juz skorygowana
        moveq   #4,d2                           ; DE = przesuniecie X (domyslne)
        moveq   #0,d3                           ; BC = przesuniecie Y (domyslne)
        tst.b   g_tile_flags_index(a5)
        bne.s   .apply                          ; strefa inna niz GHZ: bez kludge'a
        moveq   #0,d1                           ; BC = 0
        moveq   #0,d2                           ; DE = 0
        bsr     obj_tile_ptr                    ; a0 = blok ukladu pod (x, y); d1/d2 zachowane
        moveq   #4,d2
        moveq   #0,d3                           ; obj_tile_ptr niszczy d3
        cmp.b   #MON_TILE_AB,(a0)
        bne.s   .apply
        moveq   #$16,d2
        moveq   #$12,d3
.apply: add.w   d2,OB_X(a2)
        add.w   d3,OB_Y(a2)
        bset    #0,OB_FLAGS(a2)
.r:     rts

; ---------------------------------------------------------------------
; mon_hit_test - kolizja ze Sonikiem i obsluga kontaktu
;   Wejscie : a2, a5;  Wyjscie : C = 1 brak trafienia (kontakt boczny/od gory/od dolu zalatwiony w mon_collide
;             albo brak kolizji), C = 0 monitor zniszczony (efekt do przyznania)
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: ld hl,$0003 / ld (tmp_06),hl / check_collision_with_sonic / handle_sonic_monitor_collision
; ---------------------------------------------------------------------
mon_hit_test:
        move.b  #3,tmp_06(a5)                   ; przesuniecie X prostokata = 3
        clr.b   tmp_07(a5)                      ; przesuniecie Y = 0
        bsr     check_collision_with_sonic
        bcs.s   .r                              ; brak kolizji: C = 1
        bra     mon_collide
.r:     rts

; ---------------------------------------------------------------------
; mon_collide - reakcja monitora na Sonica (rozpoznanie strony kontaktu)
;   Wejscie : a2 = monitor, a5
;   Wyjscie : C = 0 monitor trafiony (explode_object: typ $0A, 100 pkt, SFX 1); C = 1 Sonic stoi na monitorze,
;             jest przesuniety na bok albo monitor zostal podbity od dolu (OB_VY = $FFFE8000, flagi b1 = 1)
;   Niszczy : d0-d4/a0, flagi
;   Oryginal: handle_sonic_monitor_collision 01:5DEB-01:5EA1
; Algorytm: tmp_00/01 = $04/$08 (przesuniecie wybuchu). Sonic toczy sie (flagi b0) -> wybuch. Poziomo: x - 18 >= sonic_x
;   albo x + 16 < sonic_x -> kontakt boczny (Sonic wypychany na x -/+ 21). Inaczej: w locie (b2) i vy >= 0 -> wybuch,
;   vy < 0 -> monitor podbity i Sonic dostaje vy = $0004 0000 (odbicie); na ziemi -> Sonic staje na monitorze
;   (y = y monitora - wysokosc Sonica, vy = g_sonic_bounce_vel_y, flagi b7).
; ---------------------------------------------------------------------
mon_collide:
        move.b  #$04,tmp_00(a5)                 ; hl = $0804
        move.b  #$08,tmp_01(a5)
        btst    #0,sonic_flags_ix_24(a5)
        bne.s   .explode
        move.w  OB_X(a2),d1                     ; BC = x monitora
        move.w  sonic_x(a5),d2                  ; DE = x Sonica
        move.w  d1,d0
        sub.w   #$12,d0                         ; HL = x - 18 (add $FFEE)
        cmp.w   d2,d0                           ; HL - DE: C = pozyczka
        bcc.s   .xside                          ; jr nc
        move.w  d1,d0
        add.w   #$10,d0                         ; HL = x + 16
        cmp.w   d2,d0
        bcs.s   .xside                          ; jr c
        btst    #2,sonic_flags_ix_24(a5)
        bne.s   .air
        moveq   #0,d0                           ; Sonic na ziemi: staje na monitorze
        move.b  sonic_size_y(a5),d0
        move.w  OB_Y(a2),d3
        sub.w   d0,d3
        move.w  d3,sonic_y(a5)                  ; subpiksel Y bez zmian
        clr.b   g_sonic_jump_countdown_timer(a5)
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)
        bset    #7,sonic_flags_ix_24(a5)
        SETC
        rts
.air:   tst.b   sonic_vel_y_hi(a5)
        bmi.s   .bump                           ; jp m: Sonic leci w gore
.explode:
        bsr     explode_object
        CLRC                                    ; and a: C = 0 (trafiony)
        rts
.bump:  move.l  #$FFFE8000,OB_VY(a2)            ; (ix+10..12) = $80, $FE, $FF
        move.l  #$00040000,sonic_vel_y(a5)      ; hl = $0400 (sub, lo), hi = 0
        clr.b   g_sonic_jump_countdown_timer(a5)
        bset    #1,OB_FLAGS(a2)
        SETC
        rts
.xside: move.w  sonic_x(a5),d0
        add.w   #$0C,d0                         ; DE = sonic_x + 12
        move.w  d1,d3
        add.w   #$0A,d3                         ; HL = x + 10
        moveq   #-21,d4                         ; BC = $FFEB
        cmp.w   d0,d3                           ; HL - DE
        bcc.s   .left                           ; jr nc: Sonic z lewej
        moveq   #21,d4                          ; BC = $0015
.left:  add.w   d4,d1
        move.w  d1,sonic_x(a5)                  ; sonic_x = x monitora + BC
        clr.b   sonic_x_sub(a5)
        clr.l   sonic_vel_x(a5)                 ; vx = 0 (24 bity)
        SETC
        rts

; ---------------------------------------------------------------------
; mon_destroy - monitor_common_destroy_after_hit 01:5B29: mapa sprite'ow = 0 (nic do narysowania)
;   Wejscie : a2 = monitor
;   Wyjscie : OB_SPRITE(a2) = 0
;   Niszczy : flagi
; ---------------------------------------------------------------------
mon_destroy:
        clr.w   OB_SPRITE(a2)
        rts

; ---------------------------------------------------------------------
; mon_main - monitor_common_main 01:5B34: ikona (write_partial_monitor_art) i rysunek monitora
;   Wejscie : a2, a5, d7.b = numer ikony 0-7 (= (HL - $5180) / 128 w oryginale)
;   Wyjscie : rs_icon_id = d7, rs_icon_slice = tick & 15, rs_flags b6 (zdarzenie ikony, kazdy tick);
;             OB_SPRITE = MON_NOISE; gdy (tick & 7) < 5: OB_SPRITE = MON_UNNOISY i dwa sprite'y ikony (kafle $5C, $5E)
;             w pozycji po ruchu (x + vx, y + vy; vy pomijane przy fladze b7), przesuniecie x 4 i 12, y 0
;             (tmp_00/02/04/06 jak w oryginale); flagi b1 (podbity): vy += $40 (grawitacja)
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: monitor_common_main 01:5B34-01:5BBE, write_partial_monitor_art 00:0C1D
; Uwaga: 24-bitowe (x + vx), (y + vy) = add.l na polach p24 (hi:lo:sub:0); wynik = starsze slowo po swap.
; ---------------------------------------------------------------------
mon_main:
        ori.w   #RSF_ICON,rs_flags(a5)
        move.b  d7,rs_icon_id(a5)
        move.b  g_global_tick_counter_lo(a5),d0
        move.b  d0,d1
        and.b   #$0F,d1
        move.b  d1,rs_icon_slice(a5)            ; wycinek 8 B = tick & 15
        and.b   #7,d0
        move.w  #MON_NOISE,OB_SPRITE(a2)
        cmp.b   #5,d0
        bcc.s   .r                              ; ret nc: ticki 5-7 szum zamiast ikony (ramka zostaje)
        move.w  #MON_UNNOISY,OB_SPRITE(a2)
        move.l  OB_X(a2),d0
        add.l   OB_VX(a2),d0
        swap    d0                              ; piksele X po ruchu
        STW_LE  d0,tmp_00(a5)
        move.l  OB_Y(a2),d0
        btst    #7,OB_FLAGS(a2)
        bne.s   .nograv                         ; bit 7: bez grawitacji
        add.l   OB_VY(a2),d0
.nograv:
        swap    d0
        STW_LE  d0,tmp_02(a5)
        move.w  #$0400,tmp_04(a5)               ; hl = $0004: bajty 4, 0
        clr.w   tmp_06(a5)
        moveq   #$5C,d0
        bsr     draw_sprite                     ; lewa polowka ikony
        move.w  #$0C00,tmp_04(a5)               ; hl = $000C
        moveq   #$5E,d0
        bsr     draw_sprite                     ; prawa polowka
        btst    #1,OB_FLAGS(a2)
        beq.s   .r
        add.l   #$00004000,OB_VY(a2)            ; hl + $0040 (sub, lo) z przeniesieniem do hi
.r:     rts
