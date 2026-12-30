-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan
--
-- Locate GTK 3 bindings for Lua.
--   Fedora/Debian packages: lua-lgi        -> require("lgi")
--   Flathub Xournal++:      LuaGObject     -> require("LuaGObject")  (lgi fork)
-- Returns { lgi, Gtk, Gdk, GLib } or nil + reason. The result is cached.
local M = {}

local cached, cachedErr

local function try(modname)
  local ok, binding = pcall(function()
    local lgi = require(modname)
    local Gtk = assert(lgi.require("Gtk", "3.0"))
    local Gdk = assert(lgi.require("Gdk", "3.0"))
    return { lgi = lgi, Gtk = Gtk, Gdk = Gdk, GLib = assert(lgi.GLib), binding = modname }
  end)
  if not ok then return nil, modname .. ": " .. tostring(binding):match("^[^\n]*") end
  return binding
end

function M.load()
  if cached ~= nil or cachedErr ~= nil then return cached, cachedErr end
  local errs = {}
  for _, name in ipairs({ "lgi", "LuaGObject" }) do
    local b, err = try(name)
    if b then
      cached = b
      return cached
    end
    errs[#errs + 1] = err
  end
  cachedErr = table.concat(errs, "; ")
  return nil, cachedErr
end

return M
