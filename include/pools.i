; pools.i - pojemnosci pul zasobow gry (WP-P8a, plan-platforma.md par. 1.1/1.2, 13; pelna gra: docs/pelna-gra.md par. 1.4-1.6)
;
; Program NIE wola AllocMem po starcie: zasoby z dyskietki ladowane sa do pul o STALEJ pojemnosci (osobne hunki, patrz
; src/platform/assets.s). Pojemnosci sa wspolne dla asemblera i narzedzi (tools/steps/35_game.py czyta te stale regexem i
; sprawdza w kroku 60, czy zestaw sie miesci; regex zna tylko wyrazenia z liczb i * + -, wiec stale _SIZE sa liczbowe).
; Kazda pula = jeden hunk <= 96 KiB (limit mini-loadera). Pule POOL_ACT i POOL_CHIPGFX zwalnia act_load (pliki aktu),
; reszta jest rezydentna. Obrazy pelnoekranowe (scr_*) NIE maja puli Chip: trzymane spakowane ZX0 w POOL_DATA (pack 'keep').
;
; Id puli (0-7) uzywa lista ladowania {id.b, pula.b} i assets_load:
POOL_GFX        equ 0                   ; rezydentna grafika w pamieci ogolnej (ramki, LUT-y, sonic, palety, HUD)
POOL_DATA       equ 1                   ; rezydentne dane i audio w pamieci ogolnej: hunk pool_data, a po jego zapelnieniu dziura w pool_rom
POOL_CHIPGFX    equ 2                   ; grafika Chip rezydentna + aktu (act_load: cel, bob; sekcja chip_gfx)
POOL_WAVES      equ 3                   ; fale audio Chip (w sekcji chip_misc; flaga PTF_NO64K: plik nie przecina granicy 64 KiB)
POOL_ACT        equ 4                   ; dane i muzyka aktu (pamiec ogolna, hunk pool_act); zwalniana przez act_load
POOL_ROM        equ 5                   ; core_rom.bin: pod a4+CORE_ROM_BASE w hunku pool_rom (par. 1.4)
POOL_ROM2       equ 6                   ; core_rom2.bin (bank 2): pod a4-$10000+CORE_ROM2_BASE w hunku pool_rom
POOL_CHIPX      equ 7                   ; Chip: dawny bufor bootblocka (BI_BUF), wolny po skopiowaniu katalogu przez disk_init
POOL_COUNT      equ 8                   ; liczba pul widocznych dla list ladowania
POOL_DATAX      equ 8                   ; wewnetrzna: dziura w pool_rom, nastepnik POOL_DATA (PT_NEXT); NIE uzywac w listach
POOL_NTAB       equ 9                   ; liczba wpisow pool_tab

POOL_GFX_SIZE     equ 72*1024
POOL_DATA_HUNK    equ 46*1024           ; hunk pool_data
POOL_HOLE_MIN     equ 16*1024           ; gwarantowana pojemnosc dziury w pool_rom (assets.s sprawdza kontra CORE_ROM_BASE)
POOL_DATA_SIZE    equ 62*1024           ; = POOL_DATA_HUNK + POOL_HOLE_MIN: pojemnosc POOL_DATA widziana przez 60_pack
POOL_CHIPGFX_SIZE equ 72*1024
POOL_WAVES_SIZE   equ 23*1024
POOL_ACT_SIZE     equ 52*1024
POOL_ROM_HUNK     equ 64*1024+64        ; hunk pool_rom: a4 = pool_rom + $8000 (bank 2 pod +0, banki 0-1 od a4) + zapas na dekompresje ZX0 w miejscu
POOL_CHIPX_SIZE   equ 40*1024           ; musi byc <= DIR_BYTES + rozmiar programu (adf.py / krok 70 sprawdzaja; disk_init tnie w razie czego)
POOL_ALIGN        equ 8                 ; wyrownanie kazdego pliku w puli (bufory DMA do 8 B)
ROM2_SLACK        equ 32                ; zapas za bankiem 2 (dekompresja ZX0 w miejscu), potem zaczyna sie dziura
; pool_tab (assets.s): wpis 16 B na pule
PT_BASE         equ 0                   ; baza puli
PT_END          equ 4                   ; koniec puli (pierwszy bajt za pula)
PT_PTR          equ 8                   ; biezacy wskaznik (pierwszy wolny adres)
PT_FLAGS        equ 12                  ; .w flagi PTF_*
PT_NEXT         equ 14                  ; .w indeks puli-nastepnika, gdy plik nie miesci sie w tej (-1 = brak)
PT_SHIFT        equ 4                   ; lsl #PT_SHIFT = indeks * rozmiar wpisu (16)
PTF_NO64K       equ 1                   ; plik (z buforem dekompresji) w jednym bloku 64 KiB (AUDxLCH jest wspolne dla fali; player.s)
MAX_ASSETS        equ 128               ; rozmiar tablic asset_ptr / asset_size (id zasobu rezydentnego < MAX_ASSETS; pliki aktu maja osobne id do 255)
