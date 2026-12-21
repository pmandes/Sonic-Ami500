; bootblock.s - bootblock SonicAmi500 (WP-P1), 1024 B, vasm -Fbin, kod niezalezny od pozycji
;
; Budowa:  vasmm68k_mot -m68000 -Fbin -I include [-DDEBUG=1] src/boot/bootblock.s -o bootblock.bin
; Plik wynikowy to sam kod i pola naglowka (do offsetu konca kodu); tools/adf.py dopelnia go zerami
; do 1024 B, lata parametry (BB_PROG_OFFSET/LEN/BUILD_ID/PROG_SUM) i liczy sume kontrolna (offset 4).
; WP-P2b (zimny start): jeden DoIO czyta katalog SA5D (sektory 2-9, DIR_SECTORS) i program (od sektora PROG_SEC = 10) - katalog laduje sie do bufora
; tuz przed programem i jest przekazywany programowi (a0); silnik napedu NIE jest zatrzymywany (program zaraz go uzywa),
; chyba ze blad (fail: MOTOR_STOP_RAW). BOOT_TIME: TOD przy wejsciu przekazany w d3 (startup.s -> bt_boot_tod).
;
; Wejscie z KS 1.3/2.x (trackdisk): a6 = ExecBase, a1 = IOStdReq otwartego trackdisk.device (DF0),
; tryb uzytkownika, wielozadaniowosc i przerwania wlaczone. NASZ BOOTBLOCK NIE WRACA.
;
; Przebieg (plan-platforma.md par. 2.1 i 2.2):
;   1. (DEBUG) AvailMem(Chip) i AvailMem(Chip|Largest) -> na stos (przekazane programowi w d1/d2)
;   2. AllocMem(DIR_BYTES + prog_len, MEMF_CHIP)  - bufor tymczasowy: katalog (DIR_BYTES = 4096 B, 8 sektorow) i caly plik programu (trackdisk 1.3: Chip)
;   3. DoIO CMD_READ DIR_BYTES + prog_len B z offsetu DIR_SEC*512 (katalog + program, jeden odczyt); blad -> czerwony ekran
;   4. (silnik zostaje wlaczony: disk_motor_on programu widzi /RDY od razu; przy KAZDYM bledzie (fail) silnik gasi MOTOR_STOP_RAW)
;      build_id katalogu (+8) == bb_build_id, inaczej czerwony ekran (obraz z jednego buildu)
;   5. suma obrazu programu (dlugie slowa, od bufora + DIR_BYTES) == prog_sum, inaczej czerwony ekran (wykrywa uszkodzony sektor,
;      ktorego MFM nie wykrylby - np. zly plik; ADF nie ma sum sektorow)
;   6. mini-loader hunkow: HEADER, CODE, DATA, BSS, RELOC32, END; tablica adresow hunkow na stosie
;   7. skok do hunka 0: a6 = ExecBase, a0 = bufor tymczasowy (= KATALOG SA5D, DIR_BYTES = 4096 B; program lezy w nim od +DIR_BYTES; po skopiowaniu katalogu przez disk_init bufor staje sie pula POOL_CHIPX),
;      d0 = prog_len, d1/d2 = AvailMem (DEBUG)
;
; Bledy = kolor ekranu + petla (bez petli opozniajacych): czerwony BBERR_READ, zolty BBERR_HUNK,
; fioletowy BBERR_MEM. Przy bledzie wylaczamy Copper i przerwania, zeby system nie zmienil koloru.
;
; Rejestry w calym kodzie:
;   a6 = ExecBase     a5 = IORequest, potem wskaznik wypelniania tablicy   a4 = pola naglowka, potem tablica adresow
;   a3 = bufor (katalog) a2 = strumien hunkow (bufor + DIR_BYTES)          d7 = prog_len
;   d6 = rozmiar tablicy adresow w bajtach (4 x liczba hunkow)             d5 = indeks biezacego hunka (x4)

        include "platform.i"
        ifd     A500_512
        include "macros.i"
LVO_AllocAbs    equ -204
        endc

        xdef    start

; ----------------------------------------------------------------------
; Naglowek bootblocka (offsety $000-$01d, patrz BB_* w platform.i)
; ----------------------------------------------------------------------
        dc.b    'DOS',0                 ; $000 typ systemu plikow (OFS), wymagane przez KS
        dc.l    0                       ; $004 suma kontrolna - wypelnia adf.py
        dc.l    880                     ; $008 blok root (ignorowany, zgodnosc)
        bra.s   start                   ; $00c wejscie (KS skacze pod offset 12)
bb_prog_offset: dc.l 0                  ; $00e offset programu na dysku, bajty (lata adf.py)
bb_prog_len:    dc.l 0                  ; $012 dlugosc obrazu programu, bajty, wielokrotnosc 512
bb_build_id:    dc.l 0                  ; $016 identyfikator builda (porownywany z build_id katalogu, krok 4)
bb_prog_sum:    dc.l 0                  ; $01a suma dlugich slow obrazu programu mod 2^32

; ----------------------------------------------------------------------
; start - punkt wejscia; patrz opis na gorze pliku
; ----------------------------------------------------------------------
start:
        movea.l a1,a5                   ; a5 = IORequest trackdisk
        lea     bb_prog_offset(pc),a4   ; a4 = pola naglowka (PIC)

        ifd     BOOT_TIME
        moveq   #0,d0                   ; (BOOT_TIME) TOD CIA-A przy wejsciu do bootblocka -> na stos (do d3 programu)
        move.b  CIAA+CIATODHI,d0
        lsl.l   #8,d0
        move.b  CIAA+CIATODMID,d0
        lsl.l   #8,d0
        move.b  CIAA+CIATODLOW,d0
        move.l  d0,-(sp)
        endc
        ifd     DEBUG
        ifnd    A500_512
        move.l  #MEMF_CHIP,d1           ; ile Chip wolnego w chwili startu bootblocka
        jsr     LVO_AvailMem(a6)
        move.l  d0,-(sp)                ; (wyzszy adres na stosie) AvailMem Chip
        move.l  #MEMF_CHIP|MEMF_LARGEST,d1
        jsr     LVO_AvailMem(a6)
        move.l  d0,-(sp)                ; najwiekszy blok Chip
        endc
        endc

        ; --- 2. bufor tymczasowy w Chip: katalog + program ---
        move.l  bb_prog_len-bb_prog_offset(a4),d7 ; d7 = prog_len
        move.l  d7,d0
        add.l   #DIR_BYTES,d0
        ifd     A500_512
        cmp.l   #$1f000,d0              ; strumien nie moze dotknac katalogu docelowego
        bhi     err_mem
        lea     $60000,a1
        jsr     LVO_AllocAbs(a6)
        cmp.l   #$60000,d0
        bne     err_mem
        else
        moveq   #MEMF_CHIP,d1
        jsr     LVO_AllocMem(a6)
        endc
        tst.l   d0
        beq     err_mem
        movea.l d0,a3                   ; a3 = bufor

        ; --- 3. odczyt katalogu i programu jednym DoIO (sektory 2.. - katalog od DIR_SEC, program od PROG_SEC = DIR_SEC + DIR_SECTORS) ---
        move.w  #CMD_READ,IO_COMMAND(a5)
        move.l  d7,d0
        add.l   #DIR_BYTES,d0
        move.l  d0,IO_LENGTH(a5)
        move.l  a3,IO_DATA(a5)
        move.l  #DIR_SEC*SECTOR_SIZE,IO_OFFSET(a5)
        movea.l a5,a1
        jsr     LVO_DoIO(a6)
        tst.b   IO_ERROR(a5)
        bne     err_read                ; blad odczytu (fail zatrzymuje silnik)

        ; --- 4. build_id katalogu (+DIRH_BUILD_ID) musi byc taki jak w bootblocku ---
        move.l  DIRH_BUILD_ID(a3),d0
        cmp.l   bb_build_id-bb_prog_offset(a4),d0
        bne     err_read

        ; --- 5. suma obrazu programu: s = rol.l #1,s; s += dlugie slowo (jak katalog); <= 65536 dlugich slow (256 KiB) ---
        lea     DIR_BYTES(a3),a0
        move.l  d7,d0
        lsr.l   #2,d0
        subq.w  #1,d0                   ; licznik dbf
        moveq   #0,d1
.sum:   rol.l   #1,d1
        add.l   (a0)+,d1                ; 22 cykle / dlugie slowo
        dbf     d0,.sum
        cmp.l   bb_prog_sum-bb_prog_offset(a4),d1
        bne     err_read

        ifd     A500_512
        ; Po ostatnim wywolaniu Exec nie wracamy do systemu.
        ifd     BOOT_TIME
        move.l  (sp),d3
        endc
        lea     bb512_super(pc),a5
        jsr     LVO_Supervisor(a6)
        bra.s   *
bb512_super:
        move.w  #SR_SUPER_NOINT,sr
        lea     CUSTOM,a6
        WAITBLIT
        move.w  #INTF_ALL,INTENA(a6)
        move.w  #INTF_ALL,INTREQ(a6)
        move.w  #INTF_ALL,INTREQ(a6)
        move.w  #DMAF_ALL,DMACON(a6)
        ; Caly bootblock jest PIC; kopia chroni kod przed zapisem hunkow.
        lea     start-BB_CODE(pc),a0
        lea     $400,a1
        move.w  #255,d0
.bbcopy: move.l (a0)+,(a1)+
        dbf     d0,.bbcopy
        lea     $400+bb512_low-start+BB_CODE,a0
        jmp     (a0)
bb512_low:
        lea     $400,sp                 ; tablice rosna w dol, poza kodem
        ifd     BOOT_TIME
        move.l  d3,$200                 ; poza stosem i tablicami (maks. 32 hunki)
        endc
        movea.l a3,a0
        lea     $7f000,a1
        move.w  #DIR_BYTES/4-1,d0
.dircopy: move.l (a0)+,(a1)+
        dbf     d0,.dircopy
        endc

        ; --- 6. mini-loader hunkow ---
        lea     DIR_BYTES(a3),a2        ; a2 = strumien pliku hunk (program za katalogiem)
        cmpi.l  #HUNK_HEADER,(a2)+
        bne     err_hunk
        tst.l   (a2)+                   ; liczba nazw bibliotek musi byc 0
        bne     err_hunk
        move.l  (a2)+,d6                ; d6 = N hunkow
        ifd     A500_512
        tst.l   d6
        beq     err_hunk
        cmp.l   #32,d6
        bhi     err_hunk
        endc
        addq.l  #8,a2                   ; pomin first i last
        move.w  d6,d4
        subq.w  #1,d4                   ; d4 = licznik petli alokacji
        lsl.l   #2,d6                   ; d6 = 4N
        suba.l  d6,sp                   ; tablica adresow hunkow na stosie
        movea.l sp,a4                   ; a4 = tablica (pola naglowka juz niepotrzebne)
        movea.l a4,a5                   ; a5 = wskaznik wypelniania

        ifd     A500_512
        suba.l  d6,sp                   ; tablica rozmiarow alokacji w longach
        movea.l sp,a1                   ; wpisy BSS zostana do pozniejszego zerowania
        move.l  #$800,d3                ; kolejny adres hunka
        endc

        ; alokacja: AllocMem(rozmiar x 4, PUBLIC|CLEAR [|CHIP]); bit 30 rozmiaru = Chip, bit 31 ignorowany
.al:    move.l  (a2)+,d0
        ifd     A500_512
        and.l   #$3fffffff,d0
        move.l  d0,(a1)+                ; pelny rozmiar z naglowka, nie bloku
        lsl.l   #2,d0
        move.l  d3,(a5)+
        add.l   d0,d3
        addq.l  #7,d3
        and.l   #$fffffff8,d3
        cmp.l   #$7f000,d3
        bhi     err_mem
        else
        move.l  #MEMF_PUBLIC|MEMF_CLEAR,d1
        btst    #30,d0
        beq.s   .nochip
        moveq   #MEMF_CHIP,d2
        or.l    d2,d1                   ; (MEMF_CHIP|PUBLIC|CLEAR)
.nochip:
        and.l   #$3fffffff,d0
        lsl.l   #2,d0                   ; rozmiar w bajtach
        jsr     LVO_AllocMem(a6)
        move.l  d0,(a5)+                ; adres[i] (flagi ustawione wg d0)
        beq     err_mem
        endc
        dbf     d4,.al

        ; petla blokow: kazdy hunk to {CODE|DATA|BSS} [RELOC32...] END
        moveq   #0,d5                   ; d5 = indeks biezacego hunka x 4
.hunk:  movea.l (a4,d5.w),a0            ; a0 = adres biezacego hunka
.blk:   move.l  (a2)+,d0
        and.l   #$3fffffff,d0           ; typ bloku (bity 30/31 to flagi pamieci)
        cmpi.l  #HUNK_END,d0
        beq.s   .end
        cmpi.l  #HUNK_RELOC32,d0
        beq.s   .rel
        cmpi.l  #HUNK_BSS,d0
        beq.s   .bss
        cmpi.l  #HUNK_CODE,d0
        beq.s   .copy
        cmpi.l  #HUNK_DATA,d0
        bne     err_hunk
.copy:  move.l  (a2)+,d1                ; dlugosc w dlugich slowach
        ifd     A500_512
        movea.l sp,a1
        move.l  (a1,d5.w),d2            ; caly obszar CODE/DATA musi byc ponizej strumienia
        cmp.l   d2,d1
        bhi     err_hunk                ; blok nie moze przekroczyc alokacji
        clr.l   (a1,d5.w)               ; nie zeruj go ponownie po relokacji
        move.l  d2,d0
        lsl.l   #2,d0
        add.l   a0,d0
        cmp.l   #$61000,d0
        bhi     err_mem
        movea.l a0,a1
        tst.l   d2
        beq.s   .zerodone
.zerocode:
        clr.l   (a1)+                   ; takze ogon niewystepujacy w bloku pliku
        subq.l  #1,d2
        bne.s   .zerocode
.zerodone:
        endc
        movea.l a0,a1
        subq.l  #1,d1
        bmi.s   .blk                    ; pusty blok
.cp:    move.l  (a2)+,(a1)+             ; kopia obrazu (20 cykli / dlugie slowo)
        dbf     d1,.cp
        bra.s   .blk
.bss:
        addq.l  #4,a2                   ; 512: po odczytaniu strumienia, inaczej AllocMem
        bra.s   .blk
.rel:   move.l  (a2)+,d1                ; n offsetow (0 = koniec RELOC32)
        beq.s   .blk
        move.l  (a2)+,d2                ; numer hunka docelowego
        lsl.l   #2,d2
        move.l  (a4,d2.w),d3            ; d3 = adres bazowy hunka docelowego
        subq.w  #1,d1
.rl:    move.l  (a2)+,d4                ; offset w biezacym hunku
        add.l   d3,(a0,d4.l)            ; relokacja: dodaj adres hunka docelowego
        dbf     d1,.rl
        bra.s   .rel
.end:   addq.w  #4,d5
        cmp.w   d6,d5
        ifd     A500_512
        blo.w   .hunk
        else
        blo.s   .hunk
        endc

        ifd     A500_512
        moveq   #0,d5
.clearbss:
        movea.l sp,a1
        move.l  (a1,d5.w),d1
        beq.s   .nextbss
        movea.l (a4,d5.w),a1
.clearword: clr.l (a1)+
        subq.l  #1,d1
        bne.s   .clearword
.nextbss:
        addq.w  #4,d5
        cmp.w   d6,d5
        blo.s   .clearbss
        endc

        ; --- 7. skok do hunka 0 ---
        ifd     A500_512
        lea     $7f000,a0
        else
        movea.l a3,a0                   ; a0 = bufor tymczasowy (niezwalniany); zaczyna sie katalogiem SA5D
        endc
        move.l  d7,d0                   ; d0 = prog_len
        ifd     A500_512
        moveq   #0,d1
        moveq   #0,d2
        else
        ifd     DEBUG
        movea.l a4,a2
        adda.l  d6,a2                   ; a2 = koniec tablicy = dane zapisane w kroku 1
        move.l  (a2)+,d2                ; najwiekszy blok Chip
        move.l  (a2),d1                 ; AvailMem Chip
        else
        moveq   #0,d1
        moveq   #0,d2
        endc
        endc
        ifd     BOOT_TIME
        ifd     A500_512
        move.l  $200,d3
        else
        movea.l a4,a2
        adda.l  d6,a2
        ifd     DEBUG
        addq.l  #8,a2                   ; pomin dane DEBUG (2 dlugie slowa)
        endc
        move.l  (a2),d3                 ; d3 = TOD z wejscia do bootblocka (startup.s -> bt_boot_tod)
        endc
        endc
        movea.l (a4),a1                 ; hunk 0 = kod, wejscie od jego poczatku
        jmp     (a1)

; ----------------------------------------------------------------------
; Bledy: kolor w d0, Copper i przerwania wylaczone, petla bez konca
; ----------------------------------------------------------------------
err_read:
        move.w  #BBERR_READ,d0
        bra.s   fail
err_hunk:
        move.w  #BBERR_HUNK,d0
        bra.s   fail
err_mem:
        move.w  #BBERR_MEM,d0
fail:   MOTOR_STOP_RAW                      ; silnik DF0 stop wprost przez CIA-B (a5 bywa juz tablica - bez DoIO)
        move.w  #INTF_ALL,INTENA+CUSTOM     ; wylacz wszystkie przerwania (bez SETCLR = skasuj)
        move.w  #DMAF_ALL,DMACON+CUSTOM     ; wylacz cale DMA (kolor 0 zostaje na stale)
.l:     move.w  d0,COLOR00+CUSTOM
        bra.s   .l
