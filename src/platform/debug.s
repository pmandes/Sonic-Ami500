; debug.s - port szeregowy i zrzut awarii (WP-P1), plan-platforma.md par. 7.4
;
; Kanal wynikow testow: port szeregowy emulowanej Amigi (SERDAT), 115200 bodow PAL, 8N1,
; wysylanie z odpytywaniem TBE (bez przerwan). Kompilowane zawsze; makro DBGPUTS (macros.i) jest
; aktywne tylko w buildzie DEBUG, funkcje dbg_* mozna wolac bezwarunkowo (testy).
;
; Wszystkie procedury dbg_* ZACHOWUJA wszystkie rejestry (flagi CCR zmieniane), wiec wolno je
; wolac z dowolnego miejsca, takze z ISR.
;
; crash - wspolny koniec wyjatkow 68000 (wejscie ze stubow w startup.s): kolor + zrzut rejestrow.

        include "platform.i"
        include "macros.i"

        xdef    dbg_init, dbg_putc, dbg_puts, dbg_nl
        xdef    dbg_hex8, dbg_hex16, dbg_hex32, dbg_dec32, crash
        ifd     WHDLOAD
        xref    whd_crash
        endc

        section code,code

; ----------------------------------------------------------------------
; dbg_init - ustawia predkosc portu szeregowego (SERPER_115200)
; Wejscie: -   Wyjscie: -   Niszczy: nic
; ----------------------------------------------------------------------
dbg_init:
        move.w  #SERPER_115200,CUSTOM+SERPER    ; bit 15 = 0: 8 bitow danych
        rts

; ----------------------------------------------------------------------
; dbg_putc - wysyla jeden znak (czeka na TBE)
; Wejscie: d0.b = znak   Wyjscie: -   Niszczy: nic (flagi tak)
; Ramka 8N1: SERDAT = $100 | bajt (bit 8 = bit stopu). Czas znaku ok. 87 us (czekanie w petli).
; ----------------------------------------------------------------------
dbg_putc:
        move.l  d1,-(sp)
.w:     move.w  CUSTOM+SERDATR,d1
        btst    #SERDATRB_TBE,d1                ; bufor nadawczy pusty?
        beq.s   .w
        moveq   #0,d1
        move.b  d0,d1
        or.w    #SER_STOPBIT,d1
        move.w  d1,CUSTOM+SERDAT
        move.l  (sp)+,d1
        rts

; ----------------------------------------------------------------------
; dbg_nl - wysyla LF
; ----------------------------------------------------------------------
dbg_nl:
        move.l  d0,-(sp)
        moveq   #10,d0
        bsr     dbg_putc
        move.l  (sp)+,d0
        rts

; ----------------------------------------------------------------------
; dbg_dec32 - wypisuje d0 jako liczbe dziesietna bez znaku (bez zer wiodacych; 0 -> "0")
; Wejscie: d0.l   Niszczy: nic   Algorytm: dzielenie przez 10 przez odejmowanie potegi (tablica), bez divu 32-bit.
; ----------------------------------------------------------------------
dbg_dec32:
        movem.l d0-d3/a0,-(sp)
        move.l  d0,d2
        lea     .pow(pc),a0
        moveq   #0,d3                   ; d3 = flaga: wypisano juz cyfre
.nx:    move.l  (a0)+,d1                ; potega 10 (1 = ostatnia)
        moveq   #0,d0
.sub:   cmp.l   d1,d2
        blo.s   .dig
        sub.l   d1,d2
        addq.b  #1,d0
        bra.s   .sub
.dig:   tst.b   d0
        bne.s   .pr
        tst.b   d3
        bne.s   .pr
        cmp.l   #1,d1
        bne.s   .skip                   ; zero wiodacy (poza ostatnia cyfra)
.pr:    st      d3
        add.b   #'0',d0
        bsr     dbg_putc
.skip:  cmp.l   #1,d1
        bne.s   .nx
        movem.l (sp)+,d0-d3/a0
        rts
.pow:   dc.l    1000000000,100000000,10000000,1000000,100000,10000,1000,100,10,1

; ----------------------------------------------------------------------
; dbg_puts - wysyla napis zakonczony zerem
; Wejscie: a0 = adres napisu   Niszczy: nic (a0 zachowane)
; ----------------------------------------------------------------------
dbg_puts:
        movem.l d0/a0,-(sp)
.n:     move.b  (a0)+,d0
        beq.s   .e
        bsr     dbg_putc
        bra.s   .n
.e:     movem.l (sp)+,d0/a0
        rts

; ----------------------------------------------------------------------
; dbg_hex32 / dbg_hex16 / dbg_hex8 - wypisuje d0 szesnastkowo (8 / 4 / 2 cyfry, wielkie litery, bez prefiksu)
; Wejscie: d0 (cale / mlodsze slowo / mlodszy bajt)   Niszczy: nic
; Algorytm: wartosc w d2 ustawiona tak, by najstarsza cyfra byla w bitach 31-28; rol #4 wyciaga cyfre po cyfrze.
; ----------------------------------------------------------------------
dbg_hex32:
        movem.l d0-d2,-(sp)
        move.l  d0,d2
        moveq   #8-1,d1
        bra.s   dbg_hexgo
dbg_hex16:
        movem.l d0-d2,-(sp)
        move.l  d0,d2
        swap    d2                      ; mlodsze slowo na gore
        moveq   #4-1,d1
        bra.s   dbg_hexgo
dbg_hex8:
        movem.l d0-d2,-(sp)
        move.l  d0,d2
        ror.l   #8,d2                   ; mlodszy bajt na gore
        moveq   #2-1,d1
dbg_hexgo:
        rol.l   #4,d2
        move.b  d2,d0
        and.b   #$0f,d0
        cmp.b   #10,d0
        blo.s   .dig
        addq.b  #7,d0                   ; 'A'-'0'-10
.dig:   add.b   #'0',d0
        bsr     dbg_putc
        dbf     d1,dbg_hexgo
        movem.l (sp)+,d0-d2
        rts

; ----------------------------------------------------------------------
; crash - zrzut awarii. Wejscie ze stubu wyjatku: stos = [id.w][ramka wyjatku 68000], przerwania nieistotne.
;   id: numer wektora ($08 bus, $0c adres, $10 illegal, $14 div0, $18 chk, $1c trapv, $20 priv, $24 trace,
;   $28 line-A, $2c line-F, $ff inny).
;   Ramka grupy 0 (id <= $0c): +0 fcode.w, +2 adres.l, +6 IR.w, +8 SR.w, +10 PC.l; inne: +0 SR.w, +2 PC.l.
; Wyjscie: nie wraca. Kolor ekranu: czerwony (COLOR00 = $0f00), zrzut na port szeregowy:
;   CRASH vec=vv SR=ssss PC=pppppppp [ADDR=aaaaaaaa]  + D0-D7, A0-A6 (po 4 w linii)
; ----------------------------------------------------------------------
crash:
        move.w  #SR_SUPER_NOINT,sr
        movem.l d0-d7/a0-a6,-(sp)       ; stos: d0 .. a6 (60 B), potem id.w, ramka
        move.w  #INTF_ALL,CUSTOM+INTENA ; przerwania stop
        move.w  #DMAF_ALL,CUSTOM+DMACON ; DMA stop (takze audio: cisza)
        move.w  #0,CUSTOM+AUD0VOL
        move.w  #0,CUSTOM+AUD1VOL
        move.w  #0,CUSTOM+AUD2VOL
        move.w  #0,CUSTOM+AUD3VOL
        MOTOR_STOP_RAW                  ; silnik DF0 stop (bootblock zostawia go wlaczony; crash moze byc przed disk_init)
        move.w  #COL_RED,CUSTOM+COLOR00 ; czerwony ekran
        bsr     dbg_init                ; bezpiecznie: ustaw SERPER ponownie
        lea     .t_crash(pc),a0
        bsr     dbg_puts
        move.w  60(sp),d0               ; id
        bsr     dbg_hex8
        lea     62(sp),a2               ; a2 = ramka wyjatku
        moveq   #0,d3                   ; d3 = przesuniecie SR/PC wzgledem poczatku ramki
        cmp.w   #$0c,60(sp)
        bhi.s   .g12
        moveq   #8,d3                   ; grupa 0 (bus/adres): SR od +8
.g12:   lea     .t_sr(pc),a0
        bsr     dbg_puts
        move.w  (a2,d3.w),d0            ; SR
        bsr     dbg_hex16
        lea     .t_pc(pc),a0
        bsr     dbg_puts
        move.l  2(a2,d3.w),d0           ; PC
        bsr     dbg_hex32
        cmp.w   #$0c,60(sp)
        bhi.s   .nog0
        lea     .t_addr(pc),a0
        bsr     dbg_puts
        move.l  2(a2),d0                ; adres dostepu
        bsr     dbg_hex32
.nog0:  bsr     dbg_nl
        ; rejestry: d6 = indeks 0-14 (D0-D7, A0-A6)
        moveq   #0,d6
.reg:   moveq   #'D',d0
        move.w  d6,d1
        cmp.w   #8,d1
        blo.s   .isd
        moveq   #'A',d0
        subq.w  #8,d1
.isd:   bsr     dbg_putc
        moveq   #'0',d0
        add.b   d1,d0
        bsr     dbg_putc
        moveq   #'=',d0
        bsr     dbg_putc
        move.w  d6,d1
        lsl.w   #2,d1
        move.l  (sp,d1.w),d0
        bsr     dbg_hex32
        move.w  d6,d1
        and.w   #3,d1
        cmp.w   #3,d1                   ; co czwarty rejestr nowa linia
        bne.s   .sp
        bsr     dbg_nl
        bra.s   .nx
.sp:    moveq   #' ',d0
        bsr     dbg_putc
.nx:    addq.w  #1,d6
        cmp.w   #15,d6
        blo.s   .reg
        bsr     dbg_nl
        ifd     WHDLOAD
        ; WHDLoad: zrzut pamieci i powrot do systemu (resload_Abort TDREASON_DEBUG, pierwotny = PC, wtorny = SR); nie wraca
        move.w  (a2,d3.w),d1            ; SR awarii (a2/d3 jak wyzej: poczatek ramki i przesuniecie SR/PC)
        move.l  2(a2,d3.w),d0           ; PC awarii
        bra     whd_crash
        endc
.halt:  move.w  #COL_RED,CUSTOM+COLOR00   ; petla na stale (bez opoznien)
        bra.s   .halt

.t_crash: dc.b  10,'CRASH vec=',0
.t_sr:    dc.b  ' SR=',0
.t_pc:    dc.b  ' PC=',0
.t_addr:  dc.b  ' ADDR=',0
        even
