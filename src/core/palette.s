; =====================================================================
; palette.s - palety i cykl palety (docs/plan-rdzen.md 1.4, 4.2)
; WLASCICIEL: WP-R2.
;
; Rdzen nie pisze CRAM VDP: publikuje WYNIKOWA palete SMS (--BBGGRR) w render_state:
;   rs_palette[0..15]  paleta tla, rs_palette[16..31] paleta sprite'ow, rs_flags b1 = "paleta zmieniona".
; Model SMS:
;   - signal_load_palettes 00:0333 (palette_signal): ustawia iy_00 b3, g_SIG00b3_palettes_present (D22F:
;     b0 = paleta tla, b1 = paleta sprite'ow) i g_SIG00b3_palette_addr (D22B);
;   - przerwanie ramki (@fn_update_palette 00:0174 + load_palettes_IRQ 00:0566; palette_irq): jesli iy_00 b3,
;     laduje palety do CRAM, zapamietuje wskazniki g_current_displayed_palette_0/1 (D230/D232) i kasuje b3.
;     Tu "CRAM" = rs_palette. Wywolywane z irq_run (irq.s) oraz przy starcie poziomu.
;   - update_palette_cycle 00:23C9 (palette_cycle): co g_palette_cycle_tick_period tickow sygnalizuje
;     nastepny krok cyklu (16 B tla; GHZ: 3 kroki, zmieniaja sie wpisy 10-12), indeks zawija sie przy dlugosci.
;   - handle_palette_flashing 00:1F06 (palette_flash): migotanie jednego koloru (w GHZ1 nieuzywane).
; Palety pod woda (iy_06 b7, 00:019C-00:01F1): pal_water (E5). Pominiete: blyskawice SKY1 (00:1F49), wygaszanie (WP-R8).
; Wskazniki palet to adresy SMS (< $8000) danych w obrazie ROM; odczyt: a4 + adres.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    palette_signal
        xdef    palette_irq
        xdef    palette_cycle
        xdef    palette_flash

PAL2_LAB_UNDER  equ     $024B                   ; PAL2_lv_lab_under_water (poza oknem ROM rdzenia)
PAL2_LAB3_UNDER equ     $026B                   ; PAL2_lv_lab_3_under_water
PAL2_LAB_ABOVE  equ     $639E                   ; PAL2_lv_lab_above_water (paleta sprite'ow nad woda)

        section code,code

; ---------------------------------------------------------------------
; palette_signal - zlecenie zaladowania palet przy najblizszym przerwaniu
;   Wejscie : a5 = baza stanu; d0.b = g_SIG00b3_palettes_present (b0 tlo, b1 sprite'y), d1.w = adres SMS palety
;   Wyjscie : iy_00 b3 = 1, D22F = d0.b, D22B = d1.w
;   Niszczy : flagi (rejestry bez zmian)
;   Oryginal: signal_load_palettes 00:0333
; ---------------------------------------------------------------------
palette_signal:
        bset    #3,iy_00(a5)                    ; set 3,(iy+iy_00)
        move.b  d0,g_SIG00b3_palettes_present(a5)
        move.w  d1,g_SIG00b3_palette_addr(a5)   ; pole u16 natywnie = wartosc BE (adres SMS)
        rts

; ---------------------------------------------------------------------
; palette_irq - czesc przerwania ramki odpowiedzialna za palety (jesli iy_00 b3)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM
;   Wyjscie : rs_palette (tlo i/lub sprite'y), rs_flags b1, g_current_displayed_palette_0/1, iy_00 b3 = 0
;   Niszczy : d0-d2/a0-a1; flagi
;   Oryginal: @fn_update_palette 00:0174 -> load_palettes_IRQ 00:0566 (res 3,(iy+iy_00) na 00:0197)
;   Algorytm load_palettes_IRQ (A = D22F, HL = D22B):
;     b0: pal0 = HL, 16 B -> CRAM 0..15, HL += 16;
;     b1: pal1 = HL (juz po +16, jesli b0); gdy b0 = 1: 16 B -> CRAM 16..31;
;         gdy b0 = 0: HL+1, 15 B -> CRAM 17..31 (kolor 16 zostaje - przezroczysty).
; ---------------------------------------------------------------------
palette_irq:
        btst    #7,iy_06(a5)
        bne     pal_water                       ; poziom z woda: osobna sciezka (E5)
        move.b  #$FF,rs_water_line(a5)          ; bez podzialu palety
        btst    #3,iy_00(a5)
        beq.s   .ret                            ; brak zlecenia
        bclr    #3,iy_00(a5)                    ; res 3,(iy+iy_00) - zlecenie obsluzone
        move.w  g_SIG00b3_palette_addr(a5),d1   ; d1.w = HL
        move.b  g_SIG00b3_palettes_present(a5),d0
        lea     rs_palette(a5),a1               ; a1 = CRAM (rs_palette), bajty (offset moze byc nieparzysty)
        btst    #0,d0
        beq.s   .nofirst
        move.w  d1,g_current_displayed_palette_0(a5) ; zapamietaj wskaznik (u16)
        lea     (a4,d1.w),a0                    ; a0 = obraz palety w ROM (adres SMS < $8000)
        moveq   #15,d2
.cp0:   move.b  (a0)+,(a1)+                     ; 16 B tla -> rs_palette[0..15]
        dbf     d2,.cp0
        addi.w  #16,d1                          ; HL po otir
.nofirst:
        btst    #1,d0
        beq.s   .done
        move.w  d1,g_current_displayed_palette_1(a5)
        lea     (a4,d1.w),a0
        btst    #0,d0
        bne.s   .full1
        addq.l  #1,a0                           ; b0 = 0: inc hl, 15 B od CRAM 17
        lea     rs_palette+17(a5),a1
        moveq   #14,d2
        bra.s   .cp1
.full1: lea     rs_palette+16(a5),a1            ; 16 B -> CRAM 16..31
        moveq   #15,d2
.cp1:   move.b  (a0)+,(a1)+
        dbf     d2,.cp1
.done:  ori.w   #RSF_PALETTE,rs_flags(a5)       ; paleta zmieniona w tym ticku
.ret:   rts

; ---------------------------------------------------------------------
; pal_water - przerwanie ramki przy iy_06 b7 (poziom z woda): paleta "nad woda" i model IRQ linii wody
;   Wejscie : a5, a4; g_water_level_onscreen_y (D2DB) = wartosc z konca poprzedniego ticku (jak w IRQ oryginalu)
;   Wyjscie : - rs_flags b1 w KAZDYM ticku (oryginal ladowal palete w kazdym IRQ); sygnaly palet (iy_00 b3) sa ignorowane i NIE kasowane,
;               a wygaszanie i paleta bossa pod woda nie dzialaja (nadpisuje je kolejny IRQ) - par. 13.3/13.15 plan-m6;
;             - D2DB = $FF (cala scena pod woda): g_current_displayed_palette_0/1 = paleta pod woda ($024B albo $026B przy iy_07 b4) i +16;
;               rs_palette = paleta pod woda (obraz ROM rdzenia: span $024B, core_spans.py);
;             - inaczej: pal0 = baseptr cyklu + 16 * BIEZACY indeks (sciezka sygnalu jest o krok z tylu), pal1 = $639E, obie do rs_palette;
;             - model IRQ linii: D2DB != 0 i != $FF -> g_water_onscreen_y = D2DB, g_water_irq_line_state = (D2DB > $62); inaczej state = 0;
;             - rs_water_line: $FF = bez podzialu (D2DB = 0 albo woda wylaczona), 0 = cala scena pod woda, inaczej D2DB + 15 (>= $C0: $FF),
;               rs_water_cram = paleta pod woda (32 B, zawsze gdy iy_06 b7)
;   Niszczy : d0-d2/a0-a1; flagi
;   Oryginal: irq_start 00:0080-00:00A9 (przygotowanie IRQ linii), @fn_consider_underwater_palette 00:01A0 / @fn_update_palette 00:0174,
;             @continue_underwater_palette_without_delay 00:01BA-00:01F1, line_irq 00:01F2-00:0249
;   Uwaga   : prog D2DB > $62 dla g_water_irq_line_state wyznaczony empirycznie ze sladow (moment IRQ linii; 1 wyjatek lab1-pelny krok 198)
; ---------------------------------------------------------------------
pal_water:
        move.b  g_water_level_onscreen_y(a5),d0
        moveq   #0,d1                           ; d1 = nowy g_water_irq_line_state
        tst.b   d0
        beq.s   .nolineirq                      ; 0: brak wody na ekranie
        cmp.b   #$FF,d0
        beq.s   .nolineirq                      ; $FF: cala scena pod woda
        move.b  d0,g_water_onscreen_y(a5)       ; 00:0091
        cmp.b   #$62,d0
        bls.s   .nolineirq
        moveq   #1,d1                           ; IRQ linii jeszcze nie wykonany na koncu ticku
.nolineirq:
        move.b  d1,g_water_irq_line_state(a5)
        ; --- publikacja podzialu dla renderera: paleta pod woda (kopia z obrazu ROM) i wiersz podzialu ---
        move.w  #PAL2_LAB_UNDER,d1
        btst    #4,iy_07(a5)
        beq.s   .p1
        move.w  #PAL2_LAB3_UNDER,d1
.p1:    cmp.w   rs_water_pal(a5),d1
        beq.s   .cok                            ; ta sama paleta juz skopiowana: bez kopiowania (oszczednosc ~100 instrukcji / tick)
        move.w  d1,rs_water_pal(a5)
        lea     (a4,d1.w),a0
        lea     rs_water_cram(a5),a1
        moveq   #31,d2
.wc:    move.b  (a0)+,(a1)+
        dbf     d2,.wc
.cok:
        moveq   #-1,d2                          ; $FF: bez podzialu
        tst.b   d0
        beq.s   .pub
        cmp.b   #$FF,d0
        bne.s   .part
        moveq   #0,d2                           ; cala scena pod woda
        bra.s   .pub
.part:  moveq   #0,d2
        move.b  d0,d2
        add.w   #15,d2                          ; wiersz wyswietlania = D2DB + 15 (pomiar z portu Atari)
        cmp.w   #$C0,d2
        bcs.s   .pub
        moveq   #-1,d2
.pub:   move.b  d2,rs_water_line(a5)
        ori.w   #RSF_PALETTE,rs_flags(a5)
        cmp.b   #$FF,d0
        bne.s   .above
        move.w  d1,g_current_displayed_palette_0(a5)    ; 00:01C4-00:01D2: load_palettes_IRQ(3) z paleta pod woda
        lea     rs_water_cram(a5),a0
        lea     rs_palette(a5),a1
        moveq   #31,d2
.wp:    move.b  (a0)+,(a1)+
        dbf     d2,.wp
        add.w   #16,d1
        move.w  d1,g_current_displayed_palette_1(a5)
        rts
.above: moveq   #0,d1                           ; 00:01D6-00:01EE: baseptr + 16 * indeks, potem $639E
        move.b  g_palette_cycle_index(a5),d1
        lsl.w   #4,d1
        add.w   g_palette_cycle_baseptr(a5),d1
        move.w  d1,g_current_displayed_palette_0(a5)
        lea     (a4,d1.w),a0
        lea     rs_palette(a5),a1
        moveq   #15,d2
.c0:    move.b  (a0)+,(a1)+
        dbf     d2,.c0
        move.w  #PAL2_LAB_ABOVE,g_current_displayed_palette_1(a5)
        lea     (PAL2_LAB_ABOVE)(a4),a0
        moveq   #15,d2
.c1:    move.b  (a0)+,(a1)+
        dbf     d2,.c1
        rts

; ---------------------------------------------------------------------
; palette_cycle - cykl palety tla (co tick, takze w pauzie; nie w rozgrzewce)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM
;   Wyjscie : co g_palette_cycle_tick_period tickow: palette_signal(1, baseptr + 16 * index), index + 1 (zawija
;             przy g_palette_cycle_length), licznik = okres
;   Niszczy : d0-d1; flagi
;   Oryginal: update_palette_cycle 00:23C9
;   Uwaga: licznik 0 daje po dec 255 - jak w oryginale (okres 0 nie wystepuje w GHZ).
; ---------------------------------------------------------------------
palette_cycle:
        subq.b  #1,g_palette_cycle_tick_remain(a5)  ; dec a / ld (..),a / ret nz
        bne.s   .ret
        moveq   #0,d1
        move.b  g_palette_cycle_index(a5),d1    ; l = indeks
        lsl.w   #4,d1                           ; hl = indeks * 16 (add hl,hl x4)
        add.w   g_palette_cycle_baseptr(a5),d1  ; + wskaznik bazowy (u16 natywnie BE) = adres kroku
        moveq   #1,d0                           ; A = 1: tylko paleta tla
        bsr     palette_signal
        move.b  g_palette_cycle_index(a5),d0
        addq.b  #1,d0                           ; inc a
        cmp.b   g_palette_cycle_length(a5),d0   ; cp h: C gdy nowy indeks < dlugosc
        bcs.s   .nowrap
        moveq   #0,d0                           ; xor a: zawiniecie
.nowrap:
        move.b  d0,g_palette_cycle_index(a5)    ; ld (g_palette_cycle_index),hl: L = indeks (H = dlugosc bez zmian)
        move.b  g_palette_cycle_tick_period(a5),g_palette_cycle_tick_remain(a5)
.ret:   rts

; ---------------------------------------------------------------------
; palette_flash - jeden krok migotania koloru palety (wolane gdy g_pal_flash_countdown_timer != 0, nieparzyste ticki)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM
;   Wyjscie : timer - 1; kolor numer idx (+16 dla palety sprite'ow) w rs_palette = oryginalny (timer parzysty)
;             albo g_pal_flash_color_value (timer nieparzysty); rs_flags b1; rs_flash_idx = numer koloru CRAM, rs_flash_val = jego wartosc
;             (E1; rs_flash_idx = $FF na poczatku ticku, kasuje irq_run)
;   Niszczy : d0-d2/a0; flagi
;   Oryginal: handle_palette_flashing 00:1F06 (dec timer, wybor palety wg b7 g_pal_flash_idx, zapis jednego koloru)
; ---------------------------------------------------------------------
palette_flash:
        subq.b  #1,g_pal_flash_countdown_timer(a5)  ; dec a / ld (timer),a
        moveq   #0,d0
        move.b  g_pal_flash_idx(a5),d0          ; a = indeks koloru, b7 = paleta sprite'ow
        moveq   #0,d2                           ; e = 0 (przesuniecie CRAM)
        move.w  g_current_displayed_palette_0(a5),d1 ; hl = wskaznik palety tla
        tst.b   d0
        bpl.s   .first                          ; jp p: b7 = 0
        andi.w  #$7F,d0                         ; and $7F
        move.w  g_current_displayed_palette_1(a5),d1 ; hl = wskaznik palety sprite'ow
        moveq   #16,d2                          ; e = $10
.first: lea     (a4,d1.w),a0
        move.b  (a0,d0.w),d1                    ; kolor oryginalny = (hl + indeks)
        btst    #0,g_pal_flash_countdown_timer(a5)  ; timer (juz zmniejszony) nieparzysty?
        beq.s   .orig                           ; parzysty: kolor oryginalny
        move.b  g_pal_flash_color_value(a5),d1  ; nieparzysty: kolor blysku
.orig:  add.w   d2,d0                           ; numer koloru w CRAM
        move.b  d0,rs_flash_idx(a5)             ; E1: tani wariant dla renderera - jeden kolor (indeks CRAM 0-31) i jego wartosc
        move.b  d1,rs_flash_val(a5)
        lea     rs_palette(a5),a1               ; (disp 8-bit w trybie indeksowym - stad lea)
        move.b  d1,(a1,d0.w)
        ori.w   #RSF_PALETTE,rs_flags(a5)
        rts
