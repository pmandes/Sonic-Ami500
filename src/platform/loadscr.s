; loadscr.s - ekran ladowania (issue #3, nastepca WP-P8a): napis LOADING..., pasek postepu z prazkow w zaokraglonej ramce,
; napis PLEASE WAIT; 2 plany (czern + 3 odcienie szarosci), wysrodkowane w poziomie i w pionie na ekranie PAL.
;
; Obraz (320 x LS_H, 2 plany kolejno: plan 0 = LS_PLANE B, plan 1 = LS_PLANE B) powstaje w czasie budowy (tools/conv/loadscr.py:
; glify z ROM-u albo czcionka zastepcza dla --assets fixture; poza gitem) i jest wkompilowany spakowany ZX0 (incbin build/<profil>/
; loadscr.zx0, kilkaset B). loadscr_init rozpakowuje go do wlasnego bufora Chip ls_buf (LS_SIZE = 8000 B w bss_c), wpisuje wskazniki
; planow i sprite'ow do listy Coppera i dopiero wtedy wskazuje ja w COP1LC. Uzasadnienie wlasnego bufora: ekran dziala przed
; zaladowaniem czegokolwiek z dyskietki i nie moze dzielic pamieci z pulami zasobow ani buforami renderera (jeszcze nieistniejacymi);
; koszt 8 KB Chip przez caly czas dzialania (po przejeciu obrazu przez frame_init bufor jest nieuzywany).
;
; Postep: loadscr_progress zapala n = gotowe*LS_NSTRIPE/razem prazkow: kazdy zapalony prazek to OR bajtu LS_STRIPE_PAT w planie 1
; w LS_STRIPE_H wierszach (plan 0 ma juz bit prazka: kolor 1 = ciemny szary -> 3 = bialy). Liczba zapalonych (ls_lit) nigdy nie maleje
; (wolanie z mniejszym postepem nic nie robi); loadscr_init zeruje ja i przywraca obraz (ponowne pokazanie ekranu).
;
; Czyste przejscie do gry: frame_init buduje wlasne listy Coppera (pelny zestaw DIW/DDF/BPLCON0/wskazniki planow) i publikuje je
; w VBlanku przez COP1LC + COPJMP1 (display_vblank); do tej chwili Copper nadal odtwarza ta liste. Hak VERTB zapisuje palete gry
; (czarna, 32 MOVE) ok. 400 cykli po przerwaniu, czyli juz po tym, jak Copper w linii 0 wpisalby COLOR00-03; dlatego lista
; ekranu ladowania odnawia COLOR00-03 dopiero po WAIT na linii tuz przed oknem (LS_DIWSTRT V - 1, po ISR) - obraz nie znika na
; ramke. To samo chroni loadscr_show wolane w trakcie gry (palete ustawia wtedy hak, ale Copper nadpisuje ja w kazdej ramce).
;
; Koszty (liczone z kodu): loadscr_progress ok. 280 cykli bez nowego prazka, +ok. 550 cykli na kazdy nowy prazek (16 wierszy);
; cale ladowanie (37 wolan x ok. 280 + 34 prazki x ok. 550) ok. 29-30 tys. cykli (ok. 4 ms). loadscr_init: rozpakowanie ZX0 8000 B
; (glownie serie zer, ok. 40 cykli/bajt dopasowania: rzedu 0,05 s bez warpu), potem ok. 150 cykli.

        include "platform.i"
        include "macros.i"
        include "gen/loadscr.i"

        xref    platform_sprites_copper, zx0_decompress
        ifd     A500_512
        ifnd    TEST_BUILD
LOW512_LS       equ 1
        xref    low_clean
        endc
        endc
        xdef    loadscr_init, loadscr_show, loadscr_progress

        ifne    LS_STRIPE_PITCH-1
        fail    "loadscr_progress zaklada skok 1 B miedzy prazkami (LS_STRIPE_PITCH = 1)"
        endc

        section code,code

; ----------------------------------------------------------------------
; loadscr_init / loadscr_show - rozpakowuje obraz, ustawia liste Coppera ekranu ladowania i zeruje postep
;   (alias: ten sam kod pod dwiema nazwami)
;   Wejscie : a6 = CUSTOM
;   Wyjscie : -
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: 1. zx0_decompress(ls_img -> ls_buf) - w tym czasie wyswietlana jest jeszcze poprzednia lista (czarny ekran z
;                startup.s), wiec nic nie miga; 2. wskazniki planow i sprite'ow wpisywane przez CPU do ls_list (adres Chip nie
;                wyraza sie relokacja polslow); 3. COP1LC = ls_list BEZ strobu COPJMP1: Copper zaczyna nowa liste od poczatku
;                nastepnej ramki (od linii 0), czyli paleta, okno i wskazniki sa gotowe przed pierwsza linia obrazu.
;   Ponowne pokazanie (poziomy): wolajacy odpowiada za to, by zaden inny kod nie publikowal w tym czasie swojej listy (hak
;                VERTB moze byc aktywny, ale nie moze publikowac listy Coppera); po ladowaniu przejmuje obraz tak jak po starcie (frame_init).
;   Odpowiednik w oryginale: brak (ekran wlasny portu).
; ----------------------------------------------------------------------
loadscr_init:
loadscr_show:
        lea     ls_img,a0
        ifd     LOW512_LS
        lea     low_clean,a1
        else
        lea     ls_buf,a1
        endc
        bsr     zx0_decompress          ; d0-d1/a0-a1 niszczone, d2/a2 zachowane
        clr.w   ls_lit                  ; zaden prazek jeszcze nie zapalony (obraz swiezo rozpakowany)
        lea     ls_list,a0
        bsr     platform_sprites_copper ; wskazniki sprite'ow (pusty sprite) w 16 pierwszych MOVE
        lea     ls_bpl,a0
        ifd     LOW512_LS
        move.l  #low_clean,d0
        else
        move.l  #ls_buf,d0
        endc
        move.l  d0,d1
        add.l   #LS_PLANE,d1            ; adres planu 1
        swap    d0
        move.w  d0,2(a0)                ; BPL1PTH
        swap    d0
        move.w  d0,6(a0)                ; BPL1PTL
        swap    d1
        move.w  d1,10(a0)               ; BPL2PTH
        swap    d1
        move.w  d1,14(a0)               ; BPL2PTL
        lea     ls_list,a0
        move.l  a0,COP1LCH(a6)          ; bez COPJMP1: lista startuje od nastepnej ramki
        rts

; ----------------------------------------------------------------------
; loadscr_progress - ustawia dlugosc paska (zapala prazki)
;   Wejscie : d0.w = gotowe, d1.w = razem (0 = bez zmiany: pusty pasek)
;   Wyjscie : -
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: n = gotowe*LS_NSTRIPE/razem (gotowe obciete do razem); dla prazkow ls_lit .. n-1: LS_STRIPE_H razy OR bajtu
;             LS_STRIPE_PAT w planie 1, w kolumnie bajtowej LS_STRIPE_X + numer; ls_lit = n. Zmniejszenie postepu jest ignorowane.
;   Odpowiednik w oryginale: brak (ekran wlasny portu).
;   Koszt   : mulu+divu ok. 210 cykli, bez nowego prazka razem ok. 280; kazdy nowy prazek ok. 550 (16 x (or.b 16 + lea 8 + dbf 10)).
; ----------------------------------------------------------------------
loadscr_progress:
        tst.w   d1
        beq.s   .out                    ; razem = 0 (pusta lista): bez dzielenia przez 0
        cmp.w   d1,d0
        bls.s   .le
        move.w  d1,d0                   ; gotowe > razem: obciecie (inaczej przepelnienie divu)
.le:    mulu    #LS_NSTRIPE,d0          ; gotowe i razem to slowa, wiec 16 x 16 -> 32 b (gorna polowa d0 po mulu = 0 dla wyniku < 65536)
        divu    d1,d0                   ; d0.w = n (0 .. LS_NSTRIPE)
        move.w  ls_lit,d1               ; d1 = zapalonych dotad
        cmp.w   d1,d0
        bls.s   .out                    ; n <= zapalone: nic do zrobienia
        move.w  d0,ls_lit
        subq.w  #1,d0                   ; d0 = indeks ostatniego prazka do zapalenia
        movem.l d2,-(sp)
.stripe:
        ifd     LOW512_LS
        lea     low_clean+LS_PLANE+LS_STRIPE_Y*LS_ROW+LS_STRIPE_X,a0
        else
        lea     ls_buf+LS_PLANE+LS_STRIPE_Y*LS_ROW+LS_STRIPE_X,a0
        endc
        lea     0(a0,d1.w),a0           ; kolumna bajtowa = LS_STRIPE_X + numer prazka (skok 1 B)
        moveq   #LS_STRIPE_H-1,d2
.row:   or.b    #LS_STRIPE_PAT,(a0)     ; prazek zapalony: bit planu 1
        lea     LS_ROW(a0),a0
        dbf     d2,.row
        addq.w  #1,d1
        cmp.w   d0,d1
        bls.s   .stripe                 ; d1 <= indeks ostatniego
        movem.l (sp)+,d2
.out:   rts

        section data,data
        even
ls_lit: dc.w    0                       ; liczba zapalonych prazkow
ls_img: incbin  "loadscr.zx0"           ; obraz ZX0 (build/<profil>/loadscr.zx0, wyszukiwany przez -I build_dir)
        even

        section data_c,data_c
        even
; Lista Coppera: wskazniki sprite'ow (puste; wpisuje loadscr_init), tryb 2 plany lores, okno wysrodkowane pionowo (LS_H linii),
; paleta 4 kolorow (czarne tlo + szarosci), wskazniki planow (wpisuje loadscr_init), koniec. Tlo poza oknem = COLOR00 (czern).
ls_list:
        dc.w    SPR0PTH,0,SPR0PTL,0,SPR1PTH,0,SPR1PTL,0
        dc.w    SPR2PTH,0,SPR2PTL,0,SPR3PTH,0,SPR3PTL,0
        dc.w    SPR4PTH,0,SPR4PTL,0,SPR5PTH,0,SPR5PTL,0
        dc.w    SPR6PTH,0,SPR6PTL,0,SPR7PTH,0,SPR7PTL,0
        COPMOVE BPLCON0,(2<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        COPMOVE BPLCON1,0
        COPMOVE BPLCON2,0
        COPMOVE BPL1MOD,0
        COPMOVE BPL2MOD,0
        COPMOVE DIWSTRT,LS_DIWSTRT
        COPMOVE DIWSTOP,LS_DIWSTOP
        COPMOVE DDFSTRT,STD_DDFSTRT
        COPMOVE DDFSTOP,STD_DDFSTOP
        COPMOVE COLOR00,COL_BLACK       ; linia 0: czern (loadscr_show w grze z niezgaszona paleta: linie przed oknem bez tla gry)
        COPWAIT 0,(LS_DIWSTRT>>8)-1     ; linia tuz przed oknem: paleta odnawiana PO ISR VERTB (patrz naglowek, przejscie do gry)
        COPMOVE COLOR00,COL_BLACK
        COPMOVE COLOR01,LS_COL1
        COPMOVE COLOR02,LS_COL2
        COPMOVE COLOR03,LS_COL3
ls_bpl:
        dc.w    BPL1PTH,0,BPL1PTL,0,BPL2PTH,0,BPL2PTL,0
        COPEND

        ifnd    LOW512_LS
        section bss_c,bss_c
        cnop    0,8                     ; bufory DMA do 8 B (AGENTS par. 6)
ls_buf: ds.b    LS_SIZE                 ; bitmapa ekranu ladowania: plan 0, plan 1 (nierozdzielone z innymi danymi Chip)
        endc
