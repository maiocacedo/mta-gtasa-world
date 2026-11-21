-- luacheck: globals GtasaMath
GtasaMath = GtasaMath or {}
local M = GtasaMath

function M.dist2D(x1, y1, x2, y2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    return math.sqrt((dx * dx) + (dy * dy))
end

function M.dist3D(x1, y1, z1, x2, y2, z2)
    local dx = (tonumber(x2) or 0) - (tonumber(x1) or 0)
    local dy = (tonumber(y2) or 0) - (tonumber(y1) or 0)
    local dz = (tonumber(z2) or 0) - (tonumber(z1) or 0)
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz))
end

function M.clamp(v, minV, maxV)
    local num = tonumber(v) or 0
    local lo = tonumber(minV) or 0
    local hi = tonumber(maxV) or 0
    if lo > hi then
        lo, hi = hi, lo
    end
    if num < lo then
        return lo
    end
    if num > hi then
        return hi
    end
    return num
end

function M.normalizeAngleDeg(a)
    local deg = (tonumber(a) or 0) % 360
    if deg < 0 then
        deg = deg + 360
    end
    return deg
end

function M.angleDiffDeg(a, b)
    local na = M.normalizeAngleDeg(a)
    local nb = M.normalizeAngleDeg(b)
    local diff = (nb - na + 180) % 360 - 180
    return diff
end

function M.getRegionAt(x, y, _z)
    local px = tonumber(x) or 0
    local py = tonumber(y) or 0

    if px >= 0 and px <= 3000 and py >= -2900 and py <= -600 then
        return "LS"
    end
    if px <= -1100 and py >= -1200 and py <= 1600 then
        return "SF"
    end
    if px >= 800 and py >= 650 then
        return "LV"
    end
    return "COUNTRYSIDE"
end

return M
