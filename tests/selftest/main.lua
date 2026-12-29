-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan
--
-- In-app self test. Runs inside a real Xournal++ against the real `app` API.
-- Environment (set by scripts/selftest.sh):
--   LS_PLUGIN_DIR  path to the LineSpacing plugin folder
--   LS_DOC         a writable copy of tests/fixtures/spacing.xopp
--   LS_OUT         results file
local pluginDir = assert(os.getenv("LS_PLUGIN_DIR"), "LS_PLUGIN_DIR not set")
package.path = pluginDir .. "/?.lua;" .. package.path

local out = assert(io.open(assert(os.getenv("LS_OUT")), "w"))
local failures = 0
local function log(s) out:write(s, "\n"); out:flush() end
local function check(cond, msg)
  log((cond and "ok   " or "FAIL ") .. msg)
  if not cond then failures = failures + 1 end
end

local function steps()
  local apply = require("apply")
  local config = require("config")

  check(app.openFile(os.getenv("LS_DOC"), 1, true), "openFile fixture")
  local snap = apply.snapshot(app)
  check(snap.count == 4, "fixture has 4 pages (got " .. snap.count .. ")")
  check(snap.pages[1].config == "r1=16", "page 1 config read back: " .. snap.pages[1].config)
  coroutine.yield()

  -- 1. config argument honoured on current page
  local s = config.defaultStyle("lined"); s.spacing = 30
  local r = apply.applyStyle(app, s, "current")
  check(r and r.changed == 1, "applyStyle current")
  check(apply.verifyCurrent(app, "lined", "r1=30"), "config argument honoured by this Xournal++ build")
  coroutine.yield()

  -- 2. all pages, restoring the current page
  app.setCurrentPage(2)
  coroutine.yield()
  check(apply.currentPage(app).index == 2, "setCurrentPage(2) takes effect synchronously")
  s.spacing = 22
  r = apply.applyStyle(app, s, "all")
  snap = apply.snapshot(app)
  local allOk = true
  for i, p in ipairs(snap.pages) do
    if p.format ~= "lined" or p.config ~= "r1=22" then
      allOk = false
      log("     page " .. i .. ": " .. p.format .. " " .. p.config)
    end
  end
  check(allOk, "applyStyle all pages -> r1=22 everywhere")
  check(snap.current == 2, "current page restored to 2 (got " .. snap.current .. ")")
  coroutine.yield()

  -- 3. plugin entry points loaded into this state (same code as the real plugin)
  dofile(pluginDir .. "/main.lua")
  lineSpacingStep(1)
  check(apply.currentPage(app).config == "r1=24", "Looser (+2 pt): " .. apply.currentPage(app).config)
  lineSpacingStep(-1); lineSpacingStep(-1)
  check(apply.currentPage(app).config == "r1=20", "Tighter twice: " .. apply.currentPage(app).config)
  lineSpacingApplyDefault()
  check(apply.currentPage(app).config == "r1=24", "Apply default preset: " .. apply.currentPage(app).config)
  coroutine.yield()

  -- 4. GTK dialog inside the host
  local gtk, err = require("ui.gtk").load()
  check(gtk ~= nil, "GTK bindings load inside Xournal++ (" .. tostring(gtk and gtk.binding or err) .. ")")
  if gtk then
    local presets = require("presets")
    local dir = os.getenv("LS_OUT") .. ".plugin's presets"
    assert(gtk.GLib.mkdir_with_parents(dir, 448) == 0, "cannot create test settings folder")
    local store = presets.open(dir, app.glib_rename)
    check(store:setUnit("in"), "write initial presets with host rename")
    local d = require("ui.dialog").open({
      app = app, gtk = gtk, store = store,
      notify = function(m) log("     notify: " .. m) end,
    })
    coroutine.yield()
    d.widgets.unitCombo.active_id = "mm"
    d.widgets.spacingSpin.value = 10
    d.widgets.applyBtn:clicked()
    coroutine.yield()
    check(apply.currentPage(app).config == "r1=28.3465", "dialog Apply in mm: " .. apply.currentPage(app).config)
    -- Changing spin without Apply + closing does not alter the page
    d.widgets.spacingSpin.value = 15
    d.close()
    coroutine.yield()
    check(apply.currentPage(app).config == "r1=28.3465", "close without Apply leaves page unchanged")
    -- Reopening remembers persisted unit "mm"
    d = require("ui.dialog").open({
      app = app, gtk = gtk, store = presets.open(dir),
      notify = function(m) log("     notify: " .. m) end,
    })
    coroutine.yield()
    check(d.widgets.unitCombo.active_id == "mm", "persisted unit reloaded: " .. tostring(d.widgets.unitCombo.active_id))
    d.close()
    coroutine.yield()
    -- open/close repeatedly
    for _ = 1, 5 do
      local dd = require("ui.dialog").open({ app = app, gtk = gtk, store = presets.open(dir), notify = log })
      coroutine.yield()
      dd.close()
    end
    check(true, "dialog opened/closed 5x without crash")
  end

  -- 5. persist
  app.activateAction("save")
  -- Saving is asynchronous. While the title still has the modified marker,
  -- Xournal++ can ignore the following new-file action.
  for _ = 1, 20 do
    coroutine.yield("wait")
    local saving = false
    if gtk then
      for _, w in ipairs(gtk.Gtk.Window.list_toplevels()) do
        if w.visible and gtk.Gtk.ApplicationWindow:is_type_of(w) and (w.title or ""):sub(1, 1) == "*" then
          saving = true
        end
      end
    end
    if not saving then break end
  end

  -- 6. new document with a style (saved doc -> no prompt -> synchronous)
  local g = require("ui.gtk").load()
  local newResult
  local ns = config.defaultStyle("lined"); ns.spacing = 28; ns.marginSide = "right"
  apply.newDocument(app, ns, g and function(fn, ms) g.GLib.timeout_add(g.GLib.PRIORITY_DEFAULT, ms, fn) end,
    function(ok, msg) newResult = { ok, msg } end)
  for _ = 1, 20 do
    if newResult then break end
    coroutine.yield("wait")
  end
  local np = apply.snapshot(app)
  check(newResult and newResult[1], "newDocument reported success: " .. tostring(newResult and newResult[2]))
  check(np.count == 1 and np.pages[1].config == "r1=28,m1=-72", "new document page 1: " .. tostring(np.pages[1] and np.pages[1].config))
  if gtk and newResult and newResult[1] then
    -- The unsaved page is unannotated, but already has a custom background.
    lineSpacingNewDocument()
    coroutine.yield("wait")
    local cancelled = false
    for _, w in ipairs(gtk.Gtk.Window.list_toplevels()) do
      if w.visible and w.modal and gtk.Gtk.Dialog:is_type_of(w) then
        w:response(gtk.Gtk.ResponseType.CANCEL)
        cancelled = true
      end
    end
    for _ = 1, 5 do coroutine.yield("wait") end
    check(cancelled and apply.currentPage(app).config == "r1=28,m1=-72",
      "cancelling New preserves the unsaved page background")
  end
  app.activateAction("new-page-after")
  coroutine.yield()
  np = apply.snapshot(app)
  check(np.count == 2 and np.pages[2].config == "r1=28,m1=-72", "inserted page copies spacing: " .. tostring(np.pages[2] and np.pages[2].config))

  -- discard the unsaved new document without a prompt so quitting stays non-interactive
  app.openFile(os.getenv("LS_DOC"), 1, true)
  coroutine.yield()

  -- 7. quit with the dialog still open (must not crash; checked via exit code by the script)
  if gtk then
    require("ui.dialog").open({ app = app, gtk = gtk, store = require("presets").open(nil), notify = log })
    coroutine.yield()
  end
  log("DONE failures=" .. failures)
end

local co = coroutine.create(steps)

local function tick()
  local ok, res = coroutine.resume(co)
  if not ok then
    log("FAIL error: " .. tostring(res))
    log("DONE failures=" .. (failures + 1))
    out:close()
    app.activateAction("quit")
    return
  end
  if coroutine.status(co) == "dead" then
    out:close()
    app.activateAction("quit")
    return
  end
  return res
end

function initUi()
  local okLgi, lgi = pcall(require, "lgi")
  if not okLgi then okLgi, lgi = pcall(require, "LuaGObject") end
  if not okLgi then
    log("FAIL selftest needs lgi to schedule steps: " .. tostring(lgi))
    log("DONE failures=1")
    out:close()
    return
  end
  local GLib = lgi.GLib
  -- Run one step per main-loop tick so Xournal++ can process page changes and redraws.
  GLib.timeout_add(GLib.PRIORITY_DEFAULT, 1500, function()
    local function loop()
      local res = tick()
      if coroutine.status(co) ~= "dead" then
        GLib.timeout_add(GLib.PRIORITY_DEFAULT, res == "wait" and 500 or 100, function() loop() return false end)
      end
    end
    loop()
    return false
  end)
end
