-- lib/project.lua
-- Project file loader, parser, and validator

local ucl = require("lib.ucl")
local util = require("lib.util")
local M = {}

-- Default values for optional fields
local DEFAULTS = {
    project = {
        ["export-default"] = "any",
    },
    build = {
        type = "executable",
        includes = {},
        defines = {},
    },
    dependencies = {
        prefer = "any",
    },
    config = {
        release = {
            cflags = {"-O2"},
            ldflags = {},
            defines = {"NDEBUG"},
        },
    },
    install = {
        bindir = "bin",
        includedir = "include",
        mandir = "share/man",
        datadir = "share",
        libexecdir = "libexec",
    },
}

-- Apply defaults to a table
local function apply_defaults(tbl, defaults)
    if not tbl then return defaults end
    
    for key, default_value in pairs(defaults) do
        if tbl[key] == nil then
            tbl[key] = default_value
        elseif type(default_value) == "table" and type(tbl[key]) == "table" then
            tbl[key] = apply_defaults(tbl[key], default_value)
        end
    end
    
    return tbl
end

-- Validate required fields
local function validate_project(proj)
    local errors = {}
    
    -- Check project section exists
    if not proj.project then
        table.insert(errors, "missing required section: project")
        return errors
    end
    
    -- Check project.name
    if not proj.project.name or proj.project.name == "" then
        table.insert(errors, "project.name is required and must be non-empty")
    end
    
    -- Check project.lang
    if not proj.project.lang or proj.project.lang == "" then
        table.insert(errors, "project.lang is required and must be non-empty")
    end
    
    -- Check build section exists
    if not proj.build then
        table.insert(errors, "missing required section: build")
        return errors
    end
    
    -- Check build.sources
    if not proj.build.sources or type(proj.build.sources) ~= "table" or #proj.build.sources == 0 then
        table.insert(errors, "build.sources is required and must be a non-empty list")
    end
    
    -- Check install section if present
    if proj.install then
        if not proj.install.prefix or proj.install.prefix == "" then
            table.insert(errors, "install.prefix is required when install section is present")
        end
        
        -- Warn if someone tried to set libdir
        if proj.install.libdir then
            table.insert(errors, "install.libdir cannot be manually specified (determined by OS hints)")
        end
    end
    
    return errors
end

-- Generate warnings for potential issues
local function generate_warnings(proj, cache_data)
    local warnings = {}
    
    -- Check if specified compiler is available
    if proj.project.compiler then
        local found = false
        for compiler_name, _ in pairs(cache_data.compilers) do
            if compiler_name == proj.project.compiler then
                found = true
                break
            end
        end
        
        if not found then
            table.insert(warnings, "specified compiler '" .. proj.project.compiler .. "' not found in cache")
        end
    end
    
    -- Check if default compiler supports the language
    local compiler_name = proj.project.compiler or cache_data.default_compiler
    local compiler = cache_data.compilers[compiler_name]
    
    if compiler and compiler.hints and compiler.hints.languages then
        local lang_supported = false
        for _, lang in ipairs(compiler.hints.languages) do
            if lang == proj.project.lang then
                lang_supported = true
                break
            end
        end
        
        if not lang_supported then
            table.insert(warnings, "compiler '" .. compiler_name .. "' may not support language '" .. proj.project.lang .. "'")
        end
    end
    
    -- Check if source files exist
    if proj.build.sources then
        for _, src in ipairs(proj.build.sources) do
            if not util.file_exists(src) then
                table.insert(warnings, "source file not found: " .. src)
            end
        end
    end
    
    -- Check if export-default tool is available
    if proj.project["export-default"] and proj.project["export-default"] ~= "any" then
        local tool = proj.project["export-default"]
        local tool_path = util.exec("which " .. tool .. " 2>/dev/null")
        if not tool_path then
            table.insert(warnings, "export-default '" .. tool .. "' not found, will fall back to available tool")
        end
    end
    
    -- Check ABI on non-multi-ABI platforms
    if proj.build.abi then
        local os_hints = cache_data.os.hints
        if not os_hints.abi_list then
            table.insert(warnings, "build.abi specified but OS does not support multiple ABIs (ignored)")
        end
    end
    
    return warnings
end

-- Find project file in directory
local function find_project_file(dir)
    dir = dir or "."
    
    -- Get directory name
    local dir_name = dir:match("([^/]+)/?$") or "project"
    
    -- Try <dirname>.kindler first
    local preferred = dir .. "/" .. dir_name .. ".kindler"
    if util.file_exists(preferred) then
        return preferred
    end
    
    -- Find any .kindler file
    local handle = io.popen("ls " .. dir .. "/*.kindler 2>/dev/null")
    if not handle then return nil end
    
    local files = {}
    for file in handle:lines() do
        table.insert(files, file)
    end
    handle:close()
    
    if #files == 0 then
        return nil, "no .kindler file found in " .. dir
    elseif #files > 1 then
        return nil, "multiple .kindler files found, please specify with --file"
    end
    
    return files[1]
end

-- Load and parse project file
function M.load(path, cache_data)
    -- If no path specified, try to find one
    if not path then
        local found, err = find_project_file()
        if not found then
            return nil, err
        end
        path = found
    end
    
    -- Check file exists
    if not util.file_exists(path) then
        return nil, "project file not found: " .. path
    end
    
    util.info("Loading project file: " .. path)
    
    -- Parse UCL
    local ok, proj = ucl.parse_file(path)
    if not ok then
        return nil, "parse error: " .. tostring(proj)
    end
    
    -- Apply defaults
    proj.project = apply_defaults(proj.project, DEFAULTS.project)
    proj.build = apply_defaults(proj.build, DEFAULTS.build)
    
    if proj.dependencies then
        proj.dependencies = apply_defaults(proj.dependencies, DEFAULTS.dependencies)
    end
    
    if proj.install then
        proj.install = apply_defaults(proj.install, DEFAULTS.install)
    end
    
    -- Apply default config if none specified
    if not proj.config then
        proj.config = DEFAULTS.config
    end
    
    -- Set default output name if not specified
    if not proj.build.output then
        proj.build.output = proj.project.name
    end
    
    -- Validate
    local errors = validate_project(proj)
    if #errors > 0 then
        return nil, "validation errors:\n  " .. table.concat(errors, "\n  ")
    end
    
    -- Generate warnings
    local warnings = generate_warnings(proj, cache_data)
    for _, warning in ipairs(warnings) do
        util.warn(warning)
    end
    
    return proj
end

-- Get the compiler to use for this project
function M.get_compiler(proj, cache_data)
    local compiler_name = proj.project.compiler or cache_data.default_compiler
    local compiler = cache_data.compilers[compiler_name]
    
    if not compiler then
        return nil, "compiler not found: " .. compiler_name
    end
    
    return compiler, compiler_name
end

-- Get the language driver and flags for this project
function M.get_language_driver(proj, compiler)
    local lang = proj.project.lang
    local hints = compiler.hints
    
    if not hints then
        return nil, "no hints for compiler"
    end
    
    -- Get driver
    local driver_key = lang .. ".driver"
    local driver = hints[driver_key]
    
    if not driver then
        return nil, "language '" .. lang .. "' not supported by this compiler"
    end
    
    -- Get flags (if any)
    local flags_key = lang .. ".flags"
    local flags = hints[flags_key] or ""
    
    return driver, flags
end

-- Dump project info for debugging
function M.dump(proj)
    print("\n=== Project Information ===")
    print("Name: " .. proj.project.name)
    print("Language: " .. proj.project.lang)
    print("Version: " .. (proj.project.version or "(not set)"))
    print("Export: " .. proj.project["export-default"])
    
    print("\n=== Build ===")
    print("Output: " .. proj.build.output)
    print("Type: " .. proj.build.type)
    print("Sources: " .. #proj.build.sources .. " files")
    for _, src in ipairs(proj.build.sources) do
        print("  - " .. src)
    end
    
    if proj.build.includes and #proj.build.includes > 0 then
        print("Includes:")
        for _, inc in ipairs(proj.build.includes) do
            print("  - " .. inc)
        end
    end
    
    if proj.dependencies then
        print("\n=== Dependencies ===")
        print("Prefer: " .. proj.dependencies.prefer)
        if proj.dependencies.requires then
            print("Requires:")
            for _, dep in ipairs(proj.dependencies.requires) do
                print("  - " .. dep)
            end
        end
    end
    
    if proj.config then
        print("\n=== Configurations ===")
        for name, cfg in pairs(proj.config) do
            print(name .. ":")
            if cfg.cflags and #cfg.cflags > 0 then
                print("  CFLAGS: " .. table.concat(cfg.cflags, " "))
            end
            if cfg.ldflags and #cfg.ldflags > 0 then
                print("  LDFLAGS: " .. table.concat(cfg.ldflags, " "))
            end
            if cfg.defines and #cfg.defines > 0 then
                print("  DEFINES: " .. table.concat(cfg.defines, " "))
            end
        end
    end
    
    if proj.install then
        print("\n=== Install ===")
        print("Prefix: " .. proj.install.prefix)
        print("Bindir: " .. proj.install.bindir)
        print("Libdir: (determined by OS hints)")
    end
end

return M
