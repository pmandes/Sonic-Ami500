; main.s - program gry SonicAmi500 (WP-P8a, przejety przez WP-P8b1): start -> ekran ladowania -> zasoby -> rdzen -> petla ramki
;
; Przebieg (po przejeciu systemu przez startup.s; tryb nadzorcy, przerwania wlaczone, a6 = CUSTOM):
;   0. hacktro_run (src/platform/hacktro.s): hacktro z trainerem (INFINITE LIVES, poziom startu); pomijane w buildach testowych i z NO_HACKTRO
;   1. loadscr_init: ekran ladowania (napisy + pasek prazkow, obraz ZX0 z programu; bez zasobow z dyskietki)
;   2. disk_init (silnik z bootblocka, a po hacktro ponowny rozruch 25 VBL; katalog z BI_BUF, bez kalibracji), assets_load_list(asset_list) z postepem na pasku; czasy w logu (DEBUG)
;   3. disk_motor_off
;   3b. assets_seal (B): znak wody pul po zestawie rezydentnym; od tej pory act_load wymienia tylko pule aktu (POOL_ACT, POOL_CHIPGFX)
;   4. core_bind (4 wskazniki: rom_a4 (pool_rom + $8000), tabele, poziom (0: poziom wiaze act_bind przez core_bind_level), bufor ukladu)
;   5. frame_init (renderer bez danych aktu, HUD, audio, wejscie, hak VERTB); game_enter (src/platform/titleflow.s: reset gry, tytul, mapa
;      swiata, act_load w tle mapy, act_bind, core_init_level; z -DNO_TITLE_START (testy poziomu INPUT_SCRIPT/DEMO) zamiast tego
;      act_load poziomu z trainera, act_bind, core_reset_game + core_init_level wprost; tryb gry demo = 0, a z -DDEMO=1 demo = 1:
;      wejscie z dema ROM; demo zawsze poziom 0);
;      frame_run (petla ramki, src/platform/frame.s; nie wraca; po game over i koncu dema znow game_enter, po ST_NEXTLEVEL level_next)
;
; Log szeregowy (DEBUG): patrz frame.s ("T=..." porownywany z unicornem przez tools/test/p8b_golden.py); tu tylko naglowek,
; czasy ladowania i skrot obrazu rdzenia ("CORE sum=..." - tozsamosc rdzenia do porownan A/B).

        include "platform.i"
        include "macros.i"
        include "pools.i"
        include "gen/state.i"
        include "gen/coredata.i"
        include "gen/assetids.i"
        include "gen/coreid.i"

        xref    vbl_count
        xref    dbg_putc, dbg_puts, dbg_hex16, dbg_hex32, dbg_dec32, dbg_nl
        xref    asset_size
        xref    disk_init, disk_motor_off, disk_sum_rol, assets_load_list, assets_seal, asset_ptr, asset_total_lines, asset_err_id
        xref    rom_a4
        xref    act_load, act_bind, act_fatal
        xref    loadscr_init, loadscr_progress, now_lines, udiv32
        xref    hacktro_run, trainer_apply, trainer_get_level, trainer_inf, trainer_level, trainer_saves
        ifd     A500_512
        xref    low_hacktro_begin, low_hacktro_end
        ifd     NO_TITLE_START
        xref    screen_show, fr_prev_screen
        include "core/flow.i"
        endc
        endc
        xref    core_bind, core_reset_game, core_init_level
        xref    frame_init, frame_run, game_enter
        xdef    app_main, core_state, core_layout

        section code,code

; ----------------------------------------------------------------------
; app_main - wejscie z startup.s; nie wraca
; ----------------------------------------------------------------------
app_main:
        lea     CUSTOM,a6
        ifd     A500_512
        jsr     low_hacktro_begin
        endc
        jsr     hacktro_run             ; hacktro z trainerem (src/platform/hacktro.s) PRZED ekranem ladowania; wraca po wyborze startu
        ifd     A500_512
        jsr     low_hacktro_end
        endc
        jsr     loadscr_init
        lea     t_hdr(pc),a0
        jsr     dbg_puts
        ifd     WHDLOAD
        ifd     WHD_LOG_MEM
        ; test W3 (issue #35): adres kodu gry w pamieci ogolnej (hunk CODE trafia do ExpMem WHDLoad) - dowod ExpMem >= $01000000
        lea     t_wexp(pc),a0
        jsr     dbg_puts
        lea     app_main(pc),a0
        move.l  a0,d0
        jsr     dbg_hex32
        lea     t_wtod(pc),a0           ; TOD CIA-A (VSYNC, 50 Hz) w chwili startu gry: czas od startu WHDLoad (serprint tod=) = ladowanie programu
        jsr     dbg_puts
        lea     CIAA,a0
        moveq   #0,d0
        move.b  CIATODHI(a0),d0
        lsl.l   #8,d0
        move.b  CIATODMID(a0),d0
        lsl.l   #8,d0
        move.b  CIATODLOW(a0),d0
        jsr     dbg_hex32
        jsr     dbg_nl
        endc
        endc
        ifd     DEBUG
        lea     t_trn(pc),a0            ; stan trainera po hacktro (albo preset buildu testowego)
        jsr     dbg_puts
        moveq   #0,d0
        move.b  trainer_inf,d0
        jsr     dbg_dec32
        lea     t_trl(pc),a0
        jsr     dbg_puts
        moveq   #0,d0
        move.b  trainer_level,d0
        jsr     dbg_dec32
        jsr     dbg_nl
        endc
        jsr     now_lines
        move.l  d0,t_boot

        ; --- dysk i zasoby ---
        jsr     disk_init
        tst.l   d0
        bne     fatal_disk
        lea     asset_list,a0
        move.w  #ASSET_LIST_COUNT,d0
        lea     loadscr_progress,a1
        jsr     assets_load_list
        tst.l   d0
        bne     fatal_asset
        jsr     assets_seal             ; znak wody pul (act_load liczy od niego POOL_ACT, POOL_CHIPX i POOL_CHIPGFX)
        jsr     disk_motor_off
        lea     t_loaded(pc),a0
        jsr     dbg_puts
        ifd     A500_512
        ; Lista ma ciagle ID; odejmij zakresy wczytywane na zadanie.
        moveq   #ASSET_LIST_COUNT-(ASSET_MAP2-ASSET_SCR_TITLE+1)-(ASSET_END_GFX-ASSET_SCR_ROBO+1),d0
        else
        moveq   #ASSET_LIST_COUNT,d0
        endc
        jsr     dbg_dec32
        lea     t_files(pc),a0
        jsr     dbg_puts
        move.l  asset_total_lines,d0
        bsr     lines_to_ms
        jsr     dbg_dec32
        lea     t_ms(pc),a0
        jsr     dbg_puts
        jsr     dbg_nl

        ; --- rdzen ---
        lea     asset_ptr,a2
        lea     bind_tab,a0
        move.l  #rom_a4,(a0)+           ; +0 a4 = baza okna ROM-u (pool_rom + $8000; core_rom.bin lezy w POOL_ROM pod a4+CORE_ROM_BASE)
        move.l  ASSET_CORE_TABS*4(a2),(a0)+     ; +4 tabele
        clr.l   (a0)+                   ; +8 poziom: wiaze act_bind (core_bind_level z ACT_O_LEVEL aktu)
        move.l  #core_layout+LV_ABOVE_SIZE,(a0) ; +12 uklad (1 KiB wierszy ROM tuz przed nim)
        lea     bind_tab,a0
        lea     core_state,a1
        jsr     core_bind
        ifd     DEBUG
        lea     t_core(pc),a0           ; skrot obrazu rdzenia (tozsamosc kodu do porownan Amiga = unicorn)
        jsr     dbg_puts
        movea.l ASSET_CORE_ROM*4(a2),a0
        move.l  asset_size+ASSET_CORE_ROM*4,d0
        jsr     disk_sum_rol
        jsr     dbg_hex32
        lea     t_cid(pc),a0
        jsr     dbg_puts
        move.l  #CORE_BUILD_ID,d0       ; identyfikator buildu rdzenia (build/core, include/gen/coreid.i)
        jsr     dbg_hex32
        jsr     dbg_nl
        endc
        ; --- renderer, HUD, audio, wejscie (bez danych aktu) ---
        jsr     frame_init
        tst.l   d0
        bne     fatal_frame
        ifd     NO_TITLE_START
        ifd     A500_512
        moveq   #RSCR_BLACK,d0
        jsr     screen_show             ; lista bez planow przed wykorzystaniem pamieci ekranu ladowania
        move.b  #RSCR_BLACK,fr_prev_screen ; level_enter przywroci HUD i listy obrazu
        endc
        ; --- testy poziomu (INPUT_SCRIPT / DEMO): start wprost od poziomu, bez tytulu i mapy ---
        jsr     trainer_get_level       ; d0.w = g_level wybrany w trainerze (0 = GHZ1 akt 1)
        move.w  d0,d2
        jsr     act_load                ; blokujaco (bez mapy), d0.l = 0 / kod bledu
        tst.l   d0
        beq.s   .actok
        jmp     act_fatal               ; (jmp: daleki skok miedzy hunkami)
.actok: jsr     act_bind
        moveq   #0,d0                   ; ziarno RNG
        jsr     core_reset_game
        lea     core_state,a2
        jsr     trainer_apply           ; licznik etapow specjalnych z wyboru trainera
        moveq   #0,d0
        move.w  d2,d0                   ; numer poziomu SMS
        ifd     DEMO
        moveq   #1,d1                   ; tryb demo (wejscie z dema ROM; demo zawsze poziom 0)
        moveq   #0,d0
        else
        moveq   #0,d1                   ; tryb gry
        endc
        jsr     core_init_level
        else
        ; --- reset_game_state, ekran tytulowy, mapa swiata (#6), wygaszanie, ladowanie aktu w tle mapy: src/platform/titleflow.s ---
        ; (stan 3 zycia / poziom 0 / ziarno RNG po T + M + 225 IRQ; tryb gry albo demo wg tytulu)
        jsr     game_enter
        endc
        jmp     frame_run               ; nie wraca (jmp: daleki skok w hunku kodu)

; ----------------------------------------------------------------------
; lines_to_ms - d0 = linie (64 us) -> d0 = ms (linie*8/125)   Niszczy: d0-d1
; ----------------------------------------------------------------------
lines_to_ms:
        lsl.l   #3,d0
        moveq   #125,d1
        jmp     udiv32

; ----------------------------------------------------------------------
; Bledy fatalne: czerwony ekran, log, petla. d0 = kod (disk_init dodatni, assets ujemny)
; ----------------------------------------------------------------------
fatal_disk:
        move.l  d0,d2
        lea     t_fdisk(pc),a0
        bra.s   fatal
fatal_asset:
        move.l  d0,d2
        neg.l   d2
        lea     t_fasset(pc),a0
        bra.s   fatal_a
fatal_frame:
        move.l  d0,d2
        lea     t_fframe(pc),a0
fatal:
fatal_a:
        jsr     dbg_puts
        moveq   #0,d0
        move.w  asset_err_id,d0
        jsr     dbg_dec32
        lea     t_code(pc),a0
        jsr     dbg_puts
        move.l  d2,d0
        jsr     dbg_dec32
        jsr     dbg_nl
        ifd     WHDLOAD
        xref    whd_fail_data
        jmp     whd_fail_data           ; WHDLoad: powrot do systemu (resload_Abort FAILMSG) zamiast czerwonej petli
        endc
        lea     CUSTOM,a6               ; a6 przed pierwszym uzyciem (poprawka z review P8a)
        jsr     disk_motor_off
        move.w  #INTF_ALL,INTENA(a6)    ; bez przerwan
        move.w  #DMAF_COPPER|DMAF_RASTER|DMAF_SPRITE,DMACON(a6) ; bez Coppera, bitplanow i sprite'ow (wskazniki sprite'ow bez Coppera biegna po buforze ekranu ladowania): jednolity czerwony ekran
.f:     move.w  #COL_RED,COLOR00(a6)
        bra.s   .f

t_hdr:    dc.b 'SonicAmi500 game start',10,0
        ifd     WHDLOAD
        ifd     WHD_LOG_MEM
t_wexp:   dc.b 'WHD CODE=',0
t_wtod:   dc.b ' TOD=',0
        endc
        endc
t_loaded: dc.b 'loaded ',0
t_files:  dc.b ' files, ms=',0
t_ms:     dc.b ' (assets)',0
t_fdisk:  dc.b 'FAIL BOOT GAME disk id=',0
t_fasset: dc.b 'FAIL BOOT GAME asset id=',0
t_fframe: dc.b 'FAIL BOOT GAME audio err=',0
t_core:   dc.b 'CORE sum=',0
t_cid:    dc.b ' id=',0
t_code:   dc.b ' code=',0
t_trn:    dc.b 'TRAINER inf=',0
t_trl:    dc.b ' level=',0
        even

        include "gen/assetlist.i"

        section data,data
        even
t_boot:   dc.l 0

        section bss,bss
        even
bind_tab:    ds.l    4                  ; tablica dla core_bind
core_state:  ds.b    STATE_SIZE         ; blok stanu rdzenia (wyzerowany przez AllocMem MEMF_CLEAR w bootblocku)
        even
core_layout: ds.b    LV_ABOVE_SIZE+LAYOUT_SIZE ; 1 KiB wierszy ROM nad ukladem + uklad poziomu
