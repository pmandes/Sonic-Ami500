; =====================================================================
; worldmap.s - mapa swiata przed poziomem (issue #6): paleta (rozjasnianie / wygaszanie w krokach SMS) i tablice latek z map.bin
;
; Mechanizm jak w ekranie tytulowym (title.s): obraz tla scr_map.bin (34 560 B, uklad bufora przewijanego, BEZ napisu strefy, zyc i znacznika)
; jest rozpakowywany do bufora tylnego i pokazywany przez title_load (strumien ZX0 trzymany spakowany w pamieci ogolnej), a elementy zmienne
; to LATY map.bin (prostokaty obrazu w formacie bufora, pre-kompozytowane z priorytetem tla), kopiowane do bufora wyswietlanego przez
; title_patch_a1 w trybie wczesnym (ttl_early: kopia przed wiazka, gdy sie zmiesci; inaczej po minieciu prostokata przez wiazke - w obu
; przypadkach bez rozdarcia). Przebieg ekranu (liczby IRQ, petla, przycisk) prowadzi
; tf_map_run w titleflow.s; tu sa tylko narzedzia: paleta i wyszukiwanie latek.
;
; Decyzja (technika): obraz zlozony + latki (jak tytul), nie sprite'y sprzetowe ani BOB-y. Powody: (1) kolory 16-31 (sprite'y SMS: cyfry zyc,
; znacznik aktu) leza w planie 4 obrazu, wiec paleta i kolejnosc warstw zgadzaja sie z SMS bez rejestrow COLORxx sprite'ow; (2) priorytet
; tla (atrybut $10: napis strefy, elementy mapy przed sprite'ami) jest wliczony w latki - sprite'y sprzetowe wymagalyby osobnej maski;
; (3) znacznik aktu (maks. 5 x 32 px, 800 B), cyfry zyc (2 x 80 B) i napis strefy (480 B) zmieniaja sie rzadko (raz na 30 ramek / raz),
; wiec koszt kopii CPU (maks. ok. 67 linii) miesci sie w ramce, a Copper i DMA sprite'ow pozostaja nietkniete.
;
; Format map.bin: patrz tools/conv/worldmap.py (paleta SMS 32 B, NLEV.w, przesuniecie tablicy zyc.w, przesuniecie tablicy poziomow.w, ...).
; Poziom spoza tablicy (> NLEV-1) jest obcinany do ostatniego (zabezpieczenie).
; E0: dwie mapy swiata (map.bin: poziomy 0-8, map2.bin: poziomy 9-17, ten sam format; obrazy scr_map.bin / scr_map2.bin). wm_select wybiera
; plik wg poziomu i ustawia numer pierwszego poziomu mapy (wm_base), od ktorego liczone sa wpisy tablic poziomow.
;
; API (ABI: d2-d7/a2-a6 zachowane):
;   wm_init        a0 = map.bin, a1 = map2.bin (adresy parzyste); wybiera mape 1         niszczy d0
;   wm_select      d0.w = poziom (g_level) -> d0.w = 1 / 2 (numer mapy: wybor obrazu scr_map / scr_map2)   niszczy d0
;   wm_pal_black   paleta robocza = czern, na wyswietlacz                              niszczy d0-d1/a0-a1
;   wm_pal_in      jeden krok rozjasniania (palette_fade_in_banks_01_02) + wyswietlacz niszczy d0-d1/a0-a1
;   wm_pal_out     jeden krok wygaszania (palette_fade_to_black) + wyswietlacz         niszczy d0-d1/a0-a1
;   wm_zone        d0.w = poziom -> a1 = latka napisu strefy                           niszczy d0-d1/a0-a1
;   wm_lives       d0.w = liczba zyc -> d0.l = latka cyfry dziesiatek, d1.l = latka cyfry jednosci   niszczy d0-d1/a0-a1
;   wm_marker      d0.w = poziom -> a0 = lista znacznika (0 = poziom bez znacznika)    niszczy d0-d1/a0-a1
;   wm_marker_get  a0 = lista, d0.w = indeks wpisu -> d0.l = latka stanu, d1.w = czas (ramek)    niszczy d0-d1/a0
;   wm_marker_n    a0 = lista -> d0.w = liczba wpisow                                  niszczy d0
;   wm_robo_init   a0 = scr_robo.bin (strumien ZX0) -> ramki Robotnika i maska priorytetu do bufora scroll_clean (Chip)     niszczy d0-d1/a0-a1
;   wm_robo_draw   d0.w = ramka 0-4 (left_1, left_2, right_1, right_2, front), d1.w = x (ze znakiem), d2.w = y; a6 = CUSTOM   niszczy d0-d2/a0-a1
;   wm_patch_back  a1 = naglowek latki (jak title_patch_a1) -> kopia latki do bufora TYLNEGO (zrodlo przywracania tla Robotnika)   niszczy d0-d1/a0-a1
;   wm_robo_clear  przywraca tlo pod ostatnio narysowanym Robotnikiem; a6 = CUSTOM                         niszczy d0-d2/a0-a1
; Oryginal: run_world_map 00:0C52 (wygaszanie: fade_screen_to_black 00:0A40 / palette_fade_to_black 00:0A90; rozjasnianie:
;   palette_fade_in_banks_01_02 00:0B50, petla krokow 00:0BAE), render_world_map_sprites 00:0E86, LUT_level_titles 00:1209,
;   LUT_level_map_info 00:0F4E.
; =====================================================================

        include "render.i"
        include "macros.i"

        xref    screen_palette, zx0_decompress, scroll_clean, disp_front_sb, disp_back_sb, blitq_exclusive, blitq_exclusive_end
        xdef    wm_init, wm_select, wm_pal_black, wm_pal_in, wm_pal_out, wm_zone, wm_lives, wm_marker, wm_marker_get, wm_marker_n
        xdef    wm_robo_init, wm_robo_draw, wm_robo_clear, wm_patch_back

; naglowek map.bin
WM_PAL          equ 0                   ; 32 B paleta SMS
WM_NLEV         equ 32                  ; .w liczba poziomow
WM_LIVES        equ 34                  ; .w przesuniecie tablicy zyc (20 x .w: dziesiatki 0-9, jednosci 0-9)
WM_LEVELS       equ 36                  ; .w przesuniecie tablicy poziomow (NLEV x {latka napisu.w, lista znacznika.w})

        section code,code

; ----------------------------------------------------------------------
; wm_init - zapamietuje wskazniki do map.bin i map2.bin, wybiera mape 1
;   Wejscie : a0 = map.bin, a1 = map2.bin (adresy parzyste)   Niszczy: nic
; ----------------------------------------------------------------------
wm_init:
        move.l  a0,wm_data1
        move.l  a1,wm_data2
        move.l  a0,wm_data
        clr.w   wm_base
        rts

; ----------------------------------------------------------------------
; wm_select - wybiera mape swiata dla poziomu (run_world_map 00:0C66: poziom < 9 -> mapa 1, inaczej mapa 2)
;   Wejscie : d0.w = poziom   Wyjscie: d0.w = numer mapy (1 albo 2)   Niszczy: d0
; ----------------------------------------------------------------------
wm_select:
        cmp.w   #9,d0
        bhs.s   .m2
        move.l  wm_data1,wm_data
        clr.w   wm_base
        moveq   #1,d0
        rts
.m2:    move.l  wm_data2,wm_data
        move.w  #9,wm_base
        moveq   #2,d0
        rts

; ----------------------------------------------------------------------
; wm_pal_black - paleta robocza (32 bajty SMS) = 0 i na wyswietlacz (screen_palette -> display_set_palette, zapis w najblizszym VBlanku)
;   Niszczy : d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_pal_black:
        lea     wm_pal,a0
        moveq   #32/4-1,d0
.c:     clr.l   (a0)+
        dbf     d0,.c
        bra.s   wm_show

; ----------------------------------------------------------------------
; wm_pal_in - jeden krok rozjasniania palety ku docelowej (map.bin +0): kazdy skladnik 2-bitowy (R b0-1, G b2-3, B b4-5) rosnie o 1,
;   gdy rozni sie od docelowego (SMS 00:0BB7-00:0BC1: x = cur ^ tgt, t = (x | x >> 1) & $15, cur += t); 3 kroki doprowadzaja czern do celu
;   Niszczy : d0-d1/a0-a1 (d2 zachowane)
;   Koszt   : 32 x ok. 70 cykli + screen_palette (ok. 3 tys.) = ok. 5 tys. cykli
; ----------------------------------------------------------------------
wm_pal_in:
        move.l  d2,-(sp)
        movea.l wm_data,a1              ; docelowa = pierwsze 32 B pliku
        lea     wm_pal,a0
.l:     move.b  (a0),d0                 ; d0 = obecny kolor
        move.b  (a1)+,d1
        eor.b   d0,d1                   ; d1 = x (bity 6-7 docelowego sa 0, wiec x ma tylko bity 0-5)
        move.b  d1,d2
        lsr.b   #1,d2
        or.b    d1,d2
        andi.b  #$15,d2                 ; t: bit 0 = R rozne, bit 2 = G rozne, bit 4 = B rozne
        add.b   d2,d0                   ; skladnik + 1 tam, gdzie rozne (obecny < docelowy)
        move.b  d0,(a0)+
        cmpa.l  #wm_pal+32,a0
        bne.s   .l
        move.l  (sp)+,d2
        bra.s   wm_show

; ----------------------------------------------------------------------
; wm_pal_out - jeden krok wygaszania: kazdy niezerowy skladnik 2-bitowy maleje o 1 (SMS 00:0A90: cur -= ((cur >> 1) | cur) & $15);
;   3 kroki doprowadzaja dowolna palete do czerni (czwarty bez zmiany)
;   Niszczy : d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_pal_out:
        lea     wm_pal,a0
.l:     move.b  (a0),d0                 ; d0 = obecny kolor
        move.b  d0,d1
        lsr.b   #1,d1
        or.b    d0,d1
        andi.b  #$15,d1                 ; t: 1 na skladnikach niezerowych
        sub.b   d1,d0
        move.b  d0,(a0)+
        cmpa.l  #wm_pal+32,a0
        bne.s   .l                      ; (dalej wprost do wm_show)

; ----------------------------------------------------------------------
; wm_show - paleta robocza (wm_pal) na wyswietlacz z kolorem ekranu: COLOR00 = kolor 16 (backdrop SMS: rejestr VDP 7 -> kolor 16 palety
;   sprite'ow; ramka i lewa kolumna 8 px maja ten kolor, patrz tools/conv/worldmap.py backdrop_remap), reszta bez zmian; piksele tla o
;   indeksie 0 obrazu maja w obrazie indeks 18 (kolor 18 = kolor 0 w kazdym kroku rozjasniania i wygaszania). Przy czerni (kroki 0 i po
;   wygaszeniu) kolor 16 = 0, wiec ramka jest czarna.
;   Wyjscie : bez (przez screen_palette -> display_set_palette)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_show:
        lea     wm_pal,a0
        lea     wm_out,a1
        moveq   #32/4-1,d0
.c:     move.l  (a0)+,(a1)+
        dbf     d0,.c
        lea     wm_out,a0
        move.b  16(a0),(a0)             ; COLOR00 := kolor 16
        bra     screen_palette

; ----------------------------------------------------------------------
; wm_level_entry - wpis poziomu w tablicy poziomow (poziom > NLEV-1 -> ostatni)
;   Wejscie : d0.w = numer poziomu   Wyjscie: a0 = wpis {latka napisu.w, lista znacznika.w}   Niszczy: d0-d1/a1
; ----------------------------------------------------------------------
wm_level_entry:
        sub.w   wm_base,d0              ; numer poziomu w obrebie mapy (mapa 2: od poziomu 9)
        bpl.s   .nn
        moveq   #0,d0
.nn:    movea.l wm_data,a0
        move.w  WM_NLEV(a0),d1
        subq.w  #1,d1                   ; ostatni poziom tablicy
        cmp.w   d1,d0
        bls.s   .ok
        move.w  d1,d0
.ok:    andi.l  #$ffff,d0
        lsl.l   #2,d0                   ; * 4 (rozmiar wpisu)
        adda.l  d0,a0
        moveq   #0,d1
        movea.l wm_data,a1
        move.w  WM_LEVELS(a1),d1        ; przesuniecie tablicy poziomow
        adda.l  d1,a0
        rts

; ----------------------------------------------------------------------
; wm_zone - latka napisu strefy poziomu (LUT_level_titles 00:1209)
;   Wejscie : d0.w = numer poziomu   Wyjscie: a1 = latka (naglowek)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_zone:
        bsr.s   wm_level_entry          ; a0 = wpis poziomu
        moveq   #0,d0
        move.w  (a0),d0                 ; przesuniecie latki od poczatku pliku
        movea.l wm_data,a1
        adda.l  d0,a1
        rts

; ----------------------------------------------------------------------
; wm_marker - lista znacznika aktu poziomu (level_map_XX_chunks, LUT_level_map_info 00:0F4E): n.w, potem n x {latka stanu.w, czas.w};
;   po ostatnim wpisie znowu pierwszy (skok czas 0 w oryginale)
;   Wejscie : d0.w = numer poziomu   Wyjscie: a0 = lista albo 0 (poziom bez znacznika: akcje mapy, poza zakresem etapu)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_marker:
        bsr.s   wm_level_entry
        moveq   #0,d0
        move.w  2(a0),d0                ; przesuniecie listy (0 = brak)
        beq.s   .none
        movea.l wm_data,a0
        adda.l  d0,a0
        rts
.none:  suba.l  a0,a0
        rts

; ----------------------------------------------------------------------
; wm_marker_get - wpis listy znacznika
;   Wejscie : a0 = lista, d0.w = indeks wpisu (0..n-1)   Wyjscie: d0.l = adres latki stanu, d1.w = czas stanu w ramkach (> 0)   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
wm_marker_get:
        andi.l  #$ffff,d0
        lsl.l   #2,d0                   ; * 4 (wpis: latka.w, czas.w)
        lea     2(a0,d0.l),a0           ; za licznikiem n.w
        moveq   #0,d0
        move.w  (a0)+,d0
        add.l   wm_data,d0              ; adres bezwzgledny latki
        move.w  (a0),d1
        rts

; ----------------------------------------------------------------------
; wm_marker_n - liczba wpisow listy znacznika
;   Wejscie : a0 = lista   Wyjscie: d0.w = n   Niszczy: d0
; ----------------------------------------------------------------------
wm_marker_n:
        move.w  (a0),d0
        rts

; ----------------------------------------------------------------------
; wm_lives - latki cyfr zyc (render_world_map_sprites 00:0E86: dwie cyfry, kafle $80 + 2 * cyfra od (x, y) = ($28, $A7))
;   Wejscie : d0.w = liczba zyc (wiecej niz 99 obcinane do 99)
;   Wyjscie : d0.l = adres latki cyfry DZIESIATEK, d1.l = adres latki cyfry JEDNOSCI   Niszczy: d0-d1/a0-a1
;   Algorytm: dziesiatki = zycia / 10, jednosci = reszta (divu raz na ekran); tablica zyc: 10 latek dziesiatek, potem 10 latek jednosci.
; ----------------------------------------------------------------------
wm_lives:
        cmpi.w  #99,d0
        bls.s   .ok
        moveq   #99,d0
.ok:    andi.l  #$ffff,d0
        divu    #10,d0                  ; d0.w = dziesiatki, d0 gorne slowo = jednosci
        move.w  d0,d1                   ; d1.w = dziesiatki
        swap    d0                      ; d0.w = jednosci
        add.w   d1,d1
        add.w   d0,d0                   ; indeksy slow tablicy
        movea.l wm_data,a0
        movea.l a0,a1
        adda.w  WM_LIVES(a0),a1         ; a1 = tablica zyc (przesuniecie < 32 KiB)
        move.w  0(a1,d1.w),d1           ; przesuniecie latki dziesiatek
        move.w  20(a1,d0.w),d0          ; przesuniecie latki jednosci (druga polowa tablicy)
        andi.l  #$ffff,d1
        andi.l  #$ffff,d0
        add.l   a0,d1
        add.l   a0,d0
        exg     d0,d1                   ; d0 = dziesiatki, d1 = jednosci
        rts

; ======================================================================
; Robotnik w akcjach mapy (E1M; oryginal: @map_action_01..03 00:0DD9-00:0E6F, draw_current_world_map_sprite 00:0EDD, draw_sprite_string 00:350F)
;
; Mechanizm: BLITTER w buforze WYSWIETLANYM (mapa swiata to obraz + latki, sprite'ow sprzetowych nie ma). Dane (tools/conv/worldmap.py robo_bin,
; plik scr_robo.bin ZX0 'keep') rozpakowane do bufora scroll_clean (Chip, nieuzywany na mapie):
;   +0      5 ramek po 960 B: 32 wiersze x 5 planow x 3 slowa (2 slowa obrazu 32 px + slowo zerowe na przesuniecie); plan 4 = maska sprite'a
;   +4800   maska priorytetu tla NP: 192 wiersze x 36 B, bit 1 = sprite moze byc widoczny (brak piksela tla != 0 z atrybutem $10)
;   +11712  robocza maska widocznosci Mv (3 slowa x 32 wiersze, gesta)
; Jedna klatka (ramka akcji, zaraz po VBlanku, ZANIM wiazka dojdzie do obrazu - linia DIW_V0 = 76):
;   0. przywrocenie poprzedniego prostokata: kopia tlo -> wyswietlany (bufor TYLNY ma czyste tlo z screen_show), po planie 1 blit A->D ($09F0);
;   1. Mv = (maska Robotnika przesunieta o s px) AND NP  (A = plan 4 ramki z ASH = s i FWM = maska kolumn, B = NP, D = Mv; minterm $C0);
;   2. dla planu p = 0-4: D = Mv ? ramka_p przesunieta (BSH = s) : wyswietlany (A = Mv, B = ramka, C = D = wyswietlany; minterm $CA = AB + ~AC).
; Geometria: x ze znakiem, kolumna kafla c (8 px) jest pomijana, gdy x + 8c < 0 (draw_sprite_string: h != 0 -> cull) albo >= 256 (poza ekranem);
;   k0 = pierwsza widoczna kolumna (0-3), dw0 = k0 / 2 (pominiete slowa danych), FWM = $00FF przy nieparzystym k0, X = x + 16 dw0 (>= -8),
;   s = X & 15, xw = X >> 4 (>= -1; -1 = slowo przed ekranem: czytane/zapisywane, ale A = 0 wiec bez zmiany), wn = min(3 - dw0, 16 - xw) slow.
;   Linia obrazu = y + 1 (SMS), wiersze dolne obciete do 192. Koszt ramki: 11 blitow po ok. 100-130 slotow x 4 = ok. 20 linii rastra.
; ======================================================================
WR_FRAME_B      equ 960                 ; rozmiar ramki
WR_NP_OFF       equ 5*WR_FRAME_B        ; maska priorytetu
WR_TMP_OFF      equ WR_NP_OFF+192*36    ; robocza maska widocznosci
WR_NP_STRIDE    equ 36

; ----------------------------------------------------------------------
; wm_robo_init - rozpakowuje scr_robo.bin do scroll_clean (bufor Chip trzeci, na mapie nieuzywany) i zeruje stan przywracania
;   Wejscie : a0 = strumien ZX0 (pamiec ogolna)   Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
wm_robo_init:
        lea     scroll_clean,a1
        movea.l SB_BASE(a1),a1
        bsr     zx0_decompress          ; a0 = zrodlo, a1 = cel (po powrocie a1 za danymi)
        clr.w   wr_rh                   ; nic nie narysowano
        rts

; ----------------------------------------------------------------------
; wm_patch_back - kopiuje latke (naglowek yrow.w, xbyte.w, w.w, h.w, dane: wiersz po wierszu 5 planow po w bajtow) do bufora TYLNEGO CPU-em, bez straznika
;   rastra (bufor tylny nie jest wyswietlany). Potrzebne, bo wm_robo_draw przywraca tlo z bufora tylnego, a napis strefy, cyfry zyc i znaczniki
;   kopiuje title_patch_a1 tylko do wyswietlanego: bez tego Robotnik kasowalby latki, ktore przecina.
;   Wejscie : a1 = naglowek latki (adres parzysty)   Niszczy: d0-d1/a0-a1 (d2-d3/a2 zachowane)
; ----------------------------------------------------------------------
wm_patch_back:
        movem.l d2-d3/a2,-(sp)
        moveq   #0,d1
        move.w  (a1)+,d1                ; yrow
        mulu    #SCR_ROW_BYTES,d1
        moveq   #0,d0
        move.w  (a1)+,d0                ; xbyte
        add.l   d0,d1
        move.w  (a1)+,d2                ; w
        move.w  (a1)+,d3                ; h
        movea.l disp_back_sb,a0
        movea.l SB_BASE(a0),a0
        adda.l  d1,a0                   ; a0 = wiersz docelowy w buforze tylnym
        subq.w  #1,d2
        subq.w  #1,d3
.row:   movea.l a0,a2
        moveq   #SCR_PLANES-1,d1
.pl:    move.w  d2,d0
.by:    move.b  (a1)+,(a2)+
        dbf     d0,.by
        lea     SCR_PLANE_STEP(a2),a2   ; nastepny plan: +36 od poczatku planu
        suba.w  d2,a2
        subq.l  #1,a2
        dbf     d1,.pl
        lea     SCR_ROW_BYTES(a0),a0
        dbf     d3,.row
        movem.l (sp)+,d2-d3/a2
        rts

; ----------------------------------------------------------------------
; wm_robo_clear - przywraca tlo pod ostatnim Robotnikiem (akcja przerwana albo skonczona w miejscu, w ktorym nie ma znacznika)
;   Wejscie : a6 = CUSTOM   Niszczy: d0-d2/a0-a1
; ----------------------------------------------------------------------
wm_robo_clear:
        moveq   #-1,d0
        moveq   #0,d1
        moveq   #0,d2
        ; (dalej wm_robo_draw z ramka -1: tylko przywrocenie)

; ----------------------------------------------------------------------
; wm_robo_draw - przywraca poprzedni prostokat i rysuje Robotnika (patrz opis mechanizmu wyzej)
;   Wejscie : d0.w = ramka (0-4) albo -1 (tylko przywrocenie), d1.w = x (ze znakiem), d2.w = y (>= 0), a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d2/a0-a1 (d3-d7/a2-a5 zachowane)
; ----------------------------------------------------------------------
wm_robo_draw:
        movem.l d3-d7/a2-a5,-(sp)
        move.w  d0,wr_frame
        move.w  d1,wr_x
        move.w  d2,wr_y
        bsr     blitq_exclusive         ; kolejka pusta, blitter wolny, bez przerwan BLIT az do _end
        lea     scroll_clean,a5
        movea.l SB_BASE(a5),a5          ; a5 = baza danych Robotnika
        movea.l disp_front_sb,a3
        movea.l SB_BASE(a3),a3          ; a3 = bufor wyswietlany
        movea.l disp_back_sb,a2
        movea.l SB_BASE(a2),a2          ; a2 = bufor tylny (czyste tlo)
        ; --- 0. przywrocenie poprzedniego prostokata (wr_rtop, wr_rw0, wr_rwn, wr_rh) ---
        move.w  wr_rh,d4
        beq.s   .norest
        move.w  wr_rtop,d0
        mulu    #SCR_ROW_BYTES,d0
        move.w  wr_rw0,d1
        add.w   d1,d1
        ext.l   d1
        add.l   d1,d0                   ; d0 = offset lewego gornego rogu w planie 0
        move.w  wr_rwn,d1               ; szerokosc (slowa)
        move.w  d1,d2
        add.w   d2,d2
        neg.w   d2
        add.w   #SCR_ROW_BYTES,d2       ; d2 = modulo = 180 - 2 * szerokosc
        lsl.w   #6,d4
        or.w    d1,d4                   ; d4 = BLTSIZE
        move.w  #$09F0,BLTCON0(a6)      ; A -> D
        move.w  #0,BLTCON1(a6)
        move.l  #$ffffffff,BLTAFWM(a6)  ; FWM i LWM
        move.w  d2,BLTAMOD(a6)
        move.w  d2,BLTDMOD(a6)
        moveq   #5-1,d3
.rp:    WAITBLIT
        lea     (a2,d0.l),a0
        move.l  a0,BLTAPTH(a6)
        lea     (a3,d0.l),a1
        move.l  a1,BLTDPTH(a6)
        move.w  d4,BLTSIZE(a6)
        add.l   #SCR_PLANE_STEP,d0
        dbf     d3,.rp
        clr.w   wr_rh
.norest:
        tst.w   wr_frame
        bmi     .end                    ; tylko przywrocenie
        ; --- geometria ---
        move.w  wr_y,d3
        addq.w  #1,d3                   ; d3 = pierwsza linia obrazu
        cmpi.w  #SCR_VIS_H,d3
        bge     .end                    ; poza dolna krawedzia (wiersz 0 sprite'a ukryty; draw_sprite_string: y >= $C0 konczy rysowanie)
        move.w  #SCR_VIS_H,d4
        sub.w   d3,d4                   ; wiersze do dolu ekranu
        cmpi.w  #32,d4
        ble.s   .hok
        moveq   #32,d4                  ; d4 = h
.hok:   move.w  wr_x,d5
        cmpi.w  #256,d5
        bge     .end                    ; wszystkie kolumny poza prawa krawedzia
        moveq   #0,d6                   ; d6 = k0 (pierwsza widoczna kolumna kafli)
        tst.w   d5
        bge.s   .xp
        move.w  d5,d0
        neg.w   d0
        addq.w  #7,d0
        lsr.w   #3,d0                   ; k0 = ceil(-x / 8): kolumny z x + 8c < 0 pominiete
        move.w  d0,d6
        cmpi.w  #4,d6
        bge     .end                    ; wszystkie 4 kolumny poza lewa krawedzia
.xp:    move.w  d6,d7
        lsr.w   #1,d7                   ; d7 = dw0 (pominiete slowa danych)
        move.w  #$ffff,d2               ; d2 = FWM
        btst    #0,d6
        beq.s   .fw
        move.w  #$00ff,d2               ; nieparzyste k0: w pierwszym slowie pominieta kolumna wysoka
.fw:    move.w  d7,d0
        lsl.w   #4,d0
        add.w   d0,d5                   ; d5 = X = x + 16 dw0
        move.w  d5,d1
        andi.w  #15,d1                  ; d1 = s
        asr.w   #4,d5                   ; d5 = xw
        cmpi.w  #16,d5
        bge     .end
        moveq   #3,d0
        sub.w   d7,d0                   ; 3 - dw0
        moveq   #16,d6
        sub.w   d5,d6                   ; 16 - xw
        cmp.w   d6,d0
        ble.s   .wn
        move.w  d6,d0
.wn:    ; d0 = wn, d1 = s, d2 = FWM, d3 = top, d4 = h, d5 = xw, d7 = dw0
        add.w   d7,d7                   ; d7 = 2 * dw0 (bajty)
        move.w  d4,d6
        lsl.w   #6,d6
        or.w    d0,d6
        move.w  d6,wr_size              ; BLTSIZE
        move.w  d0,d6
        add.w   d6,d6                   ; d6 = 2 * wn (bajty)
        ; zapamietaj prostokat do przywrocenia w nastepnej klatce (slowa >= 0)
        move.w  d3,wr_rtop
        move.w  d4,wr_rh
        move.w  d5,d4                   ; (d4 = h nie jest juz potrzebne, wr_rh zapisane; BLTSIZE w wr_size)
        move.w  d0,wr_rwn
        tst.w   d4
        bge.s   .rw0
        subq.w  #1,wr_rwn               ; slowo -1 nie jest przywracane (przed ekranem)
        moveq   #0,d4
.rw0:   move.w  d4,wr_rw0
        ; --- 1. Mv = (plan 4 ramki przesuniety) AND NP -> robocza maska ---
        move.w  wr_frame,d0
        mulu    #WR_FRAME_B,d0
        lea     (a5,d0.l),a4            ; a4 = ramka
        adda.w  d7,a4                   ; + 2 * dw0 (bajty)
        move.w  d3,d0
        mulu    #WR_NP_STRIDE,d0
        move.w  d5,d4
        add.w   d4,d4
        ext.l   d4
        add.l   d4,d0
        lea     WR_NP_OFF(a5),a0        ; (indeks z przesunieciem 8-bitowym nie pomiesci WR_NP_OFF: osobne dodanie)
        adda.l  d0,a0                   ; B = NP + top * 36 + 2 * xw (xw = -1: slowo przed wierszem, nieszkodliwe)
        lea     24(a4),a1               ; A = plan 4 ramki (maska Robotnika)
        lea     WR_TMP_OFF(a5),a5       ; a5 = robocza maska Mv (baza danych niepotrzebna dalej: a4 = ramka)
        WAITBLIT
        move.w  d1,d0
        lsl.w   #8,d0
        lsl.w   #4,d0
        or.w    #$0dc0,d0               ; USEA | USEB | USED, minterm A & B, ASH = s
        move.w  d0,BLTCON0(a6)
        move.w  #0,BLTCON1(a6)
        move.w  d2,BLTAFWM(a6)
        move.w  #$ffff,BLTALWM(a6)
        move.l  a1,BLTAPTH(a6)
        move.l  a0,BLTBPTH(a6)
        move.l  a5,BLTDPTH(a6)
        move.w  #30,d0
        sub.w   d6,d0
        move.w  d0,BLTAMOD(a6)          ; 30 - 2 wn
        move.w  #WR_NP_STRIDE,d0
        sub.w   d6,d0
        move.w  d0,BLTBMOD(a6)          ; 36 - 2 wn
        move.w  #0,BLTDMOD(a6)
        move.w  wr_size,BLTSIZE(a6)
        ; --- 2. piec planow: D = Mv ? ramka_p przesunieta : wyswietlany ---
        move.w  #SCR_ROW_BYTES,d0
        sub.w   d6,d0                   ; 180 - 2 wn
        move.w  d3,d4
        mulu    #SCR_ROW_BYTES,d4
        move.w  d5,d2
        add.w   d2,d2
        ext.l   d2
        add.l   d2,d4                   ; d4 = offset w planie 0 wyswietlanego: top * 180 + 2 xw
        move.w  d1,d2
        lsl.w   #8,d2
        lsl.w   #4,d2                   ; d2 = BLTCON1: BSH = s
        move.w  #30,d3
        sub.w   d6,d3                   ; d3 = modulo B = 30 - 2 wn
        moveq   #0,d5                   ; d5 = plan * 6 (przesuniecie w ramce)
        moveq   #5-1,d7
        WAITBLIT
        move.w  #$0fca,BLTCON0(a6)
        move.w  d2,BLTCON1(a6)
        move.l  #$ffffffff,BLTAFWM(a6)
        move.w  #0,BLTAMOD(a6)
        move.w  d3,BLTBMOD(a6)
        move.w  d0,BLTCMOD(a6)
        move.w  d0,BLTDMOD(a6)
        movea.l a5,a2                   ; a2 = Mv
        move.l  d4,d1                   ; d1 = offset planu 0
.pl:    WAITBLIT
        move.l  a2,BLTAPTH(a6)
        lea     (a4,d5.w),a0            ; B = ramka, plan p (+6 p)
        move.l  a0,BLTBPTH(a6)
        lea     (a3,d1.l),a0
        move.l  a0,BLTCPTH(a6)
        move.l  a0,BLTDPTH(a6)
        move.w  wr_size,BLTSIZE(a6)
        addq.w  #6,d5
        add.l   #SCR_PLANE_STEP,d1
        dbf     d7,.pl
.end:   bsr     blitq_exclusive_end
        movem.l (sp)+,d3-d7/a2-a5
        rts

        section bss,bss
        even
wr_frame:       ds.w    1               ; Robotnik: parametry biezacej klatki
wr_x:           ds.w    1
wr_y:           ds.w    1
wr_size:        ds.w    1               ; BLTSIZE (h << 6 | wn)
wr_rtop:        ds.w    1               ; prostokat do przywrocenia: pierwsza linia, pierwsze slowo (>= 0), szerokosc (slowa), wysokosc (0 = nic)
wr_rw0:         ds.w    1
wr_rwn:         ds.w    1
wr_rh:          ds.w    1
wm_data:        ds.l    1               ; biezaca mapa (map.bin albo map2.bin, wm_select)
wm_data1:       ds.l    1               ; map.bin
wm_data2:       ds.l    1               ; map2.bin
wm_base:        ds.w    1               ; pierwszy poziom biezacej mapy (0 albo 9)
wm_pal:         ds.b    32              ; paleta robocza SMS (--BBGGRR)
wm_out:         ds.b    32              ; kopia do wyswietlenia (kolor 0 := kolor 16)
