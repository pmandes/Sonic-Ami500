; cells.s - komorki 16x16 tla: adresowanie i wypelnianie bufora czystego (WP-P3), plan-platforma.md par. 5.3-5.4
;
; Komorka = 2x2 kafle SMS = 16 wierszy x 5 slow (przeplot planow), 160 B, w Chip. Numer komorki pochodzi z
; zywego ukladu poziomu (bajty bloku 32x32, wiersz po wierszu) i tablicy blk2cell (4 slowa/blok: lg, pg, ld, pd).
; Wiersze buforow to torus 13 komorek: wiersz komorek R lezy w torusie na pozycji (R mod 13) * 2880 B.
;
; OPTYMALIZACJA (O1/O2): cells_init zamienia blk2cell na tablice PRZESUNIEC (id * 160 - 32768, slowo ze znakiem, dodawane do
; bazy magazynu + 32768 - stad limit CELL_MAX_ID = 409 komorek; dla id <= 204 wynik jak dawniej) i buduje tablice wskaznikow
; wierszy ukladu o CELL_ROWS_MAX wpisach (wiersze powyzej ukladu = ostatni wiersz, wiec bez obcinania wiersza). Uklad dowolny
; z E0 (pelna-gra.md par. 1.2): szerokosc 16-256, wysokosc 16-256 blokow (wiersze komorek 0..519), w*h <= 4096. Wypelnianie bufora czystego idzie BEZ kolejki blitow: cells_blit_begin przejmuje
; blitter na wylacznosc (blitq_exclusive), ustawia BLTCON0/1, maski i modulo RAZ na serie, a na komorke zostaje:
; obliczenie zrodla (nakladane na poprzedni blit), WAITBLIT, move.l BLTAPT, move.l BLTDPT, move.w BLTSIZE.
; Cel liczony przyrostowo (+2880 z zawinieciem -37440 dla kolumny, +2 dla wiersza).
;
; API (a6 = CUSTOM; ABI: d2-d7/a2-a6 zachowane):
;   cells_init  a0 = komorki (Chip), a1 = uklad (bajty bloku, wiersz po wierszu), a2 = blk2cell (slowa BE),
;               d0.w = szerokosc ukladu w blokach, d1.w = wysokosc w blokach (<= 256), d2.w = liczba blokow
;               Bledy fatalne (komunikat na port szeregowy, czerwony ekran, stop): wymiar 0, blokow 0 lub > 256, wysokosc > 256, szerokosc swiata
;               ponad zapas pelzania (RENDER_MAX_COLS), numer komorki > CELL_MAX_ID.
;   cells_addr  d0.w = kolumna komorki C, d1.w = wiersz komorek R -> a0 = adres komorki   (niszczy d0-d1/a0-a1)
;   cells_blit_begin / cells_blit_end   para: wylacznosc blittera na czas serii cells_fill_*
;   cells_fill_column  a1 = SB_BASE bufora, d0.w = C, d1.w = R0, d2.w = n (>= 1): n komorek kolumny C od wiersza R0
;   cells_fill_row     a1 = SB_BASE bufora, d0.w = C0, d1.w = R, d2.w = n (>= 1): n komorek wiersza R od kolumny C0
;   cells_row_off  tablica ULONG[13]: (i * 2880) - przesuniecie wiersza komorek w torusie (dla scroll.s/display.s)
;   cells_rmod13   tablica BYTE[CELL_RMOD_N]: R mod 13 (R do 519)
;   cells_tables_init  tablice niezalezne od aktu (R mod 13, wiersze torusa): raz, przed scroll_init (frame_init)
; cells_fill_* zostawiaja blit w toku (czeka dopiero cells_blit_end). Statystyki (tylko DEBUG): bq_stat_count/slots.

        include "render.i"
        include "macros.i"

        xref    blitq_exclusive, blitq_exclusive_end
        xref    bq_stat_count, bq_stat_slots
        xref    dbg_puts
        xdef    cells_init, cells_addr, cells_blit_begin, cells_blit_end, cells_fill_column, cells_fill_row
        xdef    cells_row_off, cells_rmod13, cells_tables_init

TORUS_BYTES     equ SCR_TORUS_H*SCR_ROW_BYTES   ; 37 440 B: dlugosc torusa

        section code,code

; ----------------------------------------------------------------------
; cells_fatal - blad konfiguracji: komunikat (a0) na port szeregowy, czerwony ekran, stop bez konca
; ----------------------------------------------------------------------
cells_fatal:
        move.w  #$2700,sr
        bsr     dbg_puts
        ifd     WHDLOAD
        xref    whd_fail_cfg
        jmp     whd_fail_cfg            ; WHDLoad: powrot do systemu zamiast petli
        endc
        move.w  #$0f00,CUSTOM+COLOR00
        bra.s   *

; ----------------------------------------------------------------------
; cells_init - zapamietuje wskazniki, buduje tablice (wiersze ukladu, przesuniecia komorek, R mod 13, wiersze torusa)
;   Wejscie : a0 = komorki, a1 = uklad, a2 = blk2cell, d0.w = szerokosc ukladu, d1.w = wysokosc ukladu (<= 32),
;             d2.w = liczba blokow (NBLOCKS)
;   Niszczy : d0-d2/a0-a2 (d3-d4 zachowane)
;   Koszt   : jednorazowo, ok. 20 tys. cykli
; ----------------------------------------------------------------------
cells_init:
        movem.l d3-d4,-(sp)
        and.l   #$ffff,d0               ; szerokosc jako ULONG (add.l w petli wierszy)
        and.l   #$ffff,d1
        tst.w   d0
        beq     .edim                   ; zerowa szerokosc
        tst.w   d1
        beq     .edim                   ; zerowa wysokosc
        cmp.w   #256,d2
        bhi     .enblk                  ; tablica cell_offtab ma miejsce na 256 blokow
        tst.w   d2
        beq     .enblk
        cmp.w   #256,d1
        bhi     .ehigh
        move.l  d0,d3
        add.l   d3,d3                   ; kolumny swiata = 2 * szerokosc ukladu
        cmp.l   #RENDER_MAX_COLS,d3
        bhi     .ewide
        adda.l  #$8000,a0               ; baza przesunieta o 32768: przesuniecia (slowo ze znakiem) sa liczone jako id*160 - 32768
        move.l  a0,cell_base
        move.w  d0,d3
        subq.w  #1,d3
        move.w  d3,cell_wmax            ; maksymalny indeks bloku w wierszu
        ; wskazniki wierszy ukladu: wysokosc wpisow, potem do CELL_ROWS_MAX ostatni wiersz powtorzony
        lea     cell_rows,a0
        move.w  d1,d3
        subq.w  #1,d3                   ; licznik dbf
        move.l  a1,d4                   ; biezacy wiersz
.rows:  move.l  d4,(a0)+
        add.l   d0,d4
        dbf     d3,.rows
        sub.l   d0,d4                   ; d4 = ostatni wiersz
        move.w  #CELL_ROWS_MAX-1,d3
        sub.w   d1,d3                   ; brakujace wpisy - 1
.pad:   move.l  d4,(a0)+
        dbf     d3,.pad
        ; przesuniecia komorek: id * 160 (slowo), 4 na blok
        lea     cell_offtab,a0
        move.w  d2,d3
        lsl.w   #2,d3
        subq.w  #1,d3                   ; liczba slow - 1
.off:   moveq   #0,d0
        move.w  (a2)+,d0                ; id komorki
        cmp.w   #CELL_MAX_ID,d0
        bhi     .eid
        move.l  d0,d4
        lsl.w   #5,d4                   ; id * 32
        lsl.w   #7,d0                   ; id * 128
        add.w   d4,d0                   ; id * 160 (<= 65 440, slowo bez znaku)
        sub.w   #$8000,d0               ; - 32768: slowo ze znakiem (adres = baza + 32768 + to, czyli baza + id*160)
        move.w  d0,(a0)+
        dbf     d3,.off
        movem.l (sp)+,d3-d4
        rts
.ehigh: lea     t_ehigh(pc),a0
        bra     cells_fatal
.ewide: lea     t_ewide(pc),a0
        bra     cells_fatal
.eid:   lea     t_eid(pc),a0
        bra     cells_fatal
.edim:  lea     t_edim(pc),a0
        bra     cells_fatal
.enblk: lea     t_enblk(pc),a0
        bra     cells_fatal

; ----------------------------------------------------------------------
; cells_tables_init - tablice niezalezne od aktu: R mod 13 (R = 0..CELL_RMOD_N-1) i przesuniecia wierszy torusa
;   Niszczy : d0/a0 (reszta zachowana)    Koszt: jednorazowo, ok. 13 tys. cykli
; ----------------------------------------------------------------------
cells_tables_init:
        move.l  d3,-(sp)
        lea     cells_rmod13,a0
        moveq   #0,d0
        move.w  #CELL_RMOD_N-1,d3
.m13:   move.b  d0,(a0)+
        addq.b  #1,d0
        cmp.b   #13,d0
        blo.s   .m13c
        moveq   #0,d0
.m13c:  dbf     d3,.m13
        ; przesuniecia wierszy torusa
        lea     cells_row_off,a0
        moveq   #0,d0
        moveq   #TORUS_ROWS-1,d3
.ro:    move.l  d0,(a0)+
        add.l   #CELL_ROW_BYTES,d0
        dbf     d3,.ro
        move.l  (sp)+,d3
        rts

t_ehigh: dc.b   'CELLS FATAL: uklad wyzszy niz 256 wierszy blokow',10,0
t_ewide: dc.b   'CELLS FATAL: swiat szerszy niz zapas pelzania bufora (RENDER_MAX_COLS)',10,0
t_edim:  dc.b   'CELLS FATAL: zerowy wymiar ukladu',10,0
t_enblk: dc.b   'CELLS FATAL: liczba blokow 0 lub > 256',10,0
t_eid:   dc.b   'CELLS FATAL: numer komorki > CELL_MAX_ID (409)',10,0
        even

; ----------------------------------------------------------------------
; cells_addr - adres komorki (C, R) w magazynie
;   Wejscie : d0.w = C (kolumna komorki, 0..), d1.w = R (wiersz komorek, 0..519)
;   Wyjscie : a0 = adres komorki w Chip   Niszczy: d0-d1/a0-a1
;   Algorytm: bx = C>>1 (obciete do szerokosci ukladu), by = R>>1 (tablica wierszy ma CELL_ROWS_MAX wpisow);
;   blk = uklad[by][bx]; przesuniecie = offtab[blk*8 + (R&1)*4 + (C&1)*2]; adres = base + przesuniecie.
;   Koszt   : ok. 250 cykli (nieuzywane w goracej sciezce; wypelnianie ma wlasne petle)
; ----------------------------------------------------------------------
cells_addr:
        movem.l d2-d3,-(sp)
        move.w  d1,d2
        and.w   #1,d2                   ; R & 1
        add.w   d2,d2
        move.w  d0,d3
        and.w   #1,d3                   ; C & 1
        add.w   d3,d2                   ; 0..3
        add.w   d2,d2                   ; indeks bajtowy slowa w bloku (0, 2, 4, 6)
        lsr.w   #1,d0                   ; bx
        lsr.w   #1,d1                   ; by
        cmp.w   cell_wmax,d0
        bls.s   .wok
        move.w  cell_wmax,d0
.wok:   lsl.w   #2,d1
        lea     cell_rows,a0
        movea.l 0(a0,d1.w),a0           ; wiersz ukladu
        moveq   #0,d1
        move.b  0(a0,d0.w),d1           ; numer bloku
        lsl.w   #3,d1                   ; * 8 B (4 slowa)
        add.w   d2,d1
        lea     cell_offtab,a1
        move.w  0(a1,d1.w),d0           ; przesuniecie id * 160
        movea.l cell_base,a0            ; baza + 32768
        adda.w  d0,a0                   ; + (id*160 - 32768) ze znakiem
        movem.l (sp)+,d2-d3
        rts

; ----------------------------------------------------------------------
; cells_blit_begin - przejmuje blitter na wylacznosc i ustawia stale rejestry kopii komorki
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Algorytm: blitq_exclusive (drain + INTENA clr BLIT); BLTCON0 = $09F0, BLTCON1 = 0, BLTAFWM = BLTALWM = $FFFF,
;   BLTAMOD = 0, BLTDMOD = 34 (jednym move.l na pare rejestrow).
; ----------------------------------------------------------------------
cells_blit_begin:
        bsr     blitq_exclusive
        move.l  #BLT_COPY_CON0<<16,BLTCON0(a6)  ; BLTCON0, BLTCON1
        moveq   #-1,d0
        move.l  d0,BLTAFWM(a6)                  ; BLTAFWM, BLTALWM
        move.l  #SCR_PLANE_STEP-2,BLTAMOD(a6)   ; BLTAMOD = 0, BLTDMOD = 34
        ifne    FILL_BLTPRI
        move.w  #DMAF_SETCLR|DMAF_BLITHOG,DMACON(a6) ; BLTPRI tylko na czas serii (opoznienie ISR < ok. 1 linii na blit)
        endc
        rts

; cells_blit_end - konczy wylacznosc (czeka na ostatni blit, wlacza przerwanie BLIT). Niszczy: nic.
cells_blit_end:
        ifne    FILL_BLTPRI
        WAITBLIT                        ; ostatni blit konczy sie jeszcze z BLTPRI
        move.w  #DMAF_BLITHOG,DMACON(a6)        ; koniec BLTPRI (clr)
        endc
        bra     blitq_exclusive_end

; ----------------------------------------------------------------------
; cells_fill_column - n komorek kolumny C (wiersze R0..R0+n-1) do bufora
;   Wejscie : a1 = SB_BASE bufora, d0.w = C, d1.w = R0, d2.w = n >= 1, a6 = CUSTOM (po cells_blit_begin)
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
;   Algorytm: bx i (C&1)*2 raz na kolumne; na komorke: wiersz ukladu z tablicy (by = R>>1), blk, przesuniecie z offtab
;   (liczone, gdy poprzedni blit jeszcze trwa), WAITBLIT, APT, DPT, BLTSIZE; cel +2880 z zawinieciem -37440 (torus).
;   Koszt   : ok. 235 cykli instrukcji na komorke, ale tempo wyznacza blitter: blit A->D = 160 slotow (>= 320 cykli), a CPU w Slow
;             RAM kradnie sloty; ZMIERZONE ok. 540 cykli (ok. 1,2 linii) na komorke, w obszarze obrazu (DMA planow) ok. 1,5x wiecej.
;             Warianty zmierzone w par. 14 plan-platforma: BLTPRI na serie (FILL_BLTPRI) i dwufazowa petla (lista zrodel,
;             potem blity) wypadly GORZEJ niz petla z nakladaniem liczenia zrodla na trwajacy blit - stad petla jak ponizej.
; ----------------------------------------------------------------------
cells_fill_column:
        movem.l d2-d7/a2-a5,-(sp)
        move.w  d2,d7
        subq.w  #1,d7                   ; licznik dbf
        lea     cell_rows,a4
        lea     cell_offtab,a5
        move.l  cell_base,d6
        move.w  d0,d4
        lsr.w   #1,d4                   ; bx
        cmp.w   cell_wmax,d4
        bls.s   .bx
        move.w  cell_wmax,d4
.bx:    move.w  d0,d5
        and.w   #1,d5
        add.w   d5,d5                   ; d5 = (C & 1) * 2
        moveq   #0,d3
        move.w  d0,d3
        add.l   d3,d3                   ; 2 * C
        movea.l a1,a3
        adda.l  d3,a3                   ; a3 = BUF + 2C (wiersz 0 torusa)
        movea.l a3,a2
        adda.l  #TORUS_BYTES,a2         ; a2 = koniec torusa (granica zawiniecia)
        moveq   #0,d3
        move.w  d1,d3
        lea     cells_rmod13,a0
        moveq   #0,d0
        move.b  0(a0,d3.w),d0           ; R0 mod 13
        lsl.w   #2,d0
        lea     cells_row_off,a0
        movea.l a3,a1
        adda.l  0(a0,d0.w),a1           ; a1 = cel pierwszej komorki
.lp:    move.w  d1,d3
        lsr.w   #1,d3                   ; by
        lsl.w   #2,d3
        movea.l 0(a4,d3.w),a0           ; wiersz ukladu
        moveq   #0,d3
        move.b  0(a0,d4.w),d3           ; blk
        lsl.w   #3,d3                   ; * 8
        move.w  d1,d0
        and.w   #1,d0
        lsl.w   #2,d0                   ; (R & 1) * 4
        add.w   d0,d3
        add.w   d5,d3
        move.w  0(a5,d3.w),d3           ; przesuniecie komorki
        movea.l d6,a0
        adda.w  d3,a0                   ; zrodlo
        WAITBLIT                        ; (obliczenie zrodla powyzej nakladalo sie na poprzedni blit)
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  #CELL_BLIT_SIZE,BLTSIZE(a6)     ; start
        lea     CELL_ROW_BYTES(a1),a1
        cmpa.l  a2,a1
        blo.s   .nw
        suba.l  #TORUS_BYTES,a1         ; zawiniecie torusa
.nw:    addq.w  #1,d1
        dbf     d7,.lp
        ifd     DEBUG
        moveq   #0,d0
        move.w  d2,d0
        add.l   d0,bq_stat_count
        mulu.w  #CELL_BLIT_COST,d0
        add.l   d0,bq_stat_slots
        endc
        movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; cells_fill_row - n komorek wiersza R (kolumny C0..C0+n-1) do bufora
;   Wejscie : a1 = SB_BASE bufora, d0.w = C0, d1.w = R, d2.w = n >= 1, a6 = CUSTOM (po cells_blit_begin)
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
;   Algorytm: wiersz ukladu i (R&1)*4 raz na wiersz; na komorke bx = C>>1 (obciete), blk, przesuniecie z offtab; cel +2.
;   Koszt   : ok. 340 cykli na komorke.
; ----------------------------------------------------------------------
cells_fill_row:
        movem.l d2-d7/a2-a5,-(sp)
        move.w  d2,d7
        subq.w  #1,d7
        lea     cell_offtab,a5
        move.l  cell_base,d6
        move.w  d1,d3
        lsr.w   #1,d3
        lsl.w   #2,d3
        lea     cell_rows,a4
        movea.l 0(a4,d3.w),a2           ; a2 = wiersz ukladu
        move.w  d1,d5
        and.w   #1,d5
        lsl.w   #2,d5                   ; d5 = (R & 1) * 4
        move.w  cell_wmax,d4            ; d4 = maks. bx
        moveq   #0,d3
        move.w  d0,d3
        add.l   d3,d3                   ; 2 * C0
        movea.l a1,a3
        adda.l  d3,a3
        moveq   #0,d3
        move.w  d1,d3
        lea     cells_rmod13,a0
        moveq   #0,d1
        move.b  0(a0,d3.w),d1           ; R mod 13
        lsl.w   #2,d1
        lea     cells_row_off,a0
        adda.l  0(a0,d1.w),a3           ; a3 = cel pierwszej komorki
.lp:    move.w  d0,d3
        lsr.w   #1,d3                   ; bx
        cmp.w   d4,d3
        bls.s   .bx
        move.w  d4,d3
.bx:    moveq   #0,d1
        move.b  0(a2,d3.w),d1           ; blk
        lsl.w   #3,d1
        add.w   d5,d1
        move.w  d0,d3
        and.w   #1,d3
        add.w   d3,d3                   ; (C & 1) * 2
        add.w   d3,d1
        move.w  0(a5,d1.w),d1           ; przesuniecie komorki
        movea.l d6,a0
        adda.w  d1,a0                   ; zrodlo
        WAITBLIT
        move.l  a0,BLTAPTH(a6)
        move.l  a3,BLTDPTH(a6)
        move.w  #CELL_BLIT_SIZE,BLTSIZE(a6)     ; start
        addq.l  #2,a3                   ; nastepna kolumna
        addq.w  #1,d0
        dbf     d7,.lp
        ifd     DEBUG
        moveq   #0,d0
        move.w  d2,d0
        add.l   d0,bq_stat_count
        mulu.w  #CELL_BLIT_COST,d0
        add.l   d0,bq_stat_slots
        endc
        movem.l (sp)+,d2-d7/a2-a5
        rts

        section bss,bss
        even
cell_base:      ds.l    1               ; magazyn komorek (Chip)
cell_wmax:      ds.w    1
cell_rows:      ds.l    CELL_ROWS_MAX   ; wskazniki na wiersze ukladu
cell_offtab:    ds.w    256*4           ; przesuniecia komorek (id*160) dla do 256 blokow
cells_row_off:  ds.l    TORUS_ROWS
cells_rmod13:   ds.b    CELL_RMOD_N
