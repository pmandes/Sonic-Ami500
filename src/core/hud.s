; =====================================================================
; hud.s - HUD (stan) i draw_HUD_sprites (docs/plan-rdzen.md 1.2 pkt 10, 1.4, 4.2)
; WLASCICIEL: WP-R2.
;
; draw_HUD_sprites 00:2E5A to w oryginale: HUD (zycia, pierscienie, czas) + domyslne cele okna kamery +
; adjust_camera_for_when_sonic_is_alive + aktywacja obiektow + run_all_objfuncs. Rdzen nie pisze tablicy
; sprite'ow SMS: z HUD-u zostaje MIGAWKA rs_hud_* (wartosci z chwili rysowania - zycia i pierscienie PRZED logika
; ticku, czas PO tick_game_time tego ticku) oraz bufor tekstu g_HUD_FFstr_buf (stan RAM jak w oryginale).
; Renderer sam skleja cyfry: kafel cyfry n = $80 + 2n; zycia rysowane jako min(g_lives, 9).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    hud_draw
        xref    cam_tick                        ; camera.s (WP-R5): domyslne cele okna + adjust + zerowanie celow
        xref    obj_activate                    ; dispatch.s (WP-R6)
        xref    obj_run_all                     ; dispatch.s (WP-R6): sloty 1..31, potem Sonic

        section code,code

; ---------------------------------------------------------------------
; hud_draw - draw_HUD_sprites: HUD (stan), kamera, aktywacja i obiekty
;   Wejscie : a5 = baza stanu, a4 = baza obrazu ROM
;   Wyjscie : iy_07 b7 = 0 (res 7 - flaga "grafika Sonica" ustawiana dopiero przez Sonica), rs_hud_*,
;             g_HUD_FFstr_buf (ostatni tekst), rs_n_main = rs_n_sonic = 0 (listy drawables od nowa), potem
;             cam_tick, obj_activate, obj_run_all
;   Niszczy : d0-d7/a0-a1/a3 (przez wolane procedury); flagi
;   Oryginal: draw_HUD_sprites 00:2E5A-00:2EE5 (+ draw_HUD_rings 00:2EE6, draw_level_timer 00:2F1F)
;   Bufor tekstu (5 B, $FF = koniec), kolejno jak w oryginale:
;     zycia      : szablon $A0 $A2 $A4 [cyfra] $FF, cyfra = $80 + 2 * min(zycia, 9)   (00:2E55, 00:2E69)
;     pierscienie: gdy iy_05 b2: [0] = $80 + 2 * (BCD >> 4), [1] = $80 + 2 * (BCD & 15), [2] = $FF   (00:2EE6)
;     czas       : gdy iy_07 b5: [0] = $80 + 2 * min, [1] = $B0 (dwukropek), [2], [3] = cyfry sekund, [4] = $FF
;                  (00:2F1F; pozycja etapu specjalnego g_level >= $1C to sprawa renderera)
; ---------------------------------------------------------------------
hud_draw:
        bclr    #7,iy_07(a5)                    ; res 7,(iy+iy_07) - 00:2E5A

        ; --- migawka rs_hud (plan 4.2): b0 pierscienie (iy_05 b2), b1 czas (iy_07 b5) ---
        moveq   #0,d0
        btst    #2,iy_05(a5)
        beq.s   .nr
        moveq   #1,d0
.nr:    btst    #5,iy_07(a5)
        beq.s   .nt
        ori.b   #2,d0
.nt:    move.b  d0,rs_hud_flags(a5)
        move.b  g_lives(a5),rs_hud_lives(a5)
        move.b  g_rings_BCD(a5),rs_hud_rings_bcd(a5)
        move.b  g_time_mins(a5),rs_hud_min(a5)
        move.b  g_time_secs_BCD(a5),rs_hud_sec_bcd(a5)

        ; --- tekst zyc: szablon + cyfra (00:2E5E-00:2E75) ---
        lea     g_HUD_FFstr_buf(a5),a0          ; bufor 16 B (bajty, adres moze byc nieparzysty)
        move.b  #$A0,(a0)                       ; CONST_sonic_lives_FFstr_template 00:2E55: A0 A2 A4 00 FF
        move.b  #$A2,1(a0)
        move.b  #$A4,2(a0)
        move.b  #$FF,4(a0)
        moveq   #0,d0
        move.b  g_lives(a5),d0
        cmpi.b  #9,d0                           ; cp 9 / jr c: zycia > 9 wyswietlane jako 9
        bcs.s   .l_ok
        moveq   #9,d0
.l_ok:  add.b   d0,d0                           ; add a,a
        addi.b  #$80,d0                         ; add a,$80: kafel cyfry
        move.b  d0,3(a0)                        ; g_HUD_FFstr_buf_3

        ; --- pierscienie (draw_HUD_rings 00:2EE6), gdy poziom je ma ---
        btst    #2,iy_05(a5)
        beq.s   .no_rings
        move.b  g_rings_BCD(a5),d1              ; c = licznik BCD
        move.b  d1,d0
        lsr.b   #4,d0                           ; rrca x4 / and $0F: starsza cyfra
        add.b   d0,d0
        addi.b  #$80,d0
        move.b  d0,(a0)                         ; g_HUD_FFstr_buf
        andi.b  #$0F,d1                         ; mlodsza cyfra
        add.b   d1,d1
        addi.b  #$80,d1
        move.b  d1,1(a0)                        ; g_HUD_FFstr_buf_1
        move.b  #$FF,2(a0)                      ; g_HUD_FFstr_buf_2
.no_rings:

        ; --- czas (draw_level_timer 00:2F1F), gdy iy_07 b5 ---
        btst    #5,iy_07(a5)
        beq.s   .no_time
        move.b  g_time_mins(a5),d0
        andi.b  #$0F,d0
        add.b   d0,d0
        addi.b  #$80,d0
        move.b  d0,(a0)                         ; minuty
        move.b  #$B0,1(a0)                      ; dwukropek
        move.b  g_time_secs_BCD(a5),d1
        move.b  d1,d0
        lsr.b   #4,d0                           ; srl a x4: starsza cyfra sekund
        add.b   d0,d0
        addi.b  #$80,d0
        move.b  d0,2(a0)
        andi.b  #$0F,d1
        add.b   d1,d1
        addi.b  #$80,d1
        move.b  d1,3(a0)
        move.b  #$FF,4(a0)
.no_time:

        ; --- listy drawables od nowa (odpowiednik reset tablicy sprite'ow; rs_n_* wypelniaja R4a/R6) ---
        clr.b   rs_n_main(a5)
        clr.b   rs_n_sonic(a5)
        clr.b   rs_n_front(a5)                  ; sprite'y NAD Sonikiem (docs/pelna-gra.md 1.7): zerowane co tick

        ; --- 00:2E96-00:2EE2: kamera, aktywacja, obiekty (Sonic jest wykonywany w obj_run_all po slotach 1..31) ---
        bsr     cam_tick
        bsr     obj_activate
        bsr     obj_run_all
        rts
