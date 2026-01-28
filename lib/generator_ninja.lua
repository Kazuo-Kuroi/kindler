-- lib/generator_ninja.lua
-- Ninja build file generator

local M = {}

function M.generate(project, compiler, compiler_name, cache_data, config_name)
    -- TODO: Implement Ninja generator
    -- This will generate build.ninja files
    return nil, "Ninja generator not yet implemented"
end

function M.write(ninja_content, filename)
    filename = filename or "build.ninja"
    
    local f, err = io.open(filename, "w")
    if not f then
        return nil, "failed to write " .. filename .. ": " .. tostring(err)
    end
    
    f:write(ninja_content)
    f:close()
    
    return filename
end

return M