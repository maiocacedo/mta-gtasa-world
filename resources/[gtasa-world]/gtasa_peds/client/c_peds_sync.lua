-- luacheck: globals root resourceRoot localPlayer source
-- luacheck: globals isElement isElementSyncer isPedDead getElementPosition setElementRotation
-- luacheck: globals setPedControlState setPedCameraRotation addEvent addEventHandler removeEventHandler
-- luacheck: globals triggerServerEvent getTickCount setTimer killTimer isTimer
-- luacheck: globals GtasaPedsData

local Data = GtasaPedsData
local syncedPeds = {}
local syncTimer = nil
local lastGunfireSentMs = -10000
local lastWaypointRequestByPed = {}

local WAYPOINT_REACH_DIST = 2.0
local WAYPOINT_REQUEST_COOLDOWN_MS = 1000
local MELEE_SPRINT_DIST = 2.5
local MELEE_PUNCH_DIST = 2.2
local EXPLOSION_ALERT_RADIUS = 120

addEvent("gtasa:pedSyncState", true)

local function clearPedControls(ped)
    if not isElement(ped) or type(setPedControlState) ~= "function" then
        return
    end
    setPedControlState(ped, "forwards", false)
    setPedControlState(ped, "walk", false)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "fire", false)
end

local function requestWaypointsThrottled(ped, nowMs)
    local lastReq = lastWaypointRequestByPed[ped]
    if not lastReq or (nowMs - lastReq) >= WAYPOINT_REQUEST_COOLDOWN_MS then
        lastWaypointRequestByPed[ped] = nowMs
        triggerServerEvent("gtasa:peds:requestWaypoints", resourceRoot, ped)
    end
end

local function applyPedMovementHeading(ped, st, dx, dy, isMoving)
    local heading = Data.computeHeadingMTA(dx, dy)
    if type(setPedCameraRotation) == "function" then
        local camRot = Data.computePedCameraRotation(dx, dy)
        setPedCameraRotation(ped, camRot)
        -- Only snap body rotation initially or while stationary; while walking/running
        -- GTA:SA smoothly aligns the ped to camera rotation without jitter/spinning.
        if not isMoving or not st.rotInitialized then
            setElementRotation(ped, 0, 0, heading)
            st.rotInitialized = true
        end
    else
        setElementRotation(ped, 0, 0, heading)
    end
end

local function updateWalkPed(ped, st, px, py, nowMs)
    local wps = st.waypoints
    if type(wps) ~= "table" or #wps == 0 then
        clearPedControls(ped)
        requestWaypointsThrottled(ped, nowMs)
        return
    end

    local idx = st.wpIdx or 1
    local wp = wps[idx]
    if not wp then
        requestWaypointsThrottled(ped, nowMs)
        clearPedControls(ped)
        return
    end

    local dx = wp.x - px
    local dy = wp.y - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    if dist <= WAYPOINT_REACH_DIST then
        idx = idx + 1
        st.wpIdx = idx
        wp = wps[idx]
        if not wp then
            requestWaypointsThrottled(ped, nowMs)
            clearPedControls(ped)
            return
        end
        dx = wp.x - px
        dy = wp.y - py
    end

    applyPedMovementHeading(ped, st, dx, dy, true)
    setPedControlState(ped, "forwards", true)
    setPedControlState(ped, "walk", true)
    setPedControlState(ped, "sprint", false)
    setPedControlState(ped, "fire", false)
end

local function updateFleePed(ped, st, px, py)
    local tx = tonumber(st.threatX) or px
    local ty = tonumber(st.threatY) or py
    local dx = px - tx
    local dy = py - ty
    if dx == 0 and dy == 0 then
        dx = 1
    end

    applyPedMovementHeading(ped, st, dx, dy, true)
    setPedControlState(ped, "forwards", true)
    setPedControlState(ped, "walk", false)
    setPedControlState(ped, "sprint", true)
    setPedControlState(ped, "fire", false)
end

local function updateMeleePed(ped, st, px, py)
    local target = st.target
    if not isElement(target) or isPedDead(target) then
        clearPedControls(ped)
        return
    end

    local tx, ty = getElementPosition(target)
    local dx = tx - px
    local dy = ty - py
    local dist = math.sqrt((dx * dx) + (dy * dy))
    local moving = dist >= MELEE_PUNCH_DIST
    applyPedMovementHeading(ped, st, dx, dy, moving)

    if dist > MELEE_SPRINT_DIST then
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", true)
        setPedControlState(ped, "fire", false)
    elseif dist >= MELEE_PUNCH_DIST then
        setPedControlState(ped, "forwards", true)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "fire", false)
    else
        st.punchPhase = not st.punchPhase
        setPedControlState(ped, "forwards", false)
        setPedControlState(ped, "walk", false)
        setPedControlState(ped, "sprint", false)
        setPedControlState(ped, "fire", st.punchPhase)
    end
end

local function runClientSyncTick()
    if type(isElementSyncer) ~= "function" or type(setPedControlState) ~= "function" then
        return
    end
    local nowMs = getTickCount()
    local toRemove = {}

    for ped, st in pairs(syncedPeds) do
        if not isElement(ped) or isPedDead(ped) then
            table.insert(toRemove, ped)
        elseif isElementSyncer(ped) then
            local px, py = getElementPosition(ped)
            if st.mode == "walk" then
                updateWalkPed(ped, st, px, py, nowMs)
            elseif st.mode == "flee" then
                updateFleePed(ped, st, px, py)
            elseif st.mode == "fight_melee" then
                updateMeleePed(ped, st, px, py)
            else
                clearPedControls(ped)
            end
        end
    end

    for i = 1, #toRemove do
        local ped = toRemove[i]
        syncedPeds[ped] = nil
        lastWaypointRequestByPed[ped] = nil
    end
end

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function selectWalkWaypointIndex(waypoints, px, py)
    if type(waypoints) ~= "table" or #waypoints == 0 then
        return 1
    end
    if not isFiniteNumber(px) or not isFiniteNumber(py) then
        return 1
    end

    local nearestIdx = 1
    local bestDistSq = math.huge
    for i = 1, #waypoints do
        local wp = waypoints[i]
        if type(wp) == "table" and isFiniteNumber(wp.x) and isFiniteNumber(wp.y) then
            local dx = wp.x - px
            local dy = wp.y - py
            local dSq = (dx * dx) + (dy * dy)
            if dSq < bestDistSq then
                bestDistSq = dSq
                nearestIdx = i
            end
        end
    end

    local reachSq = WAYPOINT_REACH_DIST * WAYPOINT_REACH_DIST
    local idx = nearestIdx
    while idx <= #waypoints do
        local cur = waypoints[idx]
        if type(cur) ~= "table" or not isFiniteNumber(cur.x) or not isFiniteNumber(cur.y) then
            idx = idx + 1
        else
            local dx = cur.x - px
            local dy = cur.y - py
            if ((dx * dx) + (dy * dy)) <= reachSq then
                idx = idx + 1
            elseif idx < #waypoints then
                local nxt = waypoints[idx + 1]
                if type(nxt) == "table" and isFiniteNumber(nxt.x) and isFiniteNumber(nxt.y) then
                    local segX = nxt.x - cur.x
                    local segY = nxt.y - cur.y
                    local relX = px - cur.x
                    local relY = py - cur.y
                    if ((relX * segX) + (relY * segY)) > 0 then
                        idx = idx + 1
                    else
                        break
                    end
                else
                    break
                end
            else
                if #waypoints >= 2 then
                    local prev = waypoints[idx - 1]
                    if type(prev) == "table" and isFiniteNumber(prev.x) and isFiniteNumber(prev.y) then
                        local segX = cur.x - prev.x
                        local segY = cur.y - prev.y
                        local relX = px - cur.x
                        local relY = py - cur.y
                        if ((relX * segX) + (relY * segY)) > 0 then
                            idx = idx + 1
                        end
                    end
                end
                break
            end
        end
    end

    return idx
end

local function handlePedSyncState(packet)
    if type(packet) ~= "table" or not isElement(packet.ped) then
        return
    end
    local ped = packet.ped
    if packet.mode == "despawn" then
        clearPedControls(ped)
        syncedPeds[ped] = nil
        lastWaypointRequestByPed[ped] = nil
        return
    end

    local mode = packet.mode or "walk"
    local waypoints = packet.waypoints or {}
    local wpIdx = 1
    if mode == "walk" and #waypoints > 0 then
        local px, py = getElementPosition(ped)
        wpIdx = selectWalkWaypointIndex(waypoints, px, py)
    end

    syncedPeds[ped] = {
        ped = ped,
        mode = mode,
        waypoints = waypoints,
        wpIdx = wpIdx,
        target = packet.target,
        threatX = packet.threatX,
        threatY = packet.threatY,
        seq = packet.seq or 1,
        punchPhase = false,
    }
end

local function notifyServerGunfire(alertType, ex, ey, ez)
    local nowMs = getTickCount()
    if (nowMs - lastGunfireSentMs) < Data.GUNFIRE_THROTTLE_MS then
        return
    end
    lastGunfireSentMs = nowMs
    if alertType == "explosion" and isFiniteNumber(ex) and isFiniteNumber(ey) then
        triggerServerEvent(
            "gtasa:peds:reportGunfire",
            resourceRoot,
            "explosion",
            ex,
            ey,
            isFiniteNumber(ez) and ez or 0
        )
    else
        triggerServerEvent("gtasa:peds:reportGunfire", resourceRoot, "gunfire")
    end
end

local function handleClientWeaponFire(weapon)
    if type(weapon) == "number" and weapon >= 22 and weapon <= 39 then
        notifyServerGunfire("gunfire")
    elseif type(weapon) == "number" and (weapon == 16 or weapon == 18) then
        notifyServerGunfire("gunfire")
    end
end

local function handleClientExplosion(ex, ey, ez)
    if not isFiniteNumber(ex) or not isFiniteNumber(ey) then
        return
    end
    if isElement(localPlayer) then
        local lx, ly = getElementPosition(localPlayer)
        local dx = ex - lx
        local dy = ey - ly
        if ((dx * dx) + (dy * dy)) > (EXPLOSION_ALERT_RADIUS * EXPLOSION_ALERT_RADIUS) then
            return
        end
    end
    notifyServerGunfire("explosion", ex, ey, ez)
end

local function handleClientElementDestroy()
    local ped = source
    syncedPeds[ped] = nil
    lastWaypointRequestByPed[ped] = nil
end

local handleClientResourceStop
handleClientResourceStop = function()
    if syncTimer and isTimer(syncTimer) then
        killTimer(syncTimer)
        syncTimer = nil
    end
    for ped, _ in pairs(syncedPeds) do
        clearPedControls(ped)
    end
    syncedPeds = {}
    lastWaypointRequestByPed = {}

    if type(removeEventHandler) == "function" then
        removeEventHandler("gtasa:pedSyncState", resourceRoot, handlePedSyncState)
        if localPlayer then
            removeEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
        end
        removeEventHandler("onClientExplosion", root, handleClientExplosion)
        removeEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
        removeEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop)
    end
end

syncTimer = setTimer(runClientSyncTick, Data.SYNC_TICK_MS, 0)

addEventHandler("gtasa:pedSyncState", resourceRoot, handlePedSyncState)
if localPlayer then
    addEventHandler("onClientPlayerWeaponFire", localPlayer, handleClientWeaponFire)
end
addEventHandler("onClientExplosion", root, handleClientExplosion)
addEventHandler("onClientElementDestroy", root, handleClientElementDestroy)
addEventHandler("onClientResourceStop", resourceRoot, handleClientResourceStop, false)
