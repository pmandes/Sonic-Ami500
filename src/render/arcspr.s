; =====================================================================
; arcspr.s - luk zapperow SKY3 jako sprite sprzetowy (para attached 6+7) zamiast 10 BOB-ow (K3, pakiet E9-W: wydajnosc)
;
; Dokument: docs/plan-wydajnosc.md par. 4 (K3). Luk to kolumna 16 x 160 px: 10 par kafli ($36 $38 / $56 $58 na przemian; wariant
; zalezny od (tick & 2)), rysowana dotad 10 BOB-ami (restore + blit + priorytet ok. -100 linii rastra w ramce z lukiem).
;
; Zasada zgodnosci pikselowej: sprite lezy PRZED calym polem gry (BPLCON2 = $0024), a w SMS luk jest zwyklym sprite'em, wiec wynik
; jest identyczny z rysowaniem BOB-ami, gdy (1) zaden inny BOB ramki nie przecina prostokata kolumny, (2) zadna komorka pod kolumna
; nie ma maski priorytetu tla, (3) kolumna lezy na ekranie (x w 0..240, y w 0..191; dol obcina okno DIW tak samo jak przyciecie
; BOB-a). Inaczej ta ramka rysuje luk BOB-ami jak dotad (lista BOB-ow bez zmian). Sprite'y HUD (0-5) leza przed 6-7 tak samo,
; jak leza przed polem gry z BOB-ami.
;
; Dane: dwa warianty (wariant v: para k = klatka fA gdy (k + v) parzyste, inaczej fB), kazdy to dwa strumienie sprite'a:
; sprite 6 = plany 0,1 klatek (DATA, DATB), sprite 7 = plany 2,3 (ATTACH w CTL sprite'a 7), kolory 17-31 = COLOR16 + indeks, jak
; BOB (plan 4 = 1). Strumien: naglowek 4 B (POS, CTL), 160 x 4 B, koniec 4 B = 648 B; razem 4 x 648 = 2 592 B Chip (arc_buf).
; Dane buduje arcspr_filter przy pierwszym uzyciu (klatki fA, fB z tablicy sprite'ow zestawu), z danych klatek BOB w Chip.
;
; Publikacja: sprite'y nie maja podwojnego buforowania, wiec wskazniki SPR6/SPR7 siedza w liscie Coppera tylnej (ustawia arcspr_filter
; po budowie listy), a naglowki (POS/CTL) wpisuje hak VERTB (arcspr_publish) w chwili, gdy lista staje sie przednia. Spozniona ramka
; (brak publikacji) zostawia stara liste i stary naglowek. Kazda budowa listy (display_build_list -> dl_sprites -> hak arc_list_proc)
; zeruje wskazniki 6-7 na spr_null i pending, wiec ekrany bez luku nigdy nie pokazuja luku.
;
; API (ABI: d2-d7/a2-a6 zachowane):
;   arcspr_bind    d0.w = g_level (act_bind): luk wlaczony tylko dla poziomu $11 (SKY3); instaluje haki wyswietlacza
;   arcspr_filter  a0 = lista BOB-ow (6 B: klatka.w x.w y.w), d0.w = n, d1.w = camX, d2.w = camY  ->  a0, d0 po usunieciu 10 wpisow luku
;                  (gdy luk jest sprite'em). Wolac po glue_build_bobs, przed bob_draw_list.   Niszczy: d0-d2/a0-a1
; Statystyka (DEBUG): arc_st_spr (ramki z lukiem jako sprite), arc_st_ov (powrot do BOB-ow: nakladanie), arc_st_pr (priorytet),
;   arc_st_pos (poza ekranem), arc_st_bad (klatki nie nadaja sie na sprite).
; =====================================================================

        include "render.i"
        include "gen/assets.i"
        include "hud.i"

        xref    glue_spr, fr_art_set, bob_ftab, bob_pool, scroll_clean, prio_probe, spr_null
        xref    disp_back_list, display_set_spr_hooks
        xdef    arcspr_bind, arcspr_filter, arc_st_spr, arc_st_ov, arc_st_pr, arc_st_pos, arc_st_bad, arc_st_nfr, arc_st_nfd

ARC_LEVEL       equ $11                 ; g_level SKY3
ARC_PAIRS       equ 10
ARC_H           equ 160                 ; 10 par x 16 wierszy
ARC_TILE_A      equ $36                 ; kafel lewy pierwszej pary wariantu 0 (para z $38)
ARC_TILE_B      equ $56                 ; kafel lewy drugiej pary (para z $58)
ARC_SPR_SZ      equ 4+ARC_H*4+4         ; 648 B: jeden strumien sprite'a
ARC_VAR_SZ      equ 2*ARC_SPR_SZ        ; wariant: sprite 6 + sprite 7
ARC_BUF_SZ      equ 2*ARC_VAR_SZ        ; 2592 B
ARC_LIST6       equ LIST_SPR+6*8        ; blok MOVE SPR6PTH/SPR6PTL w liscie Coppera (wartosci pod +2 i +6)
ARC_LIST7       equ LIST_SPR+7*8

        section code,code

; ----------------------------------------------------------------------
; arcspr_bind - wiazanie z aktem: luk wlaczony tylko w SKY3; instalacja hakow wyswietlacza (idempotentna)
;   Wejscie : d0.w = g_level   Wyjscie: -   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
arcspr_bind:
        clr.w   arc_en
        cmp.w   #ARC_LEVEL,d0
        bne.s   .h
        move.w  #1,arc_en
.h:     clr.w   arc_pend_on
        clr.w   arc_ok
        clr.w   arc_fa
        clr.w   arc_fb
        lea     arc_list_proc(pc),a0
        lea     arc_publish(pc),a1
        bra     display_set_spr_hooks

; ----------------------------------------------------------------------
; arc_list_proc - hak budowy listy Coppera (dl_sprites): sprite'y 6 i 7 na pusty sprite, brak luku w tej liscie
;   Wejscie : a0 = lista Coppera   Wyjscie: -   Niszczy: d0-d2/a0-a1 (wolno)
; ----------------------------------------------------------------------
arc_list_proc:
        clr.w   arc_pend_on
        move.l  #spr_null,d0
        move.w  d0,ARC_LIST6+6(a0)      ; SPR6PTL
        move.w  d0,ARC_LIST7+6(a0)      ; SPR7PTL
        swap    d0
        move.w  d0,ARC_LIST6+2(a0)      ; SPR6PTH
        move.w  d0,ARC_LIST7+2(a0)      ; SPR7PTH
        rts

; ----------------------------------------------------------------------
; arc_publish - hak VERTB po publikacji listy: naglowki sprite'ow 6-7 aktywnego wariantu (jesli ta lista ma luk)
;   Wejscie : -   Wyjscie: -   Niszczy: d0-d1/a0-a1   Koszt: ok. 150 cykli
; ----------------------------------------------------------------------
arc_publish:
        tst.w   arc_pend_on
        beq.s   .r
        lea     arc_buf,a0
        tst.w   arc_pend_var
        beq.s   .v
        lea     ARC_VAR_SZ(a0),a0
.v:     lea     arc_pend_hdr,a1
        move.l  (a1)+,(a0)              ; sprite 6: POS, CTL
        move.l  (a1)+,ARC_SPR_SZ(a0)    ; sprite 7: POS, CTL (ATTACH)
.r:     rts

; ----------------------------------------------------------------------
; arcspr_filter - rozpoznaje luk SKY3 na liscie BOB-ow i, gdy da sie go pokazac sprite'em, usuwa 10 wpisow z listy
;   Wejscie : a0 = lista (klatka.w, x.w, y.w; 6 B), d0.w = n, d1.w = camX, d2.w = camY (swiat), a6 = CUSTOM
;   Wyjscie : a0 = lista, d0.w = n (po usunieciu 10 wpisow luku, gdy sprite); wskazniki SPR6/7 listy tylnej i pending naglowka
;   Niszczy : d0-d2/a0-a1 (d3-d7/a2-a5 zachowane)
;   Algorytm: klatki par fA = tablica sprite'ow zestawu [256 + $36], fB = [256 + $56] (zestaw = fr_art_set). Szuka biegu 10 wpisow:
;     klatki naprzemienne fA/fB (wariant = ktora pierwsza), to samo x, y co 16. Potem warunki zgodnosci (patrz naglowek pliku):
;     polozenie na ekranie, brak nakladania innych BOB-ow (prostokaty klatek: x + ox, y + oy + 1, szerokosc 16 w, wysokosc h),
;     brak komorek z maska priorytetu pod kolumna (prio_probe). Spelnione: dane (arc_build przy zmianie klatek), wskazniki listy,
;     pending naglowkow (POS/CTL), usuniecie wpisow z listy.
;   Koszt   : ok. 0,5-1 tys. cykli bez luku; z lukiem ok. 3-8 tys. (najwiecej prio_probe)
; ----------------------------------------------------------------------
arcspr_filter:
        tst.w   arc_en
        beq     .ret0
        cmp.w   #ARC_PAIRS,d0
        blo     .ret0
        movem.l d3-d7/a2-a5,-(sp)
        movea.l a0,a2                   ; a2 = lista
        move.w  d0,d7                   ; d7 = n
        move.w  d1,arc_camx
        move.w  d2,arc_camy
        ; --- klatki par fA, fB z tablicy sprite'ow zestawu ---
        moveq   #0,d3
        move.b  fr_art_set,d3
        and.w   #3,d3
        lsl.w   #2,d3
        lea     glue_spr,a1
        movea.l 0(a1,d3.w),a1
        lea     256(a1),a1
        moveq   #0,d4
        move.b  ARC_TILE_A(a1),d4       ; fA
        moveq   #0,d5
        move.b  ARC_TILE_B(a1),d5       ; fB
        tst.w   d4
        beq     .nofr
        tst.w   d5
        beq     .nofr
        bsr     arc_find                ; d3 = indeks pierwszego wpisu luku albo -1, d6 = wariant, a3 = wpis
        tst.w   d3
        bmi     .nofnd
        move.w  d3,arc_i
        move.w  d6,arc_var_tmp
        ; --- polozenie komorki luku: xs = x, ys = y + 1 (SMS_Y_BIAS jak bob_one; przyciecie klatek robi arc_build), xs w 0..240, ys w 0..191 ---
        move.w  2(a3),d0
        move.w  d0,arc_xs
        move.w  4(a3),d1
        addq.w  #1,d1
        move.w  d1,arc_ys
        tst.w   d0
        bmi     .pos
        cmp.w   #240,d0
        bgt     .pos
        tst.w   d1
        bmi     .pos
        cmp.w   #191,d1
        bgt     .pos
        ; --- dane sprite'ow gotowe dla tych klatek? ---
        cmp.w   arc_fa,d4
        bne.s   .bld
        cmp.w   arc_fb,d5
        beq.s   .built
.bld:   bsr     arc_build               ; arc_ok = 1 gdy klatki nadaja sie na sprite (zachowuje d2-d7/a2-a5)
.built: tst.w   arc_ok
        beq     .bad
        ; --- nakladanie innych BOB-ow na kolumne ---
        bsr     arc_overlap             ; d0 != 0: nakladanie
        tst.w   d0
        bne     .ov
        ; --- maski priorytetu pod kolumna (swiat: camX + xs .. +15, camY + ys .. +159) ---
        move.w  arc_xs,d0
        add.w   arc_camx,d0
        move.w  arc_ys,d1
        add.w   arc_camy,d1
        move.w  d0,d2
        add.w   #15,d2
        move.w  d1,d3
        add.w   #ARC_H-1,d3
        bsr     prio_probe              ; d0 = 1: jest komorka z maska
        tst.w   d0
        bne     .pr
        ; --- zatwierdzenie: usuniecie 10 wpisow z listy ---
        move.w  d7,d0
        sub.w   arc_i,d0
        sub.w   #ARC_PAIRS,d0           ; wpisy za lukiem
        beq.s   .nocp
        subq.w  #1,d0
        lea     ARC_PAIRS*6(a3),a1
        movea.l a3,a0
.cp:    move.l  (a1)+,(a0)+
        move.w  (a1)+,(a0)+
        dbf     d0,.cp
.nocp:  sub.w   #ARC_PAIRS,d7
        ; --- wskazniki SPR6/SPR7 listy tylnej: dane wariantu ---
        lea     arc_buf,a1
        tst.w   arc_var_tmp
        beq.s   .v0
        lea     ARC_VAR_SZ(a1),a1
.v0:    movea.l disp_back_list,a0
        move.l  a1,d0
        move.w  d0,ARC_LIST6+6(a0)
        swap    d0
        move.w  d0,ARC_LIST6+2(a0)
        lea     ARC_SPR_SZ(a1),a1
        move.l  a1,d0
        move.w  d0,ARC_LIST7+6(a0)
        swap    d0
        move.w  d0,ARC_LIST7+2(a0)
        ; --- naglowki: hstart = SPR_HBASE + xs, vstart = SPR_VBASE + ys, vstop = vstart + 160 ---
        move.w  arc_xs,d1
        add.w   #SPR_HBASE,d1
        move.w  arc_ys,d2
        add.w   #SPR_VBASE,d2
        move.w  d2,d3
        add.w   #ARC_H,d3
        move.w  d2,d0
        lsl.w   #8,d0                   ; (VSTART & $FF) << 8
        move.w  d1,d4
        lsr.w   #1,d4
        and.w   #$00FF,d4               ; HSTART >> 1
        or.w    d4,d0                   ; POS
        move.w  d3,d5
        lsl.w   #8,d5                   ; (VSTOP & $FF) << 8
        btst    #8,d2
        beq.s   .n8
        or.w    #4,d5                   ; VSTART bit 8
.n8:    btst    #8,d3
        beq.s   .s8
        or.w    #2,d5                   ; VSTOP bit 8
.s8:    btst    #0,d1
        beq.s   .h0
        or.w    #1,d5                   ; HSTART bit 0
.h0:    lea     arc_pend_hdr,a0
        move.w  d0,(a0)+                ; sprite 6: POS
        move.w  d5,(a0)+                ;           CTL
        move.w  d0,(a0)+                ; sprite 7: POS
        or.w    #$0080,d5
        move.w  d5,(a0)+                ;           CTL + ATTACH
        move.w  arc_var_tmp,arc_pend_var
        move.w  #1,arc_pend_on
        addq.w  #1,arc_st_spr
        bra.s   .done
.nofr:  addq.w  #1,arc_st_nfr
        bra.s   .none
.nofnd: addq.w  #1,arc_st_nfd
        bra.s   .none
.pos:   addq.w  #1,arc_st_pos
        bra.s   .none
.bad:   addq.w  #1,arc_st_bad
        bra.s   .none
.ov:    addq.w  #1,arc_st_ov
        bra.s   .none
.pr:    addq.w  #1,arc_st_pr
.none:                                  ; luk zostaje na liscie BOB-ow
.done:  movea.l a2,a0                   ; wynik: lista i n
        moveq   #0,d0
        move.w  d7,d0
        movem.l (sp)+,d3-d7/a2-a5
        rts
.ret0:  rts

; ----------------------------------------------------------------------
; arc_find - szuka biegu 10 wpisow luku na liscie BOB-ow
;   Wejscie : a2 = lista, d7.w = n, d4 = fA, d5 = fB
;   Wyjscie : d3.w = indeks pierwszego wpisu luku albo -1, d6.w = wariant (0: zaczyna sie od fA), a3 = ten wpis
;   Niszczy : d0-d3/d6/a0-a1/a3
;   Algorytm: wpis z klatka fA lub fB jest kandydatem; sprawdza 10 kolejnych: klatka naprzemienna fA/fB, to samo x, y + 16.
; ----------------------------------------------------------------------
arc_find:
        move.w  d7,d6
        sub.w   #ARC_PAIRS,d6           ; ostatni dozwolony indeks poczatku
        moveq   #0,d3
        movea.l a2,a3
.scan:  cmp.w   d6,d3
        bgt.s   .no
        move.w  (a3),d0
        cmp.w   d4,d0
        beq.s   .try
        cmp.w   d5,d0
        beq.s   .try
.sn:    addq.l  #6,a3
        addq.w  #1,d3
        bra.s   .scan
.try:   movea.l a3,a0
        lea     ARC_PAIRS*6(a3),a1
        move.w  2(a3),d1                ; x
        move.w  4(a3),d2                ; y
.vk:    cmp.w   (a0),d0                 ; oczekiwana klatka (d0)
        bne.s   .sn
        cmp.w   2(a0),d1
        bne.s   .sn
        cmp.w   4(a0),d2
        bne.s   .sn
        add.w   #16,d2
        cmp.w   d4,d0
        beq.s   .tf
        move.w  d4,d0                   ; byla fB: nastepna fA
        bra.s   .tg
.tf:    move.w  d5,d0                   ; byla fA: nastepna fB
.tg:    addq.l  #6,a0
        cmpa.l  a1,a0
        bne.s   .vk
        moveq   #0,d6
        cmp.w   (a3),d4
        beq.s   .ok
        moveq   #1,d6                   ; zaczyna sie od fB
.ok:    rts
.no:    moveq   #-1,d3
        rts

; ----------------------------------------------------------------------
; arc_overlap - czy ktorykolwiek inny BOB listy przecina prostokat luku
;   Wejscie : a2 = lista, d7.w = n, a3 = pierwszy wpis luku, arc_xs / arc_ys (lewy gorny rog luku, ekran)
;   Wyjscie : d0.w = 1 przy nakladaniu, 0 gdy brak   Niszczy: d0-d2/d5-d6/a0-a1/a4-a5 (d3-d4/d7/a2-a3 zachowane)
;   Algorytm: prostokat klatki: x0 = x + ox, x1 = x0 + 16 w, y0 = y + oy + 1, y1 = y0 + h; wpisy luku pomijane.
;   A500_512: przy n <= BOB_MAX zakres maski x0..x0+wpx; przy dluzszej liscie dawny zakres 16 w.
;   Sprawdzana jest cala lista, lacznie z wpisami za lukiem.
; ----------------------------------------------------------------------
arc_overlap:
        move.w  arc_xs,d5               ; xs
        move.w  d5,d6
        add.w   #16,d6                  ; xe
        lea     ARC_PAIRS*6(a3),a4      ; koniec biegu luku
        move.w  d7,d0
        add.w   d0,d0
        move.w  d0,d1
        add.w   d0,d0
        add.w   d1,d0                   ; 6 n
        movea.w d0,a5                   ; 6 n <= 6 * 72 = 432: bez znaku
        adda.l  a2,a5                   ; a5 = koniec listy
        movea.l a2,a0
.l:     cmpa.l  a5,a0
        bhs.s   .no
        cmpa.l  a3,a0
        blo.s   .chk
        cmpa.l  a4,a0
        bhs.s   .chk
        movea.l a4,a0                   ; wpisy luku: pomin caly bieg
        bra.s   .l
.chk:   move.w  (a0),d0
        lsl.w   #4,d0
        movea.l bob_ftab,a1
        adda.w  d0,a1                   ; a1 = klatka wpisu
        move.w  2(a0),d1
        add.w   BOB_OX(a1),d1           ; x0
        cmp.w   d6,d1
        bge.s   .nx                     ; x0 >= xe
        ifd     A500_512
        cmp.w   #BOB_MAX,d7             ; nie zmieniaj decyzji przy przycinaniu listy
        bhi.s   .full_width
        move.w  BOB_WPX(a1),d2          ; padding do pelnego slowa ma maske zerowa
        bra.s   .width_ready
.full_width:
        move.w  BOB_W(a1),d2
        lsl.w   #4,d2
.width_ready:
        else
        move.w  BOB_W(a1),d2
        lsl.w   #4,d2
        endc
        add.w   d2,d1                   ; x1
        cmp.w   d5,d1
        ble.s   .nx                     ; x1 <= xs
        move.w  4(a0),d1
        add.w   BOB_OY(a1),d1
        addq.w  #1,d1                   ; y0
        move.w  arc_ys,d0
        add.w   #ARC_H,d0               ; ye
        cmp.w   d0,d1
        bge.s   .nx                     ; y0 >= ye
        add.w   BOB_H(a1),d1            ; y1
        cmp.w   arc_ys,d1
        ble.s   .nx                     ; y1 <= ys
        moveq   #1,d0
        rts
.nx:    addq.l  #6,a0
        bra.s   .l
.no:    moveq   #0,d0
        rts

; ----------------------------------------------------------------------
; arc_build - dane dwoch wariantow sprite'ow 6-7 z klatek BOB par (d4 = fA, d5 = fB)
;   Wejscie : d4.w = fA, d5.w = fB   Wyjscie: arc_fa/arc_fb = klatki, arc_ok = 1 gdy zbudowano, 0 gdy klatki nie nadaja sie
;   Niszczy : d0-d1 (d2-d7/a2-a5 zachowane)
;   Klatki BOB sa przyciete (ox, oy, h, wpx), wiec komorka pary 16 x 16 jest odtwarzana: wiersz komorki r = wiersz klatki r - oy
;   (poza klatka: zera), slowo przesuniete w prawo o ox. Wymagania: szerokosc 1 slowo, nie klatka Sonica, 0 <= ox, ox + wpx <= 16,
;   0 <= oy, oy + h <= 16. Zalozenie (sprawdzone na zasobach aktu $11: 0 wierszy rozbieznych): maska klatki = suma planow 0-3
;   (indeks 0 = przezroczysty w sprite'cie, jak maska BOB-a). Wiersz klatki: 5 planow po slowie (przeplot), maska za danymi.
;   Wariant v: para k bierze klatke fB gdy (k + v) nieparzyste, inaczej fA. Plan 0,1 -> sprite 6 (DATA, DATB), 2,3 -> sprite 7.
;   Koszt   : jednorazowo ok. 40 tys. cykli (2 warianty x 10 par x 16 wierszy).
; ----------------------------------------------------------------------
arc_build:
        movem.l d2-d7/a2-a5,-(sp)
        clr.w   arc_ok
        move.w  d4,arc_fa
        move.w  d5,arc_fb
        movea.l bob_ftab,a0
        move.w  d4,d0
        lsl.w   #4,d0
        lea     0(a0,d0.w),a2           ; naglowek klatki A
        move.w  d5,d0
        lsl.w   #4,d0
        lea     0(a0,d0.w),a3           ; naglowek klatki B
        movea.l a2,a1
        bsr     arc_chk
        bne     .bad
        movea.l a3,a1
        bsr     arc_chk
        bne     .bad
        lea     arc_buf,a4              ; strumien sprite'a 6 wariantu
        moveq   #0,d6                   ; v
.var:   lea     ARC_SPR_SZ(a4),a5       ; strumien sprite'a 7
        clr.l   (a4)+                   ; naglowki wpisze arc_publish
        clr.l   (a5)+
        moveq   #0,d7                   ; k
.pair:  move.w  d6,d0
        add.w   d7,d0
        btst    #0,d0
        beq.s   .sa
        movea.l a3,a1                   ; klatka B
        bra.s   .sb
.sa:    movea.l a2,a1                   ; klatka A
.sb:    move.l  bob_pool,d0
        add.l   BOB_DATA(a1),d0
        movea.l d0,a0                   ; dane klatki
        move.w  BOB_OX(a1),d2           ; przesuniecie w prawo
        move.w  BOB_OY(a1),d3           ; zera u gory
        move.w  BOB_H(a1),d1
        move.w  #16,d0
        sub.w   d3,d0
        sub.w   d1,d0
        move.w  d0,arc_z3               ; zera u dolu
        move.w  d3,d0
        beq.s   .z1e
        subq.w  #1,d0
.z1:    clr.l   (a4)+
        clr.l   (a5)+
        dbf     d0,.z1
.z1e:   move.w  d1,d0
        subq.w  #1,d0
.dr:    move.w  (a0)+,d1                ; plan 0
        move.w  (a0)+,d3                ; plan 1
        move.w  (a0)+,d4                ; plan 2
        move.w  (a0)+,d5                ; plan 3
        addq.l  #2,a0                   ; plan 4 (paleta sprite'ow) pominiety
        lsr.w   d2,d1
        lsr.w   d2,d3
        lsr.w   d2,d4
        lsr.w   d2,d5
        move.w  d1,(a4)+                ; sprite 6: DATA, DATB
        move.w  d3,(a4)+
        move.w  d4,(a5)+                ; sprite 7: DATA, DATB
        move.w  d5,(a5)+
        dbf     d0,.dr
        move.w  arc_z3,d0
        beq.s   .z3e
        subq.w  #1,d0
.z3:    clr.l   (a4)+
        clr.l   (a5)+
        dbf     d0,.z3
.z3e:   addq.w  #1,d7
        cmp.w   #ARC_PAIRS,d7
        blo     .pair
        clr.l   (a4)+                   ; koniec sprite'ow (POS = CTL = 0)
        clr.l   (a5)+
        movea.l a5,a4                   ; nastepny wariant: za sprite'em 7
        addq.w  #1,d6
        cmp.w   #2,d6
        blo     .var
        move.w  #1,arc_ok
        bra.s   .out
.bad:   clr.w   arc_ok
.out:   movem.l (sp)+,d2-d7/a2-a5
        rts

; arc_chk - czy klatka (a1 = naglowek) nadaje sie na komorke sprite'a; Z (beq) = tak. Niszczy: d0-d1
arc_chk:
        cmp.w   #1,BOB_W(a1)
        bne.s   .no
        btst    #0,BOB_FLAGS+1(a1)
        bne.s   .no
        move.w  BOB_OX(a1),d0
        bmi.s   .no
        add.w   BOB_WPX(a1),d0
        cmp.w   #16,d0
        bgt.s   .no                     ; ox + wpx > 16
        move.w  BOB_OY(a1),d0
        bmi.s   .no
        move.w  BOB_H(a1),d1
        beq.s   .no
        add.w   d1,d0
        cmp.w   #16,d0
        bgt.s   .no                     ; oy + h > 16
        moveq   #0,d0                   ; Z = tak
        rts
.no:    moveq   #1,d0                   ; Z = nie
        rts

        section bss,bss
        even
arc_en:         ds.w    1
arc_ok:         ds.w    1
arc_fa:         ds.w    1
arc_fb:         ds.w    1
arc_camx:       ds.w    1
arc_camy:       ds.w    1
arc_xs:         ds.w    1
arc_ys:         ds.w    1
arc_z3:         ds.w    1
arc_i:          ds.w    1
arc_var_tmp:    ds.w    1
arc_pend_on:    ds.w    1
arc_pend_var:   ds.w    1
arc_pend_hdr:   ds.w    4
arc_st_spr:     ds.w    1
arc_st_ov:      ds.w    1
arc_st_pr:      ds.w    1
arc_st_pos:     ds.w    1
arc_st_bad:     ds.w    1
arc_st_nfr:     ds.w    1               ; brak klatek par w tablicy zestawu
arc_st_nfd:     ds.w    1               ; nie znaleziono biegu 10 wpisow luku

        section arcspr_c,bss_c
        even
arc_buf:        ds.b    ARC_BUF_SZ
