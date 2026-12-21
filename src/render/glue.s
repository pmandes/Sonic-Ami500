; =====================================================================
; glue.s - tlumaczenie render_state rdzenia na wywolania renderera: BOB-y i lata (WP-P8b2)
;
; Dokumenty: docs/plan-p8b.md par. 2.3-2.5 (mapowanie) i par. 6 (zamrozony interfejs z frame.s),
;   plan-platforma.md par. 6.1 (kontrakt rysowania BOB), par. 5.5 (lata).
; Wzorzec bit w bit: tools/conv/refrender.py resolve_frame (test: tools/test/p8b_glue_unit.py).
;
; E0 (pelna-gra.md par. 1.2, 1.7): tablice LUT, ikona, thrown i sonic_lut pochodza z NAGLOWKA AKTU (act_XX.bin, glue_bind), nie ze
;   stalych gen/assets.i; zestawy kafli sprite'ow 0-3 (fr_art_set = rs_art_set), dwa zakresy adresow map na zestaw (< $8000 i >= $8000),
;   lista rs_front (sprite'y NAD Sonikiem: na poczatku listy BOB-ow).
;
; API (ABI: d2-d7/a2-a6 zachowane, a6 = CUSTOM nietykany; moduly bob.s/patch.s sa wolane przez frame.s):
;   glue_init         a0 = asset_ptr (tablica ULONG indeksowana ASSET_*, jak w assets.s), a1 = core_state (baza bloku
;                     stanu rdzenia = a5 rdzenia). Zapamietuje wskazniki zasobow rezydentnych (sonic_maps), zeruje statystyki i pamiec lat.
;   glue_bind         a0 = act_XX.bin (naglowek ACT_*): tablice LUT (4 zestawy x 2 zakresy), tablice sprite'ow, ikona, thrown, sonic_lut.
;                     Wolane przez act_bind po kazdym act_load (przed glue_level_reset). Niszczy d0-d1/a0.
;   glue_build_bobs   -> a0 = lista BOB-ow (6 B/wpis: frame_id.w, x.w, y.w), d0.w = n. Czyta rs_sonic/rs_main/rs_sonic_art
;                     ze stanu oraz zatrzaski fr_icon_id i fr_art_set (xref, zmienne frame.s).
;   glue_patch        czyta rs_patch_kind/x/y/tiles/attr: kind 1 -> patch_submit(PATCH_EMPTY), kind 2 -> patch_find(kafle + atrybuty) +
;                     patch_submit + tablica lat z priorytetem gl_pp. Wolac po KAZDYM ticku rdzenia (takze nadrabianym; rdzen kasuje
;                     rs_patch_kind w nastepnym).
;   Lata z priorytetem (E1: kapsula zwierzat, szyba SKY3; atrybut kafla b4): kafle tla z bitem priorytetu leza NAD sprite'ami. Lata trafia do
;                     bufora czystego jak kazda (tlo), a jej piksele priorytetowe (klatka patchtab, BOB 16x16) rysuje glue_build_bobs
;                     jeszcze raz NA POCZATKU listy (= na wierzchu, nad rs_front i Sonikiem) - pozycja = pozycja lata (swiat) minus kamera.
;                     Tablica gl_pp (GL_PP_N wpisow: x, y, klatka) pamieta lata, bo kapsula zglasza naprzemian dwa wpisy danych (kazdy tick
;                     jeden), a oba maja zostac na ekranie jak w buforze czystym; wpis o tej samej pozycji jest zastepowany (lata bez
;                     priorytetu, np. zerowa czworka szyby, usuwa wpis); kasowana w glue_level_reset (start poziomu / restart).
;   glue_level_reset  pamiec lat, zatrzaski fr_icon_id/fr_art_set = 0 (wolac w level_enter, plan-p8b par. 2.9 pkt 3).
; Zmienne (xdef): glue_list (44 x 6 B), glue_unmapped (W: drawables bez klatki), glue_last_bad (L: kind.b art.b id.w
;   ostatniego drawable bez klatki), glue_patch_unmapped (W: lata kind 2 bez patch_id), glue_pc_skipped (W: lata
;   pominiete przez pamiec, tylko z GLUE_PATCH_CACHE), glue_n_drawn (W: n ostatniej listy).
;
; Pamiec ostatnich lat (plan-p8b par. 2.3): kompilowana tylko z -DGLUE_PATCH_CACHE=1 (wlaczona w budowie gry przez
;   tools/steps/40_asm.py; testy jednostkowe bez niej). 16 wpisow po 12 B (x.w, y.w, 4 kafle, 4 atrybuty), kluczem jest POZYCJA (x, y)
;   i para kafle+atrybuty; kind 1 (lata pusta) kasuje wpis pozycji. Wpis niesie kafle OSTATNIO WYSLANE na tej
;   pozycji (= stan lata w buforze czystym). Lata kind 2 jest pomijana tylko, gdy jej kafle == kafle wpisu tej pozycji;
;   inne kafle (kwiat zmienia klatke FLW_SEQ) -> wyslij i nadpisz kafle wpisu; brak wpisu -> wyslij i dopisz cyklicznie.
;   Wolny wpis = x $FFFF (x lat jest & $FFF8, nigdy $FFFF). Cala pamiec jest kasowana, gdy zmieni sie okno bufora czystego
;   (scroll_clean: SB_VALID/SB_C0/SB_R0), bo uzupelnienie komorki rysuje ja z ukladu BEZ kwiatu.
; TWARDY KONTRAKT: glue_patch wolac BEZWARUNKOWO po KAZDYM ticku rdzenia (takze przy rs_patch_kind = 0, takze w ticku
;   nadrabianym) - tylko wtedy zmiana okna W0 -> W1 -> W0 miedzy dwoma lacie jest wykryta. Koszt kind 0 ok. 60 cykli
;   (z pamiecia + ok. 100 na porownanie okna).
; =====================================================================

        include "render.i"
        include "gen/assets.i"
        include "gen/assetids.i"
        include "gen/state.i"
        include "act.i"

        xref    patch_find, patch_submit
        xref    fr_icon_id, fr_art_set
        ifd     GLUE_PATCH_CACHE
        xref    scroll_clean, pt_overflow
        endc
        ifd     GLUE_PP_GATE
        xref    bob_ftab
        endc
        xdef    glue_init, glue_bind, glue_build_bobs, glue_patch, glue_level_reset, glue_spr
        xdef    glue_list, glue_unmapped, glue_last_bad, glue_patch_unmapped, glue_pc_skipped, glue_n_drawn, gl_pp_n, gl_pp_over, gl_pp

GL_NSONIC       equ rs_sonic_N/8        ; 4 drawables Sonica (rs_sonic)
GL_NMAIN        equ rs_main_N/8         ; 40 drawables obiektow (rs_main)
GL_NFRONT       equ 16                  ; rs_front: sprite'y nad Sonikiem (pelna-gra.md par. 1.7)
GL_MAX          equ GL_PP_N+GL_NFRONT+GL_NSONIC+GL_NMAIN ; 72 wpisy listy (lata z priorytetem, rs_front, Sonic, obiekty)
GL_PC_N         equ 16                  ; wpisy pamieci lat
GL_PC_E         equ 12                  ; wpis: x.w y.w kafle.l atrybuty.l
GL_PP_N         equ 12                  ; lata z priorytetem pamietane naraz (kapsula 4 + szyba SKY3 6 = 10)
GL_PP_ENT       equ 6                   ; wpis gl_pp: x.w, y.w (swiat), klatka BOB-a.w

; Format LUT aktu (nowy, E0-D): tablica stron na zestaw: 256 B (starszy bajt adresu mapy -> p, 0 = brak, 1..127), strona p pod tablica + 256 p
; (256 B, mlodszy bajt adresu -> id klatki, 0 = brak). Konwerter pilnuje p <= 127 (indeks slowa ze znakiem).
        ifne    ICON_TILE0&1
        fail    "glue: ICON_TILE0 musi byc parzysty (ikona = ICON_BASE + 2*id + (kafel - ICON_TILE0)/2)"
        endc

        section code,code

; ----------------------------------------------------------------------
; glue_init - zapamietuje wskazniki zasobow i stanu, zeruje statystyki, potem glue_level_reset
;   Wejscie : a0 = asset_ptr, a1 = core_state       Wyjscie: -      Niszczy: d0
; ----------------------------------------------------------------------
glue_init:
        move.l  a1,glue_cs
        move.l  ASSET_SONIC_MAPS*4(a0),glue_p_smaps
        moveq   #0,d0
        move.w  d0,glue_unmapped
        move.l  d0,glue_last_bad
        move.w  d0,glue_patch_unmapped
        move.w  d0,glue_pc_skipped
        move.w  d0,glue_n_drawn
        ; dalej glue_level_reset

; ----------------------------------------------------------------------
; glue_bind - wiazanie z naglowkiem aktu (wolane po kazdym act_load, przed level_enter)
;   Wejscie : a0 = act_XX.bin   Wyjscie: -   Niszczy: d0-d1/a0 (d2/a1-a3 zachowane)
;   Algorytm: ACT_LUT (4 x .l offset tablicy stron wzgl. ACT_O_LUTS, $FFFFFFFF = pusty -> glue_zero) kopiowane do glue_lut jako adresy
;   bezwzgledne; ACT_SPR (4 x .l, $FFFFFFFF = brak -> tablica zer glue_zero); ikona: ACT_ICON_BASE - ICON_TILE0/2; thrown i sonic_lut z blokow aktu.
; ----------------------------------------------------------------------
glue_bind:
        movem.l d2/a1-a3,-(sp)
        move.l  ACT_O_LUTS(a0),d1
        add.l   a0,d1                   ; d1 = baza tablic LUT (adres bezwzgledny)
        lea     ACT_LUT(a0),a1
        lea     glue_lut,a2
        lea     glue_zero,a3
        moveq   #ACT_NSETS-1,d0
.lut:   move.l  (a1)+,d2                ; offset tablicy stron zestawu wzgledem ACT_O_LUTS albo $FFFFFFFF (pusty)
        cmp.l   #-1,d2
        bne.s   .lt1
        move.l  a3,(a2)+                ; pusty zestaw: tablica 256 zer (wszystkie strony = brak)
        bra.s   .lt2
.lt1:   add.l   d1,d2
        move.l  d2,(a2)+                ; adres bezwzgledny tablicy stron
.lt2:   dbf     d0,.lut
        lea     ACT_SPR(a0),a1
        lea     glue_spr,a2
        lea     glue_zero,a3
        moveq   #ACT_NSETS-1,d0
.spr:   move.l  (a1)+,d2
        cmp.l   #-1,d2
        bne.s   .sp1
        move.l  a3,(a2)+                ; brak tablicy: same zera (kafel -> klatka 0 = brak)
        bra.s   .sp2
.sp1:   add.l   d1,d2
        move.l  d2,(a2)+
.sp2:   dbf     d0,.spr
        move.w  ACT_ICON_BASE(a0),d0
        sub.w   #ICON_TILE0/2,d0
        move.w  d0,glue_icon_k          ; klatka ikony = glue_icon_k + 2*id + (kafel >> 1)
        move.w  ACT_N_THROWN(a0),d1
        mulu.w  #6,d1
        move.l  ACT_O_THROWN(a0),d0
        add.l   a0,d0
        move.l  d0,glue_p_thrown
        ext.l   d1
        add.l   d1,d0
        move.l  d0,glue_p_thrown_e      ; koniec tablicy thrown
        move.l  ACT_O_SONICLUT(a0),d0
        add.l   a0,d0
        move.l  d0,glue_p_slut
        movem.l (sp)+,d2/a1-a3
        rts

; ----------------------------------------------------------------------
; glue_level_reset - nowy poziom / restart: zapomina ostatnie lacie, zeruje zatrzaski fr_icon_id i fr_art_set
;   Wejscie : -    Wyjscie: -    Niszczy: nic (rejestry zachowane; flagi CCR tak)
;   Odpowiednik: poczatek poziomu w oryginale zeruje zestaw grafiki sprite'ow (00:1D15..) i ikone monitora.
; ----------------------------------------------------------------------
glue_level_reset:
        clr.b   fr_icon_id
        clr.b   fr_art_set
        clr.w   gl_pp_n                 ; lata z priorytetem: nowy poziom / restart zaczyna bez nich (bufor czysty tez jest przebudowany)
        ifd     GLUE_PATCH_CACHE
        movem.l d0-d1/a0,-(sp)
        bsr.s   gl_pc_clear
        clr.w   glue_pc_win             ; SB_VALID = 0: okno nieznane
        movem.l (sp)+,d0-d1/a0
        endc
        rts

        ifd     GLUE_PATCH_CACHE
; gl_pc_clear - oznacza wszystkie wpisy pamieci lat jako wolne (x = $FFFF). Niszczy: d0-d1/a0
gl_pc_clear:
        lea     glue_pc_tab,a0
        moveq   #-1,d0
        moveq   #GL_PC_N-1,d1
.z:     move.l  d0,(a0)+
        addq.l  #8,a0
        dbf     d1,.z
        clr.w   glue_pc_idx
        rts
        endc

; ----------------------------------------------------------------------
; glue_build_bobs - rs_sonic[], rs_main[] -> lista BOB-ow (kolejnosc: Sonic pierwszy = na wierzchu, bob_draw_list
;   rysuje od konca listy; obiekty zachowuja kolejnosc tablicy sprite'ow SMS z rdzenia)
;   Wejscie : stan (glue_cs), fr_icon_id, fr_art_set      Wyjscie: a0 = glue_list, d0.w = n (0..44)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
;   Algorytm: dla kazdego drawable (8 B: kind.b art.b id.w x.w y.w) klatka wg tabeli z plan-p8b par. 2.4:
;     kind 1 art 0 : lut[id - BASE] (lut_zone albo lut_sign wg fr_art_set; id poza zakresem -> brak)
;     kind 1 art<>0: sonic_maps -> sonic_lut[(mi*2 + lewo)*N_SONIC_FRAMES + klatka] (lewo = b15 rs_sonic_art);
;                    gdy mapa nie jest mapa Sonica: thrown (mapa = id i klatka = rs_sonic_art & $FF). Refrender sprawdza
;                    thrown PIERWSZE - kolejnosc zamieniona dla kosztu; rownowazne, bo mapy obu tablic sa rozlaczne
;                    (p8b_glue_unit.py sprawdza rozlacznosc na zasobach)
;     kind 2 art 2 : ICON_BASE + 2*fr_icon_id + (kafel - ICON_TILE0)/2
;     kind 1 art 2 : mapa szmaragdu $5F10: dwa BOB-y ikony (lewa polowa w x, prawa w x + 8), jak dwa sprite'y 8x16 ($5C, $5E) oryginalu
;     kind 2 inne  : lut_spr[SPR_LUT_{ZONE|SIGN} + kafel]; E7: scalanie par - gdy tablica zestawu ma dla kafla t klatke pary (offset 256 + t) i NASTEPNY
;                    drawable tej samej listy ma ten sam kind/art, kafel t + 2, ten sam y i x + 8, oba daja jeden BOB 16 x 16 (klatka pary, w pozycji
;                    pierwszego); lista BOB-ow krotsza o 1 (limit 24 BOB-ow: SKY3 ma do 26-29 BOB-ow na tick: 10 par luku zapperow + 2 kule torow;
;                    obraz identyczny co do piksela, bo oba kafle sa rozlaczne). Koszt: kind 2 bez pary +ok. 30 cykli (tst, bajt tablicy), z para ok. 190.
;   Klatka 0 = brak (jak w refrender): wpis pomijany, glue_unmapped++ i glue_last_bad = (kind, art, id).
;   Rejestry w petli: a0 = zrodlo, a3 = cel, a4 = tablica LUT, a5 = lut_spr, d2 = stala ikony, d3 = rs_sonic_art,
;   d4 = scratch strony LUT, a4 = tablica stron, d6 = licznik wynikow, d7 = licznik petli.
;   Koszt   : cykle 68000 z listingu (p8b_glue_unit.py, par. E): stale ok. 600, drawable kind 1 art 0 ok. 140, kind 2 art 2 ok. 170,
;             kind 2 art 0 ok. 200, Sonic (maps) ok. 295, rozsypany pierscien (thrown) 314-544, bez klatki ok. 130;
;             wartosc najgorszej sceny ze skanu: plan-platforma.md par. 17 (1764 cykle).
; ----------------------------------------------------------------------
glue_build_bobs:
        movem.l d2-d7/a2-a5,-(sp)
        movea.l glue_cs,a2
        move.w  rs_sonic_art(a2),d3     ; b15 = w lewo, b0-7 = klatka Sonica
        moveq   #0,d0
        move.b  fr_art_set,d0           ; zestaw kafli sprite'ow 0-3 (rs_art_set)
        andi.w  #ACT_NSETS-1,d0
        lsl.w   #2,d0                   ; zestaw * 4 B (wpis glue_lut / glue_spr = .l)
        lea     glue_lut,a1
        movea.l 0(a1,d0.w),a4           ; tablica stron zestawu (256 B starszy bajt adresu -> strona 0..127, strony po 256 B)
        lea     glue_spr,a5
        movea.l 0(a5,d0.w),a5           ; tablica pojedynczych sprite'ow 8x16 zestawu (256 B)
        moveq   #0,d2
        move.b  fr_icon_id,d2
        add.w   d2,d2
        add.w   glue_icon_k,d2          ; d2 + (kafel >> 1) = klatka ikony
        lea     glue_list,a3
        moveq   #0,d6
        ; --- lata z priorytetem (kapsula, szyba): BOB-y NAD wszystkim, na samym poczatku listy; wpis calkiem poza ekranem jest USUWANY (E7) ---
        ; Oryginal (SMS): lata siedzi w mapie nazw (32 kolumny po 8 px = szerokosc ekranu, ring), wiec kolumna znika z mapy, gdy przewiniecie wprowadza
        ; po przeciwnej stronie nowa kolumne z ukladu, czyli gdy lata wyjdzie z ekranu; po powrocie kamery szyba SKY3 jest cala (z ukladu). Nasz bufor czysty
        ; ma okno 18 komorek (zapas ok. 16-32 px), ale wpis gl_pp nie moze przezyc wyjscia lat poza ekran: inaczej po powrocie kamery BOB priorytetu
        ; rysowalby stluczona szybe nad cala (blad wizualny, plan-m6 par. 15.12.1 pkt 2 = "port pokazuje stluczona"). Usuniecie: ostatni wpis na miejsce.
        move.w  gl_pp_n,d7
        beq.s   .ppend
        subq.w  #1,d7
        move.w  rs_cam_x(a2),d4
        move.w  rs_cam_y(a2),d5
        lea     gl_pp,a0
.pp:    move.w  (a0),d0
        sub.w   d4,d0                   ; x ekranu
        add.w   #15,d0
        cmp.w   #256+15,d0              ; (x + 15) w [0, 270] = lata choc czesciowo na ekranie (16 px szerokosci)
        bhs.s   .ppd
        sub.w   #15,d0
        move.w  2(a0),d1
        sub.w   d5,d1                   ; y ekranu
        add.w   #15,d1
        cmp.w   #192+15,d1
        bhs.s   .ppd
        sub.w   #16,d1                  ; 15 z cull + 1: bob.s dodaje SMS_Y_BIAS (+1), lata ma lezec dokladnie w swojej pozycji
        movea.w 4(a0),a1                ; klatka (<= 255)
        move.w  a1,(a3)+
        move.w  d0,(a3)+
        move.w  d1,(a3)+
        addq.w  #1,d6
.ppn:   lea     GL_PP_ENT(a0),a0
        dbf     d7,.pp
        bra.s   .ppend
.ppd:
        ifd     GLUE_PATCH_CACHE
        move.l  a0,-(sp)                ; usuniety wpis wraca tylko przez ponowne wyslanie lata, a pamiec lat pomija identyczna: kasujemy pamiec (gl_pc_clear niszczy d0-d1/a0)
        bsr     gl_pc_clear
        movea.l (sp)+,a0
        endc
        move.w  gl_pp_n,d0              ; poza ekranem: usun wpis (ostatni wpis na jego miejsce; a0 zostaje, kolejny obieg obsluzy przeniesiony wpis)
        subq.w  #1,d0
        move.w  d0,gl_pp_n
        lea     gl_pp,a1
        add.w   d0,d0                   ; n * 6 = n * 2 * 3
        move.w  d0,d1
        add.w   d0,d0
        add.w   d1,d0
        adda.w  d0,a1                   ; a1 = ostatni wpis (przed usunieciem)
        move.l  (a1),(a0)               ; x, y
        move.w  4(a1),4(a0)
        subq.w  #1,d7                   ; wpis a0 jest teraz przeniesionym ostatnim: obsluz go ponownie, jesli cos zostalo
        bpl.s   .pp
.ppend:
        ifd     GLUE_PP_GATE
        move.w  d6,glue_kpp             ; liczba wpisow lat priorytetu na poczatku listy (bramka lat)
        endc
        moveq   #0,d7
        move.b  rs_n_front(a2),d7       ; lista sprite'ow NAD Sonikiem: na poczatku listy BOB-ow (= na wierzchu)
        cmp.w   #GL_NFRONT,d7
        bls.s   .nf
        moveq   #GL_NFRONT,d7
.nf:    lea     rs_front(a2),a0
        bsr     .run
        movea.l glue_cs,a2              ; .run niszczy a2 (thrown)
        moveq   #0,d7
        move.b  rs_n_sonic(a2),d7
        cmp.w   #GL_NSONIC,d7
        bls.s   .n1
        moveq   #GL_NSONIC,d7           ; ochrona listy przed zepsutym licznikiem
.n1:    lea     rs_sonic(a2),a0
        bsr.s   .run
        movea.l glue_cs,a2              ; .run niszczy a2 (thrown)
        moveq   #0,d7
        move.b  rs_n_main(a2),d7
        cmp.w   #GL_NMAIN,d7
        bls.s   .n2
        moveq   #GL_NMAIN,d7
.n2:    lea     rs_main(a2),a0
        bsr.s   .run
        lea     glue_list,a0
        ifd     GLUE_PP_GATE
        bsr     gl_pp_gate              ; d6 = n, a0 = lista (a3 = jej koniec) -> d6 = n po bramce, a0 = poczatek listy
        endc
        move.w  d6,glue_n_drawn
        moveq   #0,d0
        move.w  d6,d0
        movem.l (sp)+,d2-d7/a2-a5
        rts


; .run - petla po d7 drawables spod a0 (d7 = liczba, moze byc 0). Niszczy d0-d1/d4-d5/d7/a0-a2.
;   Kolejnosc sprawdzen wg czestosci: kind 1 art 0 (tablica stron strefy) = sciezka przelotowa, potem Sonic (1,1), ikona (2,2),
;   reszta. Slowo (kind.b, art.b) porownywane naraz ze stala.
.run:   subq.w  #1,d7
        bmi.s   .rend
.lp:    move.w  (a0),d1                 ; kind.b, art.b
        move.w  2(a0),d0                ; id (adres mapy SMS albo kafel)
        cmp.w   #$0100,d1               ; kind 1 art 0?
        bne.s   .oth
.lut:   move.w  d0,d1                   ; adres mapy SMS (banki 1 i 2 razem)
        lsr.w   #8,d1                   ; starszy bajt adresu
        move.b  (a4,d1.w),d4            ; p = strona 0..127 (0 = brak); smiec w starszym bajcie d4 znika w lsl.w #8
        beq.s   .none                   ; koszt sciezki: 4+22+14+8 = 48, dalej 22+4+4+14 = 44 cykle (razem ok. 92; dawniej ok. 34)
        lsl.w   #8,d4                   ; p * 256 (p <= 127: indeks nie przekracza $7FFF, slowo ze znakiem bezpieczne)
        move.b  d0,d4                   ; + mlodszy bajt adresu
        moveq   #0,d1
        move.b  (a4,d4.w),d1            ; id klatki (0 = brak)
.got:   tst.w   d1                      ; 0 = brak klatki
        beq.s   .none
        move.w  d1,(a3)+
        move.l  4(a0),(a3)+             ; x.w, y.w bez zmian (bob.s dodaje SMS_Y_BIAS i przesuniecie klatki)
        addq.w  #1,d6
.next:  addq.l  #8,a0
        dbf     d7,.lp
.rend:  rts
.oth:   cmp.w   #$0101,d1               ; kind 1 art 1: Sonic / rozsypane pierscienie
        beq.s   .son
        cmp.w   #$0202,d1               ; kind 2 art 2: ikona monitora
        beq.s   .icon
        cmp.w   #$0102,d1               ; kind 1 art 2: mapa obrazu szmaragdu $5F10 (obiekt $06)
        beq.s   .gem
        cmpi.b  #2,(a0)                 ; pozostale jak w refrender: kind 2 -> lut_spr, kind <> 2 art 0 -> LUT, reszta Sonic
        beq.s   .spr
        tst.b   1(a0)
        beq.s   .lut
        bra.s   .son
; .gem - szmaragd chaosu (obiekt $06): mapa 01:5F10 = jeden wiersz ($5C, $5E), czyli dwa sprite'y 8x16 ikony obok siebie (kafle ikony laduje
;   write_partial_monitor_art z 05:$5400 = ikona numer 5, rs_icon_id = 5). Dwa BOB-y: lewa polowa (x) i prawa (x + 8) tej samej ikony,
;   klatki jak dla kind 2 art 2 (d2 + kafel / 2). Niszczy d1; d6 += 2.
.gem:   move.w  d2,d1
        add.w   #ICON_TILE0/2,d1        ; klatka lewej polowy ($5C)
        move.w  d1,(a3)+
        move.l  4(a0),(a3)+             ; x, y bez zmian
        addq.w  #1,d1                   ; prawa polowa ($5E)
        move.w  d1,(a3)+
        move.w  4(a0),d1
        addq.w  #8,d1
        move.w  d1,(a3)+
        move.w  6(a0),(a3)+
        addq.w  #2,d6
        bra     .next
.icon:  lsr.w   #1,d0                   ; kafel $5C/$5E -> 0/1 po odjeciu ICON_TILE0/2 (zawarte w d2)
        move.w  d0,d1
        add.w   d2,d1
        bra.s   .got
.spr:   cmp.w   #256,d0                 ; tablica sprite'ow zestawu: [kafel] = klatka pojedyncza, [256 + kafel] = klatka PARY (t, t + 2)
        bhs.s   .none
        moveq   #0,d1
        move.b  (a5,d0.w),d1            ; klatka pojedyncza (0 = brak, moze byc zastapiona przez pare)
        tst.w   d7
        beq.s   .got                    ; ostatni drawable listy: nie ma z kim sie scalic
        bra     .pair                   ; (blok scalania pary lezy za .mf: krotkie skoki .none/.son/.got musza sie miescic)
.none:  addq.w  #1,glue_unmapped
        move.l  (a0),glue_last_bad
        bra     .next

.son:   moveq   #0,d1
        move.b  d3,d1                   ; klatka = rs_sonic_art & $FF
        movea.l glue_p_smaps,a1         ; sonic_maps: 4 slowa (rozlaczne z mapami thrown - sprawdza p8b_glue_unit.py)
        cmp.w   (a1),d0
        beq.s   .m0
        cmp.w   2(a1),d0
        beq.s   .m1
        cmp.w   4(a1),d0
        beq.s   .m2
        cmp.w   6(a1),d0
        beq.s   .m3
        movea.l glue_p_thrown,a1        ; thrown: {mapa.w, klatka.w, id.w} x ACT_N_THROWN (rozsypane pierscienie)
        movea.l glue_p_thrown_e,a2      ; koniec tablicy (n = 0: a1 = a2)
        cmpa.l  a2,a1
        beq.s   .tz
.tl:    cmp.w   (a1),d0
        bne.s   .tn
        cmp.w   2(a1),d1
        bne.s   .tn
        move.w  4(a1),d1
        bra     .got
.tn:    addq.l  #6,a1
        cmpa.l  a2,a1
        bne.s   .tl
.tz:    bra     .none
.m3:    moveq   #12,d0                  ; d0 = mi*4 (bajty w tablicy par {lewo 0, lewo 1})
        bra.s   .mf
.m0:    moveq   #0,d0
        bra.s   .mf
.m1:    moveq   #4,d0
        bra.s   .mf
.m2:    moveq   #8,d0
.mf:    cmp.w   #N_SONIC_FRAMES,d1
        bhs.s   .none
        tst.w   d3
        bpl.s   .nl
        addq.w  #2,d0                   ; b15 = w lewo
.nl:    lea     glue_sl_off,a1
        move.w  (a1,d0.w),d0            ; (mi*2 + lewo) * N_SONIC_FRAMES * 2
        add.w   d1,d1
        add.w   d1,d0                   ; + klatka * 2
        movea.l glue_p_slut,a1
        move.w  (a1,d0.w),d1
        bra     .got

;
; .pair - scalanie pary sprite'ow (glue_build_bobs, petla .run; d0 = kafel t, d1 = klatka pojedyncza, a0 = biezacy drawable, d7 > 0)
;   Wejscie : d0.w = kafel t, d1.w = klatka pojedyncza, a0 = drawable, a3 = cel, a5 = tablica sprite'ow zestawu, d7.w > 0   Wyjscie: para -> jeden wpis listy (klatka pary, x, y pierwszego), a0 += 8, d7 -= 1, skok do .next;
;             brak pary -> skok do .got z niezmieniona klatka pojedyncza d1.   Niszczy: d0/d4-d5/a1 (d1 zachowany do .got)
.pair:  moveq   #0,d5
        lea     256(a5),a1              ; druga polowa tablicy zestawu = klatki par (przesuniecie 256 nie miesci sie w indeksie 8-bitowym)
        move.b  (a1,d0.w),d5            ; klatka pary 16 x 16 (kafle t i t + 2) albo 0
        beq     .got
        lea     8(a0),a1                ; kolejny drawable listy
        move.w  (a1),d4
        cmp.w   (a0),d4                 ; ten sam kind / art (kind 2 art 0)
        bne     .got
        addq.w  #2,d0
        cmp.w   2(a1),d0                ; kafel kolejnego = t + 2
        bne     .got
        move.w  6(a0),d0
        cmp.w   6(a1),d0                ; ten sam y
        bne     .got
        move.w  4(a0),d0
        addq.w  #8,d0
        cmp.w   4(a1),d0                ; x kolejnego = x + 8
        bne     .got
        move.w  d5,(a3)+                ; scalenie: jeden BOB 16 x 16 w miejscu pierwszego drawable (obraz identyczny co do piksela)
        move.l  4(a0),(a3)+             ; x, y pierwszego
        addq.w  #1,d6
        addq.l  #8,a0                   ; pomija drugi drawable pary (.next doda kolejne 8)
        subq.w  #1,d7
        bra     .next

        ifd     GLUE_PP_GATE
; ----------------------------------------------------------------------
; gl_pp_gate - bramka lat z priorytetem: BOB lata (kapsula, szyba) rysowany tylko wtedy, gdy zachodzi na prostokat innego BOB-a tej ramki
;   Wejscie : d6.w = n (cala lista), a0 = glue_list, a3 = koniec listy, glue_kpp = liczba wpisow lat na jej poczatku
;   Wyjscie : d6.w = n po bramce, a0 = poczatek listy (przesuniety o liczbe odrzuconych lat)   Niszczy: d0-d5/d7/a1-a2/a4-a5
;   Dlaczego : BOB lata priorytetu ma piksele rowne pikselom bufora czystego (klatka PATCHPRIO = te same piksele kafla w pioerach tla), wiec
;   narysowany tam, gdzie nic na niego nie zachodzi, niczego nie zmienia - a kosztuje (rysowanie + odtworzenie tla + prio_note) ok. 15 linii
;   rastra na lata na ramke (pomiar: kapsula JUN3 4 lata -> -60 linii, docs/pelna-gra.md par. 2.18). Prostokat BOB-a = [x + OX, + WPX) x [y + OY + 1, + H)
;   (jak w bob_one); zachodzenie = przeciecie prostokatow (ostre). Lista > 24 wpisow (BOB_MAX w bob.s: bob_draw_list utnie ogon wg modelu
;   refrender) - bez bramki, zeby uciety ogon byl ten sam. Przezywajace lata przesuwamy w gore bloku lat (do konca bloku), poczatek listy
;   przesuwa sie o liczbe odrzuconych (arcspr_filter i frame.s biora a0/d0 z wyniku).
; ----------------------------------------------------------------------
        ifgt    NFRAMES-2047
        fail    "gl_pp_gate: numer klatki * 16 musi miescic sie w slowie ze znakiem"
        endc
gl_pp_gate:
        move.w  glue_kpp,d7
        beq     .gx                     ; brak lat priorytetu
        cmp.w   #24,d6
        bhi     .gx
        movea.l bob_ftab,a2
        move.w  d7,d0
        add.w   d0,d0
        move.w  d0,d1
        add.w   d0,d0
        add.w   d1,d0                   ; 6 * kpp
        lea     glue_list,a4
        lea     0(a4,d0.w),a5           ; a5 = pierwszy inny wpis (= koniec bloku lat)
        ; --- prostokaty innych BOB-ow do glue_rects (x0, x1, y0, y1) ---
        move.w  d6,d5
        sub.w   d7,d5                   ; d5 = liczba innych
        move.w  d5,-(sp)                ; (liczba innych na stosie)
        lea     glue_rects,a1
        movea.l a5,a0
        subq.w  #1,d5
        bmi.s   .nr
.ro:    bsr.s   .rect
        move.w  d0,(a1)+
        move.w  d1,(a1)+
        move.w  d2,(a1)+
        move.w  d3,(a1)+
        dbf     d5,.ro
.nr:    ; --- lata od ostatniej do pierwszej: zachodzi na jakis prostokat -> przesuniecie w gore bloku (a4 = kursor celu), inaczej odrzucenie ---
        movea.l a5,a4                   ; a4 = kursor celu (koniec bloku lat), a5 = kursor zrodla
        move.w  d7,d5
        moveq   #0,d7                   ; d7 = liczba odrzuconych
        move.w  glue_kpp,d4
        subq.w  #1,d4
        move.w  d4,d5                   ; d5 = licznik lat - 1
.pl:    lea     -6(a5),a5
        movea.l a5,a0
        bsr.s   .rect                   ; d0 = x0, d1 = x1, d2 = y0, d3 = y1 lata
        move.w  (sp),d4
        subq.w  #1,d4
        bmi.s   .drop                   ; brak innych BOB-ow: nic nie zaslania lata
        lea     glue_rects,a1
.ol:    cmp.w   2(a1),d0
        bge.s   .on                     ; x0 lata >= x1 innego
        cmp.w   (a1),d1
        ble.s   .on                     ; x1 lata <= x0 innego
        cmp.w   6(a1),d2
        bge.s   .on
        cmp.w   4(a1),d3
        ble.s   .on
        move.w  4(a5),-(a4)             ; zachodzi: wpis przesuniety w gore bloku (y, x, klatka od najwyzszego adresu)
        move.w  2(a5),-(a4)
        move.w  (a5),-(a4)
        bra.s   .pn
.on:    addq.l  #8,a1
        dbf     d4,.ol
.drop:  addq.w  #1,d7
.pn:    dbf     d5,.pl
        addq.l  #2,sp
        movea.l a4,a0                   ; poczatek listy po odrzuceniu
        sub.w   d7,d6
        rts
.gx:    rts
; .rect - prostokat BOB-a wpisu (a0)+ (klatka.w, x.w, y.w): d0 = x0, d1 = x1, d2 = y0, d3 = y1 (jak bob_one). Niszczy d4/a3 (a2 = bob_ftab)
.rect:  move.w  (a0)+,d4
        lsl.w   #4,d4                   ; (numer klatki < 2048: wpis 16 B miesci sie w slowie ze znakiem; kontrola nizej)
        lea     0(a2,d4.w),a3           ; wpis klatki
        move.w  (a0)+,d0
        move.w  (a0)+,d2
        add.w   BOB_OX(a3),d0           ; x0
        move.w  d0,d1
        add.w   BOB_WPX(a3),d1          ; x1
        add.w   BOB_OY(a3),d2
        addq.w  #1,d2                   ; y0 (SMS_Y_BIAS)
        move.w  d2,d3
        add.w   BOB_H(a3),d3            ; y1
        rts
        endc

; ----------------------------------------------------------------------
; glue_patch - lata tla z render_state (jedna na tick)
;   Wejscie : stan rdzenia (rs_patch_kind/x/y/tiles)   Wyjscie: -   Niszczy: d0-d1/a0-a1 (d2-d3/a2-a3 zachowane)
;   kind 1 (pierscien zebrany; uklad rdzenia juz zmieniony): patch_submit(x, y, PATCH_EMPTY).
;   kind 2 (kwiat; uklad bez zmian): patch_find(4 kafle) -> patch_id; brak (-1) = glue_patch_unmapped++, bez lat.
;   Koszt   : kind 0 ok. 60 cykli; kind 1 ok. 200; kind 2 ok. 300-500 (patch_find liniowo <= 16 wpisow) bez pamieci,
;             z pamiecia trafienie ok. 300 cykli (petla 16 wpisow, ok. 17 cykli na wpis).
; ----------------------------------------------------------------------
glue_patch:
        movem.l d2-d3/a2-a3,-(sp)
        movea.l glue_cs,a2
        ifd     GLUE_PATCH_CACHE
        bsr     gl_pc_check
        endc
        move.b  rs_patch_kind(a2),d0
        cmpi.b  #1,d0
        bne.s   .k2
        ifd     GLUE_PATCH_CACHE
        bsr     gl_pc_clear             ; pusta lata kasuje obszar wokol pierscienia (moze zachodzic na komorke lat z pamieci): pamiec lat od nowa
        endc
        move.w  rs_patch_x(a2),d0       ; kind 1: pusta lata w miejsce pierscienia
        move.w  rs_patch_y(a2),d1
        moveq   #PATCH_EMPTY,d2
        bsr     patch_submit            ; niszczy a0-a1
        bra     .out
.k2:    cmpi.b  #2,d0
        bne     .out                    ; 0 = brak lat
        ifd     GLUE_PATCH_CACHE
        lea     glue_pc_tab,a3          ; wpis tej POZYCJI (x, y)?
        move.w  rs_patch_x(a2),d2
        move.w  rs_patch_y(a2),d3
        moveq   #GL_PC_N-1,d1
.pl:    cmp.w   (a3),d2
        bne.s   .pn
        cmp.w   2(a3),d3
        beq.s   .pf
.pn:    lea     GL_PC_E(a3),a3
        dbf     d1,.pl
        suba.l  a3,a3                   ; a3 = 0: pozycji nie ma w pamieci
        bra.s   .nf
.pf:    move.l  rs_patch_tiles(a2),d0
        cmp.l   4(a3),d0
        bne.s   .nf                     ; inne kafle niz ostatnio wyslane: wyslij i nadpisz
        move.l  rs_patch_attr(a2),d0
        cmp.l   8(a3),d0
        bne.s   .nf                     ; te same kafle, inne atrybuty (np. kapsula $19 = kafel sprite'ow): tez wyslij
        addq.w  #1,glue_pc_skipped
        bra     .out
.nf:
        endc
        move.l  rs_patch_tiles(a2),glue_key     ; klucz lata = kafle + atrybuty (rs_patch_attr: kapsula $19 = kafel sprite'ow, szyba $10)
        move.l  rs_patch_attr(a2),glue_key+4
        lea     glue_key,a0
        bsr     patch_find              ; d0.w = patch_id albo -1, d1.w = klatka BOB-a priorytetu (0 = brak)
        tst.w   d0
        bpl.s   .ok
        addq.w  #1,glue_patch_unmapped
        bra.s   .out
.ok:    move.w  d0,d2
        move.w  d1,d3                   ; klatka priorytetu
        move.w  rs_patch_x(a2),d0
        move.w  rs_patch_y(a2),d1
        ifd     GLUE_PATCH_CACHE
        move.w  pt_overflow,-(sp)       ; licznik odrzuconych: pelna kolejka (.ovf) nie moze trafic do pamieci jako wyslana
        endc
        bsr     patch_submit            ; zachowuje d0-d3
        exg     d2,d3                   ; d2 = klatka priorytetu (d3 = patch_id, juz niepotrzebne)
        bsr     gl_pp_set               ; tablica lat z priorytetem: wpis (x, y) -> klatka albo usuniecie
        ifd     GLUE_PATCH_CACHE
        move.w  (sp)+,d0
        cmp.w   pt_overflow,d0
        bne.s   .out                    ; lata odrzucona przez pelna kolejke: bez wpisu w pamieci (rdzen wysle ja ponownie)
        move.l  a3,d0                   ; wpis tej pozycji istnieje: nadpisz kafle
        bne.s   .wt
        move.w  glue_pc_idx,d0          ; nie: dopisz cyklicznie
        lea     glue_pc_tab,a3
        adda.w  d0,a3
        add.w   #GL_PC_E,d0
        cmp.w   #GL_PC_N*GL_PC_E,d0
        blo.s   .wr
        moveq   #0,d0
.wr:    move.w  d0,glue_pc_idx
        move.w  rs_patch_x(a2),(a3)
        move.w  rs_patch_y(a2),2(a3)
.wt:    move.l  rs_patch_tiles(a2),4(a3)
        move.l  rs_patch_attr(a2),8(a3)
        endc
.out:   movem.l (sp)+,d2-d3/a2-a3
        rts

; ----------------------------------------------------------------------
; gl_pp_set - wpis tablicy lat z priorytetem gl_pp (patrz naglowek pliku)
;   Wejscie : d0.w = x, d1.w = y (swiat, jak patch_submit), d2.w = klatka BOB-a priorytetu (0 = lata bez priorytetu)
;   Wyjscie : -   Niszczy: a0-a1 (d0-d3 zachowane)
;   Algorytm: szuka wpisu o tej samej pozycji (x, y). Jest + klatka != 0 -> podmienia klatke; jest + klatka 0 -> usuwa (ostatni wpis
;             na jego miejsce); brak + klatka != 0 -> dopisuje na koncu (pelna tablica: lata ginie, licznik gl_pp_over); brak + 0 -> nic.
;   Koszt   : ok. 100 cykli + 50 na wpis (zwykle 0-10 wpisow; lata bez priorytetu i pusta tablica: ok. 60).
; ----------------------------------------------------------------------
gl_pp_set:
        movem.l d3-d4,-(sp)
        move.w  gl_pp_n,d3
        lea     gl_pp,a0
        move.w  d3,d4
        beq.s   .nf                     ; pusta tablica
        subq.w  #1,d4
.lp:    cmp.w   (a0),d0
        bne.s   .nx
        cmp.w   2(a0),d1
        beq.s   .hit
.nx:    lea     GL_PP_ENT(a0),a0
        dbf     d4,.lp
.nf:    tst.w   d2                      ; brak wpisu tej pozycji
        beq.s   .out                    ; ... i lata bez priorytetu: nic do zrobienia
        cmp.w   #GL_PP_N,d3
        bhs.s   .full
        move.w  d0,(a0)                 ; a0 = koniec tablicy: dopisz wpis
        move.w  d1,2(a0)
        move.w  d2,4(a0)
        addq.w  #1,gl_pp_n
        bra.s   .out
.full:  addq.w  #1,gl_pp_over
        bra.s   .out
.hit:   tst.w   d2
        beq.s   .del
        move.w  d2,4(a0)                ; ta sama pozycja: nowa klatka
        bra.s   .out
.del:   subq.w  #1,d3                   ; usuniecie: ostatni wpis na miejsce usuwanego (kolejnosc nieistotna, obrazy sie nie przecinaja)
        move.w  d3,gl_pp_n
        lea     gl_pp,a1
        mulu.w  #GL_PP_ENT,d3
        adda.l  d3,a1                   ; a1 = ostatni wpis
        move.l  (a1),(a0)               ; x, y
        move.w  4(a1),4(a0)
.out:   movem.l (sp)+,d3-d4
        rts

        ifd     GLUE_PATCH_CACHE
; gl_pc_check - kasuje pamiec lat, gdy okno bufora czystego sie zmienilo (SB_VALID, SB_C0, SB_R0)
;   Niszczy: d0-d1/a0-a1
gl_pc_check:
        lea     scroll_clean,a1
        lea     glue_pc_win,a0
        move.w  SB_VALID(a1),d0
        cmp.w   (a0),d0
        bne.s   .ch
        move.w  SB_C0(a1),d0
        cmp.w   2(a0),d0
        bne.s   .ch
        move.w  SB_R0(a1),d0
        cmp.w   4(a0),d0
        beq.s   .same
.ch:    move.w  SB_VALID(a1),(a0)
        move.w  SB_C0(a1),2(a0)
        move.w  SB_R0(a1),4(a0)
        bra     gl_pc_clear
.same:  rts
        endc

; Przesuniecia wierszy sonic_lut: ((mi*2 + lewo) * N_SONIC_FRAMES) * 2 bajty, indeks = mi*2 + lewo
glue_sl_off:
        dc.w    0*N_SONIC_FRAMES*2,1*N_SONIC_FRAMES*2,2*N_SONIC_FRAMES*2,3*N_SONIC_FRAMES*2
        dc.w    4*N_SONIC_FRAMES*2,5*N_SONIC_FRAMES*2,6*N_SONIC_FRAMES*2,7*N_SONIC_FRAMES*2

        section bss,bss
        even
glue_cs:        ds.l    1               ; baza bloku stanu rdzenia
glue_p_slut:    ds.l    1               ; wskazniki zasobow aktu (glue_bind) i rezydentnych (glue_init)
glue_icon_k:    ds.w    1               ; ACT_ICON_BASE - ICON_TILE0/2
glue_p_thrown_e: ds.l   1               ; koniec tablicy thrown (ACT_N_THROWN * 6 B)
glue_lut:       ds.l    ACT_NSETS       ; adres tablicy stron zestawu (glue_zero gdy pusty)
glue_spr:       ds.l    ACT_NSETS       ; tablice 512 B sprite'ow zestawu: pojedyncze [0..255] i pary [256..511] (adres bezwzgledny)
glue_zero:      ds.b    512             ; tablica zer: zestaw bez tablicy sprite'ow ani par (512 B: pojedyncze + pary)
glue_p_smaps:   ds.l    1
glue_p_thrown:  ds.l    1
glue_last_bad:  ds.l    1
glue_unmapped:  ds.w    1
glue_patch_unmapped: ds.w 1
glue_pc_skipped: ds.w   1
glue_n_drawn:   ds.w    1
        ifd     GLUE_PP_GATE
glue_kpp:       ds.w    1               ; liczba wpisow lat priorytetu na poczatku ostatniej listy
glue_rects:     ds.w    24*4            ; prostokaty innych BOB-ow (bramka lat): x0, x1, y0, y1
        endc
glue_list:      ds.b    GL_MAX*6        ; 432 B
glue_key:       ds.l    2               ; klucz lata dla patch_find: 4 kafle + 4 atrybuty (parzysty adres)
gl_pp_n:        ds.w    1               ; liczba wpisow tablicy lat z priorytetem
gl_pp_over:     ds.w    1               ; lata z priorytetem pominiete (tablica pelna), tylko statystyka
gl_pp:          ds.b    GL_PP_N*GL_PP_ENT
        ifd     GLUE_PATCH_CACHE
glue_pc_win:    ds.w    3               ; ostatnio widziane okno czystego: valid, c0, r0
glue_pc_idx:    ds.w    1
glue_pc_tab:    ds.b    GL_PC_N*GL_PC_E
        endc
