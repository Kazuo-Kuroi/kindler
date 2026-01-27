-- lib/util.lua
-- Common utility functions for Kindler

local M = {}

-- Execute a shell command and return output (trimmed)
function M.exec(cmd)
    local handle = io.popen(cmd .. " 2>/dev/null")
    if not handle then return nil end
    local result = handle:read("*a")
    handle:close()
    return result and result:gsub("%s+$", "") or nil
end

-- Check if a file exists and is readable
function M.file_exists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

-- Check if a file is executable
function M.is_executable(path)
    local result = M.exec("test -x " .. path .. " && echo yes")
    return result == "yes"
end

-- Get the directory where kindler.lua is located
function M.get_kindler_dir()
    local info = debug.getinfo(2, "S")
    if not info then return "." end
    local script_path = info.source:sub(2) -- remove '@' prefix
    local dir = script_path:match("(.*/)")
    return dir or "."
end

-- Prompt user for input
function M.prompt(question, default)
    if default then
        io.write(question .. " [" .. default .. "]: ")
    else
        io.write(question .. ": ")
    end
    io.flush()
    local answer = io.read("*l")
    if answer == "" and default then
        return default
    end
    return answer
end

-- Yes/no prompt
function M.prompt_yn(question, default_yes)
    local default = default_yes and "Y/n" or "y/N"
    local answer = M.prompt(question .. " [" .. default .. "]", "")
    answer = answer:lower()
    
    if answer == "" then
        return default_yes
    end
    
    return answer == "y" or answer == "yes"
end

-- Print error and exit
function M.fatal(msg)
    io.stderr:write("Error: " .. msg .. "\n")
    os.exit(1)
end

-- Print warning
function M.warn(msg)
    io.stderr:write("Warning: " .. msg .. "\n")
end

-- Print info message
function M.info(msg)
    io.stdout:write(msg .. "\n")
end

return M
