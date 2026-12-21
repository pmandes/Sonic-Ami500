; far.i - makra dalekich wywolan i skokow miedzy modulami (dolaczane z macros.i i core/macros.i)

        ifnd FAR_I
FAR_I   equ 1

; ---------------------------------------------------------------------
; Dalekie wywolania i skoki miedzy modulami (zasieg bsr/bra/bcc.w = +-32 KiB)
;   Build DEBUG ma kod debug.s i sondy, wiec sekcja code rosnie i odleglosci miedzy modulami (np. platform -> audio/core)
;   moga przekroczyc 32 767 B (vlink: Error 28). Makra generuja w wydaniu dokladnie ten sam kod co zwykle bsr/bra/bcc
;   (bajt w bajt), a w DEBUG wersje z bezwzglednym adresem (relokacja hunk). Sprawdzenie zapasu: tools/test/reach.py.
;   FCALL cel   = bsr cel  (DEBUG: jsr cel)         - flagi i rejestry jak bsr/jsr
;   FJMP  cel   = bra cel  (DEBUG: jmp cel)
;   FBEQ/FBNE cel = beq/bne cel  (DEBUG: bne.s/beq.s dalej + jmp cel; flagi bez zmian po skoku nietrafionym)
; ---------------------------------------------------------------------
FCALL   macro
        ifd     DEBUG
        jsr     \1
        else
        bsr     \1
        endc
        endm
FJMP    macro
        ifd     DEBUG
        jmp     \1
        else
        bra     \1
        endc
        endm
FBEQ    macro
        ifd     DEBUG
        bne.s   .fb\@
        jmp     \1
.fb\@:
        else
        beq     \1
        endc
        endm
FBNE    macro
        ifd     DEBUG
        beq.s   .fb\@
        jmp     \1
.fb\@:
        else
        bne     \1
        endc
        endm

        endif
