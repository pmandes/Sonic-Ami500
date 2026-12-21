; =====================================================================
; core.s - publiczne API rdzenia logiki gry SonicAmi500 (docs/plan-rdzen.md 4.1)
;
; Rdzen to czyste 68000: nie czyta rejestrow sprzetu, nie czeka na ramke, nie alokuje pamieci.
; Caly stan lezy w jednym bloku adresowanym przez a5 (offsety w include/gen/state.i), dane ROM-u SMS
; widoczne jako obraz pod adresem SMS przez a4 (a4 = baza obrazu - poczatek okna).
;
; WEKTOR WEJSC (dc.l) jest PIERWSZA rzecza w binarce testowej (harness czyta go spod adresu ladowania,
; tools/test/emu68k.py). W grze te same symbole sa zwyklymi xdef.
;
; Konwencja na granicy API (AGENTS.md 6): d0-d1/a0-a1 argumenty i rejestry robocze, wynik w d0,
; d2-d7/a2-a6 zachowywane (CORE_ENTER/CORE_LEAVE), a7 parzysty. Wewnatrz rdzenia obowiazuje konwencja
; przekladu Z80->68k opisana w src/core/macros.i i docs/plan-rdzen.md 3.1 (procedury wewnetrzne niszcza
; d0-d7/a0-a1/a3, chyba ze naglowek mowi inaczej; a2 = IX, a4/a5 stale).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"
        include "gen/coredata.i"

        xdef    core_vector
        xdef    core_ctx
        xdef    core_bind
        xdef    core_bind_level
        xdef    core_tick
        xdef    core_tick_irq
        xdef    core_tick_main
        xref    core_reset_game         ; level.s  (WP-R2)
        xref    core_init_level         ; level.s  (WP-R2)
        xref    irq_run                 ; irq.s
        xref    step_main               ; step.s   (WP-R2)
        xref    snd_clear               ; snd.s

        section code,code

; ---------------------------------------------------------------------
; core_vector - wektor wejsc; kolejnosc jest czescia kontraktu z harnessem (7 x dc.l)
;   +0 core_bind  +4 core_reset_game  +8 core_init_level  +12 core_tick  +16 core_tick_irq  +20 core_tick_main
;   +24 core_bind_level (nowe wejscie na koncu: docs/pelna-gra.md 1.3)
; ---------------------------------------------------------------------
core_vector:
        dc.l    core_bind
        dc.l    core_reset_game
        dc.l    core_init_level
        dc.l    core_tick
        dc.l    core_tick_irq
        dc.l    core_tick_main
        dc.l    core_bind_level

; ---------------------------------------------------------------------
; core_bind - wiaze rdzen z pamiecia i danymi (wolac raz, przed pozostalymi wejsciami)
;   Wejscie : a0 = tablica 4 x long (dc.l) wskaznikow na dane (docs/plan-rdzen.md 4.4, docs/zasoby-sms.md 7):
;               +0  wartosc a4: adres obrazu core_rom.bin MINUS CORE_ROM_BASE (obraz "pod adresem SMS")
;               +4  adres core_tabs.bin (tablice BE; offsety TABS_* z gen/coredata.i)
;               +8  adres danych poziomu level_XX.bin (uklad LV_*; to samo robi core_bind_level - mozna podac 0, gdy platforma
;                   wola core_bind_level osobno przed core_init_level)
;               +12 adres bufora ukladu poziomu (LAYOUT_SIZE B, RW; tuz PRZED nim 1 KiB wierszy ROM = LV_ABOVE)
;             a1 = baza bloku stanu (STATE_SIZE B, parzysta, wyzerowana przez wolajacego)
;   Wyjscie : pola natywne stanu: nat_rom_a4, nat_tabs_ptr, nat_level_ptr, layout_ptr; core_ctx = baza stanu.
;             CORE_ENTER laduje a5 z core_ctx, a4 z nat_rom_a4(a5); tablice czyta sie przez LEA_TABS (macros.i).
;   Niszczy : d0-d1/a0-a1 (ABI), flagi
;   Oryginal: brak (platforma)
; ---------------------------------------------------------------------
core_bind:
        movem.l d2-d7/a2-a6,-(sp)
        move.l  a1,core_ctx             ; baza stanu -> a5 we wszystkich wejsciach
        movea.l a1,a5
        move.l  (a0)+,d0
        move.l  d0,nat_rom_a4(a5)       ; a4
        move.l  (a0)+,nat_tabs_ptr(a5)  ; core_tabs.bin
        move.l  (a0)+,d0                ; level_XX.bin (albo 0)
        move.l  (a0),layout_ptr(a5)     ; bufor ukladu (grupa core)
        tst.l   d0
        beq.s   .nolv
        movea.l d0,a0
        bsr     bind_level_ptr          ; stary tor: poziom podany w tablicy (gra, harness)
.nolv:  movem.l (sp)+,d2-d7/a2-a6
        rts

; ---------------------------------------------------------------------
; core_bind_level - wiaze rdzen z danymi POZIOMU (wolac przed core_init_level, po kazdej zmianie poziomu)
;   Wejscie : a0 = adres danych poziomu (level_XX.bin / act_XX.bin + offset: uklad LV_* z gen/coredata.i, parzysty,
;             dane zostaja pod tym adresem do nastepnego bindu - rdzen czyta z nich flagi i kody blokow co tick)
;   Wyjscie : nat_level_ptr, nat_flags_ptr (LV_FLAGS), nat_specials_ptr (LV_SPECIALS); core_ctx musi byc ustawiony (core_bind)
;   Niszczy : d0-d1/a0-a1 (ABI), flagi
;   Oryginal: brak (wybor poziomu z tablicy naglowkow 05:5580 robi load_and_run_level 00:1CED; tu platforma)
; ---------------------------------------------------------------------
core_bind_level:
        movem.l d2-d7/a2-a6,-(sp)
        movea.l core_ctx,a5
        bsr     bind_level_ptr
        movem.l (sp)+,d2-d7/a2-a6
        rts

; bind_level_ptr - wspolna czesc core_bind / core_bind_level (a0 = dane poziomu, a5 = stan); niszczy a1, flagi
bind_level_ptr:
        move.l  a0,nat_level_ptr(a5)
        lea     LV_FLAGS(a0),a1
        move.l  a1,nat_flags_ptr(a5)
        lea     LV_SPECIALS(a0),a1
        move.l  a1,nat_specials_ptr(a5)
        rts

; ---------------------------------------------------------------------
; core_tick_irq - polowa IRQ jednego ticku (harness moze miedzy polowami wymusic stan, jak hak 00:1DB5)
;   Wejscie : d0.w = input_snapshot (b0-5 jak g_inputs_player_1, aktywne zerem; b8 = zbocze pauzy)
;   Wyjscie : d0.w = status (core_status)
;   Oryginal: irq_start 00:0073 (czesc zmieniajaca stan gry)
; ---------------------------------------------------------------------
core_tick_irq:
        CORE_ENTER
        andi.l  #$FFFF,d0               ; gorne bity d0 sa smieciem wywolujacego (B3): czyscimy na wejsciu API
        move.w  d0,core_input(a5)       ; zapamietaj snapshot (czytany w irq_run)
        bsr     snd_clear               ; kolejka audio_events zerowana na poczatku ticku (plan 4.3)
        bsr     irq_run                 ; wejscie, random_A, lata kafli, iy_00 b0
        move.w  core_status(a5),d0
        CORE_LEAVE

; ---------------------------------------------------------------------
; core_tick_main - polowa "iteracja petli" ticku (po IRQ). W R1 pusty tick: step_main (step.s) tylko
;   zwieksza licznik tickow i zapisuje pola dbg_*; WP-R2 wypelnia pelna kolejnosc z planu 1.2.
;   Wejscie : d0.w = input_snapshot (nieuzywane tutaj - wejscie jest juz w g_inputs_player_1)
;   Wyjscie : d0.w = status
;   Oryginal: @main_level_loop 00:1DAE-00:1E75
; ---------------------------------------------------------------------
core_tick_main:
        CORE_ENTER
        moveq   #0,d0                   ; B3: d0 nieuzywane - stan roboczy deterministyczny niezaleznie od wywolujacego
        bsr     step_main
        move.w  core_status(a5),d0
        CORE_LEAVE

; ---------------------------------------------------------------------
; core_tick - jeden tick = jedno przerwanie ramki SMS + jedna iteracja petli (decyzja R6)
;   Wejscie : d0.w = input_snapshot;  Wyjscie : d0.w = status
; ---------------------------------------------------------------------
core_tick:
        CORE_ENTER
        andi.l  #$FFFF,d0               ; B3: gorne bity d0 sa smieciem wywolujacego - czyscimy na wejsciu API
        move.w  d0,core_input(a5)
        bsr     snd_clear
        bsr     irq_run
        bsr     step_main
        move.w  core_status(a5),d0
        CORE_LEAVE

        section data,data
        even
; core_ctx: kontekst wiazania (ustawia core_bind). +0 baza stanu (a5); reszta zarezerwowana (po 4 B)
core_ctx:
        dc.l    0,0,0,0
