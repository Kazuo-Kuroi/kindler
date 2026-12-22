-- lib/diagnostics.lua
-- Diagnostic system for Kindler with error and warning codes

local M = {}

-- ANSI color codes (disabled on IRIX and other systems that might not support them)
local COLORS_ENABLED = os.getenv("KINDLER_COLORS") ~= "0" and os.getenv("TERM") ~= "dumb"

local function red(text)
    if not COLORS_ENABLED then return text end
    return "\27[31m" .. text .. "\27[0m"
end

local function yellow(text)
    if not COLORS_ENABLED then return text end
    return "\27[33m" .. text .. "\27[0m"
end

local function bold(text)
    if not COLORS_ENABLED then return text end
    return "\27[1m" .. text .. "\27[0m"
end

-- Diagnostic database
local DIAGNOSTICS = {
    -- E1XX: Project File Parsing Errors
    E101 = {
        message = "Project file not found",
        explanation = "Kindler could not locate a .kindler file in the current directory",
        suggestion = "Ensure you're in the project directory or specify file with --file=<path>",
    },
    E102 = {
        message = "Project file parse error",
        explanation = "The .kindler file contains invalid UCL syntax",
        suggestion = "Check the line and column number in the error message",
    },
    E103 = {
        message = "Multiple .kindler files found",
        explanation = "More than one .kindler file exists in the directory",
        suggestion = "Specify which file to use: kindler.lua generate --file=<name>.kindler",
    },
    E104 = {
        message = "Empty or invalid project file",
        explanation = "The .kindler file is empty or contains no valid data",
        suggestion = "Check file contents and ensure it contains valid UCL syntax",
    },
    E105 = {
        message = "Missing required section: project",
        explanation = "The .kindler file is missing the project section",
        suggestion = "Add: project { name = \"myapp\"; lang = \"c99\"; }",
    },
    E106 = {
        message = "Missing required section: build",
        explanation = "The .kindler file is missing the build section",
        suggestion = "Add: build { sources = [\"main.c\"]; }",
    },
    E107 = {
        message = "Missing required field: project.name",
        explanation = "The project section lacks a name field",
        suggestion = "Add name to project section: name = \"myapp\";",
    },
    E108 = {
        message = "Missing required field: project.lang",
        explanation = "The project section lacks a lang field",
        suggestion = "Add language to project section: lang = \"c99\";",
    },
    E109 = {
        message = "Missing required field: build.sources",
        explanation = "The build section lacks a sources list",
        suggestion = "Add sources to build section: sources = [\"main.c\", \"util.c\"];",
    },
    E110 = {
        message = "Invalid language specification",
        explanation = "The lang value is not a recognized language standard",
        suggestion = "Use: c89, c99, c11, c17, c++98, c++03, c++11, c++14, c++17, or c++20",
    },
    E111 = {
        message = "Invalid export-default value",
        explanation = "export-default must be make, gmake, ninja, or any",
        suggestion = "Set export-default to one of: make, gmake, ninja, any",
    },
    E112 = {
        message = "Invalid build type",
        explanation = "type must be executable, static, or shared (or interface, inside a target)",
        suggestion = "Set type to: executable, static, or shared",
    },
    E113 = {
        message = "build cannot describe a target when target blocks exist",
        explanation = "With target blocks, build only holds settings shared by all of them",
        suggestion = "Move sources, output and type from build into a target block",
    },
    E114 = {
        message = "Empty sources list",
        explanation = "build.sources is an empty array",
        suggestion = "Add at least one source file to build.sources",
    },
    E115 = {
        message = "install.prefix required when install section present",
        explanation = "Install section exists but lacks prefix field",
        suggestion = "Add prefix to install section: prefix = \"/usr/local\";",
    },
    E116 = {
        message = "install.libdir cannot be manually specified",
        explanation = "Library directory is automatically determined from OS hints and ABI",
        suggestion = "Remove libdir field from install section",
    },
    E117 = {
        message = "Cannot link to target",
        explanation = "links must name library targets declared in this project",
        suggestion = "Check the name, or use requires for libraries from outside the project",
    },
    E118 = {
        message = "Targets link to each other in a cycle",
        explanation = "A target's links lead back to itself",
        suggestion = "Move the shared code into a third library target",
    },
    E119 = {
        message = "C++ source in a C target",
        explanation = "The target's lang is a C standard but it lists a C++ file",
        suggestion = "Set lang to a C++ standard, and project.c-lang for the C files beside it",
    },
    E120 = {
        message = "Invalid options section",
        explanation = "An option declaration is malformed",
        suggestion = "Use: options { tls { type = \"bool\"; default = true; } }",
    },
    E121 = {
        message = "Invalid option value",
        explanation = "The value does not fit the option's declared type",
        suggestion = "Run: kindler.lua options",
    },
    E122 = {
        message = "Unknown option",
        explanation = "The option is not declared in the project's options section",
        suggestion = "Run: kindler.lua options",
    },
    E123 = {
        message = "Invalid condition",
        explanation = "A when or switch block cannot be understood",
        suggestion = "Facts: os, os.version, family, arch, compiler, compiler.version, option.<name>",
    },
    E124 = {
        message = "Import failed",
        explanation = "The Meson or CMake project could not be converted",
        suggestion = "Check the details, or write the .kindler file by hand",
    },
    
    -- E2XX: Module Errors
    E201 = {
        message = "Module not found",
        explanation = "A module listed in modules.load could not be found",
        suggestion = "Check module name and ensure file exists in ./modules/, ~/.config/kindler/modules/, or built-in modules/",
    },
    E202 = {
        message = "Module failed to load",
        explanation = "The module file contains Lua syntax errors",
        suggestion = "Check module file for syntax errors at the indicated line",
    },
    E203 = {
        message = "Module missing required field: name",
        explanation = "Module table lacks name field",
        suggestion = "Ensure module returns: { name = \"mymodule\", hooks = {...} }",
    },
    E204 = {
        message = "Module missing required field: hooks",
        explanation = "Module table lacks hooks field",
        suggestion = "Add hooks array to module: hooks = {\"post-parse\"}",
    },
    E205 = {
        message = "Module hook function failed",
        explanation = "A module's hook function raised an error during execution",
        suggestion = "Check module code for errors",
    },
    E206 = {
        message = "Module registers an unknown hook",
        explanation = "A name in the module's hooks list is not a Kindler hook",
        suggestion = "Use: pre-parse, post-parse, pre-generate, or post-generate",
    },
    
    -- E3XX: Host/Compiler Problems
    E301 = {
        message = "No cache found",
        explanation = "Kindler has not been bootstrapped on this system",
        suggestion = "Run: kindler.lua bootstrap",
    },
    E302 = {
        message = "Cache corrupted or invalid",
        explanation = "The cache file is malformed or damaged",
        suggestion = "Re-run bootstrap: kindler.lua bootstrap --force",
    },
    E303 = {
        message = "Specified compiler not found in cache",
        explanation = "Project specifies a compiler that was not detected during bootstrap",
        suggestion = "Install the compiler and re-run bootstrap, or remove compiler override",
    },
    E304 = {
        message = "No compilers available on system",
        explanation = "Bootstrap could not find any supported compilers",
        suggestion = "Install a C compiler (gcc, clang, or cc) and re-run bootstrap",
    },
    E305 = {
        message = "Compiler does not support requested language",
        explanation = "The selected compiler doesn't support the requested language standard",
        suggestion = "Upgrade compiler, use earlier language standard, or specify different compiler",
    },
    E306 = {
        message = "pkgconf error",
        explanation = "Error running pkgconf to detect dependencies",
        suggestion = "Check that pkgconf is properly installed",
    },
    E307 = {
        message = "Build tool not available",
        explanation = "The requested build system (make/ninja) is not installed",
        suggestion = "Install the build tool or change export-default setting",
    },
    E308 = {
        message = "OS not supported",
        explanation = "Operating system is not recognized by Kindler",
        suggestion = "Report this OS to Kindler project for hint addition",
    },
    E310 = {
        message = "Cannot detect operating system",
        explanation = "The uname command failed",
        suggestion = "Ensure uname is in PATH",
    },
    
    -- E4XX: Project Integrity Problems
    E401 = {
        message = "Source file not found",
        explanation = "A file listed in build.sources does not exist",
        suggestion = "Check file path (relative to .kindler file) and verify file exists",
    },
    E402 = {
        message = "Include directory not found",
        explanation = "A directory in build.includes does not exist",
        suggestion = "Create the directory or remove from includes list",
    },
    E403 = {
        message = "Output directory not writable",
        explanation = "Cannot write generated files to output directory",
        suggestion = "Check directory permissions",
    },
    E404 = {
        message = "Dependency not found",
        explanation = "Required library could not be found by pkgconf, OS hints, or generic search",
        suggestion = "Install the library or check library name spelling",
    },
    E405 = {
        message = "Dependency version mismatch",
        explanation = "Found library but version doesn't meet constraint",
        suggestion = "Upgrade library, relax version constraint, or use different library",
    },
    E406 = {
        message = "Configuration not found",
        explanation = "The requested configuration is not in the config section",
        suggestion = "Check the name given to --config",
    },
    E407 = {
        message = "Clock skew detected",
        explanation = "A file has a timestamp in the future",
        suggestion = "Fix system clock or touch affected files",
    },
    
    -- W1XX: Project File Warnings
    W101 = {
        message = "Deprecated field used",
        explanation = "Project uses a field that will be removed in a future version",
        suggestion = "Update project file to use new syntax (check CHANGELOG)",
    },
    W102 = {
        message = "Unknown field in project section",
        explanation = "Project section contains an unrecognized field (ignored)",
        suggestion = "Check for typos or remove if not needed",
    },
    W103 = {
        message = "Unknown field in build or target section",
        explanation = "Section contains an unrecognized field (ignored)",
        suggestion = "Check for typos or remove if not needed",
    },
    W104 = {
        message = "Unknown section",
        explanation = "The project file contains an unrecognized section (ignored)",
        suggestion = "Check for typos or remove if not needed",
    },
    W105 = {
        message = "Nonsensical configuration",
        explanation = "Configuration appears inconsistent or contradictory",
        suggestion = "Review configuration for correctness",
    },
    W107 = {
        message = "ABI specified on non-multi-ABI platform",
        explanation = "build.abi is set but OS doesn't support multiple ABIs (ignored)",
        suggestion = "Remove ABI specification unless targeting IRIX",
    },
    W111 = {
        message = "Duplicate source file in list",
        explanation = "Same file appears multiple times in build.sources",
        suggestion = "Remove duplicate entry",
    },
    W112 = {
        message = "Source file extension doesn't match language",
        explanation = "File extension doesn't match specified language (e.g., .cpp with lang=c99)",
        suggestion = "Verify language setting and source file extensions are correct",
    },
    W113 = {
        message = "Unrecognized OS name in condition",
        explanation = "The condition compares os with a name Kindler does not know, so it may never match",
        suggestion = "Known names include linux, freebsd, netbsd, openbsd, irix, solaris, macos, windows",
    },
    
    -- W2XX: Module Warnings
    W201 = {
        message = "Module loaded but unused",
        explanation = "Module was loaded but none of its hooks were triggered",
        suggestion = "Remove unused module from load list",
    },
    W204 = {
        message = "Module execution took unusually long",
        explanation = "A module hook took more than expected time to execute",
        suggestion = "Review module code for inefficiency",
    },
    
    -- W3XX: Host/Compiler Warnings
    W301 = {
        message = "Compiler version unknown",
        explanation = "Could not determine compiler version",
        suggestion = "Version-specific checks will be skipped (usually safe to ignore)",
    },
    W302 = {
        message = "Compiler may not support requested language standard",
        explanation = "Compiler version is old and may not support the requested language",
        suggestion = "Test build to verify, or use earlier language standard",
    },
    W303 = {
        message = "Cache is old",
        explanation = "Bootstrap cache is more than 30 days old",
        suggestion = "Consider re-running: kindler.lua bootstrap --force",
    },
    W305 = {
        message = "Requested build tool not available (falling back)",
        explanation = "Project-requested build tool not installed, using available alternative",
        suggestion = "Install preferred tool or update export-default",
    },
    W306 = {
        message = "pkgconf not found",
        explanation = "pkgconf is not installed, dependency resolution will be limited",
        suggestion = "Install pkgconf for better dependency detection",
    },
    W307 = {
        message = "Unsupported compiler (proceeding anyway)",
        explanation = "Detected compiler is not in Kindler's hint database",
        suggestion = "Test build carefully and report success to Kindler project",
    },
    W308 = {
        message = "OS lacks POSIX.2008 support",
        explanation = "Operating system does not fully support POSIX.2008 standard",
        suggestion = "Use config.h to detect missing features",
    },
    
    -- W4XX: Generic Warnings
    W401 = {
        message = "Source file has future timestamp",
        explanation = "File modification time is in the future",
        suggestion = "Touch the file to fix timestamp",
    },
    W402 = {
        message = "Dependency found but version cannot be determined",
        explanation = "Found library but pkgconf couldn't determine version",
        suggestion = "Build will proceed but version constraints cannot be verified",
    },
    W404 = {
        message = "Using generic library search",
        explanation = "Library not found via pkgconf or OS hints, using fallback search",
        suggestion = "Verify correct library is found or add to OS hints",
    },
    W406 = {
        message = "Generated file will overwrite existing file",
        explanation = "Output file already exists and will be replaced",
        suggestion = "Backup important files before generating",
    },
    W408 = {
        message = "PKG_CONFIG environment variable set to pkg-config",
        explanation = "pkg-config is in maintenance mode; Kindler requires pkgconf 0.9.6+",
        suggestion = "Unset PKG_CONFIG or set it to pkgconf",
    },
}

-- Format and print a diagnostic
local function print_diagnostic(code, level, extra_info)
    local diag = DIAGNOSTICS[code]
    if not diag then
        -- Unknown code, print generic message
        io.stderr:write(level .. " " .. code .. ": Unknown diagnostic code\n")
        return
    end
    
    -- Build output
    local lines = {}
    
    -- Header line with code and message
    if level == "ERROR" then
        table.insert(lines, red(bold(code .. ": " .. diag.message)))
    else
        table.insert(lines, yellow(bold(code .. ": " .. diag.message)))
    end
    
    -- Explanation
    table.insert(lines, diag.explanation)
    
    -- Extra info if provided
    if extra_info then
        table.insert(lines, "Details: " .. extra_info)
    end
    
    -- Suggestion
    if diag.suggestion then
        table.insert(lines, "Suggestion: " .. diag.suggestion)
    end
    
    -- Print to stderr
    io.stderr:write(table.concat(lines, "\n") .. "\n\n")
end

-- Error: prints diagnostic and exits
function M.error(code, extra_info)
    print_diagnostic(code, "ERROR", extra_info)
    os.exit(1)
end

-- Warning: prints diagnostic but continues
function M.warn(code, extra_info)
    print_diagnostic(code, "WARNING", extra_info)
end

-- Fatal: generic fatal error without code (for unexpected internal errors)
function M.fatal(message)
    io.stderr:write(red(bold("Fatal error: ")) .. message .. "\n")
    os.exit(1)
end

-- Info: informational message (not an error or warning)
function M.info(message)
    io.stdout:write(message .. "\n")
end

-- Check if a diagnostic code exists
function M.has_code(code)
    return DIAGNOSTICS[code] ~= nil
end

-- Get diagnostic info without printing (for testing or custom formatting)
function M.get_diagnostic(code)
    return DIAGNOSTICS[code]
end

return M

