-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan
--
-- Named presets ("templates") of background styles, persisted as a Lua table literal.
--
-- Read only the literals written by serialize. Writes use a temp file + rename.
local config = require("config")
local units = require("units")

local M = {}

M.VERSION = 1
M.FILE_NAME = "presets.lua"

local function builtin(name, format, spacingPt, unit, extra)
  local style = config.defaultStyle(format)
  style.spacing = spacingPt
  for k, v in pairs(extra or {}) do style[k] = v end
  return { name = name, style = style, unit = unit, builtin = true }
end

-- Always available, never written to disk.
M.BUILTINS = {
  builtin("Default (24 pt)", "lined", 24.0, "pt"),
  builtin("Narrow (20 pt)", "lined", 20.0, "pt"),
  builtin("Large (32 pt)", "lined", 32.0, "pt"),
  builtin("College ruled (7.1 mm)", "lined", units.toPt(7.1, "mm"), "mm",
    { margin = units.toPt(32, "mm") }),
  builtin("Wide ruled (8.7 mm)", "lined", units.toPt(8.7, "mm"), "mm",
    { margin = units.toPt(32, "mm") }),
  builtin("Graph 5 mm", "graph", units.toPt(5, "mm"), "mm"),
  builtin("Dotted 5 mm", "dotted", units.toPt(5, "mm"), "mm"),
}

local function isBuiltinName(name)
  for _, p in ipairs(M.BUILTINS) do
    if p.name == name then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- Serialisation
---------------------------------------------------------------------------

local function serialize(v, indent)
  indent = indent or ""
  local t = type(v)
  if t == "string" then
    return string.format("%q", v)
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "0" end
    if math.type(v) == "integer" then return tostring(v) end
    return (string.format("%.17g", v):gsub(",", "."))
  elseif t == "boolean" then
    return tostring(v)
  elseif t == "table" then
    local inner = indent .. "  "
    local parts = {}
    -- array part
    for i = 1, #v do
      parts[#parts + 1] = inner .. serialize(v[i], inner)
    end
    -- hash part, sorted for stable diffs
    local keys = {}
    for k in pairs(v) do
      if not (math.type(k) == "integer" and k >= 1 and k <= #v) then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(keys) do
      local key
      if type(k) == "string" and k:match("^[%a_][%w_]*$") then
        key = k
      else
        key = "[" .. serialize(k) .. "]"
      end
      parts[#parts + 1] = inner .. key .. " = " .. serialize(v[k], inner)
    end
    if #parts == 0 then return "{}" end
    return "{\n" .. table.concat(parts, ",\n") .. ",\n" .. indent .. "}"
  end
  return "nil"
end
M.serialize = serialize

local function sanitizePreset(p)
  if type(p) ~= "table" or type(p.name) ~= "string" or p.name == "" then return nil end
  if type(p.style) ~= "table" then return nil end
  local style = config.copy(p.style)
  style.extra = type(style.extra) == "table" and style.extra or {}
  style.sourceFormat = nil
  if not config.validate(style) then return nil end
  local unit = units.PT_PER[p.unit] and p.unit or "pt"
  return { name = p.name, style = style, unit = unit }
end

-- Even an empty Lua environment allows loops and function calls. Parse the
-- generated subset directly, including %q escapes, without executing the file.
local function parseData(text)
  local pos = 1
  local function take(pattern)
    local first, last = text:find("^" .. pattern, pos)
    if first then
      pos = last + 1
      return text:sub(first, last)
    end
  end
  local function skip()
    repeat take("%s*") until not take("%-%-[^\r\n]*")
  end
  local escapes = { a = "\a", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
    v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["\n"] = "\n" }
  local function quoted(quote)
    local parts = {}
    while true do
      parts[#parts + 1] = take("[^" .. quote .. "\\\r\n]*")
      if take(quote) then return table.concat(parts) end
      assert(take("\\"), "unterminated string")
      local digits = take("%d%d?%d?")
      if digits then
        parts[#parts + 1] = string.char(tonumber(digits))
      elseif take("\r\n?") then
        parts[#parts + 1] = "\n"
      else
        parts[#parts + 1] = assert(escapes[take(".")], "invalid string escape")
      end
    end
  end
  local function value(depth)
    assert(depth < 32, "preset nesting too deep")
    skip()
    local quote = take("['\"]")
    if quote then return quoted(quote) end
    if take("true") then return true end
    if take("false") then return false end
    if not take("{") then
      return assert(tonumber(take("[+%-%d.eE]+") or ""), "expected a preset value")
    end
    local result, index = {}, 1
    skip()
    while not take("}") do
      local key = take("[%a_][%w_]*%s*=")
      if key then
        key = key:match("^[%w_]+")
      elseif take("%[") then
        key = value(depth + 1)
        skip()
        assert(take("%]%s*="), "expected ] =")
      else
        key, index = index, index + 1
      end
      result[key] = value(depth + 1)
      skip()
      if take("}") then break end
      assert(take("[,;]"), "expected a field separator")
      skip()
    end
    return result
  end
  skip()
  assert(take("return"), "expected return")
  local data = value(1)
  skip()
  if take(";") then skip() end
  assert(pos > #text, "unexpected text after presets")
  return data
end

--- Parse file text. Returns data table or nil, err.
function M.decode(text)
  local ok, data = pcall(parseData, text)
  if not ok then return nil, data end
  if type(data) ~= "table" or type(data.presets) ~= "table" then
    return nil, "presets file has no 'presets' table"
  end
  local out = { version = M.VERSION, unit = "pt", presets = {}, default = nil, dropped = 0 }
  if units.PT_PER[data.unit] then out.unit = data.unit end
  local seen = {}
  for _, p in ipairs(data.presets) do
    local clean = sanitizePreset(p)
    if clean and not seen[clean.name] and not isBuiltinName(clean.name) then
      out.presets[#out.presets + 1] = clean
      seen[clean.name] = true
    else
      out.dropped = out.dropped + 1
    end
  end
  if type(data.default) == "string" then out.default = data.default end
  return out
end

function M.encode(data)
  local plain = {
    version = M.VERSION,
    unit = units.PT_PER[data.unit] and data.unit or "pt",
    default = data.default,
    presets = {},
  }
  for _, p in ipairs(data.presets) do
    plain.presets[#plain.presets + 1] = { name = p.name, style = p.style, unit = p.unit }
  end
  return "-- Line Spacing plugin presets. Generated file; edit with care.\nreturn "
    .. serialize(plain) .. "\n"
end

---------------------------------------------------------------------------
-- Store
---------------------------------------------------------------------------

local Store = {}
Store.__index = Store

-- Keep the file beside the destination for atomic rename, with a different
-- name for each writer. POSIX tmpname also creates a placeholder.
local function uniquePath(base)
  local ok, token = pcall(os.tmpname)
  if not ok then return nil, token end
  if package.config:sub(1, 1) == "/" then os.remove(token) end
  return base .. "-" .. token:match("[^/\\]+$")
end

--- Open (or create) the preset store in directory `dir`.
-- Returns store, warning. A failed read or backup leaves the store read-only.
function M.open(dir, replace)
  local self = setmetatable({
    path = dir and (dir .. "/" .. M.FILE_NAME) or nil,
    replace = replace, -- Xournal++ can replace an existing target on Windows.
    data = { version = M.VERSION, unit = "pt", presets = {} },
  }, Store)
  local warning = self:load()
  return self, warning
end

function Store:load()
  if not self.path then return nil end
  self.saveError = nil
  local function protect(message)
    self.saveError = message .. ". Preset changes cannot be saved."
    return self.saveError
  end
  local f, err, code = io.open(self.path, "r")
  if not f then
    if code == 2 then return nil end -- ENOENT on first run
    return protect("Could not open presets: " .. tostring(err))
  end
  local text, readErr = f:read("a")
  f:close()
  if not text then return protect("Could not read presets: " .. tostring(readErr)) end
  local data, err = M.decode(text)
  if not data then
    local backup, reason = uniquePath(self.path .. ".bak-" .. os.date("%Y%m%d-%H%M%S"))
    if not backup then return protect("Could not create preset backup: " .. tostring(reason)) end
    local moved, moveErr = os.rename(self.path, backup)
    if not moved then return protect("Could not back up presets: " .. tostring(moveErr)) end
    self.data = { version = M.VERSION, unit = "pt", presets = {} }
    return "Presets file was unreadable (" .. tostring(err) .. "). Moved to " .. backup
  end
  self.data = data
  if data.dropped > 0 then
    return string.format("%d invalid preset(s) were ignored.", data.dropped)
  end
  return nil
end

function Store:save(data)
  if self.saveError then return false, self.saveError end
  data = data or self.data
  if not self.path then self.data = data; return true end
  local tmp, reason = uniquePath(self.path .. ".tmp")
  if not tmp then return false, reason end
  local f, err = io.open(tmp, "w")
  if not f then return false, err end
  local written, werr = f:write(M.encode(data))
  local closed, cerr = f:close()
  if not written or not closed then
    os.remove(tmp)
    return false, werr or cerr
  end
  local rok, rerr = (self.replace or os.rename)(tmp, self.path)
  if not rok then
    os.remove(tmp)
    return false, rerr
  end
  self.data = data
  return true
end

--- Built-ins first, then user presets in insertion order.
function Store:list()
  local all = {}
  for _, p in ipairs(M.BUILTINS) do all[#all + 1] = p end
  for _, p in ipairs(self.data.presets) do all[#all + 1] = p end
  return all
end

function Store:userPresets()
  return self.data.presets
end

function Store:get(name)
  for _, p in ipairs(self:list()) do
    if p.name == name then return p end
  end
  return nil
end

local function indexOf(list, name)
  for i, p in ipairs(list) do
    if p.name == name then return i end
  end
  return nil
end

--- Insert or overwrite a user preset. Returns true or false, err.
function Store:put(name, style, unit)
  if type(name) ~= "string" then return false, "Preset name is required" end
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then return false, "Preset name is required" end
  if isBuiltinName(name) then return false, "\"" .. name .. "\" is a built-in preset; choose another name" end
  local ok, err = config.validate(style)
  if not ok then return false, err end
  local clean = config.copy(style)
  clean.sourceFormat = nil
  local p = { name = name, style = clean, unit = units.PT_PER[unit] and unit or "pt" }
  local data = config.copy(self.data)
  local i = indexOf(data.presets, name)
  data.presets[i or #data.presets + 1] = p
  return self:save(data)
end

function Store:remove(name)
  local i = indexOf(self.data.presets, name)
  if not i then return false, "No user preset named \"" .. tostring(name) .. "\"" end
  local data = config.copy(self.data)
  table.remove(data.presets, i)
  if data.default == name then data.default = nil end
  return self:save(data)
end

function Store:getUnit()
  return units.PT_PER[self.data.unit] and self.data.unit or "pt"
end

function Store:setUnit(unit)
  if not units.PT_PER[unit] then return false, "Unknown unit" end
  if self.data.unit == unit then return true end
  local data = config.copy(self.data)
  data.unit = unit
  return self:save(data)
end

function Store:setDefault(name)
  if name ~= nil and not self:get(name) then return false, "Unknown preset" end
  local data = config.copy(self.data)
  data.default = name
  return self:save(data)
end

function Store:getDefault()
  return (self.data.default and self:get(self.data.default)) or M.BUILTINS[1]
end

--- Return the first preset whose serialized background matches `style`, or nil.
function Store:findMatching(style)
  if not config.isSupported(style and style.format) then return nil end
  local fmt, cfg = config.fromStyle(style)
  for _, p in ipairs(self:list()) do
    local pFmt, pCfg = config.fromStyle(p.style)
    if pFmt == fmt and pCfg == cfg then return p end
  end
  return nil
end

--- Suggest an unused name like "Lined 28 pt", "Lined 28 pt (2)".
function Store:suggestName(style, unit)
  local base = config.LABELS[style.format]:gsub(" %+ margin line", "") .. " " .. units.format(style.spacing, unit or "pt")
  local name, n = base, 1
  while self:get(name) do
    n = n + 1
    name = string.format("%s (%d)", base, n)
  end
  return name
end

M.isBuiltinName = isBuiltinName

return M
