-- luacheck: globals GtasaWorldData
GtasaWorldData = GtasaWorldData or {}
local M = GtasaWorldData

M.PAY_N_SPRAY_COST = 100
M.HOSPITAL_FEE = 100
M.INTERIOR_COOLDOWN_MS = 1500
M.COUNTER_MAX_DIST = 6.0
M.ROBBERY_AIM_MAX_DIST = 10.0

M.FIREARM_WEAPONS = {
    [22] = true,
    [23] = true,
    [24] = true,
    [25] = true,
    [26] = true,
    [27] = true,
    [28] = true,
    [29] = true,
    [30] = true,
    [31] = true,
    [32] = true,
    [33] = true,
    [34] = true,
    [35] = true,
    [36] = true,
    [37] = true,
    [38] = true,
}

function M.isFirearmWeapon(weaponId)
    local id = tonumber(weaponId)
    if not id or math.floor(id) ~= id then
        return false
    end
    return rawget(M.FIREARM_WEAPONS, id) == true
end

M.HOSPITALS = {
    {
        id = "ls_all_saints",
        name = "All Saints General Hospital",
        region = "LS",
        x = 1178.7,
        y = -1323.8,
        z = 14.1,
        rot = 270,
    },
    {
        id = "ls_county_general",
        name = "County General Hospital",
        region = "LS",
        x = 2029.6,
        y = -1406.5,
        z = 17.2,
        rot = 180,
    },
    {
        id = "sf_medical",
        name = "San Fierro Medical Center",
        region = "SF",
        x = -2655.1,
        y = 639.0,
        z = 14.5,
        rot = 180,
    },
    {
        id = "lv_hospital",
        name = "Las Venturas Hospital",
        region = "LV",
        x = 1607.3,
        y = 1818.9,
        z = 10.8,
        rot = 0,
    },
    {
        id = "angel_pine_medical",
        name = "Angel Pine Medical Center",
        region = "COUNTRYSIDE",
        x = -2201.1,
        y = -2307.9,
        z = 30.6,
        rot = 320,
    },
    {
        id = "fort_carson_medical",
        name = "Fort Carson Medical Center",
        region = "COUNTRYSIDE",
        x = -320.2,
        y = 1055.9,
        z = 19.7,
        rot = 0,
    },
}

M.POLICE_STATIONS = {
    {
        id = "lspd_pershing",
        name = "LSPD Pershing Square",
        region = "LS",
        x = 1552.5,
        y = -1675.6,
        z = 16.2,
        rot = 90,
    },
    {
        id = "sfpd_downtown",
        name = "SFPD Downtown",
        region = "SF",
        x = -1605.6,
        y = 711.9,
        z = 13.9,
        rot = 0,
    },
    {
        id = "lvpd_roca",
        name = "LVPD Roca Escalante",
        region = "LV",
        x = 2290.1,
        y = 2428.5,
        z = 10.8,
        rot = 180,
    },
    {
        id = "dillimore_sheriff",
        name = "Dillimore Sheriff Department",
        region = "COUNTRYSIDE",
        x = 627.5,
        y = -571.8,
        z = 17.6,
        rot = 0,
    },
    {
        id = "angel_pine_sheriff",
        name = "Angel Pine Sheriff Station",
        region = "COUNTRYSIDE",
        x = -2162.2,
        y = -2385.9,
        z = 30.6,
        rot = 320,
    },
}

M.PAY_N_SPRAYS = {
    { id = "pns_idlewood", name = "Pay 'n' Spray Idlewood", region = "LS", x = 2063.4, y = -1831.5, z = 13.5 },
    { id = "pns_temple", name = "Pay 'n' Spray Temple", region = "LS", x = 1025.0, y = -1024.3, z = 32.1 },
    { id = "pns_santa_maria", name = "Pay 'n' Spray Santa Maria", region = "LS", x = 487.5, y = -1740.0, z = 11.1 },
    { id = "pns_sf", name = "Pay 'n' Spray San Fierro", region = "SF", x = -1904.4, y = 284.4, z = 41.0 },
    { id = "pns_lv", name = "Pay 'n' Spray Las Venturas", region = "LV", x = 1975.8, y = 2162.4, z = 11.1 },
    {
        id = "pns_fort_carson",
        name = "Pay 'n' Spray Fort Carson",
        region = "COUNTRYSIDE",
        x = -99.8,
        y = 1118.4,
        z = 19.7,
    },
}

M.PAY_N_SPRAY_COLORS = {
    { 220, 40, 40 },
    { 35, 110, 220 },
    { 40, 175, 70 },
    { 235, 200, 35 },
    { 235, 235, 235 },
    { 30, 30, 35 },
    { 170, 50, 180 },
    { 230, 115, 30 },
}

M.INTERIORS = {
    -- Ammu-Nation (shared dimension = 0)
    {
        id = "ammu_ls",
        name = "Ammu-Nation Market (LS)",
        category = "ammu_nation",
        region = "LS",
        interior = 1,
        dimension = 0,
        enter = { x = 1368.3, y = -1279.8, z = 13.5, rot = 90 },
        returnPos = { x = 1365.5, y = -1279.8, z = 13.5, rot = 90 },
        exit = { x = 285.8, y = -41.5, z = 1001.5, rot = 0 },
        counter = { x = 295.6, y = -38.1, z = 1001.5 },
        clerk = { x = 295.6, y = -40.3, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_sf",
        name = "Ammu-Nation Downtown (SF)",
        category = "ammu_nation",
        region = "SF",
        interior = 4,
        dimension = 0,
        enter = { x = -2625.8, y = 208.3, z = 4.6, rot = 0 },
        returnPos = { x = -2625.8, y = 211.0, z = 4.6, rot = 0 },
        exit = { x = 285.8, y = -85.4, z = 1001.5, rot = 0 },
        counter = { x = 296.5, y = -80.4, z = 1001.5 },
        clerk = { x = 296.5, y = -82.5, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_lv",
        name = "Ammu-Nation Come-A-Lot (LV)",
        category = "ammu_nation",
        region = "LV",
        interior = 6,
        dimension = 0,
        enter = { x = 2159.5, y = 943.2, z = 10.8, rot = 90 },
        returnPos = { x = 2156.5, y = 943.2, z = 10.8, rot = 90 },
        exit = { x = 296.9, y = -108.1, z = 1001.5, rot = 0 },
        counter = { x = 291.5, y = -106.2, z = 1001.5 },
        clerk = { x = 291.5, y = -108.1, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },

    -- Fast-Food Restaurants (shared dimension = 0)
    {
        id = "burgershot_ls",
        name = "Burger Shot Temple (LS)",
        category = "restaurant",
        region = "LS",
        interior = 10,
        dimension = 0,
        enter = { x = 1199.2, y = -918.1, z = 43.1, rot = 180 },
        returnPos = { x = 1199.2, y = -921.0, z = 43.1, rot = 180 },
        exit = { x = 363.4, y = -74.6, z = 1001.5, rot = 0 },
        counter = { x = 376.5, y = -67.4, z = 1001.5 },
        clerk = { x = 376.5, y = -65.8, z = 1001.5, rot = 180, skin = 205 },
    },
    {
        id = "cluckinbell_ls",
        name = "Cluckin' Bell Willowfield (LS)",
        category = "restaurant",
        region = "LS",
        interior = 9,
        dimension = 0,
        enter = { x = 2397.8, y = -1898.6, z = 13.5, rot = 0 },
        returnPos = { x = 2397.8, y = -1895.6, z = 13.5, rot = 0 },
        exit = { x = 365.7, y = -11.6, z = 1001.8, rot = 0 },
        counter = { x = 369.6, y = -6.0, z = 1001.8 },
        clerk = { x = 369.6, y = -4.5, z = 1001.8, rot = 180, skin = 167 },
    },
    {
        id = "pizza_ls",
        name = "Well Stacked Pizza Idlewood (LS)",
        category = "restaurant",
        region = "LS",
        interior = 5,
        dimension = 0,
        enter = { x = 2105.3, y = -1806.5, z = 13.5, rot = 90 },
        returnPos = { x = 2102.3, y = -1806.5, z = 13.5, rot = 90 },
        exit = { x = 372.3, y = -133.5, z = 1001.5, rot = 0 },
        counter = { x = 375.5, y = -119.5, z = 1001.5 },
        clerk = { x = 375.5, y = -117.3, z = 1001.5, rot = 180, skin = 155 },
    },
    {
        id = "burgershot_sf",
        name = "Burger Shot Garcia (SF)",
        category = "restaurant",
        region = "SF",
        interior = 10,
        dimension = 0,
        enter = { x = -2336.9, y = -166.7, z = 35.5, rot = 270 },
        returnPos = { x = -2333.9, y = -166.7, z = 35.5, rot = 270 },
        exit = { x = 363.4, y = -74.6, z = 1001.5, rot = 0 },
        counter = { x = 376.5, y = -67.4, z = 1001.5 },
        clerk = { x = 376.5, y = -65.8, z = 1001.5, rot = 180, skin = 205 },
    },
    {
        id = "cluckinbell_lv",
        name = "Cluckin' Bell Strip (LV)",
        category = "restaurant",
        region = "LV",
        interior = 9,
        dimension = 0,
        enter = { x = 2393.2, y = 2041.6, z = 10.8, rot = 0 },
        returnPos = { x = 2393.2, y = 2044.6, z = 10.8, rot = 0 },
        exit = { x = 365.7, y = -11.6, z = 1001.8, rot = 0 },
        counter = { x = 369.6, y = -6.0, z = 1001.8 },
        clerk = { x = 369.6, y = -4.5, z = 1001.8, rot = 180, skin = 167 },
    },

    -- Safehouses (shared dimension = 0)
    {
        id = "safehouse_ls",
        name = "Grove Street CJ House (LS)",
        category = "safehouse",
        region = "LS",
        interior = 3,
        dimension = 0,
        enter = { x = 2495.3, y = -1690.7, z = 14.8, rot = 0 },
        returnPos = { x = 2495.3, y = -1687.7, z = 13.5, rot = 0 },
        exit = { x = 2496.0, y = -1692.1, z = 1014.7, rot = 180 },
        savePoint = { x = 2495.4, y = -1709.0, z = 1014.7 },
        wardrobe = { x = 2499.0, y = -1704.0, z = 1014.7 },
    },
    {
        id = "safehouse_sf",
        name = "Safehouse Doherty (SF)",
        category = "safehouse",
        region = "SF",
        interior = 8,
        dimension = 0,
        enter = { x = -2455.3, y = -135.9, z = 26.1, rot = 90 },
        returnPos = { x = -2452.3, y = -135.9, z = 26.1, rot = 90 },
        exit = { x = 2365.2, y = -1135.5, z = 1050.9, rot = 0 },
        savePoint = { x = 2366.5, y = -1126.5, z = 1050.9 },
        wardrobe = { x = 2361.5, y = -1127.0, z = 1050.9 },
    },
    {
        id = "safehouse_lv",
        name = "Safehouse Redsands (LV)",
        category = "safehouse",
        region = "LV",
        interior = 12,
        dimension = 0,
        enter = { x = 1968.7, y = 1623.1, z = 12.8, rot = 270 },
        returnPos = { x = 1971.7, y = 1623.1, z = 12.8, rot = 270 },
        exit = { x = 2324.4, y = -1149.5, z = 1050.7, rot = 0 },
        savePoint = { x = 2320.0, y = -1142.0, z = 1050.7 },
        wardrobe = { x = 2316.5, y = -1143.0, z = 1050.7 },
    },
}

M.INTERIORS_BY_ID = {}
for i = 1, #M.INTERIORS do
    local entry = M.INTERIORS[i]
    M.INTERIORS_BY_ID[entry.id] = entry
end

M.AMMU_CATALOG = {
    { id = "pistol_9mm", name = "Pistola 9mm", weapon = 22, ammo = 68, price = 200 },
    { id = "deagle", name = "Desert Eagle", weapon = 24, ammo = 35, price = 800 },
    { id = "shotgun", name = "Shotgun", weapon = 25, ammo = 25, price = 600 },
    { id = "mp5", name = "MP5", weapon = 29, ammo = 120, price = 1200 },
    { id = "ak47", name = "AK-47", weapon = 30, ammo = 120, price = 2200 },
    { id = "m4", name = "M4", weapon = 31, ammo = 150, price = 2800 },
    { id = "sniper", name = "Sniper Rifle", weapon = 34, ammo = 20, price = 3500 },
    { id = "armor", name = "Colete Balistico", armor = 100, price = 400 },
}

M.AMMU_BY_ID = {}
for i = 1, #M.AMMU_CATALOG do
    local item = M.AMMU_CATALOG[i]
    M.AMMU_BY_ID[item.id] = item
end

M.FOOD_CATALOG = {
    { id = "small_meal", name = "Combo Pequeno (+25 HP)", heal = 25, price = 5 },
    { id = "medium_meal", name = "Combo Medio (+50 HP)", heal = 50, price = 10 },
    { id = "large_meal", name = "Combo Grande (+100 HP)", heal = 100, price = 20 },
}

M.FOOD_BY_ID = {}
for i = 1, #M.FOOD_CATALOG do
    local item = M.FOOD_CATALOG[i]
    M.FOOD_BY_ID[item.id] = item
end

M.SAFEHOUSE_SKINS = { 0, 7, 14, 19, 28, 46, 56, 105, 106, 107, 170, 299 }
M.SAFEHOUSE_SKINS_SET = {}
for i = 1, #M.SAFEHOUSE_SKINS do
    M.SAFEHOUSE_SKINS_SET[M.SAFEHOUSE_SKINS[i]] = true
end

M.EMERGENCY_VEHICLES = {
    [407] = true, -- Firetruck
    [416] = true, -- Ambulance
    [427] = true, -- Enforcer
    [432] = true, -- Rhino
    [433] = true, -- Barracks
    [470] = true, -- Patriot
    [490] = true, -- FBI Rancher
    [523] = true, -- HPV1000
    [528] = true, -- FBI Truck
    [544] = true, -- Firetruck LA
    [596] = true, -- LSPD
    [597] = true, -- SFPD
    [598] = true, -- LVPD
    [599] = true, -- Police Ranger
    [601] = true, -- SWAT
}

M.PARKED_VEHICLES = {
    {
        id = "grove_greenwood",
        name = "Greenwood (Grove Street)",
        model = 492,
        x = 2499.0,
        y = -1683.5,
        z = 13.4,
        rz = 90,
        region = "LS",
    },
    {
        id = "grove_bmx",
        name = "BMX (Grove Street)",
        model = 481,
        x = 2489.5,
        y = -1671.5,
        z = 13.3,
        rz = 180,
        region = "LS",
    },
    {
        id = "grove_savanna",
        name = "Savanna (Grove Street)",
        model = 567,
        x = 2472.5,
        y = -1690.5,
        z = 13.5,
        rz = 0,
        region = "LS",
    },
    {
        id = "santamaria_banshee",
        name = "Banshee (Santa Maria)",
        model = 429,
        x = 385.5,
        y = -2032.0,
        z = 7.8,
        rz = 0,
        region = "LS",
    },
    {
        id = "santamaria_nrg",
        name = "NRG-500 (Santa Maria)",
        model = 522,
        x = 420.0,
        y = -1768.0,
        z = 5.5,
        rz = 90,
        region = "LS",
    },
    {
        id = "ls_airport_sultan",
        name = "Sultan (LS Airport)",
        model = 560,
        x = 1960.5,
        y = -2183.0,
        z = 13.5,
        rz = 0,
        region = "LS",
    },
    {
        id = "ls_airport_maverick",
        name = "Maverick (LS Airport)",
        model = 487,
        x = 1765.0,
        y = -2286.0,
        z = 26.8,
        rz = 270,
        region = "LS",
    },
    {
        id = "lspd_cruiser",
        name = "LSPD Cruiser (Pershing)",
        model = 596,
        x = 1568.5,
        y = -1694.5,
        z = 5.9,
        rz = 180,
        region = "LS",
    },
    {
        id = "sf_airport_bullet",
        name = "Bullet (SF Airport)",
        model = 541,
        x = -1545.0,
        y = -441.5,
        z = 6.0,
        rz = 45,
        region = "SF",
    },
    {
        id = "sfpd_cruiser",
        name = "SFPD Cruiser (Downtown)",
        model = 597,
        x = -1605.0,
        y = 749.0,
        z = -5.2,
        rz = 90,
        region = "SF",
    },
    {
        id = "lv_airport_infernus",
        name = "Infernus (LV Airport)",
        model = 411,
        x = 1677.0,
        y = 1612.0,
        z = 10.8,
        rz = 180,
        region = "LV",
    },
    {
        id = "lvpd_cruiser",
        name = "LVPD Cruiser (Roca)",
        model = 598,
        x = 2282.0,
        y = 2443.0,
        z = 3.3,
        rz = 0,
        region = "LV",
    },
}

M.WEATHER_BY_REGION = {
    LS = { 0, 1, 2, 3, 4, 5, 6, 7 },
    SF = { 5, 6, 7, 8, 9, 12, 15 },
    LV = { 10, 11, 17, 18, 19 },
    COUNTRYSIDE = { 0, 1, 4, 7, 8, 12, 16 },
}

return M
