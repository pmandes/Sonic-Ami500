; ---------------------------------------------------------------------
; boss.i - stale wspolnej mechaniki bossow, kapsuly i zwierzat (E1; boss.s, objs_ghz.s i obiekty bossow innych stref)
;
; Adresy SMS danych ROM-u (bank 1, obraz core_rom pod adresem SMS; odczyt: lea ADRES(a4),aN albo (a4,dn.w), adresy < $8000).
; Zrodlo: dezasemblacja SMS (tylko odnosniki; tu same liczby adresow, bez tresci danych).
; ---------------------------------------------------------------------

; --- tablice bossa GHZ3 (objfunc_12_GHZ_boss 01:700C) ---
ROM_G3B_YVEL            equ $7261       ; LUT_GHZ3boss_y_velocities: 64 B (Vy sub, ze znakiem)
ROM_G3B_SEQ1            equ $72A1       ; LUT_GHZ3boss_seq_01_fly_high_left
ROM_G3B_SEQ2            equ $72A4       ; seq_02_fly_high_right
ROM_G3B_SEQ3            equ $72A7       ; seq_03_lowering_on_left
ROM_G3B_SEQ5            equ $72AA       ; seq_05_lowering_on_right
ROM_G3B_SEQ9            equ $72AD       ; seq_09_rise_up_off_screen
ROM_G3B_SEQZR           equ $72B0       ; seq_wait_then_zip_low_towards_right
ROM_G3B_SEQZL           equ $72BC       ; seq_wait_then_zip_low_towards_left
ROM_G3B_DIR             equ $72C8       ; LUT_GHZ3boss_spr_dir_tab (0 = w lewo, 2 = w prawo; indeks = numer stanu)
ROM_G3B_FACEL           equ $72F8       ; SPRTAB_GHZ3boss_facing_left
ROM_G3B_FACER           equ $730A       ; SPRTAB_GHZ3boss_facing_right
ROM_PAL2_BOSS           equ $731C       ; PAL2_boss (paleta sprite'ow bossa; wspolna dla wszystkich bossow)
ROM_BOSS_FLYOUT         equ $7922       ; SPRTAB_boss_generic_fly_out (mapy bossa: ruch, smierc, odlot; baza dla tmp_08)

; --- kapsula zwierzat (objfunc_25_animal_capsule 01:732C) ---
ROM_CAP_PROFILE         equ $750E       ; profil gornej krawedzi kapsuly (32 B)
ROM_CAP_BLINK           equ $752E       ; SPRITEMAP_animal_capsule_blink
ROM_CAP_NORMAL          equ $7540       ; SPRITEMAP_animal_capsule_normal
ROM_CAP_PRESSED         equ $7552       ; SPRITEMAP_animal_capsule_pressed
ROM_CAP_PATCH           equ $7564       ; lata kafli kapsuly nienaruszonej: 2 x 12 B (x.w, y.w, 4 x (kafel, atrybut))
ROM_CAP_PATCHB          equ $757C       ; lata kapsuly uszkodzonej

; --- zwierzeta ($23, $24) ---
ROM_AN1_ANIM_GHZ        equ $7629       ; animal_1_anim_GHZ
ROM_AN1_ANIM_LAB        equ $762E       ; animal_1_anim_LAB
ROM_AN1_ANIM_OTH        equ $7633       ; animal_1_anim_others
ROM_AN1_MAPS            equ $7638       ; SPRITEMAP_animal_1 (baza map, klatka * 18)
ROM_AN0_GND_GHZ         equ $7752       ; SPRITEMAP_animal_0_on_ground_GHZ ($776D BRI, $7788 JUN, $77A3 others)
ROM_AN0_AIR_GHZ         equ $7760       ; SPRITEMAP_animal_0_airborne_GHZ  ($777B BRI, $7796 JUN, $77B1 others)

; --- rodzaje grafiki ladowanej w funkcji obiektu (art_load_common, d0.b) ---
ARTK_BOSS               equ 0           ; ART_09_AEB1: boss GHZ3 i JUN3                (rs_art_set 2)
ARTK_CAPS               equ 1           ; ART_0C_DA28: zwierzeta i kapsula (po bossie)  (rs_art_set 3)
ARTK_BOSS3              equ 2           ; ART_0C_E508: boss BRI3 i LAB3                (rs_art_set 2)
ARTK_ROBO               equ 3           ; ART_0C_EF3F: Robotnik (SBZ3 scenka, boss SCR) (rs_art_set 2, jak boss)
