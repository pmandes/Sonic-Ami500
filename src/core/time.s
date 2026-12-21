; =====================================================================
; time.s - czas gry (BCD) i koniec czasu (docs/plan-rdzen.md 1.4)
; WLASCICIEL: WP-R2.
; Pola czasu (SMS D2CE-D2D0): g_time_mins (minuty, 1 cyfra BCD), g_time_secs_BCD (sekundy BCD), g_time_subsecs
; (ramki 0-59, binarnie). Czas liczy w gore od 0:00; po 10:00 Sonic ginie (kill_sonic). Tryb "w dol"
; (iy_07 b0, etap specjalny) odlicza od wartosci poczatkowej do 0:00.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    time_tick
        xref    kill_sonic                      ; sonic_dmg.s (WP-R4b)

        section code,code

; ---------------------------------------------------------------------
; time_tick - jeden tick czasu gry
;   Wejscie : a5 = baza stanu (wolane z step_main, gdy iy_06 b3 - tabliczka zatrzymuje czas)
;   Wyjscie : g_time_subsecs/secs/mins zaktualizowane; w gore: min >= 10 -> kill_sonic i minuty = 0;
;             w dol: ponizej 0:00 -> g_signpost_tickdown_counter = 1, iy_09 b2, minuty = 0
;   Niszczy : d0-d3 (+ kill_sonic); flagi
;   Oryginal: tick_game_time 00:3A03
;   Przeniesienia miedzy polami (Z80: cp / ccf / adc / daa) trzymane w d2 (0/1) i zamieniane na X przez neg.b:
;     C po `cp lim` = 1 gdy wartosc < granica (brak przeniesienia); po `ccf` przeniesienie = !C.
;   Dodawanie BCD: `adc a,0 / daa` = abcd d1(=0),d0 z X = przeniesienie; odejmowanie: sbcd.
; ---------------------------------------------------------------------
time_tick:
        btst    #0,iy_05(a5)                    ; bit 0,(iy+iy_05) / ret nz: Sonic umiera - czas stoi
        bne     .ret
        moveq   #0,d2                           ; d2 = przeniesienie z ramek do sekund
        move.b  g_time_subsecs(a5),d0
        addq.b  #1,d0                           ; inc a
        cmpi.b  #$3C,d0                         ; cp $3C
        bcs.s   .sub_ok                         ; < 60: bez przeniesienia
        moveq   #0,d0                           ; xor a: zawiniecie, przeniesienie = 1
        moveq   #1,d2
.sub_ok:
        move.b  d0,g_time_subsecs(a5)
        btst    #0,iy_07(a5)                    ; iy_07 b0: czas w dol
        bne.s   .down

; --- w gore -----------------------------------------------------------------------------------------
        move.b  g_time_secs_BCD(a5),d0
        moveq   #0,d1
        neg.b   d2                              ; X = przeniesienie z ramek
        abcd    d1,d0                           ; adc a,0 / daa
        moveq   #0,d2
        cmpi.b  #$60,d0                         ; cp $60
        bcs.s   .u_secs
        moveq   #0,d0                           ; sekundy >= 60: zawiniecie, przeniesienie do minut
        moveq   #1,d2
.u_secs:
        move.b  d0,g_time_secs_BCD(a5)
        move.b  g_time_mins(a5),d0
        moveq   #0,d1
        neg.b   d2                              ; X = przeniesienie z sekund
        abcd    d1,d0
        cmpi.b  #$10,d0                         ; cp $10: 10 minut = koniec czasu
        bcs.s   .u_mins
        bsr     kill_sonic                      ; 00:3A30 (push hl / call / pop hl - tu d0 i tak zerowane)
        moveq   #0,d0                           ; xor a
.u_mins:
        move.b  d0,g_time_mins(a5)
.ret:   rts

; --- w dol ------------------------------------------------------------------------------------------
.down:
        move.b  g_time_secs_BCD(a5),d0
        moveq   #0,d1
        neg.b   d2                              ; X = pozyczka z ramek
        sbcd    d1,d0                           ; sbc a,0 / daa
        moveq   #0,d2
        cmpi.b  #$60,d0                         ; cp $60
        bcs.s   .d_secs
        move.b  #$59,d0                         ; sekundy "ujemne" ($99): 59, pozyczka z minut
        moveq   #1,d2
.d_secs:
        move.b  d0,g_time_secs_BCD(a5)
        move.b  g_time_mins(a5),d0
        moveq   #0,d1
        neg.b   d2                              ; X = pozyczka
        sbcd    d1,d0
        cmpi.b  #$60,d0                         ; cp $60: minuty "ujemne" = czas minal
        bcs.s   .d_mins
        move.b  #1,g_signpost_tickdown_counter(a5)  ; 00:3A56: odliczanie konca aktu
        bset    #2,iy_09(a5)                    ; set 2,(iy+iy_09)
        moveq   #0,d0                           ; xor a
.d_mins:
        move.b  d0,g_time_mins(a5)
        rts
