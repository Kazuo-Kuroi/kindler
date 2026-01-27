#!/usr/bin/env lua
-- Test dependency resolver

package.path = "../lib/?.lua;" .. package.path

local resolver = require("lib.resolver")
local cache = require("lib.cache")

-- Load cache
local cache_path = os.getenv("HOME") .. "/.config/kindler/cache/" .. 
                   (io.popen("hostname"):read("*l"):gsub("[^%w%-]", "_")) .. ".lua"

local cache_data = cache.read(cache_path)
if not cache_data then
    print("Error: No cache found. Run 'kindler bootstrap' first.")
    os.exit(1)
end

-- Test project with dependencies
local test_project = {
    dependencies = {
        requires = {"pthread", "m"},
        prefer = "any",
    }
}

print("=== Testing Dependency Resolver ===\n")

local resolved, failed = resolver.resolve_dependencies(test_project, cache_data.os.hints)

print("\n=== Results ===")
print("Resolved: " .. #resolved)
print("Failed: " .. #(failed or {}))

print("\n=== Resolved Dependencies ===")
for _, dep in ipairs(resolved) do
    print("\n" .. dep.name .. ":")
    print("  Found via: " .. dep.found_via)
    print("  Version: " .. dep.version)
    print("  CFLAGS: " .. (dep.cflags or "(none)"))
    print("  LIBS: " .. dep.libs)
end

print("\n=== Build Flags ===")
print("CFLAGS: " .. resolver.build_cflags(resolved))
print("LIBS: " .. resolver.build_libs(resolved))