; =====================================================================
; hud.s - HUD z sprite'ow sprzetowych attached (WP-P7, plan-platforma.md par. 6.6)
;
; Uklad (wspolrzedne SMS, stale HUD_* z gen/assets.i):
;   kanwa gorna 48x32 (pary 0-2 = sprite'y 0-5), x = 16, linie 77..108 ($4D..$6D):
;       wiersz pierscieni (linie 0-15): ikona (2 glify, x = 20 = przesuniecie 4 px w kanwie) + 2 cyfry (x = 40, 48)
;       wiersz czasu (linie 16-31): minuta (x = 24), dwukropek (32), dziesiatki (40) i jednostki (48) sekund
;   kanwa dolna 32x16 (pary 0-1, drugi sprite w lancuchu danych tych samych kanalow), x = 16, linie 173..188:
;       ikona zyc (3 glify) + cyfra zyc (x = 40)
;   Para attached: sprite parzysty niesie plany 0-1 glifu (DATA, DATB), nieparzysty plany 2-3; kolor = 16 + wartosc,
;   czyli paleta sprite'ow SMS = COLOR16-31 (bez konwersji kolorow).
;   Format glifu (hud.bin, 64 B): 16 wierszy x 4 bajty (plany 0..3), bit 7 = lewy piksel.
;
; API:
;   hud_init      a0 = hud.bin (glify, pamiec dowolna): zapamietuje, buduje przesunieta ikone pierscieni, wymusza rysowanie
;   hud_show      d0.b = 0 ukryj (wskazniki na pusty sprite), <> 0 pokaz
;   hud_set_ptrs  a0 = 16 MOVE wskaznikow sprite'ow listy Coppera: wpisuje sprite'y 0-5 (lub spr_null gdy ukryty)
;   hud_prepare   a0 = rs_hud (5 B, adres dowolny): PETLA GLOWNA; porownanie z kopia, przy zmianie buduje wektor slotow
;   hud_flush     wolane WYLACZNIE Z VBLANK (hak VERTB, po publikacji ramki, PRZED linia 77): rysuje roznice w buforach sprite'ow
;   hud_bufs      tablica 6 adresow buforow sprite'ow (do testow)
;
; DLACZEGO PODZIAL: DMA sprite'ow czyta bufory w kazdej ramce. Rysowanie w dowolnym momencie rozdarloby glif (wiazka w liniach
;   $4D-$6D lub $F9-$108) i pokazaloby HUD o ramke wczesniej niz pole gry. Dlatego petla glowna tylko liczy (hud_prepare,
;   publikuje wektor atomowo), a hud_flush w VBlank (linie 0-76 sa wolne od sprite'ow HUD) rysuje. Limit kosztu: najgorzej
;   wszystkie sloty w jednej ramce ok. 16 tys. cykli przy zapasie ok. 35 tys. (linie 0-76 = 77 x 454 cykli CPU = 35 tys.);
;   w grze zmienia sie 1-3 glify na ramke (ok. 1,5 tys. cykli na glif). Bez limitu glifow na flush.
;
; Sloty: wektor 11 bajtow (id glifu albo HUD_BLANK); hud_cur = to, co narysowano; rysowane tylko zmiany.
; Odpowiednik w oryginale: draw_HUD_sprites 00:2E5A, draw_HUD_rings 00:2EE6, draw_level_timer 00:2F1F.
; =====================================================================

        include "platform.i"
        include "gen/assets.i"
        include "hud.i"

        xdef    hud_init, hud_show, hud_hide, hud_set_ptrs, hud_prepare, hud_flush
        xdef    hud_bufs, hud_cur
        xref    spr_null

        ifne    HUD_LIVES_ICON_N-3
        fail    "hud.s: ikona zyc ma miec 3 glify"
        endc
        ifne    HUD_RING_ICON_X-HUD_CANVAS_X-4
        fail    "hud.s: ikona pierscieni ma lezec 4 px od lewego brzegu kanwy"
        endc

; Naglowki i bufor jednego sprite'a z oboma kanwami (sprite'y 0-3)
HUDSPR2 macro                           ; \1 = numer pary 0/1 (x), \2 = ATTACH (0 parzysty, 1 nieparzysty)
        SPRHDR  SPR_HBASE+HUD_CANVAS_X+16*(\1),SPR_VBASE+HUD_UP_Y,SPR_VBASE+HUD_UP_Y+HUD_UP_H,\2
        ds.b    HUD_UP_H*4
        SPRHDR  SPR_HBASE+HUD_CANVAS_X+16*(\1),SPR_VBASE+HUD_LO_Y,SPR_VBASE+HUD_LO_Y+HUD_LO_H,\2
        ds.b    HUD_LO_H*4
        dc.l    0                       ; koniec danych kanalu (POS = CTL = 0)
        endm
; Tylko kanwa gorna (sprite'y 4-5)
HUDSPR1 macro
        SPRHDR  SPR_HBASE+HUD_CANVAS_X+16*(\1),SPR_VBASE+HUD_UP_Y,SPR_VBASE+HUD_UP_Y+HUD_UP_H,\2
        ds.b    HUD_UP_H*4
        dc.l    0
        endm

; SLOT ox,linia,kanwa,szerokosc_kanwy - wpis tablicy slotow z asercja geometrii (ox wielokrotnosc 8, glif miesci sie w kanwie)
SLOT    macro
        ifne    (\1)&7
        fail    "hud.s: ox slotu nie jest wielokrotnoscia 8"
        endc
        iflt    \1
        fail    "hud.s: ox slotu ujemny"
        endc
        ifgt    (\1)+8-(\4)
        fail    "hud.s: slot wychodzi poza kanwe"
        endc
        dc.w    \1,\2,\3
        endm

        section code,code

; ----------------------------------------------------------------------
; hud_init - zapamietanie glifow, zbudowanie przesunietej ikony pierscieni, wymuszenie rysowania wszystkich slotow
;   Wejscie : a0 = glify (hud.bin, 25 x 64 B)
;   Wyjscie : -
;   Niszczy : nic (zachowuje wszystkie rejestry)
;   Algorytm: ikona pierscieni lezy 4 px od lewego brzegu kanwy, wiec nie wpada w granice bajtow. Dla kazdego wiersza i planu
;             W = (lewy glif << 8 | prawy glif) (16 px); para 0 dostaje W >> 4 (slowo), para 1 dostaje (W & 15) << 4 jako
;             starszy bajt slowa. Wynik (12 B na wiersz) trafia do hud_icon, a hud_ring_icon tylko kopiuje (bez przesuwania
;             przy kazdym rysowaniu). Uklad wiersza hud_icon: +0 para0 parzysty DATA.w, +2 DATB.w, +4 para0 nieparzysty
;             DATA.w, +6 DATB.w, +8 para1 parzysty DATA.b, +9 DATB.b, +10 para1 nieparzysty DATA.b, +11 DATB.b.
;   Koszt   : jednorazowo ok. 4 tys. cykli
; ----------------------------------------------------------------------
hud_init:
        movem.l d0-d2/a0-a2,-(sp)
        move.l  a0,hud_glyphs
        lea     hud_cur,a1
        moveq   #HUD_NSLOTS-1,d1
.i:     move.b  #HUD_UNKNOWN,(a1)+      ; nieznany stan: pierwszy flush narysuje (lub wyczysci) wszystko
        dbf     d1,.i
        lea     hud_last,a1
        moveq   #5-1,d1
.l:     move.b  #$ff,(a1)+              ; nieprawdziwy rs_hud: pierwszy hud_prepare zawsze uzna zmiane
        dbf     d1,.l
        clr.b   hud_dirty
        move.b  #1,hud_visible
        ; --- przesunieta ikona pierscieni ---
        lea     HUD_RING_GLYPH_0*64(a0),a1      ; lewy glif
        lea     HUD_RING_GLYPH_1*64(a0),a0      ; prawy glif
        lea     hud_icon,a2
        moveq   #16-1,d2
.row:   moveq   #0,d0
        move.b  (a1)+,d0                ; plan 0: W = lewy << 8 | prawy
        lsl.w   #8,d0
        move.b  (a0)+,d0
        move.w  d0,d1
        lsr.w   #4,d1
        move.w  d1,(a2)                 ; +0 para 0 parzysty DATA
        lsl.b   #4,d0
        move.b  d0,8(a2)                ; +8 para 1 parzysty DATA (starszy polbajt)
        moveq   #0,d0
        move.b  (a1)+,d0                ; plan 1
        lsl.w   #8,d0
        move.b  (a0)+,d0
        move.w  d0,d1
        lsr.w   #4,d1
        move.w  d1,2(a2)
        lsl.b   #4,d0
        move.b  d0,9(a2)
        moveq   #0,d0
        move.b  (a1)+,d0                ; plan 2
        lsl.w   #8,d0
        move.b  (a0)+,d0
        move.w  d0,d1
        lsr.w   #4,d1
        move.w  d1,4(a2)
        lsl.b   #4,d0
        move.b  d0,10(a2)
        moveq   #0,d0
        move.b  (a1)+,d0                ; plan 3
        lsl.w   #8,d0
        move.b  (a0)+,d0
        move.w  d0,d1
        lsr.w   #4,d1
        move.w  d1,6(a2)
        lsl.b   #4,d0
        move.b  d0,11(a2)
        lea     12(a2),a2
        dbf     d2,.row
        movem.l (sp)+,d0-d2/a0-a2
        rts

; ----------------------------------------------------------------------
; hud_show - widocznosc HUD-u (dziala od nastepnego hud_set_ptrs)
;   Wejscie : d0.b = 0 ukryty, <> 0 widoczny   Niszczy: nic
; ----------------------------------------------------------------------
hud_show:
        tst.b   d0
        sne     hud_visible
        rts

; ----------------------------------------------------------------------
; hud_hide - ukrywa HUD (ekrany wyniku / game over: SMS czysci tablice sprite'ow); skrot hud_show(0).
;   Po zmianie widocznosci wolajacy odswieza wskazniki w listach Coppera (display_sprites_changed).   Niszczy: d0
; ----------------------------------------------------------------------
hud_hide:
        moveq   #0,d0
        bra.s   hud_show

; ----------------------------------------------------------------------
; hud_set_ptrs - wpisuje adresy sprite'ow 0-5 do listy Coppera (wolac dla KAZDEJ listy, DMA przesuwa wskazniki)
;   Wejscie : a0 = poczatek 16 MOVE {SPRxPTH, w}, {SPRxPTL, w}, ...
;   Wyjscie : -
;   Niszczy : d0-d1/a0-a1
;   Koszt   : ok. 6 x 90 = 540 cykli
; ----------------------------------------------------------------------
hud_set_ptrs:
        lea     hud_bufs,a1
        moveq   #HUD_NSPRITES-1,d1
.p:     move.l  (a1)+,d0
        tst.b   hud_visible
        bne.s   .w
        move.l  #spr_null,d0            ; ukryty: pusty sprite
.w:     swap    d0
        move.w  d0,2(a0)                ; SPRxPTH
        swap    d0
        move.w  d0,6(a0)                ; SPRxPTL
        addq.l  #8,a0
        dbf     d1,.p
        rts

; ----------------------------------------------------------------------
; hud_prepare - petla glowna: rs_hud -> wektor slotow (bez dotykania buforow sprite'ow)
;   Wejscie : a0 = rs_hud {flags.b, lives.b, rings_bcd.b, min.b, sec_bcd.b} (bajty, adres dowolny)
;   Wyjscie : d0.w = 0 bez zmian, 1 nowy wektor opublikowany (hud_flush go narysuje)
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a5)
;   Algorytm: porownanie 5 B z kopia hud_last (wczesne wyjscie); przy zmianie wektor docelowy[11] (pierscienie/czas tylko gdy
;             flagi; cyfry BCD > 9 obciete do 9, zycia <= 9, jak 00:2E6C) budowany w hud_tmp, publikowany do hud_new
;             atomowo (przerwania wylaczone na ok. 100 cykli), potem hud_dirty = 1.
;   Koszt   : bez zmian ok. 150 cykli; ze zmiana ok. 600 cykli
; ----------------------------------------------------------------------
hud_prepare:
        lea     hud_last,a1
        move.b  (a0),d0
        cmp.b   (a1),d0
        bne.s   .chg
        move.b  1(a0),d0
        cmp.b   1(a1),d0
        bne.s   .chg
        move.b  2(a0),d0
        cmp.b   2(a1),d0
        bne.s   .chg
        move.b  3(a0),d0
        cmp.b   3(a1),d0
        bne.s   .chg
        move.b  4(a0),d0
        cmp.b   4(a1),d0
        bne.s   .chg
        moveq   #0,d0
        rts
.chg:   movem.l d2/d6-d7/a2,-(sp)
        move.b  (a0),(a1)               ; kopia rs_hud
        move.b  1(a0),1(a1)
        move.b  2(a0),2(a1)
        move.b  3(a0),3(a1)
        move.b  4(a0),4(a1)
        lea     hud_tmp,a2
        moveq   #-1,d7                  ; d7 = HUD_BLANK ($ff)
        ; --- pierscienie: sloty 0, 1 i ikona ---
        move.b  RH_FLAGS(a0),d6         ; d6 = flagi
        move.b  d7,d0
        move.b  d7,d1
        move.b  d7,HUD_SLOT_RINGICON(a2)
        btst    #RHB_RINGS,d6
        beq.s   .norings
        moveq   #0,d0
        move.b  RH_RINGS_BCD(a0),d0
        move.b  d0,d1
        lsr.b   #4,d0                   ; dziesiatki
        andi.b  #15,d1                  ; jednosci
        cmpi.b  #9,d0
        bls.s   .r1
        moveq   #9,d0
.r1:    cmpi.b  #9,d1
        bls.s   .r2
        moveq   #9,d1
.r2:    move.b  #1,HUD_SLOT_RINGICON(a2) ; ikona widoczna
.norings:
        move.b  d0,(a2)
        move.b  d1,1(a2)
        ; --- czas: sloty 2..5 ---
        move.b  d7,2(a2)
        move.b  d7,3(a2)
        move.b  d7,4(a2)
        move.b  d7,5(a2)
        btst    #RHB_TIME,d6
        beq.s   .notime
        moveq   #0,d0
        move.b  RH_MIN(a0),d0
        andi.b  #15,d0
        cmpi.b  #9,d0
        bls.s   .t1
        moveq   #9,d0
.t1:    move.b  d0,2(a2)
        move.b  #HUD_COLON_GLYPH,3(a2)
        moveq   #0,d0
        move.b  RH_SEC_BCD(a0),d0
        move.b  d0,d1
        lsr.b   #4,d0
        andi.b  #15,d1
        cmpi.b  #9,d0
        bls.s   .t2
        moveq   #9,d0
.t2:    cmpi.b  #9,d1
        bls.s   .t3
        moveq   #9,d1
.t3:    move.b  d0,4(a2)
        move.b  d1,5(a2)
.notime:
        ; --- zycia: cyfra (slot 6) i ikona (7-9) ---
        moveq   #0,d0
        move.b  RH_LIVES(a0),d0
        cmpi.b  #HUD_LIVES_MAX,d0
        bls.s   .l1
        moveq   #HUD_LIVES_MAX,d0
.l1:    move.b  d0,6(a2)
        move.b  #HUD_LIVES_GLYPH_0,7(a2)
        move.b  #HUD_LIVES_GLYPH_1,8(a2)
        move.b  #HUD_LIVES_GLYPH_2,9(a2)
        ; --- atomowa publikacja hud_tmp -> hud_new (12 B = 3 x move.l) ---
        lea     hud_new,a1
        move.w  sr,d6
        move.w  #SR_SUPER_NOINT,sr      ; przerwanie VERTB nie zobaczy polowy wektora
        move.l  (a2)+,(a1)+
        move.l  (a2)+,(a1)+
        move.l  (a2)+,(a1)+
        move.b  #1,hud_dirty
        move.w  d6,sr
        moveq   #1,d0
        movem.l (sp)+,d2/d6-d7/a2
        rts

; ----------------------------------------------------------------------
; hud_flush - rysuje roznice miedzy hud_new i hud_cur w buforach sprite'ow
;   TYLKO Z VBLANK (hak IRQH_VERTB, po publikacji ramki, przed linia 77 - gorna kanwa zaczyna sie w linii $4D = 77,
;   dolna w $F9 = 249; cala praca miesci sie w ok. 35 tys. cykli wolnych linii 0-76).
;   Wejscie : -
;   Wyjscie : d0.w = liczba przerysowanych slotow
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a5; wolno wolac z haka VERTB)
;   Koszt   : bez zmian ok. 30 cykli; glif ok. 1,5 tys.; ikona pierscieni ok. 2,1 tys.; najgorzej wszystkie 11 slotow ok. 16 tys.
; ----------------------------------------------------------------------
hud_flush:
        tst.b   hud_dirty
        bne.s   .go
        moveq   #0,d0
        rts
.go:    movem.l d2-d7/a2-a5,-(sp)
        clr.b   hud_dirty               ; publikacja jest atomowa (przerwania wylaczone), wiec nic nie przepadnie
        lea     hud_new,a2
        lea     hud_cur,a3
        moveq   #0,d5                   ; d5 = licznik przerysowanych
        moveq   #0,d4                   ; d4 = numer slotu
.cmp:   move.b  (a2,d4.w),d0
        cmp.b   (a3,d4.w),d0
        beq.s   .same
        move.b  d0,(a3,d4.w)            ; zapamietaj
        addq.w  #1,d5
        cmpi.w  #HUD_SLOT_RINGICON,d4
        beq.s   .ringicon
        bsr     hud_draw_slot           ; d4 = slot, d0.b = glif lub HUD_BLANK
        bra.s   .same
.ringicon:
        bsr     hud_ring_icon           ; d0.b = 1 rysuj, HUD_BLANK czysc
.same:  addq.w  #1,d4
        cmpi.w  #HUD_NSLOTS,d4
        blt.s   .cmp
        move.w  d5,d0
        movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; hud_draw_slot - rysuje glif 8x16 (lub czysci) w slocie 0-9
;   Wejscie : d4.w = numer slotu, d0.b = id glifu albo HUD_BLANK
;   Wyjscie : -
;   Niszczy : d0-d3/d6-d7/a0-a1/a4 (nie rusza d4, d5, a2, a3)
;   Algorytm: pozycja ze slot_tab (ox, linia, dolna kanwa), para = ox >> 4, polowa slowa = (ox >> 3) & 1 (bajt
;             lewy/prawy); 16 linii x 4 plany: bajty planow 0,1 do sprite'a parzystego (DATA, DATB), 2,3 do
;             nieparzystego; krok linii w buforze sprite'a = 4 B.
;   Koszt   : ok. 1,5 tys. cykli (linia: 2 x move.b (a0)+,(a1) 12 + 2 x move.b (a0)+,d(a1) 16 + 2 x addq.l 8 + dbf 10 = 82)
; ----------------------------------------------------------------------
hud_draw_slot:
        move.w  d4,d1
        add.w   d1,d1                   ; slot * 2
        move.w  d1,d2
        add.w   d1,d1
        add.w   d2,d1                   ; slot * 6
        lea     slot_tab(pc),a0
        move.w  (a0,d1.w),d2            ; ox (px w kanwie)
        move.w  2(a0,d1.w),d3           ; linia poczatkowa
        move.w  4(a0,d1.w),d6           ; 0 = gorna kanwa, 1 = dolna
        ; offset w buforze sprite'a: baza kanwy + linia*4 + polowa slowa
        lsl.w   #2,d3
        tst.w   d6
        bne.s   .lo
        addi.w  #HUDB_UP,d3
        bra.s   .off
.lo:    addi.w  #HUDB_LO,d3
.off:   move.w  d2,d6
        lsr.w   #3,d6
        andi.w  #1,d6                   ; polowa slowa: 0 = bajt starszy (lewy), 1 = mlodszy
        add.w   d6,d3
        ; adresy buforow sprite'a parzystego (a1) i nieparzystego (a4) pary
        lsr.w   #4,d2                   ; para
        add.w   d2,d2
        add.w   d2,d2
        add.w   d2,d2                   ; para * 8 = indeks w hud_bufs (2 sprite'y x 4 B)
        lea     hud_bufs,a1
        move.l  (a1,d2.w),a0            ; sprite parzysty
        move.l  4(a1,d2.w),a4           ; sprite nieparzysty
        lea     (a0,d3.w),a1
        lea     (a4,d3.w),a4
        cmpi.b  #HUD_BLANK,d0
        beq.s   .clear
        moveq   #0,d1
        move.b  d0,d1
        lsl.w   #6,d1                   ; id * 64
        movea.l hud_glyphs,a0
        adda.w  d1,a0
        moveq   #16-1,d7
.row:   move.b  (a0)+,(a1)              ; plan 0 -> parzysty DATA
        move.b  (a0)+,2(a1)             ; plan 1 -> parzysty DATB
        move.b  (a0)+,(a4)              ; plan 2 -> nieparzysty DATA
        move.b  (a0)+,2(a4)             ; plan 3 -> nieparzysty DATB
        addq.l  #4,a1
        addq.l  #4,a4
        dbf     d7,.row
        rts
.clear: moveq   #16-1,d7
.crow:  clr.b   (a1)
        clr.b   2(a1)
        clr.b   (a4)
        clr.b   2(a4)
        addq.l  #4,a1
        addq.l  #4,a4
        dbf     d7,.crow
        rts

; ----------------------------------------------------------------------
; hud_ring_icon - ikona pierscieni: kopia gotowego (przesunietego w hud_init) wiersza do 4 sprite'ow lub czyszczenie
;   Wejscie : d0.b = 1 rysuj, HUD_BLANK czysc, d4 = numer slotu (nie ruszany)
;   Wyjscie : -
;   Niszczy : d0/d7/a0-a1 (zachowuje a2-a5: sa wskaznikami petli hud_flush)
;   Algorytm: para 0 (sprite'y 0, 1) dostaje cale slowa DATA/DATB (move.l), para 1 (sprite'y 2, 3) tylko starszy bajt
;             slowa (mlodszy bajt = cyfra pierscieni zostaje).
;   Koszt   : ok. 2,1 tys. cykli (wiersz: 2 x move.l 20 + 2 x move.b 16 + 2 x move.b 12 + 2 x addq.l 8 + dbf 10 = 122)
; ----------------------------------------------------------------------
hud_ring_icon:
        movem.l a2-a5,-(sp)
        lea     hud_bufs,a1
        movea.l (a1),a2                 ; sprite 0 (para 0 parzysty)
        movea.l 4(a1),a3                ; sprite 1 (para 0 nieparzysty)
        movea.l 8(a1),a4                ; sprite 2 (para 1 parzysty)
        movea.l 12(a1),a5               ; sprite 3 (para 1 nieparzysty)
        lea     HUDB_UP(a2),a2
        lea     HUDB_UP(a3),a3
        lea     HUDB_UP(a4),a4
        lea     HUDB_UP(a5),a5
        cmpi.b  #HUD_BLANK,d0
        beq.s   .clr
        lea     hud_icon,a0
        moveq   #16-1,d7
.row:   move.l  (a0)+,(a2)+             ; para 0 parzysty: DATA, DATB (krok sprite'a 4 B = rozmiar move.l)
        move.l  (a0)+,(a3)+             ; para 0 nieparzysty
        move.b  (a0)+,(a4)              ; para 1 parzysty: starszy bajt DATA
        move.b  (a0)+,2(a4)             ; starszy bajt DATB
        move.b  (a0)+,(a5)              ; para 1 nieparzysty
        move.b  (a0)+,2(a5)
        addq.l  #4,a4
        addq.l  #4,a5
        dbf     d7,.row
        movem.l (sp)+,a2-a5
        rts
.clr:   moveq   #16-1,d7
.crow:  clr.w   (a2)
        clr.w   2(a2)
        clr.w   (a3)
        clr.w   2(a3)
        clr.b   (a4)
        clr.b   2(a4)
        clr.b   (a5)
        clr.b   2(a5)
        addq.l  #4,a2
        addq.l  #4,a3
        addq.l  #4,a4
        addq.l  #4,a5
        dbf     d7,.crow
        movem.l (sp)+,a2-a5
        rts

; Tablica slotow 0-9: {ox w kanwie (px), linia poczatkowa, kanwa (0 gora, 1 dol)}, 6 B; makro SLOT sprawdza geometrie
slot_tab:
        SLOT    HUD_RING_DIGITS_X-HUD_CANVAS_X,HUD_RING_DIGITS_Y,0,HUD_UP_PAIRS*16     ; 0 pierscienie dziesiatki
        SLOT    HUD_RING_DIGITS_X-HUD_CANVAS_X+8,HUD_RING_DIGITS_Y,0,HUD_UP_PAIRS*16   ; 1 pierscienie jednosci
        SLOT    HUD_TIME_X-HUD_CANVAS_X,HUD_TIME_Y,0,HUD_UP_PAIRS*16                   ; 2 minuta
        SLOT    HUD_TIME_X-HUD_CANVAS_X+8,HUD_TIME_Y,0,HUD_UP_PAIRS*16                 ; 3 dwukropek
        SLOT    HUD_TIME_X-HUD_CANVAS_X+16,HUD_TIME_Y,0,HUD_UP_PAIRS*16                ; 4 sekundy dziesiatki
        SLOT    HUD_TIME_X-HUD_CANVAS_X+24,HUD_TIME_Y,0,HUD_UP_PAIRS*16                ; 5 sekundy jednosci
        SLOT    HUD_LIVES_X+8*HUD_LIVES_ICON_N-HUD_CANVAS_X,0,1,HUD_LO_PAIRS*16        ; 6 cyfra zyc
        SLOT    HUD_LIVES_X-HUD_CANVAS_X,0,1,HUD_LO_PAIRS*16                           ; 7 ikona zyc, kolumna 0
        SLOT    HUD_LIVES_X-HUD_CANVAS_X+8,0,1,HUD_LO_PAIRS*16                         ; 8 kolumna 1
        SLOT    HUD_LIVES_X-HUD_CANVAS_X+16,0,1,HUD_LO_PAIRS*16                        ; 9 kolumna 2

        section data,data
        even
; Adresy buforow sprite'ow 0-5 (relokowane przez loader)
hud_bufs:
        dc.l    hud_s0,hud_s1,hud_s2,hud_s3,hud_s4,hud_s5

        section bss,bss
        even
hud_glyphs:     ds.l    1               ; adres hud.bin
hud_cur:        ds.b    12              ; narysowany stan slotow (11 + 1 wyrownanie)
hud_new:        ds.b    12              ; stan docelowy opublikowany przez hud_prepare
hud_tmp:        ds.b    12              ; robocze budowanie wektora
hud_last:       ds.b    6               ; kopia ostatniego rs_hud (5 B)
hud_visible:    ds.b    1
hud_dirty:      ds.b    1               ; 1 = hud_new ma nowe dane do narysowania
hud_icon:       ds.b    16*12           ; przesunieta ikona pierscieni (patrz hud_init)

        section data_c,data_c
        even
hud_s0: HUDSPR2 0,0
hud_s1: HUDSPR2 0,1
hud_s2: HUDSPR2 1,0
hud_s3: HUDSPR2 1,1
hud_s4: HUDSPR1 2,0
hud_s5: HUDSPR1 2,1
