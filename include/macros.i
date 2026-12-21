; macros.i - makra wspolne dla projektu SonicAmi500 (vasm, skladnia Motorola)
;
; Wymaga include/hw.i (DMACONR, DMAB_BLTDONE, INTREQ, VPOSR, COLOR00).
; Konwencja: a6 = CUSTOM ($dff000), jesli opis makra nie mowi inaczej.
; Koszty podane w cyklach zegara 68000 (bez waitstate'ow DMA).

        ifnd MACROS_I
MACROS_I equ 1

        include "hw.i"
        include "far.i"                 ; FCALL/FJMP/FBEQ/FBNE (dalekie skoki w DEBUG)

; ---------------------------------------------------------------------
; WAITBLIT - czeka na zakonczenie pracy blittera.
;   Wejscie : a6 = CUSTOM
;   Niszczy : nic (flagi CCR tak)
;   Koszt   : 16 (tst.w) + 20 (btst) + 8 (bne.s, wyjscie) = 44 cykle min.;
;             kazdy dodatkowy przebieg petli +30 cykli (btst 20 + bne 10).
; Pierwszy tst.w DMACONR(a6) to obejscie bledu starych Agnusow: bit BBUSY
; moze nie byc jeszcze ustawiony tuz po zapisie BLTSIZE, a tst.w wymusza
; dodatkowy odczyt rejestru i opoznia test.
; DMACONR jest SLOWEM, a btst na pamieci dziala na BAJCIE. 68000 jest
; big-endian: starszy bajt slowa (bity 15-8) lezy pod adresem DMACONR,
; wiec bit 14 slowa (BBUSY) to bit 6 bajtu pod DMACONR(a6):
; stad DMAB_BLTDONE-8 = 6. BBUSY = 1 oznacza "blitter pracuje".
; ---------------------------------------------------------------------
WAITBLIT macro
        tst.w   DMACONR(a6)             ; obejscie bledu Agnusa (dummy read)
.wb\@:  btst    #DMAB_BLTDONE-8,DMACONR(a6) ; bit 14 slowa = bit 6 bajtu pod adresem
        bne.s   .wb\@                   ; BBUSY = 1: blitter zajety, czekaj
        endm

; ---------------------------------------------------------------------
; WAITLINE nr - czeka, az wiazka znajdzie sie dokladnie w linii nr
;               (0-511; PAL ma 312/313 linii, wiec wazne 0-312).
;   Wejscie : nr = stala (wyrazenie), a6 = CUSTOM
;   Niszczy : d0, d1, d2
;   Koszt   : petla ok. 62 cykli na przebieg (move.l 20 + and.l 16 +
;             cmp.l 14 + bne 10 (wzialo)); linia trwa 227 cykli kolorow
;             (ok. 454 cykle CPU 68000 = 2 x), wiec petla nie ominie linii.
; VPOSR i VHPOSR leza obok siebie, wiec move.l VPOSR(a6) czyta oba:
;   bit 16 = V8 (linia > 255), bity 15-8 = V7-V0, bity 7-0 = H.
; Maska $1ff00 zostawia 9 bitow linii (V8..V0), porownanie dokladne.
; Uwaga: gdy przerwanie zabierze czas dluzszy niz linia, linia moze byc
; ominieta i makro bedzie czekalo do nastepnej ramki - nie uzywac
; WAITLINE z wlaczonymi przerwaniami, gdy zalezy nam na twardym terminie.
; ---------------------------------------------------------------------
WAITLINE macro
        move.l  #(\1)<<8,d0             ; wartosc docelowa: V8..V0 na bitach 16-8
.wl\@:  move.l  VPOSR(a6),d1            ; VPOSR:VHPOSR jednym odczytem
        and.l   #$1ff00,d1              ; zostaw V8..V0
        move.l  VPOSR(a6),d2            ; drugi odczyt: przy przejsciu 255->256 pierwszy long moze miec V8 i V7-V0
        and.l   #$1ff00,d2              ; z roznych chwil (falszywa linia 0); zgodnosc obu odczytow to wyklucza
        cmp.l   d2,d1
        bne.s   .wl\@
        cmp.l   d0,d1                   ; ta linia?
        bne.s   .wl\@
        endm

; ---------------------------------------------------------------------
; WAITVB - czeka na poczatek vblank (linia 0 ramki).
;   Wejscie : a6 = CUSTOM
;   Niszczy : nic (przerwanie VERTB nie moze byc obslugiwane w tym czasie bez kasowania bitu - ISR go kasuje)
;   Koszt   : do 1 ramki.
; Jesli beam jest juz w linii 0, wraca od razu (czesciowa linia).
; ---------------------------------------------------------------------
WAITVB  macro
        move.w  #INTF_VERTB,INTREQ(a6)  ; skasuj stary VERTB
.wvb\@: btst    #INTB_VERTB,INTREQR+1(a6) ; czekaj na swiezy VBlank (PAL/NTSC, odporne na przerwania)
        beq.s   .wvb\@
        endm

; ---------------------------------------------------------------------
; ACKINT maska - potwierdza (kasuje) zadanie przerwania w INTREQ.
;   Wejscie : maska = stala INTF_* bez INTF_SETCLR (np. INTF_VERTB), a6 = CUSTOM
;   Niszczy : nic
;   Koszt   : 2 x move.w #imm,d16(a6) = 2 x 16 = 32 cykle
; Zapis robiony dwa razy: na szybkich CPU (wlasciwie 68040/060 z cache)
; pierwszy zapis moze zostac "wyprzedzony" przez rte - drugi gwarantuje,
; ze zadanie jest skasowane przed powrotem z ISR (wg AGENTS.md pkt 6).
; ---------------------------------------------------------------------
ACKINT  macro
        move.w  #\1,INTREQ(a6)          ; skasuj zadanie (bez SETCLR)
        move.w  #\1,INTREQ(a6)          ; powtorz - zgodnosc z szybkimi CPU
        endm

; ---------------------------------------------------------------------
; INTACK maska - potwierdzenie przerwania (nazwa z plan-platforma.md par. 10.2).
;   Alias ACKINT: dwa zapisy do INTREQ. Wejscie: maska INTF_* bez SETCLR, a6 = CUSTOM.
;   Niszczy : nic. Koszt: 32 cykle.
; ---------------------------------------------------------------------
INTACK  macro
        ACKINT  \1
        endm

; ---------------------------------------------------------------------
; PROFILE kolor - ustawia COLOR00 (profilowanie kolorem rastra, tylko build DEBUG).
;   Wejscie : kolor = $0RGB (stala), a6 = CUSTOM. W buildzie bez DEBUG nie generuje kodu.
;   Niszczy : nic. Koszt: 16 cykli (tylko DEBUG). Zmienia tez kolor nieba - tylko debug.
; ---------------------------------------------------------------------
PROFILE macro
        ifd     DEBUG
        move.w  #\1,COLOR00(a6)
        endc
        endm

; ---------------------------------------------------------------------
; DBGPUTS "tekst" - wypisuje napis + LF na port szeregowy (tylko build DEBUG).
;   Niszczy : nic (rejestry i a0 zachowane; flagi CCR tak).
;   Wymaga  : dbg_puts z debug.s (xref), w tej samej sekcji code (bsr).
;   Napis wstawiony inline w kodzie, omijany skokiem - nie uzywac w goracych petlach.
;   Uzycie  : DBGPUTS "start"   (znak " wewnatrz napisu niedozwolony)
; ---------------------------------------------------------------------
DBGPUTS macro
        ifd     DEBUG
        move.l  a0,-(sp)
        lea     .dbgs\@(pc),a0
        bsr     dbg_puts
        move.l  (sp)+,a0
        bra     .dbge\@
.dbgs\@: dc.b   \1,10,0
        even
.dbge\@:
        endc
        endm

; ---------------------------------------------------------------------
; COPMOVE rej,wartosc - instrukcja MOVE Coppera (jedno slowo 2x16 b).
;   Wejscie : rej = offset rejestru custom (np. COLOR00; parzysty,
;             >= $080 gdy COPCON.CDANG = 0), wartosc = stala 16-bitowa
;   Uzycie  : tylko w sekcji danych (data_c): generuje dc.w, bez kodu.
;   Rozmiar : 4 bajty.
; ---------------------------------------------------------------------
COPMOVE macro
        dc.w    \1,\2                   ; adres rejestru, wartosc
        endm

; ---------------------------------------------------------------------
; COPWAIT x,y - instrukcja WAIT Coppera: czekaj na pozycje (x,y) wiazki.
;   Wejscie : x = pozycja pozioma (bity 7-1; mlodszy bit ignorowany; 0-$e2),
;             y = linia (0-255; dla wyzszych linii PAL zaczekaj najpierw na
;             linie $ff, a potem na y-256)
;   Uzycie  : tylko w sekcji danych: dc.w (nic w kodzie).
;   Rozmiar : 4 bajty. Maska porownania $fffe = porownuje V7-V0 i H7-H1
;             (blitter-finished-disable bit = 1, bit 15 = 1).
; ---------------------------------------------------------------------
COPWAIT macro
        dc.w    ((\2&$ff)<<8)|(\1&$fe)|1,$fffe ; slowo 1: V, H, bit 0 = 1 (WAIT); slowo 2: maska
        endm

; ---------------------------------------------------------------------
; COPEND - koniec listy Coppera: WAIT na pozycje nieosiagalna.
;   Uzycie  : tylko w sekcji danych; rozmiar 4 bajty ($fffffffe).
; ---------------------------------------------------------------------
COPEND  macro
        dc.l    $fffffffe               ; WAIT V=$ff H=$fe maska $fffe - nigdy nie spelniony
        endm

; ---------------------------------------------------------------------
; PUSH rejestry - zapisuje rejestry na stosie (movem.l ...,-(sp)).
;   Wejscie : lista rejestrow, np. PUSH d0-d3/a0
;   Niszczy : nic (zmienia sp)
;   Koszt   : 8 + 8 x liczba rejestrow cykli
; Kolejnosc zapisu jest zalezna od movem: uzywac POP z TA SAMA lista.
; ---------------------------------------------------------------------
PUSH    macro
        movem.l \1,-(sp)
        endm

; ---------------------------------------------------------------------
; POP rejestry - odtwarza rejestry ze stosu (movem.l (sp)+,...).
;   Niszczy : nic (zmienia sp)
;   Koszt   : 12 + 8 x liczba rejestrow cykli
; ---------------------------------------------------------------------
POP     macro
        movem.l (sp)+,\1
        endm

; ---------------------------------------------------------------------
; SETCOLOR nr,wartosc - ustawia wpis palety (bezposrednio, nie Copper).
;   Wejscie : nr = stala 0-31, wartosc = $0RGB, a6 = CUSTOM
;   Niszczy : nic
;   Koszt   : 16 cykli (move.w #imm,d16(a6))
; ---------------------------------------------------------------------
SETCOLOR macro
        move.w  #\2,COLOR00+2*(\1)(a6)  ; rejestr COLOR00 + 2*nr
        endm

        endc
