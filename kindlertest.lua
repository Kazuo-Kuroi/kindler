#!/usr/bin/env lua
-- kindler.lua
-- Main entry point for Kindler build system

-- Get kindler directory
local function get_kindler_dir()
    local info = debug.getinfo(1, "S")
    if not info then return "." end
    local script_path = info.source:sub(2)
    local dir = script_path:match("(.*/)")
    return dir or "."
end

local KINDLER_DIR = get_kindler_dir()

-- Set up package path
package.path = KINDLER_DIR .. "/lib/?.lua;" .. package.path

local util = require("lib.util")
local cache_lib = require("lib.cache")
local bootstrap = require("lib.bootstrap")

local VERSION = "0.1.0-dev"

-- Get cache path
local function get_cache_path()
    local home = os.getenv("HOME") or "."
    local hostname = util.exec("hostname") or "localhost"
    hostname = hostname:gsub("[^%w%-]", "_")  -- sanitize
    return home .. "/.config/kindler/cache/" .. hostname .. ".lua"
end

-- Command: bootstrap
local function cmd_bootstrap(args)
    local force = false
    local interactive = true
    
    for _, arg in ipairs(args) do
        if arg == "--force" or arg == "-f" then
            force = true
        elseif arg == "--auto" then
            interactive = false
        elseif arg == "--help" or arg == "-h" then
            print("Usage: kindler bootstrap [--force] [--auto]")
            print("  --force, -f    Force re-bootstrap even if cache exists")
            print("  --auto         Non-interactive mode (auto-detect everything)")
            os.exit(0)
        end
    end
    
    local cache_path = get_cache_path()
    
    -- Check if cache already exists
    if not force and cache_lib.is_valid(cache_path) then
        util.info("Cache already exists and is valid: " .. cache_path)
        util.info("Use --force to re-bootstrap")
        os.exit(0)
    end
    
    if not interactive then
        util.fatal("Non-interactive bootstrap not yet implemented")
    end
    
    -- Run interactive bootstrap
    local cache_data = bootstrap.bootstrap_interactive(KINDLER_DIR)
    
    -- Write cache
    util.info("\nWriting cache to: " .. cache_path)
    local ok, err = cache_lib.write(cache_path, cache_data)
    if not ok then
        util.fatal("Failed to write cache: " .. tostring(err))
    end
    
    util.info("Bootstrap complete!")
    util.info("\nCache written: " .. cache_path)
    util.info("Default compiler: " .. cache_data.default_compiler)
end

-- Command: info
local function cmd_info()
    local cache_path = get_cache_path()
    
    if not cache_lib.is_valid(cache_path) then
        util.info("No valid cache found. Run 'kindler bootstrap' first.")
        os.exit(1)
    end
    
    local cache_data, err = cache_lib.read(cache_path)
    if not cache_data then
        util.fatal("Failed to read cache: " .. tostring(err))
    end
    
    util.info("=== Kindler System Info ===")
    util.info("\nCache: " .. cache_path)
    util.info("Generated: " .. os.date("%Y-%m-%d %H:%M:%S", cache_data.timestamp))
    util.info("\nOperating System:")
    util.info("  Name: " .. cache_data.os.name)
    util.info("  Version: " .. cache_data.os.version)
    util.info("  Architecture: " .. cache_data.os.arch)
    
    util.info("\nCompilers:")
    for name, info in pairs(cache_data.compilers) do
        local default_marker = (name == cache_data.default_compiler) and " (default)" or ""
        util.info("  " .. name .. " " .. info.version .. default_marker)
        util.info("    Path: " .. info.path)
    end
end

-- Command: version
local function cmd_version()
    print("Kindler " .. VERSION)
end

-- Command: help
local function cmd_help()
    print("Kindler " .. VERSION .. " - Declarative build system for UNIX")
    print("\nUsage: kindler <command> [options]")
    print("\nCommands:")
    print("  bootstrap    Bootstrap the system (one-time setup)")
    print("  generate     Generate build files from project.ucl")
    print("  info         Show cached system information")
    print("  version      Show version")
    print("  help         Show this help")
    print("\nRun 'kindler <command> --help' for command-specific help")
end

-- Main dispatcher
local function main(args)
    if #args == 0 then
        cmd_help()
        os.exit(0)
    end
    
    local command = table.remove(args, 1)
    
    if command == "bootstrap" then
        cmd_bootstrap(args)
    elseif command == "info" then
        cmd_info()
    elseif command == "version" then
        cmd_version()
    elseif command == "help" or command == "--help" or command == "-h" then
        cmd_help()
    else
        util.fatal("Unknown command: " .. command .. "\nRun 'kindler help' for usage")
    end
end

-- Entry point
if not pcall(main, arg) then
    os.exit(1)
end
