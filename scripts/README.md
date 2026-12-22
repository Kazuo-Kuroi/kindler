# Kindler Helper Scripts

This directory contains utility scripts that complement Kindler's core functionality.

## Available Scripts

### `kindler-init.lua`

Generate and maintain `.kindler` project files with automatic source file detection.

**Purpose**: While Kindler project files intentionally don't support globbing (to prevent build breakage from stray files), this script helps with:
- Creating initial `.kindler` files from existing projects
- Migrating from Autotools or hand-written Makefiles (for CMake and Meson, see `kindler.lua import`)
- Updating source lists as projects grow

**Usage**:
```bash
# Create new .kindler file
./kindler-init.lua init

# Update existing .kindler file
./kindler-init.lua update

# See what files would be included
./kindler-init.lua list
```

See `kindler-init.lua --help` for full options.

**Installation**:
```bash
# Make executable
chmod +x scripts/kindler-init.lua

# Optional: symlink to PATH
ln -s $(pwd)/scripts/kindler-init.lua ~/.local/bin/kindler-init

# Or copy to system location
sudo cp scripts/kindler-init.lua /usr/local/bin/kindler-init
```

---

## Creating Your Own Scripts

Helper scripts should follow these guidelines:

### 1. Standalone and Self-Contained

Scripts should work without requiring Kindler to be installed:
- Pure Lua (no external dependencies)
- Don't `require()` Kindler's lib modules
- Use POSIX shell commands for system operations

### 2. Clear Purpose

Each script should do one thing well:
- **Good**: "Generate .kindler files from source trees"
- **Bad**: "Swiss army knife that does everything"

### 3. Helpful Error Messages

```lua
if not file_exists(target) then
    io.stderr:write("Error: File not found: " .. target .. "\n")
    io.stderr:write("Hint: Check file path and permissions\n")
    os.exit(1)
end
```

### 4. Standard CLI Interface

Follow UNIX conventions:
- `--help` / `-h` for help
- `--version` for version info
- Exit code 0 for success, 1 for failure
- Errors to stderr, normal output to stdout

---

## Example Script Template

```lua
#!/usr/bin/env lua
-- myscript.lua
-- Brief description of what the script does

local VERSION = "1.0.0"

-- Helper function
local function exec(cmd)
    local handle = io.popen(cmd .. " 2>/dev/null")
    if not handle then return nil end
    local result = handle:read("*a")
    handle:close()
    return result and result:gsub("%s+$", "") or nil
end

-- Main command
local function cmd_main(args)
    -- Implementation here
end

-- Help
local function cmd_help()
    print("myscript " .. VERSION .. " - Description")
    print("\nUsage: myscript [options]")
    print("\nOptions:")
    print("  --help, -h    Show this help")
    print("  --version     Show version")
end

-- Main dispatcher
local function main(args)
    if #args == 0 then
        cmd_help()
        os.exit(0)
    end
    
    local command = args[1]
    
    if command == "--help" or command == "-h" then
        cmd_help()
    elseif command == "--version" then
        print("myscript " .. VERSION)
    else
        cmd_main(args)
    end
end

if not pcall(main, arg) then
    os.exit(1)
end
```

---

## Contributing Scripts

If you create a useful script:

1. Make sure it's standalone (no external dependencies)
2. Include `--help` output
3. Add documentation to this README
4. Test on Linux, and a BSD at minimum
5. Submit to the Kindler project

---

## Why Separate Scripts?

Kindler's core philosophy is to stay simple and focused:
- Project files are purely declarative
- No scripting in build descriptions
- Limited, well-defined feature set

Helper scripts let users extend functionality **outside** the core tool without bloating Kindler itself. This keeps Kindler:
- Easy to maintain
- Easy to understand
- Easy to port to new platforms

Scripts are opt-in: users who need them can use them, users who don't aren't affected.

---

## License

All scripts in this directory are MIT licensed, same as Kindler itself.
