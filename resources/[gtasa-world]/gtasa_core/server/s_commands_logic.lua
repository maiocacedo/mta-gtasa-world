-- luacheck: globals GtasaCommandsLogic
GtasaCommandsLogic = GtasaCommandsLogic or {}
local M = GtasaCommandsLogic

M.MAX_MONEY = 99999999

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function parseIntegerInRange(raw, minV, maxV)
    local num = tonumber(raw)
    if not isFiniteNumber(num) then
        return nil
    end
    local intVal = math.floor(num)
    if intVal ~= num then
        return nil
    end
    if minV ~= nil and intVal < minV then
        return nil
    end
    if maxV ~= nil and intVal > maxV then
        return nil
    end
    return intVal
end

local function checkIsAdmin(ctx)
    if type(ctx) ~= "table" then
        return false
    end
    if type(ctx.isAdmin) == "function" then
        return ctx.isAdmin() == true
    end
    return ctx.isAdmin == true
end

function M.executeAjudaCommand()
    local text = "[GTASA Coop] Comandos e Mecanicas: "
        .. "/salvar (em safehouses), Lojas (Ammu-Nation / Fast-Food), "
        .. "Assalto a lojas (apontar arma ao atendente), Pay 'n' Spray ($100 limpa estrelas de todos no carro), "
        .. "Cumplice (entrar em veiculo de procurado compartilha estrelas)."
    return true, text
end

M.getHelpText = M.executeAjudaCommand
M.handleAjuda = M.executeAjudaCommand

function M.executeGtasaCommand(ctx, subcmd, ...)
    if not checkIsAdmin(ctx) then
        return false, "Permissao negada (Admin requerido)."
    end

    local args
    if type(subcmd) == "table" then
        args = {}
        for i = 2, #subcmd do
            args[i - 1] = subcmd[i]
        end
        subcmd = subcmd[1]
    else
        args = { ... }
    end

    if type(subcmd) ~= "string" or subcmd == "" then
        return false, "Uso: /gtasa <status|get|set|wanted|weather|time|givemoney|saveall>"
    end

    local cmd = string.lower(subcmd)

    if cmd == "status" then
        local clusters = (ctx.getClusters and ctx.getClusters()) or {}
        local usage = (ctx.getPoolUsage and ctx.getPoolUsage()) or {
            vehicles = { traffic = 0, police = 0, total = 0, max = 70 },
            peds = { traffic = 0, peds = 0, police = 0, total = 0, max = 100 },
        }
        local v = usage.vehicles or { traffic = 0, police = 0, total = 0, max = 70 }
        local p = usage.peds or { traffic = 0, peds = 0, police = 0, total = 0, max = 100 }
        local navSource = "n/a"
        if type(ctx.getNavStats) == "function" then
            local stats = ctx.getNavStats()
            if type(stats) == "table" and stats.source then
                navSource = tostring(stats.source)
            end
        end
        local fmt = "[GTASA Status] Clusters: %d | Vehicles: %d/%d (traffic=%d, police=%d)"
            .. " | Peds: %d/%d (traffic=%d, peds=%d, police=%d) | Nav: %s"
        local msg = string.format(
            fmt,
            #clusters,
            v.total or 0,
            v.max or 70,
            v.traffic or 0,
            v.police or 0,
            p.total or 0,
            p.max or 100,
            p.traffic or 0,
            p.peds or 0,
            p.police or 0,
            navSource
        )
        return true, msg
    elseif cmd == "get" then
        local param = args[1]
        if param ~= nil and param ~= "" then
            local val = nil
            if ctx.getConfig then
                val = ctx.getConfig(param)
            end
            if val == nil then
                return false, "Parametro desconhecido: " .. tostring(param)
            end
            return true, string.format("[GTASA] %s = %s", tostring(param), tostring(val)), val
        end
        local allCfg = (ctx.getAllConfig and ctx.getAllConfig()) or {}
        local keys = {}
        for k, _ in pairs(allCfg) do
            table.insert(keys, tostring(k))
        end
        table.sort(keys)
        local parts = {}
        for i = 1, #keys do
            local k = keys[i]
            local entry = allCfg[k]
            if type(entry) == "table" and entry.value ~= nil then
                if entry.min ~= nil and entry.max ~= nil then
                    table.insert(
                        parts,
                        string.format(
                            "%s=%s [%s..%s]",
                            k,
                            tostring(entry.value),
                            tostring(entry.min),
                            tostring(entry.max)
                        )
                    )
                else
                    table.insert(parts, string.format("%s=%s", k, tostring(entry.value)))
                end
            else
                table.insert(parts, k .. "=" .. tostring(entry))
            end
        end
        return true, "[GTASA Config] " .. table.concat(parts, ", "), allCfg
    elseif cmd == "set" then
        local param = args[1]
        local rawValue = args[2]
        if type(param) ~= "string" or param == "" or rawValue == nil then
            return false, "Uso: /gtasa set <param> <valor>"
        end
        if type(ctx.setConfig) ~= "function" then
            return false, "Servico de configuracao indisponivel."
        end
        local ok, err = ctx.setConfig(param, rawValue)
        if not ok then
            return false, tostring(err or "Valor invalido.")
        end
        local updated = nil
        if ctx.getConfig then
            updated = ctx.getConfig(param)
        end
        if updated == nil then
            updated = rawValue
        end
        return true, string.format("[GTASA] %s atualizado para %s", param, tostring(updated))
    elseif cmd == "wanted" then
        local targetName = args[1]
        local stars = parseIntegerInRange(args[2], 0, 6)
        if type(targetName) ~= "string" or targetName == "" or stars == nil then
            return false, "Uso: /gtasa wanted <jogador> <0-6>"
        end
        if type(ctx.onWanted) == "function" then
            local ok, msg = ctx.onWanted(targetName, stars)
            if not ok then
                return false, tostring(msg or "Falha ao ajustar nivel de procurado.")
            end
            return true, tostring(msg or string.format("[GTASA] Wanted de %s ajustado para %d.", targetName, stars))
        end
        return true, string.format("[GTASA] Wanted de %s ajustado para %d.", targetName, stars)
    elseif cmd == "weather" then
        local weatherId = parseIntegerInRange(args[1], 0, 255)
        if weatherId == nil then
            return false, "Uso: /gtasa weather <0-255>"
        end
        if type(ctx.onWeather) == "function" then
            local ok, msg = ctx.onWeather(weatherId)
            if not ok then
                return false, tostring(msg or "Falha ao alterar clima.")
            end
            return true, tostring(msg or string.format("[GTASA] Clima alterado para %d.", weatherId))
        end
        return true, string.format("[GTASA] Clima alterado para %d.", weatherId)
    elseif cmd == "time" then
        local hour = parseIntegerInRange(args[1], 0, 23)
        local minute = parseIntegerInRange(args[2], 0, 59)
        if hour == nil or minute == nil then
            return false, "Uso: /gtasa time <0-23> <0-59>"
        end
        if type(ctx.onTime) == "function" then
            local ok, msg = ctx.onTime(hour, minute)
            if not ok then
                return false, tostring(msg or "Falha ao alterar horario.")
            end
            return true, tostring(msg or string.format("[GTASA] Horario alterado para %02d:%02d.", hour, minute))
        end
        return true, string.format("[GTASA] Horario alterado para %02d:%02d.", hour, minute)
    elseif cmd == "givemoney" then
        local targetName = args[1]
        local amountNum = tonumber(args[2])
        if type(targetName) ~= "string" or targetName == "" or not isFiniteNumber(amountNum) then
            return false, "Uso: /gtasa givemoney <jogador> <valor>"
        end
        if math.abs(amountNum) > M.MAX_MONEY then
            return false, string.format("Valor fora do limite permitido (-%d a %d).", M.MAX_MONEY, M.MAX_MONEY)
        end
        local amount = math.floor(amountNum)
        if type(ctx.onGiveMoney) == "function" then
            local ok, msg = ctx.onGiveMoney(targetName, amount)
            if not ok then
                return false, tostring(msg or "Falha ao ajustar saldo.")
            end
            return true, tostring(msg or string.format("[GTASA] Saldo de %s ajustado em $%d.", targetName, amount))
        end
        return true, string.format("[GTASA] Saldo de %s ajustado em $%d.", targetName, amount)
    elseif cmd == "saveall" then
        if type(ctx.onSaveAll) == "function" then
            local ok, msg = ctx.onSaveAll()
            if not ok then
                return false, tostring(msg or "Falha ao salvar perfis.")
            end
            return true, tostring(msg or "[GTASA] Todos os perfis foram salvos.")
        end
        return true, "[GTASA] Todos os perfis foram salvos."
    end

    return false, "Subcomando desconhecido: " .. tostring(subcmd)
end

M.dispatch = M.executeGtasaCommand
M.handleGtasa = M.executeGtasaCommand
M.execute = M.executeGtasaCommand

return M
