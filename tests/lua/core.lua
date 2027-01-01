-- Test of what every synth core must do (src/cores/README.md), whichever the kernel
-- has: "test core". Its hash is of what was checked, so it is the same for each core.
--
--   notes that sound and end, the pedals, a panic, mono, a soft layer; every TG parameter over its
--   range while a note plays; the voice: from a bank, its parameters as targets and in the
--   menus, copied and put back, random, through a performance file and the JSON; kept, stored and
--   had again from its bank of the user's own (ownvoices.lua: not the DX7's, which test library has); its
--   parameters at audio rate and its curve targets; no problem reported.

local N = require "native"
local S = require "synth"
local core = require("cores").first
local curves = require "curves"
local datafile = require "datafile"
local fault = require "fault"
local layout = require "menu.layout"
local menu = require "menu"
local performance = require "performance"
local perffile = require "perffile"
local perfjson = require "perfjson"
local targets = require "targets"

local M = {}

local wait_ms = require("tests.pump").wait

function M.run(log)
  local C = targets.Control
  local problems, faults = fault.problem_count, N.md_fx_not_finite()
  local checks = require("tests.check").new(log)
  local check = checks.ok
  -- whether the core says that it obeys a control (core.lua's uses)
  local function uses(control) return require("corespec").obeys(core.spec, control) end
  -- one whose notes die away by themselves (struck) is looked at as they begin, and may have ended wherever a key or
  -- a pedal would hold another's
  local struck = core.spec.struck
  local function begun(ms) return struck and 10 or ms end
  local function sounding() return (S.voice_count(1)) end
  -- the voice's parameters, as the voice editor's menus name them: "tg1.voice.osc2.width"
  local paths = {}
  local function walk(list, n)
    for _, x in ipairs(list) do
      local it = type(x) == "table" and x or { nil, x }
      if it.menu then walk(layout.Menus[it.menu], it.same and n or it.param)       -- (a page of a part: the same one)
      elseif it[2] and not it[2]:match("^@") then
        paths[#paths + 1] = (list.prefix .. it[2]):gsub("{(%w+)}", function(k) return k == "tg" and 1 or n end)
      end
    end
  end
  walk(layout.Menus.edit_voice)
  local function down() local _, d = S.voice_count(1) return d end
  local function voice(note)            -- the voice playing a note, or nil
    for k = 1, N.md_tg_voices(1) do
      local v = S.voice_info(1, k)
      if v and v.note == note then return v end
    end
  end
  -- its note let go: it fades by itself, or has ended (a voice's release may take a minute)
  local function let_go(note)
    wait_ms(40)
    local v = voice(note)
    return down() == 0 and (not v or not v.down and not v.sustained)
  end
  -- how loud it is: the most of some chunks (one has a part of a low note's cycle)
  local function peak()
    local most, t = 0, N.md_clock_us()
    while N.md_clock_us() - t < 30000 do most = math.max(most, N.md_tg_peak(1)) end
    return most
  end
  local function quiet() S.silence(1) wait_ms(20) end

  check(next(fault.counts) == nil, "no error as it started", table.concat(fault.summary(), "; "))
  quiet()
  check(type(core.Name) == "string" and core.PerBank >= 1 and core.MaxBank >= 1, "a name, a bank")
  check(S.bank_valid(1) and #S.bank_name(1) > 0, "bank 1")
  check(S.load_bank_voice(1, 1, 1), "a voice from it")
  local trim = function(s) return (s:gsub("%s+$", "")) end
  check(#S.voice_name(1) > 0 and trim(S.voice_name(1)) == trim(S.bank_voice_name(1, 1)), "its name", S.voice_name(1))
  S.set(1, "volume", 100)

  -- notes
  S.note_on(1, 60, 100)
  wait_ms(begun(300))
  check(sounding() == 1 and down() == 1, "a note", sounding())
  check(N.md_tg_peak(1) > 0.001, "heard", N.md_tg_peak(1))
  local i = voice(60)
  check(i and i.note == 60 and i.down and i.sounding and i.level > 0, "its state", i and i.note)
  S.note_off(1, 60)
  check(let_go(60), "let go", sounding())
  quiet()
  N.md_tg_control(1, C.sustain, 1)
  S.note_on(1, 64, 100) wait_ms(20) S.note_off(1, 64) wait_ms(60)
  i = voice(64)
  check(not uses "sustain" or struck and not i or i and i.sustained and down() == 0, "held by the pedal", sounding())
  N.md_tg_control(1, C.sustain, 0)
  check(let_go(64), "and let go", sounding())
  quiet()
  local others = nil                    -- the other two pedals
  for _, pedal in ipairs { "sostenuto", "hold" } do
    S.note_on(1, 64, 100) wait_ms(20)
    N.md_tg_control(1, C[pedal], 1)
    S.note_off(1, 64) wait_ms(60)
    i = voice(64)
    if uses(pedal) and not (struck and not i or i and i.sustained and down() == 0) then others = pedal end
    N.md_tg_control(1, C[pedal], 0)
    if not let_go(64) then others = pedal .. ", let go" end
    quiet()
  end
  check(not others, "the other pedals", others)
  quiet()
  local most = N.md_tg_voices(1)        -- (a core may have three, or one)
  for _, n in ipairs { 36, 38, 39, 41, 45, 47, 48, 56 } do S.note_on(1, n, 90) end      -- (in a drum kit none of these ends another)
  wait_ms(begun(30))
  check(sounding() == math.min(8, most), "eight notes, or as many as it has", sounding())
  quiet()
  check(sounding() == 0 and N.md_tg_peak(1) < 0.01, "a panic", sounding())
  S.set(1, "mono", true)
  S.note_on(1, 60, 100) S.note_on(1, 67, 100) wait_ms(begun(30))
  check(down() >= 1 and sounding() >= 1 and (not uses "mono" or sounding() == 1), "mono", sounding())
  S.note_off(1, 67) S.note_off(1, 60)
  -- of several keys held, which sounds: after each of four, and as the one that sounds is let go, twice
  if uses "mono" and not struck then    -- (those go on for as long as it takes to ask)
    local function plays()
      wait_ms(20)
      for v = 1, most do
        local x = S.voice_info(1, v)
        if x and x.note >= 0 and x.sounding and x.down then return x.note end
      end
      return "-"
    end
    local Want = { last = "62 67 57 64 57 67", highest = "62 67 67 67 64 62", lowest = "62 62 57 57 62 64" }
    Want.synth = core.Name == "dexed" and Want.highest or Want.last
    for _, way in ipairs { "synth", "last", "highest", "lowest" } do
      S.set(1, "mono_priority", way)
      local got = {}
      for _, key in ipairs { 62, 67, 57, 64 } do S.note_on(1, key, 100) got[#got + 1] = plays() end
      for _ = 1, 2 do S.note_off(1, got[#got]) got[#got + 1] = plays() end
      got = table.concat(got, " ")
      check(got == Want[way], "mono, the key that sounds: " .. way, got)
      quiet()
      for _, key in ipairs { 62, 67, 57, 64 } do S.note_off(1, key) end
    end
    S.set(1, "mono_priority", "synth")
  end
  S.set(1, "mono", false)
  quiet()

  -- a soft layer (layers.lua): the note's gain from its start, and none past the fade
  if uses "note_gain" then
    S.set(1, "note_high", 59)
    S.set(1, "note_fade.width", 12)
    S.note_on(1, 48, 100) wait_ms(begun(200))
    local full = peak()
    quiet()
    S.layer_gain(1, "note", function() return 0.25 end)
    S.note_on(1, 48, 100) wait_ms(begun(200))
    local soft = peak()
    i = voice(48)
    check(i and math.abs(i.gain - 0.25) < 1e-3 and soft > 0 and soft < 0.5 * full, "a soft layer's gain",
          ("%.4f of %.4f"):format(soft, full))
    quiet()
    S.layer_gain(1, "note", nil)
    S.note_on(1, 70, 100) wait_ms(20)
    check(sounding() == 0, "faded to nothing: no voice", sounding())
    S.set(1, "note_high", 127)
    S.set(1, "note_fade.width", 0)
  end

  -- every TG parameter, over its range
  local names = {}
  for name, p in pairs(S.params) do if p.setting then names[#names + 1] = name end end
  table.sort(names)
  S.note_on(1, 55, 100)
  for _, name in ipairs(names) do
    local p, was = S.params[name], S.get(1, name)
    S.param(1, name, p.min) wait_ms(4)
    S.param(1, name, p.max) wait_ms(4)
    S.set(1, name, was)
    N.md_watchdog_kick()
  end
  S.set(1, "volume", 100)
  quiet()
  S.note_on(1, 60, 100) wait_ms(begun(100))
  check(sounding() == 1 and N.md_fx_not_finite() == faults, "every TG parameter moved", N.md_fx_not_finite())
  quiet()

  -- the voice's parameters, as the menus and targets have them
  S.load_bank_voice(1, 1, 1)
  local bad
  for _, path in ipairs(paths) do
    local t, why = targets.find(path)
    local p = t and layout.range_of(t)
    local was = t and t.get(1)
    if not p then bad = bad or path .. ": " .. tostring(why)
    else
      for _, v in ipairs { t.min, t.max, was } do
        if not t.set(1, v) or t.get(1) ~= v then bad = bad or path .. " " .. v end
      end
    end
  end
  check(#paths > 0 and not bad, "the voice's parameters", bad)

  -- the voice, copied and kept
  S.load_bank_voice(1, 1, 1)            -- (some parameters set others too)
  local before, copy = S.voice_hash(1), S.voice_copy(1)
  local t
  for _, path in ipairs(paths) do       -- (a list of files may have one)
    t = targets.find(path)
    if t.min < t.max then break end
  end
  t.set(1, t.get(1) == t.max and t.min or t.max)
  local edited = S.voice_hash(1)
  check(edited ~= before, "a voice edited")
  local text = performance.text()
  check(S.voice_paste(1, copy) and S.voice_hash(1) == before, "put back")
  local root, err = perffile.run(text, "test.lua")
  local perf = root and perffile.parse(root, N.md_tg_count())
  check(perf ~= nil, "a performance's text", err)
  if perf then
    for _, row in ipairs(perffile.tg_schema) do
      if core.VoiceKeys[row[1]] then S.set(1, row[1], perffile.lookup(perf.tg[1], row[1])) end
    end
  end
  check(S.voice_hash(1) == edited, "the voice through a performance file")
  local json = perf and perfjson.text("tg", perfjson.tg(perf.tg[1]))
  check(json and json:find('"voice_data"', 1, true) and perfjson.read(json, "tg"), "and its JSON")
  check(S.voice_random(1) and #S.voice_name(1) > 0, "a random voice")
  local seen, most_seen = {}, 0
  for _ = 1, 40 do
    S.voice_random(1)
    local x = S.voice_hash(1)
    seen[x] = (seen[x] or 0) + 1
    most_seen = math.max(most_seen, seen[x])
  end
  check(most_seen <= 25, "and another, each time or nearly", most_seen)
  S.load_bank_voice(1, 1, 1)
  check(S.voice_hash(1) == before, "the bank's voice again")

  -- kept in the user's own bank, and stored there; another in its place on the card is had after a reset
  if core.OwnBank then
    local Own, path = core.OwnBank, "SD:/voices/" .. core.Name .. ".lua"
    os.remove(path)
    check(S.store_voice(1, 1, 1) == nil and S.bank_valid(Own) == (S.bank_voice_name(Own, 1) ~= ""), "a bank that is built in is not written")
    S.set_voice_name(1, "Kept one")
    local kept = S.voice_hash(1)
    local b, n, there = S.keep_voice(1)
    check(b == Own and n and not there and S.get(1, "bank") == Own and S.get(1, "voice") == n, "a voice kept", tostring(n))
    b, n, there = S.keep_voice(1)
    check(b == Own and there, "not twice", tostring(n))
    S.set(1, "bank", 1) S.set(1, "voice", 1)
    check(menu.go("/TG1/Edit Voice/Store"), "Store in the menu")
    local jobs = require "jobs"
    local function stored() while jobs.busy() do jobs.tick() end end      -- (a job does it)
    menu.event("up") menu.event("select") stored()
    check(S.get(1, "bank") == Own and S.get(1, "voice") == n + 2 and trim(S.bank_voice_name(Own, n + 2)) == trim(S.voice_name(1)),
          "stored from the menu, a place after the first free one", S.get(1, "voice"))
    local told, more, where = menu.message_text()
    check(told == "Stored in bank" and more == "" and where:match("^%d+:%d+ "), "and said, on a line of its own", told .. "/" .. more .. "/" .. where)
    -- (a place that has a voice is asked for first: No there, and back at the choice)
    local at, held = n + 2, trim(S.bank_voice_name(Own, n + 2))
    S.set_voice_name(1, "Another")
    menu.go("/TG1/Edit Voice/Store")
    local first = S.bank_voice_name(Own, at)
    menu.event("select")
    check(trim(select(3, menu.shown_text())) == "No" and S.bank_voice_name(Own, at) == first, "Store over a voice asks", (select(3, menu.shown_text())))
    menu.event("select")
    check(trim(S.bank_voice_name(Own, at)) == held and menu.path() == "/TG1/Edit Voice/Store", "No: nothing stored", menu.path())
    menu.event("select") menu.event("up") menu.event("select") stored()
    check(trim(S.bank_voice_name(Own, at)) == "Another" and menu.path() == "/TG1/Edit Voice", "Yes: stored", trim(S.bank_voice_name(Own, at)))
    S.set_voice_name(1, held) S.store_voice(1, Own, at)
    menu.dismiss()
    check(S.bank_next(1, false) == Own and S.bank_next(Own, true) == 1, "stepped to, at the banks' end")
    local list = datafile.run(datafile.read(path), path, {})
    check(list and list[n] and list[n].name == "Kept one" and S.load_bank_voice(1, Own, n) and S.voice_hash(1) == kept, "the voice from there, and from its file")
    check(#fault.problems == 0 or fault.problem_count == problems, "with nothing to say", fault.summary()[1])
    S.set(1, "bank", 1) S.set(1, "voice", 1)
  end
  S.load_bank_voice(1, 1, 1)
  local late = N.md_clock_us() + 20000000               -- (what the voice names is got ready first: prepare.lua)
  while S.voice_waits(1) and N.md_clock_us() < late do N.md_watchdog_kick() core.tick() end

  -- its parameters that move at audio rate: a curve's value is heard, what is set stays
  bad = nil
  for _, x in ipairs(paths) do
    local t = targets.find(x)
    if t and t.curve then
      local was, id, tg, arg, scale = t.get(1), targets.curve(t, 1)
      local to = was == t.max and t.min or t.max
      local slot, why = curves.play { target = t.path, points = { { 0, to } } }
      wait_ms(60)
      local moved = curves.value(id, tg, arg, scale, true)
      local function off(v, x) return math.abs(v - x) > 1e-6 * math.abs(x) end        -- (the engine's are floats)
      if not slot or off(moved, to) or t.get(1) ~= was then bad = ("%s: %s, %s"):format(x, tostring(moved), tostring(why)) end
      curves.stop(slot)
      if off(curves.value(id, tg, arg, scale, true), was) then bad = x .. ": not back" end
    end
  end
  check(not bad, "its parameters at audio rate", bad)

  -- its own settings of a TG, as its description has them move
  bad = nil
  for _, row in ipairs(core.spec.bare and {} or core.spec.tg or {}) do
    local t = targets.find("tg1." .. core.Name .. "." .. row[1])
    if not t or (t.curve ~= nil) ~= (row.move == "audio" or row.move == "note") or (t.fixed == true) ~= (row.move == "no") then bad = row[1] end
  end
  check(not bad, "its TG's settings move as it says", bad)

  -- the core's curve targets
  local host = { tg_param = true, master_volume = true, fx = true }
  bad = nil
  for name in pairs(curves.Targets) do
    if not host[name] then
      local c = targets.find("tg1." .. name)
      local info = curves.TargetInfo[curves.Targets[name]]
      if not c or not c.curve or c.min ~= info.min or c.max ~= info.max or c.get(1) ~= 0 then bad = name end
    end
  end
  check(not bad, "its curve targets", bad)

  -- what every synth has: brighter and longer (feel), which move its voice, and give it back
  for _, name in ipairs { "brighter", "longer" } do
    local t = targets.find("tg1." .. name)
    local ok = t ~= nil and t.set(1, 99) and t.applied(1) == 99
    check(ok and t.set(1, 0) and t.applied(1) == 0 and t.get(1) == 0, "it has " .. name)
    if name == "brighter" and S.voice_lift and not core.spec.bare then           -- (its top lifted: gone with the voice)
      t.set(1, 99)
      S.voice_init(1)
      check(t.applied(1) == 0, "brighter: gone with the voice", t.applied(1))
    end
  end

  check(menu.go("/TG1/Edit Voice"), "the voice editor's menu")
  -- a control that it does not obey has no menu
  bad = nil
  for name, control in pairs { Detune = "detune", ["Pitch Bend"] = "pitch_bend", Portamento = "portamento",
                               ["Poly/Mono"] = "mono", Modulation = "controllers", Overdrive = "overdrive" } do
    if (menu.go("/TG1/" .. name) == true) ~= core.uses(control) then bad = name end
  end
  check(not bad, "the menus of the controls that it obeys, and no others", bad)
  menu.event("home")
  performance.reload()
  check(fault.problem_count == problems, "no problem reported",
        fault.problems[#fault.problems] and fault.problems[#fault.problems].text)
  return checks.done()
end

return M
