-- lualint: globals print _NATIVE MINIDEXED_START (as the kernel has them; what the modules print is kept)
-- walkthrough.lua: made-up users at a made-up Pi, who go through the walkthrough of new hardware
-- (src/lua/pinsafe/guide.lua). The code that decides is the real one: pinsafe, guide, steps, walk,
-- answers, small, ui, config, sched, hooks, fault. Only the natives, the drawing and what has no part in
-- it are replaced (P, below). run.sh starts it, many at a time; notes/simulated-users.md says how such a
-- thing is made, what it found, and what misleads.
--
--   luajit walkthrough.lua REPO DIR FIRST COUNT [KIND] [v]
--     DIR     its settings files go there: no other run may have the same
--     FIRST   the first seed; each user is drawn from theirs, and can be played again
--     KIND    one of Kinds, or any; v: the log as well
--
-- A trial (one seed): the hardware, wired at random; then up to six starts of the Pi (session), each with
-- all modules loaded anew; between them the user mends what the report names; in the end, does all that is
-- wired work? Printed: "seed N (KIND, S s): ...", a fault of ours; "GOAL N ...", what does not work in the
-- end; "OWN N ...", the same by their own doing or a locked card; and the sums, which run.sh adds up.
--
-- In it, in order: the hardware (W, world, knobs, lcd, led), the natives and modules, the settings, the
-- user (say: an answer; silly: a slip; user: what they do next), the main loop, the checks.
--
-- lcd and lcdslip have a small display and nothing else: they act only on words it showed (W.lcd).
--
-- SCRIPT=FILE in the environment: one user who does as FILE says, for the host test pinsafe
-- (tests/host/pinsafe/users has them). It returns { settings = the settings file's text, setup = fn(hw) (the
-- hardware changed: hw.knobs, button, led, lcd, world, shorts), pass = fn(c) (each pass, in the user's place;
-- c.check(name, got, want), c.done()) }.
local repo, dir, first, count, only, verbose = arg[1], arg[2], tonumber(arg[3]), tonumber(arg[4]), arg[5], arg[6]
if only == "any" then only = nil end
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
local ffi = require "ffi"
ffi.cdef [[ enum { MD_EV_UI = 3, MD_UI_CONTROL = 2, MD_UI_STORM = 3 };
typedef struct { int32_t wifi; uint32_t networks, refused, heard; char country[4]; int32_t link, dhcp; uint32_t asked, offers, refusals, server, mask, gateway; } md_net_status;
typedef struct { char ssid[33]; uint8_t wanted, security; int32_t level, freq; } md_wifi_network; ]]
local real_print, io_open, pristine = print, io.open, {}
for k in pairs(package.loaded) do pristine[k] = true end
local Kinds = { "good", "good", "mild", "confused", "chaos", "absent", "leaves", "hostile", "lcd", "lcdslip" }
local Rate = { lcd = 0, lcdslip = 0.15, good = 0, mild = 0.12, confused = 0.35, chaos = 0.7, hostile = 1, absent = 0, leaves = 0.1 }

local script = os.getenv("SCRIPT") and dofile(os.getenv("SCRIPT"))

local function trial(seed)
  math.randomseed(seed)
  for _ = 1, 5 do math.random() end
  local R = math.random
  local function chance(p) return R() < p end
  local function pick(t) return t[R(#t)] end
  local kind = only or pick(Kinds)
  local rate = Rate[kind]
  local small_only = kind == "lcd" or kind == "lcdslip"
  local W = { us = 5e6, log = {}, pulls = {}, enc = {}, out = {}, problems = {}, errors = {}, shorts = {} }
  local bad = {}
  local function fail(fmt, ...) bad[#bad + 1] = fmt:format(...) end

  ---- the hardware
  local two = chance(0.7)
  local Set = { { clock = 5, data = 6, switch = 13, turn = "menu", press_turn = "menu_press", click = "select", hold = "reboot", hold_time = 120000 },
                { clock = 12, data = 16, switch = 26, turn = "volume:4", click = "mute" } }
  local spare = { 4, 7, 8, 9, 10, 11, 17, 22, 23, 24, 25, 27 }
  local function take() return table.remove(spare, R(#spare)) end
  local knobs = {}
  for i = 1, two and 2 or 1 do
    local s = Set[i]
    local k = { clock = s.clock, data = s.data, switch = s.switch, at = 0, pressed = false, half = chance(0.15), pos = 0, ground = true, how = "right" }
    local h = R()
    if h < 0.12 then k.how, k.clock, k.data = "swapped", s.data, s.clock
    elseif h < 0.2 then k.how, k.data, k.switch = "mixed", s.switch, s.data
    elseif h < 0.32 then k.how, k.clock, k.data, k.switch = "elsewhere", take(), take(), take()
    elseif h < 0.38 then k.how, k.clock = "loose", nil
    elseif h < 0.42 then k.how, k.ground = "no ground", false
    elseif h < 0.46 then k.how, k.absent = "absent", true end
    knobs[i] = k
  end
  -- (two alike, and wired as each other: the one they call the menu knob is on the volume's pins)
  if #knobs == 2 and chance(0.12) then knobs[1], knobs[2] = knobs[2], knobs[1] end
  local button = chance(0.3) and { pin = take(), how = chance(0.2) and "always" or "right" } or nil
  local led = chance(0.5) and { pin = take(), low = chance(0.3), works = chance(0.85) } or nil
  local lcd = chance(0.6) and { address = chance(0.7) and 0x27 or 0x3F, works = chance(0.9), oled = chance(0.3) } or nil
  if lcd and lcd.oled then lcd.address, lcd.height = 0x3C, chance(0.5) and 64 or 32 end
  local world = { usb_midi = chance(0.8), din = chance(0.4), keyboard = chance(0.4), telnet = chance(0.3), monitor = chance(0.6), quiet = pick { 20, 27, 40, 60 },
                  sound = chance(0.85), locked = chance(0.05), demo = chance(0.4) }
  if small_only then
    lcd = lcd or { address = 0x27 }
    lcd.works = true
    world.monitor, world.keyboard, world.telnet = false, false, false
  end
  world.monitor = world.monitor or not (lcd and lcd.works) and not world.telnet and not world.serial

  if led and seed % 8 == 0 then W.shorts[led.pin] = true end    -- (until they mend it, after the first start)
  if script and script.setup then
    local hw = { knobs = knobs, button = button, led = led, lcd = lcd, world = world, shorts = W.shorts }
    script.setup(hw)
    button, led, lcd = hw.button, hw.led, hw.lcd
  end

  local function contacts(k)     -- which contacts are closed: a Gray code by position (4 a cycle)
    local p = k.pos % 4
    return p == 1 or p == 2, p == 2 or p == 3        -- (right: clock closes first)
  end
  local function grounded(pin)
    if W.shorts[pin] then return true end
    for _, k in ipairs(knobs) do
      if k.ground and not k.absent then
        local c, d = contacts(k)
        if c and k.clock == pin or d and k.data == pin or k.pressed and k.switch == pin then return true end
      end
    end
    if button and button.pin == pin and (button.pressed or button.how == "always") then return true end
    return false
  end
  local function level(pin, pull)
    if W.out[pin] ~= nil then return W.out[pin] end
    if grounded(pin) then return 0 end
    pull = pull or W.pulls[pin] or (pin <= 8 and 1 or -1)
    return (pull > 0 or pin <= 3) and 1 or 0
  end
  local function levels(pin, driven)
    local bits = 0
    for p = 0, 27 do
      local l = p == pin and (grounded(p) and 0 or driven) or level(p)
      if l == 1 then bits = bits + 2 ^ p end
    end
    return bits
  end
  local io = {
    levels = levels, kick = function() end,
    pull = function(p, n) W.pulls[p] = n return true end,
    try = function(p, l) return levels(p, l) end,
    watch = function() local n = {} for p = 0, 27 do n[p] = 0 end return n end,
    probe = function(sda, scl, a) return lcd and sda == 2 and scl == 3 and a == lcd.address and not lcd.gone and 1 or 0 end,
    recover = function() return 0 end, shorted = function() return 0 end, wait = function(us) W.us = W.us + us end,
  }

  local first_start, starts, config = true, 0, nil
  local cuts                                    -- the power may go in this start
  local platform = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0, MaxEncoders = 16, ThruRoutes = 32, MaxPanes = 16, BlockFrames = 64 }
  local lied, later_moved = {}, {}
  local original_text
  local function session()
  starts = starts + 1
  W = { lcd = {}, sent = {}, may_drive = {}, us = W.us, log = {}, pulls = {}, enc = {}, out = {}, problems = {}, errors = {}, shorts = W.shorts, touched = W.touched }
  for k in pairs(package.loaded) do if not pristine[k] then package.loaded[k] = nil end end
  ---- the natives and the modules left out
  -- (as native.lua has them: each start is a power on, MINIDEXED_START = 1, and not a safe one)
  local native = setmetatable({ constants = {}, test = {}, safe = false, restarted = false }, { __index = function(_, k) error("no native " .. tostring(k), 2) end })
  local N = native
  rawset(N, "md_clock_us", function() return W.us end)
  rawset(N, "md_log", function(sev, text) W.log[#W.log + 1] = text if text:find("^fault:") then W.errors[#W.errors + 1] = text end end)
  for _, k in ipairs { "md_fault_led", "md_control_storm", "md_watchdog_kick", "md_midi_led", "md_gpio_input", "md_act_led", "md_box_add" } do rawset(N, k, function() end) end
  rawset(N, "md_midi_release", function(device) W.released = device return 1 end)
  rawset(N, "md_midi_led", function(pin) W.led_back = pin end)
  rawset(N, "md_gpio_read", function(p) W.pulls[p] = 1 return level(p) end)
  rawset(N, "md_gpio_levels", function() return levels() end)
  rawset(N, "md_gpio_write", function(p, l)
    local whose = config.pins_used[p]
    if W.shorts[p] then fail("GPIO %d is shorted, and was driven", p)
    elseif whose ~= "midi_led.pin" and whose ~= "fault_led.pin" and not W.may_drive[p] then fail("GPIO %d was driven, and is %s's", p, tostring(whose)) end
    W.out[p] = l
    return 1
  end)
  rawset(N, "md_device_present", function() return 0 end)
  rawset(N, "md_power_low", function() return 0 end)
  rawset(N, "md_audio_failed", function() return 0 end)
  rawset(N, "md_firmware_get", function() return 0 end)
  rawset(N, "md_usb_started", function() return 1 end)
  rawset(N, "md_net_info", function() return 0 end)
  rawset(N, "md_net_ip", function() return 0 end)
  rawset(N, "md_serial_received", function(b, e) b[0], e[0] = 0, W.din_errors or 0 return 1 end)
  rawset(N, "md_reboot", function() W.rebooted = true end)
  rawset(N, "md_boot_level", function() return 0 end)
  local Delta = { [0] = 0, -1, 1, 0, 1, 0, 0, -1, -1, 0, 0, 1, 0, 1, -1, 0 }
  rawset(N, "md_control_encoder", function(slot, c, d, t)
    if c == 0 then W.enc[slot] = nil return 1 end
    local e = W.enc[slot]
    if e and e.c == c and e.d == d and e.t == t then return 1 end
    for s, o in pairs(W.enc) do if o.c == c or o.c == d or o.d == c or o.d == d then W.enc[s] = nil end end
    W.pulls[c], W.pulls[d] = 1, 1
    W.enc[slot] = { c = c, d = d, t = t, state = level(c, 1) * 2 + level(d, 1), count = 0 }
    return 1
  end)
  local P = package.preload
  P.logging = function() return { save = function() W.saved_log = true end } end
  P.midi = nil
  for _, k in ipairs { "native", "events", "trace", "actions", "menu", "display", "screen", "panels", "net", "hardware", "pckeyboard", "card", "performance",
                       "demo", "console", "main", "buildinfo" } do P[k] = nil end
  local raw
  P.native = function() return native end
  P.events = function() return { on = function(_, fn) raw = fn end } end
  P.midi = function() return { counts = { device = W.sent } } end
  P.trace = function() return { enabled = function() return false end } end
  P.actions = function() return { register = function() end, run = function(a) if package.loaded['pinsafe.guide'] and package.loaded['pinsafe.guide'].running() then W.acted = a end return true end } end
  P.menu = function() return {
    message = function(a, b, c, ms) assert(type(a) == "string" and type(b) == "string" and type(c) == "string", "menu.message") W.small = a .. "|" .. b .. "|" .. c
      if a == "" and b ~= "" then W.lcd[b] = true end W.lcd[c] = true
      local more = { "", "", "", "" }
      if lcd and lcd.oled and lcd.height == 64 then require("hooks").run("display.draw", more, 20) end
      for i = 3, 4 do W.lcd[more[i]:sub(2)] = true end
      if #a + #b + 1 > 16 or #c > (lcd and lcd.oled and 19 or 15) then W.errors[#W.errors + 1] = "too long: " .. W.small end end, welcome = function() end,
    dismiss = function() end, event = function() end } end
  P.display = function() return { rows = function() return lcd and lcd.oled and lcd.height == 64 and 4 or 2 end, welcome_lines = function() end, columns = function() return lcd and lcd.oled and 20 or 16 end, answers = function() return lcd ~= nil and not lcd.gone end } end
  P.screen = function() return { size = function() if world.monitor then return 192, 60 end return 0, 0 end, area = function() return 4, 2, 184, 56 end, cells = function(s) return s end } end
  P.panels = function()
    local function open(o, t) o.is_open, W.page = true, t return true end
    return { label = function(t) assert(type(t) == "string") return { t } end,
             overlay = function() return { open = open, update = open, close = function(o) o.is_open = false end } end }
  end
  P.net = function() return { WPAConfig = dir .. "/none", state = function() return { name = "MiniDexed", seconds = 0 } end, name = function() return "MiniDexed" end,
                              clients = function() return world.telnet and 1 or 0 end, goodbye = function() end } end
  P.hardware = function() return { usb = function(k) if k == "midi" then return world.usb_midi, world.usb_midi and 1 or 0 end return k == "keyboard" and world.keyboard, 0 end,
                                   dac = function() return true end, board = function() end, monitor = function() return { asked = false } end } end
  local menukeys = { "the menus" }
  P.pckeyboard = function()
    local M = { focus = menukeys }
    function M.take(h) M.focus = h end
    function M.leave(h) if M.focus == h then M.focus = menukeys end end
    return M
  end
  P.card = function() return { locked = function() return world.locked end } end
  P.performance = function() return { busy = function() return false end, write_file = function(path, text, done) W.report = text done(true) end } end
  P.demo = function()
    return { start = function() W.playing = true return true end, stop = function() W.playing = false if W.demo_fails then error("made up") end end }
  end
  local commands = {}
  P.console = function() return { add = function(n, fn) commands[n] = fn end } end
  P.main = function() return { settled = true } end
  P.buildinfo = function() return { describe = "sim" } end
  print = function(...) local t = { ... } for i = 1, select("#", ...) do t[i] = tostring(t[i]) end W.log[#W.log + 1] = table.concat(t, "\t") end
  MINIDEXED_START, _NATIVE = 1, nil

  ---- the settings
  config = require "config"
  config.File, config.LastGood, config.Before = dir .. "/s" .. first .. ".lua", dir .. "/g" .. first .. ".lua", dir .. "/b" .. first .. ".lua"
  local util, datafile = require "util", require "datafile"
  local list = {}
  for i = 1, #knobs do list[i] = Set[i] end
  local lines = { "display = { type = \"" .. (lcd and (chance(0.8) and "hd44780" or "none") or "hd44780") .. "\" }", "hd44780.i2c_address = 0x27",
    "sound.device = \"i2s\"", "controls.encoders = " .. datafile.serialize(list), "debug.walkthrough = true", world.demo and "debug.demo = true" or "" }
  if lcd and lcd.oled then lines[1] = "display.type = \"ssd1306\"" end
  if button then lines[#lines + 1] = ("controls.buttons = { { pin = %d, click = \"panic\" } }"):format(button.pin) end
  if led then lines[#lines + 1] = "midi_led.pin = " .. led.pin end
  if first_start then
    original_text = script and script.settings or table.concat(lines, "\n") .. "\n"
    local f = io_open(config.File, "wb") f:write(original_text) f:close()
    first_start = false
  end
  os.remove(config.LastGood)
  local text_before = datafile.read(config.File)    -- (what an earlier start wrote, with its yes)
  config.load(config.File, platform)

  ---- the start
  local pinguard = require "pinguard"
  pinguard.io = io
  if pinguard.boot(config.current) then config.load(config.File, platform) end
  require("pinsafe.early").survey(config.current)
  local pinsafe = require "pinsafe"
  local sched, ui, hooks = require "sched", require "ui", require "hooks"
  local walk, pckeyboard = require "pinsafe.walk", require "pckeyboard"
  ui.start(config.current)
  local w
  local new = walk.new
  walk.new = function(...) w = new(...) W.walks = (W.walks or 0) + 1 return w end
  pinsafe.start(config.current)
  local guide = require "pinsafe.guide"

  ---- the user
  local q, off_said, yes_said = {}, {}, {}        -- q: { at (us), fn }: what the hands do next
  local lefts = {}
  local function later(ms, fn) q[#q + 1] = { W.us + ms * 1000, fn } end
  local function busy() return #q > 0 end
  local function note_wires() W.touched = true end
  local function turn(k, n, right, ms)
    local t = 0
    for _ = 1, n * (k.half and 2 or 4) do
      later(t, function() k.pos = k.pos + (right and 1 or -1) end)
      t = t + ms / 4
      if k.half and _ % 2 == 0 or not k.half and _ % 4 == 0 then t = t + (chance(0.5) and 300 or 20) end
    end
    return t
  end
  local function press(k, ms)
    local v = w and not w.ended and w:view(W.us / 1000)
    if v and v.asks then yes_said[v.title], lied[v.title] = true, true end    -- (a proven knob pressed is an answer)
    later(0, function() k.pressed = true end) later(ms or 120, function() k.pressed = false end)
    return ms or 120
  end
  -- What the hands do by chance is an answer too, whatever they meant: a switch let go or three of a note are a yes where
  -- something is asked, a switch held is an "off" where nothing is
  local held, last_note, same = {}, nil, 0
  local function seen()
    local v = w and not w.ended and w:view(W.us / 1000)
    if not v or v.note then held = {} return end
    local function down(pin, pressed) return pressed or pin and W.shorts[pin] end
    local function look(i, pin, pressed)
      if not down(pin, pressed) then held[i] = nil return end
      held[i] = held[i] or W.us
      if v.asks then yes_said[v.title] = true
      elseif W.us - held[i] >= 1e6 then off_said[v.title] = true end
    end
    for i, k in ipairs(knobs) do look(i, k.switch, k.pressed) end
    if button then look("button", button.pin, button.pressed) end
  end
  local function note(n, dev)
    same = n == last_note and same + 1 or 1
    last_note = n
    local v = w and not w.ended and w:view(W.us / 1000)
    if v and v.asks and same >= 3 then yes_said[v.title] = true end
    local d = ffi.new("uint8_t[3]", 0x90, n, 90)
    W.sent[dev] = 1
    hooks.run("midi.in", dev, d, 3, 0)
    d[0], d[2] = 0x80, 0
    hooks.run("midi.in", dev, d, 3, 0)
  end
  local keycodes = require "keycodes"
  local function key(c)
    if hooks.run("ui.input", "keyboard") then fail("the keyboard's input was used up") end
    if type(pckeyboard.focus) == "table" and pckeyboard.focus.key then pckeyboard.focus.key(c, 0) end
  end
  local function channels()      -- how this user can answer
    local c = {}
    if small_only then
      if W.lcd["Turn, and press"] then c[1] = "knob" end
      if W.lcd["C, C, C: Yes"] or W.lcd["C, C, C: Keep"] then c[#c + 1] = "note" end
      return c
    end
    if world.keyboard then c[#c + 1] = "key" end
    if world.telnet then c[#c + 1] = "word" end
    for _, line in ipairs(W.how or {}) do
      if line:find("turn to choose, press") then c[#c + 1] = "knob" end
      if line:find("MIDI keyboard: any C") and (world.usb_midi or world.din) then c[#c + 1] = "note" end   -- (either keyboard)
    end
    return c
  end
  local Char = { yes = keycodes.letter("Y"), again = keycodes.letter("N"), off = keycodes.letter("D") }
  local function say(what)
    local v = w and w:view(W.us / 1000)
    local c = channels()
    if not v or #c == 0 then return false end
    if not v.asks and small_only then        -- (all there is: hold what works)
      if what ~= "off" or not W.lcd["Skip: hold knob"] then return false end
      local title = v.title
      off_said[title] = true
      for _, x in ipairs(w.results) do
        local k = x.state == "works" and (x.title == "Menu knob" and knobs[1] or x.title == "Volume knob" and knobs[2])
        if k then later(0, function() k.pressed = true end) later(2000, function() k.pressed = false end) return true end
      end
      return false
    end
    if what == "off" and v.title then off_said[v.title] = true end
    -- (at the end, with a part that does not work, it is "Yes, but start normally": that keeps the rest)
    if v.title and (what == "yes" or what == "off" and v.labels.off:find("^Yes")) then yes_said[v.title] = true end
    local how = pick(c)
    W.said = (W.said or 0) + 1
    if how == "key" then key(Char[what])
    elseif how == "word" then commands[what == "yes" and "y" or what == "again" and "n" or "d"]()
    elseif how == "note" then
      local dev = world.usb_midi and "umidi1" or "ttyS1"
      for i = 0, 2 do later(i * 350, function() note(({ yes = 60, again = 62, off = 64 })[what], dev) end) end
    else
      local k                    -- the knob that the lines name
      for _, line in ipairs(W.how) do
        if line:find("^Menu knob") then k = knobs[1] elseif line:find("^Volume knob") then k = knobs[2] end
      end
      if not k or not v.asks then return false end
      local want = what == "yes" and 1 or what == "again" and 2 or 3
      local steps = want - (W.at or 1)
      local t = steps ~= 0 and turn(k, math.abs(steps), steps > 0, 200) or 0
      local title = v.title
      local function look(n)
        local now = w and not w.ended and w:view(W.us / 1000)
        if not now or now.note or now.title ~= title or n == 0 then return end
        if W.a.at ~= want then
          local more = turn(k, 1, want > W.a.at, 200)
          later(more + 400, function() look(n - 1) end)
        else
          later(0, function() k.pressed = true end)
          later(120, function() k.pressed = false end)
        end
      end
      later(t + 400, function() look(8) end)
    end
    return true
  end
  local function which(title) return title == "Menu knob" and knobs[1] or title == "Volume knob" and knobs[2] end
  local function truth(v)        -- what an attentive user would answer
    if v.title == "MIDI LED" then
      if not led.works then return W.tries >= 2 and "off" or "again" end
      local lit = 0
      for _, l in ipairs(W.seen_led or {}) do lit = lit + ((l == 1) ~= led.low and 1 or 0) end
      return lit > #(W.seen_led or {}) / 2 and "yes" or W.tries >= 4 and "off" or "again"
    elseif v.title == "Display" then
      local ok = lcd and lcd.works and not lcd.gone and config.current.display.type == (lcd.oled and "ssd1306" or "hd44780")
      if ok and lcd.oled then ok = config.current.ssd1306.height == lcd.height and config.current.ssd1306.controller == "ssd1306" end
      return ok and "yes" or W.tries >= 4 and "off" or "again"
    elseif v.title == "Sound" then
      return world.sound and config.current.sound.master_volume >= world.quiet and "yes" or W.tries >= 5 and "off" or "again"
    end
    return "yes"
  end
  local function plug(k, v)        -- a wire pulled or moved while it goes on
    note_wires()
    local c = pick { "clock", "data", "switch" }
    local was = k[c]
    local mine = k == knobs[1] and "Menu knob" or "Volume knob"
    for _, x in ipairs(w and w.results or {}) do if x.title == mine then later_moved[mine] = starts end end
    k[c] = nil
    later(pick { 2000, 15000, 60000 }, function() k[c] = chance(0.7) and was or take() or was end)
  end
  local function silly(v)
    local k = pick(knobs)
    local r = R(kind == "hostile" and 19 or 16)
    W.silly = (W.silly or 0) + 1
    if r == 1 then turn(k, R(1, 12), false, pick { 30, 120 }) if which(v.title) == k then lefts[k], lied[v.title] = (lefts[k] or 0) + 1, true end    -- (to the left, as if it were the right)
    elseif r == 2 then turn(k, R(1, 12), true, pick { 30, 120 })
    elseif r == 3 then press(k, pick { 60, 1500, 5000 })
    elseif r == 4 then local t = turn(k, 4, true, 100) later(t / 2, function() k.pressed = true end) later(t + 900, function() k.pressed = false end)
    elseif r == 5 then later(R(5000, 30000), function() end)
    elseif r == 6 then
      local what = pick { "yes", "again", "off" }
      if what == "yes" and v.asks and truth(v) ~= "yes" then lied[v.title] = true end
      say(what)
    elseif r == 7 and world.keyboard then for _ = 1, R(2, 12) do local c = R(4, 57) if (c == Char.yes or c == keycodes.Enter) and w then yes_said[w:view(W.us / 1000).title] = true lied[w:view(W.us / 1000).title] = true end if c == Char.off then off_said[w:view(W.us / 1000).title] = true end key(c) end
    elseif r == 8 and world.keyboard and chance(0.15) then key(keycodes.Escape)
    elseif r == 9 then plug(k, v)
    elseif r == 10 then local p = pick { k.clock or 5, k.data or 6, k.switch or 13 } note_wires() W.shorts[p] = true later(pick { 1000, 20000 }, function() W.shorts[p] = nil end)
    elseif r == 11 then world.usb_midi = not world.usb_midi later(pick { 3000, 20000 }, function() world.usb_midi = true end)
    elseif r == 12 then for i = 1, R(1, 14) do later(i * 250, function() if world.usb_midi then note(pick { 60, 60, 62, 64, 65, 67, 67, 72, R(30, 90) }, "umidi1") end end) end
    elseif r == 13 and lcd then lcd.gone = true later(20000, function() lcd.gone = nil end)
    elseif r == 17 then commands.pinsafe({ "off" }) later(R(10, 5000), function() if commands.pinsafe then commands.pinsafe({ "walk" }) end end)
    elseif r == 18 then commands.pinsafe({ pick { "walk", "page", "nonsense" } })
    elseif r == 19 then commands.pinsafe({})
    elseif r == 14 and not small_only then world.telnet = not world.telnet
    elseif r == 15 then W.din_errors = (W.din_errors or 0) + R(1, 40)
    elseif button then button.pressed = true later(pick { 60, 3000 }, function() button.pressed = false end) end
  end
  local last_title                              -- (what is asked, as the user saw it last)
  local last_text, react_at, leave_at = nil, 0, kind == "leaves" and W.us + R(5, 120) * 1e6 or math.huge
  W.tries = 0
  local function user()
    for i = #q, 1, -1 do if W.us >= q[i][1] then local fn = q[i][2] table.remove(q, i) fn() end end
    if kind == "absent" or W.us >= leave_at or not w or w.ended or not guide.running() then return end
    local v = w:view(W.us / 1000)
    if not v or v.note then return end
    local text = v.title .. v.text .. (w.tries or 0)
    if text ~= last_text and v.title ~= last_title then W.lcd = {} end
    if text ~= last_text then
      if v.title ~= last_title then W.tries, last_title = 0, v.title end
      last_text, react_at, W.seen_led = text, W.us + R(kind == "hostile" and 10 or 700, kind == "good" and 2500 or kind == "hostile" and 100 or 9000) * 1000, {}
    end
    if led and v.title == "MIDI LED" and #W.seen_led < 300 then W.seen_led[#W.seen_led + 1] = W.out[led.pin] or 0 end
    if W.us < react_at or busy() and kind ~= "hostile" then return end
    react_at = W.us + (kind == "hostile" and R(20, 400) or R(4000, 9000)) * 1000
    if kind == "hostile" and W.us - W.began > 180e6 then leave_at = W.us return end
    if chance(rate) then return silly(v) end
    if v.title == "MIDI LED" and #W.seen_led < 60 then react_at = W.us + 1500000 return end
    local k = which(v.title)
    if k then
      W.asked_knob = (W.asked_knob or 0) + 1
      if v.text:lower():find("press", 1, true) then
        W.presses = (W.last_press == v.title and W.presses or 0) + 1
        W.last_press = v.title
        if W.presses > 4 and say("off") then return end
        if W.presses <= 6 then press(k) end
      else
        W.turned = (W.last_turn == v.title and W.turned or 0) + 1
        W.last_turn = v.title
        if W.turned > 6 and say("off") then return end
        if W.turned <= 8 then turn(k, k.half and R(8, 12) or 5, true, pick { 60, 150, 300 }) end
      end
    elseif v.title:find("^Button") then
      if button.how == "always" then say("off") else button.pressed = true later(100, function() button.pressed = false end) end
    elseif v.title == "USB MIDI" then if world.usb_midi then note(R(40, 80), "umidi1") end
    elseif v.title == "MIDI IN socket" then if world.din then note(R(40, 80), "ttyS1") end
    elseif v.asks then
      local what = truth(v)
      if say(what) and what ~= "yes" then W.tries = W.tries + 1 end
    end
  end
  local answers = require "pinsafe.answers"
  local new_answers = answers.new
  answers.new = function() W.a = new_answers() return W.a end

  ---- the main loop
  local data = ffi.new("uint8_t[4]")
  local function encoders()
    for slot, e in pairs(W.enc) do
      local now = level(e.c, 1) * 2 + level(e.d, 1)
      if now ~= e.state % 4 then
        e.state = (e.state * 4 + now) % 16
        e.count = e.count + Delta[e.state]
        local at_rest = e.t == 4 and now == 3
        local need = at_rest and 2 or e.t
        local s = e.count >= need and 1 or e.count <= -need and -1 or 0
        if s ~= 0 or at_rest then e.count = 0 end
        if s ~= 0 then data[0], data[1], data[2] = 2, slot, s % 256 raw({ kind = 3 }, data, 3) end
      end
    end
  end
  local start, ended_at = W.us, nil
  W.began = W.us
  local cut_at = cuts and W.us + R(4, 90) * 1e6 or math.huge
  local limit = 25 * 60e6
  while W.us - start < limit do
    W.us = W.us + 10000
    if W.us >= cut_at then W.cut = true break end
    if script then
      for i = #q, 1, -1 do if W.us >= q[i][1] then local fn = q[i][2] table.remove(q, i) fn() end end
      script.pass { W = W, w = w, guide = guide, config = config, commands = commands, knobs = knobs, turn = turn, press = press,
                    note = note, busy = busy, ms = W.us / 1000, io = io, bad = bad, pinsafe = pinsafe, natives = N,
        check = function(name, got, want)
          script.checks = (script.checks or 0) + 1
          if got ~= want then fail("%s: got %s, want %s", name, tostring(got), tostring(want)) end
        end,
        done = function()
          for _, b in ipairs(bad) do real_print("FAILED: " .. b) end
          if verbose then for _, l in ipairs(W.log) do real_print("  " .. l) end end
          real_print(("%d checks, %d failed"):format(script.checks or 0, #bad))
          os.exit(#bad == 0 and (script.checks or 0) > 0 and 0 or 1)
        end }
    else
      user()
      seen()
    end
    encoders()
    ui.tick()
    sched.run()
    if w and w.results[1] and not W.first_result then W.first_result = W.us end
    if hooks.lists.tick then hooks.run("tick") end
    W.n = (W.n or 0) + 1 if W.a then if W.n % 50 == 0 then W.how = W.a:how() end W.at = W.a.at end
    if ended_at and guide.running() then ended_at = nil end
    if w and w.ended and not guide.running() then
      ended_at = ended_at or W.us
      if W.us - ended_at > 9e6 and not busy() then break end
    end
    if #W.errors > 3 then break end
  end

  ---- was it all right?
  for _, e in ipairs(W.errors) do fail("an error: %s", e:match("^[^\n]*\n?[^\n]*")) end
  if W.cut then                  -- the power went: what is on the card is whole, and says how far it got
    config.load(config.File, platform)
    if #config.warnings > 0 then fail("after a power cut, the settings file: %s", config.warnings[1]) end
    if w and #w.results > 0 and not world.locked and W.us - (W.first_result or W.us) > 8e6 and not (W.report or ""):find("TRIED WITH YOU", 1, true) then
      fail("after a power cut, the report does not say what was tried") end
  elseif not w then
    if world.monitor or lcd and not lcd.gone or world.telnet then fail("it never began") end
  elseif not ended_at then fail("it did not end in %d min (step %s)", limit / 60e6, tostring(w:step() and w:step().title))
  else
    local took = (ended_at - start) / 1e6
    if kind == "absent" and took > 310 then fail("no one there, and it took %d s", took) end
    if kind == "good" and took > 600 then fail("a good user took %d s", took) end
    if kind == "leaves" and ended_at - math.max(leave_at, start) > 300e6 then fail("it went on for %d s with no one there", (ended_at - leave_at) / 1e6) end
    if W.playing then fail("the scale plays on") end
    if pckeyboard.focus ~= menukeys then fail("the keyboard was not given back") end
    if hooks.run("ui.input", "control") then fail("the controls were not given back") end
    if W.acted then fail("a control worked the menus meanwhile") end
    -- the settings on the card
    package.loaded.fault = nil
    local text = datafile.read(config.File)
    local changed = text:find("Found by the walkthrough", 1, true)
    if changed and text ~= text_before and not yes_said.Finished and kind ~= "hostile" then fail("the file was changed without a yes") end
    config.load(dir .. "/s" .. first .. ".lua", platform)
    if #config.warnings > 0 then fail("the settings file: %s", config.warnings[1]) end
    local kept = config.asked("controls.encoders")
    for i, k in ipairs(knobs) do
      local e, r = kept[i], nil
      for _, x in ipairs(w.results) do if x.title == (i == 1 and "Menu knob" or "Volume knob") then r = x end end
      if not e then fail("knob %d is gone from the file", i) else
        local right = e.clock == k.clock and e.data == k.data
        local able = k.ground and not k.absent and k.clock and k.data
        if kind == "good" and w.ended == "done" and able and (k.how ~= "mixed" or true) then
          if not r or r.state ~= "works" then fail("a good user's knob (%s%s): %s, %s", k.how, k.half and ", half" or "", r and r.state or "none", r and r.text or "") end
          if changed and not right then fail("a good user's knob (%s): kept as %d %d, wired %d %d", k.how, e.clock, e.data, k.clock, k.data) end
          if changed and right and k.half and e.resolution ~= "half" then W.half_missed = true end
          if changed and right and not k.half and e.resolution then fail("a good user's knob: set to %s, and it is not", e.resolution) end
        end
        if k.how == "right" and not W.touched and changed and not right and (lefts[k] or 0) < 2 then
          fail("a knob that was right was made wrong: %d %d", e.clock, e.data)
        end
        if r and r.state == "off" and not off_said[r.title] and kind ~= "chaos" and kind ~= "confused" then fail("%s was switched off unasked", r.title) end
      end
    end
    if kind == "good" and w.ended ~= "done" then fail("a good user: ended %s", w.ended) end
    if not W.report and not world.locked then fail("no report") end
  end
  for _, l in ipairs(W.log) do if l:find("nil", 1, true) and not l:find("i2c_address = nil", 1, true) then fail("a nil is shown: %s", l) break end end
  return ended_at and (ended_at - start) / 1e6 or -1, w and w.ended, w and w.results or {}
  end

  ---- one start after another, as someone with a new Pi goes about it
  local total, logs, longest = 0, {}, 0
  local ended, results, took
  local firstkind = kind
  while starts < 6 do
    cuts = kind ~= "absent" and chance(0.12)
    took, ended, results = session()
    for _, l in ipairs(W.log) do logs[#logs + 1] = l end
    logs[#logs + 1] = ("=== end of start %d: %s%s"):format(starts, tostring(ended), W.cut and " (POWER CUT)" or "")
    longest = math.max(longest, took)
    config.load(config.File, platform)
    if not config.current.debug.walkthrough or kind == "absent" or world.locked and not W.cut then break end
    -- they read the report, and put right what it names
    local report = W.report or ""
    for i, k in ipairs(knobs) do
      local title = i == 1 and "Menu knob" or "Volume knob"
      if report:find(title, 1, true) and chance(0.8) then
        -- (to where the report says, unless a wire is there already)
        local s, told_pins = {}, config.asked("controls.encoders")[i] or Set[i]
        for _, c in ipairs { "clock", "data", "switch" } do
          s[c] = told_pins[c]
          for j, o in ipairs(knobs) do if o.clock == s[c] or o.data == s[c] or o.switch == s[c] then s[c] = nil end end
          s[c] = s[c] or not k[c] and take() or nil
        end
        if k.how == "loose" and not k.clock then k.clock, k.how = s.clock, "right" end
        if k.how == "no ground" then k.ground, k.how = true, "right" end
        if k.how == "absent" then k.absent, k.how = false, "right" end
        for _, c in ipairs { "clock", "data", "switch" } do if not k[c] then k[c] = s[c] end end
      end
      k.pressed = false
      k.pos = math.floor(k.pos / (k.half and 2 or 4) + 0.5) * (k.half and 2 or 4)     -- (it clicks into place)
    end
    if led and not led.works and chance(0.8) then led.works = true end
    if lcd then lcd.gone = nil if not lcd.works and chance(0.8) then lcd.works = true end end
    if not world.sound and chance(0.8) then world.sound = true end
    if button and button.how == "always" and chance(0.8) then button.how = "right" end
    W.shorts = {}
    if not (lcd and lcd.works) then if not small_only then world.telnet = world.telnet or not world.monitor end end
    rate = rate * 0.6
    if kind == "leaves" then kind, rate = "mild", 0.1 end
  end

  ---- the goal: at the next start, does all that is wired work?
  local file = config.asked
  local report = W.report or ""
  local missed, unsaid, own = {}, {}, false
  local function part(title, able, right)
    if able and right then return end
    local state
    for _, x in ipairs(results) do if x.title == title then state = x.state end end
    -- (their own doing: a wire moved after it was tried, a yes to what did not work, a D and "leave the rest")
    if later_moved[title] == starts or lied[title] or state == "off" then own = true else missed[#missed + 1] = title end
    local copied = report:find("Found, and not kept", 1, true)
    if state == "works" and not copied and not lied[title] and not W.touched and not world.locked then unsaid[#unsaid + 1] = title end
    if state ~= "works" and not report:find(title, 1, true) and not world.locked then unsaid[#unsaid + 1] = title .. " (not in the report)" end
  end
  for i, k in ipairs(knobs) do
    local e = file("controls.encoders")[i]
    part(i == 1 and "Menu knob" or "Volume knob", k.ground and not k.absent and k.clock and k.data, e.clock == k.clock and e.data == k.data and (not k.switch or e.switch == k.switch))
  end
  if led then part("MIDI LED", led.works, file("midi_led.pin") == led.pin and (file("midi_led.active_low") == true) == led.low) end
  if lcd then
    local want = lcd.oled and "ssd1306" or "hd44780"
    part("Display", lcd.works, file("display.type") == want and file(want .. ".i2c_address") == lcd.address
      and (not lcd.oled or file("ssd1306.height") == lcd.height and file("ssd1306.controller") == "ssd1306"))
  end
  part("Sound", world.sound, file("sound.master_volume") >= world.quiet)
  if firstkind ~= "absent" then for _, u in ipairs(unsaid) do fail("not working, and not said: %s", u) end end
  W.log = logs
  local how = firstkind == "absent" and "no one" or #missed == 0 and (own and "own doing" or "all works") or world.locked and "card locked" or "not all: " .. table.concat(missed, ", ")
  return bad, firstkind, W, how, longest, starts
end

local failures, by, times, half, goal, nstarts = 0, {}, {}, 0, {}, 0
for seed = first, first + count - 1 do
  local ok, bad, kind, W, how, took, starts = xpcall(trial, debug.traceback, seed)
  if not ok then real_print(("seed %d: BROKE: %s"):format(seed, bad)) failures = failures + 1
  else
    by[kind] = (by[kind] or 0) + 1
    times[kind] = math.max(times[kind] or 0, took)
    nstarts = nstarts + starts
    goal[kind] = goal[kind] or { 0, 0 }
    if how == "own doing" or how == "card locked" then real_print(("OWN %d (%s): %s"):format(seed, kind, how)) end
    goal[kind][how == "all works" and 1 or 2] = goal[kind][how == "all works" and 1 or 2] + 1
    if how:find("^not all") then real_print(("GOAL %d (%s, %d starts): %s"):format(seed, kind, starts, how)) end
    if W.half_missed then half = half + 1 end
    if #bad > 0 then
      failures = failures + 1
      real_print(("seed %d (%s, %.0f s): %s"):format(seed, kind, took, table.concat(bad, "; ")))
    end
    if verbose then for _, l in ipairs(W.log) do real_print("  " .. l) end end
  end
end
local s = {}
for k, n in pairs(by) do s[#s + 1] = ("%s %d/%d (longest %.0f s)"):format(k, goal[k][1], n, times[k]) end
table.sort(s)
real_print(("%d trials, %d with something wrong; %s; half-step knobs not noticed: %d"):format(count, failures, table.concat(s, ", "), half))
