; =====================================================================
; ending.s - zakonczenie gry po poziomie $12: obraz konca, wynik koncowy, napisy, oczekiwanie na przycisk (E8)
;
; Oryginal: run_ending_and_credits 00:258B-00:2715 (+ handle_final_score_screen 00:172F-00:185F, draw_final_bonus_value_for_BC_frames
; 00:1860-00:1906, wait_BC_frames_while_updating_credits_sprites 00:2718, wait_BC_frames_for_pre_credits_delay 00:2745, draw_credits_sprite
; 00:275A, run_credits_text_sequence 00:2795-00:2824, palette_fade_up 00:0B60, fade_screen_down_to_palette 00:0AAE, palette_fade_in_banks_01_02
; 00:0B50). Dane (ROM obraz rdzenia): LUT obrotu 00:241D, PAL3_ending_tally 00:2828, sprite'y napisow 00:2848-00:2904, skrypt napisow 00:2905-00:2AD5,
; PAL3_credits 00:2AD6, liczby BCD 00:19AE / 00:19B1.
;
; Tickowo (1 tick = 1 IRQ, jak tally.s): ending_enter wolane z fl_delay (flow.s) po drugim wygaszaniu i przerwie 60 po poziomie $12
; (g_level = $13 = brak naglowka poziomu), potem co tick flow_tick -> ending_tick (flow_phase = FP_END, flow_sub = ES_*). Rdzen NIE rysuje: publikuje
;   rs_screen (RSCR_END / RSCR_END_B / RSCR_CREDITS), rs_flags (RSF_ON obraz, RSF_PALETTE paleta w rs_palette), drawables sprite'ow w rs_main
;   (kind 2 pojedyncze kafle: szmaragdy art 2 kafle $5C/$5E, cyfry art 0 kafel $80 + 2n; kind 1 mapy sprite'ow napisow: id = adres SMS ciagu
;   kafli, x/y wprost), rs_end_stage (nakladka wyniku), rs_end_txt_* i rs_end_scroll_seq (druk i przewijanie napisow w mapie nazw).
;   Kontrakt dla ekranow: docs/pelna-gra.md "2.11 E8".
; Czas (PAL, ticki od ending_enter): obraz konca 12; [dobre: 60 + 122 + 50 + 1 + 50]; 240; wynik koncowy 180 + 60(E+1) + 360 + 30(L+1) + 360 + 30(B+1) + 480;
;   240; wygaszanie 41; 120; ladowanie napisow 19 (20); wygaszanie palety napisow 50; skrypt napisow 5484 ticki; potem ES_HOLD (D4: przycisk -> tytul).
; Konwencje: a5 = baza stanu, a4 = baza obrazu ROM. Funkcje niszcza d0-d7/a0-a3 (jak flow_tick).
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "core/flow.i"
        include "gen/state.i"

        xdef    ending_enter
        xdef    ending_tick
        xref    snd_event
        xref    palette_signal                  ; palette.s
        xref    add_points                      ; common.s
        xref    td_bcd                          ; tally.s
        xref    td_lives
        xref    flow_start

ROM_EN_20000    equ $19AE       ; LUT_score_BCD_3byte_20000 (3 B)
ROM_EN_5000     equ $19B1       ; LUT_score_BCD_3byte__5000 (3 B)
ROM_EN_SPIN     equ $241D       ; LUT_ending_chaos_emerald_spin_animation (61 x 3 x (dx, dy))
ROM_EN_PAL      equ $2828       ; PAL3_ending_tally (32 B)
ROM_EN_SCRIPT   equ $2905       ; credits_text_sequence_script_data (465 B)
ROM_EN_PALC     equ $2AD6       ; PAL3_credits (32 B)

; ENNEXT s - nastepna podfaza zakonczenia, licznik tickow od zera
ENNEXT  macro
        move.b  #\1,flow_sub(a5)
        clr.w   flow_cnt(a5)
        endm

        section code,code

; ---------------------------------------------------------------------
; ending_enter - poczatek run_ending_and_credits (po przerwie 60 IRQ i rst $20)
;   Wejscie : a5 (wolane przez bra z fl_delay: powrot rts do flow_tick)
;   Wyjscie : flow_phase = FP_END, flow_sub = ES_LOAD, flow_cnt = 0, obraz wylaczony (00:258B-00:2590: VDP reg 1 bit 6 = 0), scroll = 0,
;             end_good/end_ss/end_rel = 0, rs_end_* = 0; rs_screen zostaje RSCR_BLACK
;   Niszczy : d0; flagi
;   Oryginal: load_and_run_level 00:1D0E -> run_ending_and_credits 00:258B
; ---------------------------------------------------------------------
ending_enter:
        move.b  #FP_END,flow_phase(a5)
        clr.b   end_good(a5)
        clr.b   end_ss(a5)
        clr.b   end_rel(a5)
        clr.b   rs_end_stage(a5)
        clr.b   rs_end_txt_seq(a5)
        clr.b   rs_end_scroll_seq(a5)
        clr.b   g_vdp_scroll_x(a5)
        clr.b   g_vdp_scroll_y(a5)
        clr.b   rs_n_main(a5)
        clr.b   rs_n_front(a5)
        clr.b   rs_n_sonic(a5)
        bclr    #RSF_ON_BIT,rs_flags+1(a5)
        ENNEXT  ES_LOAD
        rts

; ---------------------------------------------------------------------
; ending_tick - jeden tick zakonczenia (flow_cnt zwiekszone tu), rozgalezienie wg flow_sub
;   Wejscie : a5, a4; Wyjscie : core_status = ST_ENDING (ES_HOLD + przycisk: ST_TITLE albo wygaszanie FA_NEWGAME); Niszczy : d0-d7/a0-a3; flagi
; ---------------------------------------------------------------------
ending_tick:
        move.w  #ST_ENDING,core_status(a5)
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)                 ; d0.w = numer ticku w podfazie (od 1)
        moveq   #0,d1
        move.b  flow_sub(a5),d1
        lsl.w   #2,d1
        jmp     en_jt(pc,d1.w)
en_jt:  bra.w   en_load
        bra.w   en_gtog
        bra.w   en_spin
        bra.w   en_fup
        bra.w   en_k2
        bra.w   en_fdown
        bra.w   en_pre
        bra.w   en_score
        bra.w   en_post
        bra.w   en_fade
        bra.w   en_wait
        bra.w   en_k3
        bra.w   en_cfade
        bra.w   en_cred
        bra.w   en_hold

; --- ES_LOAD: EN_K1 IRQ (wait 00:2597, load_art ART_0C_0000, ARTMAP_05_6830); ostatni tick: obraz i paleta PAL3_ending_tally ---
en_load:
        cmpi.w  #EN_K1,d0
        bne.s   .r
        move.b  #RSCR_END,rs_screen(a5)
        moveq   #3,d0
        move.w  #ROM_EN_PAL,d1
        FCALL   palette_signal                  ; 00:25A1-00:25A6 (zaladuje nastepny IRQ)
        bset    #RSF_ON_BIT,rs_flags+1(a5)      ; 00:25CC: VDP reg 1 |= $40
        cmpi.b  #6,g_chaos_emeralds_collected(a5)
        bcs.s   .bad                            ; 00:25E3: < 6 -> @skip_good_ending
        move.b  #1,end_good(a5)
        ENNEXT  ES_GTOG
        rts
.bad:   ENNEXT  ES_PRE
.r:     rts

; --- ES_GTOG: 60 ticki, szmaragd (FFstr $5C $5E) w ($70, $60) (00:25ED); po nich muzyka $13 ---
en_gtog:
        clr.b   rs_n_main(a5)
        moveq   #$70,d1
        moveq   #$60,d2
        bsr     en_emerald
        cmpi.w  #60,flow_cnt(a5)
        bne.s   .r
        MUSIC   $13                             ; 00:2608
        ENNEXT  ES_SPIN
.r:     rts

; --- ES_SPIN: 61 krokow po 2 ticki (00:2610); zestaw sprite'ow budowany w drugim ticku kroku (po drugim wait 00:2622) ---
en_spin:
        btst    #0,d0
        bne.s   .odd
        cmpi.w  #EN_SPIN_STEPS*2,d0
        bhi.s   .r
        bsr     en_spin_set
        cmpi.w  #EN_SPIN_STEPS*2,flow_cnt(a5)
        bne.s   .r
        ENNEXT  ES_FUP
.odd:
.r:     rts

; en_spin_set - 3 pary szmaragdow kroku i = d0/2 - 1: (x $70 + dx, y $60 + dy) i ($70 - dx, $60 - dy), bajtowo (zawijanie 8 bitow)
;   Wejscie : d0.w = parzysty numer ticku (2..122), a4, a5; Wyjscie : rs_main = 12 drawables; Niszczy : d0-d7/a0-a2; flagi
en_spin_set:
        clr.b   rs_n_main(a5)
        lsr.w   #1,d0
        subq.w  #1,d0                           ; i
        move.w  d0,d1
        add.w   d1,d1                           ; 2i
        move.w  d1,d2
        add.w   d2,d2                           ; 4i
        add.w   d2,d1                           ; 6i
        lea     ROM_EN_SPIN(a4),a2
        adda.w  d1,a2
        moveq   #3-1,d7
.p:     moveq   #0,d3
        move.b  (a2)+,d3                        ; dx
        moveq   #0,d6
        move.b  (a2)+,d6                        ; dy
        moveq   #0,d1
        move.b  d3,d1
        add.b   #$70,d1
        moveq   #0,d2
        move.b  d6,d2
        add.b   #$60,d2
        bsr     en_emerald
        moveq   #$70,d1
        sub.b   d3,d1                           ; neg / add $70
        moveq   #$60,d2
        sub.b   d6,d2
        bsr     en_emerald
        dbf     d7,.p
        rts

; --- ES_FUP: palette_fade_up do bieli, 50 ticki (00:266E); na koncu g_sprite_count = 0 (00:2671) ---
en_fup:
        moveq   #0,d3
        bsr     en_fade50
        cmpi.w  #FLOW_FADEUP_TICKS,flow_cnt(a5)
        bne.s   .r
        clr.b   rs_n_main(a5)
        ENNEXT  ES_K2
.r:     rts

; --- ES_K2: EN_K2 tick: ARTMAP_05_69A9 (00:267D) przy bialym obrazie ---
en_k2:
        cmpi.w  #EN_K2,d0
        bne.s   .r
        move.b  #RSCR_END_B,rs_screen(a5)
        ENNEXT  ES_FDOWN
.r:     rts

; --- ES_FDOWN: fade_screen_down_to_palette PAL3_ending_tally (00:2690), 50 ticki ---
en_fdown:
        moveq   #2,d3
        lea     ROM_EN_PAL(a4),a1
        bsr     en_fade50
        cmpi.w  #FLOW_FADEUP_TICKS,flow_cnt(a5)
        bne.s   .r
        ENNEXT  ES_PRE
.r:     rts

; --- ES_PRE: 240 ticki (wait_BC_frames_for_pre_credits_delay 00:2693); na koncu wejscie w wynik koncowy ---
en_pre:
        cmpi.w  #240,d0
        bne.s   .r
        bsr     en_score_enter
        ENNEXT  ES_SCORE
.r:     rts

; ---------------------------------------------------------------------
; en_score_enter - poczatek handle_final_score_screen 00:172F: premia specjalna, zakaz zyc za punkty, nakladka etapu 1
;   Wejscie : a5; Wyjscie : g_next_life_bonus_10000s_BCD = $FF, g_ending_special_bonus_BCD_big_endian = c, 0, 0 (BCD dziesiatek tysiecy),
;             tmp_08 = 0, rs_end_stage = 1, end_ss = 0
;             c = 5 (szmaragdy >= 6) + 5 (zycia z monitorow >= $12) + 5 (etapy podjete >= 8) + 5 (ukonczone >= 8) + 10 (bez smierci);
;             c == $30 (wszystkie) -> + 20 (BCD): maks. $50 = 500 000 pkt
;   Niszczy : d0-d1; flagi
;   Oryginal: 00:172F-00:1780 (daa = abcd z X = 0; porownania binarne jak w oryginale), napisy 00:1785-00:17B2
; ---------------------------------------------------------------------
en_score_enter:
        move.b  #$FF,g_next_life_bonus_10000s_BCD(a5)
        moveq   #0,d0                           ; c
        moveq   #5,d1
        cmpi.b  #6,g_chaos_emeralds_collected(a5)
        bcs.s   .e1
        CLRX
        abcd    d1,d0
.e1:    cmpi.b  #$12,g_level_lives_collected(a5)
        bcs.s   .e2
        CLRX
        abcd    d1,d0
.e2:    cmpi.b  #8,g_special_stages_attempted(a5)
        bcs.s   .e3
        CLRX
        abcd    d1,d0
.e3:    cmpi.b  #8,g_special_stages_completed(a5)
        bcs.s   .e4
        CLRX
        abcd    d1,d0
.e4:    tst.b   g_sonic_died_at_least_once(a5)
        bne.s   .e5
        moveq   #$10,d1                         ; add a,$0A / daa = +10 dziesietnie
        CLRX
        abcd    d1,d0
.e5:    cmpi.b  #$30,d0
        bne.s   .e6
        moveq   #$20,d1                         ; add $0A / daa, add $0A / daa = +20
        CLRX
        abcd    d1,d0
.e6:    move.b  d0,g_ending_special_bonus_BCD_big_endian(a5)
        clr.b   g_ending_special_bonus_BCD_big_endian+1(a5)
        clr.b   g_ending_special_bonus_BCD_big_endian+2(a5)
        clr.b   tmp_08(a5)
        clr.b   end_ss(a5)
        move.b  #1,rs_end_stage(a5)
        rts

; --- ES_SCORE: wynik koncowy (draw_final_bonus_value_for_BC_frames: kazdy tick = wait IRQ + rysowanie; po ostatnim - akcja etapu) ---
en_score:
        bsr     en_score_draw
        moveq   #0,d1
        move.b  end_ss(a5),d1
        add.w   d1,d1
        lea     en_lens(pc),a0
        move.w  (a0,d1.w),d2
        cmp.w   flow_cnt(a5),d2
        bne.s   .r                              ; oczekiwanie trwa
        clr.w   flow_cnt(a5)
        move.b  end_ss(a5),d0
        beq.s   .k0
        subq.b  #1,d0
        beq.s   .k1
        subq.b  #1,d0
        beq     .k2
        subq.b  #1,d0
        beq     .k3
        subq.b  #1,d0
        beq     .k4
        subq.b  #1,d0
        beq     .k5
        subq.b  #1,d0
        beq     .k6
        subq.b  #1,d0
        beq     .k7
        ENNEXT  ES_POST                         ; etap 8: 480 ticki po ostatniej premii, koniec handle_final_score_screen (00:1859)
.r:     rts
.k0:    move.b  #1,end_ss(a5)                   ; 180 ticki z naglowkiem CHAOS EMERALD
        rts
.k1:    tst.b   g_chaos_emeralds_collected(a5)  ; @each_chaos_emerald 00:17BF: po 60 ticki sprawdz szmaragdy
        beq.s   .k1x
        subq.b  #1,g_chaos_emeralds_collected(a5)
        moveq   #2,d1                           ; C:D:E = 02:00:00 = 20 000 pkt
        moveq   #0,d2
        bsr     add_points
        SFX     $02
        rts                                     ; etap 1 trwa (kolejny szmaragd)
.k1x:   move.b  #2,end_ss(a5)                   ; @no_more_chaos_emeralds
        rts
.k2:    move.b  #1,tmp_08(a5)                   ; po 180 ticki: naglowek SONIC LEFT (00:17E3-00:17EB)
        move.b  #2,rs_end_stage(a5)
        move.b  #3,end_ss(a5)
        rts
.k3:    move.b  #4,end_ss(a5)
        rts
.k4:    tst.b   g_lives(a5)                     ; @each_life 00:17F4
        beq.s   .k4x
        subq.b  #1,g_lives(a5)
        moveq   #0,d1                           ; C:D:E = 00:50:00 = 5000 pkt
        move.w  #$5000,d2
        bsr     add_points
        SFX     $02
        rts
.k4x:   move.b  #5,end_ss(a5)                   ; @no_more_lives
        rts
.k5:    move.b  #2,tmp_08(a5)                   ; naglowek SPECIAL BONUS i usuniecie "X" (00:181A-00:1826)
        move.b  #3,rs_end_stage(a5)
        move.b  #6,end_ss(a5)
        rts
.k6:    move.b  #7,end_ss(a5)
        rts
.k7:    move.b  g_ending_special_bonus_BCD_big_endian(a5),d0     ; @each_special_bonus_10000_points 00:182F
        beq.s   .k7x
        moveq   #1,d1
        CLRX
        sbcd    d1,d0                           ; dec + korekta dziesietna (00:183B-00:1846)
        move.b  d0,g_ending_special_bonus_BCD_big_endian(a5)
        moveq   #1,d1                           ; C:D:E = 01:00:00 = 10 000 pkt
        moveq   #0,d2
        bsr     add_points
        SFX     $02
        rts
.k7x:   move.b  #8,end_ss(a5)
        rts

en_lens:                                        ; oczekiwanie etapu (ticki): 00:17B9 $B4, 00:17BF $3C, 00:17DD $B4, 00:17EE $B4, 00:17F4 $1E, 00:1812 $B4, 00:1829 $B4,
        dc.w    180,60,180,180,30,180,180,30,480  ; 00:182F $1E, 00:1859 $1E0

; ---------------------------------------------------------------------
; en_score_draw - drawables wyniku koncowego (draw_final_bonus_value_for_BC_frames 00:1860): wynik (4 B) w ($90,$80); wg tmp_08:
;   0: szmaragdy (1 B) w ($90,$60) i "20000" (ROM, 3 B) w ($A0,$60); 1: zycia (2 cyfry, $38 $9F) i "5000" (ROM) w ($A0,$60);
;   2: premia specjalna (3 B) w ($A0,$60). Zera wiodace puste, ostatnia cyfra zawsze (td_bcd).
;   Wejscie : a4, a5; Wyjscie : rs_main; Niszczy : d0-d6/a0-a1; flagi
; ---------------------------------------------------------------------
en_score_draw:
        clr.b   rs_n_main(a5)
        lea     g_score_BCD(a5),a0
        moveq   #4,d3
        move.w  #$90,d1
        move.w  #$80,d2
        bsr     td_bcd
        move.b  tmp_08(a5),d0
        bne.s   .n0
        lea     g_chaos_emeralds_collected(a5),a0
        moveq   #1,d3
        move.w  #$90,d1
        move.w  #$60,d2
        bsr     td_bcd
        lea     ROM_EN_20000(a4),a0
        bra.s   .three
.n0:    subq.b  #1,d0
        bne.s   .n1
        bsr     td_lives                        ; draw_tally_screen_lives 00:18C8
        lea     ROM_EN_5000(a4),a0
        bra.s   .three
.n1:    lea     g_ending_special_bonus_BCD_big_endian(a5),a0
.three: moveq   #3,d3
        move.w  #$A0,d1
        move.w  #$60,d2
        bra     td_bcd

; --- ES_POST: 240 ticki (00:269C) ---
en_post:
        cmpi.w  #240,d0
        bne.s   .r
        ENNEXT  ES_FADE
.r:     rts

; --- ES_FADE: fade_screen_to_black, 41 ticki (00:26A2): kroki palety w tickach 2, 12, 22, 32 (jak fl_fade w flow.s) ---
en_fade:
        cmpi.w  #FLOW_FADE_TICKS,d0
        beq.s   .end
        subq.w  #2,d0
        bmi.s   .r
        beq.s   .step
        cmpi.w  #10,d0
        beq.s   .step
        cmpi.w  #20,d0
        beq.s   .step
        cmpi.w  #30,d0
        bne.s   .r
.step:  lea     rs_palette(a5),a0               ; palette_fade_to_black 00:0A90: kazda skladowa 2-bitowa - 1 (min 0)
        moveq   #31,d1
.l:     move.b  (a0),d0
        move.b  d0,d2
        lsr.b   #1,d2                           ; rrca
        or.b    d0,d2                           ; or (hl)
        andi.b  #$15,d2                         ; skladowa != 0 -> 1
        sub.b   d2,d0
        move.b  d0,(a0)+
        dbf     d1,.l
        ori.w   #RSF_PALETTE,rs_flags(a5)
.r:     rts
.end:   ENNEXT  ES_WAIT
        rts

; --- ES_WAIT: 120 ticki czerni (00:26A5) ---
en_wait:
        cmpi.w  #120,d0
        bne.s   .r
        ENNEXT  ES_K3
.r:     rts

; --- ES_K3: ladowanie napisow (00:26AB-00:26FF): EN_K3 / EN_K3G ticki; ostatni tick = pierwsza klatka petli sprite'ow napisow (bc = 1) ---
en_k3:
        move.w  #EN_K3,d1
        tst.b   end_good(a5)
        beq.s   .n
        move.w  #EN_K3G,d1                      ; po dobrym zakonczeniu o 1 IRQ dluzej
.n:     cmp.w   d1,d0
        bne.s   .r
        move.b  #RSCR_CREDITS,rs_screen(a5)
        clr.b   rs_end_stage(a5)
        lea     end_spr(a5),a3                  ; g_credits_sprites 00:26DA-00:26FB: 4 x [adres wpisu animacji, licznik 0]
        lea     en_spr_tab(pc),a0
        moveq   #4-1,d7
.i:     move.w  (a0)+,d1
        move.w  d1,d2
        lsr.w   #8,d2
        move.b  d2,(a3)+
        move.b  d1,(a3)+
        clr.b   (a3)+
        clr.b   (a3)+
        dbf     d7,.i
        bsr     en_credspr                      ; wait_BC_frames_while_updating_credits_sprites bc = 1
        ENNEXT  ES_CFADE
.r:     rts

en_spr_tab:                                     ; credits_sprite_00..03 (00:2848, 00:2857, 00:2869, 00:2872)
        dc.w    $2848,$2857,$2869,$2872

; --- ES_CFADE: palette_fade_in_banks_01_02 z czerni do PAL3_credits, 50 ticki; sprite'y bez animacji; na koncu muzyka $0E i start skryptu ---
en_cfade:
        moveq   #1,d3
        lea     ROM_EN_PALC(a4),a1
        bsr     en_fade50
        cmpi.w  #FLOW_FADEUP_TICKS,flow_cnt(a5)
        bne.s   .r
        MUSIC   $0E                             ; 00:2708
        move.w  #ROM_EN_SCRIPT,d1               ; run_credits_text_sequence 00:2795: ldi, ldi = poczatkowa pozycja (kolumna, wiersz)
        move.b  (a4,d1.w),end_cx(a5)
        move.b  1(a4,d1.w),end_cy(a5)
        addq.w  #2,d1
        move.w  d1,end_cptr(a5)
        ENNEXT  ES_CRED
        bsr     en_fetch
.r:     rts

; --- ES_CRED: tick skryptu napisow: sprite'y napisow (kazdy tick), oczekiwanie; po jego koncu druk znaku / przewiniecie / nastepny rozkaz ---
en_cred:
        bsr     en_credspr
        subq.w  #1,end_cwait(a5)
        bne.s   .r
        move.b  end_ckind(a5),d0
        beq.s   .char
        subq.b  #1,d0
        beq.s   .next                           ; $FD: koniec oczekiwania
        addq.b  #1,rs_end_scroll_seq(a5)        ; $FC: jeden krok przewiniecia (00:27DB-00:281C)
        subq.b  #1,end_cscr(a5)
        beq.s   .next
        move.w  #12,end_cwait(a5)               ; djnz @each_scroll_step: kolejny krok po 12 tickach
.r:     rts
.char:  move.b  end_cx(a5),rs_end_txt_x(a5)     ; print_positioned_FF_string 00:27C7: kafel w komorce (x, y); potem x + 1
        move.b  end_cy(a5),rs_end_txt_y(a5)
        move.b  end_cch(a5),rs_end_txt_ch(a5)
        addq.b  #1,rs_end_txt_seq(a5)
        addq.b  #1,end_cx(a5)
.next:  bra     en_fetch

; ---------------------------------------------------------------------
; en_fetch - czyta rozkazy skryptu napisow do pierwszego, ktory czeka (@read_next_cmd 00:27A0)
;   Wejscie : a4, a5, end_cptr; Wyjscie : end_cwait/end_ckind/end_cch/end_cscr/end_cx/end_cy, end_cptr; koniec skryptu ($FF): ES_HOLD
;   Rozkazy: $FF koniec; $FE nowa pozycja (kolumna, wiersz); $FD n.w czekaj n ticki; $FC n przewin n razy (12 ticki na krok); inny bajt = znak (8 ticki, potem druk)
;   Niszczy : d0-d1; flagi
;   Oryginal: run_credits_text_sequence 00:2795-00:27D0 (nowy kod: inc a x4, sub 4)
; ---------------------------------------------------------------------
en_fetch:
        moveq   #0,d1
        move.w  end_cptr(a5),d1
.rd:    moveq   #0,d0
        move.b  (a4,d1.w),d0
        addq.w  #1,d1
        cmpi.b  #$FF,d0
        beq.s   .end
        cmpi.b  #$FE,d0
        beq.s   .pos
        cmpi.b  #$FD,d0
        beq.s   .wait
        cmpi.b  #$FC,d0
        beq.s   .scr
        move.b  d0,end_cch(a5)                  ; znak: wait 8 ticki, potem druk
        clr.b   end_ckind(a5)
        move.w  #8,end_cwait(a5)
        bra.s   .out
.pos:   move.b  (a4,d1.w),end_cx(a5)
        move.b  1(a4,d1.w),end_cy(a5)
        addq.w  #2,d1
        bra.s   .rd
.wait:  moveq   #0,d0
        move.b  1(a4,d1.w),d0
        lsl.w   #8,d0
        move.b  (a4,d1.w),d0                    ; n (LE)
        addq.w  #2,d1
        move.w  d0,end_cwait(a5)
        move.b  #1,end_ckind(a5)
        bra.s   .out
.scr:   move.b  (a4,d1.w),end_cscr(a5)
        addq.w  #1,d1
        move.b  #2,end_ckind(a5)
        move.w  #12,end_cwait(a5)
.out:   move.w  d1,end_cptr(a5)
        rts
.end:   move.w  d1,end_cptr(a5)
        ENNEXT  ES_HOLD                         ; 00:2715: koniec napisow, sprite'y i muzyka zostaja
        rts

; ---------------------------------------------------------------------
; en_hold - po napisach: oryginal wisi na stale (00:2715); decyzja D4: po puszczeniu i ponownym wcisnieciu przycisku powrot do tytulu
;   Wejscie : a5, g_inputs_player_1 (b5 = 0: przycisk); Wyjscie : end_rel = 1 po puszczeniu; przy wcisnieciu po puszczeniu: muzyka stop,
;             ST_TITLE i flow_phase = FP_PLAY (FLOW_TITLE) albo wygaszanie i nowa gra (FA_NEWGAME, bez tytulu)
;   Niszczy : d0; flagi
; ---------------------------------------------------------------------
en_hold:
        btst    #5,g_inputs_player_1(a5)
        bne.s   .up
        tst.b   end_rel(a5)
        beq.s   .r                              ; przycisk jeszcze trzymany od napisow
        MSTOP
        ifd     FLOW_TITLE
        clr.b   flow_phase(a5)
        move.w  #ST_TITLE,core_status(a5)
        rts
        else
        moveq   #FA_NEWGAME,d0
        jmp     flow_start              ; ending.s lezy na koncu obrazu: bra.w poza +-32 KiB
        endc
.up:    move.b  #1,end_rel(a5)
.r:     rts

; ---------------------------------------------------------------------
; en_fade50 - kroki palety jak palette_fade_up 00:0B60 / fade_screen_down_to_palette 00:0AAE / palette_fade_in_banks_01_02 00:0B50:
;   sygnal palety, 1 + 9 IRQ, potem 4 x (krok + 10 IRQ): krok widoczny w tickach 11, 21, 31, 41 (jak fl_fadeup w flow.s); razem 50 ticki
;   Wejscie : d0.w = numer ticku, d3.b = tryb (0 w gore do bieli, 1 w gore do palety a1, 2 w dol do palety a1), a1 = paleta docelowa (32 B)
;   Wyjscie : w tickach krokow rs_palette zmieniona, RSF_PALETTE; Niszczy : d0-d5/a0-a1; flagi
;   Krok (kazda skladowa 2-bitowa): m = ((x ^ t) | ((x ^ t) >> 1)) & $15; x += m (w gore) albo x -= m (w dol) - ruch o 1 skladowa tam, gdzie rozna od celu
; ---------------------------------------------------------------------
en_fade50:
        cmpi.w  #11,d0
        beq.s   en_palstep
        cmpi.w  #21,d0
        beq.s   en_palstep
        cmpi.w  #31,d0
        beq.s   en_palstep
        cmpi.w  #41,d0
        beq.s   en_palstep
        rts
en_palstep:
        lea     rs_palette(a5),a0
        moveq   #31,d1
.l:     move.b  (a0),d0                         ; x
        tst.b   d3
        bne.s   .tg
        moveq   #$7F,d2                         ; cel bialy LUT_02047_all7F
        bra.s   .t
.tg:    move.b  (a1)+,d2                        ; cel t
.t:     eor.b   d0,d2                           ; d = x ^ t
        move.b  d2,d4
        lsr.b   #1,d4
        or.b    d4,d2
        andi.b  #$15,d2                         ; m
        cmpi.b  #2,d3
        beq.s   .dn
        add.b   d2,d0
        bra.s   .st
.dn:    sub.b   d2,d0
.st:    move.b  d0,(a0)+
        dbf     d1,.l
        ori.w   #RSF_PALETTE,rs_flags(a5)
        rts

; ---------------------------------------------------------------------
; en_put - dopisuje drawable do rs_main
;   Wejscie : d0.w = (kind << 8) | art, d4.w = id, d1.w = x, d2.w = y, a5; Wyjscie : rs_n_main + 1 (pelna lista: obj_dl_over + 1)
;   Niszczy : d5/a1; flagi (d0-d4 zachowane)
; ---------------------------------------------------------------------
en_put:
        moveq   #0,d5
        move.b  rs_n_main(a5),d5
        cmpi.b  #rs_main_N/8,d5
        bcc.s   .full
        lsl.w   #3,d5
        lea     rs_main(a5),a1
        adda.w  d5,a1
        move.w  d0,(a1)+
        move.w  d4,(a1)+
        move.w  d1,(a1)+
        move.w  d2,(a1)
        addq.b  #1,rs_n_main(a5)
        rts
.full:  addq.b  #1,obj_dl_over(a5)
        rts

; ---------------------------------------------------------------------
; en_emerald - szmaragd FFstr $5C $5E (draw_sprite_text 00:35CC): dwa sprite'y 8 x 16, kafle $5C w (x, y) i $5E w (x + 8, y), kind 2 art 2 (ikona)
;   Wejscie : d1.w = x (0-255), d2.w = y, a5; Wyjscie : 2 drawables; Niszczy : d0/d4-d5/a1, d1 (x + 8, bajtowo); flagi
; ---------------------------------------------------------------------
en_emerald:
        move.w  #$0202,d0
        move.w  #$5C,d4
        bsr     en_put
        addq.b  #8,d1                           ; add a,$08 / ld c,a: zawijanie 8 bitow
        move.w  #$5E,d4
        bra     en_put

; ---------------------------------------------------------------------
; en_credspr - krok i rysowanie 4 sprite'ow napisow (4 x draw_credits_sprite 00:275A) po wait_until_irq_ticked
;   Wejscie : a4, a5; Wyjscie : rs_main = do 4 drawables kind 1 (id = adres SMS ciagu kafli mapy, x, y z 2 pierwszych bajtow mapy);
;             mapa o pierwszym kaflu $FF (cs00_blank) nic nie rysuje. Niszczy : d0-d5/d7/a0-a1/a3; flagi
; ---------------------------------------------------------------------
en_credspr:
        clr.b   rs_n_main(a5)
        lea     end_spr(a5),a3
        moveq   #4-1,d7
.each:  bsr     en_one_spr
        dbf     d7,.each
        rts

; en_one_spr - jeden sprite napisow; rekord a3 (4 B: adres wpisu BE, licznik, wypelnienie); a3 += 4
;   Wpis animacji (SMS): czas klatki, adres mapy (LE); czas $FF = skok pod adres z nastepnych 2 B (petla animacji).
;   Algorytm 00:275A: licznik + 1; czas >= licznik -> klatka; inaczej licznik = 0, wpis + 3 (nowa klatka bez ponownego zwiekszenia
;   licznika - 1. tick nowej klatki ma licznik 0), a przy $FF skok i ponowny przebieg od poczatku (licznik 1).
en_one_spr:
.again: moveq   #0,d1
        move.b  (a3),d1
        lsl.w   #8,d1
        move.b  1(a3),d1                        ; d1 = adres SMS wpisu
        lea     (a4,d1.w),a0
        addq.b  #1,2(a3)                        ; inc (hl)
        move.b  (a0),d3                         ; czas
        cmp.b   2(a3),d3                        ; czas - licznik: C = czas < licznik
        bcc.s   .found
        clr.b   2(a3)
        addq.w  #3,d1                           ; inc de x3
        lea     3(a0),a0
        move.w  d1,d2
        lsr.w   #8,d2
        move.b  d2,(a3)
        move.b  d1,1(a3)
        cmpi.b  #$FF,(a0)
        bne.s   .found
        moveq   #0,d1                           ; $FF: nowy wpis z adresu LE
        move.b  2(a0),d1
        lsl.w   #8,d1
        move.b  1(a0),d1
        move.w  d1,d2
        lsr.w   #8,d2
        move.b  d2,(a3)
        move.b  d1,1(a3)
        bra.s   .again
.found: moveq   #0,d4
        move.b  2(a0),d4
        lsl.w   #8,d4
        move.b  1(a0),d4                        ; adres SMS mapy (x, y, ciag kafli)
        lea     (a4,d4.w),a0
        addq.l  #4,a3                           ; nastepny rekord (a3 uzywane dalej tylko przez wolajacego)
        cmpi.b  #$FF,2(a0)
        beq.s   .r                              ; pierwszy kafel $FF: draw_sprite_string konczy od razu
        moveq   #0,d1
        move.b  (a0),d1                         ; x
        moveq   #0,d2
        move.b  1(a0),d2                        ; y
        addq.w  #2,d4                           ; id = adres ciagu kafli
        move.w  #$0100,d0                       ; kind 1, art 0
        bsr     en_put
.r:     rts
