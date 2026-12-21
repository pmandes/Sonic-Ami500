; whd.i - stale interfejsu WHDLoad widoczne dla programu gry (wersja WHDLoad, issue #35)
;
; To sa wylacznie fakty interfejsu binarnego (offsety wektorow resload i kody zakonczenia), spisane z dokumentacji
; (WHDLoad DEV: Autodoc/whdload.doc, Include/whdload.i). Plik whdload.i NIE jest kopiowany do repo (All Rights Reserved) -
; Slave (src/boot/slave.s) dolacza go z lokalnej sciezki z local/paths.json, a gra uzywa tylko tych kilku liczb.

; Offsety w tablicy skokow resload (baza resload w a0 przy starcie Slave'a; wolanie: jsr RL_xxx(a2), a2 = baza)
RL_ABORT        equ $04         ; resload_Abort: wejscie przez rts/jmp (nigdy jsr), stos: (a7) = powod, 4(a7) = pierwotny, 8(a7) = wtorny
RL_FLUSHCACHE   equ $20         ; resload_FlushCache: zachowuje wszystkie rejestry
RL_DISKLOAD     equ $28         ; resload_DiskLoad: d0 = offset, d1 = bajty, d2 = nr dysku, a0 = cel -> d0 = sukces (BOOL), d1 = kod DOS
RL_CONTROL      equ $34         ; resload_Control: a0 = lista tagow -> d0 = sukces

; Powody zakonczenia (resload_Abort)
TDREASON_OK      equ -1         ; normalne zakonczenie
TDREASON_DEBUG   equ 5          ; zrzut pamieci i wyjscie: pierwotny = PC, wtorny = SR
TDREASON_FAILMSG equ 43         ; wlasny komunikat: pierwotny = adres tekstu (zakonczony zerem)
