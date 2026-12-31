-- Test of dx7swap.lua, voices and banks to a DX7 and from one: run with the console command "test dx7swap". The DX7 is made up: what goes
-- out is caught at the midi.out hook, what comes is put in at an input.
--
--   a voice goes out on the DX7's channel, right to the last byte, an operator that is off as level 0; and what a DX7 lacks is said
--   a voice asked for: the request; the answer taken on any channel, by the TG that asked alone, and undone
--   no answer: "send it", and one that comes then is taken; stopped, it is not; a damaged one is said, and waited for still
--   a bank both ways
--
-- Leaves nothing behind.

local ffi = require "ffi"
local config = require "config"
local events = require "events"
local hooks = require "hooks"
local menu = require "menu"
local native = require "native"
local pump = require "tests.pump"
local sched = require "sched"
local swap = require "dx7swap"
local synth = require "synth"
local voices = require "voices"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)
  local was, channel = synth.sound(1), synth.get(1, "channel")
  local other = synth.voice_hash(2)
  local wait = swap.WaitMs
  local out = {}                        -- what went out: { device, text }
  hooks.on("midi.out", function(device, data, n)
    out[#out + 1] = { device, ffi.string(data, n) }
    return true
  end, { name = "test.dx7swap", owner = "test.dx7swap" })
  local function come(text)
    native.md_midi_inject("umidi1", ffi.cast("const uint8_t *", text), #text, 0)
    events.drain()
  end
  local function pass(ms) pump.wait(ms, sched.run) end

  config.set("midi.dx7_channel", 5)
  synth.set(1, "channel", 1)
  synth.voice_init(1)
  synth.set(1, "cutoff", 99)

  -- sent
  check("a plain voice: nothing lacks", table.concat(swap.lacks(1), " "), "")
  check("sent", select(2, swap.send_voice(1)), "dropped")            -- (by the hook)
  local v = check.must(out[1], "a message went out")
  check("to its port", v[1], config.get "midi.voice_dump_device")
  local bytes = ffi.cast("const uint8_t *", v[2])
  check("a right dump", voices.check_voice_dump(bytes, #v[2]), true)
  check("on the DX7's channel", bytes[2], 4)
  check("OP1's level", bytes[6 + 5 * 21 + 16], 99)
  local plain = v[2]
  synth.op_mask(1, 31)                  -- (OP1 off)
  out = {}
  swap.send_voice(1)
  bytes = ffi.cast("const uint8_t *", out[1][2])
  check("OP1 off: level 0", bytes[6 + 5 * 21 + 16], 0)
  check("and right still", voices.check_voice_dump(bytes, #out[1][2]), true)
  synth.op_mask(1, 63)
  synth.set(1, "cutoff", 50)
  synth.set(1, "overdrive", 10)
  check("what a DX7 has not", table.concat(swap.lacks(1), " "), "filter overdrive")
  synth.set(1, "cutoff", 99)
  synth.set(1, "overdrive", 0)

  -- asked for
  local told = {}
  local function tell(how, more) told[#told + 1] = tostring(how) .. " " .. tostring(more) end
  synth.voice_random(1)
  local before = synth.voice_hash(1)
  out = {}
  swap.get(1, "voice", tell)
  check("waits, for that TG alone", tostring(swap.waits(1)) .. " " .. tostring(swap.waits(2)), "voice nil")
  check("the request", out[1] and out[1][2], "\240\67\36\0\247")
  come(plain:sub(1, 2) .. "\9" .. plain:sub(4))         -- (on another channel)
  check("taken", told[1], "true INIT VOICE")
  check("its sound", synth.voice_name(1), "INIT VOICE")
  check("by no other TG", synth.voice_hash(2), other)
  check("waits no more", swap.waits(), nil)
  check("undone", menu.undo() and synth.voice_hash(1), before)

  -- no answer
  told = {}
  swap.get(1, "voice", tell)
  pass(swap.AskMs + 50)
  check("no answer", told[1], "wait nil")
  come(plain:sub(1, 100) .. "\1" .. plain:sub(102))
  check("a damaged one", (told[2] or ""):match("^wait voice checksum") ~= nil, true)
  come(plain)
  check("sent by hand", told[3], "true INIT VOICE")
  told = {}
  swap.get(1, "voice", tell)
  swap.stop()
  pass(swap.AskMs + 50)
  check("stopped", #told, 0)
  swap.WaitMs = 100
  swap.get(1, "bank", tell)
  pass(swap.AskBankMs + 200)
  check("none at all", told[2], "nil none came")

  -- a bank
  out = {}
  check("a bank sent", select(2, swap.send_bank(1)), "dropped")
  local dump = check.must(out[1], "the bank went out")[2]
  check("a right one", #dump == voices.FileSize and synth.sysex_kind(1, ffi.cast("const uint8_t *", dump), #dump), "bank")
  check("on the DX7's channel too", dump:byte(3), 4)
  local add, got = synth.sysex_bank_add, nil    -- (not put on the card here: the test voices has that)
  synth.sysex_bank_add = function(data) got = ffi.string(data, voices.FileSize) return 77 end
  told = {}
  swap.get(1, "bank", tell)
  come(dump)
  synth.sysex_bank_add = add
  check("a bank taken", told[1], "true Bank 77")
  check("the same", got, dump)

  -- the menu
  check("its menu", menu.go("/TG1/DX7 Exchange/Send Voice") and menu.go("/TG1/DX7 Exchange/Port") and menu.go("/TG1/DX7 Exchange/Channel"), true)
  menu.event("home")

  swap.stop()
  swap.WaitMs = wait
  hooks.off("midi.out", "test.dx7swap", "test.dx7swap")
  config.set("midi.dx7_channel", nil)
  synth.set(1, "channel", channel)
  synth.set_sound(1, was)
  return check.done()
end

return M
