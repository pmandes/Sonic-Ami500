; loader.s - katalog SA5D i ladowanie plikow z dyskietki (WP-P2), plan-platforma.md par. 2.3, 2.5
;
; disk_init   : (pierwsze wywolanie: hacktro, pakiet muzyki; kolejne: main.s) przejecie napedu po bootblocku (silnik pracuje od bootblocka albo - po hacktro - jest wlaczany od nowa z min. 500 ms rozruchu, glowica na cylindrze konca programu - disk_hw_attach, bez
;               kalibracji i bez odczytu) + kopia katalogu (4 KiB) z BI_BUF (bootblock czytal go razem z programem) + wyznaczenie POOL_CHIPX (reszta bufora bootblocka) + kontrola katalogu
;               (magia 'SA5D', fmt = 2, liczba wpisow, suma rol.l/add.l; build_id zgodny z bootblockiem sprawdza juz bootblock).
; load_asset  : plik po id: odczyt, kontrola sumy z katalogu (ponowienie przy bledzie), ewentualna dekompresja ZX0
;               (w miejscu, z delta z katalogu). Silnik jest wlaczany leniwie i NIE jest gaszony - robi to wolajacy
;               (disk_motor_off) po zakonczeniu ladowania.
; disk_sum_rol: suma pliku (wspolna z tools/adf.py: sum_rol_longs).

        include "platform.i"
        include "macros.i"
        include "pools.i"

        xref    disk_cyl, disk_hw_attach, disk_motor_on, disk_read_off, disk_dir, disk_retries, disk_motor, disk_hw_init, disk_cache_inval
        xref    zx0_decompress, boot_info
        xdef    disk_init, load_asset, disk_sum_rol, disk_find, chipx_base, chipx_size

LAST_SEC_PROG   equ PROG_SEC-1          ; ostatni sektor programu = LAST_SEC_PROG + prog_len/512
SUM_TRIES       equ 3                   ; maks. odczytow pliku przy bledzie sumy (1 + 2 ponowienia)

        section code,code

; ----------------------------------------------------------------------
; disk_sum_rol - suma kontrolna: s = rol.l #1,s ; s += dlugie slowo (big-endian), ogon < 4 B dopelniony zerami
;   Wejscie : a0 = dane (parzysty adres), d0 = liczba bajtow (< 256 KiB: licznik dbf .w; pliki >= 256 KiB odrzuca adf.py)
;   Wyjscie : d0 = suma           Niszczy: d0, d1, a0, a1 (d2 zachowane)
;   Koszt   : rol.l #1,Dn 10 + add.l (a0)+,Dn 14 + dbf 10 = 34 cykle / 4 B (90 KiB = ok. 0,2 s CPU)
;   Odpowiednik Pythona: tools/adf.py sum_rol_longs.
; ----------------------------------------------------------------------
disk_sum_rol:
        move.l  d2,-(sp)
        move.l  d0,d2                   ; d2 = bajty
        move.l  d0,d1
        lsr.l   #2,d1                   ; d1 = pelne dlugie slowa
        moveq   #0,d0                   ; suma
        subq.w  #1,d1
        bcs.s   .tail                   ; borrow = 0 pelnych slow (bmi psulo sie > 32767 slow = 128 KiB)
.l:     rol.l   #1,d0
        add.l   (a0)+,d0
        dbf     d1,.l
.tail:  and.w   #3,d2                   ; ogon 1-3 B
        beq.s   .done
        clr.l   -(sp)                   ; 4 B zer na stosie
        movea.l sp,a1
        subq.w  #1,d2
.c:     move.b  (a0)+,(a1)+             ; ogon na poczatek, reszta zera
        dbf     d2,.c
        move.l  (sp)+,d1
        rol.l   #1,d0
        add.l   d1,d0
.done:  move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; disk_init - przejecie napedu po bootblocku i kontrola katalogu
;   Wyjscie : d0 = 0 / DERR_* dodatni (flagi wg d0)   Niszczy: d0, d1, a0, a1
;   Algorytm: (1) cylinder glowicy = ostatni sektor programu (PROG_SEC - 1 + BI_LEN/512) / 11 / 2: tam trackdisk skonczyl
;             czytanie, a bootblock zostawil silnik wlaczony (hacktro go zatrzymuje: disk_spinup) - disk_hw_attach (silnik + pozycja, bez kalibracji i odczytu).
;             Kolejne wywolanie (hacktro czyta pakiet muzyki, potem main.s): glowica stoi na disk_cyl - disk_hw_attach bez kalibracji; gdy disk_cyl < 0 - disk_hw_init (kalibracja).
;             (2) kopia katalogu (DIR_BYTES = 4 KiB) z BI_BUF do disk_dir; po niej caly bufor bootblocka (katalog + program juz zrelokowany
;             w hunkach) jest wolny: chipx_base = BI_BUF, chipx_size = min(POOL_CHIPX_SIZE, DIR_BYTES + BI_LEN) wyrownane do 8 B
;             (POOL_CHIPX, assets.s: chipx_sync). (3) kontrola naglowka.
;   Suma katalogu liczona z polem dir_sum (+16) wyzerowanym (jak w adf.py), po czym pole jest przywracane.
;   Uwaga   : build_id katalogu = build_id bootblocka sprawdza bootblock (przed relokacja programu).
; ----------------------------------------------------------------------
disk_init:
        movem.l d2/a2,-(sp)
        BTMARK  "disk_init_start"       ; (BOOT_TIME) poczatek disk_init
        tst.b   init_done
        bne.s   .again                  ; kolejne wywolanie: bootblock juz nic nie pamieta (kalibracja tylko przy nieznanej pozycji glowicy)
        lea     boot_info,a0
        move.l  BI_LEN(a0),d0           ; prog_len (wielokrotnosc 512)
        lsr.l   #8,d0
        lsr.l   #1,d0                   ; sektory programu
        add.l   #LAST_SEC_PROG,d0       ; d0 = ostatni sektor programu
        divu    #TRK_SECTORS,d0         ; d0.w = sciezka
        lsr.w   #1,d0                   ; cylinder (sciezka / 2)
        bsr     disk_hw_attach
        movea.l boot_info+BI_BUF,a0     ; katalog w buforze bootblocka
        lea     disk_dir,a1
        move.w  #DIR_BYTES/4-1,d0
.cd:    move.l  (a0)+,(a1)+             ; kopia 4 KiB (1024 dlugich slow, ok. 31 tys. cykli = 4 ms)
        dbf     d0,.cd
        ifnd    A500_512
        movea.l boot_info+BI_BUF,a0     ; POOL_CHIPX = bufor bootblocka (katalog juz skopiowany; program zrelokowany w hunkach)
        move.l  a0,chipx_base
        move.l  boot_info+BI_LEN,d0
        add.l   #DIR_BYTES,d0           ; rozmiar bufora
        cmp.l   #POOL_CHIPX_SIZE,d0
        bls.s   .cx
        move.l  #POOL_CHIPX_SIZE,d0     ; pojemnosc stala (adf.py / krok 70 gwarantuja bufor >= POOL_CHIPX_SIZE)
.cx:    and.l   #-POOL_ALIGN,d0
        move.l  d0,chipx_size
        endc                            ; 512 KiB: BI_BUF wskazuje tylko katalog, nie bufor puli
        st      init_done
        bra.s   .chk
.again: move.w  disk_cyl,d0             ; kolejne wywolanie (hacktro wczytuje pakiet muzyki, potem main.s znow wola disk_init):
        bmi.s   .full                   ; glowica nie ruszala sie od ostatniego odczytu - pozycja znana (disk_cyl >= 0)
        bsr     disk_hw_attach          ; silnik od nowa (z rozruchem 500 ms wg disk_spinup), bez kalibracji do sciezki 0
        bra.s   .chk
.full:  bsr     disk_hw_init            ; pozycja nieznana: silnik + kalibracja do sciezki 0 (katalog zostaje w disk_dir)
        bne.s   .out
.chk:   lea     disk_dir,a2             ; a2 = katalog
        moveq   #DERR_DIR,d0
        cmp.l   #DIR_MAGIC,(a2)
        bne.s   .out
        cmp.w   #DIR_FMT_VER,DIRH_FMT(a2)
        bne.s   .out
        cmp.w   #DIR_MAX_ENTRIES,DIRH_COUNT(a2)
        bhi.s   .out
        move.l  DIRH_SUM(a2),d2         ; zapisana suma
        clr.l   DIRH_SUM(a2)
        movea.l a2,a0
        move.l  #DIR_BYTES,d0
        bsr     disk_sum_rol
        move.l  d2,DIRH_SUM(a2)         ; przywroc pole
        moveq   #DERR_DIR,d1
        cmp.l   d2,d0
        bne.s   .bad                    ; zla suma katalogu
        moveq   #DERR_OK,d0
        bra.s   .ret
.bad:   move.l  d1,d0
.out:
.ret:   BTMARK  "disk_init_end"         ; (BOOT_TIME) koniec disk_init (d0 zachowane)
        movem.l (sp)+,d2/a2
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; disk_find - wpis katalogu pliku o danym id
;   Wejscie : d0.w = id   Wyjscie: a0 = wpis (DIRE_*) albo 0; flagi wg a0 (tst.l)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
disk_find:
        lea     disk_dir,a0
        move.w  DIRH_COUNT(a0),d1
        beq.s   .none
        subq.w  #1,d1
        lea     DIR_HDR_SIZE(a0),a0
.f:     cmp.w   DIRE_ID(a0),d0
        beq.s   .ok
        lea     DIR_ENTRY_SIZE(a0),a0
        dbf     d1,.f
.none:  suba.l  a0,a0
.ok:    move.l  a0,d0
        rts

; ----------------------------------------------------------------------
; load_asset - laduje plik o numerze d0 do a0
;   Wejscie : d0.w = id pliku, a0 = bufor docelowy (adres parzysty), d1.l = pojemnosc bufora w bajtach
;             pojemnosc >= unpacked (raw) albo >= unpacked + delta + 2 (ZX0: dekompresja w miejscu; wejscie spakowane
;             lezy na koncu bufora, adres = dst + unpacked + delta - stored, zaokraglony do parzystego)
;   Wyjscie : d0 = rozmiar po rozpakowaniu (> 0) albo -DERR_* (ujemny; flagi wg d0). Przy bledzie zawartosc bufora
;             jest nieokreslona. Niszczy: d0, d1, a0, a1 (reszta zachowana).
;   Algorytm: znajdz wpis -> (ZX0: oblicz adres wejscia) -> disk_read_off -> suma z katalogu (przy bledzie
;             ponowny odczyt, maks. SUM_TRIES; kazde ponowienie liczone w disk_retries) -> zx0_decompress.
;   Silnik wlaczany leniwie, bez wygaszania (wolajacy: disk_motor_off).
; ----------------------------------------------------------------------
load_asset:
        movem.l d2-d7/a2-a4,-(sp)
        movea.l a0,a3                   ; a3 = dst
        move.l  d1,d6                   ; d6 = pojemnosc
        lea     disk_dir,a2
        move.w  DIRH_COUNT(a2),d2
        beq.s   .noent
        subq.w  #1,d2
        lea     DIR_HDR_SIZE(a2),a2     ; a2 = pierwszy wpis
.find:  cmp.w   DIRE_ID(a2),d0
        beq.s   .found
        lea     DIR_ENTRY_SIZE(a2),a2
        dbf     d2,.find
.noent: moveq   #-DERR_NOENT,d0
        bra     .out
.found: move.l  DIRE_UNPACKED(a2),d5    ; d5 = rozmiar po rozpakowaniu
        move.l  DIRE_STORED(a2),d4      ; d4 = rozmiar na dysku
        movea.l a3,a4                   ; a4 = adres odczytu (raw: dst)
        ifd     DEBUG
        tst.b   DIRE_MEMCLASS(a2)       ; asercja: plik Chip musi miec cel w Chip (koniec bufora < 2 MiB: Chip ECS maks.)
        beq.s   .mcok
        move.l  a3,d0
        add.l   d6,d0
        cmp.l   #CHIP_END,d0
        bls.s   .mcok
        moveq   #-DERR_MEM,d0
        bra     .out
.mcok:
        endc
        move.b  DIRE_CODEC(a2),d0
        cmp.b   #CODEC_ZX0,d0
        beq.s   .zx
        tst.b   d0
        beq.s   .raw
        moveq   #-DERR_DIR,d0           ; nieznany kodek w katalogu
        bra     .out
.raw:   cmp.l   d5,d6                   ; raw: pojemnosc >= unpacked
        blo     .size
        bra.s   .rd
.zx:    moveq   #0,d0
        move.w  DIRE_DELTA(a2),d0
        add.l   d5,d0
        addq.l  #2,d0                   ; unpacked + delta + 2
        cmp.l   d0,d6
        blo     .size
        subq.l  #2,d0
        sub.l   d4,d0                   ; unpacked + delta - stored
        lea     (a3,d0.l),a4
        move.l  a4,d0
        addq.l  #1,d0
        and.l   #-2,d0                  ; zaokraglenie w gore do parzystego
        movea.l d0,a4
.rd:    tst.b   disk_motor
        bne.s   .on
        bsr     disk_motor_on           ; silnik zgaszony przez wolajacego: wlacz (pozycja glowicy zapamietana)
.on:    moveq   #SUM_TRIES-1,d7         ; d7 = pozostale proby
.try:   moveq   #0,d0
        move.w  DIRE_START16(a2),d0
        lsl.l   #4,d0                   ; polozenie pliku w bajtach (jednostki 16 B)
        move.l  d4,d1
        movea.l a4,a0
        bsr     disk_read_off
        bne.s   .rderr
        movea.l a4,a0
        move.l  d4,d0
        bsr     disk_sum_rol
        cmp.l   DIRE_SUM(a2),d0
        beq.s   .sumok
        addq.l  #1,disk_retries         ; zla suma pliku: ponow odczyt (uniewaznij cache sciezki: inaczej te same bajty z mfm_buf)
        bsr     disk_cache_inval
        dbf     d7,.try
        moveq   #-DERR_SUM,d0
        bra.s   .out
.rderr: neg.l   d0                      ; blad niskiego poziomu
        bra.s   .out
.sumok: cmp.b   #CODEC_ZX0,DIRE_CODEC(a2)
        beq.s   .unpack
        move.l  d5,d0                   ; raw: gotowe
        bra.s   .out
.unpack:movea.l a4,a0
        movea.l a3,a1
        bsr     zx0_decompress          ; a1 = koniec wyjscia
        suba.l  a3,a1
        move.l  a1,d0
        cmp.l   d5,d0
        bne.s   .zxbad
        move.l  d5,d0
        bra.s   .out
.zxbad: moveq   #-DERR_ZX0,d0
        bra.s   .out
.size:  moveq   #-DERR_SIZE,d0
.out:   movem.l (sp)+,d2-d7/a2-a4
        tst.l   d0
        rts

        section bss,bss
        even
chipx_base:     ds.l    1               ; POOL_CHIPX: baza (BI_BUF), ustawia disk_init; czyta assets.s (chipx_sync) i kod z poza assets.s
chipx_size:     ds.l    1               ; POOL_CHIPX: pojemnosc w bajtach (0 = disk_init jeszcze nie wolany)
init_done:      ds.b    1               ; disk_init wykonany raz po bootblocku (kolejne wywolania: disk_hw_attach przy znanym disk_cyl, inaczej disk_hw_init z kalibracja)
        even
