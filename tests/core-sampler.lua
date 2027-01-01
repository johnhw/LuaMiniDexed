-- For tests/core-sampler.sh, on the card as lua/samplertest.lua: "lua require('samplertest').NAME()"
local S, N = require "synth", require "native"
local menu, targets, fault = require "menu", require "targets", require "fault"
local prepare, perffile = require "prepare", require "perffile"
local M = {}

local function engine(tg)
  for _, l in ipairs(S.dump()) do
    local font, preset = l:match("^engine tg" .. tg .. " sampler font (%d+) preset (%d+)")
    if font then return font .. ":" .. preset end
  end
end
local function font(tg) return tonumber(engine(tg):match("^%d+")) end
local function free() return N.test.md_test_font_memory() end
local function heard(tg) return N.md_tg_peak(tg) > 0.001 end
local function shown() return (table.concat({ menu.shown_text() }, "|"):gsub(" +", " ")) end

-- Whether every TG has what its voice names (or knows that there is no getting it)
function M.ready()
  for tg = 1, N.md_tg_count() do if S.voice_waits(tg) then return false end end
  return true
end

local before
function M.boot()
  local names = {}
  for b = 1, 9 do if S.bank_valid(b) then names[#names + 1] = S.bank_name(b) end end
  print("BANKS", table.concat(names, "|"), S.bank_voice_name(2, 3), S.bank_voice_name(2, 1) == "")
  for _, p in ipairs(fault.problems) do if p.where:match("^Soundfont") then print("SAID", p.text) end end
  print("BOOT", engine(1), S.voice_name(1), engine(2), engine(3), S.voice_name(3))
  before = free()
  S.note_on(2, 60, 100)
end
function M.load()               -- a font that nobody has yet: the note plays on, and the voice shows
  S.load_bank_voice(2, 2, 3)
  print("LOAD", S.voice_waits(2), font(2), S.voice_name(2), S.voice_get(2, "font.program"))
end
function M.loaded()
  print("LOADED", font(2) > 0, heard(2), free() < before)
  S.note_off(2, 60)
  S.load_bank_voice(1, 2, 41)
  print("SHARED", S.voice_waits(1), font(1) == font(2))
  prepare.Keep = 0
end
function M.kept()               -- (nobody has the first one any more: its memory is back)
  print("GIVENBACK", free() == before)
end
function M.menus()
  print("PRESET", menu.go("/TG2/Edit Voice/Soundfont/Preset"), shown())
  menu.go("/TG2/Edit Voice/Soundfont/File")
  local first = shown()
  menu.event("up")
  print("FILE", first, shown(), S.voice_waits(2))
  menu.event("down") menu.event("down")
  print("BUILTIN", shown(), S.voice_waits(2), engine(2))
  menu.undo()
end
function M.steps()
  print("UNDONE", font(2) > 0, S.get(2, "voice_data").font.file)
  menu.go("/TG2/Voice")
  S.set(2, "bank", 1) S.set(2, "voice", 16)
  menu.event("up")              -- (over the numbers that have no voice)
  print("STEP", S.get(2, "bank"), S.get(2, "voice"), S.voice_name(2))
  S.program_change(2, 38)
  print("NEAREST", S.get(2, "voice"), S.voice_name(2))
end
function M.saved()
  local t = perffile.run(require("performance").text(), "x").tg
  local gone = t[3].core.sampler.voice_data
  print("SAVED", t[1].core.sampler.voice_data.font.file, gone.font.file, gone.font.program, gone.name)
end
function M.passed()             -- a list gone through quickly: only the last is read
  local t = targets.find("tg2.voice.font.file")
  local open, n = require("fonts").lists.fonts.open, 0
  require("fonts").lists.fonts.open = function(...) n = n + 1 return open(...) end
  for v = 1, t.max do t.set(2, v) end
  t.set(2, 0)
  t.set(2, 1)
  M.opened = function() print("PASSED", n <= 1, t.get(2), font(2) > 0) require("fonts").lists.fonts.open = open end
end
function M.all()
  for tg = 1, N.md_tg_count() do S.voice_random(tg) S.load_bank_voice(tg, tg % 3 + 1, tg) end
end
function M.notes()
  for tg = 1, N.md_tg_count() do for n = 1, 40 do S.note_on(tg, 30 + n, 100) end end
end
function M.playing()
  print("NOTES", N.md_tg_count(), S.voice_count(1), heard(1), heard(8), N.md_fx_not_finite())
  for tg = 1, N.md_tg_count() do S.silence(tg) end
end
function M.quiet() print("QUIET", S.voice_count(1), N.md_tg_peak(1)) end
-- Half a second in the middle, half on the left, and as long again a millisecond late: recorded
function M.pans(pan, delay)
  local record, config = require "record", require "config"
  if pan == 64 then
    for path, v in pairs { mode = "once", source = "dry", seconds = 10, save_on_stop = false, naming = "basic", format = "16" } do
      config.set("record." .. path, v)
    end
    for tg = 1, N.md_tg_count() do S.silence(tg) end
    S.load_bank_voice(1, 1, 7)          -- (the strings: their two sides differ)
    print("RECORD", record.start())
    S.note_on(1, 60, 100)
  end
  S.set(1, "pan", pan)
  S.set(1, "delay_ms", delay)
end
function M.record_save()
  local record = require "record"
  record.stop()
  print("RECORDED", record.save("sampler"))
end
-- WAV files: a folder as a kit, one alone, one that is none; then backwards; then what was recorded
local function bank_of(name)
  for b = 1, 20 do if S.bank_valid(b) and S.bank_name(b) == name then return b end end
end
local function said(what)
  for _, p in ipairs(fault.problems) do if p.text:find(what, 1, true) then return p.text end end
end
function M.sfz()
  local bank = bank_of "SFZ"
  S.load_bank_voice(1, bank, 1)
  print("SFZ", S.bank_voice_name(bank, 1), S.get(1, "voice_data").font.file)
end
function M.sfz_ready()
  print("SFZREADY", font(1) > 0, said "not played here")
  S.silence(1)
  S.note_on(1, 60, 120)
end
function M.sfz_heard() print("SFZHEARD", heard(1)) S.silence(1) end
function M.waves()
  local kits, samples = bank_of "Kits", bank_of "Samples"
  print("WAVES", S.bank_voice_name(kits, 1), S.bank_voice_name(kits, 2), S.bank_voice_name(samples, 1), S.bank_voice_name(samples, 2))
  for tg = 1, N.md_tg_count() do S.silence(tg) end
  S.set(1, "pan", 64)
  S.load_bank_voice(1, kits, 1)
  S.load_bank_voice(3, samples, 1)
  S.load_bank_voice(2, samples, 3)
end
function M.kit()
  print("KIT", font(1) > 0 and font(3) > 0 and font(1) ~= font(3), (said "broken":gsub("^.*kit/", "")))
  print("TEXT", font(2) == 0, said "text.wav")
  S.note_on(1, 36, 120)
  S.note_off(1, 36)
  S.note_on(3, 60, 120)
end
function M.kit_heard()
  print("KITHEARD", heard(1), heard(3))
  M.before = font(3)
  S.voice_set(3, "font.reverse", 1)
end
function M.turned() print("TURNED", font(3) ~= M.before, font(3) > 0) S.silence(3) end
function M.take()
  print("TAKE", menu.go("/TG3/Edit Voice/Soundfont/Last Take"), shown())
  M.before = font(3)
  menu.event("select")
end
function M.taken()
  print("TAKEN", font(3) ~= M.before and font(3) > 0, S.get(3, "voice_data").font.file, free() < before)
  print("TAKENAME", S.voice_name(3), select(2, menu.message_text()))
  S.note_on(3, 60, 120)
end
function M.take_heard()
  local ok = heard(3)
  menu.undo()
  print("TAKEHEARD", ok, S.get(3, "voice_data").font.file)
end
function M.again() print("AGAIN", M.ready(), S.voice_name(1), font(1) > 0, S.bank_name(2)) end

return M
