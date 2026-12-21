; =====================================================================
; objs_bri.s - strefa BRI (Bridge): chopper $26 (tez Jungle), spikeses $2D, spadajacy element mostu $2E, platforma
;              oscylujaca w Y $3B (tez SKY), hustawka $4E, boss BRI3 $48 oraz bloki specjalne mostu $18/$19/$1A - E3
;
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA prediet.asm; tylko odnosniki): objfunc_26_badnik_chopper
; 01:7CF6, objfunc_2D_badnik_spikeses 02:82E6, objfunc_2E_falling_bridge_piece 02:83C1, objfunc_3B_platform_y_oscillate
; 02:B50E, objfunc_4E_seesaw 02:866C, objfunc_48_BRI3_boss 02:8496 i objfunc_00_sonic@special_18/19/1A 01:5808-01:58CF.
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Rejestry Z80: A = d0.b, BC = d1.w,
; DE = d2.w, HL = d3.w (jak w common.s). Pola prywatne SMS +17..+23 = OB_P17..OB_P23 pod nieparzystymi adresami natywnymi
; (OB_P18 = 23, OB_P20 = 25, ...): slowa LE przez LDW_LEB / STW_LEB (bajtami), nigdy move.w.
; Predkosci i pozycje 24-bit = long wyrownany do lewej (hi:lo:sub:0), np. Vy += $0020 (sub += $20) = add.l #$2000.
; Adresy SMS >= $8000 (bank 2: Spikeses, most, hustawka, platforma $3B, boss) to dane okna core_rom2: odczyt przez
; (a4,dn.w) ze slowem ze znakiem albo lea (ADRES-$10000)(a4),an (docs/pelna-gra.md 1.4).
;
; WSPOLNE: wszystkie obiekty strefy ustawiaja b5 flag (bez kolizji z mapa) i same decyduja o ruchu (Vx/Vy), a obj_motion
; dyspozytora tylko dodaje predkosc do pozycji.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_26_badnik_chopper
        xdef    obj_2D_badnik_spikeses
        xdef    obj_2E_falling_bridge_piece
        xdef    obj_3B_platform_y_oscillate
        xdef    obj_4E_seesaw
        xdef    obj_48_BRI3_boss
        xdef    spx_18_bridge
        xdef    spx_19_bridge
        xdef    spx_1A_bridge
        xref    check_collision_with_sonic      ; common.s
        xref    enemy_touched_sonic             ; common.s
        xref    do_framed_animation             ; common.s
        xref    put_sonic_on_platform           ; common.s
        xref    spawn_object                    ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    random_A                        ; irq.s
        xref    draw_sprite                     ; dispatch.s
        xref    obj_tile_ptr                    ; motion.s
        xref    palette_signal                  ; palette.s
        xref    set_locked_camera_target        ; boss.s
        xref    move_locked_camera_towards_target ; boss.s
        xref    art_load_common                 ; boss.s
        xref    boss_generic_update_8hp         ; boss.s

; --- dane w ROM-ie (adresy SMS) ---
CHP_SEQ         equ     $7DDC                   ; 01:7DDC LUT_chopper_anim_sequence (pary klatka, czas; $FF koniec)
CHP_MAP         equ     $7DE1                   ; 01:7DE1 SPRITEMAP_chopper_normal (baza map: klatka * 18)
CHP_MAP_EMERGE  equ     $7DF7                   ; 01:7DF7 SPRITEMAP_chopper_emerging
SPK_SEQ_LEFT    equ     $8374                   ; 02:8374 LUT_spikeses_anim_sequence_left
SPK_SEQ_RIGHT   equ     $8379                   ; 02:8379 LUT_spikeses_anim_sequence_right
SPK_MAP         equ     $837E                   ; 02:837E SPRTAB_spikeses
BRG_MAP         equ     $8481                   ; 02:8481 SPRTAB_falling_bridge_piece
BRG_PATCH       equ     $848E                   ; 02:848E UNK_0848E: 8 B zer = 2 x 2 puste kafle (lata ekranu)
SEE_PLAT        equ     $8830                   ; 02:8830 LUT_sprite_platform: kafle $36 $38 $3A, $FF
SEE_WEIGHT      equ     $8834                   ; 02:8834 LUT_sprite_weight: kafle $3C $3E, $FF
P3B_MAP_SKY     equ     $B37B                   ; 02:B37B SPRTAB_SKY_platform
P3B_MAP_BRI     equ     $B5B5                   ; 02:B5B5 SPRTAB_platform_y_oscillate_BRI

        section code,code

; ---------------------------------------------------------------------
; obj_26_badnik_chopper - Chopper: ryba wyskakujaca z wody (Bridge, Jungle)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_26_badnik_chopper 01:7CF6-01:7DDB
; Pola: P17 = licznik "wynurzania" (mapa emerging), P18/P19 = (Y startu - 12) slowo LE (cel powrotu), P20 = licznik ukrycia,
;   flagi b0 = skacze, b1 = zainicjowany.
; Algorytm: W/H = 8 x 12, b5. P20 != 0: --P20, mapa 0, koniec (ukryty). Start skoku (b0 = 0): przy pierwszym razie
;   P18/19 = Y - 12 i X += 8 (b1); Vy = $FFFC00 (-4 px/tick), b0, SFX $12, P17 = 3. W skoku: Vy += $0010 (sub), przy Vy >= 0
;   obciecie (lo:sub) do $0400; gdy Y >= P18/19: Y = P18/19 (sub 0), Vy = 0, P20 = $1E, b0 = 0. Animacja klatkowa (sekwencja
;   $7DDC, mapy $7DE1); P17 > 0: --P17 i mapa "wynurzanie". Kolizja (prostokat +4/+2): C = 0 -> enemy_touched_sonic
;   (tmp_00/01 = 0).
; ---------------------------------------------------------------------
obj_26_badnik_chopper:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24)
        move.b  #$08,OB_W(a2)
        move.b  #$0C,OB_H(a2)
        tst.b   OB_P20(a2)                      ; licznik ukrycia
        beq.s   .not_hidden
        subq.b  #1,OB_P20(a2)                   ; dec (ix+20)
        clr.w   OB_SPRITE(a2)                   ; ukryty: bez mapy
        rts
.not_hidden:
        btst    #0,OB_FLAGS(a2)
        bne.s   .jumping                        ; juz skacze
        btst    #1,OB_FLAGS(a2)
        bne.s   .initd
        move.w  OB_Y(a2),d0                     ; hl = Y px
        sub.w   #12,d0                          ; + $FFF4
        STW_LEB d0,OB_P18,a2                    ; cel powrotu (slowo LE w P18/P19)
        addq.w  #8,OB_X(a2)                     ; X px + 8
        bset    #1,OB_FLAGS(a2)
.initd: move.l  #$FFFC0000,OB_VY(a2)            ; Vy = $FFFC00: sub 0, lo $FC, hi $FF
        bset    #0,OB_FLAGS(a2)
        SFX     $12
        move.b  #$03,OB_P17(a2)
        bra.s   .anim                           ; jr @dont_hide
.jumping:
        move.l  OB_VY(a2),d0
        add.l   #$1000,d0                       ; (sub:lo) += $0010, przeniesienie do hi (adc a,0)
        bmi.s   .store                          ; hi < 0: bez obciecia (jp m)
        move.l  d0,d1
        lsr.l   #8,d1                           ; d1.w = DE = lo:sub
        cmp.w   #$0400,d1
        bls.s   .store                          ; $0400 >= DE: bez obciecia (jr nc)
        and.l   #$FF000000,d0                   ; DE = $0400: sub 0, lo 4, hi bez zmian
        or.l    #$00040000,d0
.store: move.l  d0,OB_VY(a2)
        LDW_LEB OB_P18,a2,d3                    ; DE = cel powrotu
        move.w  OB_Y(a2),d0                     ; HL = Y px
        cmp.w   d3,d0                           ; xor a / sbc hl,de: C gdy Y < cel
        bcs.s   .anim                           ; jr c @dont_hide
        move.w  d3,OB_Y(a2)                     ; Y = cel, subpiksel 0
        clr.w   OB_Y+2(a2)
        clr.l   OB_VY(a2)
        move.b  #$1E,OB_P20(a2)                 ; ukrycie na 30 ticks
        bclr    #0,OB_FLAGS(a2)
.anim:  move.w  #CHP_SEQ,d1                     ; @dont_hide: BC = sekwencja
        move.w  #CHP_MAP,d2                     ; DE = baza map
        bsr     do_framed_animation
        tst.b   OB_P17(a2)
        beq.s   .not_emerging
        subq.b  #1,OB_P17(a2)
        move.w  #CHP_MAP_EMERGE,OB_SPRITE(a2)   ; mapa wynurzania
.not_emerging:
        move.b  #$04,tmp_06(a5)                 ; hl = $0204: L = 4 -> tmp_06, H = 2 -> tmp_07
        move.b  #$02,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; C zachowane przez scs: move/clr nizej kasuja C
        clr.w   tmp_00(a5)                      ; hl = 0 -> tmp_00 = tmp_01 = 0 (przesuniecie wybuchu)
        tst.b   d3
        bne.s   .ret                            ; C = 1: brak trafienia
        bra     enemy_touched_sonic             ; call nc enemy_touched_sonic (ogonowo)
.ret:   rts

; ---------------------------------------------------------------------
; obj_2D_badnik_spikeses - Spikeses: kolczasty badnik chodzacy w obie strony
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d5/a0-a1, flagi
;   Oryginal: objfunc_2D_badnik_spikeses 02:82E6-02:8373
; Algorytm: dwa prostokaty kolizji. 1) kolce (W/H $10 x $0F, offs +8/+4): trafienie -> damage_sonic (nie da sie go zniszczyc od
;   gory). 2) cialo (W/H $14 x $20, offs +6/+$10): trafienie -> enemy_touched_sonic (tmp_00/01 = 4/4). Vy += $0020 (grawitacja,
;   obj_motion zatrzymuje na bloku). Faza P17 < $50: w lewo (Vx = -$0040 sub) sekwencja lewa, inaczej w prawo (+$0040); animacja
;   klatkowa. Co 8 ticks P17++, po $A0 zawiniecie do 0 (okres 1280 ticks).
; ---------------------------------------------------------------------
obj_2D_badnik_spikeses:
        move.b  #$10,OB_W(a2)
        move.b  #$0F,OB_H(a2)
        move.b  #$08,tmp_06(a5)                 ; hl = $0408: L = 8 -> tmp_06, H = 4 -> tmp_07
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit1
        bsr     damage_sonic                    ; call nc damage_sonic
.nohit1:
        move.b  #$14,OB_W(a2)
        move.b  #$20,OB_H(a2)
        move.b  #$06,tmp_06(a5)                 ; hl = $1006: tmp_06 = 6, tmp_07 = $10
        move.b  #$10,tmp_07(a5)
        bsr     check_collision_with_sonic
        scs     d3                              ; C = 1 brak trafienia (move nizej kasuje C)
        move.b  #$04,tmp_00(a5)                 ; hl = $0404
        move.b  #$04,tmp_01(a5)
        tst.b   d3
        bne.s   .nohit2
        bsr     enemy_touched_sonic             ; call nc enemy_touched_sonic
.nohit2:
        add.l   #$2000,OB_VY(a2)                ; Vy += $0020 (sub += $20), 24 bity
        cmp.b   #$50,OB_P17(a2)
        bcs.s   .left                           ; P17 < $50: w lewo
        move.l  #$00004000,OB_VX(a2)            ; Vx = +$000040
        move.w  #SPK_SEQ_RIGHT,d1
        bra.s   .anim
.left:  move.l  #$FFFFC000,OB_VX(a2)            ; Vx = $FFFFC0
        move.w  #SPK_SEQ_LEFT,d1
.anim:  move.w  #SPK_MAP,d2
        bsr     do_framed_animation
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$07,d0
        bne.s   .ret                            ; ret nz: tylko co 8. tick
        addq.b  #1,OB_P17(a2)
        cmp.b   #$A0,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_2E_falling_bridge_piece - element mostu, ktory po losowym czasie wygasza kafle tla i spada
;   Wejscie : a2 = rekord (utworzony przez brg_spawn: typ $2E, X/Y, reszta zerowa), a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d3/a0, flagi (random_A, put_sonic_on_platform, SFX: d0-d3)
;   Oryginal: objfunc_2E_falling_bridge_piece 02:83C1-02:8480
; Pola: P17 = licznik do upadku (losowy 1-32), flagi b0 = spada (lata wyslana), b1 = licznik ustawiony. tmp_00/01 = (sub, lo)
;   Vy, czyli DE dla put_sonic (0 przed upadkiem).
; Algorytm: W/H $0E x $08, b5. Faza 1 (b0 = 0): mapa 0, tmp_00/01 = 0; pierwszy raz P17 = (random_A & $1F) + 1, b1. --P17;
;   gdy 0: P17 = 1 (ponowienie za tick) i, gdy lata ekranu jest wolna (g_screen_tile_replace_x_hi b7 = 1; w oryginale tylko
;   jedna lata na tick, ostatni zapis wygrywa - tu ten sam warunek): lata = (X, Y + $0E, dane zerowe $848E = 2 x 2 puste
;   kafle), b0, SFX $20. Faza 2 (b0 = 1): mapa $8481, Vy += $0020 z obcieciem bajtu lo do $04 (bez znaku), tmp_00/01 = (sub, lo);
;   spadl poza ekran (Y >= scroll_y + $100) -> typ $FF. Potem (obie fazy): kolizja (offs +2/+4), przy Vy Sonica >= 0
;   put_sonic z DE = tmp_00/01 i BC = $10.
; ---------------------------------------------------------------------
obj_2E_falling_bridge_piece:
        bset    #5,OB_FLAGS(a2)
        move.b  #$0E,OB_W(a2)
        move.b  #$08,OB_H(a2)
        btst    #0,OB_FLAGS(a2)
        bne     .fallen                         ; @already_fallen
        clr.w   OB_SPRITE(a2)                   ; faza 1: niewidoczny (kafle tla jeszcze na miejscu)
        clr.w   tmp_00(a5)                      ; hl = 0 -> tmp_00 = tmp_01 = 0
        btst    #1,OB_FLAGS(a2)
        bne.s   .timer_set
        bsr     random_A
        and.b   #$1F,d0
        addq.b  #1,d0
        move.b  d0,OB_P17(a2)                   ; 1..32 ticks
        bset    #1,OB_FLAGS(a2)
.timer_set:
        subq.b  #1,OB_P17(a2)
        bne     .platform                       ; jp nz @do_platform_behaviour
        move.b  #$01,OB_P17(a2)                 ; ponowienie w nastepnym ticku, gdy lata zajeta
        btst    #7,g_screen_tile_replace_x_hi(a5) ; lata wolna (IRQ ustawia hi = $FF)?
        beq     .platform                       ; zajeta (jp z)
        move.w  OB_X(a2),g_screen_tile_replace_x(a5)
        move.w  OB_Y(a2),d0
        add.w   #$0E,d0
        move.w  d0,g_screen_tile_replace_y(a5)
        move.w  #BRG_PATCH,g_screen_tile_replace_data_ptr(a5)
        bset    #0,OB_FLAGS(a2)                 ; od nastepnego ticku spada
        SFX     $20
.fallen:
        move.w  #BRG_MAP,OB_SPRITE(a2)
        move.l  OB_VY(a2),d0
        add.l   #$2000,d0                       ; Vy += $0020 (sub), c = nowe hi
        move.l  d0,d1
        swap    d1                              ; d1.b = bajt lo Vy (h w Z80)
        cmp.b   #$04,d1
        bcs.s   .nocap
        and.l   #$FF00FFFF,d0                   ; ld h,4: lo = 4, sub i hi bez zmian
        or.l    #$00040000,d0
.nocap: move.l  d0,OB_VY(a2)
        move.l  d0,d1
        lsr.l   #8,d1
        move.b  d1,tmp_00(a5)                   ; tmp_00 = l (sub)
        lsr.l   #8,d1
        move.b  d1,tmp_01(a5)                   ; tmp_01 = h (lo, po obcieciu)
        move.w  OB_Y(a2),d0                     ; HL = Y px
        move.w  g_level_scroll_y_pix_lo(a5),d1
        add.w   #$0100,d1                       ; DE = scroll_y + $100 (inc d)
        cmp.w   d1,d0                           ; and a / sbc hl,de: C gdy Y < DE
        bcs.s   .platform
        move.b  #$FF,OB_TYPE(a2)                ; spadl poza ekran: slot wolny
        rts
.platform:
        move.b  #$02,tmp_06(a5)                 ; hl = $0402: L = 2, H = 4
        move.b  #$04,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret                            ; ret c
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .ret                            ; ret m (Sonic leci w gore)
        LDW_LE  tmp_00(a5),d2                   ; DE = (tmp_00 = sub, tmp_01 = lo) -> d2.w = lo:sub
        moveq   #$10,d1                         ; BC = $0010
        bra     put_sonic_on_platform
.ret:   rts

; ---------------------------------------------------------------------
; obj_3B_platform_y_oscillate - platforma kolyszaca sie w pionie (Bridge, SKY)
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_08 = $50
;   Niszczy : d0-d3/a0, flagi
;   Oryginal: objfunc_3B_platform_y_oscillate 02:B50E-02:B5B4 (@fn_do_y_oscillate 02:B53B)
; Algorytm: b5; mapa wg g_tile_flags_index (1 = Bridge $B5B5, inaczej SKY $B37B); tmp_08 = $50 (polowa okresu). Przyspieszenie
;   Vy: P17 < tmp_08 -> +$0010 (sub, w dol), inaczej -$0010. Obciecie WG ZNAKU BAJTU LO Vy (nie hi!): lo >= 0: gdy lo:sub >= $0200
;   -> Vy = $000200; lo < 0: modul (neg.w lo:sub) >= $0200 -> Vy = $FFFE00. Gdy Vy Sonica >= 0: W/H $1E x $1C, kolizja (offs
;   +2/+8), put_sonic z DE = (lo:sub) Vy i BC = $10. P17++, po $A0 zawiniecie (okres 160 ticks).
; ---------------------------------------------------------------------
obj_3B_platform_y_oscillate:
        bset    #5,OB_FLAGS(a2)
        move.w  #P3B_MAP_SKY,d0
        cmp.b   #$01,g_tile_flags_index(a5)
        bne.s   .map
        move.w  #P3B_MAP_BRI,d0                 ; Bridge
.map:   move.w  d0,OB_SPRITE(a2)
        move.b  #$50,tmp_08(a5)
        move.b  tmp_08(a5),d0                   ; @fn_do_y_oscillate: l = polowa okresu
        move.l  #$00001000,d1                   ; DE = +$0010 (w dol), c = 0
        move.b  OB_P17(a2),d2
        cmp.b   d0,d2                           ; cp l: C gdy P17 < l
        bcs.s   .accel
        move.l  #$FFFFF000,d1                   ; DE = $FFF0, c = $FF
.accel: move.l  OB_VY(a2),d0
        add.l   d1,d0                           ; Vy (24 bity) += DE rozszerzone znakiem
        btst    #23,d0                          ; ld a,h / and a / jp p: znak bajtu lo
        bne.s   .negl
        move.l  d0,d3
        lsr.l   #8,d3                           ; d3.w = lo:sub
        cmp.w   #$0200,d3                       ; a (lo) < 2 -> bez obciecia
        bcs.s   .store
        move.l  #$00020000,d0                   ; Vy = $000200
        bra.s   .store
.negl:  move.l  d0,d3
        lsr.l   #8,d3
        neg.w   d3                              ; cpl l / cpl h / inc hl
        cmp.w   #$0200,d3                       ; nowe h < 2 -> bez obciecia
        bcs.s   .store
        move.l  #$FFFE0000,d0                   ; Vy = $FFFE00
.store: move.l  d0,OB_VY(a2)
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .adv                            ; ret m (Sonic leci w gore): bez kolizji
        move.b  #$1E,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        move.b  #$02,tmp_06(a5)                 ; hl = $0802: L = 2, H = 8
        move.b  #$08,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .adv                            ; ret c
        move.l  OB_VY(a2),d2
        lsr.l   #8,d2                           ; DE = (ix+10, ix+11) = lo:sub
        moveq   #$10,d1                         ; BC = $0010
        bsr     put_sonic_on_platform
.adv:   addq.b  #1,OB_P17(a2)                   ; powrot z @fn_do_y_oscillate (takze po ret m / ret c)
        cmp.b   #$A0,OB_P17(a2)
        bcs.s   .ret
        clr.b   OB_P17(a2)
.ret:   rts

; ---------------------------------------------------------------------
; see_string - rysuje ciag kafli 8x16 (bajty z a3 do pierwszego >= $80), co 8 px w prawo
;   Wejscie : a3 = ciag kafli (obraz ROM), tmp_00/tmp_02 = pozycja bazowa, tmp_04 = przesuniecie X, tmp_06 = przesuniecie Y
;   Wyjscie : drawable'e kind 2 w rs_main (draw_sprite), tmp_04 += 8 na kafel, a3 za terminatorem - 1
;   Niszczy : d0-d4/a0-a1/a3, flagi
;   Oryginal: @fn_draw_sprite_string 02:881A
; ---------------------------------------------------------------------
see_string:
        move.b  (a3)+,d0
        bmi.s   .done                           ; ret m ($FF)
        bsr     draw_sprite                     ; d0.b = kafel; niszczy d0-d4/a0-a1
        LDW_LEB tmp_04,a5,d1
        addq.w  #8,d1                           ; tmp_04 += 8
        STW_LEB d1,tmp_04,a5
        bra.s   see_string
.done:  rts

; ---------------------------------------------------------------------
; obj_4E_seesaw - hustawka: dwie platformy (lewa, prawa) i ciezarek; Sonic wskakujacy na lewa strone odbija sie
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian; tmp_00..tmp_07 = pozycje rysowania i prostokata kolizji
;   Niszczy : d0-d6/a0-a1/a3, flagi
;   Oryginal: objfunc_4E_seesaw 02:866C-02:8819
; Pola: P17 = wysokosc lewej strony (0..$1C; $1C = pokoj), P18/P19 = predkosc zmiany (slowo LE ze znakiem), P20..P22 = 24-bit
;   "wychylenie" (P21:P22 jest tez przesunieciem Y ciezarka; po resecie $001C00), flagi b0 = zainicjowany (X -= 16),
;   b1 = Sonic stoi na lewej platformie (ustawiane w tym ticku, kasowane przed testem kolizji).
; Algorytm (kolejno):
;   1. wychylenie += (P18/19 rozszerzone znakiem); P18/19 += $0038 (opadanie). Gdy nowe P19 < 0 albo nowe P22 < 0 -> rysowanie.
;   2. P17 = 0 -> reset. Jesli Sonic byl na lewej stronie (b1): przy P18/19 = 0 Sonic dostaje Vy = odbicie, inaczej Vy =
;      odbicie - (P18/19) i hi = $FF. P17 = $1C - (P21 nowe): 0 albo reszta = reset (SFX $04 gdy b1), C = brak pozyczki -> rysowanie.
;   3. Reset: P17 = 0, P18..P20 = 0, P21 = $1C, P22 = 0.
;   4. Rysowanie 3 ciagow kafli (platforma lewa, prawa, ciezarek): tmp_00 = X, tmp_02 = Y, tmp_04 = przesuniecie X, tmp_06 = Y.
;   5. Kolizja z lewa platforma (W $14, H P17 + 8, offs 2 / P17 + 4); trafienie: b1, Vy Sonica >= 0: P17 = $1C -> prawa
;      logika, inaczej P18/19 = -(Vy sub:lo Sonica), P17 += Vy lo (max $1C), Sonic odbity; potem Sonic stawiany na wierzchu.
;      Brak trafienia: kolizja z prawa platforma (W $3C, offs $2A, H = $1C - P17 + 8) analogicznie.
; ---------------------------------------------------------------------
obj_4E_seesaw:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.b  #$1C,OB_P17(a2)
        sub.w   #$10,OB_X(a2)                   ; X px += $FFF0
        bset    #0,OB_FLAGS(a2)
.inited:
        LDW_LEB OB_P18,a2,d2                    ; DE = P18/P19 (ze znakiem)
        moveq   #0,d0
        move.b  OB_P22(a2),d0                   ; a = P22 (hi)
        lsl.w   #8,d0
        move.b  OB_P21(a2),d0                   ; h
        lsl.l   #8,d0
        move.b  OB_P20(a2),d0                   ; l: d0 = 24-bit wychylenie
        move.w  d2,d1
        ext.l   d1                              ; c = $FF gdy bit 7 d (znak DE)
        add.l   d1,d0                           ; add hl,de / adc a,c
        move.b  d0,OB_P20(a2)
        lsr.l   #8,d0
        move.b  d0,OB_P21(a2)
        lsr.l   #8,d0
        move.b  d0,OB_P22(a2)
        move.b  OB_P21(a2),d4                   ; c = nowe P21 (b = nowe P22)
        move.w  d2,d3
        add.w   #$0038,d3                       ; hl = DE + $0038
        STW_LEB d3,OB_P18,a2
        tst.w   d3                              ; bit 7,h: nowe P19 < 0
        bmi     .draw
        tst.b   OB_P22(a2)                      ; rlca: bit 7 a (nowe P22)
        bmi     .draw
        tst.b   OB_P17(a2)
        beq     .reset
        btst    #1,OB_FLAGS(a2)
        beq.s   .cont                           ; Sonic nie stal na lewej stronie
        tst.w   d3                              ; or h: hl = 0?
        bne.s   .nonzero
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)
        bra.s   .cont
.nonzero:
        neg.w   d3                              ; cpl l / cpl h / inc hl
        move.l  g_sonic_bounce_vel_y(a5),d1
        lsr.l   #8,d1                           ; DE = (odbicie sub:lo)
        add.w   d1,d3
        and.l   #$0000FFFF,d3
        lsl.l   #8,d3                           ; (sub, lo) Vy Sonica = hl
        or.l    #$FF000000,d3                   ; hi = $FF
        move.l  d3,sonic_vel_y(a5)
.cont:  moveq   #$1C,d0
        sub.b   d4,d0                           ; sub c
        scs     d5                              ; C = pozyczka (c > $1C)
        move.b  d0,OB_P17(a2)                   ; Z = wynik 0
        beq.s   .sfx
        tst.b   d5
        beq     .draw                           ; jr nc @do_sprite_drawing
.sfx:   btst    #1,OB_FLAGS(a2)
        beq.s   .reset
        SFX     $04
.reset: clr.b   OB_P17(a2)
        clr.b   OB_P18(a2)
        clr.b   OB_P19(a2)
        clr.b   OB_P20(a2)
        move.b  #$1C,OB_P21(a2)
        clr.b   OB_P22(a2)
.draw:  move.w  OB_X(a2),d0
        STW_LEB d0,tmp_00,a5                    ; tmp_00 = X px
        move.w  OB_Y(a2),d0
        STW_LEB d0,tmp_02,a5                    ; tmp_02 = Y px
        clr.w   tmp_04(a5)
        moveq   #0,d0
        move.b  OB_P17(a2),d0
        add.w   #$10,d0
        STW_LEB d0,tmp_06,a5                    ; tmp_06 = P17 + $10
        lea     (SEE_PLAT-$10000)(a4),a3
        bsr     see_string                      ; lewa platforma (3 kafle)
        move.w  #$0028,d0
        STW_LEB d0,tmp_04,a5
        moveq   #$1C,d0
        sub.b   OB_P17(a2),d0
        and.w   #$00FF,d0
        add.w   #$10,d0
        STW_LEB d0,tmp_06,a5                    ; tmp_06 = ($1C - P17) + $10
        lea     (SEE_PLAT-$10000)(a4),a3
        bsr     see_string                      ; prawa platforma
        move.w  #$002C,d0
        STW_LEB d0,tmp_04,a5
        LDW_LEB OB_P21,a2,d0                    ; tmp_06 = (P21, P22) slowo LE
        STW_LEB d0,tmp_06,a5
        lea     (SEE_WEIGHT-$10000)(a4),a3
        bsr     see_string                      ; ciezarek (2 kafle)
        bclr    #1,OB_FLAGS(a2)                 ; res 1,(ix+24)
        move.b  #$14,OB_W(a2)
        move.b  #$02,tmp_06(a5)
        move.b  OB_P17(a2),d0                   ; c = P17
        move.b  d0,d1
        addq.b  #8,d1
        move.b  d1,OB_H(a2)                     ; H = P17 + 8
        addq.b  #4,d0
        move.b  d0,tmp_07(a5)                   ; offs Y = P17 + 4
        bsr     check_collision_with_sonic
        bcc.s   .left_hit                       ; jr nc
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .ret                            ; ret m
        move.b  #$3C,OB_W(a2)
        move.b  #$2A,tmp_06(a5)
        moveq   #$1C,d0
        sub.b   OB_P17(a2),d0                   ; $1C - P17
        move.b  d0,d1
        addq.b  #8,d1
        move.b  d1,OB_H(a2)
        addq.b  #4,d0
        move.b  d0,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcc.s   .right_hit
.ret:   rts
.left_hit:
        bset    #1,OB_FLAGS(a2)
        tst.b   sonic_vel_y_hi(a5)
        bmi.s   .ret                            ; ret m
        move.b  OB_P17(a2),d0
        cmp.b   #$1C,d0
        beq.s   .right_hit                      ; pokoj: tylko odbicie
        move.l  sonic_vel_y(a5),d1
        lsr.l   #8,d1                           ; hl = (sub, lo) Vy Sonica
        neg.w   d1                              ; cpl l / cpl h / inc hl
        STW_LEB d1,OB_P18,a2                    ; P18/19 = -Vy
        move.b  sonic_vel_y_lo(a5),d1           ; a = (sonic_vel_y) = bajt lo
        add.b   d0,d1                           ; + P17
        move.b  d1,OB_P17(a2)
        cmp.b   #$1C,d1
        bcs.s   .skip                           ; jr c @skip_bounce
        move.b  #$1C,OB_P17(a2)
.right_hit:
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)    ; Vy Sonica = odbicie (sub, lo, hi)
.skip:  move.w  OB_Y(a2),d0
        add.w   #$10,d0                         ; + bc
        moveq   #0,d1
        move.b  tmp_07(a5),d1
        subq.b  #4,d1                           ; a = tmp_07 - 4 (8 bit), b = 0
        and.w   #$00FF,d1
        add.w   d1,d0
        moveq   #0,d1
        move.b  sonic_size_y(a5),d1
        sub.w   d1,d0                           ; xor a / sbc hl,bc
        move.w  d0,sonic_y(a5)
        bset    #7,sonic_flags_ix_24(a5)
        rts

; ---------------------------------------------------------------------
; brg_spawn - tworzy spadajacy element mostu $2E w pierwszym wolnym slocie (NIE czyszczonym: zachowuja sie stare P17-P23)
;   Wejscie : d1.w = X (piksele), d2.w = Y (piksele), a5
;   Wyjscie : C = 1 brak wolnego slotu; C = 0: slot = typ $2E, X/Y = d1/d2 (subpiksele 0), Vx = Vy = 0, flagi = 0
;   Niszczy : d0/a0-a1, flagi; d1/d2 zachowane; a2 bez zmian (oryginal: push ix / pop ix)
;   Oryginal: @spawn_falling_bridge_piece 01:5893-01:58CF
; ---------------------------------------------------------------------
brg_spawn:
        bsr     spawn_object                    ; C = 1 brak miejsca, inaczej a1 = slot
        bcs.s   .ret
        move.b  #$2E,OB_TYPE(a1)
        move.w  d1,OB_X(a1)
        clr.w   OB_X+2(a1)                      ; sub 0
        move.w  d2,OB_Y(a1)
        clr.w   OB_Y+2(a1)
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
        clr.b   OB_FLAGS(a1)
        CLRC                                    ; and a
.ret:   rts

; ---------------------------------------------------------------------
; brg_left - lewa polowa mostu (blok 32 px): tworzy element na lewej polowie i przestawia blok w ukladzie
;   Wejscie : a2 = Sonic, a5
;   Wyjscie : jak brg_spawn (C = 1: nic nie zrobiono); blok pod Sonikiem: $8A -> 0, inny -> $89
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: @collapsing_bridge_continue_left_side 01:581B-01:584A
; ---------------------------------------------------------------------
brg_left:
        move.w  sonic_x(a5),d1
        add.w   #$0C,d1
        and.w   #$FFE0,d1                       ; BC = (x + 12) & $FFE0 (bajt hi bez zmian)
        move.w  sonic_y(a5),d2
        add.w   #$10,d2
        and.w   #$FFE0,d2                       ; DE = (y + 16) & $FFE0
        bsr     brg_spawn
        bcs.s   .ret                            ; ret c
        move.w  #$000C,d1
        move.w  #$0010,d2
        bsr     obj_tile_ptr
        moveq   #0,d4                           ; c = 0
        cmp.b   #$8A,(a0)
        beq.s   .write                          ; $8A: wpis 0
        move.b  #$89,d4                         ; inaczej $89
.write: bra     brg_tile_write_a0
.ret:   rts

; ---------------------------------------------------------------------
; brg_right - prawa polowa mostu: element na (x + 12) & $FFE0 + $10; blok: $89 -> 0, inny -> $8A
;   Wejscie / Wyjscie / Niszczy : jak brg_left
;   Oryginal: @collapsing_bridge_continue_right_side 01:5858-01:5882
; ---------------------------------------------------------------------
brg_right:
        move.w  sonic_x(a5),d1
        add.w   #$0C,d1
        and.w   #$FFE0,d1
        add.w   #$10,d1                         ; and $E0 / add a,$10 (bez przeniesienia do b)
        move.w  sonic_y(a5),d2
        add.w   #$10,d2
        and.w   #$FFE0,d2
        bsr     brg_spawn
        bcs.s   .ret
        move.w  #$000C,d1
        move.w  #$0010,d2
        bsr     obj_tile_ptr
        moveq   #0,d4
        cmp.b   #$89,(a0)
        beq.s   .write                          ; $89: wpis 0
        move.b  #$8A,d4                         ; inaczej $8A
.write: bra     brg_tile_write_a0
.ret:   rts

; brg_tile_write_a0 - zapis d4.b pod a0 (wskaznik z obj_tile_ptr), tylko gdy a0 lezy w buforze ukladu
;   UWAGA: obj_tile_ptr poza ukladem zwraca wskaznik tylko do ODCZYTU (oob_block w kodzie, wiersze ujemne = kopia ROM);
;   SMS pisze wtedy do ROM-u/RAM-u bez skutku dla ukladu - tu zapis pomijamy (nie wolno pisac w kod ani w kopie ROM).
;   Wejscie : a0 = wskaznik, d4.b = numer bloku, a5;  Niszczy : d0, flagi
brg_tile_write_a0:
        move.l  a0,d0
        sub.l   layout_ptr(a5),d0
        cmp.l   #LAYOUT_SIZE,d0                 ; bez znaku: ujemne albo >= 4096 = poza ukladem
        bcc.s   .ret
        move.b  d4,(a0)
.ret:   rts

; ---------------------------------------------------------------------
; spx_18_bridge - blok $18: most rozpadajacy sie po obu stronach
;   Wolana z: sonic_spec.s (sp_18: bra); a2 = Sonic
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : Sonic na ziemi (b7 flag): lewa polowa bloku (faza (x + 12) & $1F < $10) -> brg_left, inaczej brg_right
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: objfunc_00_sonic@special_18_collapsing_bridge_both_sides 01:5808-01:5819
; ---------------------------------------------------------------------
spx_18_bridge:
        btst    #7,sonic_flags_ix_24(a5)        ; rlca / ret nc: tylko gdy Sonic stoi
        beq.s   .ret
        move.w  sonic_x(a5),d0
        add.w   #$0C,d0
        and.b   #$1F,d0
        cmp.b   #$10,d0
        bcc     brg_right                       ; jr nc @..._right_side
        bra     brg_left
.ret:   rts

; ---------------------------------------------------------------------
; spx_19_bridge - blok $19: most, zostala tylko prawa strona (reaguje tylko prawa polowa)
;   Wejscie / Niszczy : jak spx_18_bridge (bez testu b7 flag Sonica - jak w oryginale)
;   Oryginal: objfunc_00_sonic@special_19_collapsing_bridge_right_only 01:584B-01:5857
; ---------------------------------------------------------------------
spx_19_bridge:
        move.w  sonic_x(a5),d0
        add.w   #$0C,d0
        and.b   #$1F,d0
        cmp.b   #$10,d0
        bcc     brg_right
        rts                                     ; ret c

; ---------------------------------------------------------------------
; spx_1A_bridge - blok $1A: most, zostala tylko lewa strona (reaguje tylko lewa polowa)
;   Wejscie / Niszczy : jak spx_19_bridge
;   Oryginal: objfunc_00_sonic@special_1A_collapsing_bridge_left_only 01:5883-01:5890
; ---------------------------------------------------------------------
spx_1A_bridge:
        move.w  sonic_x(a5),d0
        add.w   #$0C,d0
        and.b   #$1F,d0
        cmp.b   #$10,d0
        bcs     brg_left
        rts                                     ; ret nc

; ---------------------------------------------------------------------
; bri3_fire - wystrzeliwuje kule ognia bossa (typ $0D) w pierwszym wolnym slocie
;   Wejscie : d1.b = C (P19 pocisku, tu $10), tmp_00 = X, tmp_02 = Y (slowa LE, piksele), tmp_04 = Vx, tmp_06 = Vy (slowa LE ze
;             znakiem: sub, lo), a5
;   Wyjscie : brak miejsca: nic. Inaczej slot: typ $0D, X/Y = tmp_00/tmp_02 (subpiksele 0), P17 = 0, P19 = d1.b, P20..P23 = 0,
;             Vx/Vy = slowa tmp rozszerzone znakiem do 24 bitow (hi = $00 / $FF); reszta slotu (flagi, W/H, mapa) bez zmian
;   Niszczy : d0/a0-a1 (d1 zachowane), flagi; a2 bez zmian
;   Oryginal: boss_fire_fireball_pallet 02:85D1-02:8631
; ---------------------------------------------------------------------
bri3_fire:
        bsr     spawn_object                    ; C = 1 brak miejsca, inaczej a1 = slot
        bcs.s   .ret
        move.b  #$0D,OB_TYPE(a1)
        LDW_LE  tmp_00(a5),d0
        move.w  d0,OB_X(a1)
        clr.w   OB_X+2(a1)                      ; sub 0
        LDW_LE  tmp_02(a5),d0
        move.w  d0,OB_Y(a1)
        clr.w   OB_Y+2(a1)
        clr.b   OB_P17(a1)
        move.b  d1,OB_P19(a1)
        clr.b   OB_P20(a1)
        clr.b   OB_P21(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        LDW_LE  tmp_04(a5),d0
        ext.l   d0                              ; hi = znak (xor a / bit 7,h / dec a)
        lsl.l   #8,d0                           ; (sub, lo) = slowo, hi = znak
        move.l  d0,OB_VX(a1)
        LDW_LE  tmp_06(a5),d0
        ext.l   d0
        lsl.l   #8,d0
        move.l  d0,OB_VY(a1)
.ret:   rts

; ---------------------------------------------------------------------
; obj_48_BRI3_boss - boss BRI3 (Robotnik w statku): wejscie, wzlot, salwa 3 kul ognia, opadanie
;   Wejscie : a2 = rekord, a5, a4
;   Wyjscie : a2 bez zmian
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_48_BRI3_boss 02:8496-02:85D0
; Pola: P17 = stan (0 wejscie, 1 wzlot, 2 oczekiwanie i salwa, 3 opadanie), P18 = licznik oczekiwania, flagi b0 = zainicjowany.
; Algorytm: b5, W/H = $1E x $1C, kamera zablokowana (move_locked_camera_towards_target), mapa $865A. Pierwszy tick: cel blokady (X $03A0, Y $0300),
;   grafika bossa (art_load_common ARTK_BOSS3: 6 IRQ + 1 pozne), paleta bossa PAL2_boss $731C (palette_signal 2), trafienia = 0, muzyka $0B.
;   Stan 0: (random_A & 1) wybiera pozycje startowa z tablicy 02:8632 ($03D4/$03C0 albo $0444/$03C0); stan 1: Vy = -$0080 (sub)
;   az Y <= $0380; stan 2: Vy = 0, po $64 tickach (P18) przy < 8 trafieniach 3 kule ognia z tablicy wg strony Sonica
;   (lewa $863A, prawa $864A: przesuniecie (dx, dy) + 3 x (Vx, Vy)), SFX 1; stan 3: Vy = +$0080 az Y > $03C0, potem stan 0.
;   Na koncu zawsze wspolna mechanika bossa (tmp_08 = $00A2 = przesuniecie tablicy klatek).
; ---------------------------------------------------------------------
BRI3_ENTR       equ     $8632                   ; 02:8632 LUT_BRI3_boss_entrances (2 x (X.w, Y.w))
BRI3_VEL_L      equ     $863A                   ; 02:863A LUT_BRI3_boss_pallet_velocities_left (dx, dy, 3 x (vx, vy))
BRI3_VEL_R      equ     $864A                   ; 02:864A LUT_BRI3_boss_pallet_velocities_right
BRI3_MAP        equ     $865A                   ; 02:865A SPRTAB_BRI3_boss
BRI3_PAL        equ     $731C                   ; 01:731C PAL2_boss
obj_48_BRI3_boss:
        bset    #5,OB_FLAGS(a2)
        move.b  #$1E,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        bsr     move_locked_camera_towards_target
        move.w  #BRI3_MAP,OB_SPRITE(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .inited
        move.w  #$03A0,d3                       ; HL = cel X kamery
        move.w  #$0300,d2                       ; DE = cel Y kamery
        bsr     set_locked_camera_target
        moveq   #ARTK_BOSS3,d0
        bsr     art_load_common
        moveq   #2,d0                           ; paleta sprite'ow
        move.w  #BRI3_PAL,d1
        bsr     palette_signal
        clr.b   g_boss_hits_taken(a5)
        MUSIC   $0B
        bset    #0,OB_FLAGS(a2)
.inited:
        move.b  OB_P17(a2),d0
        bne.s   .not0
        bsr     random_A                        ; stan 0: losowa pozycja startowa
        and.w   #$0001,d0
        lsl.w   #2,d0                           ; 4 B na wpis
        lea     (BRI3_ENTR-$10000)(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d1
        move.w  d1,OB_X(a2)                     ; X px (sub bez zmian)
        lea     2(a0),a1
        RDW_ROM a1,d1
        move.w  d1,OB_Y(a2)                     ; Y px
        addq.b  #1,OB_P17(a2)
        bra     .generic
.not0:  subq.b  #1,d0
        bne.s   .not1
        move.l  #$FFFF8000,OB_VY(a2)            ; stan 1: Vy = $FFFF80 (wzlot)
        move.w  #$0380,d0
        cmp.w   OB_Y(a2),d0                     ; xor a / sbc hl,de: C gdy $0380 < Y
        bcs     .generic
        addq.b  #1,OB_P17(a2)
        clr.b   OB_P18(a2)
        bra     .generic
.not1:  subq.b  #1,d0
        bne     .st3
        clr.l   OB_VY(a2)                       ; stan 2: Vy = 0
        addq.b  #1,OB_P18(a2)
        cmp.b   #$64,OB_P18(a2)
        bne     .generic
        addq.b  #1,OB_P17(a2)                   ; po $64 tickach: salwa
        cmp.b   #$08,g_boss_hits_taken(a5)
        bcc     .generic                        ; >= 8 trafien: bez salwy
        move.w  sonic_x(a5),d0
        cmp.w   OB_X(a2),d0                     ; C gdy Sonic na lewo od bossa
        lea     (BRI3_VEL_L-$10000)(a4),a3
        bcs.s   .tab
        lea     (BRI3_VEL_R-$10000)(a4),a3
.tab:   RDW_ROM a3,d3                           ; DE = dx
        lea     2(a3),a0
        RDW_ROM a0,d2                           ; BC = dy
        addq.l  #4,a3                           ; a3 = pierwsza trojka (vx, vy)
        add.w   OB_X(a2),d3
        STW_LEB d3,tmp_00,a5                    ; tmp_00 = X + dx
        add.w   OB_Y(a2),d2
        STW_LEB d2,tmp_02,a5                    ; tmp_02 = Y + dy
        moveq   #3-1,d5                         ; b = 3 kule
.fire:  move.b  (a3)+,tmp_04(a5)                ; Vx (LE)
        move.b  (a3)+,tmp_05(a5)
        move.b  (a3)+,tmp_06(a5)                ; Vy (LE)
        move.b  (a3)+,tmp_07(a5)
        moveq   #$10,d1                         ; C = $10
        bsr     bri3_fire
        dbf     d5,.fire
        SFX     1
        bra.s   .generic
.st3:   move.l  #$00008000,OB_VY(a2)            ; stan 3: Vy = +$0080 (opadanie)
        move.w  #$03C0,d0
        cmp.w   OB_Y(a2),d0                     ; C gdy $03C0 < Y
        bcc.s   .generic                        ; jr nc: jeszcze nie na dole
        clr.b   OB_P17(a2)                      ; znowu stan 0
.generic:
        move.b  #$A2,tmp_08(a5)                 ; hl = $00A2 -> tmp_08 = $A2, tmp_09 = 0
        clr.b   tmp_09(a5)
        bra     boss_generic_update_8hp         ; call boss_generic_update_8hp / ret
