; whddisk.s - "dysk" gry pod WHDLoad (wersja WHDLoad, issue #35); zastepuje src/platform/disk.s w buildzie --media whd
;
; Ten sam interfejs publiczny co disk.s (loader.s, assets.s, hacktro.s, main.s, actbind.s niezmienione), ale odczyt idzie przez
; resload_DiskLoad (obraz dyskietki Data/Disk.1 = ADF tego samego builda, te same przesuniecia, katalog SA5D, sumy i ZX0 bez zmian).
; Silnik, glowica, kalibracja i DMA dysku nie istnieja: odpowiednie wejscia sa pustymi procedurami zwracajacymi 0.
;
; Kontrakt resload: baza w whd_resload (whd.s), wolanie jsr RL_DISKLOAD(a2); d0/d1/a0/a1 sa robocze, reszta zachowana; przerwania
; zostaja wlaczone, stos = biezacy (wystarczy kilkaset bajtow). Flaga WHDLF_NoError w Slave'ie: blad odczytu konczy gre w WHDLoad
; (resload nie wraca), wiec kody DERR_* ponizej to tylko pas bezpieczenstwa.
; RYZYKO (bgload.s): act_load biegnie na drugim stosie jako koroutyna, a haczyk VERTB moze przelaczyc watek w trakcie resload_DiskLoad
; (przy Preload resload kopiuje z pamieci - przelaczenie w srodku kopii jest nieszkodliwe; bez Preload WHDLoad wchodzi do systemu
; po dane, wiec zachowanie przerwan gry w tym czasie jest NIEZMIERZONE). Do potwierdzenia w W3 (IDE bez Preload).

        include "platform.i"
        include "whd.i"

        xref    whd_resload
        xdef    disk_spinup, disk_hw_init, disk_hw_attach, disk_motor_on, disk_motor_off, disk_read_bytes, disk_read_off, disk_calibrate, disk_cache_inval
        xdef    disk_retries, disk_dir, disk_cyl, cia_delay, disk_motor, disk_fault, disk_calibs, disk_ra_used

        section code,code

; ----------------------------------------------------------------------
; disk_hw_init / disk_hw_attach / disk_motor_on / disk_motor_off / disk_calibrate - bez napedu: nic do roboty
;   Wejscie : (disk_hw_attach: d0.w = cylinder, ignorowany)   Wyjscie: d0 = DERR_OK (flagi wg d0)   Niszczy: d0
;   Odpowiednik w disk.s: sterowanie silnikiem i glowica przez CIA-B; tu WHDLoad czyta obraz dysku.
; ----------------------------------------------------------------------
disk_hw_init:
disk_hw_attach:
disk_motor_on:
disk_motor_off:
disk_calibrate:
        moveq   #DERR_OK,d0
        rts

; ----------------------------------------------------------------------
; disk_cache_inval - w disk.s uniewaznia cache sciezki; tu nie ma cache'u. Niszczy: nic
; cia_delay        - w disk.s czeka d0.w taktow E timerem CIA-B (nie uzywane poza disk.s); tu pusta. Niszczy: nic
; ----------------------------------------------------------------------
disk_cache_inval:
cia_delay:
        rts

; ----------------------------------------------------------------------
; whd_load - wspolny odczyt: d1 bajtow od bajtu d0 obrazu Disk.1 do a0
;   Wejscie : d0 = offset w obrazie (bajty), d1 = liczba bajtow, a0 = cel
;   Wyjscie : d0 = DERR_OK / DERR_RANGE / DERR_READ (flagi wg d0)   Niszczy: d0, d1, a0, a1 (d2, a2 zachowane)
;   Algorytm: 0 bajtow = nic do roboty; zakres (offset + bajty <= DISK_SECTORS * 512, bez przepelnienia) jak w disk.s;
;             resload_DiskLoad(offset, bajty, dysk 1, cel): d0 = sukces (BOOL, 0 = blad).
; ----------------------------------------------------------------------
whd_load:
        tst.l   d1
        beq.s   .ok                     ; 0 bajtow: nic do roboty
        movem.l d2/a2,-(sp)
        move.l  d0,d2
        add.l   d1,d2
        bcs.s   .range                  ; przepelnienie 32 bitow
        cmp.l   #DISK_SECTORS*SECTOR_SIZE,d2
        bhi.s   .range                  ; poza dyskietka
        moveq   #1,d2                   ; numer dysku (Disk.1)
        movea.l whd_resload,a2
        jsr     RL_DISKLOAD(a2)         ; d0 = sukces, d1 = kod DOS; (NoError: blad nie wraca)
        tst.l   d0
        beq.s   .err
        moveq   #DERR_OK,d0
        bra.s   .out
.err:   moveq   #DERR_READ,d0
        bra.s   .out
.range: moveq   #DERR_RANGE,d0
.out:   movem.l (sp)+,d2/a2
        tst.l   d0
        rts
.ok:    moveq   #DERR_OK,d0
        rts

; ----------------------------------------------------------------------
; disk_read_bytes - czyta d1 bajtow od sektora logicznego d0 do a0 (jak w disk.s)
;   Wejscie : d0 = sektor logiczny (0..1759), d1 = liczba bajtow, a0 = cel (parzysty)
;   Wyjscie : d0 = 0 / DERR_* (flagi wg d0)   Niszczy: d0, d1, a0, a1 (reszta zachowana)
; ----------------------------------------------------------------------
disk_read_bytes:
        cmp.l   #DISK_SECTORS,d0
        bhi.s   .range
        lsl.l   #8,d0
        add.l   d0,d0                   ; offset = sektor * 512
        bra.s   whd_load
.range: moveq   #DERR_RANGE,d0
        rts

; ----------------------------------------------------------------------
; disk_read_off - czyta d1 bajtow od bajtu d0 dyskietki do a0 (pliki upakowane bez wyrownania do sektora)
;   Wejscie : d0 = polozenie w bajtach (parzyste), d1 = liczba bajtow, a0 = cel (parzysty)
;   Wyjscie : d0 = 0 / DERR_* (flagi wg d0)   Niszczy: d0, d1, a0, a1 (reszta zachowana)
;   W disk.s potrzebny jest bufor sektora (DMA czyta calymi sektorami); resload czyta dowolny zakres, wiec wprost do celu.
; ----------------------------------------------------------------------
disk_read_off:
        bra.s   whd_load

; ----------------------------------------------------------------------
; Dane (zmienne zgodne z disk.s; diagnostyka zawsze 0, disk_cyl >= 0 = "pozycja znana", disk_dir czyta loader.s)
; ----------------------------------------------------------------------
        section bss,bss
        even
disk_retries:   ds.l    1               ; licznik ponowien (loader.s zwieksza przy zlej sumie pliku)
disk_ra_used:   ds.l    1
disk_calibs:    ds.l    1
disk_cyl:       ds.w    1               ; 0 = glowica na sciezce 0 (loader.s: disk_init przy kolejnym wywolaniu nie kalibruje)
disk_motor:     ds.b    1
disk_spinup:    ds.b    1               ; ustawiany przez hacktro, bez znaczenia
disk_fault:     ds.b    1
                even
disk_dir:       ds.b    DIR_BYTES       ; kopia katalogu SA5D (disk_init kopiuje z BI_BUF), wpisy od +DIR_HDR_SIZE
