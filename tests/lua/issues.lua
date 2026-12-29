-- Test of the features made for the original project's issues: the note
-- filter (#995), optional performance settings, voice packing, TX802
-- files (#180), storing a voice and adding a bank (#975, #748), MIDI learn
-- (#63), MIDI thru routes (#144, #453), the PC keyboard's menu keys
-- (#1049), the MIDI activity mark (#647) and the pin checks (#336). Run
-- with the console command "test issues". Each check logs a line only if
-- it fails; the hash covers every check's name and result. Leaves the
-- synthesizer's state as it was; its files go in SD:/test-issues.

local ffi = require "ffi"
local lfs = require "lfs"
local S = require "synth"
local perf = require "perffile"
local voices = require "voices"
local learn = require "learn"
local midi = require "midi"
local display = require "display"
local pckeyboard = require "pckeyboard"
local actions = require "actions"
local fault = require "fault"
local config = require "config"

local M = {}

local Dir = "SD:/test-issues"

function M.run(log)
  local check = require("tests.check").new(log)
  lfs.mkdir(Dir)

  -- The note filter: clamped, kept in the state
  local st = S.tg_state(1)
  local function filter(every, offset)
    S.set(1, "note_filter.every", every)
    S.set(1, "note_filter.offset", offset)
  end
  filter(2, 1)
  check("filter every", st["note_filter.every"], 2)
  check("filter offset", st["note_filter.offset"], 1)
  filter(20, 30)
  check("filter every clamped", st["note_filter.every"], 12)
  check("filter offset clamped", st["note_filter.offset"], 11)
  filter(1, 0)
  check("filter off", st["note_filter.every"] .. "/" .. st["note_filter.offset"], "1/0")

  -- The TG's output delay (ms): clamped, kept in the state
  S.set(1, "delay_ms", 7)
  check("delay", st.delay_ms, 7)
  S.set(1, "delay_ms", 150)
  check("delay long", st.delay_ms, 150)
  S.set(1, "delay_ms", 300)
  check("delay clamped", st.delay_ms, 200)
  S.set(1, "delay_ms", 0.3)
  check("delay tenths", st.delay_ms, 0.3)
  S.set(1, "delay_ms", 12.34)
  check("delay hundredths", st.delay_ms, 12.34)
  S.set(1, "delay_ms", 1.004)
  check("delay rounded", st.delay_ms, 1)
  S.set(1, "delay_ms", -2)
  check("delay negative", st.delay_ms, 0)
  S.set(1, "delay_ms", 0)
  check("delay off", st.delay_ms, 0)

  -- Optional performance settings: written only when not the default
  local root = { tg = { { note_filter = { every = 2, offset = 1 }, delay_ms = 3 }, { delay_ms = 0.25 } },
           midi_thru = { from = "umidi1", to = "ttyS1" } }
  local p, _, warnings = perf.parse(root, 2)
  check("parse warnings", #warnings, 0)
  check("parse filter", p.tg[1].note_filter.every .. "/" .. p.tg[1].note_filter.offset, "2/1")
  check("parse thru", p.midi_thru.from .. ">" .. p.midi_thru.to, "umidi1>ttyS1")
  check("parse delay", p.tg[1].delay_ms, 3)
  check("parse delay decimals", p.tg[2].delay_ms, 0.25)
  local text = perf.serialize(p, 2)
  check("serialize filter", text:find("note_filter = { every = 2, offset = 1 }", 1, true) ~= nil, true)
  check("serialize thru", text:find("midi_thru = { from = \"umidi1\", to = \"ttyS1\" }", 1, true) ~= nil, true)
  check("serialize delay", text:find("delay_ms = 3,", 1, true) ~= nil, true)
  check("serialize delay decimals", text:find("delay_ms = 0.25,", 1, true) ~= nil, true)
  local _, _, w2 = perf.parse({ tg = { { delay_ms = -1 } } }, 1)
  check("parse delay negative", #w2, 1)
  local plain = perf.serialize(perf.parse({}, 2), 2)
  check("default left out", plain:find("note_filter", 1, true) == nil
          and plain:find("midi_thru", 1, true) == nil
          and plain:find("delay_ms", 1, true) == nil, true)
  local back = perf.parse(perf.run(text), 2)
  check("round trip", back.tg[1].note_filter.every .. back.midi_thru.to .. back.tg[1].delay_ms
          .. " " .. back.tg[2].delay_ms, "2ttyS13 0.25")

  -- Packing: the inverse of unpacking (the ROM voices)
  local v = voices.get_voice({ data = {} }, 1, 6, ffi.new("uint8_t[156]"))
  local again = voices.unpack(voices.pack(v), 0)
  local same = true
  for k = 0, 154 do same = same and again[k] == v[k] end
  check("pack round trip", same, true)

  -- A TX802 file: another message before the bank
  local bank = voices.pack(v):rep(32)
  local total = 0
  for i = 1, #bank do total = total + bank:byte(i) end
  local sum = require("bit").band(-total, 0x7F)
  local f = io.open(Dir .. "/000001_tx802.syx", "wb")
  f:write("\240\67\0\126\0\10LM  8952PM\1\2\3\247", "\240\67\0\9\32\0", bank, string.char(sum), "\247")
  f:close()
  local banks = voices.load(Dir)
  check("tx802 loaded", banks.count, 1)
  check("tx802 voice", voices.voice_name(banks, 1, 4), voices.voice_name({ data = { [1] = bank } }, 1, 4))

  -- Storing a voice, and a bank added
  v[145] = ("X"):byte()
  check("store", voices.store(banks, 1, 8, v), true)
  local reloaded = voices.load(Dir)
  check("stored name", voices.voice_name(reloaded, 1, 8):sub(1, 1), "X")
  local saved_dir = voices.Dir
  voices.Dir = Dir      -- a bank without a file gets one here
  check("store new bank", voices.store(reloaded, 5, 1, v), true)
  check("new bank file", lfs.attributes(Dir .. "/000005_user.syx", "mode"), "file")
  local added = voices.add(reloaded, bank, "received")
  voices.Dir = saved_dir
  check("bank added", added, 6)
  check("bank file", lfs.attributes(Dir .. "/000006_received.syx", "mode"), "file")
  check("bank reloads", voices.load(Dir).count, 3)

  -- MIDI learn: a CC moves the parameter last shown
  local saved_file = learn.File
  learn.File = Dir .. "/learn.lua"
  learn.forget()
  local volume = S.get(1, "volume")
  check("nothing learnt", learn.cc(3, 21, 64), false)
  learn.target { path = "tg1.volume", name = "TG1 Volume" }
  learn.arm()
  check("armed", learn.armed(), true)
  check("learns", learn.cc(3, 21, 64), true)
  learn.settle()
  check("learnt", learn.count(), 1)
  learn.cc(3, 21, 127)
  check("moves", S.get(1, "volume"), 127)
  learn.cc(3, 21, 0)
  check("moves to 0", S.get(1, "volume"), 0)
  check("other channel", learn.cc(4, 21, 64), false)
  learn.target { path = "performance.select_channel", name = "Perf Channel" }
  learn.arm()
  learn.cc(3, 22, 0)
  learn.settle()
  local level = S.voice_get(1, "op1.level")
  learn.target { path = "tg1.op1.level", name = "TG1 OP1 Level" }
  learn.arm()
  learn.cc(3, 23, 0)
  learn.settle()
  learn.cc(3, 23, 127)
  check("voice: moves", S.voice_get(1, "op1.level"), 99)
  learn.cc(3, 23, 0)
  check("voice: moves to 0", S.voice_get(1, "op1.level"), 0)
  S.voice_set(1, "op1.level", level)
  require "tests.written"()
  learn.start()         -- read back
  check("kept", learn.count(), 3)
  learn.cc(3, 21, 127)
  check("kept on its channel", S.get(1, "volume"), 127)
  check("kept: other channel", learn.cc(4, 21, 64), false)
  learn.forget()
  check("forgotten", learn.count(), 0)
  require "tests.written"()
  learn.File = saved_file
  learn.target(nil)
  S.set(1, "volume", volume)

  -- MIDI thru routes
  local thru = { midi.thru[2][1], midi.thru[2][2] }
  midi.set_thru(2, "umidi1", "ttyS1")
  check("thru set", midi.thru[2][1] .. ">" .. midi.thru[2][2], "umidi1>ttyS1")
  midi.set_thru(2, "umidi1", "")
  check("thru half is off", midi.thru[2][1] .. ">" .. midi.thru[2][2], ">")
  midi.set_thru(2, thru[1], thru[2])

  -- The PC keyboard: an action key runs its action, a note key plays
  local ran, notes = 0, 0
  local saved_action = pckeyboard.Bindings[""][0x52]
  pckeyboard.Bindings[""][0x52] = "test_issues"
  actions.register("test_issues", function() ran = ran + 1 end, "test")
  local kbd = pckeyboard.new(function() notes = notes + 1 end)
  local report = ffi.new("uint8_t[8]")
  report[1] = 0x52
  kbd(report, 8)
  report[1] = 0
  kbd(report, 8)
  report[1] = 0x1D              -- Z: a note
  kbd(report, 8)
  check("key action", ran, 1)
  check("key note", notes, 1)
  -- (an action that is not there, a script's that has gone say: Problems has it, as a button's)
  actions.register("test_issues", nil, "test")
  local problems = fault.problem_count
  report[1] = 0
  kbd(report, 8)
  report[1] = 0x52
  kbd(report, 8)
  check("key action not there: said", fault.problem_count - problems, 1)
  pckeyboard.Bindings[""][0x52] = saved_action

  -- The MIDI activity mark: the last column of line 1
  local saved_activity = display.midi_activity
  display.midi_activity = true
  local before = display.lines(16, "MENU", "PARAM", "VALUE")
  display.activity("note")
  local after = display.lines(16, "MENU", "PARAM", "VALUE")
  display.activity("cc")
  local cc = display.lines(16, "MENU", "PARAM", "VALUE")
  check("mark off", before:sub(-1), " ")
  check("mark note", after:sub(-1), "*")
  check("mark cc", cc:sub(-1), "~")
  display.midi_activity = saved_activity

  -- The pins of the hardware: a control on one is left out
  local c, w = config.resolve({ display = { type = "hd44780" }, controls = { buttons = { { pin = 17, click = "mute" } } } })
  check("pin clash", #c.controls.buttons, 0)
  check("pin warning", w[1], "controls.buttons[1].pin: pin 17 is used by the HD44780 (left out)")
  local _, w2 = config.resolve({ display = { type = "hd44780" }, hd44780 = { pin_data4 = 14 } })
  check("hardware clash", w2[1], "the HD44780: pin 14 is also used by serial MIDI")

  for _, name in ipairs { "000001_tx802.syx", "000005_user.syx", "000006_received.syx", "learn.lua" } do
    os.remove(Dir .. "/" .. name)
  end
  lfs.rmdir(Dir)

  return check.done()
end

return M
