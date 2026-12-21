; =====================================================================
; dispatch.s - aktywacja obiektow, dyspozytor, ruch+rysowanie i listy drawables - WP-R6
;
; Przeklad update_some_objfunc_activation_statuses 00:31E6, run_all_objfuncs 00:329B, try_run_objfunc_DE 00:32C8,
; return_from_objfunc 00:32E2-00:350E (ruch = motion.s, od 00:34E6 rysowanie tutaj), draw_sprite_string 00:350F
; i draw_sprite 00:3581 z gry SMS (dezasemblacja s1smsdisasm-gm; etykiety i adresy tylko jako odnosniki).
;
; KONWENCJA (plan-rdzen.md 3.1): a2 = IX (rekord obiektu, 32 B), a5 = baza stanu, a4 = baza obrazu ROM.
;   Procedury wewnetrzne niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane - WYJATKI opisane w naglowkach
;   (draw_sprite_string / draw_sprite / dl_put niszcza tylko d0-d4/a0-a1; obj_run1 zwraca a2 = slot do ruchu).
;
; RYSOWANIE (plan 4.2, R5): rdzen NIE pisze tablicy sprite'ow SMS. draw_sprite_string i draw_sprite dopisuja
;   drawable (8 B: kind.b, art.b, id.w, x.w, y.w) do listy rs_main (obiekty, max 40) albo rs_sonic (Sonic, max 4).
;   Lista = slot Sonica (a2 == object_list) -> rs_sonic, inaczej rs_main; odpowiada to przestawieniu
;   g_next_avail_vdp_sprite_ptr na wpis 12 w run_all_objfuncs 00:32B3. Kolejnosc dopisywania = kolejnosc wpisow
;   tablicy SMS (draw_sprite funkcji obiektu trafia PRZED jego mape). Model hosta (tools/test/sprite_model.py)
;   rozwija listy w tablice SMS i porownuje ja ze sladem. Rdzen nie odcina (kolumny/wiersze poza ekranem
;   odcina model; plan 4.2 "Odcinanie").
;   kind 1 = mapa sprite'ow SMS: id = adres SMS mapy (18 B), kind 2 = pojedynczy sprite 8x16: id = numer kafla.
;   art 0 = kafle stale, 1 = kafle klatki Sonica $B4-$BF, 2 = kafle ikony monitora $5C-$5F (wyznaczane z adresu
;   mapy / numeru kafla). x, y = pozycja ekranowa 16-bit (obiekt - kamera), tak jak w 00:34E6.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "gen/coredata.i"
        include "core/romadr.i"

        xdef    obj_activate
        xdef    obj_run_all
        xdef    obj_run1
        xdef    obj_draw
        xdef    draw_sprite_string
        xdef    draw_sprite
        xdef    draw_sprite_string_front
        xdef    draw_sprite_front
        xref    obj_motion                      ; motion.s (WP-R3)
        xref    obj_func_table                  ; objtab.s
        xref    obj_none                        ; objtab.s
        xref    irq_extra                       ; objs_sign.s (pozne IRQ ladowania grafiki bossa, E1)

DL_MAIN_MAX     equ     rs_main_N/8                      ; pojemnosc rs_main (drawables)
DL_SONIC_MAX    equ     rs_sonic_N/8                      ; pojemnosc rs_sonic
DL_FRONT_MAX    equ     rs_front_N/8                      ; pojemnosc rs_front (sprite'y NAD Sonikiem, docs/pelna-gra.md 1.7)

        section code,code

; ---------------------------------------------------------------------
; obj_activate - leniwa aktywacja obiektow: grupa tick & 7, sloty 4g..4g+3 (takze slot 0 = Sonic)
;   Wejscie : a5 = baza stanu (a4 nieuzywany; granice z core_tabs.bin przez nat_tabs_ptr)
;   Wyjscie : g_object_ptrs[4g..4g+3] = offset rekordu wzgledem a5 (aktywny) albo 0; tmp_00..tmp_05 = R, T, B
;             ostatniego slotu grupy z typem < $56 (bajty w kolejnosci SMS: lo, hi) - nawet gdy ten slot wyszedl
;             poza okno (ldi wykonuje sie przed testami)
;   Niszczy : d0-d7/a0-a1/a3, flagi (a2 zachowany)
;   Oryginal: update_some_objfunc_activation_statuses 00:31E6-00:329A (wywolane z 00:2EDF)
; Algorytm (granice typu = 4 slowa L, R, T, B po 8 B na typ; piksele i granice 16-bit bez znaku):
;   typ >= $56 (w tym $FF = wolny) -> wskaznik 0, tmp bez zmian. Inaczej tmp_00..05 = R, T, B (6 x ldi), przy czym
;   ldi zmniejsza BC (= L) o 6, wiec lewa granica to L - 6. Aktywny, gdy
;       max(cam_x - (L - 6), 0) < x  <=  cam_x + R      i      max(cam_y - T, 0) < y  <=  cam_y + B
;   (sumy 16-bit z zawijaniem; "max(.., 0)" = pozyczka z odejmowania). Zwolniony slot ma wiec wskaznik jeszcze do
;   7 tickow, a nowy obiekt czeka do 7 tickow na aktywacje (pulapka 3 planu).
; Rejestry: d6 = offset biezacego slotu (rel. a5), a0 = biezacy wpis g_object_ptrs, a3 = baza granic,
;   a2 = granice typu, d7 = licznik slotow, d3/d4 = robocze (BC, HL).
; ---------------------------------------------------------------------
obj_activate:
        move.l  a2,-(sp)                        ; a2 uzywany jako wskaznik granic typu
        moveq   #0,d0
        move.b  g_global_tick_counter_lo(a5),d0 ; 00:31E6 licznik tickow (bajt lo pola u16 BE)
        and.w   #7,d0                           ; g = tick & 7
        move.w  d0,d6
        lsl.w   #7,d6                           ; g * 4 sloty * 32 B (OB_SIZE)
        add.w   #object_list,d6                 ; d6.w = offset pierwszego slotu grupy wzgledem a5
        lsl.w   #3,d0                           ; g * 8 B: 4 wskazniki po 2 B w g_object_ptrs
        lea     g_object_ptrs(a5),a0
        adda.w  d0,a0                           ; a0 = wpis wskaznika slotu 4g
        movea.l nat_tabs_ptr(a5),a3
        lea     TABS_BOUNDS(a3),a3              ; a3 = granice aktywacji 86 x 8 B (slowa BE: L, R, T, B)
        moveq   #4-1,d7                         ; 4 sloty w grupie (b = 4)
.slot:
        lea     (a5,d6.w),a1                    ; a1 = rekord obiektu (IX tego obiegu)
        moveq   #0,d0
        move.b  OB_TYPE(a1),d0                  ; 00:3209 typ
        cmp.b   #OBJ_TYPE_COUNT,d0
        bcc     .off                            ; @obj_type_id_was_too_high: nieaktywny, tmp bez zmian
        lsl.w   #3,d0                           ; typ * 8 B
        lea     (a3,d0.w),a2                    ; a2 = granice typu
        ; --- tmp_00..tmp_05 = R, T, B jako slowa LE (6 x ldi z bounds+2), 00:3221-00:322E ---
        move.b  3(a2),tmp_00(a5)                ; R lo
        move.b  2(a2),tmp_01(a5)                ; R hi
        move.b  5(a2),tmp_02(a5)                ; T lo
        move.b  4(a2),tmp_03(a5)                ; T hi
        move.b  7(a2),tmp_04(a5)                ; B lo
        move.b  6(a2),tmp_05(a5)                ; B hi
        ; --- lewa granica X: HL = cam_x - (L - 6), przy pozyczce HL = 0 (00:3230); HL >= x -> nieaktywny ---
        move.w  (a2),d3
        subq.w  #6,d3                           ; BC = L - 6 (6 x ldi zmniejsza BC)
        move.w  g_level_scroll_x_pix_lo(a5),d4  ; kamera X (slowo pikseli)
        sub.w   d3,d4                           ; xor a / sbc hl,bc: C = pozyczka
        bcc.s   .xl_ok
        moveq   #0,d4                           ; @skip_camera_left_clamp: HL = 0
.xl_ok: cmp.w   OB_X(a1),d4                     ; sbc hl,de (de = x obiektu): bez pozyczki (HL >= x) -> nieaktywny
        bcc     .off
        ; --- prawa granica X: HL = R + cam_x; HL < x -> nieaktywny (00:3246) ---
        move.w  2(a2),d4
        add.w   g_level_scroll_x_pix_lo(a5),d4
        cmp.w   OB_X(a1),d4
        bcs     .off
        ; --- gorna granica Y: HL = cam_y - T, przy pozyczce 0; HL >= y -> nieaktywny (00:3254) ---
        move.w  g_level_scroll_y_pix_lo(a5),d4
        sub.w   4(a2),d4
        bcc.s   .yt_ok
        moveq   #0,d4                           ; @skip_camera_top_clamp
.yt_ok: cmp.w   OB_Y(a1),d4
        bcc     .off
        ; --- dolna granica Y: HL = B + cam_y; HL < y -> nieaktywny (00:326D) ---
        move.w  6(a2),d4
        add.w   g_level_scroll_y_pix_lo(a5),d4
        cmp.w   OB_Y(a1),d4
        bcs     .off
        move.w  d6,(a0)+                        ; 00:327B aktywny: wskaznik = offset rekordu
        bra.s   .next
.off:   clr.w   (a0)+                           ; @disable_object: wskaznik 0
.next:  add.w   #OB_SIZE,d6                     ; nastepny slot (+26 w SMS, +32 natywnie)
        dbf     d7,.slot
        movea.l (sp)+,a2
        rts

; ---------------------------------------------------------------------
; obj_run_all - wykonuje obiekty: sloty 1..31 z niezerowym wskaznikiem, potem Sonic (slot 0)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM; rs_n_main = rs_n_sonic = 0 (zeruje hud_draw)
;   Wyjscie : stan wg funkcji obiektow, ruchu i rysowania (listy drawables rs_main / rs_sonic)
;   Niszczy : d0-d7/a0-a1/a3, flagi (a2 zachowany)
;   Oryginal: run_all_objfuncs 00:329B-00:32C7 (wolane z 00:2EE2). E1: po slotach 1..31, gdy obj_late_irq = 1: jedno irq_extra (zalegle
;   przerwanie po load_art bossa wykonanym w funkcji obiektu, boss.s art_load_common), potem jak dotad
; Algorytm: dla kazdego z 31 wskaznikow g_active_object_ptrs != 0 -> obj_run_slot; na koncu Sonic
;   (wskaznik slotu 0 NIE jest sprawdzany - jak w oryginale, 00:32B9). Lista Sonica jest osobna (rs_sonic),
;   wiec nie trzeba zapisywac/odtwarzac licznika i wskaznika tablicy sprite'ow (00:32AB-00:32C4).
;   KONTRAKT dbg_tr_in: step.s zapisuje go przed hud_draw (wartosc domyslna), a obj_run_all NADPISUJE go tuz przed
;   Sonikiem (po slotach 1..31) biezacym g_inputs_player_1 - zgodnie z planem 2.3 (zapis PO obiektach) i portem Atari.
;   Licznik petli i wskaznik tablicy trzymane na stosie (funkcje obiektow niszcza d0-d7/a0-a1/a3).
; ---------------------------------------------------------------------
obj_run_all:
        move.l  a2,-(sp)
        lea     g_active_object_ptrs(a5),a0     ; wskazniki slotow 1..31
        moveq   #31-1,d7                        ; b = $1F
.next:  move.w  (a0)+,d0
        beq.s   .skip                           ; wskaznik 0 -> pomin
        movem.l d7/a0,-(sp)                     ; push bc / push hl
        lea     (a5,d0.w),a2                    ; a2 = IX = rekord slotu
        bsr     obj_run_slot
        movem.l (sp)+,d7/a0
.skip:  dbf     d7,.next
        tst.b   obj_late_irq(a5)                ; E1: load_art bossa z wlaczonymi przerwaniami - jedno IRQ wpada dopiero po obiektach
        beq.s   .nolate                         ; (art_load_common w boss.s ustawia obj_late_irq = 1)
        clr.b   obj_late_irq(a5)
        bsr     irq_extra                       ; objects_tick portu Atari: v_late_irq po obj_run_all, przed Sonikiem
.nolate:
        move.b  g_inputs_player_1(a5),dbg_tr_in(a5) ; dbg_tr_in = wejscie widziane przez Sonica: PO slotach 1..31
                                                ; (damage_sonic wroga ustawia $FF), tuz przed funkcja Sonica
        lea     object_list(a5),a2              ; 00:32B9 Sonic (slot 0), zawsze, bez sprawdzania wskaznika
        bsr     obj_run_slot
        movea.l (sp)+,a2
        rts

; ---------------------------------------------------------------------
; obj_run_slot - try_run_objfunc_DE + return_from_objfunc dla jednego slotu (wewnetrzna)
;   Wejscie : a2 = rekord obiektu
;   Wyjscie : funkcja typu, potem ruch (obj_motion) i rysowanie (obj_draw) dla a2 PO funkcji - funkcja moze
;             przelaczyc a2 na inny slot (np. kula ognia $0D), wtedy ruch i rysowanie dotycza nowego slotu
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: try_run_objfunc_DE 00:32C8 (typ $FF -> koniec) + return_from_objfunc 00:32E2
; Uwaga: obiekt, ktory w funkcji ustawil typ $FF, jest jeszcze przesuniety i narysowany (typ sprawdzany tylko przed).
; ---------------------------------------------------------------------
obj_run_slot:
        cmp.b   #$FF,OB_TYPE(a2)                ; 00:32C9 slot wolny
        beq.s   .ret
        bsr.s   obj_run1                        ; funkcja obiektu wg typu
        bsr     obj_motion                      ; 00:32E2-00:34E5 ruch i kolizje z mapa
        bra.s   obj_draw                        ; 00:34E6 rysowanie (ogonowo)
.ret:   rts

; ---------------------------------------------------------------------
; obj_run1 - funkcja obiektu wg typu (sama funkcja: bez ruchu i rysowania)
;   Wejscie : a2 = rekord obiektu (typ != $FF), a5, a4
;   Wyjscie : wg funkcji; a2 po powrocie = slot, ktory ma byc przesuniety i narysowany (zwykle ten sam)
;   Niszczy : wg funkcji (d0-d7/a0-a1/a3)
;   Oryginal: try_run_objfunc_DE 00:32D1-00:32E1 (jp (hl) z LUT_object_functions 00:2AF6; adres powrotu
;             return_from_objfunc = tu rts do wolajacego, ktory robi ruch i rysowanie); pary *-obj.m3t
; Typ >= 86 (nieosiagalny w oryginale poza $FF) -> obj_none. Tablica: obj_func_table (objtab.s, 86 x dc.l).
; ---------------------------------------------------------------------
obj_run1:
        moveq   #0,d0
        move.b  OB_TYPE(a2),d0
        cmp.b   #OBJ_TYPE_COUNT,d0
        bcc.s   .none
        lsl.w   #2,d0                           ; typ * 4
        lea     obj_func_table,a0
        movea.l (a0,d0.w),a0                    ; adres funkcji typu
        jmp     (a0)                            ; funkcja konczy sie rts -> do obj_run_slot
.none:  bra     obj_none

; ---------------------------------------------------------------------
; obj_draw - rysowanie obiektu po ruchu: pozycja ekranowa i mapa sprite'ow
;   Wejscie : a2 = rekord obiektu, a5
;   Wyjscie : drawable kind 1 (mapa OB_SPRITE) dopisany do rs_main (a2 != Sonic) albo rs_sonic (a2 == Sonic);
;             tmp_06/tmp_07 = x ekranowe (LE; efekt uboczny draw_sprite_string); mapa 0 -> nic
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: return_from_objfunc od @skip_vertical_and_all_clamping 00:34E6 do 00:350E; pary *-rys.m3t
; Algorytm: DE = y - cam_y, HL = x - cam_x (16-bit), BC = mapa (ix+15,16); gdy BC != 0 -> draw_sprite_string.
; ---------------------------------------------------------------------
obj_draw:
        move.w  OB_SPRITE(a2),d1                ; BC = adres SMS mapy sprite'ow
        beq.s   .ret                            ; 00:3507 mapa 0 -> nie rysowac
        move.w  OB_Y(a2),d2                     ; (ix+5,6)
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; DE = y ekranowe
        move.w  OB_X(a2),d3                     ; (ix+2,3)
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; HL = x ekranowe
        bra.s   draw_sprite_string              ; call nz, draw_sprite_string
.ret:   rts

; ---------------------------------------------------------------------
; draw_sprite_string - rysuje mape sprite'ow (do 3 wierszy x 6 kolumn kafli 8x16) w pozycji ekranowej
;   Wejscie : d1.w = BC = adres SMS mapy (18 B), d2.w = DE = y ekranowe, d3.w = HL = x ekranowe, a2 = IX
;             (wybiera liste: Sonic -> rs_sonic, inni -> rs_main), a5
;   Wyjscie : drawable kind 1 (id = adres mapy, art wg adresu: 1 mapy Sonica $591D-$5B08 i rozsypanych pierscieni
;             $7C29-$7C3A, 2 obraz szmaragdu $5F10-$5F16 i $BFF1-$BFF7 (szmaragd konca, issue #30), inaczej 0; mapy szumu monitora $5BBF/$5BCC maja art 0);
;             tmp_06/tmp_07 = x (LE) - jak ld (tmp_06),hl w 00:350F; przepelnienie listy -> obj_dl_over + 1
;   Niszczy : d0-d4/a0-a1, flagi (d5-d7/a3 zachowane)
;   Oryginal: draw_sprite_string 00:350F-00:3580 (ZASADY ODCINANIA I ROZWINIECIA W TABLICE: sprite_model.py)
; Algorytm: oryginal rozwija mape w wpisy tablicy sprite'ow (wiersz pomijany dla y < -16 albo y >= 256, koniec
;   mapy dla y >= 192, kolumna poza x 0..255 albo kafel >= $FE pomijana, x += 8, y += 16). Rdzen publikuje
;   tylko klatke (id, art, x, y) - rozwiniecie robi platforma / model hosta na tych samych regulach.
; ---------------------------------------------------------------------
draw_sprite_string:
        STW_LEB d3,tmp_06,a5                    ; ld (tmp_06),hl (x w bajtach LE, adres moze byc nieparzysty)
        move.w  #(1<<8),d0                      ; kind 1, art 0
        cmp.w   #MAP_SONIC_LO,d1
        bcs.s   .go                             ; < $591D
        cmp.w   #MAP_SONIC_HI,d1
        bcs.s   .sonic                          ; $591D-$5B08: klatki Sonica
        cmp.w   #MAP_GEM_LO,d1
        bcs.s   .chk_rings                      ; < $5F10
        cmp.w   #MAP_GEM_HI,d1
        bcs.s   .icon                           ; $5F10-$5F16: obraz szmaragdu (ikona)
.chk_rings:
        cmp.w   #MAP_END_GEM_LO,d1
        bcs.s   .chk_rings2                     ; < $BFF1
        cmp.w   #MAP_END_GEM_HI,d1
        bcs.s   .icon                           ; $BFF1-$BFF7: szmaragd dobrego konca (obiekt $54): te same kafle $5C $5E = ikona 5 (issue #30)
.chk_rings2:
        cmp.w   #MAP_RINGS_LO,d1
        bcs.s   .go
        cmp.w   #MAP_RINGS_HI,d1
        bcc.s   .go                             ; > $7C3A
.sonic: moveq   #1,d4                           ; art 1 (kafle $B4-$BF): Sonic i rozsypane pierscienie
        bra.s   .art
.icon:  moveq   #2,d4                           ; art 2 (kafle $5C-$5F)
.art:   or.b    d4,d0
.go:    bra     dl_put                          ; id = d1, x = d3, y = d2

; ---------------------------------------------------------------------
; draw_sprite - rysuje pojedynczy sprite 8x16 (kafel d0.b) w pozycji ze zmiennych tymczasowych
;   Wejscie : d0.b = numer kafla (starsze bity dowolne), tmp_00 = x bazowe, tmp_04 = przesuniecie x,
;             tmp_02 = y bazowe, tmp_06 = przesuniecie y (slowa 16-bit LE w bajtach tmp_*), a2 = IX
;             (lista: Sonic -> rs_sonic, inni -> rs_main), a5
;   Wyjscie : drawable kind 2 (id = kafel, art 1 dla $B4-$BF, 2 dla $5C-$5F, inaczej 0, x = tmp_00 + tmp_04 -
;             cam_x, y = tmp_02 + tmp_06 - cam_y); tmp_* bez zmian; przepelnienie -> obj_dl_over + 1
;   Niszczy : d0-d4/a0-a1, flagi (d5-d7/a3 zachowane; kontrakt ciasniejszy niz oryginalu: A/flagi nieokreslone)
;   Oryginal: draw_sprite 00:3581-00:35CB (odcinanie x poza 0..255 i y poza -16..191 robi model hosta)
; ---------------------------------------------------------------------
draw_sprite:
        move.b  d0,d1                           ; ld c,a - kafel
        and.w   #$00FF,d1                       ; id.w = numer kafla
        LDW_LEB tmp_00,a5,d3
        LDW_LEB tmp_04,a5,d4
        add.w   d4,d3                           ; HL = tmp_00 + tmp_04
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; x ekranowe
        LDW_LEB tmp_02,a5,d2
        LDW_LEB tmp_06,a5,d4
        add.w   d4,d2                           ; tmp_02 + tmp_06
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; y ekranowe
        move.w  #(2<<8),d0                      ; kind 2, art 0
        cmp.w   #$5C,d1
        bcs.s   .go
        cmp.w   #$60,d1
        bcs.s   .icon                           ; kafle $5C-$5F: ikona monitora
        cmp.w   #$B4,d1
        bcs.s   .go
        cmp.w   #$C0,d1
        bcc.s   .go
        addq.b  #1,d0                           ; kafle $B4-$BF: klatka Sonica
        bra.s   .go
.icon:  addq.b  #2,d0
.go:    ; ciag dalszy w dl_put

; ---------------------------------------------------------------------
; dl_put - dopisuje drawable do listy (wewnetrzna, wspolna dla draw_sprite_string i draw_sprite)
;   Wejscie : d0.w = (kind << 8) | art, d1.w = id, d3.w = x, d2.w = y, a2 = IX, a5
;   Wyjscie : wpis 8 B (kind.b, art.b, id.w, x.w, y.w) w rs_sonic (a2 == object_list) albo rs_main, licznik + 1;
;             pelna lista -> wpis odrzucony, obj_dl_over + 1
;   Niszczy : d4/a0-a1, flagi
;   Tryb dl_front != 0: wpis trafia do rs_front (16 wpisow, NAD Sonikiem; zerowane co tick w hud_draw), przepelnienie
;   liczone w obj_dl_over jak dla pozostalych list.
; ---------------------------------------------------------------------
dl_put:
        tst.b   dl_front(a5)                    ; tryb "nad Sonikiem" (wrappery *_front): lista rs_front zamiast rs_main
        bne.s   .front
        lea     object_list(a5),a0
        cmpa.l  a0,a2
        beq.s   .sonic
        lea     rs_n_main(a5),a1
        lea     rs_main(a5),a0
        moveq   #DL_MAIN_MAX,d4
        bra.s   .do
.front: lea     rs_n_front(a5),a1
        lea     rs_front(a5),a0
        moveq   #DL_FRONT_MAX,d4
        bra.s   .do
.sonic: lea     rs_n_sonic(a5),a1
        lea     rs_sonic(a5),a0
        moveq   #DL_SONIC_MAX,d4
.do:    cmp.b   (a1),d4                         ; limit - licznik
        bls.s   .full                           ; licznik >= limit
        moveq   #0,d4
        move.b  (a1),d4
        addq.b  #1,(a1)
        tst.b   dl_front(a5)
        beq.s   .nofe
        lea     dbg_front_ent(a5),a1            ; tylko model hosta (E5): numer wpisu tablicy sprite'ow SMS dla drawable
        move.b  dl_front_ent(a5),(a1,d4.w)
        clr.b   dl_front_ent(a5)
.nofe:  lsl.w   #3,d4                           ; indeks * 8 B
        adda.w  d4,a0
        move.w  d0,(a0)+                        ; kind, art
        move.w  d1,(a0)+                        ; id
        move.w  d3,(a0)+                        ; x
        move.w  d2,(a0)                         ; y
        rts
.full:  addq.b  #1,obj_dl_over(a5)              ; R-7: przepelnienie listy
        rts

; ---------------------------------------------------------------------
; draw_sprite_string_front / draw_sprite_front - jak draw_sprite_string / draw_sprite, ale drawable trafia do listy
;   rs_front (sprite'y NAD Sonikiem; pierwszy wpis na samej gorze tablicy sprite'ow SMS - oryginal pisze je od wpisu
;   g_frontmost_sprite_table_offs, np. 02:970B, 02:A9D3). Argumenty, wynik i niszczone rejestry jak w wersjach zwyklych.
;   Oryginal: brak odrebnej procedury (ten sam draw_sprite_string z innym wskaznikiem tablicy); rozdzielone dla hosta.
; ---------------------------------------------------------------------
draw_sprite_string_front:
        move.b  #1,dl_front(a5)
        bsr     draw_sprite_string
        clr.b   dl_front(a5)
        rts

draw_sprite_front:
        move.b  #1,dl_front(a5)
        bsr     draw_sprite
        clr.b   dl_front(a5)
        rts
