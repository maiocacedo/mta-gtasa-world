-- luacheck: globals GtasaWorldData getWorldMapPOIs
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
    {
        id = "pns_idlewood",
        name = "Pay 'n' Spray Idlewood",
        region = "LS",
        garageId = 8,
        x = 2063.4,
        y = -1831.5,
        z = 13.5,
    },
    {
        id = "pns_temple",
        name = "Pay 'n' Spray Temple",
        region = "LS",
        garageId = 11,
        x = 1025.0,
        y = -1024.3,
        z = 32.1,
    },
    {
        id = "pns_santa_maria",
        name = "Pay 'n' Spray Santa Maria",
        region = "LS",
        garageId = 12,
        x = 487.5,
        y = -1740.0,
        z = 11.1,
    },
    {
        id = "pns_sf",
        name = "Pay 'n' Spray San Fierro",
        region = "SF",
        garageId = 19,
        x = -1904.4,
        y = 284.4,
        z = 41.0,
    },
    {
        id = "pns_lv",
        name = "Pay 'n' Spray Las Venturas",
        region = "LV",
        garageId = 36,
        x = 1975.8,
        y = 2162.4,
        z = 11.1,
    },
    {
        id = "pns_el_quebrados",
        name = "Pay 'n' Spray El Quebrados",
        region = "COUNTRYSIDE",
        garageId = 40,
        x = -1420.5,
        y = 2584.2,
        z = 55.8,
    },
    {
        id = "pns_fort_carson",
        name = "Pay 'n' Spray Fort Carson",
        region = "COUNTRYSIDE",
        garageId = 41,
        x = -99.8,
        y = 1118.4,
        z = 19.7,
    },
}

M.EXTRA_OPEN_GARAGES = { 24 }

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
    {
        id = "ammu_willowfield",
        name = "Ammu-Nation Willowfield (LS)",
        category = "ammu_nation",
        region = "LS",
        interior = 6,
        dimension = 0,
        enter = { x = 2400.5, y = -1981.5, z = 13.5, rot = 0 },
        returnPos = { x = 2400.5, y = -1978.5, z = 13.5, rot = 0 },
        exit = { x = 296.9, y = -108.1, z = 1001.5, rot = 0 },
        counter = { x = 291.5, y = -106.2, z = 1001.5 },
        clerk = { x = 291.5, y = -108.1, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_blueberry",
        name = "Ammu-Nation Blueberry (Countryside)",
        category = "ammu_nation",
        region = "COUNTRYSIDE",
        interior = 4,
        dimension = 0,
        enter = { x = 242.7, y = -178.5, z = 1.6, rot = 180 },
        returnPos = { x = 242.7, y = -181.5, z = 1.6, rot = 180 },
        exit = { x = 285.8, y = -85.4, z = 1001.5, rot = 0 },
        counter = { x = 296.5, y = -80.4, z = 1001.5 },
        clerk = { x = 296.5, y = -82.5, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_palomino",
        name = "Ammu-Nation Palomino Creek (Countryside)",
        category = "ammu_nation",
        region = "COUNTRYSIDE",
        interior = 4,
        dimension = 0,
        enter = { x = 2333.4, y = 61.5, z = 26.7, rot = 90 },
        returnPos = { x = 2330.4, y = 61.5, z = 26.7, rot = 90 },
        exit = { x = 285.8, y = -85.4, z = 1001.5, rot = 0 },
        counter = { x = 296.5, y = -80.4, z = 1001.5 },
        clerk = { x = 296.5, y = -82.5, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_fort_carson",
        name = "Ammu-Nation Fort Carson (Countryside)",
        category = "ammu_nation",
        region = "COUNTRYSIDE",
        interior = 6,
        dimension = 0,
        enter = { x = -315.7, y = 829.9, z = 14.4, rot = 270 },
        returnPos = { x = -312.7, y = 829.9, z = 14.4, rot = 270 },
        exit = { x = 296.9, y = -108.1, z = 1001.5, rot = 0 },
        counter = { x = 291.5, y = -106.2, z = 1001.5 },
        clerk = { x = 291.5, y = -108.1, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_angel_pine",
        name = "Ammu-Nation Angel Pine (Countryside)",
        category = "ammu_nation",
        region = "COUNTRYSIDE",
        interior = 6,
        dimension = 0,
        enter = { x = -2093.5, y = -2464.8, z = 30.6, rot = 270 },
        returnPos = { x = -2090.5, y = -2464.8, z = 30.6, rot = 270 },
        exit = { x = 296.9, y = -108.1, z = 1001.5, rot = 0 },
        counter = { x = 291.5, y = -106.2, z = 1001.5 },
        clerk = { x = 291.5, y = -108.1, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },
    {
        id = "ammu_lv_strip",
        name = "Ammu-Nation Old Venturas Strip (LV)",
        category = "ammu_nation",
        region = "LV",
        interior = 4,
        dimension = 0,
        enter = { x = 2539.0, y = 2083.6, z = 10.8, rot = 90 },
        returnPos = { x = 2536.0, y = 2083.6, z = 10.8, rot = 90 },
        exit = { x = 285.8, y = -85.4, z = 1001.5, rot = 0 },
        counter = { x = 296.5, y = -80.4, z = 1001.5 },
        clerk = { x = 296.5, y = -82.5, z = 1001.5, rot = 0, skin = 179, weapon = 25 },
    },

    -- Clothing Stores (CJ Skin 0, shared dimension = 0)
    {
        id = "binco_ls",
        name = "Binco Ganton (LS)",
        category = "clothes",
        region = "LS",
        interior = 15,
        dimension = 0,
        enter = { x = 2244.5, y = -1665.4, z = 15.5, rot = 0 },
        returnPos = { x = 2244.5, y = -1662.4, z = 15.5, rot = 0 },
        exit = { x = 207.7, y = -111.4, z = 1005.1, rot = 0 },
        counter = { x = 207.0, y = -101.0, z = 1005.2 },
    },
    {
        id = "binco_sf",
        name = "Binco Juniper Hollow (SF)",
        category = "clothes",
        region = "SF",
        interior = 15,
        dimension = 0,
        enter = { x = -2375.3, y = 910.3, z = 45.4, rot = 270 },
        returnPos = { x = -2372.3, y = 910.3, z = 45.4, rot = 270 },
        exit = { x = 207.7, y = -111.4, z = 1005.1, rot = 0 },
        counter = { x = 207.0, y = -101.0, z = 1005.2 },
    },
    {
        id = "binco_lv",
        name = "Binco Old Venturas (LV)",
        category = "clothes",
        region = "LV",
        interior = 15,
        dimension = 0,
        enter = { x = 2102.7, y = 2257.5, z = 11.0, rot = 90 },
        returnPos = { x = 2099.7, y = 2257.5, z = 11.0, rot = 90 },
        exit = { x = 207.7, y = -111.4, z = 1005.1, rot = 0 },
        counter = { x = 207.0, y = -101.0, z = 1005.2 },
    },
    {
        id = "suburban_ls",
        name = "Sub Urban Jefferson (LS)",
        category = "clothes",
        region = "LS",
        interior = 1,
        dimension = 0,
        enter = { x = 2112.7, y = -1211.7, z = 24.0, rot = 180 },
        returnPos = { x = 2112.7, y = -1214.7, z = 24.0, rot = 180 },
        exit = { x = 203.8, y = -49.9, z = 1001.8, rot = 0 },
        counter = { x = 204.3, y = -44.2, z = 1001.8 },
    },
    {
        id = "suburban_sf",
        name = "Sub Urban Hashbury (SF)",
        category = "clothes",
        region = "SF",
        interior = 1,
        dimension = 0,
        enter = { x = -2492.0, y = -29.1, z = 25.8, rot = 270 },
        returnPos = { x = -2489.0, y = -29.1, z = 25.8, rot = 270 },
        exit = { x = 203.8, y = -49.9, z = 1001.8, rot = 0 },
        counter = { x = 204.3, y = -44.2, z = 1001.8 },
    },
    {
        id = "suburban_lv",
        name = "Sub Urban Creek (LV)",
        category = "clothes",
        region = "LV",
        interior = 1,
        dimension = 0,
        enter = { x = 2779.1, y = 2453.5, z = 11.1, rot = 180 },
        returnPos = { x = 2779.1, y = 2450.5, z = 11.1, rot = 180 },
        exit = { x = 203.8, y = -49.9, z = 1001.8, rot = 0 },
        counter = { x = 204.3, y = -44.2, z = 1001.8 },
    },
    {
        id = "prolaps_ls",
        name = "ProLaps Rodeo (LS)",
        category = "clothes",
        region = "LS",
        interior = 3,
        dimension = 0,
        enter = { x = 499.6, y = -1360.4, z = 16.4, rot = 0 },
        returnPos = { x = 497.0, y = -1357.5, z = 16.4, rot = 0 },
        exit = { x = 207.1, y = -139.8, z = 1003.5, rot = 0 },
        counter = { x = 206.5, y = -129.0, z = 1003.5 },
    },
    {
        id = "prolaps_lv",
        name = "ProLaps Creek (LV)",
        category = "clothes",
        region = "LV",
        interior = 3,
        dimension = 0,
        enter = { x = 2825.7, y = 2407.4, z = 11.1, rot = 180 },
        returnPos = { x = 2825.7, y = 2404.4, z = 11.1, rot = 180 },
        exit = { x = 207.1, y = -139.8, z = 1003.5, rot = 0 },
        counter = { x = 206.5, y = -129.0, z = 1003.5 },
    },
    {
        id = "zip_ls",
        name = "ZIP Downtown (LS)",
        category = "clothes",
        region = "LS",
        interior = 18,
        dimension = 0,
        enter = { x = 1456.8, y = -1138.0, z = 24.3, rot = 180 },
        returnPos = { x = 1456.8, y = -1141.0, z = 24.3, rot = 180 },
        exit = { x = 161.4, y = -96.7, z = 1001.8, rot = 0 },
        counter = { x = 161.4, y = -84.0, z = 1001.8 },
    },
    {
        id = "zip_sf",
        name = "ZIP Downtown (SF)",
        category = "clothes",
        region = "SF",
        interior = 18,
        dimension = 0,
        enter = { x = -1883.2, y = 865.5, z = 35.3, rot = 270 },
        returnPos = { x = -1880.2, y = 865.5, z = 35.3, rot = 270 },
        exit = { x = 161.4, y = -96.7, z = 1001.8, rot = 0 },
        counter = { x = 161.4, y = -84.0, z = 1001.8 },
    },
    {
        id = "zip_lv",
        name = "ZIP Emerald Isle (LV)",
        category = "clothes",
        region = "LV",
        interior = 18,
        dimension = 0,
        enter = { x = 2090.6, y = 2224.2, z = 11.1, rot = 90 },
        returnPos = { x = 2087.6, y = 2224.2, z = 11.1, rot = 90 },
        exit = { x = 161.4, y = -96.7, z = 1001.8, rot = 0 },
        counter = { x = 161.4, y = -84.0, z = 1001.8 },
    },
    {
        id = "victim_ls",
        name = "Victim Rodeo (LS)",
        category = "clothes",
        region = "LS",
        interior = 5,
        dimension = 0,
        enter = { x = 461.2, y = -1500.0, z = 31.2, rot = 270 },
        returnPos = { x = 464.0, y = -1500.0, z = 31.2, rot = 270 },
        exit = { x = 227.3, y = -7.4, z = 1002.2, rot = 90 },
        counter = { x = 206.8, y = -8.3, z = 1001.2 },
    },
    {
        id = "victim_sf",
        name = "Victim Financial (SF)",
        category = "clothes",
        region = "SF",
        interior = 5,
        dimension = 0,
        enter = { x = -1694.8, y = 951.6, z = 25.3, rot = 270 },
        returnPos = { x = -1691.8, y = 951.6, z = 25.3, rot = 270 },
        exit = { x = 227.3, y = -7.4, z = 1002.2, rot = 90 },
        counter = { x = 206.8, y = -8.3, z = 1001.2 },
    },
    {
        id = "victim_lv",
        name = "Victim Creek (LV)",
        category = "clothes",
        region = "LV",
        interior = 5,
        dimension = 0,
        enter = { x = 2802.3, y = 2430.6, z = 11.1, rot = 180 },
        returnPos = { x = 2802.3, y = 2427.6, z = 11.1, rot = 180 },
        exit = { x = 227.3, y = -7.4, z = 1002.2, rot = 90 },
        counter = { x = 206.8, y = -8.3, z = 1001.2 },
    },
    {
        id = "didier_ls",
        name = "Didier Sachs Rodeo (LS)",
        category = "clothes",
        region = "LS",
        interior = 14,
        dimension = 0,
        enter = { x = 453.9, y = -1478.1, z = 31.0, rot = 270 },
        returnPos = { x = 456.9, y = -1478.1, z = 31.0, rot = 270 },
        exit = { x = 204.3, y = -168.7, z = 1000.6, rot = 0 },
        counter = { x = 204.3, y = -159.5, z = 1000.5 },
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

M.CJ_CLOTHES_CATALOG = {
    { id = "switch_cj", name = "Trocar para Skin do CJ (ID 0)", action = "switch_cj", price = 0 },
    { id = "shirt_tank_white", name = "Camisa: Regata Branca (CJ)", slot = 0, index = 0, price = 15 },
    { id = "shirt_grove_green", name = "Camisa: Polo Verde Grove", slot = 0, index = 12, price = 40 },
    { id = "shirt_hoodie_black", name = "Camisa: Moletom Preto", slot = 0, index = 23, price = 65 },
    { id = "shirt_leather_jacket", name = "Camisa: Jaqueta de Couro", slot = 0, index = 31, price = 150 },
    { id = "shirt_tuxedo", name = "Camisa: Terno Preto Luxo", slot = 0, index = 45, price = 400 },
    { id = "shirt_remove", name = "Camisa: Sem Camisa", slot = 0, remove = true, price = 0 },
    { id = "hair_cesar", name = "Cabelo: Corte Cesar", slot = 1, index = 0, price = 25 },
    { id = "hair_afro", name = "Cabelo: Black Power / Afro", slot = 1, index = 3, price = 50 },
    { id = "hair_cornrow", name = "Cabelo: Trancas Cornrow", slot = 1, index = 6, price = 80 },
    { id = "hair_mohawk", name = "Cabelo: Moicano", slot = 1, index = 10, price = 60 },
    { id = "legs_jeans", name = "Calca: Jeans Classico", slot = 2, index = 0, price = 45 },
    { id = "legs_camo", name = "Calca: Camuflada", slot = 2, index = 7, price = 75 },
    { id = "legs_track_green", name = "Calca: Moletom Verde", slot = 2, index = 14, price = 55 },
    { id = "legs_suit_black", name = "Calca: Social Preta", slot = 2, index = 28, price = 180 },
    { id = "shoes_sneakers", name = "Tenis: Esportivo Branco", slot = 3, index = 0, price = 50 },
    { id = "shoes_high_black", name = "Tenis: Cano Alto Preto", slot = 3, index = 8, price = 85 },
    { id = "shoes_boots", name = "Tenis: Bota Militar", slot = 3, index = 15, price = 110 },
    { id = "chain_gold", name = "Corrente: Ouro Grosso", slot = 13, index = 5, price = 250 },
    { id = "chain_remove", name = "Corrente: Remover", slot = 13, remove = true, price = 0 },
    { id = "watch_gold", name = "Relogio: Dourado Luxo", slot = 14, index = 4, price = 200 },
    { id = "watch_remove", name = "Relogio: Remover", slot = 14, remove = true, price = 0 },
    { id = "glasses_shades", name = "Oculos: Escuros Aviador", slot = 15, index = 3, price = 60 },
    { id = "glasses_remove", name = "Oculos: Remover", slot = 15, remove = true, price = 0 },
    { id = "hat_cap_green", name = "Chapeu: Bone Verde Grove", slot = 16, index = 8, price = 35 },
    { id = "hat_bandana_green", name = "Chapeu: Bandana Verde", slot = 16, index = 20, price = 30 },
    { id = "hat_cowboy", name = "Chapeu: Cowboy", slot = 16, index = 35, price = 90 },
    { id = "hat_remove", name = "Chapeu: Remover", slot = 16, remove = true, price = 0 },
    { id = "special_cop", name = "Traje Especial: Policial", slot = 17, index = 3, price = 500 },
    { id = "special_medic", name = "Traje Especial: Medico", slot = 17, index = 2, price = 350 },
    { id = "special_remove", name = "Traje Especial: Remover", slot = 17, remove = true, price = 0 },
}

M.CJ_CLOTHES_BY_ID = {}
for i = 1, #M.CJ_CLOTHES_CATALOG do
    local item = M.CJ_CLOTHES_CATALOG[i]
    M.CJ_CLOTHES_BY_ID[item.id] = item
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

M.STUNT_SITES = {
    {
        id = "stunt_verdant_megaramp",
        name = "Megarampa Deserto (Verdant Meadows)",
        x = 368.0,
        y = 2504.0,
        z = 78.2,
        blipIcon = 53,
    },
    {
        id = "stunt_santa_maria_park",
        name = "Parque Stunt Oceanico (Santa Maria)",
        x = 369.5,
        y = -2174.0,
        z = 7.8,
        blipIcon = 53,
    },
    {
        id = "stunt_chiliad_skyramp",
        name = "Sky Ramp Monte Chiliad",
        x = -2322.0,
        y = -1632.5,
        z = 483.7,
        blipIcon = 53,
    },
}

M.STUNT_LOD_MODELS = { 18450, 13592, 13666, 13637, 13638, 13639, 13641, 1655, 1632, 1634 }

function getWorldMapPOIs()
    local list = {}
    for i = 1, #M.PAY_N_SPRAYS do
        local p = M.PAY_N_SPRAYS[i]
        list[#list + 1] = {
            id = p.id,
            name = p.name,
            category = "pay_n_spray",
            x = p.x,
            y = p.y,
            z = p.z,
        }
    end
    for i = 1, #M.INTERIORS do
        local it = M.INTERIORS[i]
        local pos = it.enter
        list[#list + 1] = {
            id = it.id,
            name = it.name,
            category = it.category,
            x = pos.x,
            y = pos.y,
            z = pos.z,
        }
    end
    for i = 1, #M.HOSPITALS do
        local h = M.HOSPITALS[i]
        list[#list + 1] = {
            id = h.id,
            name = h.name,
            category = "hospital",
            x = h.x,
            y = h.y,
            z = h.z,
        }
    end
    for i = 1, #M.POLICE_STATIONS do
        local pd = M.POLICE_STATIONS[i]
        list[#list + 1] = {
            id = pd.id,
            name = pd.name,
            category = "police_station",
            x = pd.x,
            y = pd.y,
            z = pd.z,
        }
    end
    for i = 1, #M.STUNT_SITES do
        local st = M.STUNT_SITES[i]
        list[#list + 1] = {
            id = st.id,
            name = st.name,
            category = "stunt",
            x = st.x,
            y = st.y,
            z = st.z,
        }
    end
    return list
end

M.getWorldMapPOIs = getWorldMapPOIs

return M
