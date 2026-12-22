#!/usr/bin/env lua
-- kindler.lua
-- Main entry point for Kindler build system (COMPLETE WITH ALL GENERATORS)

-- Get kindler directory
local function get_kindler_dir()
    local info = debug.getinfo(1, "S")
    if info and info.source then
        local script_path = info.source:sub(2)
        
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
            -- Installed as <prefix>/bin/kindler and <prefix>/share/kindler
            local share = (dir:match("^(.*)/[^/]+$") or "") .. "/share/kindler"
            test = io.open(share .. "/lib/diagnostics.lua", "r")
            if test then
                test:close()
                return share
            end
        end
    end
    
    local test = io.open("./lib/diagnostics.lua", "r")
    if test then
        test:close()
        return "."
    end
    
    test = io.open("../lib/diagnostics.lua", "r")
    if test then
        test:close()
        return ".."
    end
    
    io.stderr:write("Error: Cannot locate Kindler installation\n")
    os.exit(1)
end

local KINDLER_DIR = get_kindler_dir()

package.path = KINDLER_DIR .. "/?.lua;" .. package.path

local diag = require("lib.diagnostics")
local cache_lib = require("lib.cache")
local bootstrap = require("lib.bootstrap")
local project_lib = require("lib.project")
local conditions = require("lib.conditions")
local generator_make = require("lib.generator_make")
local generator_gmake = require("lib.generator_gmake")
local generator_ninja = require("lib.generator_ninja")
local modules = require("lib.modules")

local VERSION = "0.1.0-dev"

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

local function load_cache()
    local cache_path = get_cache_path()
    
    if not cache_lib.is_valid(cache_path) then
        diag.error("E301")
    end
    
    local cache_data, err = cache_lib.read(cache_path)
    if not cache_data then
        diag.error("E302", tostring(err))
    end
    
    return bootstrap.refresh_hints(cache_data, KINDLER_DIR)
end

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

local function select_build_tool(project, available_tools, cli_override)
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
    
    local export_default = project.project["export-default"]
    
    if export_default == "any" then
        if available_tools.ninja then return "ninja" end
        if available_tools.gmake then return "gmake" end
        if available_tools.make then return "make" end
        diag.error("E307")
    end
    
    if available_tools[export_default] then
        return export_default
    end
    
    diag.warn("W305", "requested: " .. export_default)
    if available_tools.make then return "make" end
    if available_tools.gmake then return "gmake" end
    if available_tools.ninja then return "ninja" end
    
    diag.error("E307")
end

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
    
    if not force and cache_lib.is_valid(cache_path) then
        diag.info("Cache already exists and is valid: " .. cache_path)
        diag.info("Use --force to re-bootstrap")
        os.exit(0)
    end
    
    local cache_data = bootstrap.bootstrap(KINDLER_DIR, not interactive)
    
    diag.info("\nWriting cache to: " .. cache_path)
    local ok, err = cache_lib.write(cache_path, cache_data)
    if not ok then
        diag.error("E302", "write failed: " .. tostring(err))
    end
    
    diag.info("Bootstrap complete!")
    diag.info("\nCache written: " .. cache_path)
    diag.info("Default compiler: " .. cache_data.default_compiler)
end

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
    
    diag.info("\nAvailable Build Tools:")
    local tools = detect_build_tools()
    for tool, available in pairs(tools) do
        if available then
            diag.info("  * " .. tool)
        end
    end
end

local function cmd_generate(args)
    local project_file = nil
    local config_name = "release"
    local target_override = nil
    local all_configs = false
    local option_values = {}
    
    local i = 1
    while i <= #args do
        local arg = args[i]
        
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler generate [options]")
            print("\nOptions:")
            print("  --file=<path>       Project file to use (default: auto-detect)")
            print("  --config=<n>        Configuration to generate (default: release)")
            print("  --all-configs       Generate all configurations")
            print("  --target=<type>     Override build system (make|gmake|ninja|any)")
            print("  -D<option>=<value>  Set a project option (see: kindler options)")
            print("  --help, -h          Show this help")
            os.exit(0)
        elseif arg:match("^%-D") then
            local name, value = arg:match("^%-D([^=]+)=(.*)$")
            if not name then
                name, value = arg:match("^%-D(.+)$"), true
            end
            if not name then
                diag.fatal("expected -D<option>=<value>")
            end
            option_values[name] = value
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
    
    local cache_data = load_cache()
    
    diag.info("=== Kindler Generate ===\n")
    
    local project = project_lib.load(project_file, cache_data, option_values)
    local compiler, compiler_name = project_lib.get_compiler(project, cache_data)
    
    diag.info("Selected compiler: " .. compiler_name)
    
    local loaded_modules = modules.load_modules(project, KINDLER_DIR)
    
    local context = modules.create_context(
        project,
        cache_data,
        compiler,
        compiler_name,
        KINDLER_DIR,
        project_file
    )
    
    if #loaded_modules > 0 then
        diag.info("\n=== Executing post-parse hooks ===")
        modules.execute_hook("post-parse", loaded_modules, context)
    end
    
    local available_tools = detect_build_tools()
    local build_tool = select_build_tool(project, available_tools, target_override)
    
    diag.info("Target build system: " .. build_tool)
    
    local configs_to_generate = {}
    if all_configs then
        for cfg_name, _ in pairs(project.config) do
            table.insert(configs_to_generate, cfg_name)
        end
        table.sort(configs_to_generate)
    else
        table.insert(configs_to_generate, config_name)
    end
    
    if #loaded_modules > 0 then
        diag.info("\n=== Executing pre-generate hooks ===")
        modules.execute_hook("pre-generate", loaded_modules, context)
    end
    
    for _, cfg in ipairs(configs_to_generate) do
        diag.info("\nGenerating: " .. cfg .. " configuration")
        
        local output_content
        local output_filename
        local generator
        
        if build_tool == "make" then
            generator = generator_make
            output_content = generator.generate(project, compiler, compiler_name, cache_data, cfg)
            output_filename = all_configs and ("Makefile." .. cfg) or "Makefile"
        elseif build_tool == "gmake" then
            generator = generator_gmake
            output_content = generator.generate(project, compiler, compiler_name, cache_data, cfg)
            output_filename = all_configs and ("GNUmakefile." .. cfg) or "GNUmakefile"
        elseif build_tool == "ninja" then
            generator = generator_ninja
            output_filename = all_configs and ("build." .. cfg .. ".ninja") or "build.ninja"
            output_content = generator.generate(project, compiler, compiler_name, cache_data, cfg, output_filename)
        else
            diag.fatal("unknown build tool: " .. build_tool)
        end
        
        local filename = generator.write(output_content, output_filename)
        
        diag.info("Generated: " .. filename)
    end
    
    if #loaded_modules > 0 then
        diag.info("\n=== Executing post-generate hooks ===")
        modules.execute_hook("post-generate", loaded_modules, context)
    end
    
    diag.info("\nGeneration complete")
    diag.info("\nTo build, run:")
    if build_tool == "ninja" then
        diag.info(all_configs and "  ninja -f build.release.ninja" or "  ninja")
    elseif build_tool == "gmake" then
        if all_configs then
            diag.info("  gmake -f GNUmakefile.release")
        else
            diag.info("  gmake")
        end
    else
        if all_configs then
            diag.info("  make -f Makefile.release")
        else
            diag.info("  make")
        end
    end
end

local function cmd_options(args)
    local project_file = nil
    for _, arg in ipairs(args) do
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler options [--file=<path>]")
            print("  Lists the options a project declares, with their defaults")
            os.exit(0)
        elseif arg:match("^%-%-file=") then
            project_file = arg:match("^%-%-file=(.+)$")
        else
            diag.fatal("unknown option: " .. arg)
        end
    end
    
    local project = project_lib.parse(project_file)
    local _, decls, order = conditions.resolve_options(project)
    if #order == 0 then
        diag.info("This project declares no options")
        return
    end
    for _, name in ipairs(order) do
        local decl = decls[name]
        local kind = decl.type
        if kind == "choice" then
            local choices = {}
            for _, c in ipairs(decl.choices) do table.insert(choices, tostring(c)) end
            kind = table.concat(choices, "|")
        end
        diag.info(string.format("  -D%s=<%s>  (default: %s)", name, kind, tostring(decl.default)))
        if decl.description then
            diag.info("      " .. decl.description)
        end
    end
end

local function cmd_import(args)
    local options = {}
    for _, arg in ipairs(args) do
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler import [options] [directory]")
            print("\nConverts a basic Meson or CMake project to a .kindler file. The project is")
            print("read, never run. Anything that cannot be converted is listed.")
            print("\nOptions:")
            print("  --from=<meson|cmake>  Which build files to read (default: auto-detect)")
            print("  --output=<path>       File to write (default: <directory>/<project>.kindler)")
            print("  --stdout              Print the result instead of writing a file")
            print("  --force, -f           Overwrite an existing file")
            print("  --help, -h            Show this help")
            os.exit(0)
        elseif arg:match("^%-%-from=") then
            options.from = arg:match("^%-%-from=(.+)$")
        elseif arg:match("^%-%-output=") then
            options.output = arg:match("^%-%-output=(.+)$")
        elseif arg == "--stdout" then
            options.stdout = true
        elseif arg == "--force" or arg == "-f" then
            options.force = true
        elseif arg:match("^%-") or options.dir then
            diag.fatal("unknown option: " .. arg)
        else
            options.dir = arg
        end
    end
    require("lib.import").run(options)
end

local function cmd_version()
    print("Kindler " .. VERSION)
end

local function cmd_help()
    print("Kindler " .. VERSION .. " - Declarative build system for UNIX")
    print("\nUsage: kindler <command> [options]")
    print("\nCommands:")
    print("  bootstrap    Bootstrap the system (one-time setup)")
    print("  generate     Generate build files from .kindler project")
    print("  options      List the options a project declares")
    print("  import       Convert a Meson or CMake project to .kindler")
    print("  info         Show cached system information")
    print("  version      Show version")
    print("  help         Show this help")
    print("\nRun 'kindler <command> --help' for command-specific help")
end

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
    elseif command == "options" then
        cmd_options(args)
    elseif command == "import" then
        cmd_import(args)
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

local ok, err = xpcall(function() main(arg) end, debug.traceback)
if not ok then
    diag.fatal("internal error, please report this\n" .. tostring(err))
end
