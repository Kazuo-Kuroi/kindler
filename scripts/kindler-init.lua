#!/usr/bin/env lua
-- kindler-init.lua
-- Utility to generate/update .kindler project files
-- Supports globbing for initial setup and migration

local VERSION = "0.1.0"

-- Execute shell command and return output
local function exec(cmd)
    local handle = io.popen(cmd .. " 2>/dev/null")
    if not handle then return nil end
    local result = handle:read("*a")
    handle:close()
    return result and result:gsub("%s+$", "") or nil
end

-- Find source files matching patterns
local function find_sources(patterns, exclude_patterns)
    patterns = patterns or {"*.c"}
    exclude_patterns = exclude_patterns or {}
    
    local sources = {}
    local seen = {}
    
    for _, pattern in ipairs(patterns) do
        -- Use find command for better portability
        local find_cmd = "find . -name '" .. pattern .. "' -type f"
        
        local handle = io.popen(find_cmd)
        if handle then
            for file in handle:lines() do
                -- Remove leading ./
                file = file:gsub("^%./", "")
                
                -- Check against exclude patterns
                local excluded = false
                for _, exclude in ipairs(exclude_patterns) do
                    if file:match(exclude) then
                        excluded = true
                        break
                    end
                end
                
                if not excluded and not seen[file] then
                    table.insert(sources, file)
                    seen[file] = true
                end
            end
            handle:close()
        end
    end
    
    -- Sort for consistent output
    table.sort(sources)
    
    return sources
end

-- Detect language from source files
local function detect_language(sources)
    local has_cpp = false
    local has_c = false
    
    for _, src in ipairs(sources) do
        if src:match("%.cpp$") or src:match("%.cc$") or src:match("%.cxx$") then
            has_cpp = true
        elseif src:match("%.c$") then
            has_c = true
        end
    end
    
    if has_cpp then
        return "c++11"  -- Conservative default
    elseif has_c then
        return "c99"
    else
        return "c99"  -- Default fallback
    end
end

-- Detect project name from directory
local function detect_project_name()
    local pwd = exec("pwd")
    if pwd then
        local name = pwd:match("([^/]+)$")
        if name and name ~= "" then
            return name
        end
    end
    return "myproject"
end

-- Parse existing .kindler file (very simple parser)
local function parse_kindler_file(filename)
    local f = io.open(filename, "r")
    if not f then return nil end
    
    local content = f:read("*a")
    f:close()
    
    -- Extract project name
    local name = content:match('name%s*=%s*"([^"]+)"')
    
    -- Extract language
    local lang = content:match('lang%s*=%s*"([^"]+)"')
    
    -- Extract version if present
    local version = content:match('version%s*=%s*"([^"]+)"')
    
    -- Extract export-default if present
    local export_default = content:match('export%-default%s*=%s*"([^"]+)"')
    
    -- Extract dependencies
    local deps = {}
    local deps_section = content:match('dependencies%s*{([^}]+)}')
    if deps_section then
        local requires = deps_section:match('requires%s*=%s*%[([^%]]+)%]')
        if requires then
            for dep in requires:gmatch('"([^"]+)"') do
                table.insert(deps, dep)
            end
        end
    end
    
    return {
        name = name,
        lang = lang,
        version = version,
        export_default = export_default,
        dependencies = deps,
        raw_content = content,
    }
end

-- Generate .kindler file content
local function generate_kindler(options)
    local lines = {}
    local function add(line)
        table.insert(lines, line or "")
    end
    
    add("project {")
    add('    name = "' .. options.name .. '";')
    add('    lang = "' .. options.lang .. '";')
    
    if options.version then
        add('    version = "' .. options.version .. '";')
    end
    
    if options.export_default then
        add('    export-default = "' .. options.export_default .. '";')
    end
    
    add("}")
    add()
    
    -- Dependencies
    if options.dependencies and #options.dependencies > 0 then
        add("dependencies {")
        add("    requires = [")
        for i, dep in ipairs(options.dependencies) do
            local comma = (i < #options.dependencies) and "," or ""
            add('        "' .. dep .. '"' .. comma)
        end
        add("    ];")
        add("}")
        add()
    end
    
    -- Build section
    add("build {")
    add("    sources = [")
    
    for i, src in ipairs(options.sources) do
        local comma = (i < #options.sources) and "," or ""
        add('        "' .. src .. '"' .. comma)
    end
    
    add("    ];")
    add("}")
    add()
    
    -- Optional install section
    if options.install then
        add("install {")
        add('    prefix = "/usr/local";')
        add("}")
        add()
    end
    
    return table.concat(lines, "\n")
end

-- Update sources in existing .kindler file
local function update_sources_in_file(filename, new_sources)
    local f = io.open(filename, "r")
    if not f then
        return nil, "cannot open file"
    end
    
    local content = f:read("*a")
    f:close()
    
    -- Find the sources array
    local sources_start = content:find('sources%s*=%s*%[')
    if not sources_start then
        return nil, "cannot find sources array"
    end
    
    -- Find the end of sources array
    local sources_end = content:find('%];', sources_start)
    if not sources_end then
        return nil, "malformed sources array"
    end
    
    -- Build new sources list
    local sources_lines = {}
    for i, src in ipairs(new_sources) do
        local comma = (i < #new_sources) and "," or ""
        table.insert(sources_lines, '        "' .. src .. '"' .. comma)
    end
    local new_sources_str = "sources = [\n" .. table.concat(sources_lines, "\n") .. "\n    ]"
    
    -- Replace the sources section
    local before = content:sub(1, sources_start - 1)
    local after = content:sub(sources_end + 2)
    
    local new_content = before .. new_sources_str .. after
    
    return new_content
end

-- Command: init - create new .kindler file
local function cmd_init(args)
    local patterns = {}
    local exclude_patterns = {}
    local output_file = nil
    local name = nil
    local lang = nil
    local interactive = false
    local deps = {}
    local install = false
    
    -- Parse arguments
    local i = 1
    while i <= #args do
        local arg = args[i]
        
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler-init init [options]")
            print("\nOptions:")
            print("  --pattern=<glob>      File pattern to search (default: *.c)")
            print("                        Can be specified multiple times")
            print("  --exclude=<pattern>   Pattern to exclude (regex)")
            print("  --name=<n>            Project name (default: directory name)")
            print("  --lang=<lang>         Language (default: auto-detect)")
            print("  --output=<file>       Output file (default: <name>.kindler)")
            print("  --dep=<lib>           Add dependency (can be repeated)")
            print("  --install             Add install section")
            print("  --interactive, -i     Interactive mode")
            print("  --help, -h            Show this help")
            os.exit(0)
        elseif arg:match("^%-%-pattern=") then
            table.insert(patterns, arg:match("^%-%-pattern=(.+)$"))
        elseif arg:match("^%-%-exclude=") then
            table.insert(exclude_patterns, arg:match("^%-%-exclude=(.+)$"))
        elseif arg:match("^%-%-name=") then
            name = arg:match("^%-%-name=(.+)$")
        elseif arg:match("^%-%-lang=") then
            lang = arg:match("^%-%-lang=(.+)$")
        elseif arg:match("^%-%-output=") then
            output_file = arg:match("^%-%-output=(.+)$")
        elseif arg:match("^%-%-dep=") then
            table.insert(deps, arg:match("^%-%-dep=(.+)$"))
        elseif arg == "--install" then
            install = true
        elseif arg == "--interactive" or arg == "-i" then
            interactive = true
        end
        
        i = i + 1
    end
    
    -- Apply defaults
    if #patterns == 0 then
        patterns = {"*.c", "*.cpp", "*.cc", "*.cxx"}
    end
    
    -- Find sources
    print("Scanning for source files...")
    local sources = find_sources(patterns, exclude_patterns)
    
    if #sources == 0 then
        io.stderr:write("Error: No source files found\n")
        io.stderr:write("Try specifying different patterns with --pattern=\n")
        os.exit(1)
    end
    
    print("Found " .. #sources .. " source files")
    
    -- Auto-detect if not specified
    if not name then
        name = detect_project_name()
    end
    
    if not lang then
        lang = detect_language(sources)
        print("Detected language: " .. lang)
    end
    
    if not output_file then
        output_file = name .. ".kindler"
    end
    
    -- Interactive prompts
    if interactive then
        io.write("Project name [" .. name .. "]: ")
        local input = io.read("*l")
        if input ~= "" then name = input end
        
        io.write("Language [" .. lang .. "]: ")
        input = io.read("*l")
        if input ~= "" then lang = input end
        
        io.write("Add dependencies (comma-separated, or empty): ")
        input = io.read("*l")
        if input ~= "" then
            deps = {}
            for dep in input:gmatch("[^,]+") do
                table.insert(deps, dep:match("^%s*(.-)%s*$"))
            end
        end
        
        io.write("Include install section? [y/N]: ")
        input = io.read("*l")
        install = (input:lower() == "y")
    end
    
    -- Generate .kindler file
    local options = {
        name = name,
        lang = lang,
        sources = sources,
        dependencies = deps,
        install = install,
    }
    
    local content = generate_kindler(options)
    
    -- Write file
    local f = io.open(output_file, "w")
    if not f then
        io.stderr:write("Error: Cannot write to " .. output_file .. "\n")
        os.exit(1)
    end
    
    f:write(content)
    f:close()
    
    print("\nGenerated: " .. output_file)
    print("Project: " .. name)
    print("Language: " .. lang)
    print("Sources: " .. #sources .. " files")
    
    if #deps > 0 then
        print("Dependencies: " .. table.concat(deps, ", "))
    end
end

-- Command: update - update sources in existing .kindler file
local function cmd_update(args)
    local patterns = {}
    local exclude_patterns = {}
    local kindler_file = nil
    
    local i = 1
    while i <= #args do
        local arg = args[i]
        
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler-init update [options] [file]")
            print("\nUpdates the sources list in an existing .kindler file")
            print("\nOptions:")
            print("  --pattern=<glob>      File pattern to search (default: *.c)")
            print("  --exclude=<pattern>   Pattern to exclude (regex)")
            print("  --help, -h            Show this help")
            print("\nArguments:")
            print("  file                  .kindler file to update (default: auto-detect)")
            os.exit(0)
        elseif arg:match("^%-%-pattern=") then
            table.insert(patterns, arg:match("^%-%-pattern=(.+)$"))
        elseif arg:match("^%-%-exclude=") then
            table.insert(exclude_patterns, arg:match("^%-%-exclude=(.+)$"))
        elseif not arg:match("^%-%-") then
            kindler_file = arg
        end
        
        i = i + 1
    end
    
    -- Auto-detect .kindler file if not specified
    if not kindler_file then
        local dir_name = detect_project_name()
        local candidates = {
            dir_name .. ".kindler",
            "project.kindler",
        }
        
        for _, candidate in ipairs(candidates) do
            local f = io.open(candidate, "r")
            if f then
                f:close()
                kindler_file = candidate
                break
            end
        end
        
        if not kindler_file then
            -- Find any .kindler file
            local handle = io.popen("ls *.kindler 2>/dev/null")
            if handle then
                local first = handle:read("*l")
                handle:close()
                if first then
                    kindler_file = first
                end
            end
        end
        
        if not kindler_file then
            io.stderr:write("Error: No .kindler file found\n")
            io.stderr:write("Specify file explicitly or run 'kindler-init init' first\n")
            os.exit(1)
        end
    end
    
    print("Updating: " .. kindler_file)
    
    -- Parse existing file to get language info
    local existing = parse_kindler_file(kindler_file)
    if not existing then
        io.stderr:write("Error: Cannot parse " .. kindler_file .. "\n")
        os.exit(1)
    end
    
    -- Determine patterns based on language if not specified
    if #patterns == 0 then
        if existing.lang and existing.lang:match("^c%+%+") then
            patterns = {"*.cpp", "*.cc", "*.cxx"}
        else
            patterns = {"*.c"}
        end
    end
    
    -- Find sources
    print("Scanning for source files...")
    local sources = find_sources(patterns, exclude_patterns)
    
    if #sources == 0 then
        io.stderr:write("Warning: No source files found\n")
        io.write("Continue anyway? [y/N]: ")
        local input = io.read("*l")
        if input:lower() ~= "y" then
            os.exit(0)
        end
    end
    
    print("Found " .. #sources .. " source files")
    
    -- Update file
    local new_content, err = update_sources_in_file(kindler_file, sources)
    if not new_content then
        io.stderr:write("Error: " .. err .. "\n")
        os.exit(1)
    end
    
    -- Write updated file
    local f = io.open(kindler_file, "w")
    if not f then
        io.stderr:write("Error: Cannot write to " .. kindler_file .. "\n")
        os.exit(1)
    end
    
    f:write(new_content)
    f:close()
    
    print("Updated: " .. kindler_file)
    print("Sources: " .. #sources .. " files")
end

-- Command: list - show what would be added
local function cmd_list(args)
    local patterns = {"*.c", "*.cpp", "*.cc", "*.cxx"}
    local exclude_patterns = {}
    
    local i = 1
    while i <= #args do
        local arg = args[i]
        
        if arg == "--help" or arg == "-h" then
            print("Usage: kindler-init list [options]")
            print("\nShow source files that would be included")
            print("\nOptions:")
            print("  --pattern=<glob>      File pattern to search")
            print("  --exclude=<pattern>   Pattern to exclude (regex)")
            print("  --help, -h            Show this help")
            os.exit(0)
        elseif arg:match("^%-%-pattern=") then
            patterns = {}
            table.insert(patterns, arg:match("^%-%-pattern=(.+)$"))
        elseif arg:match("^%-%-exclude=") then
            table.insert(exclude_patterns, arg:match("^%-%-exclude=(.+)$"))
        end
        
        i = i + 1
    end
    
    local sources = find_sources(patterns, exclude_patterns)
    
    print("Found " .. #sources .. " source files:")
    for _, src in ipairs(sources) do
        print("  " .. src)
    end
end

-- Command: help
local function cmd_help()
    print("kindler-init " .. VERSION .. " - .kindler project file generator")
    print("\nUsage: kindler-init <command> [options]")
    print("\nCommands:")
    print("  init      Create a new .kindler file from source files")
    print("  update    Update sources list in existing .kindler file")
    print("  list      Show source files that would be included")
    print("  help      Show this help")
    print("\nExamples:")
    print("  kindler-init init")
    print("  kindler-init init --pattern='src/*.c' --name=myapp")
    print("  kindler-init update")
    print("  kindler-init update myproject.kindler")
    print("  kindler-init list --pattern='*.cpp'")
    print("\nRun 'kindler-init <command> --help' for command-specific help")
end

-- Command: version
local function cmd_version()
    print("kindler-init " .. VERSION)
end

-- Main
local function main(args)
    if #args == 0 then
        cmd_help()
        os.exit(0)
    end
    
    local command = table.remove(args, 1)
    
    if command == "init" then
        cmd_init(args)
    elseif command == "update" then
        cmd_update(args)
    elseif command == "list" then
        cmd_list(args)
    elseif command == "version" then
        cmd_version()
    elseif command == "help" or command == "--help" or command == "-h" then
        cmd_help()
    else
        io.stderr:write("Unknown command: " .. command .. "\n")
        io.stderr:write("Run 'kindler-init help' for usage\n")
        os.exit(1)
    end
end

if not pcall(main, arg) then
    os.exit(1)
end
