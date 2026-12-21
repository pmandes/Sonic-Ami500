; act.i - format plikow aktu na dyskietce (docs/pelna-gra.md par. 1.1, 1.2): naglowek act_XX.bin i tablica act_files_tab
;
; Jedyne zrodlo offsetow: asembler includuje plik wprost, narzedzia Pythona czytaja linie "NAZWA equ LICZBA" regexem
; (dlatego same liczby dziesietne albo $hex, bez wyrazen). Wszystkie wartosci w plikach big-endian.
; Bezpieczny wielokrotnie (guard ACT_I).

        ifnd ACT_I
ACT_I   equ 1

; --- act_files_tab (include/gen/actsets.i): 36 wpisow po AF_SIZE bajtow, indeks = g_level $00-$23, slowa: id pliku albo 0 ---
AF_DATA         equ 0           ; act_XX.bin  (POOL_ACT)
AF_CELLS        equ 2           ; cel_XX.bin  (POOL_CHIPGFX): komorki + laty + maski priorytetu
AF_BOBS         equ 4           ; bob_XX.bin  (POOL_CHIPGFX): dane klatek BOB
AF_MUS0         equ 6           ; muzyka aktu (POOL_ACT)
AF_MUS1         equ 8           ; druga muzyka aktu, np. bossa (POOL_ACT)
AF_N            equ 5           ; liczba uzywanych rol (act_ptr: AF_N x .l w tej kolejnosci)
AF_SIZE         equ 16          ; rozmiar wpisu
AF_LEVELS       equ 36          ; liczba wpisow

; --- naglowek act_XX.bin ---
ACT_MAGIC       equ 0           ; .w ACT_MAGIC_VAL
ACT_LEVEL       equ 2           ; .w g_level
ACT_LAYOUT_W    equ 4           ; .w szerokosc ukladu w blokach (16, 32, 64, 128, 256)
ACT_LAYOUT_H    equ 6           ; .w wysokosc ukladu w blokach (256, 128, 64, 32, 16)
ACT_NBLOCKS     equ 8           ; .w liczba blokow strefy
ACT_NCELLS      equ 10          ; .w liczba komorek tla
ACT_NPATCH      equ 12          ; .w liczba komorek lat (zawsze >= 7: 6 klatek pierscienia + pusta)
ACT_PATCHTAB_N  equ 14          ; .w liczba wpisow patchtab
ACT_NFRAMES     equ 16          ; .w liczba klatek BOB (z klatka 0)
ACT_N_THROWN    equ 18          ; .w liczba wpisow rozsypanych pierscieni
ACT_ICON_BASE   equ 20          ; .w klatka ikony monitora 0
ACT_FLAGS       equ 22          ; .w zapas (0)
ACT_MUS         equ 24          ; ACT_MUS_N x {numer muzyki SMS.w ($FFFF = koniec), rola .w (0 = AF_MUS0, 1 = AF_MUS1)}
ACT_LUT         equ 40          ; ACT_NSETS x .l: offset tablicy stron zestawu wzgledem ACT_O_LUTS ($FFFFFFFF = zestaw pusty); bajty 56-103 rezerwa (0)
                                ; tablica stron: 256 B indeksowanych STARSZYM bajtem adresu SMS mapy (0 = brak, p = 1..127 = numer strony);
                                ; strona p lezy pod (tablica + 256 * p), 256 B indeksowanych MLODSZYM bajtem adresu (0 = brak klatki, inaczej id klatki);
                                ; identyczne tablice kilku zestawow maja jeden offset
ACT_SPR         equ 104         ; ACT_NSETS x .l offset tablicy 512 B wzgledem ACT_O_LUTS: [0..255] pojedyncze sprite'y 8x16, [256..511] pary (klatka 16x16 kafli t, t+2; E7) ($FFFFFFFF = brak)
; offsety blokow wzgledem poczatku act_XX.bin (.l):
ACT_O_LEVEL     equ 120         ; dane poziomu dla rdzenia (LV_*, docs/pelna-gra.md par. 1.3)
ACT_O_LUTS      equ 124         ; tablice "adres mapy -> klatka" i tablice pojedynczych sprite'ow
ACT_O_FRAMES    equ 128         ; tablica klatek (frames.bin)
ACT_O_SONICLUT  equ 132         ; sonic_lut.bin
ACT_O_THROWN    equ 136         ; thrown.bin
ACT_O_BLK2CELL  equ 140         ; blk2cell.bin
ACT_O_CELLPRIO  equ 144         ; cellprio.bin
ACT_O_PRIOCOLS  equ 148         ; prio_cols.bin
ACT_O_RINGBITS  equ 152         ; ringbits.bin
ACT_O_PATCHTAB  equ 156         ; patchtab.bin
; offsety blokow wzgledem poczatku cel_XX.bin (.l):
ACT_C_CELLS     equ 160         ; cells.bin
ACT_C_PATCHES   equ 164         ; patches.bin
ACT_C_PRIOMASK  equ 168         ; prio_masks.bin
ACT_SIZE        equ 192         ; rozmiar naglowka (172-191 zapas, zera)

ACT_MAGIC_VAL   equ $4143       ; "AC"
ACT_MUS_N       equ 4           ; pary w ACT_MUS
ACT_NSETS       equ 4           ; zestawy kafli sprite'ow: 0 strefa, 1 tabliczka, 2 boss, 3 zapas
ACT_LUT_PAGES   equ 127         ; najwiekszy numer strony w tablicy stron

        endc
