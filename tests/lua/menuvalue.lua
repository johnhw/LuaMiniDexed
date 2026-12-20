-- Test of what a second view of the menus reads and calls (lua/menu.lua,
-- notes/hdmi-menu.md §1): the menu.shown hook, menu.value_at(i) (the values
-- of a list's items), menu.editing(), menu.set_value(v), menu.nudge(n,
-- fine) and menu.set_default(). Run with the console command "test
-- menuvalue".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. Leaves TG1's settings, the effect's value and the menus
-- (at Home) as they were.

local hooks = require "hooks"
local menu = require "menu"
local S = require "synth"
local fx = require "fx"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end

  local volume, cutoff, mono = S.get(1, "volume"), S.get(1, "cutoff"), S.get(1, "mono")

  -- The hook: each write of the display, with its lines
  local lines = {}
  hooks.on("menu.shown", function(a, b, c) lines[#lines + 1] = { a, b, c } end, { name = "test" })
  menu.event("home")
  check("go volume", menu.go("/TG1/Volume"), true)
  check("hook ran", #lines > 0, true)
  local last = lines[#lines]
  check("hook line 1", last[1], "TG1")
  check("hook line 2", last[2], "Volume")
  check("hook matches shown_text", select(3, menu.shown_text()), last[3])

  -- Editing: the value, its range, set_value through the item's setter
  local e = menu.editing()
  check("editing", e ~= nil, true)
  check("editing item", e and e.item.name, "Volume")
  check("editing min max step", e and ("%d-%d/%d"):format(e.p.min, e.p.max, e.p.step), "0-127/8")
  check("editing default", e and e.p.default, 100)
  check("editing value", e and e.value.value, volume)
  check("set_value", menu.set_value(64), true)
  check("set_value set", S.get(1, "volume"), 64)
  check("set_value redrawn", select(3, menu.shown_text()), menu.editing().value.format(64))
  check("set_value hook", lines[#lines][3], select(3, menu.shown_text()))
  menu.nudge(1, true)
  check("nudge fine", S.get(1, "volume"), 65)
  menu.nudge(1)
  check("nudge step", S.get(1, "volume"), 73)
  menu.nudge(-2)
  check("nudge down", S.get(1, "volume"), 57)
  menu.set_value(500)
  check("set_value held to max", S.get(1, "volume"), 127)
  menu.set_value(-3)
  check("set_value held to min", S.get(1, "volume"), 0)
  check("set_value not a number", menu.set_value("x"), false)
  check("set_default", menu.set_default(), true)
  check("set_default set", S.get(1, "volume"), 100)

  -- A switch kept as a bool: its number, set_value through from_number
  menu.go("/TG1/Poly/Mono")
  check("switch value", menu.editing().value.value, mono and 1 or 0)
  check("switch names", menu.editing().value.format(0) .. "/" .. menu.editing().value.format(1), "Poly/Mono")
  menu.set_value(1)
  check("switch set", S.get(1, "mono"), true)
  menu.set_default()
  check("switch default", S.get(1, "mono"), false)

  -- A value that only steps: set_value refused
  menu.go("/TG1/Voice")
  check("program steps only", menu.set_value(3), false)

  -- In a list: nothing edited; each item's value
  menu.event("back")
  check("list not editing", menu.editing(), nil)
  check("list set_value", menu.set_value(1), false)
  check("list nudge", menu.nudge(1), false)
  local names = {}
  for i = 1, 40 do
    local it = menu.menus.tg[i]
    if not it then break end
    names[it.name] = i
  end
  S.set(1, "cutoff", 42)
  local v = menu.value_at(names["Cutoff"])
  check("value_at cutoff", v and v.value, 42)
  check("value_at cutoff text", v and v.text, "42")
  check("value_at range", v and v.p.max, 99)
  check("value_at submenu", menu.value_at(names["Pitch Bend"]), nil)
  local pv = menu.value_at(names["Voice"])
  check("value_at program text only", pv and pv.value == nil and type(pv.text), "string")
  check("value_at past the end", menu.value_at(999), nil)

  -- An operator's list: its values are that operator's
  menu.go("/TG1/Edit Voice/OP2")
  local op = menu.menus.operator
  for i, it in ipairs(op) do
    if it.param == "level" then
      local ov = menu.value_at(i)
      check("value_at op level", ov and ov.value, S.voice_get(1, "op2.level"))
    elseif it.param == "wave" then
      local ov = menu.value_at(i)
      check("value_at op wave has text", ov and type(ov.text), "string")
    end
  end

  -- An effect's parameter (fx.lua): its value, step and default
  local effects = menu.menus.effects
  local effect = effects and effects[1]
  if effect then
    menu.go("/Effects/" .. effect.name)
    local first = effect.menu[1]
    local fv = menu.value_at(1)
    local fname = fx.effects[1].name
    local pname = fx.effects[1].params[1].name
    check("value_at fx", fv and fv.value, fx.get(fname, pname))
    local before = fx.get(fname, pname)
    menu.go("/Effects/" .. effect.name .. "/" .. first.name)
    local fe = menu.editing()
    check("fx editing", fe ~= nil, true)
    menu.set_value(fe.p.max)
    check("fx set_value", fx.get(fname, pname), fe.p.max)
    menu.set_default()
    check("fx default", fx.get(fname, pname), fx.effects[1].params[1].default)
    fx.set(fname, pname, before)
  end

  hooks.off("menu.shown", "test")
  S.set(1, "volume", volume)
  S.set(1, "cutoff", cutoff)
  S.set(1, "mono", mono)
  menu.event("home")
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
