#!/usr/bin/env lua
-- Test Makefile generator

package.path = "../lib/?.lua;" .. package.path

local project_lib = require("lib.project")
local generator = require("lib.generator_make")
local cache = require("lib.cache")
local util = require("lib.util")

-- Load cache
local cache_path = os.getenv("HOME") .. "/.config/kindler/cache/" .. 
                   (io.popen("hostname"):read("*l"):gsub("[^%w%-]", "_")) .. ".lua"

local cache_data, err = cache.read(cache_path)
if not cache_data then
    print("Error: No cache found. Run 'kindler bootstrap' first.")
    os.exit(1)
end

-- Load project
local test_file = arg[1] or "sample.kindler"
print("=== Testing Makefile Generator ===\n")
print("Loading: " .. test_file)

local proj, err = project_lib.load(test_file, cache_data)
if not proj then
    print("Error: " .. err)
    os.exit(1)
end

-- Get compiler
local compiler, compiler_name = project_lib.get_compiler(proj, cache_data)
if not compiler then
    print("Error: " .. compiler_name)
    os.exit(1)
end

print("Using compiler: " .. compiler_name)

-- Generate Makefile for release config
print("\nGenerating Makefile (release)...")
local makefile, err = generator.generate(proj, compiler, compiler_name, cache_data, "release")

if not makefile then
    print("Error: " .. err)
    os.exit(1)
end

print("\n" .. string.rep("=", 60))
print(makefile)
print(string.rep("=", 60))

-- Write to file
local filename, err = generator.write(makefile, "test_output.mk")
if not filename then
    print("\nError writing file: " .. err)
    os.exit(1)
end

print("\nWritten to: " .. filename)