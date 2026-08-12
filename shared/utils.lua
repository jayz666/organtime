Utils = {}

---Pick a random entry from a sequential table.
function Utils.pickRandom(list)
    if not list or #list == 0 then return nil end
    return list[math.random(1, #list)]
end

---Generate an id such as `DONOR-1234` or `CNT123456`.
function Utils.randomId(prefix, min, max)
    return ('%s%s'):format(prefix, math.random(min or 100000, max or 999999))
end

function Utils.clamp(value, min, max)
    if value < min then return min end
    if value > max then return max end
    return value
end

---True when `value` is present in a sequential table.
function Utils.contains(list, value)
    if not list then return false end
    for _, entry in ipairs(list) do
        if entry == value then return true end
    end
    return false
end

---Remove entries whose `expiresAt` is in the past, in place.
function Utils.removeExpired(list, now)
    now = now or os.time()
    for i = #list, 1, -1 do
        if list[i].expiresAt and list[i].expiresAt < now then
            table.remove(list, i)
        end
    end
    return list
end

function Utils.formatTimestamp(timestamp, fallback)
    if not timestamp then return fallback or '?' end
    return os.date('%Y-%m-%d %H:%M:%S', timestamp)
end

---Map organ name -> field value (e.g. `label` or `price`).
function Utils.mapOrgans(field)
    local result = {}
    for _, organ in ipairs(Config.Organs) do
        result[organ.name] = organ[field]
    end
    return result
end
