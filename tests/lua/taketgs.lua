-- Test of taking TGs from another performance (performance.peek, take, put_tgs; the menus' Take TGs:
-- menu/take.lua). Run with the console command "test taketgs".
--
-- A performance with a sound of each kind on its TGs (a bank's voice, a voice of its own with a wave,
-- a filter, a channel) is saved as a new one of the bank, another is loaded, and TGs of the
-- first come into TGs of the second: their voice and settings as they were, the channel and device
-- of the TG they came into (their own if that was off), the other TGs, the effects and the notes
-- on them as they are; undone in one step, and again; what is refused; a TG the file does not
-- have; nothing half done by a file that cannot be read. Its file is deleted, and all put back.

local N = require "native"
local checkpoint = require "checkpoint"
local fx = require "fx"
local menu = require "menu"
local performance = require "performance"
local sched = require "sched"
local synth = require "synth"
local util = require "util"
local hash = require "tests.hash"

local M = {}

local function settle()
  local limit = N.md_clock_us() + 10000000
  repeat
    N.md_watchdog_kick()
    performance.tick()
    sched.run()
  until not performance.busy() or N.md_clock_us() > limit
end

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
    return ok
  end
  local function get(tg) return performance.tg_states({ tg })[tg].voice_data end   -- (the hash has the channel in it)

  settle()
  local cp = checkpoint.take()
  menu.undo_clear()
  local was_id, was_bank = performance.current(), performance.bank()

  -- the performance the TGs come from
  synth.set(1, "bank", 1) synth.set(1, "voice", 3) synth.set(1, "channel", 5) synth.set(1, "pan", 11)
  synth.set(2, "voice", 4) synth.set(2, "channel", 6) synth.set(2, "note_low", 40) synth.set(2, "cutoff", 33)
  synth.voice_set(2, "op3.level", 77)
  synth.set_voice_name(2, "Taken")
  synth.set(3, "channel", "off")
  local voice1, voice2 = get(1), get(2)
  local saved, id
  performance.save_new("TakeTest", function(ok) saved, id = ok, performance.current() end)
  settle()
  if not check(saved, "saved") then checkpoint.restore(cp) settle() return false end
  local path = performance.where().path
  -- (its voices as a load of it gives them: the test card's have bytes past their range)
  performance.reload()
  settle()
  voice1, voice2 = get(1), get(2)

  -- the one here
  performance.apply_table { tg = {
    { channel = 1, voice = 1, volume = 90 }, { channel = 2, voice = 2 }, { channel = "off", voice = 1 }, { channel = 4, voice = 5, pan = 99 } },
    effects = { reverb = { size = 0.33 } } }
  settle()
  local here = {}
  for t = 1, 4 do here[t] = performance.tg_states { t }[t] end
  synth.set(4, "volume", 101)
  N.md_tg_keydown(4, 60, 100)

  local peek, why
  performance.peek(id, function(ok, w) peek, why = ok, w end)
  settle()
  check(type(peek) == "table" and peek.name == "TakeTest" and peek.tgs[2] and peek.tgs[2].name == "Taken"
        and peek.tgs[2].channel == 6, "looked into", why)
  check(synth.get(1, "volume") == 90 and performance.current() == id, "and nothing changed")
  local taken, was
  local function take(list)
    taken, was, why = nil, nil, nil
    local ok, w = performance.take(peek, list, function(a, b, c) taken, why, was = a, b, c end)
    if not ok then return nil, w end
    settle()
    return taken
  end
  check(take { { tg = 2, to = 1 }, { tg = 1, to = 3 } }, "taken", why)
  check(get(1) == voice2 and synth.voice_name(1):match("^Taken *$") and synth.get(1, "note_low") == 40
        and synth.get(1, "cutoff") == 33 and synth.get(1, "volume") ~= 90, "its voice and settings")
  check(synth.get(1, "channel") == 1, "the channel here", synth.get(1, "channel"))
  check(get(3) == voice1 and synth.get(3, "channel") == 5 and synth.get(3, "pan") == 11, "its channel where there was none")
  check(synth.get(4, "volume") == 101 and synth.get(4, "pan") == 99 and synth.get(2, "voice") == 2
        and math.abs(fx.get("reverb", "size") - 0.33) < 1e-6, "all else as it was")
  check((synth.voice_count(4)) >= 1, "the notes elsewhere play on")
  N.md_tg_keyup(4, 60)
  performance.put_tgs(was)
  settle()
  local same = true
  for _, t in ipairs { 1, 3 } do
    if not util.same(performance.tg_states { t }[t], here[t]) then same = false end
  end
  check(same, "put back")

  -- refused
  local function refused(list) local ok, w = take(list) return not ok and type(w) == "string" end
  check(refused {} and refused { { tg = 1, to = 99 } } and refused { { tg = 1, to = 0 } } and refused { { tg = 40, to = 1 } }
        and refused { { tg = 1, to = 2 }, { tg = 2, to = 2 } } and not performance.take({}, { { tg = 1, to = 1 } })
        and not performance.peek(12000), "refused")

  -- from the menus, undone, and made again
  menu.undo_clear()
  check(menu.go("/Performance/Take TGs/From"), "in the menus")
  settle()
  for _ = 1, 200 do
    if table.concat({ menu.shown_text() }, " "):find("TakeTest", 1, true) then break end
    menu.event("up")
    settle()
  end
  check(table.concat({ menu.shown_text() }, " "):find("TakeTest", 1, true), "From")
  menu.event("back")
  menu.go("TG")
  menu.event("up") menu.event("up") menu.event("down")
  local _, _, line = menu.shown_text()
  check(line and line:find("2 Taken", 1, true), "TG: by the voice's name", line)
  menu.event("back")
  menu.go("To")
  menu.event("up") menu.event("up") menu.event("up") menu.event("up") menu.event("up") menu.event("up") menu.event("up")
  for _ = 1, 40 do
    _, _, line = menu.shown_text()
    if line and line:find("TG4", 1, true) then break end
    menu.event("down")
  end
  check(menu.undo_count() == 0, "nothing to undo yet")
  menu.event("back")
  menu.go("Take")
  settle()
  check(get(4) == voice2 and synth.get(4, "channel") == 4, "Take")
  check(menu.undo_count() == 1 and menu.undo(), "one step to undo", menu.undo_count())
  settle()
  check(get(4) ~= voice2 and synth.get(4, "pan") == 99 and synth.get(4, "volume") == 101, "undone")
  check(menu.redo(), "again")
  settle()
  check(get(4) == voice2, "made again")

  -- a file that cannot be read
  local text = require("datafile").read(path)
  local f = io.open(path, "wb")
  f:write("return { tg = ")
  f:close()
  peek, why = 1, nil
  performance.peek(id, function(ok, w) peek, why = ok, w end)
  settle()
  check(peek == nil and type(why) == "string" and get(4) == voice2, "a broken file", why)
  f = io.open(path, "wb")
  f:write(text)
  f:close()

  menu.event("home")
  performance.delete(id)
  settle()
  performance.bank_select(was_bank)
  settle()
  if performance.valid(was_id) then performance.select(was_id) settle() end
  checkpoint.restore(cp)
  settle()
  menu.undo_clear()
  check(io.open(path, "rb") == nil, "its file deleted")
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
