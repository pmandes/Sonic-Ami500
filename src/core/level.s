; =====================================================================
; level.s - reset gry i start poziomu (docs/plan-rdzen.md 1.1, 2.3, 4.1, 4.4)
; WLASCICIEL: WP-R2.
;
; Dane poziomu pochodza z pliku level_ghz1.bin (tools/core/pack_coredata.py), podanego rdzeniowi jako 4. dluga
; wartosc tablicy core_bind (nat_level_ptr(a5)): LV_HDR (40 B naglowek surowo), LV_OBJ (lista obiektow surowo),
; LV_ABOVE (1 KiB wierszy ROM nad ukladem), LV_LAYOUT (uklad 4096 B rozpakowany na hoscie). Obraz jest tylko do
; odczytu i sluzy jako KOPIA WZORCOWA: kazdy start poziomu (takze po smierci) kopiuje LV_ABOVE + LV_LAYOUT do bufora
; ukladu (layout_ptr - 1024) - oryginal rozpakowuje uklad z ROM-u przy kazdym load_and_init_level_from_header.
; Paleta startowa, cykl palety i czasy startowe leza w obrazie ROM (a4 + adres SMS, romadr.i).
;
; Stan natywny odpowiada polom SMS (state.i): u16 = slowo BE, raw = bajty w kolejnosci SMS. Naglowek kopii
; poziomu (g_level_header_copy) jest surowy (kolejnosc LE) i czytany bajtami (LDW_LEB).
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"
        include "gen/coredata.i"

        xdef    core_reset_game
        xdef    core_init_level
        xdef    set_right_autoscroll_start_pos
        xref    core_ctx
        xref    snd_event
        xref    palette_signal
        xref    palette_irq

        section code,code

; ---------------------------------------------------------------------
; core_reset_game - reset gry (3 zycia, poziom 0, wynik 0, ziarno RNG)
;   Wejscie : d0.w = ziarno RNG (g_random_seed)
;   Wyjscie : stan gry zresetowany; g_screen_tile_replace_x_hi = $FF (jak po IRQ); g_current_music = $FF (nic nie gra)
;   Niszczy : d0-d1/a0-a1 (ABI); zachowuje d2-d7/a2-a6
;   Oryginal: main@reset_game_state 00:1C4E
;   Algorytm oryginalu: zycia = 3, g_next_life_bonus_10000s_BCD = 5, g_next_bonus_level = $1C, poziom = 0, licznik
;   tickow = 0, wyzerowane: D27F-D286 (8 B: szmaragdy, zycia z monitorow, etapy specjalne, kontynuacje, mnoznik),
;   iy_00-iy_0D (14 B), wynik (4 B), maski D305-D31C (24 B). Reszta stanu zostaje (jak w oryginale).
;   Odstepstwo: g_current_music = $FF - w oryginale ustawia go ekran tytulowy/mapa (rst $18); $FF wymusza start
;   muzyki poziomu w core_init_level (naglowek: Green Hill = 0).
; ---------------------------------------------------------------------
core_reset_game:
        movem.l d2-d7/a2-a6,-(sp)
        movea.l core_ctx,a5
        move.w  d0,g_random_seed(a5)            ; g_random_seed = ziarno (slowo; stan natywny BE)
        move.b  #$FF,g_screen_tile_replace_x_hi(a5)  ; po kazdym IRQ lata niewazna (plan 1.1)
        move.b  #$FF,g_current_music(a5)
        move.b  #3,g_lives(a5)                  ; 00:1C4E
        move.b  #5,g_next_life_bonus_10000s_BCD(a5)   ; 00:1C53
        move.b  #$1C,g_next_bonus_level(a5)     ; 00:1C58
        clr.b   g_level(a5)                     ; 00:1C5D
        clr.b   g_global_tick_counter_lo(a5)    ; 00:1C61: zeruje tylko mlodszy bajt D223
        lea     g_chaos_emeralds_collected(a5),a0   ; D27F: 8 B do D286 (bajty kolejno w stanie natywnym)
        moveq   #8-1,d0
        bsr     clear_bytes
        lea     iy_00(a5),a0                    ; iy_00-iy_0D: 13 bajtow natywnych (g_sprite_count D20A jest polem pochodnym)
        moveq   #(iy_0D+1-iy_00)-1,d0
        bsr     clear_bytes
        lea     g_score_BCD(a5),a0              ; wynik BCD, 4 B
        moveq   #4-1,d0
        bsr     clear_bytes
        lea     g_level_lives_collected_mask(a5),a0   ; D305-D31C: 4 maski po 6 B
        moveq   #24-1,d0
        bsr     clear_bytes
        movem.l (sp)+,d2-d7/a2-a6
        rts

; ---------------------------------------------------------------------
; clear_bytes - zeruje d0.w + 1 bajtow od a0 (fill_ram_at_hl_for_b_bytes_with_a z A = 0)
;   Wejscie : a0 = adres (dowolny), d0.w = liczba bajtow - 1
;   Wyjscie : a0 za ostatnim bajtem
;   Niszczy : d0; flagi
;   Oryginal: fill_ram_at_hl_for_b_bytes_with_a 00:1CE8
; ---------------------------------------------------------------------
clear_bytes:
.l:     clr.b   (a0)+
        dbf     d0,.l
        rts

; ---------------------------------------------------------------------
; core_init_level - start poziomu: stan kroku -16
;   Wejscie : d0.b = poziom (0 = GHZ1), d1.b = flagi (b0 = tryb demo)
;   Wyjscie : stan kroku -16: naglowek, uklad, kamera, flagi, paleta, cykl palety, lista obiektow, czas, licznik
;             pierscieni, core_step = -16; render_state: obraz wylaczony, paleta i zestaw grafiki zmienione
;   Niszczy : d0-d1/a0-a1 (ABI); zachowuje d2-d7/a2-a6
;   Oryginal: load_and_run_level 00:1CED (czesc przed rozgrzewka), load_and_init_level_from_header 00:20CB,
;             flagi 00:1D15-00:1D3D, load_object_list 00:232B
;   Nie ruszane (przenosza sie z poprzedniego zycia): g_global_tick_counter, zycia, wynik, g_sonic_died_at_least_once
;   (D283 lezy w D27F-D286, czyszczonym tylko w core_reset_game), granice kamery Sonica D25F-D266 (bez
;   wypelnienia), stare flagi iy_0B/iy_0C (kopiowane z biezacych iy_05/iy_06) - jak w oryginale.
;   Rejestry: a3 = obraz poziomu (level_XX.bin), a4 = obraz ROM, a5 = stan; d2 = numer bitu poziomu w masce,
;   d3 = indeks bajtu maski, a2 = wskaznik na pozycje startowa Sonica (natywny: 2 bajty, bloki x, y).
; ---------------------------------------------------------------------
core_init_level:
        movem.l d2-d7/a2-a6,-(sp)
        movea.l core_ctx,a5
        movea.l nat_rom_a4(a5),a4
        movea.l nat_level_ptr(a5),a3            ; obraz poziomu (kopia wzorcowa)

        ; --- numer poziomu, tryb demo (bit 1 iy_05 jest zachowywany przez naglowek: 00:22ED) ---
        btst    #4,iy_06(a5)                    ; teleport do podanego aktu (00:1CF8): g_level zostaje, dane = naglowek z override
        bne.s   .keeplvl
        move.b  d0,g_level(a5)
.keeplvl:
        andi.w  #1,d1
        move.w  d1,core_flags(a5)               ; b0 = demo (czytane w step.s); b7 = demo przerwane przyciskiem (tylko FLOW_TITLE, ustawia step.s); pozostale nieuzywane
        bclr    #1,iy_05(a5)                    ; @reset_game_state: res 1 / set 1 (tytul z demem)
        tst.w   d1
        beq.s   .nodemo
        bset    #1,iy_05(a5)
.nodemo:

        ; --- uklad poziomu: kopia wzorcowa (1 KiB wierszy ROM nad ukladem + 4096 B ukladu) ---
        ; oryginal: unpack_level_layout_into_ram 00:0A10; tu RLE rozpakowany na hoscie
        lea     LV_ABOVE(a3),a0
        movea.l layout_ptr(a5),a1
        lea     -LV_ABOVE_SIZE(a1),a1           ; bufor zaczyna sie 1 KiB przed ukladem
        move.w  #((LV_ABOVE_SIZE+LV_LAYOUT_SIZE)/32)-1,d0
.cplay: movem.l (a0)+,d1-d7/a6                  ; 32 B na obrot (a6 wolny w rdzeniu)
        movem.l d1-d7/a6,(a1)
        lea     32(a1),a1
        dbf     d0,.cplay

        move.b  LV_META+LV_META_LASTRLE(a3),g_last_rle_byte(a5)   ; $D201 = ostatni bajt RLE (unpack 00:0A10; patrz LV_META)

        ; --- naglowek poziomu: kopia $28 B do g_level_header_copy (00:20DA-00:20E0) ---
        lea     LV_HDR(a3),a0
        lea     g_level_header_copy(a5),a1
        moveq   #LV_HDR_SIZE-1,d0
.cphdr: move.b  (a0)+,(a1)+
        dbf     d0,.cphdr

        ; --- 00:20E6-00:2116: stare flagi, lata, kamera, zerowanie $1D bajtow zmiennych poziomu ---
        move.b  iy_05(a5),iy_0B(a5)             ; iy_0B = iy_05 (stare flagi - UNUSED w oryginale, ale w stanie)
        move.b  iy_06(a5),iy_0C(a5)             ; iy_0C = iy_06 (bit 5 przeniesiony na koniec)
        move.b  #$FF,g_screen_tile_replace_x_lo(a5) ; ld (g_screen_tile_replace_x),a: tylko mlodszy bajt!
        clr.b   g_vdp_scroll_x(a5)
        clr.b   g_vdp_scroll_y(a5)
        clr.w   g_level_camera_lock_towards_x(a5)
        clr.w   g_level_camera_lock_towards_y(a5)
        clr.w   g_camera_y_look_up_offset_px(a5)
        clr.b   g_water_irq_line_state(a5)
        clr.b   g_water_onscreen_y(a5)
        lea     g_level_restart_countdown_timer(a5),a0 ; D287-D2A3: $1D B (liczniki, tabliczka, Sonic, pierscienie,
        move.w  #(g_palette_cycle_tick_remain-g_level_restart_countdown_timer)-1,d0   ; kolysanie kamery Y)
        bsr     clear_bytes

        ; --- maska poziomu: bajt = poziom >> 3, bit = poziom & 7 (calc_level_offset_HL_and_mask_C 00:0C02) ---
        moveq   #0,d2
        move.b  g_level(a5),d2
        move.w  d2,d3
        lsr.w   #3,d3                           ; d3 = indeks bajtu maski
        andi.w  #7,d2                           ; d2 = numer bitu

        ; --- poziom wody (00:2117-00:213A): GHZ - brak wody ($0800); poziomy 9, 10 (z punktem kontrolnym) i 11: caly pod woda ---
        move.w  #$0800,g_water_level_y(a5)
        moveq   #0,d0
        move.b  g_level(a5),d0
        cmpi.b  #9,d0
        bcs.s   .nowater                        ; < 9: bez wody
        cmpi.b  #$0B,d0
        beq.s   .fullwater
        bcc.s   .nowater                        ; > $0B: bez wody
        lea     g_level_has_checkpoint_mask(a5),a0
        btst    d2,(a0,d3.w)                    ; 9, 10: tylko gdy punkt kontrolny w tym poziomie
        beq.s   .nowater
.fullwater:
        move.b  #$FF,g_water_level_onscreen_y(a5)
        move.w  #$0020,g_water_level_y(a5)
.nowater:
        move.w  #$FFFE,g_y_oscillate_baseline_target(a5)   ; 00:213D

        ; --- czas i pierscienie (00:2143-00:2170) ---
        move.w  #ROM_TIME_NORMAL,d4             ; hl = LUT_normal_stage_start_time
        btst    #4,iy_06(a5)                    ; teleport (korytarz)?
        beq.s   .inittime
        btst    #0,iy_05(a5)                    ; Sonic martwy? nie: czas i pierscienie zostaja (00:2150)
        beq.s   .skiptime
        move.w  #ROM_TIME_CHECKPOINT,d4         ; hl = LUT_bonus_stage_time_limits
.inittime:
        clr.b   g_rings_BCD(a5)                 ; 00:2155
        moveq   #0,d0
        move.b  g_level(a5),d0
        subi.b  #$1C,d0                         ; etap specjalny (poziom >= $1C): czas z tablicy 3 B na etap
        bcs.s   .settime                        ; poziom zwykly: czas z hl
        move.w  d0,d1
        add.w   d0,d0
        add.w   d1,d0                           ; a * 3
        move.w  #ROM_TIME_BONUS_TAB,d4
        add.w   d0,d4
.settime:
        bsr     load_time_from_d4
.skiptime:

        ; --- naglowek -> zmienne poziomu (00:217D-00:2199) ---
        move.b  g_level_header_copy(a5),g_tile_flags_index(a5)   ; +0: indeks tablicy flag blokow
        LDW_LEB g_level_header_copy+1,a5,d0     ; +1/+2: szerokosc ukladu (bloki)
        move.w  d0,g_level_width(a5)
        LDW_LEB g_level_header_copy+3,a5,d0     ; +3/+4: wysokosc ukladu
        move.w  d0,g_level_height(a5)
        LDW_LEB g_level_header_copy+5,a5,d0     ; +5..+$C: granice poziomu x0, x1, y0, y1 (ldir 8 B -> D273..D27A)
        move.w  d0,g_level_limit_x0(a5)
        LDW_LEB g_level_header_copy+7,a5,d0
        move.w  d0,g_level_limit_x1(a5)
        LDW_LEB g_level_header_copy+9,a5,d0
        move.w  d0,g_level_limit_y0(a5)
        LDW_LEB g_level_header_copy+11,a5,d0
        move.w  d0,g_level_limit_y1(a5)

        ; --- pozycja startowa Sonica: punkt kontrolny albo naglowek (00:219D-00:21C4) ---
        ; a2 = wskaznik NATYWNY na 2 bajty (blok x, blok y); tmp_08 = adres SMS tej pozycji (zostaje w pamieci
        ; roboczej - grupa tmp jest porownywana: $D32E + 2 * poziom albo $D354 + $0D = $D361)
        lea     g_level_has_checkpoint_mask(a5),a0
        btst    d2,(a0,d3.w)                    ; bit poziomu w g_level_has_checkpoint_mask?
        beq.s   .nocp
        bclr    d2,(a0,d3.w)                    ; cpl / and (de): bit kasowany (punkt kontrolny uzyty jednorazowo)
        move.w  #ROM_TIME_CHECKPOINT,d4         ; czas po punkcie kontrolnym (00:21AE)
        bsr     load_time_from_d4
        moveq   #0,d0
        move.b  g_level(a5),d0
        add.w   d0,d0                           ; 2 B na poziom
        lea     g_per_level_checkpoint_positions(a5),a2
        adda.w  d0,a2                           ; natywny wskaznik na pozycje punktu kontrolnego
        addi.w  #CHECKPOINT_POS_SMS,d0                       ; tmp_08 = g_per_level_checkpoint_positions (SMS) + 2 * poziom
        bra.s   .setpos
.nocp:  lea     g_level_header_copy+$0D(a5),a2  ; pozycja startowa z naglowka (bloki x, y)
        move.w  #HDR_COPY_START_SMS,d0                   ; tmp_08 = adres SMS pozycji w kopii naglowka ($D361)
.setpos:
        move.b  d0,tmp_08(a5)                   ; ld (tmp_08),hl: lo, hi (kolejnosc SMS)
        lsr.w   #8,d0
        move.b  d0,tmp_09(a5)

        ; --- kamera: kafel = pozycja - 3 (nie mniej niz 0), piksele = kafel * 32 (00:21C7-00:2202) ---
        moveq   #0,d0
        move.b  (a2),d0
        subq.b  #3,d0                           ; sub 3
        bcc.s   .cx                             ; jr nc: bez zawiniecia
        moveq   #0,d0                           ; xor a: kafel 0
.cx:    move.b  d0,g_level_scroll_tile_x(a5)
        lsl.w   #5,d0                           ; rrca x3 / rr e x3 / and $1F = (kafel << 5) w de
        move.w  d0,g_level_scroll_x(a5)         ; g_level_scroll_x_pix_lo (slowo pikseli; bajt sub D259 bez zmian)
        move.w  d0,g_displayed_level_scroll_x_pix_lo(a5)
        moveq   #0,d0
        move.b  1(a2),d0
        subq.b  #3,d0
        bcc.s   .cy
        moveq   #0,d0
.cy:    move.b  d0,g_level_scroll_tile_y(a5)
        lsl.w   #5,d0
        move.w  d0,g_level_scroll_y(a5)
        move.w  d0,g_displayed_level_scroll_y_pix_lo(a5)

        ; --- wskaznik mapowania blokow: naglowek +$13 + $4000 (00:2247-00:2250) ---
        LDW_LEB g_level_header_copy+$13,a5,d0
        addi.w  #$4000,d0
        move.w  d0,g_level_tilemap_ptr(a5)

        ; --- paleta startowa: LUT_base_PAL3s[naglowek +$1A] -> signal_load_palettes(3), potem przerwanie ja laduje ---
        moveq   #0,d0
        move.b  g_level_header_copy+$1A(a5),d0
        add.w   d0,d0
        lea     ROM_PAL_PTRS(a4),a0
        lea     (a0,d0.w),a0
        moveq   #0,d1
        RDW_ROM a0,d1                           ; d1.w = adres SMS palety (00:228E-00:2291)
        moveq   #3,d0                           ; A = 3: obie palety (tlo + sprite'y)
        bsr     palette_signal
        bsr     palette_irq                     ; wait_until_irq_ticked 00:229B: IRQ ladowanie palet

        ; --- cykl palety (00:22A1-00:22D2): licznik = okres = +$1B, indeks 0, dlugosc +$1C, wskaznik z LUT_PAL1_cycles[+$1D] ---
        move.b  g_level_header_copy+$1B(a5),g_palette_cycle_tick_remain(a5)
        move.b  g_level_header_copy+$1B(a5),g_palette_cycle_tick_period(a5)
        clr.b   g_palette_cycle_index(a5)
        move.b  g_level_header_copy+$1C(a5),g_palette_cycle_length(a5)
        moveq   #0,d0
        move.b  g_level_header_copy+$1D(a5),d0
        add.w   d0,d0
        lea     ROM_PAL_CYCLES(a4),a0
        lea     (a0,d0.w),a0
        moveq   #0,d1
        RDW_ROM a0,d1
        move.w  d1,g_palette_cycle_baseptr(a5)

        ; --- lista obiektow (00:22E8) ---
        bsr     load_object_list

        ; --- flagi poziomu z naglowka (00:22EC-00:2302); bit 1 iy_05 (demo) zachowany ---
        move.b  iy_05(a5),d0
        andi.b  #2,d0
        or.b    g_level_header_copy+$20(a5),d0
        move.b  d0,iy_05(a5)
        move.b  g_level_header_copy+$21(a5),iy_06(a5)
        move.b  g_level_header_copy+$22(a5),iy_07(a5)
        move.b  g_level_header_copy+$23(a5),iy_08(a5)

        ; --- muzyka poziomu (00:2306-00:2314): ta sama gra dalej; bit 7 = bez zmiany muzyki ---
        moveq   #0,d0
        move.b  g_level_header_copy+$24(a5),d0
        cmp.b   g_current_music(a5),d0
        beq.s   .samemus
        tst.b   d0
        bmi.s   .samemus                        ; jp m
        move.b  d0,g_level_music(a5)
        ori.w   #(SND_MUSIC<<8),d0              ; rst $18: MUSIC n (snd_event ustawia tez g_current_music)
        bsr     snd_event
.samemus:

        ; --- wskazniki aktywnych obiektow zerowane (00:2315-00:231F); bit 5 starych flag -> iy_06 ---
        lea     g_object_ptrs(a5),a0
        moveq   #32-1,d0
.optr:  clr.w   (a0)+
        dbf     d0,.optr
        btst    #5,iy_0C(a5)
        beq.s   .no5
        bset    #5,iy_06(a5)
.no5:

        ; --- load_and_run_level po naglowku (00:1D15-00:1D3D) ---
        ori.b   #3,iy_02(a5)                    ; set 0 / set 1,(iy+iy_02)
        ori.b   #3,iy_00(a5)                    ; set 1,(iy+iy_00) + b0 (IRQ po wait_until_irq_ticked)
        bclr    #6,iy_00(a5)
        bset    #3,iy_06(a5)                    ; czas liczy
        bclr    #6,iy_06(a5)
        bclr    #3,iy_07(a5)                    ; bez pauzy
        bclr    #0,iy_09(a5)
        bclr    #0,iy_08(a5)                    ; bez niesmiertelnosci
        btst    #3,iy_05(a5)                    ; autoscroll w prawo?
        beq.s   .noas
        bsr     set_right_autoscroll_start_pos
.noas:

        ; --- stan "ostatniego IRQ" i publikacja (krok -16: rekord przed rozgrzewka) ---
        move.b  #$FF,g_inputs_player_1(a5)      ; port bez wcisniec: $FF
        move.w  #-16,core_step(a5)
        clr.w   core_status(a5)
        clr.b   flow_phase(a5)                  ; WP-R8: automat przebiegu wraca do fazy gry
        move.w  #(RSF_PALETTE|RSF_ARTSET),rs_flags(a5)  ; obraz wylaczony do 1. ticku (00:1E69), paleta i grafika nowe
        clr.b   rs_screen(a5)
        clr.b   rs_patch_kind(a5)
        clr.b   rs_ring_frame(a5)
        clr.b   rs_art_set(a5)                  ; zestaw grafiki strefy (00:226E przeladowuje grafike)
        clr.b   rs_icon_id(a5)
        clr.b   rs_icon_slice(a5)
        move.w  g_level_scroll_x(a5),rs_cam_x(a5)
        move.w  g_level_scroll_y(a5),rs_cam_y(a5)
        move.b  #$FF,dbg_tr_in(a5)
        move.b  #$FF,dbg_tr_int(a5)
        clr.b   dbg_tr_irq(a5)
        clr.b   dbg_tr_fl(a5)
        movem.l (sp)+,d2-d7/a2-a6
        rts

; ---------------------------------------------------------------------
; load_time_from_d4 - czas poczatkowy z obrazu ROM do g_time_mins / secs / subsecs (ldir 3 B do D2CE)
;   Wejscie : a5, a4; d4.w = adres SMS trzech bajtow czasu
;   Wyjscie : g_time_mins, g_time_secs_BCD, g_time_subsecs
;   Niszczy : a0; flagi
;   Oryginal: @set_init_time 00:216A-00:2170 (ld de,g_time_mins / ld bc,3 / ldir)
; ---------------------------------------------------------------------
load_time_from_d4:
        lea     (a4,d4.w),a0
        move.b  (a0)+,g_time_mins(a5)
        move.b  (a0)+,g_time_secs_BCD(a5)
        move.b  (a0),g_time_subsecs(a5)
        rts

; ---------------------------------------------------------------------
; load_object_list - Sonic ze wskaznika pozycji, potem obiekty poziomu, sloty >= N dostaja tylko typ $FF
;   Wejscie : a5 = stan, a3 = obraz poziomu, a2 = natywny wskaznik na (blok x, blok y) Sonica
;   Wyjscie : object_list[0..N-1] wypelnione (typ, x, y; reszta pol 0), g_object_count = N, sloty N..31: typ $FF
;   Niszczy : d0-d6/a0-a1; flagi
;   Oryginal: load_object_list 00:232B (+ load_object_from_level_spec 00:235E)
;   Lista surowa: N (liczba obiektow z Sonikiem), potem N-1 trojek (typ, X / 32, Y / 32).
;   W slotach z listy zerowane sa bajty +7..+25 (= wszystkie pola natywne poza typem i pozycja) - sloty >= N
;   zachowuja stare dane (poza typem): tak samo w oryginale (plan 1.1, pulapka "sloty nie sa czyszczone").
; ---------------------------------------------------------------------
load_object_list:
        lea     object_list(a5),a1
        moveq   #0,d0                           ; typ 0 = Sonic
        move.b  (a2),d1                         ; blok x
        move.b  1(a2),d2                        ; blok y
        bsr.s   ol_spec
        lea     LV_OBJ(a3),a0
        moveq   #0,d3
        move.b  (a0)+,d3                        ; N
        move.b  d3,g_object_count(a5)
        move.w  d3,d6
        subq.w  #1,d6                           ; liczba trojek
        ble.s   .fill
.each:  move.b  (a0)+,d0                        ; typ
        move.b  (a0)+,d1                        ; X / 32
        move.b  (a0)+,d2                        ; Y / 32
        bsr.s   ol_spec
        subq.w  #1,d6
        bne.s   .each
.fill:  moveq   #32,d6                          ; sloty N..31: tylko typ $FF (00:2350-00:235B)
        sub.w   d3,d6
        ble.s   .done
        subq.w  #1,d6
.ff:    move.b  #$FF,OB_TYPE(a1)
        lea     OB_SIZE(a1),a1
        dbf     d6,.ff
.done:  rts

; ---------------------------------------------------------------------
; ol_spec - jeden obiekt z listy poziomu do slotu a1 i przejscie do nastepnego slotu
;   Wejscie : a1 = slot (object_list + n * OB_SIZE); d0.b = typ; d1.b = X / 32; d2.b = Y / 32
;   Wyjscie : slot wyzerowany, typ, X = d1 * 32 (slowo pikseli, sub = 0), Y = d2 * 32; a1 += OB_SIZE
;   Niszczy : d1-d2/d4; flagi
;   Oryginal: load_object_from_level_spec 00:235E: (ix+0) = typ, (ix+1) = 0, (ix+2/3) = X * 32, (ix+4) = 0,
;   (ix+5/6) = Y * 32, (ix+7..+25) = 0
; ---------------------------------------------------------------------
ol_spec:
        moveq   #0,d4
        move.l  d4,(a1)                         ; 8 x long = caly rekord natywny 32 B
        move.l  d4,4(a1)
        move.l  d4,8(a1)
        move.l  d4,12(a1)
        move.l  d4,16(a1)
        move.l  d4,20(a1)
        move.l  d4,24(a1)
        move.l  d4,28(a1)
        move.b  d0,OB_TYPE(a1)
        andi.w  #$FF,d1
        lsl.w   #5,d1                           ; add hl,hl x5: * 32
        move.w  d1,OB_X(a1)                     ; piksele (sub = 0)
        andi.w  #$FF,d2
        lsl.w   #5,d2
        move.w  d2,OB_Y(a1)
        lea     OB_SIZE(a1),a1
        rts

; ---------------------------------------------------------------------
; set_right_autoscroll_start_pos - autoscroll w prawo (iy_05 b3): granice poziomu x0 = x1 = kamera X
;   Wejscie : a5; Wyjscie : g_level_limit_x0 = g_level_limit_x1 = g_level_scroll_x (slowo pikseli)
;   Niszczy : d0; flagi
;   Oryginal: set_right_autoscroll_start_pos 00:1ED8
; ---------------------------------------------------------------------
set_right_autoscroll_start_pos:
        move.w  g_level_scroll_x(a5),d0
        move.w  d0,g_level_limit_x0(a5)
        move.w  d0,g_level_limit_x1(a5)
        rts
