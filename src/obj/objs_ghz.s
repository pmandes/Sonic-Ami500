; =====================================================================
; objs_ghz.s - GHZ: boss GHZ3 ($12), kapsula zwierzat ($25), zwierzeta ($24, $23) - E1
;
; Przeklad (ROM / prediet.asm, nie diet.asm): objfunc_12_GHZ_boss 01:700C, objfunc_25_animal_capsule 01:732C (+ @animal_spawning_subroutine
; 01:74B6), objfunc_24_animal_1 01:7594, objfunc_23_animal_0 01:7699 (+ animal_common 01:7612). Wspolna mechanika bossow (kamera, trafienia,
; wybuchy, grafika) jest w src/core/boss.s. Kapsule, zwierzeta i boss uzywaja tez BRI3, JUN3 i LAB3 - warianty stref sa wybierane
; po g_tile_flags_index (0 GHZ, 1 BRI, 2 JUN, 3 LAB/others - wg oryginalu), wiec ten plik obsluguje wszystkie strefy.
;
; KONWENCJA: a2 = IX, a5 = baza stanu, a4 = baza obrazu ROM; funkcja konczy sie rts, ruch (obj_motion) i rysowanie robi dyspozytor.
;   Pola rekordu: (ix+17..23) = OB_P17..OB_P23 (kolejnosc bajtow SMS), wskazniki SMS w polach bajtowych (np. P20/P21 = adres sekwencji
;   bossa jako lo/hi - adres nieparzysty, wiec zapis i odczyt bajtami). Predkosci p24 jako long: hi.lo.sub.0 (np. $FFFF0000 = -1 px).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_12_GHZ_boss
        xdef    obj_23_animal_0
        xdef    obj_24_animal_1
        xdef    obj_25_animal_capsule
        xref    move_locked_camera_towards_target       ; boss.s
        xref    set_locked_camera_target                ; boss.s
        xref    boss_generic_update_8hp                 ; boss.s
        xref    boss_render_jet_engine_flame            ; boss.s
        xref    spawn_explosion                         ; boss.s
        xref    art_load_common                         ; boss.s
        xref    palette_signal                          ; palette.s
        xref    check_collision_with_sonic              ; common.s
        xref    spawn_object                            ; common.s
        xref    do_framed_animation                     ; common.s
        xref    random_A                                ; irq.s
        xref    snd_event                               ; snd.s

; SETSEQ adres - zapis adresu sekwencji bossa (SMS) w (ix+20/21) = P20 (lo), P21 (hi): bajtami (P20 lezy pod adresem nieparzystym)
SETSEQ  macro
        move.b  #((\1)&$FF),OB_P20(a2)
        move.b  #((\1)>>8),OB_P21(a2)
        endm

        section code,code

; ---------------------------------------------------------------------
; obj_12_GHZ_boss - boss GHZ3 (Robotnik w maszynie): lot po sekwencjach stanow, 8 trafien, smierc
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : rozmiar $20 x $1C, bez kolizji z mapa (flagi b5). Pierwszy tick (P17 b0 = 0): y -= 8, grafika bossa (art_load_common ARTK_BOSS),
;             paleta sprite'ow ROM_PAL2_BOSS, muzyka $0B, trafienia = 0, P18 = 0, sekwencja seq_01 (P20/21), cel kamery ($0760, $00E8).
;             Co tick: kamera -> cel; Vy z LUT_GHZ3boss_y_velocities[P19 & $3F] (ze znakiem); stan z sekwencji (P20/21 + P18, bajt 0 = skok
;             do bajtu za nim) ustawia Vx i nastepna sekwencje; mapa i kierunek (flagi b1) wg LUT_GHZ3boss_spr_dir_tab[stan];
;             boss_generic_update_8hp (tmp_08 = $0012), plomien; P19 + 1, co 16 ticki P18 + 1
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_12_GHZ_boss 01:700C-01:724A (CODEPTRTAB_GHZ3boss_states 01:724B, LUT 01:7261-01:731B)
; Stany (numer = bajt sekwencji): 1 lot wysoko w lewo, 2 w prawo, 3 opuszczanie z lewej, 4 zryw w prawo, 5 opuszczanie z prawej, 6 zryw w lewo,
;   7/$0B czekanie, 8 stop i start w gore, 9 wznoszenie za ekran; $0A = ENTRY_RESET w oryginale (nieosiagalny, tu jak 7).
;   Kazdy stan konczy sie "continue": Vx (d4 = long hi.lo.sub.0 = (c, h, l) z Z80), kierunek mapy, aktualizacja wspolna.
;   Rejestry: a3 = wskaznik na bajt stanu w obrazie ROM, d4 = Vx. Flagi Z80 (borrow) -> 68k: cmp.w mem,dn daje C = (dn < mem).
; ---------------------------------------------------------------------
obj_12_GHZ_boss:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24): bez kolizji z mapa
        move.b  #$20,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        bsr     move_locked_camera_towards_target
        btst    #0,OB_P17(a2)
        bne.s   .inited                         ; @already_initialised
        subq.w  #8,OB_Y(a2)                     ; y += $FFF8
        moveq   #ARTK_BOSS,d0
        bsr     art_load_common                 ; load_art ART_09_AEB1 -> $2000 (IRQ w trakcie, tmp_00..06)
        moveq   #2,d0                           ; signal_load_palettes: A = 2 (paleta sprite'ow)
        move.w  #ROM_PAL2_BOSS,d1
        bsr     palette_signal
        MUSIC   $0B
        clr.b   g_boss_hits_taken(a5)
        clr.b   OB_P18(a2)
        SETSEQ  ROM_G3B_SEQ1
        move.w  #$0760,d3                       ; HL = cel X kamery
        move.w  #$00E8,d2                       ; DE = cel Y kamery
        bsr     set_locked_camera_target
        bset    #0,OB_P17(a2)
.inited:
        moveq   #0,d0
        move.b  OB_P19(a2),d0
        and.w   #$3F,d0
        lea     ROM_G3B_YVEL(a4),a0
        move.b  (a0,d0.w),d0                    ; a = Vy sub
        ext.w   d0
        ext.l   d0                              ; znak -> hi i lo (c = $FF albo $00)
        lsl.l   #8,d0                           ; long = hi.lo.sub.0
        move.l  d0,OB_VY(a2)
.find:                                          ; @find_next_state
        moveq   #0,d1
        move.b  OB_P18(a2),d1                   ; e = (ix+18)
        LDW_LEB OB_P20,a2,d2                    ; HL = (ix+20/21): adres SMS sekwencji (bajty)
        add.w   d1,d2
        STW_LE  d2,tmp_06(a5)                   ; ld (tmp_06),hl
        lea     (a4,d2.w),a3                    ; a3 = bajt stanu w obrazie ROM
        move.b  (a3),d0
        bne.s   .found
        move.b  1(a3),OB_P18(a2)                ; bajt zero: nastepny bajt = nowy (ix+18)
        bra.s   .find
.found: moveq   #0,d1                           ; dec a / add a,a / skok przez CODEPTRTAB_GHZ3boss_states
        move.b  d0,d1
        subq.w  #1,d1
        add.w   d1,d1
        move.w  .tab(pc,d1.w),d1
        jmp     .tab(pc,d1.w)
.tab:   dc.w    .st1-.tab,.st2-.tab,.st3-.tab,.st4-.tab,.st5-.tab,.st6-.tab,.st7-.tab,.st8-.tab,.st9-.tab,.st7-.tab,.st7-.tab

.st1:   move.l  #$FFFF0000,d4                   ; c = $FF, hl = $FF00: Vx = -1 px
        move.w  g_level_limit_x0(a5),d3
        addq.w  #6,d3                           ; HL = x0 + 6
        cmp.w   OB_X(a2),d3                     ; HL - x: C = pozyczka
        bcs     .cont                           ; jp c,@continue
        clr.b   OB_P18(a2)
        btst    #1,OB_P17(a2)
        bne.s   .lowleft
        SETSEQ  ROM_G3B_SEQ2
        bset    #1,OB_P17(a2)
        bra     .cont
.lowleft:                                       ; @do_lowering_on_left
        SETSEQ  ROM_G3B_SEQ3
        bclr    #1,OB_P17(a2)
        bra     .cont

.st2:   move.l  #$00010000,d4                   ; Vx = +1 px
        move.w  g_level_limit_x0(a5),d3
        add.w   #$E0,d3                         ; HL = x0 + $E0
        cmp.w   OB_X(a2),d3
        bcc     .cont                           ; jp nc,@continue
        clr.b   OB_P18(a2)
        btst    #2,OB_P17(a2)
        bne.s   .lowright
        SETSEQ  ROM_G3B_SEQ1
        bset    #2,OB_P17(a2)
        bra     .cont
.lowright:                                      ; @do_lowering_on_right
        SETSEQ  ROM_G3B_SEQ5
        bclr    #2,OB_P17(a2)
        bra     .cont

.st3:   move.l  #$00006000,OB_VY(a2)            ; Vy = $000060
        moveq   #0,d4                           ; Vx = 0
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$74,d3                         ; HL = kamera Y + $74
        cmp.w   OB_Y(a2),d3
        bcc     .cont                           ; jp nc,@continue: jeszcze nie na dole
        clr.b   OB_P18(a2)
        SETSEQ  ROM_G3B_SEQZR
        bra     .cont

.st4:   move.l  #$00040000,d4                   ; zryw w prawo: Vx = +4 px
        bra     .cont

.st5:   move.l  #$00006000,OB_VY(a2)
        moveq   #0,d4
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$74,d3
        cmp.w   OB_Y(a2),d3
        bcc     .cont
        clr.b   OB_P18(a2)
        SETSEQ  ROM_G3B_SEQZL
        bra     .cont

.st6:   move.l  #$FFFC0000,d4                   ; zryw w lewo: Vx = -4 px
        bra     .cont

.st7:   moveq   #0,d4                           ; czekanie (stany 7, $0B; $0A w oryginale = ENTRY_RESET)
        bra     .cont

.st8:   moveq   #0,d4                           ; stop i start w gore
        SETSEQ  ROM_G3B_SEQ9
        clr.b   OB_P18(a2)
        clr.b   OB_P19(a2)
        bra     .cont

.st9:   move.l  #$FFFF0000,OB_VY(a2)            ; Vy = $FFFF00: w gore do y = kamera Y + $1A
        moveq   #0,d4
        move.w  g_level_scroll_y_pix_lo(a5),d3
        add.w   #$1A,d3
        cmp.w   OB_Y(a2),d3
        bcs     .cont                           ; jp c,@continue
        move.w  OB_X(a2),d3                     ; HL = x - x0
        cmp.w   g_level_limit_x0(a5),d3
        bcs.s   .nextright                      ; jr c,@next_fly_dir_go_right
        SETSEQ  ROM_G3B_SEQ1
        clr.b   OB_P18(a2)
        bra.s   .cont
.nextright:                                     ; @next_fly_dir_go_right
        SETSEQ  ROM_G3B_SEQ2
        clr.b   OB_P18(a2)

.cont:                                          ; @continue: Vx, kierunek i mapa, wspolna aktualizacja
        move.l  d4,OB_VX(a2)                    ; (ix+7..9) = l, h, c
        moveq   #0,d0
        move.b  (a3),d0                         ; e = bajt stanu
        lea     ROM_G3B_DIR(a4),a0
        move.b  (a0,d0.w),d1                    ; kierunek: 0 w lewo, 2 w prawo
        move.w  #ROM_G3B_FACEL,d2
        tst.b   d1
        beq.s   .facel
        move.w  #ROM_G3B_FACER,d2
.facel: move.b  OB_FLAGS(a2),d0
        and.b   #$FD,d0
        or.b    d1,d0
        move.b  d0,OB_FLAGS(a2)                 ; flagi b1 = kierunek
        move.w  d2,OB_SPRITE(a2)
        move.w  #$1200,tmp_08(a5)               ; tmp_08 = $0012 (slowo LE: 12, 00)
        bsr     boss_generic_update_8hp
        bsr     boss_render_jet_engine_flame
        addq.b  #1,OB_P19(a2)
        move.b  OB_P19(a2),d0
        and.b   #$0F,d0
        bne.s   .ret                            ; ret nz
        addq.b  #1,OB_P18(a2)                   ; co 16 ticki nastepny wpis sekwencji
.ret:   rts

; ---------------------------------------------------------------------
; obj_25_animal_capsule - kapsula zwierzat: Sonic stoi na przycisku (srodek gornej krawedzi) -> 8 wybuchow, potem 12 zwierzat
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : rozmiar $1C x $40, bez kolizji z mapa. Pierwszy tick (flagi b0): y += $10. Lata kafli tla (kapsula jest tez tlem): dane
;             ROM_CAP_PATCH (nienaruszona) albo ROM_CAP_PATCHB (flagi b1) + $0C w nieparzystych tickach: g_screen_tile_replace_x/y = pozycja
;             obiektu + przesuniecia z danych, data_ptr = adres 8 B kafli (para: kafel, atrybut). Mapa: miganie wg bitu 4 licznika
;             ticku (blink / pressed). Granice okna: x0 = kamera X, x1 = x - $70. Kolizja (tmp_06 = $0002) i Vy Sonica >= 0:
;             z boku - Sonic odsuniety (x + $FFEA albo x + $1D), Vx = 0; z gory (Sonic nad kapsula, x w [x - $0C, x + $20 - $0C]) - Sonic
;             stawiany na profilu ROM_CAP_PROFILE[(sonic_x + $0C) & $1F], Vy = g_sonic_bounce_vel_y, flagi Sonica b7; profil = 3 (przycisk):
;             mapa normalna, iy_06 b1 = 1 (Sonic stoi), Vx = 0. Potem (iy_06 b1) co $14 ticki wybuch (8 razy, P18), a po nich co 16 ticki
;             zwierze ($23 / $24 losowo); przy pierwszym: g_signpost_tickdown_counter = $A0, MUSIC 9, flagi b1 (kapsula pusta), iy_00 b5 = 0;
;             po 12 zwierzetach typ $FF
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_25_animal_capsule 01:732C-01:74B5
; Lata dla renderera: rs_patch_kind 2 + rs_patch_tiles + rs_patch_attr (docs/pelna-gra.md sekcja 2.1): kafle z atrybutem b0 = 1 pochodza
; z obszaru sprite'ow (rs_art_set 3 = grafika zwierzat i kapsuly).
; ---------------------------------------------------------------------
obj_25_animal_capsule:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .ready                          ; @already_initialised
        add.w   #$10,OB_Y(a2)
        bset    #0,OB_FLAGS(a2)
.ready: move.b  #$1C,OB_W(a2)
        move.b  #$40,OB_H(a2)
        move.w  #ROM_CAP_PATCH,d3               ; HL = lata nienaruszonej kapsuly
        btst    #1,OB_FLAGS(a2)
        beq.s   .intact
        move.w  #ROM_CAP_PATCHB,d3              ; kapsula uszkodzona
.intact:
        btst    #0,g_global_tick_counter+1(a5)
        beq.s   .even
        add.w   #$0C,d3                         ; nieparzysty tick: drugi wpis danych
.even:  lea     (a4,d3.w),a0                    ; a0 = dane lat w obrazie ROM
        RDW_ROM a0,d1                           ; BC = przesuniecie x
        move.w  OB_X(a2),d0
        add.w   d1,d0
        move.w  d0,g_screen_tile_replace_x(a5)
        addq.l  #2,a0                           ; inc hl x 2
        RDW_ROM a0,d1                           ; BC = przesuniecie y
        move.w  OB_Y(a2),d0
        add.w   d1,d0
        move.w  d0,g_screen_tile_replace_y(a5)
        addq.w  #4,d3                           ; HL po dwoch slowach = adres 8 B kafli
        move.w  d3,g_screen_tile_replace_data_ptr(a5)
        move.w  #ROM_CAP_BLINK,d0
        btst    #4,g_global_tick_counter+1(a5)
        beq.s   .blink
        move.w  #ROM_CAP_PRESSED,d0
.blink: move.w  d0,OB_SPRITE(a2)
        move.w  g_level_scroll_x_pix_lo(a5),g_level_limit_x0(a5)
        move.w  OB_X(a2),d0
        sub.w   #$70,d0                         ; + $FF90
        move.w  d0,g_level_limit_x1(a5)
        move.b  #$02,tmp_06(a5)                 ; tmp_06 = $0002
        clr.b   tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs     .notpos                         ; jp c,@sonic_was_not_positioned_correctly
        tst.b   sonic_vel_y_hi(a5)
        bmi     .notpos                         ; jp m: Sonic leci w gore
        move.w  OB_Y(a2),d2
        move.w  sonic_y(a5),d0
        cmp.w   d2,d0                           ; sonic_y - y: C = Sonic nad gorna krawedzia
        bcs.s   .above
        move.w  OB_X(a2),d0                     ; z boku: HL = x + $10, DE = $FFEA albo $001D
        add.w   #$10,d0
        moveq   #-22,d2
        cmp.w   sonic_x(a5),d0                  ; HL - sonic_x
        bcc.s   .xright                         ; jr nc: DE zostaje $FFEA
        moveq   #$1D,d2
.xright:
        add.w   OB_X(a2),d2
        move.w  d2,sonic_x(a5)                  ; sonic_x = x + DE (subpiksel bez zmian)
        bra.s   .stopx
.above: move.w  sonic_x(a5),d1                  ; Sonic nad gora: BC = sonic_x + $0C
        add.w   #$0C,d1
        move.w  OB_X(a2),d2                     ; DE = x
        cmp.w   d2,d1                           ; (sonic_x + $0C) - x
        bcs     .ret                            ; ret c
        move.w  d2,d0
        add.w   #$20,d0                         ; HL = x + $20
        cmp.w   d1,d0                           ; HL - BC
        bcs     .ret                            ; ret c
        and.w   #$1F,d1                         ; c = (sonic_x + $0C) & $1F
        lea     ROM_CAP_PROFILE(a4),a0
        moveq   #0,d3
        move.b  (a0,d1.w),d3                    ; C = profil[c]
        move.w  OB_Y(a2),d0
        sub.w   #$20,d0                         ; y + $FFE0
        add.w   d3,d0
        move.w  d0,sonic_y(a5)
        move.l  g_sonic_bounce_vel_y(a5),sonic_vel_y(a5)    ; Vy = odbicie (sub, lo, hi)
        bset    #7,sonic_flags_ix_24(a5)        ; Sonic na ziemi
        cmp.b   #$03,d3
        bne     .ret                            ; ret nz: nie na przycisku
        move.w  #ROM_CAP_NORMAL,OB_SPRITE(a2)
        btst    #1,iy_06(a5)
        bne.s   .spawn                          ; juz stoi: wybuchy
        bset    #1,iy_06(a5)
.stopx: clr.l   sonic_vel_x(a5)                 ; @stop_sonic_x_vel
.notpos:
        btst    #1,iy_06(a5)
        beq     .ret                            ; ret z
.spawn: cmpi.b  #$08,OB_P18(a2)                 ; @spawn_8_explosions
        bcc.s   .animals                        ; jr nc,@spawn_12_animals
        addq.b  #1,OB_P17(a2)
        cmpi.b  #$14,OB_P17(a2)
        bcs.s   .ret                            ; ret c
        clr.b   OB_P17(a2)
        bsr     spawn_explosion
        addq.b  #1,OB_P18(a2)
.ret:   rts
.animals:                                       ; @spawn_12_animals
        btst    #1,OB_FLAGS(a2)
        bne.s   .broken
        move.b  #$A0,g_signpost_tickdown_counter(a5)    ; koniec poziomu: licznik po tabliczce
        MUSIC   $09
        bset    #1,OB_FLAGS(a2)                 ; kapsula widocznie uszkodzona
.broken:                                        ; @capsule_already_visibly_broken
        clr.w   OB_SPRITE(a2)
        bclr    #5,iy_00(a5)
        move.b  g_global_tick_counter+1(a5),d0
        and.b   #$0F,d0
        bne.s   .ret                            ; ret nz
        bsr     random_A
        and.b   #$01,d0
        add.b   #$23,d0                         ; typ $23 / $24
        bsr     cp_animal
        addq.b  #1,OB_P22(a2)
        cmpi.b  #$0C,OB_P22(a2)
        bcs.s   .ret                            ; ret c
        move.b  #$FF,OB_TYPE(a2)                ; po 12 zwierzetach kapsula znika
        rts

; ---------------------------------------------------------------------
; cp_animal - tworzy zwierze w pozycji kapsuly + (8, $1A)
;   Wejscie : d0.b = typ ($23 / $24), a2 = kapsula, a5
;   Wyjscie : tmp_08 = typ (bajt); brak miejsca: nic. Inaczej slot: typ, P22 = P23 = 0, subpiksele x/y = 0, x = x_kapsuly + 8,
;             y = y_kapsuly + $1A, Vy sub = random_A, Vy lo = -(2 + (random_A & 1)), Vy hi = $FF (Vx i reszta slotu bez zmian)
;   Niszczy : d0-d1/a0-a1, flagi
;   Oryginal: @animal_spawning_subroutine 01:74B6-01:750D
; ---------------------------------------------------------------------
cp_animal:
        move.b  d0,tmp_08(a5)
        bsr     spawn_object                    ; a1 = slot
        bcs.s   .ret                            ; ret c
        move.b  tmp_08(a5),OB_TYPE(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        clr.b   OB_X+2(a1)                      ; (ix+1) = 0
        move.w  OB_X(a2),d0
        addq.w  #8,d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)                      ; (ix+4) = 0
        move.w  OB_Y(a2),d0
        add.w   #$1A,d0
        move.w  d0,OB_Y(a1)
        bsr     random_A
        move.b  d0,OB_VY+2(a1)                  ; (ix+10) = random
        bsr     random_A
        and.b   #$01,d0
        addq.b  #2,d0
        neg.b   d0
        move.b  d0,OB_VY+1(a1)                  ; (ix+11) = -(2 + (random & 1))
        move.b  #$FF,OB_VY(a1)                  ; (ix+12) = $FF
.ret:   rts

; ---------------------------------------------------------------------
; an_vy - Vy += DE (24 bity) i ograniczenie do $000200 (grawitacja zwierzat)
;   Wejscie : a2, d2.w = DE (przyrost sub:lo)
;   Wyjscie : OB_VY = Vy + DE; gdy wynik >= 0 i bajt lo >= 2: $000200 (bajt hi nie liczy sie przy porownaniu - jak w oryginale)
;   Niszczy : d0-d1, flagi
;   Oryginal: wspolny fragment @was_not_on_floor / @was_not_on_ground (01:75B2-01:75D8, 01:7719-01:7739)
; ---------------------------------------------------------------------
an_vy:
        moveq   #0,d0
        move.w  d2,d0
        lsl.l   #8,d0                           ; DE w skali p24 (sub = bity 15-8)
        add.l   OB_VY(a2),d0                    ; add hl,de / adc a,0 na 24 bitach
        bmi.s   .store                          ; jp m: Vy < 0
        move.l  d0,d1
        swap    d1                              ; d1.b = bajt lo (bity 23-16)
        cmp.b   #$02,d1
        bcs.s   .store                          ; jr c: lo < 2
        move.l  #$00020000,d0                   ; Vy = $000200
.store: move.l  d0,OB_VY(a2)
        rts

; ---------------------------------------------------------------------
; animal_common - zwierze znika, gdy zniknie z lewej krawedzi ekranu
;   Wejscie : a2, a5;  Wyjscie : typ $FF gdy x + $10 < kamera X
;   Niszczy : d0, flagi
;   Oryginal: animal_common 01:7612-01:7628
; ---------------------------------------------------------------------
animal_common:
        move.w  OB_X(a2),d0
        add.w   #$10,d0
        cmp.w   g_level_scroll_x_pix_lo(a5),d0  ; and a / sbc hl,de
        bcc.s   .ret                            ; ret nc
        move.b  #$FF,OB_TYPE(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_24_animal_1 - zwierze 1: skacze w lewo (GHZ: krolik/ptak; animacja wg strefy)
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : rozmiar $0C x $10, flagi b5 = 0 (kolizja z mapa). Na ziemi (flagi b7): Vy = $FFFD00. Grawitacja $0012 ($0038 przy
;             g_tile_flags_index = 3), Vy ograniczone do $0200; Vx = $FFFE00 ($FFFE80 przy 3); animacja: indeks 0 - GHZ, 3 - others,
;             inny - LAB (do_framed_animation, mapy ROM_AN1_MAPS); animal_common
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_24_animal_1 01:7594-01:7628 (animacje 01:7629-01:7637, mapy 01:7638)
; ---------------------------------------------------------------------
obj_24_animal_1:
        bclr    #5,OB_FLAGS(a2)
        move.b  #$0C,OB_W(a2)
        move.b  #$10,OB_H(a2)
        btst    #7,OB_FLAGS(a2)
        beq.s   .notfloor                       ; @was_not_on_floor
        move.l  #$FFFD0000,OB_VY(a2)            ; (ix+10..12) = $00, $FD, $FF
.notfloor:
        move.w  #$0012,d2                       ; DE = grawitacja
        cmpi.b  #$03,g_tile_flags_index(a5)
        bne.s   .grav
        move.w  #$0038,d2                       ; LAB: wieksza
.grav:  bsr     an_vy
        move.l  #$FFFE0000,d0                   ; Vx: hl = $FE00, (ix+9) = $FF
        cmpi.b  #$03,g_tile_flags_index(a5)
        bne.s   .vx
        move.l  #$FFFE8000,d0                   ; hl = $FE80
.vx:    move.l  d0,OB_VX(a2)
        move.w  #ROM_AN1_ANIM_GHZ,d1            ; BC = animacja wg strefy
        move.b  g_tile_flags_index(a5),d0
        beq.s   .sel                            ; 0: GHZ
        move.w  #ROM_AN1_ANIM_LAB,d1
        cmp.b   #$03,d0
        bne.s   .sel
        move.w  #ROM_AN1_ANIM_OTH,d1
.sel:   move.w  #ROM_AN1_MAPS,d2                ; DE = baza map (klatka * 18)
        bsr     do_framed_animation
        bra     animal_common

; ---------------------------------------------------------------------
; obj_23_animal_0 - zwierze 0: skacze w miejscu i w lewo; mapa w powietrzu / na ziemi wg strefy (GHZ, BRI, JUN, others)
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : rozmiar $0C x $20, flagi b5 = 0. Mapa w powietrzu = z tablicy wg min(g_tile_flags_index, 3). Na ziemi (flagi b7): Vy = $000100,
;             Vx = 0, mapa na ziemi; P17 + 1, po 8 tickach Vy = $FFFC00 ($FFFE00 gdy indeks != 0). Grawitacja $0028 (an_vy), Vx = $FFFE80,
;             P17 = 0, animal_common
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_23_animal_0 01:7699-01:774F (mapy 01:7752-01:77BD)
; ---------------------------------------------------------------------
obj_23_animal_0:
        bclr    #5,OB_FLAGS(a2)
        move.b  #$0C,OB_W(a2)
        move.b  #$20,OB_H(a2)
        moveq   #3,d1                           ; indeks mapy = min(g_tile_flags_index, 3)
        move.b  g_tile_flags_index(a5),d0
        cmp.b   d1,d0
        bcc.s   .i1
        move.b  d0,d1
.i1:    and.w   #$00FF,d1
        lea     an0_air(pc),a0
        move.b  (a0,d1.w),d0                    ; mlodszy bajt adresu mapy w powietrzu (starszy bajt = $77)
        and.w   #$00FF,d0
        or.w    #$7700,d0
        move.w  d0,OB_SPRITE(a2)
        btst    #7,OB_FLAGS(a2)
        beq.s   .airborne                       ; jr z,@was_not_on_ground
        move.l  #$00010000,OB_VY(a2)            ; Vy = $000100
        clr.l   OB_VX(a2)                       ; Vx = 0
        lea     an0_gnd(pc),a0
        move.b  (a0,d1.w),d0                    ; mapa na ziemi wg strefy
        and.w   #$00FF,d0
        or.w    #$7700,d0
        move.w  d0,OB_SPRITE(a2)
        addq.b  #1,OB_P17(a2)
        cmpi.b  #$08,OB_P17(a2)
        bcs.s   .ret                            ; ret c: jeszcze czeka na ziemi
        move.l  #$FFFC0000,d0                   ; Vy = $FFFC00 (GHZ)
        tst.b   g_tile_flags_index(a5)
        beq.s   .vy
        move.l  #$FFFE0000,d0                   ; Vy = $FFFE00 (inne strefy)
.vy:    move.l  d0,OB_VY(a2)
.airborne:                                      ; @was_not_on_ground
        move.w  #$0028,d2
        bsr     an_vy
        move.l  #$FFFE8000,OB_VX(a2)            ; Vx = $FFFE80
        clr.b   OB_P17(a2)
        bra     animal_common
.ret:   rts

; Mlodsze bajty adresow map (starszy bajt $77): w powietrzu GHZ $7760, BRI $777B, JUN $7796, others $77B1;
; na ziemi GHZ $7752, BRI $776D, JUN $7788, others $77A3 (SPRITEMAP_animal_0_*)
an0_air:
        dc.b    $60,$7B,$96,$B1
an0_gnd:
        dc.b    $52,$6D,$88,$A3
        even
