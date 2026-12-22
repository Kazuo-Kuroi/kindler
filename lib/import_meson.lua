-- lib/import_meson.lua
-- Reads a basic Meson project. See lib/import.lua for how guards work.

local cond = require("lib.conditions")
local imp = require("lib.import")
local M = {}

local item, under = imp.item, imp.under

-- ---------------------------------------------------------------------------
-- Lexer

local KEYWORDS = { ["if"] = true, ["elif"] = true, ["else"] = true, ["endif"] = true, ["foreach"] = true,
                   ["endforeach"] = true, ["and"] = true, ["or"] = true, ["not"] = true, ["in"] = true,
                   ["true"] = true, ["false"] = true, ["break"] = true, ["continue"] = true }

local function syntax_error(line, msg) error({ line = line, msg = msg }, 0) end

local ESCAPES = { n = "\n", t = "\t", r = "\r", ["\\"] = "\\", ["'"] = "'" }

local function lex(src)
    local toks, i, line, depth = {}, 1, 1, 0
    local function push(kind, text) toks[#toks + 1] = { kind = kind, text = text, line = line } end
    while i <= #src do
        local ch = src:sub(i, i)
        if ch == "\n" then
            if depth == 0 then push("eol") end
            line = line + 1
            i = i + 1
        elseif ch:match("%s") then
            i = i + 1
        elseif ch == "\\" and src:match("^\\[ \t\r]*\n", i) then
            i = src:find("\n", i, true) + 1
            line = line + 1
        elseif ch == "#" then
            i = src:find("\n", i, true) or #src + 1
        elseif ch == "'" or src:match("^f'", i) then
            local format = ch == "f"
            if format then i = i + 1 end
            if src:sub(i, i + 2) == "'''" then
                local close = src:find("'''", i + 3, true)
                if not close then syntax_error(line, "unterminated string") end
                local text = src:sub(i + 3, close - 1)
                push(format and "fstring" or "string", text)
                for _ in text:gmatch("\n") do line = line + 1 end
                i = close + 3
            else
                local out = {}
                i = i + 1
                while true do
                    local c = src:sub(i, i)
                    if c == "" or c == "\n" then syntax_error(line, "unterminated string") end
                    if c == "'" then break end
                    if c == "\\" then
                        i = i + 1
                        local e = src:sub(i, i)
                        out[#out + 1] = ESCAPES[e] or ("\\" .. e)
                    else
                        out[#out + 1] = c
                    end
                    i = i + 1
                end
                i = i + 1
                push(format and "fstring" or "string", table.concat(out))
            end
        elseif ch:match("[%a_]") then
            local word = src:match("^[%w_]+", i)
            push(KEYWORDS[word] and word or "id", word)
            i = i + #word
        elseif ch:match("%d") then
            local word = src:match("^%w+", i)
            push("number", tonumber(word))
            if not tonumber(word) then syntax_error(line, "number " .. word) end
            i = i + #word
        else
            local two = src:sub(i, i + 1)
            if two == "==" or two == "!=" or two == "<=" or two == ">=" or two == "+=" then
                push(two)
                i = i + 2
            elseif ch:match("[%(%)%[%]{},:%.=<>%+%-%*/%%%?]") then
                if ch:match("[%(%[{]") then depth = depth + 1 end
                if ch:match("[%)%]}]") then depth = depth - 1 end
                push(ch)
                i = i + 1
            else
                syntax_error(line, "unexpected '" .. ch .. "'")
            end
        end
    end
    push("eol")
    push("eof")
    return toks
end

-- ---------------------------------------------------------------------------
-- Parser

local function parse(src)
    local toks, pos = lex(src), 1
    local function kind() return toks[pos].kind end
    local function accept(k)
        if toks[pos].kind == k then
            pos = pos + 1
            return toks[pos - 1]
        end
    end
    local function expect(k)
        local t = accept(k)
        if not t then syntax_error(toks[pos].line, "expected '" .. k .. "' before '" .. tostring(toks[pos].text or kind()) .. "'") end
        return t
    end
    local expr

    local function arguments(close)
        local args, kwargs = {}, {}
        while not accept(close) do
            local line = toks[pos].line
            local value = expr()
            if accept(":") then
                if close == "}" then
                    kwargs[#kwargs + 1] = { key = value, value = expr() }
                else
                    if value.op ~= "id" then syntax_error(line, "keyword name expected") end
                    kwargs[value.name] = expr()
                end
            else
                args[#args + 1] = value
            end
            if not accept(",") then
                expect(close)
                break
            end
        end
        return args, kwargs
    end

    local function primary()
        local t = toks[pos]
        pos = pos + 1
        local node = { line = t.line }
        if t.kind == "string" or t.kind == "fstring" or t.kind == "number" then
            node.op, node.value = t.kind, t.text
        elseif t.kind == "true" or t.kind == "false" then
            node.op, node.value = "bool", t.kind == "true"
        elseif t.kind == "id" then
            node.op, node.name = "id", t.text
        elseif t.kind == "(" then
            node = expr()
            expect(")")
        elseif t.kind == "[" then
            node.op, node.items = "array", (arguments("]"))
        elseif t.kind == "{" then
            local _, entries = arguments("}")
            node.op, node.entries = "dict", entries
        else
            syntax_error(t.line, "unexpected '" .. tostring(t.text or t.kind) .. "'")
        end
        while true do
            local line = toks[pos].line
            if node.op == "id" and accept("(") then
                local args, kwargs = arguments(")")
                node = { op = "call", name = node.name, args = args, kwargs = kwargs, line = line }
            elseif accept(".") then
                local name = expect("id").text
                expect("(")
                local args, kwargs = arguments(")")
                node = { op = "method", object = node, name = name, args = args, kwargs = kwargs, line = line }
            elseif accept("[") then
                node = { op = "index", object = node, index = expr(), line = line }
                expect("]")
            else
                return node
            end
        end
    end

    local function unary()
        local line = toks[pos].line
        if accept("not") then return { op = "not", unary(), line = line } end
        if accept("-") then return { op = "neg", unary(), line = line } end
        return primary()
    end
    local function binary(next_level, ops)
        return function()
            local left = next_level()
            while ops[kind()] do
                local t = toks[pos]
                pos = pos + 1
                left = { op = "binary", rel = t.kind, left, next_level(), line = t.line }
            end
            return left
        end
    end
    local product = binary(unary, { ["*"] = true, ["/"] = true, ["%"] = true })
    local sum = binary(product, { ["+"] = true, ["-"] = true })
    local comparison = function()
        local left = sum()
        local t = toks[pos]
        local rel = t.kind
        if rel == "not" and toks[pos + 1].kind == "in" then
            pos = pos + 2
            return { op = "not", { op = "binary", rel = "in", left, sum(), line = t.line }, line = t.line }
        end
        if rel == "==" or rel == "!=" or rel == "<" or rel == "<=" or rel == ">" or rel == ">=" or rel == "in" then
            pos = pos + 1
            return { op = "binary", rel = rel, left, sum(), line = t.line }
        end
        return left
    end
    local conjunction = binary(comparison, { ["and"] = true })
    local disjunction = binary(conjunction, { ["or"] = true })
    expr = function()
        local c = disjunction()
        local line = toks[pos].line
        if accept("?") then
            local a = expr()
            expect(":")
            return { op = "ternary", c, a, expr(), line = line }
        end
        return c
    end

    local function block(closers)
        local out = {}
        while true do
            while accept("eol") do end
            local t = toks[pos]
            if closers[t.kind] then return out end
            if t.kind == "eof" then syntax_error(t.line, "unexpected end of file") end
            pos = pos + 1
            if t.kind == "if" then
                local node = { op = "if", line = t.line, branches = {} }
                local closer = { ["elif"] = true, ["else"] = true, ["endif"] = true }
                node.branches[1] = { line = t.line, test = expr() }
                node.branches[1].body = block(closer)
                while not accept("endif") do
                    local b = toks[pos]
                    pos = pos + 1
                    local branch = { line = b.line }
                    if b.kind == "elif" then branch.test = expr() end
                    branch.body = block(closer)
                    node.branches[#node.branches + 1] = branch
                end
                node.last_line = toks[pos - 1].line
                out[#out + 1] = node
            elseif t.kind == "foreach" then
                local node = { op = "foreach", line = t.line, names = { expect("id").text } }
                if accept(",") then node.names[2] = expect("id").text end
                expect(":")
                node.over = expr()
                node.body = block({ ["endforeach"] = true })
                node.last_line = expect("endforeach").line
                out[#out + 1] = node
            elseif t.kind == "break" or t.kind == "continue" then
                out[#out + 1] = { op = t.kind, line = t.line }
            else
                pos = pos - 1
                local node = expr()
                if node.op == "id" and (kind() == "=" or kind() == "+=") then
                    local rel = toks[pos].kind
                    pos = pos + 1
                    node = { op = "assign", name = node.name, append = rel == "+=", value = expr(), line = t.line }
                end
                out[#out + 1] = node
            end
            if kind() ~= "eof" then expect("eol") end
        end
    end
    return block({ eof = true })
end

-- ---------------------------------------------------------------------------
-- Interpreter
--
-- Values are lists of items (Meson flattens nested arrays anyway). `scalar` on
-- a list marks a single value rather than an array. An item's v is a string,
-- number or boolean, or a table with a kind:
--   cond {c}  option {decl}  fact {name}  file {path}  inc {path}
--   target {t}  dep {name}  compiler  machine  meson  opaque {why}

local OS = { darwin = "macos", sunos = "solaris", gnu = "hurd" }

local function literal(fact, text)
    if fact == "os" then return OS[text] or text end
    if fact == "compiler" and text == "clang-cl" then return "clang" end
    return text
end

-- Things with nothing to carry over
local IGNORED = { message = true, warning = true, summary = true, assert = true, error = true, debug = true }

local BUILTIN_OPTIONS = { prefix = "/usr/local", bindir = "bin", libdir = "lib", includedir = "include",
                          datadir = "share", mandir = "share/man", sysconfdir = "etc", localstatedir = "var",
                          libexecdir = "libexec", default_library = "shared", buildtype = "release",
                          debug = false, optimization = "2", werror = false }

local KNOWN_KWARGS = {}
for k in ("sources dependencies include_directories c_args cpp_args link_with link_whole link_args install "
          .. "override_options name_prefix name_suffix version soversion pic install_rpath build_by_default "
          .. "native implicit_include_directories language gnu_symbol_visibility win_subsystem gui_app "
          .. "install_dir install_mode build_rpath extra_files pie"):gmatch("%S+") do
    KNOWN_KWARGS[k] = true
end

function M.run(ctx)
    local file, dir = "meson.build", ""
    local vars = {}
    local exec, eval
    local project_args, link_args, default_library = {}, {}, "shared"

    local function note(node, msg) ctx:note(file, node.line, msg) end
    local function one(v) return { item(v), scalar = true } end
    local function opaque(why) return one({ kind = "opaque", why = why }) end

    local function truth(v)
        if type(v) == "boolean" then return v and cond.TRUE or cond.FALSE end
        if type(v) == "table" then
            if v.kind == "cond" then return v.c end
            if v.kind == "option" and v.decl.type == "bool" then return cond.fact("option." .. v.decl.name) end
            return nil, v.why or "test of something only Meson knows"
        end
        return nil, "test of a value that is not true or false"
    end
    local function to_cond(items) return imp.any(items, truth) end
    local function from_cond(c)
        if c.op == "const" then return one(c.value) end
        return one({ kind = "cond", c = c })
    end

    -- A value as text for use inside a larger string, or nil
    local function text_of(v)
        if type(v) == "string" then return v end
        if type(v) == "number" then return string.format("%d", v) end
        if type(v) == "boolean" then return tostring(v) end
        if v.kind == "option" then return "${option." .. v.decl.name .. "}" end
        if v.kind == "fact" then return "${" .. v.name .. "}" end
        if v.kind == "file" then return v.path end
        return nil
    end
    local function join(a, b, sep)
        return imp.product(a, b, function(x, y)
            local tx, ty = text_of(x), text_of(y)
            if not tx or not ty then
                return { kind = "opaque", why = (type(x) == "table" and x.why) or (type(y) == "table" and y.why)
                         or "string built from a value only Meson knows" }
            end
            if sep == "/" and (ty:sub(1, 1) == "/" or tx == "") then return ty end
            return tx .. sep .. ty
        end)
    end

    local function compare(l, rel, r)
        if type(l) ~= "table" and type(r) == "table" then
            l, r = r, l
            rel = ({ ["<"] = ">", [">"] = "<", ["<="] = ">=", [">="] = "<=" })[rel] or rel
        end
        if type(r) == "table" then return nil, r.why or "compares two values Kindler cannot see" end
        if type(l) == "table" then
            if l.kind == "option" then return imp.option_test(l.decl, rel, tostring(r)) end
            if l.kind == "fact" and type(r) == "string" then return cond.cmp(l.name, rel, literal(l.name, r)) end
            if l.kind == "cond" and type(r) == "boolean" and (rel == "==" or rel == "!=") then
                return (rel == "==") == r and l.c or cond.negate(l.c)
            end
            return nil, l.why or "comparison Kindler cannot express"
        end
        local yes
        if rel == "==" then yes = l == r
        elseif rel == "!=" then yes = l ~= r
        elseif type(l) ~= type(r) or type(l) == "boolean" then return nil, "comparison of different types"
        elseif rel == "<" then yes = l < r
        elseif rel == "<=" then yes = l <= r
        elseif rel == ">" then yes = l > r
        else yes = l >= r end
        return yes and cond.TRUE or cond.FALSE
    end

    -- ---- arguments

    local function flat(args, from)
        local out = {}
        for i = from or 1, #args do
            for _, it in ipairs(eval(args[i])) do out[#out + 1] = it end
        end
        return out
    end
    local function kw(node, name)
        return node.kwargs[name] and eval(node.kwargs[name]) or {}
    end
    local function text_arg(node, i)
        local v = node.args[i] and eval(node.args[i])
        if v and #v == 1 and type(v[1].v) == "string" then return v[1].v end
        return nil
    end
    -- Text items only; anything else is noted and dropped
    local function strings(items, node, what)
        local out = {}
        for _, it in ipairs(items) do
            local t = text_of(it.v)
            if t then
                out[#out + 1] = item(t, it.g)
            else
                note(node, what .. " dropped: " .. (it.v.why or "a value only Meson knows"))
            end
        end
        return out
    end
    local function path_of(v)
        if type(v) == "table" and v.kind == "file" then return v.path end
        local t = text_of(v)
        return t and imp.join_path(dir, t)
    end

    -- ---- targets

    local function add_dependencies(t, items, node)
        for _, it in ipairs(items) do
            local v = it.v
            if type(v) == "table" and v.kind == "dep" then
                imp.add(t, "requires", v.name, it.g)
            elseif type(v) == "table" and v.kind == "target" then
                imp.add(t, "links", v.t.name, it.g)
            elseif not (type(v) == "table" and v.kind == "none") then
                note(node, "dependency dropped: " .. (type(v) == "table" and v.why or "not understood"))
            end
        end
    end

    local function fill_target(t, node, guard, public)
        local includes = public and "public-includes" or "includes"
        for _, it in ipairs(under(kw(node, "include_directories"), guard)) do
            local p = type(it.v) == "table" and it.v.kind == "inc" and it.v.path or path_of(it.v)
            if p then
                imp.add(t, includes, p, it.g)
            else
                note(node, "include directory dropped: " .. (it.v.why or "not understood"))
            end
        end
        add_dependencies(t, under(kw(node, "dependencies"), guard), node)
        for _, key in ipairs({ "link_with", "link_whole" }) do
            for _, it in ipairs(under(kw(node, key), guard)) do
                if type(it.v) == "table" and it.v.kind == "target" then
                    imp.add(t, "links", it.v.t.name, it.g)
                else
                    note(node, key .. " entry dropped: " .. (type(it.v) == "table" and it.v.why or "not a target"))
                end
            end
        end
        if #kw(node, "link_whole") > 0 then note(node, "link_whole is treated as link_with") end
        for _, it in ipairs(strings(under(kw(node, "link_args"), guard), node, "link argument")) do
            local lib = it.v:match("^%-l(.+)$")
            imp.add(t, lib and "requires" or "ldflags", lib or it.v, it.g)
        end
    end

    local function add_sources(t, items, node)
        for _, it in ipairs(items) do
            local p = path_of(it.v)
            if p then
                imp.add(t, "sources", p, it.g)
            else
                note(node, "source of " .. t.name .. " dropped: " .. (it.v.why or "not a file"))
            end
        end
    end

    local function build_target(typ)
        return function(node, guard)
            local name = text_arg(node, 1)
            if not name then
                note(node, node.name .. "() with a computed name was not imported")
                return opaque("target with a computed name")
            end
            local t = ctx:add_target(name, typ, guard, file, node.line)
            add_sources(t, under(flat(node.args, 2), guard), node)
            add_sources(t, under(kw(node, "sources"), guard), node)
            fill_target(t, node, guard)

            local implicit = kw(node, "implicit_include_directories")
            if not (implicit[1] and implicit[1].v == false) then
                imp.add(t, "includes", dir == "" and "." or dir, guard)
            end
            local cxx, c = false, false
            for _, s in ipairs(t.fields.sources or {}) do
                if s.v:match("%.cpp$") or s.v:match("%.cc$") or s.v:match("%.cxx$") then cxx = true end
                if s.v:match("%.c$") then c = true end
            end
            local c_args, cpp_args = under(kw(node, "c_args"), guard), under(kw(node, "cpp_args"), guard)
            if cxx and c and (#c_args > 0 or #cpp_args > 0) then
                note(node, "c_args and cpp_args of " .. name .. " apply to all its sources, C and C++")
            end
            for _, list in ipairs({ (c or not cxx) and c_args or {}, cxx and cpp_args or {} }) do
                for _, it in ipairs(strings(list, node, "compiler argument")) do imp.add_compile_arg(t, it.v, it.g) end
            end
            t.has = { c = c, cpp = cxx }

            local install, why = to_cond(kw(node, "install"))
            if not install then
                note(node, "install of " .. name .. " taken as true: " .. why)
                install = cond.TRUE
            end
            if not imp.is_false(install) then
                t.installed = install
                ctx.installs = true
            end
            for _, it in ipairs(strings(kw(node, "override_options"), node, "override option")) do
                local key, value = it.v:match("^(%w+)_std=(.+)$")
                if key == "c" or key == "cpp" then
                    local family = key == "c" and "c" or "c++"
                    t.std[family] = ctx:standard(family, value, false, file, node.line)
                else
                    note(node, "override option " .. it.v .. " ignored")
                end
            end
            local prefix = kw(node, "name_prefix")[1]
            if prefix and type(prefix.v) == "string" and typ ~= "executable" then
                imp.add(t, "output", prefix.v .. name .. (typ == "static" and ".a" or ".so"))
            end
            for _, k in ipairs({ "version", "soversion", "name_suffix", "install_dir" }) do
                if node.kwargs[k] then note(node, k .. " of " .. name .. " ignored") end
            end
            for k in pairs(node.kwargs) do
                if not KNOWN_KWARGS[k] then note(node, "keyword " .. k .. " of " .. name .. " ignored") end
            end
            return one({ kind = "target", t = t })
        end
    end

    -- ---- functions

    local F = {}
    F.executable = build_target("executable")
    F.static_library = build_target("static")
    F.shared_library = build_target("shared")
    F.shared_module = build_target("shared")
    function F.library(node, guard) return build_target(default_library)(node, guard) end
    function F.both_libraries(node, guard)
        note(node, "both_libraries() imported as a shared library only")
        return build_target("shared")(node, guard)
    end

    function F.project(node)
        ctx.name = text_arg(node, 1)
        local version = kw(node, "version")[1]
        if version then
            if type(version.v) == "string" then
                ctx.version = version.v
            else
                note(node, "project version is computed and was not imported")
            end
        end
        for _, it in ipairs(strings(kw(node, "default_options"), node, "default option")) do
            local key, value = it.v:match("^([^=]+)=(.*)$")
            if key == "c_std" or key == "cpp_std" then
                local family = key == "c_std" and "c" or "c++"
                if value ~= "none" then ctx.langs[family] = ctx:standard(family, value, false, file, node.line) end
            elseif key == "default_library" then
                default_library = value == "static" and "static" or "shared"
            elseif key ~= "warning_level" and key ~= "buildtype" and key ~= "b_ndebug" then
                note(node, "default option " .. it.v .. " ignored")
            end
        end
        return {}
    end

    function F.files(node)
        local out = {}
        for _, it in ipairs(flat(node.args)) do
            local p = path_of(it.v)
            out[#out + 1] = item(p and { kind = "file", path = p } or it.v, it.g)
        end
        return out
    end

    function F.include_directories(node)
        local out = {}
        for _, it in ipairs(flat(node.args)) do
            local p = path_of(it.v)
            if p then out[#out + 1] = item({ kind = "inc", path = p }, it.g) end
        end
        return out
    end

    -- Presence of a dependency, given its required: argument. Items for the
    -- dependency carry the condition; found() reads it back.
    local function presence(node, name)
        local req = kw(node, "required")[1]
        if req and type(req.v) == "table" and req.v.kind == "option" and req.v.feature then
            note(node, "dependency " .. name .. " is used only when option " .. req.v.decl.name
                 .. " is enabled; Meson's 'auto' would also use it when found")
            return cond.cmp("option." .. req.v.decl.name, "==", "enabled")
        elseif req then
            local c = truth(req.v)
            if c and not imp.is_true(c) and name ~= "m" and name ~= "dl" and name ~= "rt" then
                note(node, "optional dependency " .. name .. " is taken as present; add an option if it must stay optional")
            end
        end
        return cond.TRUE
    end
    local function dependency(node, name, version)
        if name == "threads" then name = "pthread" end
        local text = name .. (version and " " .. version or "")
        local g = presence(node, name)
        local out = { item({ kind = "dep", name = text }, g), scalar = true }
        if not imp.is_true(g) then out[2] = item({ kind = "none" }, cond.negate(g)) end
        return out
    end

    function F.dependency(node)
        local name = text_arg(node, 1)
        if not name then
            note(node, "dependency() with a computed name was not imported")
            return opaque("dependency with a computed name")
        end
        if name == "" then return one({ kind = "none" }) end
        if not name:match("^[%w_%-%.%+]+$") then
            note(node, "dependency name " .. name .. " is not supported")
            return opaque("dependency " .. name)
        end
        if #node.args > 1 then note(node, "alternative names for dependency " .. name .. " ignored") end
        if node.kwargs.modules then note(node, "modules of dependency " .. name .. " ignored") end
        local constraints = kw(node, "version")
        local version
        if constraints[1] and type(constraints[1].v) == "string" then
            local op, v = constraints[1].v:match("^%s*([<>=!]*)%s*([%d%.]+)")
            if v then version = (op == "" or op == "=") and "== " .. v or op .. " " .. v end
            if #constraints > 1 then note(node, "only the first version constraint of " .. name .. " was imported") end
        end
        return dependency(node, name, version)
    end

    local anonymous = 0
    function F.declare_dependency(node, guard)
        local name = node.assigned_to or ("dependency" .. anonymous)
        anonymous = anonymous + 1
        while ctx.by_name[name] do name = name .. "_dep" end
        local t = ctx:add_target(name, "interface", guard, file, node.line)
        fill_target(t, node, guard, true)
        for _, it in ipairs(strings(under(kw(node, "compile_args"), guard), node, "compiler argument")) do
            local def = it.v:match("^%-D(.+)$")
            if def then
                imp.add(t, "public-defines", def, it.g)
            else
                note(node, "compile argument " .. it.v .. " of a declared dependency dropped")
            end
        end
        if node.kwargs.sources then note(node, "sources of a declared dependency dropped") end
        return one({ kind = "target", t = t })
    end

    function F.get_option(node)
        local name = text_arg(node, 1)
        local decl = name and ctx.option_by_name[name]
        if decl then return one({ kind = "option", decl = decl, feature = decl.feature }) end
        if name and BUILTIN_OPTIONS[name] ~= nil then return one(BUILTIN_OPTIONS[name]) end
        note(node, "option " .. tostring(name) .. " has no Kindler equivalent")
        return opaque("Meson option " .. tostring(name))
    end

    function F.subdir(node, guard)
        local name = text_arg(node, 1)
        if not name then return note(node, "subdir() with a computed name was not followed") end
        local path = imp.join_path(dir, name)
        local text = ctx:read(path .. "/meson.build")
        if not text then return note(node, path .. "/meson.build not found") end
        M.run_file(ctx, path .. "/meson.build", text, function(tree)
            local saved_file, saved_dir = file, dir
            file, dir = path .. "/meson.build", path
            exec(tree, guard)
            file, dir = saved_file, saved_dir
        end)
        return {}
    end

    function F.install_headers(node, guard)
        local sub = kw(node, "subdir")[1]
        if node.kwargs.install_dir then return note(node, "install_headers() with install_dir ignored") end
        for _, it in ipairs(under(flat(node.args), guard)) do
            local p = path_of(it.v)
            if p then
                ctx:install_header(p, sub and text_of(sub.v) or "", it.g, file, node.line)
            else
                note(node, "header dropped: " .. (it.v.why or "not a file"))
            end
        end
        return {}
    end

    local function collect_args(list)
        return function(node, guard)
            local langs = {}
            for _, it in ipairs(kw(node, "language")) do langs[it.v] = true end
            for _, it in ipairs(strings(under(flat(node.args), guard), node, "argument")) do
                list[#list + 1] = { v = it.v, g = it.g, langs = langs }
            end
            return {}
        end
    end
    F.add_project_arguments, F.add_global_arguments = collect_args(project_args), collect_args(project_args)
    F.add_project_link_arguments, F.add_global_link_arguments = collect_args(link_args), collect_args(link_args)

    function F.join_paths(node)
        local out = one("")
        for _, a in ipairs(node.args) do
            for _, it in ipairs(eval(a)) do out = join(out, { it }, "/") end
        end
        return out
    end

    function F.test() ctx:note(nil, nil, "tests are not imported: Kindler has no test runner"); return {} end
    F.benchmark = F.test

    function F.configuration_data() return opaque("configuration data") end
    function F.configure_file(node)
        note(node, "configure_file() is not run; see Kindler's config-header section")
        return opaque("the output of configure_file()")
    end
    function F.disabler() return opaque("disabler()") end
    F.is_disabler = function() return one(false) end

    -- ---- methods

    local STRING_METHODS = {
        to_upper = function(s) return s:upper() end,
        to_lower = function(s) return s:lower() end,
        strip = function(s) return s:match("^%s*(.-)%s*$") end,
        underscorify = function(s) return (s:gsub("[^%w]", "_")) end,
    }

    local function version_test(v, spec)
        local op, want = spec:match("^%s*([<>=!]*)%s*([%w%.]+)")
        if not want then return nil, "version_compare" end
        op = (op == "" or op == "=") and "==" or op
        if type(v) == "string" then return imp.version_compare(v, op, want) and cond.TRUE or cond.FALSE end
        if v.kind == "fact" then return cond.cmp(v.name, op, want) end
        return nil, v.why or "version_compare"
    end

    local function method(node, guard)
        local target = node.object
        if target.op == "id" and target.name == "meson" and not vars.meson then
            local name = node.name
            if name == "get_compiler" then return one({ kind = "compiler" }) end
            if name == "project_version" then return one(ctx.version or "undefined") end
            if name == "project_name" then return one(ctx.name or "") end
            if name == "version" then return one("1.7.0") end
            if name == "is_subproject" or name == "is_cross_build" then return one(false) end
            if name == "source_root" or name == "project_source_root" or name == "global_source_root" then
                return one({ kind = "file", path = "." })
            end
            if name == "current_source_dir" then return one({ kind = "file", path = dir == "" and "." or dir }) end
            note(node, "meson." .. name .. "() is not supported")
            return opaque("meson." .. name .. "()")
        end
        if target.op == "id" and (target.name == "host_machine" or target.name == "target_machine"
                                  or target.name == "build_machine") then
            if node.name == "system" then return one({ kind = "fact", name = "os" }) end
            if node.name == "cpu_family" or node.name == "cpu" then return one({ kind = "fact", name = "arch" }) end
            note(node, target.name .. "." .. node.name .. "() is not supported")
            return opaque(target.name .. "." .. node.name .. "()")
        end

        local object = eval(target)
        local first = object[1] and object[1].v
        if type(first) == "table" and first.kind == "compiler" then
            if node.name == "get_id" then return one({ kind = "fact", name = "compiler" }) end
            if node.name == "version" then return one({ kind = "fact", name = "compiler.version" }) end
            if node.name == "find_library" then
                local name = text_arg(node, 1)
                if name then return dependency(node, name) end
            elseif node.name:match("^get_supported") then
                note(node, node.name .. "() is taken to support every argument")
                return flat(node.args)
            elseif node.name == "first_supported_argument" then
                note(node, "first_supported_argument() is taken to support the first")
                return { flat(node.args)[1] }
            end
            note(node, "compiler check " .. node.name .. "() is not run; see Kindler's config-header section")
            return opaque("compiler check " .. node.name .. "()")
        end

        if node.name == "found" then
            return from_cond(imp.any(object, function(v)
                return type(v) == "table" and v.kind == "none" and cond.FALSE or cond.TRUE
            end))
        end
        if type(first) == "table" and first.kind == "option" and first.feature then
            local opt = "option." .. first.decl.name
            if node.name == "enabled" then return from_cond(cond.cmp(opt, "==", "enabled")) end
            if node.name == "disabled" then return from_cond(cond.cmp(opt, "==", "disabled")) end
            if node.name == "auto" then return from_cond(cond.cmp(opt, "==", "auto")) end
            if node.name == "allowed" then return from_cond(cond.cmp(opt, "!=", "disabled")) end
        end
        if node.name == "version_compare" then
            local spec = text_arg(node, 1)
            local c = spec and imp.any(object, function(v)
                if type(v) == "table" and not v.kind then return nil end
                return version_test(v, spec)
            end)
            if c then return from_cond(c) end
        elseif node.name == "format" then
            local values = {}
            for i, a in ipairs(node.args) do values[i - 1] = eval(a) end
            local out = one("")
            local fmt = type(first) == "string" and first or ""
            local pos = 1
            while true do
                local s, e, n = fmt:find("@(%d+)@", pos)
                out = join(out, one(fmt:sub(pos, (s or 0) - 1)), "")
                if not s then break end
                out = join(out, values[tonumber(n)] or one(""), "")
                pos = e + 1
            end
            return out
        elseif node.name == "join" and type(first) == "string" then
            local out
            for _, it in ipairs(flat(node.args)) do
                out = out and join(join(out, object, ""), { it }, "") or { it, scalar = true }
            end
            return out or one("")
        elseif node.name == "to_string" then
            return object
        elseif node.name == "contains" then
            local needle = eval(node.args[1])
            local c = imp.any(object, function(l)
                return imp.any(needle, function(r) return compare(l, "==", r) end)
            end)
            if c and not object.scalar then return from_cond(c) end
        elseif STRING_METHODS[node.name] and #node.args == 0 then
            local out = { scalar = true }
            for _, it in ipairs(object) do
                if type(it.v) ~= "string" then out = nil break end
                out[#out + 1] = item(STRING_METHODS[node.name](it.v), it.g)
            end
            if out then return out end
        end
        if type(first) == "table" and first.kind == "opaque" then return opaque(first.why) end
        note(node, "method " .. node.name .. "() is not supported")
        return opaque("method " .. node.name .. "()")
    end

    -- ---- expressions

    local current_guard = cond.TRUE

    eval = function(node)
        local op = node.op
        if op == "string" or op == "number" or op == "bool" then return one(node.value) end
        if op == "fstring" then
            local out, pos = one(""), 1
            while true do
                local s, e, name = node.value:find("@([%a_][%w_]*)@", pos)
                out = join(out, one(node.value:sub(pos, (s or 0) - 1)), "")
                if not s then return out end
                out = join(out, vars[name] or one(""), "")
                pos = e + 1
            end
        elseif op == "id" then
            if vars[node.name] then return vars[node.name] end
            note(node, node.name .. " is never set here")
            return opaque(node.name .. " is never set")
        elseif op == "array" then
            return flat(node.items)
        elseif op == "dict" then
            note(node, "dictionaries are not supported")
            return opaque("a dictionary")
        elseif op == "not" then
            local c, why = to_cond(eval(node[1]))
            return c and from_cond(cond.negate(c)) or opaque(why)
        elseif op == "neg" then
            local v = eval(node[1])
            if #v == 1 and type(v[1].v) == "number" then return one(-v[1].v) end
            return opaque("arithmetic")
        elseif op == "ternary" then
            local c, why = to_cond(eval(node[1]))
            if not c then return opaque(why) end
            local out = { scalar = true }
            for _, side in ipairs({ { node[2], c }, { node[3], cond.negate(c) } }) do
                if not imp.is_false(side[2]) then
                    local v = under(eval(side[1]), side[2])
                    out = imp.concat(out, v)
                    out.scalar = v.scalar
                end
            end
            return out
        elseif op == "binary" then
            local rel = node.rel
            if rel == "and" or rel == "or" then
                local a, why = to_cond(eval(node[1]))
                if not a then return opaque(why) end
                -- short-circuit, as Meson does
                if a.op == "const" and a.value == (rel == "or") then return from_cond(a) end
                local b, why_b = to_cond(eval(node[2]))
                if not b then return opaque(why_b) end
                return from_cond(rel == "and" and cond.both(a, b) or cond.either(a, b))
            end
            local a, b = eval(node[1]), eval(node[2])
            if rel == "+" then
                if a.scalar and b.scalar and a[1] and b[1] then
                    if type(a[1].v) == "number" and type(b[1].v) == "number" then return one(a[1].v + b[1].v) end
                    if text_of(a[1].v) or text_of(b[1].v) then return join(a, b, "") end
                end
                return imp.concat(a, b)
            elseif rel == "/" and a[1] and type(a[1].v) ~= "number" then
                return join(a, b, "/")
            elseif rel == "-" or rel == "*" or rel == "/" or rel == "%" then
                return opaque("arithmetic")
            end
            local c, why = imp.any(a, function(l)
                return imp.any(b, function(r) return compare(l, rel == "in" and "==" or rel, r) end)
            end)
            return c and from_cond(c) or opaque(why)
        elseif op == "index" then
            local list, i = eval(node.object), eval(node.index)
            local n = i[1] and i[1].v
            local plain = type(n) == "number" and not list.scalar
            for _, it in ipairs(list) do plain = plain and imp.is_true(it.g) end
            local it = plain and list[n < 0 and #list + n + 1 or n + 1]
            return it and { it, scalar = true } or opaque("indexing")
        elseif op == "method" then
            return method(node, current_guard)
        elseif op == "call" then
            if IGNORED[node.name] then return {} end
            local fn = F[node.name]
            if fn then return fn(node, current_guard) or {} end
            note(node, node.name .. "() is not supported")
            return opaque("the result of " .. node.name .. "()")
        end
        return opaque("expression")
    end

    -- ---- statements

    local function leaves_loop(body)
        for _, node in ipairs(body) do
            if node.op == "break" or node.op == "continue" then return true end
            for _, b in ipairs(node.branches or {}) do
                if leaves_loop(b.body) then return true end
            end
        end
        return false
    end

    exec = function(body, guard)
        for _, node in ipairs(body) do
            current_guard = guard
            if node.op == "assign" then
                node.value.assigned_to = node.name
                local value = eval(node.value)
                if node.append then
                    local old = vars[node.name] or {}
                    if old.scalar and value.scalar and old[1] and type(old[1].v) == "string" then
                        vars[node.name] = imp.assign(old, join(old, value, ""), guard)
                    else
                        vars[node.name] = imp.concat(old, under(value, guard))
                    end
                else
                    vars[node.name] = imp.assign(vars[node.name], value, guard)
                end
            elseif node.op == "if" then
                local remaining = guard
                for _, branch in ipairs(node.branches) do
                    local c, why = cond.TRUE, nil
                    if branch.test and not imp.is_false(remaining) then c, why = to_cond(eval(branch.test)) end
                    if not c then
                        note(branch, "condition cannot be expressed (" .. why .. "); lines "
                             .. branch.line .. "-" .. node.last_line .. " were skipped")
                        break
                    end
                    local g = cond.both(remaining, c)
                    if not imp.is_false(g) then exec(branch.body, g) end
                    remaining = cond.both(remaining, cond.negate(c))
                    current_guard = guard
                end
            elseif node.op == "foreach" then
                if node.names[2] or leaves_loop(node.body) then
                    note(node, "this form of foreach is not supported; lines " .. node.line .. "-" .. node.last_line .. " were skipped")
                else
                    for _, it in ipairs(eval(node.over)) do
                        vars[node.names[1]] = one(it.v)
                        exec(node.body, cond.both(guard, it.g))
                    end
                end
            else
                eval(node)
            end
        end
    end

    -- ---- options file

    local function read_options(path, text)
        M.run_file(ctx, path, text, function(tree)
            local saved = file
            file = path
            for _, node in ipairs(tree) do
                local name = node.op == "call" and node.name == "option" and text_arg(node, 1)
                if name and name:match("^[%w_%-]+$") then
                    local typ = kw(node, "type")[1]
                    typ = typ and typ.v
                    local value = kw(node, "value")
                    local desc = kw(node, "description")[1]
                    local decl = { name = name, type = "string", description = desc and text_of(desc.v) }
                    local default = value[1] and value[1].v
                    if typ == "boolean" then
                        decl.type = "bool"
                        if type(default) == "string" then default = default == "true" end
                        decl.default = default ~= false
                    elseif typ == "feature" then
                        decl.type, decl.feature = "choice", true
                        decl.choices, decl.default = { "enabled", "disabled", "auto" }, default or "auto"
                    elseif typ == "combo" then
                        decl.type, decl.choices = "choice", {}
                        for _, it in ipairs(kw(node, "choices")) do decl.choices[#decl.choices + 1] = text_of(it.v) end
                        decl.default = default or decl.choices[1]
                    else
                        if typ == "array" then
                            note(node, "array option " .. name .. " imported as text")
                            local words = {}
                            for _, it in ipairs(value) do words[#words + 1] = text_of(it.v) end
                            default = table.concat(words, ",")
                        end
                        decl.default = default ~= nil and text_of(default) or ""
                    end
                    ctx:add_option(decl)
                else
                    note(node, "option not understood")
                end
            end
            file = saved
        end)
    end

    for _, path in ipairs({ "meson.options", "meson_options.txt" }) do
        local text = ctx:read(path)
        if text then
            read_options(path, text)
            break
        end
    end
    M.run_file(ctx, "meson.build", ctx:read("meson.build"), function(tree) exec(tree, cond.TRUE) end)

    for _, t in ipairs(ctx.targets) do
        if t.type ~= "interface" then
            for _, a in ipairs(project_args) do
                if not next(a.langs) or (t.has.c and a.langs.c) or (t.has.cpp and a.langs.cpp) then
                    imp.add_compile_arg(t, a.v, a.g)
                end
            end
            for _, a in ipairs(link_args) do imp.add(t, "ldflags", a.v, a.g) end
        end
    end
    if not ctx.langs.c and not ctx.langs["c++"] then
        ctx:note(nil, nil, "no language standard is set; using the compilers' usual default, gnu17 / gnu++17")
    end
end

-- Parse text and pass the tree to fn, reporting syntax errors with location
function M.run_file(ctx, path, text, fn)
    local ok, tree = pcall(parse, text)
    if not ok then
        if type(tree) ~= "table" then error(tree, 0) end
        require("lib.diagnostics").error("E124", path .. ":" .. tree.line .. ": " .. tree.msg)
    end
    fn(tree)
end

return M
