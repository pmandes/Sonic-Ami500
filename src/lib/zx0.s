; zx0.s - dekompresor ZX0 (format V2) dla 68000, 88 bajtow kodu (WP-P2)
;
; ZRODLO I LICENCJA (zlib): oryginal "unzx0_68000.s" Emmanuela Marty'ego (c) 2021, repozytorium
; https://github.com/emmanuel-marty/unzx0_68000 (commit c807773), kompresja ZX0 (c) 2021 Einar Saukas.
; Ponizsza wersja jest ZMIENIONA wzgledem oryginalu (zgodnie z pkt 2 licencji: zmienione wersje musza byc
; wyraznie oznaczone): przepisane komentarze po polsku (ASCII), dodane xdef i dyrektywa section (hunk Amiga), opis ABI;
; nazwa procedury (zx0_decompress) i cala logika bez zmian. Pelny tekst licencji (zlib) i nota pochodzenia: docs/srodowisko.md, sekcja "Licencje".
;   This software is provided 'as-is', without any express or implied warranty. In no event will the authors
;   be held liable for any damages arising from the use of this software. Permission is granted to anyone to
;   use this software for any purpose, including commercial applications, and to alter it and redistribute it
;   freely, subject to the following restrictions: 1. The origin of this software must not be misrepresented;
;   you must not claim that you wrote the original software. If you use this software in a product, an
;   acknowledgment in the product documentation would be appreciated but is not required. 2. Altered source
;   versions must be plainly marked as such, and must not be misrepresented as being the original software.
;   3. This notice may not be removed or altered from any source distribution.
;
; Format: ZX0 V2 (salvador BEZ flagi -classic). Strumien: {literaly, [rep-match | nowy offset + match]}*, koniec = EOD
; (starszy bajt offsetu = 0 po korekcie). Bity czytane od najstarszego, kolejka bitow w d1 z wartownikiem.
; Dekoder czyta wejscie WYLACZNIE bajtami, leniwie (bajt kolejki bitow dopiero gdy kolejka pusta) - na tym opiera
; sie dekompresja w miejscu: tools/zx0.py liczy delte dokladnie dla tej kolejnosci odczytu.

        xdef    zx0_decompress

        section code,code

; ----------------------------------------------------------------------
; zx0_decompress - rozpakowuje strumien ZX0 V2
;   Wejscie : a0 = poczatek danych spakowanych (adres dowolny, bajtowo), a1 = bufor docelowy
;   Wyjscie : a1 = adres za ostatnim zapisanym bajtem (a1 - dst = rozmiar po rozpakowaniu); a0 niezdefiniowane
;   Niszczy : d0, d1, a0, a1 (d2/a2 zachowane); flagi
;   Pamiec  : zapisuje wylacznie [dst, dst+unpacked); przy dekompresji w miejscu patrz tools/zx0.py (delta)
;   Koszt   : ok. 70 cykli na bajt literalu, ok. 40 na bajt dopasowania, ok. 40-100 na bit elias
; Rejestry: d1 = kolejka bitow (bit 7 = nastepny bit, najmlodszy ustawiony bit = wartownik), d2 = ujemny
;   offset ostatniego dopasowania (0xFFFFFFFF = 1 na starcie), d0 = biezaca dlugosc/wartosc elias.
; ----------------------------------------------------------------------
zx0_decompress:
        movem.l a2/d2,-(sp)             ; zachowaj rejestry nieroboczne wg ABI
        moveq   #-128,d1                ; pusta kolejka bitow ($80): wartownik w bicie 7
        moveq   #-1,d2                  ; rep-offset = -1 (kopia poprzedniego bajtu)

.literals:
        bsr.s   .get_elias              ; dlugosc literalow (od 1)
        subq.l  #1,d0                   ; dbf konczy przy -1, nie przy 0
.copy_lits:
        move.b  (a0)+,(a1)+             ; kopiuj bajt literalu
        dbf     d0,.copy_lits

        add.b   d1,d1                   ; bit: 1 = nowy offset, 0 = rep-match
        bcs.s   .get_offset

.rep_match:
        bsr.s   .get_elias              ; dlugosc dopasowania (od 1)
.do_copy:
        subq.l  #1,d0                   ; licznik dbf
.do_copy_offs:
        movea.l a1,a2                   ; adres odwolania = dst + (ujemny offset)
        adda.l  d2,a2
.copy_match:
        move.b  (a2)+,(a1)+             ; kopiuj bajt z historii (nakladanie dozwolone: kopia w przod)
        dbf     d0,.copy_match

        add.b   d1,d1                   ; bit: 0 = literaly, 1 = nowy offset
        bcc.s   .literals

.get_offset:
        moveq   #-2,d0                  ; wartosc poczatkowa $fe (starszy bajt offsetu, odwrocony)
        bsr.s   .elias_loop             ; odczytaj starszy bajt offsetu
        addq.b  #1,d0                   ; ujemny starszy bajt
        beq.s   .done                   ; 0 = znacznik konca (EOD)
        move.w  d0,d2                   ; starszy bajt do d2 (reszta d2 = $ffff.... zostaje)
        lsl.w   #8,d2                   ; zrob miejsce na mlodszy bajt

        moveq   #1,d0                   ; dlugosc poczatkowa = 1
        move.b  (a0)+,d2                ; mlodszy bajt offsetu + 1 bit dlugosci
        asr.l   #1,d2                   ; bit dlugosci do C, offset na miejscu
        bcs.s   .do_copy_offs           ; bit = 1: dlugosc gotowa (d0 = 1, petla dbf da 2 bajty)
        bsr.s   .elias_bt               ; dalsze bity dlugosci (pierwszy odczytany to bit danych)
        bra.s   .do_copy_offs

.get_elias:
        moveq   #1,d0                   ; wartosc elias zaczyna sie od 1
.elias_loop:
        add.b   d1,d1                   ; przesun kolejke bitow, najstarszy bit do C
        bne.s   .got_bit                ; kolejka niepusta
        move.b  (a0)+,d1                ; pobierz 8 nowych bitow (leniwie)
        addx.b  d1,d1                   ; C = pierwszy bit, wartownik wchodzi z C do bitu 0
.got_bit:
        bcs.s   .got_elias              ; bit kontrolny 1 = koniec liczby
.elias_bt:
        add.b   d1,d1                   ; bit danych
        addx.l  d0,d0                   ; wsun bit danych do wartosci
        bra.s   .elias_loop

.done:
        movem.l (sp)+,a2/d2             ; przywroc rejestry
.got_elias:
        rts
