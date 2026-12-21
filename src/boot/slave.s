; slave.s - Slave WHDLoad gry SonicAmi500 (issue #35, etap W1)
;
; Zastepuje bootblock (src/boot/bootblock.s) w wersji WHDLoad: WHDLoad ladowany z CLI/ikony wczytuje ten plik (jeden hunk kodu bez
; relokacji), wylacza system i wola ws_GameLoader (gameloader) w trybie nadzorcy: SR = $2000, SSP = ws_BaseMemSize (stos rosnie w dol
; od konca BaseMem), a0 = baza resload, $4 niewazne (brak ExecBase), dmacon = intena = 0, przerwania i VBR "od zera".
; Slave robi to samo co bootblock, tylko przez resload_DiskLoad z obrazu Data/Disk.1 (= ADF tego samego builda, te same przesuniecia):
;   1. resload_Control: AttnFlags (CPU)
;   2. DiskLoad 1024 B od offsetu 0 (bootblock) -> pola BB_PROG_LEN / BB_BUILD_ID / BB_PROG_SUM (include/platform.i)
;   3. DiskLoad DIR_BYTES + prog_len od DIR_SEC * 512 do bufora w BaseMem (katalog SA5D, za nim program; jak w bootblocku)
;   4. build_id katalogu == BB_BUILD_ID, suma obrazu programu == BB_PROG_SUM (rol/add jak w bootblocku i adf.py)
;   5. mini-loader hunkow (HEADER, CODE, DATA, BSS, RELOC32, END): hunki Chip -> BaseMem (bump za buforem), reszta -> ExpMem;
;      pamiec hunkow zerowana jawnie (BSS i luzy po danych), potem resload_FlushCache
;   6. skok do hunka 0 (_start, startup.s)
; Blad: resload_Abort(TDREASON_FAILMSG, tekst) - WHDLoad pokazuje komunikat i wraca do systemu.
;
; Mapa pamieci (rozmiary dostarcza tools/steps/75_whd.py przez -D z rzeczywistych hunkow programu):
;   BaseMem (Chip od $0): $0000-$0FFF wektory (gra pisze $08-$BC), SLAVE_BUF = bufor (katalog + program, pozniej POOL_CHIPX),
;                         za nim hunki Chip programu (po 8 B), na koncu SLAVE_STACKRES (stos nadzorcy WHDLoad: SSP = BASEMEM_SIZE)
;   ExpMem (Fast / dowolna wolna; adres WHDLoad wpisuje w ws_ExpMem): hunki pamieci ogolnej po kolei (po 8 B)
;
; Przekazanie do gry (kontrakt startup.s pod -DWHDLOAD):
;   a0 = bufor (katalog SA5D, program za nim), d0 = prog_len, d1 = d2 = d3 = 0 (d3: w BOOT_TIME wpisywane jako 0),
;   d4.b = kod klawisza wyjscia (ws_keyexit odczytany po starcie WHDLoad - WHDLoad nadpisuje go opcja QuitKey), d5 = AttnFlags
;   (resload_Control WHDLTAG_ATTNFLAGS_GET), a1 = baza resload, a6 = 0. Reszta rejestrow nieokreslona.
;
; Skladanie (tools/steps/75_whd.py; whdload.i tylko lokalnie z local/paths.json, nie w repo):
;   vasmm68k_mot -m68000 -Fhunkexe -nosym -I <whdload_dev>/Include -I <ndk_include_i> -I include
;       -DBASEMEM_SIZE=n -DEXPMEM_SIZE=n -DSLAVE_BUF=n -DSLAVE_STACKRES=n src/boot/slave.s -o SonicAmi500.Slave
; Wszystko wzgledem PC (zadnych relokacji): hunk jest jednym blokiem CODE zapisywalnym przez WHDLoad.
;
; Rejestry w loaderze: a6 = resload, a3 = bufor, a2 = strumien hunkow, a4 = tablica adresow hunkow (na stosie WHDLoad),
;   a5 = wskaznik wypelniania, d7 = prog_len, d6 = 4 x liczba hunkow, d5 = indeks biezacego hunka (x4)

        include "whdload.i"
        include "platform.i"
        include "pools.i"

        ifnd    BASEMEM_SIZE
        fail    "slave.s: brak -DBASEMEM_SIZE (tools/steps/75_whd.py)"
        endc
        ifnd    EXPMEM_SIZE
        fail    "slave.s: brak -DEXPMEM_SIZE (tools/steps/75_whd.py)"
        endc
        ifnd    SLAVE_BUF
        fail    "slave.s: brak -DSLAVE_BUF (tools/steps/75_whd.py)"
        endc
        ifnd    SLAVE_STACKRES
        fail    "slave.s: brak -DSLAVE_STACKRES (tools/steps/75_whd.py)"
        endc

KEYEXIT         equ $59                 ; F10 (raw); WHDLoad nadpisuje opcja QuitKey

        section slave,code

; ----------------------------------------------------------------------
; Naglowek Slave'a (whdload.i: WHDLoadSlave), ws_Version 17
; ----------------------------------------------------------------------
_base:  SLAVE_HEADER                    ; ws_Security (moveq #-1,d0; rts) + ws_ID "WHDLOADS"
        dc.w    17                      ; ws_Version (ws_config od 17)
        dc.w    WHDLF_NoError|WHDLF_ClearMem ; ws_Flags: blad resload konczy gre; BaseMem i ExpMem zerowane na starcie
        dc.l    BASEMEM_SIZE            ; ws_BaseMemSize (wielokrotnosc $1000)
        dc.l    0                       ; ws_ExecInstall
        dc.w    gameloader-_base        ; ws_GameLoader
        dc.w    s_dir-_base             ; ws_CurrentDir = "Data"
        dc.w    0                       ; ws_DontCache
        dc.b    0                       ; ws_keydebug
_keyexit:
        dc.b    KEYEXIT                 ; ws_keyexit
_expmem:
        dc.l    EXPMEM_SIZE             ; ws_ExpMem: rozmiar; WHDLoad wpisuje tu adres przydzielonej pamieci
        dc.w    s_name-_base            ; ws_name
        dc.w    s_copy-_base            ; ws_copy
        dc.w    s_info-_base            ; ws_info
        dc.w    0                       ; ws_kickname
        dc.l    0                       ; ws_kicksize
        dc.w    0                       ; ws_kickcrc
        dc.w    0                       ; ws_config

s_dir:  dc.b    "Data",0
s_name: dc.b    "Sonic The Hedgehog",0
s_copy: dc.b    "1991 SEGA",0
s_info: dc.b    "SonicAmi500 by madness77",10
        dc.b    "Amiga OCS port of the Master System game",0
m_id:   dc.b    "SonicAmi500: Disk.1 is not a SonicAmi500 image (bootblock)",0
m_big:  dc.b    "SonicAmi500: program does not fit in BaseMem",0
m_bid:  dc.b    "SonicAmi500: build id mismatch (catalog vs bootblock)",0
m_sum:  dc.b    "SonicAmi500: program checksum mismatch",0
m_hunk: dc.b    "SonicAmi500: bad hunk format",0
m_mem:  dc.b    "SonicAmi500: out of memory for hunks",0
        even

; ----------------------------------------------------------------------
; gameloader - ws_GameLoader. Wejscie: a0 = baza resload, SR = $2000. Nie wraca (skok do gry).
;   Odpowiednik w bootblocku: start (bootblock.s) - tu DiskLoad zamiast DoIO, bufory w BaseMem zamiast AllocMem.
; ----------------------------------------------------------------------
gameloader:
        movea.l a0,a6                   ; a6 = baza resload (caly loader)
        lea     v_resload(pc),a1
        move.l  a0,(a1)                 ; do komunikatow o bledach (fail)

        ; --- 1. AttnFlags ---
        lea     tags(pc),a0
        jsr     resload_Control(a6)

        ; --- 2. bootblock: pola lat adf.py ---
        lea     SLAVE_BUF,a3            ; a3 = bufor (tymczasowo na bootblock)
        movea.l a3,a0
        moveq   #0,d0
        move.l  #BB_SIZE,d1
        moveq   #1,d2
        jsr     resload_DiskLoad(a6)
        cmpi.l  #$444f5300,(a3)         ; 'DOS',0 - typ bootblocka
        bne     fail_id
        cmpi.l  #PROG_SEC*SECTOR_SIZE,BB_PROG_OFFSET(a3) ; program zawsze od sektora PROG_SEC
        bne     fail_id
        move.l  BB_PROG_LEN(a3),d7      ; d7 = prog_len
        beq     fail_id
        move.l  d7,d0
        and.l   #SECTOR_SIZE-1,d0
        bne     fail_id                 ; prog_len = wielokrotnosc 512
        lea     v_build(pc),a0
        move.l  BB_BUILD_ID(a3),(a0)+   ; v_build
        move.l  BB_PROG_SUM(a3),(a0)    ; v_sum

        ; --- 3. bufor = katalog + program (jak bootblock); rozmiar bufora >= POOL_CHIPX_SIZE (adf.py to gwarantuje) ---
        move.l  d7,d0
        add.l   #DIR_BYTES,d0           ; d0 = bajty do odczytu
        move.l  d0,d1
        cmp.l   #POOL_CHIPX_SIZE,d1
        bhs.s   .bs
        move.l  #POOL_CHIPX_SIZE,d1
.bs:    addq.l  #7,d1
        and.l   #-8,d1                  ; d1 = rozmiar bufora (po 8 B)
        lea     v_chip(pc),a0
        move.l  a3,d2
        add.l   d1,d2
        move.l  d2,(a0)+                ; v_chip = pierwszy wolny adres BaseMem za buforem
        move.l  #BASEMEM_SIZE-SLAVE_STACKRES,(a0)+ ; v_chiplim = koniec BaseMem bez stosu
        cmp.l   -4(a0),d2
        bhi     fail_big                ; sam bufor juz sie nie miesci
        move.l  _expmem(pc),d2
        move.l  d2,(a0)+                ; v_exp = adres ExpMem (wpisany przez WHDLoad)
        add.l   #EXPMEM_SIZE,d2
        move.l  d2,(a0)                 ; v_explim
        move.l  d0,d1                   ; d1 = bajty
        move.l  #DIR_SEC*SECTOR_SIZE,d0 ; offset katalogu
        moveq   #1,d2
        movea.l a3,a0
        jsr     resload_DiskLoad(a6)    ; (NoError: blad nie wraca) katalog + program

        ; --- 4a. build_id katalogu (+DIRH_BUILD_ID) == build_id bootblocka ---
        move.l  DIRH_BUILD_ID(a3),d0
        cmp.l   v_build(pc),d0
        bne     fail_bid

        ; --- 4b. suma obrazu programu: s = rol.l #1,s; s += dlugie slowo; <= 65536 dlugich slow ---
        lea     DIR_BYTES(a3),a0
        move.l  d7,d0
        lsr.l   #2,d0
        subq.w  #1,d0                   ; licznik dbf
        moveq   #0,d1
.sum:   rol.l   #1,d1
        add.l   (a0)+,d1
        dbf     d0,.sum
        cmp.l   v_sum(pc),d1
        bne     fail_sum

        ; --- 5. mini-loader hunkow ---
        lea     DIR_BYTES(a3),a2        ; a2 = strumien pliku hunk
        cmpi.l  #HUNK_HEADER,(a2)+
        bne     fail_hunk
        tst.l   (a2)+                   ; liczba nazw bibliotek musi byc 0
        bne     fail_hunk
        move.l  (a2)+,d6                ; d6 = N hunkow
        addq.l  #8,a2                   ; pomin first i last
        move.w  d6,d4
        subq.w  #1,d4                   ; d4 = licznik petli alokacji
        lsl.l   #2,d6                   ; d6 = 4N
        suba.l  d6,sp                   ; tablica adresow hunkow na stosie WHDLoad (rezerwa SLAVE_STACKRES)
        movea.l sp,a4                   ; a4 = tablica
        movea.l a4,a5                   ; a5 = wskaznik wypelniania

        ; alokacja: rozmiar x 4 w bajtach, wyrownany do 8; bit 30 = Chip (BaseMem), inaczej ExpMem; pamiec zerowana
.al:    move.l  (a2)+,d0
        move.l  d0,d1                   ; d1 = rozmiar z flagami
        and.l   #$3fffffff,d0
        lsl.l   #2,d0
        addq.l  #7,d0
        and.l   #-8,d0                  ; d0 = rozmiar po 8 B
        lea     v_chip(pc),a0           ; (para: wskaznik, limit)
        btst    #30,d1
        bne.s   .take
        lea     v_exp(pc),a0
.take:  move.l  (a0)+,d2                ; d2 = adres hunka
        move.l  d2,d3
        add.l   d0,d3                   ; nowy wskaznik
        cmp.l   (a0),d3
        bhi     fail_mem                ; za limit
        move.l  d3,-(a0)                ; zapisz wskaznik
        move.l  d2,(a5)+                ; adres[i]
        movea.l d2,a1
        lsr.l   #2,d0
        subq.w  #1,d0                   ; licznik dbf (hunk <= 96 KiB = 24576 dlugich slow)
.cl:    clr.l   (a1)+
        dbf     d0,.cl
        dbf     d4,.al

        ; petla blokow: kazdy hunk to {CODE|DATA|BSS} [RELOC32...] END (jak w bootblock.s)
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
        bne     fail_hunk
.copy:  move.l  (a2)+,d1                ; dlugosc w dlugich slowach
        movea.l a0,a1
        subq.l  #1,d1
        bmi.s   .blk                    ; pusty blok
.cp:    move.l  (a2)+,(a1)+             ; kopia obrazu
        dbf     d1,.cp
        bra.s   .blk
.bss:   addq.l  #4,a2                   ; BSS: tylko rozmiar (pamiec juz wyzerowana wyzej)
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
        blo.s   .hunk

        ; --- 6. skok do hunka 0 ---
        ; Cache instrukcji: WHDLoad domyslnie oznacza BaseMem jako nie-cache'owalna, a bez MMU (68020 w A1200) wylacza
        ; wtedy OBA cache (docs/en/cache.html) - gra na 020 bylaby wolniejsza niz z ADF (KS3.1 wlacza I-cache). Gra nie ma kodu
        ; samomodyfikujacego (AGENTS.md par. 6), wiec wlaczamy tylko cache instrukcji; cache danych zostaje wylaczony
        ; dla BaseMem (Chip: blitter i DMA zapisuja tam za plecami CPU). Na 68000 wywolanie nic nie robi.
        move.l  #CACRF_EnableI,d0       ; nowy stan: I-cache wlaczony
        move.l  #CACRF_EnableI|CACRF_EnableD,d1 ; maska zmienianych bitow (D-cache jawnie wylaczony)
        jsr     resload_SetCACR(a6)
        jsr     resload_FlushCache(a6)  ; kod przed wykonaniem: bez starych linii pamieci podrecznej (zachowuje rejestry)
        movea.l a3,a0                   ; a0 = bufor (katalog SA5D, za nim program)
        move.l  d7,d0                   ; d0 = prog_len
        moveq   #0,d1
        moveq   #0,d2
        moveq   #0,d3
        moveq   #0,d4
        move.b  _keyexit(pc),d4         ; d4.b = klawisz wyjscia (po opcji QuitKey)
        move.l  v_attn(pc),d5           ; d5 = AttnFlags
        movea.l (a4),a2                 ; hunk 0 = kod, wejscie od jego poczatku
        movea.l a6,a1                   ; a1 = baza resload
        suba.l  a6,a6                   ; a6 = 0
        jmp     (a2)

; ----------------------------------------------------------------------
; Bledy: resload_Abort(TDREASON_FAILMSG, tekst); a0 = tekst. Nie wraca.
; ----------------------------------------------------------------------
fail_id:
        lea     m_id(pc),a0
        bra.s   fail
fail_big:
        lea     m_big(pc),a0
        bra.s   fail
fail_bid:
        lea     m_bid(pc),a0
        bra.s   fail
fail_sum:
        lea     m_sum(pc),a0
        bra.s   fail
fail_hunk:
        lea     m_hunk(pc),a0
        bra.s   fail
fail_mem:
        lea     m_mem(pc),a0
fail:   move.l  a0,-(sp)                ; (4,a7) = pierwotny = tekst
        pea     TDREASON_FAILMSG        ; (a7) = powod
        move.l  v_resload(pc),-(sp)
        addq.l  #resload_Abort,(sp)
        rts                             ; skok do resload_Abort (wejscie przez rts)

; ----------------------------------------------------------------------
; Dane (w hunku Slave'a, zapisywalne): wszystko w jednym bloku kodu, adresowane wzgledem PC
; ----------------------------------------------------------------------
        cnop    0,4
v_resload:      dc.l    0               ; baza resload
v_build:        dc.l    0               ; BB_BUILD_ID z bootblocka (musi tuz przed v_sum: zapis -(a0)+)
v_sum:          dc.l    0               ; BB_PROG_SUM
v_chip:         dc.l    0               ; Chip: wskaznik (para wskaznik, limit - musi byc tuz przed v_chiplim)
v_chiplim:      dc.l    0               ; Chip: limit (koniec BaseMem bez stosu)
v_exp:          dc.l    0               ; ExpMem: wskaznik
v_explim:       dc.l    0               ; ExpMem: limit
tags:           dc.l    WHDLTAG_ATTNFLAGS_GET
v_attn:         dc.l    0               ; AttnFlags (wypelnia resload_Control)
                dc.l    TAG_DONE
