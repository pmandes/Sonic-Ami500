; audio_hw.i - stale odtwarzacza audio (WP-P5): struktury, kody bledow, parametry. Zasady: docs/audio.md, plan-platforma.md par. 8.
;
; Wymaga: include/hw.i (AUD_*, rejestry audio). Uzywane przez src/audio/player.s, sfx.s i programy testowe.
;
; ------------------------------------------------------------------------------------------------
; API (wszystkie procedury: wejscie w rejestrach, patrz naglowki w player.s / sfx.s)
;   audio_init   a0 = struktura AB_* (bank zasobow)           -> d0.l = 0 ok, inaczej maska bledow AERR_* (AERR_FATAL = DMA
;                nie wystartowal; wolajacy MUSI to potraktowac jako blad krytyczny)
;   audio_events a0 = &ae_n (bajt liczby wpisow; wpisy cmd.b,arg.b od a0+2) - raz na tick logiki (poza przerwaniem)
;   audio_tick   (z przerwania VERTB przez irq_set_hook; a6 = CUSTOM; niszczy d0-d1/a0-a1, reszte zachowuje)
; Zdarzenia rdzenia (plan-rdzen.md 4.3, src/core/macros.i SND_*): 1 MUSIC n, 2 STOP, 3 SFX n, 4 FADE_OUT, 5 PAUSE,
; 6 RESUME, 7 TEMPO n.
; Wszystkie zmienne odtwarzacza leza w jednym bloku aud_vars (offsety AV_*); procedury wewnetrzne: a5 = aud_vars, a6 = CUSTOM.
; ------------------------------------------------------------------------------------------------

        ifnd AUDIO_HW_I
AUDIO_HW_I equ 1

; --- struktura banku zasobow (budowana przez loader / program testowy; pola long wyrownane do slowa) ---
AB_WAVES        equ 0           ; .l adres waves.bin w Chip RAM (cala pula w jednym bloku 64 KiB - patrz AERR_POOL64K)
AB_WTAB         equ 4           ; .l adres waves_tab.bin (naglowek "WTAB", pool_id.l, count.w, pad.w, wpisy 8 B)
AB_MUSTAB       equ 8           ; NIEUZYWANE (zawsze 0; dawniej adres music_tab.bin - tablica zniknela, AB_MUSIC jest indeksowany numerem SMS)
AB_SFX          equ 12          ; .l adres sfx.bin (bank efektow)
AB_MUSIC        equ 16          ; .l x AB_NMUSIC_MAX: adresy plikow .spm INDEKSOWANE NUMEREM MUZYKI SMS ($00-$14); 0 = niewczytana
                                ; (bossy $0B-$0D wskazuja ten sam plik; muzyke aktu wpisuje platforma wg ACT_MUS z naglowka aktu)
AB_NMUSIC_MAX   equ $15
AB_SIZE         equ AB_MUSIC+4*AB_NMUSIC_MAX

; --- formaty (zob. tools/audio/spm.py) ---
SPM_FRAMES      equ 4           ; .w liczba ramek
SPM_LOOPFRAME   equ 6           ; .w ramka petli ($FFFF = bez petli)
SPM_OFS         equ 8           ; 3 x .l offsety strumieni glosow (od poczatku pliku)
SPM_LOOPOFS     equ 20          ; 3 x .l offsety punktow petli (od poczatku pliku; 0 = bez petli)
SPM_POOLID      equ 32          ; .l identyfikator puli fal (crc32)
SFX_N           equ 4           ; .w liczba efektow
SFX_POOLID      equ 8           ; .l identyfikator puli fal
SFX_TAB         equ 12          ; n x .l offsety efektow (od poczatku pliku); efekt: prio.b, flagi.b, loop_ofs.w, zetony
WTAB_POOLID     equ 4           ; .l
WTAB_COUNT      equ 8           ; .w
WTAB_ENTRIES    equ 12          ; wpisy: ptr.l (offset w waves.bin), len_words.w, pad.w

; --- zetony strumienia (tools/audio/spm.py) ---
TOK_SET         equ $4000       ; 01: ustaw (bit 13 = okres nastepny, bit 12 = fala nastepna, bity 0-6 = glosnosc)
TOK_HOLD        equ $8000       ; 10: sama glosnosc przez n ramek (bity 7-13 = n-1)
TOK_CTRL        equ $C000       ; 11: 0 = koniec strumienia (T_END), 1 = skok do petli (T_LOOP)
TOK_VOLMASK     equ $007F
TOK_WAITSHIFT   equ 7
NO_LOOP         equ $FFFF       ; SPM_LOOPFRAME / loop_ofs w banku SFX: brak petli

; --- glos (stan strumienia): muzyka AUD0-2, efekty AUD3 ---
VS_PTR          equ 0           ; .l biezacy zeton (adres bezwzgledny); glos skonczony wskazuje strumien "martwy"
VS_LOOP         equ 4           ; .l zeton punktu petli
VS_WAIT         equ 8           ; .w licznik oczekiwania: subq/bpl co ramke; < 0 = pobierz zeton
VS_VOL          equ 10          ; .w glosnosc surowa 0..64 (przed wyciszaniem)
VS_SIZE         equ 12

; --- blok zmiennych aud_vars (a5) ---
AV_BANK         equ 0           ; .l bank zasobow
AV_MUS          equ 4           ; 3 x VS_SIZE: glosy muzyki
AV_SFX          equ 40          ; VS_SIZE: glos efektu
AV_FADEROW      equ 52          ; .l wiersz tablicy wyciszania (65 B: glosnosc 0..64 -> glosnosc po wyciszeniu)
AV_TEMPO        equ 56          ; .w TEMPO_NORMAL / TEMPO_FAST (8.8 krokow na VBlank)
AV_ACC          equ 58          ; .w ulamek akumulatora tempa
AV_FADE         equ 60          ; .w licznik wyciszania
AV_ATT          equ 62          ; .w biezacy stopien wyciszania (licznik >> 8)
AV_LIVE         equ 64          ; .b liczba glosow muzyki, ktore jeszcze graja (spada przy T_END)
AV_ACTIVE       equ 65          ; .b 1 = muzyka gra
AV_FADING       equ 66          ; .b 1 = trwa wyciszanie
AV_CUR          equ 67          ; .b numer muzyki SMS, ktory gra (NO_MUSIC = nic)
AV_SFXCUR       equ 68          ; .b numer grajacego efektu (NO_SFX = nic)
AV_SFXPRIO      equ 69          ; .b priorytet grajacego efektu ($FF = brak)
AV_FLAGS        equ 70          ; .b bit AF_PAUSED
AV_ERRS         equ 71          ; .b licznik zignorowanych blednych zdarzen (np. MUSIC bez pliku)
AV_LOOPS        equ 72          ; .w ile razy glos przeszedl przez punkt petli (tylko gdy AUD_STATS - testy)
AV_WAVES        equ 76          ; tablica fal: 8 B na fale (ptr.l bezwzgledny, len_words.w, pad.w)
AUD_MAXWAVES    equ 256         ; pojemnosc tablicy fal (caly katalog ma 188 fal, uzyte w grze 102)
AV_SIZE         equ AV_WAVES+8*AUD_MAXWAVES

; --- zdarzenia (jak SND_* w src/core/macros.i) ---
AEV_MUSIC       equ 1
AEV_STOP        equ 2
AEV_SFX         equ 3
AEV_FADE_OUT    equ 4
AEV_PAUSE       equ 5
AEV_RESUME      equ 6
AEV_TEMPO       equ 7
AEV_MAXMUSIC    equ $15         ; numery muzyki SMS 0..$14 (AB_MUSIC ma $15 wskaznikow)

; --- bity AV_FLAGS ---
AF_PAUSED       equ 0

; --- kody bledow audio_init ---
AERR_MAGIC      equ 1           ; zly znacznik pliku albo bledna liczba fal
AERR_POOLID     equ 2           ; identyfikator puli fal inny niz w waves_tab (zasoby z roznych buildow)
AERR_POOL64K    equ 4           ; pula fal przekracza granice 64 KiB (zapisujemy tylko AUDxLCL)
AERR_FATAL      equ AERR_POOLID|AERR_POOL64K|AERR_MAGIC   ; z tymi bitami audio_init NIE wlacza DMA audio

; --- parametry ---
AUD_IDLE_PER    equ 256         ; okres fali ciszy (petla 2 slowa = 4 probki)
TEMPO_NORMAL    equ $0100       ; mus_tempo 8.8: krokow muzyki na VBlank; 1,00 = jak SMS (PAL 50 Hz)
TEMPO_FAST      equ $0200       ; TEMPO 1 (buty): 2,00 - w SMS komenda $80 / tick_tempo $0001 (03:47D0, 03:6704, 01:49CA)
FADE_STEP       equ $28         ; licznik wyciszania += $28 na ramke (snddrv_fade_out), att = licznik >> 8, stop przy $1000
FADE_END        equ $1000
FADE_ROWS       equ 16          ; stopnie wyciszania (att 0..15)
FADE_ROW        equ 65          ; bajtow na wiersz tablicy wyciszania
NO_MUSIC        equ $ff
NO_SFX          equ $ff

        endc
