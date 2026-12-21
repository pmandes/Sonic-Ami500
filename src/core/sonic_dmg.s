; =====================================================================
; sonic_dmg.s - obrazenia i smierc Sonica
; WP-R4b (docs/plan-rdzen.md 1.3, 3.4). Oryginal: damage_sonic 00:35FD, kill_sonic 00:3618,
; make_sonic_throw_his_rings 00:3644, make_sonic_stunned_after_hit 00:367E, @sonic_is_dying 01:543C.
;
; Procedury damage_sonic i kill_sonic dzialaja na Sonicu NIEZALEZNIE od a2 (oryginal uzywa adresow bezwzglednych
; sonic_*; wolajacym bywa wrog w IX albo petla czasu), dlatego uzywaja nazw sonic_*(a5), nie a2.
; sonic_dying dziala na a2 = Sonic (jak reszta sonic_objfunc).
;
; KONTRAKT Z WP-R6 (spawn_object 01:7C7B, src/obj/common.s): bsr spawn_object -> C = 0 i a1 = adres wolnego
; rekordu (HL oryginalu; szukanie od slotu 1, typ $FF), C = 1 brak miejsca. Slot NIE jest czyszczony. Zachowuje a2/a4/a5.
; Obiekt rozsypanych pierscieni ($55, obj/objs_a.s, WP-R7a) dostaje: typ $55, P17 = 6, P18 = 0, X i Y Sonica
; (slowa pikseli, sub bez zmian), Vx/Vy: sub 0, lo $FC, hi $FF (Vy = -4 px).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    damage_sonic
        xdef    kill_sonic
        xdef    sonic_dying
        xref    spawn_object            ; obj/common.s (WP-R6)
        xref    snd_event               ; snd.s

        section code,code

; ---------------------------------------------------------------------
; damage_sonic - rana: rozsypanie pierscieni (obiekt $55) albo ogluszenie albo smierc
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM; a2 bez znaczenia (zachowany)
;   Wyjscie : stan wg oryginalu; wraca tez przy braku skutku (nietykalny / ogluszony / niesmiertelny)
;   Niszczy : d0-d3/a0-a1, flagi
;   Oryginal: damage_sonic 00:35FD
;   Algorytm: iy_09 b0, iy_06 b6, iy_08 b0 = brak skutku. Oslona (iy_06 b5) -> ogluszenie bez utraty pierscieni.
;   Brak pierscieni -> kill_sonic. Inaczej pierscienie = 0, spawn obiektu $55 (przy braku miejsca bez obiektu),
;   ogluszenie: Vy = -4 (-2 pod woda), Vx = +-2 wg zwrotu, iy_06: b5 = 0, b6 = 1, wejscie $FF, SFX $11.
; ---------------------------------------------------------------------
damage_sonic:
        btst    #0,iy_09(a5)
        bne.s   .ret
        btst    #6,iy_06(a5)
        bne.s   .ret
        btst    #0,iy_08(a5)
        bne.s   .ret
        btst    #5,iy_06(a5)
        bne.s   dm_stunned                      ; jr nz,make_sonic_stunned_after_hit
        tst.b   g_rings_BCD(a5)
        bne.s   dm_throw                        ; jr nz,make_sonic_throw_his_rings
        bra.s   kill_sonic                      ; spadanie do kill_sonic (00:3618)
.ret:   rts

; ---------------------------------------------------------------------
; kill_sonic - smierc Sonica: flagi, Vy = -6, licznik restartu $60, muzyka $0A
;   Wejscie : a5 (a2 bez znaczenia); wolane tez z tick_game_time i sonic_objfunc (spadek pod poziom)
;   Wyjscie : iy_05 b0 = 1, flagi Sonica b7 = 1, Vy = $FFFA.0, g_level_restart_countdown_timer = $60,
;             iy_06 b5/b6 = 0, iy_08 b0 = 0, zdarzenie MUSIC $0A. Zycie ubywa pozniej (sonic_dying)
;   Niszczy : tylko flagi (rejestry zachowane; MUSIC zachowuje d0)
;   Oryginal: kill_sonic 00:3618
; ---------------------------------------------------------------------
kill_sonic:
        bset    #0,iy_05(a5)
        bset    #7,sonic_flags_ix_24(a5)
        move.l  #$FFFA0000,sonic_vel_y(a5)      ; sub = 0, hl = $FFFA (lo $FA, hi $FF)
        move.b  #$60,g_level_restart_countdown_timer(a5)
        bclr    #6,iy_06(a5)
        bclr    #5,iy_06(a5)
        bclr    #0,iy_08(a5)
        MUSIC   $0A
        rts

; --- make_sonic_throw_his_rings 00:3644 ---
dm_throw:
        clr.b   g_rings_BCD(a5)
        bsr     spawn_object                    ; C = 1 brak miejsca; a1 = rekord (HL)
        bcs.s   dm_stunned
        move.b  #$55,OB_TYPE(a1)                ; rozsypane pierscienie
        move.b  #$06,OB_P17(a1)
        clr.b   OB_P18(a1)
        move.w  sonic_x(a5),OB_X(a1)            ; (ix+2),(ix+3) = piksele X Sonica (sub bez zmian)
        move.w  sonic_y(a5),OB_Y(a1)
        move.w  #$FFFC,OB_VY(a1)                ; (ix+11) = $FC, (ix+12) = $FF
        clr.b   OB_VY+2(a1)                     ; (ix+10) = 0

; --- make_sonic_stunned_after_hit 00:367E ---
dm_stunned:
        move.l  #$FFFC0000,d0                   ; de = $FFFC
        btst    #4,sonic_flags_ix_24(a5)        ; pod woda: $FFFE
        beq.s   .vy
        move.l  #$FFFE0000,d0
.vy:    move.l  d0,sonic_vel_y(a5)
        btst    #1,sonic_flags_ix_24(a5)        ; zwrot w lewo?
        beq.s   .right
        or.b    #$12,sonic_flags_ix_24(a5)      ; or $12 (b4 tez - wiernie)
        move.l  #$00020000,d0                   ; Vx = +2 (odbicie od lewej)
        bra.s   .vx
.right: bclr    #1,sonic_flags_ix_24(a5)
        move.l  #$FFFE0000,d0                   ; Vx = -2
.vx:    move.l  d0,sonic_vel_x(a5)
        bclr    #5,iy_06(a5)
        bset    #6,iy_06(a5)
        move.b  #$FF,g_inputs_player_1(a5)
        SFX     $11
        rts

; ---------------------------------------------------------------------
; sonic_dying - Sonic umiera (iy_05 b0): zamiast reszty fizyki
;   Wejscie : a2 = Sonic, a5; wolane z poczatku sonic_objfunc (potem sonic_objfunc robi bra so_continue)
;   Wyjscie : OB_FLAGS b5 (flagi Sonica) = 1; gdy licznik restartu != $60: spadek pod ekran -> zycie - 1 (raz, iy_06 b2),
;             inaczej grawitacja Vy += $30 (bez zmiany, gdy Vy lo:sub > $0600), pod woda Vy = $0080; Vx = 0;
;             anim $0B ($15 przy iy_08 b3 = tonienie)
;   Niszczy : d0-d1, flagi
;   Oryginal: @sonic_is_dying 01:543C-01:54B9 (bez ostatniego jp @continue_past_basic_movement_physics)
;   Uwagi   : sbc hl,de po add hl,de (01:544D): przeniesienie z add jest 0 (scroll_y + $C0 < $10000);
;             galaz "a >= 8" (01:548F) nieosiagalna: wchodzi sie tu tylko z lo:sub <= $0600 (lo <= 6) albo lo >= $80.
; ---------------------------------------------------------------------
sonic_dying:
        bset    #5,OB_FLAGS(a2)
        cmp.b   #$60,g_level_restart_countdown_timer(a5)
        beq.s   .anim                           ; @skip_sonic_vel_change_on_death
        move.w  g_level_scroll_y(a5),d0
        add.w   #$00C0,d0                       ; hl = scroll_y + $C0
        move.w  OB_Y(a2),d1                     ; de = sonic_y
        cmp.w   d1,d0                           ; sbc hl,de: C gdy hl < de
        bcc.s   .nolose                         ; nc -> @dont_deduct_lives
        btst    #2,iy_06(a5)
        bne.s   .nolose
        move.b  #$01,g_sonic_died_at_least_once(a5)
        subq.b  #1,g_lives(a5)                  ; dec (hl)
        bset    #2,iy_06(a5)
        bra.s   .anim
.nolose:
        btst    #3,iy_08(a5)                    ; tonienie
        beq.s   .fall
        move.l  #$00008000,OB_VY(a2)            ; sub = $80, lo = 0, hi = 0
        bra.s   .clrx
.fall:  move.l  OB_VY(a2),d0
        lsr.l   #8,d0                           ; d0.w = de = lo:sub
        tst.w   d0                              ; bit 7,d: leci w gore -> grawitacja bez limitu
        bmi.s   .grav
        cmp.w   #$0600,d0                       ; sbc hl,de ($0600 - Vy): C gdy Vy > $0600 -> bez zmian
        bhi.s   .clrx
.grav:  add.l   #$00003000,OB_VY(a2)            ; + $0030 (24-bit, hi + C)
.clrx:  clr.l   OB_VX(a2)                       ; Vx = 0
.anim:  move.b  #$0B,OB_P20(a2)                 ; animacja smierci
        btst    #3,iy_08(a5)
        beq.s   .r
        move.b  #$15,OB_P20(a2)                 ; animacja tonienia
.r:     rts
