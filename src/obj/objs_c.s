; =====================================================================
; objs_c.s - obiekty $08 Crabmeat, $0D kula ognia, $0E Buzz Bomber - WP-R7c
;
; Przeklad objfunc_08_badnik_crabmeat 01:65EE, objfunc_0D_fireball_pallet 01:6AC1, objfunc_0E_badnik_buzz_bomber 01:6B74
; i init_fireball_object 02:AC96 (dezasemblacja s1smsdisasm-gm; tylko odnosniki).
;
; KONWENCJA (jak dispatch.s/common.s): a2 = IX (rekord natywny), a5 = baza stanu, a4 = baza obrazu ROM.
;   Kontrakt funkcji obiektu: wejscie a2, wyjscie rts z a2 = slot do ruchu (tu zawsze bez zmian); funkcja nie wola
;   obj_motion ani rysowania glownego. Niszcza d0-d7/a0-a1/a3. Tablice animacji, sekwencje stanow i kafle pociskow
;   czytane z obrazu ROM pod a4 (zakresy w tools/sms/decode_objects.py OBJ_SPANS).
; Mapowanie pol rekordu SMS -> natywne: +13/+14 = OB_W/OB_H, +17/+18 = OB_P17/OB_P18 (licznik 16-bit LE: P17 mlodszy),
;   +19..+23 = OB_P19..OB_P23, +24 = OB_FLAGS, +15/+16 = OB_SPRITE (u16), p24 pozycji/predkosci = (piksele.w, sub.b, 0.b):
;   dodanie 16-bitowej wartosci V do (sub, piksel lo) z przeniesieniem do piksela hi = add.l #V<<8 na natywnym longu.
; Wspolne pulapki: pola tmp_xx to slowa LE zapisywane bajtami; tmp_06 po stronie SMS jest uzywany jako wskaznik do
;   sekwencji stanow, ale koncowy zapis tmp_06 przed kolizja i tak go nadpisuje (patrz uwagi w procedurach).
; =====================================================================

        include "core/macros.i"
        include "gen/state.i"

        xdef    obj_08_crabmeat
        xdef    obj_0D_fireball
        xdef    obj_0E_buzz
        xref    spawn_object                    ; common.s
        xref    check_collision_with_sonic      ; common.s
        xref    enemy_touched_sonic             ; common.s
        xref    do_framed_animation             ; common.s
        xref    damage_sonic                    ; sonic_dmg.s
        xref    draw_sprite                     ; dispatch.s
        xref    snd_event                       ; snd.s (makro SFX)

; adresy SMS danych w obrazie ROM (a4 + adres)
CRAB_SEQ        equ     $66C5                   ; 01:66C5 LUT_crabmeat_state_sequence (konczona zerem)
CRAB_ANIMPTR    equ     $66E0                   ; 01:66E0 LUT_crabmeat_state_anim_ptrs (5 x slowo LE)
CRAB_MAPS       equ     $66F9                   ; 01:66F9 SPRITEMAP_crabmeat_frames
FIRE_TILES      equ     $6B70                   ; 01:6B70 LUT_fireball_main (2 kafle), +2 = LUT_fireball_BRI3_LAB3
BUZZ_SEQ        equ     $6CD7                   ; 01:6CD7 LUT_buzz_bomber_state_sequence
BUZZ_ANIMPTR    equ     $6CE2                   ; 01:6CE2 LUT_buzz_bomber_state_anim_ptrs
BUZZ_MAPS       equ     $6CF9                   ; 01:6CF9 SPRITEMAP_buzz_bomber_frames
OBJ_FIREBALL    equ     $0D

        section code,code

; ---------------------------------------------------------------------
; obj_08_crabmeat - Crabmeat: chodzi w prawo (stan 1), w lewo (stan 2), staje (3), strzela dwiema kulami (4)
;   Wejscie : a2 = IX, a5, a4
;   Wyjscie : a2 bez zmian; OB_W = $10, OB_H = $1F; P18 = indeks w sekwencji stanow, P17 += 8 (z przeniesieniem do P18);
;             Vx wg stanu (1: +$28 sub, 2: -$28 sub, 3: 0, 4: bez zmian); Vy += $20 (grawitacja); animacja klatkowa;
;             kolizja (prostokat przesuniety o 4/$0A) -> enemy_touched_sonic z przesunieciem wybuchu tmp_00 = 4, tmp_01 = 8;
;             w stanie 4 przy P17 == $20 dwie kule ognia ($0D) i SFX $0A; tmp_04.. = wartosci pociskow
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_08_badnik_crabmeat 01:65EE-01:66C4
; Algorytm: stan = sekwencja[P18]; 0 = zawin (P18 = 0, szukaj od poczatku). PULAPKA: w ticku strzalu oryginal ustawia
;   tmp_06 = $FFFC (Vy pocisku) PRZED odczytem animacji przez wskaznik tmp_06 -> czyta bajt spod $FFFC (lustro RAM $DFFC,
;   gdzie reset_init 00:028D wpisuje $80; stos od $DFEF tam nie siega), wynik staly $80*2 = 0 w 8 bitach, czyli animacja nr 0 (chodzenie), takze gdy spawn sie nie uda. Stad d6 = 0 po wejsciu
;   do galezi strzalu. Pozostale zapisy tmp_06 (wskaznik) sa nadpisane przed koncem i nieobserwowalne.
;   Zapis tmp_00/01 robimy PRZED testem kolizji (move.b kasuje C), w oryginale po - kolejnosc bez znaczenia.
; Rejestry: d3 = indeks sekwencji, d6 = stan (potem indeks animacji), d5 = Vx.
; ---------------------------------------------------------------------
obj_08_crabmeat:
        move.b  #$10,OB_W(a2)                   ; ld (ix+13),$10
        move.b  #$1F,OB_H(a2)                   ; ld (ix+14),$1F
        moveq   #0,d3
        move.b  OB_P18(a2),d3                   ; e = P18 (d = 0)
.find:  lea     CRAB_SEQ(a4),a0
        moveq   #0,d6
        move.b  (a0,d3.w),d6                    ; a = stan
        bne.s   .found
        clr.b   OB_P18(a2)                      ; koniec sekwencji: zawin
        moveq   #0,d3
        bra.s   .find
.found: cmp.b   #1,d6
        bne.s   .n1
        move.l  #$00002800,d5                   ; Vx = +$0028 (sub $28, piksel 0)
        bra.s   .setvx
.n1:    cmp.b   #2,d6
        bne.s   .n2
        move.l  #$FFFFD800,d5                   ; Vx = $FFFFD8 (sub $D8, piksel $FFFF)
        bra.s   .setvx
.n2:    cmp.b   #3,d6
        bne.s   .n3
        moveq   #0,d5                           ; stoi
.setvx: move.l  d5,OB_VX(a2)
        bra.s   .cont
.n3:    cmp.b   #$20,OB_P17(a2)                 ; stan 4: strzal dokladnie przy P17 == $20
        bne.s   .cont
        ; --- strzal: tmp_04 = $FFFF (Vx pocisku -1 px), tmp_06 = $FFFC (Vy -4 px) ---
        st      tmp_04(a5)
        st      tmp_05(a5)
        move.b  #$FC,tmp_06(a5)
        st      tmp_07(a5)
        moveq   #0,d6                           ; PULAPKA: animacja nr 0 (patrz naglowek)
        bsr     spawn_object
        bcs.s   .cont
        moveq   #0,d2                           ; DE = 0, BC = 0: dx = dy = 0
        moveq   #0,d3
        bsr     fireball_init
        move.b  #1,tmp_04(a5)                   ; tmp_04 = $0001 (Vx +1 px)
        clr.b   tmp_05(a5)
        bsr     spawn_object                    ; tmp_06 nadal $FFFC
        bcs.s   .cont
        moveq   #$0E,d2                         ; DE = $000E: drugi pocisk 14 px w prawo
        moveq   #0,d3
        bsr     fireball_init
        SFX     $0A
.cont:  add.b   #8,OB_P17(a2)                   ; (P17,P18) += 8
        bcc.s   .nc
        addq.b  #1,OB_P18(a2)
.nc:    add.l   #$00002000,OB_VY(a2)            ; Vy += $0020 (24-bit)
        lea     CRAB_ANIMPTR(a4),a0
        add.w   d6,d6                           ; stan * 2
        lea     (a0,d6.w),a0
        RDW_ROM a0,d1                           ; d1.w = BC = adres sekwencji animacji
        move.w  #CRAB_MAPS,d2                   ; DE = baza map
        bsr     do_framed_animation
        move.b  #4,tmp_00(a5)                   ; przesuniecie wybuchu: tmp_00 = 4, tmp_01 = 8
        move.b  #8,tmp_01(a5)
        move.b  #4,tmp_06(a5)                   ; hl = $0A04: przesuniecie prostokata kolizji
        move.b  #$0A,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .ret
        bra     enemy_touched_sonic             ; call nc,... / ret
.ret:   rts

; ---------------------------------------------------------------------
; fireball_init - wypelnia nowy slot pociskiem $0D (wewnetrzna dla Crabmeata)
;   Wejscie : a1 = nowy slot (ze spawn_object), a2 = rodzic, d2.w = przesuniecie X, d3.w = przesuniecie Y,
;             tmp_04 = Vx pocisku (slowo pikseli LE), tmp_06 = Vy pocisku (slowo pikseli LE), a5
;   Wyjscie : slot: typ $0D, X/Y = rodzic + przesuniecie (sub 0), P17 = 0, P19 = $24 (przyspieszenie Vy), P20..P23 = 0,
;             Vx = (tmp_04 pikseli, sub 0), Vy = (tmp_06 pikseli, sub 0). Reszta pol (flagi, W/H, mapa, P18) bez zmian
;   Niszczy : d0, flagi
;   Oryginal: init_fireball_object 02:AC96-02:ACF0 (oryginal zachowuje IX rodzica na stosie - tu a2 nie jest ruszane)
; ---------------------------------------------------------------------
fireball_init:
        move.b  #OBJ_FIREBALL,OB_TYPE(a1)
        move.w  OB_X(a2),d0
        add.w   d2,d0
        move.w  d0,OB_X(a1)
        clr.w   OB_X+2(a1)                      ; sub = 0
        move.w  OB_Y(a2),d0
        add.w   d3,d0
        move.w  d0,OB_Y(a1)
        clr.w   OB_Y+2(a1)
        clr.b   OB_P17(a1)
        move.b  #$24,OB_P19(a1)
        clr.b   OB_P20(a1)
        clr.b   OB_P21(a1)
        clr.b   OB_P22(a1)
        clr.b   OB_P23(a1)
        LDW_LEB tmp_04,a5,d0
        move.w  d0,OB_VX(a1)
        clr.w   OB_VX+2(a1)
        LDW_LEB tmp_06,a5,d0
        move.w  d0,OB_VY(a1)
        clr.w   OB_VY+2(a1)
        rts

; ---------------------------------------------------------------------
; obj_0D_fireball - kula ognia (pocisk Crabmeata i Buzz Bombera): rani Sonica, spada, znika poza ekranem
;   Wejscie : a2 = IX, a5, a4
;   Wyjscie : a2 bez zmian; flagi b5 = 1; OB_W = OB_H = 2; kolizja (przesuniecie 3/3) -> damage_sonic;
;             Vy += P19 | P20 << 8 (24-bit); OB_SPRITE = 0; tmp_00 = X, tmp_02 = Y, tmp_04 = tmp_06 = 0;
;             rysuje kafel (LUT_fireball_main[tick & 1], w poziomach 5 i 11 druga tablica); poza oknem
;             (x-8 < kamera x, x > kamera x + $100, y+$10 < kamera y, y > kamera y + $C0) typ = $FF
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_0D_fireball_pallet 01:6AC1-01:6B6F
; Uwaga: pocisk Buzz Bombera ma P19 = 0 (brak grawitacji), pocisk Crabmeata P19 = $24.
; ---------------------------------------------------------------------
obj_0D_fireball:
        bset    #5,OB_FLAGS(a2)
        move.b  #2,OB_W(a2)
        move.b  #2,OB_H(a2)
        move.b  #3,tmp_06(a5)                   ; hl = $0303
        move.b  #3,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .nohit
        bsr     damage_sonic
.nohit: moveq   #0,d0
        move.b  OB_P20(a2),d0
        lsl.w   #8,d0
        move.b  OB_P19(a2),d0                   ; DE = P19 | P20 << 8
        lsl.l   #8,d0                           ; do skali natywnego p24
        add.l   d0,OB_VY(a2)                    ; Vy += DE (przeniesienie ponad 24 bity odpada)
        move.b  OB_X+1(a2),tmp_00(a5)           ; tmp_00 = X (slowo LE)
        move.b  OB_X(a2),tmp_01(a5)
        move.b  OB_Y+1(a2),tmp_02(a5)           ; tmp_02 = Y
        move.b  OB_Y(a2),tmp_03(a5)
        clr.l   tmp_04(a5)                      ; tmp_04 = tmp_06 = 0
        clr.w   OB_SPRITE(a2)
        lea     FIRE_TILES(a4),a0
        move.b  g_level(a5),d0
        cmp.b   #5,d0
        beq.s   .alt
        cmp.b   #$0B,d0
        bne.s   .tile
.alt:   addq.l  #2,a0                           ; LUT_fireball_BRI3_LAB3
.tile:  moveq   #0,d0
        move.b  g_global_tick_counter_lo(a5),d0
        and.w   #1,d0
        move.b  (a0,d0.w),d0
        bsr     draw_sprite
        ; --- poza oknem? (sumy 16-bit, porownania bez znaku jak sbc hl,de) ---
        move.w  OB_X(a2),d1                     ; BC = X
        move.w  d1,d0
        subq.w  #8,d0
        sub.w   g_level_scroll_x_pix_lo(a5),d0
        bcs.s   .kill                           ; x - 8 < kamera x
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   #$100,d0
        sub.w   d1,d0
        bcs.s   .kill                           ; kamera x + $100 < x
        move.w  OB_Y(a2),d1                     ; BC = Y
        move.w  d1,d0
        add.w   #$10,d0
        sub.w   g_level_scroll_y_pix_lo(a5),d0
        bcs.s   .kill                           ; y + $10 < kamera y
        move.w  g_level_scroll_y_pix_lo(a5),d0
        add.w   #$C0,d0
        sub.w   d1,d0
        bcc.s   .ret                            ; kamera y + $C0 >= y: zostaje
.kill:  move.b  #$FF,OB_TYPE(a2)
.ret:   rts

; ---------------------------------------------------------------------
; obj_0E_buzz - Buzz Bomber: lata w lewo (stan 1), zatrzymuje sie (2), strzela (3) gdy Sonic jest tuz pod nim
;   Wejscie : a2 = IX, a5, a4
;   Wyjscie : a2 bez zmian. Flagi b5 = 1. Nieaktywny (flagi b0 = 0): P20/P21 = X poczatkowe, mapa 0, P18 = 0, Vx = 0; budzi sie
;             (b0 = 1) dopiero gdy X > kamera x + $100 (zaczyna tuz za prawa krawedzia); wczesniej rts bez dalszych zmian.
;             Aktywny: OB_W = $14, OB_H = $20; gdy 0 <= X - sonic_x < $40 i P18 < 5 -> P18 = 5 (skok do stanow
;             strzalu); stan 1: Vx = -2 px, ale gdy X + $30 < kamera x: mapa 0, X = P20/P21, b0 = 0, rts (bez animacji
;             i kolizji); stan 2: Vx = 0; stan 3: przy P17 == $20 pocisk $0D (Vx -1 px, Vy +1.5 px, P19.. = 0, Y + $20),
;             SFX $0A, Vx = 0 (przy braku miejsca Vx bez zmian); dalej P17/P18 += 8, animacja, kolizja (przesuniecie
;             0/$10) -> enemy_touched_sonic (tmp_00 = 4, tmp_01 = $10)
;   Niszczy : d0-d7/a0-a1/a3, flagi
;   Oryginal: objfunc_0E_badnik_buzz_bomber 01:6B74-01:6CD6
; Algorytm i pulapki: sbc hl,de przy pierwszym tescie (01:6BA4) bierze C z poprzedniego add hl,bc (add.w + subx.w);
;   drugi sbc (01:6BC5) ma C = 0 (jr c nie wziety). Pocisk jest zapisany wprost (nie przez init_fireball_object) i nie
;   rusza flag, W/H, mapy ani P18 slotu. Indeks animacji = stan (tmp_06 w oryginale wskazuje nadal sekwencje).
; Rejestry: d3 = indeks sekwencji, d6 = stan.
; ---------------------------------------------------------------------
obj_0E_buzz:
        bset    #5,OB_FLAGS(a2)
        btst    #0,OB_FLAGS(a2)
        bne.s   .active
        move.b  OB_X+1(a2),OB_P20(a2)           ; P20/P21 = poczatkowe X (slowo LE)
        move.b  OB_X(a2),OB_P21(a2)
        clr.w   OB_SPRITE(a2)
        clr.b   OB_P18(a2)
        clr.l   OB_VX(a2)
        move.w  g_level_scroll_x_pix_lo(a5),d0
        add.w   #$100,d0                        ; ld bc,$0100 / add hl,bc: C -> X
        move.w  OB_X(a2),d1
        subx.w  d1,d0                           ; sbc hl,de: d0 = kamera + $100 - X - C
        bcc     .ret                            ; ret nc
        bset    #0,OB_FLAGS(a2)
.active:
        move.b  #$14,OB_W(a2)
        move.b  #$20,OB_H(a2)
        move.w  OB_X(a2),d0
        sub.w   sonic_x(a5),d0
        bcs.s   .nr                             ; X < sonic_x
        sub.w   #$40,d0
        bcc.s   .nr                             ; X - sonic_x >= $40
        cmp.b   #5,OB_P18(a2)
        bcc.s   .nr
        move.b  #5,OB_P18(a2)                   ; w zasiegu: skok do stanow strzalu
.nr:    moveq   #0,d3
        move.b  OB_P18(a2),d3
.find:  lea     BUZZ_SEQ(a4),a0
        moveq   #0,d6
        move.b  (a0,d3.w),d6
        bne.s   .found
        clr.b   OB_P18(a2)
        moveq   #0,d3
        bra.s   .find
.found: cmp.b   #1,d6
        bne.s   .n1
        move.w  OB_X(a2),d0                     ; stan 1: lot w lewo
        add.w   #$30,d0
        sub.w   g_level_scroll_x_pix_lo(a5),d0
        bcc.s   .fly
        clr.w   OB_SPRITE(a2)                   ; wylecial za lewa krawedz: reset na pozycje startowa
        move.w  d3,d0
        add.w   #BUZZ_SEQ,d0                    ; tmp_06 = wskaznik stanu (jedyna sciezka, gdzie przezywa do konca)
        move.b  d0,tmp_06(a5)
        lsr.w   #8,d0
        move.b  d0,tmp_07(a5)
        move.b  OB_P20(a2),OB_X+1(a2)
        move.b  OB_P21(a2),OB_X(a2)
        bclr    #0,OB_FLAGS(a2)
.ret:   rts
.fly:   move.l  #$FFFE0000,OB_VX(a2)            ; Vx = -2 px
        bra.s   .cont
.n1:    cmp.b   #2,d6
        bne.s   .n2
        clr.l   OB_VX(a2)                       ; stan 2: zawis
        bra.s   .cont
.n2:    cmp.b   #$20,OB_P17(a2)                 ; stan 3: strzal przy P17 == $20
        bne.s   .cont
        bsr     spawn_object
        bcs.s   .cont
        move.b  #OBJ_FIREBALL,OB_TYPE(a1)       ; pocisk zapisany wprost
        move.w  OB_X(a2),OB_X(a1)
        clr.w   OB_X+2(a1)
        move.w  OB_Y(a2),d0
        add.w   #$20,d0
        move.w  d0,OB_Y(a1)
        clr.w   OB_Y+2(a1)
        clr.b   OB_P17(a1)
        clr.l   OB_P19(a1)                      ; P19..P22
        clr.b   OB_P23(a1)
        move.l  #$FFFF0000,OB_VX(a1)            ; Vx = -1 px
        move.l  #$00018000,OB_VY(a1)            ; Vy = +1 px + sub $80
        SFX     $0A
        clr.l   OB_VX(a2)                       ; Vx = 0
.cont:  add.b   #8,OB_P17(a2)                   ; (P17,P18) += 8
        bcc.s   .nc
        addq.b  #1,OB_P18(a2)
.nc:    lea     BUZZ_ANIMPTR(a4),a0
        add.w   d6,d6
        lea     (a0,d6.w),a0
        RDW_ROM a0,d1
        move.w  #BUZZ_MAPS,d2
        bsr     do_framed_animation
        move.b  #4,tmp_00(a5)                   ; hl = $1004: przesuniecie wybuchu
        move.b  #$10,tmp_01(a5)
        clr.b   tmp_06(a5)                      ; hl = $1000: przesuniecie prostokata kolizji
        move.b  #$10,tmp_07(a5)
        bsr     check_collision_with_sonic
        bcs.s   .done
        bra     enemy_touched_sonic
.done:  rts
