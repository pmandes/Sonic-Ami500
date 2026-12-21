; =====================================================================
; objs_end.s - strefa zakonczenia gry: poziom koncowy $12 - kontroler konca $53, szmaragd dobrego konca $54 oraz dwie
;              procedury Sonica uruchamiane przez flagi poziomu koncowego (odliczanie muzyki szmaragdu, dobre zakonczenie) - E8
;
; Przeklad z dezasemblacji s1smsdisasm-gm (wersja ORYGINALNA; tylko odnosniki do etykiet i adresow): objfunc_53_end_controller_start
; 02:BDF9, objfunc_54_end_controller_good_ending_chaos_emeralds 02:BF4C, @fn_handle_chaos_emerald_music_countdown_timer 01:5285,
; @fn_handle_good_ending_sequence 01:529C.
;
; KONTRAKT funkcji obiektu (R6): a2 = IX (rekord), a5 = baza stanu, a4 = baza obrazu ROM; konczy sie rts; ruch i rysowanie
; robi dyspozytor (dispatch.s). Funkcje niszcza d0-d7/a0-a1/a3, a2/a4/a5 zachowane. Pola prywatne SMS +17..+23 = OB_P17..OB_P23
; (nieparzyste adresy natywne). Pozycje i predkosci 24-bit = long wyrownany do lewej (hi:lo:sub:0): Vx = 1 px = $00010000.
;
; PRZEBIEG POZIOMU $12 (docs/pelna-gra.md 2.11):
;   $53 przy starcie ukrywa Sonica (slot 0 = $FF, sonic_y = 0), Robotnik w Eggmobilu leci w prawo 1 px/tick, po 255 parzystych tickach
;   (510 ticki) Sonic pojawia sie nad nim i spada w kuli; trafienie odwraca Vy Sonica, Robotnik opada i wybucha 10 razy co $18 ticki.
;   Potem: szmaragdy >= 6 -> iy_08 b7 (dobre zakonczenie: Sonic idzie w lewo do x < $1B60, staje, tworzy $54, animacje $18/$17/$19;
;   $54 po $50 tickach leci w gore i przy y + $20 < kamera_y ustawia licznik tabliczki = 1 i iy_0D b2), inaczej licznik tabliczki = $20
;   i iy_0D b2. Dalej flow.s (flow_level_end): teleport do g_level + 1 = $13 -> ending_enter (ending.s).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "core/romadr.i"
        include "core/boss.i"

        xdef    obj_53_end_controller_start
        xdef    obj_54_end_controller_good_ending_chaos_emeralds
        xdef    sonic_emerald_countdown
        xdef    sonic_good_ending
        xref    boss_render_jet_engine_flame            ; boss.s
        xref    boss_midtick_irq                        ; boss.s
        xref    spawn_explosion                         ; boss.s
        xref    palette_signal                          ; palette.s
        xref    check_collision_with_sonic              ; common.s
        xref    spawn_object                            ; common.s
        xref    draw_sprite_string_front                ; dispatch.s
        xref    snd_event                               ; snd.s
        xref    so_continue                             ; sonic.s: @continue_past_basic_movement_physics 01:4C39

; Mapy sprite'ow konca (bank 2, adresy SMS; same liczby, bez tresci danych)
ROM_END_FLY             equ $BF21       ; SPRTAB_end_controller_start_flying 02:BF21
ROM_END_BOOM            equ $BF33       ; SPRTAB_end_controller_start_exploding 02:BF33
ROM_END_EMERALD         equ $BFF1       ; SPRTAB_end_chaos_emerald 02:BFF1 (kafle $5C $5E)

        section code,code

; ---------------------------------------------------------------------
; obj_53_end_controller_start - typ $53: Robotnik w Eggmobilu i sterowanie wejsciem poziomu koncowego $12
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : g_inputs_player_1 = $FF (co tick), rozmiar $20 x $1C, bez kolizji z mapa (flagi b5), Vx = 1 px, Vy = 0 (po trafieniu $40 sub).
;             Pierwszy tick (flagi b1 = 0): paleta sprite'ow PAL2_boss, slot Sonika = $FF, sonic_y = 0, P18 = $FF, iy_07 b6, flagi b1.
;             Parzyste ticki, P18 != 0: P18 - 1; przy 0: Sonic (x + $3C, y - $40), slot 0 = 0, iy_08 b6 (wteleportowanie), SFX $06.
;             iy_07 b6: kamera X + 1, gdy kamera + $40 < x. Zanim trafiony (flagi b0): kolizja $1008 -> Vy Sonica = -Vy, iy_07 b6 = 0,
;             flagi b0, P17 = 1, SFX $01. Plomien silnika. Po trafieniu: Vy = $40 sub, mapa wybuchu, co P17 ticki (potem $18) wybuch
;             (spawn_explosion), P19 + 1; od 10. wybuchu: szmaragdy >= 6 -> iy_08 b7, inaczej (licznik tabliczki = 0) licznik = $20 i iy_0D b2.
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_53_end_controller_start 02:BDF9-02:BF20 (mapy 02:BF21 i 02:BF33)
; Konwersje: 24-bitowe (ix+10..12) = long Vy: sub $40 = $00004000. Sonic x/y: slowa pikseli (podpiksel zostaje). Flagi Z80: "ret nz" po
;   dec (ix+17) = bne po subq; cp $0A / ret c = bcs; sbc hl,bc / jr nc = cmp.w (C = hl < bc).
; ---------------------------------------------------------------------
obj_53_end_controller_start:
        bset    #5,OB_FLAGS(a2)                 ; set 5,(ix+24): bez kolizji z mapa
        move.b  #$FF,g_inputs_player_1(a5)      ; wejscie gracza stale $FF
        btst    #1,OB_FLAGS(a2)
        bne.s   .init                           ; @already_initialised
        moveq   #2,d0                           ; signal_load_palettes: A = 2 (paleta sprite'ow)
        move.w  #ROM_PAL2_BOSS,d1
        FCALL   palette_signal
        move.b  #$FF,object_list+OB_TYPE(a5)    ; slot Sonika = $FF: Sonic nie istnieje
        clr.w   sonic_y(a5)                     ; sonic_y = 0 (slowo pikseli)
        move.b  #$FF,OB_P18(a2)                 ; licznik wejscia Sonica
        bset    #6,iy_07(a5)                    ; kamera podaza za Robotnikiem
        bset    #1,OB_FLAGS(a2)
.init:  btst    #0,g_global_tick_counter_lo(a5) ; rrca / jr c: nieparzyste ticki bez wejscia Sonica
        bne.s   .nospawn
        tst.b   OB_P18(a2)
        beq.s   .nospawn
        subq.b  #1,OB_P18(a2)
        bne.s   .nospawn
        move.w  OB_X(a2),d0                     ; Sonic w (x + $3C, y - $40)
        add.w   #$3C,d0
        move.w  d0,sonic_x(a5)
        move.w  OB_Y(a2),d0
        sub.w   #$40,d0                         ; + $FFC0
        move.w  d0,sonic_y(a5)
        clr.b   object_list+OB_TYPE(a5)         ; slot 0 = 0 (Sonic istnieje)
        bset    #6,iy_08(a5)                    ; wteleportowanie (@handle_ending_animation_teleport_in)
        SFX     $06
.nospawn:
        move.b  #$20,OB_W(a2)
        move.b  #$1C,OB_H(a2)
        move.l  #$00010000,OB_VX(a2)            ; Vx = 1 px (ix+7..9 = 0, 1, 0)
        clr.l   OB_VY(a2)                       ; Vy = 0 (ix+10..12)
        btst    #6,iy_07(a5)
        beq.s   .noscroll
        move.w  g_level_scroll_x_pix_lo(a5),d1  ; de = kamera X
        move.w  d1,d0
        add.w   #$40,d0                         ; hl = kamera + $40
        cmp.w   OB_X(a2),d0                     ; hl - x: C = kamera + $40 < x
        bcc.s   .noscroll                       ; jr nc
        addq.w  #1,d1                           ; inc de
        move.w  d1,g_level_scroll_x_pix_lo(a5)
.noscroll:
        move.w  #ROM_END_FLY,OB_SPRITE(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .nohit                          ; Robotnik juz trafiony
        move.b  #$08,tmp_06(a5)                 ; tmp_06 = $1008
        move.b  #$10,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit                          ; C = 1 brak kolizji
        move.l  sonic_vel_y(a5),d0              ; Vy Sonica = -Vy (24 bity: cpl, +1, adc)
        neg.l   d0
        move.l  d0,sonic_vel_y(a5)
        bclr    #6,iy_07(a5)                    ; kamera przestaje podazac
        bset    #0,OB_FLAGS(a2)                 ; trafiony
        move.b  #$01,OB_P17(a2)
        SFX     $01
.nohit: jsr     boss_render_jet_engine_flame
        btst    #0,OB_FLAGS(a2)
        beq.s   .ret                            ; ret z: jeszcze nie trafiony
        move.l  #$00004000,OB_VY(a2)            ; opada: Vy = $40 sub
        move.w  #ROM_END_BOOM,OB_SPRITE(a2)
        subq.b  #1,OB_P17(a2)
        bne.s   .ret                            ; ret nz
        jsr     spawn_explosion      ; jsr: modul na koncu obrazu, bsr.w poza zasiegiem
        move.b  #$18,OB_P17(a2)                 ; kolejny wybuch za $18 ticki
        addq.b  #1,OB_P19(a2)
        cmp.b   #$0A,OB_P19(a2)
        bcs.s   .ret                            ; ret c: mniej niz 10 wybuchow
        cmp.b   #$06,g_chaos_emeralds_collected(a5)
        bcs.s   .bad                            ; < 6 szmaragdow: zle zakonczenie
        bset    #7,iy_08(a5)                    ; dobre zakonczenie (@fn_handle_good_ending_sequence)
        rts
.bad:   tst.b   g_signpost_tickdown_counter(a5)
        bne.s   .ret                            ; licznik juz biegnie
        move.b  #$20,g_signpost_tickdown_counter(a5)    ; 64 ticki (licznik schodzi co drugi tick) do teleportu
        bset    #2,iy_0D(a5)                    ; teleport do nastepnego poziomu ($13: zakonczenie)
.ret:   rts

; ---------------------------------------------------------------------
; obj_54_end_controller_good_ending_chaos_emeralds - typ $54: szmaragd dobrego zakonczenia (wynurza sie spod Sonica i odlatuje w gore)
;   Wejscie : a2 = rekord obiektu, a5, a4
;   Wyjscie : flagi b5 (bez kolizji z mapa), ikona szmaragdu (rs_flags b6, rs_icon_id = 5, rs_icon_slice = tick & 15; wycinek ladowany co tick,
;             jak w monitorach). Zanim "gotowy" (flagi b0): sprite 0, Vx = 0, P17 + 1; po $50 tickach flagi b0 i P17 = $64.
;             Potem P17 maleje do 0 (stoi), od 0 Vy = $FFFF8000 (-0,5 px). Nieparzyste ticki: mapa SPRTAB_end_chaos_emerald ($5C $5E)
;             rysowana w "przednich" wpisach od poczatku tablicy (rs_front, wpis 0). Gdy y + $20 < kamera Y: licznik tabliczki = 1
;             i iy_0D b2 (teleport do $13).
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_54_end_controller_good_ending_chaos_emeralds 02:BF4C-02:BFF0 (mapa 02:BFF1)
; ---------------------------------------------------------------------
obj_54_end_controller_good_ending_chaos_emeralds:
        bset    #5,OB_FLAGS(a2)
        ori.w   #RSF_ICON,rs_flags(a5)          ; write_partial_monitor_art z $5400 (ikona 5 = szmaragd)
        move.b  #5,rs_icon_id(a5)
        move.b  g_global_tick_counter_lo(a5),d0
        and.b   #$0F,d0
        move.b  d0,rs_icon_slice(a5)
        btst    #0,OB_FLAGS(a2)
        bne.s   .ready                          ; @already_initialised
        clr.w   OB_SPRITE(a2)                   ; (ix+15,16) = 0
        clr.l   OB_VX(a2)                       ; (ix+7..9) = 0: Vx = 0 (bajt 3 longa nieuzywany)
        addq.b  #1,OB_P17(a2)
        cmp.b   #$50,OB_P17(a2)
        bcs.s   .ret                            ; ret c
        bset    #0,OB_FLAGS(a2)
        move.b  #$64,OB_P17(a2)                 ; stoi jeszcze $64 ticki
.ret:   rts
.ready: move.b  OB_P17(a2),d0
        beq.s   .flyup
        subq.b  #1,OB_P17(a2)
        bra.s   .draw
.flyup: move.l  #$FFFF8000,OB_VY(a2)            ; (ix+10..12) = $80, $FF, $FF: -0,5 px/tick
.draw:  btst    #0,g_global_tick_counter_lo(a5) ; rrca / jr nc: parzyste ticki bez rysunku
        beq.s   .nodraw
        move.w  OB_Y(a2),d2
        sub.w   g_level_scroll_y_pix_lo(a5),d2  ; de = y ekranowe
        move.w  OB_X(a2),d3
        sub.w   g_level_scroll_x_pix_lo(a5),d3  ; hl = x ekranowe
        move.w  #ROM_END_EMERALD,d1             ; bc = mapa
        move.b  #1,dl_front_ent(a5)             ; wpis 0 tablicy SMS + 1 (tylko model sprite'ow hosta; oryginal zeruje wskaznik tablicy)
        bsr     draw_sprite_string_front
.nodraw:
        move.w  OB_Y(a2),d0
        add.w   #$20,d0                         ; hl = y + $20
        cmp.w   g_level_scroll_y_pix_lo(a5),d0  ; hl - kamera Y: C = y + $20 < kamera Y
        bcc.s   .ret2                           ; ret nc
        move.b  #$01,g_signpost_tickdown_counter(a5)
        bset    #2,iy_0D(a5)
.ret2:  rts

; ---------------------------------------------------------------------
; sonic_emerald_countdown - @fn_handle_chaos_emerald_music_countdown_timer: koniec fanfary szmaragdu (licznik $FE ticki)
;   Wolana z: sonic.s (.p8, gdy g_chaos_emerald_music_countdown_timer != 0)
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : licznik - 1; przy 0: muzyka poziomu (g_level_music) wraca (rst $18) i pelne IRQ w srodku ticku (boss_midtick_irq:
;             lata, palety, wejscie, random_A, dbg_tr_irq); iy_00 b0 = 1
;   Niszczy : d0-d2/a0-a1, flagi
;   Oryginal: 01:5285-01:529B (res 0,(iy+iy_00) / wait_until_irq_ticked 00:031C = jedno IRQ w srodku ticku)
; ---------------------------------------------------------------------
sonic_emerald_countdown:
        move.b  g_chaos_emerald_music_countdown_timer(a5),d0
        subq.b  #1,d0                           ; dec a
        move.b  d0,g_chaos_emerald_music_countdown_timer(a5)
        bne.s   .r                              ; ret nz
        move.b  g_level_music(a5),d0
        MUSICD                                  ; rst $18: muzyka poziomu
        jmp     boss_midtick_irq                ; res 0 / wait_until_irq_ticked (rts z boss_midtick_irq)
.r:     rts

; ---------------------------------------------------------------------
; sonic_good_ending - @fn_handle_good_ending_sequence: Sonic po zniszczeniu Robotnika przy >= 6 szmaragdach (iy_08 b7)
;   Wolana z: sonic.s (.p9: bsr przy iy_08 b7; Sonic = a2)
;   Wejscie : a2 = Sonic, a5, a4
;   Wyjscie : powrot ZWYKLY (rts): Sonic jeszcze idzie / zwalnia - dalej normalna fizyka (wejscie $FB = w lewo albo $FF, x >= $1B60 albo Vx != 0).
;             Powrot POMIJAJACY reszte fizyki ("pop hl" oryginalu: usuniecie adresu powrotu i jp so_continue): Sonic stoi (x < $1B60, Vx = 0):
;             flagi Sonica b1 (twarza w lewo), animacja $18; pierwszy raz (iy_0D b0 = 0): licznik animacji = $50, nowy obiekt $54
;             w (x + 2, y + $0E) (brak wolnego slotu -> tylko pominiecie fizyki), iy_0D b0; potem po $50 tickach iy_0D b1, licznik = $8C
;             i animacja $17; po $8C tickach animacja $19 (klatki $19-$1B)
;   Niszczy : d0-d7/a0-a1/a3 (a2 zachowane), flagi
;   Oryginal: 01:529C-01:532D (@continue_past_basic_movement_physics 01:4C39 = so_continue w sonic.s)
; Konwersja: "pop hl" = addq.l #4,sp (adres powrotu bsr z sonic.s .p9), potem bra so_continue zamiast jp.
; ---------------------------------------------------------------------
sonic_good_ending:
        move.b  #$FB,g_inputs_player_1(a5)      ; w lewo
        cmp.w   #$1B60,sonic_x(a5)              ; sonic_x - $1B60
        bcc     .ret                            ; ret nc: Sonic jeszcze nie doszedl
        move.b  #$FF,g_inputs_player_1(a5)      ; wejscie neutralne
        move.b  OB_VX+1(a2),d0                  ; hl = (sonic_vel_x_sub) = lo:sub (bajty +1, +2 longa hi.lo.sub.0)
        or.b    OB_VX+2(a2),d0
        bne     .ret                            ; ret nz: Sonic jeszcze sie slizga
        addq.l  #4,sp                           ; pop hl: reszta fizyki pominieta
        bset    #1,OB_FLAGS(a2)                 ; res 1 / set 1: twarza w lewo
        move.b  #$18,OB_P20(a2)                 ; animacja stania (ix+20)
        btst    #0,iy_0D(a5)
        bne.s   .spawned
        move.b  #$50,g_good_ending_emerald_anim_countdown_timer(a5)
        bsr     spawn_object                    ; C = 1 brak slotu, inaczej a1 = slot
        bcs     so_continue
        move.b  #$54,OB_TYPE(a1)
        clr.b   OB_P17(a1)
        clr.b   OB_FLAGS(a1)
        clr.b   OB_X+2(a1)                      ; (ix+1) = podpiksel x
        move.w  sonic_x(a5),d0
        addq.w  #2,d0
        move.w  d0,OB_X(a1)
        clr.b   OB_Y+2(a1)                      ; (ix+4) = podpiksel y
        move.w  sonic_y(a5),d0
        add.w   #$0E,d0
        move.w  d0,OB_Y(a1)
        bset    #0,iy_0D(a5)
        bra     so_continue
.spawned:
        btst    #1,iy_0D(a5)
        bne.s   .anim0                          ; @good_ending_emerald_anim_0_already_done
        subq.b  #1,g_good_ending_emerald_anim_countdown_timer(a5)
        bne     so_continue                     ; jp nz
        bset    #1,iy_0D(a5)
        move.b  #$8C,g_good_ending_emerald_anim_countdown_timer(a5)
.anim0: move.b  #$17,OB_P20(a2)
        tst.b   g_good_ending_emerald_anim_countdown_timer(a5)
        beq.s   .anim1                          ; @good_ending_emerald_anim_1_already_done
        subq.b  #1,g_good_ending_emerald_anim_countdown_timer(a5)
        bra     so_continue
.anim1: move.b  #$19,OB_P20(a2)
        bra     so_continue
.ret:   rts
