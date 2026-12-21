; scroll.s - bufory przewijane i synchronizacja okna (WP-P3), plan-platforma.md par. 5.2-5.6
;
; Wariant (c): bufor CZYSTY (komorki z magazynu, zawsze stan najnowszy) + dwa bufory WYSWIETLANE A i B (kazdy z
; wlasnym oknem waznym, wyswietlany wymiennie, kopiuja brakujace kolumny/wiersze z czystego). Wszystkie trzy maja
; ta sama geometrie (par. 5.3): adr(C, y, p) = BUF + 2*C + (y mod 208)*180 + p*36, brak zawijania w poziomie
; ("pelzanie" wskaznika o 2 B na kolumne), torus 208 wierszy w pionie.
;
; Okno wazne bufora = kolumny [C0, C0+16], wiersze komorek [R0, R0+12] (caly torus). Synchronizacja do nowego
; okna (C0', R0') to ta sama procedura dla kazdego bufora i dla kazdej odleglosci:
;   - nowe kolumny  (nc0..nc1): w oknie docelowym, ale nie w starym; wypelniane dla WSZYSTKICH wierszy okna
;   - nowe wiersze  (nr0..nr1): wypelniane tylko dla kolumn wspolnych (ic0..ic1), bo reszte pokrylo przejscie kolumnami
;   - |dC| >= 17 lub |dR| >= 13 lub bufor niewazny: przebudowa calego okna (wszystkie kolumny nowe, 221 komorek)
; Bufor czysty: kazda komorka to osobny blit z magazynu (cells_fill_*). Bufory wyswietlane: kopia kolumn
; (n slow x 1040 wierszy plan w 2 blitach po 520) i wierszy (w slow x 80 wierszy plan) z czystego; kolejnosc
; w kolejce blitow gwarantuje, ze czysty jest gotowy przed kopia.
;
; API (a6 = CUSTOM; ABI: d2-d7/a2-a6 zachowane):
;   scroll_init                     adresy buforow, niewazne okna
;   scroll_render_frame d0 = camX, d1 = camY   (kolejkuje blity, buduje liste Coppera bufora tylnego)
; Wymaga: display.s (disp_back_sb, disp_back_list, display_build_list), cells.s, blitq.s.
; Kolejka blitow NIE jest oprozniana tutaj (robi to petla ramki: blitq_drain).

        include "render.i"

        xref    cells_blit_begin, cells_blit_end, cells_fill_column, cells_fill_row, cells_rmod13, cells_row_off
        xref    blitq_copy
        xref    pr_cache, prio_cache_reset
        ifd     A500_512
        ifnd    TEST_BUILD
        xref    disk_cache_inval
        endc
        endc
        xref    disp_back_sb, disp_back_list, display_build_list
        xdef    scroll_init, scroll_invalidate, scroll_render_frame, scroll_clean, scroll_a, scroll_b, buf_a, buf_b   ; buf_a/buf_b: hacktro (hacktro.s) uzywa ich jako pamieci Chip przed frame_init

        section code,code

; ----------------------------------------------------------------------
; scroll_init - ustawia SB_BASE trzech buforow (BUF = poczatek alokacji + 4), okna niewazne
;   Wejscie : -   Niszczy: d0/a0
; ----------------------------------------------------------------------
scroll_init:
        ifd     A500_512
        ifnd    TEST_BUILD
        jsr     disk_cache_inval        ; renderer przejmuje bufor dawnego MFM
        endc
        endc
        lea     scroll_clean,a0
        move.l  #buf_clean+4,SB_BASE(a0)
        clr.w   SB_VALID(a0)
        lea     scroll_a,a0
        move.l  #buf_a+4,SB_BASE(a0)
        clr.w   SB_VALID(a0)
        lea     scroll_b,a0
        move.l  #buf_b+4,SB_BASE(a0)
        clr.w   SB_VALID(a0)
        rts

; ----------------------------------------------------------------------
; scroll_invalidate - uniewaznia okna wszystkich trzech buforow (A, B i CZYSTEGO)
;   Wejscie : -   Wyjscie: -   Niszczy: nic
;   Algorytm: SB_VALID = 0 -> nastepny scroll_render_frame zrobi pelna przebudowe okna (par. 5.6): czysty z magazynu,
;   tylny z czystego. Bufor aktualnie wyswietlany nie jest ruszany (jego zawartosc zostaje widoczna do publikacji).
;   Wolac po zmianie ukladu/magazynu komorek (start poziomu, restart, teleport, powrot z ekranu zmieniajacego bitplany).
;   Nie wolac w trakcie scroll_render_frame (tylko z petli ramki).   Koszt: ok. 50 cykli.
; ----------------------------------------------------------------------
scroll_invalidate:
        ifd     A500_512
        ifnd    TEST_BUILD
        jsr     disk_cache_inval        ; przebudowa czystego tla nadpisze cache
        endc
        endc
        move.w  #0,scroll_clean+SB_VALID
        move.w  #0,scroll_a+SB_VALID
        move.w  #0,scroll_b+SB_VALID
        bra     prio_cache_reset        ; numery masek priorytetu liczone od nowa (uklad rdzenia mogl sie zmienic)

; ----------------------------------------------------------------------
; sb_diff - oblicza zbiory nowych kolumn/wierszy dla bufora a2 i okna docelowego (d0 = C0', d1 = R0')
;   Wejscie : a2 = SB, d0.w = C0', d1.w = R0'
;   Wyjscie : zmienne df_nc0/nc1 (nowe kolumny), df_nr0/nr1 (nowe wiersze), df_ic0/ic1 (kolumny wspolne), df_r0
;             (pusty zakres: x0 > x1). d0/d1/a2 niezmienione.   Niszczy: nic (d2-d4 zachowane)
; ----------------------------------------------------------------------
sb_diff:
        movem.l d2-d4,-(sp)
        move.w  d1,df_r0
        tst.w   SB_VALID(a2)
        beq     .full
        move.w  d0,d2
        sub.w   SB_C0(a2),d2            ; dC
        move.w  d1,d3
        sub.w   SB_R0(a2),d3            ; dR
        cmp.w   #WIN_COLS,d2
        bge     .full
        cmp.w   #-WIN_COLS,d2
        ble     .full
        cmp.w   #WIN_ROWS,d3
        bge     .full
        cmp.w   #-WIN_ROWS,d3
        ble     .full
        ; --- nowe kolumny ---
        move.w  #1,df_nc0
        move.w  #0,df_nc1               ; domyslnie pusty zakres
        move.w  SB_C0(a2),d4
        tst.w   d2
        beq.s   .nc_done
        bgt.s   .nc_r
        move.w  d0,df_nc0               ; dC < 0: [C0', c0-1]
        subq.w  #1,d4
        move.w  d4,df_nc1
        bra.s   .nc_done
.nc_r:  addi.w  #WIN_COLS,d4            ; dC > 0: [c0+17, C0'+16]
        move.w  d4,df_nc0
        move.w  d0,d4
        addi.w  #WIN_COLS-1,d4
        move.w  d4,df_nc1
.nc_done:
        ; --- nowe wiersze ---
        move.w  #1,df_nr0
        move.w  #0,df_nr1
        move.w  SB_R0(a2),d4
        tst.w   d3
        beq.s   .nr_done
        bgt.s   .nr_d
        move.w  d1,df_nr0               ; dR < 0: [R0', r0-1]
        subq.w  #1,d4
        move.w  d4,df_nr1
        bra.s   .nr_done
.nr_d:  addi.w  #WIN_ROWS,d4            ; dR > 0: [r0+13, R0'+12]
        move.w  d4,df_nr0
        move.w  d1,d4
        addi.w  #WIN_ROWS-1,d4
        move.w  d4,df_nr1
.nr_done:
        ; --- kolumny wspolne: [max(C0',c0), min(C0',c0)+16] ---
        move.w  SB_C0(a2),d4
        cmp.w   d4,d0
        bge.s   .ic_a                   ; C0' >= c0
        move.w  d4,df_ic0               ; ic0 = c0
        move.w  d0,d4
        addi.w  #WIN_COLS-1,d4
        move.w  d4,df_ic1               ; ic1 = C0'+16
        bra.s   .out
.ic_a:  move.w  d0,df_ic0               ; ic0 = C0'
        addi.w  #WIN_COLS-1,d4
        move.w  d4,df_ic1               ; ic1 = c0+16
        bra.s   .out
.full:  move.w  d0,df_nc0
        move.w  d0,d4
        addi.w  #WIN_COLS-1,d4
        move.w  d4,df_nc1
        move.w  #1,df_nr0
        move.w  #0,df_nr1
        move.w  #1,df_ic0
        move.w  #0,df_ic1
.out:   movem.l (sp)+,d2-d4
        rts

; ----------------------------------------------------------------------
; sb_prio_inval - uniewaznia wpisy pamieci podrecznej numerow masek (prio.s) dla komorek, ktore wchodza do okna bufora czystego
;   Wejscie : zmienne df_* z sb_diff dla bufora czystego   Wyjscie: -   Niszczy: nic (d0-d1/a0-a1 zachowane)
;   Algorytm: indeks wpisu = (R & 15) * 32 + (C & 31); nowe kolumny nc0..nc1: wpis kolumny w 16 wierszach (co 32 B);
;   nowe wiersze nr0..nr1: caly wiersz 32 B. Nadmiar (kolumny/wiersze poza oknem) jest nieszkodliwy: prio_note czyta tylko komorki okna.
;   Koszt   : ok. 400 cykli na nowa kolumne, ok. 130 na nowy wiersz.
; ----------------------------------------------------------------------
sb_prio_inval:
        movem.l d0-d1/a0-a1,-(sp)
        move.w  df_nc0,d0
.cl:    cmp.w   df_nc1,d0
        bgt.s   .rows
        move.w  d0,d1
        and.w   #31,d1
        lea     pr_cache,a0
        adda.w  d1,a0
        moveq   #15,d1
.cc:    move.b  #$FF,(a0)
        lea     32(a0),a0
        dbf     d1,.cc
        addq.w  #1,d0
        bra.s   .cl
.rows:  move.w  df_nr0,d0
.rl:    cmp.w   df_nr1,d0
        bgt.s   .out
        move.w  d0,d1
        and.w   #15,d1
        lsl.w   #5,d1
        lea     pr_cache,a0
        adda.w  d1,a0
        moveq   #-1,d1
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        move.l  d1,(a0)+
        addq.w  #1,d0
        bra.s   .rl
.out:   movem.l (sp)+,d0-d1/a0-a1
        rts

; ----------------------------------------------------------------------
; scroll_fill_clean - wypelnia komorkami nowe kolumny i wiersze bufora czystego (a2 = SB czystego)
;   Wejscie : a2 = SB, zmienne df_* z sb_diff, a6 = CUSTOM   Niszczy: d0-d1/a0-a1 (d2-d5/a3 zachowane)
;   Algorytm: blitter na wylacznosc (cells_blit_begin: drain kolejki, bez przerwan BLIT), kolumny nowe x wszystkie
;   wiersze okna (cells_fill_column, n = 13), potem nowe wiersze x kolumny wspolne (cells_fill_row), cells_blit_end.
;   Koszt: ok. 235 cykli instrukcji na komorke, ale tempo wyznacza blitter (160 slotow) i Slow RAM: zmierzone ok. 540 cykli (1,2 linii)
;   na komorke (poprzednio kolejka ok. 1 940); szczegoly i warianty (BLTPRI, dwie fazy) w cells.s i par. 14.
; ----------------------------------------------------------------------
scroll_fill_clean:
        movem.l d2-d5/a3,-(sp)
        movea.l SB_BASE(a2),a3
        move.w  df_nc0,d4
        cmp.w   df_nc1,d4
        ble.s   .any
        move.w  df_nr0,d4
        cmp.w   df_nr1,d4
        bgt.s   .ret                    ; ani kolumn, ani wierszy: nic nie rob
.any:   bsr     cells_blit_begin
        move.w  df_nc0,d4               ; d4 = biezaca kolumna
.cl:    cmp.w   df_nc1,d4
        bgt.s   .cdone
        move.w  d4,d0                   ; C
        move.w  df_r0,d1                ; R0
        moveq   #WIN_ROWS,d2            ; n
        movea.l a3,a1
        bsr     cells_fill_column
        addq.w  #1,d4
        bra.s   .cl
.cdone: move.w  df_ic1,d2
        sub.w   df_ic0,d2
        blt.s   .done
        addq.w  #1,d2                   ; d2 = n kolumn wspolnych
        move.w  df_nr0,d4               ; d4 = biezacy wiersz
.rr:    cmp.w   df_nr1,d4
        bgt.s   .done
        move.w  df_ic0,d0               ; C0
        move.w  d4,d1                   ; R
        movea.l a3,a1
        bsr     cells_fill_row
        addq.w  #1,d4
        bra.s   .rr
.done:  bsr     cells_blit_end
.ret:   movem.l (sp)+,d2-d5/a3
        rts

; ----------------------------------------------------------------------
; scroll_copy_disp - kolejkuje kopie nowych kolumn i wierszy z bufora czystego do wyswietlanego
;   Wejscie : a0 = SB wyswietlany (cel), a1 = SB czysty (zrodlo), zmienne df_*   Niszczy: d0-d1/a0-a1
;   Algorytm: kolumny: n slow x 1040 wierszy plan w 2 blitach (2 x 520), modulo 36-2n; wiersze komorek:
;   w slow (kolumny wspolne) x 80 wierszy plan, modulo 36-2w, jeden blit na wiersz komorek.
; ----------------------------------------------------------------------
scroll_copy_disp:
        movem.l d2-d5/a2-a4,-(sp)
        movea.l SB_BASE(a0),a2          ; cel
        movea.l SB_BASE(a1),a3          ; zrodlo
        ; --- kolumny ---
        move.w  df_nc1,d5
        sub.w   df_nc0,d5
        blt.s   .rows
        addq.w  #1,d5                   ; n slow
        moveq   #0,d3
        move.w  df_nc0,d3
        add.l   d3,d3                   ; 2 * nc0
        move.w  #SCR_PLANE_STEP,d2
        sub.w   d5,d2
        sub.w   d5,d2                   ; modulo = 36 - 2n
        movea.l a3,a0
        adda.l  d3,a0
        movea.l a2,a1
        adda.l  d3,a1
        move.w  d5,d0
        move.w  #HALF_ROWS,d1
        bsr     blitq_copy              ; pierwsza polowa torusa
        movea.l a3,a0
        adda.l  d3,a0
        adda.l  #HALF_ROWS*SCR_PLANE_STEP,a0
        movea.l a2,a1
        adda.l  d3,a1
        adda.l  #HALF_ROWS*SCR_PLANE_STEP,a1
        move.w  d5,d0
        move.w  #HALF_ROWS,d1
        bsr     blitq_copy              ; druga polowa
        ; --- wiersze ---
.rows:  move.w  df_ic1,d5
        sub.w   df_ic0,d5
        blt.s   .done
        addq.w  #1,d5                   ; w slow
        move.w  #SCR_PLANE_STEP,d2
        sub.w   d5,d2
        sub.w   d5,d2                   ; modulo = 36 - 2w
        move.w  df_nr0,d4
.rl:    cmp.w   df_nr1,d4
        bgt.s   .done
        moveq   #0,d0
        move.w  d4,d0
        lea     cells_rmod13,a0
        moveq   #0,d1
        move.b  0(a0,d0.w),d1           ; R mod 13
        lsl.w   #2,d1
        lea     cells_row_off,a0
        move.l  0(a0,d1.w),d3           ; przesuniecie wiersza komorek
        moveq   #0,d0
        move.w  df_ic0,d0
        add.l   d0,d0                   ; 2 * ic0
        add.l   d0,d3
        movea.l a3,a0
        adda.l  d3,a0
        movea.l a2,a1
        adda.l  d3,a1
        move.w  d5,d0
        move.w  #SCR_PLANES*16,d1       ; 80 wierszy plan
        bsr     blitq_copy
        addq.w  #1,d4
        bra.s   .rl
.done:  movem.l (sp)+,d2-d5/a2-a4
        rts

; ----------------------------------------------------------------------
; scroll_render_frame - synchronizuje bufor czysty i tylny wyswietlany do kamery, buduje liste Coppera
;   Wejscie : d0.w = camX, d1.w = camY (piksele swiata, 0 <= camX <= szerokosc-256, 0 <= camY <= wysokosc-192),
;             a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Uwaga   : kolejkuje blity; nie czeka na ich koniec. Publikacja (frame_ready) i drain robi petla ramki.
; ----------------------------------------------------------------------
scroll_render_frame:
        movem.l d2-d5/a2,-(sp)
        move.w  d0,d4                   ; camX
        move.w  d1,d5                   ; camY
        move.w  d0,d2
        lsr.w   #4,d2                   ; C0
        move.w  d1,d3
        lsr.w   #4,d3                   ; R0
        ; --- bufor czysty ---
        lea     scroll_clean,a2
        move.w  d2,d0
        move.w  d3,d1
        bsr     sb_diff
        bsr     sb_prio_inval           ; komorki nowe w oknie czystym: numery masek priorytetu do przeliczenia
        bsr     scroll_fill_clean
        move.w  d2,SB_C0(a2)
        move.w  d3,SB_R0(a2)
        move.w  #1,SB_VALID(a2)
        ; --- bufor tylny wyswietlany ---
        movea.l disp_back_sb,a2
        move.w  d2,d0
        move.w  d3,d1
        bsr     sb_diff
        movea.l a2,a0
        lea     scroll_clean,a1
        bsr     scroll_copy_disp
        move.w  d2,SB_C0(a2)
        move.w  d3,SB_R0(a2)
        move.w  #1,SB_VALID(a2)
        ; --- lista Coppera tylnego bufora ---
        movea.l disp_back_list,a0
        movea.l SB_BASE(a2),a1
        move.w  d4,d0
        move.w  d5,d1
        bsr     display_build_list
        movem.l (sp)+,d2-d5/a2
        rts

        section bss,bss
        even
scroll_clean:   ds.b    SB_SIZE+2
scroll_a:       ds.b    SB_SIZE+2
scroll_b:       ds.b    SB_SIZE+2
df_nc0:         ds.w    1
df_nc1:         ds.w    1
df_nr0:         ds.w    1
df_nr1:         ds.w    1
df_ic0:         ds.w    1
df_ic1:         ds.w    1
df_r0:          ds.w    1

; Trzy bufory po 38 504 B (par. 1.1): 4 B przed BUF (kolumna -1 przy camX = 0), torus 208 x 180, pelzanie, slowo ochronne;
; kazdy w osobnym hunku Chip (nazwane sekcje scr_*, plan-platforma.md par. 13), zeby AllocMem nie szukal jednego duzego bloku
        section scr_clean,bss_c
        even
        ifd     A500_512
        xdef    low_clean
low_clean:                              ; poczatek alokacji, 4 B przed SB_BASE
        endc
buf_clean:      ds.b    SCR_BUF_SIZE
        section scr_a,bss_c
        even
buf_a:          ds.b    SCR_BUF_SIZE
        section scr_b,bss_c
        even
buf_b:          ds.b    SCR_BUF_SIZE
