; boottime.s - pomiar czasu zimnego startu w czasie Amigi (WP-P2b), TYLKO test: kompilowany przy -DBOOT_TIME=1
;
; Bez BOOT_TIME plik jest pusty (release bez zmian). Z BOOT_TIME (SONIC_DEFINES=BOOT_TIME, mozna bez DEBUG = release z serialem)
; znaczniki BTMARK "nazwa" (include/platform.i) wypisuja na port szeregowy wiersz:
;       BT <nazwa> tod=<N> ms=<N*20> vbl=<licznik VBlank od startu programu>
; tod = licznik TOD CIA-A (24 bity, 8520: zwykly licznik impulsow VSYNC, PAL 50 Hz = 20 ms); punkt zerowy: patrz
; docs/plan-platforma.md "Wykonanie WP-P2b" (wiersz boot_entry = TOD przy wejsciu do bootblocka); vbl = vbl_count z irq.s (0 przed wlaczeniem przerwan).
; Czas = tod*20 ms (rozdzielczosc 20 ms). Znaczniki: start programu (startup.s), koniec disk_init (loader.s),
; koniec zasobow (assets.s); znacznik pierwszej ramki - do wpisania w petli gry (opis w raporcie WP-P2b).

        include "platform.i"
        include "macros.i"

        ifd     BOOT_TIME

        xref    vbl_count
        xref    dbg_puts, dbg_dec32, dbg_nl
        xdef    bt_mark, bt_mark_val, bt_boot_tod

        section code,code

; ----------------------------------------------------------------------
; bt_mark - wypisuje wiersz znacznika czasu
;   Wejscie : a0 = nazwa (zakonczona zerem)
;   Wyjscie : -   Niszczy: nic (rejestry zachowane, flagi tak)
;   Algorytm: odczyt TOD CIA-A: zapis zatrzasku przy odczycie TODHI, potem MID i LOW (odczyt LOW zwalnia zatrzask);
;             tod*20 = tod*16 + tod*4; wydruk przez dbg_* (dziala takze przed wlaczeniem przerwan).
; ----------------------------------------------------------------------
bt_mark:
        movem.l d0-d3/a0-a1,-(sp)
        movea.l a0,a1                   ; a1 = nazwa
        lea     CIAA,a0
        moveq   #0,d2
        move.b  CIATODHI(a0),d2         ; starszy bajt (zatrzask)
        lsl.l   #8,d2
        move.b  CIATODMID(a0),d2
        lsl.l   #8,d2
        move.b  CIATODLOW(a0),d2        ; d2 = tod (ramki PAL)
        bra.s   bt_print

; ----------------------------------------------------------------------
; bt_mark_val - jak bt_mark, ale z gotowa wartoscia TOD (np. zapamietana przez bootblock)
;   Wejscie : a0 = nazwa, d0 = tod   Niszczy: nic
; ----------------------------------------------------------------------
bt_mark_val:
        movem.l d0-d3/a0-a1,-(sp)
        movea.l a0,a1
        move.l  d0,d2
bt_print:
        move.l  vbl_count,d3
        lea     t_bt(pc),a0
        jsr     dbg_puts
        movea.l a1,a0
        jsr     dbg_puts
        lea     t_tod(pc),a0
        jsr     dbg_puts
        move.l  d2,d0
        jsr     dbg_dec32
        lea     t_ms(pc),a0
        jsr     dbg_puts
        move.l  d2,d0
        lsl.l   #2,d0                   ; *4
        lsl.l   #4,d2                   ; *16
        add.l   d2,d0                   ; *20 = ms
        jsr     dbg_dec32
        lea     t_vbl(pc),a0
        jsr     dbg_puts
        move.l  d3,d0
        jsr     dbg_dec32
        jsr     dbg_nl
        movem.l (sp)+,d0-d3/a0-a1
        rts

t_bt:   dc.b    'BT ',0
t_tod:  dc.b    ' tod=',0
t_ms:   dc.b    ' ms=',0
t_vbl:  dc.b    ' vbl=',0
        even

        section bss,bss
        even
bt_boot_tod:    ds.l    1               ; TOD CIA-A przy wejsciu do bootblocka (d3 -> startup.s)

        section code,code

        endc
