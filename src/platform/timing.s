; timing.s - pomiar czasu rastrem i dzielenie 32/32 (WP-P8a), wspolne dla testow i gry
;
; now_lines : d0 = ramki*313 + biezaca linia rastra (rozdzielczosc 64 us; blad skali 0,2 % - PAL ma 312,5 linii/ramke)
;             odczyt spojny: powtarzany, gdy vbl_count zmieni sie w trakcie. Wymaga a6 = CUSTOM. Niszczy: d0 (d1-d2 zachowane).
; udiv32    : d0 = d0 / d1 (bez znaku, d1 != 0), niszczy d1 (d2-d3 zachowane). 32 obroty shift-subtract (ok. 900 cykli).

        include "platform.i"

        xref    vbl_count
        xdef    now_lines, udiv32

LINES_PER_FRAME equ 313

        section code,code

now_lines:
        movem.l d1-d2,-(sp)
.r:     move.l  vbl_count,d1
        move.l  VPOSR(a6),d0
        lsr.l   #8,d0
        and.l   #$1ff,d0                ; linia 0-312
        cmp.l   vbl_count,d1
        bne.s   .r                      ; ramka zmienila sie miedzy odczytami - powtorz
        move.l  d1,d2                   ; d2 = ramki
        lsl.l   #8,d1                   ; *256
        move.l  d2,-(sp)
        lsl.l   #5,d2                   ; *32
        add.l   d2,d1
        move.l  (sp),d2
        lsl.l   #4,d2                   ; *16
        add.l   d2,d1
        move.l  (sp),d2
        lsl.l   #3,d2                   ; *8
        add.l   d2,d1
        add.l   (sp)+,d1                ; *1 -> razem *313
        add.l   d1,d0
        ; monotonicznosc: spozniony VERTB (linia po zawinieciu, a vbl_count jeszcze nie zwiekszony) dawalby wynik mniejszy
        ; o ok. 313 linii od poprzedniego - wtedy dodajemy ramke; gdyby nadal byl mniejszy, nie cofamy czasu
        move.l  now_last,d1
        cmp.l   d1,d0
        bge.s   .st
        add.l   #LINES_PER_FRAME,d0
        cmp.l   d1,d0
        bge.s   .st
        move.l  d1,d0
.st:    move.l  d0,now_last
        movem.l (sp)+,d1-d2
        rts

udiv32:
        movem.l d2-d3,-(sp)
        moveq   #0,d2                   ; reszta
        moveq   #31,d3
.l:     add.l   d0,d0                   ; nastepny bit dzielnej do reszty
        addx.l  d2,d2
        cmp.l   d1,d2
        blo.s   .n
        sub.l   d1,d2
        addq.l  #1,d0                   ; bit ilorazu (mlodszy bit d0 jest 0 po przesunieciu)
.n:     dbf     d3,.l
        movem.l (sp)+,d2-d3
        rts

        section bss,bss
        even
now_last:       ds.l    1               ; ostatni wynik now_lines (monotonicznosc)
