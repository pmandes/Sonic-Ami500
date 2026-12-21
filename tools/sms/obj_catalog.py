"""Katalog map sprite'ow obiektow wszystkich stref: tabela strefa -> obiekty -> mapy w jednym miejscu (E0-A, punkt 2).

Po co: model poziomu (tools/sms/build_model.py) potrzebuje listy map sprite'ow (18 B: 3 wiersze x 6 kafli 8x16, $FE/$FF = brak) tylko
tych obiektow, ktore wystepuja w danym akcie - z listy obiektow poziomu, z obiektow tworzonych w locie (dzieci: eksplozje, pociski,
bomby, bable, zwierzeta, kapsula) i z bossow. Kazdy wpis katalogu to MapEntry (adres SMS mapy w banku 1 albo 2, zestaw kafli).

Zestawy kafli sprite'ow (docs/pelna-gra.md par. 1.2, rs_art_set): 0 strefa (grafika z naglowka poziomu), 1 tabliczka ($07; po jej
odsloneciu kafle $00-$7F to grafika tabliczki), 2 boss (grafika wczytywana przez load_art w kodzie bossa), 3 zapas (grafika
ART_0C_DA28 wczytywana po smierci bossa: zwierzeta i kapsula). Ta sama mapa moze miec wpisy w wielu zestawach (zwierzeta: 0 i 3).

JAK DOPISAC OBIEKT (kolejne etapy):
  1. TABLES: nazwa -> (adres SMS pierwszej mapy, liczba klatek) - wiersze generuje tools/sms/gen_obj_tables.py z lokalnej dezasemblacji
     (adres jest faktem, nazwy etykiet to tylko odnosniki); klatka k = adres + 18 * k.
  2. OBJECTS[typ] = Obj(nazwa, tables=[...], art_set=..., children=[...]); tablice zalezne od strefy: pick({indeks_flag: tablica, None: domyslna}),
     gdzie indeks to bajt +0 naglowka poziomu (0 GHZ, 1 BRI, 2 JUN, 3 LAB, 4 SBZ, 5/7 SKY, 6 etapy specjalne).
  3. Obiekt bez map 18 B (sprite'y wg "specyfikacji" kafel/offset, pojedyncze sprite'y, brak grafiki) dostaje Obj(..., none="powod"):
     kazdy typ z list obiektow poziomow musi miec wpis.
Frames wybrane z sekwencji animacji ROM-u (GHZ: crabmeat, buzz_bomber, motobug, explosion, tabliczka, monitory, platformy) pochodza z
decode_objects.build_map_catalog ("legacy": ich kolejnosc i nazwy musza zostac, bo GHZ1 ma dawac klatki jak w 0.1); reszta obiektow
dostaje WSZYSTKIE klatki swojej tablicy (nadzbior sekwencji - nie ma sensu parsowac kazdej animacji).
Obiekty bez map w tym etapie (specyfikacje sprite'ow, patrz none=): 0D, 13, 16, 1F, 20, 2A, 31, 36, 37, 3A, 3E, 40-43, 46, 4B, 4E, 50.
"""
from __future__ import annotations

from dataclasses import dataclass, field

from . import decode_objects as dob
from .decode_art import decode_hy_art, planar_to_idx
from .rom import Rom

SET_ZONE, SET_SIGN, SET_BOSS, SET_SPARE = 0, 1, 2, 3

# --- grafiki sprite'ow ladowane w locie (offset w pliku ROM = bank * $4000 + adres z load_art) ---
ARTS = {
    "boss_a": 0x24000 + 0xAEB1,      # ART_09_AEB1: boss GHZ3 ($12) i JUN3 ($2C); to tez grafika strefy poziomu $12
    "boss_b": 0x30000 + 0xE508,      # ART_0C_E508: boss BRI3 ($48) i LAB3 ($49)
    "boss_c": 0x30000 + 0xEF3F,      # ART_0C_EF3F: boss SBZ ($22) i SKY3 ($4A, $46)
    "spare": 0x30000 + 0xDA28,       # ART_0C_DA28: po smierci bossa (boss_generic_update_8hp): zwierzeta, kapsula
}

# tablice map: nazwa -> (adres SMS, liczba klatek); WYGENEROWANE przez tools/sms/gen_obj_tables.py (adresy bank 1 i 2, nazwy = odnosniki)
TABLES: dict[str, tuple[int, int]] = {
    "SPRITEMAP_monitor_noise": (0x5BBF, 1),
    "SPRITEMAP_monitor_unnoisy_surrounds": (0x5BCC, 1),
    "SPRITEMAP_monitor_image": (0x5F10, 1),
    "SPRITEMAP_signpost": (0x61DC, 8),
    "SPRITEMAP_crabmeat_frames": (0x66F9, 4),
    "SPRITEMAP_platform_GHZ": (0x6911, 1),
    "SPRITEMAP_platform_JUN": (0x6923, 1),
    "SPRITEMAP_platform_BRI": (0x6931, 1),
    "SPRITEMAP_explosion_frames": (0x69BE, 3),
    "SPRITEMAP_buzz_bomber_frames": (0x6CF9, 6),
    "SPRITEMAP_motobug_frames": (0x6ECB, 4),
    "SPRITEMAP_newtron": (0x6FED, 2),
    "SPRTAB_GHZ3boss_facing_left": (0x72F8, 1),
    "SPRTAB_GHZ3boss_facing_right": (0x730A, 1),
    "SPRITEMAP_animal_capsule_blink": (0x752E, 1),
    "SPRITEMAP_animal_capsule_normal": (0x7540, 1),
    "SPRITEMAP_animal_capsule_pressed": (0x7552, 1),
    "SPRITEMAP_animal_1": (0x7638, 6),
    "SPRITEMAP_animal_0_on_ground_GHZ": (0x7752, 1),
    "SPRITEMAP_animal_0_airborne_GHZ": (0x7760, 1),
    "SPRITEMAP_animal_0_on_ground_BRI": (0x776D, 1),
    "SPRITEMAP_animal_0_airborne_BRI": (0x777B, 1),
    "SPRITEMAP_animal_0_on_ground_JUN": (0x7788, 1),
    "SPRITEMAP_animal_0_airborne_JUN": (0x7796, 1),
    "SPRITEMAP_animal_0_on_ground_others": (0x77A3, 1),
    "SPRITEMAP_animal_0_airborne_others": (0x77B1, 1),
    "SPRTAB_boss_generic_fly_out": (0x7922, 12),
    "SPRITEMAP_thrown_ring_00_03": (0x7C29, 1),
    "SPRITEMAP_thrown_ring_01_04": (0x7C31, 1),
    "SPRITEMAP_thrown_ring_02_05": (0x7C39, 1),
    "SPRITEMAP_chopper_normal": (0x7DE1, 2),
    "SPRITEMAP_chopper_emerging": (0x7DF7, 1),
    "SPRITEMAP_platform_downwards_tall": (0x7E89, 1),
    "SPRITEMAP_platform_downwards_wide": (0x7ED9, 1),
    "SPRITEMAP_log": (0x8022, 3),
    "SPRTAB_JUN3_boss_facing_left": (0x81F4, 1),
    "SPRTAB_JUN3_boss_facing_right": (0x8206, 1),
    "SPRTAB_JUN3_boss_bomb": (0x82CD, 2),
    "SPRTAB_spikeses": (0x837E, 4),
    "SPRTAB_falling_bridge_piece": (0x8481, 1),
    "SPRTAB_BRI3_boss": (0x865A, 1),
    "SPRTAB_jaws": (0x88BE, 4),
    "SPRTAB_spinning_spike_ball": (0x8987, 1),
    "SPRTAB_gargoyle_fireball_left": (0x8D39, 1),
    "SPRTAB_gargoyle_fireball_right": (0x8D41, 1),
    "SPRTAB_badnik_burrobot": (0x9059, 6),
    "SPRTAB_LAB_float_up_platform": (0x91DE, 1),
    "SPRTAB_LAB3_boss": (0x9493, 1),
    "SPRTAB_LAB3_boss_rocket_right": (0x9688, 1),
    "SPRTAB_LAB3_boss_rocket_left": (0x9698, 1),
    "SPRTAB_LAB3_boss_rocket_right_b": (0x9690, 1),     # E9 (klatki_sweep): druga klatka animacji rakiety ((suma faz & 8) dodane do mapy; objs_lab.s ROCK_MAP_*), 8 B za pierwsza
    "SPRTAB_LAB3_boss_rocket_left_b": (0x96A0, 1),
    "SPRTAB_flipper_00": (0x9A7E, 1),
    "SPRTAB_flipper_01": (0x9A90, 1),
    "SPRTAB_flipper_02": (0x9AA2, 1),
    "SPRTAB_special_stage_bouncer": (0x9B6E, 1),
    "SPRTAB_SCR_flame_right": (0x9C69, 1),
    "SPRTAB_SCR_flame_left": (0x9C87, 1),
    "SPRTAB_SCR_door_open_on_left": (0x9F2B, 4),
    "SPRTAB_SCR_door_open_on_right": (0x9FEE, 4),
    "SPRTAB_SCR_door_open_on_both_sides": (0xA0B1, 4),
    "SPRTAB_SCR_zapper": (0xA173, 4),
    "SPRTAB_ballhog_left": (0xA2DA, 3),
    "SPRTAB_ballhog_right": (0xA30B, 3),
    "SPRTAB_ballhog_bomb": (0xA3BB, 4),
    "SPRTAB_floorbutton_SCR_down": (0xA48B, 1),
    "SPRTAB_floorbutton_SCR_up": (0xA493, 1),
    "SPRTAB_floorbutton_LAB_down": (0xA49B, 1),
    "SPRTAB_floorbutton_LAB_up": (0xA4A3, 1),
    "SPRTAB_SCR_door_from_button": (0xA51A, 4),
    "SPRTAB_SCR_boss_platform": (0xA9C0, 1),
    "SPRTAB_moving_cloud": (0xAA63, 1),
    "SPRTAB_badnik_bomb_normal": (0xAD0B, 4),
    "SPRTAB_badnik_bomb_exploding": (0xAD53, 2),
    "SPRTAB_SKY2_cannon_shot_puff": (0xAE04, 3),
    "SPRTAB_SKY2_cannon_shell": (0xAE81, 1),
    "SPRTAB_orbinaut_base_left": (0xB0D5, 1),
    "SPRTAB_orbinaut_base_right": (0xB0E7, 1),
    "SPRTAB_SKY_platform": (0xB37B, 1),
    "SPRTAB_SKY2_spike_wall_right": (0xB45B, 1),
    "SPRTAB_platform_y_oscillate_BRI": (0xB5B5, 1),
    "SPRTAB_robotnik_idling": (0xBAF9, 1),
    "SPRTAB_robotnik_idling_02": (0xBB0B, 1),
    "SPRTAB_SKY3_boss_jumping": (0xBB1D, 5),
    "SPRTAB_SKY3_boss_teleporting": (0xBB77, 1),
    "SPRTAB_SKY3_electric_ball": (0xBDCE, 3),
    "SPRTAB_end_controller_start_flying": (0xBF21, 1),
    "SPRTAB_end_controller_start_exploding": (0xBF33, 2),
    "SPRTAB_end_chaos_emerald": (0xBFF1, 1),
}


@dataclass
class Obj:
    """Wpis obiektu: tables = nazwy z TABLES albo pick(...); legacy = grupy dob.build_map_catalog (sekwencje animacji GHZ);
    art_set = zestaw kafli, w ktorym obiekt jest rysowany; children = typy tworzone w locie; none = powod braku map 18 B."""
    name: str
    tables: list = field(default_factory=list)
    legacy: list[str] = field(default_factory=list)
    art_set: int = SET_ZONE
    children: list[int] = field(default_factory=list)
    none: str = ""
    boss_art: str = ""
    tiles: tuple = ()                  # pojedyncze sprite'y 8x16 (numer kafla; kafle t i t+1) rysowane przez draw_sprite / draw_sprite_string
    tiles_set: int = SET_ZONE          # zestaw kafli, z ktorego pochodza `tiles`
    maxspr: int = 0                    # najwiecej sprite'ow tego obiektu rysowanych w jednym ticku (limit 24 BOB-ow renderera)


@dataclass
class Pick:
    """Tablica zalezna od strefy: by[bajt +0 naglowka] albo by[None] (domyslna)."""
    by: dict


def pick(by: dict) -> Pick:
    return Pick(by)


NONE_SPEC = "sprite'y wg specyfikacji kafli (nie mapa 18 B) - do uzupelnienia w kolejnym etapie"
BOSS_KIDS = [0x0A, 0x25]          # po bossie: eksplozje i kapsula ze zwierzetami

OBJECTS: dict[int, Obj] = {}


def _o(t: int, *a, **kw) -> None:
    OBJECTS[t] = Obj(*a, **kw)


for _t in (0x01, 0x02, 0x03, 0x04, 0x05, 0x51, 0x52):
    _o(_t, "monitor", legacy=["monitor_noise", "monitor_unnoisy"], children=[0x0A])    # E9: zbity monitor tworzy wybuch $0A (explode_object) - takze w aktach bez badnikow (SBZ1, etapy specjalne)
_o(0x06, "monitor szmaragdu", none="ikona rysowana pojedynczymi sprite'ami (ICON_*), mapa 01:5F10 pomijana jak w GHZ1")
_o(0x07, "tabliczka", legacy=["signpost"], art_set=SET_SIGN)
_o(0x08, "crabmeat", legacy=["crabmeat"])
_o(0x09, "platforma wahadlo", tables=[pick({0: "SPRITEMAP_platform_GHZ", None: "SPRITEMAP_platform_JUN"})])
_o(0x0A, "eksplozja", legacy=["explosion"])
_o(0x0B, "platforma opadajaca (pol)", tables=["SPRITEMAP_platform_GHZ"])
_o(0x0C, "platforma spadajaca", tables=[pick({0: "SPRITEMAP_platform_GHZ", None: "SPRITEMAP_platform_JUN"})])
_o(0x0D, "kula ognia", none="pojedyncze sprite'y 8x16 (SPRITE_TILES $06/$08 w bobs.py), bez map")
_o(0x0E, "buzz bomber", legacy=["buzz_bomber"])
_o(0x0F, "platforma pozioma", tables=[pick({0: "SPRITEMAP_platform_GHZ", 1: "SPRITEMAP_platform_BRI", None: "SPRITEMAP_platform_JUN"})])
_o(0x10, "motobug", legacy=["motobug"])
_o(0x11, "newtron", tables=["SPRITEMAP_newtron"])
_o(0x12, "boss GHZ3", tables=["SPRTAB_GHZ3boss_facing_left", "SPRTAB_GHZ3boss_facing_right", "SPRTAB_boss_generic_fly_out"],
   art_set=SET_BOSS, boss_art="boss_a", children=BOSS_KIDS)
_o(0x13, "korytarz zmiany poziomu", none="obiekt niewidoczny (bez sprite'ow)")
_o(0x14, "plomien SBZ w prawo", tables=["SPRTAB_SCR_flame_right"])
_o(0x15, "plomien SBZ w lewo", tables=["SPRTAB_SCR_flame_left"])
_o(0x16, "plomien sufitowy SBZ", none=NONE_SPEC + " (LUT_ceiling_flame_sprites_*)")
_o(0x17, "drzwi SBZ (lewa)", tables=["SPRTAB_SCR_door_open_on_left"])
_o(0x18, "drzwi SBZ (prawa)", tables=["SPRTAB_SCR_door_open_on_right"])
_o(0x19, "drzwi SBZ (obie)", tables=["SPRTAB_SCR_door_open_on_both_sides"])
_o(0x1A, "elektrod SBZ", tables=["SPRTAB_SCR_zapper"])
_o(0x1B, "ballhog", tables=["SPRTAB_ballhog_left", "SPRTAB_ballhog_right"], children=[0x1C])
_o(0x1C, "bomba ballhoga", tables=["SPRTAB_ballhog_bomb"])
_o(0x1D, "przycisk podlogowy", tables=[pick({3: "SPRTAB_floorbutton_LAB_up", None: "SPRTAB_floorbutton_SCR_up"}),
                                       pick({3: "SPRTAB_floorbutton_LAB_down", None: "SPRTAB_floorbutton_SCR_down"})])
_o(0x1E, "drzwi od przycisku", tables=["SPRTAB_SCR_door_from_button"])
_o(0x1F, "caterkiller", none=NONE_SPEC + " (przesuniecia x/y segmentow, LUT_caterkiller_*)")
_o(0x20, "babel powietrza", none="pojedynczy sprite (brak mapy), bez tablicy map")
_o(0x21, "odbijacz etapu specjalnego", tables=["SPRTAB_special_stage_bouncer"])
_o(0x22, "boss SBZ", tables=["SPRTAB_SCR_boss_platform", "SPRTAB_robotnik_idling", "SPRTAB_boss_generic_fly_out"],
   art_set=SET_BOSS, boss_art="boss_c", children=BOSS_KIDS)
_o(0x23, "zwierze 0", tables=[pick({0: "SPRITEMAP_animal_0_on_ground_GHZ", 1: "SPRITEMAP_animal_0_on_ground_BRI",
                                    2: "SPRITEMAP_animal_0_on_ground_JUN", None: "SPRITEMAP_animal_0_on_ground_others"}),
                              pick({0: "SPRITEMAP_animal_0_airborne_GHZ", 1: "SPRITEMAP_animal_0_airborne_BRI",
                                    2: "SPRITEMAP_animal_0_airborne_JUN", None: "SPRITEMAP_animal_0_airborne_others"})])
_o(0x24, "zwierze 1", tables=["SPRITEMAP_animal_1"])
_o(0x25, "kapsula", tables=["SPRITEMAP_animal_capsule_normal", "SPRITEMAP_animal_capsule_blink", "SPRITEMAP_animal_capsule_pressed"],
   art_set=SET_SPARE)
_o(0x26, "chopper", tables=["SPRITEMAP_chopper_normal", "SPRITEMAP_chopper_emerging"])
_o(0x27, "platforma w dol (wysoka)", tables=["SPRITEMAP_platform_downwards_tall"])
_o(0x28, "platforma w dol (szeroka)", tables=["SPRITEMAP_platform_downwards_wide"])
_o(0x29, "kloda", tables=["SPRITEMAP_log"])
_o(0x2A, "dym rakiety LAB3", none=NONE_SPEC + " (LUT_LAB3_boss_rocket_puff_anim_sprites)")
_o(0x2B, "bomba bossa JUN3", tables=["SPRTAB_JUN3_boss_bomb", "SPRTAB_ballhog_bomb"], art_set=SET_BOSS, boss_art="boss_a")
_o(0x2C, "boss JUN3", tables=["SPRTAB_JUN3_boss_facing_left", "SPRTAB_JUN3_boss_facing_right", "SPRTAB_boss_generic_fly_out"],
   art_set=SET_BOSS, boss_art="boss_a", children=[0x2B] + BOSS_KIDS)
_o(0x2D, "spikeses", tables=["SPRTAB_spikeses"])
_o(0x2E, "element mostu", tables=["SPRTAB_falling_bridge_piece"])
_o(0x2F, "rakieta bossa LAB3", tables=["SPRTAB_LAB3_boss_rocket_left", "SPRTAB_LAB3_boss_rocket_right", "SPRTAB_LAB3_boss_rocket_left_b", "SPRTAB_LAB3_boss_rocket_right_b"], art_set=SET_BOSS, boss_art="boss_b")
_o(0x30, "chmura", tables=["SPRTAB_moving_cloud"])
_o(0x31, "smiglo SKY2", none=NONE_SPEC + " (PTRTAB_SKY2_propeller_sprites_xyn)")
_o(0x32, "bomba (badnik)", tables=["SPRTAB_badnik_bomb_normal", "SPRTAB_badnik_bomb_exploding"])
_o(0x33, "dzialo SKY2", tables=["SPRTAB_SKY2_cannon_shot_puff"], children=[0x34])
_o(0x34, "pocisk dziala SKY2", tables=["SPRTAB_SKY2_cannon_shell"])
_o(0x35, "orbinaut", tables=["SPRTAB_orbinaut_base_left", "SPRTAB_orbinaut_base_right"], children=[0x36])
_o(0x36, "kula orbinauta", none=NONE_SPEC + " (kula = pojedynczy sprite)")
_o(0x37, "obracajace sie dzialo SKY2", none=NONE_SPEC + " (LUT_SKY2_turning_gun_sprite_info)")
_o(0x38, "platforma SKY", tables=["SPRTAB_SKY_platform"])
_o(0x39, "sciana kolcow SKY2", tables=["SPRTAB_SKY2_spike_wall_right"])
_o(0x3A, "dzialo stale SKY", none=NONE_SPEC + " (LUT_SKY_fixed_gun_dir_setup)")
_o(0x3B, "platforma oscylujaca", tables=[pick({1: "SPRTAB_platform_y_oscillate_BRI", None: "SPRTAB_SKY_platform"})])
_o(0x3C, "jaws", tables=["SPRTAB_jaws"], children=[0x42])
_o(0x3D, "kolczasta kula", tables=["SPRTAB_spinning_spike_ball"])
_o(0x3E, "wlocznia", none=NONE_SPEC + " (LUT_giant_spear_anim_frames_n_y)")
_o(0x3F, "gargulec", tables=["SPRTAB_gargoyle_fireball_left", "SPRTAB_gargoyle_fireball_right"])
_o(0x40, "linia wody", none="obiekt niewidoczny (poziom wody)")
_o(0x41, "generator babli", none="obiekt niewidoczny; tworzy bable $42/$20", children=[0x42, 0x20])
_o(0x42, "maly babel", none="pojedynczy sprite, bez tablicy map")
_o(0x43, "nic (nieuzywany)", none="nieuzywany obiekt")
_o(0x44, "burrobot", tables=["SPRTAB_badnik_burrobot"])
_o(0x45, "platforma unoszaca sie LAB", tables=["SPRTAB_LAB_float_up_platform"])
_o(0x46, "elektrody pionowe SKY3", none=NONE_SPEC + " (LUT_SKY3_vertical_zapper_*)", boss_art="boss_c")
_o(0x47, "kula elektryczna SKY3", tables=["SPRTAB_SKY3_electric_ball"], art_set=SET_BOSS, boss_art="boss_c")   # E7: rysowana po load_art zapperow $46, wiec w zestawie 2 (nie 0)
_o(0x48, "boss BRI3", tables=["SPRTAB_BRI3_boss", "SPRTAB_boss_generic_fly_out"], art_set=SET_BOSS, boss_art="boss_b", children=BOSS_KIDS + [0x0D])   # $0D: boss_fire_fireball_pallet 02:85D1
_o(0x49, "boss LAB3", tables=["SPRTAB_LAB3_boss", "SPRTAB_boss_generic_fly_out"], art_set=SET_BOSS, boss_art="boss_b",
   children=[0x2F, 0x2A, 0x0D] + BOSS_KIDS)             # $0D: kule ognia LAB3 ($34/$36 w zestawie bossa)
_o(0x4A, "boss SKY3", tables=["SPRTAB_SKY3_boss_jumping", "SPRTAB_SKY3_boss_teleporting", "SPRTAB_robotnik_idling",
                              "SPRTAB_robotnik_idling_02", "SPRTAB_boss_generic_fly_out"],
   art_set=SET_BOSS, boss_art="boss_c", children=BOSS_KIDS + [0x47])      # E7: kula elektryczna $47 powstaje w locie (przycisk bossa), nie ma jej na liscie poziomu
_o(0x4B, "wyrzut Sonica do dolu (GHZ2)", none="obiekt niewidoczny")
_o(0x4C, "flipper", tables=["SPRTAB_flipper_00", "SPRTAB_flipper_01", "SPRTAB_flipper_02"])
_o(0x4E, "huśtawka", none=NONE_SPEC + " (LUT_sprite_platform, LUT_sprite_weight)")
_o(0x50, "podnosnik kwiatow", none="lata kafli tla (patchtab), bez sprite'ow")
_o(0x53, "kontroler konca", tables=["SPRTAB_end_controller_start_flying", "SPRTAB_end_controller_start_exploding"], children=[0x0A, 0x54])   # $0A: 10 wybuchow statku (spawn_explosion)
_o(0x54, "szmaragdy konca", tables=["SPRTAB_end_chaos_emerald"])
_o(0x55, "rozsypane pierscienie", none="klatki z fs.thrown (wpisy thrown_ring modelu)")
_o(0xFF, "pusty wpis listy", none="znacznik pustego wpisu listy obiektow")

# typy, ktore wymagaja zwierzat i eksplozji (badniki i bossowie): ich smierc tworzy $0A, $23 / $24
BADNIKS = {0x08, 0x0E, 0x10, 0x11, 0x1B, 0x1F, 0x26, 0x2D, 0x32, 0x35, 0x3C, 0x44}
BOSSES = {0x12, 0x2C, 0x48, 0x49, 0x22, 0x4A}
# Dodatkowe zestawy kafli, w ktorych obiekt z mapami 18 B jest widoczny w AKCIE Z BOSSEM (docs/pelna-gra.md 2.5): w walce dziala zestaw 2 (load_art bossa),
# po bossie zestaw 3 (zwierzeta, kapsula). Eksplozje rysuja i boss (zestaw 2), i kapsula (zestaw 3); monitory i zwierzeta po bossie (zestaw 3). Zestaw 0 jest
# zawsze; monitory w zestawie 3 tylko, gdy lezą przy arenie (monitors_near_boss). Swiadomie POMINIETE (koszt Chip, w oryginale to "smieci" z kafli innego zestawu): kapsula w zestawie 2 (w BRI3 lezy przy prawej krawedzi
# ekranu: widac ja tam w walce, ok. 15 ticków, jako pare mapy 3 klatki x ok. 2,9 KiB) i boss w zestawie 3 (ostatnia klatka odlotu, 1 tick poza ekranem).
FIGHT_SETS = {0x0A: (SET_BOSS, SET_SPARE), 0x23: (SET_SPARE,), 0x24: (SET_SPARE,),
              0x2F: (SET_SPARE,),      # E9 (klatki_sweep): rakiety LAB3 lataja jeszcze ok. 150 tickow po smierci bossa (w zestawie 3 rysowane kaflami zwierzat)
              **{t: (SET_SPARE,) for t in (0x01, 0x02, 0x03, 0x04, 0x05, 0x51, 0x52)}}
# Pojedyncze sprite'y (draw_sprite) widoczne w walce z bossem w zestawie 2: typ -> kafle. Plomien silnika (boss_render_jet_engine_flame 01:79FA: kafel
# (tick & 2) + 4 albo + 0, czyli $00 $02 $04 $06) rysuja bossowie GHZ3 ($12) i JUN3 ($2C); kula ognia $0D bossa BRI3/LAB3 ($34 $36; inne poziomy $06 $08).
# Bossowie, ktorych funkcje obiektu sa jeszcze zaslepkami (LAB3 $49, SBZ $22, SKY3 $4A), maja dopisac tu swoje kafle, gdy je przelozą.
FIGHT_TILES = {0x12: (0x00, 0x02, 0x04, 0x06), 0x2C: (0x00, 0x02, 0x04, 0x06),
               0x49: (0x00, 0x02)}      # E9 (klatki_sweep): LAB3 plomien silnika bossa (kafel (tick & 2), draw_sprite 02:9xxx, objs_lab.s) - 580 tickow bez klatki w zestawie 2
# E9: kafle rysowane w zestawie 3 (po smierci bossa) przez obiekty, ktore jeszcze zyja: dym rakiety LAB3 $2A (grafika bossa -> w zestawie 3 smieci zapasu, ale oryginal je rysuje)
FIGHT_TILES_SPARE = {0x2A: (0x1C, 0x1E, 0x5E)}
# E7: mapy 18 B rysowane w walce, a nie nalezace do tablic obiektu: typ -> [(adres mapy, zestaw)]. Scenka SBZ3 ($22): animacja biegu LUT_SCR_boss_anim_running
# 02:A9B7 = klatki 3, 4, 5, 4 mapy Robotnika (BAF9 + 18 * k = $BB2F $BB41 $BB53; sprawdzone na bajtach ROM); pozostale klatki tablicy SKY3 ($BB1D, $BB65) nigdy.
EXTRA_MAPS = {0x22: [(0xBB2F, SET_BOSS), (0xBB41, SET_BOSS), (0xBB53, SET_BOSS)]}
# E7: kafle ($80-$BF = grafika wspolna, identyczna w kazdym zestawie, wiec klatki sa deduplikowane i nie kosztuja Chip) rysowane w akcie z bossem w zestawach
# 2 i 3: iskra nietykalnosci $94 $96 (01:4EB2; skaner: SKY3 walka), iskra pierscienia $B2, cyfry wyniku $80+2n (zniszczone badniki w arenie).
FIGHT_COMMON_TILES = (0x94, 0x96, 0xB2) + tuple(0x80 + 2 * n for n in range(10))
# E7: kafle poziomu rysowane niezaleznie od listy obiektow (tworzone w locie przez gre): babel powietrza $0C (generator $41 / maly babel $42 / $20 powstaja pod woda
# takze w LAB3, gdzie lista obiektow ich nie ma; skaner m68-lab3-woda) w zestawie poziomu i - w akcie z bossem - w zestawach 2 i 3 (grafika bossa/zapasu
# ma pod $0C-$0D swoje 4 piksele, wiec klatka jest NIEPUSTA i musi byc, bo oryginal ja rysuje).
# E7: pary sprite'ow 8x16 scalane przez glue.s w jedna klatke 16x16 (limit 24 BOB-ow; pelna-gra.md 2.12): typ -> (zestaw, (t1, ...), tylko_pary). Para = dwa kolejne
# draw_sprite z kaflami t1 i t1 + 2, tym samym y i x + 8 (sky_zap_pair 02:BCA5; skaner e1o_scan --pary pokazuje, ze nigdy nie sa rysowane pojedynczo).
# tylko_pary = True: kafle t1 i t1 + 2 NIE dostaja klatek pojedynczych (oszczednosc Chip: SKY3 zapperow 2 x 3 klatki, przycisk 2 x 2). Dla pozostalych zostaja
# pojedyncze klatki (zapas na kierunki nieobecne w sladach).
PAIR_SPECS = {
    0x37: (SET_ZONE, (0x48, 0x4C, 0x50, 0x68, 0x6C, 0x70), False),      # obrotowe dzialo SKY2: pary (x, y, kafel) z LUT_SKY2_turning_gun_sprite_info
    0x39: (SET_ZONE, (0x16,), False),                                   # sciana kolcow SKY2
    0x40: (SET_ZONE, (0x00,), False),                                   # linia wody LAB: 4 pary $00/$02 w rs_front
    0x46: (SET_BOSS, (0x36, 0x56, 0x40), True),                         # zappery SKY3: luk 10 par + 2 kule torow
    0x4A: (SET_BOSS, (0x20, 0x24), True),                               # przycisk bossa SKY3: $20 $22 (wolny) / $24 $26 (wcisniety)
}
# E7: pary z poziomu (obiekty tworzone w locie, jak LEVEL_TILES): duzy babel powietrza $40 $42 (obiekt $20) i linia wody $00 $02 w LAB
LEVEL_PAIRS = {0x09: ((SET_ZONE, (0x00, 0x40)),), 0x0A: ((SET_ZONE, (0x00, 0x40)),), 0x0B: ((SET_ZONE, (0x00, 0x40)),)}
LEVEL_TILES = {0x09: (0x0C,), 0x0A: (0x0C,), 0x0B: (0x0C,),
               0x12: (0x00, 0x02, 0x04, 0x06)}       # $12: plomien silnika statku (kontroler $53, boss_render_jet_engine_flame) w zestawie strefy
# E9 (klatki_sweep): w LAB1/LAB2 tabliczka ($07, zestaw 1) bywa wczytana, gdy woda nadal jest na ekranie: linia wody i bable (kafle $00 $02 $0C $40 $42) sa wtedy
# rysowane kaflami tabliczki (w oryginale widac je jako te kafle; 116 tickow w skanerze). Koszt: kilka klatek 8x16 + 2 pary.
LEVEL_TILES_SIGN = {0x09: (0x00, 0x02, 0x0C, 0x40, 0x42), 0x0A: (0x00, 0x02, 0x0C, 0x40, 0x42)}
LEVEL_PAIRS_SIGN = {0x09: (0x00, 0x40), 0x0A: (0x00, 0x40)}
FIREBALL_TILES = {0x05: (0x34, 0x36), 0x0B: (0x34, 0x36)}     # poziom -> kafle kuli ognia $0D (LUT_fireball_BRI3_LAB3), inaczej $06 $08
# poziomy bez eksplozji i zwierzat (etapy specjalne $1C-$23 i zakonczenie $12): tylko to, co jest na liscie
NO_ANIMALS = set(range(0x1C, 0x24)) | {0x12}


# E5: poziomy z woda (iy_06 b7): LAB1-3. Sonic pod woda tworzy male babelki $42 co 256 ticków i duze $20 (spawn_bubble), a linia wody $40
# (kafle $00/$02, przednie sprite'y) i cyfry tonienia (kafle $80 + 2n) sa rysowane przez rdzen wody - LAB3 nie ma $40/$42 na liscie obiektow
# (znalezione testem obrazu: 183 klatek kafla $0C bez klatki). Typy dolaczane do domkniecia, wiec ich kafle trafiaja do zestawu strefy.
WATER_LEVELS = {0x09, 0x0A, 0x0B}
WATER_IMPLIED = {0x20, 0x40, 0x42}
# E9: poziomy z mostami rozpadajacymi sie pod Sonikiem (BRI): element mostu $2E tworzy kod kafli specjalnych (sonic_spec 18-1A), nie lista obiektow.
BRIDGE_LEVELS = {0x03, 0x04, 0x05}
# E9: mapy rysowane przez kod Sonica niezaleznie od obiektow: okragly odbijacz etapow specjalnych (SPRTAB_round_bumper_throbbing 01:526E).
LEVEL_MAPS = {lv: [(0x526E, SET_ZONE)] for lv in range(0x1C, 0x24)}


def closure(types, level: int) -> list[int]:
    """Typy obecne w akcie: lista poziomu + dzieci (rekurencyjnie) + implikowane ($0A, $23, $24 przy badnikach i bossach).
    Zwraca posortowana liste bez $FF; $00 (Sonic) i $55 (rozsypane pierscienie) obsluguje model osobno."""
    out = {int(t) for t in types if int(t) != 0xFF}
    if level not in NO_ANIMALS and (out & (BADNIKS | BOSSES)):
        out |= {0x0A, 0x23, 0x24}
    if level in WATER_LEVELS:
        out |= WATER_IMPLIED                        # rdzen wody (water.s: spawn_bubble, wpisy 0-7 / 20 tablicy) tworzy te obiekty niezaleznie od listy poziomu
    if level in BRIDGE_LEVELS:
        out |= {0x2E}
    todo = list(out)
    while todo:
        t = todo.pop()
        for c in OBJECTS[t].children if t in OBJECTS else []:
            if c not in out:
                out.add(c)
                todo.append(c)
    unknown = sorted(t for t in out if t not in OBJECTS)
    if unknown:
        raise KeyError("typy obiektow bez wpisu w obj_catalog: %s" % ", ".join("$%02X" % t for t in unknown))
    return sorted(out)


def _resolve(table, flags_idx: int) -> str:
    if isinstance(table, Pick):
        return table.by.get(flags_idx, table.by.get(None))
    return table


def _table_entries(rom: Rom, name: str):
    addr, n = TABLES[name]
    return [addr + dob.MAP_LEN * k for k in range(n)]


def _group_of(name: str) -> str:
    return name.split("_", 1)[1].lower() if "_" in name else name.lower()


MONITORS = (0x01, 0x02, 0x03, 0x04, 0x05, 0x51, 0x52)
FIGHT_REACH = (288, 240)            # monitor widoczny po bossie tylko w takim polu (x, y; px) wokol bossa albo kapsuly (ekran 256 x 192 + zapas)


def monitors_near_boss(objects) -> bool:
    """True, gdy lista obiektow poziomu [(typ, x, y)] ma monitor w polu FIGHT_REACH wokol bossa albo kapsuly. Po smierci bossa kamera jest
    zablokowana z lewej, wiec monitor widac tylko przy arenie; monitory z poczatku poziomu nigdy nie sa rysowane w zestawie 3."""
    anchors = [(x, y) for t, x, y in objects if t in BOSSES or t == 0x25]
    return any(abs(x - ax) <= FIGHT_REACH[0] and abs(y - ay) <= FIGHT_REACH[1]
               for t, x, y in objects if t in MONITORS for ax, ay in anchors)


def level_catalog(rom: Rom, types, flags_idx: int, level: int, objects=None) -> tuple[list, dict]:
    """Katalog map poziomu: (lista dob.MapEntry, info). Kolejnosc: najpierw wpisy "legacy" (te, ktore byly w katalogu GHZ1 z decode_objects)
    rosnaco po adresie - dzieki temu GHZ1 ma klatki o tych samych id co w 0.1 - potem reszta po (adres, zestaw). Mapy Sonika i rozsypanych
    pierscieni sa zawsze (dob.build_map_catalog)."""
    base = dob.build_map_catalog(rom)                           # stary katalog GHZ1 (sekwencje animacji)
    by_group: dict[str, list] = {}
    for e in base:
        by_group.setdefault(e.group, []).append(e)
    base_addrs = {e.addr for e in base}
    ts = closure(types, level)
    want: dict[tuple[int, int], tuple[str, list[int]]] = {}     # (adres, zestaw) -> (grupa, typy)

    def add(addr: int, art_set: int, group: str, t: int) -> None:
        k = (addr, art_set)
        if k in want:
            if t not in want[k][1]:
                want[k][1].append(t)
        else:
            want[k] = (group, [t])

    has_boss = bool(set(ts) & BOSSES)
    for t in ts:
        for ea, es in EXTRA_MAPS.get(t, ()):                     # E7: pojedyncze mapy z tablic poza obiektem
            add(ea, es, "robotnik_run", t)
    for ea, es in LEVEL_MAPS.get(level, ()):                     # E9: mapy rysowane przez kod Sonica (bez typu obiektu: $00)
        add(ea, es, "bumper", 0x00)
    near_mon = objects is None or monitors_near_boss(objects)          # bez listy z pozycjami: konserwatywnie TAK
    for t in ts:
        o = OBJECTS[t]
        sets = [o.art_set]
        if has_boss and (t not in MONITORS or near_mon):
            sets += [x for x in FIGHT_SETS.get(t, ()) if x not in sets]    # walka (zestaw 2) i czas po bossie (zestaw 3), patrz FIGHT_SETS
        for s in sets:
            for g in o.legacy:
                for e in by_group[g]:
                    add(e.addr, s, e.group, t)
            for tb in o.tables:
                nm = _resolve(tb, flags_idx)
                for a in _table_entries(rom, nm):
                    add(a, s, _group_of(nm), t)
    legacy_keys = sorted(k for k in want if k[0] in base_addrs and k[1] in (SET_ZONE, SET_SIGN))
    extra_keys = sorted(k for k in want if k not in set(legacy_keys))
    out = []
    pre = {e.addr: e for e in base}
    for k in legacy_keys:
        e = pre[k[0]]
        out.append(dob.MapEntry(e.addr, e.data, e.used, e.rows, e.group, sorted(set(e.types) & set(ts)) or list(want[k][1]), k[1], e.zone))
    for k in extra_keys:
        data, used, rows = dob.normalize_map(rom, k[0])
        g, tl = want[k]
        out.append(dob.MapEntry(k[0], data, used, rows, g, sorted(tl), k[1], "ALL"))
    for e in base:                                              # Sonic i rozsypane pierscienie zawsze
        if e.group.startswith("sonic_") or e.group == "thrown_ring":
            out.append(e)
    out.sort(key=lambda e: (e.addr, e.art_set))
    # legacy najpierw: stabilna kolejnosc (patrz docstring) - sortowanie pierwotne po adresie zachowuje GHZ1
    lg = [e for e in out if e.addr in base_addrs and e.art_set in (SET_ZONE, SET_SIGN)]
    ex = [e for e in out if not (e.addr in base_addrs and e.art_set in (SET_ZONE, SET_SIGN))]
    boss_arts = sorted({OBJECTS[t].boss_art for t in ts if OBJECTS[t].boss_art})
    tiles: dict[int, set] = {}
    for t in ts:
        o = OBJECTS[t]
        if o.tiles:
            sset = o.tiles_set if (o.tiles_set != SET_BOSS or has_boss) else SET_ZONE
            tiles.setdefault(sset, set()).update(o.tiles)
        if has_boss:
            if t in FIGHT_TILES:
                tiles.setdefault(SET_BOSS, set()).update(FIGHT_TILES[t])
            if t in FIGHT_TILES_SPARE:
                tiles.setdefault(SET_SPARE, set()).update(FIGHT_TILES_SPARE[t])
            if t == 0x0D:
                tiles.setdefault(SET_BOSS, set()).update(FIREBALL_TILES.get(level, (0x06, 0x08)))
                tiles.setdefault(SET_SPARE, set()).update(FIREBALL_TILES.get(level, (0x06, 0x08)))     # E9: kule ognia lataja jeszcze po smierci bossa (zestaw 3, kafle zwierzat)
    if has_boss:                                                # E7: wspolne kafle sprite'ow w zestawach 2 i 3 (deduplikacja klatek z zestawem 0)
        for s2 in (SET_BOSS, SET_SPARE):
            tiles.setdefault(s2, set()).update(FIGHT_COMMON_TILES)
    for t in LEVEL_TILES.get(level, ()):
        for s2 in ((SET_ZONE, SET_BOSS, SET_SPARE) if has_boss else (SET_ZONE,)):
            tiles.setdefault(s2, set()).add(t)
    for t in LEVEL_TILES_SIGN.get(level, ()):
        tiles.setdefault(SET_SIGN, set()).add(t)
    pairs: dict[int, set] = {}
    for t in ts:
        if t in PAIR_SPECS:
            st, t1s, only = PAIR_SPECS[t]
            if st == SET_BOSS and not has_boss:
                continue
            pairs.setdefault(st, set()).update(t1s)
            if only:                                            # kafle tylko w parach: bez klatek pojedynczych
                for t1 in t1s:
                    for tt in (t1, t1 + 2):
                        tiles.get(st, set()).discard(tt)
    for st, t1s in LEVEL_PAIRS.get(level, ()):
        pairs.setdefault(st, set()).update(t1s)
    if level in LEVEL_PAIRS_SIGN:
        pairs.setdefault(SET_SIGN, set()).update(LEVEL_PAIRS_SIGN[level])
    info = {"types": ts, "pairs": {str(k): sorted(v) for k, v in sorted(pairs.items())}, "boss_arts": boss_arts, "has_boss": has_boss, **level_tile_patches(rom, ts, flags_idx),
            "tiles": {str(k): sorted(v) for k, v in sorted(tiles.items())},
            "max_sprites": {"%02X" % t: OBJECTS[t].maxspr for t in ts if OBJECTS[t].maxspr},
            "none": {"%02X" % t: OBJECTS[t].none for t in ts if OBJECTS[t].none}}
    return lg + ex, info


# ---------------------------------------------------------------------------------------------------------------------------------
# Obiekty rysowane pojedynczymi sprite'ami 8x16 (draw_sprite 00:3581 / draw_sprite_string 00:350F), bez mapy 18 B.
# Zrodlo: kod objfunc_* i ich tablice w dezasemblacji (adresy ROM w komentarzach). Numer kafla = bajt `ld a, N` przed `call draw_sprite`
# albo bajt tablicy (kafel, ...). Wpis: typ -> (zestaw kafli, kafle, najwiecej sprite'ow w ticku, zrodlo). "Do sprawdzenia" = tablica
# przeczytana, ale nieoceniona w grze.
# ---------------------------------------------------------------------------------------------------------------------------------
TILE_SPECS = {
    0x0D: (SET_ZONE, (0x06, 0x08, 0x34, 0x36), 1, "LUT_fireball_main $06,$08 (GHZ itd.), LUT_fireball_BRI3_LAB3 $34,$36 (g_level $05/$0B)"),
    0x16: (SET_ZONE, (0x00, 0x1E), 4, "LUT_ceiling_flame_sprites_1B/1F/22/25: 4 pary (kafel, y) na tick; $00 = dysza, $1E = plomien (sprawdzone: petla 02:9D0F, b=4, pary (kafel, y))"),
    0x1F: (SET_ZONE, (0x24, 0x26, 0x28, 0x2A), 4, "caterkiller: glowa $24 (w lewo) / $2A (w prawo), segmenty $26 / $28; 4 sprite'y"),
    0x20: (SET_ZONE, (0x0C, 0x40, 0x42), 2, "babel powietrza 00:2200..: duzy = $40 + $42 obok siebie, maly = $0C (draw_sprite)"),
    0x2A: (SET_BOSS, (0x1C, 0x1E, 0x5E), 1, "LUT_LAB3_boss_rocket_puff_anim_sprites $1C,$1E,$5E (grafika bossa LAB3)"),
    0x31: (SET_ZONE, (0x1A, 0x1C, 0x1E, 0x38, 0x3A, 0x3C, 0x3E), 2, "PTRTAB_SKY2_propeller_sprites_xyn: trojki (x, y, kafel) x 2 na klatke"),
    0x36: (SET_ZONE, (0x24,), 1, "kula orbinauta: draw_sprite z $24"),
    0x37: (SET_ZONE, (0x48, 0x4A, 0x4C, 0x4E, 0x50, 0x52, 0x64, 0x66, 0x68, 0x6A, 0x6C, 0x6E, 0x70, 0x72), 4,
           "LUT_SKY2_turning_gun_sprite_info: 4 wpisy (x, y, kafel, 0) na kierunek"),
    0x38: (SET_ZONE, (0x1A, 0x1C, 0x1E, 0x38, 0x3A, 0x3C, 0x3E), 2, "E7: platforma SKY: 2 sprite'y smigla (LUT 02:B388, tmp_04 = $FFF8): te same kafle co $31 (skaner m610-platforma-sky1)"),
    0x39: (SET_ZONE, (0x16, 0x18), 2, "E7: sciana kolcow SKY2: 2 sprite'y po mapie $B45B (kafle $16, $18; skaner m610-sciana-kolcow)"),
    0x3E: (SET_ZONE, (0x12, 0x32), 3, "LUT_giant_spear_anim_frames_n_y 02:8BCE: 3 sprite'y (kafel, y) = $12 grot, $32 trzon; 4. para to (przesuniecie x, "
                                       "wysokosc kolizji), NIE kafel ($01..$1E to przesuniecia, sprawdzone w objfunc 02:8B7D-8BAC)"),
    0x40: (SET_ZONE, (0x00, 0x02), 2, "linia wody: draw_sprite z $00 i $02 (grafika wody LAB)"),
    0x41: (SET_ZONE, (0x0C,), 1, "generator babli: maly babel $0C"),
    0x42: (SET_ZONE, (0x0C,), 1, "maly babel $0C"),
    0x46: (SET_BOSS, (0x36, 0x38, 0x40, 0x42, 0x56, 0x58), 6, "elektrody SKY3: track_ball $40,$42 (2) + vzap $36,$38,$56,$58 w parach; grafika ART_0C_EF3F"),
    0x4A: (SET_BOSS, (0x20, 0x22, 0x24, 0x26), 2, "E7: przycisk bossa SKY3: SKY3_boss_spritespec_button_up/pressed 02:BA31 / BA3B = kafle $20 $22 / $24 $26 (2 sprite'y)"),
    0x4E: (SET_ZONE, (0x36, 0x38, 0x3A, 0x3C, 0x3E), 5, "LUT_sprite_platform $36,$38,$3A + LUT_sprite_weight $3C,$3E (draw_sprite_string)"),
}
for _t, (_set, _tiles, _n, _src) in TILE_SPECS.items():
    _ob = OBJECTS[_t]
    _ob.tiles, _ob.tiles_set, _ob.maxspr = _tiles, _set, _n
    _ob.none = ""                                                # ma grafike (z tablic kafli, nie map 18 B)
    if _set == SET_BOSS:
        _ob.art_set = SET_BOSS


# ---------------------------------------------------------------------------------------------------------------------------------
# Laty kafli tla (apply_screen_tilemap_patch 00:38B0: 2x2 kafle, dane = 4 x (kafel, atrybut); zrodla: g_screen_tile_replace_*) i bloki
# podmieniane w ukladzie w trakcie gry. Rdzen zglasza czworke kafli (rs_patch_tiles), renderer szuka jej w patchtab (patch_find).
# Zrodla zapisow (wszystkie 6 miejsc ustawiajacych g_screen_tile_replace_data_ptr):
#   01:4E1B..4E3F zebrany pierscien (laty wygaszenia: model.ring_blank) | 01:7B0C..7B3C podnosnik kwiatow $50 (flower_patches 01:7B5D)
#   01:7374..737C kapsula $25: 4 wpisy {dx.w, dy.w, 4 x (kafel, atrybut)} pod 01:7564 (nienaruszona 2 klatki) i 01:757C (otwarta 2 klatki)
#   02:840A..841D spadajacy element mostu $2E: czworka z 02:848E (same zera = lata wygaszenia, juz w patchtab)
#   02:B843..B84F szyba bossa SKY3 $4A: 15 wpisow {x.w, y.w, 8 B} pod 02:BA45 (zera = wygaszenie)
# Drzwi SBZ ($17-$19), wylaczniki ($1D/$1E), belki i platformy nie zmieniaja tla (sa sprite'ami / mapami) - zob. docs/zasoby-sms.md par. 12.
# ---------------------------------------------------------------------------------------------------------------------------------
CAPSULE_PATCHES = 0x7564            # 4 wpisy po 12 B
SKY3_GLASS_PATCHES = 0xBA45         # 15 wpisow po 12 B (file offset = 0x8000 + 0x3A45)
BRIDGE_RUNTIME_BLOCKS = (0x00, 0x89, 0x8A)   # zapis bloku w ukladzie przez Sonica na zapadajacym sie moscie BRI (01:5849, 01:587F)
ZONE_BRI = 1


def _entry_quads(rom: Rom, addr: int, n: int) -> list[tuple]:
    """Czworki lat z tablicy wpisow 12 B {x.w, y.w, 4 x (kafel, atrybut)}: krotka 8 liczb = kafle TL TR BL BR, potem ich atrybuty
    (drugi bajt pary = wysoki bajt wpisu nazwy VDP: b0 = bit 8 numeru kafla = kafel z obszaru sprite'ow, b3 = paleta sprite'ow,
    b4 = priorytet nad sprite'ami). Atrybuty sa czescia klucza lata (cells.py, patchtab 12 B), bo ten sam numer kafla z atrybutem
    $19 (kapsula: kafle zestawu 3) i bez niego (kafel tla) to dwa rozne obrazy."""
    out = []
    for i in range(n):
        b = rom.read(addr + 12 * i, 12)
        out.append(tuple(b[4:12:2]) + tuple(b[5:12:2]))   # kafle TL TR BL BR, potem atrybuty (jak rs_patch_tiles / rs_patch_attr)
    return out


def level_tile_patches(rom: Rom, types, flags_idx: int) -> dict:
    """Czworki kafli lat aktu spoza GHZ (kapsula, szyba SKY3) i bloki uzywane tylko w trakcie gry (most BRI).
    patch_quads: listy 8 liczb (4 kafle + 4 atrybuty). Kapsula ($25): kafle z atrybutem $19 = kafle sprite'ow zestawu 3 (palety sprite'ow,
    priorytet); szyba SKY3: kafle tla z atrybutem $10 (priorytet nad sprite'ami, paleta tla)."""
    ts = set(types)
    quads: list[tuple] = []
    if 0x25 in ts:
        quads += _entry_quads(rom, CAPSULE_PATCHES, 4)
    if 0x4A in ts:
        quads += _entry_quads(rom, SKY3_GLASS_PATCHES, 15)
    seen, uq = set(), []
    for q in quads:
        if q != (0,) * 8 and q not in seen:               # (0,0,0,0 / 0,0,0,0) = lata wygaszenia (PATCH_EMPTY, zawsze w patchtab)
            seen.add(q)
            uq.append(q)
    rb = list(BRIDGE_RUNTIME_BLOCKS) if flags_idx == ZONE_BRI else []
    return {"patch_quads": [list(q) for q in uq], "runtime_blocks": rb, "flower_patches": 0x50 in ts}


def decode_art_at(rom: Rom, offset: int, n: int = 128):
    """Kafle 8x8 [n, 8, 8] (indeksy 0-15) z pliku HY pod offsetem ROM-u."""
    import numpy as np
    vdp = decode_hy_art(rom.data, offset)
    out = np.zeros((n, 8, 8), np.uint8)
    k = min(n, len(vdp) // 32)
    out[:k] = planar_to_idx(vdp, k)
    return out


# ---------------------------------------------------------------------------------------------------------------------------------
# Muzyka aktu (ACT_MUS w naglowku act_XX.bin; platforma wpisuje po act_load pliki do AB_MUSIC wg numeru SMS)
# ---------------------------------------------------------------------------------------------------------------------------------
MUS_BOSS = (0x0B, 0x0C, 0x0D)       # muzyka bossow: kod bossow gra $0B (01:7044, 02:8087, 02:84D3, 02:92A8, 02:A829) i $0D (02:B68C);
                                    # wszystkie trzy numery wskazuja jeden plik C64 (podutwor 13)
MUS_EMERALD = 0x14                  # jingiel szmaragdu (01:5EDB), gra w aktach z obiektem $06
MUS_END_GOOD, MUS_END_CREDITS = 0x13, 0x0E     # zakonczenie (00:2608, 00:2708): oba w akcie $12 (end)
OBJ_EMERALD = 0x06
LEVEL_END = 0x12


def act_music(level: int, level_music: int, types, has_boss: bool) -> list[tuple[int, int]]:
    """Lista (numer muzyki SMS, rola) aktu; rola 0 = AF_MUS0, 1 = AF_MUS1 (najwyzej 4 pary - ACT_MUS_N).

    AF_MUS0: muzyka poziomu z naglowka (+$24; $FF = brak). AF_MUS1: muzyka bossa ($0B-$0D, wszystkie trzy numery) w akcie z bossem albo
    jingiel szmaragdu ($14) w akcie z obiektem $06. Akt zakonczenia ($12): $13 (dobre zakonczenie) w AF_MUS0 i $0E (napisy) w AF_MUS1.
    Boss i szmaragd w jednym akcie wymagalyby trzeciego pliku - blad (nie wystepuje w grze)."""
    mus: list[tuple[int, int]] = []
    if level == LEVEL_END:
        return [(MUS_END_GOOD, 0), (MUS_END_CREDITS, 1)]
    if level_music != 0xFF:
        mus.append((level_music, 0))
    emerald = OBJ_EMERALD in types
    if has_boss and emerald:
        raise ValueError("akt $%02X: boss i szmaragd w jednym akcie - brak miejsca na drugi plik AF_MUS1" % level)
    if has_boss:
        mus += [(n, 1) for n in MUS_BOSS]
    elif emerald:
        mus.append((MUS_EMERALD, 1))
    return mus
