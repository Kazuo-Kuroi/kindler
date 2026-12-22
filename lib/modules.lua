-- lib/modules.lua
-- Module loading and hook execution system

local diag = require("lib.diagnostics")
local M = {}

-- Module search paths (in order of priority)
local function get_search_paths(kindler_dir)
    local home = os.getenv("HOME") or "."
    return {
        "./modules",                              -- Project-local
        home .. "/.config/kindler/modules",       -- User modules
        kindler_dir .. "/modules",                -- Built-in modules
    }
end

-- Find a module file
local function find_module(module_name, search_paths)
    for _, search_path in ipairs(search_paths) do
        local module_path = search_path .. "/" .. module_name .. ".lua"
        local f = io.open(module_path, "r")
        if f then
            f:close()
            return module_path
        end
    end
    return nil
end

-- Load a single module
local function load_module(module_name, search_paths)
    local module_path = find_module(module_name, search_paths)
    
    if not module_path then
        diag.error("E201", "module: " .. module_name)
    end
    
    diag.info("Loading module: " .. module_name .. " (" .. module_path .. ")")
    
    -- Load the module file
    local chunk, err = loadfile(module_path)
    if not chunk then
        diag.error("E202", module_name .. ": " .. tostring(err))
    end
    
    -- Execute to get module table
    local ok, module_table = pcall(chunk)
    if not ok then
        diag.error("E202", module_name .. ": " .. tostring(module_table))
    end
    
    -- Validate module structure
    if type(module_table) ~= "table" then
        diag.error("E202", module_name .. ": must return a table")
    end
    
    if not module_table.name then
        diag.error("E203", "module file: " .. module_path)
    end
    
    if not module_table.hooks then
        diag.error("E204", "module: " .. module_name)
    end
    
    if type(module_table.hooks) ~= "table" then
        diag.error("E204", module_name .. ": hooks must be a table/array")
    end
    
    -- Validate hook names
    local valid_hooks = {
        ["pre-parse"] = true,
        ["post-parse"] = true,
        ["pre-generate"] = true,
        ["post-generate"] = true,
    }
    
    for _, hook_name in ipairs(module_table.hooks) do
        if not valid_hooks[hook_name] then
            diag.error("E206", "module: " .. module_name .. ", hook: " .. hook_name)
        end
        
        -- Check that hook function exists
        if not module_table[hook_name] then
            diag.error("E205", "module: " .. module_name .. ", missing function for hook: " .. hook_name)
        end
        
        if type(module_table[hook_name]) ~= "function" then
            diag.error("E205", module_name .. ": " .. hook_name .. " must be a function")
        end
    end
    
    return module_table
end

-- Load all modules specified in project
function M.load_modules(project, kindler_dir)
    local names, listed = {}, {}
    for _, name in ipairs(project.modules and project.modules.load or {}) do
        table.insert(names, name)
        listed[name] = true
    end
    -- A config-header section is all it takes to use the built-in module
    if project["config-header"] and not listed.config_header then
        table.insert(names, "config_header")
    end
    if #names == 0 then
        return {}
    end
    
    local search_paths = get_search_paths(kindler_dir)
    local loaded_modules = {}
    
    diag.info("\n=== Loading Modules ===")
    
    for _, module_name in ipairs(names) do
        local module_table = load_module(module_name, search_paths)
        table.insert(loaded_modules, module_table)
    end
    
    if #loaded_modules == 0 then
        diag.info("No modules to load")
    end
    
    return loaded_modules
end

-- Execute a specific hook for all loaded modules
function M.execute_hook(hook_name, modules, context)
    if #modules == 0 then
        return
    end
    
    local executed_count = 0
    
    for _, module in ipairs(modules) do
        -- Check if module implements this hook
        local has_hook = false
        for _, h in ipairs(module.hooks) do
            if h == hook_name then
                has_hook = true
                break
            end
        end
        
        if has_hook then
            diag.info("Executing " .. hook_name .. " hook: " .. module.name)
            
            local start_time = os.time()
            
            -- Execute hook function
            local ok, err = pcall(module[hook_name], context)
            
            local elapsed = os.time() - start_time
            
            if not ok then
                diag.error("E205", "module: " .. module.name .. ", hook: " .. hook_name .. ", error: " .. tostring(err))
            end
            
            -- Warn if took unusually long (more than 5 seconds)
            if elapsed > 5 then
                diag.warn("W204", "module: " .. module.name .. ", hook: " .. hook_name .. ", time: " .. elapsed .. "s")
            end
            
            executed_count = executed_count + 1
        end
    end
    
    -- Warn about unused modules (only check once at end of build)
    if hook_name == "post-generate" then
        for _, module in ipairs(modules) do
            local was_used = false
            for _, h in ipairs(module.hooks) do
                -- If module registered any hook, consider it used
                -- (we might not have called all hooks in a given run)
                was_used = true
                break
            end
            
            if not was_used then
                diag.warn("W201", "module: " .. module.name)
            end
        end
    end
end

-- Create a context object for hooks
function M.create_context(project, cache_data, compiler, compiler_name, kindler_dir, project_file_path)
    -- Determine project directory
    local project_dir = "."
    if project_file_path then
        project_dir = project_file_path:match("^(.+)/[^/]+$") or "."
    end
    
    return {
        project = project,
        cache = cache_data,
        compiler = compiler,
        compiler_name = compiler_name,
        kindler_dir = kindler_dir,
        project_dir = project_dir,
    }
end

return M
