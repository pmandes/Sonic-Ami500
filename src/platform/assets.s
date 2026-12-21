; assets.s - pule zasobow o stalej pojemnosci, ladowanie zestawu gry i plikow aktu z dyskietki (WP-P8a, pelna gra E0-B)
;
; Program nie wola AllocMem po starcie (plan-platforma.md par. 1.1/1.2): zasoby z katalogu SA5D laduja sie do pul
; (include/pools.i; docs/pelna-gra.md par. 1.4-1.6). Pule i ich pamiec:
;   POOL_GFX      hunk pool_gfx (ogolna)        rezydentna grafika
;   POOL_DATA     hunk pool_data (ogolna)       rezydentne dane i audio; gdy sie nie miesci - dziura w pool_rom (POOL_DATAX, PT_NEXT)
;   POOL_CHIPGFX  hunk chip_gfx (Chip)          grafika Chip rezydentna (od bazy) + aktu (act_load)
;   POOL_WAVES    w hunku chip_misc (Chip)      fale audio; flaga PTF_NO64K - plik w jednym bloku 64 KiB
;   POOL_ACT      hunk pool_act (ogolna)        dane i muzyka aktu (act_load)
;   POOL_ROM/ROM2 hunk pool_rom (ogolna, 64 KiB) obraz ROM-u SMS dla rdzenia: a4 = rom_a4 = pool_rom + $8000; bank 2 pod +0
;   POOL_CHIPX    bufor bootblocka (Chip)       baza i rozmiar z disk_init (chipx_base/chipx_size w loader.s), synchronizowane leniwie
; Plik trafia pod pierwszy wolny adres puli (wyrownanie POOL_ALIGN); adres i rozmiar rozpakowany zapisuja sie w asset_ptr[id] /
; asset_size[id]. Pojemnosc sprawdzana w czasie ladowania (ASERR_POOL) i w buildzie (tools/steps/60_pack.py).
;
; Uklad pool_rom (par. 1.4): SMS-owy adres X jest dodawany do a4 jako slowo ze znakiem, wiec $8000-$BFFF (bank 2) trafia pod
; a4-$8000.. = pool_rom+0..$3FFF, a banki 0-1 ($0000-$7FFF) pod a4.. = pool_rom+$8000..$FFFF:
;   +0                  bank 2: core_rom2.bin pod +CORE_ROM2_BASE-$8000 (POOL_ROM2) + zapas ROM2_SLACK na dekompresje ZX0 w miejscu
;   ... dziura (ok. 21 KiB) = POOL_DATAX, drugi segment POOL_DATA
;   +$8000 = a4         "adres SMS 0"
;   +$8000+CORE_ROM_BASE core_rom.bin (POOL_ROM): koniec puli = koniec hunka (zapas na delta ZX0)
;
; Pliki aktu (par. 1.1, 1.5): act_load(g_level) uklada role wiersza act_files_tab w POOL_ACT i POOL_CHIPGFX tak, zeby ten sam plik
; mial ten sam adres, gdy sasiedzi sa ci sami: role "w dol" (MUS1, MUS0 w POOL_ACT; BOBS w POOL_CHIPGFX) od konca puli (adres zalezy
; tylko od pliku i plikow nad nim), role "w gore" (DATA, CELLS) od znaku wody (assets_seal). Role: DATA, MUS0, MUS1 w POOL_ACT,
; CELLS w POOL_CHIPX (Chip, bufor bootblocka; chipx_sync przed liczeniem ukladu), BOBS w POOL_CHIPGFX. Plik o tym samym id i adresie
; (po obliczeniu ukladu) zostaje, reszta jest wczytywana w kolejnosci polozenia na dyskietce (bez zbednych ruchow glowicy).
; act_load uzywa wylacznie CPU (zadnego blittera/Coppera), nie zmienia SR, nie ma wlasnych petli opozniajacych i wystarcza mu stos ok. 0,5 KiB.
;
; Kolejnosc ladowania zestawu rezydentnego ustala lista {id.b, pula.b} generowana przez tools/steps/35_game.py (include/gen/assetlist.i).

        include "platform.i"
        include "macros.i"
        include "pools.i"
        include "act.i"
        ifd     A500_512
        include "gen/assetids.i"
        endc

        ifd     TEST_BUILD
; programy testowe (--test) nie maja include/gen: stale domyslne, tablica aktow przez act_set_tab (domyslna: puste wiersze)
CORE_ROM_BASE   equ $14fc
        else
        include "gen/coredata.i"        ; CORE_ROM_BASE, (od pakietu C) CORE_ROM2_BASE / CORE_ROM2_SIZE
        endif

        xref    disk_find, load_asset, now_lines, udiv32
        xref    disk_motor, disk_motor_off
        ifd     A500_512
        xref    disk_cache_inval
        endc
        xref    dbg_puts, dbg_dec32, dbg_nl
        xref    chipx_base, chipx_size
        xdef    assets_load, assets_load_list, assets_pools_reset, asset_ptr, asset_size, asset_err_id, pool_tab, asset_total_lines
        xdef    assets_seal, act_load, act_set_tab, act_ptr, act_size, act_cur, act_files_tab, act_nload, act_id, act_adr, pool_seal
        xdef    rom_a4, pool_rom_mem
        ifd     A500_512
        xdef    pool_act_mem, low_hacktro_begin, low_hacktro_end
LOW_GFX_SIZE    equ 28160
LOW_DATA_SIZE   equ 11488
LOW_WAVES_SIZE  equ 11120
LOW_HT_POOL     equ 37000      ; bufor puli hacktro w pool_act_mem (htmus+htwtab+htgfx); zgodny z HT_POOL w tools/low512_pools.py
        endc

; ----------------------------------------------------------------------
; Stale ukladu pool_rom (par. 1.4). CORE_ROM2_* dostarcza pakiet C; do tego czasu bank 2 = najwyzej 16 KiB pod +0.
; ----------------------------------------------------------------------
        ifd     CORE_ROM2_BASE
ROM2_BASE       equ CORE_ROM2_BASE      ; adres SMS pierwszego bajtu core_rom2.bin ($8000-$BFFF)
        else
ROM2_BASE       equ $8000
        endif
        ifd     CORE_ROM2_SIZE
ROM2_SIZE       equ CORE_ROM2_SIZE
        else
ROM2_SIZE       equ $4000
        endif
ROM2_OFF        equ ROM2_BASE-$8000     ; poczatek core_rom2.bin w pool_rom
HOLE_START      equ (ROM2_OFF+ROM2_SIZE+ROM2_SLACK+7)&-8        ; poczatek dziury (POOL_DATAX), offset w pool_rom
HOLE_END        equ $8000+(CORE_ROM_BASE&-8)                    ; koniec dziury: tuz przed core_rom.bin, offset w pool_rom
        if HOLE_END-HOLE_START<POOL_HOLE_MIN
        fail    "dziura w pool_rom mniejsza niz POOL_HOLE_MIN (pools.i): zmien POOL_HOLE_MIN/POOL_DATA_HUNK"
        endif
        if POOL_DATA_HUNK+POOL_HOLE_MIN!=POOL_DATA_SIZE
        fail    "POOL_DATA_SIZE musi byc = POOL_DATA_HUNK + POOL_HOLE_MIN (pools.i)"
        endif
        if POOL_ROM_HUNK<$10000
        fail    "pool_rom musi miec co najmniej 64 KiB (par. 1.4)"
        endif
        if $8000+CORE_ROM_BASE>=$10000
        fail    "CORE_ROM_BASE poza oknem 64 KiB pool_rom"
        endif

        section code,code

        ifd     A500_512
; low_hacktro_begin/end - tymczasowa pula muzyki hacktro w obszarze aktu.
; Wejscie/wyjscie: brak. Niszczy: a0. Oryginal SMS: brak.
; Po wylaczeniu muzyki hacktro jego assets_pools_reset czysci obszar.
low_hacktro_begin:
        lea     pool_tab+(POOL_DATA<<PT_SHIFT),a0
        move.l  #pool_act_mem,PT_BASE(a0)
        move.l  #pool_act_mem,PT_PTR(a0)
        move.l  #pool_act_mem+LOW_HT_POOL,PT_END(a0)
        rts
low_hacktro_end:
        lea     pool_tab+(POOL_DATA<<PT_SHIFT),a0
        move.l  #pool_data_mem,PT_BASE(a0)
        move.l  #pool_data_mem,PT_PTR(a0)
        move.l  #pool_data_mem+LOW_DATA_SIZE,PT_END(a0)
        rts
        endc

        ifd     A500_512
        xdef    low_phase_load
; low_phase_load - wczytuje zasob fazowy w podany bufor i publikuje wskaznik.
; Wejscie: d0.w = id, a0 = cel, d1.l = pojemnosc. Wyjscie: d0 = 0 lub blad.
; Niszczy: d0-d1/a0-a1. Oryginal SMS: brak. Silnik zamyka wolajacy.
low_phase_load:
        movem.l d2/a2,-(sp)
        move.w  d0,d2
        move.w  d0,asset_err_id
        movea.l a0,a2
        bsr     load_asset
        tst.l   d0
        bmi.s   .out
        lsl.w   #2,d2
        lea     asset_size,a0
        move.l  d0,(a0,d2.w)
        lea     asset_ptr,a0
        move.l  a2,(a0,d2.w)
        moveq   #0,d0
.out:   movem.l (sp)+,d2/a2
        tst.l   d0
        rts
        endc

; ----------------------------------------------------------------------
; file_cap - wymagana pojemnosc bufora dla pliku z wpisu katalogu
;   Wejscie : a0 = wpis katalogu (DIRE_*)
;   Wyjscie : d0 = rozmiar po rozpakowaniu, d1 = pojemnosc bufora (parzysta): raw = unpacked, ZX0 = unpacked + delta + 2
;             (dekompresja w miejscu: wejscie spakowane lezy na koncu bufora)   Niszczy: d0-d1
; ----------------------------------------------------------------------
file_cap:
        move.l  DIRE_UNPACKED(a0),d0
        move.l  d0,d1
        cmp.b   #CODEC_ZX0,DIRE_CODEC(a0)
        bne.s   .c
        moveq   #0,d1
        move.w  DIRE_DELTA(a0),d1
        add.l   d0,d1
        addq.l  #2,d1                   ; unpacked + delta + 2
.c:     addq.l  #1,d1
        and.l   #-2,d1                  ; pojemnosc parzysta
        rts

; ----------------------------------------------------------------------
; chipx_sync - wpisuje baze i rozmiar POOL_CHIPX z disk_init (chipx_base/chipx_size, loader.s), jesli jeszcze nie wpisane
;   Wyjscie : -   Niszczy: d0-d1/a0
; ----------------------------------------------------------------------
chipx_sync:
        lea     pool_tab+(POOL_CHIPX<<PT_SHIFT),a0
        tst.l   PT_END(a0)
        bne.s   .r                      ; juz wpisane
        move.l  chipx_size,d0
        beq.s   .r                      ; disk_init jeszcze nie wolany: pula pusta (kazde ladowanie da ASERR_POOL)
        move.l  chipx_base,d1
        move.l  d1,PT_BASE(a0)
        move.l  d1,PT_PTR(a0)
        add.l   d0,d1
        move.l  d1,PT_END(a0)
.r:     rts

; ----------------------------------------------------------------------
; assets_load - laduje jeden plik z katalogu do puli
;   Wejscie : d0.w = id (< MAX_ASSETS), d1.w = pula (POOL_*, < POOL_COUNT)
;   Wyjscie : d0 = 0 / -DERR_* / -ASERR_*; asset_ptr[id], asset_size[id] ustawione; flagi wg d0   Niszczy: d0-d1/a0-a1
;   Algorytm: disk_find -> wymagana pojemnosc (file_cap) -> miejsce w puli: pod PT_PTR (PTF_NO64K: bez przeciecia granicy 64 KiB),
;             a gdy sie nie miesci - w puli-nastepniku (PT_NEXT: POOL_DATA -> dziura w pool_rom) -> load_asset(id, ptr, pojemnosc)
;             -> ptr += unpacked zaokraglone w gore do POOL_ALIGN.
; ----------------------------------------------------------------------
assets_load:
        movem.l d2-d4/a2-a3,-(sp)
        moveq   #-ASERR_ID,d4
        cmp.w   #MAX_ASSETS,d0
        bhs     .out
        cmp.w   #POOL_COUNT,d1
        bhs     .out
        move.w  d0,d2                   ; d2 = id
        lsl.w   #PT_SHIFT,d1            ; pula * 16 = rozmiar wpisu pool_tab
        lea     pool_tab,a2
        adda.w  d1,a2                   ; a2 = struktura puli {baza, koniec, wskaznik, flagi, nastepnik}
        lea     pool_tab+(POOL_CHIPX<<PT_SHIFT),a0
        cmpa.l  a0,a2
        bne.s   .nx
        bsr     chipx_sync              ; POOL_CHIPX: baza z disk_init
.nx:    move.w  d2,d0
        bsr     disk_find               ; a0 = wpis katalogu albo 0
        movea.l a0,a3
        moveq   #-DERR_NOENT,d4
        move.l  a3,d0
        beq     .out
        bsr     file_cap                ; d0 = unpacked, d1 = wymagana pojemnosc
        move.l  d0,d3                   ; d3 = rozpakowany rozmiar
.place: movea.l PT_PTR(a2),a0           ; wskaznik puli
        btst    #0,PT_FLAGS+1(a2)       ; PTF_NO64K: bufor nie moze przecinac granicy 64 KiB
        beq.s   .fit
        move.l  a0,d0
        add.l   d1,d0
        subq.l  #1,d0                   ; ostatni bajt bufora
        move.l  a0,d4
        eor.l   d4,d0
        swap    d0
        tst.w   d0                      ; starsze slowa adresu pierwszego i ostatniego bajtu rozne = przeciecie
        beq.s   .fit
        move.l  a0,d0
        add.l   d1,d0
        subq.l  #1,d0
        clr.w   d0                      ; poczatek bloku 64 KiB zawierajacego koniec bufora
        movea.l d0,a0                   ; przesuniecie wskaznika na te granice (strata <= need; 60_pack liczy 2*need)
        move.l  a0,PT_PTR(a2)
.fit:   move.l  a0,d0
        add.l   d1,d0
        cmp.l   PT_END(a2),d0
        bls.s   .go                     ; miesci sie
        move.w  PT_NEXT(a2),d0          ; nie miesci sie: pula-nastepnik (POOL_DATA -> dziura w pool_rom)
        bmi.s   .nofit
        lsl.w   #PT_SHIFT,d0
        lea     pool_tab,a2
        adda.w  d0,a2
        bra.s   .place
.nofit: moveq   #-ASERR_POOL,d4
        bra.s   .out
.go:    move.w  d2,d0
        bsr     load_asset              ; a0 = cel, d1 = pojemnosc
        move.l  d0,d4
        bmi.s   .out
        lea     asset_ptr,a1
        move.w  d2,d0
        lsl.w   #2,d0
        move.l  PT_PTR(a2),(a1,d0.w)    ; asset_ptr[id] = cel
        lea     asset_size,a1
        move.l  d3,(a1,d0.w)
        move.l  d3,d0
        add.l   #POOL_ALIGN-1,d0
        and.l   #-POOL_ALIGN,d0
        add.l   d0,PT_PTR(a2)           ; wskaznik puli za plikiem
        moveq   #0,d4
.out:   move.l  d4,d0
        movem.l (sp)+,d2-d4/a2-a3
        tst.l   d0
        rts

; ----------------------------------------------------------------------
; assets_seal - znak wody: zapamietuje wskazniki wszystkich pul po zestawie rezydentnym. act_load liczy od niego dolna czesc
;   puli POOL_ACT i POOL_CHIPGFX (rezydentne pliki w tych pulach zostaja nietkniete). Wolac raz, po assets_load_list.
;   Wyjscie : -   Niszczy: d0/a0-a1
; ----------------------------------------------------------------------
assets_seal:
        lea     pool_tab,a0
        lea     pool_seal,a1
        moveq   #POOL_NTAB-1,d0
.l:     move.l  PT_PTR(a0),(a1)+
        lea     (1<<PT_SHIFT)(a0),a0
        dbf     d0,.l
        rts

; ----------------------------------------------------------------------
; act_set_tab - podmienia tablice aktow (testy: wlasne wiersze; AF_SIZE B na wpis, AF_LEVELS wpisow, parzysty adres)
;   Wejscie : a0 = tablica albo 0 (domyslna act_files_tab z include/gen/actsets.i)   Wyjscie: -   Niszczy: d0/a0
;   Uniewaznia act_cur (kolejny act_load ocenia uklad od nowa; pliki juz w pamieci nadal sa rozpoznawane po id i adresie).
; ----------------------------------------------------------------------
act_set_tab:
        move.l  a0,d0
        bne.s   .s
        lea     act_files_tab,a0
.s:     move.l  a0,act_tabp
        move.w  #$ffff,act_cur
        rts

; ----------------------------------------------------------------------
; act_load - laduje pliki aktu (docs/pelna-gra.md par. 1.5)
;   Wejscie : d0.w = g_level (0..AF_LEVELS-1)
;   Wyjscie : d0.l = 0 / ujemny kod (-DERR_* / -ASERR_*); asset_err_id = id pliku, ktory zawiodl (0 = brak wiersza/poza zakresem);
;             act_ptr[AF_N] = adresy plikow (0 = brak roli), act_size[AF_N] = rozmiary po rozpakowaniu, act_cur = g_level
;             (po bledzie $FFFF); flagi wg d0.   Niszczy: d0-d1/a0-a1 (reszta zachowana)
;   Algorytm: (1) ten sam poziom co ostatnio: koniec. (2) uklad: dla rol w kolejnosci act_order (najpierw "w dol" od konca puli:
;             MUS1, MUS0, BOBS; potem "w gore" od znaku wody: DATA, CELLS) adres + pojemnosc (file_cap), kontrola mieszczenia.
;             (3) rola zostaje, jesli ten sam id jest juz pod tym adresem (act_id/act_adr), inaczej do wczytania (stary wpis uniewazniony).
;             (4) wczytywanie rol od najnizszego polozenia na dyskietce (DIRE_START16) przez load_asset (silnik leniwie wlaczany).
;             (5) silnik zatrzymany (disk_motor_off: nastepny rozruch z min. 500 ms).
;   Uwagi   : tylko CPU (disk.s czeka na timery CIA i licznik VBlank), SR bez zmian poza `stop` w disk_motor_on (rozruch silnika).
;             Stos: do ok. 0,5 KiB (movem w disk_read_bytes/load_asset/decode_track + zx0). Przed wolaniem muzyka z POOL_ACT musi
;             byc zatrzymana, a ekran nie moze czytac POOL_CHIPGFX. Blad w polowie: uklad z pewnoscia spojny (wpisy act_id tylko
;             dla plikow wczytanych w calosci), act_cur = $FFFF.
;   Rejestry: d7 = poziom, d6 = kod bledu, d5 = licznik, d4 = rola*4, d3 = pula, d2 = flaga "w dol", a2 = wskaznik act_order,
;             a3 = wiersz tablicy aktow, a4 = act_low, a5 = pool_tab
; ----------------------------------------------------------------------
act_load:
        movem.l d2-d7/a2-a5,-(sp)
        move.w  d0,d7                   ; d7 = g_level
        moveq   #0,d6                   ; wynik: sukces
        cmp.w   act_cur,d7
        beq     .out                    ; ten sam poziom: nic do roboty (silnik nietkniety)
        clr.w   asset_err_id
        moveq   #-ASERR_ID,d6
        cmp.w   #AF_LEVELS,d7
        bhs     .out                    ; poziom poza zakresem tablicy
        move.w  #$ffff,act_cur
        lea     act_ptr,a0              ; stare adresy niewazne do konca ladowania
        moveq   #AF_N-1,d0
.cp:    clr.l   (a0)+
        dbf     d0,.cp
        movea.l act_tabp,a3
        moveq   #0,d0
        move.w  d7,d0
        lsl.w   #4,d0                   ; * AF_SIZE (16)
        adda.w  d0,a3                   ; a3 = wiersz poziomu
        tst.w   AF_DATA(a3)             ; wiersz bez pliku danych = poziomu nie ma na dyskietce: blad -ASERR_ID (d6 juz ustawione)
        beq     .fail
        ifd     A500_512
        bsr     low_act_layout          ; trzy pule w jednym obszarze, zalezne od poziomu
        move.l  d0,d6
        bne     .fail
        endc
        lea     act_low,a4
        lea     pool_tab,a5
        bsr     chipx_sync              ; POOL_CHIPX (role CELLS): baza i rozmiar z disk_init przed liczeniem ukladu (niszczy d0-d1/a0)
        ; --- znak wody (bez assets_seal: biezacy wskaznik) i dolna granica obszaru "w dol" = koniec puli ---
        lea     pool_seal,a0
        tst.l   POOL_ACT*4(a0)
        bne.s   .sa
        move.l  (PT_PTR+(POOL_ACT<<PT_SHIFT))(a5),POOL_ACT*4(a0)
.sa:    tst.l   POOL_CHIPGFX*4(a0)
        bne.s   .sc
        move.l  (PT_PTR+(POOL_CHIPGFX<<PT_SHIFT))(a5),POOL_CHIPGFX*4(a0)
.sc:    tst.l   POOL_CHIPX*4(a0)
        bne.s   .sx
        move.l  (PT_PTR+(POOL_CHIPX<<PT_SHIFT))(a5),POOL_CHIPX*4(a0)
.sx:    move.l  (PT_END+(POOL_CHIPX<<PT_SHIFT))(a5),POOL_CHIPX*4(a4)    ; CELLS "w gore" od bazy POOL_CHIPX do jej konca
        move.l  (PT_END+(POOL_ACT<<PT_SHIFT))(a5),POOL_ACT*4(a4)
        move.l  (PT_END+(POOL_CHIPGFX<<PT_SHIFT))(a5),POOL_CHIPGFX*4(a4)

        ; --- (2) uklad: adres, pojemnosc, rozmiar i wpis katalogu kazdej roli ---
        lea     act_order(pc),a2
        moveq   #AF_N-1,d5
.lay:   moveq   #0,d4
        move.b  (a2)+,d4
        lsl.w   #2,d4                   ; d4 = rola*4 (rekord act_roles i indeks tablic .l)
        lea     act_roles(pc),a0
        adda.w  d4,a0
        moveq   #0,d3
        move.b  (a0)+,d3                ; d3 = pula
        moveq   #0,d2
        move.b  (a0)+,d2                ; d2 = flaga "w dol"
        moveq   #0,d0
        move.b  (a0),d0                 ; przesuniecie roli w wierszu (AF_*)
        moveq   #0,d1
        move.w  (a3,d0.w),d1            ; d1 = id pliku (0 = brak roli)
        move.w  d4,d0
        lsr.w   #1,d0                   ; rola*2 (indeks tablic .w)
        lea     act_n_id,a1
        move.w  d1,(a1,d0.w)
        tst.w   d1
        bne.s   .have
        lea     act_n_adr,a1            ; brak roli: wszystko zero
        clr.l   (a1,d4.w)
        lea     act_n_siz,a1
        clr.l   (a1,d4.w)
        lea     act_n_cap,a1
        clr.l   (a1,d4.w)
        bra     .layn
.have:  move.w  d1,asset_err_id         ; (id w komunikacie bledu)
        move.w  d1,d0
        bsr     disk_find               ; a0 = wpis katalogu albo 0
        moveq   #-DERR_NOENT,d6
        move.l  a0,d0
        beq     .fail
        lea     act_n_ent,a1
        move.l  a0,(a1,d4.w)
        bsr     file_cap                ; d0 = unpacked, d1 = pojemnosc
        lea     act_n_siz,a1
        move.l  d0,(a1,d4.w)
        lea     act_n_cap,a1
        move.l  d1,(a1,d4.w)
        move.w  d3,d0
        lsl.w   #2,d0                   ; pula*4: indeks act_low / pool_seal
        lea     pool_seal,a0
        tst.b   d2
        beq.s   .up
        move.l  (a4,d0.w),d6            ; "w dol": adr = (dolna granica - pojemnosc) & -8
        sub.l   d1,d6
        and.l   #-POOL_ALIGN,d6
        cmp.l   (a0,d0.w),d6
        blo.s   .poolerr                ; zeszlismy pod znak wody
        move.l  d6,(a4,d0.w)            ; nowa dolna granica
        bra.s   .setadr
.up:    move.l  (a0,d0.w),d6            ; "w gore": adr = znak wody; musi sie zmiescic pod dolna granica
        move.l  (a4,d0.w),d0
        add.l   d6,d1
        cmp.l   d0,d1
        bhi.s   .poolerr
.setadr:
        lea     act_n_adr,a1
        move.l  d6,(a1,d4.w)
.layn:  dbf     d5,.lay
        bra.s   .keep0
.poolerr:
        moveq   #-ASERR_POOL,d6
        bra     .fail

        ; --- (3) co zostaje, co do wczytania ---
.keep0: moveq   #0,d4                   ; rola*4
.keep:  move.w  d4,d0
        lsr.w   #1,d0                   ; rola*2
        lea     act_need,a0
        clr.w   (a0,d0.w)
        lea     act_n_id,a1
        move.w  (a1,d0.w),d1            ; nowy id
        beq.s   .nonew                  ; brak roli: wpis uniewazniony
        lea     act_n_adr,a1
        move.l  (a1,d4.w),d2            ; nowy adres
        lea     act_id,a1
        cmp.w   (a1,d0.w),d1
        bne.s   .ld
        lea     act_adr,a1
        cmp.l   (a1,d4.w),d2
        beq.s   .kn                     ; ten sam plik pod tym samym adresem: zostaje
.ld:    move.w  #1,(a0,d0.w)            ; do wczytania
.nonew: lea     act_id,a1
        clr.w   (a1,d0.w)               ; stary wpis niewazny (nowy ustawi sie po wczytaniu)
.kn:    addq.w  #4,d4
        cmp.w   #AF_N*4,d4
        blo.s   .keep

        ; --- (4) wczytywanie w kolejnosci polozenia na dyskietce ---
.pick:  moveq   #-1,d3                  ; d3.w = rola*4 wybranej roli (-1 = brak)
        move.w  #$ffff,d2               ; minimalny start16 (max start16 = 56319 < $FFFF)
        moveq   #0,d4
.sc2:   move.w  d4,d0
        lsr.w   #1,d0
        lea     act_need,a0
        tst.w   (a0,d0.w)
        beq.s   .scn
        lea     act_n_ent,a0
        movea.l (a0,d4.w),a0
        move.w  DIRE_START16(a0),d1
        cmp.w   d2,d1
        bhs.s   .scn                    ; nie nizej niz dotychczasowe minimum
        move.w  d1,d2
        move.w  d4,d3
.scn:   addq.w  #4,d4
        cmp.w   #AF_N*4,d4
        blo.s   .sc2
        tst.w   d3
        bmi.s   .fin                    ; nic wiecej do wczytania
        move.w  d3,d4                   ; d4 = rola*4
        move.w  d4,d5
        lsr.w   #1,d5                   ; d5 = rola*2
        lea     act_n_id,a0
        move.w  (a0,d5.w),d0            ; id
        move.w  d0,asset_err_id
        lea     act_n_adr,a0
        movea.l (a0,d4.w),a0            ; cel
        lea     act_n_cap,a1
        move.l  (a1,d4.w),d1            ; pojemnosc
        bsr     load_asset              ; d0 = rozmiar (>0) albo -DERR_*
        move.l  d0,d6
        ifd     A500_512
        bmi     .fail
        else
        bmi.s   .fail
        endc
        lea     act_n_id,a0             ; sukces: wpis roli wazny
        lea     act_id,a1
        move.w  (a0,d5.w),(a1,d5.w)
        lea     act_n_adr,a0
        lea     act_adr,a1
        move.l  (a0,d4.w),(a1,d4.w)
        lea     act_need,a0
        clr.w   (a0,d5.w)
        addq.l  #1,act_nload
        bra     .pick

        ; --- koniec: wyniki ---
.fin:
        ifd     A500_512
        cmp.w   #$12,d7
        bne.s   .noend
        bsr     low_end_load            ; obrazy potrzebne juz w 12. ticku zakonczenia
        move.l  d0,d6
        bmi     .fail
.noend:
        endc
        moveq   #0,d6
        moveq   #0,d4
.res:   lea     act_n_adr,a0
        lea     act_ptr,a1
        move.l  (a0,d4.w),(a1,d4.w)
        lea     act_n_siz,a0
        lea     act_size,a1
        move.l  (a0,d4.w),(a1,d4.w)
        addq.w  #4,d4
        cmp.w   #AF_N*4,d4
        blo.s   .res
        move.w  d7,act_cur
        clr.w   asset_err_id
.fail:  tst.b   disk_motor
        beq.s   .stopped
        bsr     disk_motor_off          ; (5) silnik stop; nastepne ladowanie rozpedzi go od nowa
.stopped:
        ifd     A500_512
        bsr     disk_cache_inval       ; bufor MFM wraca do czystego tla renderera
        endc
.out:   move.l  d6,d0
        movem.l (sp)+,d2-d7/a2-a5
        tst.l   d0
        rts

        ifd     A500_512
; low_end_load - ekrany koncowe w wolnym koncu obszaru aktu $12.
; Wejscie/wyjscie: d0 = 0 lub blad, niszczy d0-d1/a0-a1.
; Oryginal SMS: brak. Lacznosc z silnikiem dysku zamyka act_load.
low_end_load:
        move.w  #ASSET_SCR_END,d0
        lea     pool_act_mem+137152,a0
        move.l  #5336,d1
        bsr     low_phase_load
        bne.s   .out
        move.w  #ASSET_SCR_ENDB,d0
        lea     pool_act_mem+142488,a0
        move.l  #4456,d1
        bsr     low_phase_load
        bne.s   .out
        move.w  #ASSET_SCR_CRED,d0
        lea     pool_act_mem+146944,a0
        move.l  #2472,d1
        bsr     low_phase_load
        bne.s   .out
        move.w  #ASSET_END_GFX,d0
        lea     pool_act_mem+149416,a0
        move.l  #1584,d1
        bsr     low_phase_load
.out:   rts

; low_act_layout - wydziela pule wg pojemnosci pieciu plikow z katalogu.
; Wejscie: a3 = wiersz aktu, d7.w = poziom. Wyjscie: d0 = 0 lub blad.
; Niszczy: d0-d1/a0-a1. Oryginal SMS: brak (organizacja pamieci Amigi).
; Kazda rola dostaje file_cap zaokraglone do 8 B. Odczytywane sa wylacznie
; wpisy katalogu w RAM, bez dodatkowych operacji dysku. Po zmianie ukladu
; stare pliki moga zachodzic na siebie, wiec uniewazniamy je.
low_act_layout:
        movem.l d2-d5/a2,-(sp)
        moveq   #0,d2                   ; ACT: dane i muzyka
        moveq   #0,d3                   ; CHIPX: kafle
        moveq   #0,d4                   ; CHIPGFX: obiekty
        moveq   #0,d5
        movea.l a3,a2
.role:  moveq   #0,d0
        move.w  (a2)+,d0
        beq.s   .next
        move.w  d0,asset_err_id
        bsr     disk_find
        move.l  a0,d0
        beq     .noent
        bsr     file_cap
        addq.l  #7,d1
        and.l   #-8,d1
        cmp.w   #1,d5
        beq.s   .cells
        cmp.w   #2,d5
        beq.s   .bobs
        add.l   d1,d2
        bra.s   .next
.cells: add.l   d1,d3
        bra.s   .next
.bobs:  add.l   d1,d4
.next:  addq.w  #1,d5
        cmp.w   #AF_N,d5
        blo.s   .role
        move.l  d2,d0
        add.l   d3,d0
        add.l   d4,d0
        cmp.l   #151000,d0
        bhi.s   .poolerr
        cmp.w   #$12,d7
        bne.s   .place
        cmp.l   #137152,d0              ; koniec aktu musi zostawic miejsce na ekrany
        bhi.s   .poolerr
.place:
        lea     pool_act_mem,a0
        move.l  a0,d1
        lea     pool_tab+(POOL_ACT<<PT_SHIFT),a0
        move.l  d1,PT_BASE(a0)
        move.l  d1,PT_PTR(a0)
        move.l  d1,pool_seal+POOL_ACT*4
        add.l   d2,d1
        move.l  d1,PT_END(a0)
        lea     pool_tab+(POOL_CHIPX<<PT_SHIFT),a0
        move.l  d1,PT_BASE(a0)
        move.l  d1,PT_PTR(a0)
        move.l  d1,pool_seal+POOL_CHIPX*4
        add.l   d3,d1
        move.l  d1,PT_END(a0)
        lea     pool_tab+(POOL_CHIPGFX<<PT_SHIFT),a0
        move.l  d1,PT_BASE(a0)
        move.l  d1,PT_PTR(a0)
        move.l  d1,pool_seal+POOL_CHIPGFX*4
        add.l   d4,d1
        move.l  d1,PT_END(a0)
        lea     act_id,a0
        moveq   #AF_N-1,d0
.clear: clr.w   (a0)+
        dbf     d0,.clear
        moveq   #0,d0
        bra.s   .out
.noent: moveq   #-DERR_NOENT,d0
        bra.s   .out
.poolerr:
        moveq   #-ASERR_POOL,d0
.out:   movem.l (sp)+,d2-d5/a2
        tst.l   d0
        rts
        endc

; rekord roli (4 B na role, indeks = rola*4): pula.b, flaga "w dol".b, przesuniecie w wierszu act_files_tab.b, 0
act_roles:
        dc.b    POOL_ACT,0,AF_DATA,0            ; 0 DATA  - od znaku wody w gore
        dc.b    POOL_CHIPX,0,AF_CELLS,0         ; 1 CELLS - od znaku wody w gore, w POOL_CHIPX (osobna pula Chip: bufor bootblocka)
        dc.b    POOL_CHIPGFX,1,AF_BOBS,0        ; 2 BOBS  - od konca puli w dol
        dc.b    POOL_ACT,1,AF_MUS0,0            ; 3 MUS0  - od konca puli w dol (pod MUS1)
        dc.b    POOL_ACT,1,AF_MUS1,0            ; 4 MUS1  - na samym koncu puli
; kolejnosc liczenia ukladu: najpierw role "w dol" (kazda od aktualnej dolnej granicy), potem "w gore"
act_order:
        dc.b    4,3,2,0,1
        even

; ----------------------------------------------------------------------
; assets_pools_reset - przywraca wszystkie pule do stanu poczatkowego (puste): zeruje zajety obszar [baza, wskaznik) i ustawia
;   wskaznik na baze. Uzycie: pakiet muzyki hacktro (src/platform/hacktro.s) wczytuje sie do pul PRZED zestawem gry i musi po sobie
;   zostawic pule takie, jakby nic w nich nie bylo (zestaw gry laduje sie od bazy; luki wyrownania maja byc zerami jak w bss).
;   Wejscie : -   Wyjscie: -   Niszczy: d0-d1/a0-a1
;   Algorytm: dla kazdej puli: baza i wskaznik sa wyrownane do POOL_ALIGN (8 B), wiec czyszczenie dlugimi slowami (licznik 32-bit:
;   subq.l/bne, bez limitu 64K petli dbf); potem wskaznik = baza. Pule Chip (fale) czyscimy po wylaczeniu DMA audio (wolajacy).
; ----------------------------------------------------------------------
assets_pools_reset:
        bsr     chipx_sync              ; POOL_CHIPX: baza z disk_init (wpis pusty = nic do czyszczenia)
        lea     pool_tab,a0
        moveq   #POOL_NTAB-1,d1
.pool:  movea.l PT_BASE(a0),a1
        move.l  PT_PTR(a0),d0
        sub.l   a1,d0                   ; d0 = zajete bajty (wielokrotnosc 8; po skoku PTF_NO64K tez)
        beq.s   .nz
        lsr.l   #2,d0                   ; dlugie slowa
        move.l  d1,-(sp)
        moveq   #0,d1
.clr:   move.l  d1,(a1)+
        subq.l  #1,d0
        bne.s   .clr                    ; licznik 32-bit (subq.l/bne: bez ograniczenia 64K dbf)
        move.l  (sp)+,d1
.nz:    move.l  PT_BASE(a0),PT_PTR(a0)
        lea     16(a0),a0               ; nastepny wpis pool_tab (1 << PT_SHIFT)
        dbf     d1,.pool
        rts

; ----------------------------------------------------------------------
; assets_load_list - laduje liste plikow {id.b, pula.b}
;   Wejscie : a0 = lista, d0.w = liczba wpisow, a1 = procedura postepu albo 0 (wolana z d0 = ile gotowe, d1 = ile razem;
;             moze niszczyc d0-d1/a0-a1; wolana przed pierwszym plikiem z d0 = 0 i po kazdym)
;   Wyjscie : d0 = 0 / kod bledu z assets_load (ujemny); asset_err_id = id nieudanego pliku; asset_total_lines = czas (linie 64 us)
;   Niszczy : d0-d1/a0-a1 (d2-d7/a2-a6 zachowane)
;   DEBUG   : wiersz logu na plik: "asset id=.. size=.. pool=.. ms=.."
; ----------------------------------------------------------------------
assets_load_list:
        movem.l d2-d7/a2-a3,-(sp)
        movea.l a0,a2                   ; a2 = lista
        movea.l a1,a3                   ; a3 = postep
        move.w  d0,d6                   ; d6 = razem
        moveq   #0,d5                   ; d5 = gotowe
        clr.w   asset_err_id
        bsr     now_lines
        move.l  d0,asset_start
        BTMARK  "files_start"           ; (BOOT_TIME) poczatek ladowania zestawu
        bsr     .prog
        ifd     A500_512
        bra     .next
        else
        bra.s   .next
        endc
.loop:  moveq   #0,d2
        move.b  (a2)+,d2                ; id
        moveq   #0,d1
        move.b  (a2)+,d1                ; pula
        move.w  d2,asset_err_id
        ifd     A500_512
        cmp.w   #ASSET_SCR_TITLE,d2
        blo.s   .resident
        cmp.w   #ASSET_MAP2,d2
        bls     .skipped
        cmp.w   #ASSET_SCR_ROBO,d2
        blo.s   .resident
        cmp.w   #ASSET_END_GFX,d2
        bls     .skipped
.resident:
        endc
        ifd     DEBUG
        move.w  d1,asset_pool_dbg
        bsr     now_lines
        move.l  d0,d7                   ; t0
        move.w  d2,d0
        move.w  asset_pool_dbg,d1
        endc
        move.w  d2,d0
        bsr     assets_load
        tst.l   d0
        bne.s   .fail
        ifd     DEBUG
        bsr     now_lines
        sub.l   d7,d0
        lsl.l   #3,d0
        moveq   #125,d1
        bsr     udiv32                  ; ms = linie*64/1000
        move.l  d0,d4
        lea     t_id(pc),a0
        bsr     dbg_puts
        move.l  d2,d0
        bsr     dbg_dec32
        lea     t_size(pc),a0
        bsr     dbg_puts
        lea     asset_size,a0
        move.w  d2,d0
        lsl.w   #2,d0
        move.l  (a0,d0.w),d0
        bsr     dbg_dec32
        lea     t_ms(pc),a0
        bsr     dbg_puts
        move.l  d4,d0
        bsr     dbg_dec32
        bsr     dbg_nl
        endc
        ifd     A500_512
.skipped:
        endc
        addq.w  #1,d5
        bsr     .prog
.next:  cmp.w   d6,d5
        ifd     A500_512
        blo     .loop
        else
        blo.s   .loop
        endc
        moveq   #0,d0
.fail:  ; d0 = kod (ujemny), asset_err_id = id
.end:   move.l  d0,d4
        BTMARK  "files_done"            ; (BOOT_TIME) koniec ladowania zestawu
        bsr     now_lines
        sub.l   asset_start,d0
        move.l  d0,asset_total_lines
        move.l  d4,d0
        movem.l (sp)+,d2-d7/a2-a3
        tst.l   d0
        rts
.prog:  move.l  a3,d0
        beq.s   .np
        movea.l a3,a0
        move.w  d5,d0
        move.w  d6,d1
        and.l   #$ffff,d0
        and.l   #$ffff,d1
        jsr     (a0)
.np:    rts

t_id:   dc.b    'asset id=',0
t_size: dc.b    ' size=',0
t_ms:   dc.b    ' ms=',0
        even

        section data,data
        even
; pool_tab: {baza.l, koniec.l, wskaznik.l, flagi.w, nastepnik.w} x POOL_NTAB (PT_*, indeks = POOL_*), 16 B / wpis (relokowane przez loader)
pool_tab:
        ifd     A500_512
        dc.l    pool_gfx_mem,pool_gfx_mem+LOW_GFX_SIZE,pool_gfx_mem
        dc.w    0,-1
        dc.l    pool_data_mem,pool_data_mem+LOW_DATA_SIZE,pool_data_mem
        dc.w    0,POOL_DATAX
        dc.l    pool_act_mem,pool_act_mem,pool_act_mem
        dc.w    0,-1
        dc.l    pool_gfx_mem+LOW_GFX_SIZE,pool_gfx_mem+LOW_GFX_SIZE+LOW_WAVES_SIZE,pool_gfx_mem+LOW_GFX_SIZE
        dc.w    PTF_NO64K,-1
        else
        dc.l    pool_gfx_mem,pool_gfx_mem+POOL_GFX_SIZE,pool_gfx_mem                    ; POOL_GFX
        dc.w    0,-1
        dc.l    pool_data_mem,pool_data_mem+POOL_DATA_HUNK,pool_data_mem                ; POOL_DATA -> nastepnik: dziura w pool_rom
        dc.w    0,POOL_DATAX
        dc.l    chip_gfx_mem,chip_gfx_mem+POOL_CHIPGFX_SIZE,chip_gfx_mem                ; POOL_CHIPGFX
        dc.w    0,-1
        dc.l    waves_mem,waves_mem+POOL_WAVES_SIZE,waves_mem                           ; POOL_WAVES
        dc.w    PTF_NO64K,-1
        endc
        dc.l    pool_act_mem,pool_act_mem+POOL_ACT_SIZE,pool_act_mem                    ; POOL_ACT
        dc.w    0,-1
        dc.l    rom_a4+CORE_ROM_BASE,pool_rom_mem+POOL_ROM_HUNK,rom_a4+CORE_ROM_BASE    ; POOL_ROM: pod a4+CORE_ROM_BASE do konca hunka
        dc.w    0,-1
        dc.l    pool_rom_mem+ROM2_OFF,pool_rom_mem+ROM2_OFF+ROM2_SIZE+ROM2_SLACK,pool_rom_mem+ROM2_OFF ; POOL_ROM2
        dc.w    0,-1
        dc.l    0,0,0                                                                   ; POOL_CHIPX: baza z disk_init (chipx_sync)
        dc.w    0,-1
        dc.l    pool_rom_mem+HOLE_START,pool_rom_mem+HOLE_END,pool_rom_mem+HOLE_START   ; POOL_DATAX: dziura w pool_rom
        dc.w    0,-1

act_cur:        dc.w    $ffff           ; g_level wczytany przez act_load ($FFFF = zaden / blad)
        even
act_tabp:       dc.l    act_files_tab       ; biezaca tablica aktow (act_set_tab)

        ifd     TEST_BUILD
act_files_tab:
        ds.b    AF_SIZE*AF_LEVELS       ; test: pusta tablica (wiersze dostarcza act_set_tab)
        else
        include "gen/actsets.i"         ; act_files_tab (tools/steps/35_game.py): AF_LEVELS wierszy po AF_SIZE B
        endif

        section bss,bss
        even
asset_ptr:      ds.l    MAX_ASSETS      ; adres zaladowanego pliku (0 = nie zaladowany)
asset_size:     ds.l    MAX_ASSETS      ; rozmiar po rozpakowaniu
asset_start:    ds.l    1
asset_total_lines: ds.l 1               ; czas ostatniego assets_load_list (linie 64 us)
asset_err_id:   ds.w    1
asset_pool_dbg: ds.w    1
act_ptr:        ds.l    AF_N            ; act_load: adresy plikow aktu (0 = brak roli)
act_size:       ds.l    AF_N            ; rozmiary po rozpakowaniu
act_nload:      ds.l    1               ; diagnostyka: liczba plikow aktu faktycznie wczytanych z dyskietki (od startu)
act_id:         ds.w    AF_N            ; id pliku aktualnie wazny w roli (0 = brak/niewazny)
act_adr:        ds.l    AF_N            ; adres pliku wazny w roli
act_need:       ds.w    AF_N            ; robocze: 1 = rola do wczytania
act_n_id:       ds.w    AF_N            ; robocze: nowy uklad (id, adres, pojemnosc, rozmiar, wpis katalogu)
act_n_adr:      ds.l    AF_N
act_n_cap:      ds.l    AF_N
act_n_siz:      ds.l    AF_N
act_n_ent:      ds.l    AF_N
act_low:        ds.l    POOL_NTAB       ; robocze: dolna granica obszaru "w dol" na pule
pool_seal:      ds.l    POOL_NTAB       ; znak wody (assets_seal) na pule

        section pool_gfx,bss
        ifd     A500_512
        cnop    0,8
pool_gfx_mem:   ds.b    LOW_WAVES_SIZE+LOW_GFX_SIZE
        else
        even
pool_gfx_mem:   ds.b    POOL_GFX_SIZE
        endc

        section pool_data,bss
        even
        ifd     A500_512
pool_data_mem:  ds.b    LOW_DATA_SIZE
        else
pool_data_mem:  ds.b    POOL_DATA_HUNK
        endc

        section pool_act,bss
        ifd     A500_512
        cnop    0,8
pool_act_mem:   ds.b    96000
        section pool_act2,bss
        cnop    0,8
pool_act_tail:  ds.b    55000           ; mini-loader musi polozyc bezposrednio za pool_act
        else
        even
pool_act_mem:   ds.b    POOL_ACT_SIZE
        endc

        section pool_rom,bss            ; 64 KiB: bank 2 pod +0, a4 = rom_a4 = +$8000, banki 0-1 od a4 (patrz naglowek)
        cnop    0,8
pool_rom_mem:   ds.b    $8000
rom_a4:         ds.b    POOL_ROM_HUNK-$8000

        ifnd    A500_512
        section chip_gfx,bss_c
        cnop    0,8
chip_gfx_mem:   ds.b    POOL_CHIPGFX_SIZE

        section chip_misc,bss_c
        cnop    0,8
waves_mem:      ds.b    POOL_WAVES_SIZE
        endc
