; disk.s - wlasny trackloader dyskietki (WP-P2), plan-platforma.md par. 2.4
;
; Dziala PO przejeciu systemu (startup.s): sam steruje napedem DF0 przez CIA-B/CIA-A, odczytuje cale sciezki
; DMA dyskowym (DSKSYNC $4489, ADKCON MFMPREC|WORDSYNC|FAST) i dekoduje MFM procesorem wprost do celu.
; Wymagania: tryb nadzorcy, przerwania wlaczone (czas dlugich oczekiwan = licznik VBlank z irq.s), DMA wlaczone
; (DMAEN); DSKBLK NIE jest uzbrojone w INTENA - koniec DMA wykrywany odpytywaniem INTREQR.
;
; Czas: wylacznie timery CIA (krok glowicy 3 ms, ustalenie 18 ms, zmiana strony 0,1 ms - CIA-B timer A, jednostrzalowy,
; takt = zegar E PAL 709 379 Hz) oraz licznik VBlank (silnik, limit DSKBLK). Zadnych petli opozniajacych CPU.
;
; Dekodowanie MFM: CPU [wybor: patrz docs/plan-platforma.md "Wykonanie WP-P2"]. Sektor = 1088 B na dysku:
;   2 slowa przerwy, $4489 $4489, info (2 dlugie: nieparzyste, parzyste bity), etykieta (8), suma naglowka (2),
;   suma danych (2), dane (128 dlugich nieparzystych, potem 128 parzystych). wartosc = ((nieparz & $55555555) << 1) | (parz & $55555555).
;   Suma = XOR wszystkich dlugich slow MFM zakresu & $55555555 (naglowek: 10 dlugich, dane: 256).
;
; Interfejs publiczny: disk_hw_init, disk_hw_attach, disk_motor_on, disk_motor_off, disk_read_bytes, disk_read_off;
; zmienne disk_retries, disk_calibs, disk_dir, disk_spinup (flaga rozruchu: ustawiaja hacktro po MOTOR_STOP_RAW i disk_motor_off).

        include "platform.i"
        include "macros.i"

        xref    vbl_count
        ifd     A500_512
        ifnd    TEST_BUILD
LOW512_DISK     equ 1
        xref    low_clean
        endc
        endc
        xdef    disk_spinup, disk_hw_init, disk_hw_attach, disk_motor_on, disk_motor_off, disk_read_bytes, disk_read_off, disk_calibrate, disk_cache_inval
        xdef    disk_retries, disk_dir, disk_cyl, cia_delay, disk_motor, disk_fault, disk_calibs, disk_ra_used

TICKS_3MS       equ 2128        ; 3 ms w taktach E (709 379 Hz)
TICKS_18MS      equ 12769       ; 18 ms
TICKS_100US     equ 71          ; 0,1 ms
RDY_VBLANKS     equ 25          ; limit /RDY po starcie silnika: 500 ms
SPINUP_VBLANKS  equ 25          ; minimalny rozruch po zatrzymaniu silnika (disk_spinup ustawia hacktro i disk_motor_off): 500 ms
DSK_VBLANKS     equ 30          ; limit DSKBLK: 600 ms (>= 2 obroty)
CAL_STEPS       equ 85          ; maks. liczba krokow kalibracji do /TRK0
MFM_WORDS       equ $1a00       ; DSKLEN: 6656 slow = 13312 B (11 sektorow po 544 slow + przerwa)
MFM_BYTES       equ MFM_WORDS*2
SECTOR_RAW      equ 1080        ; dlugosc danych sektora od naglowka (info) do konca danych
; TRK_SECTORS (sektorow na sciezke) - platform.i
SEC_HSUM        equ 40          ; offset sumy naglowka od poczatku naglowka (info 8 B + etykieta 32 B)
SEC_DSUM        equ 48          ; offset sumy danych (2 dlugie slowa: nieparzyste, parzyste)
SEC_DATA        equ 56          ; offset danych (128 dlugich nieparzystych, potem 128 parzystych)
SEC_HALF        equ 512         ; odstep polowy nieparzystej i parzystej danych (= SECTOR_SIZE)
MFM_MASK        equ $55555555   ; maska bitow danych (co drugi bit; drugi bit to zegar MFM)
CAL_VBLANKS     equ 7           ; bezpiecznik cia_wait: 7 ramek (140 ms > 92 ms maks. timera)
MAX_TRIES       equ 5           ; maks. odczytow sciezki
LAST_CYL        equ 79          ; ostatni cylinder (prestep nie wychodzi poza dyskietke)
HSUM_LONGS      equ SEC_HSUM/4  ; dlugich slow naglowka objetych suma (info 2 + etykieta 8)
SEC_LONGS       equ SEC_HALF/4  ; dlugich slow w polowie danych sektora (128)
TRK_FMT_INFO    equ $ff00       ; starsze slowo info naglowka: format $FF, sciezka w mlodszym bajcie
RECAL_TRY       equ 3           ; po 3. nieudanej probie: kalibracja do sciezki 0 i powrot

PRB_DESEL       equ $ff                 ; wszystkie linie nieaktywne (aktywne = 0)
PRB_MOTOR       equ PRB_DESEL&~CIAF_DSKMOTOR            ; /MTR = 0, napedy odznaczone (zatrzask silnika przy zaznaczeniu)
PRB_SELECT      equ PRB_MOTOR&~CIAF_DSKSEL0             ; + /SEL0 = 0; SIDE = 1, DIR = 1 (ku sciezce 0), STEP = 1
PRB_MOTOFF      equ PRB_DESEL&~CIAF_DSKSEL0             ; /MTR = 1, /SEL0 = 0 (zatrzask: silnik stop)

        section code,code

; ----------------------------------------------------------------------
; CIA-B timer A i jego flaga w ICR sa ZAREZERWOWANE dla dysku (cia_delay, ustalanie glowicy); inne pakiety ich nie uzywaja.
; (CIA-A: klawiatura/handshake - input.s.)
;
; cia_start - uruchamia jednostrzalowy timer CIA-B A na d0.w taktow E (1,41 us)
;   Wejscie : d0.w = 1..65535 (maks. 92 ms)   Niszczy: d0, d1, a1
;   Algorytm: odczyt ICR (kasuje stary stan), TALO/TAHI = d0, CRA = START|ONESHOT|LOAD ($19).
; ----------------------------------------------------------------------
cia_start:
        lea     CIAB,a1
        move.b  CIAICR(a1),d1           ; skasuj poprzednie flagi
        move.b  d0,CIATALO(a1)
        lsr.w   #8,d0
        move.b  d0,CIATAHI(a1)
        move.b  #CIACRAF_START|CIACRAF_RUNMODE|CIACRAF_LOAD,CIACRA(a1)  ; $19
        rts

; ----------------------------------------------------------------------
; cia_wait - czeka na koniec timera (odpytywanie bitu TA w ICR) z bezpiecznikiem CAL_VBLANKS ramek
;   Wyjscie : -; po przekroczeniu bezpiecznika disk_fault = DERR_TIMEOUT (sprawdzane w seek_track / disk_calibrate)
;   Niszczy : d0, d1, a1. Bezpiecznik dziala przy wlaczonych przerwaniach (vbl_count rosnie).
; ----------------------------------------------------------------------
cia_wait:
        move.l  d2,-(sp)
        lea     CIAB,a1
        move.l  vbl_count,d2
        addq.l  #CAL_VBLANKS,d2         ; moment bezpiecznika
.w:     move.b  CIAICR(a1),d1           ; odczyt kasuje - bit ustawiony tylko raz
        btst    #CIAICRB_TA,d1
        bne.s   .done
        move.l  vbl_count,d0
        sub.l   d2,d0
        bmi.s   .w
        move.b  #DERR_TIMEOUT,disk_fault ; timer nie doliczyl: awaria sprzetu/emulatora
.done:  move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; cia_delay - czeka d0.w taktow E (cia_start + cia_wait); niszczy d0, d1, a1
; ----------------------------------------------------------------------
cia_delay:
        bsr     cia_start
        bra     cia_wait

; ----------------------------------------------------------------------
; settle_wait - konczy oczekiwanie rozpoczete w prestep (ustalanie glowicy po kroku wydanym w czasie dekodowania)
;   Niszczy: d0, d1, a1
; ----------------------------------------------------------------------
settle_wait:
        tst.b   settle_pend
        beq.s   .n
        clr.b   settle_pend
        bra     cia_wait
.n:     rts

; ----------------------------------------------------------------------
; prestep - po zakonczeniu DMA sciezki d4 (nieparzystej = strona 1) wydaje krok do nastepnego cylindra jeszcze PRZED
;   dekodowaniem i uruchamia timer krok + ustalenie (3 + 18 ms); koniec oczekiwania: settle_wait w seek_track.
;   Wejscie : d2 = sektory do wczytania (z biezaca sciezka), d4 = numer biezacej sciezki, rq_cnt = sektory z tej sciezki
;   Warunki : sa jeszcze sektory poza ta sciezka, sciezka nieparzysta, pozycja znana, cylinder < 79, kierunek juz "do srodka"
;   Niszczy : d0, d1, a1. Oszczedza ok. 9 ms na sciezke (srednio). Ponowienie tej samej sciezki zawsze wola seek_track
;   (disk_cyl jest juz zaktualizowane, wiec seek_track cofnie glowice).
; ----------------------------------------------------------------------
prestep:
        btst    #0,d4
        beq.s   .no                     ; strona 0: nastepna sciezka na tym samym cylindrze - nic do ruchu
        moveq   #0,d0
        move.w  rq_cnt,d0
        cmp.l   d0,d2
        bls.s   .no                     ; to byla ostatnia sciezka zadania
        move.w  disk_cyl,d0
        bmi.s   .no
        cmp.w   #LAST_CYL,d0
        bhs.s   .no
        btst    #CIAB_DSKDIREC,disk_prb
        beq.s   .go
        bra.s   .no                     ; kierunek "ku sciezce 0": zmiana wymaga dodatkowych 18 ms - zostaje seek_track
.go:    move.b  disk_prb,d0
        bclr    #CIAB_DSKSTEP,d0
        move.b  d0,CIAB+CIAPRB          ; /STEP nisko
        bset    #CIAB_DSKSTEP,d0
        move.b  d0,CIAB+CIAPRB          ; /STEP wysoko: krok
        addq.w  #1,disk_cyl
        move.w  #TICKS_3MS+TICKS_18MS,d0
        bsr     cia_start               ; krok 3 ms + ustalenie 18 ms liczy timer w czasie dekodowania
        st      settle_pend
.no:    rts

; ----------------------------------------------------------------------
; prb_write - zapis CIA-B PRB (linie napedu) i aktualizacja kopii disk_prb
;   Wejscie : d0.b = wartosc   Niszczy: nic
; ----------------------------------------------------------------------
prb_write:
        move.b  d0,disk_prb
        move.b  d0,CIAB+CIAPRB
        rts

; ----------------------------------------------------------------------
; step_pulse - jeden krok glowicy w kierunku z disk_prb (bit DIR), impuls /STEP 0 -> 1, potem 3 ms
;   Niszczy: d0, d1, a1
; ----------------------------------------------------------------------
step_pulse:
        move.b  disk_prb,d0
        bclr    #CIAB_DSKSTEP,d0
        move.b  d0,CIAB+CIAPRB          ; /STEP nisko
        bset    #CIAB_DSKSTEP,d0
        move.b  d0,CIAB+CIAPRB          ; /STEP wysoko: glowica robi krok
        move.w  #TICKS_3MS,d0
        bra     cia_delay

; ----------------------------------------------------------------------
; disk_motor_on - start silnika DF0 i oczekiwanie na /RDY (limit 500 ms; napedy bez /RDY: kontynuacja).
;   Gdy disk_spinup != 0 (silnik zatrzymany przez hacktro albo disk_motor_off): najpierw staly rozruch SPINUP_VBLANKS (500 ms), dopiero potem /RDY.
;   Wyjscie : -   Niszczy: d0, d1, a1
;   Sekwencja PRB (par. 2.4): $FF, $7F (/MTR nisko), $77 (/SEL0 nisko - zatrzask silnika).
; ----------------------------------------------------------------------
disk_motor_on:
        move.b  #PRB_DESEL,d0
        bsr     prb_write
        move.b  #PRB_MOTOR,d0
        bsr     prb_write
        move.b  #PRB_SELECT,d0
        bsr     prb_write
        tst.b   disk_spinup
        beq.s   .nospin
        clr.b   disk_spinup             ; silnik zatrzymany: minimalny czas rozruchu niezaleznie od /RDY
        move.l  vbl_count,d1            ; (czesc napedow zglasza /RDY od razu; trackdisk tez czeka ok. 500 ms)
        add.l   #SPINUP_VBLANKS,d1
.spin:  stop    #SR_SUPER
        move.l  vbl_count,d0
        sub.l   d1,d0
        bmi.s   .spin
.nospin:
        move.l  vbl_count,d1
        add.l   #RDY_VBLANKS,d1         ; moment limitu
.rdy:   btst    #CIAB_DSKRDY,CIAA+CIAPRA
        beq.s   .ready                  ; /RDY nisko = silnik osiagnal obroty
        stop    #SR_SUPER
        move.l  vbl_count,d0
        sub.l   d1,d0
        bmi.s   .rdy
.ready: st      disk_motor
        rts

; ----------------------------------------------------------------------
; disk_motor_off - zatrzymanie silnika i odznaczenie napedu (PRB $FF, $F7, $FF); ustawia disk_spinup (nastepny disk_motor_on
;   odczeka min. SPINUP_VBLANKS rozruchu niezaleznie od /RDY)
;   Niszczy: d0
; ----------------------------------------------------------------------
disk_motor_off:
        bsr     ra_abort                ; wyprzedzenie nie moze trwac po zatrzymaniu silnika (DMA dysku, bufor)
        move.w  #-1,cache_trk           ; po zatrzymaniu silnika (mozliwa wymiana dyskietki) nie ufamy buforowi
        move.b  #PRB_DESEL,d0
        bsr     prb_write
        move.b  #PRB_MOTOFF,d0
        bsr     prb_write
        move.b  #PRB_DESEL,d0
        bsr     prb_write
        clr.b   disk_motor
        st      disk_spinup             ; kazdy pozniejszy start silnika (disk_motor_on) dostanie min. rozruch SPINUP_VBLANKS
        rts

; ----------------------------------------------------------------------
; disk_calibrate - cofa glowice do sciezki 0 (kroki co 3 ms do /TRK0 = 0, maks. 85), potem 18 ms
;   Wyjscie : d0 = 0 / DERR_TRK0 / DERR_TIMEOUT (flagi wg d0); disk_cyl = 0 (albo -1 po bledzie)   Niszczy: d0, d1, a1 (d2-d3 zachowane)
; ----------------------------------------------------------------------
disk_calibrate:
        bsr     ra_abort
        move.l  d2,-(sp)
        addq.l  #1,disk_calibs          ; diagnostyka: liczba kalibracji do sciezki 0 (testy: poprawka pozycji nie moze ich wywolywac)
        move.w  #-1,disk_cyl            ; pozycja nieznana, dopoki nie dojdziemy do /TRK0 (takze przy DERR_TRK0)
        clr.b   disk_fault
        bsr     settle_wait
        move.b  disk_prb,d0
        bset    #CIAB_DSKDIREC,d0       ; kierunek: ku sciezce 0
        cmp.b   disk_prb,d0
        beq.s   .dir
        bsr     prb_write
        move.w  #TICKS_18MS,d0          ; zmiana kierunku: ustalenie 18 ms
        bsr     cia_delay
.dir:   tst.b   disk_fault
        bne.s   .tmo                    ; bezpiecznik cia_wait (zmiana kierunku): awaria zegara
        moveq   #CAL_STEPS-1,d2
.c:     btst    #CIAB_DSKTRACK0,CIAA+CIAPRA
        beq.s   .at0                    ; /TRK0 nisko = jestesmy na sciezce 0
        bsr     step_pulse
        dbf     d2,.c
        moveq   #DERR_TRK0,d0
        bra.s   .out
.at0:   clr.w   disk_cyl
        move.w  #TICKS_18MS,d0          ; ustalenie glowicy
        bsr     cia_delay
        tst.b   disk_fault
        bne.s   .tmo                    ; bezpiecznik w czasie ustalania glowicy
        moveq   #DERR_OK,d0
        bra.s   .out
.tmo:   clr.b   disk_fault
        move.w  #-1,disk_cyl            ; pozycja nieznana
        moveq   #DERR_TIMEOUT,d0
.out:   move.l  (sp)+,d2
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; bufs_init - bufory sciezki na poczatek (cur_buf = mfm_buf, alt_buf = mfm_buf2), brak odczytu z wyprzedzeniem
;   Niszczy: a0 (flagi: nie)
; ----------------------------------------------------------------------
bufs_init:
        bsr     ra_abort                ; (DMA z poprzedniego zadania nie moze trwac: silnik/pozycja nowe)
        move.w  #-1,ra_trk
        ifd     LOW512_DISK
        lea     low_clean+25000,a0      ; tylko poza faza uzywania czystego tla
        else
        lea     mfm_buf,a0
        endc
        move.l  a0,cur_buf
        ifnd    LOW512_DISK
        lea     mfm_buf2,a0
        move.l  a0,alt_buf
        endc
        rts

; ----------------------------------------------------------------------
; disk_hw_init - silnik, kalibracja (pozycja nieznana po starcie)
;   Wyjscie : d0 = 0 / DERR_TRK0 (flagi)   Niszczy: d0, d1, a1
; ----------------------------------------------------------------------
disk_hw_init:
        bsr     bufs_init
        move.w  #-1,cache_trk
        move.w  #-1,disk_cyl
        bsr     disk_motor_on
        bra     disk_calibrate

; ----------------------------------------------------------------------
; disk_hw_attach - przejecie napedu po bootblocku (WP-P2b): silnik pracuje (bootblock nie robi TD_MOTOR 0), glowica stoi
;   na cylindrze, na ktorym trackdisk skonczyl czytanie programu - bez kalibracji do sciezki 0 i bez powrotu.
;   Wejscie : d0.w = cylinder glowicy (0..79)   Wyjscie: d0 = 0 (flagi)   Niszczy: d0, d1, a1
;   Algorytm: pozycja znana (disk_cyl), cache sciezki niewazny, sekwencja PRB silnika (disk_motor_on: gdy silnik pracuje od
;   bootblocka, /RDY jest nisko od razu; po zatrzymaniu (hacktro, disk_motor_off; disk_spinup) czeka min. 500 ms rozruchu). Gdyby pozycja byla zla, pierwszy odczyt nie znajdzie naglowka sciezki i zadziala zwykla sciezka
;   awaryjna disk_read_bytes (po 3. nieudanej probie kalibracja do sciezki 0 i ponowny ruch).
; ----------------------------------------------------------------------
disk_hw_attach:
        bsr     bufs_init
        move.w  #-1,cache_trk
        move.w  d0,disk_cyl
        bsr     disk_motor_on
        moveq   #DERR_OK,d0
        rts

; ----------------------------------------------------------------------
; seek_track - ustawia strone i cylinder dla sciezki d0 (numer = cyl*2 + strona)
;   Wejscie : d0.w = sciezka 0..159   Wyjscie: d0 = 0 / blad kalibracji (flagi)   Niszczy: d0, d1, a1
;   Zmiana strony: 0,1 ms; krok 3 ms; po zmianie kierunku i na koniec ruchu: 18 ms.
; ----------------------------------------------------------------------
seek_track:
        bsr     ra_abort                ; ruch glowicy: najpierw przerwij odczyt z wyprzedzeniem (jesli trwa)
        movem.l d2-d3,-(sp)
        move.w  d0,-(sp)
        bsr     settle_wait             ; dokoncz ustalanie po kroku wydanym w prestep (niszczy d0-d1/a1)
        move.w  (sp)+,d0
        move.w  d0,d2
        lsr.w   #1,d2                   ; d2 = cylinder docelowy
        move.b  disk_prb,d1
        btst    #0,d0
        bne.s   .upper
        bset    #CIAB_DSKSIDE,d1        ; strona 0 = glowica dolna: /SIDE = 1
        bra.s   .side
.upper: bclr    #CIAB_DSKSIDE,d1        ; strona 1 = glowica gorna: /SIDE = 0
.side:  cmp.b   disk_prb,d1
        beq.s   .cyl
        move.b  d1,d0
        bsr     prb_write
        move.w  #TICKS_100US,d0
        bsr     cia_delay
.cyl:   tst.w   disk_cyl
        bpl.s   .known
        bsr     disk_calibrate          ; pozycja nieznana (po bledzie): kalibracja
        bne.s   .out
.known: move.b  disk_prb,d1
        move.w  disk_cyl,d3
        cmp.w   d2,d3
        beq.s   .ok
        blo.s   .in
        bset    #CIAB_DSKDIREC,d1       ; ku sciezce 0
        sub.w   d2,d3                   ; d3 = liczba krokow
        bra.s   .dir
.in:    bclr    #CIAB_DSKDIREC,d1       ; do srodka
        neg.w   d3
        add.w   d2,d3
.dir:   cmp.b   disk_prb,d1
        beq.s   .stp
        move.b  d1,d0
        bsr     prb_write
        move.w  #TICKS_18MS,d0          ; zmiana kierunku: 18 ms
        bsr     cia_delay
.stp:   subq.w  #1,d3
.sl:    bsr     step_pulse              ; 3 ms na krok
        dbf     d3,.sl
        move.w  #TICKS_18MS,d0          ; ustalenie po ostatnim kroku
        bsr     cia_delay
        move.w  d2,disk_cyl
.ok:    moveq   #DERR_OK,d0
        tst.b   disk_fault
        beq.s   .out
        clr.b   disk_fault
        moveq   #DERR_TIMEOUT,d0        ; bezpiecznik cia_wait zadzialal
.out:   movem.l (sp)+,d2-d3
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; Odczyt sciezki DMA: dsk_dma_start / dsk_dma_wait / dsk_dma_stop (polowki dawnego dsk_read_track) i odczyt z wyprzedzeniem
;
; Dwa bufory sciezki (mfm_buf, mfm_buf2; wskazniki cur_buf = bufor z cache_trk, alt_buf = drugi). Po zakonczeniu zadania odczytu
; (disk_read_bytes, ostatnia sciezka) ra_start przestawia glowice na NASTEPNA sciezke i uruchamia jej DMA do alt_buf BEZ czekania:
; dysk czyta kolejna sciezke, gdy CPU liczy sume i dekompresuje ZX0 biezacy plik (pliki leza na dyskietce po kolei). Kolejne
; zadanie, ktore potrzebuje tej sciezki (ra_trk), czeka na koniec DMA i zamienia bufory; kazde inne zadanie, ruch glowicy
; (seek_track, disk_calibrate), nowy DMA (dsk_read_track) i zatrzymanie silnika (disk_motor_off) najpierw przerywaja
; odczyt z wyprzedzeniem (ra_abort). Diagnostyka: licznik disk_ra_used (ile razy wyprzedzenie sie przydalo).
; ----------------------------------------------------------------------

; ----------------------------------------------------------------------
; dsk_dma_start - uruchamia DMA odczytu "sciezki" (MFM_WORDS slow od pierwszego $4489) do bufora a0 (Chip), BEZ czekania
;   Wejscie : a0 = bufor (Chip, MFM_BYTES)   Wyjscie: dma_end = moment limitu (vbl_count + DSK_VBLANKS)   Niszczy: d0, d1 (a6 zachowane)
;   Sekwencja par. 2.4: DSKLEN=DK_WRITE (stop), ADKCON bity 14-8 skasowane i potem (SET|MFMPREC|WORDSYNC|FAST), DSKSYNC=$4489, DSKPT,
;   kasowanie DSKBLK, DMACON DSKEN, DSKLEN = $8000|MFM_WORDS DWA razy.
; ----------------------------------------------------------------------
dsk_dma_start:
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        move.w  #DK_WRITE,DSKLEN(a6)    ; DMA dysku stop ($4000)
        move.w  #ADKF_PRECOMP1|ADKF_PRECOMP0|ADKF_MFMPREC|ADKF_UARTBRK|ADKF_WORDSYNC|ADKF_MSBSYNC|ADKF_FAST,ADKCON(a6) ; skasuj bity 14-8 ($7f00)
        move.w  #ADKF_SETCLR|ADKF_MFMPREC|ADKF_WORDSYNC|ADKF_FAST,ADKCON(a6)   ; $9500
        move.w  #DSK_SYNC_MFM,DSKSYNC(a6)
        move.l  a0,DSKPTH(a6)           ; DSKPTH/DSKPTL: adres w Chip
        move.w  #INTF_DSKBLK,INTREQ(a6) ; skasuj stary DSKBLK
        move.w  #DMAF_SETCLR|DMAF_MASTER|DMAF_DISK,DMACON(a6)   ; $8210
        move.w  #DK_DMAEN|MFM_WORDS,DSKLEN(a6)     ; start wymaga DWOCH zapisow z rzedu
        move.w  #DK_DMAEN|MFM_WORDS,DSKLEN(a6)
        move.l  vbl_count,d1
        add.l   #DSK_VBLANKS,d1         ; moment limitu
        move.l  d1,dma_end
        move.l  (sp)+,a6
        rts

; ----------------------------------------------------------------------
; dsk_dma_stop - zatrzymuje DMA dysku i kasuje DSKBLK (po zakonczeniu odczytu albo przerwanie)   Niszczy: nic (a6 zachowane)
; ----------------------------------------------------------------------
dsk_dma_stop:
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        move.w  #DK_WRITE,DSKLEN(a6)    ; DMA stop
        move.w  #INTF_DSKBLK,INTREQ(a6)
        move.w  #INTF_DSKBLK,INTREQ(a6) ; (dwa razy)
        move.w  #DMAF_DISK,DMACON(a6)   ; wylacz DSKEN (bez SETCLR)
        move.l  (sp)+,a6
        rts

; ----------------------------------------------------------------------
; dsk_dma_wait - czeka na koniec DMA uruchomionego dsk_dma_start (odpytywanie INTREQR bit DSKBLK; limit dma_end w VBlankach),
;   potem zatrzymuje DMA   Wyjscie : d0 = 0 / DERR_TIMEOUT (flagi)   Niszczy: d0 (a6 zachowane)
; ----------------------------------------------------------------------
dsk_dma_wait:
        move.l  a6,-(sp)
        lea     CUSTOM,a6
.w:     move.w  INTREQR(a6),d0
        btst    #INTB_DSKBLK,d0
        bne.s   .done
        move.l  vbl_count,d0
        sub.l   dma_end,d0
        bmi.s   .w
        moveq   #DERR_TIMEOUT,d0        ; brak danych: brak dyskietki / silnik nie rozpedzony
        bra.s   .end
.done:  moveq   #DERR_OK,d0
.end:   move.l  (sp)+,a6
        bsr     dsk_dma_stop
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; dsk_read_track - DMA: jedna "sciezka" do cur_buf (Chip) z czekaniem na koniec
;   Wyjscie : d0 = 0 / DERR_TIMEOUT (flagi)   Niszczy: d0, d1, a0 (a6 zachowane)
; ----------------------------------------------------------------------
dsk_read_track:
        bsr     ra_abort                ; ten sam kanal DMA: wyprzedzenie nie moze trwac
        move.w  #-1,cache_trk           ; DMA nadpisuje cur_buf: cache niewazny
        movea.l cur_buf,a0
        bsr     dsk_dma_start
        bra     dsk_dma_wait

; ----------------------------------------------------------------------
; ra_abort - przerywa odczyt z wyprzedzeniem (jesli trwa; ra_trk = -1)   Niszczy: nic (flagi: tak)
; ----------------------------------------------------------------------
ra_abort:
        tst.w   ra_trk
        bmi.s   .r
        move.w  #-1,ra_trk
        bsr     dsk_dma_stop
.r:     rts

; ----------------------------------------------------------------------
; ra_start - po zakonczeniu zadania odczytu: glowica na nastepna sciezke i DMA tej sciezki do alt_buf (bez czekania)
;   Wejscie : d4.w = ostatnia sciezka zadania (jej dane sa w cur_buf)   Wyjscie: ra_trk = sciezka odczytywana z wyprzedzeniem
;   Niszczy : d0, d1, a0, a1 (d2-d3 zachowane przez seek_track)
;   Uwagi   : ruch glowicy (krok + ustalanie 21 ms co druga sciezka) jest blokujacy; pomijane na ostatniej sciezce dyskietki,
;             gdy odczyt z wyprzedzeniem juz trwa i przy bledzie pozycjonowania.
; ----------------------------------------------------------------------
ra_start:
        ifd     LOW512_DISK
        rts                             ; jeden bufor, brak asynchronicznego DMA
        else
        tst.w   ra_trk
        bpl.s   .r                      ; juz trwa (odczyt zadania szedl z cache, wyprzedzenie z poprzedniego zadania)
        move.w  d4,d0
        addq.w  #1,d0
        cmp.w   #2*(LAST_CYL+1),d0
        bhs.s   .r
        move.w  d0,-(sp)
        bsr     seek_track              ; strona/cylinder nastepnej sciezki
        move.w  (sp)+,d1
        tst.l   d0
        bne.s   .r                      ; blad pozycjonowania: bez wyprzedzenia
        move.w  d1,ra_trk
        movea.l alt_buf,a0
        bra     dsk_dma_start
.r:     rts
        endc

; ----------------------------------------------------------------------
; decode_track - dekoduje z cur_buf potrzebne sektory sciezki wprost do celu
;   Wejscie : d4.w = numer sciezki, d5.w = maska potrzebnych sektorow (bit s = sektor s), a4 = adres celu sektora 0
;             tej sciezki (cel sektora s = a4 + s*512); zmienne trk_partial (numer sektora dekodowanego przez bufor
;             posredni sec_tmp albo -1) i rq_rem (ile bajtow tego sektora skopiowac)
;   Wyjscie : d5.w = maska sektorow jeszcze brakujacych (0 = komplet), flagi wg d5
;   Niszczy : d0, d1, a0, a1 (d2-d3, d6-d7, a2-a3, a5 zachowane)
;   Algorytm: szukaj $4489, pomin kolejne $4489, sprawdz sume naglowka (XOR 10 dlugich & $55555555), info ($FF, sciezka,
;   sektor < 11); jesli sektor potrzebny: dekoduj 128 par dlugich slow liczac XOR, porownaj z suma danych, zdejmij bit maski.
;   Koszt   : ok. 94 cykli / dlugie slowo (ok. 12 tys. cykli / sektor, ok. 130 tys. / sciezka = 18 ms).
; ----------------------------------------------------------------------
decode_track:
        movem.l d2-d3/d6-d7/a2-a3/a5,-(sp)
        move.w  #-1,trk_seen
        movea.l cur_buf,a2              ; bufor biezacej sciezki (cur_buf: mfm_buf albo mfm_buf2)
        lea     MFM_BYTES-SECTOR_RAW(a2),a3  ; naglowek musi zaczynac sie przed a3, by caly sektor zmiescil sie w buforze
        move.l  #MFM_MASK,d7            ; maska bitow danych
        bra.s   .sk                     ; DMA startuje po slowie sync: bufor zaczyna sie ZA (pierwszym) $4489 - nie szukaj nowego
.scan:  cmpa.l  a3,a2
        bhs     .fin
        cmp.w   #DSK_SYNC_MFM,(a2)+
        bne.s   .scan
.sk:    cmp.w   #DSK_SYNC_MFM,(a2)+     ; pomin kolejne slowa synchronizacji
        beq.s   .sk
        subq.l  #2,a2                   ; a2 = poczatek naglowka (info, nieparzyste)
        cmpa.l  a3,a2
        bhi     .fin
        ; --- suma naglowka ---
        movea.l a2,a0
        moveq   #HSUM_LONGS-1,d2
        moveq   #0,d3
.hx:    move.l  (a0)+,d0
        eor.l   d0,d3
        dbf     d2,.hx
        and.l   d7,d3                   ; d3 = suma wyliczona
        move.l  (a0)+,d0                ; suma zapisana: nieparzyste, parzyste
        and.l   d7,d0
        add.l   d0,d0
        move.l  (a0)+,d1
        and.l   d7,d1
        or.l    d1,d0
        cmp.l   d0,d3
        bne.s   .scan                   ; zly naglowek: szukaj dalej
        ; --- info: $FF, sciezka, sektor, sektorow do przerwy ---
        move.l  (a2),d0
        move.l  4(a2),d1
        and.l   d7,d0
        add.l   d0,d0
        and.l   d7,d1
        or.l    d1,d0                   ; d0 = info
        move.l  d0,d1
        swap    d1                      ; d1.w = $FF<<8 | sciezka
        move.w  #TRK_FMT_INFO,d2
        or.w    d4,d2
        cmp.w   d2,d1
        beq.s   .mytrk
        move.w  d1,d0                   ; poprawny naglowek INNEJ sciezki: glowica stoi gdzie indziej (disk_read_bytes koryguje disk_cyl)
        and.w   #$ff00,d0
        cmp.w   #TRK_FMT_INFO,d0
        bne     .scan                   ; inny format niz $FF: nie ufamy
        and.w   #$00ff,d1               ; trk_seen = sama sciezka (0..159); -1 = brak (wczesniej zostawalo $FFxx i test bmi nigdy nie korygowal pozycji)
        cmp.w   #2*(LAST_CYL+1),d1
        bhs     .scan
        move.w  d1,trk_seen
        bra     .scan                   ; to nie ta sciezka
.mytrk:
        lsr.w   #8,d0
        and.w   #$00ff,d0               ; d0.w = numer sektora
        cmp.w   #TRK_SECTORS,d0
        bhs.s   .scan
        move.w  d0,d6                   ; d6 = sektor
        btst    d6,d5
        beq     .skip                   ; nie potrzebny albo juz wczytany
        ; --- adres celu ---
        moveq   #0,d0
        move.w  d6,d0
        lsl.l   #8,d0
        add.l   d0,d0                   ; sektor * 512
        movea.l a4,a1
        adda.l  d0,a1                   ; a1 = cel
        cmp.w   trk_partial,d6
        bne.s   .full
        move.l  a1,par_dst              ; ostatni, niepelny sektor pliku: przez bufor posredni
        lea     sec_tmp,a1
.full:  ; --- dekodowanie danych: 128 nieparzystych (od +56), 128 parzystych (od +56+512) ---
        lea     SEC_DATA(a2),a0
        lea     SEC_HALF(a0),a5
        moveq   #0,d3
        moveq   #SEC_LONGS-1,d2
.dl:    move.l  (a0)+,d0                ; nieparzyste bity (MFM)
        move.l  (a5)+,d1                ; parzyste bity (MFM)
        eor.l   d0,d3                   ; suma po surowych slowach
        eor.l   d1,d3
        and.l   d7,d0
        and.l   d7,d1
        add.l   d0,d0                   ; nieparzyste na pozycje nieparzyste
        or.l    d1,d0
        move.l  d0,(a1)+                ; cel: dlugie slowo
        dbf     d2,.dl                  ; ok. 94 cykle
        and.l   d7,d3
        move.l  SEC_DSUM(a2),d0         ; suma danych zapisana
        and.l   d7,d0
        add.l   d0,d0
        move.l  SEC_DSUM+4(a2),d1
        and.l   d7,d1
        or.l    d1,d0
        cmp.l   d0,d3
        bne     .scan                   ; zla suma danych: sektor zostaje w masce (kolejna proba)
        bclr    d6,d5
        cmp.w   trk_partial,d6
        bne.s   .skip
        movea.l par_dst,a1              ; kopia rem bajtow z bufora posredniego
        lea     sec_tmp,a0
        move.w  rq_rem,d0
        subq.w  #1,d0
.cp:    move.b  (a0)+,(a1)+
        dbf     d0,.cp
.skip:  lea     SECTOR_RAW(a2),a2       ; za ten sektor
        tst.w   d5
        bne     .scan
.fin:   movem.l (sp)+,d2-d3/d6-d7/a2-a3/a5
        tst.w   d5
        rts

; ----------------------------------------------------------------------
; disk_read_bytes - czyta d1 bajtow od sektora logicznego d0 do a0 (adres parzysty)
;   Wejscie : d0 = sektor logiczny (0..1759), d1 = liczba bajtow (> 0), a0 = cel (parzysty; zapis tylko [a0, a0+d1))
;   Wyjscie : d0 = 0 / DERR_* (flagi wg d0). Kolejne sciezki: ruch glowicy, odczyt DMA, dekodowanie.
;   Niszczy : d0, d1, a0, a1 (reszta zachowana)
;   Ponowienia: do 5 odczytow sciezki; po 3. nieudanym - kalibracja do sciezki 0 i ponowny ruch. Licznik disk_retries.
;   Zla pozycja glowicy: gdy dekoder widzi poprawne naglowki INNEJ sciezki (trk_seen), disk_cyl jest poprawiany od razu po pierwszym
;   zlym odczycie (jedno ponowienie, bez kalibracji; disk_calibs sie nie zmienia). Kalibracja zostaje na brak jakichkolwiek naglowkow.
;   Silnik: musi byc wlaczony (disk_motor_on / disk_hw_init); nie jest zatrzymywany.
; ----------------------------------------------------------------------
disk_read_bytes:
        movem.l d2-d7/a2-a6,-(sp)
        movea.l a0,a5                   ; a5 = cel dla sektora d3
        move.l  d0,d3                   ; d3 = biezacy sektor logiczny
        move.l  d1,d2
        add.l   #SECTOR_SIZE-1,d2
        lsr.l   #8,d2
        lsr.l   #1,d2                   ; d2 = liczba sektorow (zaokraglona w gore)
        beq     .ok                     ; 0 bajtow: nic do roboty
        move.l  d3,d4
        add.l   d2,d4
        cmp.l   #DISK_SECTORS,d4
        bhi     .range
        move.l  d2,d4
        subq.l  #1,d4
        lsl.l   #8,d4
        add.l   d4,d4                   ; (nsec-1)*512
        sub.l   d4,d1                   ; d1 = bajty w ostatnim sektorze (1..512)
        move.w  d1,rq_rem
        moveq   #-1,d7                  ; d7 = indeks ostatniego sektora, jesli niepelny (inaczej -1)
        cmp.w   #SECTOR_SIZE,d1
        beq.s   .trk
        move.l  d3,d7
        add.l   d2,d7
        subq.l  #1,d7
.trk:   move.l  d3,d0
        divu    #TRK_SECTORS,d0                  ; d0.w = sciezka, d0 gorne slowo = sektor w sciezce
        moveq   #0,d4
        move.w  d0,d4                   ; d4 = sciezka
        swap    d0
        moveq   #0,d6
        move.w  d0,d6                   ; d6 = pierwszy sektor w sciezce (s0)
        moveq   #TRK_SECTORS,d1
        sub.l   d6,d1                   ; d1 = sektorow do konca sciezki
        cmp.l   d2,d1
        bls.s   .cnt
        move.l  d2,d1                   ; nie wiecej niz zostalo do wczytania
.cnt:   move.w  d1,rq_cnt
        moveq   #1,d5
        lsl.w   d1,d5
        subq.w  #1,d5
        lsl.w   d6,d5                   ; d5 = maska sektorow s0 .. s0+cnt-1
        move.l  d6,d0
        lsl.l   #8,d0
        add.l   d0,d0
        movea.l a5,a4
        suba.l  d0,a4                   ; a4 = cel sektora 0 tej sciezki (moze lezec przed a5)
        move.w  #-1,trk_partial
        tst.l   d7
        bmi.s   .np
        move.l  d7,d0
        sub.l   d3,d0
        bmi.s   .np
        cmp.l   d1,d0
        bhs.s   .np
        add.w   d6,d0
        move.w  d0,trk_partial          ; sektor tej sciezki z niepelnym ostatnim sektorem pliku
.np:    suba.l  a3,a3                   ; a3 = licznik prob
        cmp.w   cache_trk,d4
        beq.s   .dec2                   ; trafienie w cache: ta sciezka jest juz w cur_buf (kolejny plik z tej samej sciezki)
        cmp.w   ra_trk,d4
        bne.s   .nora
        move.w  #-1,ra_trk              ; odczyt z wyprzedzeniem dostarcza wlasnie te sciezke (alt_buf): poczekaj (zwykle juz gotowe)
        bsr     dsk_dma_wait
        bne.s   .seek                   ; blad/limit: zwykly odczyt (seek + DMA od nowa)
        move.l  cur_buf,d0              ; zamiana buforow: alt_buf -> cur_buf
        move.l  alt_buf,cur_buf
        move.l  d0,alt_buf
        addq.l  #1,disk_ra_used
        bra.s   .dec                    ; cache_trk = d4, prestep, dekodowanie
.nora:  bsr     ra_abort                ; zadanie potrzebuje innej sciezki: przerwij niepotrzebne wyprzedzenie
.seek:  move.w  d4,d0
        bsr     seek_track
        bne     .out
.try:   move.b  #DERR_READ,rq_lasterr
        bsr     dsk_read_track
        beq.s   .dec
        move.b  #DERR_TIMEOUT,rq_lasterr
        bra.s   .bad
.dec:   move.w  d4,cache_trk             ; mfm_buf trzyma teraz cala sciezke d4 (do nastepnego DMA)
        bsr     prestep                 ; krok do nastepnego cylindra rownolegle z dekodowaniem
.dec2:  bsr     decode_track
        tst.w   d5
        beq.s   .got
.bad:   addq.l  #1,disk_retries
        move.w  trk_seen,d0             ; widziany poprawny naglowek innej sciezki: skoryguj pozycje glowicy od razu
        bmi.s   .nosn
        and.w   #$00ff,d0
        lsr.w   #1,d0                   ; cylinder widzianej sciezki (strona zgodna z wybrana)
        tst.b   settle_pend
        beq.s   .sn1
        addq.w  #1,d0                   ; prestep przesunal glowice po DMA: naglowek byl sprzed kroku
.sn1:   move.w  d0,disk_cyl
.nosn:  addq.l  #1,a3
        cmpa.w  #MAX_TRIES,a3
        bhs.s   .fail
        cmpa.w  #RECAL_TRY,a3
        bne.s   .rs
        bsr     disk_calibrate          ; po 3. probie: do sciezki 0 i z powrotem
        bne.s   .out
.rs:    move.w  d4,d0                   ; (zawsze seek: prestep mogl juz przesunac glowice)
        bsr     seek_track
        bne.s   .out
        bra.s   .try
.fail:  moveq   #0,d0
        move.b  rq_lasterr,d0
        bra.s   .out
.got:   moveq   #0,d1
        move.w  rq_cnt,d1
        add.l   d1,d3
        sub.l   d1,d2
        lsl.l   #8,d1
        add.l   d1,d1
        adda.l  d1,a5
        tst.l   d2
        bne     .trk
        bsr     ra_start                ; zadanie gotowe: dysk czyta nastepna sciezke, gdy wolajacy liczy sume/dekompresje
.ok:    moveq   #DERR_OK,d0
        bra.s   .out
.range: moveq   #DERR_RANGE,d0
.out:   movem.l (sp)+,d2-d7/a2-a6
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; disk_cache_inval - uniewaznia cache sciezki (mfm_buf): nastepny odczyt zrobi DMA (ponowienie po zlej sumie pliku)
;   Niszczy: nic
; ----------------------------------------------------------------------
disk_cache_inval:
        move.w  #-1,cache_trk
        rts

; ----------------------------------------------------------------------
; disk_read_off - czyta d1 bajtow od bajtu d0 dyskietki do a0 (wszystkie parzyste); pliki upakowane bez wyrownania do sektora
;   Wejscie : d0 = polozenie na dyskietce w bajtach (parzyste, < DISK_SECTORS*512), d1 = liczba bajtow (> 0), a0 = cel (parzysty)
;   Wyjscie : d0 = 0 / DERR_* (flagi wg d0)   Niszczy: d0, d1, a0, a1 (reszta zachowana)
;   Algorytm: poczatek w srodku sektora (o = d0 mod 512 > 0): ten jeden sektor przez sec_tmp (disk_read_bytes, 512 B), kopia
;             min(512 - o, d1) bajtow do celu; reszta (od nastepnego sektora) zwykla disk_read_bytes wprost do celu. Sektor
;             poczatkowy lezy zwykle na sciezce w cache (poprzedni plik konczy sie w tym samym sektorze), wiec bez dodatkowego DMA;
;             kopia ok. 20 cykli/bajt (srednio ok. 250 B na plik).
; ----------------------------------------------------------------------
disk_read_off:
        tst.l   d1
        bne.s   .go
        moveq   #DERR_OK,d0             ; 0 bajtow: nic do roboty
        rts
.go:    movem.l d2-d4/a2,-(sp)
        move.l  d0,d2
        move.l  d1,d3                   ; d3 = bajty do wczytania
        movea.l a0,a2                   ; a2 = cel
        move.l  d2,d4
        and.l   #SECTOR_SIZE-1,d4       ; d4 = przesuniecie w sektorze (parzyste, 0..510; .l: czysty d4 do sub.l)
        lsr.l   #8,d2
        lsr.l   #1,d2                   ; d2 = sektor poczatkowy
        tst.w   d4
        beq.s   .rest                   ; poczatek na granicy sektora
        move.l  d2,d0
        move.l  #SECTOR_SIZE,d1
        lea     sec_tmp,a0
        bsr     disk_read_bytes         ; caly sektor do sec_tmp (pelny sektor: bez bufora posredniego)
        bne.s   .out
        move.l  #SECTOR_SIZE,d1
        sub.l   d4,d1                   ; d1 = bajty uzyteczne w tym sektorze
        cmp.l   d3,d1
        bls.s   .cp
        move.l  d3,d1                   ; plik konczy sie w tym samym sektorze
.cp:    sub.l   d1,d3                   ; d3 = reszta
        lea     sec_tmp,a0
        adda.w  d4,a0
        btst    #0,d1
        bne.s   .cbb                    ; nieparzysta liczba bajtow (plik konczy sie w tym sektorze): kopia bajtowa
        lsr.w   #1,d1                   ; slowa (o i cel parzyste)
        subq.w  #1,d1
.cw:    move.w  (a0)+,(a2)+             ; 12 cykli / 2 B
        dbf     d1,.cw
        bra.s   .cpd
.cbb:   subq.w  #1,d1                   ; licznik dbf (d1 <= 512)
.cb:    move.b  (a0)+,(a2)+
        dbf     d1,.cb
.cpd:
        addq.l  #1,d2                   ; nastepny sektor
        moveq   #DERR_OK,d0
        tst.l   d3
        beq.s   .out                    ; nic wiecej
.rest:  move.l  d2,d0
        move.l  d3,d1
        movea.l a2,a0                   ; a2 parzyste: o parzyste i bajty sektora parzyste
        bsr     disk_read_bytes
.out:   movem.l (sp)+,d2-d4/a2
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; Dane
; ----------------------------------------------------------------------
        section bss,bss
        even
disk_retries:   ds.l    1               ; licznik ponowien (odczyty sciezek i pliki) - diagnostyka
disk_ra_used:   ds.l    1               ; ile razy odczyt z wyprzedzeniem dostarczyl sciezke (diagnostyka)
disk_calibs:    ds.l    1               ; licznik kalibracji do sciezki 0 (disk_calibrate) - diagnostyka
cur_buf:        ds.l    1               ; bufor sciezki z cache_trk (mfm_buf albo mfm_buf2)
alt_buf:        ds.l    1               ; drugi bufor: cel odczytu z wyprzedzeniem
dma_end:        ds.l    1               ; moment limitu biezacego DMA (vbl_count)
par_dst:        ds.l    1               ; cel niepelnego ostatniego sektora (kopia z sec_tmp)
disk_cyl:       ds.w    1               ; biezacy cylinder (-1 = nieznany)
ra_trk:        ds.w    1               ; sciezka czytana z wyprzedzeniem do alt_buf (-1 = brak)
cache_trk:      ds.w    1               ; numer sciezki wczytanej w cur_buf (-1 = brak): kolejny plik z tej sciezki bez DMA
trk_seen:       ds.w    1               ; numer sciezki (0..159) z poprawnego naglowka innej sciezki; -1 = brak
trk_partial:    ds.w    1               ; sektor sciezki dekodowany przez sec_tmp (-1 = brak)
rq_rem:         ds.w    1               ; bajty ostatniego sektora zadania (1..512)
rq_cnt:         ds.w    1               ; sektory zadania w biezacej sciezce
disk_prb:       ds.b    1               ; kopia CIA-B PRB
disk_motor:     ds.b    1               ; silnik wlaczony
disk_spinup:    ds.b    1               ; != 0: silnik zatrzymany (hacktro, disk_motor_off), disk_motor_on odczeka min. SPINUP_VBLANKS
settle_pend:    ds.b    1               ; timer ustalania glowicy (prestep) trwa
disk_fault:     ds.b    1               ; DERR_TIMEOUT po zadzialaniu bezpiecznika cia_wait (kasowane przez seek_track)
rq_lasterr:     ds.b    1               ; kod ostatniej nieudanej proby (DERR_READ / DERR_TIMEOUT)
                even                    ; (wyrownanie: sec_tmp i disk_dir pod parzystym adresem)
sec_tmp:        ds.b    SECTOR_SIZE     ; bufor posredni na niepelny ostatni sektor pliku
disk_dir:       ds.b    DIR_BYTES       ; kopia katalogu SA5D (DIR_SECTORS sektorow od DIR_SEC; bootblock zostawil go w BI_BUF), wpisy od +DIR_HDR_SIZE

        section chip_misc,bss_c
        cnop    0,4
        ifnd    LOW512_DISK
mfm_buf:        ds.b    MFM_BYTES       ; surowa sciezka MFM (Chip, 13 312 B)
mfm_buf2:       ds.b    MFM_BYTES       ; drugi bufor sciezki (odczyt z wyprzedzeniem)
        endc
