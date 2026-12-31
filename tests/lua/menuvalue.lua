-- Test of what a second view of the menus reads and calls (lua/menu.lua,
-- notes/hdmi.md): the menu.shown hook, menu.value_at(i) (the values
-- of a list's items), menu.value(), menu.set_value(v) (held to the range,
-- whole numbers, a bank that is there), a delay in ms, and menukeys.nudge(n,
-- fine) and menukeys.set_default(); an item that edits any target
-- (menu.target_item). Run with the console command "test
-- menuvalue".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. Leaves TG1's settings, the effect's value and the menus
-- (at Home) as they were.

local hooks = require "hooks"
local menu = require "menu"
local keys = require "menukeys"
local voices = require "voices"
local S = require "synth"
local fx = require "fx"
local config = require "config"
local fault = require "fault"
local layout = require "menu.layout"
local native = require "native"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)

  local volume, cutoff, mono = S.get(1, "volume"), S.get(1, "cutoff"), S.get(1, "mono")
  local delay, bank = S.get(1, "delay_ms"), S.get(1, "bank")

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
  local e = menu.value()
  check("editing", e ~= nil, true)
  check("editing item", e and e.item.name, "Volume")
  check("editing min max step", e and ("%d-%d/%d"):format(e.p.min, e.p.max, e.p.step), "0-127/8")
  check("editing default", e and e.default, 100)
  check("editing value", e and e.value, volume)
  check("set_value", menu.set_value(64), true)
  check("set_value set", S.get(1, "volume"), 64)
  check("set_value redrawn", select(3, menu.shown_text()), menu.value().text)
  check("set_value hook", lines[#lines][3], select(3, menu.shown_text()))
  keys.nudge(1, true)
  check("nudge fine", S.get(1, "volume"), 65)
  keys.nudge(1)
  check("nudge step", S.get(1, "volume"), 73)
  keys.nudge(-2)
  check("nudge down", S.get(1, "volume"), 57)
  menu.set_value(500)
  check("set_value held to max", S.get(1, "volume"), 127)
  menu.set_value(-3)
  check("set_value held to min", S.get(1, "volume"), 0)
  menu.set_value(64.4)
  check("set_value whole", S.get(1, "volume"), 64)
  check("set_value not a number", (menu.set_value("x")), nil)
  check("set_default", keys.set_default(), true)
  check("set_default set", S.get(1, "volume"), 100)

  -- A switch kept as a bool: its number, set_value through from_number
  menu.go("/TG1/Poly/Mono")
  check("switch value", menu.value().value, mono and 1 or 0)
  check("switch names", table.concat(menu.value().names, "/"), "Poly/Mono")
  menu.set_value(1)
  check("switch set", S.get(1, "mono"), true)
  keys.set_default()
  check("switch default", S.get(1, "mono"), false)

  -- A value that only steps: set_value refused
  menu.go("/TG1/Voice")
  check("program steps only", (menu.set_value(3)), nil)

  -- A bank: only one that is there
  menu.go("/TG1/Bank")
  local missing
  for b = voices.MaxBank, 1, -1 do
    if not S.bank_valid(b) then missing = b break end
  end
  if missing then
    check("a bank not there: refused", (menu.set_value(missing)), nil)
    check("the bank kept", S.get(1, "bank"), bank)
  end

  -- The delay: in ms (its steps are hundredths)
  menu.go("/TG1/Delay")
  check("delay set in ms", menu.set_value(2.5), true)
  check("delay: the TG's", S.get(1, "delay_ms"), 2.5)
  check("delay: its value", menu.value().value, 2.5)
  check("delay: its text", menu.value().text, "2.5 ms")

  -- In a list: nothing edited; each item's value
  menu.event("back")
  check("list not editing", menu.value(), nil)
  check("list set_value", (menu.set_value(1)), nil)
  check("list nudge", (keys.nudge(1)), nil)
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
    if it.path == "tg{tg}.op{op}.level" then
      local ov = menu.value_at(i)
      check("value_at op level", ov and ov.value, S.voice_get(1, "op2.level"))
    elseif it.path == "tg{tg}.op{op}.wave" then
      local ov = menu.value_at(i)
      check("value_at op wave has text", ov and type(ov.text), "string")
    end
  end

  -- An effect's parameter (fx.lua): its value, step and default; the menu's first effect, whichever
  -- it is (by its label)
  local effects = menu.menus.effects
  local effect = effects and effects[1]
  local fname
  for _, e in ipairs(fx.effects) do
    if effect and fx.label(e.name) == effect.name then fname = e.name end
  end
  check("the effects menu's first is an effect", fname ~= nil, true)
  if effect and fname then
    menu.go("/Effects/" .. effect.name)
    local first = effect.menu[1]
    local fv = menu.value_at(1)
    local pname = first.path:match("[^.]*$")        -- (its switch)
    check("value_at fx", fv and fv.value, fx.get(fname, pname))
    local before = fx.get(fname, pname)
    menu.go("/Effects/" .. effect.name .. "/" .. first.name)
    local fe = menu.value()
    check("fx editing", fe ~= nil, true)
    local fmax = fe.p.max
    menu.set_value(fmax)
    check("fx set_value", fx.get(fname, pname), fmax)
    keys.set_default()
    check("fx default", fx.get(fname, pname), fx.by_name[fname].by[pname].default)
    fx.set(fname, pname, before)
  end

  -- An effect's menu has what its type uses (fx.When): the phaser's freq, the flanger's delay
  local function items(path)
    menu.go(path)                       -- (opened, as by a knob: its fill runs)
    local names = {}
    for _, e in ipairs(menu.menus.effects) do
      if e.name == fx.label("phaser") then
        for _, it in ipairs(e.menu) do names[#names + 1] = it.name end
      end
    end
    return table.concat(names, ",")
  end
  local phaser = "/Effects/" .. fx.label("phaser")
  local type_before = fx.value("phaser", "type")
  fx.set("phaser", "type", "phaser")
  local as_phaser = items(phaser)
  fx.set("phaser", "type", "flanger")
  local as_flanger = items(phaser)
  fx.set("phaser", "type", type_before)
  check("the phaser's menu", as_phaser, "On,Type,Rate,Depth,Freq,Stages,Feedback,Spread,Mix")
  check("the flanger's menu", as_flanger, "On,Type,Rate,Depth,Delay,Feedback,Spread,Mix")

  -- A voice parameter counts as a voice table does
  menu.go("/TG1/Edit Voice/Algorithm")
  local algorithm = S.voice_get(1, "algorithm")
  menu.set_value(5)
  check("algorithm set: 5", S.voice_get(1, "algorithm"), 4)
  check("algorithm: its text", menu.value().text, "5")
  menu.set_value(algorithm + 1)

  -- Any target can be an item: a setting, a TG's setting from its menu
  local function build(menus)
    table.insert(menus.main, menu.target_item("Fade", "performance.fade_ms"))
    table.insert(menus.main, menu.target_item("Show CCs", "display.show_cc_edits"))
    table.insert(menus.main, menu.target_item("Not one", "no.such.thing"))
    table.insert(menus.tg, menu.target_item("Fifth", "tg{tg}.pitch_bend.range"))
  end
  hooks.on("menu.build", build)
  local shows = config.get("display.show_cc_edits")
  menu.go("/Show CCs")
  menu.event("up")
  check("a setting as an item", tostring(config.get("display.show_cc_edits")) .. " "
        .. select(3, menu.shown_text()), "true On")
  menu.undo()
  check("undone", config.get("display.show_cc_edits"), shows)
  menu.go("/Fade")
  local fade = config.get("performance.fade_ms")
  menu.event("up")
  check("a decimal setting: a step", config.get("performance.fade_ms"), fade + 10)
  keys.set_default()
  check("and its default", config.get("performance.fade_ms"), config.default("performance.fade_ms"))
  config.set("performance.fade_ms", nil)
  menu.go("/Not one")
  check("no such target: ?", select(3, menu.shown_text()), "?")
  menu.event("up")
  if native.md_tg_count() > 1 then
    menu.go("/TG2/Fifth")
    menu.set_value(7)
    check("a TG's setting: that TG's", S.get(2, "pitch_bend.range"), 7)
    keys.set_default()
  end
  hooks.off("menu.build", build)
  config.set("display.show_cc_edits", nil)

  -- The menus are a table to change (layout.Menus), then built again
  local tg = layout.Menus.tg
  table.insert(tg, 1, { "Bend", "pitch_bend.range" })
  table.insert(tg, 2, { "Mine", menu = { "tg{tg}.voice.feedback", { "Fade", path = "performance.fade_ms" } } })
  table.insert(tg, 3, { "Wrong", "@no_such_handler" })
  menu.reset()
  check("layout: an item added, first", menu.menus.tg[1].name, "Bend")
  check("layout: a wrong one left out, and said", menu.menus.tg[3].name .. " "
        .. fault.problems[#fault.problems].text, "Voice Wrong: no no_such_handler")
  check("layout: a menu of its own", menu.go("/TG1/Mine/Feedback"), true)
  check("layout: its item's value", menu.value() and menu.value().p.max, 7)
  for _ = 1, 3 do table.remove(tg, 1) end
  menu.reset()
  check("layout: as it was", menu.menus.tg[1].name, "Voice")

  hooks.off("menu.shown", "test")
  S.set(1, "volume", volume)
  S.set(1, "cutoff", cutoff)
  S.set(1, "mono", mono)
  S.set(1, "delay_ms", delay)
  menu.event("home")
  return check.done()
end

return M
