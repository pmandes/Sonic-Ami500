; =====================================================================
; objs_flw.s - obiekt $50 kwiaty (animacja kafli tla) - WP-R7d
;
; Przeklad objfunc_50_flower_raiser 01:7AED z dezasemblacji s1smsdisasm-gm (etykiety i adresy tylko jako odnosniki).
; Kwiat NIE jest rysowany sprite'em: co tick zapisuje lata kafli (2 x 2) w zmiennych g_screen_tile_replace_*;
; IRQ nastepnego ticku publikuje je w render_state (rings_publish_patch: rs_patch_*, kind 2, rs_flags b4).
; Jedna lata na tick - wygrywa ostatni zapis (Sonic jest ostatni na liscie slotow; w GHZ1 kwiaty sa w slotach 1..).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    obj_50_flower

FLW_TILES       equ     $7B5D                   ; UNK_07B5D 01:7B5D: 5 czworek kafli, 8 B (kafel, atrybut) x 4
FLW_SEQ         equ     $7B85                   ; UNK_07B85 01:7B85: 4 wpisy po 4 B (kafle dla tick parzysty/nieparzysty, czas, 0)

        section code,code

; ---------------------------------------------------------------------
; obj_50_flower - kwiat: zgloszenie lat kafli tla z animacja
;   Wejscie : a2 = IX, a5, a4 (kontrakt R6)
;   Wyjscie : flagi b5 = 1; przy pierwszym wywolaniu OB_P17 = $32 (licznik klatki), OB_P18 = 0 (klatka), flagi b0 = 1.
;             g_screen_tile_replace_x = x (piksele), _y = y + 16 w ticku nieparzystym, _data_ptr = FLW_TILES + 8 * kafle
;             wpisu (OB_P18 * 4 + bit 0 ticku z FLW_SEQ). W tickach parzystych: --OB_P17; 0 -> OB_P17 = czas wpisu
;             (bajt +2), OB_P18 + 1 modulo 4
;   Niszczy : d0-d2/a0, flagi
;   Oryginal: objfunc_50_flower_raiser 01:7AED-01:7B5C
; Algorytm: kafle gornej i dolnej polowy kwiatu zglaszane naprzemiennie w kolejnych tickach (x, y / x, y + 16).
; ---------------------------------------------------------------------
obj_50_flower:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        btst    #0,OB_FLAGS(a2)
        bne.s   .init                           ; juz zainicjowany
        move.b  #$32,OB_P17(a2)
        clr.b   OB_P18(a2)
        bset    #0,OB_FLAGS(a2)
.init:  move.w  OB_X(a2),g_screen_tile_replace_x(a5)
        move.w  OB_Y(a2),d0
        moveq   #0,d1                           ; BC = 0 (tick parzysty)
        btst    #0,g_global_tick_counter_lo(a5) ; rrca: C = bit 0 licznika
        beq.s   .even
        add.w   #$10,d0                         ; tick nieparzysty: y + 16, BC = 1
        moveq   #1,d1
.even:  move.w  d0,g_screen_tile_replace_y(a5)
        moveq   #0,d2
        move.b  OB_P18(a2),d2
        lsl.w   #2,d2                           ; 4 B na wpis
        lea     FLW_SEQ(a4),a0
        adda.w  d2,a0                           ; a0 = wpis klatki
        moveq   #0,d0
        move.b  (a0,d1.w),d0                    ; numer czworki kafli
        lsl.w   #3,d0                           ; * 8 B
        add.w   #FLW_TILES,d0
        move.w  d0,g_screen_tile_replace_data_ptr(a5)
        btst    #0,g_global_tick_counter_lo(a5)
        bne.s   .ret                            ; ret c: w tickach nieparzystych bez animacji
        subq.b  #1,OB_P17(a2)
        bne.s   .ret                            ; ret nz
        move.b  2(a0),OB_P17(a2)                ; czas nastepnej klatki
        addq.b  #1,OB_P18(a2)
        cmp.b   #4,OB_P18(a2)
        bcs.s   .ret                            ; ret c
        clr.b   OB_P18(a2)                      ; zawiniecie po 4 klatkach
.ret:   rts
