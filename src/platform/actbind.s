; =====================================================================
; actbind.s - wiazanie renderera, audio i rdzenia z AKTEM wczytanym przez act_load (E0-D, docs/pelna-gra.md par. 1.1-1.3, 1.8)
;
; Po kazdym act_load (B, src/platform/assets.s) platforma wola act_bind: wskazniki do plikow aktu (act_ptr) przechodza do modulow
; renderera, ktore dawniej dostawaly stale z gen/assets.i (LAYOUT_W/H, NBLOCKS, PATCHTAB_N, N_THROWN, ICON_BASE, LUT_*):
; wszystko pochodzi teraz z naglowka ACT_* (include/act.i), wiec ten sam program rysuje kazdy akt.
;
; Publiczne:
;   act_bind    wiaze akt z act_ptr: cells_init, bob_init, prio_init, patch_init, glue_bind, muzyka aktu (AB_MUSIC), core_bind_level
;   act_fatal   blad krytyczny ladowania aktu (czerwony ekran, komunikat na port szeregowy): d0 = kod bledu act_load; nie wraca
; =====================================================================

        include "platform.i"
        include "macros.i"
        include "render.i"
        include "act.i"
        include "audio_hw.i"
        include "gen/assetids.i"
        include "gen/coredata.i"

        xref    act_ptr, asset_ptr, asset_err_id, core_layout
        xref    blitq_drain, cells_init, bob_init, prio_init, patch_init, glue_bind, core_bind_level
        xref    audio_bank, arcspr_bind
        xref    disk_motor_off, dbg_puts, dbg_dec32, dbg_nl
        xdef    act_bind, act_fatal

MUS_RES_LO      equ 6               ; muzyka rezydentna: numery SMS $06-$0A (tytul, mapa, niezwyciezonosc, koniec aktu, game over)
MUS_RES_HI      equ $0A

        section code,code

; ----------------------------------------------------------------------
; act_bind - wiazanie z aktem (act_ptr: AF_DATA, AF_CELLS, AF_BOBS, AF_MUS0, AF_MUS1)
;   Wejscie : a6 = CUSTOM; act_ptr wypelniony przez act_load; renderer w stanie po frame_init (silnik blittera bezczynny)
;   Wyjscie : -   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a5 zachowane)
;   Algorytm: kolejnosc jak dawniej w frame_init (cells, bob, prio, patch), potem glue (LUT-y aktu), muzyka (lista ACT_MUS: numer muzyki
;   SMS -> wskaznik pliku AF_MUS0/AF_MUS1 w AB_MUSIC; reszta wpisow AB_MUSIC pozostaje, bo wspolna muzyka $06-$0A jest rezydentna) i rdzen
;   (core_bind_level: dane poziomu z ACT_O_LEVEL). Uklad rdzenia (core_layout + LV_ABOVE_SIZE) jest ZYWYM ukladem: wypelnia go
;   core_init_level, wiec tu zapamietywane sa tylko wskazniki wierszy.
;   Blad: zly ACT_MAGIC -> act_fatal (kod -1).
;   Oryginal: load_level 00:1CED (ladowanie grafiki i danych poziomu) - tu dane maja jeden naglowek zamiast stalych buildu.
;   Koszt   : jednorazowo na akt: cells_init ok. 20 tys. cykli (4 * liczba blokow + wiersze), prio_init ok. 60 cykli na komorke tla,
;             patch_init/bob_init ok. 100 cykli, glue_bind ok. 1,5 tys.
; ----------------------------------------------------------------------
act_bind:
        movem.l d2-d7/a2-a5,-(sp)
        lea     act_ptr,a5
        movea.l (a5),a4                 ; a4 = act_XX.bin (naglowek ACT_*)
        movea.l 4(a5),a3                ; a3 = cel_XX.bin (komorki + lata + maski priorytetu)
        movea.l 8(a5),a2                ; a2 = bob_XX.bin (dane klatek BOB)
        cmpi.w  #ACT_MAGIC_VAL,ACT_MAGIC(a4)
        beq.s   .magic
        moveq   #-1,d0
        bra     act_fatal
.magic: bsr     blitq_drain             ; blitter bezczynny (kolejka pusta) przed zmiana wskaznikow zasobow
        ; --- komorki tla: uklad = zywy uklad rdzenia (K3), blk2cell z aktu ---
        movea.l a3,a0
        adda.l  ACT_C_CELLS(a4),a0      ; cells.bin
        lea     core_layout+LV_ABOVE_SIZE,a1
        movea.l a4,a2
        adda.l  ACT_O_BLK2CELL(a4),a2   ; blk2cell.bin
        move.w  ACT_LAYOUT_W(a4),d0
        move.w  ACT_LAYOUT_H(a4),d1
        move.w  ACT_NBLOCKS(a4),d2
        bsr     cells_init
        ; --- BOB-y: tablica klatek aktu, dane w Chip (bob_XX.bin), klatki Sonika z rezydentnego sonic.bin ---
        movea.l a4,a0
        adda.l  ACT_O_FRAMES(a4),a0
        movea.l 8(a5),a1
        lea     asset_ptr,a2
        movea.l ASSET_SONIC*4(a2),a2
        bsr     bob_init
        ; --- priorytet kafli ---
        movea.l a4,a0
        adda.l  ACT_O_CELLPRIO(a4),a0
        movea.l a3,a1
        adda.l  ACT_C_PRIOMASK(a4),a1
        movea.l a4,a2
        adda.l  ACT_O_PRIOCOLS(a4),a2
        movea.l a3,a3
        adda.l  ACT_C_CELLS(a4),a3      ; magazyn komorek (jak w cells_init)
        move.w  ACT_LAYOUT_W(a4),d0
        move.w  ACT_NCELLS(a4),d1
        FCALL   prio_init
        ; --- lata: pierscienie i kwiaty ---
        lea     act_ptr,a5
        movea.l 4(a5),a0
        adda.l  ACT_C_PATCHES(a4),a0    ; patches.bin
        movea.l a4,a1
        adda.l  ACT_O_PATCHTAB(a4),a1   ; patchtab.bin
        lea     core_layout+LV_ABOVE_SIZE,a2
        movea.l a4,a3
        adda.l  ACT_O_RINGBITS(a4),a3   ; ringbits.bin
        move.w  ACT_PATCHTAB_N(a4),d0
        move.w  ACT_LAYOUT_W(a4),d1
        move.w  ACT_LAYOUT_H(a4),d2
        bsr     patch_init
        ; --- glue: LUT-y zestawow kafli, ikona, thrown, sonic_lut ---
        movea.l a4,a0
        bsr     glue_bind
        ; --- muzyka aktu ---
        move.w  ACT_LEVEL(a4),d0        ; K3 (E9-W): luk zapperow SKY3 jako sprite sprzetowy (arcspr.s) tylko dla poziomu $11
        bsr     arcspr_bind
        bsr     act_bind_music
        ; --- rdzen: dane poziomu ---
        movea.l a4,a0
        adda.l  ACT_O_LEVEL(a4),a0
        jsr     core_bind_level         ; jsr: odleglosc do core.s przekroczyla +-32 KiB po dodaniu arcspr.s (E9-W K3)
        movem.l (sp)+,d2-d7/a2-a5
        rts

; ----------------------------------------------------------------------
; act_bind_music - wpisuje muzyke aktu do AB_MUSIC wg listy ACT_MUS (pary {numer muzyki SMS.w ($FFFF = koniec), rola.w})
;   Wejscie : a4 = act_XX.bin, act_ptr   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Rola 0 = AF_MUS0 (act_ptr+12), rola 1 = AF_MUS1 (act_ptr+16); wskaznik 0 (brak pliku) wpisuje 0 = zdarzenie MUSIC zatrzyma
;   muzyke (AV_ERRS). Najpierw zerowane sa wszystkie wpisy nierezydentne ($00-$05 i od $0B): po act_load wskazniki poprzedniego
;   aktu pokazywalyby nadpisana pamiec. Przed act_load platforma zatrzymala audio (AEV_STOP).
; ----------------------------------------------------------------------
act_bind_music:
        move.l  d2,-(sp)
        lea     audio_bank+AB_MUSIC,a0
        moveq   #0,d0
.clr:   cmp.w   #MUS_RES_LO,d0
        blo.s   .cz
        cmp.w   #MUS_RES_HI,d0
        bls.s   .cn                     ; $06-$0A: muzyka rezydentna (frame_init) zostaje
.cz:    clr.l   (a0)
.cn:    addq.l  #4,a0
        addq.w  #1,d0
        cmp.w   #AB_NMUSIC_MAX,d0
        blo.s   .clr
        lea     ACT_MUS(a4),a0
        moveq   #ACT_MUS_N-1,d2         ; licznik par
.m:     move.w  (a0)+,d0                ; numer muzyki SMS ($FFFF = koniec listy)
        cmp.w   #$FFFF,d0
        beq.s   .end
        move.w  (a0)+,d1                ; rola: 0 = AF_MUS0, 1 = AF_MUS1
        cmp.w   #AEV_MAXMUSIC,d0
        bhs.s   .nx                     ; (konwerter nie powinien tego dopuscic)
        lsl.w   #2,d0                   ; * 4 (wskazniki .l)
        lsl.w   #2,d1
        lea     act_ptr+12,a1           ; act_ptr[3], act_ptr[4]: pliki muzyki aktu
        move.l  0(a1,d1.w),d1           ; wskaznik pliku (0 = brak -> AV_ERRS po zdarzeniu MUSIC)
        lea     audio_bank+AB_MUSIC,a1
        move.l  d1,0(a1,d0.w)
.nx:    dbf     d2,.m
.end:   move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; act_fatal - blad krytyczny ladowania/wiazania aktu: czerwony ekran, komunikat (id pliku + kod) na port szeregowy, petla bez konca
;   Wejscie : d0.l = kod bledu (ujemny)   Nie wraca   Niszczy: wszystko
; ----------------------------------------------------------------------
act_fatal:
        move.l  d0,d2
        lea     t_fact(pc),a0
        jsr     dbg_puts
        moveq   #0,d0
        move.w  asset_err_id,d0
        jsr     dbg_dec32
        lea     t_code(pc),a0
        jsr     dbg_puts
        move.l  d2,d0
        neg.l   d0
        jsr     dbg_dec32
        jsr     dbg_nl
        ifd     WHDLOAD
        xref    whd_fail_data
        jmp     whd_fail_data           ; WHDLoad: powrot do systemu (resload_Abort FAILMSG) zamiast czerwonej petli
        endc
        lea     CUSTOM,a6
        jsr     disk_motor_off
        move.w  #INTF_ALL,INTENA(a6)    ; bez przerwan
        move.w  #DMAF_COPPER|DMAF_RASTER|DMAF_SPRITE,DMACON(a6)
.f:     move.w  #COL_RED,COLOR00(a6)
        bra.s   .f

t_fact: dc.b    'FAIL ACT LOAD id=',0
t_code: dc.b    ' code=',0
        even

