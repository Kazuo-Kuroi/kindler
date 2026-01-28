#!/usr/bin/env lua
-- kindler.lua
-- Main entry point for Kindler build system (WITH DIAGNOSTICS)

-- Get kindler directory
local function get_kindler_dir()
    -- Method 1: Use debug info to find script location
    local info = debug.getinfo(1, "S")
    if info and info.source then
        local script_path = info.source:sub(2)
        
        -- Try to resolve symlinks (different commands for different OSes)
        local readlink_cmds = {
            "readlink -f '%s' 2>/dev/null",
            "realpath '%s' 2>/dev/null",
            "greadlink -f '%s' 2>/dev/null",
        }
        
        for _, cmd_template in ipairs(readlink_cmds) do
            local cmd = string.format(cmd_template, script_path)
            local handle = io.popen(cmd)
            if handle then
                local resolved = handle:read("*l")
                handle:close()
                if resolved and resolved ~= "" and resolved ~= script_path then
                    script_path = resolved
                    break
                end
            end
        end
        
        local dir = script_path:match("^(.+)/[^/]+$")
        if dir then
            local test = io.open(dir .. "/lib/diagnostics.lua", "r")
            if test then
                test:close()
                return dir
            end
        end
    end
    
    -- Method 2: Check current directory
    local test = io.open("./lib/diagnostics.lua", "r")
    if test then
        test:close()
        return "."
    end
    
    -- Method 3: Check parent directory
    test = io.open("../lib/diagnostics.lua", "r")
    if test then
        test:close()
        return ".."
    end
    
    -- Failed
    io.stderr:write("Error: Cannot locate Kindler installation\n")
    io.stderr:write("Searched for lib/diagnostics.lua in:\n")
    io.stderr:write("  - Script directory\n")
    io.stderr:write("  - Current directory (.)\n")
    io.stderr:write("  - Parent directory (..)\n")
    os.exit(1)
end

local KINDLER_DIR = get_kindler_dir()

-- Set up package path
package.path = KINDLER_DIR .. "/?.lua;" .. package.path

local diag = require("lib.diagnostics")
local cache_lib = require("lib.cache")
local bootstrap = require("lib.bootstrap")
local project_lib = require("lib.project")
local generator_make = require("lib.generator_make")

local VERSION = "0.1.0-dev"

-- Get cache path
local function get_cache_path()
    local home = os.getenv("HOME") or "."
    local handle = io.popen("hostname 2>/dev/null")
    local hostname = "localhost"
    if handle then
        hostname = handle:read("*l") or "localhost"
        handle:close()
    end
    hostname = hostname:gsub("[^%w%-]", "_")
    return home .. "/.config/kindler/cache/" .. hostname .. ".lua"
end

-- Load cache or error
local function load_cache()
    local cache_path = get_cache_path()
    
    if not cache_lib.is_valid(cache_path) then
        diag.error("E301")
    end
    
    local cache_data, err = cache_lib.read(cache_path)
    if not cache_data then
        diag.error("E302", tostring(err))
    end
    
    return cache_data
end

-- Detect which build tools are available
local function detect_build_tools()
    local tools = {}
    
    local handle = io.popen("which make 2>/dev/null")
    if handle then
        local result = handle:read("*l")
        handle:close()
        if result and result ~= "" then
            tools.make = true
        end
    end
    
    handle = io.popen("which gmake 2>/dev/null")
    if handle then
        local result = handle:read("*l")
        handle:close()
        if result and result ~= "" then
            tools.gmake = true
        end
    end
    
    handle = io.popen("which ninja 2>/dev/null")
    if handle then
        local result = handle:read("*l")
        handle:close()
        if result and result ~= "" then
            tools.ninja = true
        end
    end
    
    return tools
end

-- Select build tool based on preferences
local function select_build_tool(project, available_tools, cli_override)
    -- CLI override takes precedence
    if cli_override then
        if cli_override == "any" then
            if available_tools.ninja then return "ninja" end
            if available_tools.gmake then return "gmake" end
            if available_tools.make then return "make" end
            diag.error("E307")
        end
        
        if not available_tools[cli_override] then
            diag.warn("W305", "requested: " .. cli_override)
        else
            return cli_override
        end
    end
    
    -- Project preference
    local export_default = project.project["export-default"]
    
    if export_default == "any" then
        if available_tools.ninja then return "ninja" end
        if available_tools.gmake then return "gmake" end
        if available_tools.make then return "make" end
        diag.error("E307")
    end
    
    -- Specific tool requested
    if available_tools[export_default] then
        return export_default
    end
    
    -- Requested tool not available, fall back
    diag.warn("W305", "requested: " .. export_default)
    if available_tools.make then return "make" end
    if available_tools.gmake then return "gmake" end
    if available_tools.ninja then return "ninja" end
    
    diag.error("E307")
end

-- Command: bootstrap
local function cmd_bootstrap(args)
    local force = false
    local interactive = true
    
    for _, arg in ipairs(args) do
        if arg == "--force" or arg == "-f" then
            force = true
        elseif arg == "--auto" then
            interactive = false
        elseif arg == "--help" or arg == "-h" then
            print("Usage: kindler bootstrap [--force] [--auto]")
            print("  --force, -f    Force re-bootstrap even if cache exists")
            print("  --auto         Non-interactive mode (auto-detect everything)")
            os.exit(0)
        end
    end
    
    local cache_path = get_cache_path()
    
    -- Check if cache already exists
    if not force and cache_lib.is_valid(cache_path) then
        diag.info("Cache already exists and is valid: " .. cache_path)
        diag.info("Use --force to re-bootstrap")
        os.exit(0)
    end
    
    if not interactive then
        diag.fatal("Non-interactive bootstrap not yet implemented")
    end
    
    -- Run interactive bootstrap
    local cache_data = bootstrap.bootstrap_interactive(KINDLER_DIR)
    
    -- Write cache
    diag.info("\nWriting cache to: " .. cache_path)
    local ok, err = cache_lib.write(cache_path, cache_data)
    if not ok then
        diag.error("E302", "write failed: " .. tostring(err))
    end
    
    diag.info("Bootstrap complete!")
    diag.info("\nCache written: " .. cache_path)
    diag.info("Default compiler: " .. cache_data.default_compiler)
end

-- Command: info
local function cmd_info()
    local cache_path = get_cache_path()
    
    if not cache_lib.is_valid(cache_path) then
        diag.error("E301")
    end
    
    local cache_data, err = cache_lib.read(cache_path)
    if not cache_data then
        diag.error("E302", tostring(err))
    end
    
    diag.info("=== Kindler System Info ===")
    diag.info("\nCache: " .. cache_path)
    diag.info("Generated: " .. os.date("%Y-%m-%d %H:%M:%S", cache_data.timestamp))
    diag.info("\nOperating System:")
    diag.info("  Name: " .. cache_data.os.name)
    diag.info("  Version: " .. cache_data.os.version)
    diag.info("  Architecture: " .. cache_data.os.arch)
    
    diag.info("\nCompilers:")
    for name, info in pairs(cache_data.compilers) do
        local default_marker = (name == cache_data.default_compiler) and " (default)" or ""
        diag.info("  " .. name .. " " .. info.version .. default_marker)
        diag.info("    Path: " .. info.path)
    end
    
    -- Show available build tools
    diag.info("\nAvailable Build Tools:")
    local tools = detect_build_tools()
    for tool, available in pairs(tools) do
        if available then
            diag.info("  * " .. tool)
        end
    end
end

-- Command: generate
local function cmd_generate(args)
    local project_file = nil
    local config_name = "release"
    local target_override = nil
    local all_configs = false
    
    -- Parse arguments
    local i = 1
    while i <= #args do
        local arg = args[i]
        
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler generate [options]")
            print("\nOptions:")
            print("  --file=<path>       Project file to use (default: auto-detect)")
            print("  --config=<name>     Configuration to generate (default: release)")
            print("  --all-configs       Generate all configurations")
            print("  --target=<type>     Override build system (make|gmake|ninja|any)")
            print("  --help, -h          Show this help")
            os.exit(0)
        elseif arg:match("^%-%-file=") then
            project_file = arg:match("^%-%-file=(.+)$")
        elseif arg:match("^%-%-config=") then
            config_name = arg:match("^%-%-config=(.+)$")
        elseif arg == "--all-configs" then
            all_configs = true
        elseif arg:match("^%-%-target=") then
            target_override = arg:match("^%-%-target=(.+)$")
        else
            diag.fatal("unknown option: " .. arg)
        end
        
        i = i + 1
    end
    
    -- Load cache
    local cache_data = load_cache()
    
    -- Load project
    diag.info("=== Kindler Generate ===\n")
    local project = project_lib.load(project_file, cache_data)
    
    -- Get compiler
    local compiler, compiler_name = project_lib.get_compiler(project, cache_data)
    
    diag.info("Selected compiler: " .. compiler_name)
    
    -- Detect available build tools
    local available_tools = detect_build_tools()
    
    -- Select build tool
    local build_tool = select_build_tool(project, available_tools, target_override)
    
    diag.info("Target build system: " .. build_tool)
    
    -- Determine which configs to generate
    local configs_to_generate = {}
    if all_configs then
        for cfg_name, _ in pairs(project.config) do
            table.insert(configs_to_generate, cfg_name)
        end
    else
        table.insert(configs_to_generate, config_name)
    end
    
    -- Generate for each config
    for _, cfg in ipairs(configs_to_generate) do
        diag.info("\nGenerating: " .. cfg .. " configuration")
        
        local output_content, err
        local output_filename
        
        if build_tool == "make" then
            output_content = generator_make.generate(project, compiler, compiler_name, cache_data, cfg)
            if all_configs then
                output_filename = "Makefile." .. cfg
            else
                output_filename = "Makefile"
            end
        elseif build_tool == "gmake" then
            diag.fatal("GNU Make generator not yet implemented")
        elseif build_tool == "ninja" then
            diag.fatal("Ninja generator not yet implemented")
        else
            diag.fatal("unknown build tool: " .. build_tool)
        end
        
        -- Write output
        local filename = generator_make.write(output_content, output_filename)
        
        diag.info("Generated: " .. filename)
    end
    
    diag.info("\nGeneration complete")
    diag.info("\nTo build, run:")
    if build_tool == "ninja" then
        diag.info("  ninja")
    else
        if all_configs then
            diag.info("  make -f Makefile.release")
        else
            diag.info("  make")
        end
    end
end

-- Command: version
local function cmd_version()
    print("Kindler " .. VERSION)
end

-- Command: help
local function cmd_help()
    print("Kindler " .. VERSION .. " - Declarative build system for UNIX")
    print("\nUsage: kindler <command> [options]")
    print("\nCommands:")
    print("  bootstrap    Bootstrap the system (one-time setup)")
    print("  generate     Generate build files from .kindler project")
    print("  info         Show cached system information")
    print("  version      Show version")
    print("  help         Show this help")
    print("\nRun 'kindler <command> --help' for command-specific help")
end

-- Main dispatcher
local function main(args)
    if #args == 0 then
        cmd_help()
        os.exit(0)
    end
    
    local command = table.remove(args, 1)
    
    if command == "bootstrap" then
        cmd_bootstrap(args)
    elseif command == "generate" then
        cmd_generate(args)
    elseif command == "info" then
        cmd_info()
    elseif command == "version" then
        cmd_version()
    elseif command == "help" or command == "--help" or command == "-h" then
        cmd_help()
    else
        diag.fatal("Unknown command: " .. command .. "\nRun 'kindler help' for usage")
    end
end

-- Entry point
if not pcall(main, arg) then
    os.exit(1)
end
