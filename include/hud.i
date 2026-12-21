; hud.i - stale HUD-u (sprite'y attached) i wejscia (WP-P7), plan-platforma.md par. 6.6 i 9
;
; Wymaga: hw.i (przez platform.i). Stale uklad HUD-u (HUD_RING_*, HUD_TIME_*, HUD_LIVES_*) pochodza z gen/assets.i
; (generowane z model.json["hud"] przez tools/conv/hud.py) - includowac gen/assets.i PRZED uzyciem HUD_*.
; Bezpieczny wielokrotnie (guard HUD_I).

        ifnd HUD_I
HUD_I   equ 1

        include "platform.i"

; ----------------------------------------------------------------------
; Kalibracja polozenia sprite'ow wzgledem pol gry (par. 6.6)
; ----------------------------------------------------------------------
; Piksel logiczny SMS (x, y) lezy na Amidze w polozeniu sprite'a HSTART = SPR_HBASE + x, VSTART = SPR_VBASE + y (+1 na
; linii wyswietlania SMS: sprite SMS o Y pokazuje sie w linii Y+1; HUD_UP_Y/HUD_LO_Y zawieraja to +1).
; SPR_HBASE = $A0: ZMIERZONE testem p7_hud (przy teoretycznym $A1 sprite lezal o 1 px lores na prawo od planu)
; (wzorzec: ramka 1 px planu wokol bloku sprite'a; wyniki: docs/plan-platforma.md, sekcja "Wykonanie WP-P7").
SPR_HBASE       equ $a0
SPR_VBASE       equ $4c

; ----------------------------------------------------------------------
; Geometria kanw
; ----------------------------------------------------------------------
HUD_CANVAS_X    equ 16          ; lewy brzeg obu kanw (x SMS)
HUD_UP_Y        equ 1           ; kanwa gorna: pierwsza linia (y SMS + 1 VDP)
HUD_UP_H        equ 32          ; wysokosc kanwy gornej: wiersz pierscieni (16) + wiersz czasu (16)
HUD_UP_PAIRS    equ 3           ; 3 pary attached = 48 px (x 16..63)
HUD_LO_Y        equ HUD_LIVES_Y+1 ; kanwa dolna (zycia): pierwsza linia
HUD_LO_H        equ 16
HUD_LO_PAIRS    equ 2           ; 2 pary = 32 px (x 16..47)
HUD_NSPRITES    equ HUD_UP_PAIRS*2 ; sprite'y 0-5 (3 pary attached)
HUD_SLOT_RINGICON equ 10        ; numer slotu ikony pierscieni
HUD_NSLOTS      equ 11          ; sloty glifow (0-5 gora, 6 cyfra zyc, 7-9 ikona zyc, 10 ikona pierscieni)
HUD_BLANK       equ $ff         ; "pusty" w wektorze slotow
HUD_UNKNOWN     equ $fe         ; "nieznany" (wymusza rysowanie)

; Uklad bufora jednego sprite'a (w bajtach): naglowek 4 + 32 linie x 4 + naglowek 4 + 16 linii x 4 + 4 (koniec)
HUDB_UP         equ 4           ; poczatek danych kanwy gornej
HUDB_LO         equ 4+HUD_UP_H*4+4 ; poczatek danych kanwy dolnej (136)
HUDB_SIZE_LO    equ HUDB_LO+HUD_LO_H*4+4 ; 204 B: sprite'y 0-3
HUDB_SIZE_UP    equ HUDB_LO     ; 136 B: sprite'y 4-5 (tylko kanwa gorna, bez dolnej)

; Format rs_hud (plan-rdzen.md par. 4.2): 5 bajtow, adres moze byc nieparzysty
RH_FLAGS        equ 0           ; b0 = pierscienie widoczne, b1 = czas widoczny
RH_LIVES        equ 1
RH_RINGS_BCD    equ 2
RH_MIN          equ 3
RH_SEC_BCD      equ 4
RHB_RINGS       equ 0
RHB_TIME        equ 1

; ----------------------------------------------------------------------
; SPRHDR hstart,vstart,vstop,attach - dwa slowa naglowka sprite'a (SPRxPOS, SPRxCTL)
;   POS = (VSTART & $FF)<<8 | HSTART>>1; CTL = (VSTOP & $FF)<<8 | ATTACH<<7 | VSTART8<<2 | VSTOP8<<1 | HSTART&1
; ----------------------------------------------------------------------
SPRHDR  macro
        dc.w    ((((\2)&$ff)<<8)|(((\1)>>1)&$ff))
        dc.w    ((((\3)&$ff)<<8)|((\4)<<7)|((((\2)>>8)&1)<<2)|((((\3)>>8)&1)<<1)|((\1)&1))
        endm

; ----------------------------------------------------------------------
; Wejscie (input.s): format input_snapshot jak g_inputs_player_1 (bity aktywne ZEREM) + zdarzenia
; ----------------------------------------------------------------------
INB_UP          equ 0
INB_DOWN        equ 1
INB_LEFT        equ 2
INB_RIGHT       equ 3
INB_BTN1        equ 4
INB_BTN2        equ 5
INB_PAUSE       equ 8           ; zbocze pauzy: aktywne JEDYNKA
IN_IDLE         equ $3f         ; nic nie wcisniete (bity 0-5 = 1)

KEY_P           equ $19         ; pauza
KEY_ESC         equ $45
KEY_F1          equ $50         ; debug: statystyki
KEY_F10         equ $59         ; debug: przelaczenie profilu
KEY_CODE_MASK   equ $7f         ; kod klawisza po obrocie (bez bitu puszczenia)
KEY_SPECIAL_MIN equ $78         ; kody >= $78: zarezerwowane (reset, utrata synchronizacji, bufor)
KEY_LOSTSYNC    equ $79         ; $F9 po obrocie: ostatni kod zly
KEY_OVERFLOW    equ $7a         ; $FA: przepelnienie bufora klawiatury
KEY_STREAMSTART equ $7d         ; $FD: poczatek strumienia po wlaczeniu
IN_UNUSED       equ $c0         ; migawka: bity 6-7 zawsze 1
KEY_UP_FLAG     equ $80         ; bit 7 kodu po obrocie = puszczenie klawisza

        endc
