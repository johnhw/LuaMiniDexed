-- Test of controller files (lua/controllers.lua): what is on a keyboard by plain names, used by itself for that device,
-- after what was learnt and before midi.cc; the table midi.controls; and a file made from what was learnt.

local config = require "config"
local controllers = require "controllers"
local datafile = require "datafile"
local fault = require "fault"
local inputnames = require "inputnames"
local learn = require "learn"
local lfs = require "lfs"
local matrix = require "modmatrix"
local S = require "synth"

local M = {}

local Folder = "SD:/test/controllers"
local First = [[return { usb = "Oxygen 61", about = "a test's",
  controls = { knob1 = { cc = 20 }, knob2 = { cc = 21, channel = 2 }, knob3 = { cc = 22, mode = "relative" },
    fader1 = { cc = 40 }, fader9 = { cc = 48, path = "tg2.pan" }, knob20 = { cc = 60 } } }]]

function M.run(log)
  local check = require("tests.check").new(log)
  local was = { folder = controllers.Folder, file = learn.File, product = inputnames.product, volume = S.get(1, "volume"),
                pan = S.get(2, "pan"), m1 = matrix.macro(1), m2 = matrix.macro(2), m3 = matrix.macro(3) }
  local usb = { umidi1 = "oxygen 61", umidi2 = "Other" }
  inputnames.product = function(device) return usb[device] end
  controllers.Folder, learn.File = Folder, "SD:/test/ctl-learn.txt"
  learn.forget()
  lfs.mkdir("SD:/test")
  lfs.mkdir(Folder)
  for name in lfs.dir(Folder) do if name:sub(1, 1) ~= "." then os.remove(Folder .. "/" .. name) end end
  local function send(cc, v, device, ch) return learn.cc(ch or 1, cc, v, nil, device or "umidi1") end
  local function near(a, b) return math.abs(a - b) < 0.6 end

  controllers.start()
  check("no files: a CC does as ever", send(20, 90), false)

  assert(datafile.write(Folder .. "/first.lua", First))
  controllers.start()
  matrix.set_macro(1, 0) matrix.set_macro(2, 0) matrix.set_macro(3, 64)
  check("knob1", send(20, 90), true)
  check("knob1 is macro 1", near(matrix.macro(1), 90), true)
  check("on any channel", send(20, 30, nil, 9) and near(matrix.macro(1), 30), true)
  check("another device's CC does as ever", send(20, 90, "umidi2"), false)
  check("knob2: its channel alone", send(21, 90), false)
  check("knob2: on its channel", send(21, 70, nil, 2) and near(matrix.macro(2), 70), true)
  send(22, 1) send(22, 1)
  check("knob3: an encoder", near(matrix.macro(3), 66), true)
  check("fader1 is TG 1's volume", send(40, 100) and S.get(1, "volume"), 100)
  send(48, 127)
  check("its own target", S.get(2, "pan"), 127)
  check("a name that nothing has", send(60, 5), false)
  check("shown for what it does", learn.mapped(1, 20, "Oxygen 61"), "macro1")

  -- The table
  config.set("midi.controls", { knob1 = "tg1.volume", knob2 = false })
  send(20, 55)
  check("the table changed: knob1", S.get(1, "volume"), 55)
  check("the table: false is nothing", send(21, 5, nil, 2), false)
  check("the table: the others as ever", send(22, 1) and near(matrix.macro(3), 67), true)
  config.set("midi.controls", nil)
  check("and back", send(20, 10) and near(matrix.macro(1), 10), true)

  -- What was learnt goes first
  local function learnt(path, cc, ...)
    learn.target { path = path, name = path }
    learn.arm()
    for _, v in ipairs { ... } do send(cc, v) end
    learn.settle()
  end
  learnt("tg1.volume", 20, 10, 40, 80)
  send(20, 77)
  check("learnt goes before the file", S.get(1, "volume"), 77)
  check("and the macro stays", near(matrix.macro(1), 10), true)

  -- A file made of what was learnt: the others of the file stay
  learnt("macro5", 70, 10, 40, 80)
  learnt("reverb.size", 71, 10, 40, 80)
  local file, why = controllers.make("oxygen 61")
  check("made: the device's own file", file, "first.lua")
  check("made: no reason", why, nil)
  local t = datafile.run(datafile.read(Folder .. "/first.lua"), "first", {})
  local has = {}
  for name, c in pairs(t and t.controls or {}) do has[c.cc] = name .. (c.path and "=" .. c.path or "") end
  check("made: a macro by the table's name", has[70], "knob5")
  check("made: the others by the first free, with their targets", has[71], "knob10=reverb.size")
  check("made: what the file had besides", has[48], "fader9=tg2.pan")
  check("made: learnt instead of knob1, and fader1 is another's", has[20], "knob9=tg1.volume")
  check("made: about stays", t and t.about, "a test's")
  check("made: the one before is beside it", datafile.read(Folder .. "/first.lua.bak"), First)
  check("nothing learnt of it", select(2, controllers.make("Nobody")), "nothing learnt of it")
  learn.forget()
  check("made, and in use", send(70, 33) and near(matrix.macro(5), 33), true)

  -- The serial input's, by the setting; files with mistakes
  assert(datafile.write(Folder .. "/din.lua", "return { controls = { knob1 = { cc = 30 } } }"))
  controllers.start()
  check("serial: none chosen", send(30, 44, "ttyS1"), false)
  config.set("midi.din_controller", "DIN")
  check("serial: chosen", send(30, 44, "ttyS1") and near(matrix.macro(1), 44), true)
  config.set("midi.din_controller", nil)
  local n = fault.problem_count
  assert(datafile.write(Folder .. "/bad.lua", "return { usb = 'Y' }"))
  assert(datafile.write(Folder .. "/bad2.lua", "return { usb = 'X', controls = { knob1 = { cc = 200 }, knob2 = { cc = 5 } } }"))
  controllers.start()
  check("mistakes: each said", fault.problem_count - n, 2)
  usb.umidi1 = "x"
  check("mistakes: the rest of it is used", send(5, 12) and near(matrix.macro(2), 12), true)

  for name in lfs.dir(Folder) do if name:sub(1, 1) ~= "." then os.remove(Folder .. "/" .. name) end end
  os.remove(learn.File)
  inputnames.product, controllers.Folder, learn.File = was.product, was.folder, was.file
  learn.start()
  controllers.start()
  S.set(1, "volume", was.volume)
  S.set(2, "pan", was.pan)
  matrix.set_macro(1, was.m1) matrix.set_macro(2, was.m2) matrix.set_macro(3, was.m3) matrix.set_macro(5, 0)
  return check.done()
end

return M
