-- Test of every item of the menus, whatever they hold: the menus are
-- walked from their own tables (menu.menus), so an item added to them is
-- tested with no change here (tests/gen-menu-tests.py's walk names the
-- items it visits). Run with the console command "test menuwalk".
--
-- Each menu is opened once (the first TG's of each synth that plays, OP1's
-- for every operator).
-- Each item must have a name. One that has a value is opened by its name,
-- set to its range's ends and stepped up and down with the keys; it must
-- hold a value in its range and show text, with nothing thrown; then its
-- changes are undone, which must bring back its value. All that is shown fits 16 columns. At the end the
-- performance (every TG and effect) must be as it was. Commands (Save,
-- Delete, ...) are not run.
--
-- The hash covers the kinds of check, not the items: an item added does
-- not change it.

local asleft = require "asleft"
local config = require "config"
local display = require "display"
local matrix = require "modmatrix"
local menu = require "menu"
local native = require "native"
local performance = require "performance"
local hash = require "tests.hash"

local M = {}

-- Not opened (the end of the path): what does more than change its value
M.Skip = {
  ["TG1/Unison"] = true,        -- (takes over other TGs)
  ["MIDI/Learn Mode"] = true,   -- (each item opened then listens: test learn)
  ["Performance/Load"] = true,  -- (these load a performance: tests/run-menu.sh)
  ["Performance/Delete"] = true, ["Performance/Bank"] = true,
}

function M.run(log)
  local h, was_mod = hash.new(), matrix.get()
  local items, values, failed = 0, 0, 0
  local kinds = {}              -- [a kind of check] = failures
  local function check(kind, ok, where, got)
    kinds[kind] = kinds[kind] or 0
    if not ok then
      kinds[kind] = kinds[kind] + 1
      failed = failed + 1
      log(("FAILED %s: %s (%s)"):format(kind, where, tostring(got)))
    end
  end
  local before = performance.text()
  -- (what stepping through Screen, Clock and the like leaves is in a file of the test's own, and goes at the end)
  local file, changed = asleft.File, {}
  for path in pairs(config.changes()) do changed[path] = true end
  asleft.File = "SD:/test-walk-asleft.lua"
  os.remove(asleft.File)
  asleft.start()

  -- The value of the item shown, tried at its ends and stepped
  local function try(where)
    local first = menu.value()
    check("a value's screen", first ~= nil, where)
    if not first then return end
    local value, text = first.value, first.text
    menu.undo_clear()
    local function shown(what)
      local r = menu.value()
      local _, _, line = menu.shown_text()
      check("shows text", r and r.text and r.text ~= "" and line ~= "", where .. what, r and r.text)
      if r and r.value and r.p then
        check("in its range", r.value >= r.p.min and r.value <= r.p.max, where .. what, r.value)
      end
    end
    if value then
      local low, high = first.p.min, first.p.max
      for _, v in ipairs { low, high } do
        menu.set_value(v)       -- (refused where not every number will do: a bank)
        shown(" at " .. tostring(v))
      end
    end
    for _, key in ipairs { "up", "up", "down", "down", "down" } do
      menu.event(key)
      shown(" " .. key)
    end
    while menu.undo_count() > 0 and menu.undo() do end
    menu.go(where)
    local last = menu.value()
    -- (Take TGs' items only choose what Take will do: nothing is changed, so nothing undone)
    if where:find("^/Performance/Take TGs/") then return end
    check("undone", last and last.value == value and last.text == text, where, last and last.text)
  end

  -- What the menus write fits a display of 16 columns, with the MIDI mark on it: the text before the title (P2 changed
  -- the wrong TG, as all said "TG"), and the value between its arrows. A bank's name may be longer: a file's
  local lines, activity, cut = display.lines, display.midi_activity, {}
  display.set_size(16, 2)
  display.midi_activity = true
  display.lines = function(columns, title, param, value, down, up, part)
    local l1, l2, tail = lines(columns, title, param, value, down, up, part)
    local text = value:gsub("\27.*", "")
    local fits = l1:sub(1, #param) == param
    if part then
      local found = false
      for _, form in ipairs(part.forms) do found = found or l1:find(form, #param + 1, true) ~= nil end
      fits = fits and found
    elseif display.is_part(title) then fits = fits and l1:find((title:gsub("TG%d+ (.)", "%1")), #param + 1, true) ~= nil end
    if not fits or #text > (up and 14 or 15) and not param:find("^%d%d%d$") then cut[param .. "|" .. title .. "|" .. text] = menu.path() end
    return l1, l2, tail
  end
  -- (two words of 14 letters that name four and more items: a letter or two of them go)
  local Long = { ["Breath Control|TG1"] = true, ["Breath Control|TG2"] = true }

  local seen = {}
  local function walk(list, path)
    if seen[list] then return end
    seen[list] = true
    for i, it in ipairs(list) do
      native.md_watchdog_kick()
      items = items + 1
      local where = path .. "/" .. tostring(it.name)
      check("named", type(it.name) == "string" and it.name ~= "", where)
      check("a name fits 16 columns", #it.name <= 14, where)
      if M.Skip[(where:gsub("/TG%d+/", "/TG1/"):match("[^/]+/[^/]+$"))] then       -- (above)
      elseif type(it.menu) == "table" then
        local list = it.menu
        if list.of_tg then      -- (a TG in use: its synth's menu, which menu.menus has only of the first)
          list = menu.go(where) and menu.list().items or {}
        end
        walk(list, where)
      else
        menu.go(path == "" and "/" or path)
        local v = menu.value_at(i)
        if v and not v.own then           -- (own: what an item says of itself, no value)
          values = values + 1
          local ok, why = menu.go(where)
          check("reached by name", ok, where, why)
          if ok then try(where) end
        end
      end
    end
  end

  local ok, err = xpcall(function() walk(menu.menus.main, "") end, debug.traceback)
  check("nothing thrown", ok, "walk", err)
  display.lines, display.midi_activity = lines, activity
  display.set_size(nil)
  for text, path in pairs(cut) do check("fits 16 columns", Long[text:match("^[^|]*|[^|]*")], path, text) end
  check("fits 16 columns", true)
  menu.event("home")
  for path in pairs(config.changes()) do if not changed[path] then config.set(path, nil) end end
  os.remove(asleft.File)
  asleft.File = file
  asleft.start()
  local left = 0
  for path in pairs(config.changes()) do if not changed[path] then left = left + 1 end end
  check("the settings as before", left == 0, "at the end", left)
  local after, now = performance.text(), nil
  if after ~= before then       -- (from the first character that is not as it was)
    local at = 1
    while after:byte(at) == before:byte(at) do at = at + 1 end
    local line = select(2, after:sub(1, at):gsub("\n", "")) + 1
    now = ("line %d: %q; was %q"):format(line, after:sub(at - 20, at + 20), before:sub(at - 20, at + 20))
  end
  check("the performance as before", after == before, "at the end", now)
  menu.undo_clear()
  check("a walk", items > 100 and values > 100, "items, values", items .. ", " .. values)

  local names = {}
  for kind in pairs(kinds) do names[#names + 1] = kind end
  table.sort(names)
  for _, kind in ipairs(names) do h:add(kind):add(kinds[kind]) end
  matrix.set(was_mod)           -- (a macro moved brings the standard ones' routes, which stay till a performance is loaded)
  log(("%d items, %d with a value, %d failed"):format(items, values, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
