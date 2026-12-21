; =====================================================================
; sky.s - SKY: blyskawice (SKY1) i kolysanie kamery Y (SKY2) - E7
;
; Etykiety wolane z step.s (sky_lightning) i camera.s (cam_oscillate); obie zachowuja a2/a4/a5, niszcza d0-d3/a0.
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA prediet.asm; tylko odnosniki):
;   handle_SKY1_lightning_timer 00:1F49 (+ LUT 00:1F9D), smoothly_adjust_y_oscillation_offset 00:3164.
; KONTRAKT RENDERERA: blyskawice nie zmieniaja palety same, tylko ustawiaja zmienne cyklu palety (g_palette_cycle_*) - wlasciwa
;   zmiane kolorow robi palette_cycle (palette.s: palette_signal, rs_palette + RSF_PALETTE po nastepnym IRQ) co g_palette_cycle_tick_period
;   tickow. Kolory zestawow 1A/1B/1C (01:645E/649E/64DE, po 4 x 16 B; pierwszy bajt LUT = szybkosc 2, drugi = liczba krokow 4)
;   czyta palette_cycle z obrazu ROM (renderer nie musi nic dokladac poza zwyklym rs_palette).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"

        xdef    sky_lightning
        xdef    cam_oscillate
        xref    snd_event                       ; snd.s (makro SFX)

LIGHT_1A        equ     $1F9D                   ; 00:1F9D LUT_SKY1_lightning_1A: szybkosc, liczba krokow, wskaznik (slowo LE)
LIGHT_1B        equ     $1FA1                   ; 00:1FA1 LUT_SKY1_lightning_1B
LIGHT_1C        equ     $1FA5                   ; 00:1FA5 LUT_SKY1_lightning_1C

        section code,code

; ---------------------------------------------------------------------
; sky_lightning - licznik blyskawic SKY1 (co drugi tick, gdy iy_07 b1) i wybor zestawu palet cyklu
;   Wejscie : a5, a4
;   Wyjscie : g_lightning_timer: licznik + 1 (po przekroczeniu $AA: 0 + 1). Wybor zestawu = kopia bajtow LUT do zmiennych cyklu:
;             g_palette_cycle_tick_remain = tick_period = LUT+0 (2), index = 0, length = LUT+1 (4), baseptr = slowo LE z LUT+2.
;             licznik > $AA albo = 0 -> zestaw 1A (przy > $AA licznik = 0); = $64 -> 1B; = $82 -> 1C + SFX $13 (grzmot).
;             Inne wartosci: bez zmiany palety.
;   Niszczy : d0/d2/a0, flagi
;   Oryginal: handle_SKY1_lightning_timer 00:1F49-00:1F9C (LUT 00:1F9D-00:1FA8)
; Algorytm: DE = licznik; HL = $AA - DE: z pozyczka (DE > $AA) -> 1A, DE = 0. Potem DE = $82 -> 1C + dzwiek; DE = $64 -> 1B;
;   DE = 0 -> 1A; inaczej bez zmiany palety. Na koniec DE + 1 (cykl 171 wywolan = 342 ticki, bo wolane co drugi tick).
; ---------------------------------------------------------------------
sky_lightning:
        move.w  g_lightning_timer(a5),d2        ; de = licznik (u16 natywne)
        cmp.w   #$00AA,d2
        bhi.s   .reset                          ; hl = $AA - de: pozyczka (de > $AA) -> zestaw 1A i de = 0
        lea     LIGHT_1C(a4),a0                 ; bc = 1C
        cmp.w   #$0082,d2
        beq.s   .thunder
        lea     LIGHT_1B(a4),a0                 ; bc = 1B
        cmp.w   #$0064,d2
        beq.s   .select
        lea     LIGHT_1A(a4),a0                 ; bc = 1A
        tst.w   d2
        beq.s   .select
        bra.s   .skip                           ; @skip_palette_change
.reset: moveq   #0,d2                           ; e = d = 0
        lea     LIGHT_1A(a4),a0
        bra.s   .select
.thunder:
        SFX     $13                             ; push bc / rst $28 / pop bc: makro nie rusza a0 ani d2
.select:
        move.b  (a0)+,d0                        ; szybkosc cyklu (2)
        move.b  d0,g_palette_cycle_tick_remain(a5)
        move.b  d0,g_palette_cycle_tick_period(a5)
        clr.b   g_palette_cycle_index(a5)
        move.b  (a0)+,g_palette_cycle_length(a5)        ; liczba krokow (4)
        RDW_ROM a0,d0                           ; wskaznik zestawu (slowo LE z LUT) -> d0.w
        move.w  d0,g_palette_cycle_baseptr(a5)  ; natywnie u16 BE
.skip:  addq.w  #1,d2                           ; inc de
        move.w  d2,g_lightning_timer(a5)
        rts

; ---------------------------------------------------------------------
; cam_oscillate - plynna zmiana "linii bazowej" kolysania kamery Y (SKY2, iy_05 b6) i dodanie jej do scroll_y i g_y_oscillate
;   Wejscie : a5 (wolane z camera.s przy iy_05 b6); d7 zachowane
;   Wyjscie : g_y_oscillate_baseline_current = suma baseline_current + baseline_target, gdy modul jej BAJTU WYZSZEGO < 2, inaczej
;             +-$0200 (ograniczenie wg znaku); g_level_scroll_y (24 bity: piksele.w + sub.b) += baseline_current (16 bit ze znakiem,
;             jednostka 1/256 px); g_y_oscillate (24 bity) += to samo. Cel kolysania (baseline_target) wg g_y_oscillate_pix (slowo ze
;             znakiem): < -$20 -> +2; >= -$20 (ujemne) albo >= $20 -> -2; 0..$1F -> bez zmiany.
;   Niszczy : d0-d3, flagi
;   Oryginal: smoothly_adjust_y_oscillation_offset 00:3164-00:31CE
; Konwersje: hl = baseline_current + baseline_target; a = h; gdy a >= 0 bc = $0200, inaczej a = -a, bc = $FE00; cp 2: a < 2 (C) ->
;   hl zostaje, inaczej hl = bc. 24-bitowa pozycja = long (piksele << 8 | sub); dodanie bc rozszerzonego znakiem (e = $FF gdy bit 7 b)
;   = add.l ze znakiem rozszerzonym; zapis rozbija long z powrotem na sub (bajt) i piksele (slowo).
; ---------------------------------------------------------------------
cam_oscillate:
        move.w  g_y_oscillate_baseline_current(a5),d0
        add.w   g_y_oscillate_baseline_target(a5),d0    ; hl = suma
        move.w  #$0200,d1                       ; bc
        move.w  d0,d2
        lsr.w   #8,d2                           ; a = h
        tst.b   d2
        bpl.s   .pos                            ; and a / jp p
        neg.b   d2                              ; neg
        move.w  #$FE00,d1
.pos:   cmp.b   #$02,d2
        bcs.s   .keep                           ; |a| < 2: hl bez zmian
        move.w  d1,d0                           ; hl = bc
.keep:  move.w  d0,g_y_oscillate_baseline_current(a5)
        move.w  d0,d3
        ext.l   d3                              ; bc ze znakiem rozszerzonym do 32 bitow (e = $00 / $FF)
        moveq   #0,d0                           ; scroll_y (piksele.w, sub.b) += bc
        move.w  g_level_scroll_y_pix_lo(a5),d0
        lsl.l   #8,d0
        move.b  g_level_scroll_y_sub(a5),d0
        add.l   d3,d0
        move.b  d0,g_level_scroll_y_sub(a5)
        lsr.l   #8,d0
        move.w  d0,g_level_scroll_y_pix_lo(a5)
        moveq   #0,d0                           ; g_y_oscillate (piksele.w, sub.b) += bc
        move.w  g_y_oscillate_pix(a5),d0
        lsl.l   #8,d0
        move.b  g_y_oscillate_sub(a5),d0
        add.l   d3,d0
        move.b  d0,g_y_oscillate_sub(a5)
        lsr.l   #8,d0
        move.w  d0,g_y_oscillate_pix(a5)
        move.w  d0,d1                           ; hl = piksele kolysania (ze znakiem)
        bpl.s   .poshl                          ; bit 7,h = 0
        cmp.w   #$FFE0,d1                       ; and a / sbc hl,$FFE0: pozyczka (hl < $FFE0) -> cel = +2
        bcc.s   .poshl                          ; bez pozyczki: dalej jak dla dodatniego
        move.w  #$0002,g_y_oscillate_baseline_target(a5)
        rts
.poshl: cmp.w   #$0020,d1                       ; hl - $20: pozyczka (hl < $20) -> ret c
        bcs.s   .ret
        move.w  #$FFFE,g_y_oscillate_baseline_target(a5)
.ret:   rts
