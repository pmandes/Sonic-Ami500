; =====================================================================
; player.s - odtwarzacz muzyki (strumienie .spm, AUD0-AUD2) i wspolny kod glosu (WP-P5, plan-platforma.md par. 8)
;
; Model: Paula gra bez przerwy zapetlone fale 8-bit (DMA kanalow 0-3 wlaczone raz, w audio_init); cisza = fala ciszy
; (indeks 0 w tablicy fal) i glosnosc 0. Zmiana fali = zapis AUDxLCL + AUDxLEN (Paula przejmuje je na koncu biezacej petli
; fali), wiec nie ma restartu DMA ani problemu "odczekaj 2 linie" (dotyczy tylko sampli jednostrzalowych, w Etapie 1
; nieuzywanych). Nigdy nie wylaczamy DMA kanalow: STOP/koniec glosu = fala ciszy + glosnosc 0.
;
; Wyscig z Paula przy zmianie fali: cala pula fal lezy w jednym bloku 64 KiB (audio_init sprawdza, AERR_POOL64K), wiec starsze
; slowo adresu (AUDxLCH) zapisujemy raz, w audio_init, a przy zmianie fali tylko mlodsze (AUDxLCL, jedno zapisywane slowo,
; atomowe dla Pauli). Okno wyscigu to odstep miedzy zapisem LEN a LCL (jedna instrukcja, ok. 9 taktow koloru): jesli petla fali
; skonczy sie dokladnie w nim, jedna petla zagra stary adres z nowa dlugoscia (smiec do ok. 1 petli = kilka ms, bez awarii,
; bo caly zakres wskazuje na dane puli).
;
; Zrodlo (muzyka): strumien 3 glosow .spm; po jednym stanie glosu na ramke 50 Hz; zeton -> tools/audio/spm.py.
; Koniec utworu (T_END): glos przechodzi na statyczny strumien "martwy" (czeka bez konca), licznik zywych glosow AV_LIVE.
; Wyciszanie (FADE_OUT, jak snddrv_fade_out 00:20B8): licznik += $28 na ramke, att = licznik >> 8 (0..15), glosnosc =
;   tablica aud_fadetab[att][vol] = vol * 64 * 10^(-att/10) / 64 (2 dB na stopien jak PSG), stop przy licznik >= $1000.
;   Dwa warianty makra VOICE: bez wyciszania (zwykle) i z tablica (a4 = wiersz att).
; TEMPO: akumulator 8.8 (AV_TEMPO); kazdy VBlank dodaje tempo, czesc calkowita = liczba krokow strumienia. TEMPO_NORMAL
;   ($0100) = 1 krok na VBlank; TEMPO_FAST ($0200) = 2 kroki (buty w SMS: nuty 2x szybciej; obwiednie i vibrato zapisane w
;   strumieniu przyspieszaja razem z nutami - odstepstwo od SMS, gdzie vibrato liczy sie osobno).
; PAUSE: glosnosc 0 na wszystkich 4 kanalach, wszystkie strumienie (tez efekt) stoja; RESUME odtwarza glosnosci.
;
; Przydzial kanalow [R]: glos SID 1 -> AUD0 (lewy), 2 -> AUD1 (prawy), 3 -> AUD2 (prawy), efekty -> AUD3 (lewy).
; Konwencje wewnetrzne: a5 = aud_vars (blok zmiennych, d16(a5)), a6 = CUSTOM. audio_tick dostaje a6 od ISR; audio_events i
; audio_init ustawiaja je same. Pamiec: zmienne w bss, fale w Chip (wskazuje bank, audio_hw.i).
; =====================================================================

        include "platform.i"
        include "macros.i"
        include "audio_hw.i"

        xref    sfx_play
        ifd     DEBUG
        xref    dbg_puts
        endc

        xdef    audio_init, audio_tick, audio_events
        xdef    aud_vars, aud_fadetab

        section code,code

; martwy strumien: czekaj 16383 ramek, skok do siebie (T_LOOP = TOK_CTRL|1); VS_LOOP martwego glosu wskazuje tutaj
dead_stream:
        dc.w    $3FFF
        dc.w    TOK_CTRL|1

; mnozniki wyciszania round(64 * 10^(-att/10)), att = 0..15
fade_tab:
        dc.w    64,51,40,32,25,20,16,13,10,8,6,5,4,3,3,2

; ---------------------------------------------------------------------
; audio_init - inicjalizacja odtwarzacza i sprzetu
;   Wejscie : a0 = bank zasobow (struktura AB_*, audio_hw.i); DMA ogolne (DMAEN) wlaczone przez startup.s
;   Wyjscie : d0.l = 0 ok, inaczej maska AERR_*. Przy bitach z AERR_FATAL DMA audio NIE jest wlaczone (wolajacy ma to
;             traktowac jako blad krytyczny: zasoby z roznych buildow, zly znacznik, pula na granicy 64 KiB).
;   Niszczy : d0-d1/a0-a1 (reszta zachowana)
;   Oryginal: snddrv init (03:xxxx) - tu zupelnie inna architektura (Paula)
;   Algorytm: kopiuje deskryptory fal do tablicy w pamieci (adres bezwzgledny = baza Chip + offset), sprawdza znaczniki,
;   pool_id i granice 64 KiB, buduje tablice wyciszania, ustawia 4 kanaly na fale ciszy z glosnoscia 0 i wlacza DMA audio.
; ---------------------------------------------------------------------
audio_init:
        movem.l d2-d6/a2-a6,-(sp)
        lea     aud_vars,a5
        lea     CUSTOM,a6
        moveq   #0,d3                           ; d3 = maska bledow
        movea.l AB_WTAB(a0),a1
        cmpi.l  #'WTAB',(a1)
        bne     .badmagic
        move.l  WTAB_POOLID(a1),d2              ; d2 = identyfikator puli
        move.w  WTAB_COUNT(a1),d0
        beq     .badmagic                       ; zero fal = uszkodzona tablica (dbf 65536 razy)
        cmp.w   #AUD_MAXWAVES,d0
        bhi     .badmagic
        move.l  AB_WAVES(a0),d1                 ; d1 = baza fal (Chip)
        lea     WTAB_ENTRIES(a1),a1
        lea     AV_WAVES(a5),a2
        moveq   #0,d4                           ; d4 = najdalszy koniec fali (offset w puli)
        subq.w  #1,d0
.cp:    move.l  (a1)+,d5                        ; ptr.l (offset w waves.bin)
        moveq   #0,d6
        move.w  (a1),d6                         ; dlugosc w slowach
        add.l   d6,d6
        add.l   d5,d6                           ; koniec fali
        cmp.l   d4,d6
        bls.s   .nm
        move.l  d6,d4
.nm:    add.l   d1,d5                           ; + baza = adres bezwzgledny
        move.l  d5,(a2)+
        move.l  (a1)+,(a2)+                     ; len_words.w + pad.w
        dbf     d0,.cp
        ; --- cala pula w jednym bloku 64 KiB (zapisujemy tylko AUDxLCL) ---
        move.l  d1,d6
        swap    d6                              ; d6.w = starsze slowo bazy (do AUDxLCH)
        move.l  d1,d5
        add.l   d4,d5
        subq.l  #1,d5                           ; ostatni bajt puli
        swap    d5
        cmp.w   d5,d6
        beq.s   .okp
        or.w    #AERR_POOL64K,d3
.okp:
        ; --- kontrola plikow muzyki i efektow (ten sam build = ten sam pool_id) ---
        lea     AB_MUSIC(a0),a3
        moveq   #AB_NMUSIC_MAX-1,d0
.mc:    move.l  (a3)+,d1
        beq.s   .mn                             ; brak pliku w tej pozycji
        movea.l d1,a1
        cmpi.l  #'SPM2',(a1)
        beq.s   .mm
        or.w    #AERR_MAGIC,d3
        bra.s   .mn
.mm:    cmp.l   SPM_POOLID(a1),d2
        beq.s   .mn
        or.w    #AERR_POOLID,d3
.mn:    dbf     d0,.mc
        movea.l AB_SFX(a0),a1
        move.l  a1,d1
        beq.s   .nosfx
        cmpi.l  #'SFX2',(a1)
        beq.s   .sm
        or.w    #AERR_MAGIC,d3
        bra.s   .nosfx
.sm:    cmp.l   SFX_POOLID(a1),d2
        beq.s   .nosfx
        or.w    #AERR_POOLID,d3
.nosfx:
        ; --- stan poczatkowy zmiennych (poza tablica fal) ---
        move.l  a0,AV_BANK(a5)
        lea     AV_MUS(a5),a1
        moveq   #(AV_WAVES-AV_MUS)/4-1,d0
.z:     clr.l   (a1)+
        dbf     d0,.z
        move.b  #NO_MUSIC,AV_CUR(a5)
        move.b  #NO_SFX,AV_SFXCUR(a5)
        move.b  #$FF,AV_SFXPRIO(a5)
        move.w  #TEMPO_NORMAL,AV_TEMPO(a5)
        lea     aud_fadetab,a0
        move.l  a0,AV_FADEROW(a5)
        ; --- tablica wyciszania: wiersz att, kolumna vol -> vol * fade_tab[att] >> 6 ---
        lea     fade_tab(pc),a2
        moveq   #FADE_ROWS-1,d0
.fr:    move.w  (a2)+,d1                        ; mnoznik wiersza
        moveq   #0,d2
.fv:    move.w  d2,d4
        mulu    d1,d4
        lsr.w   #6,d4
        move.b  d4,(a0)+
        addq.w  #1,d2
        cmp.w   #FADE_ROW,d2
        blo.s   .fv
        dbf     d0,.fr
        ; --- sprzet: 4 kanaly na fale ciszy, glosnosc 0 (LCH raz na zawsze); potem DMA audio (jednorazowo) ---
        lea     AV_MUS(a5),a0
        lea     AUD0(a6),a1
        moveq   #3-1,d2
.hw:    move.w  d6,AUD_LCH(a1)
        bsr     voice_silence
        lea     VS_SIZE(a0),a0
        lea     AUD_SIZE(a1),a1
        dbf     d2,.hw
        lea     AV_SFX(a5),a0                   ; a1 = AUD3 (po 3 krokach)
        move.w  d6,AUD_LCH(a1)
        bsr     voice_silence
        move.w  d3,d0
        and.w   #AERR_FATAL,d0
        bne.s   .nodma                          ; blad krytyczny: DMA audio nie rusza
        move.w  #DMAF_SETCLR|DMAF_AUDIO,DMACON(a6)
.nodma:
        ifd     DEBUG
        tst.w   d3
        beq.s   .dbgok
        lea     .emsg(pc),a0
        jsr     dbg_puts                ; DEBUG: debug.s poza zasiegiem bsr.w (+-32 KiB)
        bra.s   .dbgok
.emsg:  dc.b    'AUDIO: blad zasobow (znacznik, pool_id albo granica 64 KiB)',10,0
        even
.dbgok:
        endc
        moveq   #0,d0
        move.w  d3,d0
        movem.l (sp)+,d2-d6/a2-a6
        rts
.badmagic:
        moveq   #AERR_MAGIC,d0                  ; sprzet nietkniety
        movem.l (sp)+,d2-d6/a2-a6
        rts

; ---------------------------------------------------------------------
; voice_silence - glos na fale ciszy, glosnosc 0, strumien "martwy"
;   Wejscie : a0 = struktura glosu (VS_*), a1 = blok kanalu (AUDn(a6)), a5 = aud_vars
;   Niszczy : d0/a3 (a2 zachowane - korzysta z tego makro VOICE)
;   Koszt   : ok. 130 cykli
; ---------------------------------------------------------------------
voice_silence:
        moveq   #0,d0
        lea     dead_stream(pc),a3
        move.w  #AUD_IDLE_PER,AUD_PER(a1)
        move.w  AV_WAVES+4(a5),AUD_LEN(a1)      ; indeks 0 = fala ciszy: dlugosc i mlodsze slowo adresu
        move.w  AV_WAVES+2(a5),AUD_LCL(a1)
        move.w  d0,AUD_VOL(a1)
        move.l  a3,VS_PTR(a0)
        move.l  a3,VS_LOOP(a0)
        move.w  #$7FFF,VS_WAIT(a0)
        move.w  d0,VS_VOL(a0)
        rts

; ---------------------------------------------------------------------
; voice_end_mus / voice_end_sfx - T_END strumienia (wolane z makra VOICE; a0 = glos, a1 = kanal)
;   mus: glos na cisze; gdy to ostatni zywy glos, utwor sie skonczyl (kolejne MUSIC n tego samego numeru startuje od nowa)
;   sfx: glos na cisze, efekt skonczony
; ---------------------------------------------------------------------
voice_end_mus:
        bsr     voice_silence
        subq.b  #1,AV_LIVE(a5)
        bne.s   .r
        clr.b   AV_ACTIVE(a5)
        move.b  #NO_MUSIC,AV_CUR(a5)
.r:     rts

voice_end_sfx:
        bsr     voice_silence
        move.b  #NO_SFX,AV_SFXCUR(a5)
        move.b  #$FF,AV_SFXPRIO(a5)
        rts

; ---------------------------------------------------------------------
; VOICE - jedna ramka jednego glosu (makro \1 = 0 bez wyciszania / 1 z tablica w a4; \2 = procedura konca strumienia)
;   Wejscie : a0 = glos (VS_*), a1 = blok kanalu (AUDn(a6)), a2 = tablica fal (AV_WAVES(a5)), a5 = aud_vars,
;             a4 = wiersz tablicy wyciszania (tylko \1 = 1)
;   Wyjscie : stan glosu i rejestry Pauli zaktualizowane; wyjscie do etykiety .vend\@ (po makrze)
;   Niszczy : d0-d1/a3
;   Algorytm: VS_WAIT: subq/bpl - gdy >= 0 dalej czekamy (zero zapisow sprzetowych). Inaczej pobiera zetony do pierwszego,
;   ktory zuzywa ramke:
;     00 n        czekaj n ramek (ta ramka bez zmian)           -> VS_WAIT = n-1
;     01 PW vol   [okres.w] [indeks fali * 8 .w], glosnosc      -> zapisy PER, LEN+LCL, VOL; 1 ramka
;     10 n vol    sama glosnosc przez n ramek                   -> VOL; VS_WAIT = n-1
;     11 0 / 11 1 koniec / skok do VS_LOOP (nie zuzywa ramki; VS_WAIT = -1, zeby licznik nie zawinal po latach)
;   Flagi PER/WAVE zetonu 01: lsl.w #3 wsuwa bit 13 do C, a bit 12 do N (bez btst).
;   Koszt (cykle, bez waitstate'ow DMA): oczekiwanie 26; zeton 01 z PER+fala ok. 230; zeton 10 ok. 150.
; ---------------------------------------------------------------------
VOICE   macro
        subq.w  #1,VS_WAIT(a0)
        bpl     .vend\@
        movea.l VS_PTR(a0),a3
.tok\@: move.w  (a3)+,d0
        bmi.s   .k1x\@                          ; bit 15: rodzaje 10 i 11
        cmp.w   #TOK_SET,d0
        bhs.s   .set\@                          ; 01: ustaw
        subq.w  #1,d0                           ; 00: czekaj n ramek (n >= 1)
        move.w  d0,VS_WAIT(a0)
        move.l  a3,VS_PTR(a0)
        bra     .vend\@
.set\@: move.w  d0,d1
        and.w   #TOK_VOLMASK,d0                 ; d0 = glosnosc
        lsl.w   #3,d1                           ; C = bit 13 (okres), N = bit 12 (fala)
        bcc.s   .np\@
        move.w  (a3)+,AUD_PER(a1)               ; nowy okres (od nastepnej probki)
.np\@:  tst.w   d1
        bpl.s   .nw\@
        move.w  (a3)+,d1                        ; indeks fali * 8 (< 8 * AUD_MAXWAVES)
        move.w  4(a2,d1.w),AUD_LEN(a1)          ; najpierw dlugosc, potem mlodsze slowo adresu (okno wyscigu: naglowek)
        move.w  2(a2,d1.w),AUD_LCL(a1)          ; nowa fala od konca biezacej petli
.nw\@:  move.w  d0,VS_VOL(a0)
        ifne    \1
        move.b  (a4,d0.w),d0                    ; wyciszanie: tablica vol -> vol po wyciszeniu
        endc
        move.w  d0,AUD_VOL(a1)
        move.l  a3,VS_PTR(a0)
        bra     .vend\@
.k1x\@: cmp.w   #TOK_CTRL,d0
        bhs.s   .k11\@
        move.w  d0,d1                           ; 10: sama glosnosc, n ramek
        and.w   #TOK_VOLMASK,d0
        lsr.w   #TOK_WAITSHIFT,d1
        and.w   #TOK_VOLMASK,d1                 ; d1 = n-1
        move.w  d1,VS_WAIT(a0)
        move.w  d0,VS_VOL(a0)
        ifne    \1
        move.b  (a4,d0.w),d0
        endc
        move.w  d0,AUD_VOL(a1)
        move.l  a3,VS_PTR(a0)
        bra     .vend\@
.k11\@: btst    #0,d0
        beq.s   .end\@                          ; 11 0: koniec strumienia
        movea.l VS_LOOP(a0),a3                  ; 11 1: skok do petli
        move.w  #-1,VS_WAIT(a0)
        ifd     AUD_STATS
        addq.w  #1,AV_LOOPS(a5)                 ; tylko build testowy: licznik przejsc przez petle
        endc
        bra     .tok\@
.end\@: bsr     \2
.vend\@:
        endm

; ---------------------------------------------------------------------
; music_step / music_step_fade - jedna ramka muzyki: trzy glosy (makro VOICE rozwiniete)
;   Wejscie : a2 = AV_WAVES(a5), a5, a6; music_step_fade: a4 = wiersz wyciszania
;   Niszczy : d0-d1/a0-a1/a3 (d3 = licznik krokow z audio_tick: nietykany)
; ---------------------------------------------------------------------
music_step:
        lea     AV_MUS(a5),a0
        lea     AUD0(a6),a1
        VOICE   0,voice_end_mus
        lea     AV_MUS+VS_SIZE(a5),a0
        lea     AUD1(a6),a1
        VOICE   0,voice_end_mus
        lea     AV_MUS+2*VS_SIZE(a5),a0
        lea     AUD2(a6),a1
        VOICE   0,voice_end_mus
        rts

music_step_fade:
        lea     AV_MUS(a5),a0
        lea     AUD0(a6),a1
        VOICE   1,voice_end_mus
        lea     AV_MUS+VS_SIZE(a5),a0
        lea     AUD1(a6),a1
        VOICE   1,voice_end_mus
        lea     AV_MUS+2*VS_SIZE(a5),a0
        lea     AUD2(a6),a1
        VOICE   1,voice_end_mus
        rts

; ---------------------------------------------------------------------
; audio_tick - jeden VBlank: wyciszanie, kroki muzyki (z akumulatorem tempa), efekt
;   Wejscie : hak VERTB (irq_set_hook): a6 = CUSTOM
;   Niszczy : d0-d1/a0-a1 (kontrakt haka); d3/a2-a5 zachowane (sam zapisuje)
;   Koszt   : mierzony w tests/platform/p5_audio (docs/audio.md par. 13)
; ---------------------------------------------------------------------
audio_tick:
        movem.l d3/a2-a5,-(sp)
        lea     aud_vars,a5
        btst    #AF_PAUSED,AV_FLAGS(a5)
        bne     .done
        tst.b   AV_FADING(a5)
        beq.s   .nofade
        bsr     fade_step
.nofade:
        lea     AV_WAVES(a5),a2
        tst.b   AV_ACTIVE(a5)
        beq.s   .nomus
        move.w  AV_TEMPO(a5),d3
        cmp.w   #TEMPO_NORMAL,d3
        beq.s   .one                            ; tempo 1,00: bez akumulatora
        add.w   AV_ACC(a5),d3                   ; 8.8: czesc calkowita = kroki, ulamek zostaje
        move.w  d3,d0
        and.w   #$00FF,d0
        move.w  d0,AV_ACC(a5)
        lsr.w   #8,d3
        beq.s   .nomus
        bra.s   .run
.one:   moveq   #1,d3
.run:   tst.b   AV_FADING(a5)
        bne.s   .fd
.nf:    bsr     music_step
        subq.w  #1,d3
        bne.s   .nf
        bra.s   .nomus
.fd:    movea.l AV_FADEROW(a5),a4
.fl:    bsr     music_step_fade
        subq.w  #1,d3
        bne.s   .fl
.nomus: cmp.b   #NO_SFX,AV_SFXCUR(a5)
        beq     .done                           ; brak efektu
        lea     AV_SFX(a5),a0
        lea     AUD3(a6),a1
        VOICE   0,voice_end_sfx
.done:  movem.l (sp)+,d3/a2-a5
        rts

; ---------------------------------------------------------------------
; fade_step - jedna ramka wyciszania (snddrv_fade_out 00:20B8): licznik += $28, att = licznik >> 8; stop przy >= $1000
;   Wejscie : a5, a6    Niszczy : d0-d1/a0-a1/a3 (+ a4 w refresh_vols); refresh_vols tylko przy zmianie stopnia att
; ---------------------------------------------------------------------
fade_step:
        move.w  AV_FADE(a5),d0
        add.w   #FADE_STEP,d0
        move.w  d0,AV_FADE(a5)
        cmp.w   #FADE_END,d0
        bhs     music_stop                      ; koniec wyciszania = stop (rts stamtad)
        lsr.w   #8,d0                           ; att
        cmp.w   AV_ATT(a5),d0
        beq.s   .same
        move.w  d0,AV_ATT(a5)
        mulu    #FADE_ROW,d0
        lea     aud_fadetab,a0
        adda.l  d0,a0
        move.l  a0,AV_FADEROW(a5)
        bra     refresh_vols
.same:  rts

; ---------------------------------------------------------------------
; refresh_vols - ponowny zapis glosnosci 3 kanalow muzyki z VS_VOL przez biezacy wiersz wyciszania (efekt bez wyciszania)
;   Wejscie : a5, a6    Niszczy : d0-d1/a0-a1/a4
; ---------------------------------------------------------------------
refresh_vols:
        movea.l AV_FADEROW(a5),a4
        lea     AV_MUS(a5),a0
        lea     AUD0(a6),a1
        moveq   #3-1,d1
.l:     move.w  VS_VOL(a0),d0
        move.b  (a4,d0.w),d0
        move.w  d0,AUD_VOL(a1)
        lea     VS_SIZE(a0),a0
        lea     AUD_SIZE(a1),a1
        dbf     d1,.l
        move.w  AV_SFX+VS_VOL(a5),AUD3+AUD_VOL(a6)
        rts

; ---------------------------------------------------------------------
; music_stop - jak snddrv_stop (03:412D): zatrzymuje muzyke ORAZ efekt, wycisza 4 kanaly, zeruje priorytet efektow
;   Wejscie : a5, a6    Niszczy : d0/a0-a1/a3
; ---------------------------------------------------------------------
music_stop:
        lea     AV_MUS(a5),a0
        lea     AUD0(a6),a1
        bsr     voice_silence
        lea     AV_MUS+VS_SIZE(a5),a0
        lea     AUD1(a6),a1
        bsr     voice_silence
        lea     AV_MUS+2*VS_SIZE(a5),a0
        lea     AUD2(a6),a1
        bsr     voice_silence
        lea     AV_SFX(a5),a0
        lea     AUD3(a6),a1
        bsr     voice_silence
        clr.b   AV_ACTIVE(a5)
        clr.b   AV_LIVE(a5)
        clr.b   AV_FADING(a5)
        clr.w   AV_FADE(a5)
        clr.w   AV_ATT(a5)
        move.b  #NO_MUSIC,AV_CUR(a5)
        move.b  #NO_SFX,AV_SFXCUR(a5)
        move.b  #$FF,AV_SFXPRIO(a5)
        lea     aud_fadetab,a0
        move.l  a0,AV_FADEROW(a5)               ; wiersz 0 = bez wyciszania
        rts

; ---------------------------------------------------------------------
; music_start - start utworu (najpierw music_stop, jak SMS: init sterownika zeruje flagi glosow i efektu)
;   Wejscie : d0.w = numer muzyki SMS = indeks pliku .spm w banku (AB_MUSIC), sprawdzony przez wolajacego; a5, a6
;   Niszczy : d0-d2/a0-a1/a3 (pozostale rejestry nietkniete - audio_events trzyma w nich stan)
; ---------------------------------------------------------------------
music_start:
        move.w  d0,d2
        bsr     music_stop
        movea.l AV_BANK(a5),a1
        add.w   d2,d2
        add.w   d2,d2                           ; * 4
        movea.l AB_MUSIC(a1,d2.w),a1            ; a1 = plik .spm
        lea     AV_MUS(a5),a0
        moveq   #0,d2                           ; d2 = 0, 4, 8: numer glosu * 4
.v:     move.l  SPM_OFS(a1,d2.w),d0
        add.l   a1,d0
        move.l  d0,VS_PTR(a0)                   ; poczatek strumienia glosu (adres bezwzgledny)
        move.l  SPM_LOOPOFS(a1,d2.w),d0
        beq.s   .nol                            ; 0 = bez petli
        add.l   a1,d0
.nol:   move.l  d0,VS_LOOP(a0)
        move.w  #-1,VS_WAIT(a0)                 ; pierwszy zeton w najblizszym ticku
        clr.w   VS_VOL(a0)
        lea     VS_SIZE(a0),a0
        addq.w  #4,d2
        cmp.w   #12,d2
        blo.s   .v
        clr.w   AV_ACC(a5)
        clr.w   AV_LOOPS(a5)
        move.w  #TEMPO_NORMAL,AV_TEMPO(a5)      ; start utworu przywraca tempo 1,00 (jak snddrv_play_music); buty zglaszaja TEMPO 1 ponownie
        move.b  #3,AV_LIVE(a5)
        move.b  #1,AV_ACTIVE(a5)
        rts

; ---------------------------------------------------------------------
; audio_events - zdarzenia dzwiekowe rdzenia (plan-rdzen.md 4.3); raz na tick logiki, POZA przerwaniem
;   Wejscie : a0 = &ae_n (bajt liczby wpisow, pod a0+1 zero, wpisy 2 B od a0+2: cmd.b, arg.b; jak ae_n/ae_q w state.i)
;   Niszczy : d0-d1/a0-a1 (reszta zachowana)
;   Maskowanie: SR |= $0300 (poziomy 1-3) na czas przetwarzania; stan audio zmienia tylko audio_tick z VERTB (poziom 3),
;     inne przerwania (CIA, wyzsze) go nie dotykaja; zadanie VERTB zostaje oczekujace (nie ginie), opoznienie to
;     kilkaset cykli. Wymaga trybu nadzorcy (or.w #..,sr).
;   Zdarzenia: MUSIC n (ten sam utwor wciaz gra = ignorowane; oryginal robi to porownanie u wolajacego 00:2306, tu
;   w odtwarzaczu, bo kolejka rdzenia nie zna stanu), STOP, SFX n (priorytety w sfx.s), FADE_OUT (tylko gdy gra muzyka),
;   PAUSE/RESUME, TEMPO n (0 = 1,00; inne = TEMPO_FAST). Bledny MUSIC (poza zakresem, brak pliku w banku) jest ignorowany
;   i liczony w AV_ERRS.
; ---------------------------------------------------------------------
audio_events:
        movem.l d2-d5/a2-a6,-(sp)
        lea     aud_vars,a5
        lea     CUSTOM,a6
        move.w  sr,d4
        or.w    #$0300,sr
        moveq   #0,d3
        move.b  (a0),d3
        beq     .done
        lea     2(a0),a2                        ; a2 = wskaznik kolejki (nietykany przez podprocedury)
        subq.w  #1,d3
.next:  moveq   #0,d0
        move.b  (a2)+,d0                        ; komenda
        moveq   #0,d1
        move.b  (a2)+,d1                        ; argument
        subq.b  #AEV_MUSIC,d0
        beq.s   .music
        subq.b  #1,d0
        beq     .stop
        subq.b  #1,d0
        beq     .sfx
        subq.b  #1,d0
        beq     .fade
        subq.b  #1,d0
        beq     .pause
        subq.b  #1,d0
        beq     .resume
        subq.b  #1,d0
        beq     .tempo
        bra     .bad
.music: cmp.w   #AEV_MAXMUSIC,d1
        bhs     .bad
        cmp.b   AV_CUR(a5),d1
        bne.s   .mnew
        tst.b   AV_ACTIVE(a5)
        beq.s   .mnew
        move.w  #TEMPO_NORMAL,AV_TEMPO(a5)      ; ten sam utwor wciaz gra: bez restartu, ale tempo wraca do 1,00 (jak SMS)
        bra     .nx
.mnew:  move.w  d1,d5                           ; d5 = numer SMS (< AEV_MAXMUSIC, sprawdzony wyzej)
        movea.l AV_BANK(a5),a1
        lsl.w   #2,d1                           ; AB_MUSIC jest indeksowany numerem SMS (nie ma juz music_tab.bin)
        tst.l   AB_MUSIC(a1,d1.w)
        beq     .bad                            ; plik tej muzyki niewczytany (inny akt) = zatrzymanie i AV_ERRS, jak "brak pliku"
        move.w  d5,d0                           ; d0 = indeks w AB_MUSIC = numer SMS
        bsr     music_start
        move.b  d5,AV_CUR(a5)
        bra     .nx
.stop:  bsr     music_stop
        bra     .nx
.sfx:   bsr     sfx_play                        ; d1 = numer efektu
        bra     .nx
.fade:  tst.b   AV_ACTIVE(a5)
        beq     .nx
        move.b  #1,AV_FADING(a5)
        clr.w   AV_FADE(a5)
        clr.w   AV_ATT(a5)
        lea     aud_fadetab,a0
        move.l  a0,AV_FADEROW(a5)               ; start od wiersza 0
        bsr     refresh_vols
        bra     .nx
.pause: bset    #AF_PAUSED,AV_FLAGS(a5)
        moveq   #0,d0
        move.w  d0,AUD0+AUD_VOL(a6)
        move.w  d0,AUD1+AUD_VOL(a6)
        move.w  d0,AUD2+AUD_VOL(a6)
        move.w  d0,AUD3+AUD_VOL(a6)
        bra     .nx
.resume:
        bclr    #AF_PAUSED,AV_FLAGS(a5)
        bsr     refresh_vols
        bra     .nx
.tempo: move.w  #TEMPO_NORMAL,AV_TEMPO(a5)
        tst.b   d1
        beq     .nx
        move.w  #TEMPO_FAST,AV_TEMPO(a5)
        bra     .nx
.bad:   addq.b  #1,AV_ERRS(a5)
.nx:    dbf     d3,.next
.done:  move.w  d4,sr
        movem.l (sp)+,d2-d5/a2-a6
        rts

; ---------------------------------------------------------------------
        section bss,bss
        even
aud_vars:       ds.b    AV_SIZE                 ; wszystkie zmienne odtwarzacza (offsety AV_* w audio_hw.i)
aud_fadetab:    ds.b    FADE_ROWS*FADE_ROW      ; tablica wyciszania: [att][vol] -> vol po wyciszeniu
        even
