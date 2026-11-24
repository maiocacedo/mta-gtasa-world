-- luacheck: globals GtasaPoliceLogic GtasaPoliceData
-- Pure Lua 5.1.5 wanted, crime, accomplice, dismount/reboard, 3-phase GTA IV pursuit FSM, and spawn policy logic
GtasaPoliceLogic = GtasaPoliceLogic or {}
local M = GtasaPoliceLogic

local function getData()
    return GtasaPoliceData
end

local function isFinite(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function applyLkpToRecord(rec, lkp)
    if type(lkp) ~= "table" then
        return
    end
    if isFinite(lkp.x) and isFinite(lkp.y) then
        rec.lastKnownX = lkp.x
        rec.lastKnownY = lkp.y
        if isFinite(lkp.z) then
            rec.lastKnownZ = lkp.z
        elseif rec.lastKnownZ == nil then
            rec.lastKnownZ = 0
        end
    end
    if isFinite(lkp.vx) then
        rec.lastKnownVx = lkp.vx
    elseif lkp.vx ~= nil then
        rec.lastKnownVx = 0
    end
    if isFinite(lkp.vy) then
        rec.lastKnownVy = lkp.vy
    elseif lkp.vy ~= nil then
        rec.lastKnownVy = 0
    end
    if lkp.vehicle ~= nil then
        rec.lastSeenVehicle = lkp.vehicle
    end
end

local function enterActivePursuit(rec, now, resetGrace, lkp)
    local Data = getData()
    rec.phase = "ACTIVE_PURSUIT"
    rec.lastSeenMs = now
    rec.lastPhaseTickMs = now
    if resetGrace then
        rec.arrivalGraceUntilMs = now + (Data.ARRIVAL_GRACE_MS or 10000)
    end
    rec.searchStartedAt = nil
    rec.searchCenterX = nil
    rec.searchCenterY = nil
    rec.searchRadius = nil
    rec.cooldownStartedAt = nil
    rec.cooldownElapsedMs = 0
    rec.hiddenSinceMs = nil
    rec.cooldownBoosted = false
    rec.vehicleSwapStealth = false
    rec.vehicleSwapNotified = false
    applyLkpToRecord(rec, lkp)
end

local function buildStatus(
    stars,
    phase,
    remainingSec,
    searchCenterX,
    searchCenterY,
    searchRadius,
    cooldownBoosted,
    vehicleSwapStealth
)
    return {
        stars = stars or 0,
        phase = phase or "clear",
        remainingSec = remainingSec or 0,
        searchCenterX = searchCenterX,
        searchCenterY = searchCenterY,
        searchRadius = searchRadius,
        cooldownBoosted = (cooldownBoosted == true),
        vehicleSwapStealth = (vehicleSwapStealth == true),
    }
end

local function ensurePlayerRecord(state, playerId, nowMs)
    local rec = state.players[playerId]
    if not rec then
        local Data = getData()
        local now = tonumber(nowMs) or 0
        rec = {
            stars = 0,
            civKills = 0,
            copKills = 0,
            vehKills = 0,
            phase = "ACTIVE_PURSUIT",
            lastSeenMs = now,
            lastPhaseTickMs = now,
            arrivalGraceUntilMs = now + (Data.ARRIVAL_GRACE_MS or 10000),
            searchStartedAt = nil,
            searchCenterX = nil,
            searchCenterY = nil,
            searchRadius = nil,
            cooldownStartedAt = nil,
            cooldownElapsedMs = 0,
            hiddenSinceMs = nil,
            cooldownBoosted = false,
            lastSeenVehicle = nil,
            vehicleSwapStealth = false,
            vehicleSwapNotified = false,
            lastKnownX = nil,
            lastKnownY = nil,
            lastKnownZ = nil,
            lastKnownVx = 0,
            lastKnownVy = 0,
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

function M.setWantedLevel(state, playerId, stars, nowMs, lkp)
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
    enterActivePursuit(rec, now, stars > prevStars, lkp)
    return true, stars, (prevStars ~= stars)
end

function M.addCrime(state, playerId, crimeType, nowMs, lkp)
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
    enterActivePursuit(rec, now, targetStars > prevStars, lkp)

    return targetStars, (targetStars ~= prevStars)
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

local function extractRecordLkp(rec)
    if type(rec) ~= "table" or not isFinite(rec.lastKnownX) or not isFinite(rec.lastKnownY) then
        return nil
    end
    return {
        x = rec.lastKnownX,
        y = rec.lastKnownY,
        z = rec.lastKnownZ or 0,
        vx = rec.lastKnownVx or 0,
        vy = rec.lastKnownVy or 0,
    }
end

function M.applyVehicleAccompliceOnEnter(state, enteringPlayerId, occupantIds, nowMs, lkp)
    if type(state) ~= "table" or enteringPlayerId == nil then
        return false, 0
    end
    local now = tonumber(nowMs) or 0
    local currentStars = M.getWantedLevel(state, enteringPlayerId)
    local maxStars = currentStars
    local inheritedLkp = lkp

    local list = collectUniqueOccupants(occupantIds)
    for i = 1, #list do
        local occId = list[i]
        local occStars = M.getWantedLevel(state, occId)
        if occStars > maxStars then
            maxStars = occStars
            if not inheritedLkp and state.players[occId] then
                inheritedLkp = extractRecordLkp(state.players[occId])
            end
        end
    end

    if maxStars > currentStars then
        local rec = ensurePlayerRecord(state, enteringPlayerId, now)
        rec.stars = maxStars
        enterActivePursuit(rec, now, true, inheritedLkp)
        return true, maxStars
    end

    return false, currentStars
end

function M.propagateCrimeToVehicleOccupants(state, offenderId, occupantIds, nowMs, lkp)
    local affected = {}
    if type(state) ~= "table" or offenderId == nil then
        return affected
    end
    local offenderStars = M.getWantedLevel(state, offenderId)
    if offenderStars <= 0 then
        return affected
    end

    local now = tonumber(nowMs) or 0
    local effectiveLkp = lkp or extractRecordLkp(state.players[offenderId])
    local list = collectUniqueOccupants(occupantIds)
    for i = 1, #list do
        local occId = list[i]
        if occId ~= offenderId then
            local curStars = M.getWantedLevel(state, occId)
            local nextStars = math.max(curStars, offenderStars)
            if nextStars > curStars then
                local rec = ensurePlayerRecord(state, occId, now)
                rec.stars = nextStars
                enterActivePursuit(rec, now, true, effectiveLkp)
                affected[#affected + 1] = {
                    playerId = occId,
                    newStars = nextStars,
                }
            elseif curStars > 0 and state.players[occId] then
                enterActivePursuit(state.players[occId], now, false, effectiveLkp)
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

function M.updateLastKnownPosition(state, playerId, x, y, z, nowMs, vx, vy)
    local rec = type(state) == "table" and type(state.players) == "table" and state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false
    end
    if isFinite(x) and isFinite(y) then
        rec.lastKnownX, rec.lastKnownY = x, y
        rec.lastKnownZ = isFinite(z) and z or (rec.lastKnownZ or 0)
    end
    if isFinite(vx) and isFinite(vy) then
        rec.lastKnownVx = vx
        rec.lastKnownVy = vy
    elseif vx ~= nil or vy ~= nil then
        rec.lastKnownVx = isFinite(vx) and vx or 0
        rec.lastKnownVy = isFinite(vy) and vy or 0
    end
    if isFinite(nowMs) then
        rec.lastSeenMs = nowMs
    end
    return true
end

function M.getLastKnownPosition(state, playerId)
    local rec = type(state) == "table" and type(state.players) == "table" and state.players[playerId]
    if not rec then
        return nil, nil, nil, 0, 0
    end
    return rec.lastKnownX, rec.lastKnownY, rec.lastKnownZ, rec.lastKnownVx or 0, rec.lastKnownVy or 0
end

function M.getPursuitStatusSnapshot(state, playerId, nowMs)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return buildStatus(0, "clear", 0, nil, nil, nil, false, false)
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return buildStatus(0, "clear", 0, nil, nil, nil, false, false)
    end
    local stars = rec.stars
    local phase = rec.phase or "ACTIVE_PURSUIT"
    local stealth = (rec.vehicleSwapStealth == true)
    local now = isFinite(nowMs) and nowMs or (rec.lastPhaseTickMs or 0)
    if phase == "SEARCH" then
        local timeoutMs = (Data.SEARCH_TIMEOUT_MS and Data.SEARCH_TIMEOUT_MS[stars]) or 45000
        local elapsed = math.max(0, now - (rec.searchStartedAt or now))
        local remSec = math.ceil(math.max(0, timeoutMs - elapsed) / 1000)
        return buildStatus(
            stars,
            "SEARCH",
            remSec,
            rec.searchCenterX,
            rec.searchCenterY,
            rec.searchRadius or ((Data.SEARCH_ZONE_RADIUS and Data.SEARCH_ZONE_RADIUS[stars]) or 260),
            false,
            stealth
        )
    elseif phase == "COOLDOWN" then
        local cooldownMs = (Data.COOLDOWN_MS and Data.COOLDOWN_MS[stars]) or 70000
        local boosted = (rec.cooldownBoosted == true)
        local effRate = boosted and (Data.HIDDEN_COOLDOWN_RATE or 1.75) or 1.0
        local remSec = math.ceil(math.max(0, cooldownMs - (rec.cooldownElapsedMs or 0)) / (1000 * effRate))
        return buildStatus(stars, "COOLDOWN", remSec, nil, nil, nil, boosted, stealth)
    end
    return buildStatus(stars, "ACTIVE_PURSUIT", 0, nil, nil, nil, false, stealth)
end

function M.updatePursuitPhase(state, playerId, hasAnyLOS, playerX, playerY, nowMs, lastSightMs, opts)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false, 0, buildStatus(0, "clear", 0, nil, nil, nil, false, false)
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false, 0, buildStatus(0, "clear", 0, nil, nil, nil, false, false)
    end

    local now = tonumber(nowMs) or 0
    local prevTickMs = tonumber(rec.lastPhaseTickMs)
    if prevTickMs == nil then
        prevTickMs = now
    end
    local dtMs = math.max(0, now - prevTickMs)
    rec.lastPhaseTickMs = now

    local stars = rec.stars
    local rate = (type(opts) == "table" and tonumber(opts.cooldownRate)) or 1.0
    if not isFinite(rate) or rate <= 0 then
        rate = 1.0
    end
    local boosted = (type(opts) == "table" and opts.cooldownBoosted == true) or (rate > 1.0 + 1e-6)

    if rec.lastKnownX == nil and isFinite(playerX) and isFinite(playerY) then
        rec.lastKnownX = playerX
        rec.lastKnownY = playerY
        if rec.lastKnownZ == nil then
            rec.lastKnownZ = 0
        end
    end

    if hasAnyLOS == true then
        local sightAt = tonumber(lastSightMs) or now
        if sightAt > now then
            sightAt = now
        end
        rec.phase = "ACTIVE_PURSUIT"
        if rec.lastSeenMs == nil or sightAt > rec.lastSeenMs then
            rec.lastSeenMs = sightAt
        end
        if isFinite(playerX) and isFinite(playerY) then
            rec.lastKnownX = playerX
            rec.lastKnownY = playerY
        end
        rec.searchStartedAt = nil
        rec.searchCenterX = nil
        rec.searchCenterY = nil
        rec.searchRadius = nil
        rec.cooldownStartedAt = nil
        rec.cooldownElapsedMs = 0
        rec.hiddenSinceMs = nil
        rec.cooldownBoosted = false
        rec.vehicleSwapStealth = false
        rec.vehicleSwapNotified = false
        if type(opts) == "table" and opts.seenVehicle ~= nil then
            rec.lastSeenVehicle = opts.seenVehicle
        end
        return false, stars, buildStatus(stars, "ACTIVE_PURSUIT", 0, nil, nil, nil, false, false)
    end

    local phase = rec.phase or "ACTIVE_PURSUIT"
    local stealth = (rec.vehicleSwapStealth == true)

    if phase == "ACTIVE_PURSUIT" then
        rec.hiddenSinceMs = nil
        rec.cooldownBoosted = false
        if rec.arrivalGraceUntilMs ~= nil and now < rec.arrivalGraceUntilMs then
            return false, stars, buildStatus(stars, "ACTIVE_PURSUIT", 0, nil, nil, nil, false, stealth)
        end
        local activeToSearchMs = Data.ACTIVE_TO_SEARCH_MS or 3000
        local unseenMs = math.max(0, now - (rec.lastSeenMs or 0))
        if unseenMs > activeToSearchMs then
            local searchRadius = (Data.SEARCH_ZONE_RADIUS and Data.SEARCH_ZONE_RADIUS[stars]) or 260
            local centerX = isFinite(rec.lastKnownX) and rec.lastKnownX or (isFinite(playerX) and playerX or 0)
            local centerY = isFinite(rec.lastKnownY) and rec.lastKnownY or (isFinite(playerY) and playerY or 0)
            rec.phase = "SEARCH"
            rec.searchStartedAt = now
            rec.searchRadius = searchRadius
            rec.searchCenterX = centerX
            rec.searchCenterY = centerY
            rec.cooldownStartedAt = nil
            rec.cooldownElapsedMs = 0
            local timeoutMs = (Data.SEARCH_TIMEOUT_MS and Data.SEARCH_TIMEOUT_MS[stars]) or 45000
            local remSec = math.ceil(timeoutMs / 1000)
            return false, stars, buildStatus(stars, "SEARCH", remSec, centerX, centerY, searchRadius, false, stealth)
        end
        return false, stars, buildStatus(stars, "ACTIVE_PURSUIT", 0, nil, nil, nil, false, stealth)
    elseif phase == "SEARCH" then
        rec.hiddenSinceMs = nil
        rec.cooldownBoosted = false
        local searchRadius = rec.searchRadius or ((Data.SEARCH_ZONE_RADIUS and Data.SEARCH_ZONE_RADIUS[stars]) or 260)
        local centerX = isFinite(rec.searchCenterX) and rec.searchCenterX or rec.lastKnownX
        local centerY = isFinite(rec.searchCenterY) and rec.searchCenterY or rec.lastKnownY
        local timeoutMs = (Data.SEARCH_TIMEOUT_MS and Data.SEARCH_TIMEOUT_MS[stars]) or 45000
        local searchElapsed = math.max(0, now - (rec.searchStartedAt or now))

        local exitedZone = isFinite(playerX) and isFinite(playerY)
            and isFinite(centerX) and isFinite(centerY)
            and (Data.dist2D(playerX, playerY, centerX, centerY) > searchRadius)
        local timedOut = (searchElapsed >= timeoutMs)

        if exitedZone or timedOut then
            rec.phase = "COOLDOWN"
            rec.cooldownStartedAt = now
            rec.cooldownElapsedMs = 0
            rec.hiddenSinceMs = nil
            rec.cooldownBoosted = boosted
            local cooldownMs = (Data.COOLDOWN_MS and Data.COOLDOWN_MS[stars]) or 70000
            local remSec = math.ceil(cooldownMs / (1000 * rate))
            return false, stars, buildStatus(stars, "COOLDOWN", remSec, nil, nil, nil, boosted, stealth)
        end

        local remSec = math.ceil(math.max(0, timeoutMs - searchElapsed) / 1000)
        return false, stars, buildStatus(stars, "SEARCH", remSec, centerX, centerY, searchRadius, false, stealth)
    elseif phase == "COOLDOWN" then
        rec.cooldownBoosted = boosted
        rec.cooldownElapsedMs = (rec.cooldownElapsedMs or 0) + (dtMs * rate)
        local cooldownMs = (Data.COOLDOWN_MS and Data.COOLDOWN_MS[stars]) or 70000
        if rec.cooldownElapsedMs >= cooldownMs then
            state.players[playerId] = nil
            return true, 0, buildStatus(0, "ESCAPED", 0, nil, nil, nil, false, false)
        end
        local remSec = math.ceil(math.max(0, cooldownMs - rec.cooldownElapsedMs) / (1000 * rate))
        return false, stars, buildStatus(stars, "COOLDOWN", remSec, nil, nil, nil, boosted, stealth)
    end

    rec.phase = "ACTIVE_PURSUIT"
    rec.hiddenSinceMs = nil
    rec.cooldownBoosted = false
    return false, stars, buildStatus(stars, "ACTIVE_PURSUIT", 0, nil, nil, nil, false, stealth)
end

-- Legacy compatibility wrapper delegating to the 3-phase GTA IV pursuit FSM
function M.updateEscapeDecay(state, playerId, hasAnyLOS, nowMs, lastSightMs)
    return M.updatePursuitPhase(state, playerId, hasAnyLOS, nil, nil, nowMs, lastSightMs, nil)
end

function M.computeExtrapolatedLkp(lkpX, lkpY, lkvX, lkvY)
    local Data = getData()
    local x = isFinite(lkpX) and lkpX or 0.0
    local y = isFinite(lkpY) and lkpY or 0.0
    local vx = isFinite(lkvX) and lkvX or 0.0
    local vy = isFinite(lkvY) and lkvY or 0.0
    local sec = Data.LKP_EXTRAPOLATION_SEC or 2.5
    local maxDist = Data.LKP_EXTRAPOLATION_MAX_DIST or 45.0

    local dx = vx * sec
    local dy = vy * sec
    local dist = math.sqrt((dx * dx) + (dy * dy))
    if dist > maxDist and dist > 1e-6 then
        local scale = maxDist / dist
        dx = dx * scale
        dy = dy * scale
    end
    return x + dx, y + dy
end

function M.pickDistributedSearchNode(candidates, nodeLastSearchedAt, assignedTargets, _nowMs)
    local Data = getData()
    if type(candidates) ~= "table" or #candidates == 0 then
        return nil
    end
    local minSpacing = Data.SEARCH_NODE_MIN_UNIT_SPACING or 40.0
    local history = type(nodeLastSearchedAt) == "table" and nodeLastSearchedAt or {}
    local assigned = type(assignedTargets) == "table" and assignedTargets or {}

    local function minDistToAssigned(nx, ny)
        local best = math.huge
        for i = 1, #assigned do
            local t = assigned[i]
            if type(t) == "table" and isFinite(t.x) and isFinite(t.y) then
                local d = Data.dist2D(nx, ny, t.x, t.y)
                if d < best then
                    best = d
                end
            end
        end
        return best
    end

    local bestSpaced = nil
    local bestSpacedVisit = math.huge
    local bestSpacedDist = -1.0

    local bestFallback = nil
    local bestFallbackDist = -1.0
    local bestFallbackVisit = math.huge

    for i = 1, #candidates do
        local node = candidates[i]
        if type(node) == "table" and isFinite(node.x) and isFinite(node.y) then
            local lastVisit = history[node.id]
            local visitScore = isFinite(lastVisit) and lastVisit or -math.huge
            local minDist = minDistToAssigned(node.x, node.y)

            if minDist > minSpacing then
                local better = false
                if bestSpaced == nil then
                    better = true
                elseif visitScore < bestSpacedVisit then
                    better = true
                elseif visitScore == bestSpacedVisit and minDist > (bestSpacedDist + 1e-4) then
                    better = true
                end
                if better then
                    bestSpaced = node
                    bestSpacedVisit = visitScore
                    bestSpacedDist = minDist
                end
            else
                local betterFb = false
                if bestFallback == nil then
                    betterFb = true
                elseif minDist > (bestFallbackDist + 1e-4) then
                    betterFb = true
                elseif math.abs(minDist - bestFallbackDist) <= 1e-4 and visitScore < bestFallbackVisit then
                    betterFb = true
                end
                if betterFb then
                    bestFallback = node
                    bestFallbackDist = minDist
                    bestFallbackVisit = visitScore
                end
            end
        end
    end

    return bestSpaced or bestFallback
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

function M.pickSpawnNode(
    candidates,
    occupiedPositions,
    playerPosList,
    minPlayerDist,
    minSep,
    cursor,
    frontalConeDist,
    maxPlayerDist,
    maxDistPlayers
)
    local Data = getData()
    if type(candidates) ~= "table" or #candidates == 0 then
        return nil
    end
    local minPD = tonumber(minPlayerDist) or Data.SPAWN_MIN_RADIUS
    local maxPD = (isFinite(maxPlayerDist) and maxPlayerDist > 0) and maxPlayerDist or nil
    local maxCheckList = (type(maxDistPlayers) == "table" and #maxDistPlayers > 0) and maxDistPlayers or playerPosList
    local sep = tonumber(minSep) or Data.MIN_SPAWN_SEPARATION
    local coneDist = (isFinite(frontalConeDist) and frontalConeDist > 0) and frontalConeDist or nil
    local coneCos = math.cos(math.rad(Data.VISION_CONE_HALF_ANGLE_DEG or 60.0))
    local count = #candidates
    local startIdx = ((math.floor(tonumber(cursor) or 1) - 1) % count) + 1
    local fallbackNode = nil

    for offset = 0, count - 1 do
        local idx = ((startIdx + offset - 1) % count) + 1
        local node = candidates[idx]
        if type(node) == "table" and type(node.x) == "number" and type(node.y) == "number" then
            local valid = true
            local inFrontalCone = false
            if type(playerPosList) == "table" then
                for pIdx = 1, #playerPosList do
                    local p = playerPosList[pIdx]
                    local d = Data.dist2D(node.x, node.y, p.x, p.y)
                    if d < minPD then
                        valid = false
                        break
                    end
                    if coneDist and not inFrontalCone and d < coneDist and d > 1e-3 and isFinite(p.rotZ) then
                        local rad = math.rad(p.rotZ)
                        local fwdX = -math.sin(rad)
                        local fwdY = math.cos(rad)
                        local dot = (((node.x - p.x) * fwdX) + ((node.y - p.y) * fwdY)) / d
                        if dot > coneCos then
                            inFrontalCone = true
                        end
                    end
                end
            end
            if valid and maxPD and type(maxCheckList) == "table" and #maxCheckList > 0 then
                local withinMax = false
                for mIdx = 1, #maxCheckList do
                    local mp = maxCheckList[mIdx]
                    if Data.dist2D(node.x, node.y, mp.x, mp.y) <= maxPD then
                        withinMax = true
                        break
                    end
                end
                if not withinMax then
                    valid = false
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
                if not inFrontalCone then
                    return node
                elseif fallbackNode == nil then
                    fallbackNode = node
                end
            end
        end
    end
    return fallbackNode
end

function M.computeCooldownScoutAnchor(px, py, vx, vy, headingDeg)
    local Data = getData()
    local x = isFinite(px) and px or 0.0
    local y = isFinite(py) and py or 0.0
    local velX = isFinite(vx) and vx or 0.0
    local velY = isFinite(vy) and vy or 0.0
    local anchorDist = Data.COOLDOWN_SCOUT_ANCHOR_DIST or 195.0

    local dirX, dirY
    local speedKmh = M.computeVehicleSpeedKmh(velX, velY, 0)
    local velLen = math.sqrt((velX * velX) + (velY * velY))
    if speedKmh > 10.0 and velLen > 1e-6 then
        dirX = velX / velLen
        dirY = velY / velLen
    else
        local heading = isFinite(headingDeg) and headingDeg or 0.0
        local rad = math.rad(heading)
        dirX = -math.sin(rad)
        dirY = math.cos(rad)
    end

    return x + (dirX * anchorDist), y + (dirY * anchorDist), dirX, dirY
end

function M.getPoliceSpawnPolicy(phase, maxVehicles, searchRadius)
    local Data = getData()
    local profileCap = tonumber(maxVehicles) or 0
    if not isFinite(profileCap) then
        profileCap = 0
    end
    profileCap = math.max(0, math.floor(profileCap))

    if phase == "COOLDOWN" then
        local scoutMax = Data.COOLDOWN_SCOUT_MAX_UNITS or 1
        local cap = (maxVehicles == nil) and scoutMax or ((profileCap > 0) and math.min(profileCap, scoutMax) or 0)
        return {
            allowSpawn = (cap > 0),
            isCooldownScout = true,
            minRadius = Data.COOLDOWN_SCOUT_MIN_DIST or 160,
            maxRadius = Data.COOLDOWN_SCOUT_MAX_DIST or 230,
            minPlayerDistance = Data.COOLDOWN_SCOUT_MIN_PLAYER_DIST or 140,
            maxPlayerDistance = Data.COOLDOWN_SCOUT_MAX_PLAYER_DIST or 250,
            anchor = "ahead",
            maxVehicles = cap,
            despawnRadius = Data.COOLDOWN_DESPAWN_RADIUS or 420,
        }
    end

    if phase == "SEARCH" then
        local r = (isFinite(searchRadius) and searchRadius > 0)
            and searchRadius
            or ((Data.SEARCH_ZONE_RADIUS and Data.SEARCH_ZONE_RADIUS[1]) or 220)
        local cap = (profileCap > 0) and math.max(2, math.ceil(profileCap * 0.6)) or 0
        local despawnR = Data.COOLDOWN_DESPAWN_RADIUS or 420
        local minPlayerDist = Data.SEARCH_SPAWN_MIN_PLAYER_DIST or 110
        local maxPlayerDist = Data.SEARCH_SPAWN_MAX_PLAYER_DIST or 250
        return {
            allowSpawn = true,
            minRadius = r * 0.75,
            maxRadius = r * 1.15,
            minPlayerDistance = minPlayerDist,
            maxPlayerDistance = math.max(minPlayerDist, maxPlayerDist),
            anchor = "lkp",
            maxVehicles = cap,
            despawnRadius = despawnR,
        }
    end

    return {
        allowSpawn = true,
        minRadius = Data.SPAWN_MIN_RADIUS,
        maxRadius = Data.SPAWN_MAX_RADIUS,
        minPlayerDistance = Data.SPAWN_MIN_RADIUS,
        anchor = "cluster",
        maxVehicles = profileCap,
        despawnRadius = Data.DESPAWN_RADIUS,
    }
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

-- ============================================================================
-- Wave 3: Squad Roles, Interceptor Projection, Vehicle Swap Stealth & Hidden Cooldown
-- ============================================================================

function M.assignPoliceSquadRoles(units, targetPhase)
    local roles = {}
    if type(units) ~= "table" or #units == 0 then
        return roles
    end

    if targetPhase == "SEARCH" or targetPhase == "COOLDOWN" then
        for i = 1, #units do
            local u = units[i]
            if type(u) == "table" then
                local key = (u.id ~= nil) and u.id or i
                roles[key] = "SEARCHER"
            end
        end
        return roles
    end

    local totalUnits = 0
    local rhinoCount = 0
    local nonRhinos = {}
    for i = 1, #units do
        local u = units[i]
        if type(u) == "table" then
            totalUnits = totalUnits + 1
            local key = (u.id ~= nil) and u.id or i
            local model = tonumber(u.model or u.vehModel) or 0
            if model == 432 then
                roles[key] = "PURSUER"
                rhinoCount = rhinoCount + 1
            else
                local rawDist = tonumber(u.dist or u.distToTarget)
                local dist = isFinite(rawDist) and rawDist or math.huge
                nonRhinos[#nonRhinos + 1] = {
                    key = key,
                    idNum = tonumber(u.id) or i,
                    order = i,
                    dist = dist,
                }
            end
        end
    end

    table.sort(nonRhinos, function(a, b)
        if math.abs(a.dist - b.dist) > 1e-4 then
            return a.dist < b.dist
        end
        if a.idNum ~= b.idNum then
            return a.idNum < b.idNum
        end
        return a.order < b.order
    end)

    local initialPursuersTotal = (totalUnits >= 3) and 2 or 1
    local nonRhinoPursuerSlots = math.max(0, initialPursuersTotal - rhinoCount)
    local nonRhinoInterceptorSlots = 2
    local pursuerCount = rhinoCount
    local interceptorCount = 0

    for k = 1, #nonRhinos do
        local entry = nonRhinos[k]
        local role
        if k <= nonRhinoPursuerSlots then
            role = "PURSUER"
            pursuerCount = pursuerCount + 1
        elseif k <= (nonRhinoPursuerSlots + nonRhinoInterceptorSlots) then
            role = "INTERCEPTOR"
            interceptorCount = interceptorCount + 1
        else
            if pursuerCount <= interceptorCount then
                role = "PURSUER"
                pursuerCount = pursuerCount + 1
            else
                role = "INTERCEPTOR"
                interceptorCount = interceptorCount + 1
            end
        end
        roles[entry.key] = role
    end

    return roles
end

function M.computeInterceptorPoint(targetX, targetY, velX, velY)
    local Data = getData()
    local x = isFinite(targetX) and targetX or 0.0
    local y = isFinite(targetY) and targetY or 0.0
    local vx = isFinite(velX) and velX or 0.0
    local vy = isFinite(velY) and velY or 0.0
    local leadSec = Data.INTERCEPTOR_LEAD_SEC or 5.0
    local maxDist = Data.INTERCEPTOR_MAX_LEAD_DIST or 140.0

    local dx = vx * leadSec
    local dy = vy * leadSec
    local dist = math.sqrt((dx * dx) + (dy * dy))
    if dist > maxDist and dist > 1e-6 then
        local scale = maxDist / dist
        dx = dx * scale
        dy = dy * scale
    end
    return x + dx, y + dy
end

function M.recordSeenVehicle(state, playerId, vehicle)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil or vehicle == nil then
        return false
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false
    end
    rec.lastSeenVehicle = vehicle
    return true
end

function M.tryActivateVehicleSwapStealth(state, playerId, newVehicle, hasAnyLOS)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil or newVehicle == nil then
        return false, false
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 then
        return false, false
    end
    if hasAnyLOS == true then
        rec.lastSeenVehicle = newVehicle
        return false, false
    end
    if newVehicle == rec.lastSeenVehicle then
        return false, false
    end
    local wasActive = (rec.vehicleSwapStealth == true)
    rec.vehicleSwapStealth = true
    local shouldNotify = (not wasActive) and (rec.vehicleSwapNotified ~= true)
    if shouldNotify then
        rec.vehicleSwapNotified = true
    end
    return true, shouldNotify
end

function M.clearVehicleSwapStealth(state, playerId, seenVehicle)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local rec = state.players[playerId]
    if not rec then
        return false
    end
    local wasActive = (rec.vehicleSwapStealth == true)
    rec.vehicleSwapStealth = false
    rec.vehicleSwapNotified = false
    if seenVehicle ~= nil then
        rec.lastSeenVehicle = seenVehicle
    end
    return wasActive
end

function M.isVehicleSwapStealthActive(state, playerId)
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return false
    end
    local rec = state.players[playerId]
    return rec ~= nil and (rec.stars or 0) >= 1 and rec.vehicleSwapStealth == true
end

function M.isPlayerInsideAnyPoliceCone(playerX, playerY, policeUnits, visionRange)
    local Data = getData()
    if not isFinite(playerX) or not isFinite(playerY) or type(policeUnits) ~= "table" or #policeUnits == 0 then
        return false
    end
    local defaultRange = (isFinite(visionRange) and visionRange > 0)
        and visionRange
        or (Data.VISION_RANGE_NORMAL or 75.0)
    local minDot = math.cos(math.rad(Data.VISION_CONE_HALF_ANGLE_DEG or 60.0))

    for i = 1, #policeUnits do
        local u = policeUnits[i]
        if type(u) == "table" and isFinite(u.x) and isFinite(u.y) then
            local uRange = (isFinite(u.range) and u.range > 0) and u.range or defaultRange
            local dx = playerX - u.x
            local dy = playerY - u.y
            local dist = math.sqrt((dx * dx) + (dy * dy))
            if dist < 1e-4 then
                return true
            end
            if dist <= uRange then
                local rotZ = isFinite(u.rotZ) and u.rotZ or 0.0
                local rad = math.rad(rotZ)
                local fwdX = -math.sin(rad)
                local fwdY = math.cos(rad)
                local dot = ((dx / dist) * fwdX) + ((dy / dist) * fwdY)
                if dot >= (minDot - 1e-6) then
                    return true
                end
            end
        end
    end
    return false
end

function M.updateHiddenCooldownState(state, playerId, hasAnyLOS, inAnyCone, speedKmh, nowMs)
    local Data = getData()
    if type(state) ~= "table" or type(state.players) ~= "table" or playerId == nil then
        return 1.0, false
    end
    local rec = state.players[playerId]
    if not rec or (rec.stars or 0) < 1 or rec.phase ~= "COOLDOWN" then
        if rec then
            rec.hiddenSinceMs = nil
            rec.cooldownBoosted = false
        end
        return 1.0, false
    end

    local now = tonumber(nowMs) or 0
    local spd = tonumber(speedKmh)
    local maxKmh = Data.HIDDEN_COOLDOWN_MAX_KMH or 10.0
    local delayMs = Data.HIDDEN_COOLDOWN_DELAY_MS or 4000
    local boostRate = Data.HIDDEN_COOLDOWN_RATE or 1.75

    local canHide = (hasAnyLOS ~= true) and (inAnyCone ~= true) and isFinite(spd) and (spd < maxKmh)
    if not canHide then
        rec.hiddenSinceMs = nil
        rec.cooldownBoosted = false
        return 1.0, false
    end

    if rec.hiddenSinceMs == nil then
        rec.hiddenSinceMs = now
        rec.cooldownBoosted = false
        return 1.0, false
    end

    if (now - rec.hiddenSinceMs) > delayMs then
        rec.cooldownBoosted = true
        return boostRate, true
    end

    rec.cooldownBoosted = false
    return 1.0, false
end

return M
