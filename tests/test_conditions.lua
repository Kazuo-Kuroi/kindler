#!/usr/bin/env lua
-- Unit tests for the UCL additions and lib/conditions.lua.
-- Run from the Kindler directory: lua tests/test_conditions.lua

local ucl = require("lib.ucl")
local cond = require("lib.conditions")

local failures, count = 0, 0
local function check(name, got, want)
    count = count + 1
    if got ~= want then
        failures = failures + 1
        print("FAIL " .. name .. "\n  got:  " .. tostring(got) .. "\n  want: " .. tostring(want))
    end
end

local function facts(os_name, arch, compiler, version, options)
    return cond.build_facts({
        os = { name = os_name, version = "6.5", arch = arch },
        compilers = { [compiler] = { version = version } },
    }, compiler, options)
end

-- Evaluation
local linux = facts("linux", "x86_64", "gcc", "14.2.0", { tls = true, backend = "epoll" })
local irix = facts("irix65", "IP30", "mipspro", "7.4.4", { tls = false, backend = "poll" })
local decls = { tls = { type = "bool" }, backend = { type = "choice", choices = { "epoll", "poll" } } }
for _, case in ipairs({
    -- condition, on linux, on irix
    { "os == linux", true, false },
    { "os == irix", false, true },
    { "os == irix65", false, true },
    { "os != linux", false, true },
    { "os in [linux, freebsd]", true, false },
    { "os not in [linux freebsd]", false, true },
    { "arch == amd64", true, false },
    { "arch == mips", false, true },
    { "family == unix", true, true },
    { "option.tls", true, false },
    { "not option.tls", false, true },
    { "option.backend == poll", false, true },
    { "compiler.version >= 7.4.10", true, false },
    { "compiler.version < 14.10", true, true },
    { "os == linux and option.tls or os == irix", true, true },
    { "os == linux && (option.tls || os == irix)", true, false },
    { "!(os == 'linux') and true", false, true },
    { "not os == linux", false, true },
}) do
    check(case[1] .. " (linux)", cond.evaluate(case[1], linux, decls), case[2])
    check(case[1] .. " (irix)", cond.evaluate(case[1], irix, decls), case[3])
end

-- Syntax errors are reported, not guessed around
for _, bad in ipairs({ "", "os ==", "os == linux and", "(os == linux", "os = linux", "os in linux",
                       "and", "os == linux os", "os == 'linux", "os not linux", "$x" }) do
    local tree, err = cond.parse(bad)
    check("rejects: " .. bad, tree == nil and type(err) == "string", true)
end

-- Parser: named keys, repeated blocks, order, conditionals
local ok, t = ucl.parse([[
target "b" { sources = ["1"]; when "option.tls" { sources = ["3"]; output = "x"; } }
target "a" { sources = ["9"] }
target b { sources = ["2"]; output = "y" }
switch "os" { linux { extra { v = 1 } } "irix | netbsd" { extra { v = 2 } } default { extra { v = 3 } } }
]])
check("parses", ok, true)
check("target order", table.concat(ucl.object_meta(t.target).keys, " "), "b a")
cond.apply(t, linux, decls)
check("arrays append", table.concat(t.target.b.sources, " "), "1 2 3")
check("scalars override", t.target.b.output, "x")
check("switch case", t.extra.v, 1)
local function switch_on(os_name)
    local _, s = ucl.parse([[switch "os" { linux { e { v = 1 } } "irix | netbsd" { e { v = 2 } } default { e { v = 3 } } }]])
    return cond.apply(s, facts(os_name, "x", "gcc", "1", {}), {}).e.v
end
check("switch alternatives", switch_on("netbsd"), 2)
check("switch alias", switch_on("irix65"), 2)
check("switch default", switch_on("freebsd"), 3)

local _, i = ucl.parse([[project { name = "p"; version = "1.2"; } a { s = "${option.backend}-${project.version}-${os}-${HOME}"; }]])
check("interpolation", cond.apply(i, linux, decls).a.s, "epoll-1.2-linux-${HOME}")

-- Simplification must never change meaning. Build random trees twice, once
-- raw and once through both/either/negate, and compare under every fact value.
math.randomseed(20261222)
local OS_NAMES = { "linux", "freebsd", "netbsd", "irix", "macos" }
local worlds = {}
for _, o in ipairs(OS_NAMES) do
    for _, tls in ipairs({ true, false }) do
        for _, version in ipairs({ "3", "5" }) do
            worlds[#worlds + 1] = facts(o, "x86_64", "gcc", version, { tls = tls })
        end
    end
end
local function pick(list) return list[math.random(#list)] end
local function random_tree(depth)
    local kind = depth == 0 and 0 or math.random(0, 3)
    if kind == 0 then
        local r = math.random(5)
        local leaf
        if r == 1 then leaf = cond.fact("option.tls")
        elseif r == 2 then leaf = cond.cmp("compiler.version", pick({ "<", ">=" }), "4")
        elseif r == 3 then leaf = { op = "in", name = "os", values = { pick(OS_NAMES), pick(OS_NAMES) } }
        elseif r == 4 then leaf = pick({ cond.TRUE, cond.FALSE })
        else leaf = cond.cmp("os", pick({ "==", "!=" }), pick(OS_NAMES)) end
        return leaf, leaf
    end
    local ra, sa = random_tree(depth - 1)
    if kind == 1 then return { op = "not", ra }, cond.negate(sa) end
    local rb, sb = random_tree(depth - 1)
    if kind == 2 then return { op = "and", ra, rb }, cond.both(sa, sb) end
    return { op = "or", ra, rb }, cond.either(sa, sb)
end
local wrong = 0
for _ = 1, 4000 do
    local raw, simple = random_tree(4)
    local raw_text, simple_text = cond.render(raw), cond.render(simple)
    for _, world in ipairs(worlds) do
        local d = { tls = { type = "bool" } }
        local a, b = cond.evaluate(raw_text, world, d), cond.evaluate(simple_text, world, d)
        if a ~= b or a == nil then
            wrong = wrong + 1
            if wrong == 1 then print("  " .. raw_text .. "\n  became " .. simple_text .. " (" .. world.os .. ")") end
            break
        end
    end
end
check("simplification preserves meaning", wrong, 0)

print(string.format("conditions: %d checks, %d failed", count, failures))
os.exit(failures == 0 and 0 or 1)
