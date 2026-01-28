-- lib/generator_gmake.lua
-- GNU Make generator (uses pattern rules and other GNU extensions)

local M = {}

function M.generate(project, compiler, compiler_name, cache_data, config_name)
    -- TODO: Implement GNU Make generator with pattern rules
    -- This will use %.o: %.c style rules and other GNU extensions
    return nil, "GNU Make generator not yet implemented"
end

function M.write(makefile_content, filename)
    filename = filename or "GNUmakefile"
    
    local f, err = io.open(filename, "w")
    if not f then
        return nil, "failed to write " .. filename .. ": " .. tostring(err)
    end
    
    f:write(makefile_content)
    f:close()
    
    return filename
end

return M
