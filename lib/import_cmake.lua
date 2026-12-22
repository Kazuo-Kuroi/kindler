-- lib/import_cmake.lua
-- Reads a basic CMake project. See lib/import.lua for how guards work.

local cond = require("lib.conditions")
local imp = require("lib.import")
local M = {}

local item, under = imp.item, imp.under

-- ---------------------------------------------------------------------------
-- Syntax: a file is a list of commands, each with a list of arguments
-- {text, quoted, line}. Parentheses inside arguments are arguments too.

local function parse_commands(src)
    local i, line, len = 1, 1, #src
    local commands = {}

    local function advance(to)
        for _ in src:sub(i, to - 1):gmatch("\n") do line = line + 1 end
        i = to
    end
    local function bracket_end()
        local eq = src:match("^%[(=*)%[", i)
        if not eq then return nil end
        local start = i + #eq + 2
        local s, e = src:find("]" .. eq .. "]", start, true)
        if not s then return nil end
        return start, s, e + 1
    end
    local function skip()
        while i <= len do
            local ws = src:match("^%s+()", i)
            if ws then
                advance(ws)
            elseif src:sub(i, i) == "#" then
                i = i + 1
                local _, _, after = bracket_end()
                advance(after or src:find("\n", i, true) or len + 1)
            else
                return
            end
        end
    end
    local function quoted()      -- keeps escapes for expand()
        local start = i + 1
        local j = start
        while j <= len do
            local ch = src:sub(j, j)
            if ch == "\\" then j = j + 1
            elseif ch == '"' then
                local text = src:sub(start, j - 1)
                advance(j + 1)
                return text
            end
            j = j + 1
        end
        return nil
    end

    while true do
        skip()
        if i > len then return commands end
        local name, after = src:match("^([%a_][%w_]*)%s*%(()", i)
        if not name then return nil, line, "expected a command" end
        local cmd = { name = name:lower(), line = line, args = {} }
        advance(after)
        local depth = 1
        while depth > 0 do
            skip()
            if i > len then return nil, cmd.line, "unterminated " .. name .. "()" end
            local ch = src:sub(i, i)
            local arg = { line = line }
            if ch == "(" or ch == ")" then
                depth = depth + (ch == "(" and 1 or -1)
                i = i + 1
                if depth > 0 then arg.text, arg.paren = ch, true end
            elseif ch == '"' then
                arg.text, arg.quoted = quoted(), true
                if not arg.text then return nil, arg.line, "unterminated string" end
            else
                local s, e, next_i = bracket_end()
                if s then
                    arg.text = src:sub(s, e - 1):gsub("^\n", "")
                    arg.quoted, arg.raw = true, true
                    advance(next_i)
                else
                    local parts = {}
                    while i <= len do
                        local c = src:sub(i, i)
                        if c == "\\" then
                            parts[#parts + 1] = src:sub(i, i + 1)
                            i = i + 2
                        elseif c == '"' then       -- FOO="bar"
                            local q = quoted()
                            if not q then return nil, arg.line, "unterminated string" end
                            parts[#parts + 1] = '"' .. q .. '"'
                        elseif c:match("[%s%(%)#]") then
                            break
                        else
                            parts[#parts + 1] = c
                            i = i + 1
                        end
                    end
                    arg.text = table.concat(parts)
                end
            end
            if arg.text then cmd.args[#cmd.args + 1] = arg end
        end
        cmd.last_line = line
        commands[#commands + 1] = cmd
    end
end

local CLOSERS = { ["if"] = "endif", foreach = "endforeach", ["while"] = "endwhile",
                  ["function"] = "endfunction", macro = "endmacro", block = "endblock" }

-- Nest commands into blocks. An if block has branches {cmd, body}.
local function build_tree(commands)
    local pos = 1
    local function body(closer, opener)
        local out = {}
        local branches = opener and opener.name == "if" and { { cmd = opener, body = out } }
        while true do
            local cmd = commands[pos]
            if not cmd then
                if closer then error({ line = opener.line, msg = opener.name .. "() is never closed" }, 0) end
                return out
            end
            pos = pos + 1
            if cmd.name == closer then
                return branches or out, cmd.last_line
            elseif branches and (cmd.name == "elseif" or cmd.name == "else") then
                out = {}
                branches[#branches + 1] = { cmd = cmd, body = out }
            elseif CLOSERS[cmd.name] then
                cmd.body, cmd.last_line = body(CLOSERS[cmd.name], cmd)
                out[#out + 1] = cmd
            else
                out[#out + 1] = cmd
            end
        end
    end
    return body()
end

-- ---------------------------------------------------------------------------
-- Knowledge

local OS = { linux = "linux", freebsd = "freebsd", netbsd = "netbsd", openbsd = "openbsd",
             dragonfly = "dragonfly", darwin = "macos", windows = "windows", sunos = "solaris",
             irix = "irix", irix64 = "irix", aix = "aix", ["hp-ux"] = "hpux", android = "android",
             haiku = "haiku", cygwin = "cygwin" }
local COMPILER = { GNU = "gcc", Clang = "clang", AppleClang = "clang", MIPSpro = "mipspro", MSVC = "msvc",
                   Intel = "intel", SunPro = "sunpro" }
local ARCH = { "x86_64", "amd64", "x86-64", "i386", "i486", "i586", "i686", "x86", "aarch64", "arm64", "arm",
               "armv6l", "armv7l", "mips", "mips64", "ppc", "ppc64", "ppc64le", "riscv64", "sparc64", "s390x" }
for _, a in ipairs(ARCH) do ARCH[a] = a end

-- Translate a literal a CMake variable is compared with
local function literal(fact, text)
    if fact == "os" then return OS[text:lower()] end
    if fact == "compiler" then return COMPILER[text] end
    if fact == "arch" then return ARCH[text:lower()] end
    return text
end

local FACT_VARS = {
    CMAKE_SYSTEM_NAME = "os", CMAKE_HOST_SYSTEM_NAME = "os",
    CMAKE_SYSTEM_PROCESSOR = "arch", CMAKE_HOST_SYSTEM_PROCESSOR = "arch",
    CMAKE_C_COMPILER_ID = "compiler", CMAKE_CXX_COMPILER_ID = "compiler",
    CMAKE_C_COMPILER_VERSION = "compiler.version", CMAKE_CXX_COMPILER_VERSION = "compiler.version",
}

local function os_is(name) return cond.cmp("os", "==", name) end
local BOOL_VARS = {
    WIN32 = cond.cmp("family", "==", "windows"),
    UNIX = cond.cmp("family", "==", "unix"),
    APPLE = os_is("macos"), LINUX = os_is("linux"), CYGWIN = os_is("cygwin"), ANDROID = os_is("android"),
    BSD = { op = "in", name = "os", values = { "freebsd", "netbsd", "openbsd", "dragonfly" } },
    MSVC = cond.cmp("compiler", "==", "msvc"),
    CMAKE_COMPILER_IS_GNUCC = cond.cmp("compiler", "==", "gcc"),
    CMAKE_COMPILER_IS_GNUCXX = cond.cmp("compiler", "==", "gcc"),
    MINGW = cond.FALSE, CMAKE_CROSSCOMPILING = cond.FALSE, PROJECT_IS_TOP_LEVEL = cond.TRUE,
    IOS = cond.FALSE, EMSCRIPTEN = cond.FALSE,
}

-- find_package() name -> dependency name (pkgconf's, where there is one)
local PACKAGES = {
    Threads = "pthread", ZLIB = "zlib", OpenSSL = "openssl", CURL = "libcurl", PNG = "libpng", JPEG = "libjpeg",
    SDL2 = "sdl2", SDL3 = "sdl3", X11 = "x11", SQLite3 = "sqlite3", EXPAT = "expat", LibXml2 = "libxml-2.0",
    BZip2 = "bzip2", LibLZMA = "liblzma", Freetype = "freetype2", Curses = "ncurses", OpenGL = "gl",
    Lua = "lua", GLEW = "glew", glfw3 = "glfw3", TIFF = "libtiff-4", zstd = "libzstd",
}

-- Commands with nothing to carry over
local IGNORED = {}
for name in ("cmake_minimum_required cmake_policy message mark_as_advanced enable_language "
             .. "set_directory_properties source_group site_name export"):gmatch("%S+") do
    IGNORED[name] = true
end
-- CMAKE_ variables that do not change what gets built
local HARMLESS = {}
for name in ("CMAKE_C_STANDARD CMAKE_CXX_STANDARD CMAKE_C_STANDARD_REQUIRED CMAKE_CXX_STANDARD_REQUIRED "
             .. "CMAKE_C_EXTENSIONS CMAKE_CXX_EXTENSIONS CMAKE_EXPORT_COMPILE_COMMANDS CMAKE_BUILD_TYPE "
             .. "CMAKE_MODULE_PATH CMAKE_C_FLAGS CMAKE_CXX_FLAGS CMAKE_EXE_LINKER_FLAGS "
             .. "CMAKE_POSITION_INDEPENDENT_CODE CMAKE_VERBOSE_MAKEFILE CMAKE_COLOR_MAKEFILE "
             .. "CMAKE_CONFIGURATION_TYPES CMAKE_INSTALL_RPATH CMAKE_BUILD_RPATH "
             .. "CMAKE_INSTALL_RPATH_USE_LINK_PATH"):gmatch("%S+") do
    HARMLESS[name] = true
end

local FALSE_WORDS = { ["0"] = true, OFF = true, NO = true, FALSE = true, N = true, IGNORE = true, NOTFOUND = true, [""] = true }
local TRUE_WORDS = { ["1"] = true, ON = true, YES = true, TRUE = true, Y = true }

-- ---------------------------------------------------------------------------
-- Interpreter

function M.run(ctx)
    local ROOT, BUILD = "@SOURCE@", "@BINARY@"
    local file = "CMakeLists.txt"
    ctx.aliases = {}
    local functions = {}
    local interpret

    local function note(where, msg) ctx:note(file, where.line, msg) end

    local function lookup(scope, name)
        if FACT_VARS[name] then return { item({ fact = FACT_VARS[name] }), scalar = true } end
        if BOOL_VARS[name] then
            return { item("1", BOOL_VARS[name]), item("", cond.negate(BOOL_VARS[name])), scalar = true }
        end
        return scope.vars[name]
    end

    -- An unset variable is empty in CMake too, so say it once
    local unset = {}
    local function note_unset(where, name)
        if not unset[name] then
            unset[name] = true
            note(where, "${" .. name .. "} is not set; taken as empty")
        end
    end

    local function describe(v)
        if type(v) ~= "table" then return tostring(v) end
        if v.option then return "${option." .. v.option.name .. "}" end
        return nil
    end

    local function unescape(s)
        return (s:gsub("\\(.)", function(c)
            if c == "n" then return "\n" elseif c == "t" then return "\t" end
            return c
        end))
    end

    -- Expand one argument to items. Items hold strings, or tables for things
    -- only known when Kindler runs: {fact}, {option}, {dep}, {unknown}.
    local function expand(scope, arg)
        if arg.raw then return { item(arg.text) } end
        local text = arg.text
        local whole = text:match("^%${([%w_%.%-%+/]+)}$")
        if whole and not arg.quoted then
            local value = lookup(scope, whole)
            if not value then
                note_unset(arg, whole)
                return {}
            end
            return value
        end

        local result = { item(""), scalar = true }
        local pos = 1
        while true do
            local s, e, name = text:find("%${([^{}]*)}", pos)
            local lit = unescape(text:sub(pos, (s or 0) - 1))
            if s and s > 1 and text:sub(s - 1, s - 1) == "\\" then s = nil; lit = unescape(text:sub(pos)) end
            if lit ~= "" then
                result = imp.product(result, { item(lit) }, function(a, b)
                    return type(a) == "table" and a or a .. b
                end)
            end
            if not s then break end
            local value = lookup(scope, name)
            if not value then
                note_unset(arg, name)
                value = { item("") }
            elseif #value ~= 1 and not (#value > 0 and imp.exclusive(value)) then
                local words = {}
                for _, it in ipairs(value) do
                    if not imp.is_true(it.g) or type(it.v) ~= "string" then
                        return { item({ unknown = "${" .. name .. "} depends on conditions in a way that cannot be written out" }) }
                    end
                    words[#words + 1] = it.v
                end
                value = { item(table.concat(words, ";")) }
            end
            if whole then return value end      -- "${X}"
            -- where no assignment ran, the variable is empty
            local covered = cond.FALSE
            for _, it in ipairs(value) do covered = cond.either(covered, it.g) end
            if not cond.exclusive(cond.TRUE, cond.negate(covered)) then
                value = imp.concat(value, { item("", cond.negate(covered)) })
            end
            result = imp.product(result, value, function(a, b)
                if type(a) == "table" then return a end
                local t = describe(b)
                if not t then return { unknown = b.unknown or ("${" .. name .. "} inside a string") } end
                return a .. t
            end)
            pos = e + 1
        end
        if arg.quoted then return result end
        local out = {}
        for _, it in ipairs(result) do
            if type(it.v) ~= "string" then
                out[#out + 1] = it
            else
                for word in it.v:gmatch("[^;]+") do out[#out + 1] = item(word, it.g) end
            end
        end
        return out
    end

    local function expand_all(scope, args, from, to)
        local out = {}
        for i = from or 1, to or #args do
            for _, it in ipairs(expand(scope, args[i])) do
                it = item(it.v, it.g)
                it.quoted = args[i].quoted
                out[#out + 1] = it
            end
        end
        return out
    end

    -- Keep string items, resolving the generator expressions with a plain
    -- meaning; note and drop the rest.
    local function strings(items, where, what)
        local out = {}
        for _, it in ipairs(items) do
            local v = it.v
            if type(v) == "table" then
                if v.option then
                    v = describe(v)
                elseif not v.drop then
                    note(where, what .. " dropped: " .. (v.unknown or "value is only known to CMake"))
                    v = nil
                else
                    v = nil
                end
            end
            local g = it.g
            -- $<$<BOOL:x>:y> is y if x
            local test, body = (v or ""):match("^%$<%$<BOOL:([^<>]*)>:([^<>]*)>$")
            if test then
                local opt = ctx.option_by_name[test:match("^%${option%.(.+)}$") or ""]
                if opt and opt.type == "bool" then
                    v, g = body, cond.both(g, cond.fact("option." .. opt.name))
                elseif not test:find("$", 1, true) then
                    v = not FALSE_WORDS[test:upper()] and body or ""
                end
            end
            if v and v:find("$<", 1, true) then
                local inner = v:match("^%$<BUILD_INTERFACE:([^<>]*)>$")
                if not inner and not v:match("^%$<INSTALL_INTERFACE:") then
                    note(where, what .. " dropped: generator expression " .. v)
                end
                v = inner
            end
            if v and v ~= "" and not imp.is_false(g) then out[#out + 1] = item(v, g) end
        end
        return out
    end

    -- A path as written in this scope's directory, relative to the root
    local function resolve_path(scope, path, where, what)
        if path:sub(1, #BUILD) == BUILD then
            note(where, what .. " " .. path:gsub(BUILD, "<build directory>") .. " dropped: generated at build time")
            return nil
        end
        if path:sub(1, #ROOT) == ROOT then return imp.normalize_path("./" .. path:sub(#ROOT + 1)) end
        return imp.join_path(scope.dir, path)
    end

    -- ---- conditions

    local function truth(scope, v)
        if type(v) == "table" then
            if v.option and v.option.type == "bool" then return cond.fact("option." .. v.option.name) end
            if v.dep or v.drop then return cond.TRUE end
            return nil, v.unknown or "tests a value only known to CMake"
        end
        local up = v:upper()
        if TRUE_WORDS[up] or v:match("^[1-9]%d*$") then return cond.TRUE end
        if FALSE_WORDS[up] or v:match("%-NOTFOUND$") then return cond.FALSE end
        return nil
    end

    local function variable_truth(scope, name, where)
        if BOOL_VARS[name] then return BOOL_VARS[name] end
        local value = lookup(scope, name)
        if value then
            return imp.any(value, function(v)
                local c, why = truth(scope, v)
                if c or why then return c, why end
                return cond.TRUE      -- a variable holding any other text is true
            end)
        end
        local pkg = name:match("^(.+)_FOUND$")
        if pkg and (scope.global.found[pkg] or scope.global.found[pkg:lower()]) then return cond.TRUE end
        if not unset[name] then
            unset[name] = true
            note(where, name .. " is never set here; taken as false")
        end
        return cond.FALSE
    end

    local function condition(scope, args)
        local pos = 1
        local function fail(msg) error({ why = msg }, 0) end
        local function must(c, why)
            if not c then fail(why or "condition not understood") end
            return c
        end
        local function keyword()
            local a = args[pos]
            return a and not a.quoted and a.text or nil
        end
        local function operand(a)
            if not a.quoted and not a.text:find("$", 1, true) then
                local value = lookup(scope, a.text)
                if value then return value end
            end
            return expand(scope, a)
        end
        local RELS = {
            STREQUAL = "==", EQUAL = "==", VERSION_EQUAL = "==", LESS = "<", GREATER = ">", LESS_EQUAL = "<=",
            GREATER_EQUAL = ">=", VERSION_LESS = "<", VERSION_GREATER = ">", VERSION_LESS_EQUAL = "<=",
            VERSION_GREATER_EQUAL = ">=", MATCHES = "match", IN_LIST = "list", STRLESS = false, STRGREATER = false,
        }
        local function compare(l, rel, r)
            if type(r) == "table" and type(l) ~= "table" and rel == "==" then l, r = r, l end
            if type(r) == "table" then return nil, r.unknown or "compares two values Kindler cannot see" end
            if type(l) == "table" then
                if l.option and rel ~= "match" then return imp.option_test(l.option, rel, r) end
                if not l.fact then return nil, l.unknown or "comparison Kindler cannot express" end
                if rel ~= "match" then
                    local want = literal(l.fact, r)
                    if not want then return nil, "unknown " .. l.fact .. " name " .. r end
                    return cond.cmp(l.fact, rel, want)
                end
                local values = {}
                for word in r:gsub("[%^%$%(%)]", ""):gmatch("[^|]+") do
                    if word:lower() == "bsd" and l.fact == "os" then
                        for _, b in ipairs(BOOL_VARS.BSD.values) do values[#values + 1] = b end
                    else
                        local want = literal(l.fact, word)
                        if not want then return nil, "pattern " .. r end
                        values[#values + 1] = want
                        if not r:find("^", 1, true) and not r:find("$", 1, true) then
                            if want == "arm" then values[#values + 1] = "aarch64" end
                            if want == "x86" then values[#values + 1] = "x86_64" end
                        end
                    end
                end
                if #values == 1 then return cond.cmp(l.fact, "==", values[1]) end
                return { op = "in", name = l.fact, values = values }
            end
            if rel == "match" then return nil, "MATCHES on a plain string" end
            local yes
            if rel == "==" then
                yes = l == r
            else
                yes = imp.version_compare(l, rel, r)
            end
            return yes and cond.TRUE or cond.FALSE
        end

        local expr
        local function primary()
            local a = args[pos]
            if not a then fail("incomplete condition") end
            if a.paren and a.text == "(" then
                pos = pos + 1
                local e = expr()
                if not (args[pos] and args[pos].paren) then fail("unbalanced parentheses") end
                pos = pos + 1
                return e
            end
            local word = keyword()
            if word == "DEFINED" and args[pos + 1] then
                local name = args[pos + 1].text
                pos = pos + 2
                if name:match("^ENV{") or name:match("^CACHE{") then fail("DEFINED " .. name) end
                return (scope.vars[name] or FACT_VARS[name]) and cond.TRUE or cond.FALSE
            elseif word == "TARGET" and args[pos + 1] then
                local name = args[pos + 1].text
                pos = pos + 2
                local t = ctx.by_name[ctx.aliases[name] or name]
                if t then return t.guard end
                fail("TARGET " .. name)
            elseif word == "EXISTS" or word == "COMMAND" or word == "POLICY" or word == "TEST"
                   or word == "IS_DIRECTORY" or word == "IS_ABSOLUTE" then
                fail(word .. " test")
            end
            pos = pos + 1
            local rel = keyword()
            if rel and RELS[rel] == false then fail(rel) end
            if rel and RELS[rel] then
                pos = pos + 1
                local rhs = args[pos]
                if not rhs then fail("incomplete condition") end
                pos = pos + 1
                local left, right
                if RELS[rel] == "list" then
                    left, right = operand(a), lookup(scope, rhs.text) or {}
                else
                    left, right = operand(a), operand(rhs)
                end
                if #left == 0 then left = { item("") } end
                if #right == 0 and RELS[rel] ~= "list" then right = { item("") } end
                return must(imp.any(left, function(l)
                    return imp.any(right, function(r)
                        return compare(l, RELS[rel] == "list" and "==" or RELS[rel], r)
                    end)
                end))
            end
            -- a constant or a variable name, possibly spelled ${VAR}
            if a.text:find("$", 1, true) then
                local value = expand(scope, a)
                return must(imp.any(value, function(v)
                    local c, why = truth(scope, v)
                    if c or why then return c, why end
                    return variable_truth(scope, v, a)
                end))
            end
            local const = truth(scope, a.text)
            if const then return const end
            if a.quoted then return cond.FALSE end
            return must(variable_truth(scope, a.text, a))
        end
        local function unary()
            if keyword() == "NOT" then
                pos = pos + 1
                return cond.negate(unary())
            end
            return primary()
        end
        local function conjunction()
            local c = unary()
            while keyword() == "AND" do pos = pos + 1; c = cond.both(c, unary()) end
            return c
        end
        expr = function()
            local c = conjunction()
            while keyword() == "OR" do pos = pos + 1; c = cond.either(c, conjunction()) end
            return c
        end

        local ok, res = pcall(function()
            local c = expr()
            if args[pos] then fail("condition not understood near " .. args[pos].text) end
            return c
        end)
        if ok then return res end
        if type(res) == "table" then return nil, res.why end
        error(res, 0)
    end

    -- ---- command helpers

    -- Split arguments at PUBLIC/PRIVATE/INTERFACE and call fn(visibility, items)
    local VISIBILITY = { PUBLIC = "public", PRIVATE = "private", INTERFACE = "interface",
                         LINK_PUBLIC = "public", LINK_PRIVATE = "private" }
    local function by_visibility(scope, cmd, guard, fn)
        local vis = "private"
        for i = 2, #cmd.args do
            local a = cmd.args[i]
            if not a.quoted and VISIBILITY[a.text] then
                vis = VISIBILITY[a.text]
            elseif a.text ~= "SYSTEM" and a.text ~= "BEFORE" and a.text ~= "AFTER" then
                fn(vis, under(expand(scope, a), guard))
            end
        end
    end

    local function single(scope, arg)
        if not arg then return nil end
        local v = expand(scope, arg)
        if #v == 1 and type(v[1].v) == "string" then return v[1].v end
        return nil
    end

    local function find_target(scope, cmd)
        local name = single(scope, cmd.args[1])
        local t = name and ctx.by_name[ctx.aliases[name] or name]
        if not t then
            note(cmd, cmd.name .. "(): target " .. (name or cmd.args[1] and cmd.args[1].text or "?") .. " was not imported")
        end
        return t
    end

    local function add_includes(scope, t, field, items, cmd)
        for _, it in ipairs(strings(items, cmd, "include directory")) do
            local p = resolve_path(scope, it.v, cmd, "include directory")
            if p then imp.add(t, field, p, it.g) end
        end
    end

    local function add_sources(scope, t, items, cmd)
        for _, it in ipairs(strings(items, cmd, "source")) do
            local p = resolve_path(scope, it.v, cmd, "source")
            if p then imp.add(t, "sources", p, it.g) end
        end
    end

    local function package_dep(name, where)
        if PACKAGES[name] then return PACKAGES[name] end
        note(where, "package " .. name .. " imported as dependency \"" .. name:lower() .. "\"; check the name")
        return name:lower()
    end

    local function add_links(t, items, cmd)
        t.pending_links = t.pending_links or {}
        local function link(name, g) table.insert(t.pending_links, item(name, g)) end
        for _, it in ipairs(items) do
            local v = it.v
            if type(v) == "table" and v.dep then
                link(v.dep, it.g)
            else
                for _, s in ipairs(strings({ it }, cmd, "library")) do
                    v = s.v
                    local ns = v:match("^([^:]+)::")
                    if v == "debug" or v == "optimized" or v == "general" then
                        note(cmd, "the " .. v .. " link keyword was ignored")
                    elseif ctx.aliases[v] or ctx.by_name[v] then
                        link(v, s.g)
                    elseif ns == "PkgConfig" then
                        for _, dep in ipairs(ctx.pkg_modules and ctx.pkg_modules[v:match("::(.+)$")] or {}) do
                            link(dep, s.g)
                        end
                    elseif ns then
                        ctx.namespaced = ctx.namespaced or {}
                        link(package_dep(ns, cmd), s.g)
                    elseif v:match("^%-l.") then
                        link(v:sub(3), s.g)
                    elseif v == "-pthread" then
                        link("pthread", s.g)
                    elseif v:match("^%-") then
                        imp.add(t, "ldflags", v, s.g)
                    elseif v:find("/", 1, true) or not v:match("^[%w_%-%.%+]+$") then
                        note(cmd, "library " .. v .. " dropped: Kindler links libraries by name")
                    else
                        link(v, s.g)
                    end
                end
            end
        end
    end

    local function glob(scope, cmd, recurse, from)
        local out = {}
        for _, it in ipairs(strings(expand_all(scope, cmd.args, from), cmd, "glob")) do
            local pattern = resolve_path(scope, it.v, cmd, "glob")
            if pattern and not pattern:find("\n") then
                local dir, base = pattern:match("^(.*)/([^/]*)$")
                dir, base = dir or ".", base or pattern
                local function q(s) return "'" .. s:gsub("'", "'\\''") .. "'" end
                local command
                if dir:find("[%*%?%[]") then
                    note(cmd, "glob " .. pattern .. " dropped: wildcards in directory names")
                elseif recurse then
                    command = "cd " .. q(ctx.root) .. " && find " .. q("./" .. dir) .. " -type f -name " .. q(base)
                else
                    -- everything but the wildcards is escaped
                    local safe = base:gsub("[^%w%*%?_%.%-]", "\\%0")
                    command = "cd " .. q(ctx.root) .. " && ls -d " .. q("./" .. dir) .. "/" .. safe
                end
                local pipe = command and io.popen(command .. " 2>/dev/null")
                if pipe then
                    local found = {}
                    for f in pipe:lines() do found[#found + 1] = imp.normalize_path(f) end
                    pipe:close()
                    table.sort(found)
                    for _, f in ipairs(found) do out[#out + 1] = item(ROOT .. "/" .. f, it.g) end
                end
            end
        end
        return out
    end

    -- ---- commands

    local C = {}

    function C.project(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if not name then return note(cmd, "project name not understood") end
        local version, i = nil, 2
        while cmd.args[i] do
            local word = cmd.args[i].text
            if word == "VERSION" or word == "DESCRIPTION" then
                local v = single(scope, cmd.args[i + 1])
                if word == "VERSION" then version = v elseif scope.dir == "" then ctx.description = v end
                i = i + 1
            elseif word == "HOMEPAGE_URL" then
                i = i + 1
            end
            i = i + 1
        end
        if not ctx.name then ctx.name, ctx.version = name, version end
        local function set(k, v) scope.vars[k] = { item(v or ""), scalar = true } end
        for _, p in ipairs({ "PROJECT", name }) do
            set(p .. "_SOURCE_DIR", ROOT .. (scope.dir ~= "" and "/" .. scope.dir or ""))
            set(p .. "_BINARY_DIR", BUILD)
            set(p .. "_VERSION", version)
            local n = 1
            for part in (version or ""):gmatch("%d+") do
                set(p .. "_VERSION_" .. (({ "MAJOR", "MINOR", "PATCH", "TWEAK" })[n] or "EXTRA"), part)
                n = n + 1
            end
        end
        set("PROJECT_NAME", name)
        set("CMAKE_PROJECT_NAME", ctx.name)
        set("CMAKE_PROJECT_VERSION", ctx.version)
    end

    function C.option(scope, cmd, guard)
        local name = cmd.args[1] and cmd.args[1].text
        if not name or not name:match("^[%w_%-]+$") then return note(cmd, "option name not understood") end
        if not imp.is_true(guard) then
            note(cmd, "option " .. name .. " is only offered when " .. cond.render(guard) .. "; Kindler always offers it")
        end
        local default = false
        if cmd.args[3] then
            local c = condition(scope, { cmd.args[3] })
            if c and c.op == "const" then
                default = c.value
            else
                note(cmd, "option " .. name .. ": default " .. cmd.args[3].text .. " depends on the system; using false")
            end
        end
        local decl = ctx:add_option({ name = name, type = "bool", default = default,
                                      description = cmd.args[2] and unescape(cmd.args[2].text) })
        scope.vars[name] = { item({ option = decl }), scalar = true }
    end

    function C.set(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if not name or name:match("^ENV{") then return note(cmd, "set() of " .. (name or "a computed name") .. " ignored") end
        local last, cache, parent = #cmd.args, nil, false
        for i = 2, #cmd.args do
            if not cmd.args[i].quoted and cmd.args[i].text == "CACHE" then
                cache, last = cmd.args[i + 1] and cmd.args[i + 1].text, i - 1
                break
            end
        end
        if not cache and last > 1 and cmd.args[last].text == "PARENT_SCOPE" then
            parent, last = true, last - 1
        end
        if name:match("^CMAKE_.*_FLAGS_%u+$") then
            return note(cmd, name .. " ignored: put per-configuration flags in the config section")
        elseif name:match("^CMAKE_") and not HARMLESS[name] then
            note(cmd, name .. " has no Kindler equivalent")
        end
        if cache and not name:match("^CMAKE_") and imp.is_true(guard) and cache ~= "INTERNAL" and last <= 2 then
            local default = last == 2 and single(scope, cmd.args[2]) or ""
            local decl = { name = name, type = "string", default = default }
            if cache == "BOOL" then
                decl.type = "bool"
                decl.default = not FALSE_WORDS[default:upper()]
            end
            for i = last + 3, #cmd.args do
                if cmd.args[i].text ~= "FORCE" then decl.description = unescape(cmd.args[i].text) end
            end
            scope.vars[name] = { item({ option = ctx:add_option(decl) }), scalar = true }
            return
        end
        local value = expand_all(scope, cmd.args, 2, last)
        value.scalar = last == 2
        local target = parent and scope.parent or scope
        if last == 1 then
            target.vars[name] = target.vars[name] and imp.assign(target.vars[name], {}, guard)
        else
            target.vars[name] = imp.assign(target.vars[name], value, guard)
        end
    end

    function C.unset(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if name and scope.vars[name] then
            scope.vars[name] = not imp.is_true(guard) and imp.assign(scope.vars[name], {}, guard) or nil
        end
    end

    function C.list(scope, cmd, guard)
        local op, name = cmd.args[1] and cmd.args[1].text, single(scope, cmd.args[2])
        if name and (op == "APPEND" or op == "PREPEND") then
            local value = under(expand_all(scope, cmd.args, 3), guard)
            local old = scope.vars[name] or {}
            scope.vars[name] = op == "APPEND" and imp.concat(old, value) or imp.concat(value, old)
        elseif name and op == "REMOVE_ITEM" and scope.vars[name] then
            local out, drop = {}, expand_all(scope, cmd.args, 3)
            for _, it in ipairs(scope.vars[name]) do
                local g = it.g
                for _, d in ipairs(drop) do
                    if type(d.v) == "string" and type(it.v) == "string"
                       and resolve_path(scope, d.v, cmd, "item") == resolve_path(scope, it.v, cmd, "item") then
                        g = cond.both(g, cond.negate(cond.both(guard, d.g)))
                    end
                end
                if not imp.is_false(g) then out[#out + 1] = item(it.v, g) end
            end
            scope.vars[name] = out
        elseif op == "REMOVE_DUPLICATES" or op == "SORT" then
            return
        else
            note(cmd, "list(" .. tostring(op) .. ") is not supported; " .. tostring(name) .. " may be wrong")
        end
    end

    function C.file(scope, cmd, guard)
        local op, name = cmd.args[1] and cmd.args[1].text, single(scope, cmd.args[2])
        if (op == "GLOB" or op == "GLOB_RECURSE") and name then
            local from = 3
            while cmd.args[from] and (cmd.args[from].text == "CONFIGURE_DEPENDS" or cmd.args[from].text == "RELATIVE"
                                      or cmd.args[from].text == "LIST_DIRECTORIES") do
                from = from + (cmd.args[from].text == "CONFIGURE_DEPENDS" and 1 or 2)
            end
            local found = glob(scope, cmd, op == "GLOB_RECURSE", from)
            note(cmd, "file(" .. op .. ") expanded to the " .. #found .. " file(s) present now; Kindler lists files explicitly")
            scope.vars[name] = imp.assign(scope.vars[name], found, guard)
        else
            note(cmd, "file(" .. tostring(op) .. ") is not supported")
        end
    end

    local function new_target(scope, cmd, name, typ, guard, from)
        local t = ctx:add_target(name, typ, guard, file, cmd.line)
        t.scope = scope
        t.pending_links = t.pending_links or {}
        add_sources(scope, t, under(expand_all(scope, cmd.args, from), guard), cmd)
        for family, var in pairs({ c = "CMAKE_C", ["c++"] = "CMAKE_CXX" }) do
            local std = scope.vars[var .. "_STANDARD"]
            if std and #std > 0 and type(std[#std].v) == "string" then
                local ext = scope.vars[var .. "_EXTENSIONS"]
                local gnu = not (ext and ext[1] and FALSE_WORDS[tostring(ext[1].v):upper()])
                t.std[family] = ctx:standard(family, std[#std].v, gnu, file, cmd.line)
                ctx.langs[family] = ctx.langs[family] or t.std[family]
            end
        end
        t.flag_vars = { c = scope.vars.CMAKE_C_FLAGS, ["c++"] = scope.vars.CMAKE_CXX_FLAGS,
                        link = scope.vars.CMAKE_EXE_LINKER_FLAGS }
        return t
    end

    function C.add_executable(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if not name then return note(cmd, "target name not understood") end
        local from = 2
        while cmd.args[from] and (cmd.args[from].text == "WIN32" or cmd.args[from].text == "MACOSX_BUNDLE"
                                  or cmd.args[from].text == "EXCLUDE_FROM_ALL") do from = from + 1 end
        if cmd.args[from] and (cmd.args[from].text == "ALIAS" or cmd.args[from].text == "IMPORTED") then
            return note(cmd, "add_executable(" .. cmd.args[from].text .. ") ignored")
        end
        new_target(scope, cmd, name, "executable", guard, from)
    end

    function C.add_library(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if not name then return note(cmd, "target name not understood") end
        local word, from, typ = cmd.args[2] and cmd.args[2].text, 3, nil
        if word == "ALIAS" then
            ctx.aliases[name] = single(scope, cmd.args[3])
            return
        elseif word == "STATIC" then typ = "static"
        elseif word == "SHARED" then typ = "shared"
        elseif word == "INTERFACE" then typ = "interface"
        elseif word == "MODULE" then
            typ = "shared"
            note(cmd, "module library " .. name .. " imported as a shared library")
        elseif word == "OBJECT" then
            typ = "static"
            note(cmd, "object library " .. name .. " imported as a static library")
        else
            from = 2
        end
        -- add_library(x ${TYPE} ...), with TYPE set under conditions
        local types = not typ and cmd.args[2] and word:match("^%${[%w_]+}$") and expand(scope, cmd.args[2]) or {}
        for _, it in ipairs(types) do
            if it.v ~= "SHARED" and it.v ~= "STATIC" and it.v ~= "MODULE" then types = {} break end
        end
        if #types > 0 then
            typ, from = types[1].v == "STATIC" and "static" or "shared", 3
        end
        for i = 2, #cmd.args do
            if cmd.args[i].text == "IMPORTED" then return note(cmd, "imported library " .. name .. " ignored") end
        end
        if cmd.args[from] and cmd.args[from].text == "EXCLUDE_FROM_ALL" then from = from + 1 end
        local shared
        if not typ then
            shared = scope.vars.BUILD_SHARED_LIBS and variable_truth(scope, "BUILD_SHARED_LIBS", cmd) or cond.FALSE
            typ = imp.is_true(shared) and "shared" or "static"
        end
        local t = new_target(scope, cmd, name, typ, guard, from)
        for i = 2, #types do
            local other = types[i].v == "STATIC" and "static" or "shared"
            if other ~= typ then imp.alternative_type(t, other, types[i].g) end
        end
        if shared and shared.op ~= "const" then imp.alternative_type(t, "shared", cond.both(guard, shared)) end
    end

    function C.target_sources(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then
            by_visibility(scope, cmd, guard, function(vis, items)
                if vis == "interface" then
                    note(cmd, "INTERFACE sources of " .. t.name .. " dropped")
                else
                    add_sources(scope, t, items, cmd)
                end
            end)
        end
    end

    function C.target_include_directories(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then
            by_visibility(scope, cmd, guard, function(vis, items)
                add_includes(scope, t, vis == "private" and "includes" or "public-includes", items, cmd)
            end)
        end
    end

    function C.target_compile_definitions(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then
            by_visibility(scope, cmd, guard, function(vis, items)
                for _, it in ipairs(strings(items, cmd, "definition")) do
                    imp.add(t, vis == "private" and "defines" or "public-defines", (it.v:gsub("^%-D", "")), it.g)
                end
            end)
        end
    end

    function C.target_compile_options(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then
            by_visibility(scope, cmd, guard, function(vis, items)
                if vis == "interface" then
                    return note(cmd, "INTERFACE compile options of " .. t.name .. " dropped: Kindler does not pass flags on")
                elseif vis == "public" then
                    note(cmd, "PUBLIC compile options of " .. t.name .. " apply to that target only")
                end
                for _, it in ipairs(strings(items, cmd, "compile option")) do imp.add_compile_arg(t, it.v, it.g) end
            end)
        end
    end

    function C.target_link_libraries(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then by_visibility(scope, cmd, guard, function(_, items) add_links(t, items, cmd) end) end
    end

    function C.target_link_options(scope, cmd, guard)
        local t = find_target(scope, cmd)
        if t then
            by_visibility(scope, cmd, guard, function(_, items)
                for _, it in ipairs(strings(items, cmd, "link option")) do
                    imp.add(t, "ldflags", (it.v:gsub("^LINKER:", "-Wl,")), it.g)
                end
            end)
        end
    end

    function C.target_compile_features(scope, cmd, guard)
        local t = find_target(scope, cmd)
        for i = 2, #cmd.args do
            local family, std = cmd.args[i].text:match("^(%l+)_std_(%d+)$")
            if t and family then
                family = family == "cxx" and "c++" or "c"
                t.std[family] = t.std[family] or ctx:standard(family, std, true, file, cmd.line)
            end
        end
    end

    local function set_property(scope, cmd, t, key, value, guard)
        local v = #value == 1 and type(value[1].v) == "string" and value[1].v
        if key == "OUTPUT_NAME" and v then
            t.output_name = v
        elseif key == "PREFIX" and v then
            t.output_prefix = v
        elseif (key == "C_STANDARD" or key == "CXX_STANDARD") and v then
            local family = key == "C_STANDARD" and "c" or "c++"
            t.std[family] = ctx:standard(family, v, t.gnu ~= false, file, cmd.line)
        elseif (key == "C_EXTENSIONS" or key == "CXX_EXTENSIONS") and v then
            if FALSE_WORDS[v:upper()] then
                t.gnu = false
                for f, s in pairs(t.std) do t.std[f] = s:gsub("^gnu", "c") end
            end
        elseif key == "COMPILE_DEFINITIONS" then
            for _, it in ipairs(strings(under(value, guard), cmd, "definition")) do imp.add(t, "defines", it.v, it.g) end
        elseif key == "COMPILE_FLAGS" or key == "COMPILE_OPTIONS" then
            for _, it in ipairs(strings(under(value, guard), cmd, "compile option")) do
                for w in it.v:gmatch("%S+") do imp.add_compile_arg(t, w, it.g) end
            end
        elseif key ~= "POSITION_INDEPENDENT_CODE" and not key:match("_STANDARD_REQUIRED$") and key ~= "FOLDER"
               and key ~= "LINKER_LANGUAGE" then
            note(cmd, "property " .. key .. " of " .. t.name .. " ignored")
        end
    end

    function C.set_target_properties(scope, cmd, guard)
        local names, i = {}, 1
        while cmd.args[i] and cmd.args[i].text ~= "PROPERTIES" do
            for _, it in ipairs(expand(scope, cmd.args[i])) do names[#names + 1] = it.v end
            i = i + 1
        end
        for _, name in ipairs(names) do
            local t = ctx.by_name[ctx.aliases[name] or name]
            for k = i + 1, #cmd.args - 1, 2 do
                if t then set_property(scope, cmd, t, cmd.args[k].text, expand(scope, cmd.args[k + 1]), guard) end
            end
        end
    end

    function C.set_property(scope, cmd, guard)
        local kind, name = cmd.args[1] and cmd.args[1].text, cmd.args[2] and single(scope, cmd.args[2])
        local at
        for i, a in ipairs(cmd.args) do if a.text == "PROPERTY" then at = i end end
        if not at or not name or not cmd.args[at + 1] then return note(cmd, "set_property() ignored") end
        local key, value = cmd.args[at + 1].text, expand_all(scope, cmd.args, at + 2)
        if kind == "CACHE" and key == "STRINGS" and ctx.option_by_name[name] then
            local decl = ctx.option_by_name[name]
            decl.type, decl.choices = "choice", {}
            local has = false
            for _, it in ipairs(value) do
                decl.choices[#decl.choices + 1] = it.v
                has = has or it.v == decl.default
            end
            if not has then table.insert(decl.choices, 1, decl.default) end
        elseif kind == "TARGET" and ctx.by_name[name] then
            set_property(scope, cmd, ctx.by_name[name], key, value, guard)
        else
            note(cmd, "set_property(" .. kind .. ") ignored")
        end
    end

    -- Directory-wide settings reach every target of this directory
    local function directory(kind)
        return function(scope, cmd, guard)
            local items = {}
            for _, a in ipairs(cmd.args) do
                if a.text ~= "SYSTEM" and a.text ~= "BEFORE" and a.text ~= "AFTER" then
                    for _, it in ipairs(under(expand(scope, a), guard)) do items[#items + 1] = it end
                end
            end
            table.insert(scope.settings, { kind = kind, items = items, cmd = cmd, dir = scope.dir, file = file })
        end
    end
    C.include_directories = directory("include")
    C.add_definitions = directory("option")
    C.add_compile_definitions = directory("define")
    C.add_compile_options = directory("option")
    C.link_libraries = directory("link")
    C.add_link_options = directory("ldflag")

    local function apply_settings(scope)
        local saved = file
        for _, t in ipairs(ctx.targets) do
            if t.scope == scope and t.type ~= "interface" then
                for _, s in ipairs(scope.settings) do
                    file = s.file
                    if s.kind == "include" then
                        add_includes({ dir = s.dir }, t, "includes", s.items, s.cmd)
                    elseif s.kind == "link" then
                        add_links(t, s.items, s.cmd)
                    else
                        for _, it in ipairs(strings(s.items, s.cmd, "setting")) do
                            if s.kind == "option" then
                                imp.add_compile_arg(t, it.v, it.g)
                            elseif s.kind == "define" then
                                imp.add(t, "defines", it.v, it.g)
                            else
                                imp.add(t, "ldflags", it.v, it.g)
                            end
                        end
                    end
                end
            end
        end
        file = saved
    end

    function C.find_package(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        if not name then return note(cmd, "package name not understood") end
        local required = false
        for _, a in ipairs(cmd.args) do required = required or a.text == "REQUIRED" end
        if name == "PkgConfig" then
            scope.global.found.PkgConfig = true
            scope.global.found.PKG_CONFIG = true
            return
        end
        if name == "Git" or name == "Doxygen" or name:match("^Python") then
            return note(cmd, "find_package(" .. name .. ") ignored: a build tool, not a library")
        end
        local dep = package_dep(name, cmd)
        if not required and name ~= "Threads" then
            note(cmd, "optional package " .. name .. " is taken as present; add an option if it must stay optional")
        end
        scope.global.found[name], scope.global.found[name:lower()] = true, true
        for _, prefix in ipairs({ name, name:upper() }) do
            for _, suffix in ipairs({ "LIBRARIES", "LIBRARY", "LIBS" }) do
                scope.vars[prefix .. "_" .. suffix] = { item({ dep = dep }), scalar = true }
            end
            -- Kindler adds a dependency's own flags
            for _, suffix in ipairs({ "INCLUDE_DIRS", "INCLUDE_DIR", "DEFINITIONS", "CFLAGS" }) do
                scope.vars[prefix .. "_" .. suffix] = { item({ drop = true }), scalar = true }
            end
        end
        if name == "Threads" then scope.vars.CMAKE_THREAD_LIBS_INIT = { item({ dep = dep }), scalar = true } end
    end

    local function pkg_modules(scope, cmd, guard)
        local prefix = single(scope, cmd.args[1])
        local required, deps = false, {}
        for _, it in ipairs(expand_all(scope, cmd.args, 2)) do
            if it.v == "REQUIRED" then required = true
            elseif type(it.v) == "string" and not it.v:match("^[%u_]+$") then
                deps[#deps + 1] = it.v:gsub("([<>=]+)", " %1 ")
            end
        end
        if not prefix or #deps == 0 then return note(cmd, cmd.name .. "() not understood") end
        if not required then
            note(cmd, "optional package " .. table.concat(deps, ", ") .. " is taken as present")
        end
        ctx.pkg_modules = ctx.pkg_modules or {}
        ctx.pkg_modules[prefix] = deps
        scope.global.found[prefix] = true
        local libs = {}
        for _, d in ipairs(deps) do libs[#libs + 1] = item({ dep = d }) end
        scope.vars[prefix .. "_LIBRARIES"] = libs
        scope.vars[prefix .. "_LINK_LIBRARIES"] = libs
        scope.vars[prefix .. "_LDFLAGS"] = libs
        for _, s in ipairs({ "INCLUDE_DIRS", "CFLAGS", "CFLAGS_OTHER", "LIBRARY_DIRS" }) do
            scope.vars[prefix .. "_" .. s] = { item({ drop = true }) }
        end
    end
    C.pkg_check_modules = pkg_modules
    C.pkg_search_module = pkg_modules

    function C.find_library(scope, cmd, guard)
        local name = single(scope, cmd.args[1])
        local i = cmd.args[2] and cmd.args[2].text == "NAMES" and 3 or 2
        local lib = single(scope, cmd.args[i])
        if name and lib then scope.vars[name] = { item({ dep = lib }), scalar = true } end
    end

    local function unknown_result(index)
        return function(scope, cmd)
            local at = index > 0 and index or #cmd.args
            local name = cmd.args[at] and cmd.args[at].text
            if name then
                local what = cmd.name .. "() result " .. name
                scope.vars[name] = { item({ unknown = what }), scalar = true }
                note(cmd, cmd.name .. "(" .. name .. ") is not run; for config checks see Kindler's config-header section")
            end
        end
    end
    C.find_path, C.find_file, C.find_program = unknown_result(1), unknown_result(1), unknown_result(1)
    C.check_include_file, C.check_include_files = unknown_result(2), unknown_result(2)
    C.check_function_exists, C.check_type_size = unknown_result(2), unknown_result(2)
    C.check_symbol_exists, C.check_library_exists = unknown_result(3), unknown_result(4)
    C.check_c_compiler_flag, C.check_cxx_compiler_flag = unknown_result(2), unknown_result(2)
    C.check_c_source_compiles, C.check_cxx_source_compiles = unknown_result(2), unknown_result(2)
    C.check_include_file_cxx, C.check_cxx_symbol_exists = unknown_result(2), unknown_result(3)

    function C.include(scope, cmd, guard)
        local name = single(scope, cmd.args[1]) or cmd.args[1] and cmd.args[1].text or "?"
        if not (name:match("^Check") or name:match("^CPack") or name:match("^CTest") or name == "GNUInstallDirs"
                or name:match("^CMake")) then
            note(cmd, "include(" .. name .. ") was not followed")
        end
    end

    function C.add_subdirectory(scope, cmd, guard)
        local sub = single(scope, cmd.args[1])
        local dir = sub and resolve_path(scope, sub, cmd, "directory")
        if not dir then return note(cmd, "add_subdirectory() not understood") end
        local path = dir .. "/CMakeLists.txt"
        local text = ctx:read(path)
        if not text then return note(cmd, path .. " not found") end
        local child = { vars = setmetatable({}, { __index = scope.vars }), dir = dir, parent = scope,
                        settings = {}, global = scope.global }
        for _, s in ipairs(scope.settings) do child.settings[#child.settings + 1] = s end
        for k, v in pairs({ SOURCE = ROOT .. "/" .. dir, BINARY = BUILD }) do
            child.vars["CMAKE_CURRENT_" .. k .. "_DIR"] = { item(v), scalar = true }
        end
        child.vars.CMAKE_CURRENT_LIST_DIR = child.vars.CMAKE_CURRENT_SOURCE_DIR
        M.run_file(path, text, child, guard)
    end

    function C.install(scope, cmd, guard)
        local kind = cmd.args[1] and cmd.args[1].text
        if kind == "TARGETS" then
            for i = 2, #cmd.args do
                local w = cmd.args[i].text
                if w == "RUNTIME" or w == "LIBRARY" or w == "ARCHIVE" or w == "DESTINATION" or w == "EXPORT"
                   or w == "COMPONENT" or w == "PUBLIC_HEADER" or w == "INCLUDES" or w == "BUNDLE" then break end
                for _, it in ipairs(under(expand(scope, cmd.args[i]), guard)) do
                    local t = ctx.by_name[ctx.aliases[it.v] or it.v]
                    if t then
                        t.installed = t.installed and cond.either(t.installed, it.g) or it.g
                        ctx.installs = true
                    end
                end
            end
        elseif kind == "FILES" then
            local files, i = {}, 2
            while cmd.args[i] and cmd.args[i].text ~= "DESTINATION" and cmd.args[i].text ~= "TYPE" do
                for _, it in ipairs(under(expand(scope, cmd.args[i]), guard)) do files[#files + 1] = it end
                i = i + 1
            end
            local dest = cmd.args[i] and cmd.args[i].text == "TYPE" and cmd.args[i + 1].text == "INCLUDE" and "include"
                         or single(scope, cmd.args[i + 1]) or "?"
            local sub = dest:match("^include/?(.*)$")
            if sub then
                for _, it in ipairs(strings(files, cmd, "header")) do
                    local p = resolve_path(scope, it.v, cmd, "header")
                    if p then ctx:install_header(p, sub:gsub("/$", ""), it.g, file, cmd.line) end
                end
            else
                note(cmd, "install(FILES) to " .. dest .. " ignored: Kindler installs programs, libraries and headers")
            end
        elseif kind ~= "EXPORT" then
            note(cmd, "install(" .. tostring(kind) .. ") ignored")
        end
    end

    function C.enable_testing() end
    function C.add_test(scope, cmd) ctx:note(nil, nil, "tests are not imported: Kindler has no test runner") end
    C.set_tests_properties = C.enable_testing
    C["return"] = function(scope, cmd) note(cmd, "return() ignored; what follows it was still imported") end

    -- ---- control flow

    interpret = function(scope, body, guard)
        for _, cmd in ipairs(body) do
            if cmd.name == "if" then
                local remaining = guard
                for n, branch in ipairs(cmd.body) do
                    local c, why = cond.TRUE, nil
                    if branch.cmd.name ~= "else" and not imp.is_false(remaining) then
                        c, why = condition(scope, branch.cmd.args)
                    end
                    if not c then
                        note(branch.cmd, "condition cannot be expressed (" .. why .. "); lines "
                             .. branch.cmd.line .. "-" .. cmd.last_line .. " were skipped")
                        break
                    end
                    local g = cond.both(remaining, c)
                    if not imp.is_false(g) then interpret(scope, branch.body, g) end
                    remaining = cond.both(remaining, cond.negate(c))
                end
            elseif cmd.name == "foreach" then
                local name, args = cmd.args[1] and cmd.args[1].text, cmd.args
                local values
                if args[2] and args[2].text == "IN" and args[3] and args[3].text == "LISTS" then
                    values = {}
                    for i = 4, #args do values = imp.concat(values, lookup(scope, args[i].text) or {}) end
                elseif args[2] and args[2].text ~= "RANGE" and args[2].text ~= "IN" then
                    values = expand_all(scope, args, 2)
                elseif args[3] and args[3].text == "ITEMS" then
                    values = expand_all(scope, args, 4)
                end
                if not name or not values then
                    note(cmd, "this form of foreach() is not supported; lines " .. cmd.line .. "-" .. cmd.last_line .. " were skipped")
                else
                    for _, it in ipairs(values) do
                        scope.vars[name] = { item(it.v), scalar = true }
                        interpret(scope, cmd.body, cond.both(guard, it.g))
                    end
                    scope.vars[name] = nil
                end
            elseif cmd.name == "function" or cmd.name == "macro" then
                functions[(cmd.args[1] and cmd.args[1].text or ""):lower()] = true
                note(cmd, cmd.name .. " " .. (cmd.args[1] and cmd.args[1].text or "?") .. "() was not imported")
            elseif cmd.name == "while" or cmd.name == "block" then
                note(cmd, cmd.name .. "() is not supported; lines " .. cmd.line .. "-" .. cmd.last_line .. " were skipped")
            elseif C[cmd.name] then
                C[cmd.name](scope, cmd, guard)
            elseif functions[cmd.name] then
                note(cmd, "call to " .. cmd.name .. "() ignored")
            elseif not IGNORED[cmd.name] then
                note(cmd, cmd.name .. "() is not supported")
            end
        end
    end

    function M.run_file(path, text, scope, guard)
        local saved = file
        file = path
        local commands, line, err = parse_commands(text)
        local ok, tree
        if commands then
            ok, tree = pcall(build_tree, commands)
            if not ok then
                if type(tree) ~= "table" then error(tree, 0) end
                line, err = tree.line, tree.msg
            end
        end
        if not ok then
            require("lib.diagnostics").error("E124", path .. ":" .. line .. ": " .. err)
        end
        interpret(scope, tree, guard)
        apply_settings(scope)
        file = saved
    end

    local scope = { vars = {}, dir = "", settings = {}, global = { found = {} } }
    for k, v in pairs({
        CMAKE_SOURCE_DIR = ROOT, CMAKE_CURRENT_SOURCE_DIR = ROOT, CMAKE_CURRENT_LIST_DIR = ROOT,
        CMAKE_BINARY_DIR = BUILD, CMAKE_CURRENT_BINARY_DIR = BUILD, CMAKE_VERSION = "3.31.0",
        CMAKE_C_FLAGS = "", CMAKE_CXX_FLAGS = "", CMAKE_EXE_LINKER_FLAGS = "", CMAKE_BUILD_TYPE = "Release",
        CMAKE_INSTALL_BINDIR = "bin", CMAKE_INSTALL_LIBDIR = "lib", CMAKE_INSTALL_INCLUDEDIR = "include",
        CMAKE_INSTALL_DATADIR = "share", CMAKE_INSTALL_MANDIR = "share/man", CMAKE_INSTALL_DOCDIR = "share/doc",
        CMAKE_INSTALL_PREFIX = "/usr/local", CMAKE_INSTALL_FULL_BINDIR = "bin", CMAKE_INSTALL_FULL_LIBDIR = "lib",
        CMAKE_INSTALL_FULL_INCLUDEDIR = "include", CMAKE_INSTALL_FULL_DATADIR = "share",
    }) do scope.vars[k] = { item(v), scalar = true } end
    scope.vars.CMAKE_DL_LIBS = { item({ dep = "dl" }), scalar = true }

    M.run_file("CMakeLists.txt", ctx:read("CMakeLists.txt"), scope, cond.TRUE)

    -- Finish targets now that all their settings are known
    for _, t in ipairs(ctx.targets) do
        file = t.file
        local where = { line = t.line }
        if t.type ~= "interface" then
            local cxx = false
            for _, s in ipairs(t.fields.sources or {}) do cxx = cxx or s.v:match("%.c[cpx][px]?$") end
            for kind, items in pairs({ cflags = t.flag_vars[cxx and "c++" or "c"], ldflags = t.flag_vars.link }) do
                for _, it in ipairs(strings(items, where, "flags")) do
                    for w in it.v:gmatch("%S+") do
                        if kind == "cflags" then imp.add_compile_arg(t, w, it.g) else imp.add(t, kind, w, it.g) end
                    end
                end
            end
            if t.output_name or t.output_prefix then
                local base = t.output_name or t.name
                local prefix = t.output_prefix or "lib"
                if t.type == "executable" then
                    imp.add(t, "output", base)
                else
                    imp.add(t, "output", prefix .. base .. (t.type == "static" and ".a" or ".so"))
                    for _, alt in ipairs(t.alternatives or {}) do
                        imp.add(t, "output", prefix .. base .. (alt.v == "static" and ".a" or ".so"), alt.g)
                    end
                end
            end
        end
    end
    if not ctx.langs.c and not ctx.langs["c++"] then
        ctx:note(nil, nil, "no language standard is set; using the compilers' usual default, gnu17 / gnu++17")
    end
end

return M
