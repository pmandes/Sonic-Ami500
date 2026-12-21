; =====================================================================
; bgload.s - ladowanie aktu w tle mapy swiata (E0-D, docs/pelna-gra.md par. 1.5, decyzja D5)
;
; Mapa swiata zostaje zwyklym kodem (frame_wait, MWAIT w titleflow.s), a act_load (B; blokujacy, z wlaczonymi przerwaniami)
; idzie na DRUGIM STOSIE jako drugi "watek" (koroutyna):
;   - watek mapy (glowny): jego frame_wait nie robi `stop`, tylko bgl_yield: zapisuje kontekst na swoim stosie i wznawia ladowanie;
;   - watek ladowania: act_load, przerywany normalnymi przerwaniami;
;   - hak VERTB (frame_vblank, PO audio_tick) wola bgl_to_map, gdy przerwany byl watek ladowania: zapisuje jego kontekst (rejestry,
;     SR i adres powrotu do irq_l3) na drugim stosie i wznawia watek mapy tuz za bgl_yield; mapa wykonuje prace JEDNEJ ramki
;     (zmierzone maks. 76 linii) i znow oddaje sterowanie w frame_wait. Po wznowieniu watku ladowania hak wraca do irq_l3, ktory
;     konczy przerwanie (BLIT/COPER wg zapamietanego d2) i robi rte do przerwanego kodu ladowania.
; Wszystkie zapisane konteksty maja ten sam ksztalt: [d0-d7/a0-a6][SR.w][PC.l]; wznowienie = movem + `move.w (sp)+,sr` + rts.
; UWAGA (68010+): NIE uzywamy rte. Ramka wyjatku 68000 ma 6 B, a 68010+ oczekuje 8 B (slowo formatu/offsetu wektora), wiec rte na
; naszym 6-bajtowym kontekscie zdjeloby za duzo i skoczylo w smieci (A1200: CRASH vec=2C). Zamiast tego `move.w (sp)+,sr` + `rts`
; dziala jednakowo na wszystkich CPU. Brak atomowosci (SR i PC zdejmowane osobno) jest bezpieczny:
;   - powrot do mapy odtwarza SR = $2700 (bgl_yield zapisuje SR juz po ori #$0700), wiec nic nie przerwie miedzy move a rts;
;   - ladowanie wznowione z bgl_to_map ma SR z wnetrza ISR (IPL 3): przerwania poziomu <= 3 sa maskowane, a ewentualne wyzsze
;     odkladaja ramke na stos ladowania (sp juz wskazuje poprawny stos) i wracaja przed rts;
;   - start watku (SR_THREAD, IPL 0) moze zostac przerwany miedzy move a rts: wtedy bgl_cur = 1, sp wskazuje stos ladowania
;     z nietknietym PC na wierzchu, a hak VERTB zapisze taki kontekst i po wznowieniu rts trafi dalej do bgl_entry.
; Nie ma stop/zmian SR w sciezce "watku mapy" poza ori #$0700 w bgl_yield. VERTB nie zagniezdza sie: w czasie pracy mapy (bgl_cur = 0)
; hak widzi bgl_cur = 0 i zwyczajnie wraca. Mapa dziala z IPL 0 (SR odtwarzany przez frame_wait), wiec inne przerwania (BLIT, CIA)
; sa obslugiwane normalnie; watek ladowania "znosi" ramke mapy jako przerwe do ~100 linii na poziomie 3 (kontrakt act_load).
;
; Ziarno RNG nie zalezy od czasu ladowania: liczy je titleflow.s ze stalych liczb IRQ i M (iteracja mapy z przyciskiem).
;
; Publiczne:
;   bgl_start     d0.w = g_level: przygotowuje watek ladowania (rusza przy pierwszym bgl_yield/frame_wait)   Niszczy: d0-d1/a0
;   bgl_sleep     zamiast `stop #SR_SUPER` w frame_wait*: bez ladowania zwykly stop, z ladowaniem bgl_yield. Wolany z SR = $2700. Wraca z SR != $2700 albo $2700 (wolajacy ustawia SR sam)
;   bgl_to_map    ogon haka VERTB (po audio_tick): przelacza na mape, gdy przerwany byl watek ladowania
;   bgl_active    bajt: 1 od bgl_start do konca act_load;  bgl_done: 1 po zakonczeniu;  bgl_result: .l wynik act_load (0 ok, ujemny = blad)
; =====================================================================

        include "platform.i"
        include "macros.i"

        xref    act_load
        xdef    bgl_start, bgl_sleep, bgl_yield, bgl_to_map, bgl_active, bgl_done, bgl_result, bgl_cur

BGL_STACK       equ 2048                ; drugi stos (watek ladowania + ramki przerwan na nim; kontrakt B: 1 KiB wystarcza dla act_load)
SR_THREAD       equ $2000               ; SR watku ladowania: tryb nadzorcy, IPL 0

        section code,code

; ----------------------------------------------------------------------
; bgl_start - tworzy kontekst poczatkowy watku ladowania (ksztalt kontekstu: rejestry zerowe, a6 = CUSTOM, SR = SR_THREAD, PC = bgl_entry)
;   Wejscie : d0.w = g_level   Wyjscie: -   Niszczy: d0-d1/a0
;   Watek rusza dopiero przy pierwszym bgl_yield (czyli w pierwszym frame_wait mapy po wywolaniu).
; ----------------------------------------------------------------------
bgl_start:
        move.w  d0,bgl_level
        clr.l   bgl_result
        clr.b   bgl_done
        clr.b   bgl_cur
        lea     bgl_stack+BGL_STACK,a0
        move.l  #bgl_entry,-(a0)        ; PC
        move.w  #SR_THREAD,-(a0)        ; SR
        moveq   #15-1,d1
.z:     clr.l   -(a0)                   ; d0-d7, a0-a6 = 0
        dbf     d1,.z
        move.l  #CUSTOM,14*4(a0)        ; a6 = CUSTOM (ostatni z rejestrow w ramce)
        move.l  a0,bgl_load_sp
        move.b  #1,bgl_active
        rts

; ----------------------------------------------------------------------
; bgl_entry - watek ladowania: act_load(g_level), wynik, oddanie sterowania mapie na stale
;   Wejscie (po wznowieniu z bgl_yield): SR = SR_THREAD, regs zerowe, a7 = drugi stos. Nie wraca: konczy `move sr + rts` do watku mapy (jego kontekst
;   zapisany przez ostatni bgl_yield).
; ----------------------------------------------------------------------
bgl_entry:
        moveq   #0,d0
        move.w  bgl_level,d0
        jsr     act_load                ; d0.l = 0 / kod bledu
        move.l  d0,bgl_result
        ori.w   #$0700,sr               ; od teraz bez przerwan: koniec watku
        move.b  #1,bgl_done
        clr.b   bgl_active
        clr.b   bgl_cur
        movea.l bgl_main_sp,sp
        movem.l (sp)+,d0-d7/a0-a6
        move.w  (sp)+,sr                ; SR = $2700 (zapisany po ori w bgl_yield)
        rts                             ; watek mapy wznowiony za swoim bgl_yield (frame_wait sam ustawia SR)

; ----------------------------------------------------------------------
; bgl_sleep - uspienie watku mapy do nastepnego przerwania (zamiennik `stop #SR_SUPER`)
;   Wejscie : SR = $2700 (jak w frame_wait)   Niszczy: nic (bez ladowania: stop z SR_SUPER; z ladowaniem: bgl_yield)
; ----------------------------------------------------------------------
bgl_sleep:
        tst.b   bgl_active
        bne.s   bgl_yield               ; ogon: powrot do wolajacego bgl_sleep
        stop    #SR_SUPER
        rts

; ----------------------------------------------------------------------
; bgl_yield - watek mapy oddaje sterowanie ladowaniu; wraca, gdy hak VERTB przelaczy z powrotem (albo ladowanie sie skonczylo)
;   Wejscie : bsr; a6 itd. dowolne   Wyjscie: wszystkie rejestry bez zmian, SR = $2700 (wolajacy ustawia SR)
;   Algorytm: zapis [d0-d7/a0-a6][SR][PC] na stosie mapy, bgl_main_sp, bgl_cur = 1, wznowienie watku ladowania (movem + move sr + rts, bez rte: ramka 68010+ ma 8 B).
; ----------------------------------------------------------------------
bgl_yield:
        ori.w   #$0700,sr               ; atomowo wzgledem przerwan (bgl_cur i zamiana stosow)
        move.w  sr,-(sp)                ; SR nad adresem powrotu (kontekst [SR][PC])
        movem.l d0-d7/a0-a6,-(sp)
        move.l  sp,bgl_main_sp
        move.b  #1,bgl_cur
        movea.l bgl_load_sp,sp
        movem.l (sp)+,d0-d7/a0-a6
        move.w  (sp)+,sr                ; SR watku ladowania (IPL 3 z ISR albo SR_THREAD przy starcie)
        rts                             ; PC zapisany przez bgl_to_map (irq_l3) albo bgl_entry

; ----------------------------------------------------------------------
; bgl_to_map - ogon haka VERTB: gdy w chwili przerwania dzialal watek ladowania (bgl_cur = 1), przelacza na watek mapy; inaczej rts
;   Wejscie : stos: adres powrotu do irq_l3 (hak wolany jsr); SR = IPL 3 (wnetrze ISR)   Wyjscie: rts do irq_l3 (po wznowieniu ladowania)
;   Koszt   : bez ladowania ok. 16 cykli; przelaczenie ok. 400 cykli (2 x movem 15 rejestrow)
; ----------------------------------------------------------------------
bgl_to_map:
        tst.b   bgl_cur
        beq.s   .no
        move.w  sr,-(sp)
        movem.l d0-d7/a0-a6,-(sp)
        move.l  sp,bgl_load_sp
        clr.b   bgl_cur
        movea.l bgl_main_sp,sp
        movem.l (sp)+,d0-d7/a0-a6
        move.w  (sp)+,sr                ; SR = $2700 z bgl_yield
        rts                             ; do watku mapy za jego bgl_yield
.no:    rts

        section bss,bss
        even
bgl_main_sp:    ds.l    1               ; zapisany SP watku mapy (w bgl_yield)
bgl_load_sp:    ds.l    1               ; zapisany SP watku ladowania
bgl_result:     ds.l    1
bgl_level:      ds.w    1
bgl_cur:        ds.b    1               ; 1 = teraz dziala watek ladowania
bgl_active:     ds.b    1
bgl_done:       ds.b    1
        even
bgl_stack:      ds.b    BGL_STACK
