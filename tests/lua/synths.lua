-- Test of several synth cores in one kernel (cores.lua), a synth for each TG: "test synths", in a kernel
-- that has more than one (SYNTH_CORE="dexed pad sid" tests/run-core.sh). Whichever they are: each sounds on its TG, is
-- set, saved, loaded, stepped in the menus, moved by CCs, routes and curves and undone as its own, and what is
-- another's does not reach it. Its hash is of what was checked.

local actions = require "actions"
local config = require "config"
local cores = require "cores"
local curves = require "curves"
local fault = require "fault"
local json = require "json"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local N = require "native"
local P = require "performance"
local perffile = require "perffile"
local perfjson = require "perfjson"
local remote = require "remote"
local S = require "synth"
local sched = require "sched"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

-- What of the main loop is waited for here
local function tick()
  P.tick()
  sched.run()
  menu.tick()
  modmatrix.run()
  for _, c in ipairs(cores.list) do if c.tick then c.tick() end end
end

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, ...)
    h:add(what)
    if not ok then
      failed = failed + 1
      local more = {}
      for i = 1, select("#", ...) do more[i] = tostring((select(i, ...))) end
      log(("FAILED %s: %s"):format(what, table.concat(more, ", ")))
    end
    return ok
  end
  local function wait(ms) require("tests.pump").wait(ms, tick) end
  local function until_(ms, done)
    local limit = N.md_clock_us() + ms * 1000
    while N.md_clock_us() < limit and not done() do N.md_watchdog_kick() tick() end
    return done()
  end
  local function apply(root)
    local ok
    P.apply_table(root, nil, function(yes) ok = yes end)
    return until_(20000, function() return ok ~= nil end) and ok
  end
  -- How loud a TG gets with a note, which then ends
  local function sound(tg)
    local most = 0
    S.note_on(tg, 60, 100)
    until_(4000, function()
      most = math.max(most, N.md_tg_peak(tg))
      return most > 0.001
    end)
    S.note_off(tg, 60)
    return most
  end
  if not cores.several then
    log("one synth core: nothing to test")
    return true
  end
  local problems = fault.problem_count
  local before = P.capture()
  local count = N.md_tg_count()
  local first, others = cores.first, {}
  for i = 2, #cores.list do others[#others + 1] = cores.list[i] end

  -- A synth of each kind, on TGs 2, 3, ...
  check(apply({ tg = { { channel = 1 } } }) and S.synth(2) == first.Name, "a performance that names none: the first's")
  local on = {}                         -- [core] = its TG
  for i, c in ipairs(others) do
    local tg = i + 1
    if tg <= count then
      on[c] = tg
      check(S.set(tg, "synth", c.Name) and S.synth(tg) == c.Name and S.get(tg, "synth") == c.Name, "TG " .. c.Name)
      S.set(tg, "channel", tg)
      check(S.voice_name(tg) == S.bank_voice_name(1, 1, tg), "its first voice", S.voice_name(tg))
    end
  end
  check(S.play_synth(2, "none") == nil and S.play_synth(count + 1, first.Name) == nil and S.set(1, "synth", "none") == nil, "refused")
  for c, tg in pairs(on) do
    until_(8000, function() return not S.voice_waits(tg) end)
    check(sound(tg) > 0.001, c.Name .. " sounds")
  end
  check(sound(1) > 0, "and the first")

  -- Changes of synth while notes sound: they end, and the next ones play
  local two = others[1]
  local tg = on[two]
  for n = 1, 8 do S.note_on(tg, 40 + n * 3, 100) end
  S.play_synth(tg, first.Name)
  check(until_(1000, function() return S.voice_count(tg) == 0 end), "its notes end", S.voice_count(tg))
  S.note_on(tg, 60, 100)
  check(until_(1000, function() return (select(2, S.voice_count(tg))) == 1 end), "a key of the other")
  S.play_synth(tg, two.Name)
  S.note_off(tg, 60)
  wait(30)
  check((select(2, S.voice_count(tg))) == 0, "its key up is lost to none")
  N.md_tg_control(tg, targets.Control.sustain, 1)
  S.play_synth(tg, first.Name)
  S.note_on(tg, 60, 100)
  S.note_off(tg, 60)
  wait(30)
  check((S.voice_count(tg)) >= 1, "a pedal that is down holds on the other too")
  N.md_tg_control(tg, targets.Control.sustain, 0)
  S.play_synth(tg, two.Name)

  -- The overdrive, filter and compressor (tone.lua) of a synth that has them as the first has: they go with the
  -- TG from one to the other, by the same names, and are heard
  for c, at in pairs(on) do
    local rows, mine = perffile.schemas[c], perffile.schemas[first].by_path
    if rows.by_path.cutoff and mine.cutoff then
      S.play_synth(at, first.Name)
      -- (the compressor, never turned: on for the first, off for the others; turned, it goes with the TG)
      S.set(at, "compressor.enabled", true)
      S.play_synth(at, c.Name)
      check(S.get(at, "compressor.enabled") == false, c.Name .. ": the compressor is off")
      S.play_synth(at, first.Name)
      check(S.get(at, "compressor.enabled") == true, "and on, on the first")
      for _, set in ipairs { { "cutoff", 5 }, { "filter.mode", "ladder" }, { "overdrive", 3 }, { "compressor.enabled", false } } do S.set(at, set[1], set[2]) end
      S.play_synth(at, c.Name)
      check(S.get(at, "cutoff") == 5 and S.get(at, "filter.mode") == "ladder" and S.get(at, "overdrive") == 3 and S.get(at, "compressor.enabled") == false,
        c.Name .. ": the first's filter is its own")
      -- (its first voice, as loud as it gets)
      local function loud()
        local most, wait_for = 0, N.md_clock_us() + 1200 * 1000
        S.note_on(at, 72, 127)
        until_(3000, function() most = math.max(most, N.md_tg_peak(at)) return N.md_clock_us() > wait_for end)
        S.silence(at)
        wait(50)
        return most
      end
      local shut = loud()
      check(menu.put(("tg%d.cutoff"):format(at), 99) and S.get(at, "cutoff") == 99, "set, as in the menus", S.get(at, "cutoff"))
      local open = loud()
      check(shut > 0 and shut < 0.5 * open, "and heard", shut, open)
      local file = perffile.run(perffile.serialize((perffile.parse(P.capture(), count)), count), "x.lua").tg[at]
      local own = file.core and file.core[c.Name] or {}
      check(file.cutoff == nil and own.filter.mode == "ladder", "saved in its own table")
      check(file.overdrive == 3 and own.overdrive == nil, "but the overdrive, which is beside the volume")
      S.play_synth(at, first.Name)
      check(S.get(at, "cutoff") == 99 and S.get(at, "overdrive") == 3, "and back")
      S.play_synth(at, c.Name)
      for _, name in ipairs { "cutoff", "filter.mode", "overdrive", "compressor.enabled" } do S.set(at, name, rows.by_path[name][3]) end
    end
  end

  -- A voice's number to change on core c: a target of its own, not at its default
  local function number_of(c)
    for _, row in ipairs(c.spec.voice) do
      for _, r in ipairs(row.group and row or { row }) do
        if r[2] == "number" and (r.move == "audio" or r.move == "note") then
          return "voice." .. (row.group and row.group .. (row.count and "1" or "") .. "." or "") .. r[1], r
        end
      end
    end
  end
  local path, row = number_of(two)
  local full = ("tg%d.%s"):format(tg, path)
  local t = targets.find(full)
  check(t and t.min == row.min and t.max == row.max and targets.at(t, tg) == t and targets.at(targets.find(path), 1) == nil,
    "a parameter of its voice, that the first has not", path)
  local mid = math.floor((row.min + row.max) / 2)
  check(menu.put(full, mid) and t.get(tg) == mid, "set, as in the menus", t.get(tg))
  local edited = S.voice_hash(tg)
  S.play_synth(tg, first.Name)
  check(S.voice_hash(tg) ~= edited and t.set(tg, row.min) == nil, "not the other's")
  S.play_synth(tg, two.Name)
  check(S.voice_hash(tg) == edited and t.get(tg) == mid, "back: its voice as it was, edits and all", t.get(tg))
  check(N.md_curve_target(curves.TargetVoiceParam, tg, t.curve.param, 0) == mid, "and the engine has it")
  check(S.voice_paste(1, S.voice_copy(tg)) == nil, "a voice of another synth is not pasted")

  -- Every TG's, by one name
  check(actions.set("all." .. path, row.min) and t.get(tg) == row.min, "every TG's: those that have it")
  t.set(tg, mid)

  -- A route moves it while the TG plays that synth, and a curve
  local route = assert(modmatrix.route { source = "macro1", target = path, tg = tg, depth = 1 })
  modmatrix.set_macro(1, 127)
  local function applied() return N.md_curve_target(curves.TargetVoiceParam, tg, t.curve.param, 1) end
  check(until_(500, function() return math.abs(applied() - mid) > 0.5 end), "a route moves it", applied())
  S.play_synth(tg, first.Name)
  wait(60)
  S.play_synth(tg, two.Name)
  check(until_(500, function() return math.abs(applied() - mid) > 0.5 end), "and again when it is back", applied())
  modmatrix.remove(route)
  modmatrix.set_macro(1, 0)
  check(until_(500, function() return applied() == mid end), "no more: as it was set", applied())
  local slot = curves.play { target = full, points = { { 0, row.min }, { 60000, row.min } } }
  check(slot and until_(500, function() return applied() == row.min end), "a curve")
  S.play_synth(tg, first.Name)
  S.play_synth(tg, two.Name)
  wait(30)
  check(applied() == mid and not curves.state(slot), "which ends with the synth", applied())
  curves.stop(slot)

  -- CCs as they come: each synth's own
  for c, at in pairs(on) do
    for cc, what in pairs(c.CC) do
      local turned = what:match("^%-(.+)$")            -- ("-voice.env.rate4": the other way round)
      local x = targets.find(("tg%d.%s"):format(at, turned or what))
      x.set(at, turned and x.max or x.min)
      midi.play(0xB0 + at - 1, cc, 127)
      wait(5)
      check(x.get(at) == (turned and x.min or x.max), ("%s: CC %d is its %s"):format(c.Name, cc, what), x.get(at))
    end
  end

  -- Programs and banks
  for c, at in pairs(on) do
    midi.play(0xC0 + at - 1, 1, 0)
    check(S.get(at, "voice") == 2 and S.voice_name(at) == S.bank_voice_name(1, 2, at), c.Name .. ": a program change", S.voice_name(at))
    check(S.set(at, "bank", c.MaxBank + 5) == nil or S.get(at, "bank") == c.MaxBank, c.Name .. ": no bank past its last")
    S.set(at, "bank", 1)
  end

  -- Saved and loaded, as text and as JSON
  S.set(1, "volume", 77)
  local text = P.text()
  local root = P.capture()
  for c, at in pairs(on) do
    check(root.tg[at].synth == c.Name and root.tg[at].core[c.Name], c.Name .. ": in the file")
  end
  check(root.tg[1].synth == (first.Name ~= "dexed" and first.Name or nil), "the DX7 is not named")
  check(apply({ tg = {} }) and S.synth(tg) == first.Name, "another performance")
  check(apply(root) and P.text() == text, "and back: the same")
  check(select(3, perffile.parse(root, count))[1] == nil, "nothing said", select(3, perffile.parse(root, count))[1])
  local one = perfjson.read(perfjson.text("tg", perfjson.tg(perffile.parse(root, count).tg[tg])), "tg")
  check(one and one.synth == two.Name and one.core[two.Name], "JSON")
  -- (a kernel with one core writes no name; and one of a kernel with others)
  local p = perffile.parse({ tg = { { core = { [two.Name] = { voice = 2 } } }, { volume = 3 }, { synth = "zither", core = { zither = { a = 1 } } } } }, 3)
  check(p.tg[1].synth == two.Name and p.tg[1].voice == 2 and p.tg[2].synth == first.Name, "a file with no name for it", p.tg[1].synth)
  local again = perffile.serialize(p, 3)
  check(p.tg[3].synth == first.Name and again:find('synth = "zither"', 1, true) and again:find("a = 1", 1, true), "a synth that is not here: kept", again)

  -- The menus of each TG: every item, by name; the synth chosen there, and undone
  for c, at in pairs(on) do
    local shown, bad = 0, nil
    assert(menu.go(("/TG%d"):format(at)))
    for _, i in ipairs(menu.list().shown) do
      local item = menu.list().items[i]
      shown = shown + 1
      if not menu.go(("/TG%d/%s"):format(at, item.name)) then bad = bad or item.name end
      menu.go(("/TG%d"):format(at))
    end
    check(shown > 10 and not bad, c.Name .. ": its menu", shown, bad)
    check(menu.go(("/TG%d/Edit Voice"):format(at)) and #menu.list().items >= #c.spec.voice, c.Name .. ": its voice editor")
  end
  assert(menu.go(("/TG%d/Synth"):format(tg)))
  local at = 0
  for i, c in ipairs(cores.list) do if c == two then at = i end end
  menu.event("down")
  local now = S.synth(tg)
  check(now == cores.list[at - 1].Name and menu.path() == ("/TG%d/Synth"):format(tg), "stepped in the menu", now, menu.path())
  menu.event("back")
  -- (the DX7's has menus of its own in it: the operators, the pitch envelope, the LFO)
  local editor = ("/TG%d/Edit Voice"):format(tg)
  check(menu.go(editor) and (now == "dexed" and menu.go(editor .. "/OP1") or #menu.list().items >= #cores.by[now].spec.voice), "and the menu is that one's", now)
  assert(menu.undo())
  check(S.synth(tg) == two.Name and S.voice_hash(tg) ~= 0, "undone", S.synth(tg))
  menu.event("home")

  -- An NRPN for every TG, to a choice or a switch that one synth alone has
  for _, c in ipairs(cores.list) do
    for _, row in ipairs(perffile.schemas[c]) do
      local name = row[1]
      local t = targets.find("all." .. name)
      if perffile.schemas[c].mine[name] and t and t.choice and t.variants then
        S.play_synth(1, c.Name)
        config.set("midi.nrpn", { ["1:1"] = "all." .. name })
        for _, v in ipairs { 0, 127 } do
          midi.play(0xB0, 99, 1) midi.play(0xB0, 98, 1) midi.play(0xB0, 6, v)
          local list = t.row.choices
          local x = targets.at(t, 1)
          check(x and x.get(1) == (list and list[v == 0 and 1 or #list] or not list and v > 0), "an NRPN to all. " .. name, v)
        end
      end
    end
  end
  S.play_synth(1, first.Name)
  midi.play(0xB0, 99, 127) midi.play(0xB0, 98, 127)
  config.set("midi.nrpn", nil)

  -- Asked over MIDI
  local d = remote.description()
  local groups = {}
  for _, g in ipairs(d.groups) do groups[g.synth or ""] = (groups[g.synth or ""] or 0) + 1 end
  check(#d.synths == #cores.list and groups[two.Name] and groups[first.Name] and groups[""], "the description: whose each group is")
  check(json.encode(d) ~= nil, "as text")
  local b = remote.bank(1, at)
  check(b and b.voices[1] == S.bank_voice_name(1, 1, tg):gsub("%s+$", ""), "its bank", b and b.voices[1])

  -- The user's ways with the parameters: each synth its own
  local name = path:gsub("^voice%.", ""):gsub("1%.", ".")
  local user = { [name] = { step = 3 }, [first.Name] = { [name] = { step = 5 } }, nobodys = { hide = true } }
  local a, c = cores.params(first, user), cores.params(two, user)
  check(c[name].step == 3 and a[name].step == 5 and a.nobodys and not c.nobodys and not c[first.Name], "synth.params: whose each is")

  -- Random voices and random synths while every TG plays: nothing breaks
  local seed = 11
  local function r(n)
    seed = (seed * 16807) % 2147483647
    return seed % n + 1
  end
  for i = 1, 150 do
    local n = r(count)
    local what = r(6)
    if what == 1 then S.play_synth(n, cores.list[r(#cores.list)].Name)
    elseif what == 2 then S.voice_random(n)
    elseif what == 3 then S.program_change(n, r(128) - 1)
    elseif what == 4 then S.note_off(n, 30 + r(60))
    else S.note_on(n, 30 + r(60), r(127)) end
    if i % 5 == 0 then wait(3) end
  end
  for n = 1, count do S.silence(n) end
  check(until_(2000, function()
    for n = 1, count do if S.voice_count(n) > 0 then return false end end
    return true
  end) and N.md_fx_not_finite() == 0, "a random hour: silent at its end, and no bad sample")
  check(fault.problem_count == problems, "no problem", fault.problems[#fault.problems] and fault.problems[#fault.problems].text)

  check(apply(before), "as it was")
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
