-- lib/ucl.lua
-- UCL (Universal Configuration Language) parser for Lua 5.1+
-- Supports: objects { }, arrays [ ], strings, numbers, booleans, null
-- Comments: // single-line, /* ... */ block, # hash-style
-- Unquoted keys and barewords supported. Trailing commas allowed.
-- Named keys (key "name" { }) nest; repeated blocks merge.
-- when/switch blocks are collected for lib/conditions.lua to resolve.
-- Returns: (true, table) or (false, "error message with line:col")

local M = {}

-- helpers
local function is_space(ch)
  return ch == ' ' or ch == '\t' or ch == '\n' or ch == '\r' or ch == '\f' or ch == '\v'
end

local function is_digit(ch)
  return ch and ch:match("%d") ~= nil
end

local function is_ident_start(ch)
  return ch and (ch:match("[%a_]") ~= nil)
end

local function is_ident_part(ch)
  return ch and (ch:match("[%w_%-]") ~= nil)
end

-- Lexer object
local function lexer_new(src)
  local L = {
    src = src or "",
    i = 1,
    len = #(src or ""),
    line = 1,
    col = 1,
  }
  return L
end

local function lex_peek(L, n)
  n = n or 0
  local idx = L.i + n
  if idx > L.len then return nil end
  return L.src:sub(idx, idx)
end

local function lex_next(L)
  if L.i > L.len then
    L.i = L.i + 1
    L.col = L.col + 1
    return nil
  end
  local ch = L.src:sub(L.i, L.i)
  L.i = L.i + 1
  if ch == '\n' then
    L.line = L.line + 1
    L.col = 1
  else
    L.col = L.col + 1
  end
  return ch
end

local function lex_error(L, msg)
  return string.format("line %d col %d: %s", L.line, L.col, msg)
end

-- skip whitespace and comments
local function skip_ws_and_comments(L)
  while true do
    local ch = lex_peek(L)
    if not ch then return end
    if is_space(ch) then
      lex_next(L)
    elseif ch == '/' and lex_peek(L,1) == '/' then
      lex_next(L); lex_next(L)
      while true do
        local c = lex_peek(L)
        if not c or c == '\n' then break end
        lex_next(L)
      end
    elseif ch == '/' and lex_peek(L,1) == '*' then
      lex_next(L); lex_next(L)
      while true do
        local c = lex_peek(L)
        if not c then return end
        if c == '*' and lex_peek(L,1) == '/' then
          lex_next(L); lex_next(L)
          break
        else
          lex_next(L)
        end
      end
    elseif ch == '#' then
      lex_next(L)
      while true do
        local c = lex_peek(L)
        if not c or c == '\n' then break end
        lex_next(L)
      end
    else
      break
    end
  end
end

-- read a string (supports " and ')
local function read_string(L)
  local quote = lex_next(L)
  local out = {}
  while true do
    local c = lex_peek(L)
    if not c then return nil, lex_error(L, "unterminated string") end
    c = lex_next(L)
    if c == quote then
      break
    elseif c == '\\' then
      local e = lex_next(L)
      if not e then return nil, lex_error(L, "unterminated escape") end
      if e == 'n' then out[#out+1] = '\n'
      elseif e == 'r' then out[#out+1] = '\r'
      elseif e == 't' then out[#out+1] = '\t'
      elseif e == 'b' then out[#out+1] = '\b'
      elseif e == 'f' then out[#out+1] = '\f'
      elseif e == 'u' then
        local hex = ""
        for i=1,4 do
          local h = lex_next(L)
          if not h or not h:match("[%da-fA-F]") then
            return nil, lex_error(L, "invalid \\u escape")
          end
          hex = hex .. h
        end
        local code = tonumber(hex, 16)
        if code <= 0x7f then
          out[#out+1] = string.char(code)
        elseif code <= 0x7ff then
          out[#out+1] = string.char(0xc0 + math.floor(code/0x40))
          out[#out+1] = string.char(0x80 + (code % 0x40))
        else
          out[#out+1] = string.char(0xe0 + math.floor(code/0x1000))
          out[#out+1] = string.char(0x80 + (math.floor(code/0x40) % 0x40))
          out[#out+1] = string.char(0x80 + (code % 0x40))
        end
      else
        out[#out+1] = e
      end
    else
      out[#out+1] = c
    end
  end
  return table.concat(out)
end

-- read an identifier (unquoted key or bareword)
local function read_identifier(L)
  local ch = lex_peek(L)
  if not ch then return nil, lex_error(L, "unexpected eof while reading identifier") end
  if not is_ident_start(ch) then
    return nil, lex_error(L, "invalid identifier start: " .. tostring(ch))
  end
  local out = {}
  out[#out+1] = lex_next(L)
  while true do
    local c = lex_peek(L)
    if not c or not is_ident_part(c) then break end
    out[#out+1] = lex_next(L)
  end
  return table.concat(out)
end

-- read bareword which could be true/false/null or a bare identifier
local function read_bareword(L)
  local out = {}
  while true do
    local c = lex_peek(L)
    if not c or not is_ident_part(c) then break end
    out[#out+1] = lex_next(L)
  end
  local s = table.concat(out)
  if s == "true" then return true end
  if s == "false" then return false end
  if s == "null" then return nil end
  if #s > 0 then return s end
  return nil, lex_error(L, "expected bareword")
end

-- forward declarations
local parse_value

-- parse array
local function parse_array(L)
  local arr = {}
  skip_ws_and_comments(L)
  if lex_peek(L) == ']' then lex_next(L); return arr end
  while true do
    skip_ws_and_comments(L)
    local v, err = parse_value(L)
    if not v and err then return nil, err end
    if v == nil then
      v = M._NULL
    end
    arr[#arr+1] = v
    skip_ws_and_comments(L)
    local c = lex_peek(L)
    if c == ',' then
      lex_next(L)
      skip_ws_and_comments(L)
      if lex_peek(L) == ']' then
        lex_next(L)
        break
      end
    elseif c == ']' then
      lex_next(L)
      break
    else
      return nil, lex_error(L, "expected ',' or ']' in array")
    end
  end
  return arr
end

-- Objects carry a metatable recording what a plain Lua table loses:
--   keys   key names in document order
--   conds  when/switch blocks in document order: {kind, selector, body, line}
-- Arrays have no metatable, which is also how the two are told apart.
local function new_object()
  return setmetatable({}, { keys = {}, conds = {} })
end

local function object_meta(v)
  if type(v) ~= "table" then return nil end
  local mt = getmetatable(v)
  if mt and mt.keys then return mt end
  return nil
end

local function set_key(obj, key, val)
  if obj[key] == nil then
    local keys = getmetatable(obj).keys
    keys[#keys+1] = key
  end
  obj[key] = val
end

-- Merge src into dst: arrays append, objects recurse, anything else overrides.
local function merge(dst, src)
  local smeta = object_meta(src)
  for _, key in ipairs(smeta.keys) do
    local d, s = dst[key], src[key]
    if object_meta(d) and object_meta(s) then
      merge(d, s)
    elseif type(d) == "table" and type(s) == "table" and d ~= M._NULL and s ~= M._NULL
           and not object_meta(d) and not object_meta(s) then
      local joined = {}
      for _, v in ipairs(d) do joined[#joined+1] = v end
      for _, v in ipairs(s) do joined[#joined+1] = v end
      dst[key] = joined
    else
      set_key(dst, key, s)
    end
  end
  local dconds = object_meta(dst).conds
  for _, c in ipairs(smeta.conds) do dconds[#dconds+1] = c end
end

local parse_object

-- parse one "key = value", "key { ... }" or "key name { ... }" entry into obj
-- returns "block" or "value", or nil and an error
local function parse_entry(L, obj)
  local key
  local c = lex_peek(L)
  if not c then return nil, lex_error(L, "unexpected eof in object") end
  local line = L.line
  local bare = false
  if c == '"' or c == "'" then
    local ks, err = read_string(L)
    if not ks then return nil, err end
    key = ks
  elseif is_ident_start(c) then
    local id, err = read_identifier(L)
    if not id then return nil, err end
    key = id
    bare = true
  elseif c == '/' then
    local out = {}
    while true do
      local cc = lex_peek(L)
      if not cc or cc:match("[%s:%,%]%}%{]") then break end
      out[#out+1] = lex_next(L)
    end
    key = table.concat(out)
  else
    return nil, lex_error(L, "invalid object key start: " .. tostring(c))
  end

  skip_ws_and_comments(L)
  local sep = lex_peek(L)

  -- UCL named keys: target "foo" { ... } is target { foo { ... } }
  local names = {}
  while sep and (sep == '"' or sep == "'" or is_ident_start(sep)) do
    local name, err
    if sep == '"' or sep == "'" then
      name, err = read_string(L)
    else
      name, err = read_identifier(L)
    end
    if not name then return nil, err end
    names[#names+1] = name
    skip_ws_and_comments(L)
    sep = lex_peek(L)
  end

  local conditional = bare and (key == "when" or key == "switch")
  if conditional and (#names ~= 1 or sep ~= '{') then
    return nil, lex_error(L, string.format('expected: %s "..." { ... }', key))
  end

  if sep == '{' then
    lex_next(L)  -- consume '{'
    local body, err = parse_object(L)
    if not body then return nil, err end
    if conditional then
      local conds = getmetatable(obj).conds
      conds[#conds+1] = { kind = key, selector = names[1], body = body, line = line }
      return "block"
    end
    for i = #names, 1, -1 do
      local outer = new_object()
      set_key(outer, names[i], body)
      body = outer
    end
    if object_meta(obj[key]) then
      merge(obj[key], body)
    else
      set_key(obj, key, body)
    end
    return "block"
  end

  if #names > 0 then
    return nil, lex_error(L, "expected '{' after \"" .. names[#names] .. "\"")
  end
  if sep ~= ':' and sep ~= '=' then
    return nil, lex_error(L, "expected ':', '=', or '{' after key '" .. key .. "'")
  end
  lex_next(L)
  skip_ws_and_comments(L)
  local val, err = parse_value(L)
  if err then return nil, err end
  if val == nil then val = M._NULL end
  set_key(obj, key, val)
  return "value"
end

-- parse object (the opening '{' has been consumed)
function parse_object(L)
  local obj = new_object()
  while true do
    skip_ws_and_comments(L)
    if lex_peek(L) == '}' then lex_next(L); return obj end
    local kind, err = parse_entry(L, obj)
    if not kind then return nil, err end
    skip_ws_and_comments(L)
    local c = lex_peek(L)
    if c == ',' or c == ';' then
      lex_next(L)
    elseif c ~= '}' and kind ~= "block" then
      return nil, lex_error(L, "expected ';', ',' or '}' in object")
    end
  end
end

M.new_object = new_object
M.object_meta = object_meta
M.set_key = set_key
M.merge = merge

-- parse value (number, string, object, array, bareword, boolean, null)
function parse_value(L)
  skip_ws_and_comments(L)
  local c = lex_peek(L)
  if not c then return nil, lex_error(L, "unexpected eof while parsing value") end
  if c == '{' then
    lex_next(L)
    return parse_object(L)
  elseif c == '[' then
    lex_next(L)
    return parse_array(L)
  elseif c == '"' or c == "'" then
    return read_string(L)
  elseif c == '-' or is_digit(c) then
    local tok = {}
    if lex_peek(L) == '+' or lex_peek(L) == '-' then
      tok[#tok+1] = lex_next(L)
    end
    while true do
      local ch = lex_peek(L)
      if not ch then break end
      if ch:match("[%d%.eE%+%-]") then
        tok[#tok+1] = lex_next(L)
      else break end
    end
    local s = table.concat(tok)
    local n = tonumber(s)
    if n == nil then return nil, lex_error(L, "invalid number: " .. tostring(s)) end
    return n
  else
    return read_bareword(L)
  end
end

-- sentinel for explicit UCL null
M._NULL = { __ucl_null = true }

-- parse string, returning (true, table) or (false, error)
function M.parse(str)
  if type(str) ~= "string" then return false, "expected string" end
  local L = lexer_new(str)
  skip_ws_and_comments(L)
  
  -- Check if we have content
  local c = lex_peek(L)
  if not c then return false, "empty input" end
  
  -- If it starts with '{' or '[', parse as single value
  if c == '{' or c == '[' then
    local ok, err = parse_value(L)
    if err then return false, err end
    skip_ws_and_comments(L)
    if lex_peek(L) then
      return false, lex_error(L, "trailing garbage")
    end
    return true, ok
  end
  
  -- Otherwise, parse as implicit root object (multiple top-level sections)
  -- This is "nginx-style" UCL where:
  --   project { }
  --   build { }
  -- is equivalent to:
  --   { project = { }, build = { } }
  
  local root = new_object()
  while true do
    skip_ws_and_comments(L)
    if not lex_peek(L) then break end  -- EOF
    local kind, err = parse_entry(L, root)
    if not kind then return false, err end
    skip_ws_and_comments(L)
    c = lex_peek(L)
    if c == ';' or c == ',' then
      lex_next(L)
    elseif c and kind ~= "block" then
      return false, lex_error(L, "expected ';' after value")
    end
  end

  return true, root
end

function M.parse_file(path)
  local f, err = io.open(path, "rb")
  if not f then return false, "open: "..tostring(err) end
  local s = f:read("*a")
  f:close()
  return M.parse(s)
end

return M
