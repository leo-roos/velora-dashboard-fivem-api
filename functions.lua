function table.merge(t1, t2)
    for k, v in pairs(t2) do
        t1[k] = v
    end
    return t1
end

function table.deep_merge(t1, t2)
    for k, v in pairs(t2) do
        if type(v) == "table" and type(t1[k]) == "table" then
            table.deep_merge(t1[k], v)
        else
            t1[k] = v
        end
    end
    return t1
end

function table.contains(t, element)
    for _, value in pairs(t) do
        if value == element then
            return true
        end
    end
    return false
end

function deep_compare(t1, t2)
    if t1 == t2 then return true end
    if type(t1) ~= "table" or type(t2) ~= "table" then return false end

    for k, v1 in pairs(t1) do
        local v2 = t2[k]
        if v2 == nil or not deep_compare(v1, v2) then
            return false
        end
    end

    for k in pairs(t2) do
        if t1[k] == nil then
            return false
        end
    end

    return true
end

function find_diff(t1, t2, path)
    path = path or "root"
    if t1 == t2 then return nil end
    if type(t1) ~= "table" or type(t2) ~= "table" then
        return string.format("%s | current: %s (%s) ~= cached: %s (%s)", path, tostring(t1), type(t1), tostring(t2), type(t2))
    end
    for k, v1 in pairs(t1) do
        local diff = find_diff(v1, t2[k], path .. "." .. tostring(k))
        if diff then return diff end
    end
    for k, v2 in pairs(t2) do
        if t1[k] == nil then
            return string.format("%s.%s | missing in current (cached was %s)", path, tostring(k), tostring(v2))
        end
    end
    return nil
end

function deep_clone(orig)
    if type(orig) ~= "table" then return orig end
    local copy = {}
    for k, v in pairs(orig) do
        copy[deep_clone(k)] = deep_clone(v)
    end
    return copy
end
