; prio.s - priorytet kafli SMS nad BOB-ami (WP-P6), plan-platforma.md par. 6.4
;
; Regula SMS: piksele != 0 kafli bloku z bitem priorytetu leza NAD sprite'ami (kolor 0 pod). Metoda [R]:
; po narysowaniu wszystkich BOB-ow dorysowujemy komorki priorytetowe, na ktore nachodzi prostokat jakiegos BOB-a:
; jeden blit na komorke, A = maska komorki (160 B, maska x5 wierszy; z konwertera), B = ta sama komorka w buforze
; czystym, C = D = bufor tylny, minterm $CA (D = A B + ~A C), bez przesuniecia, 1 slowo x 80 wierszy plan (320 slotow).
; Wiersz p4 maski czysci tez plan 5 (B ma tam 0): piksel wraca do koloru tla. Dorysowane piksele rowne tlu, wiec nie
; wymagaja odtwarzania.
; Szybkie odrzucenie: bitmapa kolumn bloku z priorytetem (prio_cols.bin, bit 7 bajtu 0 = kolumna 0) - BOB poza takimi
; kolumnami kosztuje ok. 150 cykli. Komorka -> numer maski: id komorki z adresu (cells_addr), cellprio[id].
; Komorki spoza okna waznego sa pomijane (BOB czesciowo poza ekranem). Zbior bez duplikatow (maks. 32 komorki).
;
; API (a6 = CUSTOM; ABI: d2-d7/a2-a6 zachowane):
;   prio_init   a0 = cellprio (bajt/komorka: numer maski od 1 albo 0), a1 = prio_masks (Chip, 160 B/maske),
;               a2 = prio_cols (bitmapa), a3 = magazyn komorek (jak w cells_init), d0.w = szerokosc ukladu w blokach,
;               d1.w = ACT_NCELLS (najwyzszy id komorki tla; czytamy NCELLS+1 bajtow: fixture ma NCELLS+1 wpisow, gra NCELLS - dodatkowy bajt jest nieszkodliwy; id > NCELLS bez maski; NCELLS <= CELL_MAX_ID)
;   prio_begin  czysci zbior (wolane przez bob_draw_list)
;   prio_note   d0.w = x0, d1.w = y0, d2.w = x1, d3.w = y1 (piksele swiata, wlacznie, prostokat BOB-a; ujemne
;               przycinane)    Niszczy: d0-d1/a0-a1
;   prio_flush  d0.w = camX, d1.w = camY: blity dorysowania (po wszystkich BOB-ach, tryb wylacznosci blittera)
;               Niszczy: d0-d1/a0-a1
; Statystyka (W, xdef): pr_stat_cells (komorki dorysowane w ostatniej ramce), pr_over (komorki pominiete: zbior > PR_MAX).

        include "render.i"
        include "macros.i"
        include "gen/assets.i"

        xref    blitq_alloc, blitq_commit, blitq_exclusive, blitq_exclusive_end, bq_stat_count, bq_stat_slots
        xref    cells_addr, cells_row_off, cells_rmod13
        xref    scroll_clean, disp_back_sb
        ifd     PERF_STAGES
        xref    pf_sub_begin, pf_sub_end
        endc
        xdef    prio_init, prio_begin, prio_note, prio_flush, prio_cache_reset, prio_cache_block, prio_probe, pr_cache, pr_cache_bad, pr_cache_hit, pr_cache_miss, pr_cache_slow, pr_stat_cells, pr_list, pr_n, pr_over

PR_MAX          equ 32
PR_ENT          equ 6           ; C.w R.w n.w
PR_UNKNOWN      equ $FF         ; wpis pamieci podrecznej: numer maski jeszcze nieznany
PR_CACHE_SZ     equ 512         ; pamiec podreczna numerow masek: 16 wierszy (R & 15) x 32 kolumny (C & 31)

        section code,code

; ----------------------------------------------------------------------
; prio_init - zapamietuje wskazniki zasobow priorytetu kafli
;   Wejscie : a0 = cellprio (bajt/id), a1 = maski, a2 = bitmapa kolumn priorytetu, a3 = baza adresow komorek,
;             d0.w = szerokosc ukladu w blokach (granica bx), d1.w = liczba komorek tla aktu (ACT_NCELLS)
;   Wyjscie : -   Niszczy: d0 (a0-a3 zachowane)   Koszt: ok. 100 cykli + ok. 60 na komorke aktu
;   Odpowiednik w oryginale SMS: tablica priorytetu kafli (bit 12 wpisu mapy kafli) - tu wstepnie wyliczona.
; ----------------------------------------------------------------------
prio_init:
        move.l  a0,pr_cellprio
        move.l  a1,pr_masks
        move.l  a2,pr_cols
        move.l  a3,pr_base
        subq.w  #1,d0
        move.w  d0,pr_lwmax
        ; tablica po przesunieciu komorki: pr_byoff[5 id] = cellprio[id] (id <= CELL_MAX_ID), reszta 0; przesuniecie = 160 id,
        ; wiec indeks (przesuniecie / 32) = 5 id - zastepuje mulu #410 na komorke w prio_note
        movem.l d1-d2/a0-a1,-(sp)
        move.w  d1,d2
        addq.w  #1,d2                   ; d2 = NCELLS + 1: cellprio ma wpisy dla id 0..NCELLS (SZ_CELLPRIO = NCELLS + 1)
        cmp.w   #CELL_MAX_ID+1,d2
        bls.s   .nc
        move.w  #CELL_MAX_ID+1,d2
.nc:    lea     pr_byoff,a1
        move.w  #(CELL_MAX_ID+1)*5/2-1,d1
.zb:    clr.w   (a1)+
        dbf     d1,.zb
        lea     pr_byoff,a1
        moveq   #0,d1
        tst.w   d2
        beq.s   .fe
.fb:    move.b  (a0)+,d0
        move.b  d0,(a1)
        lea     5(a1),a1
        addq.w  #1,d1
        cmp.w   d2,d1
        blo.s   .fb
.fe:    movem.l (sp)+,d1-d2/a0-a1
        clr.w   pr_n
        clr.w   pr_stat_cells
        clr.w   pr_over
        bra     prio_cache_reset        ; nowy akt: pamiec podreczna numerow masek pusta

; ----------------------------------------------------------------------
; prio_begin - zerowanie listy komorek priorytetu na nowa ramke
;   Wejscie/Wyjscie: -   Niszczy: nic   Koszt: ok. 20 cykli
;   Odpowiednik w oryginale SMS: poczatek petli rysowania sprite'ow (priorytet kafli stosowany po sprite'ach).
; ----------------------------------------------------------------------
prio_begin:
        clr.w   pr_n
        rts

; ----------------------------------------------------------------------
; prio_note - zgloszenie prostokata BOB-a (swiat, wlacznie)
;   Algorytm: bloki 32x32 [x0>>5 .. x1>>5] w bitmapie kolumn; jesli zaden nie ma priorytetu - koniec. Inaczej
;   komorki [x0>>4..x1>>4] x [y0>>4..y1>>4]: cells_addr -> przesuniecie = adres - baza (= 160 id) -> pr_byoff[przesuniecie >> 5]
;   (tablica zbudowana w prio_init z cellprio, 5 id na indeks) -> numer maski -> dopisanie (bez duplikatow).
;   K1 (E9-W): numer maski komorki z okna bufora czystego bierze z pamieci podrecznej pr_cache (R & 15, C & 31; PR_UNKNOWN = nieznany),
;   reszta (komorki poza oknem) starym sposobem (pr_calc). Uniewaznianie: nowe kolumny/wiersze okna czystego (scroll.s sb_prio_inval),
;   pelna przebudowa i nowy akt (prio_cache_reset), zebrany pierscien (prio_cache_block z patch_submit). Kontrola: -DPRIO_CACHE_CHECK
;   (DEBUG) liczy kazda komorke takze starym sposobem i zlicza rozbieznosci w pr_cache_bad (STAT pcb=, ma byc 0).
;   Koszt: 150 cykli (odrzucenie), komorka z pamieci podrecznej ok. 140 cykli (poprzednio ok. 600).
; ----------------------------------------------------------------------
prio_note:
        tst.l   pr_cols
        beq     .rts
        movem.l d2-d7/a2-a4,-(sp)
        tst.w   d2
        bmi     .out
        tst.w   d3
        bmi     .out
        tst.w   d0
        bpl.s   .x0
        moveq   #0,d0
.x0:    tst.w   d1
        bpl.s   .y0
        moveq   #0,d1
.y0:    move.w  d0,d4
        lsr.w   #5,d4                   ; bx0
        move.w  d2,d5
        lsr.w   #5,d5                   ; bx1
        move.w  pr_lwmax,d6
        cmp.w   d6,d4
        bhi     .out
        cmp.w   d6,d5
        bls.s   .bx
        move.w  d6,d5
.bx:    movea.l pr_cols,a0
.t:     move.w  d4,d6
        lsr.w   #3,d6                   ; bajt
        move.w  d4,d7
        not.w   d7
        and.w   #7,d7                   ; numer bitu = 7 - (bx & 7)
        btst    d7,0(a0,d6.w)
        bne.s   .found
        addq.w  #1,d4
        cmp.w   d5,d4
        ble.s   .t
        bra     .out
.found: lsr.w   #4,d0                   ; C0
        lsr.w   #4,d1                   ; R0
        lsr.w   #4,d2                   ; C1
        lsr.w   #4,d3                   ; R1
        move.w  d0,d7                   ; C0 (poczatek kazdego wiersza komorek)
        move.w  d1,d5                   ; R
        ; okno wazne bufora czystego (a3 = C0okna, a4 = R0okna): pamiec podreczna numerow masek dziala tylko dla komorek okna
        movea.w #-100,a3                ; bufor czysty niewazny: zadna komorka nie jest w oknie
        movea.w #-100,a4
        tst.w   scroll_clean+SB_VALID
        beq.s   .rl
        movea.w scroll_clean+SB_C0,a3
        movea.w scroll_clean+SB_R0,a4
.rl:    suba.l  a2,a2                   ; a2 = 0: wiersz poza oknem (bez pamieci podrecznej)
        move.w  d5,d0
        sub.w   a4,d0                   ; R - R0okna
        cmp.w   #WIN_ROWS,d0
        bhs.s   .rown
        move.w  d5,d0
        and.w   #15,d0
        lsl.w   #5,d0                   ; (R & 15) * 32
        lea     pr_cache,a2
        adda.w  d0,a2                   ; a2 = wiersz pamieci podrecznej
.rown:  move.w  d7,d4                   ; C
        ; --- szybka sciezka wiersza: wiersz i wszystkie kolumny [C, C1] w oknie (pamiec podreczna) - ok. 55 cykli na komorke
        ;     bez maski zamiast ok. 130 w petli ogolnej ponizej (taka sama lista komorek: kolejnosc wierszami, bez duplikatow) ---
        move.l  a2,d0
        beq.s   .cl                     ; wiersz poza oknem: petla ogolna
        move.w  d4,d0
        sub.w   a3,d0
        cmp.w   #WIN_COLS,d0
        bhs.s   .cl                     ; pierwsza kolumna poza oknem
        move.w  d2,d0
        sub.w   a3,d0
        cmp.w   #WIN_COLS,d0
        bhs.s   .cl                     ; ostatnia kolumna poza oknem
        move.w  d4,d0
        and.w   #31,d0                  ; d0 = indeks kolumny w wierszu pamieci podrecznej
.fl:    move.b  0(a2,d0.w),d6           ; numer maski (0 = brak, PR_UNKNOWN = nieznany)
        bne.s   .fnz
.fn:    addq.w  #1,d0
        and.w   #31,d0
        addq.w  #1,d4
        cmp.w   d2,d4
        ble.s   .fl
        bra.s   .nrw                    ; koniec wiersza
.fnz:   cmp.b   #PR_UNKNOWN,d6
        bne.s   .fhv
        move.w  d0,-(sp)                ; chybienie: stara droga (niszczy d0), zapis do pamieci podrecznej
        bsr     pr_calc
        move.w  (sp)+,d0
        move.b  d6,0(a2,d0.w)
        tst.b   d6
        beq.s   .fn                     ; komorka bez priorytetu
.fhv:   and.w   #$ff,d6                 ; (move.b zostawil smieci w starszym bajcie)
        move.w  d0,-(sp)
        bsr.s   .ad                     ; dopisanie (bez duplikatow)
        move.w  (sp)+,d0
        bra.s   .fn
.cl:    move.l  a2,d0
        beq.s   .slow                   ; wiersz poza oknem
        move.w  d4,d0
        sub.w   a3,d0                   ; C - C0okna
        cmp.w   #WIN_COLS,d0
        bhs.s   .slow                   ; kolumna poza oknem
        move.w  d4,d0
        and.w   #31,d0                  ; indeks w wierszu pamieci podrecznej
        moveq   #0,d6
        move.b  0(a2,d0.w),d6
        cmp.b   #PR_UNKNOWN,d6
        bne.s   .hit                    ; trafienie: numer maski (0 = brak)
        ifd     PRIO_CACHE_CHECK
        addq.w  #1,pr_cache_miss
        endc
        bsr     pr_calc                 ; chybienie: stara droga, d6 = numer maski (niszczy d0-d1/a0-a1)
        move.w  d4,d0
        and.w   #31,d0
        move.b  d6,0(a2,d0.w)           ; zapis do pamieci podrecznej
        bra.s   .cmp
.hit:
        ifd     PRIO_CACHE_CHECK
        addq.w  #1,pr_cache_hit
        endc
        bra.s   .cmp
.slow:
        ifd     PRIO_CACHE_CHECK
        addq.w  #1,pr_cache_slow
        endc
        bsr     pr_calc
        bra.s   .have
.cmp:
        ifd     PRIO_CACHE_CHECK
        move.b  d6,-(sp)                ; kontrola (DEBUG): wynik pamieci podrecznej kontra pelne obliczenie
        bsr     pr_calc
        cmp.b   (sp)+,d6
        beq.s   .okc
        addq.w  #1,pr_cache_bad
.okc:   endc
.have:  tst.b   d6
        beq     .nx                     ; komorka bez priorytetu
        bsr.s   .ad                     ; dopisanie (bez duplikatow)
.nx:    addq.w  #1,d4
        cmp.w   d2,d4
        ble     .cl
.nrw:   addq.w  #1,d5
        cmp.w   d3,d5
        ble     .rl
.out:   movem.l (sp)+,d2-d7/a2-a4
.rts:   rts
        ; .ad - dopisuje komorke (d4 = C, d5 = R, d6 = numer maski) do pr_list, gdy jej tam nie ma; limit PR_MAX liczony w pr_over.
        ;   Niszczy: d1/a1
.ad:    lea     pr_list,a1
        move.w  pr_n,d1
        subq.w  #1,d1
        bmi.s   .add
.dd:    cmp.w   (a1),d4
        bne.s   .dn
        cmp.w   2(a1),d5
        beq.s   .adr                    ; juz jest
.dn:    addq.l  #PR_ENT,a1
        dbf     d1,.dd
.add:   cmp.w   #PR_MAX,pr_n
        blo.s   .rm
        addq.w  #1,pr_over              ; limit PR_MAX: licznik cichego pominiecia
        rts
.rm:    move.w  d4,(a1)
        move.w  d5,2(a1)
        move.w  d6,4(a1)
        addq.w  #1,pr_n
.adr:   rts

; ----------------------------------------------------------------------
; pr_calc - numer maski priorytetu komorki (C, R) starym sposobem (bez pamieci podrecznej)
;   Wejscie : d4.w = C, d5.w = R   Wyjscie: d6 = numer maski (0 = brak)   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: cells_addr -> przesuniecie = adres - baza (160 id) -> /32 = indeks pr_byoff (5 id na indeks).
;   Koszt   : ok. 600 cykli (cells_addr ok. 250, liczone przy pracujacym blitterze).
; ----------------------------------------------------------------------
pr_calc:
        move.w  d4,d0
        move.w  d5,d1
        bsr     cells_addr              ; a0 = komorka
        move.l  a0,d0
        sub.l   pr_base,d0              ; przesuniecie = id * 160
        lsr.l   #5,d0                   ; /32 = 5 id: indeks tablicy pr_byoff
        lea     pr_byoff,a0
        moveq   #0,d6
        move.b  0(a0,d0.w),d6           ; numer maski (0 = komorka bez priorytetu)
        rts

; ----------------------------------------------------------------------
; prio_cache_reset - uniewaznia cala pamiec podreczna numerow masek (wszystkie wpisy = PR_UNKNOWN)
;   Wejscie/Wyjscie: -   Niszczy: nic (zachowuje wszystko)   Koszt: ok. 1 800 cykli
;   Wolac: prio_init (nowy akt), scroll_invalidate (pelna przebudowa okna, ukl. rdzenia mogl sie zmienic).
; ----------------------------------------------------------------------
prio_cache_reset:
        movem.l d0-d1/a0,-(sp)
        lea     pr_cache,a0
        moveq   #-1,d0
        moveq   #PR_CACHE_SZ/4-1,d1
.lp:    move.l  d0,(a0)+
        dbf     d1,.lp
        movem.l (sp)+,d0-d1/a0
        rts

; ----------------------------------------------------------------------
; prio_cache_block - uniewaznia numery masek komorek wokol bloku 32x32 zawierajacego punkt (x, y) swiata
;   Wejscie : d0.w = x, d1.w = y   Wyjscie: -   Niszczy: nic (zachowuje wszystko)   Koszt: ok. 900 cykli
;   Po zebraniu pierscienia rdzen zmienia bajt bloku w zywym ukladzie, wiec komorki bloku (i sasiednie, z zapasem) moga miec
;   inny numer maski. Zapas: kolumny [C-1, C+2], wiersze [R-1, R+2], gdzie C = (x >> 5) * 2, R = (y >> 5) * 2.
; ----------------------------------------------------------------------
prio_cache_block:
        movem.l d0-d4/a0,-(sp)
        lsr.w   #5,d0
        add.w   d0,d0
        subq.w  #1,d0                   ; C - 1
        lsr.w   #5,d1
        add.w   d1,d1
        subq.w  #1,d1                   ; R - 1
        moveq   #3,d2                   ; 4 wiersze
.rw:    move.w  d1,d3
        and.w   #15,d3
        lsl.w   #5,d3
        lea     pr_cache,a0
        adda.w  d3,a0                   ; wiersz pamieci podrecznej
        moveq   #3,d3                   ; 4 kolumny
        move.w  d0,d4
.cc:    move.w  d4,-(sp)
        and.w   #31,d4
        move.b  #PR_UNKNOWN,0(a0,d4.w)
        move.w  (sp)+,d4
        addq.w  #1,d4
        dbf     d3,.cc
        addq.w  #1,d1
        dbf     d2,.rw
        movem.l (sp)+,d0-d4/a0
        rts

; ----------------------------------------------------------------------
; prio_probe - czy ktorakolwiek komorka prostokata (swiat) ma maske priorytetu (K3 E9-W; bez dopisywania do listy ramki)
;   Wejscie : d0.w = x0, d1.w = y0, d2.w = x1, d3.w = y1 (jak prio_note)   Wyjscie: d0.w = 1 gdy jest komorka z maska, inaczej 0
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: prio_note na pustej liscie (pr_n = 0), wynik = pr_n != 0, potem przywraca pr_n i pr_over. Wolac przed bob_draw_list
;   (ktory zaczyna od prio_begin), wiec pr_n po powrocie jest bez znaczenia.   Koszt: ok. 300 cykli (brak kolumn priorytetu) .. ok. 5 tys.
; ----------------------------------------------------------------------
prio_probe:
        move.w  pr_n,-(sp)
        move.w  pr_over,-(sp)
        clr.w   pr_n
        bsr     prio_note
        moveq   #0,d0
        tst.w   pr_n
        beq.s   .no
        moveq   #1,d0
.no:    move.w  (sp)+,pr_over
        move.w  (sp)+,pr_n
        rts

; ----------------------------------------------------------------------
; prio_flush - blity dorysowania komorek zbioru (tryb wylacznosci blittera, bez kolejki i przerwan)
;   Wejscie : d0.w = camX, d1.w = camY, a6 = CUSTOM
;   Algorytm: komorka (C, R) w oknie [C0, C0+16] x [R0, R0+12]: cel = BUF_tyl + 2C + row_off[R mod 13],
;   B = to samo w czystym, A = maska (n-1)*160, mody 0/34/34/34, BLTSIZE $1401. blitq_exclusive (drain kolejki: BOB-y
;   musza byc narysowane przed dorysowaniem priorytetu), stale rejestry (CON0/1, AFWM/ALWM, mody) raz, na komorke tylko
;   C/B/A/D i BLTSIZE (adres liczony w czasie blitu poprzedniej komorki), na koncu blitq_exclusive_end.
;   Koszt CPU ok. 300 cykli na komorke (poprzednio ok. 450 + ok. 1 tys. kolejka i przerwanie).
; ----------------------------------------------------------------------
prio_flush:
        movem.l d2-d7/a2-a5,-(sp)
        clr.w   pr_stat_cells
        move.w  pr_n,d7
        beq     .out
        lsr.w   #4,d0
        lsr.w   #4,d1                   ; C0, R0
        move.w  d0,d2
        move.w  d1,d3
        subq.w  #1,d7
        lea     pr_list,a2
        movea.l disp_back_sb,a3
        movea.l SB_BASE(a3),a3          ; BUF tylny
        lea     scroll_clean,a4
        movea.l SB_BASE(a4),a4          ; BUF czysty
        moveq   #0,d5                   ; d5 = 0: wylacznosc jeszcze nie wlaczona
.lp:    move.w  (a2)+,d4                ; C
        move.w  (a2)+,d0                ; R
        move.w  (a2)+,d6                ; n
        cmp.w   d2,d4
        blt     .nx
        move.w  d2,d1
        add.w   #WIN_COLS-1,d1
        cmp.w   d1,d4
        bgt     .nx
        cmp.w   d3,d0
        blt     .nx
        move.w  d3,d1
        add.w   #WIN_ROWS-1,d1
        cmp.w   d1,d0
        bgt     .nx
        lea     cells_rmod13,a0
        moveq   #0,d1
        move.b  0(a0,d0.w),d1           ; R mod 13
        lsl.w   #2,d1
        lea     cells_row_off,a0
        move.l  0(a0,d1.w),d1
        moveq   #0,d0
        move.w  d4,d0
        add.l   d0,d0
        add.l   d0,d1                   ; przesuniecie celu
        lea     0(a3,d1.l),a0           ; cel w tylnym (C i D)
        lea     0(a4,d1.l),a1           ; to samo w czystym (B)
        subq.w  #1,d6
        mulu.w  #CELL_BYTES,d6
        movea.l pr_masks,a5
        adda.l  d6,a5                   ; A = maska
        tst.w   d5
        bne.s   .go
        movem.l d0-d1/a0-a1,-(sp)
        bsr     blitq_exclusive         ; niszczy d0-d1/a0-a1
        move.l  #((SCR_PLANE_STEP-2)<<16)|(SCR_PLANE_STEP-2),BLTCMOD(a6)  ; BLTCMOD, BLTBMOD
        move.l  #SCR_PLANE_STEP-2,BLTAMOD(a6)                             ; BLTAMOD = 0, BLTDMOD = 34
        move.w  #BLT_COOKIE_CON0,BLTCON0(a6)
        clr.w   BLTCON1(a6)
        moveq   #-1,d0
        move.l  d0,BLTAFWM(a6)                                            ; BLTAFWM, BLTALWM
        movem.l (sp)+,d0-d1/a0-a1
        moveq   #1,d5
.go:
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        WAITBLIT
        ifd     PERF_STAGES
        move.w  #15,-(sp)
        bsr     pf_sub_end
        endc
        move.l  a0,BLTCPTH(a6)
        move.l  a1,BLTBPTH(a6)
        move.l  a5,BLTAPTH(a6)
        move.l  a0,BLTDPTH(a6)
        move.w  #CELL_BLIT_SIZE,BLTSIZE(a6)     ; start blitu
        ifd     DEBUG
        addq.l  #1,bq_stat_count
        add.l   #CELL_BLIT_COST*2,bq_stat_slots
        endc
        addq.w  #1,pr_stat_cells
.nx:    dbf     d7,.lp
        tst.w   d5
        beq.s   .out
        bsr     blitq_exclusive_end     ; czeka na ostatni blit, oddaje blitter kolejce
.out:   movem.l (sp)+,d2-d7/a2-a5
        rts

        section bss,bss
        even
pr_cellprio:    ds.l    1
pr_masks:       ds.l    1
pr_cols:        ds.l    1
pr_base:        ds.l    1
pr_lwmax:       ds.w    1
pr_n:           ds.w    1
pr_stat_cells:  ds.w    1
pr_over:        ds.w    1
pr_list:        ds.b    PR_MAX*PR_ENT
pr_cache_hit:   ds.w    1               ; liczniki (PRIO_CACHE_CHECK): trafienia, chybienia, komorki poza oknem
pr_cache_miss:  ds.w    1
pr_cache_slow:  ds.w    1
pr_cache_bad:   ds.w    1               ; liczba rozbieznosci pamiec podreczna / pelne obliczenie (tylko PRIO_CACHE_CHECK)
pr_cache:       ds.b    PR_CACHE_SZ     ; numer maski komorki (0 = brak) albo PR_UNKNOWN; indeks (R & 15) * 32 + (C & 31); wazne tylko w oknie bufora czystego
pr_byoff:       ds.b    (CELL_MAX_ID+1)*5+2     ; numer maski po (przesuniecie komorki / 32); zerowane w prio_init, ostatnie 3 B nieuzywane (indeks <= 5*409)
