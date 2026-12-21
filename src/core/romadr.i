; ---------------------------------------------------------------------
; romadr.i - adresy SMS danych ROM-u czytanych przez WP-R2 (poziom, paleta, czas, pierscienie, demo)
; Adresy "bank 0/1 pod adresem SMS" (okno core_rom.bin, a4 + adres); odczyt: lea ADRES(a4),aN albo
; (a4,dn.w). Wszystkie < $8000, wiec dozwolone jako przesuniecie 16-bitowe ze znakiem.
; Zrodlo: dezasemblacja SMS (tylko odnosniki; tu same liczby adresow, bez tresci danych).
; ---------------------------------------------------------------------

ROM_PAL_PTRS            equ $627C       ; LUT_base_PAL3s 01:627C - wskazniki palet startowych (word LE x indeks)
ROM_PAL_CYCLES          equ $628C       ; LUT_PAL1_cycles 01:628C - wskazniki cykli palety (word LE x indeks)
ROM_RING_MAP            equ $23F9       ; LUT_ring_tile_index_map 00:23F9 - 6 bajtow (klatka pierscienia)
ROM_TIME_NORMAL         equ $23FF       ; LUT_normal_stage_start_time 00:23FF - 3 bajty (min, sek BCD, subsek)
ROM_TIME_CHECKPOINT     equ $2402       ; LUT_bonus_stage_time_limits 00:2402 - czas po punkcie kontrolnym
ROM_TIME_BONUS_TAB      equ $2405       ; LUT_bonus_stage_time_limits_offs_01 00:2405 - 3 B na etap specjalny
ROM_DEMO_INPUTS         equ $1BC6       ; ARRAY_demo_inputs 00:1BC6 - bajt wejscia co 32 ticki
RING_ART_BASE           equ $7CF0       ; grafika pierscienia 0B:7CF0 - klatka k pod $7CF0 + k * $80
TILEREPLACE_RING        equ $595D       ; TILEREPLACE_ring_blanking 01:595D - lata "zebrany pierscien"

; --- bity rs_flags (render_state, plan 4.2) - wspolne dla irq.s, step.s, rings.s, palette.s ---
RSF_ON                  equ $0001       ; b0 obraz wlaczony (00:1E69, kasowany przy starcie poziomu)
RSF_PALETTE             equ $0002       ; b1 paleta zmieniona (rs_palette)
RSF_RING                equ $0004       ; b2 klatka pierscienia zmieniona (rs_ring_frame)
RSF_SONIC               equ $0008       ; b3 grafika Sonica zmieniona (R4a)
RSF_PATCH               equ $0010       ; b4 lata waznosci (rs_patch_*)
RSF_ARTSET              equ $0020       ; b5 zestaw grafiki zmieniony (start poziomu, tabliczka)
RSF_ICON                equ $0040       ; b6 zdarzenie ikony monitora
RSF_CLEAR_TICK          equ $0001       ; maska zachowana na poczatku ticku (tylko b0): reszta to zdarzenia ticku

CHECKPOINT_POS_SMS equ $D32E            ; g_per_level_checkpoint_positions (adres SMS)
HDR_COPY_START_SMS equ $D361            ; g_level_header_copy ($D354) + $0D = pozycja startowa

; --- mapy sprite'ow (WP-R6): zakresy adresow SMS wybierajace "art" drawable (sprite_model / platforma) ---
MAP_SONIC_LO            equ $591D       ; mapy klatek Sonica $591D-$5B08 (kafle $B4-$BF = art 1)
MAP_SONIC_HI            equ $5B09       ; pierwszy adres za mapami Sonica
MAP_RINGS_LO            equ $7C29       ; rozsypane pierscienie $7C29-$7C3A (kafle klatki Sonica = art 1)
MAP_RINGS_HI            equ $7C3B
MAP_GEM_LO              equ $5F10       ; obraz szmaragdu $5F10-$5F16 (kafle $5C-$5F = art 2)
MAP_GEM_HI              equ $5F17
MAP_END_GEM_LO          equ $BFF1       ; obraz szmaragdu dobrego konca $BFF1-$BFF7 (SPRTAB_end_chaos_emerald 02:BFF1: te same kafle $5C $5E = art 2)
MAP_END_GEM_HI          equ $BFF8
OBJ_TYPE_COUNT          equ 86          ; liczba typow obiektow (LUT_object_functions 00:2AF6 / granice aktywacji)
