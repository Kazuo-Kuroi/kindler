-- lib/bootstrap.lua
-- Platform detection and compiler discovery (WITH DIAGNOSTICS)

local diag = require("lib.diagnostics")
local M = {}

-- Execute a shell command and return output
local function exec(cmd)
    local handle = io.popen(cmd .. " 2>/dev/null")
    if not handle then return nil end
    local result = handle:read("*a")
    handle:close()
    return result and result:gsub("%s+$", "") or nil
end

-- Detect operating system
local function detect_os()
    local uname_s = exec("uname -s")
    local uname_r = exec("uname -r")
    
    if not uname_s then
        diag.error("E310", "failed to run uname")
    end
    
    local os_name = uname_s:lower()
    
    -- Map uname output to our hint names
    local os_map = {
        linux = "linux",
        netbsd = "netbsd",
        freebsd = "freebsd",
        irix = "irix65",
        irix64 = "irix65",
        sunos = "solaris",
    }
    
    local detected = os_map[os_name]
    if not detected then
        diag.error("E308", "uname reported: " .. uname_s)
    end
    
    return {
        name = detected,
        version = uname_r,
        arch = exec("uname -m") or "unknown",
        uname_s = uname_s,
        uname_r = uname_r,
    }
end

-- Check if a file is executable
local function is_executable(path)
    local result = exec("test -x " .. path .. " && echo yes")
    return result == "yes"
end

-- Try to get compiler version
local function get_compiler_version(path, version_flag)
    version_flag = version_flag or "--version"
    local output = exec(path .. " " .. version_flag)
    if not output then return nil end
    
    -- Try to extract version number
    local version = output:match("Version%s+(%d+%.%d+%.%d+[%w]*)") or  -- MIPSpro
                    output:match("version%s+(%d+%.%d+%.%d+)") or        -- Clang
                    output:match("%(GCC%)%s+(%d+%.%d+%.%d+)") or        -- GCC
                    output:match("(%d+%.%d+%.%d+)") or
                    output:match("(%d+%.%d+)") or
                    "unknown"
    
    return {
        raw = output,
        version = version,
    }
end

-- Detect compilers based on OS hints
local function detect_compilers(os_hints, kindler_dir)
    if not os_hints or not os_hints.compilers then
        diag.error("E304", "OS hints contain no compiler list")
    end
    
    local found = {}
    
    for _, compiler_name in ipairs(os_hints.compilers) do
        -- Load compiler hints
        local hints_path = kindler_dir .. "/hints/compiler/" .. compiler_name .. ".lua"
        
        local f = io.open(hints_path, "r")
        if not f then
            diag.warn("W307", "missing hints for: " .. compiler_name)
            goto continue
        end
        f:close()
        
        local chunk, err = loadfile(hints_path)
        if not chunk then
            diag.warn("W307", "couldn't load hints for " .. compiler_name .. ": " .. tostring(err))
            goto continue
        end
        
        local ok, compiler_hints = pcall(chunk)
        if not ok then
            diag.warn("W307", "error in hints for " .. compiler_name .. ": " .. tostring(compiler_hints))
            goto continue
        end
        
        -- Get the hints table
        compiler_hints = compiler_hints[compiler_name] or compiler_hints
        
        if not compiler_hints["compiler.drivers"] then
            diag.warn("W307", "no drivers for: " .. compiler_name)
            goto continue
        end
        
        -- Try each driver path
        for _, driver_path in ipairs(compiler_hints["compiler.drivers"]) do
            if is_executable(driver_path) then
                local version_info = get_compiler_version(
                    driver_path,
                    compiler_hints.version_flag
                )
                
                found[compiler_name] = {
                    name = compiler_name,
                    path = driver_path,
                    drivers = compiler_hints["compiler.drivers"],
                    version = version_info and version_info.version or "unknown",
                    version_raw = version_info and version_info.raw or "",
                    hints = compiler_hints,
                }
                
                break
            end
        end
        
        ::continue::
    end
    
    if next(found) == nil then
        diag.error("E304")
    end
    
    return found
end

-- Interactive OS detection
local function interactive_detect_os()
    diag.info("\n=== Kindler Bootstrap ===")
    diag.info("\nDetecting operating system...")
    
    local os_info = detect_os()
    
    diag.info("Detected: " .. os_info.uname_s .. " " .. os_info.version .. " (" .. os_info.arch .. ")")
    
    io.write("Is this correct? [Y/n]: ")
    io.flush()
    local answer = io.read("*l")
    
    if answer:lower() == "n" then
        diag.fatal("Please report this detection failure to the Kindler project")
    end
    
    return os_info
end

-- Interactive compiler selection
local function interactive_select_compiler(compilers)
    diag.info("\nFound compilers:")
    
    local compiler_list = {}
    local idx = 1
    for name, info in pairs(compilers) do
        table.insert(compiler_list, {name = name, info = info})
        local drivers = table.concat(info.drivers or {info.path}, ", ")
        diag.info(string.format("  %d) %s %s (%s)", idx, name, info.version, drivers))
        idx = idx + 1
    end
    
    if #compiler_list == 1 then
        diag.info("\nUsing: " .. compiler_list[1].name)
        return compiler_list[1].name, compiler_list[1].info
    end
    
    io.write("\nSelect default compiler [1]: ")
    io.flush()
    local choice = io.read("*l")
    if choice == "" then choice = "1" end
    local num = tonumber(choice)
    
    if not num or num < 1 or num > #compiler_list then
        diag.fatal("invalid choice: " .. choice)
    end
    
    return compiler_list[num].name, compiler_list[num].info
end

-- Full interactive bootstrap
function M.bootstrap_interactive(kindler_dir)
    -- Detect OS
    local os_info = interactive_detect_os()
    
    -- Load OS hints
    local hints_path = kindler_dir .. "/hints/os/" .. os_info.name .. ".lua"
    local f = io.open(hints_path, "r")
    if not f then
        diag.error("E308", "no hints for: " .. os_info.name)
    end
    f:close()
    
    local chunk, err = loadfile(hints_path)
    if not chunk then
        diag.fatal("couldn't load OS hints: " .. tostring(err))
    end
    
    local ok, os_hints = pcall(chunk)
    if not ok then
        diag.fatal("error in OS hints: " .. tostring(os_hints))
    end
    
    -- Get the hints table
    os_hints = os_hints[os_info.name] or os_hints
    
    -- Detect compilers
    diag.info("\nScanning for compilers...")
    local compilers = detect_compilers(os_hints, kindler_dir)
    
    -- Select default compiler
    local default_compiler, compiler_info = interactive_select_compiler(compilers)
    
    -- Build cache structure
    local cache = {
        timestamp = os.time(),
        os = {
            name = os_info.name,
            version = os_info.version,
            arch = os_info.arch,
            hints = os_hints,
        },
        compilers = compilers,
        default_compiler = default_compiler,
    }
    
    diag.info("\n=== Bootstrap Complete ===")
    return cache
end

return M

