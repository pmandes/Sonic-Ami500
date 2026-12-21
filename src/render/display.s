; display.s - obraz: listy Coppera, okno, publikacja ramki, paleta (WP-P3), plan-platforma.md par. 4 i 7.4
;
; Dwie listy Coppera (A i B), kazda sparowana z buforem przewijanym (scroll_a / scroll_b). Jedna lista jest
; WYSWIETLANA (front), druga BUDOWANA przez CPU (back). Publikacja (hak VERTB = display_vblank): jesli ramka
; gotowa (disp_ready), COP1LC = lista back + strobe COPJMP1, zamiana rol; jesli nie gotowa a trwa render
; (disp_rendering) - licznik spoznionych ramek disp_late++. Paleta (32 slowa Amigi) zapisywana w tym samym haku,
; gdy ustawiono pal_dirty (bez rozdarcia: linie 0-1 ramki).
;
; Struktura listy (offsety LIST_* w render.i): 16 MOVE sprite'ow (pusty sprite), BPLCON0/1/2, BPL1MOD/BPL2MOD,
; DIWSTRT/DIWSTOP/DDFSTRT/DDFSTOP, 10 MOVE wskaznikow planow (gora okna), ogon zmienny (E5: podzial palety wody):
;   bez podzialu     : koniec
;   podzial < $100   : WAIT(linia,0), 10 MOVE planow (wiersz 0 torusa), koniec
;   podzial >= $100  : WAIT($FF,$DE) [wyzerowanie licznika V], WAIT(linia-256,0), 10 MOVE, koniec
; Woda (disp_water_line = wl 1..191, ustawia frame.s przed scroll_render_frame; -1 = brak): ogon zaczyna sie blokiem MOVE-ow palety
; NAD woda (tylko kolory rozniace sie od palety wodnej; Copper przywraca je co ramke, bo blok wody zostawia kolory wodne), potem
; zdarzenia w kolejnosci czasu: [torus] i [woda]. Zdarzenie wody = WAIT(DIW_V0 + wl - 1, hp) + MOVE COLORxx z wat_shadow dla n
; rozniacych sie kolorow (COLOR01..31, na koncu COLOR00). MOVE Coppera = 4 CCK (nie 2!), wiec 32 kolory to 128 CCK > ramka
; (prawa ramka + lewa = ok. 103 CCK): zapis tylko roznic (LAB: 22-25 kolorow) i start w prawej ramce poprzedniej linii (okno konczy
; sie ok. CCK 208) z hp liczonym tak, by koniec wypadl ok. CCK 66 linii wl (przed DDFSTRT $40 i lewa krawedzia okna CCK 84):
; zmiana palety jest ostra dla n <= 21; dla wiekszych n ostatnie zapisy (kolor 0 na koncu) wpadaja do CCK 71-83 (lewa ramka).
; Gdy linia torusa == DIW_V0 + wl (kolizja): 10 MOVE planow idzie w ramce poprzedniej linii (po koncu pobierania DMA CCK 200,
; przed MOVE-ami koloru) - jedno zdarzenie, hp liczone z 10 + n MOVE-ow (seam widoczny w lewej czesci linii wl przy n > 12).
; Bloki sa kopiowane do listy tylko, gdy zmienila sie tabela roznic (dp_dver: zmiana palety gry albo wody) albo offset bloku
; w liscie (znaczniki ls_stamps, rekord na liste) - w stanie ustalonym lista wody kosztuje ok. 200 cykli ponad liste bez wody.
;
; API (a6 = CUSTOM, o ile nie podano inaczej):
;   display_init                      listy, role front/back, haki IRQ (VERTB -> display_vblank, BLIT -> blitq_irq)
;   display_build_list a0 = lista, a1 = BUF bufora, d0.w = camX, d1.w = camY   (niszczy d0-d1/a0-a1)
;   display_vblank                    hak IRQH_VERTB (a6 = CUSTOM; niszczy d0-d1/a0-a1)
;   display_set_palette a0 = 32 slowa $0RGB (niszczy d0/a0/a1)
;   display_set_planes  d0.w = liczba planow 0-5 w BPLCON0 (od nastepnej budowy listy tylnej)
;   display_set_sprites a0 = procedura wskaznikow sprite'ow (HUD: hud_set_ptrs) albo 0; display_sprites_changed (po hud_show)
; Zmienne (xdef): disp_ready, disp_rendering (ustawia petla ramki), disp_late (ULONG), disp_shown (ULONG),
;   disp_back_list, disp_back_sb, disp_front_list, disp_front_sb (ULONG wskazniki).

        include "render.i"

        xref    scroll_a, scroll_b, cells_rmod13, cells_row_off
        xref    platform_sprites_copper, irq_set_hook, blitq_irq
        xdef    display_init, display_build_list, display_vblank, display_set_palette
        xdef    display_set_sprites, display_sprites_changed, display_set_planes, disp_bplcon0
        xdef    disp_ready, disp_rendering, disp_late, disp_shown, display_game_palette, display_set_conv, disp_water_line
        xdef    disp_back_list, disp_back_sb, disp_front_list, disp_front_sb
        ifd     DEBUG
        xdef    tt_arm, tt_play, tt_rep         ; liczniki calego przebiegu (frame.s: tt_dump)
        endc
        xdef    display_set_spr_hooks

LS_TVER         equ 0                   ; rekord znacznikow listy: wersja bloku palety nad woda (0 = niewazny)
LS_TOFF         equ 2                   ; (stale = LIST_TAIL, trzymane dla symetrii)
LS_WVER         equ 4                   ; wersja bloku palety wody
LS_WOFF         equ 6                   ; offset bloku wody w liscie
LS_FLAG         equ 8                   ; 1 = lista ma podzial wody
LS_SIZE         equ 10

        section code,code

; ----------------------------------------------------------------------
; display_init - szablony obu list, role front/back, instalacja hakow IRQ
;   Wejscie : -   Wyjscie: -   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
display_init:
        lea     list_a,a0
        bsr     dl_template
        lea     list_a,a0
        bsr     platform_sprites_copper ; wszystkie 8 sprite'ow na pusty sprite (szablon: SPRxPT = 0 czytaloby od $000000);
        lea     list_b,a0               ; hud_set_ptrs nadpisuje potem tylko 0-5, wiec 6 i 7 zostaja puste
        bsr     dl_template
        lea     list_b,a0
        bsr     platform_sprites_copper
        move.l  #list_a,disp_front_list
        move.l  #list_b,disp_back_list
        move.l  #scroll_a,disp_front_sb
        move.l  #scroll_b,disp_back_sb
        move.l  #dl_sprites_null,disp_spr_proc
        move.w  #DISP_BPLCON0,disp_bplcon0
        move.w  #$0101,disp_spr_dirty   ; obie listy dostana wskazniki sprite'ow przy pierwszej budowie
        moveq   #0,d0
        move.w  d0,disp_ready
        move.w  d0,disp_rendering
        move.w  d0,pal_dirty
        move.l  d0,disp_late
        move.l  d0,disp_shown
        move.w  d0,gp_valid
        move.w  d0,gw_valid
        move.w  d0,disp_wshown
        lea     ls_stamps,a0
        moveq   #LS_SIZE-1,d1           ; znaczniki obu list (2 x 10 B = 20 B = 10 slow) = 0 (niewazne)
        moveq   #0,d0
.zs:    move.w  d0,(a0)+
        dbf     d1,.zs
        move.w  #1,disp_pver
        move.w  #1,dp_dirty
        clr.w   dp_n
        move.w  #1,dp_dver
        move.w  #1,disp_wver
        move.w  #-1,disp_water_line
        moveq   #IRQH_VERTB,d0
        lea     display_vblank,a0
        bsr     irq_set_hook
        moveq   #IRQH_BLIT,d0
        lea     blitq_irq,a0
        bsr     irq_set_hook
        rts

; ----------------------------------------------------------------------
; dl_template - wypelnia stala czesc listy Coppera (wskazniki planow = 0, ogon = koniec)
;   Wejscie : a0 = lista (Chip, LIST_SIZE B)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
dl_template:
        movea.l a0,a1                   ; a1 = poczatek listy
        move.w  #SPR0PTH,d0
        moveq   #16-1,d1
.spr:   move.w  d0,(a0)+                ; rejestr SPRxPTH/L
        move.w  #0,(a0)+                ; wartosc wpisze platform_sprites_copper
        addq.w  #2,d0
        dbf     d1,.spr
        movea.l a0,a1                   ; a1 = LIST_BPLCON0 (a0 tez)
        lea     dl_static(pc),a0
        moveq   #9-1,d1
.st:    move.l  (a0)+,(a1)+             ; 9 MOVE: BPLCON0..DDFSTOP
        dbf     d1,.st
        move.w  #BPL1PTH,d0
        moveq   #10-1,d1
.pl:    move.w  d0,(a1)+
        move.w  #0,(a1)+
        addq.w  #2,d0
        dbf     d1,.pl
        move.l  #$fffffffe,(a1)+        ; ogon: koniec listy (display_build_list przepisze)
        rts
        ; (a0 listy zostal przesuniety - sprite'y wypelnia druga czesc)

; ----------------------------------------------------------------------
; display_build_list - buduje zmienna czesc listy Coppera dla kamery
;   Wejscie : a0 = lista, a1 = BUF bufora (SB_BASE), d0.w = camX, d1.w = camY
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
;   Algorytm: f = camX & 15, C0 = camX >> 4. f > 0: k = C0, s = 16 - f; f = 0: k = C0 - 1 (pierwsze slowo ukryte), s = 0.
;   BPLCON1 = s | s<<4. Wskaznik planu p wiersza row0 = BUF + 2k + row0*180 + 36p, row0 = (R0 mod 13)*16 + (camY & 15).
;   Czesc dolna (po podziale) zaczyna od wiersza 0 torusa: BUF + 2k + 36p. Wskazniki sprite'ow odnawiane tu
;   (platform_sprites_copper), bo DMA sprite'ow przesuwa je w kazdej ramce.
;   Koszt: ok. 900 cykli.
; ----------------------------------------------------------------------
display_build_list:
        movem.l d2-d7/a2-a5,-(sp)
        movea.l a0,a2                   ; lista
        bsr     dl_sprites              ; wskazniki sprite'ow tylko gdy zmienione (disp_spr_dirty), patrz dl_sprites
        move.w  d0,d2
        and.w   #15,d2                  ; f
        move.w  d0,d3
        lsr.w   #4,d3                   ; C0
        tst.w   d2
        bne.s   .fnz
        moveq   #0,d4                   ; s = 0
        subq.w  #1,d3                   ; k = C0 - 1
        bra.s   .sk
.fnz:   moveq   #16,d4
        sub.w   d2,d4                   ; s = 16 - f
.sk:    move.w  d4,d5
        lsl.w   #4,d5
        or.w    d4,d5
        move.w  d5,LIST_BPLCON1+2(a2)   ; BPLCON1 = s | s<<4
        move.w  disp_bplcon0,LIST_BPLCON0+2(a2) ; BPLCON0 (liczba planow gry; zmiana tylko przez display_set_planes)
        ext.l   d3
        add.l   d3,d3                   ; 2k (ze znakiem)
        adda.l  d3,a1                   ; a1 = BUF + 2k (kolumna zero wiersza zero)
        ; --- przesuniecie wiersza row0 ---
        moveq   #0,d4
        move.w  d1,d4
        lsr.w   #4,d4                   ; R0
        lea     cells_rmod13,a0
        moveq   #0,d5
        move.b  0(a0,d4.w),d5           ; R0 mod 13
        move.w  d5,d3
        lsl.w   #4,d3                   ; * 16
        and.w   #15,d1                  ; fy
        add.w   d1,d3                   ; d3 = row0 (0..207)
        lsl.w   #2,d5
        lea     cells_row_off,a0
        move.l  0(a0,d5.w),d5           ; (R0 mod 13) * 2880
        add.w   d1,d1
        lea     row180_tab(pc),a0
        moveq   #0,d4
        move.w  0(a0,d1.w),d4           ; fy * 180
        add.l   d4,d5                   ; offset wiersza row0
        ; --- wskazniki planow, czesc gorna ---
        move.l  a1,d4
        add.l   d5,d4
        lea     LIST_PLANES+2(a2),a0
        moveq   #SCR_PLANES-1,d5
.p1:    swap    d4
        move.w  d4,(a0)                 ; BPLxPTH
        swap    d4
        move.w  d4,4(a0)                ; BPLxPTL
        addq.l  #8,a0
        add.l   #SCR_PLANE_STEP,d4
        dbf     d5,.p1
        ; --- ogon: podzial torusa (d5 = linia abs, -1 = brak) i woda (d7 = wl, <= 0 = brak) ---
        move.w  #SCR_TORUS_H,d4
        sub.w   d3,d4                   ; wiersze czesci gornej = 208 - row0
        moveq   #-1,d5
        cmp.w   #SCR_VIS_H,d4
        bhs.s   .noT                    ; caly obraz w czesci gornej
        add.w   #DIW_V0,d4              ; linia podzialu
        move.w  d4,d5
.noT:   lea     LIST_TAIL(a2),a0
        moveq   #0,d6                   ; d6 = 1: WAIT $FFDF juz wyemitowany (linie >= 256)
        move.w  disp_water_line,d7
        lea     ls_stamps,a4
        cmpa.l  #list_a,a2
        beq.s   .ra
        lea     LS_SIZE(a4),a4          ; rekord znacznikow tej listy
.ra:    tst.w   d7
        bgt.s   .water
        ; --- bez wody: znaczniki niewazne (obszar bloku moze zostac nadpisany), tylko ewentualny podzial torusa ---
        clr.l   (a4)
        clr.l   4(a4)
        clr.w   8(a4)
        tst.w   d5
        bmi.s   .end
        bsr     dl_emit_t
        bra.s   .end
.water: move.w  #1,LS_FLAG(a4)
        movea.l a4,a5                   ; blok palety NAD woda na poczatku ogona (Copper przywraca ja co ramke)
        bsr     dl_ctop
        move.w  d7,d4
        add.w   #DIW_V0-1,d4            ; d4 = linia startu zmiany palety (ostatnia linia nad woda)
        tst.w   d5
        bmi.s   .wonly
        cmp.w   d4,d5
        bls.s   .tfirst                 ; linia torusa <= linia startu: torus, potem woda
        addq.w  #1,d4
        cmp.w   d4,d5
        beq.s   .merge                  ; linia torusa == pierwsza linia wody: kolizja
        subq.w  #1,d4
        bsr     dl_emit_w               ; woda, potem torus
        bsr     dl_emit_t
        bra.s   .end
.tfirst: bsr    dl_emit_t
.wonly: bsr     dl_emit_w
        bra.s   .end
.merge: subq.w  #1,d4                   ; WAIT(start, hp), 10 MOVE planow (wiersz 0 torusa), MOVE-y kolorow
        move.w  dp_n,d2
        addi.w  #10,d2                  ; 10 MOVE planow + n kolorow, po 4 CCK
        add.w   d2,d2
        add.w   d2,d2
        move.w  #293,d1
        sub.w   d2,d1
        move.w  d1,d2
        move.w  d4,d0
        bsr     dl_hp_wait
        bsr     dl_planes
        bsr     dl_water
.end:   move.l  #$fffffffe,(a0)+
        movem.l (sp)+,d2-d7/a2-a5
        rts

; dl_wait - WAIT (linia, hp) z obsluga linii >= 256 (pierwszy raz WAIT $FFDF zeruje licznik V Coppera)
;   Wejscie : d0.w = linia bezwzgledna, d1.w = hp (parzyste), a0 = kursor, d6 = flaga FFDF   Wyjscie: a0, d6   Niszczy: d0
dl_wait:
        cmp.w   #$100,d0
        blo.s   .lt
        tst.w   d6
        bne.s   .nw
        move.l  #$ffdffffe,(a0)+        ; WAIT linia $FF, H $DE: licznik V Coppera przechodzi na 0
        moveq   #1,d6
.nw:    sub.w   #$100,d0
.lt:    lsl.w   #8,d0                   ; mlodszy bajt linii -> bity 15-8
        or.w    d1,d0
        or.w    #1,d0                   ; bit 0 = 1: instrukcja WAIT
        move.w  d0,(a0)+
        move.w  #$fffe,(a0)+            ; maska: porownanie wszystkich bitow
        rts

; dl_planes - 10 MOVE wskaznikow planow na wiersz 0 torusa (a1 = BUF + 2k)   Wejscie: a0 = kursor, a1 = baza   Niszczy: d0-d2
dl_planes:
        move.l  a1,d0
        move.w  #BPL1PTH,d1
        moveq   #SCR_PLANES-1,d2
.p:     move.w  d1,(a0)+
        swap    d0
        move.w  d0,(a0)+                ; BPLxPTH
        swap    d0
        addq.w  #2,d1
        move.w  d1,(a0)+
        move.w  d0,(a0)+                ; BPLxPTL
        addq.w  #2,d1
        add.l   #SCR_PLANE_STEP,d0
        dbf     d2,.p
        rts

; dl_emit_t - zdarzenie podzialu torusa: WAIT(d5, 0) + 10 MOVE planow   Wejscie: d5 = linia, a0, a1, d6   Niszczy: d0-d2
dl_emit_t:
        move.w  d5,d0
        moveq   #0,d1
        bsr     dl_wait
        bra     dl_planes

; dl_emit_w - zdarzenie wody: WAIT(d4, hp) + MOVE-y kolorow wody   Wejscie: d4 = linia startu, a0, a4 (rekord), d6
;   Niszczy: d0-d2/a1/a3/a5
; dl_water - jw. bez WAIT-a (po 10 MOVE planow w przypadku kolizji)   hp w d1 liczone z liczby zmienianych kolorow
; Czas: MOVE = 4 CCK (2 slowa po 2 CCK, tylko parzyste sloty). n zmienionych kolorow = 4n CCK. Koniec zapisu ma wypasc ok. CCK 66
; linii wl (przed DDFSTRT $40 + zapas na DMA i przed lewa krawedzia okna CCK 84), start = 227 + 66 - 4n w poprzedniej linii, ale nie
; wczesniej niz CCK 210 (prawa krawedz okna = CCK 208) i nie pozniej niz 224: dla n <= 21 szew nie istnieje, dla n = 22..25 ostatnie
; zapisy (kolor 0 na koncu) wypadaja do CCK 71-83 linii wl (lewa ramka, niewidoczne). Wartosc hp = max(210, min(224, 293 - 4n)).
dl_emit_w:
        move.w  dp_n,d1
        add.w   d1,d1
        add.w   d1,d1                   ; 4n
        move.w  #293,d2
        sub.w   d1,d2
        move.w  d4,d0
        bsr     dl_hp_wait
        cmpi.w  #255,d4                 ; start w linii 255: MOVE-y koncza sie zawsze za H $DE (hp + 4n >= 224), wiec licznik V Coppera
        bne.s   dl_water                ; juz sie przewinal - kolejny WAIT $FFDF (podzial torusa nizej) czekalby do nastepnej ramki
        moveq   #1,d6
dl_water:
        lea     LS_WVER(a4),a5
        lea     wat_shadow,a3
        bra     dl_cblock

; dl_hp_wait - WAIT(d0, hp) z hp = max(210, min(224, d2)) & ~1   Wejscie: d0 = linia, d2 = zadane hp, a0, d6   Niszczy: d0-d2
dl_hp_wait:
        cmp.w   #224,d2
        ble.s   .hi
        move.w  #224,d2
.hi:    cmp.w   #210,d2
        bge.s   .lo
        move.w  #210,d2
.lo:    andi.w  #$fe,d2
        move.w  d2,d1
        bra     dl_wait

; dl_cblock - MOVE-y COLORxx tylko dla kolorow rozniacych sie miedzy paleta nad woda a pod woda (tabela dp_idx, n = dp_n; kolor 0 na koncu)
;   Wejscie : a0 = kursor, a2 = lista, a3 = cien zrodlowy (pal_shadow: przywrocenie nad woda, wat_shadow: woda), a5 = znacznik (ver.w, off.w)
;   Wyjscie : a0 += 4n   Niszczy: d0-d2
;   Algorytm: kopiowanie tylko gdy wersja (dp_dver) albo offset bloku w liscie inne niz zapisane (inaczej przesuniecie kursora).
;   Koszt   : bez zmian ok. 70 cykli; z kopiowaniem n x ok. 70 (n <= 31) = do ok. 2,2 tys. (tylko po zmianie palety)
dl_cblock:
        move.w  dp_n,d2
        beq.s   .none
        move.w  dp_dver,d0
        move.l  a0,d1
        sub.l   a2,d1                   ; offset bloku w liscie
        cmp.w   (a5),d0
        bne.s   .wr
        cmp.w   2(a5),d1
        beq.s   .skip
.wr:    move.w  d0,(a5)
        move.w  d1,2(a5)
        move.l  a1,-(sp)
        lea     dp_idx,a1
        subq.w  #1,d2
.l:     moveq   #0,d1
        move.b  (a1)+,d1
        add.w   d1,d1                   ; 2 * numer koloru
        move.w  d1,d0
        add.w   #COLOR00,d0
        move.w  d0,(a0)+                ; rejestr COLORxx
        move.w  0(a3,d1.w),(a0)+        ; wartosc z cienia
        dbf     d2,.l
        movea.l (sp)+,a1
        rts
.skip:  add.w   d2,d2
        add.w   d2,d2
        adda.w  d2,a0                   ; 4n
.none:  rts

; dl_ctop - na poczatku ogona: MOVE-y WSZYSTKICH 32 kolorow palety nad woda (COLOR01..31, COLOR00 na koncu) z pal_shadow
;   Gwarantuje, ze kazda ramka z woda startuje z paleta nad woda niezaleznie od stanu rejestrow po poprzedniej ramce
;   (blok wody zmienia tylko kolory rozniace sie, wiec stan "co zostalo" zalezalby od poprzedniej listy).
;   Wejscie : a0 = kursor, a2 = lista, a4 = rekord znacznikow (LS_TVER, LS_TOFF)   Wyjscie: a0 += 128   Niszczy: d0-d1/a3/a5
;   Kopiowanie tylko gdy zmienila sie wersja disp_pver albo offset; koszt bez zmian ok. 60 cykli, z kopiowaniem ok. 900.
dl_ctop:
        movea.l a4,a5
        lea     pal_shadow,a3
        move.w  disp_pver,d0
        move.l  a0,d1
        sub.l   a2,d1
        cmp.w   (a5),d0
        bne.s   .wr
        cmp.w   2(a5),d1
        beq.s   .skip
.wr:    move.w  d0,(a5)
        move.w  d1,2(a5)
        addq.l  #2,a3                   ; od koloru 1
        move.w  #COLOR00+2,d1
        moveq   #31-1,d0
.l:     move.w  d1,(a0)+
        move.w  (a3)+,(a0)+
        addq.w  #2,d1
        dbf     d0,.l
        move.w  #COLOR00,(a0)+          ; a3 stoi za kolorem 31: kolor 0 = -64(a3)
        move.w  -64(a3),(a0)+
        rts
.skip:  lea     128(a0),a0
        rts

; dp_diff - tabela kolorow rozniacych sie miedzy pal_shadow a wat_shadow (kolejnosc 1..31, potem 0), dp_n, nowa wersja dp_dver
;   Niszczy: d0-d1 (d2-d3 zachowane), a0-a2   Koszt: ok. 1,2 tys. cykli (tylko po zmianie palety, gdy jest podzial wody)
dp_diff:
        movem.l d2-d3,-(sp)
        lea     dp_idx,a2
        lea     pal_shadow,a0
        lea     wat_shadow,a1
        moveq   #0,d2
        moveq   #1,d0
.l:     move.w  d0,d1
        add.w   d1,d1
        move.w  0(a0,d1.w),d3
        cmp.w   0(a1,d1.w),d3
        beq.s   .same
        move.b  d0,(a2)+
        addq.w  #1,d2
.same:  addq.w  #1,d0
        cmp.w   #32,d0
        blo.s   .l
        move.w  (a0),d3                 ; kolor 0 na koncu (ramka zmienia sie razem z obrazem)
        cmp.w   (a1),d3
        beq.s   .z
        clr.b   (a2)+
        addq.w  #1,d2
.z:     move.w  d2,dp_n
        addq.w  #1,dp_dver
        bne.s   .ok
        addq.w  #1,dp_dver
.ok:    clr.w   dp_dirty
        movem.l (sp)+,d2-d3
        rts

;
; dl_sprites - wskazniki sprite'ow listy a2 (zachowuje d0-d1, a1, a2)
;   Wskazniki sprite'ow siedza w liscie Coppera i sa niezmienne, dopoki ich nie zmieni HUD (DMA sprite'ow przesuwa wewnetrzny
;   wskaznik Agnusa, a nie wartosc w liscie - Copper wpisuje te same wartosci co ramke). Dlatego wpisujemy je tylko raz
;   na liste po zmianie: disp_spr_dirty[0/1] (lista A/B) ustawia display_sprites_changed. Proc. wpisujaca = disp_spr_proc
;   (domyslnie dl_sprites_null = pusty sprite; HUD: display_set_sprites(hud_set_ptrs)).
;   Koszt: 40 cykli gdy bez zmiany (+ koszt procedury gdy zmiana: hud_set_ptrs ok. 540).
dl_sprites:
        lea     disp_spr_dirty,a0
        cmpa.l  #list_a,a2
        beq.s   .a
        addq.l  #1,a0                   ; lista B
.a:     tst.b   (a0)
        beq.s   .none
        move.b  #0,(a0)
        movem.l d0-d2/a1,-(sp)
        movea.l a2,a0
        movea.l disp_spr_proc,a1
        jsr     (a1)                    ; wejscie: a0 = 16 MOVE listy; wolno niszczyc d0-d2/a0-a1
        movem.l (sp)+,d0-d2/a1
.none:  tst.l   disp_spr_extra
        beq.s   .rts
        movem.l d0-d2/a1,-(sp)
        movea.l a2,a0
        movea.l disp_spr_extra,a1
        jsr     (a1)                    ; K3 (E9-W): dodatkowa procedura (arcspr: sprite'y 6-7 luku SKY3), a0 = lista; wolno niszczyc d0-d2/a0-a1
        movem.l (sp)+,d0-d2/a1
.rts:   rts

; display_set_spr_hooks - instaluje haki sprite'ow dodatkowych (arcspr.s; K3 E9-W)
;   Wejscie : a0 = procedura wolana przy KAZDEJ budowie listy (po wskaznikach sprite'ow; a0 = lista Coppera) albo 0,
;             a1 = procedura wolana w VERTB po publikacji listy (display_vblank; niszczy d0-d1/a0-a1) albo 0
;   Wyjscie : -   Niszczy: nic
display_set_spr_hooks:
        move.l  a0,disp_spr_extra
        move.l  a1,disp_pub_hook
        rts

; dl_sprites_null - domyslna procedura wskaznikow: wszystkie 8 sprite'ow na pusty sprite   (a0 = 16 MOVE; niszczy d0-d1/a0)
dl_sprites_null:
        bra     platform_sprites_copper

; ----------------------------------------------------------------------
; display_set_sprites - ustawia procedure wpisujaca wskazniki sprite'ow do list Coppera (HUD: hud_set_ptrs)
;   Wejscie : a0 = procedura (a0 = 16 MOVE listy; wolno niszczyc d0-d2/a0-a1) albo 0 = domyslna (pusty sprite)
;   Wyjscie : -   Niszczy: d0/a0. Oznacza obie listy do odnowienia (display_sprites_changed).
; display_sprites_changed - HUD wola po zmianie wskaznikow (hud_show, zamiana buforow): obie listy dostana je przy najblizszej budowie.
;   Niszczy: nic. Koszt: ok. 20 cykli. (Wybrane zamiast pisania SPRxPT w VERTB: zero kosztu w ISR, wskazniki zyja w liscie.)
; ----------------------------------------------------------------------
display_set_sprites:
        move.l  a0,d0
        bne.s   .set
        move.l  #dl_sprites_null,d0
.set:   move.l  d0,disp_spr_proc
display_sprites_changed:
        move.w  #$0101,disp_spr_dirty
        rts

; ----------------------------------------------------------------------
; display_vblank - hak VERTB: publikacja ramki, licznik spoznien, paleta
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Algorytm: disp_ready: COP1LC = lista back, strobe COPJMP1 (Copper rusza od poczatku nowej listy w linii 0-2,
;   przed pierwsza linia sprite'ow i obrazu), zamiana rol list i buforow, disp_ready = 0. Inaczej, jesli trwa
;   render, disp_late++. Potem, gdy pal_dirty, 32 zapisy COLORxx.
; ----------------------------------------------------------------------
display_vblank:
        tst.w   disp_ready
        beq     .nopub
        move.l  disp_back_list,COP1LCH(a6)
        move.w  d0,COPJMP1(a6)          ; strobe: restart Coppera od nowej listy
        move.l  disp_back_list,d0
        move.l  disp_front_list,disp_back_list
        move.l  d0,disp_front_list
        move.l  disp_back_sb,d0
        move.l  disp_front_sb,disp_back_sb
        move.l  d0,disp_front_sb
        move.w  #0,disp_ready
        ifd     DEBUG
        tst.b   tt_arm
        beq.s   .na
        move.b  #1,tt_play              ; opublikowana ramka rozgrywki: od teraz VBlank bez publikacji = obraz stoi
.na:
        endc
        addq.l  #1,disp_shown
        tst.l   disp_pub_hook
        beq.s   .nohook
        movea.l disp_pub_hook,a0
        jsr     (a0)                    ; K3 (E9-W): naglowki sprite'ow dodatkowych razem z lista (arcspr_publish; niszczy d0-d1/a0-a1)
.nohook:
        ; E5: lista z woda zostawia po sobie kolory wodne - po przejsciu na liste bez wody CPU musi zapisac palete ponownie
        lea     ls_stamps+LS_FLAG,a0
        cmpi.l  #list_a,disp_front_list ; (po zamianie: front = wlasnie opublikowana)
        beq.s   .fa
        lea     LS_SIZE(a0),a0
.fa:    move.w  (a0),d0                 ; 1 = opublikowana lista ma podzial wody
        move.w  disp_wshown,d1
        move.w  d0,disp_wshown
        tst.w   d1
        beq.s   .pal                    ; poprzednia bez wody: kolory nietkniete
        tst.w   d0
        bne.s   .pal                    ; nowa tez z woda: blok palety w liscie
        move.w  #1,pal_dirty            ; woda -> bez wody: odnow paleta z cienia w tym VBlanku
        bra.s   .pal
.nopub:
        ifd     DEBUG
        tst.b   tt_play
        beq.s   .np
        addq.l  #1,tt_rep               ; VBlank bez nowej ramki w trakcie rozgrywki (licznik calego przebiegu)
.np:
        endc
        tst.w   disp_rendering
        beq.s   .pal
        addq.l  #1,disp_late            ; render nie skonczony na VBlank
.pal:   tst.w   pal_dirty
        beq.s   .done
        move.w  #0,pal_dirty            ; (display_set_palette ustawia znacznik dopiero po skopiowaniu cienia)
        lea     pal_shadow,a0
        lea     COLOR00(a6),a1
        moveq   #32-1,d0
.pc:    move.w  (a0)+,(a1)+
        dbf     d0,.pc
.done:  rts

; ----------------------------------------------------------------------
; display_set_palette - ustawia palete (zapis rejestrow w najblizszym VBlanku)
;   Wejscie : a0 = 32 slowa $0RGB (COLOR00-15 tlo, 16-31 sprite'y)   Niszczy: d0/a0/a1
;   Wyscig: znacznik pal_dirty kasowany PRZED kopiowaniem cienia i ustawiany PO nim, wiec VERTB w trakcie kopiowania
;   nie zapisze pol starej, pol nowej palety (najwyzej zapisze nowa paleta w nastepnej ramce).
; ----------------------------------------------------------------------
display_set_palette:
        move.w  #0,gp_valid             ; paleta spoza gry: pamiec ostatniej konwersji gry (display_game_palette) niewazna
dsp_set:
        move.w  #1,dp_dirty             ; tabela roznic palet (dp_diff) do przeliczenia
        move.w  #0,pal_dirty
        lea     pal_shadow,a1
        moveq   #32-1,d0
.c:     move.w  (a0)+,(a1)+
        dbf     d0,.c
        bsr.s   dp_bump_pver
        move.w  #1,pal_dirty
        rts

; dp_bump_pver - nowa wersja cienia palety (znaczniki blokow w listach Coppera); 0 pomijane (0 = niewazny znacznik). Niszczy: nic
dp_bump_pver:
        addq.w  #1,disp_pver
        bne.s   .ok
        addq.w  #1,disp_pver
.ok:    rts

; ----------------------------------------------------------------------
; display_set_conv - tablica konwersji kolorow SMS -> Amiga (sms2ami.bin, 64 slowa $0RGB) dla display_game_palette
;   Wejscie : a0 = tablica   Niszczy: nic
; ----------------------------------------------------------------------
display_set_conv:
        move.l  a0,disp_conv
        rts

; ----------------------------------------------------------------------
; dp_conv - 32 bajty SMS (--BBGGRR) -> 32 slowa Amigi przez disp_conv; bajty zrodla kopiowane do pamieci porownania
;   Wejscie : a0 = zrodlo (32 B), a1 = pamiec porownania (32 B), a2 = cel (32 slowa)   Niszczy: d0-d1/a0-a2
;   Koszt   : 32 x ok. 70 = ok. 2300 cykli (ok. 5 linii; tylko przy zmianie palety)
; ----------------------------------------------------------------------
dp_conv:
        move.l  a3,-(sp)
        movea.l disp_conv,a3
        moveq   #32-1,d1
.l:     moveq   #0,d0
        move.b  (a0)+,d0
        move.b  d0,(a1)+                ; surowy bajt do porownania (z bitami 6-7)
        andi.w  #$3f,d0                 ; bity 6-7 ignorowane
        add.w   d0,d0
        move.w  (a3,d0.w),(a2)+
        dbf     d1,.l
        movea.l (sp)+,a3
        rts

; ----------------------------------------------------------------------
; display_game_palette - paleta ramki gry i palety wody, przeliczane TYLKO gdy zmienily sie bajty zrodlowe (E5)
;   Wejscie : a0 = rs_palette (32 B SMS), a1 = rs_water_cram (32 B SMS), d0.w = linia wody (1..191) albo <= 0 (bez podzialu Coppera)
;   Wyjscie : - (cien palety / wody, zapis rejestrow: VBlank albo blok Coppera listy; wersje disp_pver / disp_wver)
;   Niszczy : d0-d1/a0-a1
;   Algorytm: 8 x cmpm.l zrodla z kopia ostatnio przeliczonej (rdzen pod woda ustawia RSF_PALETTE w KAZDYM ticku, a paleta prawie
;             nigdy sie nie zmienia): rowne - nic; rozne - dp_conv do cienia, pal_dirty (VBlank), wersja + 1. Paleta wody liczona
;             tylko gdy d0 > 0. Pamiec porownania palety gry jest uniewazniana przez display_set_palette (ekrany, czern).
;   Koszt   : bez zmian ok. 360 cykli (< 1 linia), ze zmiana palety ok. 2,7 tys. (+ 2,5 tys. wody)
; ----------------------------------------------------------------------
display_game_palette:
        movem.l d2/a2-a4,-(sp)
        movea.l a0,a3                   ; rs_palette
        movea.l a1,a4                   ; rs_water_cram
        move.w  d0,d2
        tst.w   gp_valid
        beq.s   .gpc
        lea     gp_src,a1
        moveq   #8-1,d1
.c1:    cmpm.l  (a0)+,(a1)+
        dbne    d1,.c1
        beq.s   .gpok                   ; wszystkie 8 longow rowne
.gpc:   move.w  #1,dp_dirty
        move.w  #0,pal_dirty            ; (kasowane PRZED zapisem cienia, jak w display_set_palette)
        movea.l a3,a0
        lea     gp_src,a1
        lea     pal_shadow,a2
        bsr     dp_conv
        bsr     dp_bump_pver
        move.w  #1,gp_valid
        move.w  #1,pal_dirty
.gpok:  tst.w   d2
        ble.s   .done                   ; bez podzialu Coppera: paleta wody niepotrzebna
        movea.l a4,a0
        tst.w   gw_valid
        beq.s   .gwc
        lea     gw_src,a1
        moveq   #8-1,d1
.c2:    cmpm.l  (a0)+,(a1)+
        dbne    d1,.c2
        beq.s   .done
.gwc:   move.w  #1,dp_dirty
        movea.l a4,a0
        lea     gw_src,a1
        lea     wat_shadow,a2
        bsr     dp_conv
        addq.w  #1,disp_wver
        bne.s   .wv
        addq.w  #1,disp_wver
.wv:    move.w  #1,gw_valid
.done:  tst.w   d2
        ble.s   .out
        tst.w   dp_dirty
        beq.s   .out
        bsr     dp_diff                 ; tabela kolorow zmienianych na linii wody (tylko po zmianie palety)
.out:   movem.l (sp)+,d2/a2-a4
        rts

; ----------------------------------------------------------------------
; display_set_planes - liczba planow gry w BPLCON0 (ekrany tytulowe/menu), stosowana od NASTEPNEJ budowy listy
;   Wejscie : d0.w = liczba planow 0-5 (0 = tylko tlo)   Wyjscie: -   Niszczy: d0
;   Algorytm: BPLCON0 = (DISP_BPLCON0 bez bitow planow) | planow << 12; wpisywane przez display_build_list do listy TYLNEJ,
;   wiec wyswietlana lista nie jest nigdy zmieniana (screens.s wola to zamiast edytowac liste). Przywrocenie gry:
;   display_set_planes(SCR_PLANES). Pamietaj, ze wskazniki planow powyzej zadanej liczby sa wtedy ignorowane przez DMA.
; ----------------------------------------------------------------------
display_set_planes:
        and.w   #7,d0
        lsl.w   #8,d0
        lsl.w   #4,d0                   ; planow << 12
        or.w    #DISP_BPLCON0&$0fff,d0
        move.w  d0,disp_bplcon0
        rts

; MOVE statyczne (reg, wartosc) w kolejnosci LIST_BPLCON0..LIST_DDFSTOP
dl_static:
        dc.w    BPLCON0,DISP_BPLCON0
        dc.w    BPLCON1,0
        dc.w    BPLCON2,DISP_BPLCON2
        dc.w    BPL1MOD,DISP_MOD
        dc.w    BPL2MOD,DISP_MOD
        dc.w    DIWSTRT,DISP_DIWSTRT
        dc.w    DIWSTOP,DISP_DIWSTOP
        dc.w    DDFSTRT,DISP_DDFSTRT
        dc.w    DDFSTOP,DISP_DDFSTOP
; fy * 180, fy = 0..15
row180_tab:
        dc.w    0,180,360,540,720,900,1080,1260,1440,1620,1800,1980,2160,2340,2520,2700

        section bss,bss
        even
disp_ready:     ds.w    1               ; 1 = ramka (lista back) gotowa do publikacji
disp_rendering: ds.w    1               ; 1 = render w toku
pal_dirty:      ds.w    1
disp_late:      ds.l    1
disp_shown:     ds.l    1
disp_front_list: ds.l   1
disp_back_list: ds.l    1
disp_front_sb:  ds.l    1
disp_back_sb:   ds.l    1
pal_shadow:     ds.w    32
disp_bplcon0:  ds.w    1               ; wartosc BPLCON0 wpisywana w kazda liste (domyslnie DISP_BPLCON0)
disp_spr_proc:  ds.l    1               ; procedura wskaznikow sprite'ow
disp_spr_extra: ds.l    1               ; procedura dodatkowa przy budowie listy (display_set_spr_hooks), 0 = brak
disp_pub_hook:  ds.l    1               ; procedura wolana po publikacji w VERTB, 0 = brak
        ifd     DEBUG
tt_rep:         ds.l    1
tt_arm:         ds.b    1
tt_play:        ds.b    1
        endc
disp_spr_dirty: ds.b    2               ; [A, B]: 1 = lista wymaga odnowienia wskaznikow sprite'ow
disp_water_line: ds.w   1               ; linia podzialu palety wody (1..191) dla display_build_list; <= 0 = brak (frame.s ustawia na czas budowy)
disp_conv:      ds.l    1               ; tablica sms2ami (64 slowa)
disp_pver:      ds.w    1               ; wersja pal_shadow (znaczniki blokow w listach)
disp_wver:      ds.w    1               ; wersja wat_shadow
disp_wshown:    ds.w    1               ; 1 = ostatnio opublikowana lista mala podzial wody
gp_valid:       ds.w    1               ; 1 = gp_src zgodne z pal_shadow (ostatnia paleta pochodzi z display_game_palette)
gw_valid:       ds.w    1               ; 1 = gw_src zgodne z wat_shadow
gp_src:         ds.b    32              ; bajty SMS ostatnio przeliczonej palety gry
gw_src:         ds.b    32              ; bajty SMS ostatnio przeliczonej palety wody
dp_dirty:       ds.w    1               ; 1 = tabele roznic palet (dp_idx, dp_n) nieaktualne
dp_n:           ds.w    1               ; liczba kolorow rozniacych sie miedzy paleta nad woda i pod woda
dp_dver:        ds.w    1               ; wersja tabeli (znaczniki blokow w listach)
dp_idx:         ds.b    32              ; numery kolorow (1..31, potem 0)
        even
wat_shadow:     ds.w    32              ; paleta wody (32 slowa $0RGB)
ls_stamps:      ds.b    2*LS_SIZE       ; znaczniki blokow kolorow w listach [A, B]

        section chip_misc,bss_c
        even
list_a:         ds.b    LIST_SIZE
list_b:         ds.b    LIST_SIZE
