-- lib/plan.lua
-- Turns a loaded project into a backend-neutral build plan.
--
-- Everything that decides *what* to run lives here: targets, flags, link
-- order, object names, install paths. The generators only write a plan down
-- in Make or Ninja syntax. Flags in a plan are already quoted for the shell;
-- escaping '$' and '#' for the output format is the generator's job.

local ucl = require("lib.ucl")
local diag = require("lib.diagnostics")
local resolver = require("lib.resolver")
local M = {}

local OBJ_DIR = "kindler-obj"

local function list(value)
    if value == nil or value == ucl._NULL then return {} end
    if type(value) ~= "table" then return { value } end
    return value
end

local function append(dst, src)
    for _, v in ipairs(list(src)) do dst[#dst + 1] = v end
end

local function unique(items)
    local out, seen = {}, {}
    for _, v in ipairs(items) do
        if not seen[v] then
            seen[v] = true
            out[#out + 1] = v
        end
    end
    return out
end

local function shell_quote(s)
    s = tostring(s)
    if s:match("^[%w_%-%./=,:%+@%%]+$") then return s end
    return "'" .. s:gsub("'", "'\\''") .. "'"
end
M.shell_quote = shell_quote

local function usable(hint)
    return hint and hint ~= "" and hint ~= "no" and hint or nil
end

-- Join a hint such as "-Wl,-rpath," or "-rpath" with its argument.
local function flag_with_arg(flag, arg)
    if flag:match("[,=]$") then return shell_quote(flag .. arg) end
    return flag .. " " .. shell_quote(arg)
end

local CXX_EXT = { cpp = true, cc = true, cxx = true, C = true, ["c++"] = true }
local HEADER_EXT = { h = true, hh = true, hpp = true, hxx = true, inc = true, ["in"] = true }

local function extension(path)
    return path:match("%.([^%./]+)$") or ""
end

-- The library directory name for this OS and ABI (never set by the project).
local function get_libdir(os_hints, abi)
    if abi and os_hints.abi_list then
        local libloc = os_hints[abi .. ".libloc"]
        if libloc then return libloc:match("([^/]+)$") end
    end
    for _, path in ipairs(os_hints.library_search_paths or {}) do
        if path:match("^/usr/") then return path:match("([^/]+)$") end
    end
    return "lib"
end

-- Resolve a driver name such as "g++" to a path for this compiler.
local function driver_path(compiler, driver)
    if compiler.path:match("([^/]+)$") == driver then return compiler.path end
    for _, path in ipairs(compiler.drivers or {}) do
        if path:match("([^/]+)$") == driver then return path end
    end
    local dir = compiler.path:match("^(.*/)")
    return (dir or "") .. driver
end

-- Collect targets from either form of project file, in document order.
local function collect_targets(project)
    local build = project.build or {}
    if not project.target then
        local t = {}
        for k, v in pairs(build) do t[k] = v end
        t.name = project.project.name
        t.output = t.output or t.name
        return { t }, true
    end

    local meta = ucl.object_meta(project.target)
    local names = meta and meta.keys or {}
    local targets = {}
    for _, name in ipairs(names) do
        local own, t = project.target[name], { name = name }
        for k, v in pairs(own) do t[k] = v end
        -- With explicit targets, build{} holds settings shared by all of them.
        for _, field in ipairs({ "includes", "defines", "cflags", "ldflags", "requires" }) do
            local joined = {}
            append(joined, build[field])
            append(joined, own[field])
            t[field] = joined
        end
        t.abi = t.abi or build.abi
        t.lang = t.lang or build.lang
        targets[#targets + 1] = t
    end
    return targets, false
end

-- Targets reachable through `links`, dependents before dependencies (the
-- order static linkers need). Shared libraries end the chain for linking but
-- not for public includes and defines.
local function link_closure(target, by_name)
    local post, state = {}, {}
    local function visit(t, linked, path)
        if state[t] == "active" then
            diag.error("E118", table.concat(path, " -> ") .. " -> " .. t.name)
        end
        if state[t] then
            if linked and not state[t].linked then
                state[t].linked = true
                for _, name in ipairs(list(t.links)) do
                    if t.type ~= "shared" then visit(by_name[name], true, path) end
                end
            end
            return
        end
        state[t] = "active"
        path[#path + 1] = t.name
        local links = list(t.links)
        local pass = linked and (t == target or t.type ~= "shared")
        for i = #links, 1, -1 do
            local dep = by_name[links[i]]
            if not dep then
                diag.error("E117", "target " .. t.name .. " links \"" .. tostring(links[i]) .. "\"")
            end
            visit(dep, pass, path)
        end
        path[#path] = nil
        state[t] = { target = t, linked = linked }
        post[#post + 1] = state[t]
    end
    visit(target, true, {})
    local out = {}
    for i = #post - 1, 1, -1 do out[#out + 1] = post[i] end
    return out
end

local function default_output(t, hints)
    if t.type == "static" then
        return "lib" .. t.name .. (usable(hints.static_suffix) or ".a")
    elseif t.type == "shared" then
        return "lib" .. t.name .. (usable(hints.shared_suffix) or ".so")
    end
    return t.name
end

function M.build(project, compiler, compiler_name, cache_data, config_name)
    local project_lib = require("lib.project")
    config_name = config_name or "release"
    local config = project.config[config_name]
    if not config then
        diag.error("E406", "configuration '" .. config_name .. "' not found")
    end

    local hints = compiler.hints or {}
    local os_hints = cache_data.os.hints or {}
    local targets, single = collect_targets(project)
    local by_name = {}
    for _, t in ipairs(targets) do
        t.type = t.type or "executable"
        t.lang = t.lang or project.project.lang
        if t.type ~= "interface" then t.output = t.output or default_output(t, hints) end
        by_name[t.name] = t
    end

    local plan = {
        name = project.project.name,
        config = config_name,
        compiler = compiler_name .. " (" .. (compiler.version or "unknown") .. ")",
        os = cache_data.os.name .. " " .. cache_data.os.version,
        options = project._options,
        single = single,
        depfile_flags = usable(hints.depfile_flags),
        targets = {},
    }

    -- Flags shared by every compile. cflags/ldflags are taken as written.
    local cflags = {}
    append(cflags, config.cflags)
    if usable(hints.warning_flags) then cflags[#cflags + 1] = hints.warning_flags end
    for _, def in ipairs(list(config.defines)) do
        cflags[#cflags + 1] = "-D" .. shell_quote(def)
    end
    plan.cflags = cflags
    plan.ldflags = {}
    append(plan.ldflags, config.ldflags)

    -- External dependencies: look each one up once.
    local deps = project.dependencies or {}
    local wanted = {}
    append(wanted, deps.requires)
    for _, t in ipairs(targets) do append(wanted, t.requires) end
    local resolved = {}
    if #wanted > 0 then
        local found = resolver.resolve_dependencies({
            dependencies = {
                requires = unique(wanted),
                prefer = deps.prefer,
                ["link-order"] = deps["link-order"],
            },
        }, os_hints)
        for _, r in ipairs(found) do resolved[#resolved + 1] = r end
    end
    -- Keeps the resolver's order, so link-order applies to every target.
    local function pick(names)
        local want, out = {}, {}
        for _, n in ipairs(names) do want[resolver.dependency_name(n)] = true end
        for _, r in ipairs(resolved) do
            if want[r.name] then out[#out + 1] = r end
        end
        return out
    end

    -- Static code that ends up inside a shared library must be PIC too.
    local needs_pic = {}
    for _, t in ipairs(targets) do
        t.closure = link_closure(t, by_name)
        if t.type == "shared" then
            needs_pic[t] = true
            for _, entry in ipairs(t.closure) do
                if entry.linked then needs_pic[entry.target] = true end
            end
        end
    end

    local function language(lang)
        local driver, flags = project_lib.get_language_driver({ project = { lang = lang } }, compiler)
        return { path = driver_path(compiler, driver), flags = flags, cxx = lang:match("%+%+$") ~= nil
                 or lang:match("^[%a]+%+%+") ~= nil }
    end

    local missing_include = {}
    for _, t in ipairs(targets) do
        local out = { name = t.name, type = t.type, output = t.output, objects = {}, inputs = {} }
        local main = language(t.lang)
        local c_lang = main
        local c_name = t["c-lang"] or project.project["c-lang"]
        if main.cxx and c_name then c_lang = language(c_name) end
        out.cxx = main.cxx

        -- Compile flags
        local flags = {}
        append(flags, t.cflags)
        local abi_flag = t.abi and usable(hints["abi." .. t.abi])
        if abi_flag then flags[#flags + 1] = abi_flag end
        if needs_pic[t] and usable(hints.pic_flag) then flags[#flags + 1] = hints.pic_flag end

        local includes, defines, requires = {}, {}, {}
        append(includes, t.includes)
        append(includes, t["public-includes"])
        append(defines, t.defines)
        append(defines, t["public-defines"])
        append(requires, deps.requires)
        append(requires, t.requires)
        for _, entry in ipairs(t.closure) do
            append(includes, entry.target["public-includes"])
            append(defines, entry.target["public-defines"])
            append(requires, entry.target.requires)
        end
        for _, inc in ipairs(unique(includes)) do
            local f = io.open(inc, "r")
            if f then
                f:close()
            elseif not missing_include[inc] then
                missing_include[inc] = true
                diag.warn("E402", "directory: " .. inc)
            end
            flags[#flags + 1] = "-I" .. shell_quote(inc)
        end
        for _, def in ipairs(unique(defines)) do
            flags[#flags + 1] = "-D" .. shell_quote(def)
        end
        local dep_cflags = resolver.build_cflags(pick(requires))
        if dep_cflags ~= "" then flags[#flags + 1] = dep_cflags end

        out.compile = {}   -- "c" / "cxx" -> full flag list
        local function compile_flags(kind, lang)
            if out.compile[kind] then return end
            local all = {}
            if lang.flags ~= "" then all[1] = lang.flags end
            append(all, flags)
            out.compile[kind] = all
            plan[kind] = plan[kind] or lang.path
        end

        -- Objects
        local seen_src, seen_obj = {}, {}
        for _, src in ipairs(list(t.sources)) do
            local ext = extension(src)
            if not HEADER_EXT[ext] and not seen_src[src] then
                seen_src[src] = true
                local as_cxx = CXX_EXT[ext] or (main.cxx and c_lang == main)
                local kind = as_cxx and "cxx" or "c"
                if as_cxx and not main.cxx then
                    diag.error("E119", "target " .. t.name .. ": " .. src .. " with lang = \"" .. t.lang .. "\"")
                end
                compile_flags(kind, as_cxx and main or c_lang)
                local base = src
                if not single then
                    base = src:gsub("^/+", ""):gsub("%.%./", "__/")
                    base = OBJ_DIR .. "/" .. config_name .. "/" .. t.name .. "/" .. base
                end
                local obj = base:gsub("%.[^%./]+$", "") .. ".o"
                if seen_obj[obj] then obj = base .. ".o" end   -- foo.c beside foo.cpp
                seen_obj[obj] = true
                out.objects[#out.objects + 1] = { src = src, obj = obj, kind = kind }
            end
        end

        -- Linking
        out.link_cxx = main.cxx
        local ldflags, shared_dep, link_requires = {}, false, {}
        append(ldflags, t.ldflags)
        if abi_flag then ldflags[#ldflags + 1] = abi_flag end
        append(link_requires, deps.requires)
        append(link_requires, t.requires)
        out.order_only = {}
        for _, entry in ipairs(t.closure) do
            local dep = entry.target
            if dep.type ~= "interface" then out.order_only[#out.order_only + 1] = dep.output end
            if entry.linked then
                if dep.type == "executable" then
                    diag.error("E117", "target " .. t.name .. " links executable " .. dep.name)
                end
                if dep.type ~= "interface" then
                    out.inputs[#out.inputs + 1] = dep.output
                    if dep.lang:match("%+%+") then out.link_cxx = true end
                end
                if dep.type == "shared" then
                    shared_dep = true
                else
                    append(link_requires, dep.requires)
                    append(ldflags, dep.ldflags)
                end
            end
        end
        if out.link_cxx and not plan.cxx then
            for _, entry in ipairs(t.closure) do
                if entry.target.lang:match("%+%+") then plan.cxx = language(entry.target.lang).path end
            end
        end
        if out.link_cxx and not plan.cxx then plan.cxx = main.path end
        if not out.link_cxx and not plan.c then plan.c = main.path end

        if t.type == "shared" then
            out.shared_flag = usable(hints.shared_link_flags) or "-shared"
            if usable(hints.soname_flag) then
                ldflags[#ldflags + 1] = flag_with_arg(hints.soname_flag, t.output:match("([^/]+)$"))
            end
        end
        if shared_dep and usable(hints.rpath_flag) then
            local libdir = get_libdir(os_hints, t.abi)
            local rpath
            if cache_data.os.name == "irix65" then     -- rld has no $ORIGIN
                rpath = ((project.install and project.install.prefix) or "/usr/local") .. "/" .. libdir
            else
                rpath = "$ORIGIN:$ORIGIN/../" .. libdir
            end
            ldflags[#ldflags + 1] = flag_with_arg(hints.rpath_flag, rpath)
        end
        out.ldflags = ldflags
        out.libs = resolver.build_libs(pick(link_requires))
        out.install = project.install ~= nil and t.install ~= false and t.type ~= "interface"
        plan.targets[#plan.targets + 1] = out
    end

    if project.install then
        local ins = project.install
        plan.install = {
            prefix = ins.prefix,
            bindir = ins.bindir,
            libdir = get_libdir(os_hints, targets[1] and targets[1].abi),
            includedir = ins.includedir,
            mandir = ins.mandir,
            headers = list(ins.headers),
        }
    end
    return plan
end

return M
