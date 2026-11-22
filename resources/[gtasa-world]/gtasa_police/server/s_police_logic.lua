-- luacheck: globals GtasaPoliceLogic GtasaPoliceData
-- Pure Lua 5.1.5 wanted, crime, accomplice, dismount/reboard, decay, and escalation logic
GtasaPoliceLogic = GtasaPoliceLogic or {}
local M = GtasaPoliceLogic

local function getData()
    return GtasaPoliceData
end

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function normalizeVeh(v)
    if v == false or v == nil then
        return nil
    end
    return v
end

local function ensurePlayerRecord(state, playerId, nowMs)
    local rec = state.players[playerId]
    if not rec then
        local now = tonumber(nowMs) or 0
        rec = {
            stars = 0,
            civKills = 0,
            copKills = 0,
            vehKills = 0,
            lastSeenMs = now,
            lastKnownX = nil,
            lastKnownY = nil,
            lastKnownZ = nil,
            evadeElapsedMs = 0,
            lastEvadeTickMs = now,
            seenVehicle = nil,
            vehicleSwapped = false,
            crimeCooldowns = {},
        }
        state.players[playerId] = rec
    end
    return rec
end

function M.createState()
    return {
        players = {},
    }
end

function M.getWantedLevel(state, playerId)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return 0
    end
    local rec = state.players[playerId]
    if not rec then
        return 0
    end
    return rec.stars or 0
end

function M.clearPlayer(state, playerId)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local prev = state.players[playerId]
    state.players[playerId] = nil
    return prev ~= nil and (prev.stars or 0) > 0
end

function M.setWantedLevel(state, playerId, stars, nowMs)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false, 0, "invalid_state"
    end
    if type(stars) ~= "number" or not isFinite(stars) or math.floor(stars) ~= stars then
        return false, M.getWantedLevel(state, playerId), "invalid_stars"
    end
    if stars < Data.MIN_WANTED or stars > Data.MAX_WANTED then
        return false, M.getWantedLevel(state, playerId), "out_of_range"
    end

    local now = tonumber(nowMs) or 0
    local prevStars = M.getWantedLevel(state, playerId)
    if stars == 0 then
        state.players[playerId] = nil
        return true, 0, (prevStars ~= 0)
    end

    local rec = ensurePlayerRecord(state, playerId, now)
    rec.stars = stars
    rec.lastSeenMs = now
    rec.lastEvadeTickMs = now
    rec.evadeElapsedMs = 0
    rec.vehicleSwapped = false
    return true, stars, (prevStars ~= stars)
end

function M.addCrime(state, playerId, crimeType, nowMs)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return 0, false, "invalid_state"
    end
    local crime = Data.CRIMES[crimeType]
    if not crime then
        return M.getWantedLevel(state, playerId), false, "unknown_crime"
    end

    local now = tonumber(nowMs) or 0
    local rec = ensurePlayerRecord(state, playerId, now)
    local prevStars = rec.stars or 0

    local lastTrigger = rec.crimeCooldowns[crimeType]
    if lastTrigger ~= nil and (now - lastTrigger) < (crime.cooldownMs or 0) then
        return prevStars, false, "cooldown"
    end
    rec.crimeCooldowns[crimeType] = now

    local targetStars = math.max(prevStars, crime.minStars or 1)

    if crimeType == "kill_civilian" then
        rec.civKills = (rec.civKills or 0) + 1
        if rec.civKills >= (crime.escalateCount or 3) then
            targetStars = math.max(targetStars, crime.escalateTo or 3)
        end
    elseif crimeType == "explosion" then
        if prevStars >= (crime.stepMinStars or 2) then
            targetStars = math.max(targetStars, math.min(crime.maxStars or 4, prevStars + 1))
        end
    elseif crimeType == "kill_police" then
        rec.copKills = (rec.copKills or 0) + 1
        local stepEvery = crime.stepEvery or 3
        if (rec.copKills % stepEvery) == 0 then
            local base = math.max(prevStars, crime.minStars or 3)
            targetStars = math.max(targetStars, math.min(crime.maxStars or 6, base + 1))
        end
    elseif crimeType == "destroy_police_vehicle" then
        rec.vehKills = (rec.vehKills or 0) + 1
        local stepEvery = crime.stepEvery or 2
        if (rec.vehKills % stepEvery) == 0 then
            local base = math.max(prevStars, crime.minStars or 3)
            targetStars = math.max(targetStars, math.min(crime.maxStars or 6, base + 1))
        end
    end

    targetStars = math.min(Data.MAX_WANTED, math.max(Data.MIN_WANTED, targetStars))
    rec.stars = targetStars
    rec.lastSeenMs = now
    rec.lastEvadeTickMs = now
    rec.evadeElapsedMs = 0
    rec.vehicleSwapped = false

    return targetStars, (targetStars ~= prevStars)
end

function M.updateLastKnownPosition(state, playerId, x, y, z, nowMs, currentVeh)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local rec = state.players[playerId]
    if not rec then
        return false
    end
    local nx = tonumber(x)
    local ny = tonumber(y)
    local nz = tonumber(z)
    if not nx or not ny or not isFinite(nx) or not isFinite(ny) then
        return false
    end
    local now = tonumber(nowMs) or rec.lastSeenMs or 0
    rec.lastKnownX = nx
    rec.lastKnownY = ny
    rec.lastKnownZ = (nz and isFinite(nz)) and nz or (rec.lastKnownZ or 0)
    rec.lastSeenMs = now
    rec.lastEvadeTickMs = now
    rec.evadeElapsedMs = 0
    rec.seenVehicle = normalizeVeh(currentVeh)
    rec.vehicleSwapped = false
    return true
end

function M.getLastKnownPosition(state, playerId)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return nil, nil, nil
    end
    local rec = state.players[playerId]
    if not rec or rec.lastKnownX == nil or rec.lastKnownY == nil then
        return nil, nil, nil
    end
    return rec.lastKnownX, rec.lastKnownY, rec.lastKnownZ or 0
end

function M.shouldPauseReinforcements(state, playerId, nowMs)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false
    end
    local now = tonumber(nowMs) or 0
    return (now - (rec.lastSeenMs or 0)) >= Data.SPAWN_LOS_PAUSE_MS
end

function M.pauseEscapeDecay(state, playerId, nowMs)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false
    end
    local now = tonumber(nowMs)
    if not now or not isFinite(now) then
        return false
    end
    rec.lastEvadeTickMs = now
    return true
end

local function collectUniqueOccupants(occupantIds)
    local list = {}
    local seen = {}
    if type(occupantIds) ~= "table" then
        return list
    end
    for i = 1, #occupantIds do
        local occ = occupantIds[i]
        if occ ~= nil and not seen[occ] then
            seen[occ] = true
            list[#list + 1] = occ
        end
    end
    for _, occ in pairs(occupantIds) do
        if occ ~= nil and not seen[occ] then
            seen[occ] = true
            list[#list + 1] = occ
        end
    end
    return list
end

function M.applyVehicleAccompliceOnEnter(state, enteringPlayerId, occupantIds, nowMs)
    if type(state) ~= "table" or enteringPlayerId == nil then
        return false, 0
    end
    local now = tonumber(nowMs) or 0
    local currentStars = M.getWantedLevel(state, enteringPlayerId)
    local maxStars = currentStars

    local list = collectUniqueOccupants(occupantIds)
    for i = 1, #list do
        local occStars = M.getWantedLevel(state, list[i])
        if occStars > maxStars then
            maxStars = occStars
        end
    end

    if maxStars > currentStars then
        local rec = ensurePlayerRecord(state, enteringPlayerId, now)
        rec.stars = maxStars
        rec.lastSeenMs = now
        return true, maxStars
    end

    return false, currentStars
end

function M.propagateCrimeToVehicleOccupants(state, offenderId, occupantIds, nowMs)
    local affected = {}
    if type(state) ~= "table" or offenderId == nil then
        return affected
    end
    local offenderStars = M.getWantedLevel(state, offenderId)
    if offenderStars <= 0 then
        return affected
    end

    local now = tonumber(nowMs) or 0
    local list = collectUniqueOccupants(occupantIds)
    for i = 1, #list do
        local occId = list[i]
        if occId ~= offenderId then
            local curStars = M.getWantedLevel(state, occId)
            local nextStars = math.max(curStars, offenderStars)
            if nextStars > curStars then
                local rec = ensurePlayerRecord(state, occId, now)
                rec.stars = nextStars
                rec.lastSeenMs = now
                affected[#affected + 1] = {
                    playerId = occId,
                    newStars = nextStars,
                }
            elseif curStars > 0 and state.players[occId] then
                state.players[occId].lastSeenMs = now
            end
        end
    end
    return affected
end

function M.shouldUnitDismount(vehModel, distToTarget, copVehSpeedKmh, targetInVeh, targetSpeedKmh, isVehFlipped)
    local Data = getData()
    local model = tonumber(vehModel) or 0
    if model == 432 then
        return false
    end
    local copSpd = tonumber(copVehSpeedKmh) or 0
    if isVehFlipped == true then
        return copSpd < 5.0
    end
    local dist = tonumber(distToTarget)
    if not dist or not isFinite(dist) or dist > Data.DISMOUNT_DIST then
        return false
    end
    if copSpd > Data.DISMOUNT_VEH_MAX_SPEED_KMH then
        return false
    end
    if targetInVeh == true then
        local tSpd = tonumber(targetSpeedKmh) or 0
        return tSpd < Data.DISMOUNT_TARGET_MAX_SPEED_KMH
    end
    return true
end

function M.shouldUnitReboard(vehModel, distToTarget, dismountedAtMs, nowMs)
    local Data = getData()
    local model = tonumber(vehModel) or 0
    if model == 432 then
        return false
    end
    local dismountedAt = tonumber(dismountedAtMs)
    local now = tonumber(nowMs)
    if not dismountedAt or not now or not isFinite(dismountedAt) or not isFinite(now) then
        return false
    end
    if (now - dismountedAt) < Data.REBOARD_COOLDOWN_MS then
        return false
    end
    local dist = tonumber(distToTarget)
    if not dist or not isFinite(dist) then
        return false
    end
    return dist > Data.REBOARD_DIST
end

function M.updateEscapeDecay(state, playerId, hasAnyLOS, nowMs, playerX, playerY, nearestCopDist, currentVehicle)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false, 0, {
            stars = 0,
            phase = "clear",
            remainingDist = 0,
            remainingSec = 0,
            searchRadius = 0,
            vehicleSwapped = false,
        }
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false, 0, {
            stars = 0,
            phase = "clear",
            remainingDist = 0,
            remainingSec = 0,
            searchRadius = 0,
            vehicleSwapped = false,
        }
    end

    local now = tonumber(nowMs) or 0
    local searchRadius = Data.getSearchRadius(rec.stars)
    local curVeh = normalizeVeh(currentVehicle)

    if hasAnyLOS == true then
        rec.lastSeenMs = now
        rec.lastEvadeTickMs = now
        rec.evadeElapsedMs = 0
        rec.vehicleSwapped = false
        if type(playerX) == "number" and isFinite(playerX) and type(playerY) == "number" and isFinite(playerY) then
            rec.lastKnownX = playerX
            rec.lastKnownY = playerY
            rec.seenVehicle = curVeh
        end
        local fullMs = Data.getEvadeTimeMs(rec.stars, false)
        return false, rec.stars, {
            stars = rec.stars,
            phase = "chase",
            remainingDist = 0,
            remainingSec = math.ceil(fullMs / 1000),
            searchRadius = searchRadius,
            vehicleSwapped = false,
        }
    end

    if type(playerX) == "number" and isFinite(playerX)
        and type(playerY) == "number" and isFinite(playerY)
        and type(rec.lastKnownX) == "number" and type(rec.lastKnownY) == "number" then
        local distFromLkp = Data.dist2D(playerX, playerY, rec.lastKnownX, rec.lastKnownY)
        local copTooClose = (type(nearestCopDist) == "number" and isFinite(nearestCopDist)
            and nearestCopDist < Data.EVADE_NEAR_COP_DIST)

        if distFromLkp < searchRadius or copTooClose then
            rec.lastEvadeTickMs = now
            local targetMs = Data.getEvadeTimeMs(rec.stars, rec.vehicleSwapped)
            local remSec = math.ceil(math.max(0, targetMs - (rec.evadeElapsedMs or 0)) / 1000)
            local remainingDist = math.ceil(math.max(0, searchRadius - distFromLkp))
            if copTooClose and distFromLkp >= searchRadius then
                remainingDist = math.ceil(nearestCopDist)
            end
            return false, rec.stars, {
                stars = rec.stars,
                phase = "search",
                remainingDist = remainingDist,
                remainingSec = remSec,
                searchRadius = searchRadius,
                vehicleSwapped = rec.vehicleSwapped == true,
            }
        end

        if curVeh ~= nil and curVeh ~= rec.seenVehicle then
            rec.vehicleSwapped = true
        end

        local dt = math.max(0, now - (rec.lastEvadeTickMs or rec.lastSeenMs or now))
        rec.evadeElapsedMs = (rec.evadeElapsedMs or 0) + dt
        rec.lastEvadeTickMs = now

        local targetMs = Data.getEvadeTimeMs(rec.stars, rec.vehicleSwapped)
        if rec.evadeElapsedMs >= targetMs then
            local swapped = rec.vehicleSwapped == true
            state.players[playerId] = nil
            return true, 0, {
                stars = 0,
                phase = "escaped",
                remainingDist = 0,
                remainingSec = 0,
                searchRadius = searchRadius,
                vehicleSwapped = swapped,
            }
        end

        return false, rec.stars, {
            stars = rec.stars,
            phase = "evading",
            remainingDist = 0,
            remainingSec = math.ceil(math.max(0, targetMs - rec.evadeElapsedMs) / 1000),
            searchRadius = searchRadius,
            vehicleSwapped = rec.vehicleSwapped == true,
        }
    end

    -- Backward-compatible 4-arg fallback (when playerX/lastKnownX are absent)
    local tier = Data.ESCALATION[rec.stars]
    local decayMs = (tier and tier.decayMs) or 150000
    if (now - (rec.lastSeenMs or 0)) >= decayMs then
        local newStars = rec.stars - 1
        if newStars <= 0 then
            state.players[playerId] = nil
            return true, 0, {
                stars = 0,
                phase = "escaped",
                remainingDist = 0,
                remainingSec = 0,
                searchRadius = searchRadius,
                vehicleSwapped = false,
            }
        end
        rec.stars = newStars
        rec.lastSeenMs = now
        return true, newStars, {
            stars = newStars,
            phase = "evading",
            remainingDist = 0,
            remainingSec = math.ceil(Data.getEvadeTimeMs(newStars, false) / 1000),
            searchRadius = Data.getSearchRadius(newStars),
            vehicleSwapped = false,
        }
    end

    return false, rec.stars, {
        stars = rec.stars,
        phase = "evading",
        remainingDist = 0,
        remainingSec = math.ceil(math.max(0, decayMs - (now - (rec.lastSeenMs or 0))) / 1000),
        searchRadius = searchRadius,
        vehicleSwapped = false,
    }
end

function M.getEscalationProfile(stars, region, enableArmyRhino)
    local Data = getData()
    local s = tonumber(stars)
    if not isFinite(s) or s < 1 then
        return nil
    end
    s = math.min(Data.MAX_WANTED, math.max(1, math.floor(s)))

    local tier = Data.ESCALATION[s]
    if not tier then
        return nil
    end

    local reg = (type(region) == "string" and Data.REGIONAL_POLICE[region]) or Data.REGIONAL_POLICE.LS
    local vehicleModels = {}
    local pedSkin

    if tier.force == "regional" then
        vehicleModels[1] = reg.vehicleModel
        pedSkin = reg.pedSkin
    elseif tier.force == "swat" then
        for i = 1, #tier.vehicleModels do
            vehicleModels[#vehicleModels + 1] = tier.vehicleModels[i]
        end
        if tier.includeRegional then
            vehicleModels[#vehicleModels + 1] = reg.vehicleModel
        end
        pedSkin = tier.pedSkin
    elseif tier.force == "fbi" then
        for i = 1, #tier.vehicleModels do
            vehicleModels[#vehicleModels + 1] = tier.vehicleModels[i]
        end
        pedSkin = tier.pedSkin
    elseif tier.force == "army" then
        for i = 1, #tier.vehicleModels do
            vehicleModels[#vehicleModels + 1] = tier.vehicleModels[i]
        end
        if enableArmyRhino == true and tier.rhinoModel then
            vehicleModels[#vehicleModels + 1] = tier.rhinoModel
        end
        pedSkin = tier.pedSkin
    end

    local weapons = {}
    for i = 1, #tier.weapons do
        weapons[i] = tier.weapons[i]
    end

    return {
        stars = s,
        force = tier.force,
        intercept = tier.intercept == true,
        maxVehicles = tier.maxVehicles,
        pedsPerVeh = tier.pedsPerVeh,
        vehicleModels = vehicleModels,
        pedSkin = pedSkin,
        weapons = weapons,
        decayMs = tier.decayMs,
    }
end

function M.computeVehicleSpeedKmh(vx, vy, vz)
    local x = tonumber(vx) or 0
    local y = tonumber(vy) or 0
    local z = tonumber(vz) or 0
    if not isFinite(x) or not isFinite(y) or not isFinite(z) then
        return 0
    end
    return math.sqrt((x * x) + (y * y) + (z * z)) * 180.0
end

function M.shouldDespawnUnit(ux, uy, allPlayersPosList, despawnRadius)
    local Data = getData()
    if type(allPlayersPosList) ~= "table" or #allPlayersPosList == 0 then
        return true
    end
    local r = tonumber(despawnRadius) or Data.DESPAWN_RADIUS
    for i = 1, #allPlayersPosList do
        local p = allPlayersPosList[i]
        if type(p) == "table" and Data.dist2D(ux, uy, p.x, p.y) <= r then
            return false
        end
    end
    return true
end

function M.pickSpawnNode(candidates, occupiedPositions, playerPosList, minPlayerDist, minSep, cursor)
    local Data = getData()
    if type(candidates) ~= "table" or #candidates == 0 then
        return nil
    end
    local minPD = tonumber(minPlayerDist) or Data.SPAWN_MIN_RADIUS
    local sep = tonumber(minSep) or Data.MIN_SPAWN_SEPARATION
    local count = #candidates
    local startIdx = ((math.floor(tonumber(cursor) or 1) - 1) % count) + 1

    for offset = 0, count - 1 do
        local idx = ((startIdx + offset - 1) % count) + 1
        local node = candidates[idx]
        if type(node) == "table" and type(node.x) == "number" and type(node.y) == "number" then
            local valid = true
            if type(playerPosList) == "table" then
                for pIdx = 1, #playerPosList do
                    local p = playerPosList[pIdx]
                    if Data.dist2D(node.x, node.y, p.x, p.y) < minPD then
                        valid = false
                        break
                    end
                end
            end
            if valid and type(occupiedPositions) == "table" then
                for oIdx = 1, #occupiedPositions do
                    local o = occupiedPositions[oIdx]
                    if Data.dist2D(node.x, node.y, o.x, o.y) < sep then
                        valid = false
                        break
                    end
                end
            end
            if valid then
                return node
            end
        end
    end
    return nil
end

function M.findNearestWanted(ux, uy, wantedPosList)
    local Data = getData()
    if type(wantedPosList) ~= "table" or #wantedPosList == 0 then
        return nil
    end
    local best = nil
    local bestDist = math.huge
    for i = 1, #wantedPosList do
        local item = wantedPosList[i]
        local d = Data.dist2D(ux, uy, item.x, item.y)
        if d < bestDist then
            bestDist = d
            best = item
        end
    end
    return best
end

return M
