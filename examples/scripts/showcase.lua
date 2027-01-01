-- showcase.lua: eight performances that show what the instrument can do, each about one thing. Each plays a short phrase by itself until you
-- strike a key: then the tune is yours, and what accompanies it goes on. The display says what to try.
--
-- They are bank 126, Showcase (Performance > Load); each loads this script. Nothing begins by itself unless one of them is loaded.
--
-- Menu: Showcase (at the end of the main menu)
--   Next       the next one that this kernel has the synths for; Previous
--   By Itself  Off: silent until you play
--   Again      how many seconds after your last key it takes the tune up again; Off: not at all
--
-- Actions: showcase_next, showcase_prev. controls.buttons = { { pin = 16, click = "showcase_next" } }
--
-- A phrase is below, in the table Shows, under its performance's name. To show one of your own: copy the script under another name,
-- and the performance, and write a phrase for it.

local actions = require "actions"
local hooks = require "hooks"
local menu = require "menu"
local performance = require "performance"
local sched = require "sched"
local sequence = require "sequence"

local cfg = performance.script_settings("showcase", { box = true,
  { "by_itself", "bool", true, label = "By Itself" },
  { "again", "number", 40, min = 0, max = 300, step = 10, label = "Again", format = function(v) return v == 0 and "Off" or v .. " s" end },
})

local Tune = 1                  -- the channel of what stops as you play

-- "C3:1 E3+G3:2@90 -:0.5": notes at once joined by +, the beats they last, their velocity (80). C3 is middle C. Returns where it ends
local Steps = { C = 0, D = 2, E = 4, F = 5, G = 7, A = 9, B = 11 }
local function line(seq, channel, beat, text)
  for keys, beats, velocity in text:gmatch "([^%s:]+):([%d.]+)@?(%d*)" do
    for letter, sign, octave in keys:gmatch "([A-G])([#b]?)(%-?%d)" do
      local key = (octave + 2) * 12 + Steps[letter] + (sign == "#" and 1 or sign == "b" and -1 or 0)
      assert(seq:add(beat, "note", channel, key, tonumber(velocity) or 80, beats * 0.92))
    end
    beat = beat + beats
  end
  return beat
end
-- "x..o": a drum, each sign a quarter of a beat: x struck hard, o softly
local function drum(seq, key, beat, text, hard, soft)
  for sign in text:gmatch "[xo.]" do
    if sign ~= "." then assert(seq:add(beat, "note", 10, key, sign == "x" and (hard or 105) or soft or 60, 0.2)) end
    beat = beat + 0.25
  end
end

-- [the performance's name] = its place, two lines of 16 signs that say what to do, its length in beats, its notes; hooks = true: its
-- notes come in as yours do (an arpeggiator has them)
local Shows = {
  ["Two Hands"] = { 1, "Low keys: bass", "High: tines, pad", 16, function(s)
    line(s, 1, 0, "D1:1.5 D1:0.5 A1:1 D1:1  Bb0:1.5 Bb0:0.5 F1:1 Bb0:1  G0:1.5 G0:0.5 D1:1 G1:1  A0:1.5 A0:0.5 E1:1 A1:1")
    line(s, 1, 0, "F3+A3+C4:1.5 E4:0.5 D4:2  D3+F3+A3:1.5 C4:0.5 A3:2  Bb3+D4:1.5 F4:0.5 D4:1 C4:1  C#4+E4:2 A3+G3:2")
  end },
  ["Four Knobs"] = { 2, "Macro 1: choir", "2 to 4: try them", 16, function(s)
    line(s, 1, 0, "C3+G3+E4:4  A2+E3+C4:4  F2+C3+A3:4  G2+D3+B3:3 D4:1")
  end },
  ["Beyond FM"] = { 3, "Mod wheel:", "the waves open", 16, function(s)
    line(s, 1, 0, "E2:0.5 E3:0.5 B2:0.5 E3:0.5 G3:0.5 E3:0.5 B3:1  C2:0.5 E3:0.5 G2:0.5 E3:0.5 G3:0.5 C4:0.5 B3:1")
    line(s, 1, 8, "A1:0.5 E3:0.5 A2:0.5 C3:0.5 E3:0.5 A3:0.5 G3:1  B1:0.5 F#3:0.5 B2:0.5 D#3:0.5 F#3:0.5 B3:0.5 A3:1")
    for k = 0, 16 do s:add(k * 15.8 / 16, "cc", 1, 1, math.floor(63.5 - 63.5 * math.cos(k * math.pi / 8))) end
  end },
  ["Falling Steps"] = { 4, "Hold a chord:", "it runs down", 16, function(s)
    line(s, 1, 0, "A2+C3+E3:4 F2+A2+C3:4 C2+G2+E3:4 G2+B2+D3:4")
  end, hooks = true },
  ["Night Drive"] = { 5, "Yours: the lead", "Wheel: brighter", 32, function(s)
    for bar, root in ipairs { "A", "A", "F", "G", "A", "A", "D", "E" } do
      line(s, 2, bar * 4 - 4, (("R1:0.5 R1:0.25 R1:0.25 R2:0.5 R1:0.5 R1:0.5 R2:0.25 R1:0.25 R1:0.5 R2:0.5"):gsub("R", root)))
      drum(s, 36, bar * 4 - 4, "x...x...x...x..o")
      drum(s, 38, bar * 4 - 4, bar % 4 == 0 and "....x.......x.xx" or "....x.......x...")
      drum(s, 42, bar * 4 - 4, "..o...o...o...o.", 90, 84)
      drum(s, 46, bar * 4 - 4, bar % 2 == 0 and "..............x." or "", 84)
    end
    drum(s, 49, 0, "x")
    line(s, 3, 0, "A2+C3+E3:8 F2+A2+C3:4 G2+B2+D3:4 A2+C3+E3:8 D2+F2+A2:4 E2+G#2+B2:4")
    line(s, 1, 0, "-:2 E4:1 A4:1 G4:1.5 E4:0.5 D4:1 C4:1 C4:3 D4:1 D4:4  -:2 E4:1 A4:1 C5:1.5 B4:0.5 A4:1 G4:1 F4:2 A4:2 G#4:3.5 -:0.5")
  end },
  ["Frozen Voices"] = { 6, "Hold low chords", "Wheel: vowels", 32, function(s)
    line(s, 1, 0, "D1+A1+F2:8@70 Bb0+F1+D2:8@70 G0+D1+Bb1:8@70 A0+E1+C#2:8@70")
  end },
  ["Old Friend"] = { 7, "Play it hard:", "it barks", 16, function(s)
    line(s, 1, 0, "F2+Eb3+G3+C4:1.5@70 C4:0.5 Eb4:1@95 F4:1 Bb1+D3+G3+C4:2.5@72 Bb3:0.5 G3:1  Eb2+D3+G3+Bb3:1.5@70 Bb3:0.5 D4:1@100 F4:1 Ab1+C3+G3+Bb3:2.5@74 G3:0.5 Eb3:1")
    for bar = 0, 3 do
      drum(s, 36, bar * 4, "x.....o.x.......", 76, 54)
      drum(s, 38, bar * 4, "....x..o....x..o", 62, 34)
      drum(s, 51, bar * 4, "x...o..ox...o..o", 50, 38)
    end
  end },
  ["Insert Coin"] = { 8, "Yours: the lead", "Wheel: width", 32, function(s)
    for bar, chord in ipairs { "C3 E3 G3 C4", "C3 E3 G3 C4", "A2 C3 E3 A3", "A2 C3 E3 A3", "F2 A2 C3 F3", "F2 A2 C3 F3", "G2 B2 D3 G3", "G2 B2 D3 G3" } do
      local keys, run = {}, {}
      for key in chord:gmatch "%S+" do keys[#keys + 1] = key end
      for i = 0, 31 do run[#run + 1] = keys[i % 4 + 1] .. ":0.125@70" end
      line(s, 2, bar * 4 - 4, table.concat(run, " "))
      local low = keys[1]:sub(1, 1)
      line(s, 3, bar * 4 - 4, (("R1:0.5 R1:0.5 R2:0.5 R1:0.5 R1:0.5 R1:0.5 R2:0.5 R1:0.5"):gsub("R", low)))
      drum(s, 36, bar * 4 - 4, "x.....x.x.......")
      drum(s, 38, bar * 4 - 4, "....x.......x..o", 100, 70)
      drum(s, 42, bar * 4 - 4, "x.x.x.x.x.x.x.x.", 70)
    end
    line(s, 1, 0, "G3:0.5 E4:1 D4:0.5 C4:0.5 D4:0.5 E4:1 G4:1.5 E4:0.5 C4:2  A3:0.5 E4:1 D4:0.5 C4:0.5 D4:0.5 E4:1 A4:1.5 G4:0.5 E4:2")
    line(s, 1, 16, "F4:0.5 F4:0.5 E4:0.5 D4:0.5 C4:1 A3:1 C4:1.5 D4:0.5 F4:2  G4:0.5 G4:0.5 F4:0.5 D4:0.5 B3:1 D4:1 G4:3 -:1")
  end },
}

local show                      -- that which the performance is, or nil
local seq, start_task, again_task
local yours = false             -- you have the tune

local function cancel(task) if task then task:cancel() end end
local function stop()
  cancel(start_task) cancel(again_task)
  if seq then seq:stop() end
  seq, start_task, again_task, yours = nil, nil, nil, false
end
local function start()
  start_task = nil
  if not cfg.by_itself or not show then return end
  seq = sequence.new { bar = 4, length = show[4] }
  show[5](seq)
  seq:play { loop = true, to = show.hooks and "hooks" or nil }
end
local function begin()
  stop()
  show = Shows[performance.name()]
  if not show then return end
  menu.message(("%d %s"):format(show[1], performance.name()), show[2], show[3], 6000, true)
  start_task = sched.after(900, start)          -- (a list gone past in Load plays nothing)
end

-- Your key: the tune is yours. After some time with none it goes on
local function give_back()
  again_task, yours = nil, false
  if seq and show and show.hooks then seq:play { loop = true, to = "hooks" } elseif seq then seq:mute(Tune, false) end
end
hooks.on("midi.note_on", function(_, _, _, msg)
  if msg.device == sequence.Device or not show then return end
  cancel(start_task) start_task = nil
  cancel(again_task) again_task = nil
  if seq and not yours then
    yours = true
    if show.hooks then seq:stop() else seq:mute(Tune) end
  end
  if seq and cfg.again > 0 then again_task = sched.after(cfg.again * 1000, give_back) end
end, { order = -50 })

-- Whether the kernel has the synths of a performance, as its text names them
local function playable(path)
  local f = io.open(path, "rb")
  if not f then return false end
  local text, by = f:read "*a", require("cores").by
  f:close()
  for name in text:gmatch 'synth = "([%w_]+)"' do if not by[name] then return false end end
  return true
end
-- (of the bank that plays now: wherever it was put on the card)
local function step(d)
  local where = performance.where()
  local folder = where.path and where.path:match "^(.*)/"
  if performance.bank() ~= where.bank or not folder then return menu.message("", "Showcase", "Load one first") end
  local id = where.id
  for _ = 1, 128 do
    id = (id + d - 1) % 128 + 1
    local file = performance.valid(id) and performance.listed_file(id)        -- (the built-in default is in none)
    if file and playable(folder .. "/" .. file) then performance.select(id) return end
  end
end

hooks.on("performance.applied", begin)
actions.register("showcase_next", function() step(1) end)
actions.register("showcase_prev", function() step(-1) end)
hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Showcase", cfg, { menu.command_item { name = "Next", format = function() return "Press: next" end, run = function() step(1) end },
    menu.command_item { name = "Previous", format = function() return "Press: back" end, run = function() step(-1) end }, "by_itself", "again" }))
end)

return { unload = stop }
