-- luacheck: globals GtasaConfigSchema
GtasaConfigSchema = GtasaConfigSchema or {}
local M = GtasaConfigSchema

M.KEYS = {
    "traffic_density",
    "ped_density",
    "angry_ped_chance",
    "angry_driver_chance",
    "keep_weapons_on_wasted",
    "friendly_fire",
    "enable_army_rhino",
    "minute_duration_ms",
    "robbery_cooldown_sec",
    "armed_ped_chance",
    "ragdoll_knockback",
    "police_radar_cones",
}

M.SCHEMA = {
    traffic_density = {
        type = "number",
        min = 0.0,
        max = 1.0,
        default = 1.0,
    },
    ped_density = {
        type = "number",
        min = 0.0,
        max = 1.0,
        default = 1.0,
    },
    angry_ped_chance = {
        type = "number",
        min = 0.0,
        max = 1.0,
        default = 0.35,
    },
    angry_driver_chance = {
        type = "number",
        min = 0.0,
        max = 1.0,
        default = 0.30,
    },
    keep_weapons_on_wasted = {
        type = "boolean",
        default = false,
    },
    friendly_fire = {
        type = "boolean",
        default = true,
    },
    enable_army_rhino = {
        type = "boolean",
        default = true,
    },
    minute_duration_ms = {
        type = "number",
        min = 1000,
        max = 60000,
        default = 60000,
    },
    robbery_cooldown_sec = {
        type = "number",
        min = 30,
        max = 1800,
        default = 300,
    },
    armed_ped_chance = {
        type = "number",
        min = 0.0,
        max = 1.0,
        default = 0.12,
    },
    ragdoll_knockback = {
        type = "boolean",
        default = true,
    },
    police_radar_cones = {
        type = "boolean",
        default = true,
    },
}

local function trim(s)
    return (string.gsub(s, "^%s*(.-)%s*$", "%1"))
end

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function M.getSpec(key)
    if type(key) ~= "string" then
        return nil
    end
    return rawget(M.SCHEMA, key)
end

function M.getDefaults()
    local out = {}
    for i = 1, #M.KEYS do
        local k = M.KEYS[i]
        out[k] = M.SCHEMA[k].default
    end
    return out
end

function M.validateAndParse(key, rawValue)
    if type(key) ~= "string" then
        return false, nil, "Chave de configuracao invalida."
    end
    local spec = rawget(M.SCHEMA, key)
    if not spec then
        return false, nil, "Parametro desconhecido: " .. tostring(key)
    end

    if spec.type == "number" then
        local num = nil
        if type(rawValue) == "number" then
            num = rawValue
        elseif type(rawValue) == "string" then
            local cleaned = trim(rawValue)
            if cleaned ~= "" then
                num = tonumber(cleaned)
            end
        end

        if not isFiniteNumber(num) then
            return false, nil, "Valor numerico invalido para " .. key
        end
        if spec.min ~= nil and num < spec.min then
            return false, nil, string.format(
                "Valor fora da faixa para %s (min %s, max %s)",
                key,
                tostring(spec.min),
                tostring(spec.max)
            )
        end
        if spec.max ~= nil and num > spec.max then
            return false, nil, string.format(
                "Valor fora da faixa para %s (min %s, max %s)",
                key,
                tostring(spec.min),
                tostring(spec.max)
            )
        end
        return true, num, nil
    elseif spec.type == "boolean" then
        if type(rawValue) == "boolean" then
            return true, rawValue, nil
        elseif type(rawValue) == "string" then
            local cleaned = string.lower(trim(rawValue))
            if cleaned == "true" or cleaned == "1" then
                return true, true, nil
            elseif cleaned == "false" or cleaned == "0" then
                return true, false, nil
            end
        end
        return false, nil, "Valor booleano invalido para " .. key .. " (use true ou false)"
    end

    return false, nil, "Tipo de parametro nao suportado: " .. tostring(spec.type)
end

return M
