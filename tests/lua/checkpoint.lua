-- Test of checkpoints (lua/checkpoint.lua) and performances as tables
-- (performance.capture, performance.apply_table). Run with the console
-- command "test checkpoint".
--
-- Takes a checkpoint, changes TG settings, a response, a device, a voice,
-- the master volume, the tune offset and a tuning, restores it and checks
-- each is back. A hand-written performance table applies. The checkpoint's
-- text reads back the same, and save writes it to the card (removed
-- after). Leaves the configuration as it found it.

local N = require "native"
local synth = require "synth"
local performance = require "performance"
local checkpoint = require "checkpoint"
local response = require "response"
local midi = require "midi"
local patch = require "patch"
local tuning = require "tuning"
local datafile = require "datafile"
local hooks = require "hooks"
local hash = require "tests.hash"

local M = {}

-- Runs the performance requests to the end (main.tick does in a run)
local function settle()
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
  return not performance.busy()
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  settle()
  local cp = checkpoint.take()
  check(type(cp.performance) == "table" and type(cp.performance.tg) == "table"
        and #cp.performance.tg == N.md_tg_count(), "take: every TG")
  check(cp.master_volume == synth.master_volume() and cp.tune_offset == tuning.offset(),
        "take: volume and tune")
  local text = checkpoint.text(cp)
  local back = datafile.run(text, "checkpoint", {})
  check(back and checkpoint.text(back) == text, "its text reads back the same")

  local st0, st1 = synth.tg_state(1), synth.tg_state(2)
  local volume, cutoff, name = st0.volume, st1.cutoff, patch.get(1).name
  local mv, offset = synth.master_volume(), tuning.offset()
  synth.param(1, "volume", volume == 50 and 60 or 50)
  synth.param(2, "cutoff", cutoff == 20 and 30 or 20)
  response.set(1, "velocity", "hard")
  midi.tg_device(2, "ttyS1")
  local v = patch.get(1)
  v.name = "CHANGED"
  patch.set(1, v)
  synth.set_master_volume(mv + (mv > 64 and -20 or 20))
  tuning.set_offset(offset + 7)
  local stretched = tuning.equal()
  for n = 0, 127 do stretched[n] = stretched[n] * 1.01 end
  tuning.set(3, stretched)
  check(synth.tg_state(1).volume ~= volume and patch.get(1).name == "CHANGED"
        and tuning.custom(3) ~= nil, "changed")

  check(checkpoint.restore(cp), "restore")
  check(settle(), "restore: applied")
  check(synth.tg_state(1).volume == volume and synth.tg_state(2).cutoff == cutoff,
        "TG settings back")
  check(response.get(1, "velocity") == "linear" and midi.tg_device_text(2) == "",
        "response and device back")
  check(patch.get(1).name == name, "voice back")
  check(synth.master_volume() == mv and tuning.offset() == offset, "volume and tune back")
  check(tuning.custom(3) == nil, "tuning back")
  check(checkpoint.text(checkpoint.take()) == text, "the same checkpoint again")
  check(not checkpoint.restore({}), "not a checkpoint")

  -- a performance written as a table
  check(performance.apply_table {
    tg = { { voice_data = { name = "BY HAND", algorithm = 3 }, volume = 77, channel = "omni" } },
  }, "apply_table")
  check(settle(), "apply_table: applied")
  check(synth.tg_state(1).volume == 77 and patch.get(1).name == "BY HAND"
        and patch.get(1).algorithm == 3, "a table's settings and voice")

  -- to the card and back
  check(checkpoint.save("test"), "save")
  settle()                              -- written a sector per pass
  local file = checkpoint.Dir .. "/test.lua"
  local saved = datafile.read(file)
  check(saved ~= nil and saved:find("volume = 77", 1, true) ~= nil, "save: written")
  N.md_fs_unlink(file)

  -- a script that changes what it is given leaves the checkpoint as it was
  hooks.on("performance.save", function(_, extra) extra.t_cp = { n = 1 } end, "t_cp")
  local mine = checkpoint.take()
  hooks.off("performance.save", "t_cp")
  local given
  hooks.on("performance.load", function(_, data)
    given = data.scripts and data.scripts.t_cp
    if given then given.n = 2 end
  end, "t_cp")
  checkpoint.restore(mine)
  settle()
  hooks.off("performance.load", "t_cp")
  check(given ~= nil and given.n == 2, "a script given its data")
  check(mine.performance.scripts.t_cp.n == 1, "the checkpoint not changed by it")

  checkpoint.restore(cp)
  check(settle() and checkpoint.text(checkpoint.take()) == text, "as it was")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
