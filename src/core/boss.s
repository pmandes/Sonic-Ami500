; =====================================================================
; boss.s - wspolna mechanika bossow, kapsuly i ladowania grafiki obiektow (E1)
;
; Oryginal (SMS): set_locked_camera_target 01:7C8C, move_locked_camera_towards_target 01:7CA6, boss_generic_update_8hp 01:77BE,
; boss_render_jet_engine_flame 01:79FA, spawn_explosion 01:7A3A, load_art 00:0405 (grafika bossa/zwierzat ladowana W FUNKCJI
; OBIEKTU z wlaczonymi przerwaniami) i wait_until_irq_ticked 00:031C (IRQ w srodku ticku). Wolaja je: objs_ghz.s (boss GHZ3 $12,
; kapsula $25, zwierzeta $23/$24) oraz obiekty bossow innych stref (JUN3 $2C, BRI3 $48, LAB3 $49, SCR $22, SKY3 $4A - ten sam kod).
;
; KONWENCJA: a2 = IX (rekord obiektu), a5 = baza stanu, a4 = baza obrazu ROM. Rejestry Z80 -> 68k jak w plan-rdzen.md 3.1
;   (A = d0.b, BC = d1.w, DE = d2.w, HL = d3.w). Procedury ponizej niszcza d0-d7/a0-a1/a3 (a2/a4/a5 zachowane) - wyjatki w naglowkach.
;
; KONTRAKTY DLA AGENTOW INNYCH STREF (nazwy = etykiety xdef; stale ROM i ARTK_* w core/boss.i):
;   set_locked_camera_target (d3.w = cel X kamery, d2.w = cel Y)         - pierwszy tick bossa: blokada kamery
;   move_locked_camera_towards_target                                    - co tick bossa: koniec ruchu kamery kasuje iy_00 b5
;   boss_generic_update_8hp (tmp_08/09 = przesuniecie map, slowo LE)     - trafienia, miganie palety, smierc, odlot, odblokowanie
;   boss_render_jet_engine_flame                                         - plomien silnika (jak w GHZ3)
;   spawn_explosion (a2 = boss / kapsula)                                - wybuch $0A w pozycji obiektu + losowe 0..31
;   art_load_common (d0.b = ARTK_*)                                      - "load_art" grafiki obiektu: IRQ, tmp_00..06, rs_art_set
;   boss_midtick_irq                                                     - pelne IRQ w srodku ticku (wait_until_irq_ticked)
; Kolejnosc pierwszego ticku bossa (jak w oryginale): art_load_common, palette_signal(2, ROM_PAL2_BOSS), MUSIC $0B,
;   g_boss_hits_taken = 0, set_locked_camera_target (wzor: obj_12_GHZ_boss w objs_ghz.s).
; Wymaga po stronie dyspozytora: obj_run_all wykonuje jedno irq_extra po slotach 1..31, gdy obj_late_irq = 1 (dispatch.s).
;
; PUBLIKACJA DLA RENDERERA (render_state; docs/pelna-gra.md sekcja 2.1):
;   - art_load_common: rs_art_set (2 boss, 3 zwierzeta/kapsula; Robotnik ARTK_ROBO = 2) + rs_flags b5 (RSF_ARTSET) w chwili, gdy oryginal laduje grafike;
;   - miganie palety: palette_flash (palette.s) zapisuje rs_flash_idx/rs_flash_val oraz kolor w rs_palette (rs_flags b1);
;   - lata kafli kapsuly: zwykla lata (rings_publish_patch): rs_patch_kind 2, rs_patch_tiles i NOWE rs_patch_attr.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    set_locked_camera_target
        xdef    move_locked_camera_towards_target
        xdef    boss_generic_update_8hp
        xdef    boss_render_jet_engine_flame
        xdef    spawn_explosion
        xdef    art_load_common
        xdef    boss_midtick_irq
        xref    check_collision_with_sonic      ; common.s
        xref    spawn_object                    ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    draw_sprite                     ; dispatch.s
        xref    random_A                        ; irq.s
        xref    irq_extra                       ; objs_sign.s
        xref    rings_publish_patch             ; rings.s
        xref    palette_irq                     ; palette.s
        xref    snd_event                       ; snd.s (makra SFX / MUSIC)

ART_IRQ_PAL     equ 6                           ; IRQ w trakcie load_art (iy_09 b1 = 0), PAL: pomiar na referencjach m64-boss-*, m66-*

        section code,code

; ---------------------------------------------------------------------
; set_locked_camera_target - blokada kamery: cel w (HL, DE), granice okna = biezaca pozycja kamery
;   Wejscie : d3.w = HL = cel X (piksele swiata), d2.w = DE = cel Y, a5
;   Wyjscie : g_level_camera_lock_towards_x/y = HL/DE; g_level_limit_x0 = x1 = kamera X, g_level_limit_y0 = y1 = kamera Y
;   Niszczy : flagi (rejestry bez zmian)
;   Oryginal: set_locked_camera_target 01:7C8C
; Algorytm: zapis celu, potem kamera zostaje w miejscu (oba limity = pozycja) i sama dojezdza do celu (camera.s).
; ---------------------------------------------------------------------
set_locked_camera_target:
        move.w  d3,g_level_camera_lock_towards_x(a5)
        move.w  d2,g_level_camera_lock_towards_y(a5)
        move.w  g_level_scroll_x_pix_lo(a5),g_level_limit_x0(a5)
        move.w  g_level_scroll_x_pix_lo(a5),g_level_limit_x1(a5)
        move.w  g_level_scroll_y_pix_lo(a5),g_level_limit_y0(a5)
        move.w  g_level_scroll_y_pix_lo(a5),g_level_limit_y1(a5)
        rts

; ---------------------------------------------------------------------
; move_locked_camera_towards_target - gdy kamera doszla do celu (X i Y rowne), kasuje iy_00 b5
;   Wejscie : a5
;   Wyjscie : iy_00 b5 = 0 gdy (lock_x, lock_y) == (scroll_x, scroll_y), inaczej bez zmian
;   Niszczy : d0, flagi
;   Oryginal: move_locked_camera_towards_target 01:7CA6 (ret nz po kazdym nierownym porownaniu)
; ---------------------------------------------------------------------
move_locked_camera_towards_target:
        move.w  g_level_camera_lock_towards_x(a5),d0
        cmp.w   g_level_scroll_x_pix_lo(a5),d0
        bne.s   .ret                            ; ret nz
        move.w  g_level_camera_lock_towards_y(a5),d0
        cmp.w   g_level_scroll_y_pix_lo(a5),d0
        bne.s   .ret
        bclr    #5,iy_00(a5)                    ; res 5,(iy+iy_00): kamera nie zmienia sie (ekran bez przewijania)
.ret:   rts

; ---------------------------------------------------------------------
; boss_generic_update_8hp - wspolna czesc bossow z 8 trafieniami: kolizja, miganie palety, mapy, smierc i odlot
;   Wejscie : a2 = boss, a4, a5; tmp_08/tmp_09 = przesuniecie map w SPRTAB_boss_generic_fly_out (slowo LE; wolajacy ustawia,
;             GHZ3: $0012); wolajacy ustawil juz Vx/Vy, OB_SPRITE i bit b1 flag (kierunek: 1 = w prawo)
;   Wyjscie : trafienia < 8: ewentualne trafienie (g_boss_hits_taken + 1, odbicie Sonica, miganie), OB_SPRITE = mapa + tmp_08 (+ $12 w prawo);
;             trafienia >= 8: sekwencja smierci (10 wybuchow co $18 ticki, opadanie, muzyka poziomu, odlot w prawo/w gore, po wyjsciu
;             poza ekran: typ $FF, g_level_limit_x1 = $2000, kamera wolna, grafika zwierzat ARTK_CAPS)
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: boss_generic_update_8hp 01:77BE-01:7921
; Algorytm:
;   1. trafienia >= 8 -> smierc. 2. Gdy licznik migania (g_pal_flash_countdown_timer) != 0: bez testu kolizji.
;   3. Kolizja z prostokatem (tmp_06 = $0C08): brak/Sonic umiera -> koniec; Sonic nie atakuje (flagi Sonica b0 toczenie, b2 skok) ->
;      damage_sonic; atakuje: Vy = -Vy (neg 24 bity), Vx = 0, miganie ($18 ticki, kolor $8F = indeks 15 palety sprite'ow, wartosc $3F),
;      SFX 1, trafienia + 1.
;   4. Mapa = baza + tmp_08 (+ $12 gdy flagi b1); odliczanie wybuchow smierci przygotowane ($18, 0).
;   Smierc (licznik g_boss_death_explosions_done_then_countup_timer = K): K < 10: co $18 tickow wybuch (K + 1); 10 <= K < $3A: boss
;   opada (y += $20/256 px na tick); K < $5A: K + 1; K = $5A: muzyka poziomu i IRQ w srodku ticku (K = $5B); potem Vx = 3 px, Vy = -0,625
;   px na tick; gdy x >= kamera X + $100: usuniecie.
; ---------------------------------------------------------------------
boss_generic_update_8hp:
        cmpi.b  #8,g_boss_hits_taken(a5)
        bcc     .death                          ; cp 8 / jr nc,@handle_death_sequence
        tst.b   g_pal_flash_countdown_timer(a5)
        bne     .skipdmg                        ; jp nz,@skip_damage_check_due_to_flashing_anim
        move.b  #$08,tmp_06(a5)                 ; ld hl,$0C08 / ld (tmp_06),hl: x = 8, y = $0C
        move.b  #$0C,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs     .ret                            ; ret c: brak kolizji (albo Sonic umiera)
        btst    #0,iy_05(a5)
        bne     .ret                            ; ret nz: Sonic umiera
        move.b  sonic_flags_ix_24(a5),d0
        btst    #0,d0                           ; rrca / jr c: toczy sie
        bne.s   .cause
        btst    #2,d0                           ; po rrca "and $02" = dawny bit 2: skok
        bne.s   .cause
        bra     damage_sonic                    ; jp z,damage_sonic
.cause: neg.l   sonic_vel_y(a5)                 ; Vy = -Vy: cpl x3 + 1 na 24 bitach = neg.l na p24 w starszych 24 bitach long
        clr.l   sonic_vel_x(a5)                 ; Vx = 0
        move.b  #$18,g_pal_flash_countdown_timer(a5)
        move.b  #$8F,g_pal_flash_idx(a5)        ; b7 = paleta sprite'ow, indeks 15
        move.b  #$3F,g_pal_flash_color_value(a5)
        SFX     $01
        addq.b  #1,g_boss_hits_taken(a5)
.skipdmg:
        LDW_LE  tmp_08(a5),d3                   ; HL = tmp_08 (slowo LE)
        add.w   #ROM_BOSS_FLYOUT,d3             ; + SPRTAB_boss_generic_fly_out
        btst    #1,OB_FLAGS(a2)
        beq.s   .spr1
        add.w   #$12,d3                         ; w prawo: druga polowa tablicy
.spr1:  move.w  d3,OB_SPRITE(a2)
        move.b  #$18,g_boss_death_next_explosion_countdown_timer(a5)
        clr.b   g_boss_death_explosions_done_then_countup_timer(a5)
.ret:   rts

.death: clr.l   OB_VX(a2)                       ; Vx = Vy = 0 ((ix+7..12); bajty dopelnienia long tez 0)
        clr.l   OB_VY(a2)
        moveq   #$24,d2                         ; mapa smierci: $24 (w lewo) albo $36 (w prawo)
        btst    #1,OB_FLAGS(a2)
        beq.s   .spr2
        moveq   #$36,d2
.spr2:  LDW_LE  tmp_08(a5),d3
        add.w   d2,d3
        add.w   #ROM_BOSS_FLYOUT,d3
        move.w  d3,OB_SPRITE(a2)
        move.b  g_boss_death_explosions_done_then_countup_timer(a5),d0
        cmp.b   #$0A,d0
        bcc.s   .done10                         ; jp nc,@already_done_10_explosions
        subq.b  #1,g_boss_death_next_explosion_countdown_timer(a5)
        bne     .ret                            ; ret nz
        move.b  #$18,g_boss_death_next_explosion_countdown_timer(a5)
        addq.b  #1,g_boss_death_explosions_done_then_countup_timer(a5)
        bra     spawn_explosion                 ; call spawn_explosion / ret
.done10:
        cmp.b   #$3A,d0
        bcc.s   .nodown                         ; jr nc,@already_done_downwards_movement
        add.l   #$00002000,OB_Y(a2)             ; y (24 bity) += $0020 w jednostkach sub:lo (sub = bity 15-8 long)
.nodown:
        cmp.b   #$5A,d0
        bcc.s   .flyout                         ; jr nc,@time_to_fly_out
        addq.b  #1,g_boss_death_explosions_done_then_countup_timer(a5)
        rts
.flyout:
        bne.s   .flying                         ; K > $5A: muzyka juz przywrocona (flagi z cmp.b #$5A)
        move.b  #$5B,g_boss_death_explosions_done_then_countup_timer(a5)
        move.b  g_level_music(a5),d0            ; rst $18: muzyka poziomu
        MUSICD
        bsr     boss_midtick_irq                ; res 0 iy_00 / wait_until_irq_ticked
.flying:
        move.l  #$00030000,OB_VX(a2)            ; Vx = $000300 (3 px)
        move.l  #$FFFF6000,OB_VY(a2)            ; Vy = $FFFF60
        move.w  #ROM_BOSS_FLYOUT,OB_SPRITE(a2)
        move.w  g_level_scroll_x_pix_lo(a5),d1
        add.w   #$0100,d1                       ; inc d: kamera X + $100
        move.w  OB_X(a2),d0
        cmp.w   d1,d0                           ; and a / sbc hl,de: C = x < kamera X + $100
        bcs     .ret                              ; ret c: boss jeszcze na ekranie
        move.b  #$FF,OB_TYPE(a2)                ; usuniecie bossa
        move.w  #$2000,g_level_limit_x1(a5)     ; granica prawa: koniec mapy
        clr.w   g_level_camera_lock_towards_x(a5)
        bset    #5,iy_00(a5)                    ; kamera znow sie przesuwa
        bset    #0,iy_02(a5)
        bclr    #1,iy_02(a5)
        cmpi.b  #$0B,g_level(a5)
        bne.s   .nolab
        bset    #1,iy_09(a5)                    ; LAB3: load_art z wylaczonymi przerwaniami (galaz b1 = 1)
.nolab: moveq   #ARTK_CAPS,d0                   ; load_art ART_0C_DA28 -> $2000: zwierzeta i kapsula
        bra     art_load_common

; ---------------------------------------------------------------------
; boss_render_jet_engine_flame - plomien za silnikiem bossa (sprite 8 x 16, co 2 ticki)
;   Wejscie : a2 = boss, a5; wolane po ustawieniu Vx
;   Wyjscie : gdy (Vx sub | Vx lo) != 0 i tick parzysty: tmp_00 = x, tmp_02 = y, tmp_04 = przesuniecie x ($FFF8 gdy Vx >= 0,
;             $0028 gdy Vx < 0), tmp_06 = $0010, draw_sprite kafla ((tick & 2) + (4 gdy Vx >= 0, 0 gdy Vx < 0))
;   Niszczy : d0-d4/a0-a1, flagi
;   Oryginal: boss_render_jet_engine_flame 01:79FA-01:7A39
; ---------------------------------------------------------------------
boss_render_jet_engine_flame:
        move.l  OB_VX(a2),d0
        and.l   #$00FFFF00,d0                   ; (ix+7) | (ix+8): sub i lo; hi (ix+9) pomijane
        beq.s   .ret                            ; ret z
        btst    #0,g_global_tick_counter+1(a5)
        bne.s   .ret                            ; bit 0,a / ret nz
        moveq   #0,d3
        move.b  g_global_tick_counter+1(a5),d3
        and.b   #$02,d3                         ; a = tick & 2
        move.w  OB_X(a2),d0
        STW_LE  d0,tmp_00(a5)                   ; tmp_00 = x
        move.w  OB_Y(a2),d0
        STW_LE  d0,tmp_02(a5)                   ; tmp_02 = y
        move.w  #$F8FF,tmp_04(a5)               ; HL = $FFF8 (slowo LE: F8, FF)
        moveq   #4,d4                           ; c = 4
        tst.b   OB_VX(a2)                       ; bit 7,(ix+9): bajt hi Vx (pierwszy bajt long)
        bpl.s   .left                           ; Vx >= 0
        move.w  #$2800,tmp_04(a5)               ; Vx < 0: HL = $0028, c = 0
        moveq   #0,d4
.left:  move.w  #$1000,tmp_06(a5)               ; DE = $0010 (slowo LE: 10, 00)
        move.b  d3,d0
        add.b   d4,d0                           ; a + c
        bra     draw_sprite
.ret:   rts

; ---------------------------------------------------------------------
; spawn_explosion - wybuch ($0A) w pozycji obiektu + losowe przesuniecie 0..31 w x i y
;   Wejscie : a2 = boss / kapsula, a5
;   Wyjscie : brak miejsca w slotach: nic (RNG nie przesuniete). Inaczej nowy slot: typ $0A, x = x_obiektu + (random & $1F),
;             y = y_obiektu + (random & $1F) (subpiksele 0), P17 = P22 = P23 = 0, Vx = Vy = 0 (reszta slotu bez zmian), SFX 1;
;             tmp_00 = losowe x, tmp_02 = losowe y (slowa LE, bajt hi 0). Flagi nieokreslone
;   Niszczy : d0-d1/a0-a1, flagi (random_A: d1-d2 zachowane)
;   Oryginal: spawn_explosion 01:7A3A-01:7AA6
; ---------------------------------------------------------------------
spawn_explosion:
        bsr     spawn_object                    ; a1 = slot, C = 1 brak
        bcs.s   .ret                            ; ret c
        bsr     random_A
        and.b   #$1F,d0
        move.b  d0,tmp_00(a5)                   ; tmp_00 = losowe x (slowo LE: lo = wartosc, hi = 0)
        clr.b   tmp_01(a5)
        bsr     random_A
        and.b   #$1F,d0
        move.b  d0,tmp_02(a5)
        clr.b   tmp_03(a5)
        move.b  #$0A,OB_TYPE(a1)
        moveq   #0,d0
        move.b  tmp_00(a5),d0
        add.w   OB_X(a2),d0
        move.w  d0,OB_X(a1)
        clr.b   OB_X+2(a1)                      ; (ix+1) = (ix+4) = 0: subpiksele
        moveq   #0,d0
        move.b  tmp_02(a5),d0
        add.w   OB_Y(a2),d0
        move.w  d0,OB_Y(a1)
        clr.b   OB_Y+2(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        clr.l   OB_VX(a1)
        clr.l   OB_VY(a1)
        SFX     $01
.ret:   rts

; ---------------------------------------------------------------------
; art_load_common - "load_art" grafiki obiektu wolany z funkcji obiektu (boss, zwierzeta i kapsula, Robotnik)
;   Wejscie : d0.b = rodzaj grafiki ARTK_* (core/boss.i), a5; iy_09 b1 = 1: oryginal laduje z wylaczonymi przerwaniami
;   Wyjscie : rs_art_set (2 boss, 3 zwierzeta/kapsula; Robotnik = 2) i rs_flags b5 (RSF_ARTSET) - renderer podmienia kafle sprite'ow $00-$7F;
;             IRQ (irq_extra) w trakcie ladowania: iy_09 b1 = 0: 6 (PAL) i - gdy to boss - obj_late_irq = 1 (jedno IRQ po powrocie z
;             funkcji obiektu, po wszystkich obiektach, wykonuje obj_run_all); iy_09 b1 = 1: 1 IRQ (zalegle przerwanie po ei);
;             iy_09 b1 = 0 (load_art zawsze konczy sie res 1,(iy+iy_09)); tmp_00..tmp_06 = stan roboczy load_art:
;             tmp_00 = adres grafiki + slowo +4 naglowka, tmp_02 = slowo +6 naglowka ($0400), tmp_04 = adres grafiki, tmp_06 = + 8
;   Niszczy : d0-d3/a0, flagi (irq_extra / random_A: d1-d2 zachowane)
;   Oryginal: load_art 00:0405-00:04F4 (dekompresja grafiki do VRAM $2000; IRQ w trakcie, bo przerwania sa wlaczone) + wywolania
;             w objfunc_12 01:7039, boss_generic_update_8hp 01:791E, 02:807C (JUN3), 02:84C4 (BRI3), 02:9299 (LAB3), 02:A81E (SCR)
; Uwaga: liczby IRQ i stan tmp sa zmierzone na referencjach PAL (m64-boss-ruch krok 273: 8 IRQ = 1 tick + 6 + 1 pozne;
;   m64-boss-smierc krok 887: 7 IRQ; LAB3 z iy_09 b1 = 1: 2 IRQ w kroku). NTSC (7 / 8 IRQ) nie jest odwzorowane.
; ---------------------------------------------------------------------
art_load_common:
        moveq   #0,d1
        move.b  d0,d1
        lsl.w   #2,d1                           ; rodzaj * 4
        move.w  d1,d2
        add.w   d1,d1                           ; rodzaj * 8
        add.w   d2,d1                           ; rodzaj * 12 = rozmiar wpisu art_tab
        lea     art_tab(pc),a0
        adda.w  d1,a0                           ; a0 = wpis rodzaju
        move.b  8(a0),rs_art_set(a5)            ; zestaw grafiki dla renderera
        ori.w   #RSF_ARTSET,rs_flags(a5)
        btst    #1,iy_09(a5)
        bne.s   .di                             ; load_art bez ei: jedno zalegle przerwanie
        tst.b   9(a0)
        beq.s   .nolate                         ; grafika zwierzat: bez pozniejszego IRQ
        move.b  #1,obj_late_irq(a5)             ; boss: jedno IRQ po powrocie z funkcji obiektu
.nolate:
        moveq   #ART_IRQ_PAL-1,d3
.irq:   bsr     irq_extra                       ; IRQ w trakcie dekompresji (zachowuje a0, d3)
        dbf     d3,.irq
        bra.s   .tmp
.di:    bsr     irq_extra
.tmp:   bclr    #1,iy_09(a5)                    ; 00:04F4: res 1,(iy+iy_09)
        move.w  (a0),d0
        STW_LE  d0,tmp_00(a5)
        move.w  2(a0),d0
        STW_LE  d0,tmp_02(a5)
        move.w  4(a0),d0
        STW_LE  d0,tmp_04(a5)
        move.w  6(a0),d0
        STW_LE  d0,tmp_06(a5)
        rts

; art_tab: wpis 12 B: tmp_00, tmp_02, tmp_04, tmp_06 (slowa; adresy SMS po zmapowaniu grafiki w slocie 1), rs_art_set.b, boss.b (1 = tez
; pozne IRQ), 2 B dopelnienia. tmp_00 = adres + slowo +4 naglowka (BOSS $02F1, CAPS $02EC, BOSS3 $030B, ROBO $0306), tmp_02 = $0400.
art_tab:
        dc.w    $6EB1+$02F1,$0400,$6EB1,$6EB1+8         ; ARTK_BOSS  ART_09_AEB1 (bank $0B + $2EB1)
        dc.b    2,1
        dc.w    0
        dc.w    $5A28+$02EC,$0400,$5A28,$5A28+8         ; ARTK_CAPS  ART_0C_DA28 (bank $0F + $1A28)
        dc.b    3,0
        dc.w    0
        dc.w    $6508+$030B,$0400,$6508,$6508+8         ; ARTK_BOSS3 ART_0C_E508 (bank $0C + $2508)
        dc.b    2,1
        dc.w    0
        dc.w    $6F3F+$0306,$0400,$6F3F,$6F3F+8         ; ARTK_ROBO  ART_0C_EF3F (bank $0C + $2F3F)
        dc.b    2,1
        dc.w    0

; ---------------------------------------------------------------------
; boss_midtick_irq - pelne przerwanie ramki w srodku ticku (oryginal: res 0,(iy+iy_00) / call wait_until_irq_ticked)
;   Wejscie : a4, a5
;   Wyjscie : zlecona lata ekranu opublikowana (rs_patch_*, g_screen_tile_replace_x_hi = $FF), zlecone palety zaladowane (iy_00 b3 = 0),
;             wejscie gracza, random_A, dbg_tr_irq + 1 (irq_extra), iy_00 b0 = 1. rs_flags NIE sa kasowane (ten sam tick)
;   Niszczy : d0-d2/a0-a1, flagi
;   Oryginal: irq_start 00:0073 (@fn_update_screen 00:0162 + poll_player_1_inputs + random_A + set 0,(iy+iy_00))
;   Uwaga: g_prev_sprite_count / g_sprite_count (upload tablicy sprite'ow) to pola pochodne harnessu - rdzen ich nie dotyka.
; ---------------------------------------------------------------------
boss_midtick_irq:
        move.b  rs_n_main(a5),d0
        addq.b  #1,d0
        move.b  d0,dbg_mid_n(a5)                ; tylko model hosta: tablica sprite'ow wyslana przy tej liczbie drawables (g_prev_sprite_count)
        btst    #7,g_screen_tile_replace_x_hi(a5)   ; lata wazna, gdy b7 = 0
        bne.s   .nopatch
        bsr     rings_publish_patch
.nopatch:
        btst    #7,iy_07(a5)                    ; update_sonic_3bpp_sprite tylko przy iy_07 b7 (jak irq_run)
        beq.s   .noart
        move.w  g_new_sonic_sprite_ptr(a5),g_old_sonic_sprite_ptr(a5)
.noart: bsr     palette_irq
        move.b  #$FF,g_screen_tile_replace_x_hi(a5)
        bsr     irq_extra
        bset    #0,iy_00(a5)
        rts
