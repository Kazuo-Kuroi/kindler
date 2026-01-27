-- lib/resolver.lua
-- Dependency resolution using pkgconf and OS hints

local util = require("lib.util")
local M = {}

-- Minimum required pkgconf version
local MIN_PKGCONF_VERSION = "0.9.6"

-- Check for pkgconf availability and version
local function check_pkgconf()
    -- Check if PKG_CONFIG env var is set (legacy)
    local pkg_config_env = os.getenv("PKG_CONFIG")
    if pkg_config_env and pkg_config_env:match("pkg%-config") then
        util.warn("PKG_CONFIG is set to pkg-config, which is in maintenance mode")
        util.warn("Kindler requires pkgconf >= " .. MIN_PKGCONF_VERSION)
        util.warn("Please install pkgconf and unset PKG_CONFIG, or set PKG_CONFIG=pkgconf")
        return nil
    end
    
    -- Look for pkgconf
    local pkgconf = util.exec("which pkgconf 2>/dev/null")
    if not pkgconf then
        return nil
    end
    
    -- Check version
    local version_output = util.exec("pkgconf --version 2>/dev/null")
    if not version_output then
        util.warn("pkgconf found but couldn't determine version")
        return pkgconf
    end
    
    local version = version_output:match("(%d+%.%d+%.%d+)") or version_output:match("(%d+%.%d+)")
    if version then
        -- Simple version check (assumes x.y.z format)
        local function version_to_number(v)
            local parts = {}
            for num in v:gmatch("%d+") do
                table.insert(parts, tonumber(num))
            end
            return (parts[1] or 0) * 10000 + (parts[2] or 0) * 100 + (parts[3] or 0)
        end
        
        if version_to_number(version) < version_to_number(MIN_PKGCONF_VERSION) then
            util.warn("pkgconf version " .. version .. " found, but " .. MIN_PKGCONF_VERSION .. " or higher is required")
            return nil
        end
    end
    
    return pkgconf
end

-- Cache pkgconf path (check once per run)
local PKGCONF_PATH = nil
local PKGCONF_CHECKED = false

local function get_pkgconf()
    if not PKGCONF_CHECKED then
        PKGCONF_PATH = check_pkgconf()
        PKGCONF_CHECKED = true
    end
    return PKGCONF_PATH
end

-- Parse a dependency string like "mbedtls >= 2.16" into {name, op, version}
local function parse_dependency(dep_string)
    local name, op, version = dep_string:match("^([%w_%-]+)%s*([><=]+)%s*([%d%.]+)$")
    
    if name and op and version then
        return {name = name, op = op, version = version}
    end
    
    -- No version constraint
    name = dep_string:match("^([%w_%-]+)$")
    if name then
        return {name = name, op = nil, version = nil}
    end
    
    return nil, "invalid dependency format: " .. dep_string
end

-- Compare versions (simple component-wise comparison)
local function version_compare(v1, op, v2)
    -- Split into parts
    local function split_version(v)
        local parts = {}
        for num in v:gmatch("%d+") do
            table.insert(parts, tonumber(num))
        end
        return parts
    end
    
    local p1 = split_version(v1)
    local p2 = split_version(v2)
    
    -- Pad to same length
    local max_len = math.max(#p1, #p2)
    for i = #p1 + 1, max_len do p1[i] = 0 end
    for i = #p2 + 1, max_len do p2[i] = 0 end
    
    -- Compare component by component
    for i = 1, max_len do
        if p1[i] < p2[i] then
            return op == "<" or op == "<=" or op == "!="
        elseif p1[i] > p2[i] then
            return op == ">" or op == ">=" or op == "!="
        end
    end
    
    -- Equal
    return op == "==" or op == ">=" or op == "<="
end

-- Try to find library using pkgconf
local function find_via_pkgconf(lib_name, prefer)
    local pkgconf = get_pkgconf()
    
    if not pkgconf then
        return nil, "pkgconf not available"
    end
    
    -- Check if library exists in pkgconf
    local check = util.exec(pkgconf .. " --exists " .. lib_name .. " 2>/dev/null && echo yes")
    if check ~= "yes" then
        return nil, "not found in pkgconf"
    end
    
    -- Get version
    local version = util.exec(pkgconf .. " --modversion " .. lib_name .. " 2>/dev/null") or "unknown"
    
    -- Get flags based on preference
    local cflags = util.exec(pkgconf .. " --cflags " .. lib_name .. " 2>/dev/null") or ""
    local libs
    
    if prefer == "static" then
        libs = util.exec(pkgconf .. " --libs --static " .. lib_name .. " 2>/dev/null") or ""
    else
        libs = util.exec(pkgconf .. " --libs " .. lib_name .. " 2>/dev/null") or ""
    end
    
    return {
        name = lib_name,
        version = version,
        found_via = "pkgconf",
        cflags = cflags,
        libs = libs,
    }
end

-- Try to find library using OS hints
local function find_via_hints(lib_name, os_hints, prefer)
    if not os_hints.library_mappings then
        return nil, "no library mappings in OS hints"
    end
    
    local mapping = os_hints.library_mappings[lib_name]
    if not mapping then
        return nil, "not in OS library mappings"
    end
    
    -- Determine which type to use
    local lib_type = prefer
    if prefer == "any" then
        lib_type = "shared"  -- Default to shared if "any"
    end
    
    local lib_files = mapping[lib_type] or mapping.shared or mapping.static
    if not lib_files then
        return nil, "no library files in mapping"
    end
    
    -- Search for library files in library search paths
    local search_paths = os_hints.library_search_paths or {}
    local found_paths = {}
    
    for _, lib_file in ipairs(lib_files) do
        local found = false
        for _, search_path in ipairs(search_paths) do
            local full_path = search_path .. "/" .. lib_file
            if util.file_exists(full_path) then
                table.insert(found_paths, full_path)
                found = true
                break
            end
        end
        
        if not found then
            util.warn("library file not found: " .. lib_file)
        end
    end
    
    if #found_paths == 0 then
        return nil, "library files not found in search paths"
    end
    
    -- Build link flags
    local link_flags = mapping.link_flags or {}
    
    return {
        name = lib_name,
        version = "unknown",
        found_via = "OS hints",
        lib_type = lib_type,
        files = found_paths,
        libs = table.concat(link_flags, " "),
        cflags = "",
    }
end

-- Generic library search (fallback)
local function find_generic(lib_name, os_hints, prefer)
    local search_paths = os_hints.library_search_paths or {"/usr/lib", "/usr/local/lib"}
    
    -- Determine extensions to search for
    local extensions = {}
    if prefer == "static" or prefer == "any" then
        table.insert(extensions, ".a")
    end
    if prefer == "shared" or prefer == "any" then
        table.insert(extensions, ".so")
        table.insert(extensions, ".dylib")  -- macOS (future)
    end
    
    -- Search for lib<name><ext>
    for _, search_path in ipairs(search_paths) do
        for _, ext in ipairs(extensions) do
            local filename = "lib" .. lib_name .. ext
            local full_path = search_path .. "/" .. filename
            
            if util.file_exists(full_path) then
                return {
                    name = lib_name,
                    version = "unknown",
                    found_via = "generic search",
                    lib_type = (ext == ".a") and "static" or "shared",
                    files = {full_path},
                    libs = "-l" .. lib_name,
                    cflags = "",
                }
            end
        end
    end
    
    return nil, "not found via generic search"
end

-- Resolve a single dependency
function M.resolve_dependency(dep_string, os_hints, prefer)
    local dep, err = parse_dependency(dep_string)
    if not dep then
        return nil, err
    end
    
    prefer = prefer or "any"
    
    util.info("Resolving: " .. dep.name .. (dep.version and (" " .. dep.op .. " " .. dep.version) or ""))
    
    -- Try pkgconf first
    local result, err1 = find_via_pkgconf(dep.name, prefer)
    
    -- If not found, try OS hints
    if not result then
        result, err1 = find_via_hints(dep.name, os_hints, prefer)
    end
    
    -- If still not found, try generic search
    if not result then
        result, err1 = find_generic(dep.name, os_hints, prefer)
    end
    
    if not result then
        util.warn("dependency not found: " .. dep.name)
        util.warn("  Tried: pkgconf, OS hints, generic search")
        return nil, "not found"
    end
    
    -- Check version constraint if specified
    if dep.version and result.version ~= "unknown" then
        if not version_compare(result.version, dep.op, dep.version) then
            util.warn(string.format("version mismatch: found %s %s, need %s %s",
                dep.name, result.version, dep.op, dep.version))
            return nil, "version mismatch"
        end
    end
    
    util.info("  Found: " .. result.found_via .. 
              (result.version ~= "unknown" and (" (v" .. result.version .. ")") or ""))
    
    return result
end

-- Resolve all dependencies from a project
function M.resolve_dependencies(project, os_hints)
    local deps = project.dependencies
    if not deps or not deps.requires then
        return {}  -- No dependencies
    end
    
    local prefer = deps.prefer or "any"
    local resolved = {}
    local failed = {}
    
    util.info("\n=== Resolving Dependencies ===")
    
    for _, dep_string in ipairs(deps.requires) do
        local result, err = M.resolve_dependency(dep_string, os_hints, prefer)
        if result then
            table.insert(resolved, result)
        else
            table.insert(failed, {name = dep_string, error = err})
        end
    end
    
    -- Report failures
    if #failed > 0 then
        util.warn("\nFailed to resolve " .. #failed .. " dependencies:")
        for _, fail in ipairs(failed) do
            util.warn("  - " .. fail.name .. ": " .. fail.error)
        end
    end
    
    -- Apply link order if specified
    if deps["link-order"] then
        local ordered = {}
        local by_name = {}
        
        for _, res in ipairs(resolved) do
            by_name[res.name] = res
        end
        
        for _, name in ipairs(deps["link-order"]) do
            if by_name[name] then
                table.insert(ordered, by_name[name])
                by_name[name] = nil
            end
        end
        
        -- Append any not in link-order
        for _, res in ipairs(resolved) do
            if by_name[res.name] then
                table.insert(ordered, res)
            end
        end
        
        resolved = ordered
    end
    
    return resolved, failed
end

-- Build CFLAGS from resolved dependencies
function M.build_cflags(resolved_deps)
    local flags = {}
    for _, dep in ipairs(resolved_deps) do
        if dep.cflags and dep.cflags ~= "" then
            table.insert(flags, dep.cflags)
        end
    end
    return table.concat(flags, " ")
end

-- Build LIBS from resolved dependencies
function M.build_libs(resolved_deps)
    local libs = {}
    for _, dep in ipairs(resolved_deps) do
        if dep.libs and dep.libs ~= "" then
            table.insert(libs, dep.libs)
        end
    end
    return table.concat(libs, " ")
end

return M
