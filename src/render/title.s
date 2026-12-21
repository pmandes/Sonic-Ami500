; =====================================================================
; title.s - ekran tytulowy: obraz tla + pre-kompozytowane lata (napis PRESS BUTTON, dlon Sonica), paleta (issue #5)
;
; Mechanizm jak w screens.s (ekran wyniku): obraz scr_title.bin (34 560 B w ukladzie bufora przewijanego, tlo BEZ napisu i dloni)
; trafia do bufora tylnego (screen_load_zx0), screen_show(2) publikuje go jako wyswietlany. Potem w KAZDEJ iteracji petli tytulu
; (titleflow.s) program kopiuje do WYSWIETLANEGO bufora gotowe lata (title_patch): prostokaty obrazu z napisem albo dlonia
; zlozone na hoscie (tools/conv/title.py) w formacie bufora - bez maskowania i bez przywracania tla (0 px roznicy wzgledem Mesena).
;
; Decyzja: dlon Sonica = LATY W BUFORZE (BOB pre-kompozytowany), nie sprite'y sprzetowe. Powody: (1) dlon to 2 klatki o rozmiarze
; 48 x 48 px (do 18 sprite'ow 8x16 SMS) - sprzetowe sprite'y (16 px, 4 kolory, para dolaczona = 15) wymagalyby 3 par i osobnych
; palet; (2) kolory 16-31 sa juz w planie 4 obrazu, wiec kolejnosc warstw i paleta zgadzaja sie z SMS bez dodatkowych rejestrow
; COLORxx; (3) zmiana klatki co 8 iteracji to jedna kopia 1440 B i nie dotyka Coppera ani DMA sprite'ow.
; Brak rozdarcia obrazu wynika z KONSTRUKCJI, nie z czasu: obraz zaczyna sie w linii DIW_V0 = $4C (76), dlon zajmuje linie 101-148,
; napis 220-227. Zrodlo latek lezy w pamieci ogolnej (nie Chip), wiec blitter odpada; title_patch CZEKA na VPOS, az wiazka minie
; prostokat latki (linia DIW_V0 + yrow + h), i dopiero wtedy kopiuje CPU (dlon ok. 117 linii rastra = ok. 53 tys. cykli, napis ok. 37) -
; koniec kopii przypada przed koncem ramki (linia 313), a latka jest gotowa, zanim wiazka wejdzie w nia w nastepnej ramce.
; Straznik: gdy linia startu + szacowany koszt kopii (bajty / 12 linii) przekroczylaby TTL_DEADLINE (300), kopia jest ODLOZONA do nastepnej
; ramki (title_patch zwraca d0 = 1, wywolujacy ponawia w nastepnej iteracji). W normalnym przebiegu (jedna latka na ramke) nie wystepuje -
; obraz jak w Mesenie; wariant odlozenia (nie 'kopiuj mimo to') wybrany, bo spozniona kopia dzielilaby ramki na pol.

; Format title.bin (big endian): +0 paleta SMS 32 B, +32 N.w, +34 4 x .w przesuniecia latek, +42 N x (numer dloni.b, czas.b), latki:
;   yrow.w, xbyte.w, w.w, h.w, dane h x 5 planow x w bajtow. Latki: 0 napis widoczny, 1 napis ukryty, 2 dlon 1, 3 dlon 2.
;
; API (ABI: d2-d7/a2-a6 zachowane):
;   title_init   a0 = title.bin                                      niszczy d0-d1/a0
;   title_load   a0 = strumien ZX0 obrazu tla, ladowanie do bufora tylnego, paleta czarna, screen_show(2)   niszczy d0-d1/a0-a1
;   title_patch  d0.w = numer latki 0..3 -> kopia do bufora wyswietlanego; wyjscie d0.w = 0 gotowe, 1 odlozona    niszczy d0-d1/a0-a1
;   title_patch_a1  a1 = naglowek DOWOLNEJ latki (parzysty adres; ten sam format co latki title.bin) -> jw. (mapa swiata, worldmap.s)  niszczy d0-d1/a0-a1
;   title_palette -> paleta tytulu (32 B SMS) przez screen_palette                                         niszczy d0-d1/a0-a1
;   title_anim   -> a0 = wpisy animacji, d0.w = N                                                           niszczy d0/a0
;   Wymaga: screens.s (screen_load_zx0, screen_show, screen_palette), display.s.
; Oryginal: run_title_screen 00:1287 (tlo, sprite'y, mapa nazw, paleta PAL3_title_screen 00:13E1), print_positioned_FF_string 00:05AF,
;   draw_sprite_string 00:350F.
; =====================================================================

        include "render.i"
        include "gen/assets.i"

        xref    disp_front_sb, blitq_drain
        xref    screen_load_zx0, screen_show, screen_palette, display_set_palette
TTL_DEADLINE    equ 300                 ; linia, po ktorej kopia nie moze juz sie skonczyc przed koncem ramki (313 linii PAL, margines na ISR)
TTL_EARLY_MARGIN equ 6                  ; tryb wczesny: zapas linii miedzy koncem kopii a gora prostokata
TTL_BYTES_LINE  equ 12                  ; ok. 12 bajtow latki na linie rastra (pomiar: dlon 1440 B = 117 linii)

        xdef    title_init, title_load, title_patch, title_patch_a1, title_palette, title_anim, ttl_early, ttl_nonearly, ttl_minmar

        section code,code

; ----------------------------------------------------------------------
; title_init - zapamietuje wskaznik do title.bin
;   Wejscie : a0 = title.bin (adres parzysty)   Niszczy: nic
; ----------------------------------------------------------------------
title_init:
        move.l  a0,ttl_data
        rts

; ----------------------------------------------------------------------
; title_load - laduje obraz tla do bufora tylnego i pokazuje go (palete ustawia title_palette po pierwszej ramce)
;   Wejscie : a0 = strumien ZX0 obrazu scr_title (pamiec ogolna)
;   Wyjscie : obraz wyswietlany (paleta czarna do wywolania title_palette); lista cyfr pusta
;   Niszczy : d0-d1/a0-a1
;   Algorytm: jak screen_step dla ekranu wyniku (frame.s): czarny ekran najpierw (obraz nie moze nadpisac wyswietlanego bufora),
;             rozpakowanie do bufora tylnego, czarna paleta, screen_show(2). Koszt: ok. 3 ramki (rozpakowanie ZX0 + kopia czystego tla).
; ----------------------------------------------------------------------
title_load:
        move.l  a0,-(sp)
        moveq   #1,d0
        bsr     screen_show             ; czarny ekran (0 planow)
        movea.l (sp)+,a0
        bsr     screen_load_zx0         ; ZX0 -> bufor tylny
        lea     ttl_black,a0
        bsr     display_set_palette
        moveq   #2,d0
        bra     screen_show             ; obraz tytulu (5 planow), ogon

; ----------------------------------------------------------------------
; title_palette - paleta tytulu (PAL3_title_screen) na wyswietlacz
;   Niszczy : d0-d1/a0-a1
; ----------------------------------------------------------------------
title_palette:
        movea.l ttl_data,a0
        bra     screen_palette

; ----------------------------------------------------------------------
; title_anim - wpisy animacji dloni (LUT_title_screen_sonic_hand_anim 00:1372, bez wpisu koncowego)
;   Wyjscie : a0 = N wpisow po 2 B (numer dloni 0/1, czas), d0.w = N     Niszczy: d0/a0
; ----------------------------------------------------------------------
title_anim:
        movea.l ttl_data,a0
        moveq   #0,d0
        move.w  32(a0),d0
        lea     42(a0),a0
        rts

; ----------------------------------------------------------------------
; title_patch - kopiuje latke (prostokat obrazu 5 planow) do bufora WYSWIETLANEGO
;   Wejscie : d0.w = numer latki (0 napis widoczny, 1 napis ukryty, 2 dlon 1, 3 dlon 2)
;   Wyjscie : d0.w = 0 skopiowana, 1 ODLOZONA (straznik rastra: za pozno w ramce, wywolujacy ponawia w nastepnej)
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a6)
;   Algorytm: adres = BUF + yrow * 180 + xbyte; dla kazdego z h wierszy 5 planow po w bajtow (plan p = +36 * p), dane latki
;             leza wiersz po wierszu w tej samej kolejnosci (plan 0-4 jednego wiersza obok siebie).
;   Koszt   : dlon 1440 B (48 x 5 x 6) ok. 117 linii rastra (ok. 53 tys. cykli, pomiar a500), napis 520 B ok. 37 linii; plus czekanie
;             na wiazke (VPOS >= DIW_V0 + yrow + h: dlon 149, napis 228). Wolane po VBlanku (po frame_wait): kopia konczy sie przed linia 313.
; ----------------------------------------------------------------------
title_patch:
        movem.l d2-d3/a2,-(sp)
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        move.w  d0,-(sp)                ; numer latki: blitq_drain niszczy d0-d1/a0-a1, wiec wolamy go PRZED wczytaniem a1/d1
        bsr     blitq_drain             ; blitter nie pisze juz do buforow (gdy ostatnia ramka go uzywala)
        move.w  (sp)+,d0
        movea.l ttl_data,a1
        add.w   d0,d0
        move.w  34(a1,d0.w),d0          ; przesuniecie latki od poczatku pliku
        adda.w  d0,a1                   ; a1 = naglowek latki (przesuniecie < 32 KiB)
        bra.s   ttl_copy

; ----------------------------------------------------------------------
; title_patch_a1 - jak title_patch, ale latka wskazana adresem (mapa swiata: latki napisu strefy, zyc i znacznika z map.bin)
;   Wejscie : a1 = naglowek latki (yrow.w, xbyte.w, w.w, h.w, dane), adres PARZYSTY
;   Wyjscie : d0.w = 0 skopiowana, 1 ODLOZONA (straznik rastra jak wyzej)   Niszczy: d0-d1/a0-a1 (zachowuje d2-d7/a2-a6)
; ----------------------------------------------------------------------
title_patch_a1:
        movem.l d2-d3/a2,-(sp)
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        move.l  a1,-(sp)                ; blitq_drain niszczy a1
        bsr     blitq_drain
        movea.l (sp)+,a1
ttl_copy:
        moveq   #0,d1
        move.w  (a1)+,d1                ; yrow
        mulu    #SCR_ROW_BYTES,d1
        moveq   #0,d0
        move.w  (a1)+,d0                ; xbyte
        add.l   d0,d1                   ; offset w buforze
        move.w  (a1)+,d2                ; w
        move.w  (a1)+,d3                ; h
        move.l  d1,-(sp)                ; d1 = offset w buforze (petla czekania uzywa d1)
        move.w  -8(a1),d0               ; yrow (naglowek latki: a1 stoi za 4 slowami)
        add.w   d3,d0
        add.w   #DIW_V0,d0              ; d0 = pierwsza linia PONIZEJ prostokata latki
        tst.b   ttl_early               ; tryb WCZESNY (mapa swiata): kopia zaraz po VBlanku, gdy skonczy sie przed dojsciem wiazki do gory prostokata
        beq.s   .vp                     ; (latka widoczna juz w tej ramce, jak zapis do VDP w ramce k w SMS); inaczej jak zwykle: za wiazka
        move.w  d0,-(sp)                ; linia ponizej prostokata
        move.l  VPOSR(a6),d1
        lsr.l   #8,d1
        andi.w  #$1ff,d1                ; biezaca linia
        move.w  d2,d0
        mulu    d3,d0
        mulu    #SCR_PLANES,d0
        divu    #TTL_BYTES_LINE,d0      ; szacowane linie kopiowania
        add.w   d1,d0                   ; linia konca kopii
        add.w   d3,d0                   ; + wysokosc (= gora prostokata to linia ponizej - h): koniec + h < linia ponizej  <=>  koniec < gora
        addq.w  #TTL_EARLY_MARGIN,d0    ; margines na przerwania (VERTB, CIA) i zaokraglenia
        cmp.w   (sp),d0
        blo.s   .early                  ; zmiesci sie przed wiazka: kopiuj od razu (bez straznika dolnego: koniec < gora prostokata < 300)
        ifd     DEBUG
        addq.w  #1,ttl_nonearly         ; licznik kopii, ktore w trybie wczesnym musialy czekac za wiazke (opoznienie 1 ramki wzgledem SMS)
        endc
        move.w  (sp)+,d0
        bra.s   .vp
.early: move.w  (sp)+,d0
        ifd     DEBUG
        sub.w   d3,d0                   ; gora prostokata (linia ponizej - h): pomiar zapasu po zakonczeniu kopii
        move.w  d0,ttl_top
        endc
        bra.s   .go
.vp:    move.l  VPOSR(a6),d1            ; kopiuj dopiero, gdy wiazka minie prostokat (brak rozdarcia z konstrukcji)
        lsr.l   #8,d1
        andi.w  #$1ff,d1                ; biezaca linia 0-312
        cmp.w   d0,d1
        blo.s   .vp                     ; (latka dostaje sie tu tuz po VBlanku: linia rosnie od 0; jesli juz za prostokatem - bez czekania)
        move.w  d2,d0                   ; straznik: linia startu (d1) + bajty latki / TTL_BYTES_LINE nie moze przekroczyc TTL_DEADLINE
        mulu    d3,d0                   ; w * h
        mulu    #SCR_PLANES,d0          ; bajty latki
        divu    #TTL_BYTES_LINE,d0      ; d0.w = szacowane linie kopiowania
        add.w   d1,d0
        cmp.w   #TTL_DEADLINE,d0
        bls.s   .go
        move.l  (sp)+,d1                ; za pozno: odloz do nastepnej ramki, nic nie kopiuj
        movea.l (sp)+,a6
        movem.l (sp)+,d2-d3/a2
        moveq   #1,d0
        rts
.go:
        move.l  (sp)+,d1
        movea.l (sp)+,a6
        movea.l disp_front_sb,a0
        movea.l SB_BASE(a0),a0
        adda.l  d1,a0                   ; a0 = wiersz docelowy
        subq.w  #1,d2                   ; w - 1 (dbf)
        subq.w  #1,d3                   ; h - 1 (dbf)
.row:   movea.l a0,a2                   ; a2 = plan 0 tego wiersza
        moveq   #SCR_PLANES-1,d1
.pl:    move.w  d2,d0
.by:    move.b  (a1)+,(a2)+             ; w bajtow planu
        dbf     d0,.by
        lea     SCR_PLANE_STEP(a2),a2   ; nastepny plan: +36 od poczatku planu = +36 - w od biezacego
        suba.w  d2,a2
        subq.l  #1,a2                   ; (a2 byl za ostatnim bajtem: cofniecie o w)
        dbf     d1,.pl
        lea     SCR_ROW_BYTES(a0),a0
        dbf     d3,.row
        ifd     DEBUG
        move.w  ttl_top,d0              ; kopia wczesna: zapas = gora prostokata - linia po zakonczeniu kopii (ujemny / zawiniety = rozdarcie)
        beq.s   .nm
        move.l  CUSTOM+VPOSR,d1
        lsr.l   #8,d1
        andi.w  #$1ff,d1
        sub.w   d1,d0
        cmp.w   ttl_minmar,d0
        bge.s   .nz
        move.w  d0,ttl_minmar
.nz:    clr.w   ttl_top
.nm:
        endc
        movem.l (sp)+,d2-d3/a2
        moveq   #0,d0                   ; gotowe
        rts

        section data,data
        even
ttl_black:      dcb.w   32,0            ; paleta czarna (COLOR00-31 = $000)

        section bss,bss
        even
ttl_early:      ds.b    1               ; <> 0: tryb wczesny kopii latek (ustawia mapa swiata na czas swoich kopii)
        even
ttl_nonearly:   ds.w    1               ; DEBUG: kopie w trybie wczesnym, ktore musialy czekac za wiazke
ttl_top:        ds.w    1               ; DEBUG: gora prostokata ostatniej kopii wczesnej (0 = kopia nie byla wczesna)
ttl_minmar:     ds.w    1               ; DEBUG: najmniejszy zapas linii (gora prostokata - koniec kopii) wsrod kopii wczesnych
ttl_data:       ds.l    1
