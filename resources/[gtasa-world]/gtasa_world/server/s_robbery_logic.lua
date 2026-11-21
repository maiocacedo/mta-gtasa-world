-- luacheck: globals GtasaRobberyLogic GtasaWorldData
GtasaRobberyLogic = GtasaRobberyLogic or {}
local M = GtasaRobberyLogic

M.RESTAURANT_DURATION_MS = 6000
M.RESTAURANT_PAYOUT_MIN = 250
M.RESTAURANT_PAYOUT_MAX = 800
M.RESTAURANT_KILLED_MIN = 100
M.RESTAURANT_KILLED_MAX = 250
M.AMMU_REGISTER_WINDOW_MS = 20000
M.AMMU_PAYOUT_MIN = 600
M.AMMU_PAYOUT_MAX = 1500
M.COMBAT_TIMEOUT_MS = 60000
M.DEFAULT_COOLDOWN_SEC = 300

local function rollRange(minVal, maxVal, randFn)
    local lo = math.floor(tonumber(minVal) or 0)
    local hi = math.floor(tonumber(maxVal) or lo)
    if hi < lo then
        lo, hi = hi, lo
    end
    if lo == hi then
        return lo
    end
    local val
    if type(randFn) == "function" then
        local r = randFn(lo, hi)
        if type(r) == "number" then
            if r >= 0 and r < 1 then
                val = lo + math.floor(r * (hi - lo + 1))
            else
                val = math.floor(r)
            end
        else
            val = lo
        end
    else
        val = math.random(lo, hi)
    end
    return math.max(lo, math.min(hi, val))
end

function M.createManager(opts)
    opts = opts or {}
    local defaultCooldownSec = tonumber(opts.defaultCooldownSec) or M.DEFAULT_COOLDOWN_SEC
    local stores = {}

    local function registerStore(storeId, storeType)
        if type(storeId) ~= "string" or storeId == "" then
            return false
        end
        if storeType ~= "restaurant" and storeType ~= "ammu_nation" then
            return false
        end
        stores[storeId] = {
            storeId = storeId,
            storeType = storeType,
            state = "idle",
            robber = nil,
            startedAt = nil,
            completeAt = nil,
            combatExpiresAt = nil,
            registerExpiresAt = nil,
            cooldownUntil = 0,
            cooldownSec = defaultCooldownSec,
        }
        return true
    end

    if type(opts.stores) == "table" then
        for i = 1, #opts.stores do
            local st = opts.stores[i]
            if type(st) == "table" then
                registerStore(st.id or st.storeId, st.category or st.storeType)
            end
        end
    elseif GtasaWorldData and type(GtasaWorldData.INTERIORS) == "table" then
        for i = 1, #GtasaWorldData.INTERIORS do
            local st = GtasaWorldData.INTERIORS[i]
            if st.category == "restaurant" or st.category == "ammu_nation" then
                registerStore(st.id, st.category)
            end
        end
    end

    local function refreshEntry(entry, nowMs)
        local now = tonumber(nowMs) or 0
        if entry.state == "cooldown" and now >= (entry.cooldownUntil or 0) then
            entry.state = "idle"
            entry.robber = nil
            entry.startedAt = nil
            entry.completeAt = nil
            entry.combatExpiresAt = nil
            entry.registerExpiresAt = nil
            entry.cooldownUntil = 0
        elseif entry.state == "clerk_combat" and entry.combatExpiresAt and now >= entry.combatExpiresAt then
            entry.state = "idle"
            entry.robber = nil
            entry.startedAt = nil
            entry.completeAt = nil
            entry.combatExpiresAt = nil
        elseif entry.state == "register_open" and now > (entry.registerExpiresAt or 0) then
            local cdSec = entry.cooldownSec or defaultCooldownSec
            entry.state = "cooldown"
            entry.robber = nil
            entry.startedAt = nil
            entry.completeAt = nil
            entry.combatExpiresAt = nil
            entry.cooldownUntil = (entry.registerExpiresAt or now) + (cdSec * 1000)
            entry.registerExpiresAt = nil
            if now >= entry.cooldownUntil then
                entry.state = "idle"
                entry.cooldownUntil = 0
            end
        end
    end

    local mgr = {}

    mgr.registerStore = registerStore

    function mgr.startRobbery(storeId, storeType, playerId, hasWeapon, nowMs, cooldownSec)
        if type(storeId) ~= "string" then
            return { ok = false, reason = "unknown_store" }
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return { ok = false, reason = "unknown_store" }
        end
        if playerId == nil then
            return { ok = false, reason = "invalid_player" }
        end
        if hasWeapon ~= true then
            return { ok = false, reason = "no_weapon" }
        end

        local resolvedType = storeType or entry.storeType
        if resolvedType ~= entry.storeType then
            return { ok = false, reason = "store_type_mismatch" }
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        if entry.state == "cooldown" then
            local remSec = math.max(1, math.ceil((entry.cooldownUntil - now) / 1000))
            return { ok = false, reason = "cooldown", cooldownRemainingSec = remSec }
        end
        if entry.state ~= "idle" then
            return { ok = false, reason = "already_in_progress" }
        end

        local cdSec = tonumber(cooldownSec) or defaultCooldownSec
        entry.robber = playerId
        entry.startedAt = now
        entry.cooldownSec = cdSec

        if resolvedType == "restaurant" then
            entry.state = "in_progress"
            entry.completeAt = now + M.RESTAURANT_DURATION_MS
            return {
                ok = true,
                mode = "surrender",
                wantedStars = 2,
                durationMs = M.RESTAURANT_DURATION_MS,
                storeId = storeId,
                storeType = "restaurant",
            }
        elseif resolvedType == "ammu_nation" then
            entry.state = "clerk_combat"
            entry.completeAt = nil
            entry.combatExpiresAt = now + M.COMBAT_TIMEOUT_MS
            return {
                ok = true,
                mode = "combat",
                wantedStars = 3,
                combatTimeoutMs = M.COMBAT_TIMEOUT_MS,
                storeId = storeId,
                storeType = "ammu_nation",
            }
        end

        return { ok = false, reason = "invalid_store_type" }
    end

    function mgr.completeRestaurantRobbery(storeId, playerId, nowMs, cooldownSec, randFn)
        if type(storeId) ~= "string" then
            return false, 0, "unknown_store"
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return false, 0, "unknown_store"
        end
        if entry.storeType ~= "restaurant" then
            return false, 0, "wrong_store_type"
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        if entry.state ~= "in_progress" then
            return false, 0, "not_in_progress"
        end
        if entry.robber ~= playerId then
            return false, 0, "wrong_robber"
        end
        if now < (entry.completeAt or 0) then
            return false, 0, "too_early"
        end

        local payout = rollRange(M.RESTAURANT_PAYOUT_MIN, M.RESTAURANT_PAYOUT_MAX, randFn)
        local cdSec = tonumber(cooldownSec) or entry.cooldownSec or defaultCooldownSec
        entry.state = "cooldown"
        entry.robber = nil
        entry.startedAt = nil
        entry.completeAt = nil
        entry.cooldownUntil = now + (cdSec * 1000)

        return true, payout, nil
    end

    function mgr.cancelRobbery(storeId, playerId, nowMs)
        if type(storeId) ~= "string" then
            return false, nil
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return false, nil
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        if entry.state ~= "in_progress" and entry.state ~= "clerk_combat" then
            return false, nil
        end
        if playerId ~= nil and entry.robber ~= playerId then
            return false, nil
        end

        local prevState = entry.state
        entry.state = "idle"
        entry.robber = nil
        entry.startedAt = nil
        entry.completeAt = nil
        entry.combatExpiresAt = nil
        return true, prevState
    end

    function mgr.cancelAllForPlayer(playerId, nowMs)
        local cancelled = {}
        if playerId == nil then
            return cancelled
        end
        for storeId, entry in pairs(stores) do
            if entry.robber == playerId and (entry.state == "in_progress" or entry.state == "clerk_combat") then
                local ok, prevState = mgr.cancelRobbery(storeId, playerId, nowMs)
                if ok then
                    table.insert(cancelled, { storeId = storeId, prevState = prevState })
                end
            end
        end
        return cancelled
    end

    function mgr.onClerkKilled(storeId, killerId, nowMs, cooldownSec, randFn)
        if type(storeId) ~= "string" then
            return { ok = false, reason = "unknown_store" }
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return { ok = false, reason = "unknown_store" }
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        local cdSec = tonumber(cooldownSec) or entry.cooldownSec or defaultCooldownSec

        if entry.storeType == "restaurant" then
            if entry.state == "in_progress" or entry.state == "idle" then
                local payout = rollRange(M.RESTAURANT_KILLED_MIN, M.RESTAURANT_KILLED_MAX, randFn)
                entry.state = "cooldown"
                entry.robber = nil
                entry.startedAt = nil
                entry.completeAt = nil
                entry.combatExpiresAt = nil
                entry.cooldownUntil = now + (cdSec * 1000)
                return {
                    ok = true,
                    mode = "reduced_payout",
                    payout = payout,
                    killerId = killerId,
                }
            end
            return { ok = false, reason = entry.state }
        elseif entry.storeType == "ammu_nation" then
            if entry.state == "clerk_combat" or entry.state == "idle" then
                entry.state = "register_open"
                entry.robber = killerId
                entry.combatExpiresAt = nil
                entry.registerExpiresAt = now + M.AMMU_REGISTER_WINDOW_MS
                entry.cooldownSec = cdSec
                return {
                    ok = true,
                    mode = "register_open",
                    expiresAt = entry.registerExpiresAt,
                    windowMs = M.AMMU_REGISTER_WINDOW_MS,
                }
            end
            return { ok = false, reason = entry.state }
        end

        return { ok = false, reason = "invalid_store_type" }
    end

    function mgr.claimAmmuRegister(storeId, playerId, nowMs, cooldownSec, randFn)
        if type(storeId) ~= "string" then
            return false, 0, "unknown_store"
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return false, 0, "unknown_store"
        end
        if entry.storeType ~= "ammu_nation" then
            return false, 0, "wrong_store_type"
        end
        if playerId == nil then
            return false, 0, "invalid_player"
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        if entry.state ~= "register_open" then
            return false, 0, "register_closed"
        end
        if now > (entry.registerExpiresAt or 0) then
            refreshEntry(entry, now)
            return false, 0, "register_expired"
        end

        local payout = rollRange(M.AMMU_PAYOUT_MIN, M.AMMU_PAYOUT_MAX, randFn)
        local cdSec = tonumber(cooldownSec) or entry.cooldownSec or defaultCooldownSec
        entry.state = "cooldown"
        entry.robber = nil
        entry.startedAt = nil
        entry.completeAt = nil
        entry.combatExpiresAt = nil
        entry.registerExpiresAt = nil
        entry.cooldownUntil = now + (cdSec * 1000)

        return true, payout, nil
    end

    function mgr.getStoreState(storeId, nowMs)
        if type(storeId) ~= "string" then
            return nil
        end
        local entry = rawget(stores, storeId)
        if not entry then
            return nil
        end

        local now = tonumber(nowMs) or 0
        refreshEntry(entry, now)

        local remSec = 0
        if entry.state == "cooldown" and (entry.cooldownUntil or 0) > now then
            remSec = math.ceil((entry.cooldownUntil - now) / 1000)
        end

        return {
            storeId = entry.storeId,
            storeType = entry.storeType,
            state = entry.state,
            cooldownRemainingSec = remSec,
            robber = entry.robber,
            completeAt = entry.completeAt,
            combatExpiresAt = entry.combatExpiresAt,
            registerExpiresAt = entry.registerExpiresAt,
        }
    end

    return mgr
end

return M
