#!/usr/bin/env lua
-- Test project file loader

package.path = "../lib/?.lua;" .. package.path

local project = require("lib.project")
local cache = require("lib.cache")
local util = require("lib.util")

-- Load cache
local cache_path = os.getenv("HOME") .. "/.config/kindler/cache/" .. 
                   (io.popen("hostname"):read("*l"):gsub("[^%w%-]", "_")) .. ".lua"

local cache_data, err = cache.read(cache_path)
if not cache_data then
    print("Error: No cache found. Run 'kindler bootstrap' first.")
    print(err)
    os.exit(1)
end

-- Test with a sample project file
local test_file = arg[1] or "sample.kindler"

print("=== Testing Project Loader ===\n")
print("Loading: " .. test_file .. "\n")

local proj, err = project.load(test_file, cache_data)

if not proj then
    print("Error loading project:")
    print(err)
    os.exit(1)
end

-- Dump project info
project.dump(proj)

-- Get compiler info
print("\n=== Compiler Selection ===")
local compiler, compiler_name = project.get_compiler(proj, cache_data)
if not compiler then
    print("Error: " .. compiler_name)
    os.exit(1)
end

print("Selected compiler: " .. compiler_name)
print("Compiler path: " .. compiler.path)

-- Get language driver
local driver, flags = project.get_language_driver(proj, compiler)
if not driver then
    print("Error: " .. flags)
    os.exit(1)
end

print("Language driver: " .. driver)
if flags ~= "" then
    print("Language flags: " .. flags)
end
