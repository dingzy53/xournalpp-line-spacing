-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan
--
-- Applying styles to pages through the Xournal++ Lua API.
--
-- Every function takes `app` explicitly so it can be unit-tested with a fake.
-- API facts (xournalpp v1.3.7, src/core/plugin/luapi_application.h):
--   * app.getDocumentStructure(): pages[i].pageTypeFormat / pageTypeConfig /
--     pageWidth / pageHeight, currentPage (all 1-based)
--   * pageTypeFormat for PDF/image pages is ":pdf" / ":image"
--   * app.setCurrentPage(n) is 1-based and clamped
--   * app.changeCurrentPageBackground(format, config) - 2nd arg undocumented in
--     luapi_application.def.lua, but read with luaL_optstring since <= 1.3.7.
--     Each call is one undo step.
local config = require("config")

local M = {}

local function isMac()
  if package.config:sub(1, 1) ~= "/" then return false end
  local f = io.open("/System/Library/CoreServices/SystemVersion.plist", "rb")
  if f then f:close() return true end
  return false
end

M.UNDO_KEY = isMac() and "⌘Z" or "Ctrl+Z"

local BACKGROUND_FORMATS = { [":pdf"] = true, [":image"] = true }

function M.isBackgroundPage(format)
  return BACKGROUND_FORMATS[format] == true
end

--- Snapshot of the document: { count, current, pages = { {format, config, width, height}... } }
function M.snapshot(app)
  local doc = app.getDocumentStructure()
  local pages = {}
  for i, p in ipairs(doc.pages or {}) do
    pages[i] = {
      format = p.pageTypeFormat,
      config = p.pageTypeConfig or "",
      width = p.pageWidth,
      height = p.pageHeight,
    }
  end
  return { count = #pages, current = doc.currentPage or 1, pages = pages }
end

--- Info about the current page, or nil if there is no document.
function M.currentPage(app)
  local snap = M.snapshot(app)
  local p = snap.pages[snap.current]
  if not p then return nil end
  return {
    index = snap.current,
    count = snap.count,
    format = p.format,
    config = p.config,
    width = p.width,
    height = p.height,
  }
end

--- Resolve a target spec into a sorted list of page numbers.
-- target = "current" | "all" | { from = n, to = m }
function M.resolveTarget(target, snap)
  local list = {}
  if target == "current" then
    if snap.pages[snap.current] then list[1] = snap.current end
  elseif target == "all" then
    for i = 1, snap.count do list[i] = i end
  elseif type(target) == "table" then
    local a = math.floor(tonumber(target.from) or 1)
    local b = math.floor(tonumber(target.to) or snap.count)
    if a > b then a, b = b, a end
    a, b = math.max(1, a), math.min(snap.count, b)
    for i = a, b do list[#list + 1] = i end
  else
    error("unknown target: " .. tostring(target))
  end
  return list
end

--- Apply a page type to pages.
-- opts.includeBackgrounds: also replace PDF/image backgrounds (default false)
-- Returns { changed = n, skippedBackground = n, unchanged = n }
function M.applyPageType(app, format, cfg, target, opts, style)
  opts = opts or {}
  local snap = M.snapshot(app)
  local pagesToVisit = M.resolveTarget(target, snap)
  local result = { changed = 0, skippedBackground = 0, unchanged = 0 }
  local original = snap.current
  local moved = false

  -- Mixed-size notebooks may have narrower pages later in the range.
  if style and config.hasMargin(format) then
    for _, n in ipairs(pagesToVisit) do
      local p = snap.pages[n]
      if opts.includeBackgrounds or not M.isBackgroundPage(p.format) then
        local ok, err = config.validate(style, p.width)
        if not ok then return nil, string.format("Page %d: %s", n, err) end
      end
    end
  end

  local function visit(n)
    local p = snap.pages[n]
    if M.isBackgroundPage(p.format) and not opts.includeBackgrounds then
      result.skippedBackground = result.skippedBackground + 1
      return
    end
    local pageConfig = cfg
    if style and target ~= "current" then
      -- Extra keys are outside the form. Do not copy the source page's
      -- private settings over every page in a range.
      local extra = config.toStyle(p.format, p.config).extra
      local _, withExtra = config.fromStyle(style, extra)
      pageConfig = withExtra
    end
    if p.format == format and p.config == pageConfig then
      result.unchanged = result.unchanged + 1
    else
      if n ~= snap.current or moved then
        moved = true
        app.setCurrentPage(n)
      end
      app.changeCurrentPageBackground(format, pageConfig)
      result.changed = result.changed + 1
    end
  end

  local failure
  for _, n in ipairs(pagesToVisit) do
    local ok, err = pcall(visit, n)
    if not ok then
      failure = string.format("Page %d: %s", n, tostring(err))
      break
    end
  end
  if moved then
    local ok, err = pcall(function()
      app.setCurrentPage(original)
      if app.scrollToPage then app.scrollToPage(original) end
    end)
    if not ok then
      failure = (failure and failure .. "\n" or "") .. "Could not restore page: " .. tostring(err)
    end
  end
  if failure then
    return nil, string.format("%s\n%d page(s) changed.", failure, result.changed)
  end
  return result
end

--- Apply a Style. Returns result table, or nil + error message.
function M.applyStyle(app, style, target, opts)
  local ok, err = config.validate(style)
  if not ok then return nil, err end
  local format, cfg = config.fromStyle(style)
  return M.applyPageType(app, format, cfg, target, opts, style)
end

--- Check that the running Xournal++ honoured the config argument on the current page.
-- Returns true, or false + actual config.
function M.verifyCurrent(app, format, cfg)
  local p = M.currentPage(app)
  if p and p.format == format and p.config == cfg then return true end
  return false, p and (p.format .. " / " .. p.config) or "no page"
end

local function blankPage(app)
  local doc = app.getDocumentStructure()
  local pages = doc.pages or {}
  if (doc.xoppFilename or "") ~= "" or (doc.pdfBackgroundFilename or "") ~= "" then return nil end
  if #pages ~= 1 then return nil end
  local p = pages[1]
  if not p.isAnnotated and not M.isBackgroundPage(p.pageTypeFormat) then return p end
end

function M.isBlankUntitled(app)
  return blankPage(app) ~= nil
end

-- The API has no document ID. A modified untitled document with only
-- background changes also looks blank, even while the save prompt is open.
local function samePage(a, b)
  return a and a.pageTypeFormat == b.pageTypeFormat and a.pageTypeConfig == b.pageTypeConfig
    and a.pageWidth == b.pageWidth and a.pageHeight == b.pageHeight
    and a.backgroundColor == b.backgroundColor
end

--- Create a new document (File → New) and give its first page `style`.
--
-- Xournal++ may first ask whether to save the current document; that prompt is
-- asynchronous, so the new document can appear after activateAction returns.
-- `schedule(fn, ms)` (optional, e.g. a GLib timer) is used to wait for it; `fn`
-- returns true to keep waiting. `done(ok, msg)` is called with the outcome.
-- The style is only ever applied to a blank, untitled, single-page document.
-- (Pages inserted later copy it when "Copy last page settings" is on.)
function M.newDocument(app, style, schedule, done, promptOpen)
  local ok, err = config.validate(style)
  if not ok then done(false, err) return end

  local previous = blankPage(app)
  app.activateAction("new-file")
  local prompted, idle = false, 0

  local function tryApply()
    if promptOpen and promptOpen() then
      prompted, idle = true, 0
      return false
    end
    idle = idle + 1
    local page = blankPage(app)
    if not page then return false end
    if samePage(previous, page) and (prompted or not promptOpen or (page.pageTypeConfig or "") ~= "") then
      return false
    end
    local result, applyErr = M.applyStyle(app, style, "current", { includeBackgrounds = false })
    done(result ~= nil, applyErr or "New document created.")
    return true
  end

  if tryApply() then return end
  if not schedule then
    done(false, "Finish the save prompt, then use \"Apply default preset\" or the Configure window " ..
      "on the new document.")
    return
  end
  local waited, step, limit = 0, 250, 120000
  schedule(function()
    if tryApply() then return false end
    waited = waited + step
    -- Stop after cancellation instead of changing some later blank document.
    if waited >= limit or (promptOpen and idle >= 4) then
      done(false, nil) -- user most likely cancelled the save prompt; stay quiet
      return false
    end
    return true
  end, step)
end

--- Human summary of an apply result.
function M.describeResult(r)
  local parts = { string.format("%d page(s) changed", r.changed) }
  if r.unchanged > 0 then parts[#parts + 1] = string.format("%d already matching", r.unchanged) end
  if r.skippedBackground > 0 then
    parts[#parts + 1] = string.format("%d PDF/image page(s) skipped", r.skippedBackground)
  end
  return table.concat(parts, ", ")
end

return M
