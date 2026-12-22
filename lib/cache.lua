-- lib/cache.lua
-- Simple Lua source-based cache for portability across architectures

local M = {}

-- Serialize a Lua table to a string (simple cases only)
local function serialize(tbl, indent)
    indent = indent or 0
    local spaces = string.rep("  ", indent)
    local lines = {}
    
    table.insert(lines, "{\n")
    
    for k, v in pairs(tbl) do
        local key
        if type(k) == "string" and k:match("^[%a_][%w_]*$") then
            key = k
        elseif type(k) == "number" then
            key = "[" .. tostring(k) .. "]"
        else
            key = "[" .. string.format("%q", tostring(k)) .. "]"
        end
        
        local value
        if type(v) == "table" then
            value = serialize(v, indent + 1)
        elseif type(v) == "string" then
            value = string.format("%q", v)
        elseif type(v) == "number" or type(v) == "boolean" then
            value = tostring(v)
        elseif v == nil then
            value = "nil"
        else
            value = string.format("%q", tostring(v))
        end
        
        table.insert(lines, spaces .. "  " .. key .. " = " .. value .. ",\n")
    end
    
    table.insert(lines, spaces .. "}")
    return table.concat(lines)
end

-- Write cache to file
function M.write(path, data)
    local dir = path:match("(.*/)")
    if dir then
        os.execute("mkdir -p " .. dir)
    end
    
    local f, err = io.open(path, "w")
    if not f then
        return nil, "failed to write cache: " .. tostring(err)
    end
    
    f:write("-- Kindler cache (Lua source format)\n")
    f:write("-- Generated: " .. os.date("%Y-%m-%d %H:%M:%S") .. "\n\n")
    f:write("return " .. serialize(data) .. "\n")
    f:close()
    
    return true
end

-- Read cache from file
function M.read(path)
    local f = io.open(path, "r")
    if not f then
        return nil, "cache not found: " .. path
    end
    f:close()
    
    local chunk, err = loadfile(path)
    if not chunk then
        return nil, "failed to load cache: " .. tostring(err)
    end
    
    local ok, data = pcall(chunk)
    if not ok then
        return nil, "failed to execute cache: " .. tostring(data)
    end
    
    return data
end

-- Check if cache is valid and fresh
function M.is_valid(path, max_age_days)
    max_age_days = max_age_days or 30
    
    local f = io.open(path, "r")
    if not f then return false end
    f:close()
    
    -- Try different stat commands for portability
    local stat = io.popen("stat -c %Y " .. path .. " 2>/dev/null || stat -f %m " .. path .. " 2>/dev/null")
    if not stat then return true end
    
    local mtime = stat:read("*n")
    stat:close()
    
    if not mtime then return true end
    
    local age_seconds = os.time() - mtime
    local age_days = age_seconds / 86400
    
    return age_days < max_age_days
end

return M
