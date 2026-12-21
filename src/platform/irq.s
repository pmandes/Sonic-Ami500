; irq.s - szkielet obslugi przerwan (WP-P1), plan-platforma.md par. 3 (tabela przerwan)
;
; Zasady kazdego ISR (AGENTS.md par. 6): movem.l uzywanych rejestrow, zrodlo z INTREQR & INTENAR,
; potwierdzenie w INTREQ DWA razy (INTACK), rte. Profil OCS nie dotyka rejestrow ECS/AGA.
;
; Poziom 1 (TBE/DSKBLK/SOFTINT)  - wylaczony w INTENA; ISR tylko kasuje zadania (anty-burza)
; Poziom 2 (PORTS: CIA-A)        - klawiatura SP, timer A; haczyk irq_hook_ports (WP-P7)
; Poziom 3 (VERTB, BLIT, COPER)  - VERTB przed BLIT: liczy ramki, haczyk irq_hook_vertb;
;                                  BLIT: haczyk irq_hook_blit (WP-P3: pompa kolejki blitow)
; Poziomy 4, 5, 6               - wylaczone; ISR kasuja zadania (poziom 6 dodatkowo ICR CIA-B)
; Poziom 7 i przerwanie falszywe - rte
;
; Haczyki: wektory w RAM (irq_hook_tab: VERTB, BLIT, PORTS), domyslnie irq_rts. Instalacja: irq_set_hook
;   (d0 = IRQH_VERTB/BLIT/PORTS, a0 = procedura albo 0). ISR zachowuje d0-d2/a0-a1/a6 i wola haczyk przez jsr (a0);
;   wejscie haczyka: a6 = CUSTOM, wolno niszczyc d0-d1/a0-a1, koniec rts; PORTS: d0.b = ICR CIA-A (zrodlo juz skasowane).
;   Dzieki temu pakiety P3/P5/P7/P8 nie edytuja irq.s.

        include "platform.i"
        include "macros.i"

        xdef    irq_spur, irq_l1, irq_l2, irq_l3, irq_l4, irq_l5, irq_l6, irq_l7
        xdef    irq_set_hook, irq_get_hook, irq_hook_tab, irq_rts, vbl_count

        section code,code

; ----------------------------------------------------------------------
; irq_spur / irq_l7 - przerwanie falszywe i NMI: nic do potwierdzenia
; ----------------------------------------------------------------------
irq_spur:
irq_l7:
        rte

; ----------------------------------------------------------------------
; irq_l1 - poziom 1 (TBE, DSKBLK, SOFTINT): wylaczone w INTENA, ISR tylko kasuje
; Niszczy: nic. Adresy bezwzgledne (a6 nie jest zalozone).
; ----------------------------------------------------------------------
irq_l1:
        move.w  #INTF_TBE|INTF_DSKBLK|INTF_SOFTINT,CUSTOM+INTREQ
        move.w  #INTF_TBE|INTF_DSKBLK|INTF_SOFTINT,CUSTOM+INTREQ   ; drugi zapis: zgodnosc z szybkimi CPU
        rte

; ----------------------------------------------------------------------
; irq_l2 - poziom 2: PORTS (CIA-A: klawiatura SP, timer A handshake)
; Wejscie: -   Niszczy: nic
; Algorytm: odczyt CIA-A ICR (kasuje zrodlo CIA; bity w d0), haczyk, potem INTACK PORTS.
; Kolejnosc ma znaczenie: ack INTREQ przed skasowaniem ICR zostawilby zadanie aktywne.
; ----------------------------------------------------------------------
irq_l2:
        movem.l d0-d1/a0-a1/a6,-(sp)
        lea     CUSTOM,a6
        move.w  INTREQR(a6),d0
        and.w   INTENAR(a6),d0          ; zrodlo aktywne i uzbrojone?
        btst    #INTB_PORTS,d0
        beq.s   .nop
        move.b  CIAA+CIAICR,d0          ; odczyt = skasowanie zrodla w CIA-A
        movea.l irq_hook_tab+IRQH_PORTS,a0
        jsr     (a0)                    ; haczyk PORTS (d0.b = ICR)
        INTACK  INTF_PORTS
.nop:
        movem.l (sp)+,d0-d1/a0-a1/a6
        rte

; ----------------------------------------------------------------------
; irq_l3 - poziom 3: VERTB (punkt ramki), BLIT, COPER
; Wejscie: -   Niszczy: nic (zachowuje d0-d2/a0-a1/a6)
; Algorytm: d2 = INTREQR & INTENAR; VERTB (kasuj, vbl_count++, haczyk), potem BLIT (kasuj, haczyk),
;   potem COPER (tylko kasuj; rezerwa na punkt rastra). Zrodlo nieuzbrojone nie wchodzi do d2.
; Koszt: ok. 150 cykli narzutu + haczyki.
; ----------------------------------------------------------------------
irq_l3:
        movem.l d0-d2/a0-a1/a6,-(sp)
        lea     CUSTOM,a6
        move.w  INTREQR(a6),d2
        and.w   INTENAR(a6),d2          ; zadania aktywne i uzbrojone
        btst    #INTB_VERTB,d2
        beq.s   .novb
        INTACK  INTF_VERTB              ; najpierw kasowanie: kolejny VBlank za 20 ms
        addq.l  #1,vbl_count            ; licznik ramek
        movea.l irq_hook_tab+IRQH_VERTB,a0
        jsr     (a0)                    ; haczyk VERTB (publikacja, paleta, wejscie, audio - WP-P3/P5/P7/P8)
.novb:  move.w  INTREQR(a6),d2           ; E0-D: ponowny odczyt po haku VERTB - hak (bgl_to_map) moze oddac sterowanie mapie, a wznowienie
        and.w   INTENAR(a6),d2          ;   tego przerwania nastapi dopiero po wielu ramkach; stare d2 skasowaloby (INTACK) nowe zadanie BLIT/COPER
        btst    #INTB_BLIT,d2
        beq.s   .nobl
        INTACK  INTF_BLIT
        movea.l irq_hook_tab+IRQH_BLIT,a0
        jsr     (a0)                    ; haczyk BLIT (pompa kolejki blitow, WP-P3)
.nobl:  btst    #INTB_COPER,d2
        beq.s   .noco
        INTACK  INTF_COPER              ; rezerwa
.noco:  movem.l (sp)+,d0-d2/a0-a1/a6
        rte

; ----------------------------------------------------------------------
; irq_l4 / irq_l5 / irq_l6 - wylaczone w INTENA; ISR tylko kasuja zadania (anty-burza)
; ----------------------------------------------------------------------
irq_l4:                                 ; AUD0-AUD3
        move.w  #INTF_AUD0|INTF_AUD1|INTF_AUD2|INTF_AUD3,CUSTOM+INTREQ
        move.w  #INTF_AUD0|INTF_AUD1|INTF_AUD2|INTF_AUD3,CUSTOM+INTREQ
        rte
irq_l5:                                 ; RBF, DSKSYNC
        move.w  #INTF_RBF|INTF_DSKSYNC,CUSTOM+INTREQ
        move.w  #INTF_RBF|INTF_DSKSYNC,CUSTOM+INTREQ
        rte
irq_l6:                                 ; EXTER (CIA-B): najpierw skasuj ICR CIA-B
        ifd     PERF_SAMPLE
        bra     ps_isr                  ; profil probkowany (spike #15): timer A CIA-B
        endc
        move.l  d0,-(sp)
        move.b  CIAB+CIAICR,d0
        move.l  (sp)+,d0
        move.w  #INTF_EXTER,CUSTOM+INTREQ
        move.w  #INTF_EXTER,CUSTOM+INTREQ
        rte

        ifd     PERF_SAMPLE
; ======================================================================
; PERF_SAMPLE (tylko DEBUG, spike #15, docs/spike-wydajnosc.md): profil probkowany bez zmian w kodzie gry.
;   Timer A CIA-B (przerwanie poziomu 6, wyzsze niz VERTB/BLIT) co PS_PERIOD taktow E (709 379 Hz PAL; 599 taktow = 23,7 probki
;   na ramke, okres niewspolmierny z ramka) zapisuje, gdzie byl procesor i czy blitter pracowal:
;     ps_idle[k]  PC w kubelku k (64 B kodu od sec_code), BBUSY = 0   - procesor liczy, blitter stoi
;     ps_busy[k]  PC w kubelku k, BBUSY = 1, poza petla czekania      - procesor liczy rownolegle z blitterem
;     ps_wait[k/8] PC w petli WAITBLIT (rozkaz btst #6,DMACONR(a6) / bne.s) - procesor czeka na blitter
;   PC spoza hunka kodu trafia do ostatniego kubelka. Petla czekania rozpoznawana po kodzie rozkazu pod PC ($082E .. $0002 albo
;   bne.s $66F8 poprzedzony tym btst), wiec nie wymaga znacznikow w kodzie gry.
;   Koszt probki: ok. 44 (wejscie w wyjatek) + ok. 190 cykli = ok. 0,5 linii; 23,7 probki na ramke = ok. 12 linii na ramke (ok. 4%).
;   API: ps_start (wlacza timer), ps_stop, ps_dump (wiersze "PS k idle busy" i "PW k wait" hex przez port szeregowy; tylko niezerowe).
;   Odpowiednik w oryginale SMS: brak (narzedzie pomiarowe).
; ======================================================================
PS_PERIOD       equ 599                 ; takty E miedzy probkami
PS_SHIFT        equ 6                   ; kubelek 64 B
PS_NB           equ 1152                ; 1152 * 64 = 73 728 B kodu (hunk kodu DEBUG ok. 71 KB)
PS_NW           equ PS_NB/8
        xdef    ps_start, ps_stop, ps_dump
        xref    sec_code, dbg_hex16, dbg_putc, dbg_nl

; ps_isr - probka (wejscie z wektora poziomu 6). Niszczy: nic. Ramka wyjatku: SR.w, PC.l (68000; na 68010+ PC tez pod 2(sp)).
;   BBUSY czytany PIERWSZYM rozkazem: przy pracujacym blitterze kazdy dostep procesora do magistrali czeka do 3 slotow, wiec odczyt
;   po prologu (kilkadziesiat dostepow) trafialby juz po koncu krotkiego blitu (pierwsza wersja zanizala "licz+blit" i "czeka").
;   Petla WAITBLIT rozpoznawana niezaleznie od BBUSY (procesor w petli = czekal w chwili przerwania).
ps_isr: btst    #DMAB_BLTDONE-8,CUSTOM+DMACONR
        sne     ps_bb                   ; $FF = blitter pracowal w chwili probki (sne i movem nie zmieniaja flag, ale move.b ICR tak)
        movem.l d0/a0-a1,-(sp)          ; 12 B: PC przerwanego kodu pod 14(sp)
        move.b  CIAB+CIAICR,d0          ; odczyt = skasowanie zrodla w CIA-B
        move.w  #INTF_EXTER,CUSTOM+INTREQ
        move.w  #INTF_EXTER,CUSTOM+INTREQ   ; drugi zapis: zgodnosc z szybkimi CPU
        movea.l 14(sp),a0               ; PC
        move.l  a0,d0
        sub.l   #sec_code,d0            ; przesuniecie w hunku kodu
        lsr.l   #PS_SHIFT,d0
        cmp.l   #PS_NB-1,d0
        bls.s   .in
        move.w  #PS_NB-1,d0             ; poza kodem (nie powinno wystapic)
        bra.s   .idle
.in:    cmp.w   #$082e,(a0)             ; btst #n,d16(a6): PC na tescie petli WAITBLIT?
        bne.s   .nb
        cmp.w   #DMACONR,4(a0)
        beq.s   .wait
.nb:    cmp.w   #$66f8,(a0)             ; bne.s do btst 8 B wczesniej (druga instrukcja petli)
        bne.s   .cpu
        cmp.w   #$082e,-6(a0)
        bne.s   .cpu
.wait:  lsr.w   #3,d0
        add.w   d0,d0
        lea     ps_wait,a1
        addq.w  #1,0(a1,d0.w)
        bra.s   .out
.cpu:   tst.b   ps_bb
        beq.s   .idle                   ; blitter stal
        add.w   d0,d0
        lea     ps_busy,a1
        addq.w  #1,0(a1,d0.w)
        bra.s   .out
.idle:  add.w   d0,d0
        lea     ps_idle,a1
        addq.w  #1,0(a1,d0.w)
.out:   movem.l (sp)+,d0/a0-a1
        rte

; ps_start - zeruje tablice (tylko przy pierwszym wywolaniu) i wlacza timer A CIA-B w trybie ciaglym. Niszczy: d0/a0
ps_start:
        tst.b   ps_on
        bne.s   .rts
        tst.b   ps_init
        bne.s   .go
        lea     ps_idle,a0
        move.w  #PS_NB*2+PS_NW-1,d0
.z:     clr.w   (a0)+
        dbf     d0,.z
        move.b  #1,ps_init
.go:    move.b  #1,ps_on
        move.b  #$7f,CIAB+CIAICR        ; maska: wszystkie zrodla CIA-B wylaczone
        move.b  #PS_PERIOD&$ff,CIAB+CIATALO
        move.b  #PS_PERIOD>>8,CIAB+CIATAHI
        move.b  #$81,CIAB+CIAICR        ; SET | TA
        move.b  #$11,CIAB+CIACRA        ; LOAD | START, tryb ciagly
        move.w  #INTF_SETCLR|INTF_EXTER,CUSTOM+INTENA
.rts:   rts

; ps_stop - zatrzymuje probkowanie. Niszczy: nic
ps_stop:
        clr.b   ps_on
        move.w  #INTF_EXTER,CUSTOM+INTENA
        move.b  #$7f,CIAB+CIAICR
        move.b  #0,CIAB+CIACRA
        rts

; ps_dump - wypisuje niezerowe kubelki: "PS kkkk iiii bbbb" (idle, busy) i "PW kkkk wwww". Niszczy: d0-d1/a0-a1
ps_dump:
        bsr.s   ps_stop
        lea     ps_idle,a0
        lea     ps_busy,a1
        moveq   #0,d1
.l:     move.w  (a0)+,d0
        or.w    (a1),d0
        beq.s   .nx
        moveq   #'P',d0
        bsr     dbg_putc
        moveq   #'S',d0
        bsr     dbg_putc
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  d1,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  -2(a0),d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  (a1),d0
        bsr     dbg_hex16
        bsr     dbg_nl
.nx:    addq.l  #2,a1
        addq.w  #1,d1
        cmp.w   #PS_NB,d1
        blo.s   .l
        lea     ps_wait,a0
        moveq   #0,d1
.w:     move.w  (a0)+,d0
        beq.s   .wn
        moveq   #'P',d0
        bsr     dbg_putc
        moveq   #'W',d0
        bsr     dbg_putc
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  d1,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        move.w  -2(a0),d0
        bsr     dbg_hex16
        bsr     dbg_nl
.wn:    addq.w  #1,d1
        cmp.w   #PS_NW,d1
        blo.s   .w
        rts
        endc

; ----------------------------------------------------------------------
; irq_rts - domyslny haczyk (nic nie robi)
; ----------------------------------------------------------------------
irq_rts:
        rts

; ----------------------------------------------------------------------
; irq_set_hook - instaluje procedure haczyka
;   Wejscie : d0 = IRQH_VERTB / IRQH_BLIT / IRQH_PORTS, a0 = procedura (rts na koncu) albo 0 = domyslna irq_rts
;   Niszczy : nic (a0 niezmienione). Zapis jednego dlugiego slowa jest atomowy wzgledem przerwan.
; ----------------------------------------------------------------------
irq_set_hook:
        movem.l d0-d1/a1,-(sp)
        lea     irq_hook_tab,a1
        ext.l   d0
        adda.l  d0,a1                   ; a1 = wpis tablicy
        move.l  a0,d1
        bne.s   .set
        move.l  #irq_rts,d1             ; 0 = domyslny haczyk
.set:   move.l  d1,(a1)
        movem.l (sp)+,d0-d1/a1
        rts

; ----------------------------------------------------------------------
; irq_get_hook - zwraca aktualna procedure haczyka (do tworzenia lancucha)
;   Wejscie : d0 = IRQH_*   Wyjscie: a0 = procedura   Niszczy: a0
; ----------------------------------------------------------------------
irq_get_hook:
        movem.l d0/a1,-(sp)
        lea     irq_hook_tab,a1
        ext.l   d0
        adda.l  d0,a1
        movea.l (a1),a0
        movem.l (sp)+,d0/a1
        rts

        section data,data
        even
irq_hook_tab:   dc.l    irq_rts,irq_rts,irq_rts   ; VERTB, BLIT, PORTS (relokowane przez loader)

        section bss,bss
vbl_count:      ds.l    1               ; licznik ramek (ISR VERTB); odczyt move.l jest atomowy
        ifd     PERF_SAMPLE
ps_idle:        ds.w    PS_NB           ; kolejnosc idle, busy, wait: ps_start zeruje je jednym przebiegiem
ps_busy:        ds.w    PS_NB
ps_wait:        ds.w    PS_NW
ps_on:          ds.b    1
ps_init:        ds.b    1
ps_bb:          ds.b    1               ; BBUSY z chwili probki
        even
        endc
