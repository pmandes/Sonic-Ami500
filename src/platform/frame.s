; =====================================================================
; frame.s - petla ramki gry: rdzen + renderer (WP-P8b1), plan-p8b.md par. 1, 2, 5; plan-platforma.md par. 7.4
;
; Model: logika 50 Hz (1 core_tick na VBlank), render po tickach, publikacja w VERTB. Liczba tickow = liczba VBlankow
; (od fr_vbl_base), maks. 1 tick nadrabiany na obieg (E1): spozniona ramka renderu -> zalegly tick od razu, przed publikacja (E9),
; a gdy i to nie wystarczy, nastepny obieg robi 2 ticki i 1 render.
;
; Publiczne:
;   frame_init   a6 = CUSTOM: inicjalizacja renderera, HUD, audio, wejscia i haka VERTB    -> d0.l = 0 ok / kod bledu
;   frame_run    nie wraca: level_enter (pierwsze wejscie w poziom), potem petla ramki
;   frame_vblank hak IRQH_VERTB (publikacja, hud_flush, probka wejscia do FIFO, audio_tick)
;   fr_icon_id, fr_art_set (bajty): zatrzaski ikony monitora i zestawu grafiki sprite'ow dla glue.s
; Zalezne: glue_init / glue_build_bobs / glue_patch / glue_level_reset (src/render/glue.s albo tymczasowo glue_stub.s).
;
; Definicje buildu (SONIC_DEFINES, tylko testy): INPUT_POKE (tablica wymuszen stanu build/ocs/p8b_poke.bin, tylko DEBUG), DEMO (tryb demo rdzenia, wejscie $FF), INPUT_SCRIPT (tablica wejsc RLE
;   build/ocs/p8b_script.bin, tylko DEBUG), SHOT_LIST (build/ocs/p8b_shots.i: punkty kontrolne zrzutow), STRESS_LATE (co 7. ramka
;   render dluzszy niz ramka), TICK_LOG (co ile tickow wiersz T=), TICK_END (po ilu tickach "OK GAME").
; Dziennik szeregowy (DEBUG): T=..., STAT ..., SHOT ..., OK GAME.
; =====================================================================

        include "platform.i"
        include "macros.i"
        include "render.i"
        include "gen/assets.i"
        include "hud.i"
        include "gen/assetids.i"
        include "gen/coredata.i"
        include "gen/state.i"
        include "audio_hw.i"
        include "core/macros.i"                 ; ST_LEVEL_READY, IN_PAUSE_EDGE
        include "core/flow.i"                   ; RSF_ON_BIT, RSCR_*
        ifd     A500_512
        include "core/romadr.i"                 ; RING_ART_BASE
        xref    patch_ahead
        endc

        xref    vbl_count, asset_ptr, asset_size, core_state, core_layout, core_tick
        xref    irq_set_hook, now_lines, disk_sum_rol
        xref    dbg_putc, dbg_puts, dbg_hex8, dbg_hex16, dbg_hex32, dbg_dec32, dbg_nl
        xref    blitq_init, blitq_drain, blitq_stats_reset, bq_stat_count, bq_stat_slots
        xref    cells_tables_init, scroll_init, scroll_invalidate, scroll_render_frame
        xref    display_init, display_set_palette, display_set_sprites, display_sprites_changed
        xref    display_game_palette, display_set_conv, disp_water_line
        xref    disp_ready, disp_rendering, disp_late, disp_shown, display_vblank
        xref    bob_reset, bob_restore, bob_draw_list, bob_new_frame, bob_dropped_l, bob_stat_drawn, bob_rl_over
        xref    prio_flush, pr_stat_cells, arcspr_filter
        ifd     DEBUG
        xref    arc_st_spr, arc_st_ov, arc_st_pr, arc_st_pos, arc_st_bad, arc_st_nfr, arc_st_nfd
        endc
        ifd     PRIO_CACHE_CHECK
        xref    pr_cache_bad, pr_cache_hit, pr_cache_miss, pr_cache_slow
        endc
        xref    patch_reset, patch_frame, pt_overflow, pt_stat_rings
        xref    bgl_sleep, bgl_to_map           ; bgload.s: ladowanie aktu w tle mapy (hak VERTB, uspienie frame_wait)
        xref    hud_init, hud_show, hud_set_ptrs, hud_prepare, hud_flush
        xref    screens_init, screen_load_zx0, screen_show, screen_palette, screen_digits, screen_leave, scr_skipped, screen_icons
        xref    screen_end_init, screen_end_stage, screen_end_char, screen_end_scroll, scr_end_ready   ; E8: ekrany zakonczenia (screens.s)
        xref    audio_init, audio_tick, audio_events, aud_vars
        xref    input_init, input_poll
        ifd     WHDLOAD
        ifd     WHD_QUIT_TICK
        xref    input_kbd_byte, whd_keyexit     ; test W3: symulowany klawisz wyjscia po WHD_QUIT_TICK tickach
        endc
        endc
        ifd     DEMO_JOY
        xref    in_test_btn             ; DEMO_JOY wymaga TITLE_JOY=0,MAP_JOY=0 (input.s tworzy in_test_btn)
        xdef    dj_cnt
        endc
        xref    trainer_inf, trainer_saves
        ifd     DEBUG
        xref    tt_arm, tt_play, tt_rep         ; liczniki calego przebiegu (display.s)
        endc
        ifd     PERF_SAMPLE
        xref    ps_start, ps_stop, ps_dump
        endc
        xref    glue_init, glue_build_bobs, glue_patch, glue_level_reset, glue_unmapped, glue_patch_unmapped
        xdef    audio_bank                      ; bank audio: wspolny z hacktro.s (muzyka hacktro przed frame_init)
        ifd     PERF_STAGES
        xdef    pf_sub_begin, pf_sub_end
        endc
        xdef    frame_init, frame_run, frame_vblank, fr_icon_id, fr_art_set, fr_ticks
        xdef    frame_wait, frame_wait_n, fifo_get, fifo_clear, frame_resync, fr_seen, fr_prev_screen, fr_in_edge, fr_in_n   ; dla titleflow.s (tytul, mapa)
        xref    game_enter, level_next          ; titleflow.s: game_enter = reset gry, tytul, mapa, akt, core_init_level; level_next = ST_NEXTLEVEL (mapa, akt)

        ifd     STRESS_LATE
        ifnd    DEBUG
        fail    "STRESS_LATE wymaga DEBUG (nie wolno wydac ADF ze sztucznym opoznieniem)"
        endc
        endc
        ifd     INPUT_SCRIPT
        ifnd    DEBUG
        fail    "INPUT_SCRIPT wymaga DEBUG (skrypt wejsc tylko do testow)"
        endc
        endc
        ifd     INPUT_POKE
        ifnd    DEBUG
        fail    "INPUT_POKE wymaga DEBUG (wymuszenia stanu tylko do testow)"
        endc
        endc
        ifd     DEBUG
        ifnd    TICK_LOG
TICK_LOG        equ 50                  ; domyslnie w DEBUG: wiersz T= co 50 tickow (jak w P8a)
        endc
        if (TICK_LOG<1)|(TICK_LOG>65535)        ; nawiasy obowiazkowe: w vasm | wiaze mocniej niz < i >
        fail    "TICK_LOG poza zakresem 1..65535 (licznik fr_log_cnt to slowo bez znaku)"
        endc
        ifnd    TICK_END
TICK_END        equ 450
        endc
        endc

; --- bity rs_flags (slowo; bity 0-7 w bajcie +1) ---
RSFB_PAL        equ 1                   ; b1 RSF_PALETTE (bajt +1 slowa rs_flags; romadr.i)
RSFB_ART        equ 5                   ; b5 RSF_ARTSET
RSFB_ICON       equ 6                   ; b6 RSF_ICON
HOLD_ART        equ 7                   ; zamrozenie przy podmianie zestawu tabliczki (VBlanki; tylko zestaw 1 jak w oryginale, 01:5F2D)
        ifnd    ST_NEXTLEVEL
ST_NEXTLEVEL    equ 6                   ; rdzen ustawil g_level i czeka na platforme (pelna-gra.md par. 1.7; core/macros.i po scaleniu C)
        endc
HOLD_VBL        equ 150                 ; trzymanie obrazu przy zrzucie testowym
IN_EDGE         equ 1<<IN_PAUSE_EDGE    ; b8 migawki wejscia: zbocze pauzy
IN_MASK         equ $01FF
FR_IN_IDLE         equ $00FF               ; wejscie spoczynkowe (aktywne zerem)
FIFO_N          equ 4                   ; liczba probek FIFO wejscia
FIFO_MASK       equ 2*FIFO_N-1          ; maska offsetu bajtowego (probki .w)
STRESS_LINES    equ 313+80              ; sztuczne opoznienie renderu: konczy sie 80 linii po nastepnym VBlanku

        section code,code

; ----------------------------------------------------------------------
; frame_init - inicjalizacja warstwy renderowania, HUD-u, audio, wejscia; instalacja haka VERTB
;   Wejscie : a6 = CUSTOM; asset_ptr wypelniony (assets_load_list), rdzen zwiazany (core_bind)
;   Wyjscie : d0.l = 0 ok, inaczej maska AERR_* z audio_init (blad krytyczny)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Kolejnosc jak w tescie p6_bob: blitq, cells, bob, prio, patch, scroll, display; potem HUD, ekrany, glue, audio, wejscie.
; ----------------------------------------------------------------------
frame_init:
        movem.l d2-d7/a2-a5,-(sp)
        lea     asset_ptr,a5
        bsr     blitq_init
        bsr     cells_tables_init               ; R mod 13 i wiersze torusa (niezalezne od aktu); komorki/BOB-y/lata/priorytet wiaze act_bind (actbind.s)
        FCALL   scroll_init
        bsr     display_init
        lea     black_pal,a0
        bsr     display_set_palette
        movea.l ASSET_HUD*4(a5),a0
        bsr     hud_init
        lea     hud_set_ptrs,a0
        bsr     display_set_sprites
        movea.l ASSET_SMS2AMI*4(a5),a0
        bsr     display_set_conv                ; E5: wlasna konwersja palety gry / wody (display_game_palette)
        movea.l ASSET_SMS2AMI*4(a5),a0
        movea.l ASSET_HUD*4(a5),a1
        bsr     screens_init
        movea.l a5,a0
        lea     core_state,a1
        bsr     glue_init
        ; --- bank audio ---
        lea     audio_bank,a0
        move.l  ASSET_WAVES*4(a5),AB_WAVES(a0)
        move.l  ASSET_WAVES_TAB*4(a5),AB_WTAB(a0)
        clr.l   AB_MUSTAB(a0)                           ; music_tab.bin zniknal: AB_MUSIC indeksowany numerem SMS (docs/pelna-gra.md par. 1.8)
        move.l  ASSET_SFX*4(a5),AB_SFX(a0)
        lea     AB_MUSIC(a0),a1                 ; wszystkie pozycje puste, potem wpisy rezydentne wg numeru SMS
        moveq   #AB_NMUSIC_MAX-1,d0
.cmus:  clr.l   (a1)+
        dbf     d0,.cmus
        ifd     ASSET_MUSIC_00                  ; tryb zgodnosci (SONIC_LEGACY_ASSETS=1): muzyka GHZ1 rezydentna; w grze pelnej to plik aktu
        move.l  ASSET_MUSIC_00*4(a5),AB_MUSIC(a0)
        endc
        move.l  ASSET_MUSIC_06*4(a5),AB_MUSIC+6*4(a0)   ; tytul (SMS $06, subtune 8 SID)
        move.l  ASSET_MUSIC_07*4(a5),AB_MUSIC+7*4(a0)   ; mapa swiata (SMS $07, subtune 16 SID; issue #6)
        move.l  ASSET_MUSIC_08*4(a5),AB_MUSIC+8*4(a0)   ; niezwyciezonosc
        move.l  ASSET_MUSIC_09*4(a5),AB_MUSIC+9*4(a0)   ; koniec aktu
        move.l  ASSET_MUSIC_0A*4(a5),AB_MUSIC+10*4(a0)  ; game over
        FCALL   audio_init
        andi.l  #AERR_FATAL,d0
        bne.s   .out
        bsr     input_init
        bsr     fifo_clear
        move.w  #FR_IN_IDLE,fr_in_last           ; stan spoczynkowy wejscia
        moveq   #IRQH_VERTB,d0
        lea     frame_vblank,a0
        bsr     irq_set_hook
        moveq   #0,d0
.out:   movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; frame_vblank - hak VERTB (a6 = CUSTOM; niszczy d0-d1/a0-a1; irq.s zwiekszyl vbl_count)
;   1. display_vblank (publikacja ramki, paleta); 2. hud_flush tylko gdy w tym VBlanku opublikowano ramke (HUD razem z polem
;   gry, przed linia 77); 3. probka wejscia do FIFO; 4. audio_tick (zawsze 50 Hz, niezaleznie od spoznien).
; ----------------------------------------------------------------------
frame_vblank:
        ifd     PERF_STAGES
        bsr     pf_beam
        move.l  d0,-(sp)
        bsr.s   .body
        bsr     pf_beam
        sub.l   (sp)+,d0
        bsr     pf_fix
        add.l   d0,pf_isr
        bra     bgl_to_map
.body:
        endc
        move.l  disp_shown,-(sp)
        bsr     display_vblank
        move.l  (sp)+,d0
        cmp.l   disp_shown,d0
        beq.s   .nohud
        bsr     hud_flush
.nohud: bsr     input_poll
        bsr     fifo_put
        FCALL   audio_tick
        ifd     PERF_STAGES
        rts
        endc
        bra     bgl_to_map              ; ogon: ladowanie aktu w tle mapy (bgload.s): przy przerwanym watku ladowania przelacza na mape, inaczej rts do irq_l3

; ----------------------------------------------------------------------
; fifo_put - (ISR) dopisuje probke d0.w do FIFO 4 x .w; pelne = nadpisuje najstarsza, ale jej b8 (zbocze pauzy) wpada do nowej
;   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
fifo_put:
        lea     fr_fifo,a0
        cmp.w   #FIFO_N,fr_in_n
        bne.s   .room
        move.w  fr_in_rd,d1
        move.w  0(a0,d1.w),d1
        andi.w  #IN_EDGE,d1
        or.w    d1,d0                   ; zbocze nie ginie
        addq.w  #2,fr_in_rd
        andi.w  #FIFO_MASK,fr_in_rd
        subq.w  #1,fr_in_n
.room:  move.w  fr_in_wr,d1
        move.w  d0,0(a0,d1.w)
        addq.w  #2,d1
        andi.w  #FIFO_MASK,d1
        move.w  d1,fr_in_wr
        addq.w  #1,fr_in_n
        rts

; ----------------------------------------------------------------------
; fifo_get - (petla glowna) d0.w = najstarsza probka (b0-b8) albo ostatnia (bez zbocza), gdy FIFO puste; maskuje VERTB na ok. 60 cykli
;   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
fifo_get:
        move.w  sr,-(sp)
        move.w  #SR_SUPER_NOINT,sr
        move.w  fr_in_last,d0
        andi.w  #FR_IN_IDLE,d0
        tst.w   fr_in_n
        beq.s   .emp
        lea     fr_fifo,a0
        move.w  fr_in_rd,d1
        move.w  0(a0,d1.w),d0
        addq.w  #2,d1
        andi.w  #FIFO_MASK,d1
        move.w  d1,fr_in_rd
        subq.w  #1,fr_in_n
.emp:   or.w    fr_in_edge,d0
        clr.w   fr_in_edge
        move.w  d0,d1
        andi.w  #FR_IN_IDLE,d1
        move.w  d1,fr_in_last
        move.w  (sp)+,sr
        andi.l  #IN_MASK,d0
        rts

; ----------------------------------------------------------------------
; fifo_clear - oproznia FIFO zachowujac zbocza pauzy (b8 -> fr_in_edge). Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
fifo_clear:
        move.w  sr,-(sp)
        move.w  #SR_SUPER_NOINT,sr
        lea     fr_fifo,a0
.l:     tst.w   fr_in_n
        beq.s   .d
        move.w  fr_in_rd,d1
        move.w  0(a0,d1.w),d0
        andi.w  #IN_EDGE,d0
        or.w    d0,fr_in_edge
        addq.w  #2,d1
        andi.w  #FIFO_MASK,d1
        move.w  d1,fr_in_rd
        subq.w  #1,fr_in_n
        bra.s   .l
.d:     move.w  (sp)+,sr
        rts

; ----------------------------------------------------------------------
; frame_resync - dlug tickow = 0 od teraz, FIFO wejscia wyczyszczone (z zachowaniem zbocza pauzy)
;   Wolac po kazdej operacji, ktora wstrzymala czas (przebudowa okna, ekrany, zamrozenie, log).   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
frame_resync:
        move.l  vbl_count,d0
        sub.l   fr_ticks,d0
        move.l  d0,fr_vbl_base
        clr.b   fr_resync_req           ; zadanie resyncu (log DEBUG) zalatwione
        bra     fifo_clear

; ----------------------------------------------------------------------
; input_next - wejscie dla nastepnego ticku: d0.l = wejscie (b0-b8, reszta 0)
;   DEMO: $FF. INPUT_SCRIPT (DEBUG): kolejna probka tablicy RLE {licznik.w, wejscie.w}; po koncu $FF. Inaczej FIFO.
;   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
input_next:
        ifd     DEMO
        move.l  #FR_IN_IDLE,d0
        rts
        endc
        ifd     INPUT_SCRIPT
        ifd     DEBUG
        move.l  fr_sc_ptr,d0
        bne.s   .have
        lea     p8b_script,a0
        move.l  a0,fr_sc_ptr
        clr.w   fr_sc_left
.have:  tst.w   fr_sc_left
        bne.s   .cur
        movea.l fr_sc_ptr,a0
        move.w  (a0)+,d0                ; licznik wpisu; 0 = koniec
        beq.s   .end
        move.w  d0,fr_sc_left
        move.w  (a0)+,fr_sc_in
        move.l  a0,fr_sc_ptr
        move.w  fr_sc_in,d0
        andi.l  #IN_MASK,d0
        subq.w  #1,fr_sc_left
        andi.w  #FR_IN_IDLE,fr_sc_in       ; zbocze pauzy tylko w pierwszym ticku wpisu
        rts
.cur:   subq.w  #1,fr_sc_left
        moveq   #0,d0
        move.w  fr_sc_in,d0
        rts
.end:   move.w  #1,fr_sc_left          ; po koncu skryptu stale $FF
        move.w  #FR_IN_IDLE,fr_sc_in
        subq.l  #2,a0                   ; wskaznik zostaje na terminatorze
        move.l  a0,fr_sc_ptr
        move.l  #FR_IN_IDLE,d0
        rts
        endc
        endc
        bra     fifo_get

        ifd     DEMO_JOY
; ----------------------------------------------------------------------
; dj_step - (DEBUG, DEMO_JOY=X) test demo przerwanego przyciskiem: w pierwszym demie, w ticku X-1 (licznik dj_cnt = ticki dema od game_enter)
;   ustawia in_test_btn (input_poll poda go przez sprzet: JOY/POTGOR -> FIFO, widoczny od nastepnej ramki), a 4 ticki pozniej
;   (dj_cnt = X+3) puszcza (jednorazowo). Okno widocznosci dla rdzenia zalezy od ramek (poll co ramke, do 2 tickow na ramke), wiec
;   moze obejmowac 3-4 ticki; model testu (run.py) daje 3 ticki od ticku X+1, a demo konczy sie przy PIERWSZYM ticku z przyciskiem -
;   dluzsze okno wyniku nie zmienia (potwierdzone ziarnami Mesena).
;   Wejscie: a2 = core_state. Niszczy: nic (d0 zachowane).
; ----------------------------------------------------------------------
dj_step:
        btst    #0,core_flags+1(a2)     ; tylko tryb demo
        beq.s   .out
        tst.b   dj_done
        bne.s   .out
        move.w  d0,-(sp)
        move.w  dj_cnt,d0
        addq.w  #1,dj_cnt
        cmp.w   #DEMO_JOY-1,d0          ; ustawienie w ticku X-1: input_poll widzi je w nastepnej ramce, wiec rdzen dostaje przycisk od ticku X+1 (jak Mesen)
        bne.s   .n1
        move.b  #1,in_test_btn
.n1:    cmp.w   #DEMO_JOY+3,d0
        bne.s   .n2
        clr.b   in_test_btn
        move.b  #1,dj_done              ; jednorazowo: kolejne dema bez przycisku
.n2:    move.w  (sp)+,d0
.out:   rts
        endc

        ifd     INPUT_POKE
        ifd     DEBUG
; ----------------------------------------------------------------------
; poke_apply - (tylko test) wymuszenia stanu rdzenia przed tickiem fr_ticks+1.
;   512: grupy {tick.w, liczba.w, {offset.w, wartosc.w}...}; pozostale: {tick.w, offset.w, wartosc.w}.
;   Koniec obu formatow: tick.w = 0. Grupy posortowane wzgledem ticku.
;   Wejscie : a2 = core_state.   Niszczy: d0-d1/a0.   Odpowiednik: poke Mesena (m3_ref.lua), tu miedzy tickami (p8b_golden.py robi to samo).
; ----------------------------------------------------------------------
poke_apply:
        movea.l fr_pk_ptr,a0
        move.w  fr_ticks+2,d0
        addq.w  #1,d0                   ; numer nadchodzacego ticku
.l:     move.w  (a0),d1
        beq.s   .out                    ; koniec tablicy
        cmp.w   d0,d1
        bne.s   .out                    ; tablica posortowana: nastepne wpisy dotycza pozniejszych tickow
        ifd     A500_512
        move.w  2(a0),d0                ; liczba par w tej grupie
        addq.l  #4,a0
        tst.w   d0
        beq.s   .group_done
.pair:  move.w  (a0)+,d1               ; offset w core_state
        move.b  1(a0),0(a2,d1.w)       ; mlodszy bajt slowa wartosci
        addq.l  #2,a0
        subq.w  #1,d0
        bne.s   .pair
.group_done:
        move.l  a0,fr_pk_ptr
        move.w  fr_ticks+2,d0          ; dopusc kolejne grupy tego samego ticku
        addq.w  #1,d0
        else
        move.w  2(a0),d1                ; offset w core_state
        move.b  5(a0),0(a2,d1.w)        ; wartosc (mlodszy bajt slowa)
        addq.l  #6,a0
        move.l  a0,fr_pk_ptr
        endc
        bra.s   .l
.out:   rts
        endc
        endc

; ----------------------------------------------------------------------
; frame_wait - czeka na nowy VBlank i na opublikowanie poprzedniej ramki (disp_ready = 0); aktualizuje fr_seen
;   Algorytm: SR = $2700, test, `stop #$2000` (atomowo wlacza przerwania i usypia) - brak utraconego VBlanku.
;   Niszczy: d0
; ----------------------------------------------------------------------
frame_wait:
.w:     move.w  #SR_SUPER_NOINT,sr
        move.l  vbl_count,d0
        cmp.l   fr_seen,d0
        bne.s   .chk
.sl:    bsr     bgl_sleep               ; stop (albo, przy ladowaniu aktu w tle, oddanie sterowania ladowaniu)
        bra.s   .w
.chk:   tst.w   disp_ready
        bne.s   .sl
        move.w  #SR_SUPER,sr
        move.l  d0,fr_seen
        rts

; frame_wait_pub - czeka az disp_ready = 0 (ramka opublikowana). Niszczy: nic
frame_wait_pub:
.w:     move.w  #SR_SUPER_NOINT,sr
        tst.w   disp_ready
        beq.s   .ok
        bsr     bgl_sleep
        bra.s   .w
.ok:    move.w  #SR_SUPER,sr
        rts

; frame_wait_n - czeka d0.w VBlankow (stop). Niszczy: d0-d1
frame_wait_n:
        andi.l  #$FFFF,d0                       ; d0.w = liczba VBlankow (starsze slowo moze byc smieciem)
        move.l  vbl_count,d1
        add.l   d0,d1
.w:     move.w  #SR_SUPER_NOINT,sr
        move.l  vbl_count,d0
        cmp.l   d1,d0
        bhs.s   .ok
        bsr     bgl_sleep
        bra.s   .w
.ok:    move.w  #SR_SUPER,sr
        move.l  vbl_count,fr_seen
        rts

; ----------------------------------------------------------------------
; frame_run - petla ramki (nie wraca). a2 = core_state, a6 = CUSTOM stale.
;   Pierwsze wejscie w poziom: level_enter (po core_init_level z main.s). Potem obiegi:
;   1. frame_wait; 2. zamrozenie (fr_hold); 3. dlug = (vbl_count - fr_vbl_base) - fr_ticks, n = min(dlug, 2);
;   4. n x (wejscie, core_tick, tick_consume); 5. status 1 -> level_enter; ST_TITLE (5, tylko FLOW_TITLE: koniec dema albo game over)
;   -> game_enter (titleflow.s: tytul, mapa, wyjscie, core_init_level) + audio + level_enter + .top; rs_screen != 0 -> ekrany; 6. render + publikacja.
;   Oryginal: @main_level_loop 00:1DAE (tick), irq_start 00:0073 (VBlank: wejscie, RNG, publikacja). Koszt: ticki najgorzej ok. 85 linii
;   (n = 2 po spoznieniu), render do ok. 470 linii (pomiar: plan-platforma.md par. 18); sam render loguje STAT rnd=.
; ----------------------------------------------------------------------
frame_run:
        lea     CUSTOM,a6
        lea     core_state,a2
        move.l  vbl_count,fr_seen
        clr.l   fr_ticks
        ; muzyka startowa: kolejka audio z core_init_level (main.s) czeka na odbior - pierwszy core_tick by ja skasowal
        tst.b   ae_n(a2)
        beq.s   .noae0
        ifd     DEBUG
        bsr     log_ae0
        endc
        lea     ae_n(a2),a0
        FCALL   audio_events
.noae0: bsr     level_enter
        ifd     DEBUG
        bsr     stats_clear
        endc
        ifd     INPUT_POKE
        ifd     DEBUG
        lea     p8b_poke,a0
        move.l  a0,fr_pk_ptr
        endc
        endc
        BTMARK  "first_frame"            ; (BOOT_TIME) poziom wejsciowy narysowany, wejscie do petli ramki
.top:
        ; --- 0. tick zalegly przed publikacja (E9): ramka skonczyla sie po VBlanku (disp_ready = 1 czeka na nastepny), a tick tego VBlanku juz
        ;     jest nalezny. Wykonany od razu, w czasie i tak straconym na czekanie, nie obciaza nastepnej ramki: ma ona znow 1 tick. Bez tego jedno
        ;     spoznienie robilo lancuch (2 ticki + render > 312 linii -> kolejne spoznienie) i 25 kl./s az do lzejszej sceny. ---
        tst.w   fr_hold                 ; zamrozenie / ramka bez ticku / ekran: bez wyprzedzania
        bne.s   .nopre
        tst.w   fr_skip_tick
        bne.s   .nopre
        tst.b   fr_prev_screen
        bne.s   .nopre
        move.l  vbl_count,d0
        sub.l   fr_vbl_base,d0
        sub.l   fr_ticks,d0
        ble.s   .nopre                  ; brak dlugu: ramka zdazyla, zwykle czekanie
        tst.w   disp_ready              ; PO dlugu: VBlank miedzy testami tylko przywraca zwykla droge (odwrotnie gubilby ramke)
        beq.s   .nopre
        ifd     DEBUG
        bsr     now_lines
        move.l  d0,st_t0
        clr.b   tt_m
        endc
        moveq   #0,d4                   ; jeden tick
        moveq   #1,d3                   ; znacznik: tick wyprzedzajacy
        bra     .tick
.nopre: bsr     frame_wait
        ifd     DEBUG
        bsr     now_lines
        move.l  d0,st_t0
        clr.b   tt_m
        ifd     PERF_STAGES
        bsr     pf_begin
        endc
        endc
        ; --- 1b. cyfry ekranu wyniku zaraz po VBlanku (kontrakt P9): stan z poprzedniego ticku ---
        cmp.b   #RSCR_TALLY,fr_prev_screen
        blo.s   .nodig
        lea     rs_main(a2),a0
        move.b  rs_n_main(a2),d0
        bsr     screen_digits
.nodig:
        ; --- 2. zamrozenie ---
        tst.w   fr_hold
        beq.s   .nohold
        subq.w  #1,fr_hold
        bne     .top
        bsr     frame_resync            ; koniec zamrozenia: pierwsza ramka z tabliczka bez ticku
        move.w  #1,fr_skip_tick
.nohold:
        tst.w   fr_skip_tick
        beq.s   .debt
        clr.w   fr_skip_tick
        bra     .render
        ; --- 3. dlug ---
.debt:  move.l  vbl_count,d0
        sub.l   fr_vbl_base,d0
        sub.l   fr_ticks,d0
        ble     .top                    ; brak dlugu (tuz po resync): czekaj na kolejny VBlank
        moveq   #2,d1
        cmp.l   d1,d0
        ble.s   .dok
        sub.l   d1,d0                   ; dlug ponad 2: gra zwalnia (nie powinno wystapic poza przebudowa)
        add.l   d0,fr_vbl_base
        addq.w  #1,fr_slow
        moveq   #2,d0
.dok:   move.w  d0,d4
        subq.w  #1,d4                   ; d4 = n-1 (dbf)
        moveq   #0,d3                   ; zwykle ticki: po nich render
        ; --- 4. ticki ---
.tick:
        ifd     INPUT_POKE
        ifd     DEBUG
        bsr     poke_apply              ; wymuszenia stanu testu PRZED tickiem (jak p8b_golden.py)
        endc
        endc
        ifd     DEMO_JOY
        bsr     dj_step                 ; test: krotkie nacisniecie przycisku 2 w demie (DEMO_JOY = numer ticku dema), patrz dj_step
        endc
        bsr     input_next
        move.b  g_lives(a2),d5          ; zycia przed tickiem (trainer: nieskonczone zycia; d5 zachowany przez core_tick wg ABI)
        FCALL   core_tick               ; d0.w = status (FCALL: DEBUG jsr, wydanie bsr - zasieg bsr.w)
        ifd     PERF_STAGES
        move.w  d0,-(sp)
        moveq   #0,d0
        bsr     pf_mark
        addq.w  #1,pf_cur_ticks
        move.w  (sp)+,d0
        endc
        tst.b   trainer_inf
        beq.s   .nolife                 ; trainer wylaczony: rdzen i stan bez zmian (koszt ok. 38 cykli na tick)
        btst    #0,core_flags+1(a2)     ; tryb demo (core_flags b0): hak nie dziala, demo ma isc dokladnie jak w Mesenie (koszt 24 cykle na tick: btst 16 + bne.s 8, tylko gdy trainer wlaczony)
        bne.s   .nolife
        cmp.b   g_lives(a2),d5
        bls.s   .nolife                 ; zycia nie spadly (d5 <= biezace)
        cmpi.b  #FP_END,flow_phase(a2)  ; zakonczenie gry: wynik koncowy (ending.s .k4, @each_life 00:17F4) zamienia zycia na premie
        beq.s   .nolife                 ; i odejmuje je - oddanie zycia zapetlaloby wynik (issue #33); koszt tylko gdy zycia spadly
        move.b  d5,g_lives(a2)          ; INFINITE LIVES: oddaj zycie odjete w tym ticku (sonic_dmg.s sonic_dying, oryginal 01:543C)
        move.b  d5,rs_hud_lives(a2)     ; HUD nie pokazuje spadku
        addq.w  #1,trainer_saves
.nolife:
        addq.l  #1,fr_ticks
        ifd     DEBUG
        addq.b  #1,tt_m                 ; ticki od ostatniego st_t0 (objete polem "koniec" sladu)
        addq.w  #1,tt_pend              ; ticki od ostatniej ramki rozgrywki (lost = ticki miedzy kolejnymi render_frame)
        endc
        bsr     tick_consume            ; d0.w != 0: zdarzenie blokujace
        ifd     PERF_STAGES
        move.w  d0,-(sp)
        moveq   #1,d0
        bsr     pf_mark
        move.w  (sp)+,d0
        endc
        ifd     DEBUG
        bsr     log_check               ; d0 zachowane
        endc
        tst.w   d0
        bne.s   .blocked
        dbf     d4,.tick
        tst.w   d3
        beq.s   .blocked
        tst.b   fr_resync_req           ; tick wyprzedzajacy bez zdarzen: wroc czekac na publikacje (render po nastepnym ticku)
        bne.s   .blocked                ; (po dzienniku DEBUG: render od razu, jak przy zwyklym ticku - zeruje dlug)
        ifd     DEBUG
        bsr     st_tick_done
        endc
        bra     .top
.blocked:
        tst.w   d3
        beq.s   .pubok
        bsr     frame_wait_pub          ; zdarzenie w ticku wyprzedzajacym: dalej jak zawsze, z opublikowana poprzednia ramka
.pubok:
        ifd     DEBUG
        bsr     st_tick_done
        endc
        tst.b   fr_title                ; ST_TITLE: ekran tytulowy, mapa (zaslepka), nowy start poziomu (titleflow.s)
        beq.s   .notitle
        clr.b   fr_title
        bsr     game_enter              ; core_reset_game + tytul + mapa + act_load/act_bind + core_init_level (tryb gry albo demo)
        bra.s   .enter
.notitle:
        tst.b   fr_next
        beq.s   .nonext
        clr.b   fr_next
        bsr     level_next              ; mapa swiata (flow_map = 1) albo czarny ekran, act_load, act_bind, core_init_level(g_level)
.enter: tst.b   ae_n(a2)                ; muzyka poziomu z kolejki rdzenia (jak na starcie w frame_run)
        beq.s   .noae1
        lea     ae_n(a2),a0
        FCALL   audio_events
.noae1: bsr     level_enter
        bra     .top
.nonext:
        tst.b   fr_lvl                  ; najpierw zdarzenia blokujace; resync zadany przez log dopiero na sciezce renderu
        beq.s   .nolvl
        clr.b   fr_lvl
        bsr     level_enter
        bra     .top
.nolvl: tst.w   fr_hold
        ifd     DEBUG
        beq.s   .nhold
        bsr     tt_segment              ; zamrozenie: ticki bez ramki z zalozenia, nowy odcinek pomiaru
        bra     .top
.nhold:
        else
        bne     .top                    ; zamrozenie: bez renderu tego ticku
        endc
        tst.b   rs_screen(a2)
        bne.s   .screen
        tst.b   fr_prev_screen
        beq.s   .render
        bsr     level_enter             ; powrot z ekranu bez statusu 1 (awaryjnie): pelna przebudowa
        bra     .top
.screen:
        ifd     DEBUG
        bsr     tt_segment              ; ekran przejsciowy: poza licznikami rozgrywki
        endc
        bsr     screen_step
        ifd     SHOT_LIST
        bsr     shot_screen             ; punkt zrzutu na ekranie wyniku / game over: najpierw cyfry stanu tego ticku
        endc
        bra     .top
        ; --- 6. render ---
.render:
        tst.b   fr_resync_req           ; po dzienniku (DEBUG): dlug = 0, ale ramka tego ticku jest renderowana (bez dodatkowego ticku)
        beq.s   .rr
        bsr     frame_resync
.rr:    bsr     render_frame
        ifd     SHOT_LIST
        bsr     shot_check
        endc
        bra     .top

; ----------------------------------------------------------------------
; render_frame - pelna ramka gry na buforze tylnym i publikacja (disp_ready). Zbiera statystyki DEBUG.
;   Niszczy: d0-d2/a0-a1 (d3-d7/a2/a6 zachowane)
; ----------------------------------------------------------------------
render_frame:
        move.w  #1,disp_rendering
        bsr     blitq_stats_reset
        clr.b   fr_nobob
        ifd     DEBUG
        bsr     tt_frame                ; liczniki lost / frames (ticki bez wlasnej ramki)
        endc
        ifd     DEBUG
        bsr     now_lines
        move.l  d0,st_trs                       ; poczatek samego renderu (po tickach)
        endc
        bsr     render_game
        ifd     STRESS_LATE
        subq.w  #1,fr_stress
        bgt.s   .nostress
        move.w  #7,fr_stress
.str:   bsr     now_lines               ; render dluzszy niz ramka (tylko test E1): czekanie po rastrze, nie petla opozniajaca
        sub.l   st_t0s,d0
        cmp.l   #STRESS_LINES,d0
        blo.s   .str
.nostress:
        endc
        ifd     DEBUG
        bsr     now_lines
        move.l  d0,st_tcpu
        endc
        bsr     blitq_drain
        ifd     DEBUG
        ifd     PERF_STAGES
        moveq   #10,d0
        bsr     pf_mark
        endc
        bsr     now_lines
        move.l  d0,st_tovh
        bsr     st_frame_done
        bsr     now_lines
        sub.l   st_tovh,d0              ; narzut samej statystyki (linie rastra) - STAT ovh= (narzut DEBUG, plan-p8b.md par. 5c)
        cmp.l   st_ovh_max,d0
        bls.s   .ovh
        move.l  d0,st_ovh_max
.ovh:
        endc
        ifd     DEBUG
        move.b  #1,tt_arm               ; od publikacji tej ramki display_vblank liczy VBlanki bez nowego obrazu
        endc
        move.w  #1,disp_ready
        clr.w   disp_rendering
        ifd     A500_512
        bsr     fr_ahead                ; po publikacji: VBlank moze pokazac gotowy obraz
        endc
        rts

; ----------------------------------------------------------------------
; render_game - kroki 1-7 z plan-p8b.md par. 2.1 na buforze tylnym (a2 = core_state, a6 = CUSTOM)
;   fr_nobob != 0: bez BOB-ow i priorytetu (level_enter).   Niszczy: d0-d2/a0-a1 (d3-d7/a2-a6 zachowane)
;   Oryginal: 00:1DAE (@main_level_loop: kolejnosc krokow), obraz wlaczany w 1. ticku 00:1E69. Koszt: do ok. 470 linii w najgorszym oknie (plan-platforma.md par. 18).
; ----------------------------------------------------------------------
render_game:
        ifd     DEBUG
        move.l  st_t0,st_t0s
        endc
        bsr     fr_pal_stage                    ; paleta i linia wody PRZED budowa listy Coppera (blok palety w liscie)
        ifd     PERF_STAGES
        moveq   #2,d0
        bsr     pf_mark
        endc
        move.w  rs_cam_x(a2),d0
        move.w  rs_cam_y(a2),d1
        FCALL   scroll_render_frame
        ifd     PERF_STAGES
        moveq   #3,d0
        bsr     pf_mark
        endc
        move.w  #-1,disp_water_line             ; ekrany (screens.s) buduja listy bez wody
        move.w  rs_cam_x(a2),d0
        move.w  rs_cam_y(a2),d1
        moveq   #0,d2
        move.b  rs_ring_frame(a2),d2
        bsr     patch_frame
        ifd     PERF_STAGES
        moveq   #4,d0
        bsr     pf_mark
        endc
        bsr     bob_restore
        ifd     PERF_STAGES
        moveq   #5,d0
        bsr     pf_mark
        endc
        bsr     bob_new_frame
        btst    #RSF_ON_BIT,rs_flags+1(a2)
        beq     .off
        tst.b   fr_nobob
        bne.s   .hud
        bsr     glue_build_bobs         ; -> a0 = lista, d0.w = n
        ifd     PERF_STAGES
        movem.l d0/a0,-(sp)
        moveq   #6,d0
        bsr     pf_mark
        movem.l (sp)+,d0/a0
        endc
        move.w  rs_cam_x(a2),d1
        move.w  rs_cam_y(a2),d2
        bsr     arcspr_filter           ; K3 (E9-W): luk zapperow SKY3 jako sprite 6+7, gdy zgodny pikselowo (usuwa 10 wpisow z listy)
        tst.w   d0
        beq.s   .hud                    ; n = 0: bez bob_draw_list i bez prio_flush (pr_n nieaktualne - blitowalby stare komorki)
        move.w  rs_cam_x(a2),d1
        move.w  rs_cam_y(a2),d2
        bsr     bob_draw_list
        ifd     PERF_STAGES
        moveq   #7,d0
        bsr     pf_mark
        endc
        move.w  rs_cam_x(a2),d0
        move.w  rs_cam_y(a2),d1
        bsr     prio_flush
        ifd     PERF_STAGES
        moveq   #8,d0
        bsr     pf_mark
        endc
.hud:   lea     rs_hud_flags(a2),a0
        bsr     hud_prepare
        ifd     PERF_STAGES
        moveq   #9,d0
        bsr     pf_mark
        endc
        rts
.off:   rts

        ifd     A500_512
; fr_ahead - warunkowo przygotowuje nastepna klatke pierscieni w SS.
; Wejscie: a2 = core_state, a6 = CUSTOM; d0-d1/a0-a1 robocze.
; Oryginal SMS: brak; wywolywane po publikacji listy Coppera.
fr_ahead:
        btst    #RSF_ON_BIT,rs_flags+1(a2)
        beq.s   .noahead
        ; Etap specjalny: wskaznik z timera zostanie zuzyty w nastepnym ticku.
        moveq   #0,d0
        move.b  g_level(a2),d0
        cmp.w   #$1c,d0
        blo.s   .noahead
        cmp.w   #$23,d0
        bhi.s   .noahead
        move.w  g_new_ring_tiles_ptr(a2),d0
        cmp.w   g_old_ring_tiles_ptr(a2),d0
        beq.s   .noahead
        subi.w  #RING_ART_BASE,d0
        cmp.w   #5*$80,d0
        bhi.s   .noahead
        move.w  d0,d1
        and.w   #$7f,d1
        bne.s   .noahead
        lsr.w   #7,d0
        bsr     patch_ahead
.noahead:
        rts
        endc

; ----------------------------------------------------------------------
; fr_pal_stage - paleta ramki gry i podzial palety wody (E5), wolane na poczatku render_game (przed budowa listy Coppera)
;   Wejscie : a2 = core_state   Wyjscie: disp_water_line (1..191 albo -1), paleta (display_game_palette / czern)
;   Niszczy : d0-d1/a0-a1
;   Algorytm: obraz wylaczony (RSF b0 = 0): czern, bez wody. Inaczej linia wody = rs_water_line (0 i $FF = bez podzialu Coppera:
;             przy 0 rs_palette ma juz palete wodna, par. 2.7); paleta przy zboczu b0 albo zakumulowanym b1 (pod woda b1 w kazdym ticku -
;             display_game_palette przelicza tylko przy zmianie bajtow). disp_water_line zerowany po budowie listy w render_game.
;   Oryginal: palette_signal / load_palettes_IRQ 00:0174, linia wody line_irq 00:01F2 (docs/pelna-gra.md par. 2.7)
; ----------------------------------------------------------------------
fr_pal_stage:
        btst    #RSF_ON_BIT,rs_flags+1(a2)
        beq.s   .off
        moveq   #0,d0
        move.b  rs_water_line(a2),d0
        beq.s   .nowl                   ; 0: cala scena pod woda = rs_palette
        cmp.w   #SCR_VIS_H,d0
        blo.s   .wl                     ; 1..191
.nowl:  moveq   #-1,d0
.wl:    move.w  d0,disp_water_line
        tst.b   fr_prev_on
        beq.s   .dopal
        btst    #RSFB_PAL,fr_acc_flags+1
        beq.s   .nopal
.dopal: lea     rs_palette(a2),a0
        lea     rs_water_cram(a2),a1
        bsr     display_game_palette        ; d0 = linia wody
.nopal: move.b  #1,fr_prev_on
        clr.w   fr_acc_flags
        rts
.off:   move.w  #-1,disp_water_line
        lea     black_pal,a0                ; obraz wylaczony (od core_init_level do pierwszego ticku): paleta czarna
        bsr     display_set_palette
        clr.b   fr_prev_on
        clr.w   fr_acc_flags
        rts

; ----------------------------------------------------------------------
; tick_consume - odczyt render_state po KAZDYM core_tick (zdarzenia kasowane na poczatku nastepnego ticku)
;   Wejscie : d0.w = status z core_tick, a2 = core_state
;   Wyjscie : d0.w != 0 = zdarzenie blokujace (status 1, zmiana rs_screen, zamrozenie, punkt zrzutu)
;   Niszczy : d0-d1/a0-a1 (d2-d3 zachowane)
; Zatrzaski: fr_icon_id/fr_art_set czytane przy b6/b5 po akumulacji; zerowane w level_enter (status 1) - rownowazne z Latch w p8b_scene.py
;   (ten zeruje przy b0 = 0 i rs_screen = 0 PRZED b5/b6; na danych rdzenia daja ten sam wynik).
;   Akcje: audio_events, akumulacja rs_flags, lata (glue_patch), zatrzask ikony, zestaw grafiki (b5), status 1, rs_screen.
; ----------------------------------------------------------------------
tick_consume:
        movem.l d2-d3,-(sp)
        move.w  d0,d3
        move.w  d0,fr_status
        moveq   #0,d2
        tst.b   ae_n(a2)
        beq.s   .noae
        lea     ae_n(a2),a0
        FCALL   audio_events
.noae:  ifd     DEBUG
        move.b  ae_lost(a2),fr_ae_lost
        endc
        bsr     glue_patch              ; BEZWARUNKOWO po kazdym ticku (kontrakt glue.s: pamiec lat wykrywa zmiane okna tylko tu; kind 0 ok. 60 cykli)
        move.w  rs_flags(a2),d1
        or.w    d1,fr_acc_flags
        btst    #RSFB_ICON,d1
        beq.s   .noicon
        move.b  rs_icon_id(a2),fr_icon_id
.noicon:
        btst    #RSFB_ART,d1
        beq.s   .noart
        move.b  rs_art_set(a2),d0       ; zestaw kafli sprite'ow 0-3 (pelna-gra.md par. 1.2)
        cmp.b   fr_art_set,d0
        beq.s   .noart                  ; bez zmiany
        move.b  d0,fr_art_set
        cmp.b   #1,d0
        bne.s   .noart                  ; zamrozenie obrazu (ladowanie tabliczki 01:5F2D) tylko przy zestawie 1; inne zestawy: bez zamrozenia
        move.w  #HOLD_ART,fr_hold
        moveq   #1,d2
.noart: cmp.w   #ST_LEVEL_READY,d3
        bne.s   .nolv
        move.b  #1,fr_lvl
        moveq   #1,d2
.nolv:  cmp.w   #ST_TITLE,d3                    ; koniec rozgrywki (FLOW_TITLE): game over / koniec dema -> tytul
        bne.s   .notl
        move.b  #1,fr_title
        moveq   #1,d2
.notl:  cmp.w   #ST_NEXTLEVEL,d3                ; koniec aktu: rdzen ustawil g_level, platforma pokazuje mape i wczytuje akt (level_next)
        bne.s   .notn
        move.b  #1,fr_next
        moveq   #1,d2
.notn:  move.b  rs_screen(a2),d0
        cmp.b   fr_prev_screen,d0
        beq.s   .noscr
        moveq   #1,d2
.noscr: ifd     SHOT_LIST
        movea.l fr_shot_ptr,a0
        move.w  (a0),d0
        beq.s   .noshot
        cmp.w   fr_ticks+2,d0
        bne.s   .noshot
        move.b  #1,fr_shot
        moveq   #1,d2
.noshot:
        endc
        move.w  d2,d0
        movem.l (sp)+,d2-d3
        rts

; ----------------------------------------------------------------------
; level_enter - wejscie w poziom: start programu i status 1 (restart, punkt kontrolny, nowy akt) - plan-p8b.md par. 2.9
;   Przebudowa okna trwa kilka VBlankow bez tickow; po niej frame_resync. Obraz czarny podczas przebudowy.
;   Niszczy: d0-d3/a0-a1
; ----------------------------------------------------------------------
level_enter:
        bsr     blitq_drain
        ifd     DEBUG
        bsr     tt_snap                 ; migawka licznikow przy wejsciu w akt (wiersze ACT w TOT)
        bsr     tt_segment              ; przebudowa okna: nowy odcinek pomiaru
        endc
        tst.b   fr_prev_screen
        beq.s   .noscr
        bsr     screen_leave            ; HUD z powrotem, listy
        clr.b   fr_prev_screen
.noscr: bsr     fr_invalidate
        bsr     bob_reset
        bsr     patch_reset
        bsr     glue_level_reset
        clr.b   fr_icon_id
        clr.b   fr_art_set
        clr.w   fr_hold
        lea     black_pal,a0
        bsr     display_set_palette
        clr.b   fr_prev_on
        moveq   #1,d0
        bsr     hud_show
        bsr     display_sprites_changed
        move.b  #1,fr_nobob
        moveq   #2-1,d3                 ; dwie pelne ramki bez BOB-ow: przebudowa czystego + A, potem B
.rf:    bsr     frame_wait_pub
        move.w  #1,disp_rendering
        bsr     blitq_stats_reset
        ifd     DEBUG
        bsr     now_lines
        move.l  d0,st_t0
        endc
        bsr     render_game
        bsr     blitq_drain
        move.w  #1,disp_ready
        clr.w   disp_rendering
        dbf     d3,.rf
        clr.b   fr_nobob
        bsr     frame_wait_pub          ; opublikuj druga ramke (HUD flush w tym VBlanku)
        bsr     frame_resync
        ifd     DEBUG
        bsr     stats_clear
        endc
        rts

; fr_invalidate - uniewaznia okna trzech buforow przewijanych (scroll_invalidate z P3)
fr_invalidate:
        bra     scroll_invalidate       ; P3: A, B i czysty (nie w trakcie renderu)

; ----------------------------------------------------------------------
; screen_step - automat ekranow przejsciowych (rs_screen != 0), plan-p8b.md par. 2.8
;   Zmiana rs_screen: blitq_drain; 1 = czarny ekran; 2-5 (wynik aktu, game over, wynik etapu specjalnego, kontynuacja; E1M: obraz wg scr_asset_tab,
;   ikony szmaragdow / kontynuacji do bufora tylnego): screen_show(1) PRZED wczytaniem obrazu (review P9), screen_load_mem
; (screen_load_zx0: strumien ZX0 z pamieci ogolnej), paleta czarna, screen_show(n). screen_show blokuje ok. 2,5 ramki: po nim frame_resync (bez nadrabiania).
;   Bez zmiany ekranu (2/3): paleta z rs_palette przy b1/zboczu b0 albo czarna przy b0 = 0; cyfry (screen_digits) rysuje frame_run
;   zaraz po VBlanku. Przejscie 1 -> 2/3 nie powtarza screen_show(1).
;   Oryginal: fade_screen_to_black 00:0A40 (czarny ekran), load_art tabliczki 01:5F2D.   Niszczy: d0-d3/a0-a1
; ----------------------------------------------------------------------
screen_step:
        moveq   #0,d2
        move.b  rs_screen(a2),d2
        move.b  fr_prev_screen,d3
        cmp.b   d3,d2
        beq     .same
        move.b  d2,fr_prev_screen
        bsr     blitq_drain
        cmp.b   #RSCR_END,d3
        bhs.s   .alblk                  ; E8: ekran zakonczenia po ekranie zakonczenia (np. obraz -> obraz po bieli): bez czerni, paleta (biel) zostaje
        cmp.b   #RSCR_BLACK,d3
        beq.s   .alblk                  ; czarny ekran juz pokazany: bez ponownych 2,5 ramki
        moveq   #RSCR_BLACK,d0
        bsr     screen_show             ; czarny ekran najpierw (obraz nie moze nadpisac wyswietlanego bufora)
.alblk:
        cmp.b   #RSCR_BLACK,d2
        beq.s   .done
        lea     asset_ptr,a0
        move.w  d2,d0
        add.w   d0,d0
        add.w   d0,d0                   ; rs_screen * 4
        lea     scr_asset_tab-8(pc),a1  ; tablica od ekranu 2 (wpis ekranu 2 = scr_asset_tab; ekrany 0-1 nie dochodza tu)
        move.l  (a1,d0.w),d0            ; d0 = numer zasobu * 4 (ASSET_*)
        movea.l (a0,d0.w),a0            ; strumien ZX0 obrazu ekranu
        bsr     screen_load_zx0         ; obrazy scr_* to strumienie ZX0 trzymane spakowane w pamieci ogolnej (keep)
        cmp.b   #RSCR_END,d2
        bhs     .endscr                 ; E8: ekrany zakonczenia: dane sprite'ow / nakladek, bez ikon
        ; ikony kafli tla (E1M): szmaragdy chaosu na ekranach wyniku (2, 4: oryginal 00:15B3), kontynuacje na ekranie 5 (00:1477); do bufora tylnego
        ; PRZED screen_show (kopia czystego tla pod cyfry obejmuje ikony)
        move.b  g_chaos_emeralds_collected(a2),d1
        cmp.b   #RSCR_CONTINUE,d2
        bne.s   .icn
        move.b  g_continues(a2),d1
.icn:   cmp.b   #RSCR_GAMEOVER,d2
        beq.s   .noicon                 ; zwykly game over (3) bez ikon
        lea     asset_ptr,a1
        movea.l ASSET_ICONS*4(a1),a1
        move.b  d2,d0
        bsr     screen_icons
.noicon:
        lea     black_pal,a0
        bsr     display_set_palette
.shw:   move.b  d2,d0
        bsr     screen_show
.done:  clr.b   fr_prev_on
        clr.w   fr_acc_flags
        bra     frame_resync
        ; --- E8: ekran zakonczenia (6 obraz konca, 7 po bieli, 8 napisy): przy pierwszym wejsciu end_gfx.bin do scroll_clean (screen_end_init),
        ;     liczniki zdarzen druku / przewiniecia = biezace wartosci rdzenia; po ekranie zakonczenia paleta bez zmian (biel / czern), inaczej czarna ---
.endscr:
        tst.w   scr_end_ready
        bne.s   .eg
        lea     asset_ptr,a0
        movea.l ASSET_END_GFX*4(a0),a0
        bsr     screen_end_init
.eg:    move.b  rs_end_txt_seq(a2),fr_end_txt
        move.b  rs_end_scroll_seq(a2),fr_end_scr
        cmp.b   #RSCR_END,d3
        bhs.s   .shw                    ; poprzedni ekran tez zakonczenia: paleta zostaje
        lea     black_pal,a0
        bsr     display_set_palette
        bra.s   .shw
.same:  cmp.b   #RSCR_TALLY,d2
        blo.s   .rts
        btst    #RSF_ON_BIT,rs_flags+1(a2)
        beq.s   .black
        tst.b   fr_prev_on
        beq.s   .pal
        btst    #RSFB_PAL,fr_acc_flags+1
        beq.s   .dig
.pal:   lea     rs_palette(a2),a0
        bsr     screen_palette
        move.b  #1,fr_prev_on
        bra.s   .dig
.black: lea     black_pal,a0
        bsr     display_set_palette
        clr.b   fr_prev_on
.dig:   clr.w   fr_acc_flags
        cmp.b   #RSCR_END,d2
        bhs.s   end_events              ; E8: nakladki wyniku, druk i przewijanie napisow (zdarzenia rdzenia)
.rts:   rts

; ----------------------------------------------------------------------
; end_events - zdarzenia ekranow zakonczenia, raz na ramke (zdarzenia rdzenia sa rzadsze niz 8 tickow, wiec ramka z 2 tickami zlapie najwyzej jedno):
;   rs_end_stage -> screen_end_stage (nakladki), zmiana rs_end_txt_seq -> druk znaku rs_end_txt_ch w komorce (rs_end_txt_x, rs_end_txt_y),
;   zmiana rs_end_scroll_seq -> jeden krok przewiniecia okna napisow (screen_end_scroll).
;   Wejscie : a2 = core_state   Niszczy: d0-d3/a0-a1
; ----------------------------------------------------------------------
end_events:
        move.b  rs_end_stage(a2),d0
        bsr     screen_end_stage
        move.b  rs_end_txt_seq(a2),d0
        cmp.b   fr_end_txt,d0
        beq.s   .nc
        move.b  d0,fr_end_txt
        moveq   #0,d0
        move.b  rs_end_txt_x(a2),d0
        moveq   #0,d1
        move.b  rs_end_txt_y(a2),d1
        move.b  rs_end_txt_ch(a2),d2
        bsr     screen_end_char
.nc:    move.b  rs_end_scroll_seq(a2),d0
        cmp.b   fr_end_scr,d0
        beq.s   .rts
        move.b  d0,fr_end_scr
        bsr     screen_end_scroll
.rts:   rts

; scr_asset_tab - zasob obrazu ekranu wg rs_screen 2..8 (long: numer zasobu * 4): wynik aktu, game over, wynik etapu specjalnego, kontynuacja, obraz konca (x2), napisy
scr_asset_tab:
        dc.l    ASSET_SCR_SCORE*4, ASSET_SCR_OVER*4, ASSET_SCR_SSTALLY*4, ASSET_SCR_CONT*4
        dc.l    ASSET_SCR_END*4, ASSET_SCR_ENDB*4, ASSET_SCR_CRED*4     ; E8: 6 obraz konca, 7 po bieli, 8 napisy

        ; =================================================================
        ; DEBUG: statystyki, dziennik szeregowy, zrzuty
        ; =================================================================
        ifd     DEBUG

; stats_clear - zeruje akumulatory dbg_stats
stats_clear:
        lea     dbg_stats,a0
        moveq   #(dbg_stats_end-dbg_stats)/2-1,d0
.z:     clr.w   (a0)+
        dbf     d0,.z
        move.l  disp_late,st_late0
        move.w  fr_slow,st_slow0
        rts

; st_tick_done - po petli tickow: czas fazy tickow (linie od obudzenia)
st_tick_done:
        tst.b   fr_resync_req
        bne.s   .rts                    ; ramka z wypisywaniem dziennika: poza statystykami
        movem.l d0-d1/a0,-(sp)
        bsr     now_lines
        sub.l   st_t0,d0
        cmp.l   st_tick_max,d0
        bls.s   .n
        move.l  d0,st_tick_max
.n:     movem.l (sp)+,d0-d1/a0
.rts:   rts

; st_frame_done - po drain (przed disp_ready): maksima faz ramki i histogram linii konca
st_frame_done:
        tst.b   fr_logged
        beq.s   .go
        clr.b   fr_logged               ; ramka z wypisywaniem dziennika (UART blokuje ~400 linii): poza statystykami
        rts
.go:    movem.l d0-d2/a0,-(sp)
        ifd     PERF_STAGES
        bsr     pf_commit
        endc
        bsr     now_lines
        move.l  d0,d2
        sub.l   st_trs,d2               ; d2 = sam render (bez tickow), linie
        cmp.l   st_rnd_max,d2
        bls.s   .rn
        move.l  d2,st_rnd_max
.rn:    sub.l   st_t0,d0                ; linie konca od obudzenia (ticki + render)
        add.l   d0,tt_endsum            ; suma dlugosci ramek (srednia = endsum / frames)
        cmp.l   tt_endmax,d0
        bls.s   .tm
        move.l  d0,tt_endmax
.tm:    cmp.l   #2*313,d0
        bls.s   .tg
        addq.w  #1,tt_big               ; ramki dluzsze niz dwie ramki PAL (przebudowa okna)
        moveq   #0,d1
        move.w  tt_lastd,d1
        add.l   d1,tt_lbig              ; lost z tej ramki (dlugi obieg ticku nalezal do jej poprzednika) ...
        move.b  #2,tt_bigf              ; ... i z dwoch nastepnych (ticki, ktore zebraly sie w czasie przebudowy)
.tg:
        ifd     PERF_TRACE
        ; slad ramek (spike #15): na kazda ramke {tick.w, koniec.w, render.w, mm.b, ss.b} do tablicy tr_buf; zrzut przed "OK GAME"
        move.l  tr_ptr,d1
        bne.s   .tp
        move.l  #tr_buf,d1
.tp:    cmp.l   #tr_end,d1
        bhs.s   .tq
        movea.l d1,a0
        move.w  fr_ticks+2,(a0)+
        move.w  d0,(a0)+
        move.w  d2,(a0)+
        move.b  tt_m,(a0)+              ; liczba tickow objetych polem "koniec" (od ostatniego st_t0)
        move.b  tt_seg,(a0)+            ; numer odcinka rozgrywki (rosnie przy level_enter, ekranie, zamrozeniu)
        move.l  a0,tr_ptr
        bra.s   .tx
.tq:    addq.l  #1,tr_skip              ; bufor pelny: rekord pominiety, liczba w wierszu "TRN" (narzedzia odrzucaja niepelny slad)
.tx:
        endc
        cmp.l   st_end_max,d0
        bls.s   .e
        move.l  d0,st_end_max
.e:     move.l  d0,d1
        divu    #40,d1
        cmp.w   #7,d1
        bls.s   .h
        moveq   #7,d1
.h:     add.w   d1,d1
        lea     st_hist,a0
        addq.w  #1,0(a0,d1.w)
        move.l  st_tcpu,d1
        sub.l   st_t0,d1
        cmp.l   st_cpu_max,d1
        bls.s   .c
        move.l  d1,st_cpu_max
.c:     move.l  bq_stat_count,d1
        cmp.l   st_blk_max,d1
        bls.s   .b
        move.l  d1,st_blk_max
.b:     move.l  bq_stat_slots,d1
        cmp.l   st_slots_max,d1
        bls.s   .s
        move.l  d1,st_slots_max
.s:     add.l   d1,st_slots_sum
        addq.l  #1,st_frames
        move.w  bob_stat_drawn,d1
        cmp.w   st_bob_max,d1
        bls.s   .o
        move.w  d1,st_bob_max
.o:     move.w  pt_stat_rings,d1
        cmp.w   st_ring_max,d1
        bls.s   .r
        move.w  d1,st_ring_max
.r:     move.w  pr_stat_cells,d1
        cmp.w   st_prio_max,d1
        bls.s   .p
        move.w  d1,st_prio_max
.p:     movem.l (sp)+,d0-d2/a0
        rts

        ifd     PERF_TRACE
; tr_dump - (PERF_TRACE) wypisuje slad ramek: wiersze "TR tttt eeee rrrr mm ss" (hex: tick, koniec od obudzenia w liniach, sam render
;   w liniach, liczba tickow objetych polem "koniec", numer odcinka). Format z osobnymi polami mm i ss odrozniamy od starego
;   (spike #15: "TR tttt eeee rrrr wwww"), ktorego perf_h1sim.py nie przyjmuje. Na koncu wiersz "TRN n=<zapisane> skip=<pominiete>
;   max=<TR_MAX>": skip > 0 = bufor przepelniony, slad obejmuje tylko pierwsze TR_MAX ramek (perf_h1sim.py / perf_trcmp.py koncza sie
;   wtedy bledem; issue #26). Niszczy: d0-d1/a0-a1. Tablica TR_MAX*8 = 32 KiB w bss (hunk bss DEBUG ok. 76 KiB z 96 KiB, z PERF_SAMPLE
;   ok. 82 KiB); przebieg wymaga P8B_SET=bogomem_size=4 (1 MiB Slow).
TR_MAX          equ 4096
tr_dump:
        movem.l d2/a2,-(sp)
        lea     tr_buf,a2
.l:     cmpa.l  tr_ptr,a2
        bhs.s   .x
        lea     t_tr(pc),a0
        bsr     dbg_puts
        moveq   #3-1,d2
.w:     move.w  (a2)+,d0
        bsr     dbg_hex16
        moveq   #' ',d0
        bsr     dbg_putc
        dbf     d2,.w
        moveq   #0,d0
        move.b  (a2)+,d0
        bsr     dbg_hex8
        moveq   #' ',d0
        bsr     dbg_putc
        moveq   #0,d0
        move.b  (a2)+,d0
        bsr     dbg_hex8
        bsr     dbg_nl
        bra.s   .l
.x:     lea     t_trn(pc),a0            ; "TRN n=" liczba zapisanych rekordow: (tr_ptr - tr_buf) / 8, tr_ptr = 0 bez zadnej ramki
        moveq   #0,d0
        move.l  tr_ptr,d1
        beq.s   .n0
        sub.l   #tr_buf,d1
        lsr.l   #3,d1
        move.l  d1,d0
.n0:    bsr     kv
        lea     t_trs(pc),a0
        move.l  tr_skip,d0
        bsr     kv
        lea     t_trm(pc),a0
        move.l  #TR_MAX,d0
        bsr     kv
        bsr     dbg_nl
        movem.l (sp)+,d2/a2
        rts
t_tr:   dc.b    'TR ',0
t_trn:  dc.b    'TRN n=',0
t_trs:  dc.b    ' skip=',0
t_trm:  dc.b    ' max=',0
        even
        section bss,bss
tr_skip:        ds.l    1               ; ramki pominiete po zapelnieniu tr_buf
tr_ptr:         ds.l    1
tr_buf:         ds.b    TR_MAX*8
tr_end:
        section code,code
        endc

; ======================================================================
; Liczniki calego przebiegu (DEBUG, issue #18, wczesniej PERF_TOT ze spike'u #15): NIE sa zerowane przez stats_clear ani level_enter.
;   tt_segment - poczatek nowego odcinka rozgrywki (level_enter, ekran, zamrozenie): ticki bez ramki z zalozenia nie sa strata.
;     Niszczy: nic.
;   tt_frame   - (render_frame, na poczatku) ramka rozgrywki: lost += ticki od poprzedniego render_frame - 1 (ticki wyprzedzajace
;     i drugie ticki obiegu tez; tick wyprzedzajacy wraca do .top bez renderu, wiec liczy sie odstep miedzy ramkami, nie "drugi tick").
;     W oknie STAT (st_lost, zerowane przez stats_clear) nie liczy ramki z dziennikiem ani ramki po niej (UART blokuje ok. 400 linii).
;     Niszczy: nic.
;   tt_dump    - wiersz "TOT ticks= frames= late= lost= rep= endmax= big= endsum= slow=" przed "OK GAME":
;     late   = disp_late (VBlanki w trakcie renderu, takze w przebudowie level_enter), od startu programu;
;     lost   = ticki rozgrywki bez wlasnej ramki, w obrebie odcinka;
;     lbig   = czesc lost z ramek przebudowy okna (> 626 linii) i dwoch ramek po niej (np. po `# POKE`);
;     rep    = VBlanki bez nowego obrazu po pierwszej opublikowanej ramce odcinka (obraz stoi); bez VBlankow samego dziennika;
;     endmax = najdluzsza ramka (linie od obudzenia), big = liczba ramek ponad 626 linii (przebudowa okna), endsum = suma dlugosci ramek.
;   Niszczy: d0/a0.
; ======================================================================
tt_segment:
        clr.w   tt_pend
        clr.b   tt_arm
        clr.b   tt_play
        addq.b  #1,tt_seg
        rts
; tt_snap - migawka licznikow {ticki.l, lost.l, lbig.l, ramki.l, poziom.w, 0.w} do tablicy tt_acts (do TT_NACT wpisow, potem nic).
;   Wiersze "ACT n lv= t= lost= lbig= fr=" w tt_dump: roznice miedzy kolejnymi wierszami = straty kolejnych odcinkow (aktow) bez
;   wypisywania czegokolwiek w trakcie przebiegu (dziennik znieksztalcalby pomiar). Wejscie: a2 = core_state. Niszczy: nic.
TT_NACT         equ 96
tt_snap:
        movem.l d0/a0,-(sp)
        move.w  tt_nact,d0
        cmp.w   #TT_NACT,d0
        bhs.s   .x
        addq.w  #1,tt_nact
        mulu.w  #20,d0
        lea     tt_acts,a0
        adda.w  d0,a0
        move.l  fr_ticks,(a0)+
        move.l  tt_lost,(a0)+
        move.l  tt_lbig,(a0)+
        move.l  tt_frames,(a0)+
        moveq   #0,d0
        move.b  g_level(a2),d0
        move.l  d0,(a0)+                ; poziom (long, wyrownanie wpisu do 20 B)
.x:     movem.l (sp)+,d0/a0
        rts
tt_frame:
        movem.l d0-d1,-(sp)
        addq.l  #1,tt_frames            ; ramki rozgrywki
        moveq   #0,d1
        move.b  fr_logged,d1            ; ta ramka z dziennikiem?
        or.b    st_lgpost,d1            ; albo pierwsza po takiej?
        move.b  fr_logged,st_lgpost
        move.w  tt_pend,d0
        clr.w   tt_pend
        subq.w  #1,d0
        bgt.s   .pos
        moveq   #0,d0
.pos:   move.w  d0,tt_lastd             ; lost tej ramki (dla st_frame_done: ramka przebudowy)
        tst.b   tt_bigf
        beq.s   .nb
        subq.b  #1,tt_bigf
        add.l   d0,tt_lbig              ; jedna z dwoch ramek po ramce przebudowy
.nb:    tst.w   d0
        beq.s   .x
        add.l   d0,tt_lost              ; ticki bez wlasnej ramki (od poprzedniej ramki tego odcinka)
        tst.b   d1
        bne.s   .x
        add.l   d0,st_lost              ; okno STAT
.x:     movem.l (sp)+,d0-d1
        rts
tt_dump:
        bsr     tt_snap                 ; migawka koncowa (zamyka ostatni odcinek)
        movem.l d2/a2,-(sp)
        lea     tt_acts,a2
        moveq   #0,d2
.ac:    cmp.w   tt_nact,d2
        bhs.s   .acx
        lea     k_act(pc),a0
        moveq   #0,d0
        move.w  d2,d0
        bsr     kv
        lea     k_alv(pc),a0
        move.l  16(a2),d0
        bsr     kv
        lea     k_ati(pc),a0
        move.l  (a2)+,d0
        bsr     kv
        lea     k_tlo(pc),a0
        move.l  (a2)+,d0
        bsr     kv
        lea     k_tlb(pc),a0
        move.l  (a2)+,d0
        bsr     kv
        lea     k_tfr(pc),a0
        move.l  (a2)+,d0
        bsr     kv
        addq.l  #4,a2
        bsr     dbg_nl
        addq.w  #1,d2
        bra.s   .ac
.acx:   movem.l (sp)+,d2/a2
        lea     k_tot(pc),a0
        move.l  fr_ticks,d0
        bsr     kv
        lea     k_tfr(pc),a0
        move.l  tt_frames,d0
        bsr     kv
        lea     k_late(pc),a0
        move.l  disp_late,d0
        bsr     kv
        lea     k_tlo(pc),a0
        move.l  tt_lost,d0
        bsr     kv
        lea     k_tlb(pc),a0
        move.l  tt_lbig,d0
        bsr     kv
        lea     k_trp(pc),a0
        move.l  tt_rep,d0
        bsr     kv
        lea     k_tem(pc),a0
        move.l  tt_endmax,d0
        bsr     kv
        lea     k_tbg(pc),a0
        moveq   #0,d0
        move.w  tt_big,d0
        bsr     kv
        lea     k_tes(pc),a0
        move.l  tt_endsum,d0
        bsr     kv
        lea     k_tsl(pc),a0
        moveq   #0,d0
        move.w  fr_slow,d0
        bsr     kv
        bra     dbg_nl
k_tot:  dc.b    'TOT ticks=',0
k_act:  dc.b    'ACT n=',0
k_alv:  dc.b    ' lv=',0
k_ati:  dc.b    ' t=',0
k_tfr:  dc.b    ' frames=',0
k_tlo:  dc.b    ' lost=',0
k_trp:  dc.b    ' rep=',0
k_tlb:  dc.b    ' lbig=',0
k_tem:  dc.b    ' endmax=',0
k_tbg:  dc.b    ' big=',0
k_tsl:  dc.b    ' slow=',0
k_tes:  dc.b    ' endsum=',0
        even
        section bss,bss
tt_frames:      ds.l    1
tt_lost:        ds.l    1
tt_endmax:      ds.l    1
tt_endsum:      ds.l    1
tt_pend:        ds.w    1
tt_big:         ds.w    1
tt_lastd:       ds.w    1
tt_lbig:        ds.l    1
tt_nact:        ds.w    1
tt_acts:        ds.b    TT_NACT*20
tt_bigf:        ds.b    1
tt_m:           ds.b    1
tt_seg:         ds.b    1
st_lgpost:      ds.b    1
        even
        section code,code

; log_check - po ticku: co TICK_LOG tickow wiersz T=, STAT; po TICK_END "OK GAME". d0 zachowane. Po wypisaniu zadanie frame_resync
log_check:
        ifd     PERF_BLITCAL
        cmp.l   #PERF_BLITCAL,fr_ticks
        bne.s   .nobc
        bsr     blitcal                 ; kalibracja przepustowosci blittera (spike #15), jednorazowo po ticku PERF_BLITCAL
.nobc:
        endc
        ifd     WHDLOAD
        ifd     WHD_QUIT_TICK
        ; test W3 (issue #35): po WHD_QUIT_TICK tickach gra "dostaje" klawisz wyjscia (bajt jak z klawiatury: kod = whd_keyexit,
        ; bit 7 = 0 czyli nacisniecie) przez ta sama sciezke co prawdziwy klawisz: input_kbd_byte -> porownanie z whd_keyexit
        ; -> whd_quit (resload_Abort TDREASON_OK). Nie wraca; d0-d1/a0-a1 niszczone (przy keyexit = 0 wraca, ale test jest wtedy bez sensu)
        cmp.l   #WHD_QUIT_TICK,fr_ticks
        bne.s   .nowq
        moveq   #0,d0
        move.b  whd_keyexit,d0
        bsr     input_kbd_byte
.nowq:
        endc
        endc
        ifd     PERF_SAMPLE
        bsr     ps_window               ; profil probkowany: okno tickow PS_FROM..PS_TO
        endc
        tst.b   fr_log_off
        bne.s   .rts
        ; licznik bez znaku 1..65535 (TICK_LOG, kontrola zakresu przy definicji): wiersz, gdy spadnie do zera. Test zera (bne),
        ; nie znaku: dawne bgt przy TICK_LOG >= 32768 widzialo wartosc ujemna i wypisywalo dziennik co tick (issue #26)
        subq.w  #1,fr_log_cnt
        bne.s   .rts
        move.w  #TICK_LOG,fr_log_cnt
        movem.l d0-d1/a0-a1,-(sp)
        clr.b   tt_arm                  ; dziennik blokuje petle ok. 400 linii: jego VBlanki poza licznikiem rep
        clr.b   tt_play
        bsr     log_state
        bsr     log_stat
        cmp.l   #TICK_END,fr_ticks
        blo.s   .more
        ifd     PERF_SAMPLE
        bsr     ps_dump                 ; zrzut profilu przed "OK GAME" (runner konczy przebieg na tym tekscie)
        endc
        ifd     PERF_TRACE
        bsr     tr_dump
        endc
        bsr     tt_dump
        lea     t_ok(pc),a0
        bsr     dbg_puts
        move.b  #1,fr_log_off
.more:  move.b  #1,fr_resync_req
        move.b  #1,fr_logged
        movem.l (sp)+,d0-d1/a0-a1
.rts:   rts

        ifd     PERF_SAMPLE
; ps_window - (PERF_SAMPLE, spike #15) wlacza profil probkowany po ticku PS_FROM i wylacza po PS_TO (domyslnie caly przebieg).
;   Wiersz dziennika jest probkowany razem z gra (kubelki dbg_*); przy analizie odejmowany (tools/test/perf_sample.py).
;   Niszczy: nic (d0 i flagi zachowane przez wolajacego log_check - d0 odkladany tutaj)
        ifnd    PS_FROM
PS_FROM         equ 1
        endc
        ifnd    PS_TO
PS_TO           equ $7fffffff
        endc
ps_window:
        movem.l d0/a0,-(sp)
        move.l  fr_ticks,d0
        cmp.l   #PS_FROM,d0
        blo.s   .off
        cmp.l   #PS_TO,d0
        bhs.s   .off
        bsr     ps_start
        bra.s   .out
.off:   bsr     ps_stop
.out:   movem.l (sp)+,d0/a0
        rts
        endc

        ifd     PERF_BLITCAL
; ======================================================================
; blitcal - (PERF_BLITCAL=<tick>, tylko DEBUG, spike #15) kalibracja przepustowosci blittera przy wlaczonym obrazie gry.
;   Dla kazdego wpisu tablicy bc_tab {w.w slowa, h.w wiersze, n.w blitow, linia.w startu, tryb.w} wykonuje n kopii A -> D
;   (zrodlo = cel = poczatek bufora czystego: kopia na siebie, obraz bez zmian) i mierzy czas serii w CCK (VPOSR/VHPOSR).
;   tryb 0: procesor czeka w WAITBLIT (jak serie w grze); tryb 1: to samo z BLTPRI; tryb 2: procesor miedzy blitami liczy
;   petle w pamieci ogolnej (ok. 2 tys. cykli nominalnych: 100 x (move.w (a0),d0 + dbf)) - mierzy spowolnienie CPU przez blitter;
;   tryb 3: sama petla CPU n razy bez blitow (odniesienie dla trybu 2).
;   Wiersz: "BCAL w h n linia tryb cck" (dziesietnie). Wejscie: a6 = CUSTOM. Niszczy: nic (rejestry zachowane).
;   Wywolanie z log_check zatrzymuje gre na kilkanascie ramek (jak dziennik): po nim frame_resync przez fr_resync_req.
; ======================================================================
        xref    blitq_exclusive, blitq_exclusive_end, scroll_clean
blitcal:
        movem.l d0-d7/a0-a4,-(sp)
        bsr     blitq_exclusive
        lea     bc_tab(pc),a3
.ent:   move.w  (a3)+,d4                ; w
        beq     .done
        move.w  (a3)+,d5                ; h
        move.w  (a3)+,d6                ; n
        move.w  (a3)+,d7                ; linia startu
        move.w  (a3)+,d3                ; tryb
        move.l  #BLT_COPY_CON0<<16,BLTCON0(a6)
        moveq   #-1,d0
        move.l  d0,BLTAFWM(a6)
        move.w  #SCR_PLANE_STEP,d0
        sub.w   d4,d0
        sub.w   d4,d0
        move.w  d0,BLTAMOD(a6)
        move.w  d0,BLTDMOD(a6)
        move.w  d5,d2
        lsl.w   #6,d2
        or.w    d4,d2                   ; BLTSIZE
        lea     scroll_clean,a4
        movea.l (a4),a4                 ; SB_BASE = 0
        cmp.w   #1,d3
        bne.s   .wl
        move.w  #DMAF_SETCLR|DMAF_BLITHOG,DMACON(a6)
.wl:    move.l  VPOSR(a6),d0            ; czekaj na linie startu (odpytywanie rastra, nie petla opozniajaca)
        lsr.l   #8,d0
        and.w   #$1ff,d0
        cmp.w   d7,d0
        bne.s   .wl
        bsr     bc_beam
        move.l  d0,-(sp)
        move.w  d6,d1
        subq.w  #1,d1
.bl:    cmp.w   #3,d3
        beq.s   .cpu
        WAITBLIT
        move.l  a4,BLTAPTH(a6)
        move.l  a4,BLTDPTH(a6)
        move.w  d2,BLTSIZE(a6)
        cmp.w   #2,d3
        bne.s   .nx
.cpu:   lea     bc_tab(pc),a0           ; praca CPU w pamieci ogolnej (odczyty slow)
        moveq   #100-1,d0
.cl:    move.w  (a0),d7
        dbf     d0,.cl
.nx:    dbf     d1,.bl
        WAITBLIT
        bsr     bc_beam
        sub.l   (sp)+,d0
        bpl.s   .pos
        add.l   #313*227,d0
.pos:   move.w  #DMAF_BLITHOG,DMACON(a6)
        move.l  d0,-(sp)
        lea     t_bcal(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  d4,d0
        bsr     dbg_dec32
        bsr.s   .sp
        move.w  d5,d0
        bsr     dbg_dec32
        bsr.s   .sp
        move.w  d6,d0
        bsr     dbg_dec32
        bsr.s   .sp
        move.w  -4(a3),d0
        bsr     dbg_dec32
        bsr.s   .sp
        move.w  d3,d0
        bsr     dbg_dec32
        bsr.s   .sp
        move.l  (sp)+,d0
        bsr     dbg_dec32
        bsr     dbg_nl
        bra     .ent
.sp:    move.l  d0,-(sp)
        moveq   #' ',d0
        bsr     dbg_putc
        move.l  (sp)+,d0
        andi.l  #$ffff,d0
        rts
.done:  bsr     blitq_exclusive_end
        movem.l (sp)+,d0-d7/a0-a4
        rts
; bc_beam - d0.l = V*227 + H (CCK od poczatku ramki). Niszczy: d1
bc_beam:
        move.l  VPOSR(a6),d0
        and.l   #$1ffff,d0
        moveq   #0,d1
        move.b  d0,d1
        lsr.l   #8,d0
        mulu.w  #227,d0
        add.l   d1,d0
        rts
t_bcal: dc.b    'BCAL ',0
        even
; w, h, n, linia startu, tryb (koniec: w = 0). Linie 50-235 = obraz (5 planow), 245-312 i 0-43 = poza obrazem.
bc_tab: dc.w    1,80,48,50,0
        dc.w    2,40,48,50,0
        dc.w    2,80,24,50,0
        dc.w    1,160,24,50,0
        dc.w    4,80,12,50,0
        dc.w    1,20,192,50,0
        dc.w    1,16,96,50,0
        dc.w    17,80,3,50,0
        dc.w    1,80,48,50,1
        dc.w    2,80,24,50,1
        dc.w    1,80,48,250,0
        dc.w    2,80,24,250,0
        dc.w    1,20,192,250,0
        dc.w    1,80,48,250,1
        dc.w    1,80,40,50,2
        dc.w    4,80,24,50,2
        dc.w    1,80,40,50,3
        dc.w    1,80,40,250,2
        dc.w    1,80,40,250,3
        dc.w    0
        endc


; log_state - wiersz T= (porownywany z unicornem przez tools/test/p8b_golden.py)
log_state:
        move.l  a2,-(sp)
        lea     t_t(pc),a0
        bsr     dbg_puts
        move.l  fr_ticks,d0
        bsr     dbg_hex16
        lea     t_st(pc),a0
        bsr     dbg_puts
        move.w  fr_status,d0
        bsr     dbg_hex8
        lea     t_scr(pc),a0
        bsr     dbg_puts
        move.b  rs_screen(a2),d0
        bsr     dbg_hex8
        lea     t_cam(pc),a0
        bsr     dbg_puts
        move.w  rs_cam_x(a2),d0
        bsr     dbg_hex16
        moveq   #',',d0
        bsr     dbg_putc
        move.w  rs_cam_y(a2),d0
        bsr     dbg_hex16
        lea     t_son(pc),a0
        bsr     dbg_puts
        move.w  sonic_x(a2),d0
        bsr     dbg_hex16
        moveq   #',',d0
        bsr     dbg_putc
        move.w  sonic_y(a2),d0
        bsr     dbg_hex16
        lea     t_gtc(pc),a0
        bsr     dbg_puts
        move.w  g_global_tick_counter(a2),d0
        bsr     dbg_hex16
        lea     t_rng(pc),a0
        bsr     dbg_puts
        move.w  g_random_seed(a2),d0
        bsr     dbg_hex16
        lea     t_rg(pc),a0
        bsr     dbg_puts
        move.b  g_rings_BCD(a2),d0
        bsr     dbg_hex8
        lea     t_lv(pc),a0
        bsr     dbg_puts
        move.b  g_lives(a2),d0
        bsr     dbg_hex8
        lea     t_obj(pc),a0
        bsr     dbg_puts
        lea     object_list(a2),a0
        move.l  #32*OB_SIZE,d0
        bsr     disk_sum_rol
        bsr     dbg_hex32
        bsr     dbg_nl
        move.l  (sp)+,a2
        rts

; log_stat - wiersz STAT (maksima od ostatniego wypisania; nie porownywany); zeruje akumulatory
log_stat:
        move.l  a2,-(sp)
        lea     t_stat(pc),a0
        bsr     dbg_puts
        move.l  fr_ticks,d0
        bsr     dbg_dec32
        lea     k_late(pc),a0
        move.l  disp_late,d0
        sub.l   st_late0,d0
        bsr     kv
        lea     k_slost(pc),a0
        move.l  st_lost,d0              ; ticki bez wlasnej ramki w oknie (bez ramki z dziennikiem i ramki po niej)
        bsr     kv
        lea     k_slow(pc),a0
        moveq   #0,d0
        move.w  fr_slow,d0
        bsr     kv
        lea     k_tick(pc),a0
        move.l  st_tick_max,d0
        bsr     kv
        lea     k_cpu(pc),a0
        move.l  st_cpu_max,d0
        bsr     kv
        lea     k_end(pc),a0
        move.l  st_end_max,d0
        bsr     kv
        lea     k_rnd(pc),a0
        move.l  st_rnd_max,d0
        bsr     kv
        lea     k_blk(pc),a0
        move.l  st_blk_max,d0
        bsr     kv
        lea     k_slots(pc),a0
        move.l  st_slots_max,d0
        bsr     kv
        lea     k_bobs(pc),a0
        moveq   #0,d0
        move.w  st_bob_max,d0
        bsr     kv
        lea     k_rings(pc),a0
        moveq   #0,d0
        move.w  st_ring_max,d0
        bsr     kv
        lea     k_prio(pc),a0
        moveq   #0,d0
        move.w  st_prio_max,d0
        bsr     kv
        lea     k_unm(pc),a0
        moveq   #0,d0
        move.w  glue_unmapped,d0
        bsr     kv
        lea     k_punm(pc),a0
        moveq   #0,d0
        move.w  glue_patch_unmapped,d0
        bsr     kv
        lea     k_drop(pc),a0
        move.l  bob_dropped_l,d0
        bsr     kv
        lea     k_ae(pc),a0
        moveq   #0,d0
        move.b  fr_ae_lost,d0
        bsr     kv
        lea     k_odl(pc),a0
        moveq   #0,d0
        move.b  obj_dl_over(a2),d0
        bsr     kv
        lea     k_pto(pc),a0
        moveq   #0,d0
        move.w  pt_overflow,d0
        bsr     kv
        lea     k_rlo(pc),a0
        moveq   #0,d0
        move.w  bob_rl_over,d0
        bsr     kv
        lea     k_skip(pc),a0
        moveq   #0,d0
        move.w  scr_skipped,d0
        bsr     kv
        lea     k_ovh(pc),a0
        move.l  st_ovh_max,d0
        bsr     kv
        lea     k_mus(pc),a0                    ; stan odtwarzacza: numer muzyki SMS, pauza (bit 0 flag), efekt
        lea     aud_vars,a1
        moveq   #0,d0
        move.b  AV_CUR(a1),d0
        bsr     kv
        lea     k_pa(pc),a0
        moveq   #0,d0
        move.b  AV_FLAGS(a1),d0
        bsr     kv
        lea     k_sfx(pc),a0
        moveq   #0,d0
        move.b  AV_SFXCUR(a1),d0
        bsr     kv
        lea     k_avg(pc),a0
        move.l  st_slots_sum,d0
        move.l  st_frames,d1
        beq.s   .z
        divu    d1,d0                   ; (suma < 65536 * ramek zwykle; przy przepelnieniu wynik nieokreslony - tylko info)
        andi.l  #$FFFF,d0
.z:     bsr     kv
        lea     k_trs(pc),a0                    ; trainer: ile razy oddano zycie (INFINITE LIVES)
        moveq   #0,d0
        move.w  trainer_saves,d0
        bsr     kv
        lea     k_arc(pc),a0                    ; K3: ramki z lukiem jako sprite / powroty do BOB-ow (nakladanie, priorytet, polozenie, dane)
        moveq   #0,d0
        move.w  arc_st_spr,d0
        bsr     kv
        lea     k_arcv(pc),a0
        moveq   #0,d0
        move.w  arc_st_ov,d0
        bsr     kv
        lea     k_arcp(pc),a0
        moveq   #0,d0
        move.w  arc_st_pr,d0
        bsr     kv
        lea     k_arcg(pc),a0
        moveq   #0,d0
        move.w  arc_st_pos,d0
        bsr     kv
        lea     k_arcb(pc),a0
        moveq   #0,d0
        move.w  arc_st_bad,d0
        bsr     kv
        lea     k_arcn(pc),a0                   ; brak klatek par / bieg luku nie znaleziony na liscie BOB-ow
        moveq   #0,d0
        move.w  arc_st_nfr,d0
        bsr     kv
        lea     k_arcf(pc),a0
        moveq   #0,d0
        move.w  arc_st_nfd,d0
        bsr     kv
        ifd     PRIO_CACHE_CHECK
        lea     k_pcb(pc),a0                    ; rozbieznosci pamieci podrecznej masek priorytetu (ma byc 0)
        moveq   #0,d0
        move.w  pr_cache_bad,d0
        bsr     kv
        lea     k_pch(pc),a0
        moveq   #0,d0
        move.w  pr_cache_hit,d0
        bsr     kv
        lea     k_pcm(pc),a0
        moveq   #0,d0
        move.w  pr_cache_miss,d0
        bsr     kv
        lea     k_pcs(pc),a0
        moveq   #0,d0
        move.w  pr_cache_slow,d0
        bsr     kv
        endc
        lea     k_hist(pc),a0
        bsr     dbg_puts
        lea     st_hist,a2
        moveq   #8-1,d1
.h:     moveq   #0,d0
        move.w  (a2)+,d0
        bsr     dbg_dec32
        moveq   #'.',d0
        bsr     dbg_putc
        dbf     d1,.h
        bsr     dbg_nl
        ifd     PERF_STAGES
        bsr     pf_log
        endc
        move.l  (sp)+,a2
        bsr     stats_clear
        rts

        ifd     PERF_STAGES
; ======================================================================
; PERF_STAGES (tylko DEBUG, poprawka pomiarowa planu wydajnosci): czas etapow ramki w cyklach koloru (CCK, 227 na linie)
;   i sloty blittera na etap. Etapy: 0 core_tick (+wejscie), 1 tick_consume, 2 sterowanie + paleta, 3 scroll_render_frame,
;   4 patch_frame, 5 bob_restore, 6 glue_build_bobs, 7 bob_draw_list, 8 prio_flush, 9 hud_prepare, 10 blitq_drain.
;   Wiersz PERF f=<ramki> k=<ticki> v=<suma ISR VERTB, CCK> potem na etap suma_CCK/max_CCK/suma_slotow. Narzut: ok. 350 cykli na znacznik.
; ======================================================================
PF_N            equ 17                  ; 11-16 = podetapy (czas CCK / liczba zdarzen): 11 WAITBLIT bob_emit, 12 prio_note, 13 sonic_load (chybienia),
                                        ; 14 WAITBLIT bob_restore, 15 WAITBLIT prio_flush, 16 blitq_exclusive(_end) w bob_draw_list
PF_FRAME        equ 313*227
; pf_beam - d0.l = V*227 + H (pozycja wiazki w CCK, 0..71050). Niszczy: d1
pf_beam:
        move.l  VPOSR(a6),d0
        and.l   #$1ffff,d0
        moveq   #0,d1
        move.b  d0,d1                   ; H (jednostka = CCK, 0..226)
        lsr.l   #8,d0                   ; V
        mulu.w  #227,d0
        add.l   d1,d0
        rts
; pf_fix - d0.l = roznica dwoch odczytow pf_beam -> czas w CCK. Ujemna: zawiniecie ramki (+313 linii), ale roznica w (-227, 0)
;   to usterka odczytu na granicy linii (licznik V rosnie kilka CCK po zawinieciu H: odczyt "cofa sie" o linie) -> +227.
pf_fix: tst.l   d0
        bpl.s   .ok
        cmp.l   #-227,d0
        bgt.s   .ln
        add.l   #PF_FRAME,d0
        rts
.ln:    add.l   #227,d0
.ok:    rts
; pf_sub_begin - poczatek podetapu (nie zagniezdzac). Niszczy: nic (flagi tak)
pf_sub_begin:
        movem.l d0-d1,-(sp)
        bsr     pf_beam
        move.l  d0,pf_sub_t0
        movem.l (sp)+,d0-d1
        rts
; pf_sub_end - koniec podetapu; numer etapu .w na stosie (zdejmowany tutaj). Niszczy: nic (flagi tak)
pf_sub_end:
        movem.l d0-d1/a0,-(sp)          ; stos: d0 d1 a0 (12) ret (4) idx.w
        bsr     pf_beam
        sub.l   pf_sub_t0,d0
        bsr     pf_fix
        move.w  16(sp),d1
        lsl.w   #3,d1
        lea     pf_cur,a0
        adda.w  d1,a0
        add.l   d0,(a0)+
        addq.l  #1,(a0)                 ; liczba zdarzen (w polu slotow)
        movem.l (sp)+,d0-d1/a0
        move.l  (sp),2(sp)              ; zdejmij argument .w: adres powrotu o 2 B wyzej
        addq.l  #2,sp
        rts
; pf_begin - poczatek obiegu (po frame_wait): zeruje biezaca ramke. Niszczy: d0-d1/a0
pf_begin:
        lea     pf_cur,a0
        moveq   #PF_N*2-1,d0
.z:     clr.l   (a0)+
        dbf     d0,.z
        clr.w   pf_cur_ticks
        bsr     pf_beam
        move.l  d0,pf_prev
        move.l  bq_stat_slots,pf_prev_sl
        rts
; pf_mark - d0.w = etap: dolicza czas od poprzedniego znacznika i przyrost slotow. Niszczy: d0-d1/a0
pf_mark:
        move.l  d2,-(sp)
        move.w  d0,d2
        lsl.w   #3,d2
        lea     pf_cur,a0
        adda.w  d2,a0
        bsr     pf_beam
        move.l  d0,d1
        sub.l   pf_prev,d1
        exg     d0,d1
        bsr     pf_fix
        exg     d0,d1
        move.l  d0,pf_prev
        add.l   d1,(a0)+
        move.l  bq_stat_slots,d0
        move.l  d0,d1
        sub.l   pf_prev_sl,d1
        bpl.s   .q
        move.l  d0,d1                   ; licznik wyzerowany (blitq_stats_reset): przyrost = wartosc
.q:     move.l  d0,pf_prev_sl
        add.l   d1,(a0)
        move.l  (sp)+,d2
        rts
; pf_commit - ramka poza dziennikiem: biezaca -> sumy i maksima. Niszczy: d0-d2/a0 (zachowane przez wolajacego)
pf_commit:
        movem.l a1/d3,-(sp)
        lea     pf_cur,a0
        lea     pf_sum,a1
        moveq   #PF_N-1,d2
.l:     move.l  (a0)+,d0
        add.l   d0,(a1)+                ; suma CCK
        cmp.l   (a1),d0
        bls.s   .m
        move.l  d0,(a1)                 ; max CCK
.m:     addq.l  #4,a1
        move.l  (a0)+,d0
        add.l   d0,(a1)+                ; suma slotow
        dbf     d2,.l
        addq.w  #1,pf_frames
        move.w  pf_cur_ticks,d0
        add.w   d0,pf_ticks
        ; najgorsza ramka okna: suma etapow 0-10; zapamietaj jej rozbicie (CCK na etap) i liczbe tickow
        lea     pf_cur,a0
        moveq   #0,d0
        moveq   #11-1,d2
.w:     add.l   (a0),d0
        addq.l  #8,a0
        dbf     d2,.w
        cmp.l   pf_worst_t,d0
        bls.s   .nw
        move.l  d0,pf_worst_t
        move.w  pf_cur_ticks,pf_worst_k
        lea     pf_cur,a0
        lea     pf_worst,a1
        moveq   #PF_N-1,d2
.c:     move.l  (a0),(a1)+
        addq.l  #8,a0
        dbf     d2,.c
.nw:    movem.l (sp)+,a1/d3
        rts
; pf_log - wiersz PERF i zerowanie. Niszczy: d0-d2/a0-a1
pf_log: movem.l d3/a2,-(sp)
        lea     t_perf(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  pf_frames,d0
        bsr     dbg_dec32
        lea     t_pfk(pc),a0
        moveq   #0,d0
        move.w  pf_ticks,d0
        bsr     kv
        lea     t_pfv(pc),a0
        move.l  pf_isr,d0
        bsr     kv
        lea     pf_sum,a2
        moveq   #PF_N-1,d3
.l:     moveq   #' ',d0
        bsr     dbg_putc
        move.l  (a2)+,d0
        bsr     dbg_dec32
        moveq   #'/',d0
        bsr     dbg_putc
        move.l  (a2)+,d0
        bsr     dbg_dec32
        moveq   #'/',d0
        bsr     dbg_putc
        move.l  (a2)+,d0
        bsr     dbg_dec32
        dbf     d3,.l
        bsr     dbg_nl
        lea     t_perfw(pc),a0          ; PERFW k=<ticki> t=<suma CCK> potem CCK etapow najgorszej ramki okna
        bsr     dbg_puts
        moveq   #0,d0
        move.w  pf_worst_k,d0
        bsr     dbg_dec32
        lea     t_pfv(pc),a0
        move.l  pf_worst_t,d0
        bsr     kv
        lea     pf_worst,a2
        moveq   #PF_N-1,d3
.wl:    moveq   #' ',d0
        bsr     dbg_putc
        move.l  (a2)+,d0
        bsr     dbg_dec32
        dbf     d3,.wl
        bsr     dbg_nl
        clr.l   pf_worst_t
        lea     pf_sum,a0
        moveq   #PF_N*3-1,d0
.z:     clr.l   (a0)+
        dbf     d0,.z
        clr.w   pf_frames
        clr.w   pf_ticks
        clr.l   pf_isr
        movem.l (sp)+,d3/a2
        rts
t_perf: dc.b    'PERF f=',0
t_perfw: dc.b   'PERFW k=',0
t_pfk:  dc.b    ' k=',0
t_pfv:  dc.b    ' v=',0
        even
        endc

; log_ae0 - (DEBUG) wypisuje pierwsze zdarzenie audio z kolejki po core_init_level (oczekiwane: MUSIC $00 = c=01 a=00)
;   Wejscie: a2 = core_state.   Niszczy: d0-d1/a0-a1
log_ae0:
        lea     t_ae0(pc),a0
        bsr     dbg_puts
        move.b  ae_q(a2),d0
        bsr     dbg_hex8
        lea     t_ae0a(pc),a0
        bsr     dbg_puts
        move.b  ae_q+1(a2),d0
        bsr     dbg_hex8
        bra     dbg_nl

; kv - a0 = " nazwa=", d0.l = wartosc dziesietnie
kv:     bsr     dbg_puts
        bra     dbg_dec32

        endc

        ; =================================================================
        ; Zrzuty (SHOT_LIST): po ticku z listy renderuje, trzyma obraz HOLD_VBL VBlankow bez tickow (protokol z tests/p3_scroll)
        ; =================================================================
        ifd     SHOT_LIST
; shot_screen - punkt zrzutu przy rs_screen != 0: cyfry (screen_digits, jak na poczatku obiegu) i zwykly shot_check. Niszczy: d0-d1/a0-a1
shot_screen:
        tst.b   fr_shot
        beq.s   .rts
        cmp.b   #RSCR_TALLY,rs_screen(a2)
        blo.s   .nd
        lea     rs_main(a2),a0
        move.b  rs_n_main(a2),d0
        bsr     screen_digits
.nd:    bra     shot_check
.rts:   rts

shot_check:
        tst.b   fr_shot
        beq.s   .rts
        clr.b   fr_shot
        bsr     frame_wait_pub          ; ramka opublikowana (ready = 0)
        moveq   #2,d0
        bsr     frame_wait_n            ; HUD flush i widocznosc pelnej ramki
        lea     t_shot(pc),a0
        bsr     dbg_puts
        move.l  fr_ticks,d0
        bsr     dbg_hex16
        lea     t_cam(pc),a0
        bsr     dbg_puts
        move.w  rs_cam_x(a2),d0
        bsr     dbg_hex16
        moveq   #',',d0
        bsr     dbg_putc
        move.w  rs_cam_y(a2),d0
        bsr     dbg_hex16
        bsr     dbg_nl
        lea     t_arcs(pc),a0                   ; K3: czy luk w tej ramce jest sprite'em (licznik narastajacy arc_st_spr)
        bsr     dbg_puts
        moveq   #0,d0
        move.w  arc_st_spr,d0
        bsr     dbg_dec32
        bsr     dbg_nl
        addq.l  #2,fr_shot_ptr
        move.w  #HOLD_VBL,d0
        bsr     frame_wait_n
        bsr     frame_resync
.rts:   rts
        endc

; ----------------------------------------------------------------------
; Dane stale
; ----------------------------------------------------------------------
        ifd     DEBUG
m_badlay: dc.b 'FAIL layout.bin size=',0
t_t:    dc.b    'T=',0
t_st:   dc.b    ' ST=',0
t_scr:  dc.b    ' SCR=',0
t_cam:  dc.b    ' CAM=',0
t_son:  dc.b    ' SON=',0
t_gtc:  dc.b    ' GTC=',0
t_rng:  dc.b    ' RNG=',0
t_rg:   dc.b    ' RG=',0
t_lv:   dc.b    ' LV=',0
t_obj:  dc.b    ' OBJ=',0
t_stat: dc.b    'STAT t=',0
k_late: dc.b    ' late=',0
k_slost: dc.b   ' lost=',0
k_slow: dc.b    ' slow=',0
k_tick: dc.b    ' tick=',0
k_cpu:  dc.b    ' cpu=',0
k_end:  dc.b    ' end=',0
k_rnd:  dc.b    ' rnd=',0
t_ae0:  dc.b    'AE0 c=',0
t_ae0a: dc.b    ' a=',0
k_blk:  dc.b    ' blk=',0
k_slots: dc.b   ' slots=',0
k_bobs: dc.b    ' bobs=',0
k_rings: dc.b   ' rings=',0
k_prio: dc.b    ' prio=',0
k_unm:  dc.b    ' unm=',0
k_punm: dc.b    ' punm=',0
k_drop: dc.b    ' drop=',0
k_ae:   dc.b    ' ae=',0
k_odl:  dc.b    ' odl=',0
k_pto:  dc.b    ' pto=',0
k_rlo:  dc.b    ' rlo=',0
k_skip: dc.b    ' skip=',0
k_ovh:  dc.b    ' ovh=',0
k_mus:  dc.b    ' mus=',0
k_pa:   dc.b    ' pa=',0
k_sfx:  dc.b    ' sfx=',0
k_avg:  dc.b    ' avg=',0
k_trs:  dc.b    ' trs=',0
k_hist: dc.b    ' h=',0
k_arc:  dc.b    ' arc=',0
k_arcv: dc.b    ' arcv=',0
k_arcp: dc.b    ' arcp=',0
k_arcg: dc.b    ' arcg=',0
k_arcb: dc.b    ' arcb=',0
k_arcn: dc.b    ' arcn=',0
k_arcf: dc.b    ' arcf=',0
        ifd     PRIO_CACHE_CHECK
k_pcb:  dc.b    ' pcb=',0
k_pch:  dc.b    ' pch=',0
k_pcm:  dc.b    ' pcm=',0
k_pcs:  dc.b    ' pcs=',0
        endc
t_ok:   dc.b    'OK GAME',10,0
        endc
        ifd     SHOT_LIST
t_shot: dc.b    'SHOT ',0
t_arcs: dc.b    'ARCS=',0
        endc
        even

        section data,data
        even
fr_icon_id:     dc.b    0
fr_art_set:     dc.b    0
fr_prev_screen: dc.b    0
fr_prev_on:     dc.b    0
fr_end_txt:     dc.b    0               ; E8: ostatnio obsluzony licznik druku znaku napisow (rs_end_txt_seq)
fr_end_scr:     dc.b    0               ; E8: ostatnio obsluzony licznik przewiniec (rs_end_scroll_seq)
fr_lvl:         dc.b    0
fr_title:       dc.b    0               ; 1: status ST_TITLE z core_tick (tick_consume)
fr_next:        dc.b    0               ; 1: status ST_NEXTLEVEL z core_tick (tick_consume)
fr_nobob:       dc.b    0
fr_resync_req:  dc.b    0
fr_shot:        dc.b    0
fr_log_off:     dc.b    0
fr_ae_lost:     dc.b    0
fr_logged:      dc.b    0
        even
fr_hold:        dc.w    0
fr_skip_tick:   dc.w    0
fr_acc_flags:   dc.w    0
fr_status:      dc.w    0
fr_slow:        dc.w    0
fr_stress:      dc.w    7
        ifd     DEBUG
fr_log_cnt:     dc.w    TICK_LOG
        else
fr_log_cnt:     dc.w    1
        endc
fr_ticks:       dc.l    0
        ifd     DEMO_JOY
dj_cnt:         dc.w    0               ; ticki dema od ostatniego game_enter (zeruje titleflow.s)
dj_done:        dc.b    0
        even
        endc
fr_seen:        dc.l    0
fr_vbl_base:    dc.l    0
fr_sc_ptr:      dc.l    0
fr_pk_ptr:      dc.l    0
fr_sc_left:     dc.w    0
fr_sc_in:       dc.w    0
fr_in_wr:       dc.w    0
fr_in_rd:       dc.w    0
fr_in_n:        dc.w    0
fr_in_last:     dc.w    FR_IN_IDLE
fr_in_edge:     dc.w    0
fr_fifo:        dcb.w   FIFO_N,FR_IN_IDLE
        ifd     SHOT_LIST
fr_shot_ptr:    dc.l    p8b_shots
        include "p8b_shots.i"
        endc
black_pal:      ds.w    32
        ifd     DEBUG
        ifd     INPUT_SCRIPT
p8b_script:     incbin  "p8b_script.bin"
        endc
        ifd     INPUT_POKE
        ifd     A500_512
p8b_poke:       incbin  "p8b_poke512.bin"
        else
p8b_poke:       incbin  "p8b_poke.bin"
        endc
        endc
        endc

        section bss,bss
        even
audio_bank:     ds.b    AB_SIZE
        ifd     DEBUG
dbg_stats:
st_tick_max:    ds.l    1
st_cpu_max:     ds.l    1
st_end_max:     ds.l    1
st_blk_max:     ds.l    1
st_slots_max:   ds.l    1
st_slots_sum:   ds.l    1
st_frames:      ds.l    1
st_rnd_max:     ds.l    1
st_ovh_max:     ds.l    1
st_hist:        ds.w    8
st_lost:        ds.l    1               ; lost okna STAT (zerowany przez stats_clear)
st_bob_max:     ds.w    1
st_ring_max:    ds.w    1
st_prio_max:    ds.w    1
dbg_stats_end:
st_late0:       ds.l    1
st_slow0:       ds.w    1
st_t0:          ds.l    1
st_t0s:         ds.l    1
st_trs:         ds.l    1
st_tcpu:        ds.l    1
st_tovh:        ds.l    1
        ifd     PERF_STAGES
pf_prev:        ds.l    1
pf_prev_sl:     ds.l    1
pf_sub_t0:      ds.l    1
pf_worst_t:     ds.l    1
pf_worst:       ds.l    PF_N
pf_worst_k:     ds.w    1
pf_isr:         ds.l    1
pf_cur:         ds.l    PF_N*2          ; biezaca ramka: CCK, sloty na etap
pf_sum:         ds.l    PF_N*3          ; okno: suma CCK, max CCK, suma slotow na etap
pf_frames:      ds.w    1
pf_ticks:       ds.w    1
pf_cur_ticks:   ds.w    1
        endc
        endc
