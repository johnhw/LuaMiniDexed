-- Test of the menus' outline on the screen (lua/menuview.lua, panels.menu;
-- notes/hdmi.md). Run with the console command "test menuview".
--
-- With the log held off the panes, three menu panels (one short enough to
-- scroll, one inline) follow the menus as the test drives them:
--   1. A list: the path, the items (► submenus), the highlight, each
--      value's widget (a bar with its number, choices, text).
--   2. A value edited: highlighted as in the list (the edit colours are a
--      screen of its own's: Store); set_value redrawn; a value not its
--      default in the changed colour.
--   3. Redraws: at the next frame after the menus write the display (the
--      menu.shown hook), else at the widget's rate (every 10 frames).
--   4. Scrolling: the highlight kept in view, ▲ ▼ where there is more.
--   5. An effect's choices; a menu not last in its panel refused.
--   6. The Problems: one longer than a row is there whole, on more rows; with no
--      display, a step goes to the next.
-- The hash covers the cells after each part.

local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local menu = require "menu"
local menuview = require "menuview"
local S = require "synth"
local fx = require "fx"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

function M.run(log)
  if not screentest.available(log) then return false end
  local h = hash.new()
  local count, failed = 0, 0
  local function check(ok, what)
    count = count + 1
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local volume, cutoff, mono = S.get(1, "volume"), S.get(1, "cutoff"), S.get(1, "mono")

  -- (a loaded host's QEMU can take over panels.SlowMs a draw: not stopped)
  local slow_ms = panels.SlowMs
  panels.SlowMs = 1000
  screentest.held(function()
    local ok, err = panels.show { cols = {
      { size = 40, rows = {
        { size = 14, name = "short", widgets = { panels.menu() } },
        { name = "menu", title = "Menu", widgets = { panels.menu() } },
      } },
      { size = 60, name = "inline", widgets = { panels.menu { inline = true } } },
      { name = "rest" },
    } }
    check(ok, "shown: " .. tostring(err))
    local st = menuview.style()
    local function pane(name) return panels.get(name).text_pane end
    local W = 36                                  -- (40 less the frame and the pads)
    local function line(name, r) return (pane(name):read(1, r, W)) end
    local function attr(name, col, r)
      local _, a = pane(name):read(1 + col, r, 1)
      return a[1]
    end
    -- the first row (from 0) of name's pane that holds text, or nil
    local function find(name, text, from)
      local _, rows = screen.size()
      for r = from or 0, rows - 1 do
        local ok2, l = pcall(line, name, r)
        if not ok2 or not l then return nil end
        if l:find(text, 1, true) then return r end
      end
    end
    local function colours(fg, bg) return fg + 256 * bg end

    -- 1. a list
    menu.event("home")
    S.set(1, "cutoff", 42)
    S.set(1, "mono", false)
    menu.go("/TG1/Cutoff")
    menu.event("back")
    panels.update(1)
    -- the path: Tone, its group if the TGs are in groups, then TG1, a row
    -- each, one further in each (I: the path's rows, the items' column)
    local I = 0
    while line("menu", I):match("^ *\26") do I = I + 1 end
    check(line("menu", 0):sub(1, 5) == "\26Tone"
          and line("menu", I - 1):match("^ *\26TG1 ") and I == (N.md_tg_count() > 8 and 3 or 2),
          "the path: " .. line("menu", 0) .. " .. " .. line("menu", I - 1) .. ", " .. I .. " rows")
    local r = find("menu", " Cutoff")
    check(r ~= nil, "Cutoff listed")
    r = r or 0
    check(attr("menu", I, r) == colours(st.highlight_fg, st.highlight_bg), "Cutoff highlighted")
    local bar = line("menu", r + 1)
    check(bar:sub(1, I + 2) == (" "):rep(I + 1) .. "[" and bar:find("42", 1, true)
          and bar:find("]", I + 3, true),
          "its bar, with its number, under it: " .. bar)
    check(find("menu", " \16Pitch Bend") ~= nil, "a submenu marked")
    local pm = find("menu", "Poly/Mono")
    check(pm and line("menu", pm + 1):sub(1, I + 13) == (" "):rep(I + 2) .. "Poly   Mono", "Poly/Mono's choices: " .. (pm and line("menu", pm + 1) or "?"))
    check(pm and attr("menu", I + 2, pm + 1) == colours(st.highlight_fg, st.choice), "the chosen one reversed")
    local ir = find("inline", "Cutoff")
    check(ir and (pane("inline"):read(1, ir, 58)):find("[", 1, true), "inline: the bar beside its label")
    h:add(T.md_test_screen_hash())

    -- 2. a value edited
    menu.go("/TG1/Volume")
    panels.update(1)
    r = find("menu", " Volume") or 0
    check(attr("menu", I, r) == colours(st.highlight_fg, st.highlight_bg), "Volume edited: highlighted")
    menu.set_value(64)
    panels.update(1)
    check(line("menu", r + 1):find("64", 1, true), "set_value: redrawn: " .. line("menu", r + 1))
    menu.event("back")
    menu.event("up")
    panels.update(1)
    check(attr("menu", I, r) == colours(st.changed, st.bg), "not its default: the changed colour")
    h:add(T.md_test_screen_hash())

    -- 3. redraws: by the hook at once, else at the rate
    menu.event("up")
    panels.update(1)
    local cr = find("menu", " Cutoff") or 0
    S.set(1, "cutoff", 10)                        -- (no display written)
    panels.update(1)
    check(line("menu", cr + 1):find("42", 1, true), "a value changed elsewhere: not at once")
    panels.update(9)
    check(line("menu", cr + 1):find("10", 1, true), "then at the rate: " .. line("menu", cr + 1))
    h:add(T.md_test_screen_hash())

    -- 4. scrolling (the short panel: 12 rows)
    menu.go("/TG1/Compressor")
    menu.event("back")
    panels.update(1)
    local sr = find("short", "Compressor")
    check(sr ~= nil, "the highlight scrolled into view")
    check(attr("short", I, sr or 0) == colours(st.highlight_fg, st.highlight_bg), "and highlighted")
    check(line("short", I):sub(-1) == "\30", "more above: " .. line("short", I):sub(-1):byte())
    menu.go("/TG1/Voice")
    menu.event("back")
    panels.update(1)
    check(find("short", " Voice") ~= nil, "scrolled back to the top")
    check(line("short", 11):sub(-1) == "\31", "more below")
    h:add(T.md_test_screen_hash())

    -- 5. the Back row, last; an effect's choices; a refused layout
    menu.go("/TG1/Pitch Bend/Bend Step")
    menu.event("back")
    panels.update(1)
    local br = find("menu", "\17Back")
    local function dump(name)
      local out = {}
      for k = 0, 20 do
        local ok3, l = pcall(line, name, k)
        if ok3 and l then out[#out + 1] = l:gsub("%s+$", "") end
      end
      return table.concat(out, "|")
    end
    check(br ~= nil and br > (find("menu", "Bend Step") or 99), "Back, after the last item: "
          .. dump("menu"))
    menu.go("/TG1/Edit Voice/Store")
    panels.update(1)
    local sr2, ic = find("menu", " Store") or 0, 0
    while line("menu", ic):match("^ *\26") do ic = ic + 1 end
    check(attr("menu", ic, sr2) == colours(st.edit_fg, st.edit_bg), "a screen of its own: the edit colours: " .. menu.path() .. " " .. dump("menu"))
    menu.event("back")
    local reverb = fx.label("reverb")
    if menu.go("/Effects/" .. reverb) then
      panels.update(1)
      local er = find("inline", "Type")
      local l = er and pane("inline"):read(1, er, 58) or ""
      check(l:find(" Plate ", 1, true) and l:find(" Dattorro ", 1, true), "the reverb's types: " .. l)
    end
    -- a message: the last row, while it shows
    menu.go("/TG1")
    menu.message("Overwrite", "Saved", "Name")
    panels.update(1)
    check(line("short", 11):find("^Overwrite  Saved  Name ") ~= nil, "a message: " .. line("short", 11))
    menu.dismiss()
    panels.update(1)
    check(not line("short", 11):find("Saved", 1, true), "and gone: " .. line("short", 11))

    -- the Problems: whole
    local fault, dcfg = require "fault", require("config").current.display
    local kept, display_type = fault.problems, dcfg.type
    local long = "a problem of so many words that no row of a menu has the room for all of them, to the last"
    fault.problems = { { where = "one", text = "the first", time = 0 }, { where = "two", text = long, time = 0 } }
    dcfg.type = "none"
    menu.go("/Problems")
    for _ = 1, 9 do menu.event("down") end
    menu.event("up")
    panels.update(1)
    for _, name in ipairs { "menu", "inline" } do
      local rows = {}
      for r = 0, 40 do
        local there, l = pcall(function() return (pane(name):read(1, r, name == "inline" and 58 or W)) end)
        if there and l then rows[#rows + 1] = l end
      end
      local text = table.concat(rows, " "):gsub("%s+", " ")
      check(text:find(long, 1, true) ~= nil, "a long problem, whole in " .. name .. ": " .. text)
    end
    menu.event("down")
    panels.update(1)
    check(dump("menu"):find("the first", 1, true) ~= nil, "no display: a step, a problem: " .. dump("menu"))
    dcfg.type, fault.problems = display_type, kept
    menu.event("home")

    local ok2, e2 = panels.show { widgets = { panels.menu(), panels.gap() } }
    check(not ok2 and tostring(e2):find("is its last", 1, true), "a menu not last refused: " .. tostring(e2))

  end, 0)
  S.set(1, "volume", volume)
  S.set(1, "cutoff", cutoff)
  S.set(1, "mono", mono)
  panels.SlowMs = slow_ms
  menu.event("home")
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
