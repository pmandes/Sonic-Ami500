; =====================================================================
; camera.s - kamera i przewijanie (WP-R5, docs/plan-rdzen.md 1.2 pkt 10-11, 1.3 wiersz "Kamera")
;
; Przeklad z Z80 (SMS, Sonic the Hedgehog) na 68000. Adresy w notacji dezasemblacji bank:adres.
;
;   cam_tick          - czesc draw_HUD_sprites 00:2E96-00:2EDF: domyslne cele okna kamery,
;                       adjust_camera_for_when_sonic_is_alive 00:2F66-00:3119 (gdy Sonic zyje),
;                       zerowanie celow okna
;   scroll_update     - update_active_scroll_pos_and_ptrs 00:063E-00:06BC + publikacja rs_cam_x/y
;   scroll_tiles_tmp  - jedyne skutki load_scroll_tile_list_buffers 00:06BD (tmp_00, tmp_02)
;   scroll_step       - scroll_update + scroll_tiles_tmp: tak wola je step.s (plan 1.2 pkt 11)
;
; Konwencja przekladu (plan 3.1): a5 = baza stanu, a4 = baza obrazu ROM (tu nieuzywane), a2 (IX) nietkniety.
; Procedury wewnetrzne niszcza d0-d7/a0-a1 (kazdy naglowek podaje szczegoly). Brak a6.
; Rejestr roboczy d7.b = kopia iy_05 (flagi poziomu) w calym adjust_camera.
;
; Zachowanie wierne oryginalowi: maks. 8 px/tick (7 przy kolysaniu), kamera widzi pozycje Sonica z
; POPRZEDNIEGO ticku (cam_tick biegnie przed obiektami i Sonikiem), cele okna ustawione przez obiekty
; w ticku n obowiazuja w ticku n+1 (cam_tick zeruje je na koncu). Blokada X (tabliczka) = lock_towards_x.
; Poza GHZ1 (zaslepki TODO): kolysanie kamery Y (iy_05 b6, id 115), pozostale strefy flag blokow (id 116).
; Autoscroll i zapadka (iy_05 b3/b4/b7 w petli ticku, plan 1.2 pkt 7) nalezy do step.s; tu obslugiwane
; tylko ich skutki wewnatrz adjust_camera (b3 - brak przewijania X, b4 - brak przewijania w dol,
; b7 - zapadka w gore).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "gen/coredata.i"

; kontrola ukladu stanu przy asemblacji: kod zaklada sasiedztwo pol (cel = granica + 8, granica 1 = granica 0 + 2,
; cele X i Y parami pod clr.l) - zmiana mapy pol ma zatrzymac asemblacje zamiast cicho zepsuc kamere
        ifne    g_camera_sonic_bounds_x0_target-g_camera_sonic_bounds_x0-8
        fail    "camera.s: cele okna kamery nie leza 8 B za granicami"
        endif
        ifne    g_camera_sonic_bounds_x1_target-g_camera_sonic_bounds_x0_target-2
        fail    "camera.s: x1_target nie lezy 2 B za x0_target"
        endif
        ifne    g_camera_sonic_bounds_y1_target-g_camera_sonic_bounds_y0_target-2
        fail    "camera.s: y1_target nie lezy 2 B za y0_target"
        endif
        ifne    g_level_limit_x1-g_level_limit_x0-2
        fail    "camera.s: g_level_limit_x1 nie lezy 2 B za g_level_limit_x0"
        endif
        ifne    g_level_limit_y1-g_level_limit_y0-2
        fail    "camera.s: g_level_limit_y1 nie lezy 2 B za g_level_limit_y0"
        endif

        xdef    cam_tick
        xref    cam_oscillate                   ; sky.s (E7): kolysanie kamery Y (dawniej zaslepka tu)
        xdef    scroll_update
        xdef    scroll_tiles_tmp
        xdef    scroll_step

; adres SMS tablicy flag blokow poziomu (PTRLUT_level_tile_flags 00:3A65[indeks]) = slowo BE LV_META danych poziomu
; z include/gen/coredata.i (liczony z ROM-u przez pack_coredata.py; dla GHZ = $3A75, bajty w tmp 75 3A).

        section code,code

; ---------------------------------------------------------------------
; cam_tick - fragment draw_HUD_sprites 00:2E96 -> 00:2EDF (pary *-kamera.m3t)
;   Wejscie : a5 = baza stanu (sonic_x/sonic_y = pozycja Sonica z poprzedniego ticku)
;   Wyjscie : zmienione: g_level_scroll_x/y (piksele), g_camera_sonic_bounds_* i *_target (cele = 0 na koncu),
;             g_level_limit_x0/x1/y0/y1 (blokada kamery), przy kolysaniu g_y_oscillate* (zaslepka)
;   Niszczy : d0-d7, a0-a1, flagi; a2 nietkniety
;   Oryginal: 00:2E96-00:2EDC (cele domyslne, zerowanie celow); adjust_camera... wolane w 00:2ECD
;
; Algorytm:
;   1. kazdy z 4 celow okna (x0 $60, x1 $88, y0 $60, y1 $70 albo $80 przy iy_05 b6) rowny 0 dostaje
;      wartosc domyslna (store_DE_in_HL_minus_1 00:311A); niezerowy cel ustawil obiekt w poprzednim ticku
;   2. gdy Sonic zyje (iy_05 b0 = 0): adjust_camera
;   3. wszystkie 4 cele := 0 (domyslne odtworzy nastepny tick)
; ---------------------------------------------------------------------
cam_tick:
        tst.w   g_camera_sonic_bounds_x0_target(a5)     ; ld a,(hl) / inc hl / or (hl): cel x0 = 0 ?
        bne.s   .t_x1
        move.w  #$0060,g_camera_sonic_bounds_x0_target(a5)
.t_x1:
        tst.w   g_camera_sonic_bounds_x1_target(a5)
        bne.s   .t_y0
        move.w  #$0088,g_camera_sonic_bounds_x1_target(a5)
.t_y0:
        tst.w   g_camera_sonic_bounds_y0_target(a5)
        bne.s   .t_y1
        move.w  #$0060,g_camera_sonic_bounds_y0_target(a5)
.t_y1:
        tst.w   g_camera_sonic_bounds_y1_target(a5)
        bne.s   .t_adj
        move.w  #$0070,d0                               ; domyslnie $0070, przy kolysaniu Y (b6) $0080
        btst    #6,iy_05(a5)
        beq.s   .t_y1s
        move.w  #$0080,d0                               ; @y_camera_is_not_oscillating (00:2EC3) pominiete
.t_y1s:
        move.w  d0,g_camera_sonic_bounds_y1_target(a5)
.t_adj:
        btst    #0,iy_05(a5)                            ; b0: Sonic nie zyje -> kamera stoi (00:2EC9)
        bne.s   .t_clr
        bsr.s   adjust_camera                           ; call z (00:2ECD)
.t_clr:
        clr.l   g_camera_sonic_bounds_x0_target(a5)     ; 00:2ED0-00:2EDC: x0_target i x1_target = 0
        clr.l   g_camera_sonic_bounds_y0_target(a5)     ;                  y0_target i y1_target = 0
        rts

; ---------------------------------------------------------------------
; adjust_camera - adjust_camera_for_when_sonic_is_alive 00:2F66-00:3119
;   Wejscie : a5 = baza stanu
;   Wyjscie : jw. (cam_tick)
;   Niszczy : d0-d7, a0-a1, flagi
;   Oryginal: 00:2F66 (wolane z 00:2ECD przy iy_05 b0 = 0)
;
; Algorytm:
;   - iy_07 b6 (kamera zatrzymana przez obiekt banku 2): wyjscie bez zmian
;   - blokady granic poziomu o 1 px w strone celu (move_camera_towards_locked_x/y 00:3140/00:3122)
;   - okno Sonica: kazda z 4 granic o 1 w strone celu (inc_or_dec_DE_towards_delta_HL 00:315E)
;   - przewijanie X: roznica Sonic - okno, najwyzej 8 px, potem przyciecie do granic poziomu
;   - przewijanie Y: jak X, z poprawka patrzenia w gore/dol, kolysaniem i zapadka
; Wszystkie sumy i roznice 16-bitowe zawijaja sie jak na Z80; przeniesienie z `sbc hl,de` to
; pozyczka 68k (C po sub.w) - ten sam sens.
; ---------------------------------------------------------------------
adjust_camera:
        btst    #6,iy_07(a5)                            ; bit 6,(iy+7) / ret nz
        beq.s   .a_go
        rts
.a_go:
        move.b  iy_05(a5),d7                            ; d7.b = flagi poziomu (iy_05) do konca procedury

; --- blokady kamery (00:2F6C-00:2F7A): niezerowa blokada ciagnie obie granice poziomu o 1 px ---
        move.w  g_level_camera_lock_towards_x(a5),d0
        beq.s   .a_lky
        lea     g_level_limit_x0(a5),a0                 ; para granic x0/x1
        bsr     cam_lock
.a_lky:
        move.w  g_level_camera_lock_towards_y(a5),d0
        beq.s   .a_win
        lea     g_level_limit_y0(a5),a0                 ; para granic y0/y1
        bsr     cam_lock

; --- okno Sonica (00:2F7B-00:2FBB): granica o 1 w strone celu; cele leza 8 B za granicami ---
.a_win:
        lea     g_camera_sonic_bounds_x0(a5),a0         ; x0, x1, y0, y1 (po 2 B); cel = 8(a0)
        moveq   #3,d6
.a_wl:
        move.w  8(a0),d0                                ; HL = cel - granica (sbc hl,de)
        cmp.w   (a0),d0
        beq.s   .a_wn                                   ; call nz: rowne - bez zmian
        bcs.s   .a_wdec                                 ; pozyczka (cel < granica): dec de
        addq.w  #1,(a0)
        bra.s   .a_wn
.a_wdec:
        subq.w  #1,(a0)
.a_wn:
        addq.l  #2,a0
        dbf     d6,.a_wl

; --- przewijanie X (00:2FBF-00:3052) ---
; HL = scroll_x + x0 - sonic_x. Bez pozyczki: Sonic na lewo od lewej granicy okna (lub na niej) - kamera w lewo.
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   g_camera_sonic_bounds_x0(a5),d0         ; add hl,bc (przeniesienie odrzucone przez `and a`)
        sub.w   sonic_x(a5),d0                          ; and a / sbc hl,de
        bcs.s   .a_xr                                   ; jr c @skip_x_scroll_left
        cmp.w   #9,d0                                   ; H != 0 albo L >= 9 -> 8 (@cap_x_scroll_left_speed_to_8)
        bcs.s   .a_xl1
        moveq   #8,d0
.a_xl1:
        btst    #3,d7                                   ; b3 autoscroll: Sonic nie przewija
        bne.s   .a_xclamp
        btst    #5,d7                                   ; b5 (VESTIGIAL): krok 1 px
        beq.s   .a_xl2
        moveq   #1,d0
.a_xl2:
        move.w  g_level_scroll_x_pix_lo(a5),d1          ; scroll_x -= HL; pozyczka (ponizej 0) -> bez zmiany
        sub.w   d0,d1
        bcs.s   .a_xclamp
        move.w  d1,g_level_scroll_x_pix_lo(a5)
        bra.s   .a_xclamp
.a_xr:                                                  ; @skip_x_scroll_left: HL = scroll_x + x1 - sonic_x
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   g_camera_sonic_bounds_x1(a5),d0
        sub.w   sonic_x(a5),d0
        bcc.s   .a_xclamp                               ; bez pozyczki: Sonic w oknie
        neg.w   d0                                      ; cpl l / cpl h / inc hl: HL = sonic_x - (scroll_x + x1)
        cmp.w   #9,d0                                   ; @cap_x_scroll_right_speed_to_8
        bcs.s   .a_xr1
        moveq   #8,d0
.a_xr1:
        btst    #3,d7
        bne.s   .a_xclamp
        btst    #5,d7
        beq.s   .a_xr2
        moveq   #1,d0
.a_xr2:
        move.w  g_level_scroll_x_pix_lo(a5),d1          ; scroll_x += HL; przeniesienie (> $FFFF) -> bez zmiany
        add.w   d0,d1
        bcs.s   .a_xclamp
        move.w  d1,g_level_scroll_x_pix_lo(a5)

; przyciecie do granic poziomu (@continue_after_main_x_scroll 00:3030): < x0 -> x0 (x1 juz nie sprawdzane),
; inaczej >= x1 -> x1
.a_xclamp:
        move.w  g_level_scroll_x_pix_lo(a5),d0
        cmp.w   g_level_limit_x0(a5),d0
        bcc.s   .a_xc1                                  ; scroll_x >= x0
        move.w  g_level_limit_x0(a5),g_level_scroll_x_pix_lo(a5)
        bra.s   .a_y
.a_xc1:
        cmp.w   g_level_limit_x1(a5),d0
        bcs.s   .a_y                                    ; scroll_x < x1
        move.w  g_level_limit_x1(a5),g_level_scroll_x_pix_lo(a5)

; --- przewijanie Y (00:3055-00:3119) ---
.a_y:
        btst    #6,d7                                   ; b6: kolysanie kamery Y (sky.s, E7)
        beq.s   .a_y0
        bsr     cam_oscillate
.a_y0:
        move.w  g_camera_sonic_bounds_y0(a5),d1         ; BC = gorna granica okna
        btst    #6,d7
        beq.s   .a_y1
        moveq   #$20,d1                                 ; set_y0_bound_for_camera_oscillation 00:31CF
.a_y1:
        tst.b   d7                                      ; b7 = znak: zapadka w gore
        bpl.s   .a_y2
        moveq   #$70,d1                                 ; set_y0_bound_for_up_ratchet 00:31D3
.a_y2:
        move.w  g_level_scroll_y_pix_lo(a5),d0          ; HL = scroll_y + BC
        add.w   d1,d0
        tst.b   d7
        bmi.s   .a_y3                                   ; b7 = 1: bez poprawki patrzenia
        btst    #6,d7                                   ; set_y0_bound_for_things_other_than_up_ratchet 00:31DB:
        bne.s   .a_y3                                   ; ret nz gdy b6
        add.w   g_camera_y_look_up_offset_px(a5),d0     ; poprawka patrzenia w gore/dol (logika Sonica)
.a_y3:
        sub.w   sonic_y(a5),d0                          ; and a / sbc hl,de
        bcs.s   .a_ydown                                ; jr c @skip_y_scroll_up

; kamera w gore: HL = ograniczona do 8 (7 przy kolysaniu) roznica
        bsr     cam_cap_y
        tst.b   d7
        bpl.s   .a_yu1                                  ; @dont_clamp_y_up_for_ratchet (b7 = 0)
        lsr.w   #1,d0                                   ; zapadka: srl h / rr l
        btst    #1,iy_08(a5)                            ; bez iy_08 b1 przesuw = 0
        bne.s   .a_yu1
        moveq   #0,d0
.a_yu1:
        move.w  g_level_scroll_y_pix_lo(a5),d1          ; scroll_y -= HL; pozyczka -> bez zmiany
        sub.w   d0,d1
        bcs.s   .a_yclamp
        move.w  d1,g_level_scroll_y_pix_lo(a5)
        bra.s   .a_yclamp

; kamera w dol (@skip_y_scroll_up): HL = scroll_y + y1 (+ poprawka patrzenia) - sonic_y
.a_ydown:
        move.w  g_level_scroll_y_pix_lo(a5),d0
        add.w   g_camera_sonic_bounds_y1(a5),d0
        tst.b   d7
        bmi.s   .a_yd1
        btst    #6,d7
        bne.s   .a_yd1
        add.w   g_camera_y_look_up_offset_px(a5),d0
.a_yd1:
        sub.w   sonic_y(a5),d0
        bcc.s   .a_yclamp                               ; jr nc: Sonic w oknie
        neg.w   d0                                      ; HL = sonic_y - (scroll_y + y1)
        bsr     cam_cap_y
        btst    #4,d7                                   ; b4: bez przewijania w dol
        bne.s   .a_yclamp
        move.w  g_level_scroll_y_pix_lo(a5),d1          ; scroll_y += HL; przeniesienie -> bez zmiany
        add.w   d0,d1
        bcs.s   .a_yclamp
        move.w  d1,g_level_scroll_y_pix_lo(a5)

; przyciecie: < y0 -> y0, a potem ZAWSZE sprawdzenie y1 (inaczej niz w X!)
.a_yclamp:
        move.w  g_level_scroll_y_pix_lo(a5),d0
        cmp.w   g_level_limit_y0(a5),d0
        bcc.s   .a_yc1
        move.w  g_level_limit_y0(a5),d0
        move.w  d0,g_level_scroll_y_pix_lo(a5)
.a_yc1:
        cmp.w   g_level_limit_y1(a5),d0
        bcs.s   .a_yret                                 ; scroll_y < y1
        move.w  g_level_limit_y1(a5),g_level_scroll_y_pix_lo(a5)
.a_yret:
        rts

; ---------------------------------------------------------------------
; cam_cap_y - ograniczenie przesuwu Y (@cap_y_scroll_up_speed / _down_speed 00:3082-3095, 00:30D4-30E7)
;   Wejscie : d0.w = przesuw (HL), d7.b = iy_05
;   Wyjscie : d0.w = przesuw po ograniczeniu
;   Niszczy : d1, flagi
; Z80: c = 9; H != 0 -> cap; przy b6 (i H = 0) c = 8 (clamp_y_delta_to_8 00:311F); L >= c -> cap;
; cap: c - 1. Wynik: zwykle 8, a przy kolysaniu i H = 0, L >= 8 -> 7 (wiernie, nie "poprawiac").
; ---------------------------------------------------------------------
cam_cap_y:
        cmp.w   #$0100,d0                               ; H != 0 -> c = 9 -> 8
        bcc.s   .cc_8
        moveq   #9,d1                                   ; ld c,$09
        btst    #6,d7
        beq.s   .cc_cmp
        moveq   #8,d1                                   ; clamp_y_delta_to_8: ld c,$08
.cc_cmp:
        cmp.w   d1,d0                                   ; a = l; cp c: L < c -> bez ograniczenia
        bcs.s   .cc_ret
        subq.w  #1,d1                                   ; dec c / ld l,c / ld h,0
        move.w  d1,d0
        rts
.cc_8:
        moveq   #8,d0
.cc_ret:
        rts

; ---------------------------------------------------------------------
; cam_lock - move_camera_towards_locked_x 00:3140 / _y 00:3122
;   Wejscie : d0.w = blokada (niezerowa), a0 = para granic poziomu (limit_x0 albo limit_y0; +2 = limit x1/y1)
;   Wyjscie : granice (a0) i (a0+2) przesuniete o 1 w strone blokady (obie rowne nowej wartosci)
;   Niszczy : d1, flagi
; Z80: HL = blokada - granica0; Z -> ret (bez zmian); pozyczka -> dec, inaczej inc.
; ---------------------------------------------------------------------
cam_lock:
        move.w  (a0),d1                                 ; de = granica 0
        cmp.w   d1,d0                                   ; blokada - granica
        beq.s   .cl_ret
        bcs.s   .cl_dec                                 ; @target_is_left_of_lock / @target_is_above_lock
        addq.w  #1,d1
        bra.s   .cl_st
.cl_dec:
        subq.w  #1,d1
.cl_st:
        move.w  d1,(a0)                                 ; granica 0 i granica 1 = ta sama wartosc
        move.w  d1,2(a0)
.cl_ret:
        rts

; ---------------------------------------------------------------------
; scroll_update - update_active_scroll_pos_and_ptrs 00:063E -> 00:06BC (pary *-scroll.m3t)
;   Wejscie : a5 = baza stanu (g_level_scroll_x/y po kamerze i obiektach)
;   Wyjscie : g_vdp_scroll_x/y (rejestry przewijania VDP - w rdzeniu tylko stan zgodny z oryginalem),
;             iy_00 b6 (kamera w lewo) i b7 (w gore), g_level_scroll_tile_x/y,
;             g_displayed_level_scroll_x/y := biezace; rs_cam_x/rs_cam_y := biezace (publikacja)
;   Niszczy : d0-d1, flagi
;   Oryginal: 00:063E-00:06BC (load_scroll_tile_list_buffers 00:06BD: scroll_tiles_tmp)
;
; Algorytm:
;   X: roznica = scroll_x - wyswietlone_x; pozyczka -> kamera w lewo (iy_00 b6 := 1), inaczej b6 := 0;
;      g_vdp_scroll_x += mlodszy bajt roznicy (8 bit, zawija)
;   Y: roznica jw.; g_vdp_scroll_y += mlodszy bajt roznicy; wynik >= $E0 (poza 224 liniami tablicy nazw VDP):
;      w dol +$20, w gore -$20 (8 bit); iy_00 b7 := 1 gdy w gore
;   kafel kamery = (scroll >> 5) & $FF (3 x sla l / rl h, bajt h); wyswietlone := biezace
; ---------------------------------------------------------------------
scroll_update:
        move.w  g_level_scroll_x_pix_lo(a5),d0
        sub.w   g_displayed_level_scroll_x_pix_lo(a5),d0 ; and a / sbc hl,de (L = mlodszy bajt roznicy)
        bcs.s   .s_xl
        bclr    #6,iy_00(a5)                            ; kamera w prawo (albo stoi): res 6
        bra.s   .s_xa
.s_xl:
        bset    #6,iy_00(a5)                            ; @camera_is_moving_left: set 6
.s_xa:
        add.b   d0,g_vdp_scroll_x(a5)                   ; c = l + c (obie galezie oryginalu licza tak samo)
        move.w  g_level_scroll_y_pix_lo(a5),d0
        sub.w   g_displayed_level_scroll_y_pix_lo(a5),d0
        bcs.s   .s_yu
        add.b   g_vdp_scroll_y(a5),d0                   ; w dol: a = l + b
        cmp.b   #$E0,d0                                 ; < $E0: bez skoku ciaglosci
        bcs.s   .s_yd
        add.b   #$20,d0
.s_yd:
        move.b  d0,g_vdp_scroll_y(a5)
        bclr    #7,iy_00(a5)                            ; res 7
        bra.s   .s_t
.s_yu:
        add.b   g_vdp_scroll_y(a5),d0                   ; @camera_is_moving_up: a = l + b
        cmp.b   #$E0,d0
        bcs.s   .s_yus
        sub.b   #$20,d0
.s_yus:
        move.b  d0,g_vdp_scroll_y(a5)
        bset    #7,iy_00(a5)                            ; set 7
.s_t:
        move.w  g_level_scroll_x_pix_lo(a5),d0          ; kafel x: h po 3 x (sla l / rl h) = (scroll >> 5) & $FF
        lsr.w   #5,d0
        move.b  d0,g_level_scroll_tile_x(a5)
        move.w  g_level_scroll_y_pix_lo(a5),d1
        lsr.w   #5,d1
        move.b  d1,g_level_scroll_tile_y(a5)
        move.w  g_level_scroll_x_pix_lo(a5),d0          ; wyswietlona pozycja := biezaca
        move.w  d0,g_displayed_level_scroll_x_pix_lo(a5)
        move.w  d0,rs_cam_x(a5)                         ; publikacja dla platformy (plan 4.2, po kroku 11)
        move.w  g_level_scroll_y_pix_lo(a5),d0
        move.w  d0,g_displayed_level_scroll_y_pix_lo(a5)
        move.w  d0,rs_cam_y(a5)
        rts

; ---------------------------------------------------------------------
; scroll_tiles_tmp - skutki load_scroll_tile_list_buffers 00:06BD w RAM gry (listy kafli VDP buduje platforma)
;   Wejscie : a5 = baza stanu (po scroll_update)
;   Wyjscie : przy iy_00 b5: tmp_02/tmp_03 = adres SMS tablicy flag blokow strefy (LE);
;             przy iy_02 b0: tmp_00 = ((vdp_x [+ 8 gdy iy_00 b6]) & $1F) >> 3, tmp_01 = 0;
;             przy iy_02 b1: tmp_00 = ((vdp_y & $1F) >> 1) & $FC, tmp_01 = 0 (nadpisuje wynik b0)
;             bez iy_00 b5: bez zmian
;   Niszczy : d0, flagi
;   Oryginal: 00:06BD-00:07DA (tylko zapisy do tmp_00 i tmp_02; reszta to bufory VDP $D100-$D1FF i mapper)
; Tablice flag: adres SMS tablicy strefy biezacego poziomu pochodzi z LV_META (slowo BE).
; tmp_* maja kolejnosc bajtow SMS (offset dowolny) - zapis bajtami.
; ---------------------------------------------------------------------
scroll_tiles_tmp:
        btst    #5,iy_00(a5)                            ; bit 5,(iy+0) / ret z
        bne.s   .t_go
        rts
.t_go:
        movea.l nat_level_ptr(a5),a0                    ; PTRLUT_level_tile_flags[index] 00:3A65: adres SMS tablicy flag strefy
        move.b  LV_META+1(a0),tmp_02(a5)                ; ld (tmp_02),hl: lo (LV_META +0 = slowo BE: hi, lo)
        move.b  LV_META(a0),tmp_03(a5)                  ; hi
        btst    #0,iy_02(a5)                            ; @skip_vertical_tile_update gdy b0 = 0
        beq.s   .t_h
        move.b  g_vdp_scroll_x(a5),d0
        btst    #6,iy_00(a5)                            ; kamera w lewo: +8
        beq.s   .t_v1
        addq.b  #8,d0
.t_v1:
        and.b   #$1F,d0
        lsr.b   #3,d0                                   ; srl a x3
        move.b  d0,tmp_00(a5)                           ; ld (tmp_00),bc: c = a, b = 0
        clr.b   tmp_01(a5)
.t_h:
        btst    #1,iy_02(a5)                            ; @skip_horizontal_tile_update gdy b1 = 0
        beq.s   .t_ret
        move.b  g_vdp_scroll_y(a5),d0
        and.b   #$1F,d0
        lsr.b   #1,d0                                   ; srl a
        and.b   #$FC,d0
        move.b  d0,tmp_00(a5)
        clr.b   tmp_01(a5)
.t_ret:
        rts

; ---------------------------------------------------------------------
; scroll_step - krok 11 ticku (plan 1.2): update_active_scroll_pos_and_ptrs + load_scroll_tile_list_buffers
;   Wejscie : a5 = baza stanu
;   Wyjscie : jw. scroll_update i scroll_tiles_tmp
;   Niszczy : d0-d1, flagi
;   Oryginal: 00:1E63 + 00:1E66 (iteracja) oraz 00:1D92 + 00:1D95 (rozgrzewka)
; ---------------------------------------------------------------------
scroll_step:
        bsr     scroll_update
        bra     scroll_tiles_tmp
