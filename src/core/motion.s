; =====================================================================
; motion.s - ruch obiektu i kolizje z mapa blokow (wspolne dla Sonica i obiektow) - WP-R3
;
; Przeklad return_from_objfunc 00:32E2-00:34E5 oraz get_obj_level_tile_ptr_in_ram 00:36F9 (wszystkie szerokosci
; ukladu 256/128/64/32/16, etykiety @width_* 00:37B3/00:370F/00:373B/00:3764/00:378A) z gry SMS (dezasemblacja
; s1smsdisasm-gm; nazwy etykiet i adresy tylko jako odnosniki, kod napisany od nowa).
; Czesc od 00:34E6 (pozycja ekranowa, draw_sprite_string) to rysowanie - WP-R6 (obj/dispatch.s).
;
; KONWENCJA (plan-rdzen.md 3.1): a2 = IX (rekord obiektu, natywny 32 B), a5 = baza stanu, a4 nieuzywany
;   (tablice kolizji BE: core_tabs.bin; wskaznik nat_tabs_ptr(a5) ustawia core_bind; obj_motion kopiuje go raz
;   do a3 i dalej uzywa lea TABS_x(a3),an - taniej niz LEA_TABS (24 cykle) przy kazdym dostepie).
;   Procedury wewnetrzne niszcza d0-d7/a0-a1/a3 (a2/a4/a5 zachowane), chyba ze naglowek mowi inaczej.
;
; MAPA REJESTROW w obj_motion (odpowiedniki Z80):
;   d1.w = BC (przesuniecie X punktu testu, B = 0)      d2.w = DE (przesuniecie Y punktu testu, D = 0)
;   d3.w = HL (wspolrzedna punktu testu)                d4.w = adres tablicy profili (bajtowy offset)
;   d5.b = przesuniecie krawedzi powierzchni (ze znakiem, $80 = brak)   d6.l = wspolczynnik slizgu << 8
;
; STAN POZA REKORDEM po wyjsciu (porownywany przez harness): tmp_02/tmp_03 = przesuniecie ostatniego
;   punktu testu (tmp_03 = 0), tmp_06 = typ kolizji (flagi bloku & $3F) ostatnio odczytanego bloku.
;
; PUNKT TESTU spoza ukladu (decyzja R-2, plan-rdzen.md 8): przesuniecie w ukladzie liczone 16-bitowo jak w oryginale
;   (adres SMS = $C000 + przesuniecie, przesuniecie = wiersz * szerokosc + kolumna, wiersz obciety jak w oryginale:
;   256 - 8 bitow, 128 - 9, 64 - 10, 32 - 11, 16 - 11 bitow). Przesuniecie 0-4095 = uklad, $FC00-$FFFF (y ujemne) =
;   1 KiB wierszy ROM tuz PRZED buforem ukladu (layout_ptr - 1024), pozostale (4096-$FBFF: tam oryginal czyta zmienne
;   gry albo ROM) -> blok 0 i licznik dbg_oob + 1 (bramki wymagaja dbg_oob = 0). Kolumna jest ZAWSZE 8-bitowa (nie jest
;   ucinana do szerokosci): kolumna >= szerokosc czyta nastepny wiersz, jak w oryginale.
;
; DANE: tablice kolizji (core_tabs.bin, BE, ok. 3,2 KiB) NIE sa wlaczone do kodu: adres podaje core_bind (nat_tabs_ptr),
;   dostep przez a3 = nat_tabs_ptr(a5), lea TABS_x(a3),an (offsety TABS_* w include/gen/coredata.i). Zawiera: wspolczynniki zjazdu
;   pion/poziom, magnes Y, wskazniki i profile kolizji (4 tablice x 64 typy) i granice aktywacji (wspolne dla poziomow).
;   Flagi blokow strefy (256 B) sa w DANYCH POZIOMU: nat_flags_ptr(a5) = LV_FLAGS biezacego poziomu (core_bind_level).
;   Plik powstaje w build/core przez tools/core/pack_coredata.py.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "gen/coredata.i"

        xdef    obj_motion
        xdef    obj_tile_ptr
        xdef    obj_tile_type

; bajtowe przesuniecia 4 tablic wskaznikow profili w TABS_PROF_PTRS (4 x 64 slowa BE = 128 B kazda).
; Kolejnosc jak w ROM: 01:4020, 01:411E, 01:41EC, 01:448A. Nazwy etykiet oryginalu bywaja odwrocone,
; ponizsze nazwy opisuja ZNACZENIE wg kodu (kierunek pchniecia obiektu przez blok).
MOT_PROF_RIGHT  equ     0*128           ; 01:4020 push_right: obiekt jedzie w LEWO (Vx < 0), pchniecie w prawo
MOT_PROF_LEFT   equ     1*128           ; 01:411E push_left : obiekt jedzie w PRAWO (Vx >= 0), pchniecie w lewo
MOT_PROF_DOWN   equ     2*128           ; 01:41EC push_down : obiekt leci W GORE (Vy < 0), pchniecie w dol
MOT_PROF_UP     equ     3*128           ; 01:448A push_up   : obiekt opada (Vy >= 0), pchniecie w gore

        section code,code

; ---------------------------------------------------------------------
; obj_motion - ruch obiektu o jeden tick i kolizje z mapa blokow
;   Wejscie : a2 = rekord obiektu (IX), a5 = baza stanu
;   Wyjscie : OB_X, OB_Y, OB_VX, OB_VY (gdy kolizja), OB_FLAGS b6 (kolizja pozioma) i b7 (na ziemi),
;             tmp_02, tmp_03, tmp_06 (patrz naglowek pliku); a2 bez zmian
;   Niszczy : d0-d6, a0-a1, a3, flagi
;   Oryginal: return_from_objfunc 00:32E2-00:34E5 (do 00:34E6 - dalej rysowanie, WP-R6)
;   Koszt   : liczba instrukcji z harnessu (min 7 / srednio ok. 100 / maks ok. 150); w cyklach 68000 szacunek
;             ok. 11 cykli na instrukcje: min ok. 80 (obiekt bez kolizji z mapa, b5), typowo ok. 1000 (dwa
;             odczyty bloku bez trafienia), maks ok. 1700 (obie kolizje z poslizgiem). Szczegoly w raporcie WP-R3.
;   a3 = nat_tabs_ptr(a5) po wejsciu (obj_profile i obj_tile_type wymagaja a3).
; Algorytm:
;   1. X += Vx, Y += Vy (24 bity: add.l na polach wyrownanych do lewej zawija i przenosi jak add/adc/adc).
;   2. Gdy OB_FLAGS b5 (bez kolizji z mapa) - koniec.
;   3. Kolizja pozioma: punkt testu na srodku bocznej krawedzi w kierunku ruchu (x + 0 albo x + szerokosc,
;      y + wysokosc/2). Typ bloku -> profil kolizji (32 B) -> przesuniecie krawedzi powierzchni dla wiersza
;      punktu. Jesli punkt wszedl za powierzchnie: X = poczatek bloku + przesuniecie - przesuniecie punktu,
;      Vx = 0, Vy += wspolczynnik zjazdu typu, flaga b6.
;   4. Kolizja pionowa: analogicznie (x + szerokosc/2, y + 0 albo y + wysokosc); dodatkowo "magnes Y"
;      przyciaga do powierzchni z kilku pikseli; przy opadaniu flaga b7 (na ziemi); Vy = 0, Vx += zjazd.
; ---------------------------------------------------------------------
obj_motion:
        ; --- 00:32E2 X += Vx: pole p24 = piksele.w, sub.b, 0.b -> jedno dodawanie 32-bitowe ---
        move.l  OB_VX(a2),d0
        add.l   d0,OB_X(a2)             ; bajt wyrownania = 0 + 0, przeniesienie z hi odrzucone (24-bit)
        ; --- 00:32FF Y += Vy ---
        move.l  OB_VY(a2),d0
        add.l   d0,OB_Y(a2)
        ; --- 00:331C bit 5,(ix+24): obiekt bez kolizji z mapa (np. umierajacy Sonic) -> koniec ---
        btst    #5,OB_FLAGS(a2)
        bne     .done
        ; szerokosc ukladu 256/128/64/32/16 obsluguje obj_tile_ptr (dawna zaslepka TODO 108 usunieta w E0-C)
        movea.l nat_tabs_ptr(a5),a3     ; a3 = core_tabs.bin (raz na wywolanie; dalej lea TABS_x(a3),an)

; =====================================================================
; Kolizja pozioma (00:3323-00:33F5)
; =====================================================================
        ; DE = (0, wysokosc / 2): punkt testu na srodku boku (srl e)
        moveq   #0,d2
        move.b  OB_H(a2),d2
        lsr.b   #1,d2
        ; bit 7,(ix+8): KIERUNEK wg bitu 7 bajtu lo pikseli Vx (nie wg znaku calej predkosci!).
        ; Vx >= 0 (b7 = 0): punkt na PRAWYM boku (C = szerokosc), tablica 01:411E (nazwana push_left);
        ; Vx <  0 (b7 = 1): punkt na LEWYM boku (C = 0),         tablica 01:4020 (nazwana push_right).
        moveq   #0,d1
        btst    #7,OB_VX+1(a2)
        bne.s   .h_neg
        move.b  OB_W(a2),d1             ; C = szerokosc
        move.w  #MOT_PROF_LEFT,d4
        bra.s   .h_tab
.h_neg:
        moveq   #MOT_PROF_RIGHT,d4      ; C = 0 (MOT_PROF_RIGHT = 0)
.h_tab:
        move.b  d1,tmp_02(a5)           ; ld (tmp_02),bc: tmp_02 = C, tmp_03 = B = 0
        clr.b   tmp_03(a5)
        bclr    #6,OB_FLAGS(a2)         ; res 6,(ix+24): kasowanie flagi kolizji poziomej
        bsr     obj_tile_type           ; d0.w = tmp_06 = typ bloku pod (x + C, y + wys/2), Z = 1 gdy 0
        beq     .h_skip                 ; typ 0 = blok przepuszcza (00:3368)
        bsr     obj_profile             ; a1 = profil [tablica d4][typ]; niszczy d0
        ; przesuniecie krawedzi dla wiersza punktu: profil[(y lo + wys/2) & 31] (00:3378)
        move.b  OB_Y+1(a2),d3
        add.b   d2,d3
        and.w   #$1F,d3
        move.b  (a1,d3.w),d5
        cmp.b   #$80,d5                 ; $80 = w tym wierszu bloku brak powierzchni
        beq     .h_skip
        ; HL = X (piksele) + BC = wspolrzedna X punktu testu (00:338D)
        move.w  OB_X(a2),d3
        add.w   d1,d3
        ; bit 7,(ix+9): kierunek wg znaku bajtu hi Vx (00:3398). Porownanie (x punktu & 31) z przesunieciem:
        btst    #7,OB_VX(a2)
        bne.s   .h_left
        ; Vx >= 0: przesuniecie ujemne -> zawsze kolizja; inaczej kolizja, gdy (x & 31) >= przesuniecie
        ; (Z80: cp e / jr nc apply - brak pozyczki; 68k: cmp.b d5,d0 / bhs - ten sam warunek d0 >= d5)
        tst.b   d5
        bmi.s   .h_apply                ; and a / jp m
        move.b  d3,d0
        and.b   #$1F,d0
        cmp.b   d5,d0
        bhs.s   .h_apply
        bra     .h_skip
.h_left:
        ; Vx < 0: przesuniecie ujemne -> kolizja; inaczej kolizja, gdy (x & 31) < przesuniecie
        ; (Z80: cp e / jr nc skip - pomin przy A >= E)
        tst.b   d5
        bmi.s   .h_apply
        move.b  d3,d0
        and.b   #$1F,d0
        cmp.b   d5,d0
        bhs     .h_skip
.h_apply:                               ; @apply_horizontal_clamping 00:33B5
        bset    #6,OB_FLAGS(a2)         ; set 6,(ix+24): kolizja pozioma
        ; X = (HL & $FFE0) + przesuniecie (ze znakiem) - BC; subpiksel bez zmian (00:33B9)
        and.w   #$FFE0,d3               ; ld a,l / and $E0 / ld l,a: maska tylko mlodszego bajtu
        ext.w   d5                      ; DE = rozszerzony znak przesuniecia
        add.w   d5,d3
        sub.w   d1,d3                   ; and a / sbc hl,bc
        move.w  d3,OB_X(a2)
        ; Vx = 0; Vy += sext(LUT_horizontal_vslide_factors[typ]) (24 bity) (00:33C7)
        moveq   #0,d0
        move.b  tmp_06(a5),d0
        lea     TABS_HSLIDE(a3),a1    ; 00:3FBF (nazwa w dezasemblacji: ..._VESTIGIAL)
        move.b  (a1,d0.w),d6
        ext.w   d6
        ext.l   d6
        lsl.l   #8,d6                   ; wartosc ze znakiem wyrownana do lewej (sub, lo, hi)
        clr.l   OB_VX(a2)               ; ld (ix+7),d / (ix+8),d / (ix+9),d
        add.l   d6,OB_VY(a2)            ; add hl,bc / adc a,(ix+12)
.h_skip:                                ; @skip_horizontal_clamping 00:33F6

; =====================================================================
; Kolizja pionowa (00:33F6-00:34E5)
; =====================================================================
        ; BC = (0, szerokosc / 2): punkt testu na srodku dolnego/gornego boku (srl c)
        moveq   #0,d1
        move.b  OB_W(a2),d1
        lsr.b   #1,d1
        ; bit 7,(ix+11): znak Vy na bajcie lo pikseli (00:33F9).
        ; Vy >= 0 (opadanie): E = wysokosc (dolny bok), tablica 01:448A (push_up);
        ; Vy <  0 (wznoszenie): E = 0 (gorny bok),      tablica 01:41EC (push_down).
        moveq   #0,d2
        btst    #7,OB_VY+1(a2)
        bne.s   .v_up
        move.b  OB_H(a2),d2             ; E = wysokosc
        move.w  #MOT_PROF_UP,d4
        bra.s   .v_tab
.v_up:
        move.w  #MOT_PROF_DOWN,d4       ; E = 0
.v_tab:
        move.b  d2,tmp_02(a5)           ; ld (tmp_02),de: tmp_02 = E, tmp_03 = D = 0
        clr.b   tmp_03(a5)
        bclr    #7,OB_FLAGS(a2)         ; res 7,(ix+24): kasowanie flagi "na ziemi"
        bsr     obj_tile_type
        beq     .done                   ; typ 0 -> @skip_vertical_and_all_clamping (00:3440)
        bsr     obj_profile
        ; przesuniecie dla kolumny punktu: profil[(x lo + szer/2) & 31] (00:3450)
        move.b  OB_X+1(a2),d3
        add.b   d1,d3
        and.w   #$1F,d3
        move.b  (a1,d3.w),d5
        cmp.b   #$80,d5                 ; brak powierzchni w tej kolumnie bloku
        beq     .done
        ; HL = Y (piksele) + DE = wspolrzedna Y punktu testu (00:3465)
        move.w  OB_Y(a2),d3
        add.w   d2,d3
        ; bit 7,(ix+12): kierunek wg znaku bajtu hi Vy (00:3470)
        btst    #7,OB_VY(a2)
        bne.s   .v_upcmp
        ; Vy >= 0: przesuniecie ujemne -> kolizja (bez flagi "na ziemi"); inaczej kolizja, gdy
        ; (y & 31) + magnes[typ] >= przesuniecie (8-bit z zawinieciem); wtedy b7 = na ziemi (00:347A)
        tst.b   d5
        bmi.s   .v_apply
        move.b  d3,d0
        and.b   #$1F,d0
        moveq   #0,d6
        move.b  tmp_06(a5),d6
        lea     TABS_YMAGNET(a3),a0   ; 00:3FF0 (16 B w banku 0, dalej od poczatku banku 1 - juz sklejone)
        add.b   (a0,d6.w),d0            ; add a,(hl): dodawanie 8-bitowe
        cmp.b   d5,d0                   ; cp c
        blo     .done                   ; jr c skip
        bset    #7,OB_FLAGS(a2)         ; set 7,(ix+24): stoi na powierzchni
        bra.s   .v_apply
.v_upcmp:
        ; Vy < 0: przesuniecie ujemne -> kolizja; inaczej kolizja, gdy (y & 31) + magnes < przesuniecie
        ; (Z80: jr nc skip); flagi "na ziemi" nie ustawia (uderzenie w sufit) (00:3493)
        tst.b   d5
        bmi.s   .v_apply
        move.b  d3,d0
        and.b   #$1F,d0
        moveq   #0,d6
        move.b  tmp_06(a5),d6
        lea     TABS_YMAGNET(a3),a0
        add.b   (a0,d6.w),d0
        cmp.b   d5,d0
        bhs     .done
.v_apply:                               ; @apply_vertical_clamping 00:34A9
        ; Y = (HL & $FFE0) + przesuniecie (ze znakiem) - DE; subpiksel Y bez zmian
        and.w   #$FFE0,d3
        ext.w   d5
        add.w   d5,d3
        sub.w   d2,d3                   ; and a / sbc hl,de
        move.w  d3,OB_Y(a2)
        ; Vy = 0; Vx += sext(LUT_vertical_hslide_factors[typ]) (24 bity) - zjazd po zboczu (00:34B7)
        moveq   #0,d0
        move.b  tmp_06(a5),d0
        lea     TABS_VSLIDE(a3),a1    ; 00:3F90
        move.b  (a1,d0.w),d6
        ext.w   d6
        ext.l   d6
        lsl.l   #8,d6
        clr.l   OB_VY(a2)
        add.l   d6,OB_VX(a2)
.done:                                  ; @skip_vertical_and_all_clamping 00:34E6 - dalej rysowanie (WP-R6)
        rts

; ---------------------------------------------------------------------
; obj_profile - adres profilu kolizji (32 B) dla typu bloku
;   Wejscie : d0.w = typ kolizji (0-63, czysty), d4.w = bajtowy offset tablicy wskaznikow (MOT_PROF_*), a3 = nat_tabs_ptr
;   Wyjscie : a1 = profil (32 B: przesuniecie krawedzi powierzchni ze znakiem, $80 = brak powierzchni)
;   Niszczy : d0, a1.  Koszt: 12 instrukcji, ok. 100 cykli
;   Oryginal: 00:336E-00:3377 i 00:3446-00:344F (hl = tablica + typ * 2, potem wskaznik z tablicy)
;   Wskazniki w core_tabs.bin to bajtowe offsety wzgledem TABS_PROFILES (BE), zamiast adresow SMS w banku 1.
; ---------------------------------------------------------------------
obj_profile:
        add.w   d0,d0                   ; typ * 2 (slowa)
        add.w   d4,d0                   ; + tablica
        lea     TABS_PROF_PTRS(a3),a1
        move.w  (a1,d0.w),d0            ; offset profilu (parzysty, < 1888 = TABS_NPROFILES * 32 - 32)
        lea     TABS_PROFILES(a3),a1
        lea     (a1,d0.w),a1
        rts

; ---------------------------------------------------------------------
; obj_tile_type - typ kolizji bloku pod punktem testu obiektu
;   Wejscie : a2 = obiekt, a5 = stan, d1.w = BC (przesuniecie X punktu), d2.w = DE (przesuniecie Y punktu), a3 = nat_tabs_ptr
;   Wyjscie : d0.w = tmp_06 = flagi_bloku & $3F (zapisane tez do tmp_06(a5)); Z = 1 gdy typ 0 (przepuszcza)
;   Niszczy : d0, d3, a0, a1 (d1, d2, d4, a3 zachowane).  Koszt: ok. 200 cykli (z obj_tile_ptr)
;   Oryginal: 00:3349-00:3368 i 00:3421-00:3440 (call get_obj_level_tile_ptr_in_ram, flagi bloku z
;             PTRLUT_level_tile_flags[g_tile_flags_index] - tu LV_FLAGS poziomu przez nat_flags_ptr)
; ---------------------------------------------------------------------
obj_tile_type:
        bsr     obj_tile_ptr            ; a0 = bajt ukladu (numer bloku)
        moveq   #0,d0
        move.b  (a0),d0                 ; ld e,(hl) / ld d,0
        movea.l nat_flags_ptr(a5),a1    ; LV_FLAGS biezacego poziomu (256 B, indeks = numer bloku)
        move.b  (a1,d0.w),d0            ; flagi bloku
        and.w   #$3F,d0                 ; typ kolizji; flaga Z dla wolajacego (and $3F)
        move.b  d0,tmp_06(a5)           ; move.b nie zmienia Z (ustawia wg d0 = to samo)
        rts

; ---------------------------------------------------------------------
; obj_tile_ptr - wskaznik bajtu ukladu poziomu pod punktem obiektu (szerokosc ukladu 256/128/64/32/16)
;   Wejscie : a2 = obiekt, a5 = stan, d1.w = BC (przesuniecie X), d2.w = DE (przesuniecie Y); g_level_width = 256/128/64/32/16
;   Wyjscie : a0 = adres bloku w buforze ukladu (layout_ptr + przesuniecie)
;   Niszczy : d0, d3, a0 (d1, d2 zachowane), flagi
;   Oryginal: get_obj_level_tile_ptr_in_ram 00:36F9 (@width_256 00:37B3, @width_128 00:370F, @width_64 00:373B, @width_32 00:3764,
;             @width_16 00:378A; oryginal rozpoznaje szerokosc po MLODSZYM bajcie g_level_width, inna niz 80/40/20/10 = 256):
;             kolumna = ((X + BC) >> 5) & $FF; Y' = Y + DE; przesuniecie = (zalezne od szerokosci) + kolumna, 16-bitowo:
;               256: (Y' << 3) & $FF00     128: (Y' << 2) & $FF80     64: (Y' << 1) & $FFC0
;                32: Y' & $FFE0             16: (Y' >> 1) & $FFF0   (czyli wiersz * szerokosc, wiersz obciety jak w oryginale)
;   Poza ukladem (R-2): przesuniecie $FC00-$FFFF = wiersze ROM przed buforem (ujemne y) - zwykly odczyt layout_ptr - n;
;   4096-$FBFF -> wskazanie na blok 0 (oob_block) i dbg_oob + 1 (nasycany na 255).
;   Koszt (cykle 68000): szerokosc 256 (najczestsza, 1. galaz): ok. 150 (bez zmian wzgledem wersji tylko-256: kolejnosc
;   lsr/and/cmp/lsl zastapiona lsl/and/add/cmp); 128: +28, 64: +56, 32: +84, 16: +96 (kolejne cmpi.w mem).
;   UWAGA dla wolajacych: a0 jest tylko do ODCZYTU poza wierszami ukladu (oob_block w kodzie, wiersze ujemne = kopia ROM) -
;   wolajacy piszacy przez wskaznik (most 01:5881, pierscienie 01:4C2E) musi to sprawdzic przed zapisem.
; ---------------------------------------------------------------------
obj_tile_ptr:
        move.w  OB_X(a2),d0             ; X piksele
        add.w   d1,d0                   ; + BC
        lsr.w   #5,d0
        and.w   #$00FF,d0               ; kolumna (8 bitow, jak trzy rl h w oryginale)
        move.w  OB_Y(a2),d3             ; Y piksele (hi:lo)
        add.w   d2,d3                   ; + DE
        cmp.w   #256,g_level_width(a5)
        bne.s   .narrow
        lsl.w   #3,d3                   ; rlca/rl h x3: wiersz (bity 5..12) na starszy bajt = wiersz * 256
        and.w   #$FF00,d3
.add:   add.w   d0,d3                   ; + kolumna (przesuniecie 16-bitowe, zawijane jak hl + $C000)
        cmp.w   #LV_LAYOUT_SIZE,d3
        bcs.s   .ok                     ; 0-4095: uklad
        cmp.w   #$10000-LV_ABOVE_SIZE,d3
        bcs.s   .oob                    ; 4096-$FBFF: poza ukladem i poza oknem ROM
.ok:    movea.l layout_ptr(a5),a0
        adda.w  d3,a0                   ; adda.w rozszerza znak: $FC00-$FFFF -> -1024..-1 (wiersze ROM przed buforem)
        rts
.narrow:
        cmp.w   #128,g_level_width(a5)
        bne.s   .n64
        lsl.w   #2,d3                   ; @width_128: add a,a / rl h x2, and $80
        and.w   #$FF80,d3
        bra.s   .add
.n64:   cmp.w   #64,g_level_width(a5)
        bne.s   .n32
        add.w   d3,d3                   ; @width_64: add a,a / rl h, and $C0
        and.w   #$FFC0,d3
        bra.s   .add
.n32:   cmp.w   #32,g_level_width(a5)
        bne.s   .n16
        and.w   #$FFE0,d3               ; @width_32: and $E0 (bajt hi bez zmian)
        bra.s   .add
.n16:   lsr.w   #1,d3                   ; @width_16 (kazda inna wartosc niz 256/128/64/32): srl h / rra, and $F0
        and.w   #$FFF0,d3
        bra.s   .add
.oob:
        addq.b  #1,dbg_oob(a5)          ; R-2: odczyt spoza ukladu (bramki wymagaja 0)
        bne.s   .oob_n
        subq.b  #1,dbg_oob(a5)          ; nasycenie: po 255 zostaje 255 (nie zawija sie do 0)
.oob_n:
        lea     oob_block(pc),a0        ; blok 0 = przepuszcza
        rts

oob_block:
        dc.b    0                       ; numer bloku 0 dla odczytow poza ukladem
        even
