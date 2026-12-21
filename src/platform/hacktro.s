; =====================================================================
; hacktro.s - hacktro z trainerem (Issue #4, ekran 2 wg docs/plan-hacktro.md): ekran startowy przed ekranem ladowania
;
; Co robi: po przejeciu systemu (startup.s) i przed loadscr_init pokazuje cracktro w amigowym stylu:
;   - gwiazdy z paralaksa (3 warstwy sprite'ow 0, 2, 4, po 62 gwiazdy, predkosci 2/4/6 px na ramke w lewo) pod CALYM obrazem,
;   - logo SONIC THE HEDGEHOG 192 x 64, 16 kolorow z paleta w zasobie htgfx (4 plany, x = 64, bez pasow; kolor 0 = tlo z gwiazdami),
;   - teksty: (c) 1991 SEGA, podpis portu, trainer (menu), instrukcja klawiszy (strzalki jako glify),
;   - na dole scroller 16 x 16 z gradientem i antyaliasingiem (poziomy krycia 0-3 = plan 1 + 2 * plan 2, trzy jasnosci tego samego
;     gradientu w COLOR01-03 w kazdej linii fontu), skaczacy "boing" (parabola 32 ramki w takcie muzyki, wysokosc 40 linii, cala linia sztywno).
; Menu trainera (tresc, kolory i obsluga bez zmian):
;   INFINITE LIVES  < ON / OFF >  - przy ON smierc Sonica nie odbiera zycia (hak w frame.s, rdzen bez zmian)
;   START AT        < poziom >    - poziom/akt startowy z tabeli ht_lvl_tab (wszystkie akty i etapy specjalne w kolejnosci gry; GHZ1 = indeks 0 = domyslny)
; Sterowanie: joystick port 2 (gora/dol = opcja, lewo/prawo = wartosc, fire = start) albo klawiatura (kursory, Return/Enter/spacja).
; Font menu: komorka 8x8 (69 glifow: ASCII 32-95, 96-99 strzalki gora/dol/lewo/prawo, 100 = znak (c); src/platform/hackfont.i, generowany z
; tools/hackfont.txt przez tools/gen_hackfont.py). Font scrollera i logo: zasob htgfx (tools/gen_htgfx.py), wczytany z pakietem hacktro do puli
; POOL_DATA (pamiec CPU), 10 592 B: font 69 x 64 B od offsetu 0, paleta logo 16 slow od 4416, logo 4 x 1536 B od 4448. Blad odczytu pakietu: menu dziala dalej (font 8x8,
; gwiazdy), bez logo, scrollera i muzyki.
; Muzyka: ten sam utwor co w hacktro portu Atari - podutwor 6 pliku SID, Scrap Brain Zone (SMS $04), w petli od startu hacktro, cisza na wyjsciu.
; Pakiet hacktro (tools/audio/pack_audio.py write_hacktro + htgfx; id ASSET_HT*, na poczatku dyskietki, POZA asset_list gry) wczytuje sie PRZED
; ekranem do pul, ktore sa wtedy puste: POOL_DATA (strumien, tablica fal, grafika) i POOL_WAVES (fale Chip); na wyjsciu: hak VERTB zdjety,
; glosnosc 0, DMA audio wylaczone, potem pule zerowane i ich wskazniki wracaja na baze (assets_pools_reset) - zero pamieci rezydentnej i pule
; jak przed hacktro; audio_init w frame_init inicjuje odtwarzacz od nowa. Po ht_music_stop NIE wolno juz czytac fontu z puli (zerowana).
; Odtwarzacz: ten sam player.s, audio_tick z haka VERTB. Silnik napedu: pracuje od bootblocka do konca odczytu pakietu, potem zatrzymany
; (disk_spinup; rozruch 500 ms po menu). Definicja HT_NOMUSIC (SONIC_DEFINES) pomija TYLKO odtwarzanie (pakiet i grafika sa wczytywane).
;
; Pamiec Chip: hacktro nie ma wlasnej sekcji bss_c - uzywa buforow ekranu gry buf_a i buf_b (nieuzywanych przed frame_init):
;   buf_a: plan 1 i 2 (42 B x 196 linii), plany 3 i 4 (42 B x 72 linie, tylko logo), pierscien scrollera (2 plany x 16 linii x 88 B), pusty wiersz (48 B);
;   buf_b: dwie pelne listy Coppera (HT_LISTSIZE B) i dwa zestawy danych sprite'ow gwiazd (3 warstwy x 500 B).
; Po wyjsciu zuzyta czesc obu buforow jest zerowana (frame_init zaklada czyste bufory). W hunkach Chip: 0 B; plik programu zostaje w buforze
; Chip bootblocka (rozmiar programu zaokraglany do sektorow).
;
; Obraz: 320 x 252 (pierwsza linia $2C), sciezka 42 B na linie (DDFSTRT $30 jak przy przewijaniu sprzetowym, 21 slow). Wiersze 0-71: 4 plany
; (logo; Copper wpisuje paleta COLOR00-15 z htgfx na gorze listy), 72-195: 2 plany (teksty; po logo COLOR01-03 tekstu), od 196: strefa scrollera 56 linii = font 16 linii + skok 40 linii; w pustych czesciach strefy 1 plan
; ze wskaznikiem na pusty wiersz i modulo -42 (NIE wolno wylaczyc wszystkich planow: Denise OCS pokazuje sprite'y dopiero po zapisie BPL1DAT).
; Sprite'y za planami (BPLCON2 = 0): gwiazdy swieca tylko przez kolor 0.
;
; Podwojne listy Coppera i dane sprite'ow: w ramce przygotowuje sie zestaw NIEWIDOCZNY (gwiazdy: nowe pozycje x; ogon listy: strefa scrollera
; zalezna od wysokosci skoku i fazy przewijania), a na koncu wpisuje COP1LC (bez strobe: Copper przejmie liste od nastepnego VBlanku). Czesc
; statyczna obu list powstaje raz. Wszystkie WAIT-y ogona maja x = 1; przed pierwszym WAIT-em do linii >= 256 stoi raz WAIT $FFDF,$FFFE.
; Linia startu fontu: BPLCON0, BPLCON1, modulo i wskazniki planow (8 MOVE) przed kolorami, bo pobieranie zaczyna sie w $30.
;
; Scroller: pierscien 2 plany x 16 linii x 88 B (okno 44 B = 22 slowa powtorzone dwa razy; pobierane 42 B od przesuniecia 2 * w). Predkosc
; 2 px na ramke: wskaznik planu = pierscien + 2 * w, BPLCON1 = (15 - faza) w obu nibble'ach. Co 8 ramek (przejscie na kolejne slowo) znak
; 16 x 16 jest dorysowywany w kolumnie (w + 21) mod 22 (poza oknem, w obu kopiach 88 B), wiec nigdy nie jest widoczny w trakcie rysowania.
;
; Wyjscie z hacktro zostawia sprzet jak po startup.s: lista Coppera copper_blank (sprite'y puste, zanim dane gwiazd zostana wyzerowane),
; BPLxMOD i BPLCON1 wyzerowane, silnik napedu zatrzymany (MOTOR_STOP_RAW) i oznaczony disk_spinup (disk_motor_on odczeka potem min. 500 ms
; rozruchu niezaleznie od /RDY), przerwania bez zmian (VERTB/BLIT/PORTS), haczyk klawiatury (input_init) zostaje. Haczyk VERTB hacktro
; zajmuje tylko na czas muzyki (audio_tick; na wyjsciu zdjety), sam czeka na vbl_count.
;
; Publiczne:
;   hacktro_run         a6 = CUSTOM: pokazuje ekran, wraca po wyborze (fire/Return/spacja); niszczy d0-d1/a0-a1 (reszta zachowana)
;                       Wersje bez ekranu (HT_SKIP, ponizej) tylko wstawiaja preset trainera.
;   trainer_get_level   -> d0.w = g_level (numer poziomu SMS = wiersz act_files_tab; arg core_init_level), d1.w = 0, a0 = nazwa
;   trainer_apply       a2 = core_state: po core_reset_game ustawia g_next_bonus_level i flow_ret_level (start od etapu specjalnego)
;   trainer_inf         bajt: 1 = nieskonczone zycia (czytane przez frame.s)
;   trainer_level       bajt: indeks w tabeli ht_lvl_tab (NIE g_level)
;   trainer_saves       slowo: ile razy hak frame.s oddal zycie (statystyka do logu DEBUG i testu)
;
; Pomijanie ekranu (HT_SKIP): definicje buildu NO_HACKTRO (takze release), DEMO, INPUT_SCRIPT, INPUT_POKE, SHOT_LIST, TICK_END,
;   TRAINER_INF, TRAINER_LEVEL, BOOT_TIME, STRESS_LATE, TITLE_PRESS, MAP_PRESS, TITLE_SHOTS, MAP_SHOTS, NO_TITLE_START, TITLE_JOY, MAP_JOY, DEMO_JOY.
;   Preset: TRAINER_INF=1 (zycia), TRAINER_LEVEL=g_level ($00-$12 albo $1C-$23, czyli pozycja ht_lvl_tab; inna wartosc = blad asemblacji).
;   HACKTRO_AUTO=n (takze release, tylko przez SONIC_DEFINES; czysty release bez definicji czeka na wejscie): ekran pokazany,
;   automatyczny start po n ramkach (zrzut hacktro, cold.py). HACKTRO_SCRIPT (DEBUG): wejscie z tabeli build/ocs/ht_script.i
;   {ramka, JOY1DAT, bajt CIA-A PRA, kod klawisza | $FFFF} podawane przez input_decode / input_kbd_byte (test bez interakcji).
; Dziennik (DEBUG): "HACKTRO frames=N l1max=A late1=B lmax=C late2=D wkmax=W l1abs=X": l1max = praca CPU w liniach rastra od obudzenia po
;   VBlanku do wpisania COP1LC (gwiazdy, scroller, ogon listy); lmax = cala praca ramki z wejsciem, miganiem i przerysowaniem menu
;   (przerysowanie czeka na linie bezpieczna HT_SAFELINE, wiec lmax moze byc duze); late1 = ZGUBIONE RAMKI (vbl_count przeskoczyl o wiecej niz 1
;   miedzy obudzeniami); late2 = ramki, w ktorych linia absolutna konca pracy (obudzenie + czas) >= 300; wkmax = maks. linia obudzenia,
;   l1abs = maks. linia absolutna konca etapu 1. Wiersz "HTMUS ..." opisuje muzyke (patrz ht_music_log).
; =====================================================================

        include "platform.i"
        include "macros.i"
        include "gen/assets.i"
        include "hud.i"
        include "gen/assetids.i"
        include "audio_hw.i"
        include "gen/state.i"

        xref    vbl_count, input_init, input_poll, input_snapshot, in_key_down, input_decode, input_kbd_byte
        xref    buf_a, buf_b, disk_spinup
        xref    platform_sprites_copper, copper_blank
        xref    dbg_puts, dbg_dec32, dbg_hex32, dbg_nl, now_lines, udiv32
        xref    act_files_tab
        xref    disk_init, disk_motor_off, disk_sum_rol, assets_load_list, assets_pools_reset, asset_ptr, asset_size, asset_total_lines, asset_err_id
        xref    audio_init, audio_tick, audio_events, audio_bank, aud_vars, irq_set_hook
        xdef    trainer_apply
        xdef    hacktro_run, trainer_get_level, trainer_inf, trainer_level, trainer_saves

; --- pomijanie ekranu ---
        ifd     NO_HACKTRO
HT_SKIP set     1
        endc
        ifd     DEMO
HT_SKIP set     1
        endc
        ifd     INPUT_SCRIPT
HT_SKIP set     1
        endc
        ifd     INPUT_POKE
HT_SKIP set     1
        endc
        ifd     SHOT_LIST
HT_SKIP set     1
        endc
        ifd     TICK_END
HT_SKIP set     1
        endc
        ifd     TRAINER_INF
HT_SKIP set     1
        endc
        ifd     TRAINER_LEVEL
HT_SKIP set     1
        endc
        ifd     BOOT_TIME
HT_SKIP set     1
        endc
        ifd     TITLE_PRESS
HT_SKIP set     1
        endc
        ifd     MAP_PRESS
HT_SKIP set     1
        endc
        ifd     TITLE_SHOTS
HT_SKIP set     1
        endc
        ifd     MAP_SHOTS
HT_SKIP set     1
        endc
        ifd     NO_TITLE_START
HT_SKIP set     1
        endc
        ifd     TITLE_JOY
HT_SKIP set     1
        endc
        ifd     MAP_JOY
HT_SKIP set     1
        endc
        ifd     DEMO_JOY
HT_SKIP set     1
        endc
        ifd     STRESS_LATE
HT_SKIP set     1
        endc
        ifd     HACKTRO_SCRIPT
        ifnd    DEBUG
        fail    "HACKTRO_SCRIPT wymaga DEBUG (wejscie ze skryptu tylko do testow)"
        endc
        endc

        section code,code

; ----------------------------------------------------------------------
; Tabela pozycji trainera (E0, pelna-gra.md par. 1.1): wszystkie akty i etapy specjalne w kolejnosci gry (SPECIAL n wstawione po aktach, po ktorych sie je gra: GHZ1, SS1, GHZ2, SS2, GHZ3, BRI1-2, SS3, ... ENDING; indeks wpisu != g_level), wpis 8 B = {nazwa.l (napis ASCII),
; g_level.w (numer poziomu = wiersz act_files_tab; arg d0 core_init_level), zapas.w}. Pozycje, dla ktorych act_files_tab ma AF_DATA = 0 (poziomu
; jeszcze nie ma na dyskietce), sa POMIJANE w menu (ht_lvl_ok). SPECIAL n = g_level $1B + n ($1C-$23), ENDING = $12 (poziom koncowy; zakonczenie $13 wchodzi sie nim przez teleport).
; ----------------------------------------------------------------------
HTLVL   macro                           ; \1 = nazwa (napis), \2 = g_level; przy TRAINER_LEVEL sprawdza, czy taki poziom jest w tabeli
        dc.l    \1
        dc.w    \2,0
        ifd     TRAINER_LEVEL
        ifeq    TRAINER_LEVEL-(\2)
HT_LVL_FOUND    set 1
        endc
        endc
        endm

ht_lvl_tab:
        HTLVL   n_ghz1,$00
        HTLVL   n_ss1,$1C
        HTLVL   n_ghz2,$01
        HTLVL   n_ss2,$1D
        HTLVL   n_ghz3,$02
        HTLVL   n_bri1,$03
        HTLVL   n_ss3,$1E
        HTLVL   n_bri2,$04
        HTLVL   n_ss4,$1F
        HTLVL   n_bri3,$05
        HTLVL   n_jun1,$06
        HTLVL   n_ss5,$20
        HTLVL   n_jun2,$07
        HTLVL   n_ss6,$21
        HTLVL   n_jun3,$08
        HTLVL   n_lab1,$09
        HTLVL   n_ss7,$22
        HTLVL   n_lab2,$0A
        HTLVL   n_ss8,$23
        HTLVL   n_lab3,$0B
        HTLVL   n_sbz1,$0C
        HTLVL   n_sbz2,$0D
        HTLVL   n_sbz3,$0E
        HTLVL   n_sky1,$0F
        HTLVL   n_sky2,$10
        HTLVL   n_sky3,$11
        HTLVL   n_end,$12
ht_lvl_end:
HT_LVL_COUNT    equ (ht_lvl_end-ht_lvl_tab)/8

        ifd     TRAINER_LEVEL
        ifnd    HT_LVL_FOUND
        fail    "TRAINER_LEVEL musi byc g_level pozycji ht_lvl_tab ($00-$12 albo $1C-$23)"
        endc
        endc

; ----------------------------------------------------------------------
; trainer_get_level - wybrana pozycja trainera
;   Wyjscie : d0.w = g_level (numer poziomu = wiersz act_files_tab; arg core_init_level), d1.w = 0, a0 = nazwa (ASCII, 0 na koncu)
;   Niszczy : d0-d1/a0
; ----------------------------------------------------------------------
trainer_get_level:
        moveq   #0,d0
        move.b  trainer_level,d0
        lsl.w   #3,d0                   ; * 8 (rozmiar wpisu)
        lea     ht_lvl_tab(pc),a0
        adda.w  d0,a0
        move.w  4(a0),d0
        moveq   #0,d1
        movea.l (a0),a0
        rts

; ----------------------------------------------------------------------
; ht_lvl_ok - czy pozycja tabeli ma akt na dyskietce (act_files_tab[g_level].AF_DATA != 0)
;   Wejscie : d1.b = indeks pozycji   Wyjscie: Z = 1 gdy poziomu nie ma (pozycja pomijana), Z = 0 gdy jest   Niszczy: a0 (d0-d1 zachowane)
; ----------------------------------------------------------------------
ht_lvl_ok:
        movem.l d0-d1,-(sp)
        andi.w  #$ff,d1
        lsl.w   #3,d1
        lea     ht_lvl_tab(pc),a0
        move.w  4(a0,d1.w),d0           ; g_level
        lsl.w   #4,d0                   ; * AF_SIZE (16)
        lea     act_files_tab,a0
        tst.w   0(a0,d0.w)              ; AF_DATA = 0: poziomu nie ma (movem nie zmienia flag)
        movem.l (sp)+,d0-d1
        rts

; ----------------------------------------------------------------------
; ht_lvl_index - indeks pozycji tabeli dla g_level (preset buildu testowego TRAINER_LEVEL = g_level)
;   Wejscie : d0.w = g_level   Wyjscie: d0.w = indeks (0, gdy brak takiej pozycji: asembler odrzuca to juz przy TRAINER_LEVEL)   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
ht_lvl_index:
        lea     ht_lvl_tab(pc),a0
        moveq   #0,d1
.l:     cmp.w   4(a0),d0
        beq.s   .f
        addq.l  #8,a0
        addq.w  #1,d1
        cmp.w   #HT_LVL_COUNT,d1
        blo.s   .l
        moveq   #0,d1
.f:     move.w  d1,d0
        rts

; ----------------------------------------------------------------------
; trainer_apply - po core_reset_game: jednorazowe ustawienia startu gry z wyboru trainera (dziala tez w HT_SKIP)
;   Wejscie : a2 = core_state   Niszczy: d0-d1/a0
;   Wybor etapu specjalnego (g_level $1C-$23):
;     - g_next_bonus_level = nastepny etap ($23 -> $1C), by po nim gra szla dalej sensownie (rdzen bierze g_level = g_next_bonus_level++
;       przy kolejnym wejsciu w etap);
;     - flow_ret_level = ostatni zwykly akt (g_level < $1C) stojacy w ht_lvl_tab PRZED wybranym etapem. Po etapie flow_next_act
;       (@level_was_bonus 00:2015) wraca do flow_ret_level i dodaje 1, wiec nastepne akty po SPECIAL 1-8: GHZ2, GHZ3, BRI2, BRI3, JUN2, JUN3,
;       LAB2, LAB3. Bez tego gra szlaby do aktu z poprzedniej gry (flow_ret_level zostaje po core_reset_game).
;   Pozostale pozycje: bez zmian.
; ----------------------------------------------------------------------
trainer_apply:
        bsr     trainer_get_level
        cmp.w   #$1C,d0
        blo.s   .out
        cmp.w   #$23,d0
        bhi.s   .out
        addq.w  #1,d0
        cmp.w   #$23,d0
        bls.s   .set
        moveq   #$1C,d0
.set:   move.b  d0,g_next_bonus_level(a2)
        lea     ht_lvl_tab(pc),a0
        moveq   #0,d1
        move.b  trainer_level,d1        ; d1 = indeks wybranego etapu; szukamy wstecz zwyklego aktu
.back:  subq.w  #1,d1
        bmi.s   .none                   ; (etap na poczatku tabeli: nie zdarza sie, tabela zaczyna sie od GHZ1)
        move.w  d1,d0
        lsl.w   #3,d0                   ; * 8 (rozmiar wpisu)
        move.w  4(a0,d0.w),d0           ; g_level wpisu
        cmp.w   #$1C,d0
        bhs.s   .back                   ; etap specjalny: dalej wstecz
        move.b  d0,flow_ret_level(a2)
        rts
.none:  clr.b   flow_ret_level(a2)      ; GHZ1
.out:   rts

n_ghz1:    dc.b    'GREEN HILL 1',0
n_ghz2:    dc.b    'GREEN HILL 2',0
n_ghz3:    dc.b    'GREEN HILL 3',0
n_bri1:    dc.b    'BRIDGE 1',0
n_bri2:    dc.b    'BRIDGE 2',0
n_bri3:    dc.b    'BRIDGE 3',0
n_jun1:    dc.b    'JUNGLE 1',0
n_jun2:    dc.b    'JUNGLE 2',0
n_jun3:    dc.b    'JUNGLE 3',0
n_lab1:    dc.b    'LABYRINTH 1',0
n_lab2:    dc.b    'LABYRINTH 2',0
n_lab3:    dc.b    'LABYRINTH 3',0
n_sbz1:    dc.b    'SCRAP BRAIN 1',0
n_sbz2:    dc.b    'SCRAP BRAIN 2',0
n_sbz3:    dc.b    'SCRAP BRAIN 3',0
n_sky1:    dc.b    'SKY BASE 1',0
n_sky2:    dc.b    'SKY BASE 2',0
n_sky3:    dc.b    'SKY BASE 3',0
n_ss1:     dc.b    'SPECIAL 1',0
n_ss2:     dc.b    'SPECIAL 2',0
n_ss3:     dc.b    'SPECIAL 3',0
n_ss4:     dc.b    'SPECIAL 4',0
n_ss5:     dc.b    'SPECIAL 5',0
n_ss6:     dc.b    'SPECIAL 6',0
n_ss7:     dc.b    'SPECIAL 7',0
n_ss8:     dc.b    'SPECIAL 8',0
n_end:     dc.b    'ENDING',0
        even

        ifd     HT_SKIP
; ----------------------------------------------------------------------
; hacktro_run (wersja bez ekranu) - testy i buildy bez hacktro: tylko preset trainera z definicji buildu
;   Wejscie : a6 = CUSTOM   Niszczy: nic
; ----------------------------------------------------------------------
hacktro_run:
        ifd     TRAINER_INF
        move.b  #TRAINER_INF,trainer_inf
        endc
        ifd     TRAINER_LEVEL
        move.w  #TRAINER_LEVEL,d0       ; g_level -> indeks pozycji tabeli
        bsr     ht_lvl_index
        move.b  d0,trainer_level
        endc
        rts

        even
        else

; ----------------------------------------------------------------------
; Stale ekranu (wiersz = linia ekranu liczona od 0; linia rastra = HT_FIRST_LINE + wiersz)
; ----------------------------------------------------------------------
HT_STRIDE       equ 42                  ; bajtow na linie planu (21 slow: DDFSTRT $30 .. DDFSTOP $d0)
HT_ROWS         equ 252                 ; linie obrazu (DIWSTOP = $28c1)
HT_LOGO_ROWS    equ 72                  ; wiersze 0-71: 4 plany (logo 192 x 64 w wierszach 8-71), od wiersza 72: 2 plany
HT_LOGO_Y       equ 8                   ; pierwszy wiersz logo
HT_LOGO_H       equ 64
HT_LOGO_BPR     equ 24                  ; bajtow na wiersz logo (192 px)
HT_LOGO_X       equ 8                   ; przesuniecie logo w wierszu planu (bajty): x = 64 px (wyrodkowanie 320 - 192 = 128 / 2)
HT_LOGO_PLANE   equ HT_LOGO_BPR*HT_LOGO_H ; 1536 B
HT_PAL_OFF      equ 4416                ; paleta logo w htgfx (16 slow $0RGB)
HT_LOGO_OFF     equ 4448                ; logo w htgfx: 4 plany po 1536 B
HT_GFX_TOTAL    equ HT_LOGO_OFF+4*HT_LOGO_PLANE ; rozmiar zasobu htgfx (kontrola asset_size): 10592 B
HT_MENU_ROWS    equ 196                 ; wiersze planow 1 i 2 z tekstami (0-195)
HT_ZONE0        equ 196                 ; poczatek strefy scrollera
HT_FONTH        equ 16                  ; wysokosc fontu scrollera
HT_JUMPH        equ 40                  ; maks. wysokosc skoku (linie)
HT_PLANE_SZ     equ HT_STRIDE*HT_MENU_ROWS
HT_P3_SZ        equ HT_STRIDE*HT_LOGO_ROWS
HT_RING_LINE    equ 88                  ; bajtow na linie pierscienia (22 slowa x 2)
HT_RING_PLANE   equ HT_RING_LINE*HT_FONTH
HT_RING_SZ      equ 2*HT_RING_PLANE
HT_NCOLS        equ 22                  ; kolumn (slow) okna scrollera
HT_DIWSTOP      equ $28c1               ; V stop = 44 + 252 = 296 = $128 (V8 jest dopelnieniem V7)
HT_DDFSTRT      equ $0030               ; jedno slowo wczesniej: zapas dla przewijania sprzetowego (BPLCON1)
HT_FIRST_LINE   equ $2c                 ; linia rastra wiersza 0
HT_DEADLINE2    equ 300                 ; cala praca ramki musi sie skonczyc przed koncem ramki (313 linii)
HT_Y_COPY       equ 80                  ; (c) 1991 SEGA
HT_Y_PORT1      equ 96
HT_Y_PORT2      equ 106
HT_Y_ITEM0      equ 129                 ; pierwsza pozycja menu; kolejna co 16 linii
HT_Y_ITEMSTEP   equ 16
HT_Y_PROMPT     equ 168
HT_Y_HELP1      equ 182
HT_PGRAD_N      equ HT_Y_PORT2+8-HT_Y_PORT1 ; linii plywajacego gradientu podpisu (18)
HT_NITEMS       equ 2
HT_SAFELINE     equ HT_FIRST_LINE+HT_Y_ITEM0+HT_Y_ITEMSTEP+8+4 ; przerysowanie pozycji menu dopiero po tej linii (wiazka minela obie pozycje)
HT_SCRSPEED     equ 2                   ; scroller: pikseli lores na ramke
HT_BOING_N      equ 32                  ; ramek na skok (potega 2): nuty utworu co 8 ramek, akcent co 32, petla 3 072 = 96 x 32
HT_BEAT_OFS     equ 23                  ; ramka strumienia pierwszego akcentu (pomiar startow nut: ramki 23 + 32 k)
HT_KEY_SPACE    equ $40                 ; kody klawiszy (keycodes Amigi)
HT_KEY_ENTER    equ $43
HT_KEY_RETURN   equ $44
HT_KEY_UP       equ $4c
HT_KEY_DOWN     equ $4d
HT_KEY_RIGHT    equ $4e
HT_KEY_LEFT     equ $4f

; --- gwiazdy ---
HT_NSTARS       equ 62                  ; gwiazd na warstwe
HT_NSTAR1       equ 53                  ; gwiazdy 0-52: VSTART < 256 (V8 = 0); 53-61: VSTART >= 256 (SV8 = EV8 = 1)
HT_NSTAR2       equ HT_NSTARS-HT_NSTAR1
HT_STAR_SZ      equ 8                   ; {POS, CTL, DATA, DATB}
HT_SPR_LAYER    equ HT_NSTARS*HT_STAR_SZ+4 ; + terminator (2 slowa zerowe)
HT_SPR_SET      equ 3*HT_SPR_LAYER
HT_HWMIN        equ 120                 ; x sprzetowe = $80 + x - 8 dla x = 0
HT_HWSPAN       equ 336                 ; zakres x 0-335 (gwiazda znika poza oknem i pojawia sie z drugiej strony)

; --- lista Coppera ---
HT_PGRAD_OFS    equ 64+9*4+8*4+19*4+(4+4*4)+8 ; poczatek bloku {WAIT, MOVE COLOR02} podpisu w liscie
HT_STATICSZ     equ HT_PGRAD_OFS+HT_PGRAD_N*8+12+5*8 ; czesc statyczna (patrz ht_build_static): 432 B
HT_TAILMAX      equ 384                 ; ogon (strefa scrollera): najwyzej ok. 336 B
HT_LISTSIZE     equ HT_STATICSZ+HT_TAILMAX
HT_GFX_N        equ 69                  ; glifow fontu scrollera w htgfx (kody 32-100)

; Polozenie danych Chip w buforach ekranu gry (scroll.s: buf_a, buf_b po SCR_BUF_SIZE B; hacktro dziala przed frame_init)
ht_p1           equ buf_a                       ; plan 1
ht_p2           equ buf_a+HT_PLANE_SZ           ; plan 2 (tuz za planem 1: ht_print/ht_clr)
ht_p3           equ buf_a+2*HT_PLANE_SZ         ; plan 3 (tylko wiersze 0-71)
ht_p4           equ ht_p3+HT_P3_SZ              ; plan 4 (tylko wiersze 0-71)
ht_ring         equ ht_p4+HT_P3_SZ              ; pierscien scrollera: plan 1, potem plan 2
ht_blank        equ ht_ring+HT_RING_SZ          ; pusty wiersz (48 B)
ht_cop0         equ buf_b                       ; lista Coppera 0
ht_cop1         equ buf_b+HT_LISTSIZE           ; lista Coppera 1
ht_spr0         equ buf_b+2*HT_LISTSIZE         ; dane sprite'ow gwiazd, zestaw 0 (3 warstwy)
ht_spr1         equ ht_spr0+HT_SPR_SET          ; zestaw 1
HT_A_USED       equ 2*HT_PLANE_SZ+2*HT_P3_SZ+HT_RING_SZ+48
HT_B_USED       equ 2*HT_LISTSIZE+2*HT_SPR_SET
        ifgt    HT_A_USED-SCR_BUF_SIZE
        fail    "hacktro: bitmapy i pierscien nie mieszcza sie w buf_a"
        endc
        ifgt    HT_B_USED-SCR_BUF_SIZE
        fail    "hacktro: listy Coppera i sprite'y nie mieszcza sie w buf_b"
        endc
        ifne    HT_A_USED&1
        fail    "hacktro: rozmiary buf_a musza byc parzyste"
        endc

; ----------------------------------------------------------------------
; Tekst scrollera (ASCII, wielkie litery; kod 100 = znak (c)); wyznacza okres zawijania. Odstepy "  ***  " miedzy czesciami.
; Jeden tekst dla wszystkich wariantow (decyzja uzytkownika).
; ----------------------------------------------------------------------
scroll_msg:
        dc.b    'PORTED FROM THE SEGA MASTER SYSTEM TO A BARE AMIGA 500 WITH 512 KB OF MEMORY - AND ALL OF IT ON A SINGLE FLOPPY DISK!'
        dc.b    '  ***  '
        dc.b    'ORIGINAL GAME ',100,' 1991 SEGA. Z80 CODE TRANSLATED TO 68000 ASSEMBLY WITH THE HELP OF AI, '
        dc.b    'BASED ON THE DISASSEMBLY OF SONIC THE HEDGEHOG FOR THE SEGA MASTER SYSTEM BY GREASEMONKEY '
        dc.b    'AND ON MY OWN ATARI XL/XE PORT, SONIC A8 VBXE.'
        dc.b    '  ***  '
        dc.b    'MUSIC COMPOSED BY MASATO NAKAMURA AND YUZO KOSHIRO, C64 SID VERSION BY MIKKEL HASTRUP (ENCORE), '
        dc.b    'CONVERTED FROM SID TO PAULA FOR THIS PORT. SOUND EFFECTS CONVERTED FROM THE MASTER SYSTEM ORIGINAL.'
        dc.b    '  ***  '
        dc.b    'SONIC THE HEDGEHOG IS THE PROPERTY OF SEGA. THIS IS A FREE, NON-COMMERCIAL FAN PROJECT, NOT AFFILIATED WITH OR ENDORSED BY SEGA. '
        dc.b    'NOT FOR SALE!'
        dc.b    '  ***  '
scroll_msg_end:
        dc.b    0
        even

; ----------------------------------------------------------------------
; hacktro_run - pokazuje hacktro i wraca po wyborze startu
;   Wejscie : a6 = CUSTOM (zalozone; ustawiane tez wewnatrz)
;   Wyjscie : trainer_inf, trainer_level (wartosci wyboru)   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   Algorytm: input_init, pakiet hacktro z dyskietki (ht_pack_load) i start utworu (ht_music_start, bez HT_NOMUSIC), zatrzymanie silnika,
;             grafika (logo do planow), gwiazdy, teksty, obie listy Coppera, wlaczenie listy 0; petla ramki: czekanie na VBlank,
;             ht_update (gwiazdy, scroller, ogon listy niewidocznej, COP1LC), miganie, ht_input, ht_redraw;
;             wyjscie: cisza i sprzatanie po muzyce (ht_music_stop), czekanie na puszczenie klawiszy, powrot do copper_blank, zerowanie buforow.
; ----------------------------------------------------------------------
hacktro_run:
        movem.l d2-d7/a2-a6,-(sp)
        lea     CUSTOM,a6
        bsr     input_init              ; POTGO, haczyk klawiatury (PORTS), wyzerowany stan wejscia - PRZED odczytem pakietu (handshake klawiatury;
                                        ; dysk uzywa tylko CIA-B, input_init dotyka CIA-A CRA/POTGO/haka PORTS, wiec nie koliduje z odczytem)
        bsr     ht_pack_load            ; pakiet hacktro z dyskietki (muzyka + grafika); po odczycie silnik zatrzymany (disk_motor_off)
        ifnd    HT_NOMUSIC
        tst.b   ht_pack_ok
        beq.s   .nomus
        bsr     ht_music_start          ; bank audio, audio_init, utwor, hak VERTB
.nomus:
        endc
        MOTOR_STOP_RAW                  ; silnik DF0 nie musi krecic w czasie wyboru
        st      disk_spinup             ; disk_motor_on (disk_init) odczeka potem min. 500 ms rozruchu niezaleznie od /RDY
        bsr     ht_init_gfx             ; wskaznik grafiki (tylko po udanym odczycie pakietu) i logo do planow
        bsr     ht_stars_init           ; gwiazdy: dane obu zestawow sprite'ow i stan x
        bsr     ht_draw_static
        moveq   #0,d3
        bsr     ht_draw_item
        moveq   #1,d3
        bsr     ht_draw_item
        bsr     ht_build_lists          ; obie listy: czesc statyczna + ogon (h = 0)
        move.l  vbl_count,ht_seen
        bsr     ht_wait_vb
        lea     ht_cop0,a0
        move.l  a0,COP1LCH(a6)          ; wlasna lista Coppera; strobe = start od poczatku
        move.w  d0,COPJMP1(a6)
        clr.b   ht_cur                  ; wyswietlana = lista 0; edytuje sie liste 1
        bsr     ht_read_keys            ; stan poczatkowy przyciskow = "wcisniete": trzymany fire nie startuje od razu
        move.w  d2,ht_prev
        ifd     DEBUG
        move.l  vbl_count,ht_lastvb
        endc
.frame: bsr     ht_wait_vb
        ifd     DEBUG
        move.l  d0,d1
        sub.l   ht_lastvb,d1            ; zgubione ramki: vbl_count przeskoczyl o wiecej niz 1 od poprzedniego obudzenia
        move.l  d0,ht_lastvb
        cmp.l   #1,d1
        bls.s   .nlost
        addq.w  #1,ht_late1
.nlost: bsr     now_lines
        move.l  d0,ht_t0
        move.l  VPOSR(a6),d0            ; linia rastra w chwili obudzenia (po ISR VERTB z audio_tick): przesuwa t0 wzgledem VBlanku
        lsr.l   #8,d0
        and.l   #$1ff,d0
        move.l  d0,ht_wk
        cmp.l   ht_wkmax,d0
        bls.s   .nwk
        move.l  d0,ht_wkmax
.nwk:   endc
        bsr     ht_update
        ifd     DEBUG
        bsr     now_lines
        sub.l   ht_t0,d0                ; etap 1 (gwiazdy, scroller, ogon listy, COP1LC): linie rastra od obudzenia
        cmp.l   ht_l1max,d0
        bls.s   .n1
        move.l  d0,ht_l1max
.n1:    add.l   ht_wk,d0                ; linia absolutna konca etapu 1 (obudzenie + czas pracy)
        cmp.l   ht_l1abs,d0
        bls.s   .n1a
        move.l  d0,ht_l1abs
.n1a:   endc
        bsr     ht_blink_step
        bsr     ht_input                ; d0 != 0: start (zmiany menu tylko oznacza w ht_dirty)
        move.w  d0,d4
        bsr     ht_redraw
        addq.w  #1,ht_frame
        ifd     DEBUG
        bsr     now_lines
        sub.l   ht_t0,d0                ; cala praca CPU tej ramki (z przerysowaniem menu i migajacym napisem)
        cmp.l   ht_lmax,d0
        bls.s   .nl
        move.l  d0,ht_lmax
.nl:    add.l   ht_wk,d0                ; linia absolutna konca pracy ramki
        cmp.l   #HT_DEADLINE2,d0
        blo.s   .nl2
        addq.w  #1,ht_late2
.nl2:   endc
        ifd     HACKTRO_AUTO
        cmp.w   #HACKTRO_AUTO,ht_frame  ; automatyczny start (zrzut hacktro bez interakcji)
        bhs.s   .exit
        endc
        tst.w   d4
        beq     .frame                  ; (word: petla ramki z DEBUG jest dluzsza niz 127 B)
.exit:  ; --- wyjscie: cisza, puszczenie klawiszy (maks. 50 ramek), powrot do czystego stanu ---
        bsr     ht_music_stop           ; hak VERTB zdjety, glosnosc 0, DMA audio off, pule do stanu poczatkowego (takze po bledzie / HT_NOMUSIC);
                                        ; od tej chwili NIE czytamy juz fontu z puli (zerowana)
        move.w  ht_frame,ht_fexit
        moveq   #50-1,d5
.rel:   bsr     ht_wait_vb
        addq.w  #1,ht_frame             ; czas dla skryptu testowego (puszczenie klawisza)
        bsr     ht_read_keys
        tst.w   d2
        dbeq    d5,.rel                 ; ramka bez wcisnietych klawiszy konczy czekanie
        bsr     ht_wait_vb
        lea     copper_blank,a0         ; lista "pusty ekran" z startup.s (okno, DDF, 0 planow, sprite'y puste)
        move.l  a0,COP1LCH(a6)
        move.w  d0,COPJMP1(a6)
        moveq   #0,d0
        move.w  d0,BPL1MOD(a6)
        move.w  d0,BPL2MOD(a6)
        move.w  d0,BPLCON1(a6)
        bsr     ht_wait_vb              ; lista pustego ekranu przeszla pelna ramke (kolory, 0 planow, wskazniki sprite'ow na pusty sprite)
        bsr     ht_wait_vb              ; (druga ramka: zadne DMA sprite'ow/planow nie czyta juz buforow, zanim je wyzerujemy)
        lea     buf_a,a0                ; bufory ekranu gry wracaja do stanu zerowego (frame_init zaklada czyste)
        move.w  #HT_A_USED/4-1,d0
        moveq   #0,d1
.za:    move.l  d1,(a0)+
        dbf     d0,.za
        move.w  #HT_A_USED&2,d0         ; (HT_A_USED nie musi byc podzielne przez 4: dokoncz resztke slowem)
        beq.s   .za2
        move.w  d1,(a0)+
.za2:   lea     buf_b,a0
        move.w  #HT_B_USED/4-1,d0
.zb:    move.l  d1,(a0)+
        dbf     d0,.zb
        move.w  #HT_B_USED&2,d0
        beq.s   .zb2
        move.w  d1,(a0)+
.zb2:
        ifd     DEBUG
        lea     t_hdr(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_fexit,d0
        bsr     dbg_dec32
        lea     t_l1(pc),a0
        bsr     dbg_puts
        move.l  ht_l1max,d0
        bsr     dbg_dec32
        lea     t_late1(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_late1,d0
        bsr     dbg_dec32
        lea     t_lmax(pc),a0
        bsr     dbg_puts
        move.l  ht_lmax,d0
        bsr     dbg_dec32
        lea     t_late2(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_late2,d0
        bsr     dbg_dec32
        lea     t_wk(pc),a0
        bsr     dbg_puts
        move.l  ht_wkmax,d0
        bsr     dbg_dec32
        lea     t_l1abs(pc),a0
        bsr     dbg_puts
        move.l  ht_l1abs,d0
        bsr     dbg_dec32
        bsr     dbg_nl
        ifnd    HT_NOMUSIC
        bsr     ht_music_log            ; wiersz HTMUS
        endc
        endc
        movem.l (sp)+,d2-d7/a2-a6
        rts

        include "gen/htlist.i"          ; ht_asset_list {id.b, pula.b} x HT_LIST_COUNT (include/gen, tools/steps/35_game.py)

; ----------------------------------------------------------------------
; Dane muzyki hacktro: kolejka zdarzen audio_events (AB_MUSIC jest indeksowany numerem SMS, music_tab.bin nie istnieje)
; ----------------------------------------------------------------------
HT_MUSIC_NR     equ 4                   ; numer muzyki SMS $04 = Scrap Brain Zone (podutwor SID 6)
        even
ht_ev:  dc.b    1,0,AEV_MUSIC,HT_MUSIC_NR       ; {liczba wpisow, 0, komenda, argument}
        even

; ----------------------------------------------------------------------
; ht_pack_load - wczytanie pakietu hacktro (muzyka + grafika) z dyskietki do pul (puste przed zestawem gry)
;   Wejscie : a6 = CUSTOM (zalozone)   Wyjscie: ht_pack_ok = $ff gdy pakiet wczytany w calosci; silnik napedu zatrzymany (disk_motor_off) w kazdym przypadku
;   Niszczy : d0-d2/a0-a2 (d3-d7/a3-a5 nietkniete)
;   Algorytm: disk_init (pierwsze wywolanie: przejecie napedu po bootblocku, silnik pracuje, brak rozruchu) -> assets_load_list(ht_asset_list)
;             do pul -> disk_motor_off. Kazdy blad (dysk, plik) = hacktro bez muzyki i bez grafiki (menu 8x8), bez blokowania gry; pule
;             posprzata ht_music_stop. Niezalezne od HT_NOMUSIC (ta definicja pomija tylko odtwarzanie).
;   Debug   : ht_d_stage (0 ok, 1 disk_init, 2 plik), ht_d_code (kod bledu), ht_d_ms, rozmiar i suma strumienia.
; ----------------------------------------------------------------------
ht_pack_load:
        clr.b   ht_pack_ok
        clr.b   ht_mus_on
        jsr     disk_init
        tst.l   d0
        beq.s   .dok
        ifd     DEBUG
        move.w  #1,ht_d_stage
        move.l  d0,ht_d_code
        endc
        jmp     disk_motor_off          ; blad: silnik stop jak w hacktro bez muzyki (ogon: rts disk_motor_off wraca do wolajacego)
.dok:   lea     ht_asset_list(pc),a0
        moveq   #HT_LIST_COUNT,d0
        suba.l  a1,a1                   ; bez paska postepu
        jsr     assets_load_list
        move.l  d0,d2                   ; kod (0 / ujemny)
        jsr     disk_motor_off          ; po odczycie (tez przy bledzie) silnik stop; disk_spinup ustawiony
        tst.l   d2
        beq.s   .lok
        ifd     DEBUG
        move.w  #2,ht_d_stage
        move.l  d2,ht_d_code
        endc
        rts
.lok:   st      ht_pack_ok
        ifd     DEBUG
        move.l  asset_total_lines,d0    ; czas odczytu pakietu (linie 64 us -> ms)
        lsl.l   #3,d0
        moveq   #125,d1
        jsr     udiv32
        move.l  d0,ht_d_ms
        lea     asset_ptr,a2
        movea.l ASSET_HTMUS*4(a2),a0    ; strumien: naglowek (ramki, ramka petli), rozmiar i suma kontrolna
        move.w  SPM_FRAMES(a0),ht_d_frames
        move.w  SPM_LOOPFRAME(a0),ht_d_loop
        move.l  asset_size+ASSET_HTMUS*4,d0
        move.l  d0,ht_d_size
        jsr     disk_sum_rol
        move.l  d0,ht_d_sum
        endc
        rts

        ifnd    HT_NOMUSIC
; ----------------------------------------------------------------------
; ht_music_start - start utworu z pakietu hacktro (po udanym ht_pack_load)
;   Wejscie : a6 = CUSTOM (zalozone)   Wyjscie: ht_mus_on = $ff gdy muzyka gra
;   Niszczy : d0-d2/a0-a2 (d3-d7/a3-a5 nietkniete)
;   Algorytm: bank audio (wspolny audio_bank z frame.s: zero dodatkowej pamieci) -> audio_init -> zdarzenie MUSIC 4 (audio_events) -> hak VERTB =
;             audio_tick. Blad audio_init = hacktro bez muzyki.
;   Debug   : ht_d_stage = 3 (audio_init), ht_d_code (kod bledu).
; ----------------------------------------------------------------------
ht_music_start:
        lea     asset_ptr,a2
        lea     audio_bank,a0
        move.l  ASSET_HTWAVES*4(a2),AB_WAVES(a0)
        move.l  ASSET_HTWTAB*4(a2),AB_WTAB(a0)
        clr.l   AB_SFX(a0)              ; bez efektow
        moveq   #AB_NMUSIC_MAX-1,d0
        lea     AB_MUSIC(a0),a1
.cm:    clr.l   (a1)+                   ; wszystkie pozycje banku puste (frame_init wypelni je ponownie)
        dbf     d0,.cm
        move.l  ASSET_HTMUS*4(a2),AB_MUSIC+HT_MUSIC_NR*4(a0)   ; AB_MUSIC indeksowany numerem SMS: SMS $04 = Scrap Brain Zone
        clr.l   AB_MUSTAB(a0)           ; tablica music_tab zniknela
        jsr     audio_init              ; a0 = bank; d0 != 0 = blad krytyczny (DMA audio nie wystartowal)
        tst.l   d0
        beq.s   .aok
        ifd     DEBUG
        move.w  #3,ht_d_stage
        move.l  d0,ht_d_code
        endc
        rts
.aok:   lea     ht_ev(pc),a0
        jsr     audio_events            ; MUSIC 4 -> music_start (strumien .spm, glosy AUD0-2)
        moveq   #IRQH_VERTB,d0
        ifd     DEBUG
        lea     ht_vblank(pc),a0        ; licznik ramek muzyki + audio_tick
        else
        lea     audio_tick,a0
        endc
        jsr     irq_set_hook
        move.l  vbl_count,ht_bstart     ; nastepny VBlank = ramka 0 utworu
        st      ht_mus_on
        rts
        endc

        ifd     DEBUG
        ifnd    HT_NOMUSIC
; ----------------------------------------------------------------------
; ht_vblank - (debug) hak VERTB hacktro: zlicza ramki muzyki i wola audio_tick (a6 = CUSTOM; niszczy d0-d1/a0-a1)
; ----------------------------------------------------------------------
ht_vblank:
        addq.l  #1,ht_d_ticks
        jmp     audio_tick              ; ogon: rts audio_tick wraca do irq_l3
        endc
        endc

; ----------------------------------------------------------------------
; ht_music_stop - cisza i sprzatanie po pakiecie hacktro (wolane na wyjsciu; bezpieczne tez bez muzyki, po bledzie i z HT_NOMUSIC)
;   Wejscie : a6 = CUSTOM (zalozone)   Niszczy: d0-d1/a0-a1
;   Algorytm: hak VERTB zdjety (0 = irq_rts), glosnosc 0 na 4 kanalach, DMA audio wylaczone (DMACON clr) - dopiero potem pule
;             (fale Chip, dane, grafika) zajety obszar jest zerowany, a wskazniki wracaja na baze (assets_pools_reset), a wpisy asset_ptr/asset_size
;             pakietu zerowane. Pozniejsze audio_init (frame_init) startuje od zera (dwukrotna inicjalizacja jest bezpieczna).
;             PO tej procedurze ht_gfxp wskazuje zerowana pamiec: nic juz z niej nie rysujemy.
; ----------------------------------------------------------------------
ht_music_stop:
        clr.l   ht_gfxp                 ; grafika znika razem z pula
        tst.b   ht_mus_on
        beq.s   .pools
        moveq   #IRQH_VERTB,d0
        suba.l  a0,a0
        jsr     irq_set_hook            ; hak z powrotem na irq_rts (zapis atomowy; ewentualne biezace audio_tick doszlo do konca)
        ifd     DEBUG
        lea     aud_vars,a0
        move.w  AV_LOOPS(a0),ht_d_loops ; (tylko z AUD_STATS) przejscia przez punkt petli
        move.b  AV_ERRS(a0),ht_d_errs
        move.b  AV_CUR(a0),ht_d_cur
        endc
        moveq   #0,d0
        move.w  d0,AUD0+AUD_VOL(a6)
        move.w  d0,AUD1+AUD_VOL(a6)
        move.w  d0,AUD2+AUD_VOL(a6)
        move.w  d0,AUD3+AUD_VOL(a6)
        move.w  #DMAF_AUDIO,DMACON(a6)  ; SET/CLR = 0: wylacz DMA 4 kanalow (kanaly graja do konca slowa i milkna)
        clr.b   ht_mus_on
.pools: jsr     assets_pools_reset      ; pule: wskazniki na baze, zajety obszar [baza, wskaznik) wyzerowany (po bledzie odczytu dane za wskaznikiem puli nie sa czyszczone)
        lea     ht_asset_list(pc),a0    ; wpisy asset_ptr/asset_size pakietu zerowane (adresy w pulach juz niewazne)
        moveq   #HT_LIST_COUNT-1,d1
.ca:    moveq   #0,d0
        move.b  (a0)+,d0                ; id pliku
        addq.l  #1,a0                   ; pomin numer puli
        lsl.w   #2,d0
        lea     asset_ptr,a1
        clr.l   0(a1,d0.w)
        lea     asset_size,a1
        clr.l   0(a1,d0.w)
        dbf     d1,.ca
        rts

        ifd     DEBUG
        ifnd    HT_NOMUSIC
; ----------------------------------------------------------------------
; ht_music_log - (debug) wiersz "HTMUS ..." po wyjsciu z hacktro; niszczy d0-d1/a0-a1
;   HTMUS load=<etap: 0 ok, 1 disk_init, 2 plik, 3 audio_init> code=<kod> files=<plikow> ms=<czas odczytu> bytes=<rozmiar .spm>
;   frames=<ramek strumienia> loop=<ramka petli> sum=<suma rol.l strumienia> ticks=<odegranych ramek muzyki> [loops=<przejsc przez petle>]
;   errs=<zdarzenia odrzucone> cur=<numer muzyki SMS>
; ----------------------------------------------------------------------
ht_music_log:
        lea     t_mus(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_d_stage,d0
        bsr     dbg_dec32
        lea     t_mcode(pc),a0
        bsr     dbg_puts
        move.l  ht_d_code,d0
        neg.l   d0                      ; kody bledow plikow sa ujemne (assets), disk_init/audio_init dodatnie: pokazuje |kod|
        bpl.s   .cp
        neg.l   d0
.cp:    bsr     dbg_dec32
        lea     t_mfiles(pc),a0
        bsr     dbg_puts
        moveq   #HT_LIST_COUNT,d0
        bsr     dbg_dec32
        lea     t_mms(pc),a0
        bsr     dbg_puts
        move.l  ht_d_ms,d0
        bsr     dbg_dec32
        lea     t_mbytes(pc),a0
        bsr     dbg_puts
        move.l  ht_d_size,d0
        bsr     dbg_dec32
        lea     t_mframes(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_d_frames,d0
        bsr     dbg_dec32
        lea     t_mloop(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_d_loop,d0
        bsr     dbg_dec32
        lea     t_msum(pc),a0
        bsr     dbg_puts
        move.l  ht_d_sum,d0
        bsr     dbg_hex32
        lea     t_mticks(pc),a0
        bsr     dbg_puts
        move.l  ht_d_ticks,d0
        bsr     dbg_dec32
        ifd     AUD_STATS
        lea     t_mloops(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.w  ht_d_loops,d0
        bsr     dbg_dec32
        endc
        lea     t_merrs(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.b  ht_d_errs,d0
        bsr     dbg_dec32
        lea     t_mcur(pc),a0
        bsr     dbg_puts
        moveq   #0,d0
        move.b  ht_d_cur,d0
        bsr     dbg_dec32
        bra     dbg_nl
        endc
        endc

; ----------------------------------------------------------------------
; ht_wait_vb - czeka na nastepny VBlank (vbl_count > ht_seen); wzorzec z frame_wait: SR = $2700, test, stop (atomowo)
;   Niszczy: d0-d1 (d0 = vbl_count)
; ----------------------------------------------------------------------
ht_wait_vb:
        move.l  ht_seen,d1
.w:     move.w  #SR_SUPER_NOINT,sr
        move.l  vbl_count,d0
        cmp.l   d1,d0
        bne.s   .go
        stop    #SR_SUPER
        bra.s   .w
.go:    move.w  #SR_SUPER,sr
        move.l  d0,ht_seen
        rts

; ----------------------------------------------------------------------
; ht_read_keys - stan sterowania jako maska (1 = wcisniete): b0 gora, b1 dol, b2 lewo, b3 prawo, b4 fire/Return/spacja
;   Wejscie : a6 = CUSTOM   Wyjscie: d2.w = maska   Niszczy: d0-d2
;   Joystick: input_poll (JOY1DAT, fire portu 2, aktywne zerem w input_snapshot) ; klawiatura: bitmapa in_key_down (input.s).
; ----------------------------------------------------------------------
HTKEY   macro                           ; \1 = kod klawisza, \2 = bit maski
        btst    #(\1)&7,in_key_down+((\1)>>3)
        beq.s   .nk\@
        bset    #\2,d2
.nk\@:
        endm

ht_read_keys:
        ifd     HACKTRO_SCRIPT
        bsr     ht_script_step          ; test: wejscie z tabeli zamiast sprzetu (pokrywa input_decode i bitmape klawiszy)
        move.w  ht_sc_joy,d0
        move.w  ht_sc_pra,d1
        move.w  #$ffff,d2               ; POTGOR: pin 9 wysoki (nie wcisniety)
        bsr     input_decode
        move.w  d0,input_snapshot
        else
        bsr     input_poll
        endc
        move.w  input_snapshot,d2
        not.w   d2
        andi.w  #$1f,d2                 ; b0 gora, b1 dol, b2 lewo, b3 prawo, b4 przycisk 1 (aktywne 1)
        HTKEY   HT_KEY_UP,0
        HTKEY   HT_KEY_DOWN,1
        HTKEY   HT_KEY_LEFT,2
        HTKEY   HT_KEY_RIGHT,3
        HTKEY   HT_KEY_RETURN,4
        HTKEY   HT_KEY_ENTER,4
        HTKEY   HT_KEY_SPACE,4
        rts

        ifd     HACKTRO_SCRIPT
; ----------------------------------------------------------------------
; ht_script_step - (test) stosuje wpisy tabeli ht_script o numerze ramki <= ht_frame: ustawia JOY1DAT/PRA i podaje klawisz do
;   input_kbd_byte (kod z bitem 7 = puszczenie; $FFFF = brak). Wpis {ramka.w, joy.w, pra.w, klawisz.w}, koniec = ramka $FFFF.
;   Wolane przy kazdym odczycie; wpis jest stosowany raz. Niszczy: d0-d1/a0-a1
; ----------------------------------------------------------------------
ht_script_step:
        movea.l ht_sc_ptr,a0
        move.l  a0,d0
        bne.s   .have
        lea     ht_script,a0
.have:  move.w  ht_frame,d1
.l:     move.w  (a0),d0
        cmp.w   #$ffff,d0
        beq.s   .out
        cmp.w   d1,d0
        bhi.s   .out
        move.w  2(a0),ht_sc_joy
        move.w  4(a0),ht_sc_pra
        move.w  6(a0),d0
        cmp.w   #$ffff,d0
        beq.s   .nk
        movem.l d1/a0,-(sp)
        bsr     input_kbd_byte
        movem.l (sp)+,d1/a0
.nk:    addq.l  #8,a0
        bra.s   .l
.out:   move.l  a0,ht_sc_ptr
        rts
ht_script:
        include "ht_script.i"
        dc.w    $ffff,0,0,0
        endc

; ----------------------------------------------------------------------
; ht_input - jeden krok sterowania (po VBlanku): zbocza przyciskow -> zmiana wyboru / wartosci / start
;   Wyjscie : d0.w = 1 gdy start (fire/Return/spacja), inaczej 0   Niszczy: d0-d3/a0-a1
; ----------------------------------------------------------------------
ht_input:
        bsr     ht_read_keys            ; d2 = stan
        move.w  ht_prev,d3
        move.w  d2,ht_prev
        not.w   d3
        and.w   d2,d3                   ; d3 = zbocza (nowo wcisniete)
        btst    #4,d3
        bne.s   .start
        btst    #0,d3
        beq.s   .nu
        moveq   #-1,d0
        bsr     ht_sel_move
.nu:    btst    #1,d3
        beq.s   .nd
        moveq   #1,d0
        bsr     ht_sel_move
.nd:    btst    #2,d3
        beq.s   .nl
        moveq   #-1,d0
        bsr     ht_val_change
.nl:    btst    #3,d3
        beq.s   .nr
        moveq   #1,d0
        bsr     ht_val_change
.nr:    moveq   #0,d0
        rts
.start: moveq   #1,d0
        rts

; ----------------------------------------------------------------------
; ht_sel_move - zmiana zaznaczonej pozycji o d0.b (+1 / -1, zawijanie); stara i nowa pozycja trafiaja do ht_dirty
;   Niszczy: d0-d1/a0-a1 (d2-d4 zachowane)
; ----------------------------------------------------------------------
ht_sel_move:
        movem.l d2-d4,-(sp)
        moveq   #0,d3
        move.b  ht_sel,d3
        move.b  d3,d4                   ; d4 = stara pozycja (ht_draw_item zachowuje d3-d6)
        add.b   d0,d3
        bpl.s   .a
        moveq   #HT_NITEMS-1,d3
.a:     cmp.b   #HT_NITEMS,d3
        blo.s   .b
        moveq   #0,d3
.b:     move.b  d3,ht_sel
        moveq   #0,d0
        bset    d3,d0                   ; (przerysowanie nowej i starej pozycji odlozone do ht_redraw)
        bset    d4,d0
        or.b    d0,ht_dirty
        movem.l (sp)+,d2-d4
        rts

; ----------------------------------------------------------------------
; ht_redraw - przerysowanie pozycji menu oznaczonych w ht_dirty (b0 = INFINITE LIVES, b1 = START AT)
;   Bitmapa menu jest czytana przez DMA az do linii HT_SAFELINE (pozycje menu: wiersze 129-152 = linie 173-196), wiec przerysowanie czeka na
;   wiazke (odczyt VPOSR, synchronizacja z rastrem) i rysuje NAJWYZEJ JEDNA pozycje na ramke (pozostale bity ht_dirty czekaja na nastepna ramke).
;   Brak rozdarcia obrazu.   Niszczy: d0-d3/a0-a1
; ----------------------------------------------------------------------
ht_redraw:
        tst.b   ht_dirty
        beq.s   .rts
.w:     move.l  VPOSR(a6),d0
        lsr.l   #8,d0
        andi.w  #$1ff,d0                ; linia 0-312
        cmp.w   #HT_SAFELINE,d0
        blo.s   .w
        moveq   #0,d3
.i:     btst    d3,ht_dirty
        bne.s   .d
        addq.w  #1,d3
        cmp.w   #HT_NITEMS,d3
        blo.s   .i
        clr.b   ht_dirty                ; (nie powinno sie zdarzyc: bity spoza tabeli)
        rts
.d:     bclr    d3,ht_dirty             ; najwyzej JEDNA pozycja na ramke; reszta w nastepnej ramce
        bsr     ht_draw_item
.rts:   rts

; ----------------------------------------------------------------------
; ht_val_change - zmiana wartosci zaznaczonej pozycji o d0.b (+1 / -1): INFINITE LIVES = przelaczenie, START = poziom (zawijanie)
;   Niszczy: d0-d1/a0-a1 (d2-d3 zachowane)
; ----------------------------------------------------------------------
ht_val_change:
        movem.l d2-d3,-(sp)
        moveq   #0,d3
        move.b  ht_sel,d3
        bne.s   .lvl
        eori.b  #1,trainer_inf
        bra.s   .draw
.lvl:   move.b  trainer_level,d1
        moveq   #HT_LVL_COUNT-1,d2      ; najwyzej tyle prob: pozycje bez aktu na dyskietce sa pomijane
.t:     add.b   d0,d1
        bpl.s   .a
        moveq   #HT_LVL_COUNT-1,d1
.a:     cmp.b   #HT_LVL_COUNT,d1
        blo.s   .b
        moveq   #0,d1
.b:     bsr     ht_lvl_ok
        dbne    d2,.t                   ; Z = 1 (brak aktu) i licznik > 0: nastepna pozycja
        beq.s   .draw                   ; (wszystkie brak: bez zmiany nie jest mozliwe - GHZ1 jest zawsze; zostaje pozycja)
.s:     move.b  d1,trainer_level
.draw:  moveq   #0,d0
        bset    d3,d0
        or.b    d0,ht_dirty             ; przerysowanie odlozone do ht_redraw
        movem.l (sp)+,d2-d3
        rts

; ----------------------------------------------------------------------
; ht_update - praca po VBlanku (etap 1): przygotowanie NIEWIDOCZNEJ listy Coppera i zestawu sprite'ow, potem COP1LC
;   Niszczy: d0-d7/a0-a3 (rejestry wolajacego nie sa tu trzymane)
;   Algorytm: 1. ht_cur przelaczany: ht_cur = lista wyswietlana w tej ramce, edytujemy druga; 2. gwiazdy: nowe pozycje x w zestawie sprite'ow
;             edytowanej listy (stan x we wspolnej tablicy ht_sx, wiec oba zestawy dostaja pozycje biezacej ramki); 3. scroller: faza i slowo
;             okna (2 px na ramke), co 8 ramek nowy znak do pierscienia; 4. skok: wysokosc z tablicy ht_boing; 5. ogon listy (ht_build_tail);
;             6. COP1LC = edytowana lista (bez strobe: Copper przejmie ja od nastepnego VBlanku; ta lista nie jest teraz wyswietlana).
;   Koszt   : gwiazdy 3 x 62 x ok. 110 cykli, scroller i ogon ok. 3 000 cykli; pomiar: log "l1max".
; ----------------------------------------------------------------------
ht_update:
        ; --- 1. wybor edytowanej listy i zestawu sprite'ow ---
        move.b  ht_cur,d0
        eori.b  #1,d0
        move.b  d0,ht_cur               ; ht_cur = lista, ktora bedzie wyswietlana po tym VBlanku (edytowana teraz)
        lea     ht_cop0,a4
        lea     ht_spr0,a5
        tst.b   d0
        beq.s   .ls
        lea     ht_cop1,a4
        lea     ht_spr1,a5
.ls:    ; --- 2. gwiazdy (a5 = zestaw sprite'ow edytowanej listy) ---
        moveq   #-1,d6                  ; maska predkosci: pelna
        bsr     ht_stars
        bsr.s   ht_port_grad            ; plywajacy gradient podpisu w edytowanej liscie
        ; --- 3. scroller: faza, slowo okna, nowy znak ---
        move.w  ht_sc_px,d0
        addq.w  #HT_SCRSPEED,d0
        cmp.w   #16,d0
        blo.s   .px
        moveq   #0,d0
        move.w  ht_sc_w,d1
        addq.w  #1,d1
        cmp.w   #HT_NCOLS,d1
        blo.s   .w
        moveq   #0,d1
.w:     move.w  d1,ht_sc_w
        move.w  d0,ht_sc_px
        bsr     ht_draw_char            ; nowy znak w kolumnie (w + 21) mod 22 (poza oknem); a4/a5/d6 nietkniete
        bra.s   .bo
.px:    move.w  d0,ht_sc_px
        ; --- 4. skok: wysokosc z tablicy (32 ramki = akcent utworu, bez postoju na ziemi) ---
.bo:    move.l  vbl_count,d1            ; faza z zegara ramek, nie z licznika petli: zgubiona ramka nie rozjezdza skoku z muzyka
        sub.l   ht_bstart,d1            ; ramki od startu utworu; edytowana lista bedzie widoczna w nastepnej ramce utworu (= ta roznica)
        subi.w  #HT_BEAT_OFS,d1
        andi.w  #HT_BOING_N-1,d1        ; 0 = uderzenie o ziemie = akcent utworu
        lea     ht_boing(pc),a0
        moveq   #0,d0
        move.b  0(a0,d1.w),d0           ; h = 0..40
        ; --- 5. ogon listy ---
        lea     HT_STATICSZ(a4),a0
        bsr     ht_build_tail           ; d0 = h
        ; --- 6. publikacja: od nastepnego VBlanku Copper czyta te liste ---
        move.l  a4,COP1LCH(a6)          ; (bez COPJMP1)
        rts

; ----------------------------------------------------------------------
; ht_port_grad - plywajacy gradient na literach podpisu portu: 18 wartosci COLOR02 w liscie Coppera
;   Wejscie : a4 = edytowana lista (nie wyswietlana)   Niszczy: d0/a0-a1
;   Algorytm: faza = (ht_frame / 2) mod 64, czyli gradient plynie 1 linie w gore co 2 ramki (cykl 2,56 s).
;   Koszt   : ok. 18 x 30 cykli.
; ----------------------------------------------------------------------
ht_port_grad:
        move.w  ht_frame,d0
        andi.w  #$7e,d0                 ; (ht_frame / 2 mod 64) * 2 = przesuniecie w slowach
        lea     ht_pgrad(pc),a0
        adda.w  d0,a0
        lea     HT_PGRAD_OFS+6(a4),a1   ; wartosc MOVE: WAIT (4 B) + numer rejestru (2 B)
        moveq   #HT_PGRAD_N-1,d0
.l:     move.w  (a0)+,(a1)
        addq.l  #8,a1
        dbf     d0,.l
        rts

; ----------------------------------------------------------------------
; ht_stars - nowe pozycje x gwiazd w zestawie sprite'ow (3 warstwy)
;   Wejscie : a5 = zestaw sprite'ow (ht_spr0 / ht_spr1), d6.w = $FFFF (ruch) albo 0 (tylko zapis pozycji, bez ruchu: inicjalizacja)
;   Niszczy : d0-d5/d7/a0-a1 (a4-a5/d6 zachowane)
;   Algorytm: stan = x sprzetowe (HT_HWMIN..HT_HWMIN+335) w ht_sx[warstwa][gwiazda]; x -= predkosc (2/4/6), przy x < HT_HWMIN dodaj 336.
;             POS bajt mlodszy = x >> 1, CTL bajt mlodszy = (SV8/EV8: 0 dla gwiazd 0-52, 6 dla 53-61) | (x & 1). Bit x & 0 wychodzi z LSR do X,
;             wiec ADDX zlozy go z baza bez rozgalezienia: d1 = baza + 0 + X. Reszta slow sprite'a (VSTART/VSTOP, dane) jest staticzna.
;   Koszt   : ok. 110 cykli na gwiazde (3 x 62 gwiazdy).
; ----------------------------------------------------------------------
ht_stars:
        lea     ht_sx,a0
        movea.l a5,a1
        moveq   #0,d5                   ; stale zero dla ADDX
        moveq   #2,d3                   ; predkosc warstwy (2, 4, 6)
        moveq   #3-1,d7                 ; warstwy
.layer: move.w  d3,d4
        and.w   d6,d4                   ; d4 = krok (0 przy inicjalizacji)
        moveq   #0,d2                   ; baza CTL bez V8 (gwiazdy 0-52)
        move.w  #HT_NSTAR1-1,d0
        bsr.s   .run
        moveq   #6,d2                   ; SV8 | EV8
        move.w  #HT_NSTAR2-1,d0
        bsr.s   .run
        addq.l  #4,a1                   ; terminator warstwy
        addq.w  #2,d3
        dbf     d7,.layer
        rts
.run:   move.w  (a0),d1                 ; x sprzetowe
        sub.w   d4,d1
        cmp.w   #HT_HWMIN,d1
        bhs.s   .nw
        add.w   #HT_HWSPAN,d1           ; zawiniecie
.nw:    move.w  d1,(a0)+
        lsr.w   #1,d1                   ; X = C = x & 1
        move.b  d1,1(a1)                ; POS: HSTART[8:1]
        move.b  d2,d1
        addx.b  d5,d1                   ; baza + X
        move.b  d1,3(a1)                ; CTL: V8 | HSTART[0]
        addq.l  #HT_STAR_SZ,a1
        dbf     d0,.run
        rts

; ----------------------------------------------------------------------
; ht_stars_init - dane sprite'ow gwiazd w obu zestawach (VSTART/VSTOP, piksel) i poczatkowy stan x
;   Niszczy: d0-d7/a0-a2 (a6 nietkniete)
;   Algorytm: gwiazda i warstwy L: VSTART = 44 + 4 i + b (b = bit z generatora LCG: odstep >= 3 linie, zawsze pusta linia miedzy gwiazdami;
;             gwiazdy 0-52 maja VSTART <= 253, 53-61 >= 256: VSTART = 255 nie wystepuje, wiec V8 jest stale w grupie); VSTOP = VSTART + 1
;             (gwiazda = 1 linia). DATA = $8000 (1 px; warstwa 2: $C000, 2 px), DATB = 0 -> kolor 1 pary (COLOR17/21/25). Terminator = 2 zerowe slowa.
;             x poczatkowe = 120 + (los * 336) >> 16. Na koncu ht_stars (bez ruchu) wpisuje x do obu zestawow.
; ----------------------------------------------------------------------
ht_stars_init:
        lea     ht_sx,a2
        move.w  #$1d3b,d4               ; ziarno LCG
        lea     ht_spr0,a0
        moveq   #3-1,d7                 ; warstwy
.layer: move.w  #$8000,d5               ; dane piksela: 1 px (warstwy 0-1)
        tst.w   d7
        bne.s   .nd
        move.w  #$c000,d5               ; warstwa 2 (jasna): 2 px
.nd:
        moveq   #0,d3                   ; numer gwiazdy
.star:  mulu    #25173,d4               ; LCG 16-bit: x = x * 25173 + 13849
        add.w   #13849,d4
        move.w  d4,d0
        lsr.w   #8,d0
        and.w   #1,d0                   ; b (jitter)
        move.w  d3,d1
        lsl.w   #2,d1
        add.w   d0,d1
        add.w   #HT_FIRST_LINE,d1       ; d1 = VSTART
        move.w  d1,d2
        addq.w  #1,d2                   ; VSTOP
        move.w  d1,d0
        lsl.w   #8,d0                   ; POS: VSTART[7:0] w starszym bajcie (HSTART ustawia ht_stars)
        move.w  d0,(a0)
        move.w  d2,d0
        lsl.w   #8,d0                   ; CTL starszy bajt = VSTOP[7:0]
        cmp.w   #256,d1
        blo.s   .v8
        ori.w   #6,d0                   ; SV8 i EV8 (gwiazdy 53-61: VSTART i VSTOP >= 256)
.v8:    move.w  d0,2(a0)
        move.w  d5,4(a0)                ; DATA
        clr.w   6(a0)                   ; DATB
        ; x poczatkowe
        mulu    #25173,d4
        add.w   #13849,d4
        move.w  d4,d0
        mulu    #HT_HWSPAN,d0
        swap    d0                      ; (los * 336) >> 16 = 0..335
        add.w   #HT_HWMIN,d0
        move.w  d0,(a2)+
        lea     HT_STAR_SZ(a0),a0
        addq.w  #1,d3
        cmp.w   #HT_NSTARS,d3
        blo     .star
        clr.l   (a0)+                   ; terminator warstwy
        dbf     d7,.layer
        ; zestaw 1 = kopia zestawu 0 (dane statyczne), potem pozycje x do obu zestawow bez ruchu
        lea     ht_spr0,a0
        lea     ht_spr1,a1
        move.w  #HT_SPR_SET/4-1,d0
.cp:    move.l  (a0)+,(a1)+
        dbf     d0,.cp
        moveq   #0,d6
        lea     ht_spr0,a5
        bsr     ht_stars
        lea     ht_spr1,a5
        bra     ht_stars

; ----------------------------------------------------------------------
; ht_draw_char - dorysowanie nastepnego znaku tekstu do pierscienia scrollera
;   Wejscie : ht_sc_w = slowo okna; ht_msgp = wskaznik tekstu (0 = poczatek)   Niszczy: d0-d2/a0-a2 (a4-a5/d6 zachowane)
;   Algorytm: kolumna c = (w + 21) mod 22 (poza oknem 21 slow), glif (znak - 32) z htgfx: 16 slow planu 1, 16 slow planu 2; kazde slowo
;             trafia do obu kopii wiersza (offset 2c i 2c + 44) obu planow pierscienia. Znak poza 32-100 = spacja. Bez grafiki (blad pakietu) nic.
; ----------------------------------------------------------------------
ht_draw_char:
        move.l  ht_gfxp,d0
        beq.s   .out
        movea.l ht_msgp,a0
        move.l  a0,d1
        bne.s   .have
        lea     scroll_msg(pc),a0
.have:  moveq   #0,d1
        move.b  (a0)+,d1
        bne.s   .ok
        lea     scroll_msg(pc),a0       ; koniec tekstu: od poczatku
        move.b  (a0)+,d1
.ok:    move.l  a0,ht_msgp
        subi.w  #32,d1
        cmp.w   #HT_GFX_N,d1
        blo.s   .g
        moveq   #0,d1                   ; spacja
.g:     lsl.w   #6,d1                   ; * 64 B na glif
        movea.l d0,a1
        adda.w  d1,a1                   ; a1 = glif
        move.w  ht_sc_w,d0
        addi.w  #HT_NCOLS-1,d0          ; w + 21
        cmp.w   #HT_NCOLS,d0
        blo.s   .c
        subi.w  #HT_NCOLS,d0
.c:     add.w   d0,d0                   ; bajt kolumny
        lea     ht_ring,a2
        adda.w  d0,a2                   ; plan 1, kolumna c
        moveq   #HT_FONTH-1,d2
.r:     move.w  (a1)+,d1                ; slowo planu 1 wiersza
        move.w  d1,(a2)
        move.w  d1,44(a2)
        move.w  30(a1),d1               ; slowo planu 2 tego wiersza (a1 juz za slowem planu 1: +32 - 2)
        move.w  d1,HT_RING_PLANE(a2)
        move.w  d1,HT_RING_PLANE+44(a2)
        lea     HT_RING_LINE(a2),a2
        dbf     d2,.r
.out:   rts

; ----------------------------------------------------------------------
; ht_cwait - WAIT Coppera na wiersz d1.w (x = 1) w a0; przed pierwszym WAIT-em do linii >= 256 wstawia raz WAIT $FFDF,$FFFE
;   Wejscie : a0 = cel, d1.w = wiersz ekranu, d7.b = flaga "po zawinieciu" (0 na poczatku listy)
;   Wyjscie : a0 za instrukcja(ami), d7 zaktualizowane   Niszczy: d1
; ----------------------------------------------------------------------
ht_cwait:
        addi.w  #HT_FIRST_LINE,d1       ; linia rastra
        cmp.w   #256,d1
        blo.s   .w
        tst.b   d7
        bne.s   .sub
        st      d7
        move.w  #$ffdf,(a0)+
        move.w  #$fffe,(a0)+
.sub:   subi.w  #256,d1
.w:     lsl.w   #8,d1
        ori.w   #1,d1                   ; x = 1
        move.w  d1,(a0)+
        move.w  #$fffe,(a0)+
        rts

CMV     macro                           ; MOVE Coppera: rejestr \1, wartosc \2 (stala)
        move.w  #\1,(a0)+
        move.w  #\2,(a0)+
        endm
PTRMV    macro                           ; dwa MOVE-y Coppera: \1 = rejestr starszy (np. BPL1PTH), \2 = mlodszy, d3.l = adres (niszczy starsza polowke: swap)
        move.w  #\1,(a0)+
        swap    d3
        move.w  d3,(a0)+
        move.w  #\2,(a0)+
        swap    d3
        move.w  d3,(a0)+
        endm
CMVD    macro                           ; MOVE Coppera: rejestr \1, wartosc z (a1)+ (tablica kolorow)
        move.w  #\1,(a0)+
        move.w  (a1)+,(a0)+
        endm

; ----------------------------------------------------------------------
; ht_build_tail - ogon listy: strefa scrollera (wiersze 196-251) dla skoku o wysokosci h
;   Wejscie : a0 = poczatek ogona (lista + HT_STATICSZ), d0.w = wysokosc skoku h (0-40); ht_sc_w, ht_sc_px, ht_gfxp
;   Niszczy : d0-d5/d7/a0-a1 (a4-a6 nietkniete)
;   Algorytm: ft = 236 - h = pierwszy wiersz fontu. E0 (gdy ft > 196): WAIT 196, 1 plan, wskaznik na pusty wiersz, modulo -42. E1: WAIT ft,
;             potem 8 MOVE przed pobieraniem ($30): BPLCON0 (2 plany), BPLCON1, BPL1MOD/BPL2MOD = 46 (88 - 42), wskazniki planow = pierscien + 2 w;
;             COLOR01-03 gradientu w KAZDEJ z 16 linii fontu (WAIT x = 1 + 3 MOVE). E2 (gdy ft + 16 < 252): znow 1 plan, pusty wiersz, modulo -42.
;             Koniec: WAIT $FFFF,$FFFE. Bez grafiki (ht_gfxp = 0): tylko E0 (strefa pusta). Maks. ok. 336 B (HT_TAILMAX).
; ----------------------------------------------------------------------
ht_build_tail:
        moveq   #0,d7                   ; flaga zawiniecia WAIT-ow (linia 256)
        move.w  #HT_ZONE0+HT_JUMPH,d2
        sub.w   d0,d2                   ; d2 = ft
        tst.l   ht_gfxp
        bne.s   .f
        move.w  #HT_ROWS,d2             ; brak grafiki: font nie wystapi
.f:     cmp.w   #HT_ZONE0,d2
        bls.s   .e1                     ; ft = 196: strefa zaczyna sie od fontu
        move.w  #HT_ZONE0,d1            ; --- E0: pusta strefa od wiersza 196 ---
        bsr     ht_cwait
        CMV     BPLCON0,(1<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        move.l  #ht_blank,d3
        PTRMV    BPL1PTH,BPL1PTL
        CMV     BPL1MOD,-HT_STRIDE
.e1:    cmp.w   #HT_ROWS,d2
        bhs     .end
        move.w  d2,d1                   ; --- E1: font od wiersza ft ---
        bsr     ht_cwait
        CMV     BPLCON0,(2<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        move.w  #15,d4
        sub.w   ht_sc_px,d4             ; opoznienie = 15 - faza (ruch tekstu w lewo)
        move.w  d4,d5
        lsl.w   #4,d5
        or.w    d5,d4                   ; oba nibble'e (playfield 1 i 2)
        move.w  #BPLCON1,(a0)+
        move.w  d4,(a0)+
        CMV     BPL1MOD,HT_RING_LINE-HT_STRIDE
        CMV     BPL2MOD,HT_RING_LINE-HT_STRIDE
        move.w  ht_sc_w,d4
        add.w   d4,d4                   ; przesuniecie w bajtach (parzyste)
        lea     ht_ring,a1
        adda.w  d4,a1
        move.l  a1,d3
        PTRMV    BPL1PTH,BPL1PTL
        lea     HT_RING_PLANE(a1),a1
        move.l  a1,d3
        PTRMV    BPL2PTH,BPL2PTL
        lea     ht_fcol(pc),a1
        CMVD    COLOR01
        CMVD    COLOR02
        CMVD    COLOR03
        moveq   #1,d4                   ; kolejne linie fontu: k = 1..15
.row:   move.w  d2,d1
        add.w   d4,d1
        bsr     ht_cwait
        CMVD    COLOR01
        CMVD    COLOR02
        CMVD    COLOR03
        addq.w  #1,d4
        cmp.w   #HT_FONTH,d4
        blo.s   .row
        move.w  d2,d1                   ; --- E2: pusta strefa pod fontem ---
        add.w   #HT_FONTH,d1
        cmp.w   #HT_ROWS,d1
        bhs.s   .end
        bsr     ht_cwait
        CMV     BPLCON0,(1<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        move.l  #ht_blank,d3
        PTRMV    BPL1PTH,BPL1PTL
        CMV     BPL1MOD,-HT_STRIDE
.end:   move.w  #$ffff,(a0)+            ; koniec listy
        move.w  #$fffe,(a0)+
        rts

; ----------------------------------------------------------------------
; ht_build_lists - obie listy Coppera: czesc statyczna (ht_build_static do listy 0, kopia do listy 1 z poprawionymi wskaznikami sprite'ow) i ogon h = 0
;   Niszczy: d0-d7/a0-a4
; ----------------------------------------------------------------------
ht_build_lists:
        lea     ht_cop0,a0
        lea     ht_spr0,a5
        bsr     ht_build_static
        lea     ht_cop0,a0              ; kopia czesci statycznej do listy 1
        lea     ht_cop1,a1
        move.w  #HT_STATICSZ/4-1,d0
.cp:    move.l  (a0)+,(a1)+
        dbf     d0,.cp
        lea     ht_cop1,a0
        lea     ht_spr1,a5
        bsr     ht_set_sprptr           ; wskazniki sprite'ow 0, 2, 4 -> zestaw 1
        moveq   #0,d0                   ; ogon obu list: h = 0
        lea     ht_cop0+HT_STATICSZ,a0
        bsr     ht_build_tail
        moveq   #0,d0
        lea     ht_cop1+HT_STATICSZ,a0
        bra     ht_build_tail

; ----------------------------------------------------------------------
; ht_set_sprptr - wskazniki sprite'ow gwiazd (0, 2, 4 = warstwy 0-2) w pierwszych 16 MOVE listy
;   Wejscie : a0 = lista, a5 = zestaw sprite'ow   Niszczy: d0-d2/a1
; ----------------------------------------------------------------------
ht_set_sprptr:
        move.l  a5,d0
        moveq   #3-1,d2
        movea.l a0,a1
.l:     swap    d0
        move.w  d0,2(a1)                ; SPRnPTH (wartosc)
        swap    d0
        move.w  d0,6(a1)                ; SPRnPTL
        lea     16(a1),a1               ; co 2 sprite'y (8 B na sprite'a)
        addi.l  #HT_SPR_LAYER,d0
        dbf     d2,.l
        rts

; ----------------------------------------------------------------------
; ht_build_static - czesc statyczna listy Coppera (HT_STATICSZ B): wskazniki sprite'ow, ustawienia ekranu, paleta logo i kolory tekstow
;   Wejscie : a0 = lista, a5 = zestaw sprite'ow listy   Niszczy: d0-d7/a0-a4
;   Zawartosc: 16 MOVE wskaznikow sprite'ow (0, 2, 4 = gwiazdy, reszta pusty sprite), BPLCON0 (4 plany), BPLCON1/2, okno, DDF, modulo 0,
;             wskazniki 4 planow, paleta COLOR00-15 (z htgfx + 4416; bez grafiki same zera), kolory gwiazd (COLOR17/21/25);
;             wiersz 72: BPLCON0 2 plany + kolory tekstow COLOR01-03, potem co 16 wierszy COLOR01 (gradient menu).
; ----------------------------------------------------------------------
ht_build_static:
        movea.l a0,a4                   ; a4 = poczatek listy
        moveq   #8-1,d0
        move.w  #SPR0PTH,d1
.sp:    move.w  d1,(a0)+                ; 8 par SPRxPTH/L (wartosci wpisze platform_sprites_copper)
        clr.w   (a0)+
        addq.w  #2,d1
        move.w  d1,(a0)+
        clr.w   (a0)+
        addq.w  #2,d1
        dbf     d0,.sp
        movea.l a4,a0
        bsr     platform_sprites_copper ; adres pustego sprite'a (niszczy d0-d1/a0)
        movea.l a4,a0
        bsr     ht_set_sprptr           ; gwiazdy: sprite'y 0, 2, 4
        lea     64(a4),a0
        CMV     BPLCON0,(4<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        CMV     BPLCON1,0
        CMV     BPLCON2,0               ; sprite'y za planami
        CMV     DIWSTRT,STD_DIWSTRT
        CMV     DIWSTOP,HT_DIWSTOP
        CMV     DDFSTRT,HT_DDFSTRT
        CMV     DDFSTOP,STD_DDFSTOP
        CMV     BPL1MOD,0
        CMV     BPL2MOD,0
        move.l  #ht_p1,d3
        PTRMV    BPL1PTH,BPL1PTL
        move.l  #ht_p2,d3
        PTRMV    BPL2PTH,BPL2PTL
        move.l  #ht_p3,d3
        PTRMV    BPL3PTH,BPL3PTL
        move.l  #ht_p4,d3
        PTRMV    BPL4PTH,BPL4PTL
        move.l  ht_gfxp,d0              ; paleta logo COLOR00-15 z htgfx (bez grafiki: czern)
        lea     ht_pal0(pc),a3
        tst.l   d0
        beq.s   .np
        movea.l d0,a3
        adda.w  #HT_PAL_OFF,a3
.np:    move.w  #COLOR00,d2
        moveq   #16-1,d0
.pc:    move.w  d2,(a0)+
        move.w  (a3)+,(a0)+
        addq.w  #2,d2
        dbf     d0,.pc
        CMV     COLOR17,$0335           ; gwiazdy: ciemna, srednia, jasna
        CMV     COLOR21,$0779
        CMV     COLOR25,$0eef
        moveq   #0,d7
        move.w  #HT_LOGO_ROWS,d1        ; wiersz 72: koniec logo - 2 plany, kolory tekstow
        bsr     ht_cwait
        CMV     BPLCON0,(2<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
        lea     ht_c1tab(pc),a1
        CMVD    COLOR01
        CMV     COLOR02,$0fd3
        CMV     COLOR03,$0fff
        move.w  #HT_LOGO_ROWS+16,d1     ; wiersz 88: kolejny stopien COLOR01
        bsr     ht_cwait
        CMVD    COLOR01
        move.w  #HT_Y_PORT1,d2          ; podpis portu: COLOR02 w kazdej z 18 linii (wartosci wpisuje ht_port_grad)
        moveq   #HT_PGRAD_N-1,d4
.pg:    move.w  d2,d1
        bsr     ht_cwait
        CMV     COLOR02,$0fd3
        addq.w  #1,d2
        dbf     d4,.pg
        move.w  d2,d1                   ; wiersz 114: staly COLOR02 menu i stopien COLOR01 (z wiersza 104: w podpisie nieuzywany)
        bsr     ht_cwait
        CMV     COLOR02,$0fd3
        CMVD    COLOR01
        move.w  #HT_LOGO_ROWS+3*16,d2
        moveq   #5-1,d4
.bd:    move.w  d2,d1
        bsr     ht_cwait
        CMVD    COLOR01
        addi.w  #16,d2
        dbf     d4,.bd
        rts

; ----------------------------------------------------------------------
; ht_init_gfx - wskaznik grafiki htgfx (tylko po udanym odczycie calego pakietu i zgodnym rozmiarze zasobu) i kopia logo do planow 1-4
;   Niszczy: d0-d3/a0-a3
;   Algorytm: logo 192 x 64 x 4 plany (24 B x 64 na plan, offset 4448) -> wiersze 8-71 planow od bajtu 2 + 8 (x = 64 px; sciezka 42 B, 2 bajty zapasu z lewej).
; ----------------------------------------------------------------------
ht_init_gfx:
        clr.l   ht_gfxp
        tst.b   ht_pack_ok
        beq.s   .out
        move.l  asset_ptr+ASSET_HTGFX*4,d0
        beq.s   .out
        cmp.l   #HT_GFX_TOTAL,asset_size+ASSET_HTGFX*4 ; kontrola rozmiaru zasobu przed kopiowaniem (inny uklad = bez grafiki: menu 8x8)
        bne.s   .out
        move.l  d0,ht_gfxp
        movea.l d0,a0
        adda.w  #HT_LOGO_OFF,a0         ; logo: plan 1, 2, 3, 4 (po 1536 B)
        lea     ht_p1+HT_LOGO_Y*HT_STRIDE+2+HT_LOGO_X,a1
        bsr.s   .plane
        lea     ht_p2+HT_LOGO_Y*HT_STRIDE+2+HT_LOGO_X,a1
        bsr.s   .plane
        lea     ht_p3+HT_LOGO_Y*HT_STRIDE+2+HT_LOGO_X,a1
        bsr.s   .plane
        lea     ht_p4+HT_LOGO_Y*HT_STRIDE+2+HT_LOGO_X,a1
.plane: moveq   #HT_LOGO_H-1,d1
.row:   moveq   #HT_LOGO_BPR/4-1,d0
.w:     move.l  (a0)+,(a1)+             ; 24 B wiersza logo (a0 parzysty: pula i offsety parzyste)
        dbf     d0,.w
        lea     HT_STRIDE-HT_LOGO_BPR(a1),a1 ; nastepny wiersz planu (sciezka 42 B)
        dbf     d1,.row
.out:   rts

; ----------------------------------------------------------------------
; ht_blink_step - miganie napisu "PRESS FIRE" co 32 ramki (przerysowanie tylko przy zmianie fazy)   Niszczy: d0-d2/a0-a1
; ----------------------------------------------------------------------
ht_blink_step:
        move.w  ht_frame,d0
        lsr.w   #5,d0
        andi.b  #1,d0
        cmp.b   ht_blink,d0
        beq.s   .rts
        move.b  d0,ht_blink
        tst.b   d0
        bne.s   .hide
        lea     s_prompt(pc),a0
        move.w  #HT_Y_PROMPT,d1
        moveq   #3,d2
        bra     ht_print_c
.hide:  move.w  #HT_Y_PROMPT,d1
        moveq   #8,d0
        bra     ht_clr
.rts:   rts

; ----------------------------------------------------------------------
; ht_glyph - adres glifu znaku w foncie 8x8
;   Wejscie : d0.b = znak (32..100; poza zakresem = spacja; BEZ zamiany malych liter na wielkie)
;   Wyjscie : a0 = 8 bajtow glifu (bit 7 = lewy piksel)   Niszczy: d0
; ----------------------------------------------------------------------
ht_glyph:
        andi.w  #$ff,d0
        subi.w  #32,d0                  ; < 32 -> ujemne, czyli >= HT_FONT_N bez znaku: spacja
        cmp.w   #HT_FONT_N,d0
        blo.s   .ok
        moveq   #0,d0                   ; spacja
.ok:    lsl.w   #3,d0
        lea     ht_font(pc),a0
        adda.w  d0,a0
        rts

; ----------------------------------------------------------------------
; ht_print - napis (komorki 8x8) do bitmapy menu (bez skalowania)
;   Wejscie : a0 = napis (0 na koncu), d0.w = kolumna (bajt, 0..39), d1.w = wiersz (linia), d2.b = kolor 1..3
;             (bit 0 = plan 1, bit 1 = plan 2: kolor 1 / 2 / 3)
;   Niszczy : d0-d2/a0-a1 (d3-d4/a2-a3 zachowane)
; ----------------------------------------------------------------------
ht_print:
        movem.l d3-d4/a2-a3,-(sp)
        mulu    #HT_STRIDE,d1
        andi.l  #$ffff,d0
        add.l   d1,d0
        addq.l  #2,d0                   ; 2 bajty zapasu z lewej (zapas przewijania DDFSTRT = $30)
        movea.l a0,a2
        lea     ht_p1,a1
        adda.l  d0,a1                   ; a1 = plan 1
        lea     HT_PLANE_SZ(a1),a3      ; a3 = plan 2
.c:     moveq   #0,d0
        move.b  (a2)+,d0
        beq.s   .d
        bsr     ht_glyph                ; a0 = glif
        moveq   #0,d4                   ; przesuniecie wiersza
        moveq   #8-1,d3
.r:     move.b  (a0)+,d0
        btst    #0,d2
        beq.s   .n1
        move.b  d0,0(a1,d4.w)
.n1:    btst    #1,d2
        beq.s   .n2
        move.b  d0,0(a3,d4.w)
.n2:    addi.w  #HT_STRIDE,d4
        dbf     d3,.r
        addq.l  #1,a1
        addq.l  #1,a3
        bra.s   .c
.d:     movem.l (sp)+,d3-d4/a2-a3
        rts

; ----------------------------------------------------------------------
; ht_print_c - napis wysrodkowany w poziomie (40 kolumn)
;   Wejscie : a0 = napis, d1.w = wiersz, d2.b = kolor 1..3   Niszczy: d0-d2/a0-a1
; ----------------------------------------------------------------------
ht_print_c:
        movea.l a0,a1
.l:     tst.b   (a1)+
        bne.s   .l
        move.l  a1,d0
        sub.l   a0,d0
        subq.w  #1,d0                   ; d0 = dlugosc napisu
        neg.w   d0
        addi.w  #40,d0
        lsr.w   #1,d0                   ; (40 - dlugosc) / 2
        bra     ht_print

; ----------------------------------------------------------------------
; ht_clr - czysci d0.w wierszy (linii) bitmapy menu w obu planach od linii d1.w
;   Niszczy: d0-d2/a0-a1
; ----------------------------------------------------------------------
ht_clr:
        mulu    #HT_STRIDE,d1
        lea     ht_p1,a0
        adda.l  d1,a0
        lea     HT_PLANE_SZ(a0),a1
        mulu    #HT_STRIDE/2,d0
        subq.w  #1,d0
        moveq   #0,d2
.l:     move.w  d2,(a0)+
        move.w  d2,(a1)+
        dbf     d0,.l
        rts

; ----------------------------------------------------------------------
; ht_draw_static - stale napisy ekranu (poza logo i menu): (c) 1991 SEGA, podpis portu, instrukcja klawiszy
;   Niszczy: d0-d2/a0-a1
; ----------------------------------------------------------------------
ht_draw_static:
        lea     s_copy(pc),a0
        move.w  #HT_Y_COPY,d1
        moveq   #3,d2
        bsr     ht_print_c
        lea     s_port1(pc),a0
        move.w  #HT_Y_PORT1,d1
        moveq   #2,d2
        bsr     ht_print_c
        lea     s_port2(pc),a0
        move.w  #HT_Y_PORT2,d1
        moveq   #2,d2
        bsr     ht_print_c
        lea     s_help1(pc),a0
        move.w  #HT_Y_HELP1,d1
        moveq   #1,d2
        bra     ht_print_c

; ----------------------------------------------------------------------
; ht_draw_item - rysuje pozycje menu d3.w (0 = INFINITE LIVES, 1 = START AT); zaznaczona: marker i kolor 3
;   Wejscie : d3.w = pozycja   Niszczy: d0-d2/a0-a1 (d3 zachowane; d4-d6 uzywane i zachowane)
; ----------------------------------------------------------------------
ht_draw_item:
        movem.l d3-d6/a2,-(sp)
        move.w  d3,d4
        lsl.w   #4,d4                   ; * HT_Y_ITEMSTEP (16)
        addi.w  #HT_Y_ITEM0,d4          ; d4 = linia pozycji
        move.w  d4,d1
        moveq   #8,d0
        bsr     ht_clr
        moveq   #1,d5                   ; kolor etykiety
        moveq   #2,d6                   ; kolor wartosci
        cmp.b   ht_sel,d3
        bne.s   .ns
        moveq   #3,d5
        moveq   #3,d6
        lea     s_mark(pc),a0
        moveq   #3,d0
        move.w  d4,d1
        moveq   #3,d2
        bsr     ht_print
.ns:    tst.w   d3
        bne.s   .lvl
        lea     s_lives(pc),a0
        moveq   #5,d0
        move.w  d4,d1
        move.b  d5,d2
        bsr     ht_print
        lea     s_off(pc),a0
        tst.b   trainer_inf
        beq.s   .v
        lea     s_on(pc),a0
.v:     moveq   #21,d0
        move.w  d4,d1
        move.b  d6,d2
        bsr     ht_print
        bra.s   .out
.lvl:   lea     s_start(pc),a0
        moveq   #5,d0
        move.w  d4,d1
        move.b  d5,d2
        bsr     ht_print
        bsr     trainer_get_level       ; a0 = nazwa poziomu
        lea     ht_vbuf,a2
        ifgt    HT_LVL_COUNT-1
        move.b  #'<',(a2)+              ; kilka poziomow: strzalki mowia, ze lewo/prawo zmienia wartosc
        else
        move.b  #' ',(a2)+
        endc
        move.b  #' ',(a2)+
.cp:    move.b  (a0)+,d0
        beq.s   .cd
        move.b  d0,(a2)+
        bra.s   .cp
.cd:    ifgt    HT_LVL_COUNT-1
        move.b  #' ',(a2)+
        move.b  #'>',(a2)+
        endc
        clr.b   (a2)
        lea     ht_vbuf,a0
        moveq   #21,d0
        move.w  d4,d1
        move.b  d6,d2
        bsr     ht_print
.out:   movem.l (sp)+,d3-d6/a2
        rts

; ----------------------------------------------------------------------
; Dane stale (w sekcji kodu: adresowanie wzgledne PC)
; ----------------------------------------------------------------------
; skok "boing": h = 4 H x (1 - x), x = t / 30, H = 40: h(t) = 160 t (30 - t) / 900 (zaokraglone); 30 ramek, bez postoju na ziemi (jak crk_bnc w SonicA8)
HT_BT   set     0
ht_boing:
        rept    HT_BOING_N
        dc.b    (4*HT_JUMPH*HT_BT*(HT_BOING_N-HT_BT)+HT_BOING_N*HT_BOING_N/2)/(HT_BOING_N*HT_BOING_N)
HT_BT   set     HT_BT+1
        endr
        even
ht_c1tab:       dc.w $05af,$06bf,$07cf,$08df,$09ef,$0aff,$0bff,$0cff ; COLOR01 (tekst) co 16 wierszy od wiersza 72
; plywajacy gradient podpisu portu (COLOR02): cykl 64 linii + 18 powtorzonych, zeby okno 18 linii nie wymagalo zawijania
ht_pgrad:
        dc.w    $56f,$57f,$67f,$68f,$79f,$7af,$8af,$8bf
        dc.w    $8cf,$9df,$9df,$adf,$bef,$bef,$cef,$def
        dc.w    $eff,$eff,$fff,$ffe,$ffc,$ffb,$ffa,$fe8
        dc.w    $fe7,$fe6,$fe4,$fe3,$fe3,$fd2,$fd2,$fc2
        dc.w    $fc1,$fc1,$fb1,$fb1,$fa0,$fa0,$fa0,$f90
        dc.w    $f91,$f81,$f81,$f81,$f71,$f72,$f72,$f62
        dc.w    $f63,$e64,$e65,$d66,$d57,$c58,$c59,$c5a
        dc.w    $b5b,$a5b,$a5c,$95c,$85d,$76d,$76e,$66e
        dc.w    $56f,$57f,$67f,$68f,$79f,$7af,$8af,$8bf
        dc.w    $8cf,$9df,$9df,$adf,$bef,$bef,$cef,$def
        dc.w    $eff,$eff
ht_pal0:        dcb.w 16,0                      ; paleta zastepcza (brak grafiki)
; gradient fontu scrollera w 16 liniach: {COLOR01 = 1/3, COLOR02 = 2/3, COLOR03 = pelny}; stopy FONT_GRAD_STOPS z tools/gen_htgfx.py
ht_fcol:
        dc.w    $113,$127,$23a
        dc.w    $114,$237,$34b
        dc.w    $124,$338,$45c
        dc.w    $224,$349,$56d
        dc.w    $333,$666,$999
        dc.w    $551,$993,$ee4
        dc.w    $551,$a92,$fe3
        dc.w    $551,$a92,$fe3
        dc.w    $551,$a92,$fe3
        dc.w    $541,$a81,$fc2
        dc.w    $540,$a71,$fb1
        dc.w    $530,$a60,$f90
        dc.w    $530,$950,$e80
        dc.w    $520,$950,$e70
        dc.w    $520,$950,$e70
        dc.w    $520,$950,$e70

; Teksty menu: kody 96-99 = strzalki gora/dol/lewo/prawo, 100 = (c)
s_copy:   dc.b 100,' 1991 SEGA',0
s_port1:  dc.b 'SONIC AMI500 - A FAN-MADE PORT',0
s_port2:  dc.b 'FOR THE AMIGA 500 BY MADNESS77, 2026',0
s_help1:  dc.b 'JOY 2 / KEYS: ',96,97,' SELECT  ',98,99,' CHANGE',0
s_prompt: dc.b 'PRESS FIRE OR RETURN TO PLAY',0
s_mark:   dc.b '>',0
s_lives:  dc.b 'INFINITE LIVES',0
s_start:  dc.b 'START AT',0
s_on:     dc.b '< ON  >',0
s_off:    dc.b '< OFF >',0
        ifd     DEBUG
t_hdr:    dc.b 'HACKTRO frames=',0
t_l1:     dc.b ' l1max=',0
t_late1:  dc.b ' late1=',0
t_lmax:   dc.b ' lmax=',0
t_late2:  dc.b ' late2=',0
t_wk:     dc.b ' wkmax=',0
t_l1abs:  dc.b ' l1abs=',0
t_mus:    dc.b 'HTMUS load=',0
t_mcode:  dc.b ' code=',0
t_mfiles: dc.b ' files=',0
t_mms:    dc.b ' ms=',0
t_mbytes: dc.b ' bytes=',0
t_mframes: dc.b ' frames=',0
t_mloop:  dc.b ' loop=',0
t_msum:   dc.b ' sum=',0
t_mticks: dc.b ' ticks=',0
t_mloops: dc.b ' loops=',0
t_merrs:  dc.b ' errs=',0
t_mcur:   dc.b ' cur=',0
        endc
        even
ht_font:
        include "platform/hackfont.i"
ht_font_end:
HT_FONT_N       equ (ht_font_end-ht_font)/8     ; liczba glifow fontu 8x8 (69)
HT_FONT_BYTES   equ HT_GFX_N*64                       ; font scrollera w htgfx: 69 glifow x 64 B (kontrakt: docs/plan-hacktro.md)

        endc                            ; koniec wersji z ekranem

        section data,data
        even
trainer_inf:    dc.b    0               ; 1 = nieskonczone zycia
trainer_level:  dc.b    0               ; indeks w ht_lvl_tab
trainer_saves:  dc.w    0               ; licznik zyc oddanych przez hak frame.s
        ifnd    HT_SKIP
ht_sel:         dc.b    0               ; zaznaczona pozycja menu
ht_blink:       dc.b    $ff
ht_dirty:       dc.b    0               ; pozycje menu do przerysowania (bity)
ht_cur:         dc.b    0               ; lista Coppera wyswietlana / ostatnio opublikowana (0 / 1)
ht_pack_ok:     dc.b    0               ; $ff = pakiet hacktro wczytany w calosci
                even
ht_prev:        dc.w    0               ; poprzedni stan sterowania
ht_frame:       dc.w    0
ht_sc_px:       dc.w    0               ; faza przewijania w slowie (0, 2, ..., 14 px)
ht_sc_w:        dc.w    0               ; slowo okna pierscienia (0-21)
ht_bstart:      dc.l    0               ; vbl_count w chwili startu utworu (faza skoku)
ht_seen:        dc.l    0
ht_gfxp:        dc.l    0               ; htgfx w puli (0 = brak lub po ht_music_stop)
ht_msgp:        dc.l    0               ; biezacy znak tekstu scrollera (0 = poczatek)
        ifd     DEBUG
ht_lastvb:      dc.l    0               ; vbl_count przy poprzednim obudzeniu
ht_t0:          dc.l    0
ht_l1max:       dc.l    0
ht_lmax:        dc.l    0
ht_late1:       dc.w    0
ht_late2:       dc.w    0
ht_wk:          dc.l    0               ; linia rastra przy obudzeniu w biezacej ramce
ht_wkmax:       dc.l    0               ; maks. linia obudzenia (po ISR VERTB)
ht_l1abs:       dc.l    0               ; maks. linia absolutna konca etapu 1
ht_d_code:      dc.l    0               ; HTMUS: kod bledu etapu
ht_d_ms:        dc.l    0               ; czas odczytu pakietu [ms]
ht_d_size:      dc.l    0               ; rozmiar strumienia .spm
ht_d_sum:       dc.l    0               ; suma rol.l strumienia
ht_d_ticks:     dc.l    0               ; odegrane ramki muzyki (wywolania audio_tick z haka)
ht_d_stage:     dc.w    0               ; 0 ok, 1 disk_init, 2 plik, 3 audio_init
ht_d_frames:    dc.w    0               ; ramek w strumieniu (naglowek .spm)
ht_d_loop:      dc.w    0               ; ramka petli (naglowek .spm)
ht_d_loops:     dc.w    0               ; przejscia przez petle (AUD_STATS)
ht_d_errs:      dc.b    0
ht_d_cur:       dc.b    0
        endc
ht_mus_on:      dc.b    0               ; $ff = muzyka hacktro gra (hak VERTB zainstalowany)
        even
ht_fexit:       dc.w    0               ; numer ramki wyjscia (log)
        ifd     HACKTRO_SCRIPT
ht_sc_ptr:      dc.l    0
ht_sc_joy:      dc.w    0               ; biezacy JOY1DAT skryptu
ht_sc_pra:      dc.w    $00ff           ; biezacy bajt CIA-A PRA skryptu (fire = bit 7 = 0)
        endc

        section bss,bss
        even
ht_sx:          ds.w    3*HT_NSTARS     ; stan x gwiazd (x sprzetowe)
ht_vbuf:        ds.b    48
        endc
