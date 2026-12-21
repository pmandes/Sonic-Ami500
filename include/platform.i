; platform.i - stale i struktury warstwy platformy SonicAmi500 (WP-P1)
;
; Zawartosc:
;   1. Exec / trackdisk (uzywane przez bootblock): LVO, offsety IORequest, MEMF_*
;   2. Port szeregowy debug (SERPER, bity SERDATR)
;   3. Parametry bootblocka (offsety lat adf.py) i struktura boot_info
;   4. Geometria buforow obrazu (plan-platforma.md par. 5.3)
;   5. Struktury: wpis kolejki blitow (par. 5.7), klatka BOB (par. 6.2), katalog dysku (par. 2.3)
;   6. Prototypy API w komentarzach (kto je dostarcza: pakiet pracy)
;
; Plik jest bezpieczny wielokrotnie includowany (guard PLATFORM_I). Wymaga hw.i.

        ifnd PLATFORM_I
PLATFORM_I equ 1

        include "hw.i"

; ----------------------------------------------------------------------
; 1. Exec / trackdisk (KS 1.3+): wartosci stale ABI systemu
; ----------------------------------------------------------------------
; LVO (ujemne offsety od ExecBase w a6): jsr LVO(a6)
LVO_Supervisor  equ -30         ; Supervisor(a5 = funkcja) - uruchomienie w trybie nadzorcy
LVO_AllocMem    equ -198        ; AllocMem(d0 = rozmiar, d1 = wymagania) -> d0 = adres / 0
LVO_AvailMem    equ -216        ; AvailMem(d1 = wymagania) -> d0 = bajty
LVO_DoIO        equ -456        ; DoIO(a1 = IORequest) -> d0 = IO_ERROR (0 = ok)

; Flagi pamieci (AllocMem/AvailMem)
MEMF_PUBLIC     equ $00001      ; dowolna pamiec publiczna (A500 512+512: trafia do Slow $C00000)
MEMF_CHIP       equ $00002      ; Chip RAM (DMA)
MEMF_FAST       equ $00004      ; Fast RAM
MEMF_CLEAR      equ $10000      ; wyzeruj przydzielony blok
MEMF_LARGEST    equ $20000      ; AvailMem: najwiekszy ciagly blok

; Offsety w ExecBase
EXEC_ATTNFLAGS  equ $128        ; UWORD AttnFlags: bit 0 = 68010 lub nowszy
        ifnd    AFB_68010               ; (slave.s dolacza tez whdload.i -> exec/execbase.i, ktory go definiuje)
AFB_68010       equ 0           ; numer bitu 68010+ (=> jest VBR)
        endc

; Offsety w IOStdReq (trackdisk.device); IO_COMMAND jest SLOWEM
IO_COMMAND      equ $1c         ; UWORD komenda
IO_ERROR        equ $1f         ; BYTE kod bledu (0 = ok)
IO_LENGTH       equ $24         ; ULONG dlugosc (bajty, wielokrotnosc 512)
IO_DATA         equ $28         ; APTR bufor (dla trackdisk 1.3 zawsze Chip)
IO_OFFSET       equ $2c         ; ULONG offset na dysku (bajty, wielokrotnosc 512)
CMD_READ        equ 2           ; czytaj sektory
TD_MOTOR        equ 9           ; silnik: IO_LENGTH = 0 stop, 1 start

; Typy hunkow (Amiga Hunk), maska typu = $3fffffff
HUNK_CODE       equ $3e9
HUNK_DATA       equ $3ea
HUNK_BSS        equ $3eb
HUNK_RELOC32    equ $3ec
HUNK_END        equ $3f2
HUNK_HEADER     equ $3f3
HUNKF_CHIP      equ 1<<30       ; w tablicy rozmiarow naglowka: hunk w Chip RAM
HUNKF_FAST      equ 1<<31       ; w tablicy rozmiarow naglowka: preferowana Fast (ignorowane)

; ----------------------------------------------------------------------
; 2. Port szeregowy (kanal wynikow testow, plan-platforma.md par. 7.4)
; ----------------------------------------------------------------------
SERDATRB_RBF    equ 14          ; SERDATR: bufor odbiorczy pelny
SERDATRB_TBE    equ 13          ; SERDATR: bufor nadawczy pusty (mozna pisac SERDAT)
SERDATRB_TSRE   equ 12          ; SERDATR: rejestr przesuwny nadawcy pusty
SERDATRF_TBE    equ 1<<SERDATRB_TBE
SERDATRF_TSRE   equ 1<<SERDATRB_TSRE
SER_STOPBIT     equ $0100       ; SERDAT: bit 8 = bit stopu (ramka 8N1: $100 | bajt)
; SERPER = zegar_kolorow / bod - 1 (bit 15 = 0: 8 bitow danych).
; 115200 bodow PAL: 3546895 / 115200 = 30,79 -> wartosc 30 daje 3546895/31 = 114416 bodow (-0,7 %).
SERPER_115200   equ 30

; ----------------------------------------------------------------------
; 3. Bootblock: pola lat adf.py oraz struktura boot_info
; ----------------------------------------------------------------------
; Offsety wzgledem poczatku bootblocka (1024 B). $000 'DOS',0, $004 suma, $008 = 880, $00c bra.s start.
BB_PROG_OFFSET  equ $0e         ; ULONG przesuniecie programu na dysku (bajty, wielokrotnosc 512)
BB_PROG_LEN     equ $12         ; ULONG dlugosc programu (bajty, zaokraglona do 512)
BB_BUILD_ID     equ $16         ; ULONG identyfikator builda (crc32)
BB_PROG_SUM     equ $1a         ; ULONG suma obrazu programu: s = rol.l #1,s; s += dlugie slowo (jak katalog)
BB_CODE         equ $1e         ; poczatek kodu bootblocka
BB_SIZE         equ 1024
; Kolory bledow bootblocka (COLOR00, petla bez konca)
BBERR_READ      equ COL_RED       ; czerwony: blad odczytu lub sumy obrazu
BBERR_HUNK      equ COL_YELLOW      ; zolty: zly format hunka
BBERR_MEM       equ COL_MAGENTA      ; fioletowy: brak pamieci

; Wejscie do programu (a6 = ExecBase, tryb uzytkownika, przerwania wlaczone):
;   a0 = bufor tymczasowy (caly plik), d0 = prog_len,
;   d1 = AvailMem(MEMF_CHIP), d2 = AvailMem(MEMF_CHIP|MEMF_LARGEST) - tylko w buildzie DEBUG (inaczej 0).
; startup.s zapisuje je w boot_info:
BI_EXEC         equ 0           ; ULONG ExecBase
BI_BUF          equ 4           ; ULONG bufor tymczasowy bootblocka: katalog SA5D (DIR_BYTES), za nim plik programu (WP-P2b); po disk_init = POOL_CHIPX
BI_LEN          equ 8           ; ULONG prog_len
BI_AVAIL        equ 12          ; ULONG AvailMem(Chip) z bootblocka
BI_LARGEST      equ 16          ; ULONG najwiekszy blok Chip z bootblocka
BI_ATTN         equ 20          ; ULONG AttnFlags (slowo w mlodszej polowie)
BI_VBR          equ 24          ; ULONG baza wektorow (0 na 68000)
BI_SIZE         equ 28

; Kody bledow dysku (disk_init / disk_read_bytes zwracaja dodatni, load_asset ujemny)
DERR_OK         equ 0
DERR_TRK0       equ 1           ; kalibracja: brak sygnalu /TRK0 po 85 krokach (brak napedu/dyskietki?)
DERR_READ       equ 2           ; sciezka/sektor nieczytelny po wszystkich ponowieniach (brak sektora, zla suma MFM)
DERR_DIR        equ 3           ; zly katalog: magia, fmt, suma lub build_id inny niz w bootblocku
DERR_NOENT      equ 4           ; brak pliku o takim id
DERR_SUM        equ 5           ; suma pliku z katalogu nie zgadza sie po ponowieniach (uszkodzone dane)
DERR_SIZE       equ 6           ; pojemnosc bufora za mala
DERR_TIMEOUT    equ 7           ; brak DSKBLK w limicie (brak dyskietki / napedu bez danych)
DERR_RANGE      equ 8           ; zakres sektorow poza dyskietka
DERR_ZX0        equ 9           ; rozmiar po rozpakowaniu rozny od katalogu
DERR_MEM        equ 10          ; load_asset (DEBUG): klasa pamieci Chip w katalogu, a cel poza zakresem Chip
ASERR_POOL      equ 20          ; assets_load: pula za mala (zwracane ujemne)
ASERR_ID        equ 21          ; assets_load: id poza zakresem tablicy / zla pula

IRQH_VERTB      equ 0           ; offsety w irq_hook_tab (irq_set_hook / irq_get_hook)
IRQH_BLIT       equ 4
IRQH_PORTS      equ 8

STACK_SIZE      equ 4096        ; stos nadzorcy (bss), plan-platforma.md par. 1.2

; ----------------------------------------------------------------------
; 4. Geometria buforow obrazu (par. 5.3) - wspolna dla A, B i czystego
; ----------------------------------------------------------------------
SCR_PLANES      equ 5           ; plany przeplecione wierszami
SCR_PLANE_STEP  equ 36          ; krok slowa planu: 18 slow (17 pobieranych + 1 ochronne)
SCR_ROW_BYTES   equ 180         ; wiersz piksela = 5 x 36 B
SCR_TORUS_H     equ 208         ; wysokosc torusa (13 komorek x 16)
SCR_VIS_H       equ 192         ; widoczne wiersze
SCR_VIS_WORDS   equ 17          ; slowa pobierane na linie i plan
SCR_CREEP       equ 1024        ; zapas na pelzanie wskaznika (2 B / 16 px)
SCR_GUARD       equ 64          ; slowa ochronne
SCR_BUF_SIZE    equ 4+SCR_TORUS_H*SCR_ROW_BYTES+SCR_CREEP+SCR_PLANE_STEP ; alokacja z par. 5.3
; CELL_BYTES (160 B komorki) pochodzi z wygenerowanego include/gen/assets.i - NIE definiowac tutaj (duplikat bylby bledem vasm)

; ----------------------------------------------------------------------
; 5. Struktury
; ----------------------------------------------------------------------
; Wpis kolejki blitow (par. 5.7), 36 B, w kolejnosci rejestrow (kopiowanie dlugimi slowami)
BQ_CMOD         equ 0           ; BLTCMOD.w
BQ_BMOD         equ 2           ; BLTBMOD.w
BQ_AMOD         equ 4           ; BLTAMOD.w
BQ_DMOD         equ 6           ; BLTDMOD.w
BQ_CON0         equ 8           ; BLTCON0.w
BQ_CON1         equ 10          ; BLTCON1.w
BQ_AFWM         equ 12          ; BLTAFWM.w
BQ_ALWM         equ 14          ; BLTALWM.w
BQ_CPT          equ 16          ; BLTCPT.l
BQ_BPT          equ 20          ; BLTBPT.l
BQ_APT          equ 24          ; BLTAPT.l
BQ_DPT          equ 28          ; BLTDPT.l
BQ_SIZE         equ 32          ; BLTSIZE.w (zapis startuje blit)
BQ_COST         equ 34          ; koszt w slotach (statystyka)
BQ_ENTRY_SIZE   equ 36
BQ_CAPACITY     equ 160

; Klatka BOB (par. 6.2), 16 B
BOB_W           equ 0           ; szerokosc zrodla w slowach (1-4)
BOB_H           equ 2           ; wysokosc w wierszach pikseli
BOB_OX          equ 4           ; przesuniecie lewego gornego rogu (ze znakiem)
BOB_OY          equ 6
BOB_WPX         equ 8           ; szerokosc uzyta w pikselach
BOB_FLAGS       equ 10          ; bit 0: klatka Sonica (dane poza Chip)
BOB_DATA        equ 12          ; ULONG offset danych w puli
BOB_ENTRY_SIZE  equ 16

; Katalog dysku SA5D (par. 2.3): sektory 2-9 (DIR_SECTORS = 8, 4096 B), big-endian
DIR_MAGIC       equ $53413544   ; 'SA5D'
DIR_HDR_SIZE    equ 32
DIR_ENTRY_SIZE  equ 20
DIR_SECTORS     equ 8           ; sektorow katalogu (4096 B)
DIR_MAX_ENTRIES equ 203         ; (DIR_SECTORS*512 - DIR_HDR_SIZE) / DIR_ENTRY_SIZE = 4064 / 20 = 203
DIR_SEC         equ 2           ; sektor katalogu
PROG_SEC        equ DIR_SEC+DIR_SECTORS ; sektor poczatku programu (10)
        if DIR_HDR_SIZE+DIR_MAX_ENTRIES*DIR_ENTRY_SIZE>DIR_SECTORS*512
        fail    "katalog SA5D: DIR_MAX_ENTRIES wpisow nie miesci sie w DIR_SECTORS sektorach"
        endif
TRK_SECTORS     equ 11          ; sektorow na sciezke (DD)
SECTOR_SIZE     equ 512
DIR_BYTES       equ DIR_SECTORS*SECTOR_SIZE ; rozmiar katalogu (4096 B); bootblock czyta go razem z programem (BI_BUF = katalog)
DISK_SECTORS    equ 1760
; Naglowek: +0 magic.l, +4 fmt.w (=3, DIR_FMT_VER), +6 n.w, +8 build_id.l, +12 disk_no.b, +13 disks.b, +14 pad.w,
;           +16 dir_sum.l, +20 reserved[12]
DIRH_FMT        equ 4
DIRH_COUNT      equ 6
DIRH_BUILD_ID   equ 8
DIRH_DISK_NO    equ 12
DIRH_DISKS      equ 13
DIRH_SUM        equ 16
; Wpis (od +32 + 20*i): id.w, codec.b, memclass.b, start16.w, delta.w, stored.l, unpacked.l, sum.l
;   start16 = poczatek pliku na dyskietce w jednostkach 16 B (fmt 2, WP-P2b: pliki upakowane bez wyrownania do sektora)
DIRE_ID         equ 0
DIRE_CODEC      equ 2           ; CODEC_RAW / CODEC_ZX0
CODEC_RAW       equ 0           ; plik zapisany bez kompresji (rowniez strumien ZX0 trzymany 'keep': loader go nie dekompresuje)
CODEC_ZX0       equ 1           ; plik skompresowany ZX0 (dekompresja w miejscu po wczytaniu)
DIR_FMT_VER     equ 3           ; wersja formatu katalogu (DIRH_FMT); 2 = poczatek pliku w jednostkach 16 B (WP-P2b); 3 = katalog 8 sektorow (pelna gra)
CHIP_END        equ $200000     ; koniec adresow Chip ECS (2 MiB): asercja DEBUG klasy pamieci
DIRE_MEMCLASS   equ 3           ; 0 = dowolna, 1 = Chip
DIRE_START16   equ 4           ; poczatek pliku: bajt = start16 * 16 (dysk 880 KiB = 56 320 jednostek, miesci sie w .w)
DIRE_DELTA      equ 6
DIRE_STORED     equ 8
DIRE_UNPACKED   equ 12
DIRE_SUM        equ 16

; ----------------------------------------------------------------------
; MOTOR_STOP_RAW - zgaszenie silnika DF0 bez trackdisk/ExecBase: CIA-B PRB $FF, $F7 (/MTR = 1, /SEL0 = 0: zatrzask napedu
;   zapamietuje wylaczenie), $FF (odznacz). Niszczy: nic (flagi tak). Wymaga: DDRB CIA-B = wyjscia (KS i startup.s tak ustawiaja).
;   Uzycie: bootblock (bledy), startup.s (programy testowe nie wolajace disk_init), crash (debug.s).
; ----------------------------------------------------------------------
MOTOR_STOP_RAW macro
        move.b  #$ff,CIAB+CIAPRB
        move.b  #$f7,CIAB+CIAPRB
        move.b  #$ff,CIAB+CIAPRB
        endm

; ----------------------------------------------------------------------
; BTMARK "nazwa" - znacznik czasu zimnego startu (tylko test, -DBOOT_TIME=1; bez niego makro nie generuje nic).
;   Wypisuje na port szeregowy: BT <nazwa> tod=<ramki PAL, punkt zerowy: boottime.s> ms=<tod*20> vbl=<vbl_count> (src/platform/boottime.s).
;   Niszczy : nic (rejestry zachowane; flagi CCR tak). Napis inline, omijany skokiem. Znak " wewnatrz napisu niedozwolony.
;   Wymaga  : tryb nadzorcy/uzytkownika, port szeregowy po dbg_init (startup.s). Uzycie: BTMARK "first_frame"
; ----------------------------------------------------------------------
BTMARK  macro
        ifd     BOOT_TIME
        xref    bt_mark
        move.l  a0,-(sp)
        lea     .bts\@(pc),a0
        jsr     bt_mark
        move.l  (sp)+,a0
        bra     .bte\@
.bts\@: dc.b    \1,0
        even
.bte\@:
        endc
        endm

; ----------------------------------------------------------------------
; 6. Prototypy API (komentarze; implementacje w wymienionych pakietach)
; ----------------------------------------------------------------------
; --- WP-P1 (startup.s, irq.s, debug.s) ---
; app_main            (dostarcza program) wolane z startup po przejeciu systemu: tryb nadzorcy, sr = $2000,
;                     stos wlasny, przerwania VERTB/BLIT/PORTS wlaczone; nie wraca
; boot_info           struktura BI_* (patrz wyzej), dostepna dla programu
; vbl_count           ULONG licznik ramek (ISR VERTB)
; irq_set_hook       d0 = IRQH_* (offset), a0 = procedura albo 0 (przywroc domyslny rts); niszczy nic.
;                     Haczyki to wektory w RAM (tablica irq_hook_tab): P3 (BLIT), P5 (audio, VERTB), P7 (PORTS), P8 (VERTB)
;                     instaluja je same - nikt poza orkiestratorem nie edytuje irq.s. Wolanie: ISR zachowuje d0-d2/a0-a1/a6,
;                     haczyk wolany przez jsr (a0), a6 = CUSTOM, wolno mu niszczyc d0-d1/a0-a1; PORTS: d0.b = ICR CIA-A
;                     (odczyt skasowal zrodlo). Haczyk konczy sie rts (nie rte). Tylko jeden haczyk na zrodlo (lancuch: sam
;                     instalujacy zapamietuje poprzedni przez irq_get_hook d0 -> a0).
; irq_get_hook       d0 = IRQH_* -> a0 = aktualna procedura
; dbg_init            ustawia SERPER (wolane przez startup)
; dbg_putc d0.b       wysyla znak (odpytywanie TBE); nie niszczy rejestrow
; dbg_puts a0         wysyla napis zakonczony zerem
; dbg_hex8/16/32 d0   wypisuje liczbe szesnastkowo (2/4/8 cyfr), bez prefiksu
; dbg_nl              wysyla LF
; crash               zrzut rejestrow na port szeregowy + kolor ekranu (stub wyjatkow)
; --- WP-P2 (disk.s, loader.s, lib/zx0.s) ---  wolac z trybu nadzorcy, z wlaczonymi przerwaniami (VBlank = czas)
; disk_init                       silnik (juz wlaczony przez bootblock), katalog z BI_BUF (czytany przez bootblock), glowica = cylinder
;                                 konca programu (bez kalibracji i bez odczytu) -> d0 = 0 / DERR_* (dodatni)
; load_asset  d0=id, a0=dst (parzysty), d1=pojemnosc -> d0 = rozmiar rozpakowany (>0) albo -DERR_* (<0)
;                                 pojemnosc >= unpacked (raw) albo >= unpacked+delta+2 (ZX0, w miejscu)
; disk_read_bytes d0=sektor, d1=bajty, a0=dst (parzysty) -> d0 = 0 / DERR_*   (niski poziom, bez katalogu)
; disk_read_off   d0=bajt na dysku (parzysty), d1=bajty, a0=dst (parzysty) -> d0 = 0 / DERR_*   (jak wyzej, ale od dowolnego parzystego bajtu)
; disk_sum_rol a0=dane (parzysty), d0=bajty -> d0 = suma (rol.l #1; add.l, dopelnienie zerami do 4 B)
; disk_motor_on / disk_motor_off
; zx0_decompress a0=src, a1=dst -> a1 = koniec wyjscia (src/lib/zx0.s)
; disk_find d0=id -> a0 = wpis katalogu (DIRE_*) albo 0 (brak); niszczy d0-d1/a0-a1
; --- WP-P8a (assets.s, loadscr.s, timing.s; stale pul: include/pools.i) ---
; assets_load d0=id, d1=pula (POOL_*) -> d0 = 0 / -DERR_* / -ASERR_POOL; wynik: asset_ptr[id], asset_size[id]
; assets_seal                    zapamietuje wskazniki pul po zestawie rezydentnym (znak wody dla act_load)
; act_load d0.w=g_level -> d0.l = 0 / ujemny kod (asset_err_id = id pliku); act_ptr (5 x .l), act_cur (.w), act_size (5 x .l)
; act_set_tab a0 = tablica aktow (AF_SIZE B na wpis, AF_LEVELS wpisow) zamiast act_files_tab (testy); a0 = 0: przywraca domyslna
; assets_load_list a0=lista {id.b, pula.b}, d0=liczba, a1=procedura postepu albo 0 (d0 = ile gotowe, d1 = ile razem; niszczy d0-d1/a0-a1)
;                 -> d0 = 0 / blad (nieudany id w asset_err_id); log czasow na port szeregowy w buildzie DEBUG
; asset_ptr (ULONG[MAX_ASSETS]), asset_size (ULONG[MAX_ASSETS]) - adres i rozmiar rozpakowany zaladowanego pliku
; loadscr_init / loadscr_show a6=CUSTOM (ekran ladowania: obraz ZX0 -> bufor Chip, lista Coppera od nastepnej ramki; niszczy d0-d1/a0-a1),
;   loadscr_progress d0.w=gotowe d1.w=razem (zapala prazki; niszczy d0-d1/a0-a1)
; now_lines -> d0 = ramki*313 + linia rastra (64 us); udiv32 d0 = d0 / d1 (niszczy d1)
; Zmienne diagnostyczne (ULONG, xdef): disk_retries (ponowienia odczytu sciezki i plikow), disk_dir (kopia katalogu SA5D, DIR_BYTES, z BI_BUF)
; --- WP-P3 (display.s, scroll.s, cells.s, blitq.s), WP-P5 audio, WP-P7 input: patrz plan-platforma.md

        endc
