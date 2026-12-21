; =====================================================================
; snd.s - kolejka zdarzen dzwiekowych audio_events (docs/plan-rdzen.md 4.3)
;
; Rdzen nie gra dzwieku - zglasza zdarzenia platformie. Kolejka jest zerowana na poczatku kazdego ticku
; (snd_clear wolane z core_tick*), zawiera do SND_QUEUE_MAX = 8 wpisow (cmd.b, arg.b):
;   1 MUSIC n (rst $18)  2 STOP (rst $20)  3 SFX n (rst $28)  4 FADE_OUT (fade_out_and_stop_level 00:20B8)
;   5 PAUSE  6 RESUME (snddrv_resume_music)  7 TEMPO n (buty: 1, koniec: 0). Numery jak w SMS.
; MUSIC aktualizuje g_current_music i zeruje znacznik tempa butow (sonic_tempo_fast): MUSIC przywraca tempo normalne. Przepelnienie: wpis przepada, ae_lost++ (harness sprawdza, R-7).
; Priorytety efektow rozstrzyga platforma. Makra SFX/MUSIC/MSTOP (macros.i) wolaja snd_event.
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    snd_clear
        xdef    snd_event

        section code,code

; ---------------------------------------------------------------------
; snd_clear - zeruje kolejke zdarzen (poczatek ticku)
;   Wejscie : a5 = baza stanu;  Wyjscie : ae_n = 0 (ae_lost zostaje: licznik kumulatywny)
;   Niszczy : nic (flagi tak)
;   Oryginal: brak (nowe: w SMS dzwiek jest sterowany wprost przez rst $18/$20/$28)
; ---------------------------------------------------------------------
snd_clear:
        clr.b   ae_n(a5)
        rts

; ---------------------------------------------------------------------
; snd_event - dodaje zdarzenie do kolejki
;   Wejscie : a5 = baza stanu;  d0.w = (cmd << 8) | arg
;   Wyjscie : ae_n zwiekszone (albo ae_lost przy przepelnieniu); MUSIC ustawia g_current_music = arg
;   Niszczy : nic z rejestrow (d1, a0 zachowane), flagi tak
;   Oryginal: rst $18 / $20 / $28 (00:0018, 00:0020, 00:0028 - wejscia sterownika dzwieku)
;   Koszt: ok. 70 cykli
; ---------------------------------------------------------------------
snd_event:
        movem.l d1/a0,-(sp)
        moveq   #0,d1
        move.b  ae_n(a5),d1                     ; d1 = liczba wpisow
        cmpi.b  #SND_QUEUE_MAX,d1
        bcc.s   .full                           ; ae_n >= 8: brak miejsca
        lea     ae_q(a5),a0
        add.w   d1,d1                           ; 2 B na wpis
        move.w  d0,(a0,d1.w)                    ; cmd.b, arg.b (slowo BE: cmd pod nizszym adresem); offset parzysty
        addq.b  #1,ae_n(a5)
        bra.s   .music
.full:
        addq.b  #1,ae_lost(a5)                  ; utracone zdarzenie (harness: powinno byc 0)
.music:
        cmpi.w  #((SND_MUSIC+1)<<8),d0          ; cmd == SND_MUSIC (1)? slowo mniejsze niz $0200 i >= $0100
        bcc.s   .done
        cmpi.w  #(SND_MUSIC<<8),d0
        bcs.s   .done
        move.b  d0,g_current_music(a5)          ; MUSIC n -> g_current_music = n (00:2306 porownuje z tym polem)
        clr.b   sonic_tempo_fast(a5)            ; snddrv_play_music przywraca tempo normalne (buty ustawiaja je znow w nastepnym ticku, 01:49CA)
.done:
        movem.l (sp)+,d1/a0
        rts
