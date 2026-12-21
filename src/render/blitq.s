; blitq.s - kolejka blitow (WP-P3), plan-platforma.md par. 5.7
;
; Pierscien wpisow po 36 B (BQ_*, platform.i) w kolejnosci rejestrow blittera: wpis laduje sie do blittera
; samymi move.l (2 + 6 dlugich slow + BLTSIZE). Dwa tryby pracy:
;   - PRZERWANIOWY: blitq_commit startuje blit, jesli blitter stoi; zakonczenie blitu (przerwanie BLIT, haczyk
;     IRQH_BLIT -> blitq_irq) startuje nastepny wpis. CPU w tym czasie liczy dalej (rownolegle z blitterem).
;   - OPROZNIANIE (blitq_drain): przerwanie BLIT wylaczone, odpytywanie DMACONR, BLTPRI na czas czekania.
; Wspolna regula: bq_busy = 1 od startu blitu z kolejki do jego zakonczenia (zdejmuje ja blitq_irq albo drain).
; Rejestr a6 = CUSTOM we wszystkich procedurach (poza blitq_alloc). Przerwania musza byc wlaczone podczas
; blitq_alloc (czeka na miejsce w pierscieniu).
;
; API:
;   blitq_init                  zeruje kolejke i statystyki, kasuje zalegle zadanie BLIT
;   blitq_alloc                 -> a0 = wpis do wypelnienia (czeka, gdy pierscien pelny)
;   blitq_commit  d0.w = koszt  zatwierdza wpis z blitq_alloc (a0 niepotrzebne), startuje blitter jesli wolny
;   blitq_copy    a0 = zrodlo A, a1 = cel D, d0.w = szerokosc (slowa, 1-63), d1.w = wysokosc (wiersze, 1-1024),
;                 d2.w = modulo (A i D, bajty); kopia A -> D ($09F0), zatwierdza wpis
;   blitq_irq                   haczyk IRQH_BLIT (a6 = CUSTOM; niszczy d0-d1/a0-a1)
;   blitq_drain                 czeka az kolejka i blitter beda puste
;   blitq_stats_reset           zeruje licznik blitow i slotow (bq_stat_count/bq_stat_slots)
; Statystyki (ULONG, bss): bq_stat_count (liczba wystartowanych blitow), bq_stat_slots (suma kosztow) - TYLKO w buildzie
; DEBUG (-DDEBUG=1); bez DEBUG pozostaja zerami (kod statystyk nie jest generowany).

        include "render.i"
        include "macros.i"

        xdef    blitq_init, blitq_alloc, blitq_commit, blitq_copy, blitq_irq, blitq_drain, blitq_stats_reset
        xref    dbg_puts
        xdef    blitq_exclusive, blitq_exclusive_end
        xdef    bq_stat_count, bq_stat_slots

        section code,code

; ----------------------------------------------------------------------
; blitq_init - zerowanie kolejki
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0
;   Algorytm: head = tail = 0, busy = 0, statystyki 0; kasuje zalegle zadanie BLIT (moze przyjsc przed
;   pierwszym blitem po wlaczeniu INTENA), zeby haczyk nie zobaczyl cudzego zakonczenia.
; ----------------------------------------------------------------------
blitq_init:
        moveq   #0,d0
        move.w  d0,bq_head
        move.w  d0,bq_tail
        move.w  d0,bq_busy
        move.l  d0,bq_stat_count
        move.l  d0,bq_stat_slots
        INTACK  INTF_BLIT
        rts

; ----------------------------------------------------------------------
; blitq_stats_reset - zeruje statystyki (np. na poczatku ramki)
;   Niszczy: d0
; ----------------------------------------------------------------------
blitq_stats_reset:
        moveq   #0,d0
        move.l  d0,bq_stat_count
        move.l  d0,bq_stat_slots
        rts

; ----------------------------------------------------------------------
; blitq_alloc - zwraca wskaznik wolnego wpisu (jeszcze niezatwierdzonego)
;   Wejscie : -   Wyjscie: a0 = wpis (BQ_* offsety)   Niszczy: d0
;   Algorytm: next = tail + 36 (zawiniete); jesli next == head, pierscien pelny: czekaj (przerwanie BLIT zdejmuje
;   wpisy). Koszt 40-60 cykli bez czekania.
; ----------------------------------------------------------------------
blitq_alloc:
        ifd     DEBUG
        tst.b   bq_excl
        bne     bq_fatal                ; asercja: alloc w trakcie wylacznosci blittera
        endc
.again: move.w  bq_tail,d0
        addi.w  #BQ_ENTRY_SIZE,d0
        cmpi.w  #BQ_RING,d0
        blo.s   .nw
        moveq   #0,d0                   ; zawin na poczatek pierscienia
.nw:    cmp.w   bq_head,d0
        beq.s   .again                  ; pelny: czekaj na zdjecie wpisu przez ISR BLIT
        lea     bq_entries,a0
        adda.w  bq_tail,a0              ; (tail < 32768, rozszerzenie znaku bezpieczne)
        rts

; ----------------------------------------------------------------------
; blitq_commit - zatwierdza wpis z blitq_alloc i startuje blitter, jesli stoi
;   Wejscie : a0 = wpis z blitq_alloc, d0.w = koszt w slotach (statystyka), a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d1/a0-a1
;   Algorytm: sekcja krytyczna (sr |= $0700): tail++; jesli bq_busy = 0, bq_start zdejmuje wpis head i startuje.
;   Koszt: ok. 150 cykli (DEBUG +ok. 50) + start blitu (bq_start ok. 366 cykli, tylko gdy blitter byl wolny); hak BLIT ok. 444 cykli.
; ----------------------------------------------------------------------
blitq_commit:
        ifd     DEBUG
        tst.b   bq_excl
        bne     bq_fatal                ; asercja: commit w trakcie wylacznosci blittera
        move.w  d0,BQ_COST(a0)          ; koszt tylko dla statystyk (build DEBUG)
        endc
        move.w  sr,d1
        ori.w   #$0700,sr               ; przerwanie BLIT nie wejdzie w srodek aktualizacji kolejki
        move.w  bq_tail,d0
        addi.w  #BQ_ENTRY_SIZE,d0
        cmpi.w  #BQ_RING,d0
        blo.s   .nw
        moveq   #0,d0
.nw:    move.w  d0,bq_tail
        tst.w   bq_busy
        bne.s   .done                   ; blitter pracuje: nastepny wpis zdejmie ISR
        bsr     bq_start                ; (niszczy d0/a0/a1; d1 = zachowany sr)
.done:  move.w  d1,sr
        rts

; ----------------------------------------------------------------------
; bq_start - zdejmuje wpis head i startuje blitter (wewnetrzna)
;   Wejscie : a6 = CUSTOM; kolejka niepusta (head != tail) i blitter wolny (busy = 0)
;   Niszczy : d0/a0/a1 (d1 nietkniete)
;   Algorytm: head += 36 (zawiniete), busy = 1, statystyki; potem 8 move.l do rejestrow:
;   BLTCMOD..BLTDMOD ($60-$66), BLTCON0..BLTDPT ($40-$57), na koncu BLTSIZE ($58) - zapis startuje blit.
;   Koszt: ok. 366 cykli (8 x move.l + BLTSIZE + obsluga pierscienia).
; ----------------------------------------------------------------------
bq_start:
        move.w  bq_head,d0
        lea     bq_entries,a0
        adda.w  d0,a0
        addi.w  #BQ_ENTRY_SIZE,d0
        cmpi.w  #BQ_RING,d0
        blo.s   .nw
        moveq   #0,d0
.nw:    move.w  d0,bq_head
        move.w  #1,bq_busy
        ifd     DEBUG
        addq.l  #1,bq_stat_count        ; statystyki tylko w buildzie DEBUG (par. 7.4)
        moveq   #0,d0
        move.w  BQ_COST(a0),d0
        add.l   d0,bq_stat_slots
        endc
        lea     BLTCMOD(a6),a1
        move.l  (a0)+,(a1)+             ; BLTCMOD, BLTBMOD
        move.l  (a0)+,(a1)+             ; BLTAMOD, BLTDMOD
        lea     BLTCON0(a6),a1
        move.l  (a0)+,(a1)+             ; BLTCON0, BLTCON1
        move.l  (a0)+,(a1)+             ; BLTAFWM, BLTALWM
        move.l  (a0)+,(a1)+             ; BLTCPT
        move.l  (a0)+,(a1)+             ; BLTBPT
        move.l  (a0)+,(a1)+             ; BLTAPT
        move.l  (a0)+,(a1)+             ; BLTDPT
        move.w  (a0)+,(a1)              ; BLTSIZE ($58): start blitu
        rts

; ----------------------------------------------------------------------
; blitq_irq - haczyk przerwania BLIT (instalowany przez irq_set_hook d0 = IRQH_BLIT)
;   Wejscie : a6 = CUSTOM (ISR potwierdzil INTREQ)   Niszczy: d0-d1/a0-a1
;   Algorytm: jesli blitter nadal zajety (zalegle, cudze zadanie) - nic nie rob, prawdziwe zakonczenie jeszcze
;   przyjdzie; inaczej busy = 0 i jesli kolejka niepusta - start nastepnego wpisu.
; ----------------------------------------------------------------------
; UWAGA (niezmiennik): hak nie robi odczytu-atrapy DMACONR przed btst (blad starych Agnusow dotyczy chwili tuz po
; zapisie BLTSIZE, a hak wchodzi dopiero po przerwaniu BLIT, czyli po zakonczeniu blitu) - bezpieczne, dopoki hak jest
; wolany wylacznie z ISR BLIT i nie startuje blitu przed sprawdzeniem.
blitq_irq:
        btst    #DMAB_BLTDONE-8,DMACONR(a6)
        bne.s   .rts                    ; BBUSY: zakonczenie jeszcze nie nastapilo
        move.w  #0,bq_busy
        move.w  bq_head,d0
        cmp.w   bq_tail,d0
        beq.s   .rts
        bsr     bq_start
.rts:   rts

; ----------------------------------------------------------------------
; blitq_drain - czeka na oproznienie kolejki i blittera (tryb odpytywania)
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Algorytm: INTENA clr BLIT (ISR nie dotyka kolejki), BLTPRI (CPU tylko czeka), petla: WAITBLIT,
;   busy = 0, jesli kolejka niepusta bq_start, az do pustej. Na koncu BLTPRI clr, kasowanie zadania BLIT
;   i ponowne wlaczenie INTENA BLIT.
; ----------------------------------------------------------------------
blitq_drain:
        move.w  #INTF_BLIT,INTENA(a6)   ; clr: przerwanie BLIT wylaczone
        ifne    DRAIN_BLTPRI
        move.w  #DMAF_SETCLR|DMAF_BLITHOG,DMACON(a6)
        endc
.lp:    WAITBLIT
        move.w  #0,bq_busy
        move.w  bq_head,d0
        cmp.w   bq_tail,d0
        beq.s   .end
        bsr     bq_start
        bra.s   .lp
.end:   ifne    DRAIN_BLTPRI
        move.w  #DMAF_BLITHOG,DMACON(a6)
        endc
        INTACK  INTF_BLIT
        move.w  #INTF_SETCLR|INTF_BLIT,INTENA(a6)
        rts

; ----------------------------------------------------------------------
; blitq_copy - kolejkuje kopie prostokata A -> D
;   Wejscie : a0 = zrodlo, a1 = cel, d0.w = szerokosc w slowach (1-63), d1.w = wysokosc w wierszach (1-1024),
;             d2.w = modulo A i D w bajtach, a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2 zachowane)
;   Algorytm: BLTCON0 = $09F0, maski $FFFF, BLTSIZE = (h << 6) | w; koszt = w * h * 2 slotow.
; ----------------------------------------------------------------------
blitq_copy:
        movem.l d2-d4/a2-a3,-(sp)
        movea.l a0,a2
        movea.l a1,a3
        move.w  d0,d3                   ; szerokosc
        move.w  d1,d4                   ; wysokosc
        bsr     blitq_alloc             ; a0 = wpis (niszczy d0)
        move.w  d2,BQ_AMOD(a0)
        move.w  d2,BQ_DMOD(a0)
        move.l  #BLT_COPY_CON0<<16,BQ_CON0(a0) ; BLTCON0 = $09F0, BLTCON1 = 0
        moveq   #-1,d0
        move.l  d0,BQ_AFWM(a0)          ; BLTAFWM = BLTALWM = $FFFF
        move.l  a2,BQ_APT(a0)
        move.l  a3,BQ_DPT(a0)
        move.w  d4,d0
        lsl.w   #6,d0                   ; h << 6 (1024 -> 0 = 1024 wierszy)
        or.w    d3,d0
        move.w  d0,BQ_SIZE(a0)
        ifd     DEBUG
        mulu.w  d3,d4                   ; slowa (tylko dla statystyk)
        add.l   d4,d4                   ; sloty (2 na slowo)
        move.w  d4,d0
        endc
        bsr     blitq_commit
        movem.l (sp)+,d2-d4/a2-a3
        rts

        section bss,bss
        even
bq_head:        ds.w    1               ; przesuniecie (B) wpisu do zdjecia
bq_tail:        ds.w    1               ; przesuniecie (B) pierwszego wolnego wpisu
bq_busy:        ds.w    1               ; 1 = blit z kolejki w toku
bq_excl:        ds.b    2               ; DEBUG: 1 = blitter na wylacznosc CPU (blitq_exclusive)
bq_stat_count:  ds.l    1
bq_stat_slots:  ds.l    1
bq_entries:     ds.b    BQ_RING

        section code,code
        ifd     DEBUG
; bq_fatal - asercja DEBUG: komunikat na port szeregowy, czerwony ekran, stop
bq_fatal:
        move.w  #$2700,sr
        lea     t_bqexcl(pc),a0
        bsr     dbg_puts
        ifd     WHDLOAD
        xref    whd_fail_cfg
        jmp     whd_fail_cfg            ; WHDLoad: powrot do systemu zamiast petli
        endc
        move.w  #$0f00,CUSTOM+COLOR00
        bra.s   *
t_bqexcl: dc.b  'BLITQ FATAL: commit/copy w trakcie blitq_exclusive',10,0
        even
        endc
; ----------------------------------------------------------------------
; blitq_exclusive - przejmuje blitter na wylacznosc CPU (do blitow bez kolejki)
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Algorytm: blitq_drain (kolejka pusta, blitter wolny), potem INTENA clr BLIT - zakonczenie blitow CPU nie wywoluje ISR.
;   Para z blitq_exclusive_end. Miedzy nimi nie wolno wolac blitq_commit/blitq_copy.
; ----------------------------------------------------------------------
blitq_exclusive:
        ifd     DEBUG
        move.b  #1,bq_excl              ; DEBUG: blitq_alloc/commit w trakcie wylacznosci = blad (asercja)
        endc
        bsr     blitq_drain
        move.w  #INTF_BLIT,INTENA(a6)   ; clr: bez przerwan BLIT az do _end
        rts

; ----------------------------------------------------------------------
; blitq_exclusive_end - konczy wylacznosc: czeka na blit, kasuje zadanie BLIT, wlacza przerwanie
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: nic (flagi tak)
; ----------------------------------------------------------------------
blitq_exclusive_end:
        ifd     DEBUG
        move.b  #0,bq_excl
        endc
        WAITBLIT
        INTACK  INTF_BLIT
        move.w  #INTF_SETCLR|INTF_BLIT,INTENA(a6)
        rts
