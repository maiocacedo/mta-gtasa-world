-- luacheck: globals GtasaFreeroamData
-- Shared catalogs and constants for gtasa_freeroam Sandbox ModMenu (Lua 5.1.5)
GtasaFreeroamData = GtasaFreeroamData or {}
local M = GtasaFreeroamData

M.MAX_VEHICLES_PER_PLAYER = 3
M.RATE_LIMIT_MS = 250
M.MIN_VEHICLE_MODEL = 400
M.MAX_VEHICLE_MODEL = 611
M.MIN_GRAVITY = 0.001
M.MAX_GRAVITY = 0.05
M.DEFAULT_GRAVITY = 0.008
M.MIN_GAME_SPEED = 0.25
M.MAX_GAME_SPEED = 3.0
M.DEFAULT_GAME_SPEED = 1.0
M.MAX_MONEY_GRANT = 1000000

-- Invalid GTA:SA skin IDs that should not be set on players
M.INVALID_SKINS = {
    [3] = true, [4] = true, [5] = true, [6] = true, [8] = true,
    [42] = true, [65] = true, [74] = true, [86] = true, [119] = true,
    [149] = true, [208] = true, [273] = true, [289] = true,
}

M.VEHICLE_CATEGORIES = {
    "Todos",
    "Esportivos",
    "Muscle",
    "Sedans e SUVs",
    "Motos e Bikes",
    "Off-Road e Caminhoes",
    "Helicopteros",
    "Avioes",
    "Barcos",
    "Emergencia e Militar",
}

M.VEHICLES = {
    -- Esportivos
    { id = 411, name = "Infernus", cat = "Esportivos" },
    { id = 415, name = "Cheetah", cat = "Esportivos" },
    { id = 429, name = "Banshee", cat = "Esportivos" },
    { id = 451, name = "Turismo", cat = "Esportivos" },
    { id = 477, name = "ZR-350", cat = "Esportivos" },
    { id = 480, name = "Comet", cat = "Esportivos" },
    { id = 506, name = "Super GT", cat = "Esportivos" },
    { id = 541, name = "Bullet", cat = "Esportivos" },
    { id = 558, name = "Uranus", cat = "Esportivos" },
    { id = 559, name = "Jester", cat = "Esportivos" },
    { id = 560, name = "Sultan", cat = "Esportivos" },
    { id = 562, name = "Elegy", cat = "Esportivos" },
    { id = 565, name = "Flash", cat = "Esportivos" },
    { id = 587, name = "Euros", cat = "Esportivos" },
    { id = 602, name = "Alpha", cat = "Esportivos" },
    { id = 603, name = "Phoenix", cat = "Esportivos" },
    -- Muscle
    { id = 402, name = "Buffalo", cat = "Muscle" },
    { id = 412, name = "Voodoo", cat = "Muscle" },
    { id = 475, name = "Sabre", cat = "Muscle" },
    { id = 534, name = "Remington", cat = "Muscle" },
    { id = 535, name = "Slamvan", cat = "Muscle" },
    { id = 536, name = "Blade", cat = "Muscle" },
    { id = 567, name = "Savanna", cat = "Muscle" },
    { id = 575, name = "Broadway", cat = "Muscle" },
    { id = 576, name = "Tornado", cat = "Muscle" },
    { id = 439, name = "Stallion", cat = "Muscle" },
    -- Sedans e SUVs
    { id = 400, name = "Landstalker", cat = "Sedans e SUVs" },
    { id = 405, name = "Sentinel", cat = "Sedans e SUVs" },
    { id = 409, name = "Stretch (Limousine)", cat = "Sedans e SUVs" },
    { id = 420, name = "Taxi", cat = "Sedans e SUVs" },
    { id = 426, name = "Premier", cat = "Sedans e SUVs" },
    { id = 445, name = "Admiral", cat = "Sedans e SUVs" },
    { id = 492, name = "Greenwood", cat = "Sedans e SUVs" },
    { id = 507, name = "Elegant", cat = "Sedans e SUVs" },
    { id = 540, name = "Vincent", cat = "Sedans e SUVs" },
    { id = 561, name = "Stratum", cat = "Sedans e SUVs" },
    { id = 579, name = "Huntley", cat = "Sedans e SUVs" },
    { id = 580, name = "Stafford", cat = "Sedans e SUVs" },
    -- Motos e Bikes
    { id = 522, name = "NRG-500", cat = "Motos e Bikes" },
    { id = 461, name = "PCJ-600", cat = "Motos e Bikes" },
    { id = 468, name = "Sanchez", cat = "Motos e Bikes" },
    { id = 463, name = "Freeway", cat = "Motos e Bikes" },
    { id = 521, name = "FCR-900", cat = "Motos e Bikes" },
    { id = 581, name = "BF-400", cat = "Motos e Bikes" },
    { id = 462, name = "Faggio", cat = "Motos e Bikes" },
    { id = 471, name = "Quadbike", cat = "Motos e Bikes" },
    { id = 481, name = "BMX", cat = "Motos e Bikes" },
    { id = 510, name = "Mountain Bike", cat = "Motos e Bikes" },
    -- Off-Road e Caminhoes
    { id = 444, name = "Monster", cat = "Off-Road e Caminhoes" },
    { id = 556, name = "Monster A", cat = "Off-Road e Caminhoes" },
    { id = 495, name = "Sandking", cat = "Off-Road e Caminhoes" },
    { id = 489, name = "Rancher", cat = "Off-Road e Caminhoes" },
    { id = 500, name = "Mesa", cat = "Off-Road e Caminhoes" },
    { id = 424, name = "BF Injection", cat = "Off-Road e Caminhoes" },
    { id = 568, name = "Bandito", cat = "Off-Road e Caminhoes" },
    { id = 406, name = "Dumper", cat = "Off-Road e Caminhoes" },
    { id = 403, name = "Linerunner", cat = "Off-Road e Caminhoes" },
    { id = 515, name = "Roadtrain", cat = "Off-Road e Caminhoes" },
    { id = 431, name = "Bus", cat = "Off-Road e Caminhoes" },
    { id = 571, name = "Kart", cat = "Off-Road e Caminhoes" },
    { id = 539, name = "Vortex (Hovercraft)", cat = "Off-Road e Caminhoes" },
    -- Helicopteros
    { id = 487, name = "Maverick", cat = "Helicopteros" },
    { id = 497, name = "Police Maverick", cat = "Helicopteros" },
    { id = 425, name = "Hunter", cat = "Helicopteros" },
    { id = 447, name = "Seasparrow", cat = "Helicopteros" },
    { id = 469, name = "Sparrow", cat = "Helicopteros" },
    { id = 548, name = "Cargobob", cat = "Helicopteros" },
    { id = 417, name = "Leviathan", cat = "Helicopteros" },
    -- Avioes
    { id = 520, name = "Hydra", cat = "Avioes" },
    { id = 519, name = "Shamal", cat = "Avioes" },
    { id = 513, name = "Stuntplane", cat = "Avioes" },
    { id = 476, name = "Rustler", cat = "Avioes" },
    { id = 593, name = "Dodo", cat = "Avioes" },
    { id = 511, name = "Beagle", cat = "Avioes" },
    { id = 577, name = "AT-400", cat = "Avioes" },
    { id = 592, name = "Andromada", cat = "Avioes" },
    -- Barcos
    { id = 452, name = "Speeder", cat = "Barcos" },
    { id = 446, name = "Squalo", cat = "Barcos" },
    { id = 493, name = "Jetmax", cat = "Barcos" },
    { id = 473, name = "Dinghy", cat = "Barcos" },
    { id = 430, name = "Predator (Policia)", cat = "Barcos" },
    -- Emergencia e Militar
    { id = 596, name = "Police LS (LSPD)", cat = "Emergencia e Militar" },
    { id = 597, name = "Police SF (SFPD)", cat = "Emergencia e Militar" },
    { id = 598, name = "Police LV (LVPD)", cat = "Emergencia e Militar" },
    { id = 599, name = "Police Ranger", cat = "Emergencia e Militar" },
    { id = 523, name = "HPV1000 (Moto Policia)", cat = "Emergencia e Militar" },
    { id = 427, name = "Enforcer (SWAT)", cat = "Emergencia e Militar" },
    { id = 601, name = "S.W.A.T. Tank", cat = "Emergencia e Militar" },
    { id = 490, name = "FBI Rancher", cat = "Emergencia e Militar" },
    { id = 470, name = "Patriot (Exercito)", cat = "Emergencia e Militar" },
    { id = 433, name = "Barracks (Exercito)", cat = "Emergencia e Militar" },
    { id = 432, name = "Rhino (Tanque)", cat = "Emergencia e Militar" },
    { id = 416, name = "Ambulance", cat = "Emergencia e Militar" },
    { id = 407, name = "Firetruck", cat = "Emergencia e Militar" },
}

M.SKINS = {
    { id = 0, name = "CJ (Carl Johnson - Roupas Custom)" },
    { id = 270, name = "Sweet" },
    { id = 271, name = "Ryder" },
    { id = 269, name = "Big Smoke" },
    { id = 292, name = "Cesar Vialpando" },
    { id = 294, name = "Woozie" },
    { id = 1, name = "The Truth" },
    { id = 297, name = "Madd Dogg" },
    { id = 265, name = "Officer Tenpenny" },
    { id = 266, name = "Officer Pulaski" },
    { id = 267, name = "Officer Hernandez" },
    { id = 295, name = "Mike Toreno" },
    { id = 299, name = "Claude (GTA III)" },
    { id = 105, name = "Grove Street 1" },
    { id = 106, name = "Grove Street 2" },
    { id = 107, name = "Grove Street 3" },
    { id = 102, name = "Ballas 1" },
    { id = 103, name = "Ballas 2" },
    { id = 104, name = "Ballas 3" },
    { id = 108, name = "Vagos 1" },
    { id = 109, name = "Vagos 2" },
    { id = 110, name = "Vagos 3" },
    { id = 114, name = "Aztecas 1" },
    { id = 115, name = "Aztecas 2" },
    { id = 116, name = "Aztecas 3" },
    { id = 120, name = "Triad Boss" },
    { id = 124, name = "Mafia 1" },
    { id = 125, name = "Mafia 2" },
    { id = 126, name = "Mafia 3" },
    { id = 280, name = "Policial LSPD" },
    { id = 281, name = "Policial SFPD" },
    { id = 282, name = "Policial LVPD" },
    { id = 283, name = "Policial Ranger" },
    { id = 285, name = "SWAT" },
    { id = 286, name = "Agente FBI" },
    { id = 287, name = "Soldado Exercito" },
    { id = 274, name = "Paramedico" },
    { id = 277, name = "Bombeiro" },
    { id = 46, name = "Empresario" },
    { id = 56, name = "Civil Feminina 1" },
    { id = 93, name = "Civil Feminina 2" },
    { id = 193, name = "Civil Feminina 3" },
    { id = 217, name = "Staff / Admin" },
    { id = 264, name = "Palhaco" },
}

M.WEAPONS = {
    { id = 4, name = "Faca", ammo = 1 },
    { id = 5, name = "Taco de Baseball", ammo = 1 },
    { id = 8, name = "Katana", ammo = 1 },
    { id = 9, name = "Motosserra", ammo = 1 },
    { id = 22, name = "Pistola 9mm", ammo = 200 },
    { id = 23, name = "Pistola Silenciada", ammo = 200 },
    { id = 24, name = "Desert Eagle", ammo = 150 },
    { id = 25, name = "Shotgun", ammo = 100 },
    { id = 26, name = "Sawn-off Shotgun", ammo = 100 },
    { id = 27, name = "Combat Shotgun (SPAZ-12)", ammo = 120 },
    { id = 28, name = "Micro Uzi", ammo = 400 },
    { id = 29, name = "MP5", ammo = 400 },
    { id = 30, name = "AK-47", ammo = 400 },
    { id = 31, name = "M4", ammo = 500 },
    { id = 32, name = "Tec-9", ammo = 400 },
    { id = 33, name = "Country Rifle", ammo = 100 },
    { id = 34, name = "Sniper Rifle", ammo = 80 },
    { id = 35, name = "RPG (Lanca-Foguetes)", ammo = 30 },
    { id = 36, name = "HS Rocket (Teleguiado)", ammo = 30 },
    { id = 37, name = "Lanca-Chamas", ammo = 400 },
    { id = 38, name = "Minigun", ammo = 1000 },
    { id = 16, name = "Granadas", ammo = 30 },
    { id = 18, name = "Coquetel Molotov", ammo = 30 },
    { id = 39, name = "Satchel Charges (C4)", ammo = 30 },
    { id = 46, name = "Paraquedas", ammo = 1 },
}

M.WEAPONS_BY_ID = {}
for i = 1, #M.WEAPONS do
    M.WEAPONS_BY_ID[M.WEAPONS[i].id] = M.WEAPONS[i]
end

M.FULL_WEAPON_PACK = {
    { id = 8, ammo = 1 },
    { id = 24, ammo = 200 },
    { id = 27, ammo = 150 },
    { id = 29, ammo = 500 },
    { id = 31, ammo = 600 },
    { id = 34, ammo = 100 },
    { id = 35, ammo = 30 },
    { id = 16, ammo = 30 },
    { id = 46, ammo = 1 },
}

M.CJ_CLOTHES_ITEMS = {
    { id = "shirt_tank_white", name = "Camisa: Regata Branca", slot = 0, index = 0 },
    { id = "shirt_grove_green", name = "Camisa: Polo Verde Grove", slot = 0, index = 12 },
    { id = "shirt_hoodie_black", name = "Camisa: Moletom Preto", slot = 0, index = 23 },
    { id = "shirt_leather_jacket", name = "Camisa: Jaqueta de Couro", slot = 0, index = 31 },
    { id = "shirt_tuxedo", name = "Camisa: Terno Preto Luxo", slot = 0, index = 45 },
    { id = "shirt_remove", name = "Camisa: Remover (Sem Camisa)", slot = 0, remove = true },
    { id = "hair_cesar", name = "Cabelo: Corte Cesar", slot = 1, index = 0 },
    { id = "hair_afro", name = "Cabelo: Black Power / Afro", slot = 1, index = 3 },
    { id = "hair_cornrow", name = "Cabelo: Trancas Cornrow", slot = 1, index = 6 },
    { id = "hair_mohawk", name = "Cabelo: Moicano", slot = 1, index = 10 },
    { id = "legs_jeans", name = "Calca: Jeans Classico", slot = 2, index = 0 },
    { id = "legs_camo", name = "Calca: Camuflada", slot = 2, index = 7 },
    { id = "legs_track_green", name = "Calca: Moletom Verde", slot = 2, index = 14 },
    { id = "legs_suit_black", name = "Calca: Social Preta", slot = 2, index = 28 },
    { id = "shoes_sneakers", name = "Tenis: Esportivo Branco", slot = 3, index = 0 },
    { id = "shoes_high_black", name = "Tenis: Cano Alto Preto", slot = 3, index = 8 },
    { id = "shoes_boots", name = "Tenis: Bota Militar", slot = 3, index = 15 },
    { id = "chain_gold", name = "Corrente: Ouro Grosso", slot = 13, index = 5 },
    { id = "chain_remove", name = "Corrente: Remover", slot = 13, remove = true },
    { id = "watch_gold", name = "Relogio: Dourado Luxo", slot = 14, index = 4 },
    { id = "watch_remove", name = "Relogio: Remover", slot = 14, remove = true },
    { id = "glasses_shades", name = "Oculos: Escuros Aviador", slot = 15, index = 3 },
    { id = "glasses_remove", name = "Oculos: Remover", slot = 15, remove = true },
    { id = "hat_cap_green", name = "Chapeu: Bone Verde Grove", slot = 16, index = 8 },
    { id = "hat_bandana_green", name = "Chapeu: Bandana Verde", slot = 16, index = 20 },
    { id = "hat_cowboy", name = "Chapeu: Cowboy", slot = 16, index = 35 },
    { id = "hat_remove", name = "Chapeu: Remover", slot = 16, remove = true },
    { id = "special_cop", name = "Traje Especial: Policial", slot = 17, index = 3 },
    { id = "special_medic", name = "Traje Especial: Medico", slot = 17, index = 2 },
    { id = "special_remove", name = "Traje Especial: Remover", slot = 17, remove = true },
}

M.CJ_CLOTHES_BY_ID = {}
for i = 1, #M.CJ_CLOTHES_ITEMS do
    M.CJ_CLOTHES_BY_ID[M.CJ_CLOTHES_ITEMS[i].id] = M.CJ_CLOTHES_ITEMS[i]
end

M.TELEPORTS = {
    {
        id = "stunt_verdant_megaramp",
        name = "[STUNT] Megarampa Deserto (Topo - Verdant Meadows)",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
        deckZ = 77.27,
        rot = 90,
        awaitGround = true,
        pads = {
            { 368.0, 2504.0, 78.2 },
            { 368.0, 2511.5, 78.2 },
            { 368.0, 2496.5, 78.2 },
        },
    },
    {
        id = "stunt_santa_maria_park",
        name = "[STUNT] Parque Stunt Oceanico (Santa Maria LS)",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
        deckZ = 6.85,
        rot = 180,
        awaitGround = true,
        pads = {
            { 369.5, -2174.0, 7.8 },
            { 360.5, -2174.0, 7.8 },
            { 378.5, -2174.0, 7.8 },
        },
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "[STUNT] Sky Ramp Monte Chiliad (NRG/Infernus)",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
        deckZ = 482.72,
        rot = 270,
        awaitGround = true,
        pads = {
            { -2322.0, -1632.5, 483.7 },
            { -2322.0, -1625.0, 483.7 },
            { -2322.0, -1640.0, 483.7 },
        },
    },
    { id = "grove", name = "Grove Street (Casa do CJ - LS)", x = 2495.3, y = -1686.0, z = 13.8 },
    { id = "ls_airport", name = "Aeroporto de Los Santos", x = 1958.0, y = -2183.5, z = 13.8 },
    { id = "santa_maria", name = "Praia / Pier Santa Maria (LS)", x = 385.5, y = -2032.0, z = 8.0 },
    { id = "vinewood", name = "Letreiro de Vinewood (LS)", x = 1416.0, y = -808.0, z = 85.0 },
    { id = "pns_idlewood", name = "Pay 'n' Spray Idlewood (LS)", x = 2075.0, y = -1831.5, z = 13.6 },
    { id = "binco_ls", name = "Loja de Roupas Binco (LS)", x = 2244.5, y = -1661.0, z = 15.5 },
    { id = "ammu_ls", name = "Ammu-Nation Market (LS)", x = 1363.0, y = -1279.8, z = 13.6 },
    { id = "lspd", name = "Delegacia LSPD (LS)", x = 1545.0, y = -1675.6, z = 13.6 },
    { id = "mount_chiliad", name = "Topo do Mount Chiliad", x = -2315.0, y = -1637.0, z = 484.0 },
    { id = "sf_airport", name = "Aeroporto de San Fierro", x = -1545.0, y = -441.5, z = 6.2 },
    { id = "sf_garage", name = "Garagem Doherty (SF)", x = -2026.0, y = 156.5, z = 29.0 },
    { id = "sf_bridge", name = "Ponte Gant / Golden Gate (SF)", x = -2680.0, y = 1595.0, z = 66.0 },
    { id = "sf_center", name = "Centro de San Fierro", x = -1982.0, y = 883.0, z = 45.5 },
    { id = "bayside", name = "Bayside Marina", x = -2256.0, y = 2324.0, z = 5.0 },
    { id = "area_69", name = "Area 69 (Base Militar)", x = 213.0, y = 1866.0, z = 13.5 },
    { id = "verdant_meadows", name = "Aeroporto Abandonado (Deserto)", x = 405.0, y = 2536.0, z = 16.8 },
    { id = "sherman_dam", name = "Represa Sherman Dam", x = -691.0, y = 1899.0, z = 41.5 },
    { id = "lv_strip", name = "The Strip / Four Dragons (LV)", x = 2032.0, y = 1007.0, z = 11.0 },
    { id = "lv_airport", name = "Aeroporto de Las Venturas", x = 1677.0, y = 1612.0, z = 11.0 },
    { id = "lv_pirate", name = "Navio Pirata / Caligula's (LV)", x = 2127.0, y = 1682.0, z = 11.0 },
    { id = "fort_carson", name = "Fort Carson (Deserto)", x = -140.0, y = 1118.0, z = 20.0 },
    { id = "angel_pine", name = "Angel Pine (Interior)", x = -2162.0, y = -2385.0, z = 30.8 },
}

M.TELEPORTS_BY_ID = {}
for i = 1, #M.TELEPORTS do
    M.TELEPORTS_BY_ID[M.TELEPORTS[i].id] = M.TELEPORTS[i]
end

M.MAP_POI_CATEGORIES = {
    { id = "pay_n_spray", label = "Pay 'n' Spray", tag = "P", r = 255, g = 135, b = 45 },
    { id = "ammu_nation", label = "Ammu-Nation", tag = "A", r = 240, g = 75, b = 75 },
    { id = "clothes", label = "Roupas CJ", tag = "R", r = 195, g = 115, b = 255 },
    { id = "restaurant", label = "Fast-Food", tag = "F", r = 255, g = 210, b = 60 },
    { id = "safehouse", label = "Safehouses", tag = "S", r = 75, g = 230, b = 105 },
    { id = "hospital", label = "Hospitais", tag = "H", r = 255, g = 115, b = 155 },
    { id = "police_station", label = "Delegacias", tag = "D", r = 75, g = 160, b = 255 },
    { id = "stunt", label = "Arenas Stunt", tag = "T", r = 255, g = 165, b = 30 },
}

M.MAP_POI_CATEGORY_BY_ID = {}
for i = 1, #M.MAP_POI_CATEGORIES do
    local cat = M.MAP_POI_CATEGORIES[i]
    M.MAP_POI_CATEGORY_BY_ID[cat.id] = cat
end

M.FALLBACK_MAP_POIS = {
    {
        id = "stunt_verdant_megaramp",
        name = "Megarampa Deserto (Verdant Meadows)",
        category = "stunt",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
    },
    {
        id = "stunt_santa_maria_park",
        name = "Parque Stunt Oceanico (Santa Maria LS)",
        category = "stunt",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "Sky Ramp Monte Chiliad",
        category = "stunt",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
    },
    {
        id = "safehouse_ls",
        name = "Grove Street CJ House (LS)",
        category = "safehouse",
        x = 2495.3,
        y = -1690.7,
        z = 14.8,
    },
    {
        id = "pns_idlewood",
        name = "Pay 'n' Spray Idlewood",
        category = "pay_n_spray",
        x = 2063.4,
        y = -1831.5,
        z = 13.5,
    },
    {
        id = "ammu_ls",
        name = "Ammu-Nation Market (LS)",
        category = "ammu_nation",
        x = 1368.3,
        y = -1279.8,
        z = 13.5,
    },
    {
        id = "binco_ls",
        name = "Binco Ganton (LS)",
        category = "clothes",
        x = 2244.5,
        y = -1665.4,
        z = 15.5,
    },
    {
        id = "burgershot_ls",
        name = "Burger Shot Temple (LS)",
        category = "restaurant",
        x = 1199.2,
        y = -918.1,
        z = 43.1,
    },
    {
        id = "ls_all_saints",
        name = "All Saints General Hospital",
        category = "hospital",
        x = 1178.7,
        y = -1323.8,
        z = 14.1,
    },
    {
        id = "lspd_pershing",
        name = "LSPD Pershing Square",
        category = "police_station",
        x = 1552.5,
        y = -1675.6,
        z = 16.2,
    },
}

M.WEATHER_PRESETS = {
    { id = 0, name = "0 - Ensolarado (LS)" },
    { id = 1, name = "1 - Sol com Nuvens" },
    { id = 4, name = "4 - Nublado" },
    { id = 7, name = "7 - Muito Nublado" },
    { id = 8, name = "8 - Tempestade / Chuva Forte" },
    { id = 9, name = "9 - Neblina Densa (SF)" },
    { id = 11, name = "11 - Calor Intenso (LV)" },
    { id = 16, name = "16 - Chuva Leve" },
    { id = 19, name = "19 - Tempestade de Areia" },
}

M.TIME_PRESETS = {
    { label = "Manha (07:00)", hour = 7, minute = 0 },
    { label = "Meio-dia (12:00)", hour = 12, minute = 0 },
    { label = "Por do Sol (18:30)", hour = 18, minute = 30 },
    { label = "Noite (23:00)", hour = 23, minute = 0 },
}

M.GRAVITY_PRESETS = {
    { label = "Lua (0.002)", value = 0.002 },
    { label = "Baixa (0.004)", value = 0.004 },
    { label = "Normal (0.008)", value = 0.008 },
    { label = "Pesada (0.016)", value = 0.016 },
}

M.SPEED_PRESETS = {
    { label = "Camera Lenta (0.5x)", value = 0.5 },
    { label = "Normal (1.0x)", value = 1.0 },
    { label = "Rapido (1.5x)", value = 1.5 },
    { label = "Turbo (2.0x)", value = 2.0 },
}

M.ALLOWED_CONFIG_KEYS = {
    traffic_density = true,
    ped_density = true,
    friendly_fire = true,
    keep_weapons_on_wasted = true,
    enable_army_rhino = true,
    minute_duration_ms = true,
    angry_ped_chance = true,
    angry_driver_chance = true,
    robbery_cooldown_sec = true,
    armed_ped_chance = true,
}

return M
