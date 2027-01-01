-- For tests/core-pad.sh, on the card as lua/padtest.lua: "lua require('padtest').NAME()"
local S, N = require "synth", require "native"
local menu, fault = require "menu", require "fault"
local M = {}

local function engine(tg)               -- the wave's number, and the pitch of its file
  for _, l in ipairs(S.dump()) do
    local wave, pitch = l:match("^engine tg" .. tg .. " pad wave (%d+) of ([%d.]+) Hz")
    if wave then return tonumber(wave), tonumber(pitch) end
  end
end
local function free() return N.test.md_test_wave_memory() end
local function heard(tg) return N.md_tg_peak(tg) > 0.0005 end
local function shown() return (table.concat({ menu.shown_text() }, "|"):gsub(" +", " ")) end

-- Whether every TG has what its voice names (or knows that there is no getting it)
function M.ready()
  for tg = 1, N.md_tg_count() do if S.voice_waits(tg) then return false end end
  return true
end

local waves
function M.boot()
  local names = {}
  for b = 1, 9 do if S.bank_valid(b) then names[#names + 1] = S.bank_name(b) end end
  print("BANKS", table.concat(names, "|"), S.bank_voice_name(2, 1), S.bank_voice_name(3, 1))
  for _, p in ipairs(fault.problems) do if p.where:match("^Wave") then print("SAID", p.text) end end
  local w1, hz = engine(1)
  print("BOOT", w1 > 0, ("%.0f"):format(hz), S.voice_name(1), engine(2) > 0, engine(3) == 0, S.voice_name(3))
  print("SHARED", engine(4) == engine(2), engine(4) ~= w1)
  S.note_on(2, 60, 100)
end
function M.change()                     -- a wider band is another wave: the old one plays until it is there
  waves = engine(2)
  print("CHANGE", S.voice_put(2, "wave.bandwidth", 90), S.voice_waits(2), engine(2) == waves, heard(2))
  -- (what the engine is given one by one waits with it, and comes with it)
  S.voice_put(2, "level", -3)
end
function M.changed()
  print("CHANGED", engine(2) ~= waves, heard(2), S.voice_number(2, "level"))
  S.note_off(2, 60)
end
function M.passed()                     -- a knob that goes on: one wave is made, not one for each step
  waves = engine(1)
  for i = 41, 60 do S.voice_put(1, "wave.bandwidth", i) end
  print("PASSED", S.voice_waits(1))
end
function M.menus()
  print("MENU", menu.go("/TG1/Edit Voice/Wave/File"), shown())
  menu.go("/TG1/Edit Voice/Wave/Root")
  print("ROOT", shown())
  menu.go("/TG1/Edit Voice/Wave/Shape")
  print("SHAPE", shown())
end
-- What moves each note by itself (src/lua/notemod.lua): its menus, and a key's own pressure over MIDI
function M.routes()
  S.load_bank_voice(1, 1, 2)            -- (Slow Sweep: the first is from an envelope to the filter)
  for _, name in ipairs { "Source", "By", "Target", "Depth" } do
    menu.go("/TG1/Edit Voice/Routes/Route 1/" .. name)
    print("ROUTE", shown())
  end
  S.voice_put(1, "route2.target", "fine")
  S.voice_put(1, "route2.source", "aftertouch")
  S.voice_put(1, "route2.depth", 7.5)
  menu.go("/TG1/Edit Voice/Route 2/Depth")
  print("ROUTE2", shown())
  local r = S.get(1, "voice_data").route2
  print("ROUTEFILE", r.source, r.by, r.target, r.depth)
  S.voice_put(1, "lfo2.sync", "1/8d")
  menu.go("/TG1/Edit Voice/LFO 2/Sync")
  print("SYNC", shown(), S.get(1, "voice_data").lfo2.sync)
  S.voice_put(1, "route2.target", "level")
  S.voice_put(1, "route2.depth", -72)
end
function M.unpressed() M.was, M.now = N.md_tg_peak(1), nil end
-- Whether the pressure has made the note quiet: waited for, as QEMU's sound is far behind the clock. (Each look is at
-- what was heard since the last one; 0 is none made since, not a quiet one)
function M.quiet()
  local peak = N.md_tg_peak(1)
  if peak > 0 then M.now = peak end
  return M.now ~= nil and M.now < 0.1 * M.was
end
function M.pressed() print("PRESSED", M.was > 0.001, M.quiet()) S.load_bank_voice(1, 1, 1) end
function M.saved()
  local d = S.get(1, "voice_data").wave
  print("SAVED", d.file, d.bandwidth, d.shape == nil, S.get(3, "voice_data").wave.file)
end
function M.all()
  require("samples").lists.samples.keep = 0
  print("FREE", free() > 5e6)
  for tg = 1, N.md_tg_count() do S.load_bank_voice(tg, 1, (tg - 1) % 16 + 1) end
end
function M.notes()
  for tg = 1, N.md_tg_count() do for k = 1, 4 do S.note_on(tg, 36 + tg + 7 * k, 90) end end
end
function M.playing()
  local all, given = true, true
  for tg = 1, N.md_tg_count() do all, given = all and S.voice_count(tg) == 4, given and engine(tg) > 0 end
  print("NOTES", all, given)
  for tg = 1, N.md_tg_count() do S.silence(tg) end
end
function M.other()                      -- a performance: the wave of the one before is not heard under its name
  local was = engine(1)
  require("performance").reload(function()
    print("OTHER", was > 0, S.voice_name(1), S.voice_waits(1), engine(1) == 0, S.voice_number(1, "level"))
  end)
end
function M.its() print("ITS", engine(1) > 0, S.voice_waits(1)) end
function M.again() print("AGAIN", engine(1) > 0, S.voice_name(1)) end
return M
