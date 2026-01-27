-- lib/ucl.lua
-- UCL (Universal Configuration Language) parser for Lua 5.1+
-- Supports: objects { }, arrays [ ], strings, numbers, booleans, null
-- Comments: // single-line, /* ... */ block, # hash-style
-- Unquoted keys and barewords supported. Trailing commas allowed.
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

-- parse object
local function parse_object(L)
  local obj = {}
  skip_ws_and_comments(L)
  if lex_peek(L) == '}' then lex_next(L); return obj end
  while true do
    skip_ws_and_comments(L)
    local key
    local c = lex_peek(L)
    if not c then return nil, lex_error(L, "unexpected eof in object") end
    if c == '"' or c == "'" then
      local ks, err = read_string(L)
      if not ks then return nil, err end
      key = ks
    elseif is_ident_start(c) or c == '/' or c == '-' then
      if c == '/' then
        local out = {}
        while true do
          local cc = lex_peek(L)
          if not cc or cc:match("[%s:%,%]%}%{]") then break end
          out[#out+1] = lex_next(L)
        end
        key = table.concat(out)
      else
        local id, err = read_identifier(L)
        if not id then return nil, err end
        key = id
      end
    else
      return nil, lex_error(L, "invalid object key start: " .. tostring(c))
    end

    skip_ws_and_comments(L)
    local sep = lex_peek(L)
    
    -- Check for block syntax: key { ... } without = or :
    if sep == '{' then
      lex_next(L)  -- consume '{'
      local nested_obj, err = parse_object(L)
      if not nested_obj then return nil, err end
      obj[key] = nested_obj
    else
      -- Traditional key-value with separator
      if sep == ':' or sep == '=' then
        lex_next(L)
      else
        return nil, lex_error(L, "expected ':', '=', or '{' after key")
      end

      skip_ws_and_comments(L)
      local val, err = parse_value(L)
      if err then return nil, err end
      if val == nil then
        obj[key] = M._NULL
      else
        obj[key] = val
      end
    end

    skip_ws_and_comments(L)
    local c2 = lex_peek(L)
    if c2 == ',' or c2 == ';' then
      lex_next(L)
      skip_ws_and_comments(L)
      if lex_peek(L) == '}' then
        lex_next(L)
        break
      end
    elseif c2 == '}' then
      lex_next(L)
      break
    else
      return nil, lex_error(L, "expected ',' or '}' in object")
    end
  end
  return obj
end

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
  
  local root = {}
  
  while true do
    skip_ws_and_comments(L)
    if not lex_peek(L) then break end  -- EOF
    
    -- Expect: identifier { }
    local key, err = read_identifier(L)
    if not key then
      return false, err
    end
    
    skip_ws_and_comments(L)
    if lex_peek(L) ~= '{' then
      return false, lex_error(L, "expected '{' after section name '" .. key .. "'")
    end
    
    lex_next(L)  -- consume '{'
    local value, err = parse_object(L)
    if not value then
      return false, err
    end
    
    root[key] = value
    
    skip_ws_and_comments(L)
    -- Optional semicolon after section
    if lex_peek(L) == ';' then
      lex_next(L)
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
