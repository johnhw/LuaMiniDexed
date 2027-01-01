-- For tests/core-grain.sh, on the card as lua/graintest.lua: "lua require('graintest').NAME()"
local S, N = require "synth", require "native"
local menu, fault = require "menu", require "fault"
local M = {}

local function engine(tg)               -- the sound's number, and its frames
  for _, l in ipairs(S.dump()) do
    local clip, frames = l:match("^engine tg" .. tg .. " grain sound (%d+) of (%d+) frames")
    if clip then return tonumber(clip), tonumber(frames) end
  end
end
local function shown() return (table.concat({ menu.shown_text() }, "|"):gsub(" +", " ")) end

function M.ready()
  for tg = 1, N.md_tg_count() do if S.voice_waits(tg) then return false end end
  return true
end
function M.boot()
  local names = {}
  for b = 1, 9 do if S.bank_valid(b) then names[#names + 1] = S.bank_name(b) end end
  print("BANKS", table.concat(names, "|"), S.bank_voice_name(2, 1), S.bank_voice_name(3, 1))
  for _, p in ipairs(fault.problems) do if p.where:match("^Sound") then print("SAID", p.text) end end
  local _, frames = engine(1)
  print("BOOT", frames, S.voice_name(1), engine(3) == 0, S.voice_name(3))
  print("SHARED", engine(2) > 0, engine(4) == engine(2), select(2, engine(2)))
end
function M.change()                     -- another sound: what is there plays on until it is read
  S.note_on(1, 60, 100)
  M.was = engine(1)
  print("CHANGE", S.voice_put(1, "sound.file", "more_of_it/stereo.wav"), S.voice_waits(1), engine(1) == M.was)
end
function M.changed()
  local clip, frames = engine(1)
  print("CHANGED", clip ~= M.was, frames, N.md_tg_peak(1) > 0.0005, N.test.md_test_grains(1) > 0)
  S.note_off(1, 60)
end
function M.menus()
  print("MENU", menu.go("/TG1/Edit Voice/Sound/File"), shown())
  menu.go("/TG1/Edit Voice/Sound/Root")
  print("ROOT", shown())
  menu.go("/TG1/Edit Voice/Grains/Scan")
  print("SCAN", shown())
end
function M.quiet() return N.test.md_test_grains(1) == 0 end
function M.single()                     -- a script's own, and what it may not say
  print("SINGLE", S.grain(1, { at = 10, size = 400, pitch = 7, pan = -50, reverse = true }), S.grain(1, { size = 300, delay = 100 }), N.test.md_test_grains(1))
  print("WRONG", S.grain(1, { size = "long" }))
  print("WRONG2", S.grain(99, {}))
  local n = 0
  while S.grain(1, { size = 500 }) do n = n + 1 end
  print("MOST", n + 2 == math.min(128, 8 * N.md_tg_voices(1)), n + 2)
end
function M.notes()                      -- every TG, as many notes as it has, dense
  for tg = 1, N.md_tg_count() do
    S.voice_put(tg, "grain.rate", 100)
    for key = 1, 16 do S.note_on(tg, 40 + key, 100) end
  end
end
function M.playing()
  local all, nan = true, false
  for tg = 1, N.md_tg_count() do
    local peak = N.md_tg_peak(tg)
    if not (peak > 0.0005) then all = false end
    if peak ~= peak then nan = true end
  end
  print("NOTES", all, nan)
end
-- What another TG plays: TG 4 turned down and heard through TG 5's grains; frozen; and its notes over
local function peak(tg)
  local most = 0
  require("tests.pump").wait(150, function() most = math.max(most, N.md_tg_peak(tg)) end)
  return most
end
function M.live()
  S.silence(4) S.silence(5)
  S.set(4, "volume", 0)
  S.set(5, "voice_data", nil)
  S.load_bank_voice(5, 1, 13)
  S.voice_put(5, "sound.tg", 4)
end
function M.live_notes()
  S.note_on(4, 60, 100) S.note_on(5, 60, 100)
  require("tests.pump").wait(300)
  local through, own = peak(5) > 0.001, peak(4) == 0
  S.voice_put(5, "sound.freeze", true)
  S.silence(4)
  require("tests.pump").wait(600)
  local frozen = peak(5) > 0.001
  S.voice_put(5, "sound.freeze", false)
  require("tests.pump").wait(1200)
  print("LIVE", through, own, frozen, peak(5) < 0.0001, S.voice_name(5))
  S.set(4, "volume", 100)
  menu.go("/TG5/Edit Voice/Sound/TG")
  print("LIVETG", shown())
end
-- Two TGs taken from another performance, one made of the other: of that one, where it is now
function M.taken()
  local function tg(sound) return { core = { grain = { voice_data = { name = "Taken", sound = sound } } }, synth = "grain" } end
  local performance = require "performance"
  local root = { tg = { tg { shape = "bells" }, tg { tg = 1 }, tg { tg = 7 } } }
  local peek = { name = "Other", scripts = "", p = require("perffile").parse(root, 1), tgs = { {}, {}, {} } }
  assert(performance.take(peek, { { tg = 1, to = 6 }, { tg = 2, to = 7 }, { tg = 3, to = 8 } }, function(ok)
    print("TAKEN", ok, S.voice_get(7, "sound.tg"), S.voice_get(8, "sound.tg"))
  end))
end
function M.saved()
  local d = S.get(1, "voice_data")
  print("SAVED", d.sound.file, d.grain.rate, S.get(3, "voice_data").sound.file)
end
return M
