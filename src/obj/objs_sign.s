; =====================================================================
; objs_sign.s - obiekt $07 tabliczka konca aktu, odliczanie po tabliczce, handle_level_finishing, irq_extra - WP-R7e
;
; Przeklad (ROM / prediet.asm, nie diet.asm): objfunc_07_signpost 01:5F17, update_signpost_timer 00:1FA9 (+ nagrody
; LUT_signpost_funcs 00:2023), handle_level_finishing 00:1E78, IRQ w trakcie load_art 00:0405 (irq_extra).
;
; KONTRAKTY (dla WP-R8 i platformy):
;  - update_signpost_timer (step.s wola w tickach parzystych, gdy g_signpost_tickdown_counter != 0): d0.w = 0 gra trwa,
;    ST_TRANSITION po dojsciu licznika do 0 (wtedy BRA flow_level_end z flow.s - R8 robi wygaszanie, wynik, kolejny akt).
;    Nagroda przy liczniku $88 wg g_current_signpost: 1 nic (SFX $0E), 2 zycie (+1, SFX 9), 3 +10 pierscieni (add_A_rings),
;    4 etap specjalny (SFX 7, iy_07 b0 = 1; flage nadpisuje dopiero core_init_level przy ponownym starcie GHZ1, iy_07 z naglowka poziomu).
;  - level_finishing (= handle_level_finishing; step.s wola co tick przy iy_06 b1): wejscie $F7 (bieg w prawo) do
;    x >= g_level_limit_x0 + $112, potem wejscie $FF i Vx = Vy = 0.
;  - obj_07_signpost, pierwszy tick: render_state: rs_art_set = 1 i rs_flags b5 (RSF_ARTSET) - kafle sprite'ow $00-$7F = grafika
;    tabliczki (ART_09_4294, 8 KiB w bankach SMS), paleta sprite'ow PAL2_signpost 01:626C przez palette_signal (iy_00 b3,
;    publikacja w rs_palette przez palette_irq nastepnego IRQ). ODSTEPSTWO: ikony monitorow i inne obiekty strefy rysowane
;    po tym zestawem grafiki tabliczki - platforma sklada tylko to, co rdzen opisal (R-9 planu).
;  - Zdarzenia dzwiekowe: MUSIC 9 (dzingiel konca aktu) i SFX $0C po obrocie, SFX $0B przy dotknieciu tabliczki.
;  - irq_extra: dodatkowe IRQ w srodku ticku (tabliczka: 7 razy podczas load_art, gdy iy_09 b1 = 0): wejscie gracza 1 z
;    core_input, random_A, dbg_tr_irq + 1, dbg_tr_fl b1 (krok > 0). Wolane tylko z tego pliku; irq.s bez zmian.
; KONWENCJA: a2 = IX, a5 = baza stanu, a4 = baza obrazu ROM. Rejestry Z80 -> 68k jak w common.s.
; =====================================================================

        include "core/macros.i"
        include "core/romadr.i"
        include "gen/state.i"

        xdef    obj_07_signpost
        xdef    irq_extra
        xdef    level_finishing
        xdef    update_signpost_timer
        xref    check_collision_with_sonic      ; common.s
        xref    palette_signal                  ; palette.s
        xref    random_A                        ; irq.s
        xref    add_A_rings                     ; rings.s
        xref    flow_level_end                  ; flow.s (WP-R8)
        xref    snd_event                       ; snd.s (makra SFX/MUSIC)

SIGN_IRQ        equ     7                       ; IRQ w trakcie load_art grafiki tabliczki (z referencji, R-3)
ROM_SIGN_ART    equ     $4294                   ; ART_09_4294
ROM_SIGN_TMP00  equ     $460A                   ; $4294 + slowo +4 naglowka grafiki (ROM $28294, bank $0A)
ROM_SIGN_TMP02  equ     $0400                   ; slowo +6 naglowka grafiki
ROM_SIGN_PAL    equ     $626C                   ; PAL2_signpost
ROM_SIGN_SPIN   equ     $6157                   ; signpost_anim_spinning
ROM_SIGN_STATIC equ     $6171                   ; signpost_anim_unspun_static
ROM_SIGN_LIFE   equ     $6174                   ; signpost_anim_got_life
ROM_SIGN_NONE   equ     $618E                   ; signpost_anim_got_nothing
ROM_SIGN_SPEC   equ     $61A8                   ; signpost_anim_got_special_stage
ROM_SIGN_RINGS  equ     $61C2                   ; signpost_anim_got_rings
ROM_SIGN_MAPS   equ     $61DC                   ; SPRITEMAP_signpost (klatka = 18 B)

        section code,code

; ---------------------------------------------------------------------
; irq_extra - IRQ w srodku ticku (z wlaczonymi przerwaniami), bez czesci ekranu/palet
;   Wejscie : a5; core_input = input_snapshot ticku
;   Wyjscie : g_inputs_player_1 = wejscie (przycisk 1 zeruje tez b5), random_A raz, dbg_tr_irq + 1,
;             dbg_tr_fl b1 = 1 gdy core_step > 0
;   Zalozenie : iy_06 b7 = 0 (obj_07_signpost kasuje b7 wczesniej - woda w IRQ nic nie robi)
;   Niszczy : d0, flagi (random_A zachowuje d1-d7)
;   Oryginal: irq_start 00:0073 -> poll_player_1_inputs 00:05A7 + random_A 00:00D8 (iy_00 b0 juz ustawiony)
; ---------------------------------------------------------------------
irq_extra:
        move.w  core_input(a5),d0
        ori.b   #$C0,d0
        btst    #IN_BTN1,d0
        bne.s   .nofire
        bclr    #IN_BTN2,d0                     ; przycisk 1 = tez 2
.nofire:
        move.b  d0,g_inputs_player_1(a5)
        addq.b  #1,dbg_tr_irq(a5)
        tst.w   core_step(a5)
        ble.s   .nofl
        bset    #1,dbg_tr_fl(a5)                ; flaga rekordu "IRQ przed Sonikiem" (krok >= 1)
.nofl:  bra     random_A

; ---------------------------------------------------------------------
; level_finishing - handle_level_finishing: Sonic biegnie w prawo po zderzeniu z tabliczka (iy_06 b1)
;   Wejscie : a5
;   Wyjscie : g_inputs_player_1 = $F7; gdy sonic_x >= g_level_limit_x0 + $112: wejscie $FF, Vx = Vy = 0
;   Niszczy : d0-d1, flagi
;   Oryginal: handle_level_finishing 00:1E78-00:1E9D
; ---------------------------------------------------------------------
level_finishing:
        move.b  #$F7,g_inputs_player_1(a5)
        move.w  g_level_limit_x0(a5),d0
        add.w   #$0112,d0                       ; DE = x0 + $112
        move.w  sonic_x(a5),d1
        cmp.w   d0,d1                           ; sbc hl,de: C = sonic_x < DE
        bcs.s   .ret
        move.b  #$FF,g_inputs_player_1(a5)
        clr.l   sonic_vel_x(a5)                 ; sub, lo, hi = 0 (bajt dopelnienia juz 0)
        clr.l   sonic_vel_y(a5)
.ret:   rts

; ---------------------------------------------------------------------
; update_signpost_timer - odliczanie po tabliczce (tick parzysty, licznik != 0)
;   Wejscie : a5
;   Wyjscie : g_signpost_tickdown_counter - 1; d0.w = 0 gra trwa; przy 0 ogonowo flow_level_end (d0.w = ST_TRANSITION);
;             przy $88 nagroda wg g_current_signpost (patrz naglowek pliku)
;   Niszczy : d0-d1, flagi (+ add_A_rings / flow_level_end)
;   Oryginal: update_signpost_timer 00:1FA9-00:1FC3 (@go_to_next_level 00:1FC4 = flow_level_end R8), LUT_signpost_funcs 00:2023
; ---------------------------------------------------------------------
update_signpost_timer:
        move.b  g_signpost_tickdown_counter(a5),d0
        subq.b  #1,d0
        move.b  d0,g_signpost_tickdown_counter(a5)
        bne.s   .nz
        bra     flow_level_end                  ; jr z,@go_to_next_level
.nz:    cmp.b   #$88,d0
        bne.s   .ret
        moveq   #0,d0
        move.b  g_current_signpost(a5),d0
        subq.b  #1,d0
        beq.s   .nothing                        ; 1: signpost_func_nothing
        subq.b  #1,d0
        beq.s   .life                           ; 2: extra life
        subq.b  #1,d0
        beq.s   .rings                          ; 3: +10 rings
        subq.b  #1,d0
        beq.s   .bonus                          ; 4: bonus stage; 0 = ENTRY_RESET = brak akcji (ret z)
.ret:   moveq   #0,d0
        rts
.nothing:
        SFX     $0E
        bra.s   .ret
.life:  addq.b  #1,g_lives(a5)
        SFX     9
        bra.s   .ret
.rings: moveq   #$10,d0
        bsr     add_A_rings
        bra.s   .ret
.bonus: SFX     7
        bset    #0,iy_07(a5)
        bra.s   .ret

; ---------------------------------------------------------------------
; sgn_load_art - load_art 00:0405 grafiki tabliczki: publikacja zestawu grafiki + IRQ w trakcie + tmp_00..06
;   Wejscie : a4, a5
;   Wyjscie : rs_art_set = 1, rs_flags b5; 7 x irq_extra (iy_09 b1 kasowany); tmp_00 = $460A,
;             tmp_02 = $0400, tmp_04 = $4294, tmp_06 = $429C (stan roboczy load_art po zakonczeniu)
;   Niszczy : d0-d1/d7, flagi
; ---------------------------------------------------------------------
sgn_load_art:
        ori.w   #RSF_ARTSET,rs_flags(a5)
        move.b  #1,rs_art_set(a5)
        bclr    #1,iy_09(a5)                    ; load_art (00:04F4) zawsze kasuje b1 -> galaz b1 = 1 (0 IRQ) nieosiagalna
        moveq   #SIGN_IRQ-1,d7
.irq:   bsr     irq_extra
        dbf     d7,.irq
.tmp:   move.w  #ROM_SIGN_TMP00,d0              ; naglowek ART_09_4294 lezy w ROM pod $28294 (load_art z A=9, HL>=$4000 mapuje bank $0A; poza obrazem rdzenia): stale
        STW_LEB d0,tmp_00,a5
        move.w  #ROM_SIGN_TMP02,d0
        STW_LEB d0,tmp_02,a5
        move.w  #ROM_SIGN_ART,d0
        STW_LEB d0,tmp_04,a5
        move.w  #ROM_SIGN_ART+8,d0
        STW_LEB d0,tmp_06,a5
        rts

; ---------------------------------------------------------------------
; obj_07_signpost - tabliczka konca aktu (stany P17: b0 grafika wczytana, b1 obrot, b2 po obrocie, b3 wynik)
;   Wejscie : a2 = IX, a4, a5
;   Wyjscie : W = $18, H = $30; granice poziomu x0 = kamera X, x1 = x - $70; cele okna Sonica y $80 / $88;
;             P19 = flagi Sonica & $80; Vy += $1A (odbicie od Sonica Vy = $FFFE00); dotkniecie -> obrot (P20/21 = 2 * min(|Vx|, $300)),
;             po obrocie przy ziemi: MUSIC 9, SFX $0C, licznik $A0, iy_06 b1 (Sonic biegnie); mapa wg animacji, P18 = indeks
;   Niszczy : d0-d7/a0, flagi
;   Oryginal: objfunc_07_signpost 01:5F17-01:6156
; ---------------------------------------------------------------------
obj_07_signpost:
        move.b  #$18,OB_W(a2)
        move.b  #$30,OB_H(a2)
        btst    #0,OB_P17(a2)
        bne.s   .loaded
        bclr    #7,iy_06(a5)                    ; woda wylaczona
        bclr    #3,iy_05(a5)                    ; autoscroll wylaczony
        bsr     sgn_load_art
        moveq   #2,d0                           ; paleta sprite'ow
        move.w  #ROM_SIGN_PAL,d1
        bsr     palette_signal
        bset    #0,OB_P17(a2)
.loaded:
        move.w  g_level_scroll_x_pix_lo(a5),g_level_limit_x0(a5)
        move.w  OB_X(a2),d0
        sub.w   #$0070,d0                       ; + $FF90
        move.w  d0,g_level_limit_x1(a5)
        move.w  #$0080,g_camera_sonic_bounds_y0_target(a5)
        move.w  #$0088,g_camera_sonic_bounds_y1_target(a5)
        ; --- odbicie od Sonica ladujacego obok ---
        moveq   #0,d1
        move.b  OB_P19(a2),d1                   ; C = poprzedni stan
        move.b  sonic_flags_ix_24(a5),d0
        and.b   #$80,d0
        move.b  d0,OB_P19(a2)                   ; Z wg and (move.b ustawia flagi)
        beq.s   .nobounce
        cmp.b   d1,d0
        beq.s   .nobounce
        btst    #7,OB_FLAGS(a2)                 ; tabliczka na ziemi
        beq.s   .nobounce
        move.w  sonic_x(a5),d2
        sub.w   OB_X(a2),d2
        bpl.s   .dpos
        neg.w   d2
.dpos:  cmp.w   #$0064,d2
        bcc.s   .nobounce                       ; |dx| >= $64
        move.l  #$FFFE0000,OB_VY(a2)
.nobounce:
        add.l   #$00001A00,OB_VY(a2)            ; grawitacja $1A (sub), przeniesienie do lo/hi
        btst    #3,OB_P17(a2)
        bne     .decide
        btst    #2,OB_P17(a2)
        beq.s   .touch
        btst    #7,OB_FLAGS(a2)
        beq     .decide                         ; po obrocie, czeka na ziemie
        MUSIC   9
        SFX     $0C
        bclr    #2,OB_P17(a2)
        bset    #3,OB_P17(a2)
        move.b  #$A0,g_signpost_tickdown_counter(a5)
        bset    #1,iy_06(a5)                    ; Sonic biegnie w prawo (level_finishing)
        bra     .decide
.touch: move.b  #$0A,tmp_06(a5)                 ; tmp_06/07 = $0A0A
        move.b  #$0A,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs     .decide
        tst.b   OB_VY(a2)                       ; bit 7,(ix+12): tabliczka leci w gore
        bmi     .decide
        btst    #1,OB_P17(a2)
        bne     .decide
        move.l  sonic_vel_x(a5),d0
        lsr.l   #8,d0                           ; d0.w = lo:sub (DE)
        btst    #15,d0
        beq.s   .vxp
        neg.w   d0
.vxp:   cmp.w   #$0300,d0
        bls.s   .noclamp
        move.w  #$0300,d0
.noclamp:
        add.w   d0,d0                           ; add hl,hl
        move.b  d0,OB_P20(a2)
        lsr.w   #8,d0
        move.b  d0,OB_P21(a2)
        clr.b   OB_P18(a2)
        bset    #1,OB_P17(a2)
        bclr    #3,iy_06(a5)                    ; czas stoi
        SFX     $0B
.decide:
        move.w  #ROM_SIGN_SPIN,d1
        btst    #1,OB_P17(a2)
        bne     .upd
        btst    #2,OB_P17(a2)
        bne     .upd
        move.w  #ROM_SIGN_STATIC,d1
        btst    #3,OB_P17(a2)
        beq     .upd
        moveq   #0,d0
        move.b  g_level(a5),d0
        cmp.b   #$0C,d0
        bcc.s   .ge0c
        move.w  #ROM_SIGN_SPEC,d1               ; poziom < $0C: etap specjalny przy >= 50 pierscieni
        moveq   #4,d3
        move.b  g_rings_BCD(a5),d0
        cmp.b   #$50,d0
        bcc.s   .show
        bra.s   .notbonus
.ge0c:  cmp.b   #$1C,d0
        bcs.s   .notbonus                       ; UWAGA: A = numer poziomu (wiernie)
        move.w  #ROM_SIGN_NONE,d1
        moveq   #1,d3
        bra.s   .show
.notbonus:
        cmp.b   #$40,d0
        beq.s   .life
        move.w  #ROM_SIGN_RINGS,d1
        moveq   #3,d3
        and.b   #$0F,d0
        beq.s   .show
.life:  move.b  g_rings_BCD(a5),d0
        lsr.b   #4,d0                           ; cyfra dziesiatek
        move.b  g_level(a5),d2
        and.b   #3,d2
        addq.b  #1,d2
        move.w  #ROM_SIGN_LIFE,d1
        moveq   #2,d3
        cmp.b   d0,d2
        beq.s   .show
        move.w  #ROM_SIGN_NONE,d1
        moveq   #1,d3
.show:  move.b  d3,g_current_signpost(a5)
.upd:   lea     (a4,d1.w),a0                    ; tablica animacji w ROM
        moveq   #0,d2
        move.b  OB_P18(a2),d2
.look:  moveq   #0,d0
        move.b  (a0,d2.w),d0
        cmp.b   #$FF,d0
        bne.s   .chosen
        move.b  1(a0,d2.w),d2                   ; za $FF: nowy indeks
        move.b  d2,OB_P18(a2)
        bra.s   .look
.chosen:
        move.w  d0,d3
        add.w   d3,d3                           ; 2n
        lsl.w   #4,d0                           ; 16n
        add.w   d3,d0                           ; 18n
        add.w   #ROM_SIGN_MAPS,d0
        move.w  d0,OB_SPRITE(a2)
        btst    #1,OB_P17(a2)
        bne.s   .spin
        addq.b  #1,OB_P18(a2)
        rts
        ; --- obrot: P22/P23 akumuluja predkosc, P18 += P21 + C (obie adc z tym samym C pierwszego add) ---
.spin:  move.b  OB_P20(a2),d0
        add.b   OB_P22(a2),d0
        scs     d4
        and.b   #1,d4                           ; d4 = C
        move.b  d0,OB_P22(a2)
        moveq   #0,d1
        move.b  OB_P21(a2),d1
        move.b  d1,d0
        add.b   OB_P23(a2),d0
        add.b   d4,d0
        move.b  d0,OB_P23(a2)
        move.b  d1,d0
        add.b   OB_P18(a2),d0
        add.b   d4,d0
        cmp.b   #$18,d0
        bcs.s   .idx
        moveq   #0,d0
.idx:   move.b  d0,OB_P18(a2)
        move.l  OB_VY(a2),d1
        bpl.s   .pos
        lsr.l   #8,d1                           ; DE = lo:sub
        cmp.w   #$FC00,d1
        bls.s   .ret                            ; ret nc: Vy >= -4 px (w gore wolno)
.pos:   moveq   #0,d3
        move.b  OB_P21(a2),d3
        lsl.w   #8,d3
        move.b  OB_P20(a2),d3                   ; BC = predkosc obrotu
        move.w  d3,d2
        lsr.w   #5,d2                           ; DE = predkosc >> 5
        and.l   #$0000FFFF,d2
        lsl.l   #8,d2
        sub.l   d2,OB_VY(a2)                    ; Vy -= DE (24 bity, pozyczka do hi)
        move.w  OB_Y(a2),d0
        sub.w   #8,d0
        bcs.s   .clamp                          ; y < 8
        move.w  d3,d0
        sub.w   #$10,d0
        scs     d5                              ; C po sbc
        move.b  d0,OB_P20(a2)
        lsr.w   #8,d0
        move.b  d0,OB_P21(a2)
        tst.b   d5
        beq.s   .ret                            ; ret nc
.clamp: clr.l   OB_VY(a2)
        bclr    #1,OB_P17(a2)
        bset    #2,OB_P17(a2)
        clr.b   OB_P18(a2)
.ret:   rts
