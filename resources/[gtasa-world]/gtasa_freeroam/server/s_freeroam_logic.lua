-- luacheck: globals GtasaFreeroamLogic GtasaFreeroamData
-- Pure validation and FIFO vehicle tracker for gtasa_freeroam (Lua 5.1.5)
GtasaFreeroamLogic = GtasaFreeroamLogic or {}
local M = GtasaFreeroamLogic

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function M.validateVehicleModel(modelId)
    local id = tonumber(modelId)
    if not isFinite(id) or math.floor(id) ~= id then
        return false, "invalid_vehicle_model"
    end
    local minId = (GtasaFreeroamData and GtasaFreeroamData.MIN_VEHICLE_MODEL) or 400
    local maxId = (GtasaFreeroamData and GtasaFreeroamData.MAX_VEHICLE_MODEL) or 611
    if id < minId or id > maxId then
        return false, "invalid_vehicle_model"
    end
    return true, id
end

function M.validateSkinId(skinId)
    local id = tonumber(skinId)
    if not isFinite(id) or math.floor(id) ~= id then
        return false, "invalid_skin"
    end
    if id < 0 or id > 312 then
        return false, "invalid_skin"
    end
    if GtasaFreeroamData and GtasaFreeroamData.INVALID_SKINS and GtasaFreeroamData.INVALID_SKINS[id] then
        return false, "invalid_skin"
    end
    return true, id
end

function M.validateWeaponGrant(weaponId, ammo)
    local id = tonumber(weaponId)
    if not isFinite(id) or math.floor(id) ~= id then
        return false, "invalid_weapon"
    end
    local entry = GtasaFreeroamData and GtasaFreeroamData.WEAPONS_BY_ID and GtasaFreeroamData.WEAPONS_BY_ID[id]
    if not entry then
        return false, "invalid_weapon"
    end
    local qty = tonumber(ammo)
    if not isFinite(qty) or qty <= 0 then
        qty = entry.ammo or 100
    else
        qty = math.min(5000, math.max(1, math.floor(qty)))
    end
    return true, { id = id, ammo = qty, name = entry.name }
end

function M.validateWantedStars(stars)
    local n = tonumber(stars)
    if not isFinite(n) or math.floor(n) ~= n or n < 0 or n > 6 then
        return false, "invalid_wanted"
    end
    return true, n
end

function M.validateWeatherId(weatherId)
    local n = tonumber(weatherId)
    if not isFinite(n) or math.floor(n) ~= n or n < 0 or n > 255 then
        return false, "invalid_weather"
    end
    return true, n
end

function M.validateTime(hour, minute)
    local h = tonumber(hour)
    local m = tonumber(minute)
    if not isFinite(h) or not isFinite(m) then
        return false, "invalid_time"
    end
    h = math.floor(h)
    m = math.floor(m)
    if h < 0 or h > 23 or m < 0 or m > 59 then
        return false, "invalid_time"
    end
    return true, h, m
end

function M.validateGravity(val)
    local n = tonumber(val)
    if not isFinite(n) then
        return false, "invalid_gravity"
    end
    local lo = (GtasaFreeroamData and GtasaFreeroamData.MIN_GRAVITY) or 0.001
    local hi = (GtasaFreeroamData and GtasaFreeroamData.MAX_GRAVITY) or 0.05
    if n < lo or n > hi then
        return false, "out_of_range"
    end
    return true, n
end

function M.validateGameSpeed(val)
    local n = tonumber(val)
    if not isFinite(n) then
        return false, "invalid_speed"
    end
    local lo = (GtasaFreeroamData and GtasaFreeroamData.MIN_GAME_SPEED) or 0.25
    local hi = (GtasaFreeroamData and GtasaFreeroamData.MAX_GAME_SPEED) or 3.0
    if n < lo or n > hi then
        return false, "out_of_range"
    end
    return true, n
end

function M.validateTeleportCoords(x, y, z)
    local nx = tonumber(x)
    local ny = tonumber(y)
    local nz = tonumber(z)
    if not isFinite(nx) or not isFinite(ny) or not isFinite(nz) then
        return false, "invalid_coords"
    end
    if nx < -3500 or nx > 3500 or ny < -3500 or ny > 3500 or nz < -50 or nz > 2500 then
        return false, "out_of_bounds"
    end
    return true, nx, ny, nz
end

function M.validateMoneyDelta(delta)
    local n = tonumber(delta)
    if not isFinite(n) then
        return false, "invalid_amount"
    end
    local limit = (GtasaFreeroamData and GtasaFreeroamData.MAX_MONEY_GRANT) or 1000000
    n = math.floor(n)
    if math.abs(n) > limit then
        return false, "out_of_range"
    end
    return true, n
end

function M.validateClothesAction(itemId, playerSkin)
    if tonumber(playerSkin) ~= 0 then
        return false, "cj_only"
    end
    if itemId == "clear_all" then
        return true, { id = "clear_all", clearAll = true }
    end
    if type(itemId) ~= "string" then
        return false, "invalid_item"
    end
    local item = GtasaFreeroamData and GtasaFreeroamData.CJ_CLOTHES_BY_ID and GtasaFreeroamData.CJ_CLOTHES_BY_ID[itemId]
    if not item then
        return false, "invalid_item"
    end
    return true, item
end

function M.validateConfigKey(key)
    if type(key) ~= "string" then
        return false, "invalid_key"
    end
    if GtasaFreeroamData and GtasaFreeroamData.ALLOWED_CONFIG_KEYS and GtasaFreeroamData.ALLOWED_CONFIG_KEYS[key] then
        return true, key
    end
    return false, "invalid_key"
end

function M.validateVehicleColorRGB(r, g, b)
    local nr = tonumber(r)
    local ng = tonumber(g)
    local nb = tonumber(b)
    if not isFinite(nr) or not isFinite(ng) or not isFinite(nb) then
        return false, "invalid_color"
    end
    local cr = math.max(0, math.min(255, math.floor(nr)))
    local cg = math.max(0, math.min(255, math.floor(ng)))
    local cb = math.max(0, math.min(255, math.floor(nb)))
    return true, cr, cg, cb
end

function M.validateVehicleUpgrade(upgradeId)
    local id = tonumber(upgradeId)
    if not isFinite(id) or math.floor(id) ~= id then
        return false, "invalid_upgrade"
    end
    if id < 1000 or id > 1193 then
        return false, "invalid_upgrade"
    end
    return true, id
end

function M.validatePaintjob(pj)
    local id = tonumber(pj)
    if not isFinite(id) or math.floor(id) ~= id then
        return false, "invalid_paintjob"
    end
    if id < 0 or id > 3 then
        return false, "invalid_paintjob"
    end
    return true, id
end

function M.validatePlateText(text)
    if type(text) ~= "string" then
        return false, "invalid_plate"
    end
    local trimmed = string.gsub(text, "^%s*(.-)%s*$", "%1")
    local upper = string.upper(trimmed)
    if #upper < 1 or #upper > 8 then
        return false, "invalid_plate"
    end
    if not string.match(upper, "^[A-Z0-9 %-]+$") then
        return false, "invalid_plate"
    end
    return true, upper
end

function M.validatePedStat(statId, value)
    local id = tonumber(statId)
    local val = tonumber(value)
    if not isFinite(id) or math.floor(id) ~= id or not isFinite(val) then
        return false, "invalid_stat"
    end
    local statDef = GtasaFreeroamData
        and GtasaFreeroamData.PLAYER_STATS_BY_ID
        and GtasaFreeroamData.PLAYER_STATS_BY_ID[id]
    if not statDef then
        return false, "invalid_stat"
    end
    local lo = statDef.min or 0
    if id == 24 and lo < 569 then
        lo = 569
    end
    local hi = statDef.max or 1000
    local clamped = math.max(lo, math.min(hi, math.floor(val)))
    return true, id, clamped
end

function M.validateStatPreset(presetId)
    if type(presetId) ~= "string" then
        return false, "invalid_preset"
    end
    local preset = GtasaFreeroamData
        and GtasaFreeroamData.STAT_PRESETS_BY_ID
        and GtasaFreeroamData.STAT_PRESETS_BY_ID[presetId]
    if not preset then
        return false, "invalid_preset"
    end
    return true, preset
end

function M.computeMaxHealthForStat(stat24)
    local val = math.max(0, math.min(1000, tonumber(stat24) or 569))
    if val <= 569 then
        return 100
    end
    return math.floor(100 + ((val - 569) / 431) * 100 + 0.5)
end

function M.createVehicleTracker(maxPerPlayer)
    local cap = math.max(1, math.floor(tonumber(maxPerPlayer) or 3))
    local byPlayer = {}

    local tracker = {}

    function tracker.track(player, veh)
        if not player or not veh then
            return nil
        end
        local list = byPlayer[player]
        if not list then
            list = {}
            byPlayer[player] = list
        end
        table.insert(list, veh)
        if #list > cap then
            return table.remove(list, 1)
        end
        return nil
    end

    function tracker.removeVehicle(veh)
        if not veh then
            return false
        end
        for player, list in pairs(byPlayer) do
            for i = #list, 1, -1 do
                if list[i] == veh then
                    table.remove(list, i)
                    if #list == 0 then
                        byPlayer[player] = nil
                    end
                    return true
                end
            end
        end
        return false
    end

    function tracker.popAllForPlayer(player)
        local list = byPlayer[player]
        byPlayer[player] = nil
        return list or {}
    end

    function tracker.getCount(player)
        local list = byPlayer[player]
        return list and #list or 0
    end

    function tracker.popAll()
        local out = {}
        for _, list in pairs(byPlayer) do
            for i = 1, #list do
                table.insert(out, list[i])
            end
        end
        byPlayer = {}
        return out
    end

    return tracker
end

function M.createRateLimiter(cooldownMs)
    local cd = math.max(0, tonumber(cooldownMs) or 250)
    local lastTick = {}

    local limiter = {}

    function limiter.allow(player, actionKey, nowMs)
        if not player then
            return false
        end
        local key = tostring(actionKey or "default")
        local pMap = lastTick[player]
        if not pMap then
            pMap = {}
            lastTick[player] = pMap
        end
        local prev = pMap[key]
        if prev ~= nil and (nowMs - prev) < cd then
            return false
        end
        pMap[key] = nowMs
        return true
    end

    function limiter.clearPlayer(player)
        lastTick[player] = nil
    end

    return limiter
end

return M
