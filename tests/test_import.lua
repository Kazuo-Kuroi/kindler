#!/usr/bin/env lua
-- Tests for the importers on small snippets.
-- Run from the Kindler directory: lua tests/test_import.lua

local ucl = require("lib.ucl")
local cond = require("lib.conditions")
local import = require("lib.import")

local failures, count = 0, 0
local function check(name, got, want)
    count = count + 1
    if got ~= want then
        failures = failures + 1
        print("FAIL " .. name .. "\n  got:  " .. tostring(got) .. "\n  want: " .. tostring(want))
    end
end

-- Convert in-memory files, then resolve the result for one system
local function convert(kind, files)
    local ctx = import.new_context(".")
    function ctx:read(path) return files[path] end
    require("lib.import_" .. kind).run(ctx)
    ctx:finish()
    return ctx:write(kind), table.concat(ctx.notes, "\n")
end
local function resolve(text, os_name, options)
    local ok, proj = ucl.parse(text)
    assert(ok, proj)
    local values, decls = cond.resolve_options(proj, options)
    local facts = cond.build_facts({ os = { name = os_name, version = "1", arch = "amd64" },
                                     compilers = { gcc = { version = "14.2.0" } } }, "gcc", values)
    return cond.apply(proj, facts, decls)
end
local function show(list) return table.concat(list or {}, " ") end

-- CMake --------------------------------------------------------------------

local text, notes = convert("cmake", { ["CMakeLists.txt"] = [==[
project(demo C) #[[ bracket
comment ]]
option(SHARED "Shared?" OFF)
option(EXTRA "Extra?" ON)
option(ASSERTS "" OFF)
if(SHARED)
  add_library(x SHARED x.c shared.c)
else()
  add_library(x STATIC x.c)
endif()
set(KIND STATIC)
if((SHARED AND EXTRA) OR (NOT SHARED AND ASSERTS))
  set(KIND SHARED)
endif()
add_library(y ${KIND} y.c)
set(ALL a.c b.c c.c)
list(REMOVE_ITEM ALL b.c)
if(NOT EXTRA)
  list(REMOVE_ITEM ALL c.c)
endif()
foreach(tool one two)
  add_executable(${tool} ${tool}.c ${ALL})
  target_link_libraries(${tool} x -lz)
endforeach()
target_compile_definitions(one PRIVATE $<$<BOOL:${EXTRA}>:EXTRA> $<$<BOOL:${WIN32}>:WINDOWS> $<$<CONFIG:Debug>:DBG> "S=a b" T="q")
if(WIN32)
  target_sources(one PRIVATE win.c)
elseif(APPLE OR CMAKE_SYSTEM_NAME MATCHES "BSD")
  target_sources(one PRIVATE kqueue.c)
endif()
if(CMAKE_C_COMPILER_VERSION VERSION_LESS 4.8)
  target_sources(one PRIVATE old.c)
endif()
if(EXISTS ${PROJECT_SOURCE_DIR}/secret)
  target_sources(one PRIVATE secret.c)
endif()
some_macro(one)
]==] })
local p = resolve(text, "linux")
check("cmake: either/or library", p.target.x.type .. ":" .. show(p.target.x.sources), "static:x.c")
check("cmake: type from variable", p.target.y.type, "static")
check("cmake: list and foreach", show(p.target.two.sources), "two.c a.c c.c")
check("cmake: libraries", show(p.target.two.links) .. "|" .. show(p.target.two.requires), "x|z")
check("cmake: definitions", table.concat(p.target.one.defines, "|"), 'S=a b|T="q"|EXTRA')
check("cmake: linux sources", show(p.target.one.sources), "one.c a.c c.c")
p = resolve(text, "linux", { SHARED = true, EXTRA = false })
check("cmake: either/or library, other side", p.target.x.type .. ":" .. show(p.target.x.sources), "shared:x.c shared.c")
check("cmake: type from variable (static)", p.target.y.type, "static")
check("cmake: conditional REMOVE_ITEM", show(p.target.two.sources), "two.c a.c")
check("cmake: type from variable (shared)", resolve(text, "linux", { SHARED = true }).target.y.type, "shared")
check("cmake: netbsd", show(resolve(text, "netbsd").target.one.sources), "one.c a.c c.c kqueue.c")
check("cmake: macos", show(resolve(text, "macos").target.one.sources), "one.c a.c c.c kqueue.c")
check("cmake: windows", show(resolve(text, "windows").target.one.defines), 'S=a b T="q" EXTRA WINDOWS')
for _, want in ipairs({ "EXISTS test", "lines 34%-36 were skipped", "some_macro%(%) is not supported", "CONFIG:Debug" }) do
    check("cmake notes: " .. want, notes:find(want) ~= nil, true)
end
check("cmake: notes are in the file", text:find("some_macro", 1, true) ~= nil, true)

-- Meson --------------------------------------------------------------------

text, notes = convert("meson", {
    ["meson.options"] = [==[
option('net', type: 'feature')
option('level', type: 'integer', value: 3)
]==],
    ["meson.build"] = [==[
project('demo', 'c', version: '1.4',
        default_options: ['c_std=c99', 'default_library=static'])
os = host_machine.system()
is_bsd = os.startswith('net') ? true : false
src = ['a.c',   # comment
       'b.c']
use_poll = false
if os == 'linux' or os == 'darwin'
  use_poll = true
endif
if use_poll and not (host_machine.cpu_family() == 'arm')
  src += files('poll.c')
endif
name = 'demo'
name += '-tool'
net = dependency('libnet', version: '>=1.1', required: get_option('net'))
if net.found()
  src += 'net.c'
endif
foreach t : ['p', 'q']
  executable(t, f'@t@.c', src, dependencies: net,
             c_args: ['-DLEVEL=@0@'.format(get_option('level')), '-Wall', '-DV="' + meson.project_version() + '"'])
endforeach
lib = library(name, os == 'linux' ? 'l.c' : 'o.c', install: true)
if meson.get_compiler('c').has_function('foo')
  x = 1
endif
if meson.get_compiler('c').version().version_compare('>=5')
  add_project_arguments('-DNEW', language: 'c')
endif
]==] })
p = resolve(text, "linux")
check("meson: sources", show(p.target.p.sources), "p.c a.c b.c poll.c")
check("meson: feature off", show(p.target.p.requires), "")
check("meson: args", table.concat(p.target.q.defines, "|"), 'LEVEL=3|V="1.4"|NEW')
check("meson: language", p.project.lang, "c99")
check("meson: ternary", show(p.target["demo-tool"].sources), "l.c")
check("meson: default_library", p.target["demo-tool"].type, "static")
check("meson: install only what asks", tostring(p.target.p.install) .. tostring(p.target["demo-tool"].install), "falsenil")
p = resolve(text, "freebsd", { net = "enabled" })
check("meson: freebsd with net", show(p.target.p.sources), "p.c a.c b.c net.c")
check("meson: versioned dependency", show(p.target.p.requires), "libnet >= 1.1")
check("meson: ternary other side", show(p.target["demo-tool"].sources), "o.c")
for _, want in ipairs({ "has_function", "startswith", "auto" }) do
    check("meson notes: " .. want, notes:find(want, 1, true) ~= nil, true)
end

print(string.format("import: %d checks, %d failed", count, failures))
os.exit(failures == 0 and 0 or 1)
