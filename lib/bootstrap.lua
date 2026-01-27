-- lib/bootstrap.lua
-- Platform detection and compiler discovery (interactive mode)

local util = require("lib.util")
local M = {}

-- Detect operating system
local function detect_os()
    local uname_s = util.exec("uname -s")
    local uname_r = util.exec("uname -r")
    
    if not uname_s then
        return nil, "failed to run uname"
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
        return nil, "unknown OS: " .. uname_s
    end
    
    return {
        name = detected,
        version = uname_r,
        arch = util.exec("uname -m") or "unknown",
        uname_s = uname_s,
        uname_r = uname_r,
    }
end

-- Try to get compiler version
local function get_compiler_version(path, version_flag)
    version_flag = version_flag or "--version"
    local output = util.exec(path .. " " .. version_flag)
    if not output then return nil end
    
    -- Try to extract version number
    -- Handle various formats:
    --   GCC: "gcc (GCC) 11.4.0"
    --   Clang: "clang version 14.0.0"
    --   MIPSpro: "MIPSpro Compilers: Version 7.4.4m"
    local version = output:match("Version%s+(%d+%.%d+%.%d+[%w]*)") or  -- MIPSpro format
                    output:match("version%s+(%d+%.%d+%.%d+)") or        -- Clang format
                    output:match("%(GCC%)%s+(%d+%.%d+%.%d+)") or        -- GCC format
                    output:match("(%d+%.%d+%.%d+)") or                  -- Generic x.y.z
                    output:match("(%d+%.%d+)") or                       -- Generic x.y
                    "unknown"
    
    return {
        raw = output,
        version = version,
    }
end

-- Detect compilers based on OS hints
local function detect_compilers(os_hints, kindler_dir)
    if not os_hints or not os_hints.compilers then
        return {}, "no compiler hints for this OS"
    end
    
    local found = {}
    
    for _, compiler_name in ipairs(os_hints.compilers) do
        -- Load compiler hints
        local hints_path = kindler_dir .. "/hints/compiler/" .. compiler_name .. ".lua"
        
        if not util.file_exists(hints_path) then
            util.warn("couldn't find hints for " .. compiler_name)
            goto continue
        end
        
        local chunk, err = loadfile(hints_path)
        if not chunk then
            util.warn("couldn't load hints for " .. compiler_name .. ": " .. tostring(err))
            goto continue
        end
        
        local ok, compiler_hints = pcall(chunk)
        if not ok then
            util.warn("error in hints for " .. compiler_name .. ": " .. tostring(compiler_hints))
            goto continue
        end
        
        -- Get the hints table (handle nested structure)
        compiler_hints = compiler_hints[compiler_name] or compiler_hints
        
        if not compiler_hints["compiler.drivers"] then
            util.warn("no drivers listed for " .. compiler_name)
            goto continue
        end
        
        -- Try each driver path
        for _, driver_path in ipairs(compiler_hints["compiler.drivers"]) do
            if util.is_executable(driver_path) then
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
                
                break -- found this compiler, move to next
            end
        end
        
        ::continue::
    end
    
    if next(found) == nil then
        return nil, "no compilers found on this system"
    end
    
    return found
end

-- Interactive OS detection
local function interactive_detect_os()
    util.info("\n=== Kindler Bootstrap ===")
    util.info("\nDetecting operating system...")
    
    local os_info, err = detect_os()
    if not os_info then
        util.fatal(err)
    end
    
    util.info("Detected: " .. os_info.uname_s .. " " .. os_info.version .. " (" .. os_info.arch .. ")")
    
    if not util.prompt_yn("Is this correct?", true) then
        util.fatal("Please report this detection failure to the Kindler project")
    end
    
    return os_info
end

-- Interactive compiler selection
local function interactive_select_compiler(compilers)
    util.info("\nFound compilers:")
    
    local compiler_list = {}
    local idx = 1
    for name, info in pairs(compilers) do
        table.insert(compiler_list, {name = name, info = info})
        local drivers = table.concat(info.drivers or {info.path}, ", ")
        util.info(string.format("  %d) %s %s (%s)", idx, name, info.version, drivers))
        idx = idx + 1
    end
    
    if #compiler_list == 1 then
        util.info("\nUsing: " .. compiler_list[1].name)
        return compiler_list[1].name, compiler_list[1].info
    end
    
    local choice = util.prompt("\nSelect default compiler", "1")
    local num = tonumber(choice)
    
    if not num or num < 1 or num > #compiler_list then
        util.fatal("invalid choice: " .. choice)
    end
    
    return compiler_list[num].name, compiler_list[num].info
end

-- Full interactive bootstrap
function M.bootstrap_interactive(kindler_dir)
    -- Detect OS
    local os_info = interactive_detect_os()
    
    -- Load OS hints
    local hints_path = kindler_dir .. "/hints/os/" .. os_info.name .. ".lua"
    if not util.file_exists(hints_path) then
        util.fatal("no hints file for " .. os_info.name .. " at " .. hints_path)
    end
    
    local chunk, err = loadfile(hints_path)
    if not chunk then
        util.fatal("couldn't load OS hints: " .. tostring(err))
    end
    
    local ok, os_hints = pcall(chunk)
    if not ok then
        util.fatal("error in OS hints: " .. tostring(os_hints))
    end
    
    -- Get the hints table (handle nested structure)
    os_hints = os_hints[os_info.name] or os_hints
    
    -- Detect compilers
    util.info("\nScanning for compilers...")
    local compilers, err = detect_compilers(os_hints, kindler_dir)
    if not compilers then
        util.fatal(err)
    end
    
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
    
    util.info("\n=== Bootstrap Complete ===")
    return cache
end

return M
