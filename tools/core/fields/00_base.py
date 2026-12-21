# Fragment 00_base: KOMPLET zmiennych SMS RAM ($D200-$D3FB, rekord obiektow, pola pochodne)
# Zrodla: SonicA8-dev src/game/sms.inc, PORT_POLA/GRUPY z tools/m3_trace.py, adnotacje dezasemblacji
# (nazwy jak w dezasemblacji s1smsdisasm-gm). Wlasciciel: WP-R1. Typy zmienia tylko orkiestrator.
#
# Zasady typow (docs/plan-rdzen.md 2.1): u16 tylko dla pol uzywanych zawsze jako calosc (ld hl,(adr)) albo
# jawne lo/hi (alias _hi = offset+0, _lo = offset+1); gdy typ niepewny - "raw" i komentarz "TODO typ".
# Zmienne bez odpowiednika (VDP, rompage, stos, RAM sterownika dzwieku $DC00+, tablice przewijania $D100+)
# nie sa mapowane (docs/plan-rdzen.md 2.3).
#
# Uklad poziomu $C000-$CFFF (4096 B) jest osobnym buforem (layout_ptr), nie polem stanu.

# --- tablica sprite'ow i licznik: pola POCHODNE (liczone modelem hosta z listy drawables, plan 5.4) ---
D("g_sprite_table", 0xD000, "raw", 192, derive="sprites.table", uwaga="64 x 3 B (x, y, kafel)")

# --- flagi iy_00..iy_0D (grupa "flagi" D200-D20D) ---
F("iy_00", 0xD200, "u8")
F("g_last_rle_byte", 0xD201, "u8")
F("iy_02", 0xD202, "u8")
F("g_inputs_player_1", 0xD203, "u8", uwaga="b0 U b1 D b2 L b3 R b4 1 b5 1|2, aktywne zerem; b6-b7 = 1")
F("iy_04", 0xD204, "u8", uwaga="oryginal: nieuzywany")
F("iy_05_lvflag00", 0xD205, "u8", alias={"iy_05": 0}, uwaga="b1 demo, b2 pierscienie, b3 autoscroll, b4, b7")
F("iy_06_lvflag01", 0xD206, "u8", alias={"iy_06": 0})
F("iy_07_lvflag02", 0xD207, "u8", alias={"iy_07": 0})
F("iy_08_lvflag03", 0xD208, "u8", alias={"iy_08": 0})
F("iy_09", 0xD209, "u8")
D("g_sprite_count", 0xD20A, "u8", derive="sprites.count")
F("iy_0B_old_lvflag00_UNUSED", 0xD20B, "u8", alias={"iy_0B": 0})
F("iy_0C_old_lvflag01", 0xD20C, "u8", alias={"iy_0C": 0})
F("iy_0D", 0xD20D, "u8")

# --- tmp_00..tmp_09: pamiec robocza, aliasowanie bajt/slowo -> raw w kolejnosci bajtow SMS (decyzja R4) ---
F("tmp", 0xD20E, "raw", 10,
  alias={"tmp_00": 0, "tmp_01": 1, "tmp_02": 2, "tmp_03": 3, "tmp_04": 4,
         "tmp_05": 5, "tmp_06": 6, "tmp_07": 7, "tmp_08": 8, "tmp_09": 9},
  uwaga="slowa przez LDW_LE/STW_LE")

# --- D223..D23F: czas, paleta tabliczki, poziom ---
F("g_global_tick_counter", 0xD223, "u16")
F("g_unknown_UNUSED_D225", 0xD225, "raw", 6, uwaga="oryginal: nieuzywane (D225/D227/D229)")
F("g_SIG00b3_palette_addr", 0xD22B, "u16", uwaga="adres SMS")
F("g_SIG00b3_palettes_present", 0xD22F, "u8")
F("g_current_displayed_palette_0", 0xD230, "u16", uwaga="uzywane wylacznie jako slowo")
F("g_current_displayed_palette_1", 0xD232, "u16", uwaga="uzywane wylacznie jako slowo")
F("g_level_width", 0xD238, "u16")
F("g_level_height", 0xD23A, "u16")
D("g_next_avail_vdp_sprite_ptr", 0xD23C, "u16", derive="sprites.next_ptr")
F("g_level", 0xD23E, "u8")
F("g_next_bonus_level", 0xD23F, "u8")
F("g_sonic_x_speed_cap_subpx", 0xD240, "u16", uwaga="sub, lo")
F("g_sonic_y_jump_velocity", 0xD242, "u16", uwaga="sub, lo (hi = $FF)")
F("g_sonic_y_gravity_acceleration", 0xD244, "u16", uwaga="sub, lo")
F("g_lives", 0xD246, "u8")
F("g_water_irq_line_state", 0xD247, "u8")
F("g_water_onscreen_y", 0xD248, "u8")
F("g_level_tilemap_ptr", 0xD24F, "u16", uwaga="adres SMS")
F("g_vdp_scroll_x", 0xD251, "u8")
F("g_vdp_scroll_y", 0xD252, "u8")

# --- kamera (grupa "kamera" D257-D25E): przewijanie p24 = sub, lo, hi ---
F("g_level_scroll_tile_x", 0xD257, "u8")
F("g_level_scroll_tile_y", 0xD258, "u8")
F("g_level_scroll_x", 0xD259, "p24",
  alias={"g_level_scroll_x_pix_lo": 0, "g_level_scroll_x_pix_hi": 0, "g_level_scroll_x_sub": 2},
  uwaga="piksele.w (word = g_level_scroll_x_pix_lo), sub.b, 0.b")
F("g_level_scroll_y", 0xD25C, "p24",
  alias={"g_level_scroll_y_pix_lo": 0, "g_level_scroll_y_pix_hi": 0, "g_level_scroll_y_sub": 2})
F("g_camera_sonic_bounds_x0", 0xD25F, "u16")
F("g_camera_sonic_bounds_x1", 0xD261, "u16")
F("g_camera_sonic_bounds_y0", 0xD263, "u16")
F("g_camera_sonic_bounds_y1", 0xD265, "u16")
F("g_camera_sonic_bounds_x0_target", 0xD267, "u16")
F("g_camera_sonic_bounds_x1_target", 0xD269, "u16")
F("g_camera_sonic_bounds_y0_target", 0xD26B, "u16")
F("g_camera_sonic_bounds_y1_target", 0xD26D, "u16")
F("g_displayed_level_scroll_x_pix_lo", 0xD26F, "u16")
F("g_displayed_level_scroll_y_pix_lo", 0xD271, "u16")
F("g_level_limit_x0", 0xD273, "u16")
F("g_level_limit_x1", 0xD275, "u16")
F("g_level_limit_y0", 0xD277, "u16")
F("g_level_limit_y1", 0xD279, "u16")
F("g_level_camera_lock_towards_x", 0xD27B, "u16")
F("g_level_camera_lock_towards_y", 0xD27D, "u16")

# --- liczniki, tabliczka, timery (D27F-D2A3) ---
F("g_chaos_emeralds_collected", 0xD27F, "u8")
F("g_level_lives_collected", 0xD280, "u8")
F("g_special_stages_attempted", 0xD281, "u8")
F("g_special_stages_completed", 0xD282, "u8")
F("g_sonic_died_at_least_once", 0xD283, "u8")
F("g_continues", 0xD284, "u8")
F("g_special_stage_ring_bonus_mult_hi", 0xD285, "u8", alias={"g_special_stage_ring_bonus_mult_big_endian_hi": 0})
F("g_special_stage_ring_bonus_mult_lo", 0xD286, "u8", alias={"g_special_stage_ring_bonus_mult_big_endian_lo": 0})
F("g_level_restart_countdown_timer", 0xD287, "u8")
F("g_current_signpost", 0xD288, "u8")
F("g_signpost_tickdown_counter", 0xD289, "u8")
F("g_teleport_start_countdown_timer", 0xD28A, "u8")
F("g_chaos_emerald_music_countdown_timer", 0xD28B, "u8")
F("g_directional_input_suppression_timer", 0xD28C, "u8")
F("g_invincibility_countdown_timer", 0xD28D, "u8")
F("g_sonic_jump_countdown_timer", 0xD28E, "u8")
F("g_new_sonic_sprite_ptr", 0xD28F, "u16", uwaga="adres SMS grafiki klatki Sonica")
F("g_old_sonic_sprite_ptr", 0xD291, "u16")
F("g_new_ring_tiles_ptr", 0xD293, "u16", uwaga="adres SMS")
F("g_old_ring_tiles_ptr", 0xD295, "u16")
F("g_ring_tile_index", 0xD297, "u8")
F("g_ring_tile_subtimer_index", 0xD298, "u8")
F("g_sonic_bored_anim_countup_timer", 0xD299, "u16")
F("g_sonic_underwater_countup_timer", 0xD29B, "u16")
F("g_y_oscillate_baseline_current", 0xD29D, "u16", uwaga="sub, lo")
F("g_y_oscillate_baseline_target", 0xD29F, "u16")
F("g_y_oscillate", 0xD2A1, "p24", alias={"g_y_oscillate_sub": 2, "g_y_oscillate_pix": 0},
  uwaga="sub, pix lo, pix hi (kolysanie kamery Y)")
F("g_palette_cycle_tick_remain", 0xD2A4, "u8")
F("g_palette_cycle_tick_period", 0xD2A5, "u8")
F("g_palette_cycle_index", 0xD2A6, "u8")
F("g_palette_cycle_length", 0xD2A7, "u8")
F("g_palette_cycle_baseptr", 0xD2A8, "u16", uwaga="adres SMS")
F("g_rings_BCD", 0xD2AA, "u8")
F("g_screen_tile_replace_x", 0xD2AB, "u16", alias={"g_screen_tile_replace_x_hi": 0, "g_screen_tile_replace_x_lo": 1},
  uwaga="hi b7 = 1: brak lat; IRQ ustawia hi = $FF")
F("g_screen_tile_replace_y", 0xD2AD, "u16")
F("g_screen_tile_replace_data_ptr", 0xD2AF, "u16", uwaga="adres SMS")
F("g_pal_flash_countdown_timer", 0xD2B1, "u8")
F("g_pal_flash_idx", 0xD2B2, "u8")
F("g_pal_flash_color_value", 0xD2B3, "u8")
D("g_prev_sprite_count", 0xD2B4, "u8", derive="sprites.prev_count")
F("g_demo_next_input_relptr", 0xD2B5, "u16")
F("g_camera_y_look_up_offset_px", 0xD2B7, "u16")
F("g_sonic_flags_copy", 0xD2B9, "u8")
F("g_score_BCD", 0xD2BA, "raw", 4, uwaga="BCD, w SMS juz big-endian (D2BA najstarszy)")
F("g_HUD_FFstr_buf", 0xD2BE, "raw", 16, uwaga="tekst HUD (kafle, $FF = koniec); D2BE-D2CD")
F("g_time_mins", 0xD2CE, "u8")
F("g_time_secs_BCD", 0xD2CF, "u8")
F("g_time_subsecs", 0xD2D0, "u8")
F("g_current_music", 0xD2D2, "u8", uwaga="numer grajacego utworu (rst $18); ustawia kolejka audio")
F("g_next_level_override_target", 0xD2D3, "u8")
F("g_tile_flags_index", 0xD2D4, "u8")
F("g_teleport_spec_dest_ptr", 0xD2D5, "u16", uwaga="adres SMS")
F("g_random_seed", 0xD2D7, "u16")
F("g_UNUSED_last_sonic_ground_y", 0xD2D9, "u16")
F("g_water_level_onscreen_y", 0xD2DB, "u8")
F("g_water_level_y", 0xD2DC, "u16")
F("g_frontmost_sprite_table_offs", 0xD2DE, "u8")
F("g_sonic_prev_anim_idx", 0xD2DF, "u8")
F("g_sonic_x_speed_dependent_anim_subframe", 0xD2E0, "u8")
F("g_special_stage_round_bumper_cooldown_timer", 0xD2E1, "u8")
F("g_special_stage_round_bumper_anim_sprite_x", 0xD2E2, "u16")
F("g_special_stage_round_bumper_anim_sprite_y", 0xD2E4, "u16")
F("g_sonic_bounce_vel_y", 0xD2E6, "p24", alias={"g_sonic_bounce_vel_y_sub": 2, "g_sonic_bounce_vel_y_pix": 0},
  uwaga="sub, lo, hi")
F("g_lightning_timer", 0xD2E9, "u16")
F("g_boss_hits_taken", 0xD2EC, "u8")
F("g_boss_death_next_explosion_countdown_timer", 0xD2ED, "u8")
F("g_boss_death_explosions_done_then_countup_timer", 0xD2EE, "u8")
F("g_object_count", 0xD2F2, "u8")
F("g_invincibility_sparkle_position_buffer_0", 0xD2F3, "raw", 4, uwaga="TODO typ (2 slowa: x, y iskry)")
F("g_invincibility_sparkle_position_buffer_1", 0xD2F7, "raw", 4, uwaga="TODO typ (2 slowa: x, y iskry)")
F("g_sonic_consume_air_bubble_countdown_timer", 0xD2FB, "u8")
F("g_level_music", 0xD2FC, "u8")
F("g_next_life_bonus_10000s_BCD", 0xD2FD, "u8")
F("g_good_ending_emerald_anim_countdown_timer", 0xD2FE, "u8")
F("g_ending_special_bonus_BCD_big_endian", 0xD2FF, "raw", 3, uwaga="BCD")
F("g_sonic_sprite_index_override", 0xD302, "u8")
F("g_level_lives_collected_mask", 0xD305, "raw", 6, uwaga="bit poziomu: monitor zycia zebrany")
F("g_level_has_emerald_mask", 0xD30B, "raw", 6)
F("g_level_has_checkpoint_mask", 0xD311, "raw", 6)
F("g_level_button_toggled_on_mask", 0xD317, "raw", 6)
F("g_ring_sparkle_sprite_x", 0xD31D, "u16", uwaga="x iskry pierscienia (slowo; SMS: adres nieparzysty)")
F("g_ring_sparkle_sprite_y", 0xD31F, "u16")
F("g_ring_sparkle_sprite_countdown_timer", 0xD321, "u8")
F("g_credits_sprites", 0xD322, "raw", 12)
F("g_per_level_checkpoint_positions", 0xD32E, "raw", 38, uwaga="2 B na poziom (x, y w blokach); TODO typ")
F("g_level_header_copy", 0xD354, "raw", 40, uwaga="kopia naglowka poziomu $28 B (czytana makrami LE tylko przy starcie)")
F("g_object_ptrs", 0xD37C, "objptr", 32, alias={"g_active_object_ptrs": 2},
  uwaga="adres rekordu SMS albo 0 -> natywnie offset rekordu wzgledem a5 albo 0")
F("g_temporary_palette_buffer", 0xD3BC, "raw", 32)

# --- efekt zgloszony w ticku (referencja wpisuje go w Lua; pochodna z kolejki audio_events) ---
D("g_sfx_req_TEST", 0xDBFF, "u8", derive="audio.sfx_tick", uwaga="$FF = brak efektu w ticku")

# --- rekord obiektu: 26 B SMS -> 32 B natywnie (docs/plan-rdzen.md 2.2) ---
# (nazwa, offset SMS, offset natywny, typ, n)
OBJ_FIELDS = [
    ("TYPE", 0, 0, "u8", 1),
    ("FLAGS", 24, 1, "u8", 1),
    ("W", 13, 2, "u8", 1),
    ("H", 14, 3, "u8", 1),
    ("X", 1, 4, "p24", 1),
    ("Y", 4, 8, "p24", 1),
    ("VX", 7, 12, "p24", 1),
    ("VY", 10, 16, "p24", 1),
    ("SPRITE", 15, 20, "u16", 1),
    ("P17", 17, 22, "u8", 1),
    ("P18", 18, 23, "u8", 1),
    ("P19", 19, 24, "u8", 1),
    ("P20", 20, 25, "u8", 1),
    ("P21", 21, 26, "u8", 1),
    ("P22", 22, 27, "u8", 1),
    ("P23", 23, 28, "u8", 1),
    ("P25", 25, 29, "u8", 1),
]
# aliasy Sonica (slot 0): nazwa -> (pole rekordu, +bajty natywne); sonic_x = piksele.w, sub = +2
SONIC_ALIASES = {
    "sonic_type": ("TYPE", 0),
    "sonic_x": ("X", 0), "sonic_x_hi": ("X", 0), "sonic_x_lo": ("X", 1), "sonic_x_sub": ("X", 2),
    "sonic_y": ("Y", 0), "sonic_y_hi": ("Y", 0), "sonic_y_lo": ("Y", 1), "sonic_y_sub": ("Y", 2),
    "sonic_vel_x": ("VX", 0), "sonic_vel_x_hi": ("VX", 0), "sonic_vel_x_lo": ("VX", 1), "sonic_vel_x_sub": ("VX", 2),
    "sonic_vel_y": ("VY", 0), "sonic_vel_y_hi": ("VY", 0), "sonic_vel_y_lo": ("VY", 1), "sonic_vel_y_sub": ("VY", 2),
    "sonic_width_ix_13": ("W", 0), "sonic_size_x": ("W", 0),
    "sonic_height_ix_14": ("H", 0), "sonic_size_y": ("H", 0),
    "sonic_spritemap_ix_15": ("SPRITE", 0),
    "sonic_anim_ptr_ix_17": ("P17", 0),               # slowo LE (P17 = lo, P18 = hi) - LDW_LE
    "sonic_anim_sprite_subindex_ix_19": ("P19", 0),
    "sonic_anim_index_ix_20": ("P20", 0),
    "sonic_speed_shoes_ix_21": ("P21", 0), "sonic_speed_shoes_countdown_timer_ix_21": ("P21", 0),
    "sonic_brake_sound_cooldown_timer_ix_22": ("P22", 0),
    "sonic_ix_23": ("P23", 0),
    "sonic_flags_ix_24": ("FLAGS", 0),
}
REC("object_list", 0xD3FC, 32, 26, 32, OBJ_FIELDS, slot_aliases=SONIC_ALIASES,
    uwaga="32 sloty, slot 0 = Sonic; sloty nie sa czyszczone przy spawnie (pola prywatne w kolejnosci bajtow SMS)")
