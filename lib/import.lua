-- lib/import.lua
-- Shared half of the Meson and CMake importers.
--
-- An importer walks a build description without running it. Where the original
-- branches on something Kindler has a fact for, both sides are followed and
-- everything found is tagged with the condition ("guard") it depends on; the
-- writer turns guards back into when blocks. A value is therefore a list of
-- items {v = <value>, g = <condition>}, meaning "v, if g holds".
--
-- What cannot be followed is noted with its file and line. Notes go to stderr
-- and into the generated file, so nothing disappears silently.

local cond = require("lib.conditions")
local diag = require("lib.diagnostics")
local ucl = require("lib.ucl")
local shell_quote = require("lib.plan").shell_quote
local M = {}

-- ---------------------------------------------------------------------------
-- Guarded values

function M.item(v, g) return { v = v, g = g or cond.TRUE } end

function M.is_false(c) return c.op == "const" and not c.value end
function M.is_true(c) return c.op == "const" and c.value end

-- items, each additionally depending on guard; impossible ones dropped
function M.under(items, guard)
    local out = { scalar = items.scalar }
    for _, it in ipairs(items) do
        local g = cond.both(guard, it.g)
        if not M.is_false(g) then out[#out + 1] = M.item(it.v, g) end
    end
    return out
end

-- The value of a variable after "name = new" ran under guard
function M.assign(old, new, guard)
    local out = M.under(old or {}, cond.negate(guard))
    out.scalar = new.scalar
    for _, it in ipairs(M.under(new, guard)) do out[#out + 1] = it end
    return out
end

function M.concat(a, b)
    local out = {}
    for _, it in ipairs(a) do out[#out + 1] = it end
    for _, it in ipairs(b) do out[#out + 1] = it end
    return out
end

-- True if at most one of the items can apply at a time
function M.exclusive(items)
    for i = 1, #items do
        for j = i + 1, #items do
            if not cond.exclusive(items[i].g, items[j].g) then return false end
        end
    end
    return true
end

-- Every combination of a's and b's items, joined by fn(va, vb)
function M.product(a, b, fn)
    local out = { scalar = true }
    for _, x in ipairs(a) do
        for _, y in ipairs(b) do
            local g = cond.both(x.g, y.g)
            if not M.is_false(g) then out[#out + 1] = M.item(fn(x.v, y.v), g) end
        end
    end
    return out
end

-- An OR over items of (guard and test(v)). test returns a condition, or nil
-- and the reason there is none.
function M.any(items, test)
    local result = cond.FALSE
    for _, it in ipairs(items) do
        local c, why = test(it.v)
        if not c then return nil, why end
        result = cond.either(result, cond.both(it.g, c))
    end
    return result
end

function M.version_compare(a, rel, b)
    return cond.evaluate("compiler.version " .. rel .. " '" .. b .. "'", { ["compiler.version"] = a })
end

-- Compare an option with a literal. {kind="option", decl=...}
function M.option_test(decl, rel, literal)
    if decl.type == "bool" then
        local v = tostring(literal):lower()
        local truth = v == "on" or v == "true" or v == "1" or v == "yes"
        local c = cond.fact("option." .. decl.name)
        if (rel == "==") ~= truth then c = cond.negate(c) end
        return c
    end
    if decl.type == "choice" and (rel == "==" or rel == "!=") then
        local known = false
        for _, choice in ipairs(decl.choices) do known = known or choice == literal end
        if not known then return rel == "==" and cond.FALSE or cond.TRUE end
    end
    return cond.cmp("option." .. decl.name, rel, literal)
end

-- ---------------------------------------------------------------------------
-- The project being built up

local LANGS = {
    c = { ["89"] = "89", ["90"] = "89", ["99"] = "99", ["9x"] = "99", ["11"] = "11", ["1x"] = "11",
          ["17"] = "17", ["18"] = "17" },
    ["c++"] = { ["98"] = "98", ["03"] = "03", ["11"] = "11", ["14"] = "14", ["17"] = "17", ["20"] = "20" },
}

local Context = {}
Context.__index = Context

function M.new_context(root)
    return setmetatable({
        root = root, options = {}, option_by_name = {}, targets = {}, by_name = {},
        headers = {}, installs = false, notes = {}, noted = {}, langs = {},
    }, Context)
end

function Context:note(file, line, msg)
    local text = (file and (file .. ":" .. (line or "?") .. ": ") or "") .. msg:gsub("%s+", " ")
    if not self.noted[text] then
        self.noted[text] = true
        self.notes[#self.notes + 1] = text
    end
end

function Context:read(path)
    local f = io.open(self.root .. "/" .. path, "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- Collapse "." and ".." in a project-relative path
function M.normalize_path(path)
    local out = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." and #out > 0 and out[#out] ~= ".." then
            out[#out] = nil
        elseif part ~= "." then
            out[#out + 1] = part
        end
    end
    local text = table.concat(out, "/")
    if path:sub(1, 1) == "/" then return "/" .. text end
    return text == "" and "." or text
end

function M.join_path(dir, path)
    if path:sub(1, 1) == "/" then return M.normalize_path(path) end
    return M.normalize_path((dir ~= "" and dir .. "/" or "") .. path)
end

function Context:add_option(decl)
    if self.option_by_name[decl.name] then return self.option_by_name[decl.name] end
    self.options[#self.options + 1] = decl
    self.option_by_name[decl.name] = decl
    return decl
end

-- A target's list fields hold items; `lang` maps "c"/"c++" to a standard.
-- Defining a name again is fine where the definitions cannot meet, as in
-- if(SHARED) add_library(x SHARED ..) else() add_library(x STATIC ..).
function Context:add_target(name, typ, guard, file, line)
    local old = self.by_name[name]
    if old and cond.exclusive(old.guard, guard) then
        if typ ~= old.type then M.alternative_type(old, typ, guard) end
        old.guard = cond.either(old.guard, guard)
        if cond.exclusive(cond.TRUE, cond.negate(old.guard)) then old.guard = cond.TRUE end
        return old
    end
    if old then
        self:note(file, line, "target " .. name .. " is defined more than once; only the first was imported")
        return { name = name, type = typ, guard = guard, fields = {}, lang = {}, std = {} }
    end
    local t = { name = name, type = typ, guard = guard, fields = {}, std = {}, file = file, line = line }
    self.targets[#self.targets + 1] = t
    self.by_name[name] = t
    return t
end

-- target is of another type when guard holds
function M.alternative_type(target, typ, guard)
    target.alternatives = target.alternatives or {}
    table.insert(target.alternatives, M.item(typ, guard))
end

function M.add(target, field, value, guard)
    local list = target.fields[field] or {}
    target.fields[field] = list
    local g = cond.both(target.guard, guard or cond.TRUE)
    if not M.is_false(g) then list[#list + 1] = M.item(value, g) end
end

-- File a compiler argument under defines or cflags
function M.add_compile_arg(target, arg, guard)
    local def = arg:match("^[-/]D(.+)$")
    if def then
        M.add(target, "defines", def, guard)
    elseif arg ~= "" then
        M.add(target, "cflags", shell_quote(arg), guard)
    end
end

-- "gnu11", "c99", "17", "c++14" -> a Kindler lang for family "c" or "c++"
function Context:standard(family, text, gnu, file, line)
    local digits = tostring(text):match("(%w%w)$") or ""
    if tostring(text):match("^gnu") then gnu = true end
    local std = LANGS[family][digits]
    if not std then
        std = family == "c" and "17" or "20"
        self:note(file, line, "language standard " .. tostring(text) .. " is not supported by Kindler, using " .. std)
    end
    return (gnu and "gnu" or "c") .. (family == "c++" and "++" or "") .. std
end

-- ---------------------------------------------------------------------------
-- Writing

local function quote(s)
    return '"' .. tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\t", "\\t") .. '"'
end

local FIELDS = { "type", "output", "sources", "includes", "public-includes", "defines", "public-defines",
                 "cflags", "ldflags", "links", "requires", "install" }
local SCALAR = { type = true, output = true, install = true }

local function unique(values)
    local out, seen = {}, {}
    for _, v in ipairs(values) do
        if not seen[v] then
            seen[v] = true
            out[#out + 1] = v
        end
    end
    return out
end

local function is_cxx(src) return src:match("%.cpp$") or src:match("%.cc$") or src:match("%.cxx$") or src:match("%.C$") end

-- What is left of guard once `known` is taken as given
local function remainder(guard, known)
    if M.is_true(known) then return guard end
    local have = {}
    for _, t in ipairs(known.op == "and" and known or { known }) do have[cond.render(t)] = true end
    local out = cond.TRUE
    for _, t in ipairs(guard.op == "and" and guard or { guard }) do
        if not have[cond.render(t)] then out = cond.both(out, t) end
    end
    return out
end

function Context:write(kind)
    local lines = {}
    local function add(depth, text) lines[#lines + 1] = text == "" and "" or string.rep("    ", depth) .. text end
    local function field(depth, name, values)
        if SCALAR[name] then
            local v = values[#values]
            add(depth, name .. " = " .. (type(v) == "boolean" and tostring(v) or quote(v)) .. ";")
            return
        end
        values = unique(values)
        local quoted = {}
        for i, v in ipairs(values) do quoted[i] = quote(v) end
        local one = name .. " = [" .. table.concat(quoted, ", ") .. "];"
        if #one + depth * 4 <= 96 then
            add(depth, one)
        else
            add(depth, name .. " = [")
            for _, v in ipairs(quoted) do add(depth + 1, v .. ",") end
            add(depth, "];")
        end
    end

    add(0, "# Imported from " .. kind .. " by Kindler. Review before relying on it.")
    if #self.notes > 0 then
        add(0, "#")
        add(0, "# Not converted, or converted with a change in meaning:")
        for _, n in ipairs(self.notes) do add(0, "#   " .. n) end
    end
    add(0, "")

    -- Languages: a target is C++ if any source is. The project language is
    -- C when any target is, and the other targets say so themselves.
    local any_c, c_in_cxx = false, false
    for _, t in ipairs(self.targets) do
        local cxx, c = false, false
        for _, s in ipairs(t.fields.sources or {}) do
            if is_cxx(s.v) then cxx = true elseif s.v:match("%.c$") then c = true end
        end
        t.family = cxx and "c++" or "c"
        if t.type ~= "interface" then
            any_c = any_c or not cxx
            c_in_cxx = c_in_cxx or (cxx and c)
        end
    end
    local c_lang = self.langs.c or "gnu17"
    local cxx_lang = self.langs["c++"] or "gnu++17"
    local main_lang = any_c and c_lang or cxx_lang

    add(0, "project {")
    add(1, "name = " .. quote(self.name) .. ";")
    add(1, "lang = " .. quote(main_lang) .. ";")
    if c_in_cxx then add(1, "c-lang = " .. quote(c_lang) .. ";") end
    if self.version then add(1, "version = " .. quote(self.version) .. ";") end
    if self.description then add(1, "description = " .. quote(self.description) .. ";") end
    add(0, "}")
    add(0, "")

    if #self.options > 0 then
        add(0, "options {")
        for _, o in ipairs(self.options) do
            add(1, o.name .. " {")
            add(2, "type = " .. quote(o.type) .. ";")
            if o.type == "choice" then field(2, "choices", o.choices) end
            add(2, "default = " .. (o.type == "bool" and tostring(o.default) or quote(o.default)) .. ";")
            if o.description and o.description ~= "" then
                add(2, "description = " .. quote(o.description) .. ";")
            end
            add(1, "}")
        end
        add(0, "}")
        add(0, "")
    end

    for _, t in ipairs(self.targets) do
        local depth = 0
        if not M.is_true(t.guard) then
            add(0, "when " .. quote(cond.render(t.guard)) .. " {")
            depth = 1
        end
        add(depth, "target " .. quote(t.name) .. " {")
        local groups, order = {}, {}
        for _, name in ipairs(FIELDS) do
            for _, it in ipairs(t.fields[name] or {}) do
                local g = remainder(it.g, t.guard)
                local key = M.is_true(g) and "" or cond.render(g)
                if not groups[key] then
                    groups[key] = {}
                    order[#order + 1] = key
                end
                groups[key][name] = groups[key][name] or {}
                table.insert(groups[key][name], it.v)
            end
        end
        local lang = t.std[t.family] or (t.family == "c++" and cxx_lang or c_lang)
        if t.type ~= "interface" and lang ~= main_lang then
            add(depth + 1, "lang = " .. quote(lang) .. ";")
        end
        local function emit(key, at)
            for _, name in ipairs(FIELDS) do
                if groups[key][name] then field(at, name, groups[key][name]) end
            end
        end
        if groups[""] then emit("", depth + 1) end
        for _, key in ipairs(order) do
            if key ~= "" then
                add(depth + 1, "when " .. quote(key) .. " {")
                emit(key, depth + 2)
                add(depth + 1, "}")
            end
        end
        add(depth, "}")
        if depth == 1 then add(0, "}") end
        add(0, "")
    end

    add(0, "config {")
    add(1, 'debug { cflags = ["-g", "-O0"]; }')
    add(1, 'release { cflags = ["-O2"]; defines = ["NDEBUG"]; }')
    add(0, "}")

    if self.installs or #self.headers > 0 then
        add(0, "")
        add(0, "install {")
        add(1, 'prefix = "/usr/local";')
        if self.includedir and self.includedir ~= "include" then
            add(1, "includedir = " .. quote(self.includedir) .. ";")
        end
        local groups, order = {}, {}
        for _, h in ipairs(self.headers) do
            local key = cond.render(h.g)
            if not groups[key] then
                groups[key] = {}
                order[#order + 1] = key
            end
            table.insert(groups[key], h.v)
        end
        for _, key in ipairs(order) do
            if key == "true" then
                field(1, "headers", groups[key])
            else
                add(1, "when " .. quote(key) .. " {")
                field(2, "headers", groups[key])
                add(1, "}")
            end
        end
        add(0, "}")
    end
    add(0, "")
    return table.concat(lines, "\n")
end

-- One includedir serves the whole project
function Context:install_header(path, subdir, guard, file, line)
    local dir = "include" .. (subdir ~= "" and "/" .. subdir or "")
    if self.includedir and self.includedir ~= dir then
        self:note(file, line, "header " .. path .. " belongs in " .. dir .. " but Kindler has one includedir ("
                  .. self.includedir .. "); not installed")
        return
    end
    self.includedir = dir
    self.headers[#self.headers + 1] = M.item(path, guard)
end

-- Sort link names into in-project targets and outside libraries, and settle
-- what gets installed.
function Context:finish()
    for _, t in ipairs(self.targets) do
        for _, link in ipairs(t.pending_links or {}) do
            local name = self.aliases and self.aliases[link.v] or link.v
            local dep = self.by_name[name]
            if dep and dep.type ~= "executable" then
                M.add(t, "links", name, link.g)
            elseif dep then
                self:note(t.file, t.line, t.name .. " links executable " .. name .. "; dropped")
            else
                M.add(t, "requires", link.v, link.g)
            end
        end
        M.add(t, "type", t.type)
        for _, alt in ipairs(t.alternatives or {}) do M.add(t, "type", alt.v, alt.g) end
    end
    if self.installs then
        for _, t in ipairs(self.targets) do
            if t.type ~= "interface" then
                local g = t.installed and cond.both(t.guard, t.installed) or cond.FALSE
                if cond.render(g) ~= cond.render(t.guard) then
                    M.add(t, "install", false)
                    if not M.is_false(g) then M.add(t, "install", true, g) end
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Command

local FILES = { meson = "meson.build", cmake = "CMakeLists.txt" }

local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

-- Convert dir and return the .kindler text and the context
function M.convert(dir, kind)
    local ctx = M.new_context(dir)
    require("lib.import_" .. kind).run(ctx)
    if not ctx.name then
        diag.error("E124", FILES[kind] .. " has no project() call")
    end
    if #ctx.targets == 0 then
        for _, n in ipairs(ctx.notes) do io.stderr:write("  " .. n .. "\n") end
        diag.error("E124", "no targets could be imported from " .. FILES[kind])
    end
    ctx:finish()
    local text = ctx:write(kind == "meson" and "Meson" or "CMake")
    local ok, err = ucl.parse(text)
    if not ok then
        diag.fatal("internal error: importer wrote an invalid file: " .. tostring(err))
    end
    return text, ctx
end

function M.run(options)
    local dir = (options.dir or "."):gsub("(.)/+$", "%1")
    local kind = options.from
    if kind and not FILES[kind] then
        diag.error("E124", "--from must be meson or cmake")
    end
    if not kind then
        local meson, cmake = exists(dir .. "/meson.build"), exists(dir .. "/CMakeLists.txt")
        if meson and cmake then
            diag.error("E124", "both meson.build and CMakeLists.txt exist; choose with --from=")
        end
        kind = meson and "meson" or cmake and "cmake"
        if not kind then
            diag.error("E124", "no meson.build or CMakeLists.txt in " .. dir)
        end
    elseif not exists(dir .. "/" .. FILES[kind]) then
        diag.error("E124", "no " .. FILES[kind] .. " in " .. dir)
    end

    local text, ctx = M.convert(dir, kind)
    if options.stdout then
        io.stdout:write(text)
    else
        local path = options.output or (dir .. "/" .. ctx.name:gsub("[^%w_%.%-]", "_") .. ".kindler")
        if exists(path) and not options.force then
            diag.error("E124", path .. " already exists; use --force to replace it or --output= to write elsewhere")
        end
        local f = io.open(path, "w")
        if not f then diag.error("E403", "cannot write: " .. path) end
        f:write(text)
        f:close()
        diag.info("Imported " .. #ctx.targets .. " target(s) and " .. #ctx.options .. " option(s) to " .. path)
    end
    if #ctx.notes > 0 then
        io.stderr:write("\n" .. #ctx.notes .. " thing(s) to review (also listed in the file):\n")
        for _, n in ipairs(ctx.notes) do io.stderr:write("  " .. n .. "\n") end
    end
end

return M
