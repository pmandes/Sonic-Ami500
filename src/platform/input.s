; =====================================================================
; input.s - wejscie: joystick port 2, drugi przycisk (pin 9), klawiatura CIA-A (WP-P7, plan-platforma.md par. 9)
;
; Joystick (port 2 = JOY1DAT): prawo = b1, lewo = b9, dol = b1 xor b0, gora = b9 xor b8.
; Fire: CIA-A PRA b7 (aktywny niski). Pin 9: POTGOR b14 (aktywny niski) po POTGO = $C000.
; input_snapshot: format SMS g_inputs_player_1 (bity aktywne ZEREM): b0 gora, b1 dol, b2 lewo, b3 prawo,
;   b4 przycisk 1, b5 przycisk 2 (fire zeruje b4 i b5, pin 9 tylko b5 - oba to skok), b6-b7 = 1;
;   b8 = zbocze pauzy (aktywne JEDYNKA, jedno na nacisniecie P).
; Odpowiednik w oryginale SMS: poll_player_1_inputs 00:05A7 (w IRQ: odczyt portu $DC, bity aktywne zerem -> g_inputs_player_1);
;   Amiga: JOY1DAT + CIA-A PRA + POTGOR zamiast portu $DC; pauza SMS (przycisk PAUSE, NMI) -> klawisz P.
; Klawiatura: przerwanie poziomu 2 (haczyk IRQH_PORTS): SP -> SDR, kod = ror(not SDR, 1), handshake
;   (CRA b6 = 1 przez >= 85 us mierzone timerem A CIA-A jednostrzalowo, 61 taktow E; koniec w przerwaniu TA).
;   Bez petli opozniajacych.
; =====================================================================

        include "platform.i"
        include "gen/assets.i"
        include "hud.i"
        include "macros.i"

        ifd     TITLE_JOY
        xdef    in_test_btn
        else
        ifd     MAP_JOY
        xdef    in_test_btn
        endc
        endc
        xdef    input_init, input_poll, input_decode, input_ports_hook, input_kbd_byte
        xdef    input_snapshot, in_key_down, in_pause_cnt, in_f10_cnt, in_f1_cnt, in_esc_cnt
        xdef    in_key_events, in_key_special, in_key_last, in_key_sum, in_hs_cnt
        xref    irq_set_hook
        ifd     WHDLOAD
        xref    whd_keyexit, whd_quit
        endc

HS_TICKS        equ 142         ; 142 x 1,41 us (E PAL 709379 Hz) = 200 us (wymagane >= 85 us; zapas dla wolnych klawiatur)

; Bity JOY1DAT (joystick port 2)
JOYB_RIGHT      equ 1           ; prawo = b1
JOYB_LEFT       equ 9           ; lewo = b9
JOYB_DOWN_X     equ 0           ; dol = b1 xor b0 (po lsr #1 + eor: bit 0)
JOYB_UP_X       equ 8           ; gora = b9 xor b8 (po lsr #1 + eor: bit 8)

        section code,code

; ----------------------------------------------------------------------
; input_init - zeruje stan, ustawia POTGO i instaluje haczyk PORTS
;   Wejscie : a6 = CUSTOM   Wyjscie: -   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
input_init:
        lea     in_vars,a0
        moveq   #(in_vars_end-in_vars)/2-1,d1
.z:     clr.w   (a0)+
        dbf     d1,.z
        move.w  #IN_IDLE,input_snapshot
        move.w  #POTGOF_OUTRY|POTGOF_DATRY,POTGO(a6)        ; pin 9 portu 2: wyjscie wysokie (linia czytana przez POTGOR b14)
        move.b  #0,CIAA+CIACRA         ; SP = wejscie, timer A stop (move zamiast clr: clr czyta rejestr)
        lea     input_ports_hook,a0
        moveq   #IRQH_PORTS,d0
        bsr     irq_set_hook
        rts

; ----------------------------------------------------------------------
; input_decode - czysta funkcja: rejestry sprzetowe -> input_snapshot (bez zbocza pauzy)
;   Wejscie : d0.w = JOY1DAT, d1.b = CIA-A PRA, d2.w = POTGOR
;   Wyjscie : d0.w = snapshot (b0-b5 aktywne zerem, b6-b7 = 1, b8-b15 = 0)
;   Niszczy : d0 (d1-d2 bez zmian)
;   Koszt   : ok. 150 cykli
; ----------------------------------------------------------------------
input_decode:
        movem.l d3-d4,-(sp)
        move.w  d0,d3                   ; d3 = JOY1DAT
        lsr.w   #1,d0
        eor.w   d3,d0                   ; b0 = b1^b0 (dol), b8 = b9^b8 (gora)
        move.w  #IN_IDLE,d4
        btst    #JOYB_UP_X,d0
        beq.s   .nu
        bclr    #INB_UP,d4
.nu:    btst    #JOYB_DOWN_X,d0
        beq.s   .nd
        bclr    #INB_DOWN,d4
.nd:    btst    #JOYB_LEFT,d3
        beq.s   .nl
        bclr    #INB_LEFT,d4
.nl:    btst    #JOYB_RIGHT,d3
        beq.s   .nr
        bclr    #INB_RIGHT,d4
.nr:    btst    #CIAB_GAMEPORT1,d1      ; fire portu 2 (aktywny = 0)
        bne.s   .nf
        bclr    #INB_BTN1,d4
        bclr    #INB_BTN2,d4
.nf:    btst    #POTGORB_DATRY,d2       ; pin 9 (aktywny = 0)
        bne.s   .n2
        bclr    #INB_BTN2,d4
.n2:    move.w  d4,d0
        ori.w   #IN_UNUSED,d0            ; b6-b7 = 1
        movem.l (sp)+,d3-d4
        rts

; ----------------------------------------------------------------------
; input_poll - odczyt sprzetu (wolac raz na ramke po VBlank) i aktualizacja input_snapshot
;   Wejscie : a6 = CUSTOM   Wyjscie: d0.w = snapshot   Niszczy: d0-d1
;   Zbocze pauzy: b8 = 1 jesli od ostatniego poll przybyl nacisniety P.
; ----------------------------------------------------------------------
input_poll:
        move.l  d2,-(sp)
        move.w  JOY1DAT(a6),d0
        move.b  CIAA+CIAPRA,d1
        move.w  POTGOR(a6),d2
        move.w  #POTGOF_OUTRY|POTGOF_DATRY,POTGO(a6)        ; odnow linie pin 9 co ramke
        ifd     TITLE_JOY
        tst.b   in_test_btn
        beq.s   .tj
        ifd     JOY_FIRE
        bclr    #CIAB_GAMEPORT1,d1              ; TEST (DEBUG, JOY_FIRE): fire = przycisk 1 (CIA-A PRA b7 = 0), ta sama droga dekodowania co sprzet
        else
        bclr    #POTGORB_DATRY,d2               ; TEST (DEBUG): przycisk 2 (pin 9) wcisniety - ta sama droga dekodowania co sprzet
        endc
.tj:
        else
        ifd     MAP_JOY
        tst.b   in_test_btn
        beq.s   .tj
        ifd     JOY_FIRE
        bclr    #CIAB_GAMEPORT1,d1
        else
        bclr    #POTGORB_DATRY,d2
        endc
.tj:
        endc
        endc
        bsr     input_decode
        move.w  in_pause_cnt,d1
        cmp.w   in_pause_seen,d1
        beq.s   .nop
        addq.w  #1,in_pause_seen
        ori.w   #1<<INB_PAUSE,d0
.nop:   move.w  d0,input_snapshot
        move.l  (sp)+,d2
        rts

; ----------------------------------------------------------------------
; input_ports_hook - haczyk IRQH_PORTS (poziom 2). Wejscie: d0.b = ICR CIA-A, a6 = CUSTOM.
;   Niszczy d0-d1/a0-a1 (wolno). TA: koniec handshake (CRA = 0). SP: odbior bajtu i start handshake.
;   Koszt: SP ok. 300 cykli + input_kbd_byte; TA ok. 30 cykli.
; ----------------------------------------------------------------------
input_ports_hook:
        move.b  d0,d1
        btst    #CIAICRB_TA,d1
        beq.s   .nota
        move.b  #0,CIAA+CIACRA         ; koniec handshake: SP = wejscie (KDAT zwolniony), timer stop
        addq.w  #1,in_hs_cnt
.nota:  btst    #CIAICRB_SP,d1
        beq.s   .done
        move.b  CIAA+CIASDR,d0          ; odbior bajtu (kasuje stan SP po stronie klawiatury po handshake)
        not.b   d0
        ror.b   #1,d0                   ; b7 = puszczenie, b0-b6 = kod
        ; handshake: KDAT nisko przez >= 85 us
        move.b  #0,CIAA+CIACRA         ; timer stop, ladowanie zatrzasku
        move.b  #HS_TICKS,CIAA+CIATALO
        move.b  #0,CIAA+CIATAHI
        move.b  #CIACRAF_SPMODE|CIACRAF_RUNMODE|CIACRAF_LOAD|CIACRAF_START,CIAA+CIACRA
        bsr     input_kbd_byte
.done:  rts

; ----------------------------------------------------------------------
; input_kbd_byte - logika klawisza (bez sprzetu; testowalna)
;   Wejscie : d0.b = kod z bitem 7 = puszczenie
;   Niszczy : d0-d1/a0-a1
;   Algorytm: kody >= $78 (zarezerwowane: reset, bufor) tylko liczone; bitmapa klawiszy wcisnietych odsiewa
;             powtorzenia; nacisniecia P/F10/F1/ESC zwiekszaja liczniki zdarzen.
; ----------------------------------------------------------------------
input_kbd_byte:
        move.l  d2,-(sp)
        move.b  d0,in_key_last+1
        moveq   #0,d1
        move.b  d0,d1
        add.w   d1,in_key_sum           ; suma kontrolna (bajty wejsciowe)
        addq.l  #1,in_key_events
        move.b  d0,d2                   ; d2.b = kod z flaga puszczenia
        andi.w  #KEY_CODE_MASK,d1       ; d1 = numer klawisza
        cmpi.w  #KEY_SPECIAL_MIN,d1
        blo.s   .key
        addq.w  #1,in_key_special
        ; utrata synchronizacji / przepelnienie / start strumienia: puszczenia moglo zabraknac -> zapomnij wcisniete klawisze
        cmpi.w  #KEY_LOSTSYNC,d1
        beq.s   .forget
        cmpi.w  #KEY_OVERFLOW,d1
        beq.s   .forget
        cmpi.w  #KEY_STREAMSTART,d1
        bne.s   .out
.forget: lea    in_key_down,a0
        moveq   #0,d0
        move.l  d0,(a0)+                ; bitmapa 16 B = 4 x long
        move.l  d0,(a0)+
        move.l  d0,(a0)+
        move.l  d0,(a0)+
        bra.s   .out
.key:   lea     in_key_down,a0
        move.w  d1,d0
        lsr.w   #3,d0
        lea     (a0,d0.w),a0            ; bajt bitmapy
        tst.b   d2
        bmi.s   .release
        bset    d1,(a0)                 ; bit = numer klawisza mod 8
        bne.s   .out                    ; byl juz wcisniety: powtorzenie
        ifd     WHDLOAD
        move.b  whd_keyexit,d0          ; WHDLoad: klawisz wyjscia (ws_keyexit / opcja QuitKey; 0 = brak) -> resload_Abort(TDREASON_OK)
        beq.s   .nq                     ; (na 68010+ WHDLoad obsluguje QuitKey tez sam; na 68000 to zadanie programu)
        cmp.b   d0,d1
        beq     whd_quit                ; wyjscie wprost z przerwania, nie wraca
.nq:
        endc
        cmpi.w  #KEY_P,d1
        bne.s   .k1
        addq.w  #1,in_pause_cnt
        bra.s   .out
.k1:    cmpi.w  #KEY_F10,d1
        bne.s   .k2
        addq.w  #1,in_f10_cnt
        bra.s   .out
.k2:    cmpi.w  #KEY_F1,d1
        bne.s   .k3
        addq.w  #1,in_f1_cnt
        bra.s   .out
.k3:    cmpi.w  #KEY_ESC,d1
        bne.s   .out
        addq.w  #1,in_esc_cnt
        bra.s   .out
.release:
        bclr    d1,(a0)
.out:   move.l  (sp)+,d2
        rts

        section bss,bss
        even
in_vars:
in_key_down:    ds.b    16              ; bitmapa 128 klawiszy (1 = wcisniety)
in_key_events:  ds.l    1               ; liczba odebranych bajtow klawiatury
in_key_sum:     ds.w    1
in_key_special: ds.w    1
in_pause_cnt:   ds.w    1
in_pause_seen:  ds.w    1
in_f10_cnt:     ds.w    1
in_f1_cnt:      ds.w    1
in_esc_cnt:     ds.w    1
in_hs_cnt:      ds.w    1               ; liczba zakonczonych handshake (przerwan TA)
in_key_last:    ds.w    1               ; ostatni kod w mlodszym bajcie (adres +1)
in_vars_end:
input_snapshot: ds.w    1
        ifd     TITLE_JOY
in_test_btn:    ds.b    1               ; TEST (TITLE_JOY/MAP_JOY): 1 = przycisk 2 wcisniety (ustawia titleflow.s)
        even
        else
        ifd     MAP_JOY
in_test_btn:    ds.b    1
        even
        endc
        endc
