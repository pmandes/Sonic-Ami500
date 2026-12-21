; bob.s - BOB-y: obiekty i Sonic rysowane blitterem na buforze tylnym (WP-P6), plan-platforma.md par. 6.1-6.3
;
; Kontrakt rysowania [K]: lista drawables w kolejnosci TABLICY SPRITE'OW SMS (nizszy indeks = blizej widza; wg
; tools/test/sprite_model.py: wpisy Sonica 12.. leza przed obiektami slotow 1..31, a w obrebie obiektu draw_sprite
; funkcji przed jego mapa; zatem lista platformy = rs_sonic[0..n_sonic) potem rs_main[0..n_main)). Renderer rysuje od
; KONCA listy (tyl -> przod): ostatni element pierwszy, pierwszy na wierzchu. Limit BOB_MAX = 24 BOB-ow na ramke:
; nadmiar (koniec listy, czyli te najdalsze) pomijany, licznik bob_dropped.
; Wpis listy (6 B): frame_id.w, x.w, y.w - polozenie punktu odniesienia na ekranie logicznym 256x192 (ze znakiem);
; klatka = tablica 16 B (BOB_*), dane i maska x5 w puli Chip; y + 1 (SMS_Y_BIAS: VDP rysuje linie nizej), potem oy.
;
; Rysowanie (jeden blit na BOB, dwa przy szwie torusa): A = maska, B = dane, C = D = bufor tylny,
; BLTCON0 = (sh<<12)|$0FCA, BLTCON1 = sh<<12, sh = (wx & 15), wx = camX + x + ox (swiat). Szerokosc wb = w + 1 slow
; (dodatkowe slowo przeniesienia przesuniecia), gdy sh + wpx > 16 w; wtedy ALWM = 0 i modulo zrodel -2 (czytane
; slowo za wierszem jest maskowane). Przycinanie:
;   - poziome co do slowa do [C0-1, C0+16] (C0 = camX >> 4): pierwsze slowo celu to slowo ochronne C0-1 (niewidoczne,
;     przyjmuje przeniesienie), n pominietych slow zrodla; prawy skraj C0+16 (dalsze slowa niepotrzebne); ALWM = $FFFF
;     po obcieciu. BOB calkiem poza oknem - pominiety;
;   - pionowe do widocznych wierszy [camY, camY+192) (wskazniki zrodel + wiersze * 5 * w * 2);
;   - szew torusa (wiersz 207 -> 0): dwa blity.
; Odtwarzanie tla: przy rysowaniu dopisywany jest do listy odtworzen BUFORA wpis odtworzenia 14 B (A = to samo
; miejsce w buforze czystym, D = bufor, $09F0). bob_restore (zawsze po scroll_render_frame, patrz nizej)
; programuje blitter wg tych wpisow raz, gdy bufor jest znow tylny.
;
; UWAGA (odstepstwo od par. 6.3 i 7.4 - kolejnosc odtworzenia): plan kazal kolejkowac odtworzenie zaraz po VBlanku,
; PRZED tickiem rdzenia (z czystego sprzed przewiniecia). To jest bledne, gdy kamera wraca przez granice kolumny
; (kolumna BOB-a lezy w oknie bufora a poza oknem czystego sprzed 1 ramki - kopia dala by smieci w slowie, ktore
; po powrocie okna jest wazne i nie jest wypelniane ponownie). Dlatego bob_restore wolamy PO scroll_render_frame
; (okno czystego = okno bufora), a kopia z czystego jest wtedy dokladna i idempotentna (takze po przebudowie).
; Koszt: blitter w czasie ticku nie jest wykorzystany przez odtworzenia (ok. 3 tys. slotow); decyzja do pomiaru P8.
;
; Sonic: klatki (tylko dane, pamiec ogolna) kopiowane przez CPU do gniazda Chip przy zmianie klatki, maska
; rozwijana x5 z planu 4 (klatka z flaga bit0). Gniazdo = dane (n B) + maska (n B) + 2 B; klucz pamieci = adres wpisu.
;
; API (a6 = CUSTOM; ABI: d2-d7/a2-a6 zachowane):
;   bob_init        a0 = tablica klatek (frames.bin, 16 B/klatke), a1 = pula Chip (bobdata), a2 = pula Sonica
;                   (sonic.bin, pamiec ogolna)                                              Niszczy: d0-d1/a0
;   bob_reset       (bez wejscia) uniewaznia listy odtworzen obu buforow i pamiec Sonica     Niszczy: d0
;   bob_restore     odtwarza tlo (sesja wylacznosci blittera) wg listy listy bufora tylnego (disp_back_sb) i czysci ja
;   bob_draw_list   a0 = lista (6 B/wpis), d0.w = n, d1.w = camX, d2.w = camY: rysuje od konca (n > 24 -> 24)
;   bob_new_frame   zeruje liczniki ramki (bob_stat_drawn/blits)
; Statystyki (W, xdef): bob_dropped_l (suma pominietych), bob_stat_drawn (narysowane w ramce), bob_rl_over (przepelnienia
;   listy odtworzen).

        include "render.i"
        include "macros.i"
        include "gen/assets.i"

        xref    blitq_exclusive, blitq_exclusive_end
        xref    bq_stat_count, bq_stat_slots
        xref    scroll_clean, scroll_a, disp_back_sb
        xref    cells_rmod13
        xref    prio_note, prio_begin
        ifd     PERF_STAGES
        xref    pf_sub_begin, pf_sub_end
        endc
        xdef    bob_init, bob_reset, bob_restore, bob_draw_list, bob_new_frame
        xdef    bob_ftab, bob_pool
        xdef    bob_dbg, bob_dropped_l, bob_stat_drawn, bob_rl_over, bob_sonic_loads

RL_MAX          equ 64
        ifne    BOB_ENTRY_SIZE-16
        fail    "bob_one: indeks klatki zaklada BOB_ENTRY_SIZE = 16"
        endc
        ifgt    BOB_MAX*2-RL_MAX
        fail    "lista odtwarzania musi pomiescic 2 wpisy na BOB"
        endc
        ifnd    SC_N
        ifd     A500_512
SC_N            equ 4
        else
SC_N            equ 16          ; liczba gniazd pamieci podrecznej klatek Sonica (potega 2); test p6_bob (zasoby fixture: 4 klatki) buduje z SC_N=2
        endc
        endc
        ifd     A500_512
        ifnd    TEST_BUILD
SONIC512        equ 1
        endc
        endc
SC_SLOT         equ SONIC_SLOT_BYTES+2  ; rozmiar gniazda (parzysty)
RL_HDR          equ 4
RL_ENT          equ 14          ; wpis odtworzenia: mody.l (AMOD:DMOD) apt.l dpt.l size.w
RL_SIZE         equ RL_HDR+RL_MAX*RL_ENT

        section code,code

; ----------------------------------------------------------------------
; bob_init - zapamietuje wskazniki, zeruje listy odtworzen i pamiec klatki Sonica
; ----------------------------------------------------------------------
bob_init:
        move.l  a0,bob_ftab
        move.l  a1,bob_pool
        move.l  a2,bob_spool
; ----------------------------------------------------------------------
; bob_reset - uniewaznia listy odtworzen obu buforow i pamiec klatki Sonica (po przebudowie okna:
;   status 1 / restart / wejscie z ekranow). Wskazniki z bob_init zostaja.
;   Wejscie : -   Wyjscie: -   Niszczy: d0/a0   Koszt: ok. 150 cykli
; ----------------------------------------------------------------------
bob_reset:
        moveq   #0,d0
        move.w  d0,bob_rl_a
        move.w  d0,bob_rl_b
        move.l  d0,bob_dropped_l
        move.w  d0,bob_rl_over
        move.w  d0,bob_stat_drawn
        move.w  d0,sonic_inq
        move.w  d0,bob_sonic_loads
        lea     sonic_keys,a0
        moveq   #SC_N-1,d0
.k:     move.l  #-1,(a0)+                ; pamiec podreczna Sonica pusta
        dbf     d0,.k
        rts

bob_new_frame:
        clr.w   bob_stat_drawn
        rts

; ----------------------------------------------------------------------
; bob_restore - odtworzenie tla pod BOB-ami poprzedniego uzycia bufora tylnego (tryb wylacznosci blittera)
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0-a1 (d2-d3/a2-a3 zachowane)
;   Algorytm: wpis listy (14 B: AMOD:DMOD.l, APT.l = czysty, DPT.l = bufor, BLTSIZE.w) -> bezposrednio do rejestrow
;   blittera (kopia A -> D, stale CON0/CON1/AFWM/ALWM ustawione raz na serie). blitq_exclusive (drain kolejki) na
;   poczatku, blitq_exclusive_end na koncu; w trakcie CPU nie uzywa kolejki.
;   Koszt   : ok. 250 cykli CPU na wpis + czekanie na blitter (poprzednio ok. 4,4 linii na wpis przez kolejke i przerwania).
; ----------------------------------------------------------------------
bob_restore:
        movem.l d2-d3/a2-a3,-(sp)
        movea.l disp_back_sb,a0
        lea     bob_rl_a,a2
        cmpa.l  #scroll_a,a0
        beq.s   .l
        lea     bob_rl_b,a2
.l:     move.w  (a2),d2
        beq.s   .out
        clr.w   (a2)
        lea     RL_HDR(a2),a3
        subq.w  #1,d2
        bsr     blitq_exclusive         ; niszczy d0-d1/a0-a1
        move.l  #BLT_COPY_CON0<<16,BLTCON0(a6)  ; BLTCON0 = $09F0, BLTCON1 = 0
        moveq   #-1,d0
        move.l  d0,BLTAFWM(a6)          ; BLTAFWM, BLTALWM
.lp:
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        WAITBLIT
        ifd     PERF_STAGES
        move.w  #14,-(sp)
        bsr     pf_sub_end
        endc
        move.l  (a3)+,BLTAMOD(a6)       ; BLTAMOD, BLTDMOD
        move.l  (a3)+,BLTAPTH(a6)
        move.l  (a3)+,BLTDPTH(a6)
        move.w  (a3)+,d0
        move.w  d0,BLTSIZE(a6)          ; start blitu
        ifd     DEBUG
        addq.l  #1,bq_stat_count
        move.w  d0,d1
        lsr.w   #6,d1                   ; wiersze
        and.w   #$3f,d0                 ; slowa
        mulu.w  d0,d1
        add.l   d1,d1                   ; sloty kopii A->D: 2 na slowo
        add.l   d1,bq_stat_slots
        endc
        dbf     d2,.lp
        bsr     blitq_exclusive_end     ; czeka na ostatni blit, oddaje blitter kolejce
.out:   movem.l (sp)+,d2-d3/a2-a3
        rts

; ----------------------------------------------------------------------
; bob_draw_list - rysuje liste od konca do poczatku
;   Wejscie : a0 = lista (frame_id.w, x.w, y.w) x d0.w, d0.w = n, d1.w = camX, d2.w = camY, a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
; ----------------------------------------------------------------------
bob_draw_list:
        movem.l d2-d7/a2-a5,-(sp)
        move.w  d1,bob_camx
        move.w  d2,bob_camy
        lsr.w   #4,d1
        move.w  d1,bob_c0
        clr.w   sonic_inq
        movem.l d0-d1/a0,-(sp)
        bsr     prio_begin
        movem.l (sp)+,d0-d1/a0
        moveq   #0,d3                   ; (add.l ponizej: czyste starsze slowo)
        move.w  d0,d3
        cmp.w   #BOB_MAX,d3
        bls.s   .nc
        sub.w   #BOB_MAX,d3
        add.l   d3,bob_dropped_l
        move.w  #BOB_MAX,d0
.nc:    movea.l a0,a2
        movea.l disp_back_sb,a0
        lea     bob_rl_a,a3
        cmpa.l  #scroll_a,a0
        beq.s   .l
        lea     bob_rl_b,a3
.l:     move.l  a3,bob_rl_cur
        moveq   #0,d1
        move.w  (a3),d1
        mulu.w  #RL_ENT,d1              ; (raz na liste; zwykle liczba wpisow = 0 po bob_restore)
        lea     RL_HDR(a3,d1.l),a1
        move.l  a1,bob_rl_wp            ; wskaznik pierwszego wolnego wpisu odtworzenia
        tst.w   d0
        beq.s   .out
        move.w  d0,d4
        movem.l d0-d1/a0-a1,-(sp)
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        bsr     blitq_exclusive         ; BOB-y programuja blitter bezposrednio (kolejka nieuzywana)
        ifd     PERF_STAGES
        move.w  #16,-(sp)
        bsr     pf_sub_end
        endc
        movem.l (sp)+,d0-d1/a0-a1
        mulu.w  #6,d0
        adda.l  d0,a2                   ; za ostatnim wpisem
        subq.w  #1,d4
.lp:    subq.l  #6,a2
        move.w  (a2),d0
        move.w  2(a2),d1
        move.w  4(a2),d2
        bsr     bob_one
        dbf     d4,.lp
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        bsr     blitq_exclusive_end     ; ostatni blit BOB-a konczy sie przed priorytetem
        ifd     PERF_STAGES
        move.w  #16,-(sp)
        bsr     pf_sub_end
        endc
.out:   movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; bob_one - rysuje jeden BOB (wewnetrzna)
;   Wejscie : d0.w = frame_id, d1.w = x, d2.w = y (ekran logiczny), bob_camx/camy/c0, a6 = CUSTOM
;   Niszczy : d0-d7/a0-a5 (wolajacy zachowuje: d4 petli, a2 wskaznik listy)
;   Algorytm: jak w naglowku pliku. Koszt: ok. 1,2 tys. cykli (BOB 3 slowa, bez szwu) + bob_emit (ok. 450 cykli; blitter programowany bezposrednio).
; ----------------------------------------------------------------------
bob_one:
        movem.l d4/a2,-(sp)
        ext.l   d0
        lsl.l   #4,d0                   ; * BOB_ENTRY_SIZE (16 B; tanio przesunieciem)
        movea.l bob_ftab,a2
        adda.l  d0,a2                   ; a2 = klatka
        move.w  BOB_W(a2),d3            ; d3 = w (slowa)
        beq     .out
        move.w  BOB_H(a2),d4
        move.w  d4,v_cur_h
        move.w  BOB_WPX(a2),v_cur_wpx
        add.w   BOB_OX(a2),d1           ; xs
        add.w   BOB_OY(a2),d2
        addq.w  #1,d2                   ; ys (SMS_Y_BIAS)
        move.w  d1,d6
        add.w   bob_camx,d6             ; wx
        move.w  d6,v_wx
        move.w  d2,d7
        add.w   bob_camy,d7
        move.w  d7,v_wy0                ; wy (przed przycieciem)
        ; --- przycinanie pionowe ---
        moveq   #0,d5                   ; r0 = wiersze pominiete u gory
        tst.w   d2
        bpl.s   .t1
        move.w  d2,d5
        neg.w   d5
.t1:    move.w  #SCR_VIS_H,d0
        sub.w   d2,d0                   ; 192 - ys
        cmp.w   d4,d0
        bge.s   .t2
        move.w  d0,d4                   ; r1 = 192 - ys
.t2:    sub.w   d5,d4                   ; hc = r1 - r0
        ble     .out
        add.w   d5,d7                   ; wiersz swiata pierwszego rysowanego wiersza
        move.w  d7,v_wy
        move.w  d4,v_hc
        move.w  d5,v_r0
        ; --- poziomo: slowo celu c, przesuniecie sh, dodatkowe slowo ---
        move.w  d6,d7
        and.w   #15,d7                  ; sh
        asr.w   #4,d6                   ; c
        move.w  BOB_WPX(a2),d0
        add.w   d7,d0
        move.w  d3,d1
        lsl.w   #4,d1                   ; 16 w
        moveq   #0,d2                   ; d2 = dodatkowe slowo
        cmp.w   d1,d0
        ble.s   .nx
        moveq   #1,d2
.nx:    move.w  d3,d1
        add.w   d2,d1                   ; wb = w + extra
        move.w  bob_c0,d0
        subq.w  #1,d0
        sub.w   d6,d0                   ; n = (C0-1) - c
        bpl.s   .n1
        moveq   #0,d0
.n1:    cmp.w   d3,d0
        bhs     .out                    ; n >= w: wszystko w niewidocznym slowie
        move.w  d0,v_n
        sub.w   d0,d1                   ; wb' = wb - n
        add.w   d0,d6                   ; d6 = pierwsze slowo celu
        move.w  bob_c0,d0
        add.w   #WIN_COLS,d0
        sub.w   d6,d0                   ; dostepne slowa = C0 + 17 - d6
        ble     .out
        move.w  #$ffff,v_lwm
        cmp.w   d0,d1
        bhi.s   .cut
        tst.w   d2
        beq.s   .lw
        clr.w   v_lwm                   ; ostatnie slowo = dodatkowe (przeniesienie): A = 0
        bra.s   .lw
.cut:   move.w  d0,d1                   ; obciecie z prawej
        ; Przeniesienie przesuwnika: dolne sh bitow ostatniego slowa maski trafilyby na poczatek nastepnego wiersza
        ; (rejestr poprzedniego slowa nie jest zerowany miedzy wierszami) - maskujemy je w ALWM (i tak leza za obcieciem).
        move.w  #$ffff,d0
        lsl.w   d7,d0                   ; $FFFF << sh
        move.w  d0,v_lwm
.lw:    move.w  d1,v_wb
        move.w  d7,d0
        ror.w   #4,d0                   ; sh << 12 (sh < 16)
        move.w  d0,v_con1
        or.w    #BLT_COOKIE_CON0,d0
        move.w  d0,v_con0
        move.w  d3,d0
        sub.w   d1,d0
        add.w   d0,d0                   ; smod = 2w - 2wb'
        move.w  d0,v_smod
        move.w  #SCR_PLANE_STEP,d0
        sub.w   d1,d0
        sub.w   d1,d0                   ; dmod = 36 - 2wb'
        move.w  d0,v_dmod
        ; --- wskazniki zrodel ---
        move.w  d3,d0
        mulu.w  BOB_H(a2),d0
        ifd     A500_512
        move.l  d0,d5
        lsl.l   #2,d0
        add.l   d5,d0
        add.l   d0,d0                   ; 10*h*w: mniej cykli niz drugie MULU
        else
        mulu.w  #SCR_PLANES*2,d0                  ; d0 = n bajtow danych = h w 10
        endc
        move.l  d0,d5
        btst    #0,BOB_FLAGS+1(a2)
        bne.s   .son
        movea.l bob_pool,a0
        adda.l  BOB_DATA(a2),a0
        bra.s   .src
.son:   bsr     sonic_load              ; a0 = gniazdo (niszczy d0-d1/a1; d5 zachowane)
        move.w  #1,sonic_inq
.src:   movea.l a0,a1
        adda.l  d5,a1                   ; a1 = maska
        ifd     A500_512
        move.w  v_r0,d0
        or.w    v_n,d0
        beq.s   .unclipped              ; zwykly przypadek: oba offsety sa zerowe
        endc
        move.w  v_r0,d0
        mulu.w  d3,d0
        mulu.w  #SCR_PLANES*2,d0                  ; wiersze pominiete * 5 * w * 2
        moveq   #0,d1                   ; (add.l nizej: gorne slowo d1 musi byc zerem)
        move.w  v_n,d1
        add.w   d1,d1
        add.l   d1,d0                   ; + 2 n
        adda.l  d0,a0                   ; B = dane
        adda.l  d0,a1                   ; A = maska
        ifd     A500_512
.unclipped:
        endc
        exg     a0,a1                   ; a0 = A (maska), a1 = B (dane)
        ; --- cel: wiersz torusa, bufory ---
        move.w  v_wy,d0
        move.w  d0,d1
        lsr.w   #4,d0
        lea     cells_rmod13,a2
        moveq   #0,d2
        move.b  0(a2,d0.w),d2
        lsl.w   #4,d2
        and.w   #15,d1
        add.w   d1,d2                   ; d2 = wiersz torusa
        move.w  d6,d1
        ext.l   d1
        add.l   d1,d1                   ; 2 * pierwsze slowo
        move.w  d2,d0
        mulu.w  #SCR_ROW_BYTES,d0
        add.l   d1,d0                   ; przesuniecie celu
        movea.l disp_back_sb,a2
        movea.l SB_BASE(a2),a2
        adda.l  d0,a2                   ; a2 = cel w buforze tylnym
        lea     scroll_clean,a3
        movea.l SB_BASE(a3),a3
        adda.l  d0,a3                   ; a3 = to samo w czystym
        move.w  #SCR_TORUS_H,d0
        sub.w   d2,d0                   ; wiersze do szwu
        move.w  v_hc,d4
        cmp.w   d0,d4
        bls.s   .one
        sub.w   d0,d4                   ; reszta po szwie
        move.w  d4,v_h2
        move.w  d0,d4                   ; wiersze czesci 1
        bsr     bob_emit
        ; czesc 2: zrodla za czescia 1, cel od wiersza 0 torusa
        move.w  d4,d0
        mulu.w  d3,d0
        mulu.w  #SCR_PLANES*2,d0
        adda.l  d0,a0
        adda.l  d0,a1
        move.w  d6,d1
        ext.l   d1
        add.l   d1,d1
        movea.l disp_back_sb,a2
        movea.l SB_BASE(a2),a2
        adda.l  d1,a2
        lea     scroll_clean,a3
        movea.l SB_BASE(a3),a3
        adda.l  d1,a3
        move.w  v_h2,d4
.one:   bsr     bob_emit
        addq.w  #1,bob_stat_drawn
        ; --- priorytet kafli: prostokat BOB-a w swiecie ---
        move.w  v_wx,d0
        move.w  d0,d2
        move.w  v_cur_wpx,d1
        add.w   d1,d2
        subq.w  #1,d2                   ; x1
        move.w  v_wy0,d1                ; y0
        move.w  v_cur_h,d3
        add.w   d1,d3
        subq.w  #1,d3                   ; y1
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        bsr     prio_note
        ifd     PERF_STAGES
        move.w  #12,-(sp)
        bsr     pf_sub_end
        endc
.out:   movem.l (sp)+,d4/a2
        rts

; ----------------------------------------------------------------------
; bob_emit - rysowanie jednej czesci BOB-a: programuje blitter bezposrednio (sesja wylacznosci z bob_draw_list)
;   i dopisuje wpis odtworzenia do listy bufora
;   Wejscie : a0 = A (maska), a1 = B (dane), a2 = cel w buforze tylnym, a3 = to samo miejsce w czystym,
;             d4.w = wiersze pikseli czesci (1-32), v_wb/v_smod/v_dmod/v_con0/v_con1/v_lwm, a6 = CUSTOM
;   Wyjscie : -   Niszczy: d0-d1 (reszta zachowana, takze a0-a1)
;   Algorytm: liczba wierszy plan = 5 d4 (przesuniecia i dodawanie); WAITBLIT (poprzedni blit liczyl sie rownolegle z
;   geometria tego BOB-a), potem rejestry: BLTCON0/1, AFWM/ALWM, mody C/B/A/D, wskazniki C/B/A/D, BLTSIZE (start).
;   Wpis odtworzenia (14 B) pisany wskaznikiem bob_rl_wp.
;   Koszt   : ok. 450 cykli CPU (zamiast ok. 600 + kolejka: alloc, wpis 36 B, commit, start blitu, przerwanie).
;   Mulu na sloty tylko w buildzie DEBUG (statystyka).
; ----------------------------------------------------------------------
bob_emit:
        movem.l d5-d6/a0,-(sp)          ; (a0 = A potrzebne wolajacemu do czesci 2)
        ifd     BOB_DBG
        move.l  a0,bob_dbg              ; diagnostyka testu p6_bob: ostatni wpis rysowania (A, B, cel, parametry)
        move.l  a1,bob_dbg+4
        move.l  a2,bob_dbg+8
        move.w  v_wb,bob_dbg+12
        move.w  v_smod,bob_dbg+14
        move.w  v_dmod,bob_dbg+16
        move.w  v_con0,bob_dbg+18
        move.w  v_lwm,bob_dbg+20
        move.w  d4,bob_dbg+22
        endc
        move.w  d4,d6
        add.w   d6,d6
        add.w   d6,d6
        add.w   d4,d6                   ; d6 = wiersze plan = 5 * wiersze pikseli
        lsl.w   #6,d6
        or.w    v_wb,d6                 ; BLTSIZE
        move.w  v_dmod,d0
        move.w  v_smod,d1
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        WAITBLIT                        ; poprzedni blit (jesli jeszcze trwa)
        ifd     PERF_STAGES
        move.w  #11,-(sp)
        bsr     pf_sub_end
        endc
        move.l  v_con0,BLTCON0(a6)      ; v_con0, v_con1 sasiednie: BLTCON0 + BLTCON1
        move.w  #$ffff,BLTAFWM(a6)
        move.w  v_lwm,BLTALWM(a6)
        move.w  d0,BLTCMOD(a6)
        move.w  d1,BLTBMOD(a6)
        move.w  d1,BLTAMOD(a6)
        move.w  d0,BLTDMOD(a6)
        move.l  a2,BLTCPTH(a6)
        move.l  a1,BLTBPTH(a6)
        move.l  a0,BLTAPTH(a6)
        move.l  a2,BLTDPTH(a6)
        move.w  d6,BLTSIZE(a6)          ; start blitu
        ifd     DEBUG
        addq.l  #1,bq_stat_count
        move.w  d6,d5
        lsr.w   #6,d5
        mulu.w  v_wb,d5                 ; slowa
        lsl.l   #2,d5                   ; sloty cookie-cut (4 kanaly)
        add.l   d5,bq_stat_slots
        endc
        ; --- wpis odtworzenia do listy bufora ---
        movea.l bob_rl_cur,a0
        move.w  (a0),d5
        cmp.w   #RL_MAX,d5
        bhs.s   .over
        addq.w  #1,(a0)
        movea.l bob_rl_wp,a0            ; wskaznik wpisu (zamiast mulu)
        move.w  d0,(a0)+                ; AMOD = DMOD (kopia czysty -> bufor: ten sam krok)
        move.w  d0,(a0)+
        move.l  a3,(a0)+                ; APT = czysty
        move.l  a2,(a0)+                ; DPT = bufor
        move.w  d6,(a0)+                ; BLTSIZE
        move.l  a0,bob_rl_wp
        bra.s   .out
.over:  addq.w  #1,bob_rl_over
.out:   movem.l (sp)+,d5-d6/a0
        rts

; ----------------------------------------------------------------------
; sonic_load - zapewnia klatke Sonica w gniezdzie Chip (pamiec podreczna SC_N gniazd, odwzorowanie bezposrednie)
;   Wejscie : a2 = wpis klatki (flaga Sonica), a6 = CUSTOM; A500_512: d5.l = h*w*10 (dlugosc danych)
;   Wyjscie : a0 = gniazdo (dane od +0, maska x5 od +n, n = h w 10)   Niszczy: d0-d1/a1 (reszta zachowana)
;   Algorytm: indeks gniazda = (numer klatki) mod SC_N; klucz = adres wpisu (sonic_keys). Trafienie -> tylko adres
;   gniazda (ok. 150 cykli). Chybienie (pierwsze uzycie klatki albo kolizja klatek odleglych o wielokrotnosc SC_N):
;   jesli w tej ramce zakolejkowano juz rysowanie z gniazda (sonic_inq) - najpierw WAITBLIT (sesja wylacznosci; kopiowanie nad
;   gniazdem czytanym przez blitter); potem kopia danych + rozwiniecie maski: na wiersz piksela 5 w slow danych
;   (p0-p3 i p4), potem p4 x 5 do maski. w = 2: dlugie slowa (186 cykli na wiersz, 32 wiersze = ok. 6 tys. cykli);
;   w = 1: slowa (120 cykli/wiersz); inne w: petla ogolna (wolna, nieuzywana przez dane GHZ1 - Sonic ma w <= 2).
;   Pamiec podreczna usuwa ok. 6 tys. cykli (13 linii) z kazdej ramki ze zmiana klatki Sonica po pierwszym przejsciu
;   przez cykl animacji.
; ----------------------------------------------------------------------
sonic_load:
        move.l  a2,d0
        sub.l   bob_ftab,d0
        lsr.l   #4,d0                   ; numer klatki (wpis 16 B)
        and.w   #SC_N-1,d0
        move.w  d0,d1
        mulu.w  #SC_SLOT,d0             ; przesuniecie gniazda
        lea     sonic_slot,a0
        adda.l  d0,a0                   ; a0 = gniazdo
        add.w   d1,d1
        add.w   d1,d1
        lea     sonic_keys,a1
        adda.w  d1,a1                   ; a1 = klucz gniazda
        cmpa.l  (a1),a2
        bne.s   .ld
        rts
.ld:    move.l  a2,(a1)
        move.l  a0,sonic_sp
        tst.w   sonic_inq
        beq.s   .go
        WAITBLIT                        ; blit czytajacy gniazdo musi sie skonczyc (sesja wylacznosci: kolejka pusta)
        clr.w   sonic_inq
.go:
        ifd     SONIC512
        movem.l d2-d7/a2-a5,-(sp)
        else
        movem.l d2-d7/a2-a4,-(sp)
        endc
        addq.w  #1,bob_sonic_loads
        ifd     PERF_STAGES
        bsr     pf_sub_begin
        endc
        movea.l bob_spool,a0
        ifd     SONIC512
        movea.l a0,a4                   ; baza pliku slownika
        move.l  BOB_DATA(a2),d0
        divu.w  #5,d0                   ; 10 B starego paska -> 2 B tablicy
        and.l   #$ffff,d0
        adda.l  d0,a0
        else
        adda.l  BOB_DATA(a2),a0         ; zrodlo (pamiec ogolna)
        endc
        movea.l sonic_sp,a1             ; dane (gniazdo wybrane wyzej)
        move.w  BOB_W(a2),d3
        move.w  BOB_H(a2),d2
        ifd     A500_512
        lea     0(a1,d5.l),a3           ; bob_one juz policzyl h*w*10
        else
        move.w  d3,d0
        mulu.w  d2,d0
        mulu.w  #SCR_PLANES*2,d0                  ; n
        lea     0(a1,d0.l),a3           ; maska
        endc
        subq.w  #1,d2                   ; licznik wierszy
        ifd     SONIC512
        cmp.w   #2,d3
        beq.s   .dict2
.dict1:
        moveq   #0,d0
        move.w  (a0)+,d0
        lea     0(a4,d0.l),a2
        move.w  (a2)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a2)+,d0
        move.w  d0,(a1)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        dbf     d2,.dict1
        bra     .end
.dict2:
        moveq   #0,d0
        move.w  (a0)+,d0
        lea     0(a4,d0.l),a2
        move.w  (a0)+,d0
        lea     0(a4,d0.l),a5
        ; Cztery plany bez DBF: mniej skokow dla kazdego wiersza Sonica.
        move.w  (a2)+,(a1)+
        move.w  (a5)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a5)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a5)+,(a1)+
        move.w  (a2)+,(a1)+
        move.w  (a5)+,(a1)+
        move.w  (a2),d0
        swap    d0
        move.w  (a5),d0
        move.l  d0,(a1)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        dbf     d2,.dict2
        bra     .end
        else
        cmp.w   #2,d3
        beq.s   .w2
        cmp.w   #1,d3
        beq.s   .w1
        ; --- ogolnie: w slow na plan ---
        move.w  d3,d4
        subq.w  #1,d4                   ; w - 1
        move.w  d3,d5
        add.w   d5,d5
        add.w   d5,d5
        add.w   d3,d5
        subq.w  #1,d5                   ; 5 w - 1
.gr:    move.w  d5,d6
.gc:    move.w  (a0)+,(a1)+
        dbf     d6,.gc
        move.w  d3,d7
        add.w   d7,d7                   ; 2 w bajtow wstecz = p4 wiersza
        lea     0(a1),a4
        suba.w  d7,a4
        moveq   #4,d6
.gm:    movea.l a4,a2
        move.w  d4,d7
.gw:    move.w  (a2)+,(a3)+
        dbf     d7,.gw
        dbf     d6,.gm
        dbf     d2,.gr
        bra.s   .end
.w2:    move.l  (a0)+,(a1)+             ; p0
        move.l  (a0)+,(a1)+             ; p1
        move.l  (a0)+,(a1)+             ; p2
        move.l  (a0)+,(a1)+             ; p3
        move.l  (a0)+,d0                ; p4 = maska wiersza
        move.l  d0,(a1)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        move.l  d0,(a3)+
        dbf     d2,.w2
        bra.s   .end
.w1:    move.w  (a0)+,(a1)+
        move.w  (a0)+,(a1)+
        move.w  (a0)+,(a1)+
        move.w  (a0)+,(a1)+
        move.w  (a0)+,d0
        move.w  d0,(a1)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        move.w  d0,(a3)+
        dbf     d2,.w1
        endc
.end:
        ifd     PERF_STAGES
        move.w  #13,-(sp)
        bsr     pf_sub_end
        endc
        ifd     SONIC512
        movem.l (sp)+,d2-d7/a2-a5
        else
        movem.l (sp)+,d2-d7/a2-a4
        endc
        movea.l sonic_sp,a0
        rts

        section bss,bss
        even
bob_ftab:       ds.l    1
bob_pool:       ds.l    1
bob_spool:      ds.l    1
bob_rl_cur:     ds.l    1
bob_rl_wp:      ds.l    1
sonic_sp:       ds.l    1
sonic_keys:     ds.l    SC_N
bob_dropped_l:  ds.l    1
bob_camx:       ds.w    1
bob_camy:       ds.w    1
bob_c0:         ds.w    1
sonic_inq:      ds.w    1
bob_stat_drawn: ds.w    1
bob_rl_over:    ds.w    1
bob_sonic_loads: ds.w   1
v_wx:           ds.w    1
v_wy:           ds.w    1
v_wy0:          ds.w    1
v_hc:           ds.w    1
v_h2:           ds.w    1
v_r0:           ds.w    1
v_n:            ds.w    1
v_wb:           ds.w    1
v_lwm:          ds.w    1
v_con0:         ds.w    1
v_con1:         ds.w    1
v_smod:         ds.w    1
v_dmod:         ds.w    1
v_cur_h:        ds.w    1
v_cur_wpx:      ds.w    1
bob_dbg:        ds.b    24
bob_rl_a:       ds.b    RL_SIZE
bob_rl_b:       ds.b    RL_SIZE

; Gniazdo klatki Sonica w Chip (dane + maska x5 + 2 B zapasu; plan par. 1.1), osobny hunk chip_misc
        section chip_misc,bss_c
        even
sonic_slot:     ds.b    SC_N*SC_SLOT
