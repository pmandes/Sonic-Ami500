# Fragment 70_water: pola wody Labiryntu (E5; kontrakt renderera: docs/pelna-gra.md "2.7 E5").

# Podzial palety wody (renderer). Rdzen nie ma VDP ani IRQ linii, wiec publikuje wynik modelu IRQ linii oryginalu
# (00:0073-00:0249): rs_water_line = wiersz wyswietlania (0..191), od ktorego obowiazuje paleta POD WODA;
# $FF = brak podzialu (bez wody albo woda pod ekranem); 0 = cala scena pod woda (D2DB = $FF w oryginale).
N("rs_water_line", "u8", group="render",
  uwaga="wiersz ekranu (0-191), od ktorego obowiazuje paleta pod woda; $FF = bez podzialu, 0 = cala scena pod woda")
# Paleta pod woda (32 B SMS --BBGGRR, 0-15 tlo, 16-31 sprite'y: $024B albo $026B przy iy_07 b4 - LAB3): kopia dla renderera, odswiezana w kazdym
# ticku, gdy iy_06 b7 (poziom z woda). Obowiazuje od wiersza rs_water_line w dol (0 = od gory).
N("rs_water_pal", "u16", group="render", uwaga="adres SMS palety pod woda skopiowanej do rs_water_cram ($024B / $026B); 0 = jeszcze nie skopiowana")
N("rs_water_cram", "raw", 32, group="render", uwaga="paleta pod woda (32 B SMS --BBGGRR) dla wierszy >= rs_water_line; wazna gdy rs_water_line != $FF")

# Model hosta: numer wpisu tablicy sprite'ow SMS + 1 (0..63) dla drawables rs_front. Oryginal pisze sprite'y nad Sonikiem pod
# konkretny wpis (linia wody 0-7, duze bable od g_frontmost_sprite_table_offs/3, cyfra tonienia 20), wiec lista rs_front ma
# rownolegla tablice numerow: 0 = kolejny wpis po poprzednim, n = wpis n-1. Rdzen tylko wpisuje; czyta je sprite_model.py.
N("dl_front_ent", "u8", group="core", uwaga="wpis tablicy sprite'ow + 1 dla najblizszego draw_*_front (0 = kolejny wpis); kasowany po uzyciu")
N("dbg_front_ent", "raw", 16, group="core", uwaga="rownolegle do rs_front: wpis + 1 tablicy sprite'ow SMS, 0 = kolejny po poprzednim")
