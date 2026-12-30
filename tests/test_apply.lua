-- SPDX-License-Identifier: GPL-2.0-or-later
-- Copyright (C) 2026 Ding Zheng Yuan

local apply = require("apply")
local config = require("config")
local fakeapp = require("fakeapp")

local function doc()
  return {
    { format = "lined", config = "" },
    { format = ":pdf", config = "" },
    { format = "plain", config = "" },
    { format = "lined", config = "r1=30" },
  }
end

local function style30()
  local s = config.defaultStyle("lined")
  s.spacing = 30
  return s
end

return {
  { "current page only", function(T)
    local app, fake = fakeapp.new(doc(), 3)
    local r = apply.applyStyle(app, style30(), "current")
    T.eq(r.changed, 1)
    T.eq(fake.undoCount, 1)
    T.eq(fake.pages[3].format, "lined"); T.eq(fake.pages[3].config, "r1=30")
    T.eq(fake.pages[1].config, "")
    T.eq(#fake.calls, 1, "no page switching needed for the current page")
  end },
  { "all pages skips pdf and matching, restores current page", function(T)
    local app, fake = fakeapp.new(doc(), 3)
    local r = apply.applyStyle(app, style30(), "all")
    T.eq(r.changed, 2); T.eq(r.skippedBackground, 1); T.eq(r.unchanged, 1)
    T.eq(fake.undoCount, 2)
    T.eq(fake.pages[2].format, ":pdf")
    T.eq(fake.pages[1].config, "r1=30")
    T.eq(fake.current, 3, "current page restored")
    T.eq(fake.calls[#fake.calls], "scrollToPage(3)")
  end },
  { "includeBackgrounds replaces pdf page", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    local r = apply.applyStyle(app, style30(), "all", { includeBackgrounds = true })
    T.eq(r.skippedBackground, 0); T.eq(fake.pages[2].format, "lined")
  end },
  { "range is clamped and ordered", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    local r = apply.applyStyle(app, style30(), { from = 9, to = 3 })
    T.eq(r.changed + r.unchanged, 2)
    T.eq(fake.pages[3].config, "r1=30")
    T.eq(fake.pages[1].config, "")
  end },
  { "invalid style is rejected without touching pages", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    local s = style30(); s.spacing = 1
    local r, err = apply.applyStyle(app, s, "all")
    T.eq(r, nil); T.ok(err)
    T.eq(#fake.calls, 0)
    T.eq(fake.undoCount, 0)
  end },
  { "currentPage and verify", function(T)
    local app = fakeapp.new(doc(), 4)
    local p = apply.currentPage(app)
    T.eq(p.index, 4); T.eq(p.count, 4); T.eq(p.config, "r1=30")
    T.ok(apply.verifyCurrent(app, "lined", "r1=30"))
    T.ok(not apply.verifyCurrent(app, "lined", "r1=31"))
  end },
  { "isBlankUntitled", function(T)
    local app, fake = fakeapp.new({ { format = "lined", config = "" } }, 1)
    T.ok(apply.isBlankUntitled(app))
    fake.pages[1].annotated = true
    T.ok(not apply.isBlankUntitled(app), "annotated")
    fake.pages[1].annotated = false; fake.filename = "/x.xopp"
    T.ok(not apply.isBlankUntitled(app), "saved file")
    fake.filename = ""; fake.pages[2] = { format = "lined" }
    T.ok(not apply.isBlankUntitled(app), "two pages")
  end },
  { "newDocument synchronous", function(T)
    local app, fake = fakeapp.new(doc(), 2)
    fake.filename = "/some/file.xopp"
    local result
    apply.newDocument(app, style30(), nil, function(ok, msg) result = { ok, msg } end)
    T.ok(result[1], tostring(result[2]))
    T.eq(#fake.pages, 1); T.eq(fake.pages[1].config, "r1=30")
  end },
  { "newDocument waits for save prompt, never touches old document", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    fake.filename = "/some/file.xopp"
    fake.asyncNew = true
    local pendingFn, result
    local schedule = function(fn) pendingFn = fn end
    apply.newDocument(app, style30(), schedule, function(ok, msg) result = { ok, msg } end)
    T.eq(result, nil, "not done yet")
    T.eq(fake.pages[1].config, "", "old document untouched")
    T.ok(pendingFn() == true, "keeps waiting while prompt is open")
    fake.finishNew()
    T.ok(pendingFn() == false, "stops after applying")
    T.ok(result[1]); T.eq(fake.pages[1].config, "r1=30")
  end },
  { "newDocument gives up quietly if prompt cancelled", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    fake.filename = "/f.xopp"; fake.asyncNew = true
    local pendingFn, result
    apply.newDocument(app, style30(), function(fn) pendingFn = fn end, function(ok, msg) result = { ok, msg } end)
    local n = 0
    while pendingFn() do n = n + 1 end
    T.eq(result[1], false); T.eq(result[2], nil)
    T.ok(n > 100, "polled for a while")
    T.eq(fake.pages[1].config, "")
  end },
  { "newDocument without timer explains next step", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    fake.filename = "/f.xopp"; fake.asyncNew = true
    local result
    apply.newDocument(app, style30(), nil, function(ok, msg) result = { ok, msg } end)
    T.eq(result[1], false); T.ok(result[2]:find("Apply default preset"))
  end },
  { "describeResult", function(T)
    T.eq(apply.describeResult({ changed = 2, unchanged = 1, skippedBackground = 1 }),
      "2 page(s) changed, 1 already matching, 1 PDF/image page(s) skipped")
  end },

  { "newDocument never edits a blank unsaved page behind the save prompt", function(T)
    local app, fake = fakeapp.new({ { format = "ruled", config = "r1=17" } })
    fake.asyncNew = true
    local tick, result
    apply.newDocument(app, style30(), function(fn) tick = fn end, function(ok) result = ok end)
    T.eq(fake.pages[1].config, "r1=17")
    T.eq(result, nil)
    T.ok(tick())
    T.eq(fake.undoCount, 0)
    fake.finishNew()
    T.ok(not tick())
    T.eq(result, true)
    T.eq(fake.pages[1].config, "r1=30")
  end },

  { "cancelled newDocument stops watching before another document opens", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    fake.asyncNew = true
    local tick, result
    local modal = true
    apply.newDocument(app, style30(), function(fn) tick = fn end, function(ok) result = ok end,
      function() return modal end)
    T.ok(tick())
    modal = false
    for _ = 1, 5 do if not tick() then break end end
    T.eq(result, false)
    T.eq(fake.undoCount, 0)
  end },

  { "a clean new document can look just like the previous blank page", function(T)
    local app, fake = fakeapp.new({ { format = "lined", config = "" } })
    local result
    apply.newDocument(app, style30(), nil, function(ok) result = ok end, function() return false end)
    T.eq(result, true)
    T.eq(fake.pages[1].config, "r1=30")
  end },

  { "an ignored new-file action leaves custom spacing untouched even without a prompt", function(T)
    local app, fake = fakeapp.new({ { format = "lined", config = "r1=10" } })
    app.activateAction = function() end
    local result
    apply.newDocument(app, style30(), nil, function(ok) result = ok end, function() return false end)
    T.eq(fake.pages[1].config, "r1=10")
    T.eq(result, false)
  end },

  { "validate the margin on every target before editing any page", function(T)
    local app, fake = fakeapp.new({
      { format = "lined", width = 595 },
      { format = ":pdf", width = 30 },
      { format = "ruled", width = 60 },
    })
    local result, err = apply.applyStyle(app, style30(), "all")
    T.eq(result, nil)
    T.ok(err:find("3") and err:find("Margin"), err)
    T.eq(fake.undoCount, 0)
    T.eq(fake.current, 1)
    T.ok(apply.applyStyle(app, style30(), { from = 1, to = 2 }))
    T.eq(fake.undoCount, 1)
    T.ok(not apply.applyStyle(app, style30(), "all", { includeBackgrounds = true }))
    T.eq(fake.undoCount, 1)
    fake.current = 3
    T.ok(not apply.applyStyle(app, style30(), "current"))
  end },

  { "a failed background change reports partial progress and restores the page", function(T)
    local app, fake = fakeapp.new(doc(), 1)
    local change = app.changeCurrentPageBackground
    app.changeCurrentPageBackground = function(...)
      if fake.current == 3 then error("background unavailable") end
      return change(...)
    end
    local result, err = apply.applyStyle(app, style30(), "all")
    T.eq(result, nil)
    T.ok(err:find("background unavailable") and err:find("1 page"), err)
    T.eq(fake.undoCount, 1)
    T.eq(fake.current, 1)
    T.eq(fake.calls[#fake.calls], "scrollToPage(1)")
  end },

  { "a failed page switch does not apply to the wrong page", function(T)
    local app, fake = fakeapp.new(doc(), 3)
    local switch = app.setCurrentPage
    app.setCurrentPage = function(n)
      switch(n)
      if n == 1 then error("cannot switch") end
    end
    local result, err = apply.applyStyle(app, style30(), "all")
    T.eq(result, nil)
    T.ok(err:find("cannot switch"), err)
    T.eq(fake.undoCount, 0)
    T.eq(fake.current, 3)
  end },

  { "range edits preserve each page's unedited background settings", function(T)
    local app, fake = fakeapp.new({
      { format = "graph", config = "r1=20,rm=1,bli=5" },
      { format = "graph", config = "r1=30,rm=0,other=value" },
      { format = "graph", config = "r1=21" },
    })
    local style = config.toStyle("graph", fake.pages[1].config)
    style.spacing = 30
    local r = apply.applyStyle(app, style, "all")
    T.eq(fake.pages[1].config, "r1=30,rm=1,bli=5")
    T.eq(fake.pages[2].config, "r1=30,rm=0,other=value")
    T.eq(fake.pages[3].config, "r1=30")
    T.eq(r.changed, 2)
    T.eq(r.unchanged, 1)
    T.eq(fake.undoCount, 2)
  end },
}
