; =====================================================================
; sfx.s - efekty dzwiekowe na AUD3 (WP-P5, plan-platforma.md par. 8.6)
;
; Efekt = jeden glos (strumien zetonow jak w muzyce, bank sfx.bin, tools/audio/spm.py). Gra na kanale 3 przez makro VOICE
; z player.s (audio_tick wola je co VBlank). Efekt nie wycisza muzyki (osobny kanal, jak port Atari).
; Priorytet jak sterownik SMS (snddrv_play_sound 03:4171): nowy efekt przyjety, gdy nic nie gra albo jego priorytet
; (1 wazniejszy, 2 zwykly) jest <= biezacego; ten sam priorytet wymienia efekt (restart od poczatku).
; Zmiana fali/okresu w AUD3 bez restartu DMA (kanal gra fale ciszy miedzy efektami).
; Zmienne efektu: AV_SFX, AV_SFXCUR, AV_SFXPRIO w bloku aud_vars (audio_hw.i).
; =====================================================================

        include "platform.i"
        include "macros.i"
        include "audio_hw.i"

        xdef    sfx_play

        section code,code

; ---------------------------------------------------------------------
; sfx_play - start efektu z kontrola priorytetu
;   Wejscie : d1.w = numer efektu SMS (0..); numer poza bankiem ignorowany; a5 = aud_vars, a6 = CUSTOM
;   Wyjscie : AV_SFXCUR = numer (gdy przyjety); pierwszy zeton w audio_tick; glosnosc AUD3 zerowana od razu, zeby efekt
;             zaczynajacy sie od ciszy nie dziedziczyl glosnosci zastapionego (VOL zapisuje dopiero zeton)
;   Niszczy : d0-d1/a0-a1
;   Oryginal: snddrv_play_sound 03:4171 (priorytet i kanal z sound_effect_ptr_table 03:4740)
; ---------------------------------------------------------------------
sfx_play:
        movea.l AV_BANK(a5),a0
        movea.l AB_SFX(a0),a0
        cmp.w   SFX_N(a0),d1
        bhs.s   .ign                            ; brak takiego efektu
        move.w  d1,d0
        lsl.w   #2,d0
        move.l  SFX_TAB(a0,d0.w),d0             ; offset efektu od poczatku pliku
        movea.l a0,a1
        adda.l  d0,a1                           ; a1 = efekt: prio.b, flagi.b, loop_ofs.w, zetony
        move.b  (a1),d0                         ; priorytet nowego
        cmp.b   #NO_SFX,AV_SFXCUR(a5)
        beq.s   .take                           ; nic nie gra
        cmp.b   AV_SFXPRIO(a5),d0
        bhi.s   .ign                            ; nowy mniej wazny (wieksza liczba) - odrzucony
.take:  move.b  d0,AV_SFXPRIO(a5)
        move.b  d1,AV_SFXCUR(a5)
        moveq   #0,d0
        btst    #0,1(a1)
        beq.s   .nol
        move.w  2(a1),d0                        ; loop_ofs od poczatku efektu
        add.l   a1,d0
.nol:   move.l  d0,AV_SFX+VS_LOOP(a5)           ; 0 = bez petli
        addq.l  #4,a1
        move.l  a1,AV_SFX+VS_PTR(a5)
        move.w  #-1,AV_SFX+VS_WAIT(a5)          ; pierwszy zeton w najblizszym ticku
        moveq   #0,d0
        move.w  d0,AV_SFX+VS_VOL(a5)
        move.w  d0,AUD3+AUD_VOL(a6)
.ign:   rts
