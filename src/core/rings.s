; =====================================================================
; rings.s - pierscienie: animacja kafli, lata ekranu, licznik (docs/plan-rdzen.md 1.4, 4.2)
; WLASCICIEL: WP-R2.
;
; Rdzen nie pisze VRAM. Zamiast wysylac 128 B grafiki pierscienia i lat kafli tla publikuje w render_state:
;   rs_ring_frame (klatka 0-5) + rs_flags b2 oraz rs_patch_* (lata 2 x 2 kafle) + rs_flags b4.
; Model SMS:
;   - update_ring_tile_art_timer_and_index 00:239C (rings_art_timer): wskaznik grafiki
;     g_new_ring_tiles_ptr = $7CF0 + LUT_ring_tile_index_map[indeks] * $80; po 10 wywolaniach nastepny z 6 indeksow;
;   - update_ring_tiles 00:3879 (rings_update_tiles): gdy nowy wskaznik != stary, "wysyla grafike" (publikacja klatki)
;     i stary = nowy;
;   - apply_screen_tilemap_patch 00:38B0 w przerwaniu (rings_publish_patch): lata po zebraniu pierscienia albo
;     animacji kwiatow, 8 B danych = 2 x 2 pary (kafel, atrybut);
;   - add_A_rings 00:39AC: licznik pierscieni BCD, 100 pierscieni = zycie.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    rings_update_tiles
        xdef    rings_art_timer
        xdef    rings_publish_patch
        xdef    add_A_rings
        xref    snd_event

        section code,code

; ---------------------------------------------------------------------
; rings_update_tiles - nowa klatka grafiki pierscienia, gdy wskaznik sie zmienil
;   Wejscie : a5 = baza stanu (wolane, gdy iy_05 b2)
;   Wyjscie : jesli g_new_ring_tiles_ptr != g_old_ring_tiles_ptr: rs_ring_frame = (nowy - $7CF0) / $80,
;             rs_flags b2, stary = nowy
;   Niszczy : d0; flagi
;   Oryginal: update_ring_tiles 00:3879 (and a / sbc hl,de / ret z; potem 128 B do VRAM $1F80 - tu publikacja)
; ---------------------------------------------------------------------
rings_update_tiles:
        move.w  g_new_ring_tiles_ptr(a5),d0
        cmp.w   g_old_ring_tiles_ptr(a5),d0     ; rowne: ret z
        beq.s   .ret
        move.w  d0,g_old_ring_tiles_ptr(a5)     ; 00:38A9-00:38AC: stary = nowy
        subi.w  #RING_ART_BASE,d0               ; (wskaznik - $7CF0) / $80 = klatka 0-5
        lsr.w   #7,d0
        move.b  d0,rs_ring_frame(a5)
        ori.w   #RSF_RING,rs_flags(a5)
.ret:   rts

; ---------------------------------------------------------------------
; rings_art_timer - odlicza 10 wywolan na klatke pierscienia (6 klatek)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM (wolane co tick gdy iy_05 b2; w rozgrzewce zawsze)
;   Wyjscie : g_new_ring_tiles_ptr, g_ring_tile_subtimer_index, g_ring_tile_index
;   Niszczy : d0/a0; flagi
;   Oryginal: update_ring_tile_art_timer_and_index 00:239C
;   Uwaga: wskaznik nowej grafiki liczony PRZED zwiekszeniem licznikow - klatka z indeksu sprzed zmiany.
; ---------------------------------------------------------------------
rings_art_timer:
        moveq   #0,d0
        move.b  g_ring_tile_index(a5),d0        ; e = indeks (d = 0)
        lea     ROM_RING_MAP(a4),a0             ; (disp 8-bit w trybie indeksowym - stad lea)
        move.b  (a0,d0.w),d0                    ; a = LUT_ring_tile_index_map[indeks]  (0-5)
        lsl.w   #7,d0                           ; srl a / rr l: hl = a * $80
        addi.w  #RING_ART_BASE,d0               ; + $7CF0
        move.w  d0,g_new_ring_tiles_ptr(a5)
        addq.b  #1,g_ring_tile_subtimer_index(a5)   ; inc (hl) podlicznika
        cmpi.b  #10,g_ring_tile_subtimer_index(a5)  ; cp $0A / ret c
        bcs.s   .ret
        clr.b   g_ring_tile_subtimer_index(a5)  ; ld (hl),0
        move.b  g_ring_tile_index(a5),d0        ; dec hl: indeks
        addq.b  #1,d0                           ; inc a
        cmpi.b  #6,d0                           ; cp 6 / jr c
        bcs.s   .store
        moveq   #0,d0                           ; xor a: zawiniecie
.store: move.b  d0,g_ring_tile_index(a5)
.ret:   rts

; ---------------------------------------------------------------------
; rings_publish_patch - publikacja lat ekranu z tego ticku (wolane z irq_run, gdy x_hi b7 = 0)
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM; g_screen_tile_replace_x/y/_data_ptr ustawione przez obiekt/Sonica
;   Wyjscie : rs_patch_x/y = (x, y) & $FFF8 (piksele swiata), rs_patch_kind (1 pierscien: dane = TILEREPLACE_ring_blanking,
;             uklad juz zmieniony; 2 kafle: kwiaty, uklad bez zmian), rs_patch_tiles = kafle (bajty 0, 2, 4, 6 danych
;             - drugi bajt pary to atrybut), rs_flags b4
;   Niszczy : d0-d1/a0; flagi
;   Oryginal: apply_screen_tilemap_patch 00:38B0. Widocznosc (okno kamery 8-255 x 0-191) sprawdza renderer: rdzen
;   publikuje kazda lata. Jedna lata na tick - ostatni zapis wygrywa (plan 3.4 pkt 7).
; ---------------------------------------------------------------------
rings_publish_patch:
        move.w  g_screen_tile_replace_x(a5),d0
        andi.w  #$FFF8,d0                       ; x & $F8 (word: bity wyzsze zostaja)
        move.w  d0,rs_patch_x(a5)
        move.w  g_screen_tile_replace_y(a5),d0
        andi.w  #$FFF8,d0
        move.w  d0,rs_patch_y(a5)
        move.w  g_screen_tile_replace_data_ptr(a5),d0   ; adres SMS 8 B danych (pary kafel, atrybut)
        moveq   #1,d1                               ; rodzaj 1 = pierscien
        cmpi.w  #TILEREPLACE_RING,d0
        beq.s   .kind
        moveq   #2,d1                               ; rodzaj 2 = kafle (kwiat)
.kind:  move.b  d1,rs_patch_kind(a5)
        clr.b   rs_patch_tiles(a5)                  ; domyslnie kafle 0 (adres odczytu poza oknem ROM rdzenia)
        clr.b   rs_patch_tiles+1(a5)
        clr.b   rs_patch_tiles+2(a5)
        clr.b   rs_patch_tiles+3(a5)
        clr.l   rs_patch_attr(a5)                   ; E1: atrybuty kafli (kapsula zwierzat: $19 = kafel z obszaru sprite'ow)
        cmp.w   #$C000,d0
        bcc.s   .notiles                            ; adres RAM ($C000+): nie ROM, kafle 0 (jak dotad)
        lea     (a4,d0.w),a0                        ; adres SMS jako SLOWO ZE ZNAKIEM: $8000-$BFFF = bank 2 (core_rom2.bin) pod a4-$8000
        move.b  (a0),rs_patch_tiles(a5)             ; kafel (0,0)
        move.b  2(a0),rs_patch_tiles+1(a5)          ; kafel (1,0)
        move.b  4(a0),rs_patch_tiles+2(a5)          ; kafel (0,1)
        move.b  6(a0),rs_patch_tiles+3(a5)          ; kafel (1,1)
        move.b  1(a0),rs_patch_attr(a5)             ; atrybuty (drugi bajt pary): (0,0), (1,0), (0,1), (1,1)
        move.b  3(a0),rs_patch_attr+1(a5)
        move.b  5(a0),rs_patch_attr+2(a5)
        move.b  7(a0),rs_patch_attr+3(a5)
.notiles:
        ori.w   #RSF_PATCH,rs_flags(a5)
        rts

; ---------------------------------------------------------------------
; add_A_rings - dodaj pierscienie (BCD) do licznika; 100 = zycie
;   Wejscie : a5 = baza stanu; d0.b = liczba pierscieni do dodania (BCD, np. $10)
;   Wyjscie : g_rings_BCD (po osiagnieciu $A0 odjete $A0 i g_lives + 1, SFX $09; inaczej SFX $02)
;   Niszczy : d0 (jak A w oryginale); zachowuje d1-d2; flagi
;   Oryginal: add_A_rings 00:39AC
;   Uwaga: to NIE jest daa - dodawanie binarne i korekta +6 przy mlodszej cyfrze >= 10 (jak w oryginale);
;   wynik $A0 i wiecej = przepelnienie setek (jedna korekta, bez petli).
; ---------------------------------------------------------------------
add_A_rings:
        movem.l d1-d2,-(sp)
        move.b  g_rings_BCD(a5),d1
        add.b   d0,d1                           ; a = rings + c; c = a
        move.b  d1,d2
        andi.b  #$0F,d2                         ; and $0F
        cmpi.b  #$0A,d2                         ; cp $0A / jr c
        bcs.s   .nofix
        addq.b  #6,d1                           ; add a,6 (zawija jak 8-bit)
.nofix: cmpi.b  #$A0,d1                         ; cp $A0 / jr c
        bcs.s   .store
        subi.b  #$A0,d1                         ; setka pierscieni: reszta w liczniku, +1 zycie
        move.b  d1,g_rings_BCD(a5)
        addq.b  #1,g_lives(a5)
        SFX     $09                             ; ld a,9 / rst $28
        movem.l (sp)+,d1-d2
        rts
.store: move.b  d1,g_rings_BCD(a5)
        SFX     $02                             ; ld a,2 / rst $28
        movem.l (sp)+,d1-d2
        rts
