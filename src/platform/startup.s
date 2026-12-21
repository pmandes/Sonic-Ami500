; startup.s - przejecie systemu (WP-P1), plan-platforma.md par. 3
;
; Punkt wejscia programu (poczatek hunka 0 = kod) wolany przez bootblock w trybie uzytkownika:
;   a6 = ExecBase, a0 = bufor tymczasowy (= katalog SA5D, 1024 B; za nim caly plik programu), d0 = prog_len,
;   d1 = AvailMem(Chip), d2 = najwiekszy blok Chip (d1/d2 tylko w buildzie DEBUG, inaczej 0). Silnik napedu pracuje.
; Gra nie wraca do systemu: niczego nie zapisujemy do odtworzenia.
;
; Przebieg:
;   1. Zapis parametrow wejscia i AttnFlags do boot_info (tryb uzytkownika).
;   2. Supervisor(): od tej chwili na stale w trybie nadzorcy; sr = $2700; wlasny stos (bss).
;   3. 68010+: VBR przez movec (dc.l, bo -m68000), inaczej 0.
;   4. Wylaczenie przerwan, czekanie na VBlank (bit VERTB w INTREQR - dziala na PAL i NTSC), WAITBLIT (system moze
;      miec blit w toku), wylaczenie DMA, modulacji audio i glosnosci, wyzerowanie sprite'ow.
;   5. Wektory: wyjatki $08-$2C i wszystkie niezuzyte -> crash; poziomy 1-7 -> irq.s. Komorka $4 (ExecBase) nietknieta.
;   6. CIA: maski wylaczone, timery stop, DDR/PRA/PRB, ICR klawiatury i timera A (handshake).
;   7. Obraz: wylaczone bitplany (BPLCON0 = 0 planow), standardowe okno, lista Coppera copper_blank
;      z 8 wskaznikami sprite'ow na pusty sprite; potem DMACON = $83e0, INTENA = $c068, sr = $2000.
;   8. jsr app_main (dostarcza program) - nie wraca.
;
; Struktura sekcji (kolejnosc hunkow wymuszona kolejnoscia deklaracji w tym pliku, linkowanym pierwszym):
;   Kolejnosc hunkow ustala vlink (sortuje wg typu): 0 = code, 1 = data, 2 = data_c (Chip), 3 = bss, 4 = bss_c (Chip).
;   Hunk 0 = kod startup.s (linkowany pierwszy), _start na jego poczatku.

        include "platform.i"
        include "macros.i"

AUDIO_FILTER    equ 0           ; 0 = filtr dolnoprzepustowy wylaczony (PRA bit 1 = 1), 1 = wlaczony

        xref    app_main        ; program (WP-P8 gra, tests/platform/*/main.s test)
        xref    dbg_init, crash
        xref    irq_spur, irq_l1, irq_l2, irq_l3, irq_l4, irq_l5, irq_l6, irq_l7
        xdef    _start, boot_info, spr_null, copper_blank, platform_sprites_copper
        xdef    sec_code, sec_data, sec_bss, sec_data_c, sec_bss_c, platform_id

; ----------------------------------------------------------------------
; Deklaracja sekcji w ustalonej kolejnosci + znaczniki poczatku hunkow (do logow i raportow)
; ----------------------------------------------------------------------
        section code,code
sec_code:                       ; poczatek hunka 0 - tuz za nim _start
        section data,data
sec_data:
platform_id:    dc.b    'SonicAmi500 platform P1',0
        even
        section bss,bss
sec_bss:
boot_info:      ds.b    BI_SIZE         ; parametry wejscia (BI_*)
        even
stack_bottom:   ds.b    STACK_SIZE      ; stos nadzorcy
stack_top:
        section data_c,data_c
sec_data_c:
; Lista Coppera "pusty ekran": 8 wskaznikow sprite'ow (wartosci wpisuje kod - nie da sie relokowac polslow),
; 0 planow, standardowe okno i koniec. Dane w Chip: czyta je Copper.
copper_blank:
        dc.w    SPR0PTH,0,SPR0PTL,0,SPR1PTH,0,SPR1PTL,0
        dc.w    SPR2PTH,0,SPR2PTL,0,SPR3PTH,0,SPR3PTL,0
        dc.w    SPR4PTH,0,SPR4PTL,0,SPR5PTH,0,SPR5PTL,0
        dc.w    SPR6PTH,0,SPR6PTL,0,SPR7PTH,0,SPR7PTL,0
        dc.w    BPLCON0,BPLCON0F_COLOR  ; 0 planow, COLOR ($0200)
        dc.w    BPLCON1,0
        dc.w    BPLCON2,0
        dc.w    DIWSTRT,STD_DIWSTRT
        dc.w    DIWSTOP,STD_DIWSTOP
        dc.w    DDFSTRT,STD_DDFSTRT
        dc.w    DDFSTOP,STD_DDFSTOP
        dc.w    COLOR00,COL_BLACK
        dc.l    $fffffffe               ; koniec listy
        section bss_c,bss_c
sec_bss_c:
spr_null:       ds.l    2               ; pusty sprite (POS = CTL = 0 konczy liste); MEMF_CLEAR zeruje
        section code,code

; ----------------------------------------------------------------------
; _start - wejscie z bootblocka (tryb uzytkownika). Nie wraca.
; Wejscie: a6 = ExecBase, a0 = bufor, d0 = prog_len, d1/d2 = AvailMem (DEBUG)
; ----------------------------------------------------------------------
_start:
        ifd     BOOT_TIME
        move.l  d3,bt_boot_tod          ; (BOOT_TIME) TOD CIA-A z wejscia do bootblocka (d3 z bootblock.s)
        endc
        ifd     WHDLOAD
        ; --- wersja WHDLoad (src/boot/slave.s): juz tryb nadzorcy, bez ExecBase ($4 niewazne), wektory zawsze od 0 ---
        ; Wejscie: a0 = bufor (katalog SA5D + program), d0 = prog_len, d1 = d2 = d3 = 0, d4.b = kod klawisza wyjscia
        ;   (ws_keyexit), d5 = AttnFlags (resload_Control), a1 = baza resload, a6 = 0.
        xref    whd_resload, whd_keyexit
        move.l  a1,whd_resload
        move.b  d4,whd_keyexit
        lea     boot_info,a2
        clr.l   BI_EXEC(a2)             ; brak ExecBase
        move.l  a0,BI_BUF(a2)
        move.l  d0,BI_LEN(a2)
        clr.l   BI_AVAIL(a2)
        clr.l   BI_LARGEST(a2)
        move.l  d5,BI_ATTN(a2)
        bra     sup_entry               ; Supervisor niepotrzebny
        else
        lea     boot_info,a1
        ifd     A500_512
        clr.l   BI_EXEC(a1)
        else
        move.l  a6,BI_EXEC(a1)
        endc
        move.l  a0,BI_BUF(a1)
        move.l  d0,BI_LEN(a1)
        move.l  d1,BI_AVAIL(a1)
        move.l  d2,BI_LARGEST(a1)
        moveq   #0,d3
        ifd     A500_512
        move.l  d3,BI_ATTN(a1)
        else
        move.w  EXEC_ATTNFLAGS(a6),d3   ; AttnFlags: bit 0 = 68010+
        move.l  d3,BI_ATTN(a1)
        lea     sup_entry(pc),a5        ; funkcja nadzorcy w a5 (konwencja Exec)
        jsr     LVO_Supervisor(a6)      ; od teraz tryb nadzorcy; rte wraca do sup_entry... (nie wracamy dalej)
        bra.s   *                       ; nieosiagalne
        endc                            ; A500_512
        endc                            ; WHDLOAD

; ----------------------------------------------------------------------
; sup_entry - dalszy ciag w trybie nadzorcy (wejscie z Supervisor, exec pozostawil ramke wyjatku na starym SSP)
; ----------------------------------------------------------------------
sup_entry:
        move.w  #SR_SUPER_NOINT,sr      ; przerwania maskowane
        lea     stack_top,sp            ; wlasny stos (parzysty); stara ramka porzucona
        lea     CUSTOM,a6
        lea     boot_info,a1

        ; --- VBR (68010+) ---
        moveq   #0,d0
        ifnd    WHDLOAD                 ; WHDLoad: VBR z punktu widzenia Slave'a zawsze 0 (WHDLoad wirtualizuje wektory)
        btst    #AFB_68010,BI_ATTN+3(a1) ; AttnFlags jest w mlodszym slowie (bajt +3 = bity 7-0)
        beq.s   .novbr
        dc.l    $4e7a0801               ; movec vbr,d0  (kodowane liczbowo: asembler -m68000 go nie zna)
.novbr:
        endc
        move.l  d0,BI_VBR(a1)
        movea.l d0,a4                   ; a4 = baza tablicy wektorow

        ; --- wylaczenie przerwan i DMA ---
        move.w  #INTF_ALL,INTENA(a6)    ; wszystkie zrodla wylaczone (bez SETCLR = skasuj)
        ACKINT  INTF_ALL                ; skasuj wszystkie zadania (dwa zapisy)
.wv:    btst    #INTB_VERTB,INTREQR+1(a6) ; swiezy VBlank: bit VERTB w INTREQR (PAL i NTSC, bez kontroli linii)
        beq.s   .wv
        WAITBLIT                        ; blit w toku (system) musi sie skonczyc, zanim wylaczymy DMA
        move.w  #DMAF_ALL,DMACON(a6)    ; cale DMA wylaczone (bez SETCLR)
        move.w  #ADKF_USEALL,ADKCON(a6) ; wyczysc modulacje audio (USE*), bez SETCLR
        moveq   #0,d0
        move.w  d0,AUD0VOL(a6)          ; glosnosci = 0
        move.w  d0,AUD1VOL(a6)
        move.w  d0,AUD2VOL(a6)
        move.w  d0,AUD3VOL(a6)
        lea     SPR0POS(a6),a0          ; sprite'y: POS = CTL = 0 (system mogl zostawic wlaczone)
        moveq   #8-1,d1
.sz:    move.w  d0,SPR_POS(a0)
        move.w  d0,SPR_CTL(a0)
        lea     SPR_SIZE(a0),a0
        dbf     d1,.sz
        bsr     dbg_init                ; port szeregowy: SERPER
        BTMARK  "prog_start"            ; (BOOT_TIME) TOD w chwili startu programu
        ifd     BOOT_TIME
        xref    bt_mark_val, bt_boot_tod
        lea     t_btb(pc),a0
        move.l  bt_boot_tod,d0
        jsr     bt_mark_val             ; TOD przy wejsciu do bootblocka (dowod, od kiedy liczy TOD)
        endc

        ; --- wektory ---
        lea     8(a4),a0                ; od $08 do $bc: domyslnie crash_unknown (rezerwowe, TRAPy, itp.)
        lea     exc_unknown(pc),a1
        moveq   #(($c0-8)/4)-1,d1
.vd:    move.l  a1,(a0)+
        dbf     d1,.vd
        lea     vec_exc(pc),a0          ; wyjatki $08-$2c (10 wektorow)
        lea     8(a4),a1
        moveq   #10-1,d1
.ve:    move.l  (a0)+,(a1)+
        dbf     d1,.ve
        lea     vec_irq(pc),a0          ; $60-$7c: falszywe, poziomy 1-7 (8 wektorow)
        lea     $60(a4),a1
        moveq   #8-1,d1
.vi:    move.l  (a0)+,(a1)+
        dbf     d1,.vi

        ; --- CIA ---
        ; Silnik napedu: bootblock (WP-P2b) zostawia go WLACZONY (bez TD_MOTOR 0; tylko przy bledzie odczytu go zatrzymuje).
        ; PRB = $ff tylko odznacza napedy (/SELx = 1) i wylacza /MTR; zatrzask silnika w napedzie zmienia sie przy zboczu
        ; /SELx (disk.s), wiec samo PRB nie zatrzyma silnika zostawionego przez system - disk_init (disk_hw_attach) go przejmuje.
        lea     CIAA,a0                 ; CIA-A (adresy nieparzyste)
        lea     CIAB,a1                 ; CIA-B (adresy parzyste)
        move.b  #CIAICRF_ALL,CIAICR(a0) ; maski przerwan CIA wylaczone
        move.b  #CIAICRF_ALL,CIAICR(a1)
        move.b  CIAICR(a0),d0           ; odczyt kasuje oczekujace
        move.b  CIAICR(a1),d0
        clr.b   CIACRA(a0)              ; timery stop, SP = wejscie
        clr.b   CIACRB(a0)
        clr.b   CIACRA(a1)
        clr.b   CIACRB(a1)
        move.b  #CIAF_OVERLAY|CIAF_LED,CIADDRA(a0) ; PRA bit 0 (OVL), 1 (LED/filtr) = wyjscia
        move.b  #CIAF_LED*(1-AUDIO_FILTER),CIAPRA(a0) ; OVL = 0 (RAM pod $0), LED=1: filtr wylaczony
        move.b  #CIA_ALL_OUT,CIADDRB(a1) ; port B CIA-B: sterowanie napedem, wszystkie wyjscia
        move.b  #CIA_ALL_OUT,CIAPRB(a1) ; napedy odznaczone, silnik wylaczony
        move.b  #CIAICRF_SETCLR|CIAICRF_SP|CIAICRF_TA,CIAICR(a0) ; SET | SP (klawiatura) | TA (handshake)

        ifd     TEST_BUILD
        MOTOR_STOP_RAW                  ; test (--test, -DTEST_BUILD=1 z 40_asm.py): program nie musi wolac disk_init, a bootblock
        endc                            ; zostawil silnik wlaczony (p2_disk: disk_hw_attach przy wlaczaniu odczeka /RDY)

        ; --- obraz: lista Coppera "pusty ekran" ---
        lea     copper_blank,a0
        bsr     platform_sprites_copper ; wpisz adres pustego sprite'a do 16 MOVE
        lea     copper_blank,a0
        move.l  a0,COP1LCH(a6)
        move.w  #0,COPCON(a6)           ; Copper nie dotyka rejestrow < $80
        move.w  d0,COPJMP1(a6)          ; strobe: start listy od poczatku

        ; --- wlaczenie DMA i przerwan ---
        move.w  #DMAF_SETCLR|DMAF_MASTER|DMAF_RASTER|DMAF_COPPER|DMAF_BLITTER|DMAF_SPRITE,DMACON(a6) ; $83e0
        ACKINT  INTF_ALL                ; zalegle zadania (VERTB/BLIT z konfiguracji) nie wpadaja od razu
        move.w  #INTF_SETCLR|INTF_INTEN|INTF_BLIT|INTF_VERTB|INTF_PORTS,INTENA(a6)                  ; $c068
        move.w  #SR_SUPER,sr               ; nadzorca, przerwania wlaczone
        jsr     app_main                ; program; nie wraca
.halt:  stop    #SR_SUPER
        bra.s   .halt

; ----------------------------------------------------------------------
; platform_sprites_copper - wpisuje adres pustego sprite'a (spr_null) do 8 par MOVE SPRxPTH/L
;   Wejscie : a0 = poczatek 16 kolejnych instrukcji MOVE listy Coppera: {reg.w, wartosc.w} x 16
;             (kolejnosc SPR0PTH, SPR0PTL, SPR1PTH, ...)
;   Wyjscie : -
;   Niszczy : d0, d1, a0
;   Powod   : polslowa adresu nie da sie wyrazic relokacja hunka, wiec adres wpisuje CPU.
;   Uwaga   : wskazniki sprite'ow trzeba odnawiac w KAZDEJ liscie Coppera (DMA przesuwa wskaznik).
; ----------------------------------------------------------------------
platform_sprites_copper:
        move.l  #spr_null,d0            ; adres w Chip (relokowany)
        moveq   #8-1,d1
.sp:    swap    d0
        move.w  d0,2(a0)                ; wartosc przy SPRxPTH (starsze slowo adresu)
        swap    d0
        move.w  d0,6(a0)                ; wartosc przy SPRxPTL (mlodsze slowo)
        addq.l  #8,a0                   ; nastepna para
        dbf     d1,.sp
        rts

; ----------------------------------------------------------------------
; Stuby wyjatkow: odkladaja numer wektora na stos i skacza do crash (debug.s)
; ramka stosu przy wejsciu do crash: [id.w][ramka wyjatku 68000]
; ----------------------------------------------------------------------
exc_bus:        move.w  #$08,-(sp)
                bra     crash
exc_addr:       move.w  #$0c,-(sp)
                bra     crash
exc_illegal:    move.w  #$10,-(sp)
                bra     crash
exc_div0:       move.w  #$14,-(sp)
                bra     crash
exc_chk:        move.w  #$18,-(sp)
                bra     crash
exc_trapv:      move.w  #$1c,-(sp)
                bra     crash
exc_priv:       move.w  #$20,-(sp)
                bra     crash
exc_trace:      move.w  #$24,-(sp)
                bra     crash
exc_linea:      move.w  #$28,-(sp)
                bra     crash
exc_linef:      move.w  #$2c,-(sp)
                bra     crash
exc_unknown:    move.w  #$ff,-(sp)      ; numer $ff = nieoczekiwany wektor (rezerwowy/TRAP)
                bra     crash

; tablice wektorow (adresy relokowane przez loader)
        ifd     BOOT_TIME
t_btb:          dc.b    'boot_entry',0
                even
        endc
vec_exc:        dc.l    exc_bus,exc_addr,exc_illegal,exc_div0,exc_chk
                dc.l    exc_trapv,exc_priv,exc_trace,exc_linea,exc_linef
vec_irq:        dc.l    irq_spur,irq_l1,irq_l2,irq_l3,irq_l4,irq_l5,irq_l6,irq_l7
