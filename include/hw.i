; hw.i - sprzet Amigi (OCS/ECS/AGA) dla projektu SonicAmi500
;
; Wlasne definicje faktow sprzetowych (offsety rejestrow, bity, wektory).
; Nazwy zgodne z konwencja NDK (hardware/custom.i, cia.i, dmabits.i,
; intbits.i), ale plik jest napisany od zera - nie jest kopia NDK.
;
; Uzycie: lea CUSTOM,a6 ; potem move.w #x,DMACON(a6)
;         lea CIAA,a5   ; potem move.b CIAPRA(a5),d0
; Wszystkie offsety rejestrow custom sa wzgledem CUSTOM ($dff000).
; R = tylko odczyt, W = tylko zapis, S = strobe (zapis dowolnej wartosci).
; Rejestry oznaczone (ECS)/(AGA) NIE istnieja w OCS - profil OCS ich nie dotyka.
; Plik jest bezpieczny wielokrotnie includowany (guard HW_I).

        ifnd HW_I
HW_I      equ 1

; ----------------------------------------------------------------------
; Baza ukladow custom
; ----------------------------------------------------------------------
CUSTOM       equ $dff000      ; baza rejestrow custom (Agnus/Denise/Paula)

; ----------------------------------------------------------------------
; Rejestry custom - odczyt (adresy $000-$01e)
; ----------------------------------------------------------------------
BLTDDAT      equ $000    ; R (early read) dane wynikowe blittera, nieuzywane
DMACONR      equ $002    ; R odczyt DMACON; bit 14 = BBUSY (blitter zajety), bit 13 = BZERO
VPOSR        equ $004    ; R pozycja pionowa wiazki: bit 0 = V8, bity 15 = LOF, 14-8 = id Agnusa
VHPOSR       equ $006    ; R pozycja wiazki: bity 15-8 = V7-V0, bity 7-0 = H8-H1
DSKDATR      equ $008    ; R (early read) dane dyskowe, nieuzywane
JOY0DAT      equ $00a    ; R dane portu 0 (mysz: licznik V/H; joystick: kierunki)
JOY1DAT      equ $00c    ; R dane portu 1 (mysz: licznik V/H; joystick: kierunki)
CLXDAT       equ $00e    ; R status kolizji sprite/playfield (kasowany przy odczycie)
ADKCONR      equ $010    ; R odczyt ADKCON (konfiguracja audio i dysku)
POT0DAT      equ $012    ; R licznik potencjometru portu 0 (paddle/mysz)
POT1DAT      equ $014    ; R licznik potencjometru portu 1 (paddle/mysz)
POTGOR       equ $016    ; R odczyt linii portow potencjometrow (przyciski 2 i 3)
SERDATR      equ $018    ; R status i dane portu szeregowego
DSKBYTR      equ $01a    ; R bajt dyskowy i status DMA dysku (DSKBYT, DMAON, DISKWRITE, WORDEQUAL)
INTENAR      equ $01c    ; R odczyt INTENA (maska przerwan)
INTREQR      equ $01e    ; R odczyt INTREQ (oczekujace przerwania)
POTINP       equ POTGOR       ; alias nazwy z Hardware Reference Manual
; POTGO / POTGOR: linie przyciskow (pin 9 portu 2 = RY); nazwy bitow wg Autodocs potgo.resource (NDK)
POTGOB_OUTRY equ 15      ; POTGO: wlacz wyjscie linii RY (pin 9 portu 2) (numer bitu)
POTGOB_DATRY equ 14      ; POTGO: stan wyjscia / POTGOR: odczyt linii RY, 0 = przycisk wcisniety (numer bitu)
POTGOF_OUTRY equ 1<<POTGOB_OUTRY ; (maska)
POTGOF_DATRY equ 1<<POTGOB_DATRY ; (maska)
POTGORB_DATRY equ POTGOB_DATRY ; POTGOR: numer bitu linii RY

; ----------------------------------------------------------------------
; Rejestry custom - dysk, pozycja, szeregowy ($020-$03e)
; ----------------------------------------------------------------------
DSKPTH       equ $020    ; W dysk: wskaznik DMA, starsze slowo (adres Chip RAM)
DSKPTL       equ $022    ; W dysk: wskaznik DMA, mlodsze slowo
DSKLEN       equ $024    ; W dlugosc i start DMA dysku (zapisac DWA razy, by wystartowac)
DSKDAT       equ $026    ; W dane dyskowe do zapisu (tylko bez DMA)
REFPTR       equ $028    ; W wskaznik odswiezania RAM (nie ruszac)
VPOSW        equ $02a    ; W zapis VPOSR (LOF i V8) - ustawienie pozycji
VHPOSW       equ $02c    ; W zapis VHPOSR - ustawienie pozycji
COPCON       equ $02e    ; W kontrola Coppera; bit 1 = CDANG (dostep do rejestrow < $080)
SERDAT       equ $030    ; W dane portu szeregowego do wyslania
SERPER       equ $032    ; W okres transmisji szeregowej i tryb 9-bitowy
POTGO        equ $034    ; W start odczytu potencjometrow, sterowanie liniami POT
JOYTEST      equ $036    ; W zapis licznikow JOYxDAT (test)
STREQU       equ $038    ; S strobe: synchronizacja, impuls EQU (nie ruszac)
STRVBL       equ $03a    ; S strobe: synchronizacja pionowa (vblank)
STRHOR       equ $03c    ; S strobe: synchronizacja pozioma (nie ruszac)
STRLONG      equ $03e    ; S strobe: identyfikacja dlugiej linii (nie ruszac)

; ----------------------------------------------------------------------
; Blitter ($040-$07a)
; ----------------------------------------------------------------------
BLTCON0      equ $040    ; W blitter: ASH (4b), USEA-D (4b), minterm LF (8b)
BLTCON1      equ $042    ; W blitter: BSH (4b), tryb linii/wypelnienia/DESC
BLTAFWM      equ $044    ; W maska pierwszego slowa zrodla A (zawsze ustawiac, zwykle $ffff)
BLTALWM      equ $046    ; W maska ostatniego slowa zrodla A (zawsze ustawiac, zwykle $ffff)
BLTCPTH      equ $048    ; W wskaznik zrodla C, starsze slowo
BLTCPTL      equ $04a    ; W wskaznik zrodla C, mlodsze slowo
BLTBPTH      equ $04c    ; W wskaznik zrodla B, starsze slowo
BLTBPTL      equ $04e    ; W wskaznik zrodla B, mlodsze slowo
BLTAPTH      equ $050    ; W wskaznik zrodla A, starsze slowo
BLTAPTL      equ $052    ; W wskaznik zrodla A, mlodsze slowo
BLTDPTH      equ $054    ; W wskaznik celu D, starsze slowo
BLTDPTL      equ $056    ; W wskaznik celu D, mlodsze slowo
BLTSIZE      equ $058    ; W rozmiar (wysokosc<<6 | szerokosc w slowach) i START blittera
BLTCON0L     equ $05a    ; W (ECS) mlodszy bajt BLTCON0 (minterm), bez zmiany USEx/ASH
BLTSIZV      equ $05c    ; W (ECS) wysokosc blittera (15 bit), wymaga potem BLTSIZH
BLTSIZH      equ $05e    ; W (ECS) szerokosc blittera (11 bit) i START blittera
BLTCMOD      equ $060    ; W modulo zrodla C (bajty, ze znakiem)
BLTBMOD      equ $062    ; W modulo zrodla B (bajty, ze znakiem)
BLTAMOD      equ $064    ; W modulo zrodla A (bajty, ze znakiem)
BLTDMOD      equ $066    ; W modulo celu D (bajty, ze znakiem)
BLTCDAT      equ $070    ; W dane zrodla C (rejestr danych, bez DMA)
BLTBDAT      equ $072    ; W dane zrodla B (rejestr danych, bez DMA)
BLTADAT      equ $074    ; W dane zrodla A (rejestr danych, bez DMA)

; ----------------------------------------------------------------------
; Rozne ($078-$07e)
; ----------------------------------------------------------------------
SPRHDAT      equ $078    ; W (AGA) dane sprite'a high (nie uzywac w OCS)
BPLHDAT      equ $07a    ; W (AGA) dane bitplanu high (nie uzywac w OCS)
DENISEID     equ $07c    ; R (ECS) identyfikator Denise ($fc = ECS; na OCS odczyt smieci)
DSKSYNC      equ $07e    ; W slowo synchronizacji dysku (MFM: $4489)

; ----------------------------------------------------------------------
; Copper i okno ($080-$094)
; ----------------------------------------------------------------------
COP1LCH      equ $080    ; W adres listy Coppera 1, starsze slowo
COP1LCL      equ $082    ; W adres listy Coppera 1, mlodsze slowo
COP2LCH      equ $084    ; W adres listy Coppera 2, starsze slowo
COP2LCL      equ $086    ; W adres listy Coppera 2, mlodsze slowo
COPJMP1      equ $088    ; S strobe: skok Coppera do listy 1
COPJMP2      equ $08a    ; S strobe: skok Coppera do listy 2
COPINS       equ $08c    ; W (rzadko) rejestr instrukcji Coppera
DIWSTRT      equ $08e    ; W poczatek okna ekranu: bity 15-8 = V, 7-0 = H
DIWSTOP      equ $090    ; W koniec okna ekranu: bity 15-8 = V (bez bitu 8), 7-0 = H (bez bitu 8)
DDFSTRT      equ $092    ; W poczatek pobierania danych bitplanow (poziom, po 2 cc)
DDFSTOP      equ $094    ; W koniec pobierania danych bitplanow

; ----------------------------------------------------------------------
; DMA, przerwania, ADK ($096-$09e) - zapis z semantyka SET/CLR (bit 15)
; ----------------------------------------------------------------------
DMACON       equ $096    ; W kontrola DMA; bit 15 = SET/CLR (1 = ustaw podane bity, 0 = skasuj)
CLXCON       equ $098    ; W kontrola wykrywania kolizji (maski i wartosci planow)
INTENA       equ $09a    ; W maska przerwan; bit 15 = SET/CLR; bit 14 = INTEN (master)
INTREQ       equ $09c    ; W zadania przerwan; bit 15 = SET/CLR (kasowanie bez bitu 15)
ADKCON       equ $09e    ; W audio/dysk: modulacja kanalow, precomp, MFM; bit 15 = SET/CLR

; ----------------------------------------------------------------------
; Audio (Paula): kanaly 0-3, po $10 bajtow ($0a0-$0de)
; ----------------------------------------------------------------------
AUD0LCH      equ $0a0    ; W kanal 0: adres sampla, starsze slowo (Chip RAM)
AUD0LCL      equ $0a2    ; W kanal 0: adres sampla, mlodsze slowo
AUD0LEN      equ $0a4    ; W kanal 0: dlugosc sampla w slowach (0 = 65536)
AUD0PER      equ $0a6    ; W kanal 0: okres (min 124 cc; f = zegar/okres)
AUD0VOL      equ $0a8    ; W kanal 0: glosnosc 0-64 (bit 6 = max)
AUD0DAT      equ $0aa    ; W kanal 0: dane 16 b (2 probki 8 b) bez DMA
AUD0LC       equ AUD0LCH     ; alias: move.l adres,AUD0LC(a6)
AUD0         equ $0a0        ; baza bloku kanalu 0 (uzyj z offsetami AUD_*)
AUD1LCH      equ $0b0    ; W kanal 1: adres sampla, starsze slowo (Chip RAM)
AUD1LCL      equ $0b2    ; W kanal 1: adres sampla, mlodsze slowo
AUD1LEN      equ $0b4    ; W kanal 1: dlugosc sampla w slowach (0 = 65536)
AUD1PER      equ $0b6    ; W kanal 1: okres (min 124 cc; f = zegar/okres)
AUD1VOL      equ $0b8    ; W kanal 1: glosnosc 0-64 (bit 6 = max)
AUD1DAT      equ $0ba    ; W kanal 1: dane 16 b (2 probki 8 b) bez DMA
AUD1LC       equ AUD1LCH     ; alias: move.l adres,AUD1LC(a6)
AUD1         equ $0b0        ; baza bloku kanalu 1 (uzyj z offsetami AUD_*)
AUD2LCH      equ $0c0    ; W kanal 2: adres sampla, starsze slowo (Chip RAM)
AUD2LCL      equ $0c2    ; W kanal 2: adres sampla, mlodsze slowo
AUD2LEN      equ $0c4    ; W kanal 2: dlugosc sampla w slowach (0 = 65536)
AUD2PER      equ $0c6    ; W kanal 2: okres (min 124 cc; f = zegar/okres)
AUD2VOL      equ $0c8    ; W kanal 2: glosnosc 0-64 (bit 6 = max)
AUD2DAT      equ $0ca    ; W kanal 2: dane 16 b (2 probki 8 b) bez DMA
AUD2LC       equ AUD2LCH     ; alias: move.l adres,AUD2LC(a6)
AUD2         equ $0c0        ; baza bloku kanalu 2 (uzyj z offsetami AUD_*)
AUD3LCH      equ $0d0    ; W kanal 3: adres sampla, starsze slowo (Chip RAM)
AUD3LCL      equ $0d2    ; W kanal 3: adres sampla, mlodsze slowo
AUD3LEN      equ $0d4    ; W kanal 3: dlugosc sampla w slowach (0 = 65536)
AUD3PER      equ $0d6    ; W kanal 3: okres (min 124 cc; f = zegar/okres)
AUD3VOL      equ $0d8    ; W kanal 3: glosnosc 0-64 (bit 6 = max)
AUD3DAT      equ $0da    ; W kanal 3: dane 16 b (2 probki 8 b) bez DMA
AUD3LC       equ AUD3LCH     ; alias: move.l adres,AUD3LC(a6)
AUD3         equ $0d0        ; baza bloku kanalu 3 (uzyj z offsetami AUD_*)
; Offsety wewnatrz bloku kanalu (baza = AUDn): move.w d0,AUD_PER(a0), a0=CUSTOM+AUDn
AUD_LCH      equ $00          ; offset: adres sampla, starsze slowo
AUD_LCL      equ $02          ; offset: adres sampla, mlodsze slowo
AUD_LC       equ $00          ; offset: adres sampla jako long (move.l)
AUD_LEN      equ $04          ; offset: dlugosc w slowach
AUD_PER      equ $06          ; offset: okres
AUD_VOL      equ $08          ; offset: glosnosc
AUD_DAT      equ $0a          ; offset: dane
AUD_SIZE     equ $10          ; odstep miedzy blokami kanalow

; ----------------------------------------------------------------------
; Bitplany i sterowanie obrazem ($0e0-$11e)
; ----------------------------------------------------------------------
BPL1PTH      equ $0e0    ; W wskaznik bitplanu 1, starsze slowo
BPL1PTL      equ $0e2    ; W wskaznik bitplanu 1, mlodsze slowo
BPL1PT       equ BPL1PTH     ; alias: move.l adres,BPL1PT(a6)
BPL2PTH      equ $0e4    ; W wskaznik bitplanu 2, starsze slowo
BPL2PTL      equ $0e6    ; W wskaznik bitplanu 2, mlodsze slowo
BPL2PT       equ BPL2PTH     ; alias: move.l adres,BPL2PT(a6)
BPL3PTH      equ $0e8    ; W wskaznik bitplanu 3, starsze slowo
BPL3PTL      equ $0ea    ; W wskaznik bitplanu 3, mlodsze slowo
BPL3PT       equ BPL3PTH     ; alias: move.l adres,BPL3PT(a6)
BPL4PTH      equ $0ec    ; W wskaznik bitplanu 4, starsze slowo
BPL4PTL      equ $0ee    ; W wskaznik bitplanu 4, mlodsze slowo
BPL4PT       equ BPL4PTH     ; alias: move.l adres,BPL4PT(a6)
BPL5PTH      equ $0f0    ; W wskaznik bitplanu 5, starsze slowo
BPL5PTL      equ $0f2    ; W wskaznik bitplanu 5, mlodsze slowo
BPL5PT       equ BPL5PTH     ; alias: move.l adres,BPL5PT(a6)
BPL6PTH      equ $0f4    ; W wskaznik bitplanu 6, starsze slowo
BPL6PTL      equ $0f6    ; W wskaznik bitplanu 6, mlodsze slowo
BPL6PT       equ BPL6PTH     ; alias: move.l adres,BPL6PT(a6)
BPLCON0      equ $100    ; W kontrola bitplanow: HIRES, BPU (liczba planow), HAM, DPF, COLOR, LACE
BPLCON1      equ $102    ; W opoznienie przewijania poziomego: bity 3-0 = PF1, 7-4 = PF2 (0-15 px)
BPLCON2      equ $104    ; W priorytety sprite'ow i playfieldow (PF2PRI, PF1P, PF2P)
BPLCON3      equ $106    ; W (ECS) kontrola: BRDRBLNK, BRDNTRAN, SPRES; AGA: bank kolorow
BPL1MOD      equ $108    ; W modulo nieparzystych bitplanow (1,3,5), bajty ze znakiem
BPL2MOD      equ $10a    ; W modulo parzystych bitplanow (2,4,6), bajty ze znakiem
BPLCON4      equ $10c    ; W (AGA) maski bitplanow/sprite'ow kolorow - NIE uzywac w OCS
CLXCON2      equ $10e    ; W (AGA) rozszerzenie CLXCON dla planow 7-8 - NIE uzywac w OCS
BPL1DAT      equ $110    ; W dane bitplanu 1 (rejestr Denise; ladowany przez DMA)
BPL2DAT      equ $112    ; W dane bitplanu 2 (rejestr Denise; ladowany przez DMA)
BPL3DAT      equ $114    ; W dane bitplanu 3 (rejestr Denise; ladowany przez DMA)
BPL4DAT      equ $116    ; W dane bitplanu 4 (rejestr Denise; ladowany przez DMA)
BPL5DAT      equ $118    ; W dane bitplanu 5 (rejestr Denise; ladowany przez DMA)
BPL6DAT      equ $11a    ; W dane bitplanu 6 (rejestr Denise; ladowany przez DMA)
BPL7DAT      equ $11c    ; W (AGA) dane bitplanu 7 - NIE uzywac w OCS
BPL8DAT      equ $11e    ; W (AGA) dane bitplanu 8 - NIE uzywac w OCS

; ----------------------------------------------------------------------
; Sprite'y: wskazniki DMA ($120-$13e) i rejestry ($140-$17e)
; ----------------------------------------------------------------------
SPR0PTH      equ $120    ; W sprite 0: wskaznik DMA, starsze slowo
SPR0PTL      equ $122    ; W sprite 0: wskaznik DMA, mlodsze slowo
SPR0PT       equ SPR0PTH     ; alias: move.l adres,SPR0PT(a6)
SPR1PTH      equ $124    ; W sprite 1: wskaznik DMA, starsze slowo
SPR1PTL      equ $126    ; W sprite 1: wskaznik DMA, mlodsze slowo
SPR1PT       equ SPR1PTH     ; alias: move.l adres,SPR1PT(a6)
SPR2PTH      equ $128    ; W sprite 2: wskaznik DMA, starsze slowo
SPR2PTL      equ $12a    ; W sprite 2: wskaznik DMA, mlodsze slowo
SPR2PT       equ SPR2PTH     ; alias: move.l adres,SPR2PT(a6)
SPR3PTH      equ $12c    ; W sprite 3: wskaznik DMA, starsze slowo
SPR3PTL      equ $12e    ; W sprite 3: wskaznik DMA, mlodsze slowo
SPR3PT       equ SPR3PTH     ; alias: move.l adres,SPR3PT(a6)
SPR4PTH      equ $130    ; W sprite 4: wskaznik DMA, starsze slowo
SPR4PTL      equ $132    ; W sprite 4: wskaznik DMA, mlodsze slowo
SPR4PT       equ SPR4PTH     ; alias: move.l adres,SPR4PT(a6)
SPR5PTH      equ $134    ; W sprite 5: wskaznik DMA, starsze slowo
SPR5PTL      equ $136    ; W sprite 5: wskaznik DMA, mlodsze slowo
SPR5PT       equ SPR5PTH     ; alias: move.l adres,SPR5PT(a6)
SPR6PTH      equ $138    ; W sprite 6: wskaznik DMA, starsze slowo
SPR6PTL      equ $13a    ; W sprite 6: wskaznik DMA, mlodsze slowo
SPR6PT       equ SPR6PTH     ; alias: move.l adres,SPR6PT(a6)
SPR7PTH      equ $13c    ; W sprite 7: wskaznik DMA, starsze slowo
SPR7PTL      equ $13e    ; W sprite 7: wskaznik DMA, mlodsze slowo
SPR7PT       equ SPR7PTH     ; alias: move.l adres,SPR7PT(a6)

SPR0POS      equ $140    ; W sprite 0: pozycja V start (15-8), H start (7-0)
SPR0CTL      equ $142    ; W sprite 0: V stop, bit ATTACH (7), bity wysokie pozycji
SPR0DATA     equ $144    ; W sprite 0: dane bitplanu A (aktywacja sprite'a)
SPR0DATB     equ $146    ; W sprite 0: dane bitplanu B
SPR0         equ $140        ; baza bloku sprite'a 0 (offsety SPR_*)
SPR1POS      equ $148    ; W sprite 1: pozycja V start (15-8), H start (7-0)
SPR1CTL      equ $14a    ; W sprite 1: V stop, bit ATTACH (7), bity wysokie pozycji
SPR1DATA     equ $14c    ; W sprite 1: dane bitplanu A (aktywacja sprite'a)
SPR1DATB     equ $14e    ; W sprite 1: dane bitplanu B
SPR1         equ $148        ; baza bloku sprite'a 1 (offsety SPR_*)
SPR2POS      equ $150    ; W sprite 2: pozycja V start (15-8), H start (7-0)
SPR2CTL      equ $152    ; W sprite 2: V stop, bit ATTACH (7), bity wysokie pozycji
SPR2DATA     equ $154    ; W sprite 2: dane bitplanu A (aktywacja sprite'a)
SPR2DATB     equ $156    ; W sprite 2: dane bitplanu B
SPR2         equ $150        ; baza bloku sprite'a 2 (offsety SPR_*)
SPR3POS      equ $158    ; W sprite 3: pozycja V start (15-8), H start (7-0)
SPR3CTL      equ $15a    ; W sprite 3: V stop, bit ATTACH (7), bity wysokie pozycji
SPR3DATA     equ $15c    ; W sprite 3: dane bitplanu A (aktywacja sprite'a)
SPR3DATB     equ $15e    ; W sprite 3: dane bitplanu B
SPR3         equ $158        ; baza bloku sprite'a 3 (offsety SPR_*)
SPR4POS      equ $160    ; W sprite 4: pozycja V start (15-8), H start (7-0)
SPR4CTL      equ $162    ; W sprite 4: V stop, bit ATTACH (7), bity wysokie pozycji
SPR4DATA     equ $164    ; W sprite 4: dane bitplanu A (aktywacja sprite'a)
SPR4DATB     equ $166    ; W sprite 4: dane bitplanu B
SPR4         equ $160        ; baza bloku sprite'a 4 (offsety SPR_*)
SPR5POS      equ $168    ; W sprite 5: pozycja V start (15-8), H start (7-0)
SPR5CTL      equ $16a    ; W sprite 5: V stop, bit ATTACH (7), bity wysokie pozycji
SPR5DATA     equ $16c    ; W sprite 5: dane bitplanu A (aktywacja sprite'a)
SPR5DATB     equ $16e    ; W sprite 5: dane bitplanu B
SPR5         equ $168        ; baza bloku sprite'a 5 (offsety SPR_*)
SPR6POS      equ $170    ; W sprite 6: pozycja V start (15-8), H start (7-0)
SPR6CTL      equ $172    ; W sprite 6: V stop, bit ATTACH (7), bity wysokie pozycji
SPR6DATA     equ $174    ; W sprite 6: dane bitplanu A (aktywacja sprite'a)
SPR6DATB     equ $176    ; W sprite 6: dane bitplanu B
SPR6         equ $170        ; baza bloku sprite'a 6 (offsety SPR_*)
SPR7POS      equ $178    ; W sprite 7: pozycja V start (15-8), H start (7-0)
SPR7CTL      equ $17a    ; W sprite 7: V stop, bit ATTACH (7), bity wysokie pozycji
SPR7DATA     equ $17c    ; W sprite 7: dane bitplanu A (aktywacja sprite'a)
SPR7DATB     equ $17e    ; W sprite 7: dane bitplanu B
SPR7         equ $178        ; baza bloku sprite'a 7 (offsety SPR_*)
; Offsety wewnatrz bloku sprite'a rejestrow (baza = SPRn):
SPR_POS      equ $00          ; offset: pozycja
SPR_CTL      equ $02          ; offset: kontrola
SPR_DATA     equ $04          ; offset: dane A
SPR_DATB     equ $06          ; offset: dane B
SPR_SIZE     equ $08          ; odstep miedzy blokami rejestrow sprite'ow
; Format listy sprite'a w pamieci (Chip): POS, CTL, potem pary DATA,DATB,
; zakonczone para zer (dc.l 0).

; ----------------------------------------------------------------------
; Paleta ($180-$1be) - 32 kolory, format 0RGB (4 bity na skladowa)
; ----------------------------------------------------------------------
COLOR00      equ $180    ; W rejestr palety 0 (0RGB)
COLOR01      equ $182    ; W rejestr palety 1 (0RGB)
COLOR02      equ $184    ; W rejestr palety 2 (0RGB)
COLOR03      equ $186    ; W rejestr palety 3 (0RGB)
COLOR04      equ $188    ; W rejestr palety 4 (0RGB)
COLOR05      equ $18a    ; W rejestr palety 5 (0RGB)
COLOR06      equ $18c    ; W rejestr palety 6 (0RGB)
COLOR07      equ $18e    ; W rejestr palety 7 (0RGB)
COLOR08      equ $190    ; W rejestr palety 8 (0RGB)
COLOR09      equ $192    ; W rejestr palety 9 (0RGB)
COLOR10      equ $194    ; W rejestr palety 10 (0RGB)
COLOR11      equ $196    ; W rejestr palety 11 (0RGB)
COLOR12      equ $198    ; W rejestr palety 12 (0RGB)
COLOR13      equ $19a    ; W rejestr palety 13 (0RGB)
COLOR14      equ $19c    ; W rejestr palety 14 (0RGB)
COLOR15      equ $19e    ; W rejestr palety 15 (0RGB)
COLOR16      equ $1a0    ; W rejestr palety 16 (0RGB)
COLOR17      equ $1a2    ; W rejestr palety 17 (0RGB)
COLOR18      equ $1a4    ; W rejestr palety 18 (0RGB)
COLOR19      equ $1a6    ; W rejestr palety 19 (0RGB)
COLOR20      equ $1a8    ; W rejestr palety 20 (0RGB)
COLOR21      equ $1aa    ; W rejestr palety 21 (0RGB)
COLOR22      equ $1ac    ; W rejestr palety 22 (0RGB)
COLOR23      equ $1ae    ; W rejestr palety 23 (0RGB)
COLOR24      equ $1b0    ; W rejestr palety 24 (0RGB)
COLOR25      equ $1b2    ; W rejestr palety 25 (0RGB)
COLOR26      equ $1b4    ; W rejestr palety 26 (0RGB)
COLOR27      equ $1b6    ; W rejestr palety 27 (0RGB)
COLOR28      equ $1b8    ; W rejestr palety 28 (0RGB)
COLOR29      equ $1ba    ; W rejestr palety 29 (0RGB)
COLOR30      equ $1bc    ; W rejestr palety 30 (0RGB)
COLOR31      equ $1be    ; W rejestr palety 31 (0RGB)

; ----------------------------------------------------------------------
; ECS i AGA ($1c0-$1fe) - NIE uzywac w profilu OCS
; ----------------------------------------------------------------------
HTOTAL       equ $1c0    ; W (ECS) calkowita liczba cc w linii - programowalny sygnal
HSSTOP       equ $1c2    ; W (ECS) koniec HSYNC
HBSTRT       equ $1c4    ; W (ECS) poczatek hblank
HBSTOP       equ $1c6    ; W (ECS) koniec hblank
VTOTAL       equ $1c8    ; W (ECS) calkowita liczba linii
VSSTOP       equ $1ca    ; W (ECS) koniec VSYNC
VBSTRT       equ $1cc    ; W (ECS) poczatek vblank
VBSTOP       equ $1ce    ; W (ECS) koniec vblank
SPRHSTRT     equ $1d0    ; W (AGA) sprite high start
SPRHSTOP     equ $1d2    ; W (AGA) sprite high stop
BPLHSTRT     equ $1d4    ; W (AGA) bitplan high start
BPLHSTOP     equ $1d6    ; W (AGA) bitplan high stop
HHPOSW       equ $1d8    ; W (AGA) zapis pozycji pionowej wiazki
HHPOSR       equ $1da    ; R (AGA) odczyt pozycji pionowej wiazki
BEAMCON0     equ $1dc    ; W (ECS) kontrola wiazki: PAL (bit 5), LOLDIS, VARBEAMEN, itd.
HSSTRT       equ $1de    ; W (ECS) poczatek HSYNC
VSSTRT       equ $1e0    ; W (ECS) poczatek VSYNC
HCENTER      equ $1e2    ; W (ECS) pozycja impulsu VSYNC w polklatce
DIWHIGH      equ $1e4    ; W (ECS) wysokie bity DIWSTRT/DIWSTOP (V8-V10, H8)
BPLHMOD      equ $1e6    ; W (AGA) modulo bitplanow high
SPRHPTH      equ $1e8    ; W (AGA) wskaznik sprite high, starsze slowo
SPRHPTL      equ $1ea    ; W (AGA) wskaznik sprite high, mlodsze slowo
BPLHPTH      equ $1ec    ; W (AGA) wskaznik bitplanu high, starsze slowo
BPLHPTL      equ $1ee    ; W (AGA) wskaznik bitplanu high, mlodsze slowo
FMODE        equ $1fc    ; W (AGA) tryb pobierania danych (szerokosc FETCH 16/32/64 b)
NOOP         equ $1fe    ; W brak operacji; uzywany jako dummy w Copperze

; ----------------------------------------------------------------------
; DMACON / DMACONR - bity (zapis: bit 15 = SET/CLR)
; ----------------------------------------------------------------------
DMAB_SETCLR        equ 15  ; 1 = ustaw podane bity, 0 = skasuj (numer bitu)
DMAB_BLTDONE       equ 14  ; tylko odczyt DMACONR: blitter zajety (BBUSY; ustawiony = praca) (numer bitu)
DMAB_BLTNZERO      equ 13  ; tylko odczyt DMACONR: wynik blittera = 0 (BZERO) (numer bitu)
DMAB_BLITHOG       equ 10  ; blitter ma priorytet nad CPU (BLTPRI) (numer bitu)
DMAB_MASTER        equ 9   ; DMAEN: glowny wlacznik DMA (numer bitu)
DMAB_RASTER        equ 8   ; DMA bitplanow (BPLEN) (numer bitu)
DMAB_COPPER        equ 7   ; DMA Coppera (COPEN) (numer bitu)
DMAB_BLITTER       equ 6   ; DMA blittera (BLTEN) (numer bitu)
DMAB_SPRITE        equ 5   ; DMA sprite'ow (SPREN) (numer bitu)
DMAB_DISK          equ 4   ; DMA dysku (DSKEN) (numer bitu)
DMAB_AUD3          equ 3   ; DMA audio kanal 3 (numer bitu)
DMAB_AUD2          equ 2   ; DMA audio kanal 2 (numer bitu)
DMAB_AUD1          equ 1   ; DMA audio kanal 1 (numer bitu)
DMAB_AUD0          equ 0   ; DMA audio kanal 0 (numer bitu)
DMAF_SETCLR        equ 1<<DMAB_SETCLR ; 1 = ustaw podane bity, 0 = skasuj (maska)
DMAF_BLTDONE       equ 1<<DMAB_BLTDONE ; tylko odczyt DMACONR: blitter zajety (BBUSY; ustawiony = praca) (maska)
DMAF_BLTNZERO      equ 1<<DMAB_BLTNZERO ; tylko odczyt DMACONR: wynik blittera = 0 (BZERO) (maska)
DMAF_BLITHOG       equ 1<<DMAB_BLITHOG ; blitter ma priorytet nad CPU (BLTPRI) (maska)
DMAF_MASTER        equ 1<<DMAB_MASTER ; DMAEN: glowny wlacznik DMA (maska)
DMAF_RASTER        equ 1<<DMAB_RASTER ; DMA bitplanow (BPLEN) (maska)
DMAF_COPPER        equ 1<<DMAB_COPPER ; DMA Coppera (COPEN) (maska)
DMAF_BLITTER       equ 1<<DMAB_BLITTER ; DMA blittera (BLTEN) (maska)
DMAF_SPRITE        equ 1<<DMAB_SPRITE ; DMA sprite'ow (SPREN) (maska)
DMAF_DISK          equ 1<<DMAB_DISK ; DMA dysku (DSKEN) (maska)
DMAF_AUD3          equ 1<<DMAB_AUD3 ; DMA audio kanal 3 (maska)
DMAF_AUD2          equ 1<<DMAB_AUD2 ; DMA audio kanal 2 (maska)
DMAF_AUD1          equ 1<<DMAB_AUD1 ; DMA audio kanal 1 (maska)
DMAF_AUD0          equ 1<<DMAB_AUD0 ; DMA audio kanal 0 (maska)
DMAB_BBUSY     equ DMAB_BLTDONE ; alias nazwy sprzetowej: bit 14 DMACONR
DMAF_BBUSY     equ DMAF_BLTDONE
DMAF_AUDIO     equ $000f        ; maska 4 kanalow audio
DMAF_ALL       equ $01ff        ; wszystkie bity DMA (bez SETCLR/BBUSY/BZERO)

; ----------------------------------------------------------------------
; INTENA / INTENAR / INTREQ / INTREQR - bity (zapis: bit 15 = SET/CLR)
; ----------------------------------------------------------------------
INTB_SETCLR        equ 15  ; 1 = ustaw podane bity, 0 = skasuj (numer bitu)
INTB_INTEN         equ 14  ; master: wlacznik wszystkich przerwan (tylko INTENA) (numer bitu)
INTB_EXTER         equ 13  ; zewnetrzne / CIA-B (poziom 6) (numer bitu)
INTB_DSKSYNC       equ 12  ; zgodnosc slowa synchronizacji dysku (poziom 5) (numer bitu)
INTB_RBF           equ 11  ; bufor odbiorczy portu szeregowego pelny (poziom 5) (numer bitu)
INTB_AUD3          equ 10  ; audio kanal 3 (koniec bloku) (numer bitu)
INTB_AUD2          equ 9   ; audio kanal 2 (numer bitu)
INTB_AUD1          equ 8   ; audio kanal 1 (numer bitu)
INTB_AUD0          equ 7   ; audio kanal 0 (numer bitu)
INTB_BLIT          equ 6   ; blitter zakonczyl prace (poziom 3) (numer bitu)
INTB_VERTB         equ 5   ; poczatek vblank (poziom 3) (numer bitu)
INTB_COPER         equ 4   ; Copper (wpis do COPJMP/ INTREQ z Coppera, poziom 3) (numer bitu)
INTB_PORTS         equ 3   ; CIA-A i zlacza (poziom 2) (numer bitu)
INTB_SOFTINT       equ 2   ; przerwanie programowe (poziom 1) (numer bitu)
INTB_DSKBLK        equ 1   ; koniec bloku DMA dysku (poziom 1) (numer bitu)
INTB_TBE           equ 0   ; bufor nadawczy portu szeregowego pusty (poziom 1) (numer bitu)
INTF_SETCLR        equ 1<<INTB_SETCLR ; 1 = ustaw podane bity, 0 = skasuj (maska)
INTF_INTEN         equ 1<<INTB_INTEN ; master: wlacznik wszystkich przerwan (tylko INTENA) (maska)
INTF_EXTER         equ 1<<INTB_EXTER ; zewnetrzne / CIA-B (poziom 6) (maska)
INTF_DSKSYNC       equ 1<<INTB_DSKSYNC ; zgodnosc slowa synchronizacji dysku (poziom 5) (maska)
INTF_RBF           equ 1<<INTB_RBF ; bufor odbiorczy portu szeregowego pelny (poziom 5) (maska)
INTF_AUD3          equ 1<<INTB_AUD3 ; audio kanal 3 (koniec bloku) (maska)
INTF_AUD2          equ 1<<INTB_AUD2 ; audio kanal 2 (maska)
INTF_AUD1          equ 1<<INTB_AUD1 ; audio kanal 1 (maska)
INTF_AUD0          equ 1<<INTB_AUD0 ; audio kanal 0 (maska)
INTF_BLIT          equ 1<<INTB_BLIT ; blitter zakonczyl prace (poziom 3) (maska)
INTF_VERTB         equ 1<<INTB_VERTB ; poczatek vblank (poziom 3) (maska)
INTF_COPER         equ 1<<INTB_COPER ; Copper (wpis do COPJMP/ INTREQ z Coppera, poziom 3) (maska)
INTF_PORTS         equ 1<<INTB_PORTS ; CIA-A i zlacza (poziom 2) (maska)
INTF_SOFTINT       equ 1<<INTB_SOFTINT ; przerwanie programowe (poziom 1) (maska)
INTF_DSKBLK        equ 1<<INTB_DSKBLK ; koniec bloku DMA dysku (poziom 1) (maska)
INTF_TBE           equ 1<<INTB_TBE ; bufor nadawczy portu szeregowego pusty (poziom 1) (maska)

; ----------------------------------------------------------------------
; ADKCON / ADKCONR - bity (zapis: bit 15 = SET/CLR)
; ----------------------------------------------------------------------
ADKB_SETCLR        equ 15  ; 1 = ustaw podane bity, 0 = skasuj (numer bitu)
ADKB_PRECOMP1      equ 14  ; precompensacja zapisu MFM, bit 1 (numer bitu)
ADKB_PRECOMP0      equ 13  ; precompensacja zapisu MFM, bit 0 (numer bitu)
ADKB_MFMPREC       equ 12  ; 1 = precompensacja MFM (0 = GCR) (numer bitu)
ADKB_UARTBRK       equ 11  ; wymusza przerwe (break) na linii TxD (numer bitu)
ADKB_WORDSYNC      equ 10  ; dysk czeka na slowo DSKSYNC (numer bitu)
ADKB_MSBSYNC       equ 9   ; synchronizacja GCR (MSB) (numer bitu)
ADKB_FAST          equ 8   ; 1 = 2 us na bit (MFM), 0 = 4 us (GCR) (numer bitu)
ADKB_USE3PN        equ 7   ; audio kanal 3 moduluje: brak kanalu (wylacza 4-ty) (numer bitu)
ADKB_USE2P3        equ 6   ; kanal 2 moduluje okres kanalu 3 (numer bitu)
ADKB_USE1P2        equ 5   ; kanal 1 moduluje okres kanalu 2 (numer bitu)
ADKB_USE0P1        equ 4   ; kanal 0 moduluje okres kanalu 1 (numer bitu)
ADKB_USE3VN        equ 3   ; kanal 3 moduluje glosnosc (brak kanalu 4) (numer bitu)
ADKB_USE2V3        equ 2   ; kanal 2 moduluje glosnosc kanalu 3 (numer bitu)
ADKB_USE1V2        equ 1   ; kanal 1 moduluje glosnosc kanalu 2 (numer bitu)
ADKB_USE0V1        equ 0   ; kanal 0 moduluje glosnosc kanalu 1 (numer bitu)
ADKF_SETCLR        equ 1<<ADKB_SETCLR ; 1 = ustaw podane bity, 0 = skasuj (maska)
ADKF_PRECOMP1      equ 1<<ADKB_PRECOMP1 ; precompensacja zapisu MFM, bit 1 (maska)
ADKF_PRECOMP0      equ 1<<ADKB_PRECOMP0 ; precompensacja zapisu MFM, bit 0 (maska)
ADKF_MFMPREC       equ 1<<ADKB_MFMPREC ; 1 = precompensacja MFM (0 = GCR) (maska)
ADKF_UARTBRK       equ 1<<ADKB_UARTBRK ; wymusza przerwe (break) na linii TxD (maska)
ADKF_WORDSYNC      equ 1<<ADKB_WORDSYNC ; dysk czeka na slowo DSKSYNC (maska)
ADKF_MSBSYNC       equ 1<<ADKB_MSBSYNC ; synchronizacja GCR (MSB) (maska)
ADKF_FAST          equ 1<<ADKB_FAST ; 1 = 2 us na bit (MFM), 0 = 4 us (GCR) (maska)
ADKF_USE3PN        equ 1<<ADKB_USE3PN ; audio kanal 3 moduluje: brak kanalu (wylacza 4-ty) (maska)
ADKF_USE2P3        equ 1<<ADKB_USE2P3 ; kanal 2 moduluje okres kanalu 3 (maska)
ADKF_USE1P2        equ 1<<ADKB_USE1P2 ; kanal 1 moduluje okres kanalu 2 (maska)
ADKF_USE0P1        equ 1<<ADKB_USE0P1 ; kanal 0 moduluje okres kanalu 1 (maska)
ADKF_USE3VN        equ 1<<ADKB_USE3VN ; kanal 3 moduluje glosnosc (brak kanalu 4) (maska)
ADKF_USE2V3        equ 1<<ADKB_USE2V3 ; kanal 2 moduluje glosnosc kanalu 3 (maska)
ADKF_USE1V2        equ 1<<ADKB_USE1V2 ; kanal 1 moduluje glosnosc kanalu 2 (maska)
ADKF_USE0V1        equ 1<<ADKB_USE0V1 ; kanal 0 moduluje glosnosc kanalu 1 (maska)
ADKF_PRECOMP_NONE equ 0         ; brak precompensacji
ADKF_PRECOMP_140  equ ADKF_PRECOMP0 ; 140 ns
ADKF_PRECOMP_280  equ ADKF_PRECOMP1 ; 280 ns
ADKF_PRECOMP_560  equ ADKF_PRECOMP0|ADKF_PRECOMP1 ; 560 ns

; ----------------------------------------------------------------------
; BPLCON0 - bity
; ----------------------------------------------------------------------
BPLCON0B_HIRES     equ 15  ; 1 = tryb hires (640 px) (numer bitu)
BPLCON0B_BPU2      equ 14  ; liczba planow, bit 2 (BPU2 = bit 14 w OCS) (numer bitu)
BPLCON0B_BPU1      equ 13  ; liczba planow, bit 1 (numer bitu)
BPLCON0B_BPU0      equ 12  ; liczba planow, bit 0 (numer bitu)
BPLCON0B_HAM       equ 11  ; tryb Hold-And-Modify (numer bitu)
BPLCON0B_DPF       equ 10  ; dual playfield (numer bitu)
BPLCON0B_COLOR     equ 9   ; 1 = kolor (0 = composite bez koloru) (numer bitu)
BPLCON0B_GAUD      equ 8   ; genlock audio (numer bitu)
BPLCON0B_LPEN      equ 3   ; wlacz light pen (numer bitu)
BPLCON0B_LACE      equ 2   ; tryb przeplotu (numer bitu)
BPLCON0B_ERSY      equ 1   ; zewnetrzna synchronizacja (numer bitu)
BPLCON0F_HIRES     equ 1<<BPLCON0B_HIRES ; 1 = tryb hires (640 px) (maska)
BPLCON0F_BPU2      equ 1<<BPLCON0B_BPU2 ; liczba planow, bit 2 (BPU2 = bit 14 w OCS) (maska)
BPLCON0F_BPU1      equ 1<<BPLCON0B_BPU1 ; liczba planow, bit 1 (maska)
BPLCON0F_BPU0      equ 1<<BPLCON0B_BPU0 ; liczba planow, bit 0 (maska)
BPLCON0F_HAM       equ 1<<BPLCON0B_HAM ; tryb Hold-And-Modify (maska)
BPLCON0F_DPF       equ 1<<BPLCON0B_DPF ; dual playfield (maska)
BPLCON0F_COLOR     equ 1<<BPLCON0B_COLOR ; 1 = kolor (0 = composite bez koloru) (maska)
BPLCON0F_GAUD      equ 1<<BPLCON0B_GAUD ; genlock audio (maska)
BPLCON0F_LPEN      equ 1<<BPLCON0B_LPEN ; wlacz light pen (maska)
BPLCON0F_LACE      equ 1<<BPLCON0B_LACE ; tryb przeplotu (maska)
BPLCON0F_ERSY      equ 1<<BPLCON0B_ERSY ; zewnetrzna synchronizacja (maska)
BPLCON0B_BPU3  equ 4            ; (AGA) bit 3 liczby planow - NIE uzywac w OCS
BPLCON0F_BPU3  equ 1<<BPLCON0B_BPU3
BPLCON0_BPU_SHIFT equ 12        ; przesuniecie liczby planow (OCS: 0-6)
; Przyklad 4 plany lores kolor: dc.w (4<<BPLCON0_BPU_SHIFT)|BPLCON0F_COLOR
BPLCON2B_PF2PRI equ 6           ; BPLCON2: playfield 2 przed playfieldem 1
BPLCON2F_PF2PRI equ 1<<BPLCON2B_PF2PRI

; ----------------------------------------------------------------------
; BLTCON0 / BLTCON1 - bity blittera
; ----------------------------------------------------------------------
BC0B_DEST      equ 8            ; BLTCON0: uzywaj kanalu D (zapis)
BC0B_SRCC      equ 9            ; BLTCON0: uzywaj kanalu C
BC0B_SRCB      equ 10           ; BLTCON0: uzywaj kanalu B
BC0B_SRCA      equ 11           ; BLTCON0: uzywaj kanalu A
BC0F_DEST      equ 1<<BC0B_DEST
BC0F_SRCC      equ 1<<BC0B_SRCC
BC0F_SRCB      equ 1<<BC0B_SRCB
BC0F_SRCA      equ 1<<BC0B_SRCA
USEA           equ BC0F_SRCA    ; alias maski: kanal A wlaczony
USEB           equ BC0F_SRCB    ; alias maski: kanal B wlaczony
USEC           equ BC0F_SRCC    ; alias maski: kanal C wlaczony
USED           equ BC0F_DEST    ; alias maski: kanal D wlaczony
ASHIFTSHIFT    equ 12           ; BLTCON0: przesuniecie ASH w bitach 15-12
BSHIFTSHIFT    equ 12           ; BLTCON1: przesuniecie BSH w bitach 15-12
; Poprawne uzycie: move.w #(3<<ASHIFTSHIFT)|USEA|USED|MINTERM_COPY_A,BLTCON0(a6)
BC1B_LINE      equ 0            ; BLTCON1: tryb rysowania linii
BC1B_DESC      equ 1            ; BLTCON1: tryb malejacy (od konca)
BC1B_FCI       equ 2            ; BLTCON1: wypelnianie - carry in
BC1B_IFE       equ 3            ; BLTCON1: wypelnianie inclusive
BC1B_EFE       equ 4            ; BLTCON1: wypelnianie exclusive
BC1B_SING      equ 1            ; BLTCON1 w trybie linii: jeden punkt na wiersz
BC1B_SUL       equ 3            ; BLTCON1 linia: ruch SUL (oktant)
BC1B_SUD       equ 4            ; BLTCON1 linia: ruch SUD (oktant)
BC1B_AUL       equ 2            ; BLTCON1 linia: ruch AUL (oktant)
BC1B_OVF       equ 5            ; BLTCON1 linia: znacznik przepelnienia
BC1B_SIGN      equ 6            ; BLTCON1 linia: znak parametru
BC1F_LINE      equ 1<<BC1B_LINE
BC1F_DESC      equ 1<<BC1B_DESC
BC1F_FCI       equ 1<<BC1B_FCI
BC1F_IFE       equ 1<<BC1B_IFE
BC1F_EFE       equ 1<<BC1B_EFE
BC1F_SING      equ 1<<BC1B_SING
BC1F_SUL       equ 1<<BC1B_SUL
BC1F_SUD       equ 1<<BC1B_SUD
BC1F_AUL       equ 1<<BC1B_AUL
BC1F_OVF       equ 1<<BC1B_OVF
BC1F_SIGN      equ 1<<BC1B_SIGN
; Mintermy (BLTCON0 bity 7-0). Kanaly: A=$f0, B=$cc, C=$aa. D = f(A,B,C).
MINTERM_CLEAR  equ $00          ; D = 0 (czyszczenie)
MINTERM_SET    equ $ff          ; D = 1 (wypelnienie jedynkami)
MINTERM_COPY_A equ $f0          ; D = A (zwykle kopiowanie)
MINTERM_COPY_B equ $cc          ; D = B
MINTERM_COPY_C equ $aa          ; D = C
MINTERM_NOT_A  equ $0f          ; D = ~A (negacja)
MINTERM_A_AND_B equ $c0         ; D = A and B
MINTERM_A_OR_B  equ $fc         ; D = A or B
MINTERM_A_XOR_C equ $5a         ; D = A xor C (np. kursor XOR)
MINTERM_COOKIE equ $ca          ; D = (A and B) or (~A and C): B tam gdzie A=1, inaczej C (cookie-cut)
MINTERM_COOKIE_B equ $ca        ; synonim: cookie-cut z maska A, zrodlo B, tlo C
; BLTSIZE: wysokosc w bitach 15-6, szerokosc (slowa) 5-0; 0 = maksimum.
BLTSIZE_HSHIFT equ 6            ; przesuniecie wysokosci w BLTSIZE

; ----------------------------------------------------------------------
; DSKLEN - bity
; ----------------------------------------------------------------------
DK_DMAEN       equ $8000        ; bit 15: wlacz DMA (zapisac dwa razy z rzedu)
DK_WRITE       equ $4000        ; bit 14: kierunek zapis (0 = odczyt z dysku)
DK_LENMASK     equ $3fff        ; maska dlugosci w slowach
DSK_SYNC_MFM   equ $4489        ; standardowe slowo synchronizacji AmigaDOS

; ----------------------------------------------------------------------
; CIA - bazy i offsety rejestrow
; ----------------------------------------------------------------------
CIAA          equ $bfe001      ; CIA-A (nieparzysty bajt): klawiatura, joystick/mysz, LED, overlay
CIAB          equ $bfd000      ; CIA-B (parzysty bajt): dysk, port rownolegly/szeregowy
; Offsety wzgledem CIAA/CIAB (rejestry co $100); dostep move.b ...(aN):
CIAPRA       equ $000    ; port A: dane/status
CIAPRB       equ $100    ; port B: dane/status
CIADDRA      equ $200    ; kierunek portu A (1 = wyjscie)
CIADDRB      equ $300    ; kierunek portu B (1 = wyjscie)
CIATALO      equ $400    ; timer A, mlodszy bajt
CIATAHI      equ $500    ; timer A, starszy bajt
CIATBLO      equ $600    ; timer B, mlodszy bajt
CIATBHI      equ $700    ; timer B, starszy bajt
CIATODLOW    equ $800    ; licznik TOD, mlodszy bajt (CIA-A: VSYNC, CIA-B: HSYNC)
CIATODMID    equ $900    ; licznik TOD, srodkowy bajt
CIATODHI     equ $a00    ; licznik TOD, starszy bajt
CIASDR       equ $c00    ; rejestr przesuwny (CIA-A: klawiatura)
CIAICR       equ $d00    ; kontrola/status przerwan CIA (odczyt kasuje status)
CIACRA       equ $e00    ; rejestr kontrolny A (timer A)
CIACRB       equ $f00    ; rejestr kontrolny B (timer B)

; ----------------------------------------------------------------------
; CIA-A port A (CIAA+CIAPRA): numery bitow i maski
; ----------------------------------------------------------------------
CIAB_GAMEPORT1     equ 7   ; FIR1: przycisk 1 portu 1 (aktywny = 0) (numer bitu)
CIAB_GAMEPORT0     equ 6   ; FIR0: przycisk 1 portu 0 (aktywny = 0) (numer bitu)
CIAB_DSKRDY        equ 5   ; RDY: dysk gotowy (aktywny = 0) (numer bitu)
CIAB_DSKTRACK0     equ 4   ; TK0: glowica na sciezce 0 (aktywny = 0) (numer bitu)
CIAB_DSKPROT       equ 3   ; WPRO: dyskietka chroniona przed zapisem (aktywny = 0) (numer bitu)
CIAB_DSKCHANGE     equ 2   ; CHNG: zmiana dyskietki (aktywny = 0) (numer bitu)
CIAB_LED           equ 1   ; LED: 0 = dioda zasilania swieci i filtr audio wlaczony, 1 = wylaczone (numer bitu)
CIAB_OVERLAY       equ 0   ; OVL: 1 = ROM na adresie 0 (overlay); 0 = Chip RAM na $0 (numer bitu)
CIAF_GAMEPORT1     equ 1<<CIAB_GAMEPORT1 ; FIR1: przycisk 1 portu 1 (aktywny = 0) (maska)
CIAF_GAMEPORT0     equ 1<<CIAB_GAMEPORT0 ; FIR0: przycisk 1 portu 0 (aktywny = 0) (maska)
CIAF_DSKRDY        equ 1<<CIAB_DSKRDY ; RDY: dysk gotowy (aktywny = 0) (maska)
CIAF_DSKTRACK0     equ 1<<CIAB_DSKTRACK0 ; TK0: glowica na sciezce 0 (aktywny = 0) (maska)
CIAF_DSKPROT       equ 1<<CIAB_DSKPROT ; WPRO: dyskietka chroniona przed zapisem (aktywny = 0) (maska)
CIAF_DSKCHANGE     equ 1<<CIAB_DSKCHANGE ; CHNG: zmiana dyskietki (aktywny = 0) (maska)
CIAF_LED           equ 1<<CIAB_LED ; LED: 0 = dioda zasilania swieci i filtr audio wlaczony, 1 = wylaczone (maska)
CIAF_OVERLAY       equ 1<<CIAB_OVERLAY ; OVL: 1 = ROM na adresie 0 (overlay); 0 = Chip RAM na $0 (maska)

; ----------------------------------------------------------------------
; CIA-B port B (CIAB+CIAPRB): sterowanie napedem dyskowym
; ----------------------------------------------------------------------
CIAB_DSKMOTOR      equ 7   ; MTR: silnik (aktywny = 0) (numer bitu)
CIAB_DSKSEL3       equ 6   ; SEL3: wybor napedu 3 (aktywny = 0) (numer bitu)
CIAB_DSKSEL2       equ 5   ; SEL2: wybor napedu 2 (aktywny = 0) (numer bitu)
CIAB_DSKSEL1       equ 4   ; SEL1: wybor napedu 1 (aktywny = 0) (numer bitu)
CIAB_DSKSEL0       equ 3   ; SEL0: wybor napedu 0 (DF0) (aktywny = 0) (numer bitu)
CIAB_DSKSIDE       equ 2   ; SIDE: strona dyskietki (0 = gorna, 1 = dolna) (numer bitu)
CIAB_DSKDIREC      equ 1   ; DIR: kierunek glowicy (0 = do srodka, 1 = na zewnatrz) (numer bitu)
CIAB_DSKSTEP       equ 0   ; STEP: impuls kroku glowicy (aktywny = 0) (numer bitu)
CIAF_DSKMOTOR      equ 1<<CIAB_DSKMOTOR ; MTR: silnik (aktywny = 0) (maska)
CIAF_DSKSEL3       equ 1<<CIAB_DSKSEL3 ; SEL3: wybor napedu 3 (aktywny = 0) (maska)
CIAF_DSKSEL2       equ 1<<CIAB_DSKSEL2 ; SEL2: wybor napedu 2 (aktywny = 0) (maska)
CIAF_DSKSEL1       equ 1<<CIAB_DSKSEL1 ; SEL1: wybor napedu 1 (aktywny = 0) (maska)
CIAF_DSKSEL0       equ 1<<CIAB_DSKSEL0 ; SEL0: wybor napedu 0 (DF0) (aktywny = 0) (maska)
CIAF_DSKSIDE       equ 1<<CIAB_DSKSIDE ; SIDE: strona dyskietki (0 = gorna, 1 = dolna) (maska)
CIAF_DSKDIREC      equ 1<<CIAB_DSKDIREC ; DIR: kierunek glowicy (0 = do srodka, 1 = na zewnatrz) (maska)
CIAF_DSKSTEP       equ 1<<CIAB_DSKSTEP ; STEP: impuls kroku glowicy (aktywny = 0) (maska)

; ----------------------------------------------------------------------
; CIA-B port A (CIAB+CIAPRA): port rownolegly i szeregowy
; ----------------------------------------------------------------------
CIAB_COMDTR        equ 7   ; DTR: wyjscie szeregowe (Data Terminal Ready) (numer bitu)
CIAB_COMRTS        equ 6   ; RTS: wyjscie szeregowe (Request To Send) (numer bitu)
CIAB_COMCD         equ 5   ; CD: wejscie nosnej szeregowego (numer bitu)
CIAB_COMCTS        equ 4   ; CTS: wejscie szeregowego (Clear To Send) (numer bitu)
CIAB_COMDSR        equ 3   ; DSR: wejscie szeregowego (Data Set Ready) (numer bitu)
CIAB_PRTRSEL       equ 2   ; SEL: port rownolegly - wybor (numer bitu)
CIAB_PRTRPOUT      equ 1   ; POUT: port rownolegly - brak papieru (numer bitu)
CIAB_PRTRBUSY      equ 0   ; BUSY: port rownolegly - zajety (numer bitu)
CIAF_COMDTR        equ 1<<CIAB_COMDTR ; DTR: wyjscie szeregowe (Data Terminal Ready) (maska)
CIAF_COMRTS        equ 1<<CIAB_COMRTS ; RTS: wyjscie szeregowe (Request To Send) (maska)
CIAF_COMCD         equ 1<<CIAB_COMCD ; CD: wejscie nosnej szeregowego (maska)
CIAF_COMCTS        equ 1<<CIAB_COMCTS ; CTS: wejscie szeregowego (Clear To Send) (maska)
CIAF_COMDSR        equ 1<<CIAB_COMDSR ; DSR: wejscie szeregowego (Data Set Ready) (maska)
CIAF_PRTRSEL       equ 1<<CIAB_PRTRSEL ; SEL: port rownolegly - wybor (maska)
CIAF_PRTRPOUT      equ 1<<CIAB_PRTRPOUT ; POUT: port rownolegly - brak papieru (maska)
CIAF_PRTRBUSY      equ 1<<CIAB_PRTRBUSY ; BUSY: port rownolegly - zajety (maska)

; ----------------------------------------------------------------------
; CIA ICR (CIAICR): bity przerwan
; ----------------------------------------------------------------------
CIAICRB_TA         equ 0   ; timer A zakonczyl odliczanie (numer bitu)
CIAICRB_TB         equ 1   ; timer B zakonczyl odliczanie (numer bitu)
CIAICRB_ALRM       equ 2   ; TOD osiagnal wartosc alarmu (numer bitu)
CIAICRB_SP         equ 3   ; rejestr przesuwny SDR pelny/pusty (numer bitu)
CIAICRB_FLG        equ 4   ; linia FLAG (CIA-A: klawiatura/FLAG, CIA-B: dysk index) (numer bitu)
CIAICRF_TA         equ 1<<CIAICRB_TA ; timer A zakonczyl odliczanie (maska)
CIAICRF_TB         equ 1<<CIAICRB_TB ; timer B zakonczyl odliczanie (maska)
CIAICRF_ALRM       equ 1<<CIAICRB_ALRM ; TOD osiagnal wartosc alarmu (maska)
CIAICRF_SP         equ 1<<CIAICRB_SP ; rejestr przesuwny SDR pelny/pusty (maska)
CIAICRF_FLG        equ 1<<CIAICRB_FLG ; linia FLAG (CIA-A: klawiatura/FLAG, CIA-B: dysk index) (maska)
CIAICRB_IR     equ 7            ; odczyt ICR: wystapilo przerwanie z CIA
CIAICRB_SETCLR equ 7            ; zapis ICR: 1 = ustaw maske, 0 = skasuj
CIAICRF_IR     equ 1<<CIAICRB_IR
CIAICRF_SETCLR equ 1<<CIAICRB_SETCLR

; ----------------------------------------------------------------------
; CIA CRA (CIACRA): rejestr kontrolny timera A
; ----------------------------------------------------------------------
CIACRAB_START      equ 0   ; 1 = start timera A (numer bitu)
CIACRAB_PBON       equ 1   ; 1 = timer A wyjscie na PB6 (numer bitu)
CIACRAB_OUTMODE    equ 2   ; wyjscie: 0 = impuls, 1 = przelaczanie (toggle) (numer bitu)
CIACRAB_RUNMODE    equ 3   ; 0 = ciagly, 1 = jednorazowy (one-shot) (numer bitu)
CIACRAB_LOAD       equ 4   ; strobe: zaladuj licznik wartoscia zatrzasku (numer bitu)
CIACRAB_INMODE     equ 5   ; zrodlo: 0 = zegar (E), 1 = impulsy CNT (numer bitu)
CIACRAB_SPMODE     equ 6   ; SDR: 0 = wejscie, 1 = wyjscie (numer bitu)
CIACRAB_TODIN      equ 7   ; czestotliwosc TOD: 0 = 60 Hz, 1 = 50 Hz (numer bitu)
CIACRAF_START      equ 1<<CIACRAB_START ; 1 = start timera A (maska)
CIACRAF_PBON       equ 1<<CIACRAB_PBON ; 1 = timer A wyjscie na PB6 (maska)
CIACRAF_OUTMODE    equ 1<<CIACRAB_OUTMODE ; wyjscie: 0 = impuls, 1 = przelaczanie (toggle) (maska)
CIACRAF_RUNMODE    equ 1<<CIACRAB_RUNMODE ; 0 = ciagly, 1 = jednorazowy (one-shot) (maska)
CIACRAF_LOAD       equ 1<<CIACRAB_LOAD ; strobe: zaladuj licznik wartoscia zatrzasku (maska)
CIACRAF_INMODE     equ 1<<CIACRAB_INMODE ; zrodlo: 0 = zegar (E), 1 = impulsy CNT (maska)
CIACRAF_SPMODE     equ 1<<CIACRAB_SPMODE ; SDR: 0 = wejscie, 1 = wyjscie (maska)
CIACRAF_TODIN      equ 1<<CIACRAB_TODIN ; czestotliwosc TOD: 0 = 60 Hz, 1 = 50 Hz (maska)

; ----------------------------------------------------------------------
; CIA CRB (CIACRB): rejestr kontrolny timera B
; ----------------------------------------------------------------------
CIACRBB_START      equ 0   ; 1 = start timera B (numer bitu)
CIACRBB_PBON       equ 1   ; 1 = timer B wyjscie na PB7 (numer bitu)
CIACRBB_OUTMODE    equ 2   ; wyjscie: 0 = impuls, 1 = przelaczanie (numer bitu)
CIACRBB_RUNMODE    equ 3   ; 0 = ciagly, 1 = jednorazowy (numer bitu)
CIACRBB_LOAD       equ 4   ; strobe: zaladuj licznik (numer bitu)
CIACRBB_INMODE0    equ 5   ; zrodlo timera B, bit 0 (numer bitu)
CIACRBB_INMODE1    equ 6   ; zrodlo timera B, bit 1 (00=E, 01=CNT, 10=TA, 11=TA gdy CNT) (numer bitu)
CIACRBB_ALARM      equ 7   ; zapis TOD: 0 = ustaw czas, 1 = ustaw alarm (numer bitu)
CIACRBF_START      equ 1<<CIACRBB_START ; 1 = start timera B (maska)
CIACRBF_PBON       equ 1<<CIACRBB_PBON ; 1 = timer B wyjscie na PB7 (maska)
CIACRBF_OUTMODE    equ 1<<CIACRBB_OUTMODE ; wyjscie: 0 = impuls, 1 = przelaczanie (maska)
CIACRBF_RUNMODE    equ 1<<CIACRBB_RUNMODE ; 0 = ciagly, 1 = jednorazowy (maska)
CIACRBF_LOAD       equ 1<<CIACRBB_LOAD ; strobe: zaladuj licznik (maska)
CIACRBF_INMODE0    equ 1<<CIACRBB_INMODE0 ; zrodlo timera B, bit 0 (maska)
CIACRBF_INMODE1    equ 1<<CIACRBB_INMODE1 ; zrodlo timera B, bit 1 (00=E, 01=CNT, 10=TA, 11=TA gdy CNT) (maska)
CIACRBF_ALARM      equ 1<<CIACRBB_ALARM ; zapis TOD: 0 = ustaw czas, 1 = ustaw alarm (maska)

; ----------------------------------------------------------------------
; Wektory wyjatkow 68000 (adresy; 68000 bez VBR, tablica zawsze od $0)
; ----------------------------------------------------------------------
VEC_RESETSP    equ $00           ; poczatkowy SSP (tylko przy resecie)
VEC_RESETPC    equ $04           ; poczatkowy PC (tylko przy resecie)
VEC_BUSERR     equ $08           ; Bus Error
VEC_ADDRERR    equ $0c           ; Address Error (slowo/long pod nieparzystym adresem)
VEC_ILLEGAL    equ $10           ; Illegal Instruction
VEC_ZERODIV    equ $14           ; dzielenie przez zero
VEC_CHK        equ $18           ; CHK
VEC_TRAPV      equ $1c           ; TRAPV
VEC_PRIVILEGE  equ $20           ; naruszenie uprzywilejowania
VEC_TRACE      equ $24           ; Trace
VEC_LINEA      equ $28           ; Line-A ($axxx)
VEC_LINEF      equ $2c           ; Line-F ($fxxx)
VEC_SPURIOUS   equ $60           ; przerwanie falszywe
VEC_LEVEL1     equ $64           ; autowektor poziom 1: TBE, DSKBLK, SOFTINT
VEC_LEVEL2     equ $68           ; autowektor poziom 2: PORTS (CIA-A)
VEC_LEVEL3     equ $6c           ; autowektor poziom 3: COPER, VERTB, BLIT
VEC_LEVEL4     equ $70           ; autowektor poziom 4: audio
VEC_LEVEL5     equ $74           ; autowektor poziom 5: RBF, DSKSYNC
VEC_LEVEL6     equ $78           ; autowektor poziom 6: EXTER (CIA-B)
VEC_LEVEL7     equ $7c           ; autowektor poziom 7: NMI
VEC_TRAP0      equ $80           ; wektor TRAP #0
VEC_TRAP1      equ $84           ; wektor TRAP #1
VEC_TRAP2      equ $88           ; wektor TRAP #2
VEC_TRAP3      equ $8c           ; wektor TRAP #3
VEC_TRAP4      equ $90           ; wektor TRAP #4
VEC_TRAP5      equ $94           ; wektor TRAP #5
VEC_TRAP6      equ $98           ; wektor TRAP #6
VEC_TRAP7      equ $9c           ; wektor TRAP #7
VEC_TRAP8      equ $a0           ; wektor TRAP #8
VEC_TRAP9      equ $a4           ; wektor TRAP #9
VEC_TRAP10     equ $a8           ; wektor TRAP #10
VEC_TRAP11     equ $ac           ; wektor TRAP #11
VEC_TRAP12     equ $b0           ; wektor TRAP #12
VEC_TRAP13     equ $b4           ; wektor TRAP #13
VEC_TRAP14     equ $b8           ; wektor TRAP #14
VEC_TRAP15     equ $bc           ; wektor TRAP #15

; ----------------------------------------------------------------------
; Stale ekranu i zegarow (PAL / NTSC)
; ----------------------------------------------------------------------
PAL_LINES_SHORT   equ 312        ; linii w krotkiej ramce PAL
PAL_LINES_LONG    equ 313        ; linii w dlugiej ramce PAL (przeplot LOF)
NTSC_LINES_SHORT  equ 262        ; linii w krotkiej ramce NTSC
NTSC_LINES_LONG   equ 263        ; linii w dlugiej ramce NTSC
PAL_COLORCLOCK    equ 3546895    ; Hz: zegar kolorow PAL (Paula: okres = zegar / czestotliwosc)
NTSC_COLORCLOCK   equ 3579545    ; Hz: zegar kolorow NTSC
PAL_CPUCLOCK      equ 7093790    ; Hz: zegar CPU 68000 PAL (2 x zegar kolorow)
NTSC_CPUCLOCK     equ 7159090    ; Hz: zegar CPU 68000 NTSC
CCLOCKS_PER_LINE  equ 227        ; cykle kolorow na linie (227,5; 455 px lores)
; Standardowe okno 320x256 PAL, lores:
STD_DIWSTRT      equ $2c81      ; poczatek okna: V=$2c, H=$81
STD_DIWSTOP      equ $2cc1      ; koniec okna: V=$2c (+256 = $12c), H=$c1 (+$100)
STD_DDFSTRT      equ $0038      ; poczatek pobierania danych, lores 320 px
STD_DDFSTOP      equ $00d0      ; koniec pobierania danych, lores 320 px

; ----------------------------------------------------------------------
; Zbiorcze maski i wartosci (zapis bez SETCLR = skasuj wszystkie)
; ----------------------------------------------------------------------
INTF_ALL         equ $7fff      ; INTENA/INTREQ: wszystkie zrodla (zapis bez bitu 15 = skasuj)
ADKF_USEALL      equ $00ff      ; ADKCON: wszystkie bity modulacji audio USE*
CIAICRF_ALL      equ $7f        ; CIA ICR: wszystkie maski (zapis bez bitu 7 = wylacz)
CIA_ALL_OUT      equ $ff        ; CIA DDRx: wszystkie linie jako wyjscia
SR_SUPER_NOINT   equ $2700      ; sr: tryb nadzorcy, przerwania maskowane (poziom 7)
SR_SUPER         equ $2000      ; sr: tryb nadzorcy, przerwania wlaczone
COL_RED          equ $0f00      ; kolory 0RGB uzywane przez bootblock/crash/testy
COL_GREEN        equ $00f0
COL_BLUE         equ $000f
COL_YELLOW       equ $0ff0
COL_MAGENTA      equ $0f0f
COL_CYAN         equ $00ff
COL_WHITE        equ $0fff
COL_BLACK        equ $0000

        endc
