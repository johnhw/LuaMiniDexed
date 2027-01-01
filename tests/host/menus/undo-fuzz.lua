-- undo-fuzz.lua REPO OUT SEED ROUNDS: changes through the menus at random, one to eight a round, then every step
-- undone: the performance must be as it was; and redone: as it was after them. A failure names its seed and what was done.

local repo, out, seed, rounds = arg[1], arg[2], tonumber(arg[3]), tonumber(arg[4])
local here = arg[0]:match("^(.*)/[^/]*$")
local Tones = 8
local world = dofile(here .. "/world.lua")(repo, out, out .. "/card" .. seed,
                                           { cores = { "dexed", "pad", "sampler", "sid" }, tgs = Tones })
world.start()

local cores = require "cores"
local fault = require "fault"
local menu = require "menu"
local performance = require "performance"
local perffile = require "perffile"

math.randomseed(seed)
local random = math.random

-- Three performances to turn through, with synths and routes in them
world.put("SD:/performance.lua", "return { tg = { { channel = 1 } } }")
for id = 2, 4 do
  local tgs = {}
  for tg = 1, Tones do
    local core = cores.list[random(#cores.list)].Name
    local voice = core == "dexed" and "voice = " .. random(3) or ("core = { %s = { voice = %d } }"):format(core, random(3))
    tgs[tg] = ("{ synth = %q, channel = %d, volume = %d, %s }"):format(core, tg, random(127), voice)
  end
  world.put(("SD:/performance/001_One/%06d_P%d.lua"):format(id, id), ("return { tg = { %s }, mod = { routes = { "
    .. "{ source = 'macro1', target = 'voice.filter.cutoff', depth = 30 }, "
    .. "{ source = 'mod_wheel', target = 'tg1.delay_ms', depth = 60 } } } }"):format(table.concat(tgs, ", ")))
end
performance.choose_bank(1)
performance.select(2)                   -- (as it starts every TG is off: a performance so loads as TG1 on every channel)
world.settle()

local function value_of(row)
  if row[2] == "bool" then return random(2) == 1 end
  if row[2] == "choice" then return row.choices[random(#row.choices)] end
  return row.min + math.floor(random() * (row.max - row.min))
end
local function at(path) assert(menu.go(path)) end
local function set(path, v)
  at(path)
  menu.set_value(v)
end
local function pick(list) return list[random(#list)] end

local Settings = { "volume", "pan", "cutoff", "detune", "delay_ms", "mono", "reverb_send", "note_shift", "portamento.time",
                   "pitch_bend.range", "polyphony", "mod_wheel.range", "note_filter.every", "note_filter.offset" }
local AllItems = { "Cutoff", "Channel", "Poly/Mono", "Phase", "Bend Range", "Polyphony", "Volume", "Pan" }
local Effects = { "Reverb/Size", "Delay/Feedback", "Chorus/Rate", "Delay/Sync left", "Reverb/Type", "EQ/Low gain" }

-- What may be done: each fn returns what it was
local Changes = {
  function()                            -- (a set over MIDI is a step too: menu.put)
    local tg, core = random(4), pick(cores.list).Name
    menu.put(("tg%d.synth"):format(tg), core)
    return ("TG%d: %s"):format(tg, core)
  end,
  function()
    local tg, path = random(4), pick(Settings)
    local v = value_of(perffile.by_path[path])
    menu.put(("tg%d.%s"):format(tg, path), v)
    return ("TG%d %s = %s"):format(tg, path, tostring(v))
  end,
  function()                            -- (a parameter of the synth it plays)
    local tg, list = random(4), {}
    for _, p in ipairs((require("corespec").params(cores.of(tg).spec.voice))) do
      if p.row.min then list[#list + 1] = p end
    end
    if #list == 0 then return "nothing" end
    local p = pick(list)
    local v = value_of { "number", min = p.row.min, max = p.row.max }
    menu.put(("tg%d.voice.%s"):format(tg, p.path), v)
    return ("TG%d voice %s = %s"):format(tg, p.path, v)
  end,
  function()
    local tg, v = random(4), random(3)
    menu.put(("tg%d.voice"):format(tg), v)
    return ("TG%d voice %d"):format(tg, v)
  end,
  function()
    local tg, item, up = random(4), pick { "Bank", "Voice" }, pick { "up", "down" }
    at(("/TG%d/%s"):format(tg, item))
    menu.event(up)
    return ("TG%d %s %s"):format(tg, item, up)
  end,
  function()
    local tg, n = random(3), random(3)
    set(("/TG%d/Unison/Voices"):format(tg), n)
    return ("TG%d unison %d"):format(tg, n)
  end,
  function()
    local tg, item, v = random(3), pick { "Detune", "Spread" }, random(30)
    set(("/TG%d/Unison/%s"):format(tg, item), v)
    return ("TG%d unison %s %d"):format(tg, item, v)
  end,
  function()
    local tg = random(4)
    at(("/TG%d/Edit Voice/Randomize"):format(tg))
    menu.event("select")
    return ("TG%d randomize"):format(tg)
  end,
  function()
    local n = random(#cores.list) - 1
    set("/All TGs/Synth", n)
    return "every synth " .. n
  end,
  function()
    local up = pick { "up", "down" }
    at("/All TGs/Voice")
    menu.event(up)
    return "every voice " .. up
  end,
  function()
    local item, v = pick(AllItems), random(16)
    if not menu.go("/All TGs/" .. item) then return "no synth has " .. item end
    menu.set_value(v)
    return ("every %s %d"):format(item, v)
  end,
  function()
    local up = pick { "up", "down" }
    at("/Performance/Load")
    menu.event(up)
    world.settle()
    return "load " .. up
  end,
  function()
    at("/Performance/Randomize")
    menu.event("select")
    return "randomize every TG"
  end,
  function()
    local n, v = random(8), random(127)
    set("/Performance/Macros/Macro " .. n, v)
    return ("macro %d = %d"):format(n, v)
  end,
  function()
    local item, v = pick(Effects), random(5)
    set("/Effects/" .. item, v)
    return ("%s %d"):format(item, v)
  end,
}

local function compare(what, round, done, want)
  local got = performance.text()
  if got == want then return true end
  print(("FAILED: seed %d, round %d, %s: %s"):format(seed, round, what, table.concat(done, "; ")))
  local a, b, shown = want:gmatch("[^\n]+"), got:gmatch("[^\n]+"), 0
  for line in a do
    local other = b()
    if line ~= other and shown < 4 then
      shown = shown + 1
      print("  was " .. line:sub(1, 200))
      print("  is  " .. tostring(other):sub(1, 200))
    end
  end
  return false
end

local changed = 0
for round = 1, rounds do
  menu.undo_clear()
  local before, done = performance.text(), {}
  for i = 1, random(8) do
    done[i] = pick(Changes)()
    world.tick(random(3))
    if random(2) == 1 then world.wait(1000) end         -- (else one step with the next, if it is on the same item)
  end
  world.tick(2)
  local after = performance.text()
  if after ~= before then changed = changed + 1 end
  while menu.undo_count() > 0 do
    assert(menu.undo())
    world.settle()
  end
  if not compare("undone", round, done, before) then os.exit(1) end
  while select(2, menu.undo_count()) > 0 do
    assert(menu.redo())
    world.settle()
  end
  if not compare("redone", round, done, after) then os.exit(1) end
end
if #fault.problems > 0 or changed < rounds / 2 then
  print(("FAILED: seed %d: %d of %d rounds changed something; problems:"):format(seed, changed, rounds))
  for _, p in ipairs(fault.problems) do print("  " .. p.where .. ": " .. p.text) end
  os.exit(1)
end
print(("ok: undo and redo, seed %d: %d rounds"):format(seed, rounds))
