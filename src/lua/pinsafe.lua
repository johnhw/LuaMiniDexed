-- pinsafe.lua: help with a new Pi: what is wired wrongly, or not at all, found and
-- said in words, with what to do about it; and why the network, the HDMI screen
-- or the sound does not come up. It runs with the demo (the settings debug.demo
-- and debug.pinsafe). What protects the Pi, always, is pinguard.lua.
--
--   pinsafe.survey(cfg)     from config.load, at power on, before any device has
--                           its pins: the header surveyed (pinsafe/survey.lua)
--   pinsafe.start(cfg)      main.lua's boot step: the findings shown, and kept up
--                           to date for pinsafe.WatchMs after the last change, as
--                           the knobs are tried and the network comes up
--   pinsafe.stop()          no more of that; the pins nothing uses as at power on
--   pinsafe.running()
--   pinsafe.findings()      the findings now (pinsafe/advice.lua says what one is)
--   pinsafe.report()        the report as text
--   pinsafe.show()          the page on the HDMI screen, or away again
--   pinsafe.walk()          the walkthrough, now (pinsafe/guide.lua): with the setting
--                           debug.walkthrough it begins by itself once the Pi is up
--
-- Where it says so:
--   * SD:/WIRING-REPORT.txt (M.File), written again when something changes;
--     not on a read-only card;
--   * the log, so the serial and telnet consoles; what is wrong is a problem too
--     (fault.warn: the menu's Problems);
--   * the LCD or OLED: a few words on each, in turn, until a control is used, and
--     again when none is for a while;
--   * the HDMI screen: a page over the dashboard (pinsafe/page.lua);
--   * the console command pinsafe, and the action wiring (the page);
--   * the Pi's own green LED, for someone with nothing else that works (pinsafe/blink.lua).
--
-- What it does by itself, until the next start, never in the settings file nor in a
-- checkpoint (config.set_for_now): a
-- display that answers at another address, or is of the other kind, is used (its
-- finding's use); a knob that turns on pins nothing uses takes the place of
-- one that nothing came from.
--
-- The parts, all of them data in and out, tested on the host with made-up
-- circuits (tests/host/pinsafe): pinsafe/header.lua (the header's pins),
-- survey.lua, watch.lua (what moves), advice.lua (the wiring), wifi.lua (the
-- network), pi.lua (the board, the power, the monitor), report.lua (the text).

local bit = require "bit"
local ffi = require "ffi"
local native = require "native"
local config = require "config"
local pinguard = require "pinguard"
local header = require "pinsafe.header"
local survey = require "pinsafe.survey"
local advice = require "pinsafe.advice"
local blink = require "pinsafe.blink"
-- The rest is required by M.start: config.load runs M.survey before it is there.

local M = {}

M.File = "SD:/WIRING-REPORT.txt"
M.LookMs = 500                  -- the findings made again so often
M.SlowMs = 5000                 -- and what takes longer to ask (the power)
M.WatchMs = 600000              -- it stops when nothing has changed for so long
M.WriteMs = 5000                -- between two writes of the report, at least
M.PageMs = 2500                 -- a page on the small display
M.EndMs = 8000                  -- after the walkthrough, which says how it ended
M.PauseMs = 15000               -- after a control was used, before its pages go on
M.Rounds = 10                   -- times it shows them all
M.ScreenMs = 120000             -- the HDMI page goes when nothing changed for so long,
M.WellMs = 20000                -- or for this, if nothing is wrong
M.UsbSeconds = 8                -- a USB keyboard is there by then
M.BlinkMs = 40                  -- the green LED looked after so often
M.WalkSeconds = 4               -- the walkthrough begins so long after the start, at the earliest

local result                    -- survey.run's
local opts                      -- what it was run with
local serial_console            -- the log has GPIO 14 and 15

---------------------------------------------------------------------------
-- Before the devices

function M.survey(cfg)
  if not pinguard.on() then return end
  serial_console = native.md_device_present("ttyS1") ~= 0       -- (only the log has it yet)
  opts = { used = {}, skip = {}, elsewhere = function(found) return advice.missing(cfg, found) end }
  for pin, whose in pairs(config.pins_used) do opts.used[pin] = whose end
  if serial_console then opts.skip[14], opts.skip[15] = "the serial console", "the serial console" end
  for pin, why in pairs(config.pins_bad) do opts.skip[pin] = why end
  -- (GPIO 2 and 3 are a bus unless a button or a knob is on them)
  opts.i2c = (opts.used[2] or "I2C") == "I2C" and (opts.used[3] or "I2C") == "I2C"
  -- (the green LED flickers meanwhile: the Pi is alive)
  local io = setmetatable({}, { __index = pinguard.io })
  function io.kick()
    native.md_act_led(blink.lit("look", tonumber(native.md_clock_us()) / 1000) and 1 or 0)
    pinguard.io.kick()
  end
  result = survey.run(io, opts)
  survey.leave(io, result, opts)
end

---------------------------------------------------------------------------
-- What is known now

local report, wifi, pi, watch, page                     -- (M.start's requires)
local net, ui, menu, sched, hooks, fault, hardware, screen, card, performance, display
local log

local watching                  -- watch.new's
local taken = {}                -- [slot] = the knob found elsewhere that it was given
local guide                     -- pinsafe/guide.lua, once the walkthrough is wanted
local walk_wanted = false       -- it is to begin
M.kept = {}                     -- [path] = true: the settings changed here, that a user may want to keep
local led_pins = {}             -- the LEDs' pins as the settings file has them
local wifi_file, board, monitor -- read once
local power_low, power_at = false, 0
local net_info = ffi.new("md_net_status")
local one_network = ffi.new("md_wifi_network")
local words = ffi.new("uint32_t[36]")

local function read_board()
  words[0] = 0
  return native.md_firmware_get(0x00010002, words, 0, 1) ~= 0 and pi.board(tonumber(words[0])) or nil
end

-- The monitor's EDID: by the display's number on a Pi with two sockets
local function read_monitor()
  local m = { asked = true }
  words[0] = 0
  if native.md_firmware_get(0x00040013, words, 0, 1) ~= 0 then
    m.displays = words[0]
    words[0] = 0
    if m.displays > 0 and native.md_firmware_get(0x00040016, words, 1, 1) ~= 0 then
      m.socket = words[0] == 7 and 1 or words[0] == 2 and 0 or nil
    end
  end
  local blocks = {}
  for block = 0, 1 do
    words[0], words[1] = 0, block
    if native.md_firmware_get(0x00030023, words, 2, 35) ~= 0 and words[2] == 0 then
      blocks[#blocks + 1] = ffi.string(words + 3, 128)
    else
      words[0] = block
      if native.md_firmware_get(0x00030020, words, 1, 34) ~= 0 then
        if words[1] == 0 then blocks[#blocks + 1] = ffi.string(words + 2, 128) end
      elseif block == 0 then
        m.asked = false
      end
    end
  end
  m.edid = pi.edid(table.concat(blocks))
  return m
end

local function network_facts()
  local started, _, up, address = net.status()
  local facts = { cfg = config.current, file = wifi_file, board = board, up = up, address = address, name = net.name(),
                  seconds = net.started_at and (sched.now() - net.started_at) / 1e6 or 0 }
  if net.failed then facts.started = false end
  if started and native.md_net_info(net_info) ~= 0 then
    facts.info = { wifi = net_info.wifi, networks = net_info.networks, refused = net_info.refused, link = net_info.link,
                   dhcp = net_info.dhcp, asked = net_info.asked, offers = net_info.offers, refusals = net_info.refusals }
    if not up then
      facts.heard = {}
      for i = 0, 63 do
        if native.md_net_heard(i, one_network) == 0 then break end
        facts.heard[i + 1] = { ssid = ffi.string(one_network.ssid), wanted = one_network.wanted ~= 0,
                               security = one_network.security, level = one_network.level, freq = one_network.freq }
      end
    end
  end
  return facts
end

local function wiring_facts()
  local turned, pressed = {}, {}
  for slot in ipairs(config.current.controls.encoders or {}) do
    if ui.encoder_turns(slot) > 0 then turned[slot] = true end
  end
  for pin in pairs(watching.pressed) do pressed[pin] = true end
  local knob
  for _, k in ipairs(watching.knobs) do if not k.slot then knob = knob or k end end
  local serial
  if native.md_serial_received(words, words + 1) ~= 0 then serial = { bytes = words[0], errors = words[1] } end
  -- (as the settings file has it: what is used in its place until the next start
  -- is still to be put right)
  return { cfg = config.loaded, used = config.pins_used, bad = config.pins_bad, survey = result, moved = watching.moved,
           turned = turned, pressed = pressed, knob = knob, taken = taken, serial = serial, dac = hardware.dac() == true, led_pins = led_pins }
end

local function add_all(list, more)
  for _, f in ipairs(more) do list[#list + 1] = f end
end

local started_at = 0
function M.findings()
  local list, cfg = {}, config.current
  local now = sched.now()
  if now - power_at >= M.SlowMs * 1000 or power_at == 0 then
    power_low, power_at = pinguard.on() and native.md_power_low() ~= 0, now
  end
  if pinguard.on() then list[#list + 1] = pi.power(power_low) end
  if result then
    add_all(list, advice.wiring(wiring_facts()))
  else
    list[#list + 1] = { id = "pins", level = "info", area = "Wiring", text = pinguard.on()
      and "looked at only as the Pi starts: restart it" or "not looked at (controls.guard is off, or this is no Pi)" }
  end
  list[#list + 1] = pi.sound(cfg, board, native.md_audio_failed() ~= 0)
  add_all(list, pi.display { cfg = cfg, screen = screen.size() > 0, monitor = monitor.edid, asked = monitor.asked,
                             socket = monitor.socket, two = board and (board.name == "Pi 4B" or board.name == "Pi 5"
                               or board.name == "Pi 400") })
  add_all(list, wifi.network(network_facts()))
  local there, n = hardware.usb("midi")
  if there then
    list[#list + 1] = { id = "usb", level = "ok", area = "USB", text = n == 1 and "a MIDI device is there"
      or n .. " MIDI devices are there" }
  elseif now - started_at >= M.UsbSeconds * 1e6 then
    list[#list + 1] = { id = "usb", level = "info", area = "USB", text = "no USB MIDI keyboard is plugged in",
      fix = { "There is one? Try another lead (some only charge) and another socket, and see that it is on." } }
  end
  for i, w in ipairs(config.warnings or {}) do
    if i > 8 then break end
    list[#list + 1] = { id = "setting " .. w, level = "bad", area = "Settings", text = w, short = "see the report",
                          told = true }
  end
  if card.locked() then
    list[#list + 1] = { id = "card", level = "info", area = "SD card", text = "read-only (boot.mode): no report is written on it" }
  end
  return list
end

-- The header's picture: whose each pin is, and what was found there
local StateWords = { high = "held high", low = "held low", busy = "a signal", open = "", skipped = "" }
local function picture()
  if not result then return nil end
  return header.picture(function(gpio)
    local whose = config.pins_used[gpio] or ""
    whose = whose:gsub("^controls%.", ""):gsub("encoders%[", "knob ["):gsub("buttons%[", "button [")
    local p = result.pins[gpio]
    local state = p and StateWords[p.state] or ""
    if config.pin_off(gpio) then state = config.pin_off(gpio)
    elseif p and (p.state == "high" or p.state == "low") and p.hard then
      state = p.state == "low" and "to ground" or "to supply"
    end
    if (watching.moved[gpio] or 0) > 0 and (whose ~= "" or watching.spare[gpio]) then state = "moved" end
    return whose .. (whose ~= "" and state ~= "" and ", " or "") .. state
  end)
end

local function about()
  local ok, b = pcall(require, "buildinfo")
  local title = "MiniDexed: the wiring of this Pi, and the rest that a new one needs"
  local summary = report.summary(M.findings())
  return { title, ("="):rep(#title), "",
    ("%s, MiniDexed %s."):format(board and board.name or "A Pi", ok and b.describe or "?"),
    summary .. ".",
    "Start at the top. Switch the Pi off before you touch a wire, then start it again: this is written anew.",
    header = picture(), tried = guide and guide.report(),
    foot = { "", "It is written while the demo is on (debug.demo in minidexed.lua), or debug.pinsafe = true. When all is well,",
      "take that out: the start is a little quicker. This file can be deleted at any time. How to wire what:",
      "docs/wiring.md in the release." } }
end

function M.report() return report.text(M.findings(), about()) end

---------------------------------------------------------------------------
-- Shown

local task, sign_task
local shown_as = {}             -- [id] = level .. text: what was said of each
local last_change = 0
local written_at, unwritten, writing = -math.huge, false, false
local pages, page_at, page_next, rounds = {}, 0, 0, 0
local page_wanted = false

local function write_report(now)
  if not unwritten or writing or card.locked() or now - written_at < M.WriteMs * 1000 or performance.busy() then return end
  unwritten, writing, written_at = false, true, now
  performance.write_file(M.File, M.report(), function(ok)
    writing = false
    if ok then log("the report is in %s", M.File) end
  end)
end

-- What is new or other than before: logged; what is wrong is a problem. True if any
local function tell(findings)
  local new, seen = false, {}
  for _, f in ipairs(findings) do
    seen[f.id] = true
    local as = f.level .. (f.shown or f.text)
    if shown_as[f.id] ~= as then
      local was = shown_as[f.id]
      shown_as[f.id], new = as, true
      local line = report.lines({ f })[1][2]
      if f.level == "bad" and not f.told then
        fault.warn("wiring", line)
      elseif f.level ~= "info" or not was then
        log("%s%s", f.level == "check" and "to try: " or f.level == "ok" and "works: " or "", line)
      end
      if was and f.level == "ok" and not (guide and guide.running()) then
        local text = f.short or f.text
        menu.message(f.area, "", #text < display.columns() and text or "it works", M.PageMs, true)      -- (never half a sentence)
      end
    end
  end
  for id in pairs(shown_as) do
    if not seen[id] then shown_as[id], new = nil, true end
  end
  return new
end

-- The small display: a page at a time, not while someone is at the controls
local function next_page(now)
  if #pages == 0 or now < page_next or rounds >= M.Rounds or not require("main").settled then return end
  page_at = page_at + 1
  if page_at > #pages then page_at, rounds = 1, rounds + 1 end
  local p = pages[page_at]
  if display.welcome_lines() then menu.welcome(nil) end         -- (it would lie over them)
  menu.message(p[1], p[2], p[3], M.PageMs + 200, true)
  page_next = now + M.PageMs * 1000
end

local function spares()
  local spare, used = {}, {}
  for g = 4, 27 do
    local whose, p = config.pins_used[g], result.pins[g]
    if p.state ~= "skipped" and p.state ~= "busy" then
      if not whose then spare[g] = true elseif whose:find("^controls") then used[g] = true end
    end
  end
  return spare, used
end

-- A knob on pins nothing uses, and one in the settings that nothing came from: that
-- one is there, until the next start. (By encoder_seen, not its count: the walkthrough may have
-- given a slot other pins, and what came from the ones before says nothing of these)
local function take_knob()
  local k
  for _, one in ipairs(watching.knobs) do
    if not one.slot or (one[3] and not one.given) then k = k or one end
  end
  if not k then return end
  local list = config.asked("controls.encoders")
  -- (on a slot's own pins, by the settings file: this is that one, and the knob that was
  -- found first, and taken for it, is another)
  for own, e in ipairs(config.given("controls.encoders") or {}) do
    local first = taken[own]
    if first and first ~= k and not (guide and guide.tried(own)) and (e.clock == k[1] and e.data == k[2] or e.clock == k[2] and e.data == k[1]) then
      for i, x in ipairs(list) do
        if i ~= own and not taken[i] and not ui.encoder_seen(i) then
          list[i] = watch.rewired(x, { clock = list[own].clock, data = list[own].data, switch = first[3] })
          list[own] = watch.rewired(list[own], { clock = e.clock, data = e.data, switch = e.switch })
          if config.set_for_now("controls.encoders", list) then
            first.slot, taken[i], taken[own], k.slot = i, first, nil, own
            watching:use(spares())
          end
          return
        end
      end
    end
  end
  local slot, asked = k.slot, guide and guide.slot()
  if not slot and asked and not taken[asked] and not ui.encoder_seen(asked) then slot = asked end
  for i, e in ipairs(list) do
    if not slot and not taken[i] and not ui.encoder_seen(i) and watching.moved[e.clock] < 2 and watching.moved[e.data] < 2 then slot = i end
  end
  if not slot then return end
  -- (its two once: the walkthrough may have changed them round since)
  list[slot] = watch.rewired(list[slot], { clock = not k.slot and k[1] or nil, data = not k.slot and k[2] or nil, switch = k[3] })
  k.given = k[3] ~= nil
  local ok, why = config.set_for_now("controls.encoders", list)
  if not ok then log.warn("%s", tostring(why)) return end
  k.slot, taken[slot], M.kept["controls.encoders"] = slot, k, true
  watching:use(spares())
end

-- What the walkthrough works with here
local Shared = {
  kept = M.kept,
  result = function() return result end,
  watching = function() return watching end,
  findings = function() return M.findings() end,
  picture = function() return picture() end,
  report_lines = function(changes) return report.settings(changes) end,
  serial_console = function() return serial_console or native.md_serial_received(words, words + 1) == 0 end,
  serial_errors = function()
    return native.md_serial_received(words, words + 1) ~= 0 and tonumber(words[1]) or nil
  end,
  changed = function() unwritten = true end,
  rewired = function() watching:use(spares()) end,
  opening = function() if page then page.close() end end,
  ended = function()
    unwritten, last_change, page_wanted = true, sched.now(), false
    page_next = last_change + M.EndMs * 1000
  end,
}

-- The walkthrough, once the start-up is over and USB is up (and, with nothing but the
-- network to read it on, once someone is there)
local function begin_walk(now)
  if now - started_at < M.WalkSeconds * 1e6 or not require("main").settled then return end
  if native.md_usb_started() == 0 or performance.busy() then return end
  guide = guide or require "pinsafe.guide"
  local ok, why = guide.start(Shared)
  if ok == nil then return end          -- (not yet)
  walk_wanted = false
  if not ok then log.warn("no walkthrough: %s", why) end
end

function M.walk()
  if not result then
    return nil, "the wiring was not looked at as the Pi started: put debug.walkthrough = true in minidexed.lua, and restart it"
  end
  if not task then M.start(config.current) end
  if not (guide and guide.running()) then walk_wanted = true end
  return true
end

-- The green LED: what goes on, for someone who sees nothing else
local lit
local function sign()
  local now = sched.now() / 1000
  local s = guide and guide.sign()
  local n = 0
  if not s then
    for _, as in pairs(shown_as) do if as:find("^bad") then n = n + 1 end end
    s = n > 0 and "wrong" or "well"
  end
  local on = blink.lit(s, now, n)
  if on or on ~= lit then               -- (the SD card's driver puts it out)
    lit = on
    native.md_act_led(on and 1 or 0)
  end
end

-- One wire of a knob in another hole: used there as well (while the walkthrough runs, it
-- does so itself, and says so as it goes)
local wire_base = {}            -- [slot] = the pins' changes as its wires were last taken
local function take_wire()
  if guide and guide.running() then wire_base = {} return end
  local list = config.asked("controls.encoders") or {}
  for slot, e in ipairs(list) do
    local base = wire_base[slot]
    if not base then
      base = {}
      for g = 0, 27 do base[g] = watching.moved[g] end
      wire_base[slot] = base
    end
    if ui.encoder_turns(slot) == 0 then
      local spare = {}
      for g in pairs(watching.spare) do spare[#spare + 1] = g end
      for o, x in ipairs(list) do
        if o ~= slot and ui.encoder_turns(o) == 0 then
          for _, g in ipairs { x.clock, x.data, x.switch } do spare[#spare + 1] = g end
        end
      end
      local fields = watch.misfit(e, function(g) return watching.moved[g] - base[g] end, spare)
      if fields then
        local new = watch.take(list, slot, fields)
        if config.set_for_now("controls.encoders", new) then
          M.kept["controls.encoders"] = true
          for o, x in ipairs(new) do
            if x.clock ~= list[o].clock or x.data ~= list[o].data or x.switch ~= list[o].switch then
              taken[o] = { x.clock, x.data, x.switch }
            end
          end
          watching:use(spares())
        end
        wire_base = {}
        return
      end
    end
  end
end

local function look()
  local now = sched.now()
  if result then take_knob() take_wire() end
  local findings = M.findings()
  if tell(findings) then
    last_change, unwritten = now, true
    pages, rounds = report.pages(findings, display.columns() - 1), 0      -- (the line begins with a space)
    if page_at > #pages then page_at = 0 end
    if page_wanted and not (guide and guide.running()) then
      local ok, why = page.show(findings, (report.summary(findings)), picture())
      if not ok then page_wanted = false log("the HDMI page: %s", tostring(why)) end
    end
  end
  write_report(now)
  if walk_wanted then begin_walk(now) end
  local walking = guide and guide.running()
  if not walking then next_page(now) end
  if page_wanted and not walking then
    local by = report.sorted(findings)
    if not page.shown() then page_wanted = false        -- (closed at the keyboard)
    elseif now - last_change >= (#by.bad + #by.check > 0 and M.ScreenMs or M.WellMs) * 1000 then
      page_wanted = false
      page.close()
    end
  end
  if walking then last_change = now end
  if now - last_change >= M.WatchMs * 1000 and not walk_wanted and not unwritten and not writing then
    log("nothing has changed for a while: no longer watched")
    M.stop()
  end
end

local function watch_pins()
  local found = #watching.knobs
  watching:step(pinguard.io.levels(), sched.now())
  if #watching.knobs > found then take_knob() end       -- (at once: its next clicks count)
end

local function used_control() page_next = sched.now() + M.PauseMs * 1000 end

function M.running() return task ~= nil end

function M.show()
  if not page then return false, "no HDMI screen" end
  if page.shown() then page_wanted = false page.close() return true end
  local findings = M.findings()
  local ok, why = page.show(findings, (report.summary(findings)), picture())
  if not ok then return false, why end
  page_wanted, last_change = true, sched.now()
  return true
end

function M.stop()
  if not task then return end
  if guide and guide.running() then guide.stop("ended") end
  walk_wanted = false
  task:cancel()
  sign_task:cancel()
  task, sign_task = nil, nil
  native.md_act_led(0)
  hooks.off("tick", "pinsafe", false)
  hooks.off("ui.input", "pinsafe", false)
  if page_wanted then page_wanted = false page.close() end
  if result then
    for g in pairs((spares())) do
      -- (as the Pi has them at power on: those up to 8 pulled up, the rest down)
      if not config.pins_used[g] then pinguard.io.pull(g, g <= 8 and 1 or -1) end
    end
  end
end

function M.start(cfg)
  -- (not after a reset: the devices have their pins, and it was all said)
  if (MINIDEXED_START or 1) > 1 or task then return end
  report, wifi, pi = require "pinsafe.report", require "pinsafe.wifi", require "pinsafe.pi"
  watch, net, ui, menu = require "pinsafe.watch", require "net", require "ui", require "menu"
  sched, hooks, fault, hardware = require "sched", require "hooks", require "fault", require "hardware"
  screen, card, performance, display = require "screen", require "card", require "performance", require "display"
  log = require("util").logger("wiring")
  board, monitor = read_board(), read_monitor()
  if cfg.network.enabled and cfg.network.type == "wlan" then
    local f = io.open(net.WPAConfig, "rb")
    local text = f and f:read("*a")
    if f then f:close() end
    wifi_file = wifi.check_file(text)
  end
  for _, led in ipairs { "midi_led", "fault_led" } do
    local pin = config.given(led .. ".pin")
    if pin then led_pins[pin] = led .. ".pin" end
  end
  started_at = sched.now()
  last_change = started_at

  if result then
    watching = watch.new({}, {}, pinguard.io.levels())
    watching:use(spares())
    for g in pairs(watching.spare) do pinguard.io.pull(g, 1) end        -- (so that a knob or a button there is seen)
    hooks.on("tick", watch_pins, { name = "pinsafe", owner = false })
  else
    watching = { moved = {}, pressed = {}, spare = {}, knobs = {} }
  end
  hooks.on("ui.input", used_control, { name = "pinsafe", owner = false, order = -1500 })
  if screen.size() > 0 then
    page = require "pinsafe.page"
    page_wanted = true
    require("actions").register("wiring", M.show, false)
  end

  -- a display that is not as the settings say: used as it is, until the next start
  for _, f in ipairs(result and advice.wiring(wiring_facts()) or {}) do
    if f.id == "display" and f.use then
      for _, path in ipairs { "display.type", "hd44780.i2c_address", "ssd1306.i2c_address" } do
        if f.use[path] then config.set_for_now(path, f.use[path]) M.kept[path] = true end
      end
      log("%s: used so until the next start", f.text)
    end
  end

  require("console").add("pinsafe", function(args)
    local what = args[1]
    if what == "off" then M.stop() log("off") return end
    if what == "walk" then
      local ok, why = M.walk()
      return ok or nil, why
    end
    if what == "page" then
      local ok, why = M.show()
      return ok or nil, why
    end
    if what then return nil, "usage: pinsafe [walk|page|off]" end
    if guide and guide.running() then guide.say_again() end
    for _, l in ipairs(report.lines(M.findings())) do log("%s%s", l[1] == "info" and "" or l[1]:upper() .. " ", l[2]) end
  end, "[walk|page|off]", "the wiring's faults and what to do; walk: each part tried with you; page: on the HDMI screen; "
     .. "off: no more watched")

  walk_wanted = cfg.debug.walkthrough and result ~= nil
  task = sched.every(M.LookMs, look)
  task.keep = true
  sign_task = sched.every(M.BlinkMs, sign)
  sign_task.keep = true
end

return M
