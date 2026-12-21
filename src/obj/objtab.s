; =====================================================================
; objtab.s - tablica funkcji obiektow i funkcja pustego typu - WP-R6
;
; Oryginal: LUT_object_functions 00:2AF6 (86 slow). Granice aktywacji (00:2BA2, 86 x 8 B) NIE sa tu: leza w
; core_tabs.bin (TABS_BOUNDS, slowa BE: L, R, T, B) i czyta je obj_activate (dispatch.s) przez nat_tabs_ptr.
;
; Tablica funkcji miedzy modulami jako dc.l (plan 3.3): indeks = typ obiektu 0-85 ($FF = slot wolny, nie wolany).
; Wpis wskazuje funkcje obiektu z objs_*.s (R7a-e) albo obj_none (typ nieosiagalny - licznik dbg_todo,
; id 180). Kolejnosc wykonania slotow nie zalezy od tej tablicy (Sonic jest wykonywany ostatni - obj_run_all).
; Typ 0 = Sonic (sonic_objfunc, sonic.s). Typy GHZ1: $01 $02 $03 $05 $07 $08 $09 $0A $0B $0D $0E $0F $10 $50 $51 $55.
; Typy $4D i $4F to ENTRY_RESET w oryginale (nieosiagalne) = obj_none; kazdy pozostaly typ ma wlasna etykiete w pliku strefy
; (src/obj/objs_{ghz,ss,bri,jun,lab,sbz,sky,end}.s, zaslepka TODO $400 + typ; rejestr id w docs/harness-rdzenia.md).
; Funkcja obiektu: wejscie a2 = rekord (IX), a5, a4; konczy sie rts; ruch i rysowanie robi dyspozytor (dispatch.s).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    obj_func_table
        xdef    obj_none
        xref    sonic_objfunc                   ; sonic.s (WP-R4a)
        xref    obj_01_mon_rings              ; objs_mon.s
        xref    obj_02_mon_shoes              ; objs_mon.s
        xref    obj_03_mon_life               ; objs_mon.s
        xref    obj_04_mon_shield             ; objs_mon.s
        xref    obj_05_mon_invinc             ; objs_mon.s
        xref    obj_06_emerald                ; objs_mon.s
        xref    obj_07_signpost               ; objs_sign.s
        xref    obj_08_crabmeat               ; objs_c.s
        xref    obj_09_swing                  ; objs_b.s
        xref    obj_0A_explosion              ; objs_a.s
        xref    obj_0B_falling                ; objs_b.s
        xref    obj_0C_platform_fall_on_touch ; objs_jun.s
        xref    obj_0D_fireball               ; objs_c.s
        xref    obj_0E_buzz                   ; objs_c.s
        xref    obj_0F_horiz                  ; objs_b.s
        xref    obj_10_motobug                ; objs_a.s
        xref    obj_11_badnik_newtron         ; objs_jun.s
        xref    obj_12_GHZ_boss               ; objs_ghz.s
        xref    obj_13_level_change_corridor  ; objs_sbz.s
        xref    obj_14_SCR_flamer_firing_right; objs_sbz.s
        xref    obj_15_SCR_flamer_firing_left ; objs_sbz.s
        xref    obj_16_SCR_ceiling_flamer     ; objs_sbz.s
        xref    obj_17_SCR_door_open_on_left  ; objs_sbz.s
        xref    obj_18_SCR_door_open_on_right ; objs_sbz.s
        xref    obj_19_SCR_door_open_on_both_sides; objs_sbz.s
        xref    obj_1A_SCR_zapper             ; objs_sbz.s
        xref    obj_1B_badnik_ballhog         ; objs_sbz.s
        xref    obj_1C_badnik_ballhog_bomb    ; objs_sbz.s
        xref    obj_1D_floorbutton            ; objs_lab.s
        xref    obj_1E_SCR_door_from_button   ; objs_sbz.s
        xref    obj_1F_badnik_caterkiller     ; objs_sbz.s
        xref    obj_20_air_bubble             ; objs_lab.s
        xref    obj_21_special_stage_bouncer  ; objs_ss.s
        xref    obj_22_SCR_boss               ; objs_sbz.s
        xref    obj_23_animal_0               ; objs_ghz.s
        xref    obj_24_animal_1               ; objs_ghz.s
        xref    obj_25_animal_capsule         ; objs_ghz.s
        xref    obj_26_badnik_chopper         ; objs_bri.s
        xref    obj_27_platform_downwards_tall; objs_jun.s
        xref    obj_28_platform_downwards_wide; objs_jun.s
        xref    obj_29_log                    ; objs_jun.s
        xref    obj_2A_LAB3_boss_rocket_puff  ; objs_lab.s
        xref    obj_2B_JUN3_boss_bomb         ; objs_jun.s
        xref    obj_2C_JUN3_boss              ; objs_jun.s
        xref    obj_2D_badnik_spikeses        ; objs_bri.s
        xref    obj_2E_falling_bridge_piece   ; objs_bri.s
        xref    obj_2F_LAB3_boss_rocket       ; objs_lab.s
        xref    obj_30_moving_cloud           ; objs_sky.s
        xref    obj_31_SKY2_propeller         ; objs_sky.s
        xref    obj_32_badnik_bomb            ; objs_sky.s
        xref    obj_33_SKY2_cannon            ; objs_sky.s
        xref    obj_34_SKY2_cannon_shell      ; objs_sky.s
        xref    obj_35_badnik_orbinaut        ; objs_lab.s
        xref    obj_36_badnik_orbinaut_ejected_ball; objs_lab.s
        xref    obj_37_SKY2_turning_gun       ; objs_sky.s
        xref    obj_38_SKY_platform_right     ; objs_sky.s
        xref    obj_39_SKY2_spike_wall_right  ; objs_sky.s
        xref    obj_3A_SKY_fixed_gun          ; objs_sky.s
        xref    obj_3B_platform_y_oscillate   ; objs_bri.s
        xref    obj_3C_badnik_jaws            ; objs_lab.s
        xref    obj_3D_spinning_spike_ball    ; objs_lab.s
        xref    obj_3E_giant_spear            ; objs_lab.s
        xref    obj_3F_fireball_gargoyle      ; objs_lab.s
        xref    obj_40_waterline              ; objs_lab.s
        xref    obj_41_air_bubble_spawner     ; objs_lab.s
        xref    obj_42_small_bubble           ; objs_lab.s
        xref    obj_43_nothing_UNUSED_MAYBE   ; objs_lab.s
        xref    obj_44_badnik_burrobot        ; objs_lab.s
        xref    obj_45_LAB_float_up_platform  ; objs_lab.s
        xref    obj_46_SKY3_vertical_zappers  ; objs_sky.s
        xref    obj_47_SKY3_electric_ball     ; objs_sky.s
        xref    obj_48_BRI3_boss              ; objs_bri.s
        xref    obj_49_LAB3_boss              ; objs_lab.s
        xref    obj_4A_SKY3_boss              ; objs_sky.s
        xref    obj_4B_pit_thrower            ; objs_mon.s
        xref    obj_4C_flipper                ; objs_ss.s
        xref    obj_4E_seesaw                 ; objs_bri.s
        xref    obj_50_flower                 ; objs_flw.s
        xref    obj_51_mon_checkpoint         ; objs_mon.s
        xref    obj_52_mon_continue           ; objs_mon.s
        xref    obj_53_end_controller_start   ; objs_end.s
        xref    obj_54_end_controller_good_ending_chaos_emeralds; objs_end.s
        xref    obj_55_rings                  ; objs_a.s

        section code,code

; ---------------------------------------------------------------------
; obj_none - funkcja typu bez przekladu (zaslepka; tylko $4D, $4F i typy >= $56 z tablicy)
;   Wejscie : a2 = rekord obiektu, a5
;   Wyjscie : bez zmian stanu rekordu; dbg_todo + 1, dbg_todo_id = 180
;   Niszczy : flagi
;   Oryginal: ENTRY_RESET (typy $4D, $4F - restart maszyny, w grze nieosiagalne)
; ---------------------------------------------------------------------
obj_none:
        TODO    180
        rts

        section data,data
        even
; ---------------------------------------------------------------------
; obj_func_table - 86 x dc.l, indeks = typ obiektu (LUT_object_functions 00:2AF6)
; ---------------------------------------------------------------------
obj_func_table:
        dc.l    sonic_objfunc                   ; $00 Sonic
        dc.l    obj_01_mon_rings                ; $01 monitor: +10 pierscieni
        dc.l    obj_02_mon_shoes                ; $02 monitor: buty
        dc.l    obj_03_mon_life                 ; $03 monitor: zycie
        dc.l    obj_04_mon_shield               ; $04 monitor: tarcza
        dc.l    obj_05_mon_invinc               ; $05 monitor: niesmiertelnosc
        dc.l    obj_06_emerald                  ; $06 szmaragd chaosu
        dc.l    obj_07_signpost                 ; $07 tabliczka konca aktu
        dc.l    obj_08_crabmeat                 ; $08 Crabmeat
        dc.l    obj_09_swing                    ; $09 platforma-wahadlo
        dc.l    obj_0A_explosion                ; $0A eksplozja
        dc.l    obj_0B_falling                  ; $0B platforma opadajaca
        dc.l    obj_0C_platform_fall_on_touch   ; $0C platform_fall_on_touch
        dc.l    obj_0D_fireball                 ; $0D kula ognia
        dc.l    obj_0E_buzz                     ; $0E Buzz Bomber
        dc.l    obj_0F_horiz                    ; $0F platforma pozioma
        dc.l    obj_10_motobug                  ; $10 Motobug
        dc.l    obj_11_badnik_newtron           ; $11 badnik_newtron
        dc.l    obj_12_GHZ_boss                 ; $12 GHZ_boss
        dc.l    obj_13_level_change_corridor    ; $13 level_change_corridor
        dc.l    obj_14_SCR_flamer_firing_right  ; $14 SCR_flamer_firing_right
        dc.l    obj_15_SCR_flamer_firing_left   ; $15 SCR_flamer_firing_left
        dc.l    obj_16_SCR_ceiling_flamer       ; $16 SCR_ceiling_flamer
        dc.l    obj_17_SCR_door_open_on_left    ; $17 SCR_door_open_on_left
        dc.l    obj_18_SCR_door_open_on_right   ; $18 SCR_door_open_on_right
        dc.l    obj_19_SCR_door_open_on_both_sides; $19 SCR_door_open_on_both_sides
        dc.l    obj_1A_SCR_zapper               ; $1A SCR_zapper
        dc.l    obj_1B_badnik_ballhog           ; $1B badnik_ballhog
        dc.l    obj_1C_badnik_ballhog_bomb      ; $1C badnik_ballhog_bomb
        dc.l    obj_1D_floorbutton              ; $1D floorbutton
        dc.l    obj_1E_SCR_door_from_button     ; $1E SCR_door_from_button
        dc.l    obj_1F_badnik_caterkiller       ; $1F badnik_caterkiller
        dc.l    obj_20_air_bubble               ; $20 air_bubble
        dc.l    obj_21_special_stage_bouncer    ; $21 special_stage_bouncer
        dc.l    obj_22_SCR_boss                 ; $22 SCR_boss
        dc.l    obj_23_animal_0                 ; $23 animal_0
        dc.l    obj_24_animal_1                 ; $24 animal_1
        dc.l    obj_25_animal_capsule           ; $25 animal_capsule
        dc.l    obj_26_badnik_chopper           ; $26 badnik_chopper
        dc.l    obj_27_platform_downwards_tall  ; $27 platform_downwards_tall
        dc.l    obj_28_platform_downwards_wide  ; $28 platform_downwards_wide
        dc.l    obj_29_log                      ; $29 log
        dc.l    obj_2A_LAB3_boss_rocket_puff    ; $2A LAB3_boss_rocket_puff
        dc.l    obj_2B_JUN3_boss_bomb           ; $2B JUN3_boss_bomb
        dc.l    obj_2C_JUN3_boss                ; $2C JUN3_boss
        dc.l    obj_2D_badnik_spikeses          ; $2D badnik_spikeses
        dc.l    obj_2E_falling_bridge_piece     ; $2E falling_bridge_piece
        dc.l    obj_2F_LAB3_boss_rocket         ; $2F LAB3_boss_rocket
        dc.l    obj_30_moving_cloud             ; $30 moving_cloud
        dc.l    obj_31_SKY2_propeller           ; $31 SKY2_propeller
        dc.l    obj_32_badnik_bomb              ; $32 badnik_bomb
        dc.l    obj_33_SKY2_cannon              ; $33 SKY2_cannon
        dc.l    obj_34_SKY2_cannon_shell        ; $34 SKY2_cannon_shell
        dc.l    obj_35_badnik_orbinaut          ; $35 badnik_orbinaut
        dc.l    obj_36_badnik_orbinaut_ejected_ball; $36 badnik_orbinaut_ejected_ball
        dc.l    obj_37_SKY2_turning_gun         ; $37 SKY2_turning_gun
        dc.l    obj_38_SKY_platform_right       ; $38 SKY_platform_right
        dc.l    obj_39_SKY2_spike_wall_right    ; $39 SKY2_spike_wall_right
        dc.l    obj_3A_SKY_fixed_gun            ; $3A SKY_fixed_gun
        dc.l    obj_3B_platform_y_oscillate     ; $3B platform_y_oscillate
        dc.l    obj_3C_badnik_jaws              ; $3C badnik_jaws
        dc.l    obj_3D_spinning_spike_ball      ; $3D spinning_spike_ball
        dc.l    obj_3E_giant_spear              ; $3E giant_spear
        dc.l    obj_3F_fireball_gargoyle        ; $3F fireball_gargoyle
        dc.l    obj_40_waterline                ; $40 waterline
        dc.l    obj_41_air_bubble_spawner       ; $41 air_bubble_spawner
        dc.l    obj_42_small_bubble             ; $42 small_bubble
        dc.l    obj_43_nothing_UNUSED_MAYBE     ; $43 nothing_UNUSED_MAYBE
        dc.l    obj_44_badnik_burrobot          ; $44 badnik_burrobot
        dc.l    obj_45_LAB_float_up_platform    ; $45 LAB_float_up_platform
        dc.l    obj_46_SKY3_vertical_zappers    ; $46 SKY3_vertical_zappers
        dc.l    obj_47_SKY3_electric_ball       ; $47 SKY3_electric_ball
        dc.l    obj_48_BRI3_boss                ; $48 BRI3_boss
        dc.l    obj_49_LAB3_boss                ; $49 LAB3_boss
        dc.l    obj_4A_SKY3_boss                ; $4A SKY3_boss
        dc.l    obj_4B_pit_thrower              ; $4B pulapka GHZ2
        dc.l    obj_4C_flipper                  ; $4C flipper
        dc.l    obj_none                        ; $4D ENTRY_RESET w oryginale (nieosiagalny)
        dc.l    obj_4E_seesaw                   ; $4E seesaw
        dc.l    obj_none                        ; $4F ENTRY_RESET w oryginale (nieosiagalny)
        dc.l    obj_50_flower                   ; $50 kwiaty
        dc.l    obj_51_mon_checkpoint           ; $51 monitor: punkt kontrolny
        dc.l    obj_52_mon_continue             ; $52 monitor: kontynuacja
        dc.l    obj_53_end_controller_start     ; $53 end_controller_start
        dc.l    obj_54_end_controller_good_ending_chaos_emeralds; $54 end_controller_good_ending_chaos_emeralds
        dc.l    obj_55_rings                    ; $55 rozsypane pierscienie
