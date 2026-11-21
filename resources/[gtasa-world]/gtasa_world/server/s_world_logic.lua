-- luacheck: globals GtasaWorldLogic GtasaWorldData
GtasaWorldLogic = GtasaWorldLogic or {}
local M = GtasaWorldLogic

local function shallowCopy(tbl)
    if type(tbl) ~= "table" then
        return tbl
    end
    local out = {}
    for k, v in pairs(tbl) do
        out[k] = v
    end
    return out
end

function M.dist2D(x1, y1, x2, y2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    return math.sqrt(dx * dx + dy * dy)
end

function M.dist3D(x1, y1, z1, x2, y2, z2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    local dz = (tonumber(z2) or 0) - (tonumber(z1) or 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function M.findNearestPoint(points, x, y, z)
    if type(points) ~= "table" or #points == 0 then
        return nil, nil
    end
    local px = tonumber(x) or 0
    local py = tonumber(y) or 0
    local use3D = (tonumber(z) ~= nil)
    local pz = tonumber(z) or 0

    local best = nil
    local bestDist = math.huge
    for i = 1, #points do
        local pt = points[i]
        if type(pt) == "table" and pt.x ~= nil and pt.y ~= nil then
            local d
            if use3D and pt.z ~= nil then
                d = M.dist3D(px, py, pz, pt.x, pt.y, pt.z)
            else
                d = M.dist2D(px, py, pt.x, pt.y)
            end
            if d < bestDist then
                bestDist = d
                best = pt
            end
        end
    end

    if not best then
        return nil, nil
    end
    return shallowCopy(best), bestDist
end

function M.isEmergencyVehicle(modelId)
    local id = tonumber(modelId)
    if not id or math.floor(id) ~= id then
        return false
    end
    if not GtasaWorldData or type(GtasaWorldData.EMERGENCY_VEHICLES) ~= "table" then
        return false
    end
    return rawget(GtasaWorldData.EMERGENCY_VEHICLES, id) == true
end

function M.findNearbyStoreByCategory(stores, category, playerInterior, px, py, pz, maxDist)
    if type(stores) ~= "table" then
        return nil
    end
    local limit = tonumber(maxDist) or (GtasaWorldData and GtasaWorldData.COUNTER_MAX_DIST) or 6.0
    local best = nil
    local bestDist = math.huge

    for i = 1, #stores do
        local st = stores[i]
        if type(st) == "table" and st.category == category and st.interior == playerInterior then
            local anchor = st.counter or st.wardrobe or st.savePoint
            if anchor then
                local d = M.dist3D(px, py, pz, anchor.x, anchor.y, anchor.z)
                if d <= limit and d < bestDist then
                    bestDist = d
                    best = st
                end
            end
        end
    end
    return best, bestDist
end

function M.validateAmmuPurchase(itemId, playerInterior, px, py, pz, store)
    if type(itemId) ~= "string" then
        return false, "invalid_item"
    end
    local item = GtasaWorldData and rawget(GtasaWorldData.AMMU_BY_ID, itemId)
    if not item then
        return false, "invalid_item"
    end
    if type(store) ~= "table" or store.category ~= "ammu_nation" or not store.counter then
        return false, "invalid_store"
    end
    if tonumber(playerInterior) ~= store.interior then
        return false, "wrong_interior"
    end
    local maxDist = (GtasaWorldData and GtasaWorldData.COUNTER_MAX_DIST) or 6.0
    local dist = M.dist3D(px, py, pz, store.counter.x, store.counter.y, store.counter.z)
    if dist > maxDist then
        return false, "too_far"
    end
    return true, shallowCopy(item)
end

function M.validateFoodPurchase(itemId, playerInterior, px, py, pz, store)
    if type(itemId) ~= "string" then
        return false, "invalid_item"
    end
    local item = GtasaWorldData and rawget(GtasaWorldData.FOOD_BY_ID, itemId)
    if not item then
        return false, "invalid_item"
    end
    if type(store) ~= "table" or store.category ~= "restaurant" or not store.counter then
        return false, "invalid_store"
    end
    if tonumber(playerInterior) ~= store.interior then
        return false, "wrong_interior"
    end
    local maxDist = (GtasaWorldData and GtasaWorldData.COUNTER_MAX_DIST) or 6.0
    local dist = M.dist3D(px, py, pz, store.counter.x, store.counter.y, store.counter.z)
    if dist > maxDist then
        return false, "too_far"
    end
    return true, shallowCopy(item)
end

function M.validateClothesPurchase(itemId, playerSkin, playerInterior, px, py, pz, store)
    if type(itemId) ~= "string" then
        return false, "invalid_item"
    end
    local item = GtasaWorldData and rawget(GtasaWorldData.CJ_CLOTHES_BY_ID, itemId)
    if not item then
        return false, "invalid_item"
    end
    if type(store) ~= "table" or store.category ~= "clothes" or not store.counter then
        return false, "invalid_store"
    end
    if tonumber(playerInterior) ~= store.interior then
        return false, "wrong_interior"
    end
    local maxDist = (GtasaWorldData and GtasaWorldData.COUNTER_MAX_DIST) or 6.0
    local dist = M.dist3D(px, py, pz, store.counter.x, store.counter.y, store.counter.z)
    if dist > maxDist then
        return false, "too_far"
    end
    if item.action ~= "switch_cj" and tonumber(playerSkin) ~= 0 then
        return false, "cj_only"
    end
    return true, shallowCopy(item)
end

function M.computeHealedHealth(currentHealth, healAmount)
    local cur = tonumber(currentHealth) or 0
    local add = math.max(0, tonumber(healAmount) or 0)
    return math.min(100, math.max(0, cur) + add)
end

function M.validatePayNSpray(vehicleModelId, hasVehicle, playerMoney, cost)
    if hasVehicle ~= true then
        return false, "no_vehicle"
    end
    if M.isEmergencyVehicle(vehicleModelId) then
        return false, "emergency_vehicle"
    end
    local fee = tonumber(cost) or (GtasaWorldData and GtasaWorldData.PAY_N_SPRAY_COST) or 100
    local money = tonumber(playerMoney) or 0
    if money < fee then
        return false, "insufficient_funds"
    end
    return true, fee
end

function M.validateSkinChange(skinId, playerInterior, px, py, pz, safehouse)
    local sid = tonumber(skinId)
    if not sid or math.floor(sid) ~= sid then
        return false, "invalid_skin"
    end
    if not GtasaWorldData or rawget(GtasaWorldData.SAFEHOUSE_SKINS_SET, sid) ~= true then
        return false, "invalid_skin"
    end
    if type(safehouse) ~= "table" or safehouse.category ~= "safehouse" then
        return false, "invalid_safehouse"
    end
    if tonumber(playerInterior) ~= safehouse.interior then
        return false, "wrong_interior"
    end
    local maxDist = (GtasaWorldData and GtasaWorldData.COUNTER_MAX_DIST) or 6.0
    local anchor = safehouse.wardrobe or safehouse.savePoint
    if not anchor then
        return false, "invalid_safehouse"
    end
    local dist = M.dist3D(px, py, pz, anchor.x, anchor.y, anchor.z)
    if dist > maxDist then
        return false, "too_far"
    end
    return true, sid
end

function M.validateSafehouseSave(playerInterior, px, py, pz, interiors)
    if type(interiors) ~= "table" then
        return false, "not_near_safehouse"
    end
    local pInt = tonumber(playerInterior) or 0
    for i = 1, #interiors do
        local st = interiors[i]
        if type(st) == "table" and st.category == "safehouse" then
            if pInt == st.interior and st.savePoint then
                if M.dist3D(px, py, pz, st.savePoint.x, st.savePoint.y, st.savePoint.z) <= 10.0 then
                    return true, st
                end
                if st.exit and M.dist3D(px, py, pz, st.exit.x, st.exit.y, st.exit.z) <= 14.0 then
                    return true, st
                end
            elseif pInt == 0 and st.enter then
                if M.dist3D(px, py, pz, st.enter.x, st.enter.y, st.enter.z) <= 6.0 then
                    return true, st
                end
            end
        end
    end
    return false, "not_near_safehouse"
end

function M.canTeleportInterior(lastTeleportMs, nowMs, cooldownMs)
    local cd = tonumber(cooldownMs) or (GtasaWorldData and GtasaWorldData.INTERIOR_COOLDOWN_MS) or 1500
    if lastTeleportMs == nil then
        return true
    end
    local now = tonumber(nowMs) or 0
    return (now - lastTeleportMs) >= cd
end

function M.pickNextWeather(region, currentWeather, randFn)
    local pools = GtasaWorldData and GtasaWorldData.WEATHER_BY_REGION
    local pool = (pools and pools[region]) or (pools and pools.LS) or { 0, 1, 2, 3, 4 }
    if #pool == 0 then
        return 0
    end
    if #pool == 1 then
        return pool[1]
    end

    local candidates = {}
    for i = 1, #pool do
        if pool[i] ~= currentWeather then
            table.insert(candidates, pool[i])
        end
    end
    if #candidates == 0 then
        candidates = pool
    end

    local idx = 1
    if type(randFn) == "function" then
        local r = randFn(1, #candidates)
        if type(r) == "number" then
            if r >= 0 and r < 1 then
                idx = 1 + math.floor(r * #candidates)
            else
                idx = math.floor(r)
            end
        end
    else
        idx = math.random(1, #candidates)
    end
    idx = math.max(1, math.min(#candidates, idx))
    return candidates[idx]
end

function M.advanceClock(hour, minute, deltaMinutes)
    local h = math.floor(tonumber(hour) or 0)
    local m = math.floor(tonumber(minute) or 0)
    local d = math.floor(tonumber(deltaMinutes) or 0)
    local total = (h * 60 + m + d) % (24 * 60)
    if total < 0 then
        total = total + (24 * 60)
    end
    return math.floor(total / 60), total % 60
end

return M
