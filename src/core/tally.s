; =====================================================================
; tally.s - ekran wyniku aktu i ekran game over (WP-R8)
; Oryginal: handle_level_score_screen 00:155E (+ score_tally_count_rings_down 00:19B4, transfer_100_bonus_to_score 00:19DF,
; draw_score_tally_screen 00:1A18, build_BCD_FFstr 00:1B13, draw_sprite_text 00:35CC), run_game_over_screen 00:1401.
; Tickowo: kazdy tick = 1 IRQ. Wynik: ladowanie 18, pokaz 120, liczenie (iteracje do wyzerowania pierscieni i premii),
; oczekiwanie do 180 albo przycisk 2 (g_inputs_player_1 b5 = 0). Game over: 15 + 120 + do 180 albo przycisk.
; Platforma: rs_screen 2 (wynik) / 3 (game over) + palety z rs_palette; tlo statyczne po stronie platformy; cyfry wyniku jako
; drawables kind 2, art 0 w rs_main: id = kafel cyfry ($80 + 2n), x i y = SUROWE wartosci tablicy sprite'ow SMS (jak
; draw_sprite_text: y bez +1), puste pozycje (zera wiodace) bez wpisu. Pola SMS jak w oryginale: tmp_00 = 0, tmp_04..07 = premia
; czasu (BCD, 4 B), tmp_08 = licznik iteracji liczenia (efekt $02 co 4.), wynik, pierscienie.
; E2: ekran wyniku etapu specjalnego (g_level >= $1C: rs_screen 4, liczniki etapow, mnoznik zamiast 100 pkt za pierscien, kontynuacje zamiast
;   premii czasu), wejscie w etap specjalny prosto z ekranu wyniku (bez wygaszania: rozjasnianie do bieli w flow.s) i ekran kontynuacji
;   po game over (rs_screen 5, odliczanie 9..0). Poza zakresem: ekran koncowy (poziom $13, E8).
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "core/flow.i"
        include "gen/state.i"

        xdef    tally_enter
        xdef    tally_tick
        xdef    go_enter
        xdef    go_tick
        xdef    td_bcd                  ; ending.s (E8)
        xdef    td_lives
        xdef    td_emit
        xref    snd_event
        xref    flow_disable_waterline
        xref    flow_start
        ifd     FLOW_ACTS
        xref    flow_next_act
        endc
        xref    palette_signal
        xref    add_points

        section code,code

; ---------------------------------------------------------------------
; tally_enter - po wygaszeniu przy FA_TALLY: stop muzyki, woda, ekran wyniku (faza ladowania)
;   Wejscie : a5; Wyjscie : flow_phase = FP_TALLY, flow_sub = FS_LOAD, flow_cnt = 0, obraz wylaczony; Niszczy : d0; flagi
;   Oryginal: update_signpost_timer@go_to_next_level 00:1FC7-00:1FE0 (res 5 iy_00, rst $20, woda, clear_sprite_table)
; ---------------------------------------------------------------------
tally_enter:
        bclr    #5,iy_00(a5)
        MSTOP
        btst    #7,iy_06(a5)
        beq.s   .nw
        bsr     flow_disable_waterline
.nw:    move.b  #FP_TALLY,flow_phase(a5)
        clr.b   flow_sub(a5)
        clr.w   flow_cnt(a5)
        bclr    #RSF_ON_BIT,rs_flags+1(a5)               ; obraz wylaczony na czas ladowania (00:1566)
        rts

; ---------------------------------------------------------------------
; tally_tick - jeden tick ekranu wyniku
;   Wejscie : a5, a4; Wyjscie : core_status = ST_TALLY; po koncu wygaszanie (FA_NEXTACT); Niszczy : d0-d6/a0-a1; flagi
; ---------------------------------------------------------------------
tally_tick:
        move.w  #ST_TALLY,core_status(a5)
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        move.b  flow_sub(a5),d1
        beq     .load
        subq.b  #1,d1
        beq     .show
        subq.b  #1,d1
        beq     .count
; --- FS_END: 180 tickow albo przycisk (00:16C4) ---
        bsr     tally_draw
        btst    #5,g_inputs_player_1(a5)
        beq.s   .finish
        cmpi.w  #TALLY_END_TICKS,flow_cnt(a5)
        bne.s   .r
.finish:
        ifd     FLOW_ACTS
        cmpi.b  #$1A,g_level(a5)
        bcc.s   .std                            ; g_level >= $1A: poziom pomocniczy albo etap specjalny (wyjscie jak dotad)
        btst    #0,iy_07(a5)
        beq.s   .std
        move.b  #FA_NEXTACT,flow_after(a5)      ; 00:1FED: iy_07 b0 -> palette_fade_up BEZ wygaszania do czerni (rozjasnianie do bieli
        bra     flow_next_act                   ; z ekranu wyniku), g_level = g_next_bonus_level++, nested load_and_run_level
.std:
        endc
        moveq   #FA_NEXTACT,d0
        bra     flow_start
.r:     rts

; --- FS_LOAD: po 18 tickow: premia czasu, paleta, ekran wyniku ---
.load:  move.w  #TALLY_LOAD_TICKS,d2
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .ld1
        subq.w  #1,d2                           ; etap specjalny: krotsza mapa ekranu wyniku = 1 IRQ mniej (pomiar sp1E-pal)
.ld1:   cmp.w   d2,d0
        bne.s   .r
        clr.b   tmp_00(a5)                      ; 00:15AD
        clr.b   g_vdp_scroll_x(a5)              ; 00:15FE
        clr.b   g_vdp_scroll_y(a5)
        move.b  #RSCR_TALLY,rs_screen(a5)
        moveq   #3,d0
        move.w  #ROM_PAL_TALLY,d1
        bsr     palette_signal                  ; 00:1604-00:1609 (zaladuje nastepny IRQ)
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .normal
        move.b  #RSCR_TALLY_SS,rs_screen(a5)    ; 00:159C-00:15A9: ARTMAP_05_61E9 zamiast _612E (bez numeru aktu)
.normal:
        bsr     tally_counters                  ; 00:160C-00:1630: liczniki etapow specjalnych, anulowanie premii, kontynuacja
        bsr     tally_pick_bonus
        bset    #1,iy_00(a5)                    ; 00:1672
        move.b  #FS_SHOW,flow_sub(a5)
        clr.w   flow_cnt(a5)
        rts

; --- FS_SHOW: 120 tickow pokazu (obraz wlaczony od pierwszego) ---
.show:  bsr     tally_draw
        cmpi.w  #1,flow_cnt(a5)
        bne.s   .s2
        bset    #RSF_ON_BIT,rs_flags+1(a5)               ; 00:167C: or $40 do rejestru VDP 1
.s2:    cmpi.w  #TALLY_SHOW_TICKS,flow_cnt(a5)
        bne.s   .r
        move.b  #FS_COUNT,flow_sub(a5)
        clr.w   flow_cnt(a5)
        rts

; --- FS_COUNT: rysowanie, potem pierscien -1 = +100 pkt i premia -100 = +100 pkt (00:168E) ---
.count: bsr     tally_draw
        bsr     tally_count
        addq.b  #1,tmp_08(a5)                   ; 00:16A3
        move.b  tmp_08(a5),d0
        andi.b  #3,d0
        bne.s   .nosnd
        SFX     2
.nosnd: move.b  g_rings_BCD(a5),d0              ; 00:16B1: pierscienie lub premia != 0 -> dalej
        or.b    tmp_04(a5),d0
        or.b    tmp_05(a5),d0
        or.b    tmp_06(a5),d0
        or.b    tmp_07(a5),d0
        bne     .r
        move.b  #FS_END,flow_sub(a5)
        clr.w   flow_cnt(a5)
        rts

; ---------------------------------------------------------------------
; tally_counters - liczniki i flagi przy wejsciu na ekran wyniku
;   Wejscie : a5; Wyjscie : poziom >= $1C: g_special_stages_attempted + 1, a przy iy_09 b2 = 0 (etap ukonczony: nie koniec czasu) takze
;             g_special_stages_completed + 1 i mnoznik premii za pierscien (g_special_stage_ring_bonus_mult_hi) + 1.
;             Wszystkie poziomy: iy_09 b2 (koniec czasu) -> pierscienie = 0, iy_09 b3 i b2 = 0 (cancel_bonuses_for_score_tally);
;             potem iy_09 b3 (monitor kontynuacji zebrany) -> g_continues + 1, iy_09 b3 = 0
;   Niszczy : flagi
;   Oryginal: handle_level_score_screen 00:160C-00:1630, cancel_bonuses_for_score_tally 00:1719, special_stage_continue_was_collected_by_end 00:1726
; ---------------------------------------------------------------------
tally_counters:
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .skip
        addq.b  #1,g_special_stages_attempted(a5)       ; inc (hl): licznik binarny
        btst    #2,iy_09(a5)
        bne.s   .skip
        addq.b  #1,g_special_stages_completed(a5)
        addq.b  #1,g_special_stage_ring_bonus_mult_hi(a5)   ; mnoznik: bajt hi BCD (setki punktow) + 1
.skip:  btst    #2,iy_09(a5)
        beq.s   .nocancel
        clr.b   g_rings_BCD(a5)                 ; cancel_bonuses_for_score_tally
        bclr    #3,iy_09(a5)
        bclr    #2,iy_09(a5)
.nocancel:
        btst    #3,iy_09(a5)
        beq.s   .r
        addq.b  #1,g_continues(a5)              ; special_stage_continue_was_collected_by_end
        bclr    #3,iy_09(a5)
.r:     rts

; ---------------------------------------------------------------------
; tally_pick_bonus - premia za czas do tmp_04..07 (BCD, 4 B)
;   Wejscie : a5, a4; Wyjscie : tmp_04..07; Niszczy : d0-d2/a0-a1; flagi
;   Oryginal: 00:1633-00:1670. Pierwsza granica (min, sek BCD), dla ktorej czas >= granicy; LUT_time_bonus_upper_bounds 00:153E,
;   LUT_time_bonus_scores 00:154E (wskazniki LE); brak -> premia zerowa 00:151E. Poziom >= $1C: premia zero (LUT_zero_time_bonus).
; ---------------------------------------------------------------------
tally_pick_bonus:
        lea     ROM_TIME_NONE(a4),a1            ; wynik domyslny: brak premii
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcc.s   .copy
        lea     ROM_TIME_BOUNDS(a4),a0
        lea     ROM_TIME_SCORES(a4),a1
        moveq   #8-1,d2
.each:  move.b  g_time_mins(a5),d0
        cmp.b   (a0),d0                         ; C = minuty < granica
        bne.s   .ne
        addq.l  #1,a0
        move.b  g_time_secs_BCD(a5),d0
        cmp.b   (a0),d0
        bcc.s   .sel                            ; nc: sekundy >= granicy
        addq.l  #1,a0
        bra.s   .next
.ne:    bcc.s   .sel                            ; minuty > granicy
        addq.l  #2,a0
.next:  addq.l  #2,a1
        dbf     d2,.each
        lea     ROM_TIME_NONE(a4),a1
        bra.s   .copy
.sel:   moveq   #0,d0
        RDW_ROM a1,d0                           ; adres SMS 4 B premii
        lea     (a4,d0.w),a1
.copy:  move.b  (a1)+,tmp_04(a5)
        move.b  (a1)+,tmp_05(a5)
        move.b  (a1)+,tmp_06(a5)
        move.b  (a1),tmp_07(a5)
        rts

; ---------------------------------------------------------------------
; tally_count - jedna iteracja liczenia: pierscienie -1 (BCD) i +100 pkt; premia -100 i +100 pkt
;   Wejscie : a5; Wyjscie : g_rings_BCD, tmp_04..07, g_score_BCD (add_points: zycie co 50 000, SFX $09); Niszczy : d0-d4/a0; flagi
;   Oryginal: score_tally_count_rings_down 00:19B4, transfer_100_bonus_to_score 00:19DF (oryginal: sbc z reczna korekta $0A/$A0 i ccf; sbcd jest rownowazne)
; ---------------------------------------------------------------------
tally_count:
        move.b  g_rings_BCD(a5),d0
        beq.s   .norings
        moveq   #1,d1
        CLRX
        sbcd    d1,d0                           ; dec + korekta dziesietna (poprawny BCD)
        move.b  d0,g_rings_BCD(a5)
        moveq   #0,d1
        move.w  #$0100,d2                       ; C:D:E = 0:01:00 = 100 pkt
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .pts
        move.b  g_special_stage_ring_bonus_mult_hi(a5),d2   ; etap specjalny: D:E = mnoznik (00:19D3-00:19DA)
        lsl.w   #8,d2
        move.b  g_special_stage_ring_bonus_mult_lo(a5),d2
.pts:   bsr     add_points
.norings:
        move.b  tmp_04(a5),d0
        or.b    tmp_05(a5),d0
        or.b    tmp_06(a5),d0
        or.b    tmp_07(a5),d0
        beq.s   .r
        lea     tmp_06(a5),a0                   ; 3 B od tmp_06 w dol, pozyczka lancuchem X (scf)
        moveq   #0,d1
        SETX
        move.b  (a0),d0
        sbcd    d1,d0
        move.b  d0,(a0)
        move.b  -(a0),d0
        sbcd    d1,d0
        move.b  d0,(a0)
        move.b  -(a0),d0
        sbcd    d1,d0
        move.b  d0,(a0)
        moveq   #0,d1
        move.w  #$0100,d2
        bsr     add_points
.r:     rts

; ---------------------------------------------------------------------
; tally_draw - drawables ekranu wyniku w rs_main (kolejnosc jak draw_score_tally_screen 00:1A18)
;   Wejscie : a5, a4; Wyjscie : rs_n_main, rs_main; Niszczy : d0-d6/a0-a1; flagi
;   wynik (4 B, x $88 y $50), pierscienie (1 B, $98 $80), premia za pierscien "0100" ($C0 $80), zycia (2 cyfry, $38 $9F),
;   premia czasu (4 B, $88 $68)
; ---------------------------------------------------------------------
tally_draw:
        clr.b   rs_n_main(a5)
        lea     g_score_BCD(a5),a0
        moveq   #4,d3
        move.w  #$88,d1
        move.w  #$50,d2
        bsr     td_bcd
        move.w  #$80,d2                         ; y wiersza pierscieni (etap specjalny: $68, 00:1A55); td_bcd zachowuje d2
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .y1
        move.w  #$68,d2
.y1:    lea     g_rings_BCD(a5),a0
        moveq   #1,d3
        move.w  #$98,d1
        bsr     td_bcd
        lea     ROM_RING_BONUS(a4),a0           ; premia za pierscien: zwykly akt "0100" ROM, etap specjalny mnoznik (2 B)
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcs.s   .b1
        lea     g_special_stage_ring_bonus_mult_hi(a5),a0
.b1:    moveq   #2,d3
        move.w  #$C0,d1                         ; (d2 = y wiersza pierscieni)
        bsr     td_bcd
        bsr     td_lives                        ; zycia (2 cyfry, $38 $9F)
        cmpi.b  #LEVEL_SPECIAL,g_level(a5)
        bcc.s   .cont
        lea     tmp_04(a5),a0
        moveq   #4,d3
        move.w  #$88,d1
        move.w  #$68,d2
        bra     td_bcd
.cont:  lea     g_continues(a5),a0              ; etap specjalny: kontynuacje zamiast premii czasu (00:1AB0: x $A8, y $80)
        moveq   #1,d3
        move.w  #$A8,d1
        move.w  #$80,d2
        bra     td_bcd

; ---------------------------------------------------------------------
; td_lives - liczba zyc jako dwa drawables (dziesiatki zawsze) w (x $38, y $9F) (calc_lives_output + draw_tally_screen_lives 00:1ACA)
;   Wejscie : a5; Wyjscie : rs_main + 2 wpisy; Niszczy : d0-d1/d3/d5-d6/a1; flagi (d2 = $9F, d1 = x ostatniej cyfry)
;   Wydzielone z tally_draw (E8): wolane tez przez ending.s (wynik koncowy, etap "SONIC LEFT")
; ---------------------------------------------------------------------
td_lives:
        moveq   #0,d3                           ; calc_lives_output: dwie cyfry (dziesiatki zawsze)
        move.b  g_lives(a5),d0
.t:     cmpi.b  #10,d0
        bcs.s   .d
        subi.b  #10,d0
        addq.b  #1,d3
        bra.s   .t
.d:     move.b  d0,d6
        move.w  #$38,d1
        move.w  #$9F,d2
        move.b  d3,d0
        bsr     td_emit
        addq.w  #8,d1
        move.b  d6,d0
        bra     td_emit

; ---------------------------------------------------------------------
; td_bcd - bajty BCD jako cyfry: zera wiodace puste, ostatnia cyfra zawsze (build_BCD_FFstr 00:1B13 + draw_sprite_text 00:35CC)
;   Wejscie : a0 = bajty (dowolna parzystosc), d3.w = liczba bajtow, d1.w = x pierwszej cyfry, d2.w = y
;   Wyjscie : drawables w rs_main; Niszczy : d0-d1/d3-d6/a0-a1; flagi
; ---------------------------------------------------------------------
td_bcd:
        moveq   #0,d4                           ; d4 = 1 po pierwszej niezerowej cyfrze
        subq.w  #1,d3
.nb:    move.b  (a0)+,d6
        move.b  d6,d0
        lsr.b   #4,d0
        bsr     td_digit
        move.b  d6,d0
        andi.b  #$0F,d0
        bsr     td_digit
        dbf     d3,.nb
        tst.b   d4
        bne.s   .r
        subq.w  #8,d1                           ; same zera: ostatnia pozycja = '0' (00:1B2B)
        moveq   #0,d0
        bra     td_emit
.r:     rts

td_digit:
        tst.b   d4
        bne.s   .em
        tst.b   d0
        bne.s   .em
        addq.w  #8,d1                           ; pozycja pusta ($FE)
        rts
.em:    moveq   #1,d4
        bsr     td_emit
        addq.w  #8,d1
        rts

; td_emit - dopisuje drawable cyfry d0.b (0-9) w (d1.w, d2.w); d1 bez zmian. Niszczy: d0/d5/a1; flagi
td_emit:
        moveq   #0,d5
        move.b  rs_n_main(a5),d5
        cmpi.b  #rs_main_N/8,d5
        bcc.s   .full
        lsl.w   #3,d5
        lea     rs_main(a5),a1
        adda.w  d5,a1
        andi.w  #$000F,d0
        add.w   d0,d0
        addi.w  #$80,d0                         ; kafel cyfry: $80 + 2n
        move.w  #$0200,(a1)+                    ; kind 2, art 0
        move.w  d0,(a1)+
        move.w  d1,(a1)+
        move.w  d2,(a1)
        addq.b  #1,rs_n_main(a5)
        rts
.full:  addq.b  #1,obj_dl_over(a5)
        rts

; ---------------------------------------------------------------------
; go_enter - po wygaszeniu przy FA_GAMEOVER: ekran game over (faza ladowania)
;   Oryginal: 00:208C-00:2096 (res 5 iy_00); muzyka smierci gra dalej
; ---------------------------------------------------------------------
go_enter:
        bclr    #5,iy_00(a5)
        move.b  #FP_GAMEOVER,flow_phase(a5)
        clr.b   flow_sub(a5)
        clr.w   flow_cnt(a5)
        bclr    #RSF_ON_BIT,rs_flags+1(a5)
        rts

; ---------------------------------------------------------------------
; go_tick - jeden tick ekranu game over: 15 ladowanie, 120 pokaz, do 180 albo przycisk 2; potem wygaszanie i nowa gra
;   Wejscie : a5, a4; Wyjscie : core_status = ST_GAMEOVER; Niszczy : d0-d1/a0; flagi
;   Oryginal: run_game_over_screen 00:1401-00:14DD (galaz kontynuacji g_continues != 0: go_cont, tylko z FLOW_ACTS)
; ---------------------------------------------------------------------
go_tick:
        move.w  #ST_GAMEOVER,core_status(a5)
        move.w  flow_cnt(a5),d0
        addq.w  #1,d0
        move.w  d0,flow_cnt(a5)
        move.b  flow_sub(a5),d1
        beq.s   .load
        ifd     FLOW_ACTS
        cmpi.b  #FS_CONT,d1
        beq     go_cont
        endc
        subq.b  #1,d1
        beq     .show
        btst    #5,g_inputs_player_1(a5)        ; 00:1461: koniec po 180 albo przycisk
        beq.s   .fin
        cmpi.w  #GO_END_TICKS,d0
        bne.s   .r
.fin:
        ifd     FLOW_TITLE
        clr.b   flow_phase(a5)                  ; run_game_over_screen 00:146D/00:1475: ret -> main@reset_game_state -> run_title_screen
        move.w  #ST_TITLE,core_status(a5)       ; (bez wygaszania; platforma pokazuje tytul)
        rts
        else
        moveq   #FA_NEWGAME,d0                  ; Etap 1 (testy bez tytulu): wygaszanie, przerwa, ladowanie, pelny reset
        bra     flow_start
        endc
.load:  cmpi.w  #GO_LOAD_TICKS,d0
        bne.s   .r
        clr.b   tmp_00(a5)                      ; 00:142F
        clr.b   g_vdp_scroll_x(a5)
        clr.b   g_vdp_scroll_y(a5)
        move.b  #RSCR_GAMEOVER,rs_screen(a5)
        moveq   #3,d0
        move.w  #ROM_PAL_GAMEOVER,d1
        bsr     palette_signal                  ; 00:143C-00:1441
        move.b  #FS_SHOW,flow_sub(a5)
        clr.w   flow_cnt(a5)
        rts
.show:  cmpi.w  #1,d0
        bne.s   .s2
        bset    #RSF_ON_BIT,rs_flags+1(a5)               ; 00:144A: obraz wlaczony
.s2:    cmpi.w  #GO_SHOW_TICKS,d0
        bne.s   .r
        ifd     FLOW_ACTS
        tst.b   g_continues(a5)
        beq.s   .nc
        bra     go_cont_enter                   ; @player_has_continues 00:1477
        endc
.nc:    move.b  #FS_END,flow_sub(a5)
        clr.w   flow_cnt(a5)
.r:     rts

        ifd     FLOW_ACTS
; ---------------------------------------------------------------------
; go_cont_enter - poczatek ekranu kontynuacji: ikona i napis CONTINUE (tlo, rysuje platforma wg rs_screen 5), odliczanie od 9
;   Wejscie : a5; Wyjscie : rs_screen = RSCR_CONTINUE, tmp_08 = 9, flow_sub = FS_CONT, flow_cnt = 0, cyfra odliczania w rs_main; Niszczy : d0-d2/a1; flagi
;   Oryginal: run_game_over_screen@player_has_continues 00:1477-00:148D (ikona LUT_continue_icon_16x16text, wiersze tekstu sprtext_game_over_continue_row_0/1)
; ---------------------------------------------------------------------
go_cont_enter:
        move.b  #RSCR_CONTINUE,rs_screen(a5)
        move.b  #9,tmp_08(a5)
        move.b  #FS_CONT,flow_sub(a5)
        clr.w   flow_cnt(a5)
        bra     go_cont_draw

; ---------------------------------------------------------------------
; go_cont_draw - cyfra odliczania jako drawable (kind 2, art 0) w (x $94, y $5E): "tmp_08" przez build_BCD_FFstr (dziesiatki puste) i draw_sprite_text
;   (c = $8C, b = $5E; pierwszy znak $FE pominiety, wiec cyfra na x = $94); tile = $80 + 2n
;   Wejscie : a5; Wyjscie : rs_n_main = 1; Niszczy : d0-d2/d5/a1; flagi
; ---------------------------------------------------------------------
go_cont_draw:
        clr.b   rs_n_main(a5)
        move.b  tmp_08(a5),d0
        move.w  #$94,d1
        move.w  #$5E,d2
        bra     td_emit

; ---------------------------------------------------------------------
; go_cont - jeden tick odliczania kontynuacji (FS_CONT): 60 IRQ na cyfre 9..0; przycisk 2 (b5 = 0) w dowolnym ticku = kontynuacja
;   Wejscie : d0.w = flow_cnt (juz zwiekszony), a5
;   Wyjscie : przycisk: g_continues - 1, punkt kontrolny g_level skasowany, zycia = 3, FA_CONTINUE (wygaszanie 41, potem akt od mapy).
;             Po 60 tickach: SFX $1A; cyfra 0 -> koniec kontynuacji (jak game over bez kontynuacji: FA_NEWGAME albo ST_TITLE),
;             inaczej tmp_08 - 1 i od nowa
;   Niszczy : d0-d2/d5/a0-a1; flagi
;   Oryginal: run_game_over_screen@each_continue_countdown_number 00:1490-00:14CA, @clear_level_checkpoint_and_continue 00:14CC-00:14DD
; ---------------------------------------------------------------------
go_cont:
        movem.w d0,-(sp)
        bsr     go_cont_draw                    ; draw_sprite_text cyfry w kazdym ticku (przed testem przycisku)
        movem.w (sp)+,d0
        btst    #5,g_inputs_player_1(a5)
        beq.s   .press                          ; bit 5 = 0: przycisk wcisniety
        cmpi.w  #CONT_DIGIT_TICKS,d0
        bne.s   .r
        SFX     $1A                             ; 00:14C0
        clr.w   flow_cnt(a5)
        tst.b   tmp_08(a5)
        beq.s   .end                            ; cyfra 0 odliczona: ret z (koniec bez kontynuacji)
        subq.b  #1,tmp_08(a5)
.r:     rts
.press: moveq   #0,d0                           ; calc_level_offset_HL_and_mask_C: bajt = g_level >> 3, maska = 1 << (g_level & 7)
        move.b  g_level(a5),d0
        move.w  d0,d1
        lsr.w   #3,d1
        andi.w  #7,d0
        lea     g_level_has_checkpoint_mask(a5),a0
        bclr    d0,(a0,d1.w)                    ; punkt kontrolny aktu skasowany
        subq.b  #1,g_continues(a5)              ; dec (hl)
        move.b  #3,g_lives(a5)                  ; 00:209C
        moveq   #FA_CONTINUE,d0
        bra     flow_start
.end:   ifd     FLOW_TITLE
        clr.b   flow_phase(a5)                  ; jak koniec ekranu game over (00:146D): tytul
        move.w  #ST_TITLE,core_status(a5)
        rts
        else
        moveq   #FA_NEWGAME,d0
        bra     flow_start
        endc
        endc
