; render.i - stale i struktury modulow renderera SonicAmi500 (WP-P3: display.s, scroll.s, cells.s, blitq.s)
;
; Plik nalezy do WP-P3 (wspolne platform.i/hw.i/macros.i naleza do WP-P1). Zawiera tylko stale dodatkowe:
;   1. Stan bufora przewijanego (SB) - po jednym dla bufora czystego i dwoch wyswietlanych
;   2. Geometria okna waznego i torusa (komorki 16x16)
;   3. Kolejka blitow: rozmiar pierscienia
;   4. Lista Coppera: offsety w liscie i stale okna ekranu
; Bezpieczny wielokrotnie (guard RENDER_I). Wymaga platform.i (BQ_*, SCR_*).

        ifnd RENDER_I
RENDER_I equ 1

        include "platform.i"

; ----------------------------------------------------------------------
; 1. Stan bufora przewijanego (SB), 10 B
; ----------------------------------------------------------------------
SB_BASE         equ 0           ; ULONG adres BUF = poczatek pola pikseli (wiersz 0, kolumna 0, plan 0)
SB_C0           equ 4           ; WORD  lewa kolumna okna waznego (kolumna = 16 px swiata)
SB_R0           equ 6           ; WORD  gorny wiersz komorek okna waznego
SB_VALID        equ 8           ; WORD  0 = okno niewazne (pelna przebudowa), 1 = wazne
SB_SIZE         equ 10

; ----------------------------------------------------------------------
; 2. Okno wazne i torus (par. 5.3, 5.4)
; ----------------------------------------------------------------------
WIN_COLS        equ 17          ; kolumny okna waznego (17 slow pobieranych na linie i plan)
WIN_ROWS        equ 13          ; wiersze komorek = cala wysokosc torusa (13 x 16 = 208 wierszy)
TORUS_ROWS      equ 13
CELL_ROW_BYTES  equ 16*SCR_ROW_BYTES    ; 2880 B: odleglosc w buforze miedzy wierszami komorek
CELL_BLIT_SIZE  equ (SCR_PLANES*16<<6)|1 ; BLTSIZE komorki: 80 wierszy plan x 1 slowo = $1401
CELL_BLIT_COST  equ 160         ; sloty: 80 slow x 2 (kopia A->D)
HALF_ROWS       equ SCR_TORUS_H*SCR_PLANES/2 ; 520 wierszy plan: polowa torusa (limit BLTSIZE 1024 wierszy)
BLT_COPY_CON0   equ $09f0       ; BLTCON0: USEA|USED, minterm D = A (kopia)
BLT_COOKIE_CON0 equ $0fca       ; BLTCON0: USEA|B|C|D, minterm $CA (cookie-cut: D = A B + ~A C), przesuniecie ASH w bitach 15-12
BOB_MAX         equ 24          ; limit rysowanych BOB-ow, wspolny z detekcja luku (zgodnosc z modelem)

; ----------------------------------------------------------------------
; 3. Kolejka blitow (par. 5.7): pierscien o pojemnosci BQ_CAPACITY wpisow (jeden wolny na rozroznienie pelna/pusta)
; ----------------------------------------------------------------------
BQ_RING         equ (BQ_CAPACITY+1)*BQ_ENTRY_SIZE   ; dlugosc pierscienia w bajtach (przesuniecia head/tail)
FILL_BLTPRI     equ 0           ; 1 = BLTPRI na czas serii komorek tla (jeden blit ok. 0,7 linii; pomiar w par. 14)
DRAIN_BLTPRI    equ 0           ; 1 = BLTPRI na czas oprozniania kolejki, 0 = bez (domyslnie 0: pomiar w par. 14 plan-platforma)

; ----------------------------------------------------------------------
; 3b. Zapas pelzania: maks. liczba kolumn swiata (16 px), przy ktorej wskazniki mieszcza sie w buforze (par. 5.3)
; ----------------------------------------------------------------------
RENDER_MAX_COLS equ (SCR_BUF_SIZE-4-(SCR_TORUS_H-1)*SCR_ROW_BYTES-4*SCR_PLANE_STEP-34-2*WIN_COLS)/2
CELL_ROWS_MAX   equ 264         ; tablica wskaznikow wierszy ukladu (wiersze blokow 0..263; uklad do 256 + zapas okna), nadmiar = ostatni wiersz
CELL_RMOD_N     equ 520         ; tablica R mod 13: wiersze komorek 0..519 (uklad 256 blokow = 512 wierszy + okno)
CELL_MAX_ID     equ 409         ; id*160 - 32768 musi miescic sie w slowie ze znakiem (baza magazynu przesunieta o 32768)

; ----------------------------------------------------------------------
; 4. Lista Coppera obrazu (par. 4.4) i okno ekranu (par. 4.1)
; ----------------------------------------------------------------------
LIST_SPR        equ 0           ; 16 MOVE wskaznikow sprite'ow (64 B)
LIST_BPLCON0    equ 64
LIST_BPLCON1    equ 68          ; wartosc pod +2
LIST_BPLCON2    equ 72
LIST_BPL1MOD    equ 76
LIST_BPL2MOD    equ 80
LIST_DIWSTRT    equ 84
LIST_DIWSTOP    equ 88
LIST_DDFSTRT    equ 92
LIST_DDFSTOP    equ 96
LIST_PLANES     equ 100         ; 10 MOVE BPL1PTH..BPL5PTL (40 B), wartosci pod +2 +6 ...
LIST_TAIL       equ 140         ; zmienny ogon: [32 MOVE palety] zdarzenia torusa i wody, koniec (display.s)
LIST_SIZE       equ 464         ; 140 + blok palety nad woda 128 + zdarzenia (torus 48 + woda 136) + koniec 4, zaokraglone

DIW_V0          equ $4c         ; pierwsza linia obrazu (PAL, srodek)
DISP_DIWSTRT    equ $4ca9       ; lewa kolumna 8 px ukryta jak SMS (SMS_LEFT_BLANK = 1)
DISP_DIWSTOP    equ $0ca1       ; H = $a1 (+$100), V = $0c (+$100): 192 linii
DISP_DDFSTRT    equ $0040       ; 17 slow: jedno dodatkowe na BPLCON1
DISP_DDFSTOP    equ $00c0
DISP_BPLCON0    equ $5200       ; 5 planow, COLOR
DISP_BPLCON2    equ $0024       ; sprite'y przed polem gry
DISP_MOD        equ SCR_ROW_BYTES-2*SCR_VIS_WORDS ; 146

        endc
