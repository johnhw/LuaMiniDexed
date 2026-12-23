-- Test of synth.set with values out of range or of the wrong type (a
-- script's, a performance file's). Run with the console command "test
-- synthset".
--
-- synth.set takes a TG setting as a performance file has it: a value that
-- is not one of it is refused (nil, error; C++ asserted on a channel out
-- of range: the kernel stopped); a number is kept to the setting's range.
-- TG 1's settings are put back after.
--
-- And a TG played alone (note_on, note_off, silence), its voice changed
-- under a note (voice_update).

local ffi = require "ffi"
local native = require "native"
local voices = require "voices"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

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

  local old = {}
  for _, name in ipairs { "channel", "volume", "pan", "cutoff", "mono" } do old[name] = synth.get(1, name) end

  local ok, err = synth.set(1, "nonsense", 1)
  check(ok == nil and err == "nonsense is not a TG setting", "not a setting: refused")
  ok, err = synth.set(1, "volume", "loud")
  check(ok == nil and type(err) == "string", "a string: refused")
  ok = synth.set(1, "volume", 0 / 0)
  check(ok == nil, "NaN: refused")
  ok = synth.set(1, "volume", 80.5)
  check(ok == nil, "not whole: refused")
  check(synth.get(1, "volume") == old.volume, "refused: unchanged")
  synth.set(1, "volume", 1e30)
  check(synth.get(1, "volume") == 127, "huge: the maximum")
  synth.set(1, "volume", -1e30)
  check(synth.get(1, "volume") == 0, "very negative: the minimum")
  check(synth.set(1, "pan", true) == nil, "true for a number: refused")
  synth.set(1, "mono", true)
  check(synth.get(1, "mono") == true, "a switch: true")
  check(synth.set(1, "mono", 1) == nil, "1 for a switch: refused")
  check(synth.set(1, "channel", 99) == nil, "channel 99: refused")
  check(synth.set(1, "channel", 0) == nil, "channel 0: refused")
  synth.set(1, "channel", "omni")
  check(synth.channel(1) == "omni" and synth.get(1, "channel") == "omni", "channel omni")
  synth.set(1, "channel", 16)
  check(synth.get(1, "channel") == 16, "channel 16")
  ok, err = synth.set(99, "volume", 1)
  check(ok == nil and err == "TG99 is not playing", "no such TG: refused")
  check(synth.get(1, "no_such") == nil, "get: not a setting")
  check(synth.get(0, "volume") == nil, "get: no TG 0")

  -- What cannot be done is said, not passed over
  local patch, midi, response = require "patch", require "midi", require "response"
  local function refused(what, ok, why) check(ok == nil and type(why) == "string", "refused: " .. what) end
  local t1 = patch.get(1)
  refused("a bank not on the card", synth.set(1, "bank", 16000))
  refused("patch.get(99)", patch.get(99))
  refused("patch.set(99)", patch.set(99, t1))
  refused("response.set(99)", response.set(99, "velocity", "soft"))
  refused("synth.wave(1)", synth.wave(1))
  refused("synth.voice_load(99)", synth.voice_load(99, synth.voice_bytes(1)))
  refused("midi.tg_device(0)", midi.tg_device(0, "umidi1"))
  refused("midi.send_program: no channel", midi.send_program(99))

  -- A key curve goes with its script, and the one it replaced is back
  local hooks = require "hooks"
  local function curve() return synth.key_curves[16] and synth.key_curves[16][1] end
  synth.key_curve(16, function() return 5 end)
  hooks.as("t_curve", synth.key_curve, 16, function() return 7 end)
  hooks.as("t_curve", synth.key_curve, 16, function() return 9 end)
  check(curve() == 9, "key curve: the script's")
  hooks.release("t_curve")
  check(curve() == 5, "key curve: gone with it, the one before back")
  synth.key_curve(16, nil)
  check(curve() == nil, "key curve: none")

  -- One TG played, its channel off
  local function down()
    local t = native.md_clock_us()
    while native.md_clock_us() - t < 20000 do end
    return select(2, synth.voice_count(1))
  end
  synth.set(1, "channel", "off")
  synth.set(1, "mono", false)
  synth.silence(1)
  check(down() == 0 and synth.note_on(1, 60, 100) and synth.note_on(1, 64, 90), "note_on")
  check(down() == 2, "note_on: two keys down")
  check(synth.note_off(1, 64) and down() == 1, "note_off")
  check(synth.note_on(1, 60, 0) and down() == 0, "note_on: velocity 0, the key up")
  check(synth.note_on(99, 60, 100) == nil and synth.note_on(1, 200, 100) == nil
        and synth.note_off(1, "C") == nil and synth.silence(0) == nil, "no such TG or note: refused")

  -- The voice changed under a note
  local was, was_ext = synth.voice_bytes(1), (synth.voice_ext(1))
  local mask = synth.get(1, "ops_on")
  local v, ext = synth.voice_bytes(1), (synth.voice_ext(1))
  check(synth.voice_update(1, v, ext) and synth.get(1, "ops_on") == mask, "voice_update: the same")
  synth.note_on(1, 60, 100)
  check(down() == 1, "voice_update: a key down")
  v[0], v[1], v[voices.OpsOn] = (v[0] + 7) % 100, (v[1] + 9) % 100, 47
  ext[voices.ExtSize + voices.ExtWave] = 4
  check(synth.voice_update(1, v, ext), "voice_update")
  check(down() == 1, "voice_update: the note goes on")
  local now, now_ext = synth.voice_bytes(1), (synth.voice_ext(1))
  check(ffi.string(now, voices.OpsOn) == ffi.string(v, voices.OpsOn) and synth.get(1, "ops_on") == 47
        and now_ext[voices.ExtSize + voices.ExtWave] == 4, "voice_update: the voice")
  check(synth.voice_update(99, v, ext) == nil, "voice_update: no such TG")
  was[voices.OpsOn] = mask
  synth.voice_update(1, was, was_ext)
  check(ffi.string(synth.voice_bytes(1), voices.OpsOn) == ffi.string(was, voices.OpsOn)
        and synth.get(1, "ops_on") == mask, "voice_update: back")
  synth.silence(1)
  check(down() == 0, "silence")

  for name, v in pairs(old) do synth.set(1, name, v) end
  check(synth.get(1, "channel") == old.channel and synth.get(1, "volume") == old.volume, "put back")

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
