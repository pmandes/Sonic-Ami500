; =====================================================================
; sonic.s - funkcja Sonica: fizyka, bieg, hamowanie, toczenie, skok, limity, patrzenie, animacje, nuda
; WP-R4a (docs/plan-rdzen.md 1.3, 3, 7). Oryginal: objfunc_00_sonic 01:48C8 az do powrotu do
; return_from_objfunc 00:32E2 (dane 01:4DCB fizyka, 01:591D-01:5B08 mapy i animacje).
;
; KONWENCJA (wewnetrzna, plan 3.1): a2 = IX = rekord Sonica (slot 0 object_list), a5 = IY = baza stanu,
; a4 = baza obrazu ROM SMS (adres SMS + a4). Procedura niszczy d0-d7/a0-a1/a3 i flagi, a2/a4/a5 zachowuje.
; Mapowanie rejestrow Z80 w czesci fizycznej (predkosci i przyspieszenia 24-bit jako LONG natywny):
;     d3.l = predkosc  B:H:L:0   (B = bajt hi, HL = bajty lo:sub; = OB_VX/OB_VY)    np. HL = (d3 >> 8) & $FFFF
;     d2.l = przyspieszenie C:D:E:0  (C = bajt hi, DE = lo:sub)
;     d4.b = C przy animacji, d5/d6 = D i BC w czesci grafiki
; Dodanie 24-bit (add hl,de / adc a,c) = jeden add.l d2,d3 (wynik, przeniesienie i znak jak w Z80: N = znak A).
; "ld hl,(sonic_vel_x_sub)" = slowo lo:sub; "ld (sonic_vel_x),hl" = move.w #wartosc,OB_VX(a2) (hi:lo).
;
; DOKLADNOSC: kod odtwarza kolejnosc i warunki oryginalu (w tym galezie nieosiagalne i SEMIVESTIGIAL).
; Odstepstwa (poza GHZ1, opisane przy procedurach): woda/tonienie, teleport, koniec gry, etap specjalny (zderzak,
; muzyka szmaragdu) - zaslepki TODO z id 130-139, struktura warunkow zachowana.
;
; KONTRAKT DLA WP-R4b (procedury wolane z tego pliku; wszystkie przez bsr, a2 = Sonic, a4/a5 jak wyzej, wolno niszczyc
; d0-d7/a0-a1/a3 i flagi, a2/a4/a5 zachowac; rts; wynik tylko w stanie):
;   sonic_specials   d0.b = kod bloku 1..$1B (kod 0 obsluguje sonic_objfunc sam: "bit 7,iy_06 -> ret; res 4,flags");
;                    wolane z 01:4A27; blok = srodek Sonica (x+12, y+16). Kody >= $1C nie wolane. Koniec rampy (kod 2):
;                    warunek ramienia "rrca / jr c / and $02" = BIT 2 flag (w powietrzu), nie bit 1.
;   sonic_ring_tile  a0 = wskaznik NATYWNY na bajt ukladu (obj_tile_ptr dla bc=$0C, de=$08), d0.b = numer bloku and $7F
;                    ($79..$7F); wolane z 01:4C36; odpowiednik 01:4DEF (odczyt/zapis (a0), add_A_rings, lata, iskra).
;                    a0 moze wskazywac POZA uklad (wiersze 252-255 = kopia ROM, 16-251 = oob_block w kodzie): procedura
;                    zapisuje przez a0 tylko gdy a0 >= layout_ptr (w oryginale zapis do ROM przepada, pierscien i tak liczony).
;   kill_sonic       bez argumentow; wolane z 01:4A3A gdy Sonic opadl pod limit_y1+$C0 (y+$24 > limit_y1+$C0, bez znaku).
;   sonic_dying      bez argumentow; wolane gdy iy_05 b0 (umiera): cala sciezka 01:543C-01:54B9 AZ DO (bez) skoku
;                    "jp continue_past_basic_movement_physics" (ten skok robi sonic_objfunc po rts).
;   sonic_invincible_tick  wolane z 01:4902 gdy iy_08 b0: co 4. tick (tick and 3 = 0) dec licznika; 0 -> res iy_08 b0, muzyka poziomu.
;   sonic_shoes_tick wolane z 01:49D6 (iy_07 flaga fizyki butow, co 4. tick): dec (ix+21).
;   sonic_sparkle_invinc  wolane z 01:4D10 gdy iy_08 b0 (iskra niesmiertelnosci 01:4E8D, zapisuje tmp_00..tmp_07 i rs_sonic).
;   sonic_sparkle_ring    wolane z 01:4D1E gdy g_ring_sparkle_sprite_countdown_timer != 0 (iskra pierscienia 01:4E51;
;                    sama zmniejsza licznik, zapisuje tmp_00..tmp_07 i rs_sonic).
; Procedury z WP-R3: obj_tile_ptr (a2 = obiekt, d1.w = BC = przesuniecie X, d2.w = DE = przesuniecie Y -> a0 = adres bajtu
;   ukladu w pamieci natywnej; niszczy d0, d3, a0; d1/d2 zachowane), 00:36F9.
; so_enforce_dir (01:568F): wejscie |= $0F, Vy = 4, bez toczenia/powietrza; xdef - wolane tez przez bloki 0D-10 (01:568A).
; Dane: tablica kodow blokow specjalnych strefy = dane poziomu LV_SPECIALS (nat_specials_ptr, 256 B, indeks = blok).
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"        ; RSF_SONIC
        include "gen/state.i"
        include "gen/coredata.i"        ; TABS_SPECIALS (offset w core_tabs.bin)

        xdef    sonic_objfunc
        xdef    so_continue             ; 01:4C39 @continue_past_basic_movement_physics; wolane z sonic_good_ending (objs_end.s, E8: "pop hl" + jp)
        xdef    so_enforce_dir          ; 01:568F; wspolne z blokami specjalnymi 0D-10 (sonic_spec.s, wejscie 01:568A)
        xref    sonic_dying             ; sonic_dmg.s (WP-R4b)
        xref    sonic_invincible_tick   ; sonic_spec.s (WP-R4b)
        xref    sonic_shoes_tick
        xref    sonic_sparkle_invinc
        xref    sonic_sparkle_ring
        xref    obj_tile_ptr            ; motion.s (WP-R3)
        xref    snd_event               ; snd.s
        xref    kill_sonic              ; sonic_dmg.s (WP-R4b)
        xref    sonic_specials          ; sonic_spec.s (WP-R4b)
        xref    water_air_timer         ; water.s (E5)
        xref    water_underwater_state
        xref    water_bubble
        xref    sonic_emerald_countdown ; objs_end.s (E8)
        xref    sonic_good_ending
        xref    sonic_bumper_throb      ; objs_ss.s (E2)
        xref    sonic_do_teleport       ; objs_sbz.s (E6)
        xref    sonic_ring_tile         ; sonic_spec.s (WP-R4b)

; --- adresy danych Sonica w obrazie ROM (adres SMS; a4 + adres) ---
ROM_PHYS_MAIN   equ     $4DCB           ; fizyka zwykla, 9 B (parametry 01:4DCB)
ROM_PHYS_SS     equ     $4DD4           ; fizyka etapu specjalnego w powietrzu
ROM_PHYS_WATER  equ     $4DDD           ; fizyka pod woda
ROM_PHYS_SHOES  equ     $4DE6           ; fizyka butow
ROM_MAP_NORMAL  equ     $591D           ; SPRITEMAP_sonic_normal
ROM_MAP_HFLIP   equ     $592B           ; SPRITEMAP_sonic_hflip (VESTIGIAL: odwrocony poziom)
ROM_MAP_UPR     equ     $5939           ; SPRITEMAP_sonic_upspring_right
ROM_MAP_UPL     equ     $594B           ; SPRITEMAP_sonic_upspring_left
ROM_ANIM_PTRS   equ     $5965           ; LUT_sonic_anim_ptrs (26 slow LE)

; --- limity fizyki (stale w kodzie oryginalu, nie w tablicy 4DCB) ---
CAP_NORMAL      equ     $0300           ; g_sonic_x_speed_cap_subpx: zwykla
CAP_WATER       equ     $0100           ;   pod woda
CAP_SS          equ     $0C00           ;   etap specjalny w powietrzu
CAP_SHOES       equ     $0600           ;   buty
JUMPV_NORMAL    equ     $FC80           ; g_sonic_y_jump_velocity (lo:sub, hi = $FF)
JUMPV_WATER     equ     $FD80
GRAV_NORMAL     equ     $0038           ; g_sonic_y_gravity_acceleration
GRAV_WATER      equ     $0010

        section code,code

; ---------------------------------------------------------------------
; sonic_objfunc - cala funkcja Sonica (jeden tick), przed ruchem obiektu (obj_motion)
;   Wejscie : a2 = rekord Sonica (object_list), a5 = baza stanu, a4 = baza obrazu ROM
;   Wyjscie : stan zmieniony wg oryginalu; wynik w pamieci (rts = "ret" do return_from_objfunc)
;   Niszczy : d0-d7, a0-a1, flagi
;   Oryginal: objfunc_00_sonic 01:48C8 (reszta kodu 01:48C8-01:4DCA oraz @fn_* z 01:4E48-01:5280)
;   Algorytm: prolog (flagi, liczniki, stan "umiera"); wybor fizyki i kopia 9 B do tmp_00-08; toczenie z klawisza dol;
;   blok specjalny pod srodkiem Sonica; spadek pod poziom (kill); nuda i patrzenie w gore; w zaleznosci od toczenia:
;   bieg/hamowanie/wybieg (X) albo toczenie; Y: skok, grawitacja; pierscien; animacja (wskaznik, klatka, mapa,
;   g_new_sonic_sprite_ptr, rs_sonic_art); twarde limity predkosci; przyciecie do granic poziomu.
; ---------------------------------------------------------------------
sonic_objfunc:
        bclr    #1,iy_08(a5)                    ; res 1,(iy+8): zapomnij "byl na ziemi"
        btst    #7,OB_FLAGS(a2)
        beq.s   .p1
        bset    #1,iy_08(a5)                    ; @fn_set_was_on_ground_bit 01:4E88 (na ziemi -> zapamietaj)
.p1:    bset    #7,iy_07(a5)
        btst    #0,iy_05(a5)                    ; Sonic umiera?
        beq.s   .p2
        bsr     sonic_dying                     ; @sonic_is_dying 01:543C (R4b)
        bra     so_continue                     ; jp @continue_past_basic_movement_physics
.p2:    tst.b   OB_P22(a2)                      ; licznik odglosu hamowania (ix+22)
        beq.s   .p3
        subq.b  #1,OB_P22(a2)                   ; @fn_handle_brake_sound_cooldown_timer 01:4FF0
.p3:    bclr    #5,OB_FLAGS(a2)                 ; res 5,(ix+24): kolizja z mapa wlaczona
        btst    #6,iy_06(a5)                    ; ogluszenie po ranie?
        beq.s   .p4
        move.b  #$FF,g_inputs_player_1(a5)      ; @fn_handle_damage_stun_and_input_suppression 01:510A
        andi.b  #$FA,OB_FLAGS(a2)               ; zeruje toczenie (b0) i powietrze (b2)
.p4:    tst.b   g_directional_input_suppression_timer(a5)
        beq.s   .p5
        bsr     so_enforce_dir                  ; @fn_enforce_directional_input_suppression 01:568F
.p5:    btst    #0,iy_07(a5)                    ; etap specjalny: zakaz toczenia
        beq.s   .p6
        bset    #2,OB_FLAGS(a2)                 ; @fn_forbid_rolling_in_special_stage 01:5100
.p6:    btst    #0,iy_08(a5)                    ; niesmiertelnosc?
        beq.s   .p7
        bsr     sonic_invincible_tick           ; @fn_handle_invincibility 01:4FF5 (R4b)
.p7:    btst    #4,OB_FLAGS(a2)                 ; pod woda: powietrze i tonienie
        beq.s   .p8
        cmp.b   #$03,g_tile_flags_index(a5)     ; 01:5009: ld a,(g_tile_flags_index) / cp 3 / ret nz (tylko Labirynt)
        bne.s   .p8                             ; GHZ1 (indeks 0): brak powietrza i tonienia - ret
        bsr     water_air_timer                 ; reszta @fn_handle_air_timer_and_drowning 01:5012.. (water.s, E5)
.p8:    tst.b   g_chaos_emerald_music_countdown_timer(a5)
        beq.s   .p9
        bsr     sonic_emerald_countdown         ; @fn_handle_chaos_emerald_music_countdown_timer 01:5285 (objs_end.s, E8)
.p9:    tst.b   g_teleport_start_countdown_timer(a5)
        bne     so_teleport_start               ; jp nz,@handle_teleport_start 01:5117
        btst    #6,iy_08(a5)
        bne     so_ending_tp_in                 ; jp nz,@handle_ending_animation_teleport_in 01:5193
        btst    #7,iy_08(a5)
        beq.s   .p10
        bsr     sonic_good_ending               ; @fn_handle_good_ending_sequence 01:529C (objs_end.s, E8)
.p10:   btst    #4,OB_FLAGS(a2)                 ; pod woda -> fizyka wodna
        bne.s   so_phys_water
        tst.b   OB_P21(a2)                      ; licznik butow (ix+21)
        bne.s   so_phys_shoes
        btst    #0,iy_07(a5)
        beq.s   so_phys_normal
        btst    #7,OB_FLAGS(a2)                 ; etap specjalny: na ziemi -> zwykla
        bne.s   so_phys_normal

; --- @is_special_stage_air_physics 01:4981 ---
        lea     ROM_PHYS_SS(a4),a0
        bsr     so_copy_phys
        move.w  #CAP_SS,g_sonic_x_speed_cap_subpx(a5)
        move.w  #JUMPV_NORMAL,g_sonic_y_jump_velocity(a5)
        move.w  #GRAV_NORMAL,g_sonic_y_gravity_acceleration(a5)
        bsr     so_tempo_normal
        bra.s   so_phys_done

; --- @is_normal_physics 01:495B ---
so_phys_normal:
        lea     ROM_PHYS_MAIN(a4),a0
        bsr     so_copy_phys
        move.w  #CAP_NORMAL,g_sonic_x_speed_cap_subpx(a5)
        move.w  #JUMPV_NORMAL,g_sonic_y_jump_velocity(a5)
        move.w  #GRAV_NORMAL,g_sonic_y_gravity_acceleration(a5)
        bsr     so_tempo_normal
        bra.s   so_phys_done

; --- fizyka pod woda 01:492F ---
so_phys_water:
        lea     ROM_PHYS_WATER(a4),a0
        bsr     so_copy_phys
        move.w  #CAP_WATER,g_sonic_x_speed_cap_subpx(a5)
        move.w  #JUMPV_WATER,g_sonic_y_jump_velocity(a5)
        move.w  #GRAV_WATER,g_sonic_y_gravity_acceleration(a5)
        bra.s   so_phys_done                    ; tempo muzyki bez zmian (oryginal go nie dotyka)

; --- @is_speed_shoes_physics 01:49AD ---
so_phys_shoes:
        lea     ROM_PHYS_SHOES(a4),a0
        bsr     so_copy_phys
        move.w  #CAP_SHOES,g_sonic_x_speed_cap_subpx(a5)
        move.w  #JUMPV_NORMAL,g_sonic_y_jump_velocity(a5)
        move.w  #GRAV_NORMAL,g_sonic_y_gravity_acceleration(a5)
        tst.b   sonic_tempo_fast(a5)            ; tempo muzyki +1: zdarzenie zboczowe TEMPO 1
        bne.s   .t1
        st      sonic_tempo_fast(a5)
        SNDTEMPO 1
.t1:    move.b  g_global_tick_counter+1(a5),d0  ; a = (g_global_tick_counter) = mlodszy bajt
        and.b   #3,d0
        bne.s   so_phys_done
        bsr     sonic_shoes_tick                ; @fn_handle_speed_shoes_timer 01:4FEC (R4b): dec (ix+21)

; --- @physics_selected 01:49D9: toczenie z klawisza "dol" ---
so_phys_done:
        btst    #1,g_inputs_player_1(a5)        ; bit 1 = dol (aktywne zerem)
        bne.s   .r1
        bsr     so_try_roll                     ; @fn_try_to_roll 01:50C1
        bra.s   so_find_special
.r1:    bclr    #2,iy_07(a5)                    ; @fn_clear_extra_rolling_flag_SEMIVESTIGIAL 01:50E3

; --- blok specjalny pod srodkiem Sonica (x+12, y+16): 01:49E7-01:4A27 ---
so_find_special:
        ; UWAGA bank $0F: oryginal przelacza tu slot 2 mapera na bank $0F (01:49E7-01:49EC) i przywraca 2 dopiero w 01:4A1E
        ; (pomijane przy kodzie >= $1C). Odczyt 01:49F5 przy y+16 < 0 (i obj_motion Sonica przy kodzie >= $1C) czytalby
        ; 0F:BC00 zamiast 02:BC00. W GHZ1 nieosiagalne w naturalnej grze (min y = 15 w 52 356 wywolaniach; furtka: powrot
        ; z toczenia przy y w [0,7]; kody tablicy <= $0A). Rdzen nie modeluje banku (bez drugiej kopii 1 KiB).
        moveq   #$0C,d1                         ; bc = $000C
        moveq   #$10,d2                         ; de = $0010
        bsr     obj_tile_ptr                    ; a0 = bajt ukladu (wspolne z obiektami, R3)
        moveq   #0,d0
        move.b  (a0),d0                         ; e = numer bloku (cala wartosc bajtu), d = 0
        movea.l nat_specials_ptr(a5),a1         ; LV_SPECIALS biezacego poziomu (256 B)
        move.b  (a1,d0.w),d0                    ; kod = tablica strefy 0F:B9ED[g_tile_flags_index] + blok
        cmp.b   #$1C,d0
        bcc.s   so_after_special                ; kod >= $1C: brak procedury
        tst.b   d0
        bne.s   .sp
        btst    #7,iy_06(a5)                    ; @special_00_nothing 01:54BC (inline, najczestszy przypadek)
        bne.s   so_after_special
        bclr    #4,OB_FLAGS(a2)
        bra.s   so_after_special
.sp:    bsr     sonic_specials                  ; CODEPTRTAB_sonic_tile_specials 01:58E5 (R4b), d0.b = kod

; --- @return_from_tile_special 01:4A28: spadek pod poziom ---
so_after_special:
        move.w  OB_Y(a2),d0
        add.w   #$24,d0                         ; de = y + $24
        move.w  g_level_limit_y1(a5),d1
        add.w   #$C0,d1                         ; hl = limit_y1 + $C0
        cmp.w   d0,d1                           ; hl - de: C gdy hl < de (bez znaku)
        bcc.s   .alive
        bsr     kill_sonic                      ; call c,kill_sonic 00:3618 (R4b)

; --- nuda: licznik rosnie, gdy brak wejscia, stoi i jest na ziemi ---
.alive: moveq   #0,d3                           ; hl = 0
        cmp.b   #$FF,g_inputs_player_1(a5)
        bne.s   .nb
        move.l  OB_VX(a2),d0
        lsl.l   #8,d0                           ; lo:sub:0:0 -> Z gdy predkosc (lo,sub) = 0
        bne.s   .nb
        btst    #7,OB_FLAGS(a2)                 ; rlca / jr nc: bit 7 = na ziemi
        beq.s   .nb
        move.w  g_sonic_bored_anim_countup_timer(a5),d3
        addq.w  #1,d3
.nb:    move.w  d3,g_sonic_bored_anim_countup_timer(a5)
        btst    #7,iy_06(a5)                    ; poziom z woda: ustaw stan pod woda
        beq.s   .n1
        bsr     water_underwater_state          ; @fn_set_underwater_state_based_on_water_level 01:50E8 (water.s, E5)
.n1:    move.b  #$05,OB_P20(a2)                 ; anim 5 (stanie)
        cmp.w   #$0168,d3                       ; and a / sbc hl,de: C gdy timer < $168
        bcs.s   .n2
        move.b  #$0D,OB_P20(a2)                 ; @fn_handle_sonic_bored_anim 01:5105
.n2:    move.b  g_inputs_player_1(a5),d0
        cmp.b   #$FE,d0                         ; sam klawisz "gora"
        bne.s   .n3
        bsr     so_look_up                      ; @fn_camera_look_up 01:4EDD
.n3:    btst    #0,g_inputs_player_1(a5)        ; gora nie wcisnieta -> powrot kamery
        beq.s   .n4
        bsr     so_restore_look                 ; @fn_restore_camera_look 01:4FD3
.n4:    btst    #0,OB_FLAGS(a2)
        bne     so_rolling                      ; jp nz,@sonic_is_rolling 01:532E

; ---------------------------------------------------------------------
; --- NIE toczy sie (01:4A89): rozmiar 24x32, bieg/hamowanie/wybieg ---
        cmp.b   #$20,OB_H(a2)
        beq.s   .h1
        subq.w  #8,OB_Y(a2)                     ; sonic_y += $FFF8 (powrot z toczenia: wyzszy sprite)
.h1:    move.b  #$18,OB_W(a2)
        move.b  #$20,OB_H(a2)
        moveq   #0,d2                           ; c = 0, de = 0
        move.l  OB_VX(a2),d3                    ; hl = lo:sub, b = hi
        btst    #3,g_inputs_player_1(a5)        ; prawo?
        beq     so_right
        btst    #2,g_inputs_player_1(a5)        ; lewo?
        beq     so_left
        tst.l   d3                              ; a = h or l or b: brak wejscia i brak predkosci
        beq     so_upd_x
        move.b  #$01,OB_P20(a2)                 ; anim 1 (bieg/wybieg)
        tst.l   d3                              ; bit 7,b
        bmi.s   so_coast_left
; wybieg w prawo: przyspieszenie = -tmp_04, ponizej limitu; od limitu = -tmp_00 i anim = tmp_08
        moveq   #0,d2
        LDW_LEB tmp_04,a5,d2
        lsl.l   #8,d2
        neg.l   d2                              ; c = $FF, de = -tmp_04 (24-bit; tmp_04 != 0 w ROM)
        move.l  d3,d0
        lsr.l   #8,d0                           ; d0.w = hl
        cmp.w   g_sonic_x_speed_cap_subpx(a5),d0 ; hl - limit: C gdy ponizej limitu
        bcs     so_upd_x
        moveq   #0,d2
        LDW_LEB tmp_00,a5,d2
        lsl.l   #8,d2
        neg.l   d2                              ; de = -tmp_00, c = $FF
        move.b  tmp_08(a5),OB_P20(a2)
        bra     so_upd_x

; wybieg w lewo (01:4AF7): przyspieszenie +tmp_04 / +tmp_00 (predkosc ujemna rosnie do zera)
so_coast_left:
        moveq   #0,d2
        LDW_LEB tmp_04,a5,d2
        lsl.l   #8,d2                           ; c = 0, de = tmp_04
        move.l  d3,d0
        lsr.l   #8,d0
        neg.w   d0                              ; -hl (16 bit)
        cmp.w   g_sonic_x_speed_cap_subpx(a5),d0
        bcs     so_upd_x                        ; -hl < limit
        moveq   #0,d2
        LDW_LEB tmp_00,a5,d2
        lsl.l   #8,d2                           ; de = tmp_00
        move.b  tmp_08(a5),OB_P20(a2)
        bra     so_upd_x

; ---------------------------------------------------------------------
; so_right - @handle_right_input 01:4F01 (wciskniete prawo, brak toczenia)
; ---------------------------------------------------------------------
so_right:
        bclr    #1,OB_FLAGS(a2)                 ; twarza w prawo
        tst.l   d3
        bmi.s   so_lbr                          ; jedzie w lewo -> hamowanie
        moveq   #0,d2
        LDW_LEB tmp_00,a5,d2
        lsl.l   #8,d2                           ; c = 0, de = tmp_00 (przyspieszenie)
        move.b  #$01,OB_P20(a2)
        move.l  d3,d0
        lsr.l   #8,d0
        cmp.w   g_sonic_x_speed_cap_subpx(a5),d0
        bcs     so_upd_x                        ; ponizej limitu
        moveq   #0,d2                           ; od limitu: predkosc = limit, przyspieszenie 0
        moveq   #0,d3
        move.w  g_sonic_x_speed_cap_subpx(a5),d3
        lsl.l   #8,d3                           ; b = 0, hl = limit
        move.b  tmp_08(a5),OB_P20(a2)
        bra     so_upd_x

; @left_brake_to_right 01:4F31: jedzie w lewo, wcisniete prawo
so_lbr:
        bset    #1,OB_FLAGS(a2)
        move.b  #$0A,OB_P20(a2)                 ; anim hamowania
        moveq   #0,d2
        LDW_LEB tmp_02,a5,d2
        lsl.l   #8,d2                           ; c = 0, de = tmp_02
        move.l  d3,d0
        lsr.l   #8,d0
        neg.w   d0
        cmp.w   #$0100,d0                       ; -hl - $0100: C gdy -hl < $0100
        bcc     so_upd_x                        ; jeszcze szybko: hamuj dalej
        bclr    #1,OB_FLAGS(a2)                 ; prawie stoi: zawroc twarza w prawo
        move.b  #$01,OB_P20(a2)
        bra     so_upd_x

; ---------------------------------------------------------------------
; so_left - @handle_left_input 01:4F5C (wciskniete lewo, brak toczenia)
; ---------------------------------------------------------------------
so_left:
        bset    #1,OB_FLAGS(a2)                 ; twarza w lewo
        move.l  d3,d0
        lsr.l   #8,d0
        tst.w   d0                              ; hl = 0?
        beq.s   .sk
        tst.l   d3                              ; bit 7,b zero -> jedzie w prawo
        bpl.s   so_rbl
.sk:    moveq   #0,d2
        LDW_LEB tmp_00,a5,d2
        lsl.l   #8,d2
        neg.l   d2                              ; c = $FF, de = -tmp_00
        move.b  #$01,OB_P20(a2)
        move.l  d3,d0
        lsr.l   #8,d0
        neg.w   d0                              ; -hl
        cmp.w   g_sonic_x_speed_cap_subpx(a5),d0
        bcs     so_upd_x                        ; -hl < limit
        moveq   #0,d2                           ; od limitu: predkosc = -limit, przyspieszenie 0
        moveq   #0,d3
        move.w  g_sonic_x_speed_cap_subpx(a5),d3
        neg.w   d3
        lsl.l   #8,d3
        or.l    #$FF000000,d3                   ; b = $FF
        move.b  tmp_08(a5),OB_P20(a2)
        bra     so_upd_x

; @right_brake_to_left 01:4FA6 (wspolne z toczeniem 01:5376/01:539C): jedzie w prawo, wcisniete lewo
so_rbl:
        bclr    #1,OB_FLAGS(a2)
        move.b  #$0A,OB_P20(a2)
        moveq   #0,d2
        LDW_LEB tmp_02,a5,d2
        lsl.l   #8,d2
        neg.l   d2                              ; c = $FF, de = -tmp_02
        move.l  d3,d0
        lsr.l   #8,d0
        cmp.w   #$0100,d0                       ; hl - $0100
        bcc     so_upd_x                        ; hl >= $0100: hamuj
        bset    #1,OB_FLAGS(a2)                 ; prawie stoi: zawroc twarza w lewo
        move.b  #$01,OB_P20(a2)
        bra     so_upd_x

; ---------------------------------------------------------------------
; so_upd_x - @update_x_velocity_from_basic_movement 01:4B1B
;   Wejscie : d3.l = predkosc B:H:L:0, d2.l = przyspieszenie C:D:E:0
;   Wyjscie : OB_VX zapisane; plynnie przechodzi w so_upd_y
;   Algorytm: predkosc >= 0: dodaj; wynik ujemny -> jesli stara predkosc (pamiec) = 0 zapisz wynik, inaczej 0.
;             predkosc < 0: dodaj; wynik >= 0 -> 0 (zatrzymanie, bez zmiany znaku).
; ---------------------------------------------------------------------
so_upd_x:
        tst.l   d3                              ; ld a,b / and a / jp m
        bmi.s   .neg
        add.l   d2,d3                           ; add hl,de / adc a,c (24 bity, zawija jak Z80)
        bpl.s   .st                             ; jp p,@store
        tst.l   OB_VX(a2)                       ; a = sub or (ix+8) or (ix+9): stara predkosc w pamieci
        beq.s   .st                             ; zero -> zapisz wynik ujemny (!)
        moveq   #0,d3                           ; inaczej: zatrzymaj
        bra.s   .st
.neg:   add.l   d2,d3
        bmi.s   .st                             ; nadal ujemna
        moveq   #0,d3                           ; przekroczyla zero -> 0
.st:    move.l  d3,OB_VX(a2)                    ; sonic_vel_x_sub/lo/hi

; ---------------------------------------------------------------------
; so_upd_y - @update_y_velocity_from_basic_movement 01:4B49: skok i grawitacja
;   Wejscie : OB_VY(a2); d3.l = predkosc Y B:H:L:0, d2.l = przyspieszenie (ladowane tu)
;   Wyjscie : OB_VY; animacja powietrzna; sprawdzenie pierscienia; wpada w so_continue
; ---------------------------------------------------------------------
so_upd_y:
        move.l  OB_VY(a2),d3
        moveq   #0,d2
        btst    #7,OB_FLAGS(a2)                 ; na ziemi: @fn_handle_sonic_landing_SEMIVESTIGIAL 01:50AF
        beq.s   .y1
        move.w  OB_Y(a2),g_UNUSED_last_sonic_ground_y(a5)
        bclr    #2,OB_FLAGS(a2)                 ; res 2 (flaga "w powietrzu") - bit 2 tylko gdy byl ustawiony
.y1:    btst    #0,OB_FLAGS(a2)
        bne     so_y_rolling                    ; toczenie: inna logika skoku
        tst.b   g_sonic_jump_countdown_timer(a5)
        bne.s   so_y_jcont
        btst    #7,OB_FLAGS(a2)
        beq.s   so_y_suppress                   ; w powietrzu bez skoku
        btst    #3,OB_FLAGS(a2)
        bne.s   so_y_jcont
        btst    #5,g_inputs_player_1(a5)        ; przycisk 1 wcisniety (zero)?
        beq.s   so_y_suppress
so_y_jcont:                                     ; @jump_continue_or_await_release 01:4B79
        btst    #5,g_inputs_player_1(a5)
        bne.s   so_y_unsuppress                 ; zwolniony: odblokuj nastepny skok
so_y_jump:                                      ; @continue_jump_processing_from_rolling 01:4B7F
        tst.b   g_sonic_jump_countdown_timer(a5)
        bne.s   .j1
        move.b  #$10,g_sonic_jump_countdown_timer(a5)   ; @fn_start_jump_timer 01:509D
        SFX     0                               ; dzwiek skoku
.j1:    moveq   #0,d3
        move.w  g_sonic_y_jump_velocity(a5),d3  ; hl = predkosc skoku, b = $FF
        lsl.l   #8,d3
        or.l    #$FF000000,d3
        moveq   #0,d2                           ; c = 0, de = 0 (bez grawitacji w skoku)
        subq.b  #1,g_sonic_jump_countdown_timer(a5)
        bset    #2,OB_FLAGS(a2)                 ; w powietrzu
        bra.s   so_y_nograv
so_y_suppress:                                  ; @suppress_jump_button 01:4B9D
        bclr    #3,OB_FLAGS(a2)
        bra.s   so_y_stopjump
so_y_unsuppress:                                ; @unsuppress_jump_button 01:4BA4
        bset    #3,OB_FLAGS(a2)
so_y_stopjump:
        clr.b   g_sonic_jump_countdown_timer(a5)
so_y_nojump:                                    ; @continue_without_jumping_from_rolling 01:4BAC
        btst    #23,d3                          ; bit 7,h: h = bajt lo predkosci Y
        bne.s   so_y_grav
        move.l  d3,d1
        swap    d1                              ; d1.b = h
        move.b  tmp_07(a5),d0
        cmp.b   d1,d0                           ; tmp_07 - h: Z lub C -> bez grawitacji
        bls.s   so_y_nograv
so_y_grav:                                      ; @apply_gravity 01:4BB8
        moveq   #0,d2
        move.w  g_sonic_y_gravity_acceleration(a5),d2
        lsl.l   #8,d2                           ; c = 0, de = grawitacja
so_y_nograv:                                    ; @continue_without_applying_gravity 01:4BBE
        btst    #0,iy_06(a5)                    ; VESTIGIAL: odwrocona grawitacja
        beq.s   .y2
        neg.l   d2                              ; cpl c/d/e + 1 na 24 bitach
.y2:    add.l   d2,d3                           ; add hl,de / adc a,c
        move.l  d3,OB_VY(a2)                    ; sonic_vel_y_sub/lo/hi
        move.l  d2,d0
        neg.l   d0
        move.l  d0,g_sonic_bounce_vel_y(a5)     ; g_sonic_bounce_vel_y = -(c:de) (24 bity)
        btst    #2,OB_FLAGS(a2)
        beq.s   .y3
        move.b  #$09,OB_P20(a2)                 ; @fn_set_roll_animation_for_airborne 01:5280
.y3:    move.l  d3,d0
        lsr.l   #8,d0                           ; d0.w = hl (po dodaniu)
        tst.w   d0                              ; a = h: jp p
        bpl.s   .y4
        neg.w   d0                              ; |hl|
.y4:    cmp.w   #$0100,d0                       ; $0100 - |hl|: nc (|hl| <= $100) -> bez zmiany animacji
        bls.s   so_y_ring
        move.b  OB_FLAGS(a2),d0
        and.b   #$85,d0                         ; toczenie / powietrze? / ziemia
        bne.s   so_y_ring
        btst    #7,OB_VY(a2)                    ; bit 7,(ix+12): znak hi predkosci Y
        beq.s   .y5
        move.b  #$13,OB_P20(a2)                 ; wznoszenie: poza sprezyne
        bra.s   so_y_ring
.y5:    move.b  #$01,OB_P20(a2)                 ; opadanie: chod
so_y_ring:                                      ; 01:4C28: pierscien w ukladzie (x+12, y+8)
        moveq   #$0C,d1
        moveq   #$08,d2
        bsr     obj_tile_ptr
        move.b  (a0),d0
        and.b   #$7F,d0
        cmp.b   #$79,d0
        bcs.s   so_continue
        bsr     sonic_ring_tile                 ; @fn_try_collect_ring_in_ring_tile 01:4DEF (R4b), a0 = bajt ukladu

; ---------------------------------------------------------------------
; so_continue - @continue_past_basic_movement_physics 01:4C39: liczniki, animacja, grafika, limity
; ---------------------------------------------------------------------
so_continue:
        move.b  g_directional_input_suppression_timer(a5),d0
        beq.s   .c1
        subq.b  #1,d0                           ; @fn_decrement_directional_input_suppression_timer 01:51B3
        move.b  d0,g_directional_input_suppression_timer(a5)
        move.b  #$11,OB_P20(a2)
.c1:    btst    #6,iy_06(a5)
        beq.s   .c2
        bsr     so_stun_anim                    ; @fn_handle_damage_stun_animation_and_deactivation 01:51BC
.c2:    btst    #2,iy_08(a5)
        beq.s   .c3
        bsr     so_bubble_eat                   ; @fn_handle_consuming_an_air_bubble 01:51DD
.c3:    cmp.b   #$0A,OB_P20(a2)
        bne.s   .c4
        bsr     so_brake_sound                  ; @fn_throttled_play_brake_sound_effect 01:51F3
; --- wskaznik animacji: LUT_sonic_anim_ptrs[idx] ---
.c4:    moveq   #0,d0
        move.b  OB_P20(a2),d0                   ; l = c = indeks animacji
        move.b  d0,d4                           ; c
        add.w   d0,d0
        lea     ROM_ANIM_PTRS(a4),a0
        adda.w  d0,a0
        RDW_ROM a0,d2                           ; de = wskaznik sekwencji (adres SMS)
        STW_LE  d2,OB_P17(a2)                   ; (sonic_anim_ptr_ix_17) = de
        move.b  g_sonic_prev_anim_idx(a5),d0
        sub.b   d4,d0
        beq.s   .c5
        clr.b   OB_P19(a2)                      ; @fn_reset_anim_frame_idx_on_anim_change 01:521F
.c5:    ROMPTR  d2,a1                           ; a1 = sekwencja w obrazie ROM
        moveq   #0,d0
        move.b  OB_P19(a2),d0                   ; a = (ix+19): indeks w sekwencji
.find:  move.b  (a1,d0.w),d1                    ; bajt sekwencji: klatka albo $FF (zapetlenie)
        bpl.s   .found
        move.b  1(a1,d0.w),d0                   ; po $FF: nowy indeks
        move.b  d0,OB_P19(a2)
        bra.s   .find
.found: move.b  d1,d5                           ; d = numer klatki
; --- adres grafiki klatki: baza ($4000 w prawo, $7000 w lewo) + klatka * 288 ---
        move.w  #$4000,d6                       ; bc
        btst    #1,OB_FLAGS(a2)
        beq.s   .g1
        move.w  #$7000,d6                       ; twarza w lewo
.g1:    btst    #5,iy_06(a5)                    ; oslona: @fn_handle_shield_animation 01:5206
        beq.s   .g2
        btst    #0,g_global_tick_counter+1(a5)
        bne.s   .g2
        move.b  #$18,d5                         ; parzysty tick: klatka tarczy
.g2:    move.b  g_sonic_sprite_index_override(a5),d0
        beq.s   .g3
        move.b  d0,d5                           ; @fn_use_left_facing_sonic_sprites 01:4E48: klatka z obiektu $55
        move.w  #$7000,d6
.g3:    move.b  d5,d0                           ; rrca x3
        ror.b   #3,d0                           ; e
        move.b  d0,d1
        and.b   #$E0,d1                         ; l
        eor.b   d1,d0                           ; a = e xor l (= e and $1F)
        add.b   d5,d0                           ; h = a + d
        lsl.w   #8,d0
        move.b  d1,d0                           ; hl = h:l = klatka * 288 (mod 2^16)
        add.w   d6,d0                           ; + bc
        move.w  d0,g_new_sonic_sprite_ptr(a5)
        cmp.w   g_old_sonic_sprite_ptr(a5),d0   ; IRQ 00:37E0 wysylalby nowa klatke przy new != old:
        beq.s   .g0                             ; render_state: rs_flags b3 = grafika Sonica zmieniona
        ori.w   #RSF_SONIC,rs_flags(a5)               ; (g_old_sonic_sprite_ptr aktualizuje czesc IRQ, nie ta funkcja)
.g0:
        moveq   #0,d0                           ; render_state: b15 w lewo, b0-7 klatka
        move.b  d5,d0
        cmp.w   #$7000,d6
        bne.s   .g4
        bset    #15,d0
.g4:    move.w  d0,rs_sonic_art(a5)
; --- mapa sprite'ow ---
        move.w  #ROM_MAP_NORMAL,d0
        btst    #0,iy_06(a5)
        beq.s   .m1
        move.w  #ROM_MAP_HFLIP,d0               ; @fn_use_hflipped_in_upside_down_mode_VESTIGIAL 01:520F
.m1:    cmp.b   #$13,OB_P20(a2)
        bne.s   .m2
        move.w  #ROM_MAP_UPR,d0                 ; @fn_use_upspring_sprites 01:5213
        btst    #1,OB_FLAGS(a2)
        beq.s   .m2
        move.w  #ROM_MAP_UPL,d0
.m2:    tst.b   g_sonic_sprite_index_override(a5)
        beq.s   .m3
        moveq   #0,d0                           ; @fn_suppress_sprite_rendering 01:4E4D
.m3:    move.w  d0,OB_SPRITE(a2)                ; (sonic_spritemap_ix_15)
; --- twarde limity predkosci: lo-bajt Vx i Vy w -16..+16 ---
        moveq   #$10,d1                         ; c
        move.b  OB_VX+1(a2),d0                  ; a = sonic_vel_x (bajt lo)
        bpl.s   .l1
        neg.b   d0
        moveq   #-16,d1                         ; c = $F0
.l1:    cmp.b   #$10,d0
        bcs.s   .l2
        move.b  d1,OB_VX+1(a2)
.l2:    moveq   #$10,d1
        move.b  OB_VY+1(a2),d0                  ; a = sonic_vel_y
        bpl.s   .l3
        neg.b   d0
        moveq   #-16,d1
.l3:    cmp.b   #$10,d0
        bcs.s   .l4
        move.b  d1,OB_VY+1(a2)
; --- gora poziomu: y >= $10 ---
.l4:    cmp.w   #$10,OB_Y(a2)                   ; hl = $10 - y: nc (y <= $10) -> y = $10
        bhi.s   .l5
        move.w  #$10,OB_Y(a2)
.l5:    btst    #7,iy_06(a5)
        beq.s   .l6
        bsr     water_bubble                    ; @fn_blow_a_bubble_periodically 01:5224 (water.s, E5)
.l6:    btst    #0,iy_08(a5)
        beq.s   .l7
        bsr     sonic_sparkle_invinc            ; @fn_handle_invincibility_sparkle_sprite 01:4E8D (R4b)
.l7:    tst.b   g_special_stage_round_bumper_cooldown_timer(a5)
        beq.s   .l8
        bsr     sonic_bumper_throb              ; @fn_handle_round_bumper_throbbing_effect 01:5231 (objs_ss.s, E2)
.l8:    tst.b   g_ring_sparkle_sprite_countdown_timer(a5)
        beq.s   .l9
        bsr     sonic_sparkle_ring              ; @fn_handle_ring_sparkle_sprites 01:4E51 (R4b)
; --- granice poziomu w X (01:4D21) ---
.l9:    btst    #1,iy_06(a5)
        bne     so_clamp_done
        move.w  g_level_limit_x0(a5),d1
        addq.w  #8,d1                           ; de = limit_x0 + 8
        move.w  OB_X(a2),d0                     ; hl = sonic_x
        cmp.w   d1,d0                           ; hl - de
        bcc.s   so_clamp_right                  ; x >= limit_x0 + 8
        move.w  d1,OB_X(a2)                     ; przyciecie do lewej granicy (bez zmiany sub)
        tst.b   OB_VX(a2)                       ; hi predkosci: ujemna -> zeruj predkosc
        bpl     so_clamp_done
        clr.l   OB_VX(a2)
        bra.s   so_clamp_done
so_clamp_right:                                 ; @skip_clamp_sonic_x_pos_left 01:4D4F
        move.w  g_level_limit_x1(a5),d1
        add.w   #$F8,d1                         ; de = limit_x1 + $F8
        move.w  OB_X(a2),d0
        add.w   #$18,d0                         ; hl = x + $18 (bc = $0018)
        cmp.w   d1,d0
        bcs.s   so_clamp_done                   ; x + $18 < de
        move.w  d1,d0
        sub.w   #$19,d0                         ; scf / sbc hl,bc: de - $18 - 1
        move.w  d0,OB_X(a2)
        tst.b   OB_VX(a2)                       ; and a / jp m: predkosc ujemna -> koniec
        bmi.s   so_clamp_done
        tst.w   OB_VX(a2)                       ; (sonic_vel_x) lo,hi: zero -> koniec
        beq.s   so_clamp_done
        clr.l   OB_VX(a2)                       ; zeruj sub, lo, hi
so_clamp_done:                                  ; @continue_past_clamp_sonic_x_pos_right 01:4D81
        move.b  OB_FLAGS(a2),g_sonic_flags_copy(a5)
        move.b  OB_P20(a2),d0
        move.b  d0,g_sonic_prev_anim_idx(a5)
        moveq   #1,d4                           ; d (w Z80), mlodsze bity: c = $30 -> d6
        moveq   #$30,d6
        cmp.b   #$01,d0
        beq.s   so_speed_anim
        moveq   #6,d4
        moveq   #$50,d6
        cmp.b   #$09,d0
        beq.s   so_speed_anim
        addq.b  #1,OB_P19(a2)                   ; inna animacja: licznik klatek +1
        rts                                     ; ret -> return_from_objfunc 00:32E2

; --- @handle_x_speed_dependent_anim 01:4DA1: klatka biegu/toczenia zalezna od predkosci ---
so_speed_anim:
        move.b  g_sonic_x_speed_dependent_anim_subframe(a5),d1  ; b
        move.l  OB_VX(a2),d3
        lsr.l   #8,d3                           ; d3.w = hl = lo:sub
        tst.w   d3                              ; bit 7,h (bit 15 slowa)
        bpl.s   .s1
        neg.w   d3                              ; |hl|
.s1:    lsr.w   #1,d3                           ; srl h / rr l
        move.w  d3,d5
        lsr.w   #8,d5                           ; h (przed add: lsr zmienia X)
        move.b  d3,d0                           ; l
        add.b   d1,d0                           ; l + b: C (X) = przeniesienie
        move.b  d0,g_sonic_x_speed_dependent_anim_subframe(a5)
        move.b  d5,d0                           ; a = h (move nie zmienia X)
        move.b  OB_P19(a2),d1
        addx.b  d4,d0                           ; adc a,d
        addx.b  d1,d0                           ; adc a,(ix+19)
        move.b  d0,OB_P19(a2)
        cmp.b   d6,d0
        bcs.s   .s2                             ; ret c
        sub.b   d6,d0
        move.b  d0,OB_P19(a2)
.s2:    rts

; ---------------------------------------------------------------------
; so_rolling - @sonic_is_rolling 01:532E: toczenie (rozmiar 24x24)
; ---------------------------------------------------------------------
so_rolling:
        cmp.b   #$18,OB_H(a2)
        beq.s   .r1
        addq.w  #8,OB_Y(a2)                     ; sonic_y += 8 (nizszy sprite)
.r1:    move.b  #$18,OB_W(a2)
        move.b  #$18,OB_H(a2)
        moveq   #0,d2
        move.l  OB_VX(a2),d3                    ; a = h or l or b
        beq     so_roll_still                   ; stoi w toczeniu
        move.b  #$09,OB_P20(a2)
        btst    #2,g_inputs_player_1(a5)        ; lewo wcisniete (zero)?
        bne.s   so_roll_nl
        btst    #1,g_inputs_player_1(a5)        ; dol nie wcisniety? (dol wcisniety = zero -> dont_go_left)
        beq.s   so_roll_nl
        btst    #7,OB_FLAGS(a2)
        beq.s   so_roll_goleft                  ; w powietrzu: przyspieszaj w lewo
        tst.l   d3
        bmi.s   so_roll_noright                 ; jedzie w lewo
        bclr    #0,OB_FLAGS(a2)                 ; res 0,(ix+24): koniec toczenia
        bra     so_rbl                          ; hamuj w lewo
so_roll_goleft:                                 ; @go_left_in_roll 01:5379
        move.l  #-$1000,d2                      ; de = $FFF0, c = $FF
        bra     so_upd_x
so_roll_nl:    btst    #3,g_inputs_player_1(a5)        ; @dont_go_left_in_roll 01:5381
        bne.s   so_roll_noright
        btst    #1,g_inputs_player_1(a5)
        beq.s   so_roll_noright
        btst    #7,OB_FLAGS(a2)
        beq.s   so_roll_goright
        tst.l   d3
        bpl.s   so_roll_noright
        bclr    #0,OB_FLAGS(a2)
        bra     so_rbl                          ; jp @right_brake_to_left (01:539C - tak jak w oryginale)
so_roll_goright:                                ; @go_right_in_roll 01:539F (w powietrzu bez limitu - wiernie)
        move.l  #$1000,d2                       ; de = $0010
        bra     so_upd_x
so_roll_noright:                                ; @dont_go_right_in_roll 01:53A7: tarcie toczenia
        move.l  #$0400,d2                       ; de = 4
        tst.l   d3
        bmi     so_upd_x                        ; jedzie w lewo: +4
        move.l  #-$0400,d2                      ; w prawo: -4
        bra     so_upd_x

; @consider_camera_look_down 01:53B9: toczenie z zerowa predkoscia
so_roll_still:
        btst    #7,OB_FLAGS(a2)
        beq.s   .rs1                            ; w powietrzu
        move.b  #$07,OB_P20(a2)                 ; anim 7: patrzenie w dol
        bclr    #0,OB_FLAGS(a2)
        move.w  g_camera_y_look_up_offset_px(a5),d0
        bpl.s   .rs2                            ; offset >= 0: od razu w dol
        cmp.w   #$FFB0,d0                       ; $FFB0 - offset: nc (offset <= $FFB0) = dolna granica
        bls     so_upd_y
.rs2:   subq.w  #1,d0                           ; dec de
        move.w  d0,g_camera_y_look_up_offset_px(a5)
        bra     so_upd_y
.rs1:   move.b  #$09,OB_P20(a2)                 ; @skip_camera_look_down 01:53E0
        ; Z80 porownywal tu |hl| (= 0, bo predkosc = 0) z limitem; obie galezie dawaly ten sam stan:
        ; de = 0, c = 0, anim 9 - porownanie pominiete (rownowaznie).
        bra     so_upd_x

; --- toczenie: Y (01:5407) ---
so_y_rolling:
        btst    #7,OB_FLAGS(a2)
        beq.s   so_yr_suppress
        btst    #3,OB_FLAGS(a2)
        bne.s   so_yr_cont
        btst    #5,g_inputs_player_1(a5)
        beq.s   so_yr_suppress
so_yr_cont:
        btst    #5,g_inputs_player_1(a5)
        bne.s   so_yr_unsupp
        bclr    #0,OB_FLAGS(a2)                 ; skok z toczenia: koniec toczenia
        and.b   #$F8,OB_VX+2(a2)                ; sonic_vel_x_sub and $F8
        bra     so_y_jump
so_yr_suppress:
        bclr    #3,OB_FLAGS(a2)
        bra     so_y_nojump
so_yr_unsupp:
        bset    #3,OB_FLAGS(a2)
        bra     so_y_nojump

; ---------------------------------------------------------------------
; teleport / zakonczenie: tylko stan czasowy (do_teleport i dobre zakonczenie: zaslepki TODO, poza GHZ1)
; ---------------------------------------------------------------------
so_teleport_start:                              ; @handle_teleport_start 01:5117
        move.b  g_teleport_start_countdown_timer(a5),d0
        subq.b  #1,d0
        move.b  d0,g_teleport_start_countdown_timer(a5)
        beq.s   .tp1
        cmp.b   #$14,d0
        bcs.s   .tp2
        clr.l   OB_VX(a2)                       ; predkosci = 0
        clr.l   OB_VY(a2)
        move.b  #$0F,OB_P20(a2)
        bra     so_continue
.tp2:   bclr    #1,OB_FLAGS(a2)                 ; @do_teleport_spin_effect 01:5137
        move.b  #$0E,OB_P20(a2)
        bra     so_continue
.tp1:   bsr     sonic_do_teleport               ; @do_teleport 01:5142 (objs_sbz.s, E6; ret z funkcji Sonica)
        rts

so_ending_tp_in:                                ; @handle_ending_animation_teleport_in 01:5193
        clr.l   OB_VY(a2)
        move.b  #$16,OB_P20(a2)
        cmp.b   #$12,OB_P19(a2)
        bcs     so_continue
        bclr    #6,iy_08(a5)
        bset    #2,OB_FLAGS(a2)
        bra     so_continue

; ---------------------------------------------------------------------
; so_copy_phys - kopiuje 9 B parametrow fizyki (ldir 01:4938) do tmp_00..tmp_08 (kolejnosc bajtow SMS)
;   Wejscie : a0 = zrodlo w obrazie ROM;  Wyjscie : tmp_00-08 zapisane;  Niszczy: a0, a1
;   Dane: slowa LE: +0 przyspieszenie, +2 hamowanie, +4 wybieg, +6 (bajt hi = limit spadku w tmp_07), +8 animacja.
; ---------------------------------------------------------------------
so_copy_phys:
        lea     tmp(a5),a1
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        move.b  (a0)+,(a1)+
        rts

; ---------------------------------------------------------------------
; so_tempo_normal - zwykla fizyka: tempo muzyki bez przyspieszenia (oryginal kopiuje snd_music_saved_tick_tempo);
;   zdarzenie TEMPO 0 tylko po butach (znacznik sonic_tempo_fast). Niszczy: flagi.
; ---------------------------------------------------------------------
so_tempo_normal:
        tst.b   sonic_tempo_fast(a5)
        beq.s   .r
        clr.b   sonic_tempo_fast(a5)
        SNDTEMPO 0
.r:     rts

; ---------------------------------------------------------------------
; so_try_roll - @fn_try_to_roll 01:50C1: zacznij toczenie (na ziemi, nie w powietrzu, nie toczy sie)
;   Efekt: flaga b0; gdy jedzie (lo:sub != 0) dzwiek 6; iy_07 b2 = 1.  Niszczy: d0, flagi
; ---------------------------------------------------------------------
so_try_roll:
        btst    #2,OB_FLAGS(a2)
        bne.s   .r
        btst    #0,OB_FLAGS(a2)
        bne.s   .r
        btst    #7,OB_FLAGS(a2)
        beq.s   .r
        bset    #0,OB_FLAGS(a2)
        move.l  OB_VX(a2),d0
        lsl.l   #8,d0                           ; Z gdy lo:sub = 0
        beq.s   .ns
        SFX     6                               ; dzwiek toczenia
.ns:    bset    #2,iy_07(a5)
.r:     rts

; ---------------------------------------------------------------------
; so_enforce_dir - @fn_enforce_directional_input_suppression 01:568F (licznik tlumienia wejscia != 0)
;   Efekt: wejscie |= $0F (kierunki zwolnione), Vy = $0004, bez toczenia i bez powietrza.
; ---------------------------------------------------------------------
so_enforce_dir:
        or.b    #$0F,g_inputs_player_1(a5)
        move.w  #$0004,OB_VY(a2)                ; ld (sonic_vel_y),hl: lo = 4, hi = 0 (sub bez zmian)
        bclr    #0,OB_FLAGS(a2)
        bclr    #2,OB_FLAGS(a2)
        rts

; ---------------------------------------------------------------------
; so_look_up - @fn_camera_look_up 01:4EDD (tylko gdy stoi na ziemi)
;   anim $0C; offset kamery rosnie do $2D (ujemny: od razu +1). Niszczy: d0
; ---------------------------------------------------------------------
so_look_up:
        move.l  OB_VX(a2),d0
        lsl.l   #8,d0                           ; lo:sub
        bne.s   .r
        btst    #7,OB_FLAGS(a2)
        beq.s   .r
        move.b  #$0C,OB_P20(a2)
        move.w  g_camera_y_look_up_offset_px(a5),d0
        bmi.s   .inc                            ; bit 7,d: patrzy w dol -> od razu w gore
        cmp.w   #$002C,d0
        bhi.s   .r                              ; offset > $2C: koniec
.inc:   addq.w  #1,d0
        move.w  d0,g_camera_y_look_up_offset_px(a5)
.r:     rts

; ---------------------------------------------------------------------
; so_restore_look - @fn_restore_camera_look 01:4FD3 (gora nie wcisnieta, nie toczy sie): offset kamery -> 0 o 1
; ---------------------------------------------------------------------
so_restore_look:
        btst    #0,OB_FLAGS(a2)
        bne.s   .r
        move.w  g_camera_y_look_up_offset_px(a5),d0
        beq.s   .r
        bmi.s   .neg
        subq.w  #1,d0                           ; dec hl
        bra.s   .st
.neg:   addq.w  #1,d0                           ; inc hl
.st:    move.w  d0,g_camera_y_look_up_offset_px(a5)
.r:     rts

; ---------------------------------------------------------------------
; so_stun_anim - @fn_handle_damage_stun_animation_and_deactivation 01:51BC (iy_06 b6)
;   szerokosc $1C, anim $10; po zetknieciu z ziemia (Vy hi >= 0 i b7) koniec ogluszenia i Vx = 0
; ---------------------------------------------------------------------
so_stun_anim:
        move.b  #$1C,OB_W(a2)
        move.b  #$10,OB_P20(a2)
        btst    #7,OB_VY(a2)                    ; hi predkosci Y ujemny: wznosi sie -> ret
        bne.s   .r
        btst    #7,OB_FLAGS(a2)
        beq.s   .r
        bclr    #6,iy_06(a5)
        clr.l   OB_VX(a2)
.r:     rts

; ---------------------------------------------------------------------
; so_bubble_eat - @fn_handle_consuming_an_air_bubble 01:51DD (iy_08 b2): flagi &= $FA, anim $14, licznik, koniec
; ---------------------------------------------------------------------
so_bubble_eat:
        andi.b  #$FA,OB_FLAGS(a2)
        move.b  #$14,OB_P20(a2)
        subq.b  #1,g_sonic_consume_air_bubble_countdown_timer(a5)
        bne.s   .r
        bclr    #2,iy_08(a5)
.r:     rts

; ---------------------------------------------------------------------
; so_brake_sound - @fn_throttled_play_brake_sound_effect 01:51F3 (anim $0A): dzwiek 3 co $3C ticki, na ziemi
; ---------------------------------------------------------------------
so_brake_sound:
        tst.b   OB_P22(a2)
        bne.s   .r
        btst    #7,OB_FLAGS(a2)
        beq.s   .r
        SFX     3
        move.b  #$3C,OB_P22(a2)
.r:     rts
