-- lib/project.lua
-- Project file loader, parser, and validator (WITH DIAGNOSTICS)

local ucl = require("lib.ucl")
local diag = require("lib.diagnostics")
local conditions = require("lib.conditions")
local M = {}

-- The ISO standard behind a GNU dialect: gnu11 -> c11, gnu++17 -> c++17
function M.base_lang(lang)
    return (lang:gsub("^gnu", "c"))
end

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

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

-- Apply defaults to a table
local function apply_defaults(tbl, defaults)
    if not tbl then return copy(defaults) end
    
    for key, default_value in pairs(defaults) do
        if tbl[key] == nil then
            tbl[key] = copy(default_value)
        elseif type(default_value) == "table" and type(tbl[key]) == "table" then
            tbl[key] = apply_defaults(tbl[key], default_value)
        end
    end
    
    return tbl
end

-- Validate required fields
local function validate_project(proj)
    -- Check project section exists
    if not proj.project then
        diag.error("E105")
    end
    
    -- Check project.name
    if not proj.project.name or proj.project.name == "" then
        diag.error("E107")
    end
    
    -- Check project.lang
    if not proj.project.lang or proj.project.lang == "" then
        diag.error("E108")
    end
    
    -- Validate language
    local valid_langs = {
        ["c89"] = true, ["ansi-c"] = true, ["c99"] = true, ["c11"] = true, ["c17"] = true,
        ["c++98"] = true, ["c++03"] = true, ["c++11"] = true, ["c++14"] = true,
        ["c++17"] = true, ["c++20"] = true,
    }
    for _, gnu in ipairs({"gnu89", "gnu99", "gnu11", "gnu17", "gnu++98", "gnu++03",
                          "gnu++11", "gnu++14", "gnu++17", "gnu++20"}) do
        valid_langs[gnu] = true
    end
    local function check_lang(lang)
        if lang ~= nil and not valid_langs[lang] then
            diag.error("E110", "lang = \"" .. tostring(lang) .. "\"")
        end
    end
    check_lang(proj.project.lang)
    check_lang(proj.project["c-lang"])
    
    -- Validate export-default if present
    if proj.project["export-default"] then
        local valid_exports = {make = true, gmake = true, ninja = true, any = true}
        if not valid_exports[proj.project["export-default"]] then
            diag.error("E111", "export-default = \"" .. proj.project["export-default"] .. "\"")
        end
    end
    
    local function check_sources(section, where)
        if type(section.sources) ~= "table" or #section.sources == 0 then
            diag.error("E109", where)
        end
    end
    
    if proj.target then
        -- build{} only carries shared settings here
        for _, field in ipairs({"sources", "output", "type"}) do
            if proj.build[field] ~= nil then
                diag.error("E113", "build." .. field)
            end
        end
        local meta = ucl.object_meta(proj.target)
        if not meta or #meta.keys == 0 then
            diag.error("E106", "target must be written: target \"name\" { ... }")
        end
        for _, name in ipairs(meta.keys) do
            local t = proj.target[name]
            if not ucl.object_meta(t) then
                diag.error("E106", "target must be written: target \"name\" { ... }")
            end
            local valid_types = {executable = true, static = true, shared = true, interface = true}
            if t.type and not valid_types[t.type] then
                diag.error("E112", "target " .. name .. ": type = \"" .. tostring(t.type) .. "\"")
            end
            if t.type ~= "interface" then
                check_sources(t, "target " .. name)
            end
            check_lang(t.lang)
            check_lang(t["c-lang"])
        end
    else
        check_sources(proj.build)
        local valid_types = {executable = true, static = true, shared = true}
        if not valid_types[proj.build.type] then
            diag.error("E112", "type = \"" .. tostring(proj.build.type) .. "\"")
        end
    end
    
    -- Check install section if present
    if proj.install then
        if not proj.install.prefix or proj.install.prefix == "" then
            diag.error("E115")
        end
        
        -- Warn if someone tried to set libdir
        if proj.install.libdir then
            diag.error("E116")
        end
    end
end

-- Generate warnings for potential issues
local function generate_warnings(proj, cache_data)
    -- Check for unknown fields (simple top-level check)
    local known_project_fields = {name = true, lang = true, version = true, description = true,
                                  ["export-default"] = true, compiler = true, ["c-lang"] = true}
    for key, _ in pairs(proj.project) do
        if not known_project_fields[key] then
            diag.warn("W102", "field: " .. key)
        end
    end
    
    local known_sections = {project = true, options = true, dependencies = true, build = true, target = true,
                            config = true, install = true, modules = true, ["config-header"] = true}
    for key, _ in pairs(proj) do
        -- a loaded module may define its own section
        if not known_sections[key] and not proj.modules then
            diag.warn("W104", "section: " .. key)
        end
    end
    
    local known_build_fields = {}
    for field in ("sources output type abi includes defines cflags ldflags requires links install lang c-lang "
                  .. "public-includes public-defines"):gmatch("%S+") do
        known_build_fields[field] = true
    end
    local sections = {{name = "build", body = proj.build}}
    if proj.target then
        for _, name in ipairs(ucl.object_meta(proj.target).keys) do
            table.insert(sections, {name = "target " .. name, body = proj.target[name]})
        end
    end
    for _, section in ipairs(sections) do
        for key, _ in pairs(section.body) do
            if not known_build_fields[key] then
                diag.warn("W103", section.name .. "." .. key)
            end
        end
    end
    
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
            diag.warn("E303", "compiler: " .. proj.project.compiler)
        end
    end
    
    -- Check if default compiler supports the language
    local compiler_name = proj.project.compiler or cache_data.default_compiler
    local compiler = cache_data.compilers[compiler_name]
    
    if compiler and compiler.hints and compiler.hints.languages then
        local lang_supported = false
        for _, lang in ipairs(compiler.hints.languages) do
            if lang == M.base_lang(proj.project.lang) then
                lang_supported = true
                break
            end
        end
        
        if not lang_supported then
            diag.warn("W302", compiler_name .. " may not support " .. proj.project.lang)
        end
    end
    
    -- Check that source files exist and are listed once
    for _, section in ipairs(sections) do
        local seen = {}
        for _, src in ipairs(section.body.sources or {}) do
            local f = io.open(src, "r")
            if not f then
                diag.warn("E401", "file: " .. src)
            else
                f:close()
            end
            if seen[src] then
                diag.warn("W111", "file: " .. src)
            end
            seen[src] = true
        end
    end
    
    -- Check if export-default tool is available
    if proj.project["export-default"] and proj.project["export-default"] ~= "any" then
        local tool = proj.project["export-default"]
        local handle = io.popen("which " .. tool .. " 2>/dev/null")
        if handle then
            local result = handle:read("*a")
            handle:close()
            if not result or result == "" then
                diag.warn("W305", "tool: " .. tool)
            end
        end
    end
    
    -- Check ABI on non-multi-ABI platforms
    if proj.build.abi then
        local os_hints = cache_data.os.hints
        if not os_hints.abi_list then
            diag.warn("W107", "abi: " .. proj.build.abi)
        end
    end
end

-- Find project file in directory
local function find_project_file(dir)
    dir = dir or "."
    
    -- Get directory name
    local dir_name = dir:match("([^/]+)/?$") or "project"
    
    -- Try <dirname>.kindler first
    local preferred = dir .. "/" .. dir_name .. ".kindler"
    local f = io.open(preferred, "r")
    if f then
        f:close()
        return preferred
    end
    
    -- Find any .kindler file
    local handle = io.popen("ls " .. dir .. "/*.kindler 2>/dev/null")
    if not handle then
        diag.error("E101", "directory: " .. dir)
    end
    
    local files = {}
    for file in handle:lines() do
        table.insert(files, file)
    end
    handle:close()
    
    if #files == 0 then
        diag.error("E101", "directory: " .. dir)
    elseif #files > 1 then
        diag.error("E103", "found: " .. table.concat(files, ", "))
    end
    
    return files[1]
end

-- Parse a project file without evaluating it
function M.parse(path)
    -- If no path specified, try to find one
    if not path then
        path = find_project_file()
    end
    
    -- Check file exists
    local f = io.open(path, "r")
    if not f then
        diag.error("E101", "file: " .. path)
    end
    f:close()
    
    diag.info("Loading project file: " .. path)
    
    -- Parse UCL
    local ok, proj = ucl.parse_file(path)
    if not ok then
        diag.error("E102", proj)  -- proj contains error message
    end
    
    -- Check for empty file
    if not proj or not next(proj) then
        diag.error("E104", "file: " .. path)
    end
    
    return proj, path
end

-- Load a project file: parse, settle options, resolve conditionals, apply
-- defaults, validate. option_values holds -Dname=value from the command line.
function M.load(path, cache_data, option_values)
    local proj
    proj, path = M.parse(path)
    
    local values, decls, order = conditions.resolve_options(proj, option_values)
    
    -- The compiler is itself a fact, so it has to be settled first.
    local compiler_name = type(proj.project) == "table" and proj.project.compiler
    if not (compiler_name and cache_data.compilers[compiler_name]) then
        compiler_name = compiler_name or cache_data.default_compiler
    end
    conditions.apply(proj, conditions.build_facts(cache_data, compiler_name, values), decls)
    if (proj.project and proj.project.compiler or cache_data.default_compiler) ~= compiler_name then
        diag.error("E123", "project.compiler cannot be set by a condition")
    end
    
    local summary = {}
    for _, name in ipairs(order) do
        table.insert(summary, name .. "=" .. tostring(values[name]))
    end
    
    if not proj.build and not proj.target then
        diag.error("E106")
    end
    if proj.target then
        proj.build = proj.build or {}
    else
        proj.build = apply_defaults(proj.build, DEFAULTS.build)
    end
    
    -- Apply defaults
    proj.project = apply_defaults(proj.project, DEFAULTS.project)
    
    if proj.dependencies then
        proj.dependencies = apply_defaults(proj.dependencies, DEFAULTS.dependencies)
    end
    
    if proj.install then
        proj.install = apply_defaults(proj.install, DEFAULTS.install)
    end
    
    -- Apply default config if none specified
    if not proj.config then
        proj.config = copy(DEFAULTS.config)
    end
    
    -- Set default output name if not specified
    if not proj.target and not proj.build.output then
        proj.build.output = proj.project.name
    end
    
    -- Validate
    validate_project(proj)
    
    -- Generate warnings
    generate_warnings(proj, cache_data)
    
    proj._options = table.concat(summary, " ")
    return proj, path
end

-- Get the compiler to use for this project
function M.get_compiler(proj, cache_data)
    local compiler_name = proj.project.compiler or cache_data.default_compiler
    local compiler = cache_data.compilers[compiler_name]
    
    if not compiler then
        diag.error("E303", "compiler: " .. compiler_name)
    end
    
    return compiler, compiler_name
end

-- Get the language driver and flags for this project
function M.get_language_driver(proj, compiler)
    local lang = proj.project.lang
    local hints = compiler.hints
    
    if not hints then
        diag.error("E305", "compiler has no hints")
    end
    
    -- Get driver
    local driver_key = lang .. ".driver"
    local driver = hints[driver_key]
    
    -- GNU dialects are the ISO standard's entry with -std=gnuXX. Compilers
    -- without them (MIPSpro) get the plain standard.
    if not driver and lang:match("^gnu") then
        local base = M.base_lang(lang)
        driver = hints[base .. ".driver"]
        if driver then
            local flags = hints[base .. ".flags"] or ""
            local gnu, count = flags:gsub("%-std=c", "-std=gnu")
            if count == 0 then
                diag.warn("W302", "no " .. lang .. " mode, using " .. base)
            end
            return driver, gnu
        end
    end
    
    if not driver then
        diag.error("E305", "language: " .. lang)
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
    
    if proj.target then
        for _, name in ipairs(ucl.object_meta(proj.target).keys) do
            local t = proj.target[name]
            print("\n=== Target " .. name .. " (" .. (t.type or "executable") .. ") ===")
            for _, src in ipairs(t.sources or {}) do
                print("  - " .. src)
            end
        end
        return
    end
    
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

