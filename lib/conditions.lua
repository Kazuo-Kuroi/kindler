-- lib/conditions.lua
-- Project options and the when/switch conditionals.
--
-- A condition is a boolean test over a fixed set of facts. There are no
-- variables, loops or functions, so evaluation always terminates and has no
-- side effects.
--
--   expr   := and-expr { ("or" | "||") and-expr }
--   and    := unary { ("and" | "&&") unary }
--   unary  := ("not" | "!") unary | "(" expr ")" | test
--   test   := "true" | "false" | fact
--           | fact ("==" | "!=" | "<" | "<=" | ">" | ">=") value
--           | fact ["not"] "in" "[" value { [","] value } "]"
--
-- Conditions are trees of {op=...}; the importers build and render the same
-- trees, so what they write is what this file reads.

local ucl = require("lib.ucl")
local diag = require("lib.diagnostics")
local M = {}

-- ---------------------------------------------------------------------------
-- Tree construction and rendering

M.TRUE = { op = "const", value = true }
M.FALSE = { op = "const", value = false }

function M.fact(name) return { op = "fact", name = name } end

function M.cmp(name, rel, value)
    return { op = "cmp", name = name, rel = rel, value = tostring(value) }
end

local function render_value(v)
    if v:match("^[%w_%.%+%-]+$") then return v end
    return "'" .. v .. "'"
end

local PRECEDENCE = { ["or"] = 1, ["and"] = 2, ["not"] = 3 }

function M.render(c)
    local function sub(x, level)
        local text = M.render(x)
        if (PRECEDENCE[x.op] or 4) < level then return "(" .. text .. ")" end
        return text
    end
    if c.op == "const" then return tostring(c.value) end
    if c.op == "fact" then return c.name end
    if c.op == "cmp" then
        return c.name .. " " .. c.rel .. " " .. render_value(c.value)
    end
    if c.op == "in" then
        local vals = {}
        for _, v in ipairs(c.values) do vals[#vals + 1] = render_value(v) end
        return c.name .. " in [" .. table.concat(vals, ", ") .. "]"
    end
    if c.op == "not" then
        if c[1].op == "in" then return (M.render(c[1]):gsub(" in %[", " not in [", 1)) end
        return "not " .. sub(c[1], 4)
    end
    local parts = {}
    for _, x in ipairs(c) do parts[#parts + 1] = sub(x, PRECEDENCE[c.op] + 1) end
    return table.concat(parts, " " .. c.op .. " ")
end

local INVERSE = { ["=="] = "!=", ["!="] = "==", ["<"] = ">=", [">="] = "<", [">"] = "<=", ["<="] = ">" }

function M.negate(c)
    if c.op == "const" then return c.value and M.FALSE or M.TRUE end
    if c.op == "not" then return c[1] end
    if c.op == "cmp" then return M.cmp(c.name, INVERSE[c.rel], c.value) end
    if c.op == "and" or c.op == "or" then
        local out = M.negate(c[1])
        for i = 2, #c do
            out = (c.op == "and" and M.either or M.both)(out, M.negate(c[i]))
        end
        return out
    end
    return { op = "not", c }
end

-- A fact has one value, so ==, != and in are all "is (not) one of a set".
-- Working on those sets is what keeps the conditions an importer derives from
-- an if/elseif/else chain readable.

local normalize   -- defined with the facts below

local function as_set(c)
    if c.op == "cmp" and (c.rel == "==" or c.rel == "!=") then
        return { name = c.name, values = { normalize(c.name, c.value) }, positive = c.rel == "==" }
    elseif c.op == "in" or (c.op == "not" and c[1].op == "in") then
        local node = c.op == "in" and c or c[1]
        local values = {}
        for i, v in ipairs(node.values) do values[i] = normalize(node.name, v) end
        return { name = node.name, values = values, positive = c.op == "in" }
    end
    return nil
end

local function from_set(set)
    if #set.values == 0 then return set.positive and M.FALSE or M.TRUE end
    if #set.values == 1 then return M.cmp(set.name, set.positive and "==" or "!=", set.values[1]) end
    local node = { op = "in", name = set.name, values = set.values }
    return set.positive and node or { op = "not", node }
end

local function contains(values, v)
    for _, x in ipairs(values) do if x == v then return true end end
    return false
end
local function filter(a, b, keep_common)       -- a intersected with b, or a without b
    local out = {}
    for _, v in ipairs(a) do
        if contains(b, v) == keep_common and not contains(out, v) then out[#out + 1] = v end
    end
    return out
end
local function union(a, b)
    local out = {}
    for _, v in ipairs(a) do if not contains(out, v) then out[#out + 1] = v end end
    for _, v in ipairs(b) do if not contains(out, v) then out[#out + 1] = v end end
    return out
end

-- Both sets hold ("and"), or either does ("or")
local combine
combine = function(op, a, b)
    if op == "or" then          -- not (not a and not b)
        local c = combine("and", { name = a.name, values = a.values, positive = not a.positive },
                                 { name = b.name, values = b.values, positive = not b.positive })
        c.positive = not c.positive
        return c
    end
    if a.positive and b.positive then
        return { name = a.name, values = filter(a.values, b.values, true), positive = true }
    elseif a.positive then
        return { name = a.name, values = filter(a.values, b.values, false), positive = true }
    elseif b.positive then
        return { name = a.name, values = filter(b.values, a.values, false), positive = true }
    end
    return { name = a.name, values = union(a.values, b.values), positive = false }
end

-- Simplify c given that `known` holds
local function assume(c, known)
    if c.op == "and" or c.op == "or" then
        local out = assume(c[1], known)
        for i = 2, #c do
            out = (c.op == "and" and M.both or M.either)(out, assume(c[i], known))
        end
        return out
    end
    local set = as_set(c)
    if not set or set.name ~= known.name then return c end
    local merged = combine("and", set, known)
    if merged.positive and #merged.values == 0 then return M.FALSE end
    if known.positive then
        if #merged.values == #filter(known.values, known.values, true) then return M.TRUE end
        return c
    end
    if set.positive then return from_set(merged) end
    return from_set({ name = set.name, values = filter(set.values, known.values, false), positive = false })
end

-- Join two conditions, simplifying what can be decided.
local function join(op, a, b)
    local absorbing = (op == "or")       -- true absorbs "or", false absorbs "and"
    local terms = {}
    local function push(c)
        if c.op == op then
            for _, x in ipairs(c) do push(x) end
        else
            terms[#terms + 1] = c
        end
    end
    push(a)
    push(b)

    -- one set per fact
    local out, set_at, seen = {}, {}, {}
    for _, t in ipairs(terms) do
        local set = as_set(t)
        if set and set_at[set.name] then
            local at = set_at[set.name]
            out[at] = from_set(combine(op, as_set(out[at]), set))
            if out[at].op == "const" then return out[at] end   -- can only be absorbing
        elseif t.op == "const" then
            if t.value == absorbing then return t end
        else
            local key = M.render(t)
            if seen[M.render(M.negate(t))] then return absorbing and M.TRUE or M.FALSE end
            if not seen[key] then
                seen[key] = true
                out[#out + 1] = set and from_set(set) or t
                if set then set_at[set.name] = #out end
            end
        end
    end
    -- what the sets say about the remaining terms of an "and"
    if op == "and" then
        for _, at in pairs(set_at) do
            for i, t in ipairs(out) do
                if t.op == "or" then
                    local s = assume(t, as_set(out[at]))
                    if M.render(s) ~= M.render(t) then
                        out[i] = s
                        local result = M.TRUE
                        for _, x in ipairs(out) do result = M.both(result, x) end
                        return result
                    end
                end
            end
        end
    end
    if #out == 0 then return absorbing and M.FALSE or M.TRUE end
    if #out == 1 then return out[1] end
    out.op = op
    return out
end

function M.both(a, b) return join("and", a, b) end
function M.either(a, b) return join("or", a, b) end

-- True if a and b can never hold together, by trying every combination of
-- the facts they mention. Says false when there are too many to try, and
-- treats version tests as independent, so true is always certain.
function M.exclusive(a, b)
    local names, domain = {}, {}
    local function collect(c)
        if c.op == "and" or c.op == "or" or c.op == "not" then
            for _, x in ipairs(c) do collect(x) end
            return
        end
        if c.op == "const" then return end
        local set = as_set(c)
        local key = set and "=" .. c.name or M.render(c)
        if not domain[key] then
            names[#names + 1] = key
            domain[key] = set and { "\0other" } or { true, false }
        end
        if set then domain[key] = union(domain[key], set.values) end
    end
    collect(a)
    collect(b)
    local total = 1
    for _, n in ipairs(names) do total = total * #domain[n] end
    if total > 4096 then return false end

    local world = {}
    local function holds(c)
        if c.op == "const" then return c.value end
        if c.op == "not" then return not holds(c[1]) end
        if c.op == "and" then
            for _, x in ipairs(c) do if not holds(x) then return false end end
            return true
        elseif c.op == "or" then
            for _, x in ipairs(c) do if holds(x) then return true end end
            return false
        end
        local set = as_set(c)
        if not set then return world[M.render(c)] end
        return contains(set.values, world["=" .. c.name]) == set.positive
    end
    for n = 0, total - 1 do
        for _, name in ipairs(names) do
            local d = domain[name]
            world[name] = d[n % #d + 1]
            n = math.floor(n / #d)
        end
        if holds(a) and holds(b) then return false end
    end
    return true
end

-- ---------------------------------------------------------------------------
-- Parsing

local function tokenize(text)
    local toks, i = {}, 1
    while true do
        i = text:find("%S", i)
        if not i then break end
        local two, ch = text:sub(i, i + 1), text:sub(i, i)
        if two == "==" or two == "!=" or two == "<=" or two == ">=" or two == "&&" or two == "||" then
            toks[#toks + 1] = { kind = two }
            i = i + 2
        elseif ch:match("[%(%)%[%],<>!]") then
            toks[#toks + 1] = { kind = ch }
            i = i + 1
        elseif ch == "'" or ch == '"' then
            local close = text:find(ch, i + 1, true)
            if not close then return nil, "unterminated quote" end
            toks[#toks + 1] = { kind = "string", text = text:sub(i + 1, close - 1) }
            i = close + 1
        else
            local word = text:match("^[%w_][%w_%.%+%-]*", i)
            if not word then return nil, "unexpected '" .. ch .. "'" end
            toks[#toks + 1] = { kind = "word", text = word }
            i = i + #word
        end
    end
    return toks
end

local RESERVED = { ["and"] = true, ["or"] = true, ["not"] = true, ["in"] = true }

function M.parse(text)
    local toks, err = tokenize(text)
    if not toks then return nil, err end
    local pos = 1

    local function fail(msg) error({ condition = msg }, 0) end
    local function peek_word(word)
        local t = toks[pos]
        return t and t.kind == "word" and t.text == word
    end
    local function accept(kind, word)
        local t = toks[pos]
        if t and (t.kind == kind or (word and peek_word(word))) then
            pos = pos + 1
            return true
        end
        return false
    end
    local function value()
        local t = toks[pos]
        if not t or (t.kind ~= "word" and t.kind ~= "string") then fail("expected a value") end
        pos = pos + 1
        return t.text
    end

    local expr
    local function test()
        local t = toks[pos]
        if not t then fail("unexpected end of condition") end
        if t.kind ~= "word" or RESERVED[t.text] then
            fail("unexpected '" .. (t.text or t.kind) .. "'")
        end
        pos = pos + 1
        if t.text == "true" then return M.TRUE end
        if t.text == "false" then return M.FALSE end
        local op = toks[pos] and toks[pos].kind
        if INVERSE[op] then
            pos = pos + 1
            return M.cmp(t.text, op, value())
        end
        local negated = false
        if peek_word("not") then
            pos = pos + 1
            negated = true
            if not peek_word("in") then fail("expected 'in' after 'not'") end
        end
        if peek_word("in") then
            pos = pos + 1
            if not accept("[") then fail("expected '[' after 'in'") end
            local values = {}
            while not accept("]") do
                values[#values + 1] = value()
                accept(",")
            end
            local node = { op = "in", name = t.text, values = values }
            return negated and { op = "not", node } or node
        end
        return M.fact(t.text)
    end
    local function unary()
        if accept("!", "not") then return { op = "not", unary() } end
        if accept("(") then
            local e = expr()
            if not accept(")") then fail("expected ')'") end
            return e
        end
        return test()
    end
    local function chain(op, symbol, operand)
        local first = operand()
        local node = { op = op, first }
        while accept(symbol, op) do node[#node + 1] = operand() end
        return #node == 1 and first or node
    end
    expr = function()
        return chain("or", "||", function() return chain("and", "&&", unary) end)
    end

    local ok, res = pcall(function()
        local e = expr()
        if toks[pos] then fail("unexpected '" .. (toks[pos].text or toks[pos].kind) .. "'") end
        return e
    end)
    if ok then return res end
    if type(res) == "table" and res.condition then return nil, res.condition end
    error(res, 0)
end

-- ---------------------------------------------------------------------------
-- Facts

local OS_ALIASES = { irix65 = "irix", irix64 = "irix", darwin = "macos", sunos = "solaris" }
local ARCH_ALIASES = {
    amd64 = "x86_64", ["x86-64"] = "x86_64",
    i386 = "x86", i486 = "x86", i586 = "x86", i686 = "x86", i86pc = "x86",
    arm64 = "aarch64",
    armv6l = "arm", armv7l = "arm", armv7 = "arm", evbarm = "arm",
}
local KNOWN_OS = {}
for name in ("linux freebsd netbsd openbsd dragonfly irix solaris macos windows cygwin "
             .. "aix hpux tru64 haiku hurd android"):gmatch("%S+") do
    KNOWN_OS[name] = true
end

normalize = function(fact, value)
    if fact == "os" then
        value = value:lower()
        return OS_ALIASES[value] or value
    elseif fact == "arch" then
        value = value:lower()
        if value:match("^ip%d+$") then return "mips" end  -- IRIX uname -m
        return ARCH_ALIASES[value] or value
    end
    return value
end
M.normalize = normalize

local function check_option_value(name, decl, value, source)
    local where = "option " .. name .. " (" .. source .. "): "
    if decl.type == "bool" then
        if type(value) == "boolean" then return value end
        local v = tostring(value):lower()
        if v == "true" or v == "on" or v == "yes" or v == "1" or v == "enabled" then return true end
        if v == "false" or v == "off" or v == "no" or v == "0" or v == "disabled" then return false end
        diag.error("E121", where .. "expected true or false, got '" .. tostring(value) .. "'")
    end
    value = tostring(value)
    if decl.type == "choice" then
        for _, c in ipairs(decl.choices) do
            if tostring(c) == value then return value end
        end
        local names = {}
        for _, c in ipairs(decl.choices) do names[#names + 1] = tostring(c) end
        diag.error("E121", where .. "'" .. value .. "' is not one of: " .. table.concat(names, ", "))
    end
    return value
end

-- Validate the options section and settle each option's value.
-- Returns {name -> value}, {name -> declaration}, names in document order.
function M.resolve_options(proj, overrides)
    overrides = overrides or {}
    local values, decls, order = {}, {}, {}
    if proj.options ~= nil then
        local meta = ucl.object_meta(proj.options)
        if not meta then diag.error("E120", "options must be a block") end
        if #meta.conds > 0 then
            diag.error("E120", "when/switch cannot be used inside options (line " .. meta.conds[1].line .. ")")
        end
        for _, name in ipairs(meta.keys) do
            local raw = proj.options[name]
            local decl = raw
            if type(raw) == "boolean" then         -- shorthand: tls = true;
                decl = { type = "bool", default = raw }
            elseif type(raw) == "string" or type(raw) == "number" then
                decl = { type = "string", default = tostring(raw) }
            elseif not ucl.object_meta(raw) then
                diag.error("E120", "option " .. name .. ": expected a block or a default value")
            end
            if not name:match("^[%w_][%w_%-]*$") then
                diag.error("E120", "option name '" .. name .. "': use letters, digits, '_' and '-'")
            end
            local typ = decl.type or (decl.choices and "choice") or "bool"
            if typ ~= "bool" and typ ~= "choice" and typ ~= "string" then
                diag.error("E120", "option " .. name .. ": type must be bool, choice or string")
            end
            if typ == "choice" and (type(decl.choices) ~= "table" or #decl.choices == 0) then
                diag.error("E120", "option " .. name .. ": a choice needs a non-empty choices list")
            end
            local default = decl.default
            if default == nil then
                if typ == "bool" then default = false
                elseif typ == "choice" then default = decl.choices[1]
                else default = "" end
            end
            decl = { type = typ, choices = decl.choices, default = default, description = decl.description }
            decls[name] = decl
            order[#order + 1] = name
            values[name] = check_option_value(name, decl, default, "default")
        end
    end
    local names = {}
    for name in pairs(overrides) do names[#names + 1] = name end
    table.sort(names)
    for _, name in ipairs(names) do
        if not decls[name] then
            diag.error("E122", "option: " .. name)
        end
        values[name] = check_option_value(name, decls[name], overrides[name], "command line")
    end
    return values, decls, order
end

-- Everything a condition may ask about.
function M.build_facts(cache_data, compiler_name, option_values)
    local compiler = cache_data.compilers[compiler_name] or {}
    local os_name = normalize("os", cache_data.os.name)
    local facts = {
        os = os_name,
        ["os.version"] = tostring(cache_data.os.version or "unknown"),
        family = os_name == "windows" and "windows" or "unix",
        arch = normalize("arch", cache_data.os.arch or "unknown"),
        compiler = compiler_name,
        ["compiler.version"] = tostring(compiler.version or "unknown"),
    }
    for name, value in pairs(option_values or {}) do
        facts["option." .. name] = value
    end
    return facts
end

-- ---------------------------------------------------------------------------
-- Evaluation

local function compare_versions(a, b)
    local function parts(v)
        local out = {}
        for n in v:gmatch("%d+") do out[#out + 1] = tonumber(n) end
        return out
    end
    local pa, pb = parts(a), parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

-- Report references that can never be right. This runs on every condition,
-- taken or not, so a mistake does not wait for someone to build on IRIX.
local function check(c, ctx, where)
    if c.op == "const" then return end
    if c.op == "and" or c.op == "or" or c.op == "not" then
        for _, x in ipairs(c) do check(x, ctx, where) end
        return
    end
    local value = ctx.facts[c.name]
    if value == nil then
        if c.name:match("^option%.") then
            diag.error("E122", c.name .. " in " .. where)
        end
        diag.error("E123", "'" .. c.name .. "' in " .. where)
    end
    if c.op == "fact" then
        if type(value) ~= "boolean" then
            diag.error("E123", "'" .. c.name .. "' is not true/false, compare it with a value, in " .. where)
        end
        return
    end
    for _, v in ipairs(c.values or { c.value }) do
        if c.name == "os" and not KNOWN_OS[normalize("os", v)] then
            diag.warn("W113", "'" .. v .. "' in " .. where)
        end
        local opt = c.name:match("^option%.(.+)$")
        if opt then check_option_value(opt, ctx.decls[opt], v, where) end
    end
end

local function eval(c, facts)
    if c.op == "const" then return c.value end
    if c.op == "not" then return not eval(c[1], facts) end
    if c.op == "and" then
        for _, x in ipairs(c) do if not eval(x, facts) then return false end end
        return true
    end
    if c.op == "or" then
        for _, x in ipairs(c) do if eval(x, facts) then return true end end
        return false
    end
    local value = facts[c.name]
    if c.op == "fact" then return value end
    local text = tostring(value)
    if c.op == "in" then
        for _, v in ipairs(c.values) do
            if normalize(c.name, v) == text then return true end
        end
        return false
    end
    if c.rel == "==" then return text == normalize(c.name, c.value) end
    if c.rel == "!=" then return text ~= normalize(c.name, c.value) end
    if not text:match("%d") then return false end  -- no version to order by
    local d = compare_versions(text, c.value)
    if c.rel == "<" then return d < 0 end
    if c.rel == "<=" then return d <= 0 end
    if c.rel == ">" then return d > 0 end
    return d >= 0
end

function M.evaluate(text, facts, decls)
    local c, err = M.parse(text)
    if not c then return nil, err end
    check(c, { facts = facts, decls = decls or {} }, '"' .. text .. '"')
    return eval(c, facts)
end

-- Bodies a conditional block contributes, and those it does not.
local function select_bodies(block, ctx)
    local where = string.format('%s "%s" (line %d)', block.kind, block.selector, block.line)
    if block.kind == "when" then
        local c, err = M.parse(block.selector)
        if not c then diag.error("E123", err .. " in " .. where) end
        check(c, ctx, where)
        if eval(c, ctx.facts) then return block.body, {} end
        return nil, { block.body }
    end

    local fact = block.selector
    local meta = ucl.object_meta(block.body)
    if #meta.conds > 0 then
        diag.error("E123", "only cases can appear directly inside " .. where)
    end
    check({ op = "in", name = fact, values = {} }, ctx, where)
    local chosen, others = nil, {}
    for _, label in ipairs(meta.keys) do
        local body = block.body[label]
        if not ucl.object_meta(body) then
            diag.error("E123", "case '" .. label .. "' must be a block in " .. where)
        end
        local matched = false
        if label ~= "default" then
            local values = {}
            for v in label:gmatch("[^|]+") do
                values[#values + 1] = v:match("^%s*(.-)%s*$")
            end
            local test = { op = "in", name = fact, values = values }
            check(test, ctx, where)
            if ctx.decls[fact:match("^option%.(.+)$") or ""] and type(ctx.facts[fact]) == "boolean" then
                for i, v in ipairs(values) do
                    values[i] = tostring(check_option_value(fact, { type = "bool" }, v, where))
                end
            end
            matched = eval(test, ctx.facts)
        end
        if matched and not chosen then
            chosen = body
        else
            others[#others + 1] = body
        end
    end
    local default = block.body.default
    if not chosen and default then
        chosen = default
        for i, b in ipairs(others) do
            if b == default then table.remove(others, i) break end
        end
    end
    return chosen, others
end

local function resolve(obj, ctx)
    local meta = ucl.object_meta(obj)
    for _, key in ipairs(meta.keys) do
        if ucl.object_meta(obj[key]) then resolve(obj[key], ctx) end
    end
    local conds = meta.conds
    meta.conds = {}
    for _, block in ipairs(conds) do
        local chosen, others = select_bodies(block, ctx)
        for _, body in ipairs(others) do resolve(body, ctx) end
        if chosen then
            resolve(chosen, ctx)
            if chosen.options ~= nil and obj == ctx.root then
                diag.error("E120", "options cannot be declared conditionally (line " .. block.line .. ")")
            end
            ucl.merge(obj, chosen)
        end
    end
end

-- Replace ${option.x}, ${project.x} and ${os}-style references in strings.
-- Any other ${...} is left alone.
local function interpolate(value, facts)
    if type(value) == "string" then
        return (value:gsub("%${([%w_%.%-]+)}", function(name)
            local v = facts[name]
            if v == nil and (name:match("^option%.") or name:match("^project%.")) then
                diag.error("E123", "${" .. name .. "} refers to nothing")
            end
            if v ~= nil then return tostring(v) end
        end))
    end
    if type(value) == "table" and value ~= ucl._NULL then
        for k, v in pairs(value) do value[k] = interpolate(v, facts) end
    end
    return value
end

-- Resolve every conditional in a parsed project, in place.
function M.apply(proj, facts, decls)
    if not ucl.object_meta(proj) then return proj end
    resolve(proj, { facts = facts, decls = decls or {}, root = proj })
    local all = {}
    for k, v in pairs(facts) do all[k] = v end
    if type(proj.project) == "table" then
        for _, field in ipairs({ "name", "version", "description" }) do
            if proj.project[field] ~= nil then
                all["project." .. field] = tostring(proj.project[field])
            end
        end
    end
    return interpolate(proj, all)
end

return M
