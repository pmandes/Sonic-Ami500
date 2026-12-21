; patch.s - lary mapy tla: animacja pierscieni, kwiaty, "pusta" lata po zebraniu pierscienia (WP-P6)
; plan-platforma.md par. 5.5 i 6.3; plan-etap1.md par. 3 (kontrakt rs_patch: lata 2x2 kafle, rs_ring_frame)
;
; Lata = prostokat 16x16 px (komorka lat z puli grafiki, 160 B: 16 wierszy x 5 planow x 1 slowo) w DOWOLNEJ pozycji
; swiata (x dowolne, y dowolne; w praktyce x = 0/8 mod 16, y = 8 mod 16 dla pierscieni). Zasada (jak w planie):
;   - lata trafia OD RAZU do bufora czystego (autorytatywnego), a do kazdego bufora wyswietlanego jako KOPIA
;     prostokata z bufora czystego (nie jako ponowne rysowanie lat) - dzieki temu jest poprawna takze po
;     przewinieciu i nie zalezy od kolejnosci. Kazda lata ma maske buforow (bit0 = A, bit1 = B, bit2 = czysty) i
;     zyje na liscie, dopoki nie obsluzyly jej wszystkie trzy bufory (bufor tylny co ramke naprzemiennie).
;   - x = 0 mod 16: kopia A->D 1 slowo x 80 wierszy plan (160 slotow); x != 0 mod 16: cookie-cut z A = stala
;     jedynek (2 slowa w Chip, ALWM = 0), B = lata przesunieta o (x & 15), C = D = cel: 2 slowa x 80 x 4 = 640
;     slotow (uogolnienie wariantu z maska stala z planu - dla kazdego przesuniecia 0-15).
;   - Przycinanie: slowa celu tylko w [C0-1, C0+17] (okno + slowa ochronne; dalsze slowa to aliasy waznych slow
;     innego wiersza planu!), wiersze tylko w oknie waznym [R0*16, R0*16+208) (inaczej alias gornych wierszy
;     torusa), szew torusa (wiersz 207 -> 0) = dwa blity.
;   - Pierscienie: lista pozycji (x, y = by*32+8, polowa 0/1 = +0/+16) ze skanu blokow okna przez ringbits;
;     przebudowa listy przy zmianie okna bufora czystego albo po lacie "pusta"; klatka animacji = rs_ring_frame
;     (patch_id = PATCH_RING_0 + klatka). Kazdy bufor pamieta swoje okno i "pokolenie" klatki animacji: rysuje
;     pierscien, gdy lezy w nowym obszarze albo pokolenie sie zmienilo (obsluga jest wiec odporna na pominiete
;     ramki). Nowe kolumny/wiersze wypelnia platforma (P3) z ukladu bez pierscieni - tu je nakladamy.
;   - Brak pamieci ostatnich lat (odstepstwo od par. 5.5): kopia z bufora czystego jest tania (160-320 slotow),
;     a wpis "usuwajacy uzupelnienie komorki" nie jest potrzebny, bo kwiaty (kind 2) rdzen zglasza w kolejnych tickach (ok. 1 lata na 21 tickow).
;
; API (a6 = CUSTOM, ABI: d2-d7/a2-a6 zachowane, chyba ze napisano inaczej):
;   patch_init      a0 = patches (Chip, 160 B/lata), a1 = patchtab (12 B: klucz = 4 kafle + 4 atrybuty, id.w, klatka priorytetu.w), a2 = uklad (bajty bloku),
;                   a3 = ringbits (bajt/blok: b0 lewa, b1 prawa polowa), d0.w = liczba wpisow patchtab,
;                   d1.w = szerokosc ukladu (bloki), d2.w = wysokosc ukladu (bloki)        Niszczy: d0-d2/a0-a3
;   patch_submit    d0.w = x, d1.w = y (piksele swiata, lewy gorny rog), d2.w = patch_id -> lata do obslugi w
;                   najblizszym patch_frame (pelna lista 48 -> licznik pt_overflow; PATCH_EMPTY wypiera wpis niepusty).
;                   Id PATCH_EMPTY uniewaznia liste pierscieni (uklad rdzenia juz nie ma tego pierscienia).  Niszczy: a0-a1
;   patch_find      a0 = klucz 8 B (4 kafle + 4 atrybuty) -> d0.w = patch_id albo -1, d1.w = klatka priorytetu (0 = brak)   Niszczy: d0-d1/a0-a1
;   patch_frame     d0.w = camX, d1.w = camY, d2.w = rs_ring_frame (0-5); WOLAC PO scroll_render_frame, przed
;                   odtworzeniem i rysowaniem BOB-ow. Nakladka pierscieni + lacie do bufora czystego i tylnego.
;
; E9 (etapy specjalne, docs/pelna-gra.md par. 2.16): ramka ze zmiana klatki pierscieni jest ograniczona blitterem (ok. 100 slotow/linie
;   w obrazie), wiec skrocono tylko to, co dokladalo czas poza blitem: (1) pierscienie obciete/przez szew torusa i lata x = 0 mod 16
;   ida bezposrednimi blitami w trybie wylacznosci (pt_ring_dir) zamiast kolejki i przelaczania wylacznosc/kolejka; (2) seria "rysuj
;   wszystko" w buforze czystym to ciasna petla (.call); (3) zebrany pierscien usuwa swoj wpis z listy (pt_ring_del) zamiast wymuszac
;   pelny skan okna. Pomiar: PERF_STAGES (frame.s) + PERF_PATCH (podetapy 11 = pt_scan, 12 = pt_ring_sync, 14 = pt_apply_pending) albo
;   PERF_WAITS (13 = drain przed seria, 15 = czekanie przed blitem, 16 = czekanie na koniec serii); PERF_PATCH i PERF_WAITS wykluczaja sie
;   (pf_sub_begin/end nie zagniezdzaja sie).
; Zmienne (xdef): pt_overflow (W), pt_stat_rings (W: pierscienie narysowane w ostatniej ramce), pt_ring_n (W), pt_scan_over (W: skany okna, w ktorych lista pierscieni przepelnila PT_RMAX), pt_evict (W: wyparcia przez PATCH_EMPTY).

        include "render.i"
        include "macros.i"
        include "gen/assets.i"

        xref    blitq_alloc, blitq_commit, blitq_copy, blitq_exclusive, blitq_exclusive_end
        xref    bq_stat_count, bq_stat_slots
        xref    scroll_clean, scroll_a, scroll_b, disp_back_sb
        xref    cells_rmod13, cells_row_off
        xref    prio_cache_block
        ifd     PERF_STAGES
        xref    pf_sub_begin, pf_sub_end
        endc
        xdef    patch_init, patch_reset, patch_submit, patch_find, patch_frame
        ifd     A500_512
        xdef    patch_ahead
        endc
        xdef    pt_overflow, pt_scan_over, pt_stat_rings, pt_ring_n, pt_ones, pt_ring_list, pt_ring_geo, pt_evict

PT_MAX          equ 48          ; lata oczekujace (par. 5.5)
PT_ENT          equ 8           ; wpis: x.w y.w id.w done.w
PT_RMAX         equ 64          ; pozycje pierscieni w oknie
PT_ALLDONE      equ 7           ; maska obsluzonych buforow lat: bit0 = A, bit1 = B, bit2 = czysty
PT_GAPB         equ 4           ; najwieksza przerwa (bajty = 2 x kolumny) wewnatrz biegu kopii tylnego bufora
PT_GEO          equ 6           ; wpis geometrii pierscienia: flaga.w (0 poza oknem, 1 szybka, 2 ogolna), przesuniecie.l
PS_C0           equ 0           ; stan nakladki bufora: okno C0, R0, wazne, pokolenie klatki
PS_R0           equ 2
PS_VALID        equ 4
PS_GEN          equ 6
PS_SIZE         equ 8

        section code,code

; ----------------------------------------------------------------------
; patch_init - zapamietuje wskazniki zasobow, zeruje listy i stany nakladki
; ----------------------------------------------------------------------
patch_init:
        move.l  a0,pt_patches
        move.l  a1,pt_tab
        move.l  a2,pt_layout
        move.l  a3,pt_ringbits
        move.w  d0,pt_tabn
        move.w  d1,pt_lw
        move.w  d2,pt_lh
; ----------------------------------------------------------------------
; patch_reset - uniewaznia liste oczekujacych lat, liste pierscieni i stan lat obu buforow + czystego
;   (po przebudowie okna: status 1 / restart / wejscie z ekranow). Wskazniki z patch_init zostaja.
;   Wejscie : -   Wyjscie: -   Niszczy: d0-d1/a0   Koszt: ok. 400 cykli
; ----------------------------------------------------------------------
patch_reset:
        moveq   #0,d0
        move.w  d0,pt_n
        move.w  d0,pt_ring_n
        move.w  d0,pt_overflow
        move.w  d0,pt_scan_over
        move.w  d0,pt_evict
        move.w  d0,pt_stat_rings
        move.w  #1,pt_ring_dirty
        move.w  #-1,pt_ring_frame
        move.w  d0,pt_ring_gen
        ifd     A500_512
        clr.w   pt_ahead_valid
        endc
        lea     ps_clean,a0
        moveq   #3*PS_SIZE/2-1,d1
.z:     move.w  d0,(a0)+
        dbf     d1,.z
        rts

; ----------------------------------------------------------------------
; patch_find - szuka klucza lata (4 kafle + 4 atrybuty) w patchtab (liniowo, <= 16 wpisow)
;   Wejscie : a0 = klucz 8 B pod parzystym adresem: kafle TL TR BL BR (rs_patch_tiles), potem ich atrybuty (rs_patch_attr)
;   Wyjscie : d0.w = patch_id albo -1; d1.w = klatka BOB-a priorytetu lata (0 = lata bez priorytetu; przy -1 tez 0)
;   Niszczy : d0-d1/a0-a1 (d2 zachowany)
;   Format wpisu patchtab (12 B, wyrownany do 4): klucz.l kafle, klucz.l atrybuty, patch_id.w, klatka.w (tools/conv/cells.py PATCHTAB_ENT).
;   Atrybuty wchodza do klucza, bo ten sam numer kafla z atrybutem $19 (kapsula: kafel sprite'ow zestawu 3, paleta sprite'ow, priorytet)
;   i bez niego (kafel tla) to dwa rozne obrazy; pierscienie i kwiaty maja atrybuty 0.
;   Koszt   : ok. 100 cykli + 40 na wpis (2 x cmp.l, lea).
; ----------------------------------------------------------------------
patch_find:
        move.l  d2,-(sp)
        movea.l pt_tab,a1
        move.w  pt_tabn,d1
        subq.w  #1,d1
        bmi.s   .no
        move.l  (a0),d0                 ; kafle
        move.l  4(a0),d2                ; atrybuty
.lp:    cmp.l   (a1),d0
        bne.s   .nx
        cmp.l   4(a1),d2
        bne.s   .nx
        move.w  8(a1),d0                ; patch_id
        move.w  10(a1),d1               ; klatka priorytetu
        move.l  (sp)+,d2
        rts
.nx:    lea     12(a1),a1               ; wpisy 12 B od adresu podzielnego przez 4
        dbf     d1,.lp
.no:    moveq   #-1,d0
        moveq   #0,d1
        move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; patch_submit - dopisuje lata do listy oczekujacych
;   Wejscie : d0.w = x, d1.w = y (piksele swiata), d2.w = patch_id (PATCH_EMPTY = pierscien zebrany)
;   Wyjscie : -   Niszczy: a0-a1 (d0-d3 zachowane)
;   Odpowiednik w oryginale SMS: zapis do bufora zmian kafli (UpdateLevelMapBlocks/rs_patch rdzenia) - tu lata 16x16.
;   Lista pelna: zwykla lata ginie (licznik pt_overflow; kwiaty kind 2 rdzen zglasza ok. raz na 21 tickow, wiec utrata jest chwilowa), natomiast lata PATCH_EMPTY
;   (jednorazowa: pierscien zebrany) wypiera ostatni wpis niepusty - inaczej pierscien zostalby narysowany na stale.
; ----------------------------------------------------------------------
patch_submit:
        bsr     prio_cache_block        ; KAZDA lata (pierscien, most, szyba SKY3...) moze zmienic zywy uklad albo blok: numery masek komorek wokol bloku do przeliczenia (zachowuje d0-d3)
        movea.w pt_n,a1
        cmp.w   #PATCH_EMPTY,d2
        bne.s   .n
        bsr     pt_ring_del             ; zebrany pierscien: wpis znika z listy (albo pelny skan, gdy go nie ma)
.n:     cmpa.w  #PT_MAX,a1
        bhs.s   .full
        adda.l  a1,a1
        adda.l  a1,a1
        adda.l  a1,a1                   ; * PT_ENT (8)
        lea     pt_list,a0
        adda.l  a1,a0
        addq.w  #1,pt_n
        bra.s   .put
.full:  cmp.w   #PATCH_EMPTY,d2
        bne.s   .ovf
        lea     pt_list+PT_MAX*PT_ENT,a0
        movea.w #PT_MAX,a1

.ev:    subq.l  #PT_ENT,a0
        cmp.w   #PATCH_EMPTY,4(a0)
        bne.s   .evp                    ; wypieramy ten wpis (niepusty)
        subq.w  #1,a1
        cmpa.w  #0,a1
        bne.s   .ev
.ovf:   addq.w  #1,pt_overflow
        rts
.evp:   addq.w  #1,pt_evict            ; wyparty wpis niepusty
.put:   move.w  d0,(a0)+
        move.w  d1,(a0)+
        move.w  d2,(a0)+
        clr.w   (a0)
        rts

; ----------------------------------------------------------------------
; pt_ring_del - zebrany pierscien (patch_submit PATCH_EMPTY): usuwa jego wpis z listy pierscieni i geometrii
;   Wejscie : d0.w = x, d1.w = y (swiat; tak samo jak wpis listy: x = bx*32 + 16*polowa, y = by*32 + 8)
;   Wyjscie : -   Niszczy: a0 (d0-d3 zachowane)
;   Algorytm: gdy skan i tak nastapi (pt_ring_dirty) albo lista mogla sie przepelnic (pt_ring_n >= PT_RMAX: zebrany
;   pierscien odslonilby pominiety) albo wpisu nie ma na liscie (poza oknem skanu, pozycja inna niz wpis): pt_ring_dirty = 1
;   (pelny skan, jak dotad). Inaczej wpis znika, a nastepne wpisy (lista 4 B, geometria 6 B) przesuwaja sie o jeden:
;   ok. 100 cykli + 60 na przesuniety wpis zamiast pelnego skanu okna (ok. 25-60 linii rastra, patrz docs/pelna-gra.md par. 2.16).
;   Wynik jest taki sam jak po pelnym skanie, bo uklad rdzenia zmienil dokladnie ten pierscien (lata PATCH_EMPTY).
; ----------------------------------------------------------------------
pt_ring_del:
        tst.w   pt_ring_dirty
        bne.s   .out                    ; skan i tak nastapi
        cmp.w   #PT_RMAX,pt_ring_n
        bhs.s   .dirty                  ; lista mogla sie przepelnic: pelny skan
        movem.l d2-d3/a2,-(sp)
        lea     pt_ring_list,a0
        move.w  pt_ring_n,d2
        subq.w  #1,d2
        bmi.s   .nf
.l:     cmp.w   (a0)+,d0                ; x
        bne.s   .nx
        cmp.w   (a0),d1                 ; y
        beq.s   .found
.nx:    addq.l  #2,a0
        dbf     d2,.l
.nf:    movem.l (sp)+,d2-d3/a2
.dirty: move.w  #1,pt_ring_dirty
.out:   rts
.found: subq.l  #2,a0                   ; a0 -> wpis i listy (d2 = liczba wpisow za nim)
        move.w  pt_ring_n,d3
        sub.w   d2,d3
        subq.w  #1,d3                   ; i
        mulu.w  #PT_GEO,d3
        lea     pt_ring_geo,a2
        adda.w  d3,a2                   ; wpis i geometrii
        subq.w  #1,pt_ring_n
        bra.s   .se
.sh:    move.l  4(a0),(a0)+             ; wpis listy: x.w y.w
        move.w  6(a2),(a2)+             ; geometria: flaga.w
        move.l  6(a2),(a2)+             ;            przesuniecie.l
.se:    dbf     d2,.sh
        movem.l (sp)+,d2-d3/a2
        rts

; ----------------------------------------------------------------------
; pt_geom - geometria lat w oknie waznym
;   Wejscie : d0.w = x, d1.w = y (swiat), pt_c0/pt_r0 (okno)
;   Wyjscie : d2.w = 0 -> pomin; inaczej d2 = 1 oraz d0 = c (pierwsze slowo celu, ze znakiem), d3 = nw (1/2),
;             d4 = wiersze pominiete u gory (0-15), d5 = liczba wierszy pikseli (1-16), d6 = wiersz torusa (0-207),
;             d7 = sh = x & 15
;   Niszczy : d0-d7 (wynik jw.)
;   Algorytm: c = x >> 4, nw = 1 + (sh != 0); wymaga C0-1 <= c oraz c+nw-1 <= C0+17; wiersze: ys = max(y, R0*16),
;   ye = min(y+16, R0*16+208); wiersz torusa = rmod13[ys>>4]*16 + (ys & 15).   Koszt: ok. 200 cykli.
; ----------------------------------------------------------------------
pt_geom:
        move.w  d0,d7
        and.w   #15,d7                  ; sh
        asr.w   #4,d0                   ; c
        moveq   #1,d3
        tst.w   d7
        beq.s   .nw1
        moveq   #2,d3
.nw1:   move.w  pt_c0,d2
        subq.w  #1,d2
        cmp.w   d2,d0
        blt.s   .skip                   ; c < C0-1
        move.w  pt_c0,d2
        add.w   #WIN_COLS,d2
        move.w  d0,d4
        add.w   d3,d4
        subq.w  #1,d4
        cmp.w   d2,d4
        bgt.s   .skip                   ; ostatnie slowo > C0+17
        move.w  pt_r0,d2
        lsl.w   #4,d2                   ; gora okna = R0*16
        move.w  d1,d5                   ; ys = y
        moveq   #0,d4                   ; wiersze pominiete
        cmp.w   d2,d5
        bge.s   .ytop
        move.w  d2,d4
        sub.w   d1,d4                   ; pominiete = top - y
        move.w  d2,d5                   ; ys = top
.ytop:  add.w   #16,d1                  ; ye = y + 16
        add.w   #SCR_TORUS_H,d2         ; dol okna = top + 208
        cmp.w   d2,d1
        ble.s   .ybot
        move.w  d2,d1
.ybot:  sub.w   d5,d1                   ; n = ye - ys
        ble.s   .skip
        move.w  d5,d6
        lsr.w   #4,d6                   ; ys >> 4 (ys >= 0)
        lea     cells_rmod13,a0
        moveq   #0,d2
        move.b  0(a0,d6.w),d2
        lsl.w   #4,d2                   ; * 16
        and.w   #15,d5
        add.w   d5,d2                   ; wiersz torusa
        move.w  d2,d6
        move.w  d1,d5                   ; n
        moveq   #1,d2
        rts
.skip:  moveq   #0,d2
        rts

; ----------------------------------------------------------------------
; pt_draw_clean - rysuje lata (a0 = obraz lat 160 B) w buforze czystym (geometria jak z pt_geom w d0,d3-d7)
;   Niszczy: nic (zachowuje wszystkie rejestry)
; ----------------------------------------------------------------------
pt_draw_clean:
        movem.l d0-d7/a0-a4,-(sp)
        move.w  d4,d1
        mulu.w  #SCR_PLANES*2,d1        ; 5 planow x 2 B na wiersz piksela
        adda.w  d1,a0                   ; zrodlo = obraz + pominiete wiersze
        movea.l a0,a3
        ext.l   d0
        add.l   d0,d0                   ; d0 = 2c
        move.l  d0,d3                   ; d3 = 2c (pt_clean_part niszczy d0; d3 = nw niepotrzebne w czystym)
        lea     scroll_clean,a1
        movea.l SB_BASE(a1),a2          ; a2 = BUF czystego
        movea.l a2,a4
        adda.l  d0,a4                   ; BUF + 2c
        move.w  d6,d1
        mulu.w  #SCR_ROW_BYTES,d1
        adda.l  d1,a4                   ; + wiersz torusa
        move.w  #SCR_TORUS_H,d2
        sub.w   d6,d2                   ; wiersze do szwu torusa
        cmp.w   d2,d5
        bhi.s   .seam
        move.w  d5,d2                   ; bez szwu: wszystkie wiersze w jednym bloku
        bra.s   .one
.seam:  sub.w   d2,d5                   ; d5 = reszta po szwie
        bsr     pt_clean_part           ; czesc 1: d2 wierszy
        move.w  d2,d1
        mulu.w  #SCR_PLANES*2,d1
        adda.w  d1,a3                   ; zrodlo za czescia 1
        movea.l a2,a4
        adda.l  d3,a4                   ; czesc 2: wiersz 0 torusa
        move.w  d5,d2
.one:   bsr     pt_clean_part
        movem.l (sp)+,d0-d7/a0-a4
        rts

; pt_clean_part - jeden blit lat do bufora czystego: a3 = zrodlo (obraz), a4 = cel, d2.w = wiersze pikseli, d7.w = sh
;   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
pt_clean_part:
        movem.l d2/d7,-(sp)
        bsr     blitq_alloc             ; a0 = wpis
        move.w  d2,d1
        add.w   d1,d1
        add.w   d1,d1
        add.w   d2,d1                   ; wiersze plan = 5 * wiersze pikseli
        lsl.w   #6,d1                   ; BLTSIZE: wysokosc << 6
        tst.w   d7
        bne.s   .sh
        ; --- x = 0 mod 16: kopia A -> D, 1 slowo ---
        clr.l   BQ_CMOD(a0)
        clr.w   BQ_AMOD(a0)
        move.w  #SCR_PLANE_STEP-2,BQ_DMOD(a0)
        move.w  #BLT_COPY_CON0,BQ_CON0(a0)
        clr.w   BQ_CON1(a0)
        move.l  #-1,BQ_AFWM(a0)
        move.l  a3,BQ_APT(a0)
        move.l  a4,BQ_DPT(a0)
        addq.w  #1,d1
        move.w  d1,BQ_SIZE(a0)
        move.w  d2,d0
        mulu.w  #SCR_PLANES*2,d0        ; sloty = wiersze plan * 2
        bra.s   .cm
        ; --- x != 0 mod 16: cookie-cut, A = jedynki (ALWM = 0), B = lata, C = D = cel, 2 slowa ---
.sh:    move.w  #SCR_PLANE_STEP-4,BQ_CMOD(a0)
        move.w  #-2,BQ_BMOD(a0)
        move.w  #-4,BQ_AMOD(a0)
        move.w  #SCR_PLANE_STEP-4,BQ_DMOD(a0)
        move.w  d7,d0
        ror.w   #4,d0                   ; sh << 12 (sh < 16)
        move.w  d0,BQ_CON1(a0)
        or.w    #BLT_COOKIE_CON0,d0
        move.w  d0,BQ_CON0(a0)
        move.l  #$ffff0000,BQ_AFWM(a0)  ; AFWM = $FFFF, ALWM = 0
        move.l  #pt_ones,BQ_APT(a0)
        move.l  a3,BQ_BPT(a0)
        move.l  a4,BQ_CPT(a0)
        move.l  a4,BQ_DPT(a0)
        addq.w  #2,d1
        move.w  d1,BQ_SIZE(a0)
        move.w  d2,d0
        mulu.w  #40,d0                  ; sloty = wiersze plan * 2 slowa * 4
.cm:    bsr     blitq_commit
        movem.l (sp)+,d2/d7
        rts

; ----------------------------------------------------------------------
; pt_copy_x - kopiuje prostokat lat z bufora czystego do bufora a5 (SB) (geometria jak z pt_geom)
;   Wejscie : a5 = SB bufora docelowego, d0,d3-d6 z pt_geom   Niszczy: nic
; ----------------------------------------------------------------------
pt_copy_x:
        movem.l d0-d7/a0-a4,-(sp)
        ext.l   d0
        add.l   d0,d0                   ; 2c
        move.w  d6,d1
        mulu.w  #SCR_ROW_BYTES,d1
        add.l   d1,d0                   ; przesuniecie cz. 1
        move.w  #SCR_TORUS_H,d2
        sub.w   d6,d2
        cmp.w   d2,d5
        bls.s   .one
        sub.w   d2,d5
        movem.l d0/d2-d3/d5,-(sp)
        move.w  d2,d4                   ; wiersze cz. 1
        bsr     pt_copy_part
        movem.l (sp)+,d0/d2-d3/d5
        ; cz. 2: od wiersza 0 torusa
        move.w  d6,d1
        mulu.w  #SCR_ROW_BYTES,d1
        sub.l   d1,d0                   ; przesuniecie = 2c
        move.w  d5,d4
        bsr     pt_copy_part
        bra.s   .out
.one:   move.w  d5,d4
        bsr     pt_copy_part
.out:   movem.l (sp)+,d0-d7/a0-a4
        rts

; pt_copy_part - d0.l = przesuniecie w buforze, d3.w = nw, d4.w = wiersze pikseli, a5 = SB celu
;   Niszczy: d0-d2/a0-a1 (blitq_copy zachowuje d2, ale tu d2 jest roboczy)
pt_copy_part:
        move.l  d0,-(sp)
        movea.l SB_BASE(a5),a1
        adda.l  d0,a1                   ; D
        lea     scroll_clean,a0
        movea.l SB_BASE(a0),a0
        adda.l  (sp)+,a0                ; A
        move.w  d3,d0                   ; szerokosc
        move.w  d4,d1
        add.w   d1,d1
        add.w   d1,d1
        add.w   d4,d1                   ; wiersze plan
        move.w  #SCR_PLANE_STEP,d2
        sub.w   d3,d2
        sub.w   d3,d2                   ; modulo = 36 - 2 nw
        bsr     blitq_copy
        rts

; ----------------------------------------------------------------------
; pt_scan - przebudowa listy pierscieni dla okna (pt_c0, pt_r0)
;   Algorytm: bloki 32x32 okna [C0>>1 .. (C0+16)>>1] x [R0>>1 .. (R0+12)>>1] (9 x 7), ringbits[blok] b0 = lewa,
;   b1 = prawa polowa -> wpis (bx*32 + 16*polowa, by*32 + 8). Maks. PT_RMAX wpisow (nadmiar: licznik pt_scan_over).
;   Rownolegle wypelnia pt_ring_geo: flaga.w (0 poza oknem, 1 szybka sciezka = x = 0 mod 16, cala komorka w oknie, bez
;   szwu torusa; 2 = sciezka ogolna przez pt_geom) i przesuniecie.l = 2c + wiersz torusa * 180. Flaga 0 takze dla kolumn osloniowych
;   (c < C0 albo c > C0+16, niewidoczne). Flaga i wiersz torusa liczone raz na wiersz blokow w postaci zamknietej (pt_rowgeo).
;   Klucz okna blokow (pt_key): gdy zbior blokow bez zmian i uklad nie zmieniony (pt_ring_dirty = 0) - tylko pt_regeo.
;   Koszt (pomiar: ok. 29 linii rastra przy zmianie okna z 63 blokami): ok. 42 cykli na pusty blok + ok. 120 na pierscien.
; ----------------------------------------------------------------------
pt_scan:
        movem.l d2-d7/a0-a5,-(sp)
        lea     pt_ring_geo,a4
        move.w  pt_c0,d0
        add.w   #WIN_COLS-1,d0
        move.w  d0,pt_c1                ; ostatnia kolumna widoczna C0+16
        move.w  pt_r0,d2
        lsr.w   #1,d2                   ; by0
        move.w  pt_r0,d3
        add.w   #WIN_ROWS-1,d3
        lsr.w   #1,d3                   ; by1
        move.w  pt_lh,d0
        subq.w  #1,d0
        cmp.w   d0,d3
        ble.s   .y1
        move.w  d0,d3
.y1:    move.w  pt_c0,d4
        lsr.w   #1,d4                   ; bx0
        move.w  pt_c0,d5
        add.w   #WIN_COLS-1,d5
        lsr.w   #1,d5                   ; bx1
        move.w  pt_lw,d0
        subq.w  #1,d0
        cmp.w   d0,d5
        ble.s   .x1
        move.w  d0,d5
.x1:    ; klucz = zakres blokow okna (bx0, bx1, by0, by1): ta sama lista pierscieni (zbior blokow), jesli uklad bez zmian
        ; (pt_ring_dirty = 0). Zmienia sie tylko geometria (flagi kolumn oslony, wiersze torusa) - pt_regeo, ok. 5 razy taniej.
        tst.w   pt_ring_dirty
        bne.s   .nk
        cmp.w   pt_key,d4
        bne.s   .nk
        cmp.w   pt_key+2,d5
        bne.s   .nk
        cmp.w   pt_key+4,d2
        bne.s   .nk
        cmp.w   pt_key+6,d3
        bne.s   .nk
        bsr     pt_regeo
        movem.l (sp)+,d2-d7/a0-a5
        rts
.nk:    clr.w   pt_ring_n
        move.w  d4,pt_key
        move.w  d5,pt_key+2
        move.w  d2,pt_key+4
        move.w  d3,pt_key+6
        movea.l pt_ringbits,a1
        lea     pt_ring_list,a2
        moveq   #0,d6                   ; liczba wpisow
.rows:  cmp.w   d3,d2
        bgt     .end
        move.w  d2,d0
        mulu.w  pt_lw,d0
        movea.l pt_layout,a0
        adda.l  d0,a0                   ; wiersz ukladu
        move.w  d2,d0
        lsl.w   #5,d0
        addq.w  #8,d0
        movea.w d0,a3                   ; y pierscieni = by*32 + 8
        bsr     pt_rowgeo               ; pt_rflag + a5 (przesuniecie wiersza) dla wiersza blokow d2, y = a3
        adda.w  d4,a0                   ; a0 -> blok bx0 wiersza ukladu
        move.w  d4,d7                   ; bx
        moveq   #0,d0
.cols:  move.b  (a0)+,d0                ; numer bloku (petla: 3 instrukcje na pusty blok)
        moveq   #0,d1
        move.b  0(a1,d0.w),d1           ; bity pierscieni
        bne.s   .hit
.nb:    addq.w  #1,d7
        cmp.w   d5,d7
        ble.s   .cols
        bra.s   .nr
.hit:   move.w  d7,d0
        lsl.w   #5,d0                   ; bx*32
        btst    #0,d1
        beq.s   .b1
        bsr.s   .put
.b1:    btst    #1,d1
        beq.s   .nbm
        add.w   #16,d0
        bsr.s   .put
.nbm:   moveq   #0,d0                   ; (d0.w musi byc czyste starsze slowo dla move.b + indeksu)
        bra.s   .nb
.nr:    addq.w  #1,d2
        bra     .rows
.pfull: addq.l  #4,sp                   ; (wyjscie z .put: zbyt wiele pierscieni)
.over:  addq.w  #1,pt_scan_over         ; zbyt wiele pierscieni w oknie (licznik pt_scan_over, reszta pominieta)
.end:   move.w  d6,pt_ring_n
        movem.l (sp)+,d2-d7/a0-a5
        rts
        ; .put - dopisuje pierscien: d0 = x, a3 = y; a2 = lista, a4 = geometria, a5 = przesuniecie wiersza, d6 = licznik
        ;   (d1 zachowane)
.put:   cmp.w   #PT_RMAX,d6
        bhs.s   .pfull
        move.w  d0,(a2)+
        move.w  a3,(a2)+
        ifd     A500_512
        move.w  d1,-(sp)                ; po .put potrzebny jest tylko bit 1 d1 (btst #1)
        moveq   #0,d1
        move.w  d0,d1
        lsr.w   #4,d1                   ; c; dalej wystarczy podwojenie do 2c
        cmp.w   pt_c0,d1
        blo.s   .put_out
        cmp.w   pt_c1,d1
        bhi.s   .put_out
        move.w  pt_rflag,(a4)+
        bra.s   .put_off
.put_out:
        clr.w   (a4)+
.put_off:
        add.w   d1,d1
        add.l   a5,d1
        move.l  d1,(a4)+
        move.w  (sp)+,d1
        else
        move.l  d1,-(sp)
        bsr     pt_geo_one
        move.l  (sp)+,d1
        endc
        addq.w  #1,d6
        rts

; ----------------------------------------------------------------------
; pt_rowgeo - geometria wiersza blokow (postac zamknieta, bez pt_geom); koszt ok. 150 cykli
;   Wejscie : d2.w = by, a3 = y = by*32 + 8, pt_r0   Wyjscie: pt_rflag (1 szybka, 2 ogolna), a5 = przesuniecie wiersza torusa
;   Niszczy : d0-d1/a5   Algorytm: y = by*32 + 8 => ys>>4 = 2 by, ys&15 = 8; flaga 2 <=> y < R0*16 albo y+16 > R0*16+208
;   albo rmod13[2 by] = 12 (komorka przez szew torusa); inaczej 1; przesuniecie = row_off[rmod13[2 by]] + 8*180.
; ----------------------------------------------------------------------
pt_rowgeo:
        move.w  pt_r0,d0
        lsl.w   #4,d0                   ; gora okna
        move.w  a3,d1                   ; y
        cmp.w   d0,d1
        blt.s   .f2
        add.w   #16,d1                  ; ye
        add.w   #SCR_TORUS_H,d0         ; dol okna
        cmp.w   d0,d1
        bgt.s   .f2
        move.w  d2,d0
        add.w   d0,d0                   ; 2 by
        lea     cells_rmod13,a5
        moveq   #0,d1
        move.b  0(a5,d0.w),d1           ; t = wiersz komorek w torusie
        cmp.w   #12,d1
        bhs.s   .f2                     ; wiersz t = 12: szew torusa
        lsl.w   #2,d1
        lea     cells_row_off,a5
        movea.l 0(a5,d1.w),a5
        lea     8*SCR_ROW_BYTES(a5),a5  ; przesuniecie wiersza torusa (bajty)
        move.w  #1,pt_rflag
        rts
.f2:    move.w  #2,pt_rflag             ; ogolna: przesuniecie nieuzywane
        suba.l  a5,a5
        rts

; ----------------------------------------------------------------------
; pt_geo_one - wpis geometrii pierscienia: flaga.w + przesuniecie.l (2c + wiersz torusa * 180) do (a4)+
;   Wejscie : d0.w = x, pt_rflag/a5 (z pt_rowgeo), pt_c0/pt_c1, a4   Wyjscie: a4 za wpisem   Niszczy: d1
;   Kolumny oslony (c < C0 albo c > C0+16, niewidoczne) dostaja flage 0 - nie sa rysowane; po przesunieciu okna
;   lista jest odswiezana (pt_scan/pt_regeo), a kolumna poza starym oknem bufora jest rysowana.
; ----------------------------------------------------------------------
pt_geo_one:
        ifd     A500_512
        ; Kazdy x na liscie pierscieni to bx*32 albo bx*32+16: x jest podzielne przez 16.
        moveq   #0,d1
        endc
        move.w  d0,d1
        lsr.w   #4,d1                   ; kolumna c
        cmp.w   pt_c0,d1
        blo.s   .pg
        cmp.w   pt_c1,d1
        bhi.s   .pg
        move.w  pt_rflag,(a4)+
        bra.s   .pp
.pg:    clr.w   (a4)+                   ; flaga 0 = poza oknem widocznym
.pp:
        ifd     A500_512
        add.w   d1,d1                   ; c -> 2c; starsze slowo wyzerowane
        else
        moveq   #0,d1
        move.w  d0,d1
        lsr.w   #3,d1                   ; 2c
        endc
        add.l   a5,d1
        move.l  d1,(a4)+
        rts

; ----------------------------------------------------------------------
; pt_regeo - odswieza geometrie (pt_ring_geo) istniejacej listy pierscieni dla nowego okna (pt_c0, pt_r0)
;   Niszczy: nic. Koszt ok. 150 cykli na pierscien + 400 na zmiane wiersza blokow (zamiast pelnego skanu 63 blokow).
; ----------------------------------------------------------------------
pt_regeo:
        movem.l d0-d7/a2-a5,-(sp)
        lea     pt_ring_list,a2
        lea     pt_ring_geo,a4
        move.w  pt_ring_n,d6
        subq.w  #1,d6
        bmi.s   .e
        moveq   #-1,d7                  ; poprzedni wiersz blokow
.l:     move.w  (a2)+,d4                ; x
        move.w  (a2)+,d3                ; y
        move.w  d3,d2
        lsr.w   #5,d2                   ; by
        cmp.w   d7,d2
        beq.s   .same
        move.w  d2,d7
        movea.w d3,a3
        bsr     pt_rowgeo
.same:  move.w  d4,d0
        bsr     pt_geo_one
        dbf     d6,.l
.e:     movem.l (sp)+,d0-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; pt_xbegin - poczatek serii pierscieni w trybie wylacznosci blittera
;   Wejscie : a6 = CUSTOM, d4 = AMOD.w:DMOD.w, d5 = CON0.w:CON1.w   Wyjscie: pt_xmode = 1   Niszczy: d0-d1/a0-a1
;   Algorytm: blitq_exclusive (drain kolejki, INTENA BLIT clr, blitter wolny), potem stale rejestry
;   blittera: BLTAFWM/ALWM = $FFFF, BLTAMOD/DMOD, BLTCON0/1 (kanaly A i D, kopia). Zostaja miedzy blitami.
; ----------------------------------------------------------------------
pt_xbegin:
        ifd     PERF_WAITS
        bsr     pf_sub_begin
        endc
        bsr     blitq_exclusive
        ifd     PERF_WAITS
        move.w  #13,-(sp)               ; podetap 13: drain kolejki przed seria pierscieni
        bsr     pf_sub_end
        endc
        move.l  #-1,BLTAFWM(a6)
        move.l  d4,BLTAMOD(a6)          ; BLTAMOD ($64), BLTDMOD ($66)
        move.l  d5,BLTCON0(a6)          ; BLTCON0 ($40), BLTCON1 ($42)
        move.w  #1,pt_xmode
        rts

; ----------------------------------------------------------------------
; pt_spflush - kopia otwartego biegu pierscieni z czystego do tylnego (jeden blit), jesli bieg jest otwarty
;   Wejscie : pt_sp_on/min/max, pt_dstb/pt_srcb, a6 = CUSTOM   Wyjscie: pt_sp_on = 0   Niszczy: d0/a0-a1 (d1 zachowane)
;   Algorytm: w = (max - min)/2 + 1 slow, A = czysty + min, D = tylny + min, AMOD = DMOD = 36 - 2w, BLTSIZE = 80 wierszy
;   plan x w (kopia $09F0); wlacza tryb wylacznosci, jesli jeszcze nie trwa. Koszt CPU ok. 300 cykli + czekanie na blit.
; ----------------------------------------------------------------------
pt_spflush:
        tst.w   pt_sp_on
        bne.s   .go
        rts
.go:    move.l  d1,-(sp)                ; (wolajacy petla pierscieni trzyma w d1 y biezacego pierscienia)
        clr.w   pt_sp_on
        tst.w   pt_xmode
        bne.s   .xin
        bsr     pt_xbegin
.xin:   move.l  pt_sp_max,d0
        sub.l   pt_sp_min,d0
        lsr.w   #1,d0
        addq.w  #1,d0                   ; w (slowa)
        movea.l pt_srcb,a0
        adda.l  pt_sp_min,a0            ; A
        movea.l pt_dstb,a1
        adda.l  pt_sp_min,a1            ; D
        move.w  d0,d1
        add.w   d1,d1
        neg.w   d1
        add.w   #SCR_PLANE_STEP,d1      ; modulo = 36 - 2w
        ifd     PERF_WAITS
        bsr     pf_sub_begin
        endc
        WAITBLIT
        ifd     PERF_WAITS
        move.w  #15,-(sp)               ; podetap 15: czekanie przed blitem pierscieni
        bsr     pf_sub_end
        endc
        move.w  d1,BLTAMOD(a6)
        move.w  d1,BLTDMOD(a6)
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        or.w    #SCR_PLANES*16<<6,d0    ; BLTSIZE = (80 << 6) | w
        move.w  d0,BLTSIZE(a6)          ; start blitu
        ifd     DEBUG
        addq.l  #1,bq_stat_count
        and.w   #$3f,d0
        mulu.w  #CELL_BLIT_COST,d0
        add.l   d0,bq_stat_slots
        endc
        move.l  (sp)+,d1
        rts

; ----------------------------------------------------------------------
; pt_xend - koniec serii: czeka na ostatni blit i oddaje blitter kolejce
;   Wyjscie : pt_xmode = 0   Niszczy: nic (flagi tak)
; ----------------------------------------------------------------------
pt_xend:
        clr.w   pt_xmode
        ifd     PERF_WAITS
        bsr     pf_sub_begin
        bsr     blitq_exclusive_end
        move.w  #16,-(sp)               ; podetap 16: czekanie na ostatni blit serii
        bsr     pf_sub_end
        rts
        else
        bra     blitq_exclusive_end
        endc

; ----------------------------------------------------------------------
; pt_ring_dir - pierscien obciety albo przez szew torusa: bezposrednie blity w trybie wylacznosci blittera
;   Wejscie : a6 = CUSTOM, pt_xmode = 1 (po pt_xbegin), pt_fast_clean (1 = bufor czysty: A = obraz klatki pierscienia,
;             0 = kopia z czystego do pt_dstb), pt_img/pt_srcb/pt_dstb; d0 = c (kolumna slowa), d4 = wiersze pominiete u gory,
;             d5 = liczba wierszy pikseli, d6 = wiersz torusa (wyjscie pt_geom przy sh = 0, nw = 1)
;   Wyjscie : -   Niszczy: d0-d3/d5/a0-a1 (d4/d6/d7 nietkniete)
;   Algorytm: przesuniecie 2c + wiersz torusa * 180; wiersze do szwu = 208 - d6; gdy d5 > tyle: blit 1 (do szwu) i blit 2
;   od wiersza 0 torusa. Zrodlo obrazu (bufor czysty) = obraz + pominiete * 10 B, w drugim blicie dalej. Zamiast kolejki
;   (blitq_alloc/commit: ok. 1,3 tys. cykli + zrzut i ponowny drain przy kazdym przejsciu miedzy sciezkami) tylko
;   rejestry A, D, MOD i BLTSIZE: ok. 400 cykli CPU. Odpowiednik w oryginale SMS: przerysowanie kafli pierscieni.
; ----------------------------------------------------------------------
pt_ring_dir:
        ext.l   d0
        add.l   d0,d0
        move.l  d0,d3                   ; d3 = 2c (przesuniecie w wierszu 0)
        move.w  d6,d1
        mulu.w  #SCR_ROW_BYTES,d1
        add.l   d1,d0                   ; d0 = przesuniecie czesci 1
        movea.l pt_img,a0               ; (tylko bufor czysty) obraz klatki
        move.w  d4,d1
        add.w   d1,d1
        move.w  d1,d2
        lsl.w   #2,d1
        add.w   d2,d1                   ; pominiete * 10 B (5 planow x 2 B)
        adda.w  d1,a0
        move.w  #SCR_TORUS_H,d2
        sub.w   d6,d2                   ; wiersze do szwu
        cmp.w   d2,d5
        bhi.s   .seam
        move.w  d5,d2                   ; bez szwu: wszystkie wiersze w jednym blicie
        bra.s   pt_dir_blit
.seam:  sub.w   d2,d5                   ; d5 = reszta po szwie
        bsr.s   pt_dir_blit             ; czesc 1: d2 wierszy (a0 przesuniete o d2 * 10)
        move.l  d3,d0                   ; czesc 2: wiersz 0 torusa
        move.w  d5,d2
        bra.s   pt_dir_blit

; pt_dir_blit - jeden blit bezposredni: d0.l = przesuniecie w buforze, d2.w = wiersze pikseli (1-208), a0 = obraz (czysty)
;   Wyjscie : a0 += d2 * 10 (tylko bufor czysty)   Niszczy: d1/a1 (a0 w trybie kopii, d0/d2/d3/d5 nietkniete)
pt_dir_blit:
        movea.l pt_dstb,a1
        adda.l  d0,a1                   ; D
        move.w  d2,d1
        add.w   d1,d1
        add.w   d1,d1
        add.w   d2,d1                   ; wiersze plan = 5 * wiersze
        lsl.w   #6,d1
        addq.w  #1,d1                   ; BLTSIZE (1 slowo)
        tst.w   pt_fast_clean
        beq.s   .cp
        WAITBLIT
        move.l  #SCR_PLANE_STEP-2,BLTAMOD(a6)           ; AMOD = 0 (obraz ciagly), DMOD = 34
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  d1,BLTSIZE(a6)
        move.w  d2,d1
        add.w   d1,d1
        move.w  d1,-(sp)
        lsl.w   #2,d1
        add.w   (sp)+,d1                ; d2 * 10
        adda.w  d1,a0
        bra.s   .st
.cp:    movea.l pt_srcb,a0
        adda.l  d0,a0                   ; A = ten sam prostokat w buforze czystym
        WAITBLIT
        move.l  #((SCR_PLANE_STEP-2)<<16)|(SCR_PLANE_STEP-2),BLTAMOD(a6)
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  d1,BLTSIZE(a6)
.st:    ifd     DEBUG
        addq.l  #1,bq_stat_count
        move.w  d2,d1
        mulu.w  #SCR_PLANES*2,d1        ; sloty = wiersze plan * 2
        add.l   d1,bq_stat_slots
        endc
        rts

; ----------------------------------------------------------------------
; pt_ring_sync - nakladka pierscieni na bufor
;   Wejscie : a2 = stan nakladki bufora (PS_*), a5 = SB bufora (scroll_clean: rysowanie, inny: kopia z czystego)
;   Niszczy : d0-d1 (d2-d7/a0-a5 zachowane)
;   Algorytm: pierscien rysujemy, gdy (bufor niewazny albo inne pokolenie klatki) albo lezy poza starym oknem bufora
;   (kolumny [oc0, oc0+16], wiersze [or0*16, or0*16+208)); potem stan := biezace okno i pokolenie.
;   Sciezka szybka (flaga 1 z pt_ring_geo): seria w trybie wylacznosci blittera (pt_xbegin/pt_xend), czysty: A, D, BLTSIZE
;   na pierscien (ok. 120 cykli CPU + blit 160 slotow); tylny: biegi pierscieni wiersza -> jedna kopia prostokata (pt_spflush).
;   Odpowiednik w oryginale SMS: przerysowanie kafli pierscieni przy zmianie klatki animacji (ring frame).
; ----------------------------------------------------------------------
pt_ring_sync:
        ; wczesne wyjscie (bez zapisu rejestrow, ok. 100 cykli): nakladka wazna, ta sama klatka i to samo okno
        tst.w   PS_VALID(a2)
        beq.s   .full
        move.w  PS_GEN(a2),d0
        cmp.w   pt_ring_gen,d0
        bne.s   .full
        move.w  PS_C0(a2),d0
        cmp.w   pt_c0,d0
        bne.s   .full
        move.w  PS_R0(a2),d0
        cmp.w   pt_r0,d0
        bne.s   .full
        rts
.full:  movem.l d2-d7/a0-a5,-(sp)
        moveq   #0,d7                   ; d7 = rysuj wszystkie
        tst.w   PS_VALID(a2)
        beq.s   .all
        move.w  PS_GEN(a2),d0
        cmp.w   pt_ring_gen,d0
        beq.s   .na
.all:   moveq   #1,d7
.na:
.go:    move.w  PS_C0(a2),d0
        move.w  d0,pt_oc0
        add.w   #WIN_COLS-1,d0
        move.w  d0,pt_oc1               ; ostatnia kolumna starego okna
        move.w  PS_R0(a2),d0
        lsl.w   #4,d0
        move.w  d0,pt_ot                ; gorny wiersz starego okna
        add.w   #SCR_TORUS_H-16,d0
        move.w  d0,pt_ob                ; ostatni wiersz poczatkowy pierscienia w starym oknie
        ; stale szybkiej sciezki
        movea.l SB_BASE(a5),a0
        move.l  a0,pt_dstb
        lea     scroll_clean,a0
        movea.l SB_BASE(a0),a0
        move.l  a0,pt_srcb
        clr.w   pt_fast_clean
        cmpa.l  #scroll_clean,a5
        bne.s   .nf
        move.w  #1,pt_fast_clean
        move.w  pt_ring_frame,d0
        add.w   #PATCH_RING_0,d0
        mulu.w  #CELL_BYTES,d0
        movea.l pt_patches,a0
        adda.l  d0,a0
        move.l  a0,pt_img               ; obraz biezacej klatki pierscienia
.nf:    move.l  #SCR_PLANE_STEP-2,d4    ; DMOD.w = 34, AMOD.w = 0 (obraz lat ciagly) - BQ_AMOD, BQ_DMOD
        tst.w   pt_fast_clean
        bne.s   .tm
        move.l  #((SCR_PLANE_STEP-2)<<16)|(SCR_PLANE_STEP-2),d4 ; kopia z bufora czystego: AMOD = DMOD = 34
.tm:
        move.l  #BLT_COPY_CON0<<16,d5   ; CON0.w, CON1.w = 0 (BQ_CON0, BQ_CON1)
        lea     pt_ring_list,a3
        lea     pt_ring_geo,a4
        move.w  pt_ring_n,d6
        subq.w  #1,d6
        bmi     .done
        tst.w   d7
        beq.s   .lp
        ifnd    A500_512
        tst.w   pt_fast_clean
        bne     .call
        else
        bra     .call                   ; oba bufory: pelna zmiana klatki
        endc
.lp:    move.w  (a3)+,d0                ; x
        move.w  (a3)+,d1                ; y
        move.w  (a4)+,d2                ; flaga
        move.l  (a4)+,d3                ; przesuniecie
        tst.w   d2
        beq     .nx                     ; poza oknem
        tst.w   d7
        bne.s   .draw
        asr.w   #4,d0                   ; kolumna pierscienia
        cmp.w   pt_oc0,d0
        blt.s   .draw
        cmp.w   pt_oc1,d0
        bgt.s   .draw
        cmp.w   pt_ot,d1
        blt.s   .draw
        cmp.w   pt_ob,d1
        ble     .nx                     ; w starym oknie i ta sama klatka: nic do roboty
.draw:  cmp.w   #1,d2
        bne     .gen
        ; --- sciezka szybka: seria w trybie wylacznosci blittera (bez kolejki i przerwan) ---
        ; Stale rejestry (CON0/1, AFWM/ALWM) ustawia pt_xbegin raz na serie. Czysty: na pierscien tylko A, D, BLTSIZE
        ; (ok. 120 cykli zamiast ok. 1,3 tys. przez kolejke). Tylny (kopia z czystego): pierscienie tego samego wiersza
        ; blokow sasiadujace (przerwa <= PT_GAPB bajtow) laczone w jeden bieg = JEDNA kopia prostokata (80 wierszy plan x w slow;
        ; kopiowane tez komorki miedzy pierscieniami - bufor tylny poza BOB-ami rowny czystemu, a BOB-y odtworzy bob_restore).
        tst.w   pt_fast_clean
        beq.s   .run
        tst.w   pt_xmode
        bne.s   .xin
        bsr     pt_xbegin               ; drain kolejki + stale (d4 = AMOD:DMOD, d5 = CON0:CON1); niszczy d0-d1/a0-a1
.xin:   movea.l pt_dstb,a1
        adda.l  d3,a1                   ; D = cel
        movea.l pt_img,a0               ; A = obraz klatki pierscienia (ciagly)
        ifd     PERF_WAITS
        bsr     pf_sub_begin
        endc
        WAITBLIT                        ; (tst.w DMACONR raz + btst #14; wg AGENTS par. 6)
        ifd     PERF_WAITS
        move.w  #15,-(sp)
        bsr     pf_sub_end
        endc
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  #CELL_BLIT_SIZE,BLTSIZE(a6)     ; start blitu
        ifd     DEBUG
        addq.l  #1,bq_stat_count        ; statystyki jak w bq_start (build DEBUG)
        add.l   #CELL_BLIT_COST,bq_stat_slots
        endc
        addq.w  #1,pt_stat_rings
        bra     .nx
.run:   addq.w  #1,pt_stat_rings
        tst.w   pt_sp_on
        beq.s   .nrun
        cmp.w   pt_sp_y,d1
        bne.s   .fl
        move.l  d3,d0
        sub.l   pt_sp_max,d0
        cmp.l   #PT_GAPB,d0
        bhi.s   .fl                     ; za duza przerwa: nowy bieg
        move.l  d3,pt_sp_max
        bra     .nx
.fl:    bsr     pt_spflush
.nrun:  move.w  d1,pt_sp_y
        move.l  d3,pt_sp_min
        move.l  d3,pt_sp_max
        move.w  #1,pt_sp_on
        bra     .nx
        ; --- sciezka ogolna (przesuniecie, obciecie, szew) ---
.gen:   tst.w   pt_xmode                ; (pierscienie sa zawsze x = 0 mod 16: sh = 0, jedna kolumna slow)
        bne.s   .gx                     ; wylacznosc blittera trwa albo zaczynamy serie (d4/d5 = stale z .tm)
        bsr     pt_xbegin
.gx:    movem.l d4-d7/a3-a4,-(sp)
        move.w  -4(a3),d0
        move.w  -2(a3),d1
        bsr     pt_geom                 ; d0 = c, d4 = pominiete wiersze, d5 = wiersze, d6 = wiersz torusa
        tst.w   d2
        beq.s   .sk
        bsr     pt_ring_dir             ; 1-2 blity bezposrednie (obciecie u gory/dolu, szew torusa)
        addq.w  #1,pt_stat_rings
.sk:    movem.l (sp)+,d4-d7/a3-a4
.nx:    dbf     d6,.lp
        bra     .done
        ; --- seria "rysuj wszystko" w buforze czystym (zmiana klatki, bufor niewazny): ciasna petla ---
        ; Wpis listy: flaga 0 = pomin, 1 = A -> D (obraz klatki, stale rejestry z pt_xbegin), 2 = sciezka ogolna (obciecie/szew).
        ; Na pierscien ok. 170 cykli (zamiast ok. 400): bez wpisow x/y, bez licznikow w pamieci, stale w rejestrach
        ; (a0 = obraz, a1 = BUF czystego, d5 = BLTSIZE); statystyki dolicza sie raz po serii.
.call:  tst.w   pt_xmode
        bne.s   .cx0
        bsr     pt_xbegin               ; d4/d5 = stale (AMOD:DMOD, CON0:CON1); niszczy d0-d1/a0-a1
.cx0:   movea.l pt_dstb,a1
        movea.l pt_img,a0
        ifd     A500_512
        moveq   #0,d7                   ; czysty: staly obraz, bez offsetu z d3
        tst.w   pt_fast_clean
        bne.s   .csrc
        movea.l pt_srcb,a0              ; tylny: baza czystego, offset w petli
        moveq   #-1,d7                  ; maska zachowuje caly offset
.csrc:
        endc
        move.w  #CELL_BLIT_SIZE,d5
        moveq   #0,d1                   ; licznik pierscieni sciezki szybkiej
.cl:    move.w  (a4)+,d2                ; flaga
        move.l  (a4)+,d3                ; przesuniecie
        addq.l  #4,a3                   ; (x, y niepotrzebne)
        subq.w  #1,d2
        bne.s   .cn1                    ; 0 -> -1 (pomin), 2 -> 1 (ogolna)
        ifd     A500_512
        move.l  d3,d0
        and.l   d7,d0
        add.l   a0,d0                   ; A = obraz lub czysty + offset
        move.l  d3,d2
        add.l   a1,d2                   ; D = cel + offset; oba adresy przed WAITBLIT
        WAITBLIT
        move.l  d0,BLTAPTH(a6)
        move.l  d2,BLTDPTH(a6)
        else
        WAITBLIT
        move.l  a0,BLTAPTH(a6)
        move.l  d3,d0
        add.l   a1,d0
        move.l  d0,BLTDPTH(a6)
        endc
        move.w  d5,BLTSIZE(a6)          ; start blitu
        addq.w  #1,d1
.cn2:   dbf     d6,.cl
        bra.s   .cend
.cn1:   bmi.s   .cn2                    ; flaga 0
        ifd     A500_512
        movem.l d1/d5-d7/a0-a1/a3-a4,-(sp) ; pt_geom niszczy d7, maske zrodla
        else
        movem.l d1/d5-d6/a0-a1/a3-a4,-(sp)
        endc
        move.w  -4(a3),d0
        move.w  -2(a3),d1
        bsr     pt_geom
        tst.w   d2
        beq.s   .cn3
        bsr     pt_ring_dir
        addq.w  #1,pt_stat_rings
.cn3:
        ifd     A500_512
        movem.l (sp)+,d1/d5-d7/a0-a1/a3-a4
        else
        movem.l (sp)+,d1/d5-d6/a0-a1/a3-a4
        endc
        bra.s   .cn2
.cend:  add.w   d1,pt_stat_rings
        ifd     DEBUG
        add.l   d1,bq_stat_count
        mulu.w  #CELL_BLIT_COST,d1
        add.l   d1,bq_stat_slots
        endc
.done:
        bsr     pt_spflush
        tst.w   pt_xmode
        beq.s   .dn
        bsr     pt_xend
.dn:    move.w  pt_c0,PS_C0(a2)
        move.w  pt_r0,PS_R0(a2)
        move.w  #1,PS_VALID(a2)
        move.w  pt_ring_gen,PS_GEN(a2)
        movem.l (sp)+,d2-d7/a0-a5
        rts

; ----------------------------------------------------------------------
; pt_apply_pending - obsluga oczekujacych lat dla bufora a5 (bit obslugi d7: 4 czysty, 1 = A, 2 = B)
; ----------------------------------------------------------------------
pt_apply_pending:
        movem.l d2-d7/a0-a5,-(sp)
        move.w  pt_n,d6
        subq.w  #1,d6
        bmi     .out
        ; stale trybu bezposredniego (jak w pt_ring_sync): czysty = A: obraz lat, inny = kopia z czystego
        movea.l SB_BASE(a5),a0
        move.l  a0,pt_dstb
        lea     scroll_clean,a0
        movea.l SB_BASE(a0),a0
        move.l  a0,pt_srcb
        clr.w   pt_fast_clean
        cmpa.l  #scroll_clean,a5
        bne.s   .sc
        move.w  #1,pt_fast_clean
.sc:    lea     pt_list,a3
.lp:    move.w  6(a3),d0
        and.w   d7,d0
        bne.s   .nx                     ; ten bufor juz obsluzony
        movem.l d6-d7/a3,-(sp)
        move.w  (a3),d0                 ; x
        move.w  2(a3),d1                ; y
        move.w  4(a3),d2                ; id
        move.w  d2,pt_cur_id
        bsr     pt_geom
        tst.w   d2
        beq.s   .sk
        move.w  pt_cur_id,d1
        mulu.w  #CELL_BYTES,d1
        movea.l pt_patches,a0
        adda.l  d1,a0
        tst.w   d7                      ; sh = x & 15 (pt_geom)
        bne.s   .q                      ; przesuniecie: sciezka kolejki (cookie-cut)
        ; --- x = 0 mod 16: 1-2 blity bezposrednie w trybie wylacznosci (jak pierscienie), bez kolejki ---
        move.l  a0,pt_img
        tst.w   pt_xmode
        bne.s   .dx
        bsr     pt_xbegin2              ; drain kolejki + stale rejestry; niszczy d0-d1/a0-a1 (zachowuje d2-d7)
.dx:    bsr     pt_ring_dir             ; (a0 = pt_img przeliczone w pt_ring_dir)
        bra.s   .sk
.q:     tst.w   pt_xmode                ; kolejka (alloc/commit) niedozwolona w wylacznosci
        beq.s   .q1
        movem.l d0-d1/a0,-(sp)
        bsr     pt_xend
        movem.l (sp)+,d0-d1/a0
.q1:    cmpa.l  #scroll_clean,a5
        bne.s   .cx
        bsr     pt_draw_clean
        bra.s   .sk
.cx:    bsr     pt_copy_x
.sk:    movem.l (sp)+,d6-d7/a3
        or.w    d7,6(a3)                ; bufor obsluzony (takze gdy lata poza oknem: pominieta)
.nx:    addq.l  #PT_ENT,a3
        dbf     d6,.lp
        tst.w   pt_xmode
        beq.s   .out
        bsr     pt_xend
.out:   movem.l (sp)+,d2-d7/a0-a5
        rts

; pt_xbegin2 - pt_xbegin z stalymi rejestrami wg trybu (pt_fast_clean): czysty AMOD = 0, DMOD = 34; kopia AMOD = DMOD = 34
;   Niszczy: d1/a0-a1 (d0, d2-d7 zachowane)
pt_xbegin2:
        movem.l d0/d4-d5,-(sp)
        move.l  #SCR_PLANE_STEP-2,d4
        tst.w   pt_fast_clean
        bne.s   .c
        move.l  #((SCR_PLANE_STEP-2)<<16)|(SCR_PLANE_STEP-2),d4
.c:     move.l  #BLT_COPY_CON0<<16,d5
        bsr     pt_xbegin
        movem.l (sp)+,d0/d4-d5
        rts

; ----------------------------------------------------------------------
; patch_frame - patrz naglowek pliku. Kolejnosc: lista pierscieni -> bufor czysty (pierscienie, lace) ->
;   bufor tylny (pierscienie, lace = kopie z czystego) -> usuniecie obsluzonych lat.
;   Koszt CPU: bez zmian 0,3 tys. cykli; z 20 pierscieniami ok. 20 x 800 + skan 3 tys. cykli (patrz raport).
; ----------------------------------------------------------------------
patch_frame:
        movem.l d2-d7/a0-a5,-(sp)
        clr.w   pt_stat_rings
        ifd     A500_512
        tst.w   pt_ahead_valid
        beq.s   .apok
        clr.w   pt_ahead_valid
        cmp.w   pt_ahead_frame,d2
        beq.s   .apok
        clr.w   ps_clean+PS_VALID       ; nietrafiona predykcja: przerysuj czysty
.apok:
        endc
        move.w  d0,d3
        lsr.w   #4,d3
        move.w  d3,pt_c0
        move.w  d1,d4
        lsr.w   #4,d4
        move.w  d4,pt_r0
        cmp.w   pt_ring_frame,d2
        beq.s   .rf
        move.w  d2,pt_ring_frame
        addq.w  #1,pt_ring_gen
.rf:    lea     ps_clean,a2
        tst.w   pt_ring_dirty
        bne.s   .scan
        tst.w   PS_VALID(a2)
        beq.s   .scan
        cmp.w   PS_C0(a2),d3
        bne.s   .scan
        cmp.w   PS_R0(a2),d4
        beq.s   .noscan
.scan:
        ifd     PERF_PATCH
        bsr     pf_sub_begin
        endc
        bsr     pt_scan
        ifd     PERF_PATCH
        move.w  #11,-(sp)
        bsr     pf_sub_end
        endc
        clr.w   pt_ring_dirty
.noscan:
        ; --- bufor czysty ---
        lea     scroll_clean,a5
        lea     ps_clean,a2
        ifd     PERF_PATCH
        bsr     pf_sub_begin
        endc
        bsr     pt_ring_sync
        ifd     PERF_PATCH
        move.w  #12,-(sp)
        bsr     pf_sub_end
        endc
        moveq   #4,d7
        ifd     PERF_PATCH
        bsr     pf_sub_begin
        endc
        bsr     pt_apply_pending
        ifd     PERF_PATCH
        move.w  #14,-(sp)
        bsr     pf_sub_end
        endc
        ; --- bufor tylny ---
        movea.l disp_back_sb,a5
        lea     ps_a,a2
        moveq   #1,d7
        cmpa.l  #scroll_a,a5
        beq.s   .isa
        lea     ps_b,a2
        moveq   #2,d7
.isa:
        ifd     PERF_PATCH
        bsr     pf_sub_begin
        endc
        bsr     pt_ring_sync
        ifd     PERF_PATCH
        move.w  #12,-(sp)
        bsr     pf_sub_end
        endc
        ifd     PERF_PATCH
        bsr     pf_sub_begin
        endc
        bsr     pt_apply_pending
        ifd     PERF_PATCH
        move.w  #14,-(sp)
        bsr     pf_sub_end
        endc
        ; --- usuniecie obsluzonych (done == 7) ---
        lea     pt_list,a0
        movea.l a0,a1
        move.w  pt_n,d1
        moveq   #0,d2                   ; nowa liczba
        subq.w  #1,d1
        bmi.s   .cd
.cl:    cmp.w   #PT_ALLDONE,6(a0)
        beq.s   .cs
        move.l  (a0),(a1)+
        move.l  4(a0),(a1)+
        addq.w  #1,d2
.cs:    addq.l  #PT_ENT,a0
        dbf     d1,.cl
.cd:    move.w  d2,pt_n
        movem.l (sp)+,d2-d7/a0-a5
        rts

        ifd     A500_512
; patch_ahead - rysuje przewidywana klatke tylko w buforze czystym.
; Wejscie: d0.w = przewidywana klatka 0..5, a6 = CUSTOM.
; Wyjscie: ps_clean ma przyszle pokolenie; d0-d1/a0-a1 robocze, reszta zachowana.
; Oryginal SMS: brak; optymalizacja po ostatnim odczycie czystego tla w ramce.
; Oczekujace laty musza byc pustymi polami juz wyczyszczonymi w tle.
patch_ahead:
        cmp.w   pt_ring_frame,d0
        beq     .r
        tst.w   pt_ring_n
        beq     .r
        tst.w   pt_ring_dirty
        bne     .r
        move.w  pt_n,d1
        beq.s   .patches_ok
        subq.w  #1,d1
        lea     pt_list,a0
.patches:
        cmp.w   #PATCH_EMPTY,4(a0)
        bne.s   .r
        btst    #2,7(a0)                ; bit 2 slowa done: czysty juz poprawiony
        beq.s   .r
        lea     PT_ENT(a0),a0
        dbf     d1,.patches
.patches_ok:
        tst.w   ps_clean+PS_VALID
        beq.s   .r
        movem.l d2-d7/a2-a5,-(sp)
        move.w  pt_stat_rings,-(sp)
        move.w  pt_ring_frame,-(sp)
        move.w  pt_ring_gen,-(sp)
        move.w  d0,pt_ahead_frame
        move.w  d0,pt_ring_frame
        addq.w  #1,pt_ring_gen
        lea     ps_clean,a2
        lea     scroll_clean,a5
        bsr     pt_ring_sync
        move.w  (sp)+,pt_ring_gen
        move.w  (sp)+,pt_ring_frame
        move.w  (sp)+,pt_stat_rings
        move.w  #1,pt_ahead_valid
        movem.l (sp)+,d2-d7/a2-a5
.r:     rts
        endc

        section bss,bss
        even
pt_patches:     ds.l    1
pt_tab:         ds.l    1
pt_layout:      ds.l    1
pt_ringbits:    ds.l    1
pt_tabn:        ds.w    1
pt_lw:          ds.w    1
pt_lh:          ds.w    1
pt_n:           ds.w    1
pt_overflow:    ds.w    1
pt_stat_rings:  ds.w    1
pt_xmode:       ds.w    1               ; 1 = seria pierscieni w wylacznosci blittera
pt_ring_n:      ds.w    1
pt_ring_dirty:  ds.w    1
pt_ring_frame:  ds.w    1
pt_ring_gen:    ds.w    1
        ifd     A500_512
pt_ahead_valid: ds.w    1
pt_ahead_frame: ds.w    1
        endc
pt_c0:          ds.w    1
pt_r0:          ds.w    1
pt_oc0:         ds.w    1
pt_rflag:       ds.w    1
pt_c1:          ds.w    1
pt_key:         ds.w    4               ; klucz ostatniego skanu: bx0, bx1, by0, by1
pt_scan_over:   ds.w    1               ; skany okna z przepelnieniem listy pierscieni (> PT_RMAX), nie pierscienie
pt_sp_on:       ds.w    1               ; 1 = otwarty bieg kopii wierszem (bufor tylny)
pt_sp_y:        ds.w    1
pt_sp_min:      ds.l    1
pt_sp_max:      ds.l    1
pt_roff:        ds.l    1
pt_cur_id:      ds.w    1
pt_oc1:         ds.w    1
pt_ot:          ds.w    1
pt_ob:          ds.w    1
pt_fast_clean:  ds.w    1
pt_evict:       ds.w    1
pt_dstb:        ds.l    1
pt_srcb:        ds.l    1
pt_img:         ds.l    1
ps_clean:       ds.b    PS_SIZE
ps_a:           ds.b    PS_SIZE
ps_b:           ds.b    PS_SIZE
pt_list:        ds.b    PT_MAX*PT_ENT
pt_ring_list:   ds.b    PT_RMAX*4
pt_ring_geo:    ds.b    PT_RMAX*PT_GEO

        section data_c,data_c
        even
pt_ones:        dc.w    $ffff,$ffff     ; stala maska A (2 slowa) dla lat przesunietych
