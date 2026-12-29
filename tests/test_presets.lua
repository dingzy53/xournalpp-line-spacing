-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan

local config = require("config")
local presets = require("presets")

local function style(spacing)
  local s = config.defaultStyle("lined")
  s.spacing = spacing
  return s
end

return {
  { "builtins present and valid", function(T)
    T.ok(#presets.BUILTINS >= 5)
    for _, p in ipairs(presets.BUILTINS) do
      T.ok(config.validate(p.style), p.name)
    end
  end },
  { "put/get/save/reload", function(T)
    local dir = T.tmpdir()
    local store = presets.open(dir)
    T.ok(store:put("Mine 30pt", style(30), "pt"))
    T.ok(store:put("Mine mm", style(20), "mm"))
    local again = presets.open(dir)
    local p = again:get("Mine 30pt")
    T.ok(p, "preset reloaded")
    T.eq(p.style.spacing, 30); T.eq(p.unit, "pt")
    T.eq(#again:userPresets(), 2)
    T.eq(#again:list(), #presets.BUILTINS + 2)
  end },
  { "overwrite keeps order", function(T)
    local store = presets.open(T.tmpdir())
    store:put("A", style(20)); store:put("B", style(22)); store:put("A", style(26))
    local u = store:userPresets()
    T.eq(u[1].name, "A"); T.eq(u[1].style.spacing, 26); T.eq(#u, 2)
  end },
  { "builtin names are reserved", function(T)
    local store = presets.open(T.tmpdir())
    local ok, err = store:put(presets.BUILTINS[1].name, style(30))
    T.ok(not ok); T.ok(err:find("built%-in"), err)
  end },
  { "invalid style rejected", function(T)
    local store = presets.open(T.tmpdir())
    T.ok(not store:put("bad", style(1)))
    T.ok(not store:put("   ", style(30)))
  end },
  { "remove, default, and unit persistence", function(T)
    local dir = T.tmpdir()
    local store = presets.open(dir)
    T.eq(store:getUnit(), "pt")
    T.ok(store:setUnit("mm"))
    T.ok(not store:setUnit("cm"))
    store:put("A", style(20)); store:put("B", style(22))
    T.ok(store:setDefault("A"))
    T.eq(store:getDefault().name, "A")
    T.ok(store:remove("A"))
    T.eq(store:getDefault().name, presets.BUILTINS[1].name)
    T.ok(not store:remove("nope"))
    local reloaded = presets.open(dir)
    T.eq(#reloaded:userPresets(), 1)
    T.eq(reloaded:getUnit(), "mm")
  end },
  { "corrupted file is backed up", function(T)
    local dir = T.tmpdir()
    local f = io.open(dir .. "/presets.lua", "w"); f:write("return {{{ nope"); f:close()
    local store, warning = presets.open(dir)
    T.ok(warning and warning:find("unreadable"), tostring(warning))
    T.eq(#store:userPresets(), 0)
    T.ok(io.open(dir .. "/presets.lua", "r") == nil, "original moved away")
  end },
  { "code in a presets file is rejected", function(T)
    local dir = T.tmpdir()
    local marker = dir .. "/pwned"
    local f = io.open(dir .. "/presets.lua", "w")
    f:write("os.execute('touch " .. marker .. "') return { presets = {} }")
    f:close()
    local _, warning = presets.open(dir)
    T.ok(warning, "load must fail without os")
    T.ok(io.open(marker, "r") == nil, "code in presets file must not run")
  end },
  { "invalid entries dropped with warning", function(T)
    local dir = T.tmpdir()
    local f = io.open(dir .. "/presets.lua", "w")
    f:write([[return { presets = {
      { name = "ok", unit = "mm", style = { format = "ruled", spacing = 20, lineWidth = 0.5 } },
      { name = "bad", style = { format = "ruled", spacing = -1, lineWidth = 0.5 } },
      { name = "ok", style = { format = "ruled", spacing = 30, lineWidth = 0.5 } },
      "junk",
    } }]])
    f:close()
    local store, warning = presets.open(dir)
    T.eq(#store:userPresets(), 1)
    T.ok(warning and warning:find("3 invalid"), tostring(warning))
  end },
  { "serialize is loadable and stable", function(T)
    local data = { presets = { { name = "q\"uote\n", unit = "pt", style = style(24.25) } } }
    local text = presets.encode(data)
    T.eq(text, presets.encode(presets.decode(text)))
    T.eq(presets.decode(text).presets[1].name, "q\"uote\n")
  end },
  { "suggestName avoids clashes", function(T)
    local store = presets.open(T.tmpdir())
    local n1 = store:suggestName(style(28), "pt")
    T.eq(n1, "Ruled 28 pt")
    store:put(n1, style(28))
    T.eq(store:suggestName(style(28), "pt"), "Ruled 28 pt (2)")
  end },
  { "findMatching locates built-in and user presets", function(T)
    local store = presets.open(T.tmpdir())
    T.eq(store:findMatching(config.defaultStyle("lined")).name, "Default (24 pt)")
    local fmt, cfg = config.fromStyle(store:get("College ruled (7.1 mm)").style)
    T.eq(store:findMatching(config.toStyle(fmt, cfg)).name, "College ruled (7.1 mm)")
    store:put("Mine", style(30), "pt")
    T.eq(store:findMatching(style(30)).name, "Mine")
    T.eq(store:findMatching(style(19)), nil)
  end },

  { "only preset data is accepted, even with no global functions", function(T)
    T.eq(presets.decode("local data = { presets = {} }; return data"), nil)
    T.eq(presets.decode("return { presets = (function() return {} end)() }"), nil)
    T.eq(presets.decode("return { presets = {}, text = ('a'):rep(20) }"), nil)
    local name = "雪 ' \\ \" -- end, while true do end \n \0012"
    local text = presets.encode({presets = {{name = name, style = style(24.25), unit = "mm"}}})
    T.eq(presets.decode(text).presets[1].name, name)
    T.eq(presets.decode((text:gsub("\n", "\r\n"))).presets[1].name, name)
    T.eq(presets.decode("return " .. ("{"):rep(100) .. ("}"):rep(100)), nil)
    T.eq(presets.decode("-- comment\nreturn { ['presets'] = {}; unit = 'mm' }").unit, "mm")
  end },

  { "a failed close cannot replace the saved presets", function(T)
    local store = presets.open(T.tmpdir())
    T.ok(store:put("Keep", style(25)))
    local old, open = T.readFile(store.path), io.open
    io.open = function(path, mode)
      if mode ~= "w" then return open(path, mode) end
      local f = assert(open(path, mode))
      return {
        write = function() return f:write("partial") end,
        close = function() f:close(); return nil, "disk full" end,
      }
    end
    local ok, err = store:put("Lost", style(18))
    io.open = open
    T.eq(ok, false)
    T.eq(err, "disk full")
    T.eq(T.readFile(store.path), old)
  end },

  { "preset saves leave other temporary files alone", function(T)
    local store = presets.open(T.tmpdir())
    local tmp = store.path .. ".tmp"
    local f = assert(io.open(tmp, "w"))
    f:write("other data")
    f:close()
    T.ok(store:put("New", style(23)))
    T.eq(T.readFile(tmp), "other data")
  end },

  { "failed rename removes only the new temporary file", function(T)
    local store = presets.open(T.tmpdir())
    local rename, tmp = os.rename
    os.rename = function(from, to)
      if to ~= store.path then return rename(from, to) end
      tmp = from
      return nil, "locked"
    end
    local ok, err = store:put("New", style(23))
    os.rename = rename
    T.eq(ok, false)
    T.eq(err, "locked")
    T.ok(tmp and not io.open(tmp, "r"))
  end },

  { "failed persistence leaves the last saved presets and preferences intact", function(T)
    local store = presets.open(T.tmpdir())
    T.ok(store:put("First", style(30)))
    T.ok(store:setDefault("First"))
    local saved = presets.encode(store.data)
    store.save = function() return false, "read only" end
    T.ok(not store:put("First", style(12)))
    T.eq(presets.encode(store.data), saved)
    T.ok(not store:put("Other", style(15)))
    T.eq(presets.encode(store.data), saved)
    T.ok(not store:setDefault(nil))
    T.eq(presets.encode(store.data), saved)
    T.ok(not store:setUnit("mm"))
    T.eq(presets.encode(store.data), saved)
    T.ok(not store:remove("First"))
    T.eq(presets.encode(store.data), saved)
  end },

  { "two damaged preset files in one second get distinct backups", function(T)
    local dir = T.tmpdir()
    local path = dir .. "/presets.lua"
    local date = os.date
    os.date = function() return "20260203-040506" end
    local function damage(text)
      local f = assert(io.open(path, "w"))
      f:write(text)
      f:close()
      local _, warning = presets.open(dir)
      return warning:match("Moved to (.*)$")
    end
    local first, second = damage("bad one"), damage("bad two")
    os.date = date
    T.ok(first and second and first ~= second)
    T.eq(T.readFile(first), "bad one")
    T.eq(T.readFile(second), "bad two")
  end },

  { "a failed backup keeps the damaged file and disables overwrites", function(T)
    local dir = T.tmpdir()
    local path = dir .. "/presets.lua"
    local f = assert(io.open(path, "w"))
    f:write("recover me")
    f:close()
    local rename = os.rename
    os.rename = function() return nil, "locked" end
    local store, warning = presets.open(dir)
    os.rename = rename
    T.ok(warning and warning:find("locked"), tostring(warning))
    T.ok(not store:put("New", style(23)))
    T.eq(T.readFile(path), "recover me")
  end },

  { "a read error cannot be mistaken for an empty store", function(T)
    local dir = T.tmpdir()
    local original = presets.open(dir)
    T.ok(original:put("Old", style(23)))
    local open = io.open
    io.open = function() return nil, "access denied", 13 end
    local store, warning = presets.open(dir)
    io.open = open
    T.ok(warning and warning:find("access denied"), tostring(warning))
    T.ok(not store:setUnit("mm"))
    T.ok(presets.open(dir):get("Old"))
  end },

  { "a directory in place of the presets file is never moved", function(T)
    local dir = T.tmpdir()
    local path = dir .. "/presets.lua"
    assert(os.execute("mkdir '" .. path .. "'"))
    local f = assert(io.open(path .. "/file", "w"))
    f:write("keep")
    f:close()
    local store, warning = presets.open(dir)
    T.ok(warning)
    T.ok(not store:setUnit("mm"))
    T.eq(T.readFile(path .. "/file"), "keep")
  end },

  { "decimal commas never split a preset number or a page setting", function(T)
    local saved = os.setlocale(nil, "numeric")
    local data = { presets = { { name = "A,B", unit = "pt", style = style(23.25) } } }
    local plain = presets.encode(data)
    if not (os.setlocale("de_DE.UTF-8", "numeric") or os.setlocale("fr_FR.UTF-8", "numeric")) then return end
    local ok, err = pcall(function()
      local encoded = presets.encode(data)
      T.eq(encoded, plain)
      local restored = presets.decode(plain).presets[1]
      T.eq(restored.name, "A,B")
      T.eq(restored.style.spacing, 23.25)
      local _, cfg = config.fromStyle(restored.style)
      T.eq(cfg, "r1=23.25")
      T.eq(require("units").format(14, "pt"), "14 pt")
    end)
    os.setlocale(saved, "numeric")
    T.ok(ok, err)
  end },

  { "invalid extra fields cannot break matching or inject page settings", function(T)
    local valid = style(24)
    valid.extra = { { "future=option", "value" } }
    local entries = { { name = "valid", style = valid } }
    for i, extra in ipairs({ { false }, { { "k" } }, { { false, true } },
        { { "key", "v,r1=9" } }, { { "key,other", "v" } }, "wrong type" }) do
      local s = style(24)
      s.extra = extra
      entries[#entries + 1] = { name = "invalid " .. i, style = s }
    end
    local badSide = style(24)
    badSide.marginSide = {}
    entries[#entries + 1] = { name = "invalid side", style = badSide }
    local badMargin = config.defaultStyle("ruled")
    badMargin.margin = "not a number"
    entries[#entries + 1] = { name = "invalid margin", style = badMargin }
    local store = presets.open(nil)
    store.data = assert(presets.decode(presets.encode({ presets = entries })))
    T.eq(store:findMatching(style(19)), nil)
    T.eq(#store:userPresets(), 1)
    T.eq(store:findMatching(valid).name, "valid")
    T.eq(store.data.dropped, #entries - 1)
  end },
}
