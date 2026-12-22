-- lib/generator_gmake.lua
-- GNU Make generator: the Make generator's GNU dialect, which adds header
-- dependency tracking and an overridable PREFIX.

local planner = require("lib.plan")
local make = require("lib.generator_make")
local M = {}

function M.generate(project, compiler, compiler_name, cache_data, config_name)
    local plan = planner.build(project, compiler, compiler_name, cache_data, config_name)
    return make.render(plan, make.GNU)
end

function M.write(content, filename)
    return make.write(content, filename or "GNUmakefile")
end

return M
