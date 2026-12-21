# Fragment 60_obj: pola TYLKO NATYWNE szkieletu obiektow (WP-R6, docs/plan-rdzen.md 4.2, 7).
# Pola SMS obiektow (rekord object_list, g_object_ptrs, tmp_*) sa w 00_base.py; listy drawables (rs_main, rs_sonic,
# rs_n_main, rs_n_sonic) w 01_native.py. Tu tylko liczniki diagnostyczne dyspozytora.

# Przepelnienie list drawables (R-7): rs_main ma 40 wpisow, rs_sonic 4. Wpis ponad limit jest odrzucany, a licznik rosnie.
# Bramki wymagaja 0 (w GHZ1 oryginal ma najwyzej ok. 31 wpisow obiektow); harness wypisuje wartosc na koncu przebiegu.
N("obj_dl_over", "u8", group="dbg",
  uwaga="licznik wpisow drawables odrzuconych z powodu przepelnienia rs_main (40) / rs_sonic (4); bramki wymagaja 0")

# Tryb rysowania "nad Sonikiem": wrappery draw_*_front ustawiaja 1 na czas jednego wywolania draw_sprite_string / draw_sprite.
N("dl_front", "u8", group="core",
  uwaga="1 w trakcie draw_sprite_string_front / draw_sprite_front: dl_put pisze do rs_front zamiast rs_main")

# --- E1 (bossowie, kapsula, zwierzeta; docs/pelna-gra.md sekcja 2) ---------------------------------------------------
# Pozne IRQ ladowania grafiki bossa: oryginal laduje grafike w funkcji obiektu z wlaczonymi przerwaniami i jedno przerwanie
# wpada dopiero PO powrocie z niej (po wszystkich obiektach, przed Sonikiem). art_load_common (boss.s) ustawia 1, obj_run_all
# (dispatch.s) wykonuje jedno irq_extra i zeruje. Poza tym zawsze 0.
N("obj_late_irq", "u8", group="core",
  uwaga="1 = po obiektach wykonac jeszcze jedno irq_extra (load_art bossa z przerwaniami); zeruje obj_run_all")

# Miganie jednego koloru palety (palette_flash): kolor CRAM numer rs_flash_idx (0-15 tlo, 16-31 sprite'y) ma w tym ticku wartosc
# rs_flash_val (SMS --BBGGRR). $FF w rs_flash_idx = w tym ticku nie bylo zapisu migania. Kasowane na poczatku ticku (irq_run).
# rs_palette zawiera ten sam kolor, wiec pelna publikacja palety (rs_flags b1) tez jest poprawna; pola daja tani wariant dla renderera.
N("rs_flash_idx", "u8", group="render", uwaga="indeks koloru CRAM 0-31 zmieniony przez palette_flash w tym ticku, $FF = brak")
N("rs_flash_val", "u8", group="render", uwaga="wartosc SMS --BBGGRR koloru rs_flash_idx (oryginalna albo kolor blysku)")

# Atrybuty kafli lat ekranu (bajty nieparzyste 8 B danych lat): wysoki bajt wpisu nazwy VDP (b0 = bit 8 numeru kafla, b3 = paleta
# sprite'ow, b4 = priorytet). Kapsula zwierzat: kafle $60-$67 z atrybutem $19 = kafle z obszaru sprite'ow (rs_art_set 3).
N("rs_patch_attr", "raw", 4, group="render", uwaga="atrybuty kafli lat (jak rs_patch_tiles: (0,0),(1,0),(0,1),(1,1)); b0 = kafel z obszaru sprite'ow")

# IRQ w srodku ticku (boss_midtick_irq): oryginal wysyla wtedy tablice sprite'ow, wiec g_prev_sprite_count = licznik z tej chwili.
# Pole pochodne liczy host (sprite_model.py): dbg_mid_n = liczba drawables rs_main w chwili IRQ + 1, 0 = brak IRQ w tym ticku
# (kasuje irq_run na poczatku ticku). Rdzen go nie czyta - tylko diagnostyka modelu.
N("dbg_mid_n", "u8", group="core", uwaga="rs_n_main + 1 w chwili boss_midtick_irq (model g_prev_sprite_count), 0 = brak IRQ w srodku ticku")
