; =====================================================================
; screens.s - ekrany przejsciowe: wynik aktu, game over, czarny ekran, paleta (wygaszanie), cyfry wyniku (WP-P9)
;
; Kontrakt z rdzeniem (flow.s, tally.s): rs_screen 1 = czarny ekran, 2 = wynik aktu, 3 = game over, 4 = wynik etapu specjalnego,
; 5 = kontynuacja (E1M); tlo statyczne po stronie platformy; cyfry to drawables kind 2 art 0 w rs_main (kind.b, art.b, id.w = kafel
; $80+2n, x.w, y.w; x, y = SUROWE wartosci tablicy sprite'ow SMS, wiersz ekranu = y + 1); x DOWOLNE 0-248 (E1M: cyfra odliczania
; kontynuacji lezy na x = $94 = 148, niewyrownanym do bajtu: rysowana z przesunieciem na dwa bajty); palete (takze wygaszanie) liczy
; rdzen w rs_palette (32 B SMS --BBGGRR). Ikony (szmaragdy na ekranach wyniku, kontynuacje na ekranie 5) to kafle tla: screen_icons.
;
; Mechanizm: ekran statyczny to obraz 256x192 w ukladzie bufora przewijanego (plik scr_score.bin / scr_over.bin, 34 560 B).
; Obraz trafia do bufora TYLNEGO display.s (ladowanie z dysku prosto tam: load_asset(id, screen_back_buf, ...) albo screen_load_mem),
; lista Coppera budowana przez display_build_list (camX = camY = 0), publikacja synchroniczna (czeka na VBlank), potem czysta
; kopia tla do bufora, ktory przestal byc wyswietlany (z niej odtwarzane sa komorki cyfr). Cyfry (sprite'y SMS, kolory 16-31 =
; plan 4 + wartosc piksela w planach 0-3) rysuje CPU wprost w buforze wyswietlanym: tylko roznice wzgledem poprzedniej listy.
; HUD (sprite'y) jest na tych ekranach ukryty (SMS czysci tablice sprite'ow: clear_sprite_table w update_signpost_timer 00:1FE0 i
; w run_game_over_screen); screen_leave przywraca.
;
; API (a6 = CUSTOM nie jest wymagane; ABI: d2-d7/a2-a6 zachowane):
;   screens_init     a0 = sms2ami.bin (64 slowa), a1 = hud.bin (glify 64 B)         niszczy d0-d1/a0
;   screen_back_buf  -> a0 = BUF bufora tylnego (cel ladowania obrazu); niewazni oba bufory przewijane   niszczy d0/a0
;   screen_load_zx0  a0 = strumien ZX0 (trzymany spakowany w pamieci ogolnej) -> rozpakowanie do bufora tylnego  niszczy d0-d1/a0-a1
;   screen_load_mem  a0 = obraz 34 560 B w dowolnej pamieci -> kopia do bufora tylnego (testy; gra laduje z dysku)  niszczy d0-d1/a0-a1
;   screen_show      d0.b = rs_screen (1-5); 2-5: obraz juz w buforze tylnym          niszczy d0-d1/a0-a1
;   screen_icons     d0.b = rs_screen, d1.b = liczba ikon (szmaragdy / kontynuacje), a1 = icons.bin; rysuje ikony 16x16 w buforze TYLNYM   niszczy d0-d1/a0-a1
;   screen_palette   a0 = rs_palette (32 B SMS) -> paleta Amigi (display_set_palette)  niszczy d0-d1/a0-a1
;   screen_digits    a0 = rs_main, d0.b = rs_n_main -> rysowanie roznic cyfr          niszczy d0-d1/a0-a1
;   screen_leave     powrot do poziomu: HUD, listy Coppera i bufory przewijane do przebudowy   niszczy d0-d1/a0-a1
;   E8 (ekrany zakonczenia gry, rs_screen 6-8; docs/pelna-gra.md par. 2.13):
;   screen_end_init  a0 = end_gfx.bin (strumien ZX0) -> rozpakowanie do bufora scroll_clean (Chip, na ekranach nieuzywany), wskazniki danych   niszczy d0-d1/a0-a1
;   screen_end_stage d0.b = etap wyniku koncowego (rs_end_stage): dopisuje nakladki (ramki, naglowki) do obu buforow   niszczy d0-d1/a0-a1
;   screen_end_char  d0.w = kolumna, d1.w = wiersz komorki mapy nazw, d2.b = kafel napisow (rs_end_txt_*)           niszczy d0-d1/a0-a1
;   screen_end_scroll  przewiniecie okna napisow: 9 wierszy x 10 komorek (kolumny 18-27, wiersze 11-19 -> 10-18)   niszczy d0-d1/a0-a1
;   screen_digits obsluguje tez: kind 1 (mapa sprite'ow napisow, id = adres SMS ciagu kafli w obrazie ROM), kind 2 art 2 (szmaragd $5C/$5E: blitter,
;   z limitem 8 sprite'ow na linie SMS) - patrz scr_emeralds.
; Wymaga: display.s, hud.s (hud_hide/hud_show). Pracuje w petli glownej (nie z ISR); screen_show czeka na VBlank (stop).
; =====================================================================

        include "render.i"
        include "gen/assets.i"
        include "hud.i"
        include "macros.i"

        xref    disp_back_sb, disp_front_sb, disp_back_list, disp_front_list, disp_ready
        xref    display_build_list, display_set_palette, display_sprites_changed
        xref    hud_show, blitq_drain, zx0_decompress, scroll_invalidate, display_set_planes, scroll_clean, rom_a4
        xdef    screens_init, screen_back_buf, screen_load_mem, screen_load_zx0, screen_show, screen_palette, screen_digits, screen_leave
        xdef    scr_skipped, screen_icons
        xdef    screen_end_init, screen_end_stage, screen_end_char, screen_end_scroll, scr_end_ready

SCR_MAXDIG      equ 48          ; maks. wpisow listy glifow (cyfry, sprite'y napisow; rs_main: 40 wpisow, mapa napisow rozwija sie do <= 9 glifow)
SCR_EMAX        equ 8           ; maks. szmaragdow (2 sprite'y 8x16) na ekranie konca (obrot: 6)
SCR_EN_ENTRY    equ 10          ; wpis szmaragdu: x.w, y.w, obecne polowy.w (b0 lewa $5C, b1 prawa $5E), widocznosc wierszy lewej.w, prawej.w (b r = wiersz r)
SCR_EMER_ROWS   equ 16
SCR_GLYPH2      equ $100        ; bit w numerze glifu: zestaw 2 (glify sprite'ow napisow z end_gfx.bin), numer w mlodszym bajcie
SCR_ICON_MAX    equ 8           ; maks. liczba ikon w wierszu (8 ikon x 2 kolumny: kolumny 7..23 przy srodku 11, 12..28 przy 16)
SCR_ICON_BYTES  equ 160         ; ikona 16x16 w icons.bin: 16 wierszy x 5 planow x 2 B
SCR_ENTRY       equ 6           ; wpis listy cyfr: x.w, y.w, glif.w

        section code,code

; ----------------------------------------------------------------------
; screens_init - zapamietanie tablicy kolorow i glifow
;   Wejscie : a0 = sms2ami.bin (64 slowa $0RGB), a1 = hud.bin (25 glifow po 64 B)
;   Niszczy : d0-d1/a0
; ----------------------------------------------------------------------
screens_init:
        move.l  a0,scr_sms2ami
        move.l  a1,scr_glyphs
        moveq   #0,d0
        move.w  d0,scr_old_n
        move.w  d0,scr_skipped
        move.w  d0,scr_en_oldn
        move.w  d0,scr_en_cnt
        move.w  d0,scr_dirty
        move.w  d0,scr_end_ready
        move.b  d0,scr_end_stage
        rts

; ----------------------------------------------------------------------
; screen_back_buf - adres BUF bufora tylnego display.s (tu laduje sie obraz ekranu); oba bufory przewijane przestaja byc wazne
;   Wyjscie : a0 = BUF   Niszczy: d0/a0
; ----------------------------------------------------------------------
screen_back_buf:
        bsr     scroll_invalidate
        movea.l disp_back_sb,a0
        movea.l SB_BASE(a0),a0
        rts

; ----------------------------------------------------------------------
; scr_sync - czeka na koniec blittera i oproznia kolejke blitow (CPU zaraz pisze do buforow); zachowuje a6
;   Niszczy : d0-d1/a0-a1
; ----------------------------------------------------------------------
scr_sync:
        move.l  a6,-(sp)
        lea     CUSTOM,a6
        bsr     blitq_drain
        movea.l (sp)+,a6
        rts

; ----------------------------------------------------------------------
; screen_load_mem - kopiuje obraz ekranu z pamieci do bufora tylnego
;   Wejscie : a0 = 34 560 B (parzysty adres)   Niszczy: d0-d1/a0-a1
;   Koszt   : 1080 x (8 x 20 + 10) = 184 tys. cykli (ok. 1,3 ramki; jednorazowo przy wejsciu na ekran)
; ----------------------------------------------------------------------
screen_load_mem:
        move.l  a0,-(sp)
        bsr     scr_sync
        bsr     screen_back_buf
        movea.l a0,a1
        movea.l (sp)+,a0
        move.w  #SCR_IMG_SIZE/32-1,d1
.c:     rept    8
        move.l  (a0)+,(a1)+
        endr
        dbf     d1,.c
        rts

; ----------------------------------------------------------------------
; screen_load_zx0 - rozpakowuje obraz ekranu (strumien ZX0, trzymany spakowany w pamieci ogolnej) wprost do bufora tylnego
;   Wejscie : a0 = strumien ZX0 (dowolny adres)   Niszczy: d0-d1/a0-a1
;   Koszt   : ok. 34 560 B x ~25-70 cykli (zalezy od mieszanki literalow i dopasowan; tlo ekranu to glownie dlugie dopasowania)
;             - patrz pomiar w docs/plan-platforma.md par. 16
; ----------------------------------------------------------------------
screen_load_zx0:
        move.l  a0,-(sp)
        bsr     scr_sync
        bsr     screen_back_buf
        movea.l a0,a1
        movea.l (sp)+,a0
        bra     zx0_decompress

; ----------------------------------------------------------------------
; screen_show - wyswietla ekran: lista Coppera (camX = camY = 0), publikacja, czysta kopia tla, HUD ukryty
;   Wejscie : d0.b = 1 czarny ekran (0 planow), 2 wynik, 3 game over, 4 wynik etapu, 5 kontynuacja (obraz juz w buforze tylnym)
;   Wyjscie : ekran wyswietlany; lista cyfr pusta (screen_digits rysuje pierwszy zestaw)
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a6)
;   Algorytm: hud_show(0) + odswiezenie wskaznikow sprite'ow; oba SB niewazne; display_build_list(lista tylna, BUF tylny, 0, 0);
;             display_set_planes(5 albo 0 dla czarnego ekranu) przed budowa listy; disp_ready = 1 i czekanie na VBlank (display_vblank zamienia role);
;             potem kopia obrazu z wyswietlanego do nowego bufora tylnego = czyste tlo do odtwarzania komorek cyfr.
;   Koszt   : ok. 1,5 ramki (kopia 184 tys. cykli) + czekanie na VBlank
; ----------------------------------------------------------------------
screen_show:
        movem.l d2-d3,-(sp)
        move.b  d0,d2                   ; d2 = rs_screen
        bsr     scr_sync                ; blitter nie pisze juz do buforow
.pw:    tst.w   disp_ready              ; poprzednia publikacja musi byc zakonczona: VBlank nie zamieni wskaznikow w trakcie
        beq.s   .pr                     ; budowy listy
        stop    #SR_SUPER
        bra.s   .pw
.pr:    moveq   #0,d0
        bsr     hud_show                ; HUD ukryty (sprite'y: spr_null w listach)
        bsr     display_sprites_changed
        bsr     scroll_invalidate       ; bufory przewijane nie sa juz wazne
        moveq   #SCR_PLANES,d0          ; liczba planow listy: 5 (ekrany statyczne) albo 0 (czarny ekran, bez DMA planow)
        cmpi.b  #1,d2
        bne.s   .np
        moveq   #0,d0
.np:    bsr     display_set_planes      ; wpisywane przez display_build_list tylko do listy tylnej
        movea.l disp_back_sb,a0
        movea.l SB_BASE(a0),a1          ; BUF tylny (obraz juz tam jest)
        movea.l disp_back_list,a0
        moveq   #0,d0
        moveq   #0,d1
        bsr     display_build_list
        move.w  #1,disp_ready
.w:     tst.w   disp_ready              ; czekaj na publikacje przez display_vblank
        beq.s   .pub
        stop    #SR_SUPER
        bra.s   .w
.pub:   clr.w   scr_old_n               ; nic nie narysowane (cyfry dojda w screen_digits)
        clr.w   scr_en_oldn             ; szmaragdy: j.w.
        clr.w   scr_dirty
        clr.b   scr_end_stage           ; nakladki wyniku konca: obraz jest nowy (czysty)
        cmpi.b  #1,d2
        beq.s   .done                   ; czarny ekran: bez tla
        movea.l disp_front_sb,a0
        movea.l SB_BASE(a0),a0          ; wyswietlany = nowy obraz
        movea.l disp_back_sb,a1
        movea.l SB_BASE(a1),a1          ; tylny = czyste tlo
        move.w  #SCR_IMG_SIZE/32-1,d1
.cp:    rept    8
        move.l  (a0)+,(a1)+
        endr
        dbf     d1,.cp
.done:  movem.l (sp)+,d2-d3
        rts

; ----------------------------------------------------------------------
; screen_icons - ikony 16x16 (szmaragdy chaosu albo kontynuacje) w buforze TYLNYM (po screen_load_zx0, PRZED screen_show: screen_show kopiuje
;   obraz do czystego tla, wiec ikony trafiaja i do obrazu, i do tla odtwarzanego pod cyframi)
;   Wejscie : d0.b = rs_screen (2, 4 = szmaragdy: ikona 0, wiersz ekranu $14, srodek kolumna $10; 5 = kontynuacje: ikona 1, wiersz $0F, srodek $0B),
;             d1.b = liczba ikon (0 = nic; max SCR_ICON_MAX), a1 = icons.bin (2 x 160 B: ikona szmaragdu, ikona kontynuacji)
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a6)
;   Oryginal: draw_repeated_16x16_tile_string 00:16D9 (a = liczba, c = kolumna srodka, hl = dwa wiersze ikony): kolumna startowa = c - (n >> 1),
;             kazda ikona 2 kolumny kafli, tmp_00 = 0 (tlo bez priorytetu); wolane z 00:15B6 (szmaragdy, tylko gdy g_chaos_emeralds_collected != 0,
;             takze na ekranie wyniku zwyklego aktu) i 00:147A (kontynuacje: a = g_continues).
;   Algorytm: adres = BUF + wiersz * 8 * 180 + kolumna; dla 16 wierszy obrazu i 5 planow kopiuje 2 bajty ikony (kolumna ikony moze byc nieparzysta,
;             wiec dwa zapisy bajtowe); ikona n + 1 lezy 2 bajty dalej.
;   Koszt   : ok. 16 x 5 x (2 x 12 + ...) = ok. 3 tys. cykli na ikone (jednorazowo przy wejsciu na ekran)
; ----------------------------------------------------------------------
screen_icons:
        movem.l d2-d4/a2-a3,-(sp)
        andi.w  #$ff,d1
        beq.s   .out                    ; brak ikon
        cmpi.w  #SCR_ICON_MAX,d1
        bls.s   .nc
        moveq   #SCR_ICON_MAX,d1        ; zabezpieczenie: nie wiecej niz miesci sie w wierszu
.nc:    moveq   #20,d2                  ; wiersz ekranu szmaragdow $14
        moveq   #16,d3                  ; kolumna srodka $10
        cmpi.b  #5,d0
        bne.s   .em
        moveq   #15,d2                  ; kontynuacje: wiersz $0F, srodek kolumna $0B, ikona 1
        moveq   #11,d3
        lea     SCR_ICON_BYTES(a1),a1
.em:    move.w  d1,d4
        lsr.w   #1,d4
        sub.w   d4,d3                   ; d3 = kolumna pierwszej ikony = c - (n >> 1)
        mulu    #8*SCR_ROW_BYTES,d2     ; offset wiersza ekranu (wiersz kafli * 8 linii * 180)
        ext.l   d3
        add.l   d3,d2                   ; d2 = offset pierwszej ikony w buforze
        move.l  a1,-(sp)                ; ikona: screen_back_buf niszczy a0-a1
        bsr     screen_back_buf         ; a0 = BUF bufora tylnego
        movea.l (sp)+,a1
        adda.l  d2,a0
        movea.l a0,a2                   ; a2 = lewy gorny bajt biezacej ikony (kolejna 2 bajty dalej)
        subq.w  #1,d1                   ; licznik dbf (ikony)
.ico:   movea.l a2,a0                   ; a0 = wiersz obrazu
        movea.l a1,a3                   ; a3 = zrodlo ikony
        moveq   #16-1,d4
.row:   move.b  (a3)+,(a0)              ; plan 0: 2 bajty (kolumna ikony moze byc nieparzysta: zapisy bajtowe)
        move.b  (a3)+,1(a0)
        move.b  (a3)+,SCR_PLANE_STEP(a0)        ; plan 1
        move.b  (a3)+,SCR_PLANE_STEP+1(a0)
        move.b  (a3)+,2*SCR_PLANE_STEP(a0)      ; plan 2
        move.b  (a3)+,2*SCR_PLANE_STEP+1(a0)
        move.b  (a3)+,3*SCR_PLANE_STEP(a0)      ; plan 3
        move.b  (a3)+,3*SCR_PLANE_STEP+1(a0)
        move.b  (a3)+,4*SCR_PLANE_STEP(a0)      ; plan 4 (kafle tla maja kolory 0-15: zero)
        move.b  (a3)+,4*SCR_PLANE_STEP+1(a0)
        lea     SCR_ROW_BYTES(a0),a0
        dbf     d4,.row
        addq.l  #2,a2                   ; nastepna ikona: 2 kolumny kafli (16 px) w prawo
        dbf     d1,.ico
.out:   movem.l (sp)+,d2-d4/a2-a3
        rts

; ----------------------------------------------------------------------
; screen_leave - powrot do poziomu: HUD widoczny, bufory przewijane (A, B, czysty) niewazne = pelna przebudowa
;   Niszczy : d0-d1/a0-a1
; ----------------------------------------------------------------------
screen_leave:
        moveq   #1,d0
        bsr     hud_show
        bsr     display_sprites_changed
        bsr     scroll_invalidate       ; A, B i czysty: pelna przebudowa okna przy pierwszej ramce poziomu
        moveq   #SCR_PLANES,d0
        bsr     display_set_planes      ; tylko zmienna; lista tylna dostaje 5 planow przy nastepnej budowie
        clr.w   scr_old_n
        clr.w   scr_en_oldn
        clr.w   scr_dirty
        clr.w   scr_end_ready           ; dane zakonczenia (scroll_clean) przestaja byc wazne: poziom uzywa tego bufora
        rts                             ; listy NIE sa tu dotykane (wyswietlana jeszcze pokazuje ekran statyczny)

; ----------------------------------------------------------------------
; screen_palette - rs_palette (32 B SMS --BBGGRR) -> 32 slowa Amigi przez sms2ami -> display_set_palette
;   Wejscie : a0 = rs_palette   Niszczy: d0-d1/a0-a1
;   Koszt   : 32 x (move.b 8 + andi 8 + add 4 + move.w 14 + ...) ok. 1,6 tys. cykli
; ----------------------------------------------------------------------
screen_palette:
        move.l  a2,-(sp)
        movea.l scr_sms2ami,a1
        lea     scr_pal,a2
        moveq   #32-1,d1
.l:     moveq   #0,d0
        move.b  (a0)+,d0
        andi.w  #$3f,d0                 ; bity 6-7 ignorowane
        add.w   d0,d0
        move.w  (a1,d0.w),(a2)+         ; sms2ami[kolor]
        dbf     d1,.l
        lea     scr_pal,a0
        movea.l (sp)+,a2
        bra     display_set_palette     ; niszczy d0/a0/a1

; ----------------------------------------------------------------------
; screen_digits - rysuje roznice cyfr wzgledem poprzedniego wywolania
;   Wejscie : a0 = rs_main (drawables po 8 B), d0.b = rs_n_main
;   Niszczy : d0-d1/a0-a1 (zachowuje d2-d7/a2-a6)
;   Algorytm: z wpisow kind 2 (id parzyste $80..$B0, x 0-248) powstaje lista nowa (x, y, glif); wpisy zle
;             (inny kind, nieparzysty id, glif >= NGLYPHS, x > 248) sa pomijane i liczone w scr_skipped.
;             Przebieg 1: komorki starych wpisow, ktore zniknely albo zmienily sie, odtwarzane z czystego tla (bufor tylny).
;             Przebieg 2: nowe lub zmienione wpisy rysowane na wyswietlanym. Pozycje na liscie nie powtarzaja sie
;             (cyfry nie zachodza na siebie), wiec przebieg 1 nie zetrze niezmienionego wpisu.
;   Koszt   : bez zmian ok. 40 cykli na wpis; komorka ok. 2 tys. (odtworzenie) + ok. 3,2 tys. (rysowanie); pierwszy ekran
;             wyniku (ok. 25 cyfr) ok. 80 tys. cykli
; ----------------------------------------------------------------------
screen_digits:
        movem.l d2-d7/a2-a4,-(sp)
        movem.l d0/a0,-(sp)
        bsr     scr_sync                ; blitter nie pisze juz do buforow
        movem.l (sp)+,d0/a0
        andi.w  #$ff,d0
        lea     scr_new,a2
        moveq   #0,d7                   ; d7 = liczba wpisow nowych
        clr.w   scr_en_cnt              ; liczba szmaragdow na liscie nowej (E8)
        subq.w  #1,d0
        bmi     .parsed
        move.w  d0,d6
.parse: cmpi.b  #2,(a0)                 ; kind 2 = sprite'y wspolne (cyfry, szmaragd)
        beq.s   .k2
        cmpi.b  #1,(a0)                 ; kind 1 = mapa sprite'ow napisow (E8)
        beq     .k1
        bra.s   .bad
.k2:    cmpi.b  #2,1(a0)                ; art 2 = ikona: szmaragd konca ($5C lewa, $5E prawa polowa)
        beq     .emer
        move.w  2(a0),d1                ; id = kafel
        subi.w  #$80,d1
        bcs.s   .bad
        btst    #0,d1
        bne.s   .bad
        lsr.w   #1,d1                   ; glif = (kafel - $80) / 2
        cmpi.w  #NGLYPHS,d1
        bhs.s   .bad
        move.w  4(a0),d2                ; x (E1M: dowolne, niewyrownane rysuje scr_draw z przesunieciem na 2 bajty)
        cmpi.w  #248,d2
        bhi.s   .bad                    ; x + 8 px musi miescic sie w 256 px
        move.w  d2,(a2)+
        move.w  6(a0),(a2)+             ; y
        move.w  d1,(a2)+                ; glif
        addq.w  #1,d7
        cmpi.w  #SCR_MAXDIG,d7
        bhs     .parsed
        bra.s   .nx
.bad:   addq.w  #1,scr_skipped
.nx:    lea     8(a0),a0
        dbf     d6,.parse
        bra     .parsed
        ; --- szmaragd (kind 2 art 2): $5C = nowy wpis (x <= 239), $5E = prawa polowa wpisu poprzedniego (x + 8, ten sam y) ---
.emer:  move.w  2(a0),d1
        move.w  scr_en_cnt,d2
        cmpi.w  #$5C,d1
        bne.s   .emr
        cmpi.w  #SCR_EMAX,d2
        bhs.s   .bad
        move.w  4(a0),d1                ; x
        cmpi.w  #239,d1
        bhi.s   .bad                    ; ikona 16 px + przesuniecie musi miescic sie w slowach 0-16 wiersza
        lea     scr_en_new,a3
        mulu    #SCR_EN_ENTRY,d2        ; (mulu: raz na wpis, tylko ekran konca)
        adda.w  d2,a3
        move.w  d1,(a3)+                ; x
        move.w  6(a0),(a3)+             ; y
        move.w  #1,(a3)+                ; obecna lewa polowa
        clr.l   (a3)                    ; widocznosc (liczona w scr_emeralds)
        addq.w  #1,scr_en_cnt
        bra.s   .nx
.emr:   cmpi.w  #$5E,d1
        bne.s   .bad
        tst.w   d2
        beq.s   .bad                    ; prawa polowa bez lewej
        subq.w  #1,d2
        lea     scr_en_new,a3
        mulu    #SCR_EN_ENTRY,d2
        adda.w  d2,a3                   ; a3 = ostatni wpis
        cmpi.w  #1,4(a3)
        bne.s   .bad                    ; juz sparowany
        move.w  (a3),d2
        addq.w  #8,d2
        cmp.w   4(a0),d2
        bne.s   .bad                    ; x prawej = x lewej + 8
        move.w  2(a3),d2
        cmp.w   6(a0),d2
        bne   .bad
        move.w  #3,4(a3)
        bra   .nx
        ; --- mapa sprite'ow napisow (kind 1, art 0): id = adres SMS ciagu kafli (2 bajty za x, y mapy), x, y z drawable; do 3 wierszy po 6 kafli
        ;     8x16, wiersz zaczynajacy sie od $FF konczy mape (draw_sprite_string 00:350F), kafle >= $FE pominiete; kafel -> glif przez tablice end_gfx ---
.k1:    tst.w   scr_end_ready
        beq     .bad                    ; dane napisow nie rozpakowane
        move.w  2(a0),d1
        lea     rom_a4,a3
        adda.w  d1,a3                   ; a3 = ciag kafli w obrazie ROM rdzenia
        movea.l scr_cgtab,a4
        move.w  6(a0),d2                ; d2 = y wiersza
        moveq   #3-1,d3                 ; wiersze
.k1r:   cmpi.b  #$FF,(a3)
        beq   .nx                     ; koniec mapy
        move.w  4(a0),d4                ; d4 = x kafla
        moveq   #6-1,d5
.k1t:   moveq   #0,d1
        move.b  (a3)+,d1
        cmpi.b  #$FE,d1
        bhs.s   .k1s                    ; $FE / $FF: pominiety
        lsr.w   #1,d1
        move.b  (a4,d1.w),d1            ; numer glifu (tablica kafel / 2) albo $FF
        cmpi.b  #$FF,d1
        beq.s   .k1s
        cmpi.w  #SCR_MAXDIG,d7
        bhs.s   .k1s
        move.w  d4,(a2)+                ; x
        move.w  d2,(a2)+                ; y
        andi.w  #$ff,d1
        ori.w   #SCR_GLYPH2,d1
        move.w  d1,(a2)+                ; glif zestawu 2
        addq.w  #1,d7
.k1s:   addq.w  #8,d4
        dbf     d5,.k1t
        add.w   #16,d2
        dbf     d3,.k1r
        bra     .nx
.parsed:
        move.w  scr_old_n,d6            ; d6 = stare
        ; --- przebieg 1: odtworzenie komorek starych wpisow, ktore znikly lub sie zmienily ---
        lea     scr_old,a3
        lea     scr_new,a4
        moveq   #0,d5                   ; d5 = indeks
.p1:    cmp.w   d6,d5
        bhs.s   .p1d                    ; indeks poza starymi
        cmp.w   d7,d5
        bhs.s   .rest                   ; brak nowego wpisu: odtworz
        tst.w   scr_dirty
        bne.s   .rest                   ; tlo sie zmienilo (nakladka, druk, przewiniecie): odtworz i narysuj od nowa wszystko
        move.l  (a3),d0
        cmp.l   (a4),d0
        bne.s   .rest
        move.w  4(a3),d0
        cmp.w   4(a4),d0
        beq.s   .p1n
.rest:  move.w  (a3),d0
        move.w  2(a3),d1
        bsr     scr_restore
.p1n:   addq.w  #1,d5
        lea     SCR_ENTRY(a3),a3
        lea     SCR_ENTRY(a4),a4
        bra.s   .p1
.p1d:   ; indeksy >= stare: nic do odtworzenia
        ; --- przebieg 2: rysowanie nowych i zmienionych ---
        lea     scr_old,a3
        lea     scr_new,a4
        moveq   #0,d5
.p2:    cmp.w   d7,d5
        bhs.s   .fin
        cmp.w   d6,d5
        bhs.s   .draw                   ; wpis nowy
        tst.w   scr_dirty
        bne.s   .draw
        move.l  (a3),d0
        cmp.l   (a4),d0
        bne.s   .draw
        move.w  4(a3),d0
        cmp.w   4(a4),d0
        beq.s   .p2n
.draw:  move.w  (a4),d0
        move.w  2(a4),d1
        move.w  4(a4),d2
        bsr     scr_draw
.p2n:   addq.w  #1,d5
        lea     SCR_ENTRY(a3),a3
        lea     SCR_ENTRY(a4),a4
        bra.s   .p2
.fin:   ; nowa lista staje sie stara
        lea     scr_new,a3
        lea     scr_old,a4
        move.w  d7,d0
        mulu    #SCR_ENTRY,d0           ; (mulu: raz na wywolanie)
        lsr.w   #1,d0                   ; liczba slow
        subq.w  #1,d0
        bmi.s   .nocopy
.cpy:   move.w  (a3)+,(a4)+
        dbf     d0,.cpy
.nocopy:
        move.w  d7,scr_old_n
        bsr     scr_emeralds            ; szmaragdy konca (E8): blitter, wlasna lista stara / nowa
        clr.w   scr_dirty               ; zmiana tla obsluzona przez obie listy
        movem.l (sp)+,d2-d7/a2-a4
        rts

; ----------------------------------------------------------------------
; scr_restore - odtwarza komorke 8x16 z czystego tla (bufor tylny) do wyswietlanego
;   Wejscie : d0.w = x (0-248; niewyrownane do 8: odtwarza 2 bajty planu), d1.w = y SMS (wiersz ekranu y + 1)   Niszczy: d0-d1/a0-a1 (zachowuje reszte)
;   Koszt   : ok. 16 x (5 x 20 + 2 x 8 + 10) = 2 tys. cykli (x niewyrownane ok. 3,5 tys.)
; ----------------------------------------------------------------------
scr_restore:
        movem.l d2-d3,-(sp)
        move.w  d0,-(sp)                ; x (scr_cell_setup niszczy d0)
        bsr     scr_cell_setup          ; a0 = wyswietlany + offset, a1 = tylny + offset, d2.w = liczba wierszy - 1 (albo -1)
        move.w  (sp)+,d3                ; (move zmienia flagi: N sprawdzamy ponownie z d2)
        tst.w   d2
        bmi.s   .r
        andi.w  #7,d3
        bne.s   .shr                    ; x niewyrownane: komorka zajmuje 2 bajty planu
.row:   move.b  (a1),(a0)
        move.b  36(a1),36(a0)
        move.b  72(a1),72(a0)
        move.b  108(a1),108(a0)
        move.b  144(a1),144(a0)
        lea     SCR_ROW_BYTES(a0),a0
        lea     SCR_ROW_BYTES(a1),a1
        dbf     d2,.row
.r:     movem.l (sp)+,d2-d3
        rts
.shr:   move.b  (a1),(a0)               ; x niewyrownane: odtwarza 2 bajty kazdego planu (E1M: cyfra odliczania kontynuacji x = $94)
        move.b  1(a1),1(a0)
        move.b  36(a1),36(a0)
        move.b  37(a1),37(a0)
        move.b  72(a1),72(a0)
        move.b  73(a1),73(a0)
        move.b  108(a1),108(a0)
        move.b  109(a1),109(a0)
        move.b  144(a1),144(a0)
        move.b  145(a1),145(a0)
        lea     SCR_ROW_BYTES(a0),a0
        lea     SCR_ROW_BYTES(a1),a1
        dbf     d2,.shr
        bra.s   .r

; scr_cell_setup - wspolne dla restore/draw: a0 = wyswietlany BUF + (y+1)*180 + x/8, a1 = tylny BUF + to samo,
;   d2.w = liczba wierszy do narysowania - 1 (przycieta do 192), N flaga ustawiona gdy brak wierszy (d2 < 0)
;   Wejscie : d0.w = x, d1.w = y   Niszczy: d0-d3/a0-a1
scr_cell_setup:
        moveq   #0,d3
        move.w  d0,d3
        lsr.w   #3,d3                   ; d3 = x / 8 (bajt planu); starsze polowy rejestrow nie sa wazne, wiec zerowane
        addq.w  #1,d1                   ; wiersz ekranu = y + 1
        moveq   #16,d2
        move.w  #SCR_VIS_H,d0
        sub.w   d1,d0                   ; wiersze do konca ekranu
        cmp.w   d2,d0
        bge.s   .full
        move.w  d0,d2                   ; przyciecie
.full:  subq.w  #1,d2
        andi.l  #$ffff,d1
        mulu    #SCR_ROW_BYTES,d1       ; (y+1) * 180 - mulu jednorazowo na komorke
        add.l   d3,d1                   ; offset w buforze
        movea.l disp_front_sb,a0
        movea.l SB_BASE(a0),a0
        adda.l  d1,a0
        movea.l disp_back_sb,a1
        movea.l SB_BASE(a1),a1
        adda.l  d1,a1
        tst.w   d2
        rts

; ----------------------------------------------------------------------
; scr_draw - rysuje glif 8x16 jako sprite SMS (kolory 16 + v) w buforze wyswietlanym
;   Wejscie : d0.w = x (0-248; niewyrownane do 8: sciezka .shift, 2 bajty na plan), d1.w = y SMS, d2.w = numer glifu   Niszczy: d0-d1/a0-a1 (zachowuje reszte)
;   Algorytm: dla kazdego wiersza maska m = g0|g1|g2|g3 (piksel nieprzezroczysty); plan p (0-3) = (plan & ~m) | gp, plan 4 |= m.
;   Koszt   : ok. 16 x 200 = 3,2 tys. cykli
; ----------------------------------------------------------------------
scr_draw:
        movem.l d2-d7/a2,-(sp)
        move.w  d2,d4                   ; glif (d2 nadpisze scr_cell_setup)
        move.w  d0,d5
        andi.w  #7,d5                   ; d5 = przesuniecie w bajcie (0 = wyrownane)
        bsr     scr_cell_setup
        bmi.s   .out
        movea.l scr_glyphs,a1           ; zestaw 1: glify HUD (hud.bin)
        btst    #8,d4
        beq.s   .gs1
        movea.l scr_cglyphs,a1          ; zestaw 2 (E8): glify sprite'ow napisow z end_gfx.bin; numer w mlodszym bajcie
        andi.w  #$ff,d4
.gs1:   lsl.w   #6,d4                   ; glif * 64
        adda.w  d4,a1                   ; a1 = glif (tylny nie jest potrzebny)
        tst.w   d5
        bne     .shift                  ; x niewyrownane: rysowanie z przesunieciem
.row:   move.b  (a1)+,d3                ; plan 0
        move.b  (a1)+,d4                ; plan 1
        move.b  (a1)+,d5                ; plan 2
        move.b  (a1)+,d6                ; plan 3
        move.b  d3,d7
        or.b    d4,d7
        or.b    d5,d7
        or.b    d6,d7                   ; d7 = maska nieprzezroczystych pikseli
        move.b  d7,d0
        not.b   d0                      ; d0 = ~maska
        move.b  (a0),d1
        and.b   d0,d1
        or.b    d3,d1
        move.b  d1,(a0)
        move.b  36(a0),d1
        and.b   d0,d1
        or.b    d4,d1
        move.b  d1,36(a0)
        move.b  72(a0),d1
        and.b   d0,d1
        or.b    d5,d1
        move.b  d1,72(a0)
        move.b  108(a0),d1
        and.b   d0,d1
        or.b    d6,d1
        move.b  d1,108(a0)
        or.b    d7,144(a0)              ; plan 4: kolory sprite'ow 16-31
        lea     SCR_ROW_BYTES(a0),a0
        dbf     d2,.row
.out:   movem.l (sp)+,d2-d7/a2
        rts
        ; --- x niewyrownane (E1M): glif przesuniety w prawo o d5 = 1..7 px, dwa bajty na plan ---
        ;   mw = maska nieprzezroczystych pikseli jako slowo (bajt << 8 >> s): bajt wysoki = pierwszy bajt planu, niski = drugi.
        ;   Dla planu p: bajt0 = (stary & ~mw.hi) | gw.hi, bajt1 = (stary & ~mw.lo) | gw.lo; plan 4: |= mw. Koszt ok. 16 x 560 = 9 tys. cykli.
.shift:
.srow:  moveq   #0,d0
        move.b  (a1),d0
        or.b    1(a1),d0
        or.b    2(a1),d0
        or.b    3(a1),d0                ; d0 = maska nieprzezroczystych pikseli (bajt)
        lsl.w   #8,d0
        lsr.w   d5,d0
        move.w  d0,d6                   ; d6 = mw (slowo)
        movea.l a0,a2                   ; a2 = plan 0 biezacego wiersza
        moveq   #4-1,d7                 ; plany 0-3
.spl:   moveq   #0,d1
        move.b  (a1)+,d1
        lsl.w   #8,d1
        lsr.w   d5,d1                   ; d1 = bajty planu glifu przesuniete (slowo)
        move.w  d6,d4
        lsr.w   #8,d4
        not.b   d4                      ; d4 = ~mw.hi
        move.b  (a2),d3
        and.b   d4,d3
        move.w  d1,d4
        lsr.w   #8,d4
        or.b    d4,d3
        move.b  d3,(a2)                 ; bajt 0
        move.b  d6,d4
        not.b   d4                      ; d4 = ~mw.lo
        move.b  1(a2),d3
        and.b   d4,d3
        or.b    d1,d3
        move.b  d3,1(a2)                ; bajt 1
        lea     SCR_PLANE_STEP(a2),a2
        dbf     d7,.spl
        move.w  d6,d4
        lsr.w   #8,d4
        or.b    d4,(a2)                 ; plan 4: maska
        or.b    d6,1(a2)
        lea     SCR_ROW_BYTES(a0),a0
        dbf     d2,.srow
        bra     .out


; ======================================================================
; E8: ekrany zakonczenia gry (rs_screen 6-8), docs/pelna-gra.md par. 2.13
; ======================================================================

; ----------------------------------------------------------------------
; screen_end_init - rozpakowuje end_gfx.bin (ZX0) do bufora scroll_clean (Chip, na ekranach zakonczenia nieuzywany; po powrocie do poziomu
;   przebudowuje go scroll_invalidate / screen_leave) i ustawia wskazniki: dane szmaragdu pod blitter (scr_emer), tablica i glify sprite'ow napisow,
;   banki kafli nakladek (scr_tb0) i napisow (scr_tb1), listy nakladek etapow 1-3 (scr_strs). Format pliku: tools/conv/ending.py.
;   Wejscie : a0 = strumien ZX0 (pamiec ogolna)   Wyjscie: scr_end_ready = 1, etap nakladek 0   Niszczy: d0-d1/a0-a1 (d2/a2-a3 zachowane)
;   Koszt   : rozpakowanie ok. 1,6 KB: ok. 100 tys. cykli (jednorazowo przy wejsciu w zakonczenie)
; ----------------------------------------------------------------------
screen_end_init:
        movem.l d2/a2-a3,-(sp)
        move.l  a0,-(sp)
        bsr     scr_sync                ; blitter nie pisze juz do bufora
        lea     scroll_clean,a1
        movea.l SB_BASE(a1),a1          ; a1 = BUF bufora scroll_clean
        movea.l (sp)+,a0
        movea.l a1,a2                   ; a2 = baza danych (zx0_decompress niszczy a1)
        bsr     zx0_decompress
        move.w  (a2),d0                 ; +0 EG_EMER
        lea     (a2,d0.w),a0
        move.l  a0,scr_emer
        move.w  2(a2),d0                ; +2 EG_CGLY: tablica 64 B, potem glify
        lea     (a2,d0.w),a0
        move.l  a0,scr_cgtab
        lea     64(a0),a0
        move.l  a0,scr_cglyphs
        move.w  4(a2),d0                ; +4 EG_TB0
        lea     (a2,d0.w),a0
        move.l  a0,scr_tb0
        move.w  6(a2),d0                ; +6 EG_TB1
        lea     (a2,d0.w),a0
        move.l  a0,scr_tb1
        lea     scr_strs,a1             ; +8 trzy przesuniecia list nakladek
        lea     8(a2),a3
        moveq   #3-1,d2
.s:     move.w  (a3)+,d0
        lea     (a2,d0.w),a0
        move.l  a0,(a1)+
        dbf     d2,.s
        clr.b   scr_end_stage
        clr.w   scr_dirty
        move.w  #1,scr_end_ready
        movem.l (sp)+,d2/a2-a3
        rts

; ----------------------------------------------------------------------
; scr_put_tile - rysuje kafel tla 8x8 w komorce (kolumna, wiersz) OBU buforow: wyswietlanego i tylnego (czyste tlo do odtwarzania pod sprite'ami)
;   Wejscie : a0 = bank kafli (tablica 256 B: kafel -> numer albo $FF, potem kafle po 32 B: 8 wierszy x plany 0-3), d0.w = kolumna 0-31,
;             d1.w = wiersz 0-23, d2.b = numer kafla (SMS)
;   Wyjscie : scr_dirty = 1 (sprite'y beda odtworzone i narysowane od nowa); kafel nieobecny w banku: bez zmian
;   Niszczy : d0-d2/a0-a1 (d3-d7/a2-a6 zachowane)
;   Algorytm: offset = wiersz * 8 * 180 + kolumna; kazdy z 8 wierszy: 4 bajty planow 0-3 pod +0, +36, +72, +108, plan 4 = 0 (kafle tla maja kolory 0-15)
;   Oryginal: wpis komorki mapy nazw (print_positioned_FF_string 00:05AF, atrybut tmp_00 = 0: bez priorytetu)
;   Koszt   : 2 x 8 x 90 = 1,5 tys. cykli
; ----------------------------------------------------------------------
scr_put_tile:
        movem.l d3-d4/a2,-(sp)
        cmpi.w  #24,d1
        bhs.s   .out                    ; poza widocznym obrazem (wiersze 24-27 mapy nazw)
        cmpi.w  #32,d0
        bhs.s   .out
        moveq   #0,d3
        move.b  d2,d3
        moveq   #0,d2
        move.b  (a0,d3.w),d2            ; numer kafla w banku
        cmpi.b  #$FF,d2
        beq.s   .out
        lsl.w   #5,d2                   ; * 32 B
        lea     256(a0),a0
        adda.w  d2,a0                   ; a0 = dane kafla
        andi.l  #$ffff,d1
        mulu    #8*SCR_ROW_BYTES,d1     ; (mulu: jedna komorka)
        andi.l  #$ffff,d0
        add.l   d0,d1                   ; d1 = offset w buforze
        movea.l disp_front_sb,a1
        movea.l SB_BASE(a1),a1
        adda.l  d1,a1
        movea.l a0,a2
        bsr.s   .put
        movea.l disp_back_sb,a1
        movea.l SB_BASE(a1),a1
        adda.l  d1,a1
        movea.l a2,a0
        bsr.s   .put
        move.w  #1,scr_dirty
.out:   movem.l (sp)+,d3-d4/a2
        rts
.put:   moveq   #8-1,d4                 ; a0 = kafel, a1 = cel; 8 wierszy po 4 plany + zerowy plan 4
.pr:    move.b  (a0)+,(a1)
        move.b  (a0)+,SCR_PLANE_STEP(a1)
        move.b  (a0)+,2*SCR_PLANE_STEP(a1)
        move.b  (a0)+,3*SCR_PLANE_STEP(a1)
        clr.b   4*SCR_PLANE_STEP(a1)
        lea     SCR_ROW_BYTES(a1),a1
        dbf     d4,.pr
        rts

; ----------------------------------------------------------------------
; screen_end_stage - nakladki wyniku koncowego (rs_end_stage): dla kazdego nowego etapu 1-3 drukuje jego ciagi (ramki, naglowki, "x");
;   etapy sa kumulatywne, a lista etapu 1 = 3 naglowki + 4 ramki pola wyniku + CHAOS EMERALD (00:1785-00:17B2), 2 = SONIC LEFT (00:17E8),
;   3 = SPECIAL BONUS + usuniecie "x" (00:181D-00:1826). Etap 0 albo nizszy od biezacego tylko ustawia licznik (obraz jest nowy).
;   Wejscie : d0.b = rs_end_stage   Niszczy: d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
; ----------------------------------------------------------------------
screen_end_stage:
        movem.l d2-d7/a2,-(sp)
        move.b  d0,d5                   ; d5 = etap docelowy
        move.b  scr_end_stage,d4
        cmp.b   d4,d5
        bhi.s   .go
        move.b  d5,scr_end_stage        ; bez rysowania (cofniecie / bez zmiany)
        bra.s   .out
.go:    tst.w   scr_end_ready
        beq.s   .out                    ; brak danych (nie powinno sie zdarzyc)
        bsr     scr_sync
.st:    move.b  scr_end_stage,d4
        cmp.b   d5,d4
        bhs.s   .out
        addq.b  #1,d4
        move.b  d4,scr_end_stage
        moveq   #0,d0
        move.b  d4,d0
        subq.w  #1,d0
        lsl.w   #2,d0
        lea     scr_strs,a2
        movea.l (a2,d0.w),a2            ; a2 = lista nakladek etapu
.ent:   moveq   #0,d6
        move.b  (a2)+,d6                ; kolumna
        cmpi.b  #$FF,d6
        beq.s   .st                     ; koniec listy etapu
        moveq   #0,d7
        move.b  (a2)+,d7                ; wiersz
        moveq   #0,d3
        move.b  (a2)+,d3
        subq.w  #1,d3                   ; d3 = liczba kafli - 1
.tl:    move.w  d6,d0
        move.w  d7,d1
        move.b  (a2)+,d2
        movea.l scr_tb0,a0
        bsr     scr_put_tile
        addq.w  #1,d6
        dbf     d3,.tl
        bra.s   .ent
.out:   movem.l (sp)+,d2-d7/a2
        rts

; ----------------------------------------------------------------------
; screen_end_char - druk znaku napisow: kafel tla (bank scr_tb1) w komorce mapy nazw
;   Wejscie : d0.w = kolumna, d1.w = wiersz, d2.b = kafel (bajt skryptu)   Niszczy: d0-d2/a0-a1
;   Oryginal: print_positioned_FF_string 00:05AF z buforem g_HUD_FFstr_buf (kolumna, wiersz, znak, $FF)
; ----------------------------------------------------------------------
screen_end_char:
        tst.w   scr_end_ready
        beq.s   .r
        movem.l d0-d1,-(sp)
        bsr     scr_sync                ; (niszczy d0-d1/a0-a1)
        movem.l (sp)+,d0-d1
        movea.l scr_tb1,a0
        bra     scr_put_tile
.r:     rts

; ----------------------------------------------------------------------
; screen_end_scroll - jeden krok przewiniecia okna napisow (00:27DB-00:281C): komorki kolumn 18-27 wierszy 11-19 kopiowane o wiersz wyzej
;   (9 wierszy x 10 komorek, kolejnosc od gory: wiersz 10 <- 11, ..., 18 <- 19; wiersz 19 zostaje), w obu buforach
;   Wejscie : -   Wyjscie: scr_dirty = 1   Niszczy: d0-d1/a0-a1 (d2-d3/a2 zachowane)
;   Algorytm: 72 linie obrazu od y = 88 do y = 80 w gore; linia = 5 planow x 10 B (kolumny 18-27 = bajty 18-27 planu; adresy parzyste: move.l)
;   Koszt   : 2 x 72 x 5 x 52 = 37 tys. cykli
; ----------------------------------------------------------------------
screen_end_scroll:
        movem.l d2-d3/a2,-(sp)
        bsr     scr_sync
        movea.l disp_front_sb,a0
        movea.l SB_BASE(a0),a0
        bsr.s   .one
        movea.l disp_back_sb,a0
        movea.l SB_BASE(a0),a0
        bsr.s   .one
        move.w  #1,scr_dirty
        movem.l (sp)+,d2-d3/a2
        rts
.one:   lea     80*SCR_ROW_BYTES+18(a0),a1      ; cel: linia 80, bajt 18
        lea     88*SCR_ROW_BYTES+18(a0),a2      ; zrodlo: linia 88
        move.w  #72-1,d2
.ln:    moveq   #5-1,d3
.pl:    move.l  (a2),(a1)
        move.l  4(a2),4(a1)
        move.w  8(a2),8(a1)
        lea     SCR_PLANE_STEP(a1),a1
        lea     SCR_PLANE_STEP(a2),a2
        dbf     d3,.pl
        dbf     d2,.ln
        rts

; ----------------------------------------------------------------------
; scr_emeralds - szmaragdy konca (kind 2 art 2): lista nowa scr_en_new (liczba scr_en_cnt) vs stara scr_en_old; przy roznicy (albo scr_dirty)
;   odtwarza stare prostokaty z czystego tla blitterem (A -> D) i rysuje nowe blitterem z maska (cookie-cut D = A B + ~A C, 5 planow naraz).
;   Wejscie : scr_en_new / scr_en_cnt (z screen_digits), scr_emer (dane z end_gfx.bin)   Niszczy: d0-d1/a0-a1 (reszta zachowana)
;   Limit SMS: najwyzej 8 sprite'ow na linii obrazu; sprite'y (polowy 8x16 szmaragdow w kolejnosci listy: lewa, prawa) powyzej limitu na danej linii
;   nie sa rysowane (VDP je pomija): scr_en_vis liczy widocznosc wierszy kazdej polowy (maski 16 bitow); polowy, ktore na danym wierszu sa
;   obie widoczne, rysowane razem (jeden blit na serie wierszy o tej samej masce polowek). Wczesniejszy sprite lezy NA wierzchu (kolejnosc SMS),
;   wiec rysowanie idzie od ostatniego szmaragdu do pierwszego.
;   Blit: A = maska (320 B: 16 wierszy x 5 planow x 2 slowa), B = dane (320 B), C = D = obraz; slowa 2, przesuniecie ASH = BSH = x & 15,
;         BLTAFWM = maska polowek ($FF00 lewa, $00FF prawa, $FFFF obie: lewa polowa = bity 15-8 slowa ikony), BLTALWM = $FFFF;
;         wiersze planow sa w buforze rownomiernie co 36 B (180 = 5 x 36), wiec seria wierszy = jeden blit o wysokosci 5 x wierszy, modulo 32.
;   Koszt   : blitter ok. 160 + 12 x ... linii rastra w najgorszym kroku obrotu (patrz docs par. 2.13); CPU ok. 15 tys. cykli
; ----------------------------------------------------------------------
scr_emeralds:
        movem.l d2-d7/a2-a6,-(sp)
        lea     CUSTOM,a6
        movea.l disp_front_sb,a5
        movea.l SB_BASE(a5),a5          ; a5 = BUF wyswietlany
        movea.l disp_back_sb,a4
        movea.l SB_BASE(a4),a4          ; a4 = BUF tylny (czyste tlo)
        ; --- A. widocznosc wierszy (limit 8 sprite'ow na linie) ---
        lea     scr_lcnt,a0
        moveq   #SCR_VIS_H/4-1,d0
.cl:    clr.l   (a0)+
        dbf     d0,.cl
        move.w  scr_en_cnt,d7
        beq.s   .cmp
        lea     scr_en_new,a2
        subq.w  #1,d7
.ea:    move.w  2(a2),d2
        addq.w  #1,d2                   ; d2 = pierwsza linia obrazu (y + 1)
        move.w  4(a2),d3                ; obecne polowy
        btst    #0,d3
        beq.s   .nl
        bsr     scr_en_vis
        move.w  d4,6(a2)                ; widocznosc lewej
.nl:    btst    #1,d3
        beq.s   .nr
        bsr     scr_en_vis
        move.w  d4,8(a2)                ; widocznosc prawej
.nr:    lea     SCR_EN_ENTRY(a2),a2
        dbf     d7,.ea
        ; --- B. czy cos sie zmienilo ---
.cmp:   move.w  scr_en_cnt,d0
        cmp.w   scr_en_oldn,d0
        bne.s   .redo
        tst.w   scr_dirty
        bne.s   .redo
        tst.w   d0
        beq     .out                    ; zadnych szmaragdow przed i po
        mulu    #SCR_EN_ENTRY/2,d0
        subq.w  #1,d0
        lea     scr_en_new,a0
        lea     scr_en_old,a1
.cm:    cmpm.w  (a0)+,(a1)+
        bne.s   .redo
        dbf     d0,.cm
        bra     .out                    ; identyczne: nic do zrobienia
        ; --- C. odtworzenie starych prostokatow ---
.redo:  move.w  scr_en_oldn,d7
        beq.s   .draw
        lea     scr_en_old,a2
        subq.w  #1,d7
.ro:    move.w  (a2),d0
        move.w  2(a2),d1
        bsr     scr_en_restore
        lea     SCR_EN_ENTRY(a2),a2
        dbf     d7,.ro
        ; --- D. rysowanie nowych (od ostatniego) ---
.draw:  move.w  scr_en_cnt,d7
        beq.s   .copy
        move.w  d7,d0
        subq.w  #1,d0
        mulu    #SCR_EN_ENTRY,d0
        lea     scr_en_new,a2
        adda.w  d0,a2                   ; a2 = ostatni wpis
        subq.w  #1,d7
.dn:    bsr     scr_en_draw
        lea     -SCR_EN_ENTRY(a2),a2
        dbf     d7,.dn
        ; --- E. nowa lista staje sie stara ---
.copy:  move.w  scr_en_cnt,d0
        move.w  d0,scr_en_oldn
        beq.s   .out
        mulu    #SCR_EN_ENTRY/2,d0
        subq.w  #1,d0
        lea     scr_en_new,a0
        lea     scr_en_old,a1
.cp:    move.w  (a0)+,(a1)+
        dbf     d0,.cp
.out:   WAITBLIT                        ; dalsze rysowanie CPU / zrzut po zakonczeniu blitow
        movem.l (sp)+,d2-d7/a2-a6
        rts

; scr_en_vis - widocznosc 16 wierszy polowy sprite'a 8x16: wiersz r (linia d2 + r) widoczny, gdy linia < 192 i po zwiekszeniu licznika linii
;   (scr_lcnt) jest <= 8 sprite'ow. Wejscie: d2.w = pierwsza linia   Wyjscie: d4.w = maska wierszy (bit r)   Niszczy: d0-d1/d4-d5/a3
scr_en_vis:
        moveq   #0,d4
        lea     scr_lcnt,a3
        move.w  d2,d5
        moveq   #0,d1
.l:     cmpi.w  #SCR_VIS_H,d5
        bhs.s   .n
        addq.b  #1,(a3,d5.w)
        cmpi.b  #8,(a3,d5.w)
        bhi.s   .n
        bset    d1,d4
.n:     addq.w  #1,d5
        addq.w  #1,d1
        cmpi.w  #SCR_EMER_ROWS,d1
        blo.s   .l
        rts

; scr_en_restore - kopia prostokata szmaragdu (2 slowa od x / 16, wiersze y + 1 ... do 16, przyciete do 192) z bufora tylnego (a4) do wyswietlanego (a5)
;   Wejscie : d0.w = x, d1.w = y, a4, a5, a6 = CUSTOM   Niszczy: d0-d3/a0-a1
scr_en_restore:
        addq.w  #1,d1                   ; linia obrazu
        cmpi.w  #SCR_VIS_H,d1
        bhs.s   .r
        moveq   #SCR_EMER_ROWS,d2       ; liczba wierszy: min(16, 192 - linia)
        move.w  #SCR_VIS_H,d3
        sub.w   d1,d3
        cmp.w   d2,d3
        bge.s   .f
        move.w  d3,d2
.f:     mulu    #SCR_ROW_BYTES,d1       ; offset wiersza (mulu: raz na szmaragd)
        lsr.w   #4,d0
        add.w   d0,d0                   ; bajt slowa kolumny
        andi.l  #$ffff,d0
        add.l   d0,d1
        lea     (a4,d1.l),a0            ; zrodlo A (czyste tlo)
        lea     (a5,d1.l),a1            ; cel D (wyswietlany)
        move.w  d2,d3
        lsl.w   #2,d3
        add.w   d2,d3                   ; wiersze planow = 5 x wiersze
        lsl.w   #6,d3
        addq.w  #2,d3                   ; BLTSIZE: wysokosc << 6 | 2 slowa
        WAITBLIT
        move.w  #$09F0,BLTCON0(a6)      ; USEA | USED, D = A
        clr.w   BLTCON1(a6)
        move.l  #$ffffffff,BLTAFWM(a6)
        move.w  #SCR_PLANE_STEP-4,BLTAMOD(a6)
        move.w  #SCR_PLANE_STEP-4,BLTDMOD(a6)
        move.l  a0,BLTAPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  d3,BLTSIZE(a6)
.r:     rts

; scr_en_draw - rysuje szmaragd wpisu a2 (x, y, obecne polowy, widocznosc lewej i prawej): serie kolejnych wierszy o tej samej niezerowej masce
;   polowek (lewa $FF00 | prawa $00FF) = po jednym blicie cookie-cut. Wejscie: a2 = wpis, a4, a5, a6   Niszczy: d0-d6/a0-a1/a3 (a2, d7 zachowane)
scr_en_draw:
        movem.l d7,-(sp)
        move.w  6(a2),d0                ; widocznosc lewej
        move.w  8(a2),d1                ; widocznosc prawej
        move.w  (a2),d2                 ; x
        move.w  d2,d6
        andi.w  #15,d6
        moveq   #12,d4
        lsl.w   d4,d6                  ; d6 = przesuniecie w bitach 15-12 (ASH / BSH)
        lsr.w   #4,d2
        add.w   d2,d2                   ; d2 = bajt slowa kolumny (x / 16 * 2)
        move.w  2(a2),d5
        addq.w  #1,d5                   ; d5 = pierwsza linia
        moveq   #0,d3                   ; d3 = wiersz r
.rl:    cmpi.w  #SCR_EMER_ROWS,d3
        bhs     .out
        bsr   scr_en_m
        tst.w   d7
        bne.s   .run
        addq.w  #1,d3
        bra.s   .rl
.run:   move.w  d3,d4                   ; d4 = pierwszy wiersz serii
        move.w  d7,-(sp)                ; maska serii
.ext:   addq.w  #1,d3
        cmpi.w  #SCR_EMER_ROWS,d3
        bhs.s   .bl
        bsr   scr_en_m
        cmp.w   (sp),d7
        beq.s   .ext
.bl:    move.w  (sp)+,d7                ; d7 = maska polowek serii
        movem.l d0-d1,-(sp)             ; widocznosc lewej / prawej (d0-d1 sluza nizej za rejestry robocze blitu)
        ; d4 = r0, d3 = wiersz za seria; liczba wierszy = d3 - d4
        move.w  d3,-(sp)                ; (d3 = kontynuacja po blicie)
        sub.w   d4,d3                   ; d3 = n wierszy
        move.w  d3,d0
        lsl.w   #2,d0
        add.w   d3,d0
        lsl.w   #6,d0
        addq.w  #2,d0                   ; BLTSIZE: 5 n wierszy planow, 2 slowa
        move.w  d0,-(sp)
        move.w  d4,d3
        add.w   d5,d3                   ; linia pierwszego wiersza serii
        mulu    #SCR_ROW_BYTES,d3
        andi.l  #$ffff,d2
        add.l   d2,d3                   ; offset celu (d2 = bajt kolumny, bez zmian po andi)
        lea     (a5,d3.l),a1            ; C = D = obraz wyswietlany
        move.w  d4,d3
        mulu    #20,d3                  ; 5 planow x 2 slowa x 2 B na wiersz
        movea.l scr_emer,a0
        adda.l  d3,a0                   ; A = maska od wiersza r0
        lea     320(a0),a3              ; B = dane od wiersza r0
        WAITBLIT
        move.w  d6,d0
        ori.w   #$0FCA,d0
        move.w  d0,BLTCON0(a6)          ; USEA|B|C|D, minterm $CA, ASH
        move.w  d6,BLTCON1(a6)          ; BSH
        move.w  d7,BLTAFWM(a6)          ; maska polowek
        move.w  #$ffff,BLTALWM(a6)
        clr.w   BLTAMOD(a6)
        clr.w   BLTBMOD(a6)
        move.w  #SCR_PLANE_STEP-4,BLTCMOD(a6)
        move.w  #SCR_PLANE_STEP-4,BLTDMOD(a6)
        move.l  a0,BLTAPTH(a6)
        move.l  a3,BLTBPTH(a6)
        move.l  a1,BLTCPTH(a6)
        move.l  a1,BLTDPTH(a6)
        move.w  (sp)+,BLTSIZE(a6)       ; start
        move.w  (sp)+,d3                ; wiersz za seria: dalej
        movem.l (sp)+,d0-d1
        bra     .rl
.out:   movem.l (sp)+,d7
        rts

; scr_en_m - maska polowek wiersza d3 (z widocznosci d0 = lewa, d1 = prawa): d7 = ($FF00 gdy lewa widoczna) | ($00FF gdy prawa)   Niszczy: d7
scr_en_m:
        moveq   #0,d7
        btst    d3,d0
        beq.s   .l
        move.w  #$ff00,d7
.l:     btst    d3,d1
        beq.s   .r
        ori.w   #$00ff,d7
.r:     rts

        section bss,bss
        even
scr_sms2ami:    ds.l    1
scr_glyphs:     ds.l    1
scr_old_n:      ds.w    1
scr_skipped:    ds.w    1               ; liczba pominietych (blednych) drawables
scr_dirty:      ds.w    1               ; 1 = tlo sie zmienilo (kafel nakladki / druk / przewiniecie): odtworz i narysuj sprite'y od nowa (jeden obieg screen_digits)
scr_end_ready:  ds.w    1               ; 1 = end_gfx.bin rozpakowany do scroll_clean (screen_end_init), 0 po screen_leave
scr_end_stage:  ds.b    2               ; etap nakladek wyniku narysowany (b0; pad)
scr_emer:       ds.l    1               ; dane szmaragdu pod blitter (w scroll_clean)
scr_cgtab:      ds.l    1               ; tablica kafel / 2 -> glif sprite'ow napisow (64 B)
scr_cglyphs:    ds.l    1               ; glify sprite'ow napisow (zestaw 2), po 64 B
scr_tb0:        ds.l    1               ; bank kafli nakladek wyniku (ART_0C_0000)
scr_tb1:        ds.l    1               ; bank kafli napisow (ART_0C_1801)
scr_strs:       ds.l    3               ; listy nakladek etapow 1-3
scr_en_cnt:     ds.w    1               ; liczba szmaragdow na liscie nowej
scr_en_oldn:    ds.w    1               ; liczba szmaragdow narysowanych (lista stara)
scr_en_new:     ds.b    SCR_EMAX*SCR_EN_ENTRY
scr_en_old:     ds.b    SCR_EMAX*SCR_EN_ENTRY
scr_lcnt:       ds.b    SCR_VIS_H       ; liczniki sprite'ow na linii (limit 8 SMS) dla scr_emeralds
scr_pal:        ds.w    32              ; paleta Amigi (robocza)
scr_old:        ds.b    SCR_MAXDIG*SCR_ENTRY
scr_new:        ds.b    SCR_MAXDIG*SCR_ENTRY
