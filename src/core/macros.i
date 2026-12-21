; ---------------------------------------------------------------------
; macros.i - makra i stale rdzenia logiki gry (src/core, src/obj)
; docs/plan-rdzen.md 3.1-3.3, 4.1, 4.3.  Skladnia Motorola (vasm), -m68000.
;
; Zawsze razem z:  include "gen/state.i"  (offsety pol stanu wzgledem a5, generowane).
; Konwencja przekladu Z80 -> 68k (plan 3.1): A = d0.b, BC/DE/HL = d1/d2/d3.w, wskazniki a0/a1,
;   IX = a2 (rekord obiektu), IY = a5 (baza stanu), a4 = baza obrazu ROM SMS (stala), a6 nieuzywany.
; Kolejnosc includow: include "core/macros.i" (z -Isrc), potem include "gen/state.i" (z -Iinclude).
; ---------------------------------------------------------------------

        ifnd CORE_MACROS_I
CORE_MACROS_I equ 1

; --- kody zdarzen dzwiekowych audio_events (plan 4.3): ae_q = pary (cmd.b, arg.b), numery arg jak w SMS ---
SND_MUSIC       equ 1           ; rst $18  - utwor arg
SND_STOP        equ 2           ; rst $20  - zatrzymaj muzyke
SND_SFX         equ 3           ; rst $28  - efekt arg
SND_FADE_OUT    equ 4           ; fade_out_and_stop_level 00:20B8
SND_PAUSE       equ 5           ; pauza
SND_RESUME      equ 6           ; snddrv_resume_music
SND_TEMPO       equ 7           ; tempo muzyki: buty 1, koniec 0
SND_QUEUE_MAX   equ 8           ; pojemnosc kolejki (wpisow po 2 B)

; --- status zwracany przez core_tick (d0.w, plan 4.1) ---
ST_PLAY         equ 0           ; gra
ST_LEVEL_READY  equ 1           ; poziom gotowy (krok -16 nowego segmentu)
ST_TRANSITION   equ 2           ; przejscie (wygaszanie, przerwa)
ST_TALLY        equ 3           ; ekran wyniku
ST_GAMEOVER     equ 4           ; game over
ST_NEXTLEVEL    equ 6           ; (FLOW_ACTS) rdzen ustawil g_level (i flow_act = numer aktu do zaladowania) i czeka na platforme:
                                ; flow_map = 1 mapa swiata, 0 czarny ekran; potem act_load, core_bind_level, core_init_level(flow_act, 0)
ST_TITLE        equ 5           ; koniec rozgrywki: platforma ma pokazac ekran tytulowy (tylko build z FLOW_TITLE: flow.s, tally.s);
                                ; rdzen po tym statusie nie jest tickowany, dopoki platforma nie wywola core_reset_game + core_init_level

; --- bity input_snapshot (core_tick, d0.w): bity 0-5 jak g_inputs_player_1 (aktywne zerem) ---
IN_UP           equ 0
IN_DOWN         equ 1
IN_LEFT         equ 2
IN_RIGHT        equ 3
IN_BTN1         equ 4           ; fire Amigi zeruje b4 i b5 (przycisk 1; IRQ zeruje b5 tez przy samym b4 = 0)
IN_BTN2         equ 5
IN_PAUSE_EDGE   equ 8           ; zbocze pauzy, aktywne JEDYNKA

; ---------------------------------------------------------------------
; LDW_LE src,dn - odczyt slowa little-endian (para bajtow SMS: lo pod src, hi pod src+1) do dn.w.
;   src : dowolny tryb adresowania, ADRES PARZYSTY (move.w; nieparzysty = Address Error na 68000!)
;   dn  : rejestr danych, starsze 16 bitow bez zmian
;   Flagi: N/Z wg wyniku (po rol.w), V = 0, C = bit 0 wyniku (rol.w #8 wpisuje do C bit wyrotowany jako ostatni), X bez zmian.
;   Koszt: move.w 8+ cykli + rol.w #8 (6 + 2*8 = 22) = ok. 30 cykli.
; Uzywac dla pol "u16" (stan natywny jest BE - wtedy zwykle move.w) lub dla bajtow SMS w "raw"
; ulozonych parzyscie. Dla nieparzystych adresow: LDW_LEB.
; ---------------------------------------------------------------------
LDW_LE  macro
        move.w  \1,\2           ; bajty w kolejnosci SMS: lo, hi -> w dn.w: lo w starszym bajcie
        rol.w   #8,\2           ; zamiana bajtow: teraz dn.w = hi:lo (wartosc slowa Z80)
        endm

; STW_LE dn,dst - zapis slowa dn.w jako para bajtow little-endian (lo pod dst). dn zachowany.
;   dst : dowolny tryb, ADRES PARZYSTY. Flagi zmienione. Koszt: 2 x rol.w #8 (44) + move.w.
STW_LE  macro
        rol.w   #8,\1           ; dn.w = lo:hi (bajt lo w starszym bajcie = pierwszy w pamieci BE)
        move.w  \1,\2
        rol.w   #8,\1           ; przywroc dn
        endm

; LDW_LEB disp,an,dn - odczyt slowa LE z DOWOLNEGO (takze nieparzystego) adresu disp(an) bajtami.
;   dn.w = (disp+1)(an)<<8 | disp(an); starsze 16 bitow dn bez zmian. Flagi: wg ostatniego move.b.
;   Koszt: 2 x move.b (12) + lsl.w #8 (22) = ok. 46 cykli.
LDW_LEB macro
        move.b  \1+1(\2),\3     ; hi
        lsl.w   #8,\3
        move.b  \1(\2),\3       ; lo
        endm

; STW_LEB dn,disp,an - zapis dn.w jako slowa LE bajtami pod disp(an) (dowolny adres). dn zachowany.
STW_LEB macro
        move.b  \1,\2(\3)       ; lo
        ror.w   #8,\1
        move.b  \1,\2+1(\3)     ; hi
        rol.w   #8,\1           ; przywroc dn
        endm

; ---------------------------------------------------------------------
; RDW_ROM an,dn - odczyt slowa LE z obrazu danych ROM SMS: an = wskaznik NA OBRAZ (a4 + adres SMS),
;   dowolna parzystosc (adresy w ROM bywaja nieparzyste). dn.w = slowo Z80; starsze bity dn bez zmian.
;   an bez zmian. Flagi wg move.b. Koszt ok. 46 cykli.
; ---------------------------------------------------------------------
RDW_ROM macro
        move.b  1(\1),\2        ; hi
        lsl.w   #8,\2
        move.b  (\1),\2         ; lo
        endm

; ROMPTR dn,an - an = a4 + dn.w (adres SMS < $8000 -> wskaznik na obraz ROM). dn.w traktowane ze znakiem,
;   dlatego adres SMS musi byc < $8000. Flagi bez zmian. Koszt: lea (d8,An,Dn.w) = 12 cykli.
ROMPTR  macro
        lea     (a4,\1.w),\2
        endm

; ---------------------------------------------------------------------
; SFX n / MUSIC n / MSTOP - zdarzenia dla kolejki audio_events (src/core/snd.s, plan 4.3).
;   Odpowiedniki rst $28 / rst $18 / rst $20 oryginalu. NIE niszcza rejestrow (d0 zachowany przez stos).
;   Flagi CCR NIE sa zachowane (move/bsr) - zdecydowac o C przed uzyciem (scc) albo wolac przed testem.
;   n : stala (numer jak w SMS) - tez rejestr nie jest dozwolony (uzyj SFXD z d0.b).
;   Koszt: ok. 70 cykli (+ snd_event ok. 60).
; ---------------------------------------------------------------------
SFX     macro
        move.l  d0,-(sp)
        move.w  #(SND_SFX<<8)|(\1),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

MUSIC   macro
        move.l  d0,-(sp)
        move.w  #(SND_MUSIC<<8)|(\1),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

MSTOP   macro
        move.l  d0,-(sp)
        move.w  #(SND_STOP<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

; SFXD / MUSICD - jak SFX / MUSIC, numer w d0.b (d0.b w wywolaniu; d0 po makrze bez zmian).
SFXD    macro
        move.l  d0,-(sp)
        and.w   #$00FF,d0
        or.w    #(SND_SFX<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

MUSICD  macro
        move.l  d0,-(sp)
        and.w   #$00FF,d0
        or.w    #(SND_MUSIC<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

; FADEOUT (fade_out_and_stop_level 00:20B8), SNDPAUSE, SNDRESUME (snddrv_resume_music), SNDTEMPO n (buty: 1, koniec: 0)
; - zdarzenia bez argumentu (poza TEMPO); rejestry zachowane, flagi nie.
FADEOUT macro
        move.l  d0,-(sp)
        move.w  #(SND_FADE_OUT<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

SNDPAUSE macro
        move.l  d0,-(sp)
        move.w  #(SND_PAUSE<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

SNDRESUME macro
        move.l  d0,-(sp)
        move.w  #(SND_RESUME<<8),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

SNDTEMPO macro
        move.l  d0,-(sp)
        move.w  #(SND_TEMPO<<8)|(\1),d0
        bsr     snd_event
        move.l  (sp)+,d0
        endm

; ---------------------------------------------------------------------
; LEA_TABS off,an - an = adres w tablicach rdzenia (core_tabs.bin, BE): an = nat_tabs_ptr(a5) + off.
;   off : stala TABS_* z gen/coredata.i. Wymaga a5 = baza stanu. Flagi bez zmian (movea, lea). Koszt: 16 + 8 = 24 cykle.
; ---------------------------------------------------------------------
LEA_TABS macro
        movea.l nat_tabs_ptr(a5),\2
        lea     \1(\2),\2
        endm

; ---------------------------------------------------------------------
; TODO id - zaslepka: zlicza wejscie w dbg_todo (u16, nasycenie $7FFF) i zapamietuje id w dbg_todo_id.
;   id : liczba 0-65535 (rejestr zakresow: docs/harness-rdzenia.md) (kto ma wypelnic - patrz komentarz przy zaslepce). Niszczy flagi, rejestry bez zmian.
;   Wymaga a5 = baza stanu. Koszt: cmpi.w + beq + addq.w + move.w = ok. 54 cykle (tylko zaslepki).
; ---------------------------------------------------------------------
TODO    macro
        cmpi.w  #$7FFF,dbg_todo(a5)             ; nasycenie licznika (u16)
        beq.s   .todo_sat\@
        addq.w  #1,dbg_todo(a5)
.todo_sat\@:
        move.w  #(\1),dbg_todo_id(a5)
        endm

; ---------------------------------------------------------------------
; Flagi Z80 -> 68k (plan 3.2): konwencja "C jak w Z80" i "X = C" przed adc/sbc (addx/subx/abcd/sbcd).
;   SETC : C = 1 (X bez zmian)           ori  #$01,ccr  (uzyj tuz przed rts; wynik wyjsciowy w C)
;   CLRC : C = 0 (X bez zmian)           andi #$FE,ccr
;   SETX : X = 1                         ori  #$10,ccr
;   CLRX : X = 0 - przed pierwszym addx/subx/abcd/sbcd gdy Z80 mial `and a` (C = 0)  andi #$EF,ccr
;   Uwaga: cmp/tst/move/operacje logiczne NIE ustawiaja X - przeniesienie do addx/abcd musi pochodzic
;   z add/sub/neg/przesuniec albo z SETX/CLRX. Zakaz: move sr,<ea> (uprzywilejowane od 68010),
;   move ccr,<ea> (brak na 68000) - decyzje o C przechwytywac przez scc.
; ---------------------------------------------------------------------
SETC    macro
        ori     #$01,ccr
        endm
CLRC    macro
        andi    #$FE,ccr
        endm
SETX    macro
        ori     #$10,ccr
        endm
CLRX    macro
        andi    #$EF,ccr
        endm

; ---------------------------------------------------------------------
; CORE_ENTER / CORE_LEAVE - prolog i epilog publicznych wejsc rdzenia (ABI AGENTS.md 6):
;   zachowuje d2-d7/a2-a6, laduje a5 = baza stanu, a4 = baza obrazu ROM z core_ctx (ustawia core_bind).
;   d0-d1/a0-a1 sa argumentami / rejestrami roboczymi, wynik w d0.
; core_ctx (src/core/core.s): +0 long baza stanu; a4 = nat_rom_a4(a5) = adres obrazu ROM - CORE_ROM_BASE.
; ---------------------------------------------------------------------
CORE_ENTER macro
        movem.l d2-d7/a2-a6,-(sp)
        movea.l core_ctx,a5             ; baza stanu (ustawia core_bind)
        movea.l nat_rom_a4(a5),a4       ; baza obrazu ROM SMS (pole natywne, core_bind +0)
        endm
CORE_LEAVE macro
        movem.l (sp)+,d2-d7/a2-a6
        rts
        endm

        include "far.i"                 ; FCALL/FJMP/FBEQ/FBNE (dalekie skoki w DEBUG)

        endif
