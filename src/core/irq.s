; =====================================================================
; irq.s - czesc przerwania ramki SMS zmieniajaca stan gry (docs/plan-rdzen.md 1.1, 1.2 pkt 1)
;
; Oryginal: irq_start 00:0073. Z calego IRQ SMS rdzen odwzorowuje tylko to, co zmienia stan gry:
;   - lata ekranu (@fn_update_screen 00:0162-00:016C): gdy g_screen_tile_replace_x_hi b7 = 0 (lata wazna)
;     publikacja w render_state (WP-R2: rings.s), potem ZAWSZE g_screen_tile_replace_x_hi = $FF;
;   - upload_sprite_table_IRQ 00:033E: g_prev_sprite_count = g_sprite_count, g_sprite_count = 0 -
;     oba pola sa POCHODNE (liczone na hoscie, plan 2.3) - rdzen ich nie dotyka;
;   - poll_player_1_inputs 00:05A7 (+ @fn_pretend_button_2_pressed 00:00F2) -> g_inputs_player_1;
;   - random_A 00:0625 wolane z 00:00D8 - RNG przesuwa sie w KAZDYM IRQ, nie w ticku;
;   - set 0,(iy+iy_00) 00:016F - znacznik "IRQ wykonane" (petla glowna czyszczy go przed oczekiwaniem).
; KONTRAKT render_state: rdzen kasuje rs_flags (poza b0) i rs_patch_kind na POCZATKU ticku; platforma MUSI czytac render_state
; po kazdym core_tick (takze gdy pomija prezentacje) i kumulowac flagi oraz lata.
; Kolejnosc w SMS: paleta (@fn_update_palette) PRZED lata kafli - skutki rozlaczne (rs_palette vs rs_patch), kolejnosc bez znaczenia.
; Kolejnosc jak w oryginale: lata ekranu -> wejscie -> random_A (update_screen jest przed pollingiem).
; Pomijane (sprzet i dzwiek): VDP, palety, snddrv_update 00:00CB, reset przez przycisk 00:00DF.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    irq_run
        xdef    random_A
        xdef    core_rng_skip
        xref    core_ctx
        xref    rings_publish_patch             ; rings.s (WP-R2)
        xref    palette_irq                     ; palette.s (WP-R2)

        section code,code

; ---------------------------------------------------------------------
; irq_run - jedno przerwanie ramki
;   Wejscie : a5 = baza stanu; core_input(a5).w = input_snapshot (b0-5 jak port, aktywne zerem)
;   Wyjscie : rs_* (paleta, lata, flagi), g_old_sonic_sprite_ptr, g_inputs_player_1, g_random_seed, g_screen_tile_replace_x_hi = $FF, iy_00 b0 = 1,
;             dbg_tr_irq = 1
;   Niszczy : d0-d1, flagi (random_A zachowuje d1-d7)
;   Oryginal: irq_start 00:0073 (czesc stanu gry)
; ---------------------------------------------------------------------
irq_run:
        ; --- zdarzenia render_state wazne tylko w tym ticku: kasowane na poczatku (zostaje b0 = obraz wlaczony) ---
        andi.w  #RSF_CLEAR_TICK,rs_flags(a5)
        clr.b   rs_patch_kind(a5)
        move.b  #$FF,rs_flash_idx(a5)           ; E1: brak migania koloru w tym ticku (palette_flash ustawia indeks)
        clr.b   dbg_mid_n(a5)                   ; E1: brak IRQ w srodku ticku (boss_midtick_irq ustawia; tylko model sprite'ow hosta)
        ; --- lata ekranu (00:0162): wazna, gdy b7 bajtu hi x == 0 ------------------------------------
        btst    #7,g_screen_tile_replace_x_hi(a5)   ; and $80 / call z: Z = 1 gdy lata wazna
        bne.s   .nopatch
        bsr     rings_publish_patch             ; WP-R2: publikacja lat w render_state (apply_screen_tilemap_patch 00:38B0)
.nopatch:
        btst    #7,iy_07(a5)                    ; 00:013D: update_sonic_3bpp_sprite (00:37E0) tylko przy iy_07 b7
        beq.s   .noart
        move.w  g_new_sonic_sprite_ptr(a5),g_old_sonic_sprite_ptr(a5)   ; new != old: wyslana, old := new
.noart: bsr     palette_irq                     ; @fn_update_palette 00:0174: zlecone palety (iy_00 b3) -> rs_palette, kasuje b3
        move.b  #$FF,g_screen_tile_replace_x_hi(a5) ; 00:016A-00:016C: po kazdym IRQ lata niewazna

        ; --- wejscie gracza 1 (poll_player_1_inputs 00:05A7: in a,($DC); or $C0) -----------------------
        move.w  core_input(a5),d0               ; snapshot: b0-5 = port (aktywne zerem), reszta ignorowana
        ori.b   #$C0,d0                         ; or $C0: b6 i b7 zawsze 1 (porty 1 gracza)
        btst    #IN_BTN1,d0                     ; 00:00D1 bit 4,(iy+3): przycisk 1 wcisniety (b4 = 0)?
        bne.s   .nofire
        bclr    #IN_BTN2,d0                     ; @fn_pretend_button_2_pressed 00:00F2: res 5 - 1 zeruje tez b5
.nofire:
        move.b  d0,g_inputs_player_1(a5)
        ; bit 8 snapshotu (zbocze pauzy) obsluguje step.s (WP-R8): w SMS NMI przelacza iy_07 b3.

        ; --- random_A (00:00D8): raz na IRQ -------------------------------------------------------
        bsr.s   random_A

        ; --- koniec IRQ (00:016F): iy_00 b0 = 1 --------------------------------------------------------
        bset    #0,iy_00(a5)
        move.b  #1,dbg_tr_irq(a5)               ; IRQ kroku: 1 (+ dodatkowe od tabliczki, WP-R7e)
        rts

; ---------------------------------------------------------------------
; random_A - generator pseudolosowy SMS (16-bitowe ziarno g_random_seed)
;   Wejscie : a5 = baza stanu
;   Wyjscie : d0.b = A (starszy bajt nowego ziarna); g_random_seed zaktualizowane
;   Niszczy : d0 (starsze bity d0 nieokreslone), flagi. Zachowuje d1-d7/a0-a6 (jak oryginal BC, DE, HL).
;   Oryginal: random_A 00:0625 (ziarno g_random_seed $D2D7; oryginal zachowuje HL i DE, A = H)
;   Algorytm Z80:  HL = seed;  HL = HL + DE(=seed) + DE;  A = L + H;  H = A;  A = A + L;  L = A;
;                  HL = HL + $0054;  seed = HL;  wynik A = H.
;   Tu:  d1.w = 3 * seed (HL);  H = H + L;  L = H(nowe) + L;  d1 += $54;  seed = d1;  d0 = H.
;   Koszt: ok. 130 cykli + 2 x movem (d1-d2: 32 + 28).
; ---------------------------------------------------------------------
random_A:
        movem.l d1-d2,-(sp)                     ; oryginal zachowuje BC, DE, HL (d1-d3) - zachowujemy
        move.w  g_random_seed(a5),d1            ; d1.w = seed (stan natywny = slowo BE, wartosc 16-bit)
        move.w  d1,d2
        add.w   d1,d1                           ; add hl,de  (HL = 2 * seed)
        add.w   d2,d1                           ; add hl,de  (HL = 3 * seed) - zawija mod 65536
        move.w  d1,d0
        ror.w   #8,d0                           ; d0.b = H (starszy bajt HL), d1.b = L
        add.b   d1,d0                           ; a = l + h   (d0.b = L + H)
        ; ld h,a ; add a,l ; ld l,a  -> H' = L + H, L' = H' + L
        move.b  d0,d2                           ; d2.b = H' (nowe H)
        add.b   d1,d0                           ; d0.b = H' + L = L'
        ; zloz HL' = H':L' w d2.w
        lsl.w   #8,d2                           ; d2.w = H' << 8   (starsze bity d2 czyste: wynik lsl.w)
        move.b  d0,d2                           ; d2.w = H':L'
        addi.w  #$0054,d2                       ; add hl,de (DE = $0054) - przeniesienie z L do H jak w Z80
        move.w  d2,g_random_seed(a5)            ; ld (g_random_seed),hl
        move.w  d2,d0
        lsr.w   #8,d0                           ; ld a,h  -> d0.b = A = starszy bajt nowego ziarna
        movem.l (sp)+,d1-d2
        rts

; ---------------------------------------------------------------------
; core_rng_skip - przesuwa generator o n przerwan (IRQ SMS, w ktorych rdzen nie jest tickowany: ekran tytulowy, mapa, ladowanie)
;   Wejscie : d0.w = n (0 = nic); rdzen zwiazany (core_bind)
;   Wyjscie : g_random_seed po n wywolaniach random_A
;   Niszczy : d0-d1/a0-a1 (ABI; zachowuje d2-d7/a2-a6)
;   Oryginal: random_A wolane w KAZDYM IRQ (00:00D8), takze podczas run_title_screen 00:1287, run_world_map 00:0C52, wygaszania
;   00:0A40 i load_and_run_level 00:1CED: ziarno na starcie poziomu = T + M + 225 wywolan (docs/plan-rdzen.md, ekran tytulowy).
;   Koszt   : n x ok. 230 cykli (1212 IRQ ok. 280 tys. cykli = ok. 2 ramki; jednorazowo przy wejsciu do gry).
; ---------------------------------------------------------------------
core_rng_skip:
        movem.l d2-d7/a2-a6,-(sp)
        movea.l core_ctx,a5
        andi.l  #$FFFF,d0
        subq.w  #1,d0
        bmi.s   .out
        move.w  d0,d3
.l:     bsr     random_A                        ; zachowuje d1-d7; wynik A w d0 pomijany
        dbf     d3,.l
.out:   movem.l (sp)+,d2-d7/a2-a6
        rts
