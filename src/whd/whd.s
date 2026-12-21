; whd.s - zakonczenie gry pod WHDLoad (wersja WHDLoad, issue #35): wyjscie klawiszem i zrzut awarii
;
; Kompilowany tylko w buildzie --media whd (-DWHDLOAD=1; tools/steps/40_asm.py). Baza resload i kod klawisza wyjscia
; (ws_keyexit z naglowka Slave'a, ewentualnie nadpisany opcja QuitKey) przychodza z src/boot/slave.s przez startup.s (_start).
; resload_Abort wchodzi sie przez rts/jmp, nigdy jsr, i nie wraca (wzor: Src/slave-examples/ik+.asm - wyjscie wprost z przerwania).

        include "platform.i"
        include "whd.i"

        xdef    whd_resload, whd_keyexit, whd_quit, whd_crash, whd_fail, whd_fail_data, whd_fail_cfg

        section code,code

; ----------------------------------------------------------------------
; whd_quit - normalne wyjscie do systemu (klawisz QuitKey): resload_Abort(TDREASON_OK). Nie wraca.
;   Wejscie : -  (wolno z przerwania PORTS: input.s wola wprost z haka klawiatury)
;   Wyjscie : nie wraca   Niszczy: wszystko (po wyjsciu stan gry nie ma znaczenia)
;   Algorytm: przerwania maskowane (ori #$0700), stos: powod = TDREASON_OK; adres resload+RL_ABORT na stosie i rts.
; ----------------------------------------------------------------------
whd_quit:
        ori.w   #$0700,sr               ; nic nie przerwie wyjscia (w przerwaniu IPL juz podniesiony)
        pea     TDREASON_OK             ; (a7) = powod ($ffffffff: slowo -1 rozszerzone znakiem)
        move.l  whd_resload,-(sp)
        addq.l  #RL_ABORT,(sp)          ; adres resload_Abort jako adres powrotu
        rts                             ; skok do resload_Abort (wejscie przez rts, jak w przykladach WHDLoad)

; ----------------------------------------------------------------------
; whd_crash - zrzut awarii dla WHDLoad: resload_Abort(TDREASON_DEBUG, PC, SR). Nie wraca.
;   Wejscie : d0 = PC awarii, d1 = SR awarii (mlodsze slowo)
;   Wyjscie : nie wraca
;   Algorytm: stos (od wierzcholka): powod, pierwotny = PC, wtorny = SR; WHDLoad zapisuje zrzut (whdl_coredump) i wraca do systemu.
;   Wolane z crash (debug.s) PO zrzucie na port szeregowy.
; ----------------------------------------------------------------------
whd_crash:
        ori.w   #$0700,sr
        and.l   #$ffff,d1
        move.l  d1,-(sp)                ; wtorny = SR
        move.l  d0,-(sp)                ; pierwotny = PC
        pea     TDREASON_DEBUG
        move.l  whd_resload,-(sp)
        addq.l  #RL_ABORT,(sp)
        rts

; ----------------------------------------------------------------------
; whd_fail - blad krytyczny gry pod WHDLoad: resload_Abort(TDREASON_FAILMSG, tekst). Nie wraca.
;   Wejscie : a0 = adres tekstu (ASCII zakonczony zerem; WHDLoad pokazuje go w oknie, z NoReq tylko wraca do systemu)
;   Wyjscie : nie wraca
;   Algorytm: jak whd_crash: stos (od wierzcholka) powod, pierwotny = tekst; wejscie do resload_Abort przez rts.
;   Zastepuje petle "czerwony ekran, bez konca" z main.s (fatal_*), actbind.s (act_fatal) i cells.s/blitq.s (cells_fatal, bq_fatal):
;   pod WHDLoad gra ma zawsze wrocic do systemu (na 68000 klawisz wyjscia nie dziala przy wylaczonych przerwaniach).
; whd_fail_data - j.w. ze stalym tekstem o uszkodzonych danych gry (obraz dysku, suma katalogu, plik aktu, zasoby)
; whd_fail_cfg  - j.w. ze stalym tekstem o bledzie konfiguracji (asercje ukladu / blittera)
; ----------------------------------------------------------------------
whd_fail_data:
        lea     m_data(pc),a0
        bra.s   whd_fail
whd_fail_cfg:
        lea     m_cfg(pc),a0
whd_fail:
        ori.w   #$0700,sr
        move.l  a0,-(sp)                ; pierwotny = tekst
        pea     TDREASON_FAILMSG        ; powod
        move.l  whd_resload,-(sp)
        addq.l  #RL_ABORT,(sp)
        rts                             ; skok do resload_Abort

m_data: dc.b    "SonicAmi500: game data error (disk image damaged?)",0
m_cfg:  dc.b    "SonicAmi500: internal error (see serial log)",0
        even

        section bss,bss
        even
whd_resload:    ds.l    1               ; baza resload (a1 z wejscia do _start)
whd_keyexit:    ds.b    1               ; surowy kod klawisza wyjscia (0 = wylaczony); czyta input.s
        even
