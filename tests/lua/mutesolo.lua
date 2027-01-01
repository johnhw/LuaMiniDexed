-- Test of a TG muted and soloed (lua/mutesolo.lua). Run with the console command "test mutesolo".
--
-- A held note on TG 1, another on TG 2: what the output plays with each muted, soloed and heard again; the note goes on
-- through a mute; the volume stays, and one that a curve or a CC moves stays silent. The menus' item, its undo; the
-- actions; the mark on the display's title. Cleared by a performance and by a System Reset, and in no save.

local N = require "native"
local S = require "synth"
local mutesolo = require "mutesolo"
local actions = require "actions"
local menu = require "menu"
local display = require "display"
local performance = require "performance"
local pump = require "tests.pump"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  if N.md_tg_count() < 2 then
    log("one TG: nothing to mute")
    return checks.done()
  end
  local was = {}
  for tg = 1, 2 do was[tg] = { S.get(tg, "volume"), S.get(tg, "pan") } end
  local master = S.master_volume()
  S.set_master_volume(100)
  -- (TG 1 on the left, TG 2 on the right: which of them is heard is which channel)
  S.set(1, "pan", 0)
  S.set(2, "pan", 127)
  for tg = 1, 2 do
    S.set(tg, "volume", 100)
    S.set(tg, "reverb_send", 0)
    S.set(tg, "delay_send", 0)
    S.voice_init(tg)                    -- (one sine, held as long as the key)
    N.md_tg_keydown(tg, 60, 100)
  end
  pump.wait(60)
  N.md_fx_clear()                       -- (what the reverb still had of the notes' beginning)
  local function heard()
    pump.wait(120)                      -- (the fade, and what was on its way)
    N.md_audio_peak(1, 1)
    N.md_audio_peak(2, 1)
    pump.wait(60)
    local l, r = N.md_audio_peak(1, 1), N.md_audio_peak(2, 1)
    return (l > 1e-3 and "1" or "-") .. (r > 1e-3 and "2" or "-")
  end

  mutesolo.clear()
  check(heard() == "12", "both are heard")
  mutesolo.mute(1, true)
  local now = heard()
  check(now == "-2", "TG 1 muted", now)
  S.set(1, "volume", 90)
  check(heard() == "-2" and S.get(1, "volume") == 90, "its volume moved: silent still")
  check(mutesolo.mute(1) == false and heard() == "12", "back, and its note has gone on")
  check(mutesolo.solo(1) == true and heard() == "1-", "TG 1 soloed")
  mutesolo.solo(2, true)
  check(heard() == "12", "both soloed")
  mutesolo.mute(1, true)
  check(heard() == "-2", "soloed and muted: muted")
  mutesolo.solo_off()
  check(heard() == "-2" and mutesolo.muted(1), "no solo: a mute stays")
  mutesolo.clear()
  check(heard() == "12", "cleared")
  check(mutesolo.mute(0) == nil and mutesolo.solo(N.md_tg_count() + 1) == nil and mutesolo.mute("1") == nil, "no such TG")

  -- the display's title
  local function mark(title, param, part) return (display.stated(title, param or "Cutoff", part)) end
  check(mark("TG1") == "TG1", "no mark")
  mutesolo.mute(1, true)
  check(mark("TG1") == "M:TG1" and mark("TG2") == "TG2" and mark("Effects") == "TG Mute", "marks: a mute")
  local one, two = display.part(1, "Drum 8", "D8"), display.part(2, "Drum 8", "D8")
  check(mark("TG1 Drum 8", nil, one) == "M:TG1 Drum 8" and mark("TG2 Drum 8", nil, two) == "TG2 Drum 8", "marks: of a part's own TG only")
  check(select(2, display.stated("Master Volume", "")) == "Master Volume" and mark("Master Volume", "") == "M", "marks: an item's own name stays")
  N.md_mute_set(1)
  display.flush()
  check(mark("TG1") == "X:TG1" and mark("TG2") == "X:TG2" and mark("Effects") == "MUTED", "marks: the output's mute has its own")
  N.md_mute_set(0)
  display.flush()
  mutesolo.clear()
  mutesolo.solo(2, true)
  check(mark("TG1") == "M:TG1" and mark("TG2") == "S:TG2" and mark("Effects") == "Solo", "marks: a solo")
  check(N.md_tg_count() < 10 or mark("TG10") == "M:TG10", "marks: a TG of two digits")
  mutesolo.clear()

  -- the menus
  menu.undo_clear()
  check(menu.go("/TG1/Mute/Solo"), "in the TG's menu")
  menu.event("up")
  check(mutesolo.way(1) == "Muted", "turned: muted", mutesolo.way(1))
  menu.event("down")
  menu.event("down")
  check(mutesolo.way(1) == "Solo" and not mutesolo.muted(1), "turned back, past Heard: soloed", mutesolo.way(1))
  check(mutesolo.text(2, mutesolo.way(2)) == "Another is solo", "TG 2 says why it is silent", mutesolo.text(2, mutesolo.way(2)))
  menu.undo()
  check(mutesolo.way(1) == "Heard", "undone", mutesolo.way(1))
  mutesolo.solo(1, true)
  mutesolo.mute(2, true)
  check(menu.go("/All TGs/Every TG Heard"), "in All TGs")
  menu.event("select")
  check(mutesolo.mark() == nil and mutesolo.way(1) == "Heard" and mutesolo.way(2) == "Heard", "Every TG Heard", mutesolo.way(2))
  menu.undo_clear()

  -- the actions
  actions.run("tg_mute:2")
  check(heard() == "1-", "tg_mute:2")
  actions.run("tg_mute:2")
  actions.run("tg_solo:2")
  check(heard() == "-2", "tg_solo:2")
  actions.run("solo_off")
  check(heard() == "12", "solo_off")
  mutesolo.solo(2, true)
  actions.run("tg_mute:2")
  check(heard() == "1-", "a mute ends that TG's solo: the others are not left silent")
  mutesolo.solo(2, true)
  check(heard() == "-2", "a solo ends its mute")
  mutesolo.clear()
  check(actions.run("tg_mute:99") == true and not mutesolo.muted(99), "tg_mute:99: no such TG")

  -- nothing of it in a save; gone with a performance, and with a System Reset
  local saved = performance.text()
  mutesolo.mute(1, true)
  mutesolo.solo(2, true)
  check(performance.text() == saved, "not in a save")
  performance.reload()
  pump.settle()
  check(mutesolo.way(1) == "Heard" and mutesolo.way(2) == "Heard", "a performance loaded: heard")
  mutesolo.mute(1, true)
  for _, reset in ipairs(require("hooks").resets()) do
    if type(reset) == "table" and reset[1] == "mutesolo" then reset[2]() end
  end
  check(mutesolo.way(1) == "Heard", "a System Reset: heard")

  mutesolo.clear()
  for tg = 1, 2 do
    S.silence(tg)
    S.set(tg, "volume", was[tg][1])
    S.set(tg, "pan", was[tg][2])
  end
  S.set_master_volume(master)
  menu.event("home")
  return checks.done()
end

return M
