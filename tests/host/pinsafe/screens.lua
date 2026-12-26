-- screens.lua (pinsafe-test.lua runs it): the board, the power, monitors' EDIDs,
-- and the report as it is written.
return function(check, circuit, survey)
  local pi = require "pinsafe.pi"
  local report = require "pinsafe.report"
  local header = require "pinsafe.header"
  local advice = require "pinsafe.advice"

  local b = pi.board(0xC03111)
  check("board: a Pi 4B, 4 GB", ("%s %d"):format(b.name, b.memory), "Pi 4B 4096")
  check("board: Wi-Fi", b.wifi and b.fast_wifi and b.ethernet and b.headphones, true)
  check("board: a Pi 3B has no 5 GHz", pi.board(0xA02082).fast_wifi, false)
  check("board: an old code", pi.board(0x0010), nil)
  check("board: none", pi.board(nil), nil)

  -- an EDID: a Dell of 1920 x 1080 with a name, and a TV's extension that takes sound
  local function edid(audio, extension)
    local t = {}
    for i = 1, 256 do t[i] = 0 end
    for i = 2, 7 do t[i] = 255 end
    t[9], t[10] = 0x10, 0xAC                    -- DEL
    t[55], t[56] = 0x02, 0x3A                   -- (the first timing's clock)
    t[57], t[59] = 1920 % 256, math.floor(1920 / 256) * 16
    t[60], t[62] = 1080 % 256, math.floor(1080 / 256) * 16
    t[73 + 3] = 0xFC
    for i, c in ipairs { ("DELL U2412\n"):byte(1, -1) } do t[73 + 4 + i] = c end
    t[127] = extension and 1 or 0
    t[129], t[132] = extension and 2 or 0, audio and 0x40 or 0
    return string.char(unpack(t, 1, extension and 256 or 128))
  end
  local m = pi.edid(edid(true, true))
  check("edid", ("%s %s %dx%d %s"):format(m.maker, m.name, m.width, m.height, tostring(m.audio)), "DEL DELL U2412 1920x1080 true")
  check("edid: no sound", pi.edid(edid(false, true)).audio, false)
  check("edid: no extension (DVI): no sound", pi.edid(edid(false, false)).audio, false)
  check("edid: none", pi.edid(""), nil)
  check("edid: noise", pi.edid(("x"):rep(128)), nil)

  local cfg = { screen = { enabled = true }, sound = { device = "hdmi" } }
  local function hdmi(facts)
    facts.cfg = cfg
    local out = {}
    for _, f in ipairs(pi.display(facts)) do out[#out + 1] = f.id .. " " .. f.level end
    return table.concat(out, ", ")
  end
  check("hdmi: a monitor", hdmi { screen = true, monitor = m }, "hdmi ok")
  check("hdmi: it takes no sound", hdmi { screen = true, monitor = pi.edid(edid(false, true)) }, "hdmi ok, hdmi sound bad")
  check("hdmi: none", hdmi { screen = false }, "hdmi info")
  check("hdmi: forced", hdmi { screen = true }, "hdmi check")
  check("hdmi: cannot be asked", hdmi { screen = true, asked = false }, "")
  check("hdmi: the second socket", hdmi { screen = true, monitor = m, socket = 1 }, "hdmi ok, hdmi socket check")
  check("sound: a Pi 5 has no headphone socket", pi.sound({ sound = { device = "pwm" } }, pi.board(0xC04170)).level, "bad")
  check("sound: a Pi 4 has", pi.sound({ sound = { device = "pwm" } }, b), nil)
  check("power: low", pi.power(true).level, "bad")
  check("power: good", pi.power(false).level, "ok")

  -- The report
  local findings = {
    { id = "a", level = "ok", area = "Knob", text = "it turns" },
    { id = "b", level = "bad", area = "Display", text = "it is elsewhere", short = "it is at 0x3F not 0x27",
      use = { ["hd44780.i2c_address"] = 0x3F, ["display.type"] = "hd44780" }, fix = { "put these lines in" } },
    { id = "c", level = "check", area = "Wi-Fi", text = "not found", shown = "\"Secret\" not found", private = true, fix = { "look" } },
  }
  local text = report.text(findings, { "Title", header = header.picture(function(g) return g == 5 and "knob" or "" end) })
  check("report: what is wrong comes first", text:find("WRONG", 1, true) < text:find("TO TRY", 1, true), true)
  check("report: a line to copy", text:find("          hd44780.i2c_address = 0x3F\r\n", 1, true) ~= nil, true)
  check("report: its names", text:find("Secret", 1, true) ~= nil, true)
  check("report: the header", text:find("knob   GPIO 5 29 | 30 ground", 1, true) ~= nil, true)
  check("report: every line ends for Windows", select(2, text:gsub("\n", "")) == select(2, text:gsub("\r\n", "")), true)
  for line in text:gmatch("([^\r\n]*)\r\n") do check("report: its width", #line <= 104, true) end
  local lines = report.lines(findings)
  check("log: the worst first", lines[1][1], "bad")
  check("log: no names", (lines[2][2]):find("Secret", 1, true), nil)
  local pages = report.pages(findings, 16)
  check("LCD: a page", table.concat(pages[1], "/"), "Display/1/2/it is at 0x3F")
  for _, p in ipairs(pages) do check("LCD: it fits", #p[3] <= 16, true) end
  check("summary", (report.summary(findings)), "1 thing is wrong; 1 thing to try, or to look at")
  check("summary: nothing", (report.summary {}), "Nothing wrong was found")

  if os.getenv("SHOW") then
    local c = circuit.new():device(2, 3, 0x3F):ky040(5, 6, 13, "ground", "3.3V"):ky040(12, 16, 26, "3.3V", "ground"):wire(19, 21, 0)
    local used = { [2] = "I2C", [3] = "I2C", [18] = "the I2S DAC", [19] = "the I2S DAC", [21] = "the I2S DAC", [5] = "knob 1", [6] = "knob 1",
                   [13] = "knob 1", [12] = "knob 2", [16] = "knob 2", [26] = "knob 2", [14] = "serial MIDI", [15] = "serial MIDI" }
    local cfg = { display = { type = "hd44780" }, hd44780 = { i2c_address = 0x27 }, ssd1306 = {}, sound = { device = "i2s" },
      controls = { encoders = { { clock = 5, data = 6, switch = 13, turn = "menu" }, { clock = 12, data = 16, switch = 26, turn = "volume:4" } } } }
    local r = survey.run(c.io, { used = used, elsewhere = function(found) return advice.missing(cfg, found) end })
    local moved = {}
    local list = advice.wiring { cfg = cfg, used = used, bad = {}, survey = r, moved = moved, turned = {}, pressed = {} }
    print((report.text(list, { "A report", header = header.picture(function(g)
      return (used[g] or "") .. (r.pins[g] and r.pins[g].state ~= "open" and ", " .. r.pins[g].state or "") end) }):gsub("\r", "")))
  end
end
