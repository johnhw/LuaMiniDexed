-- pinsafe.lua: help with a new Pi: what is wired wrongly, or not at all, found and
-- said in words, with what to do about it; and why the network, the HDMI screen
-- or the sound does not come up. It runs with the demo (the settings debug.demo
-- and debug.pinsafe). What protects the Pi, always, is pinguard.lua.
--
-- The header was looked at as the Pi was powered on (pinsafe/early.lua).
--
--   pinsafe.start(cfg)      main.lua's boot step: the findings shown, and kept up
--                           to date for pinsafe.WatchMs after the last change, as
--                           the knobs are tried and the network comes up
--   pinsafe.stop()          no more of that; the pins nothing uses as at power on
--   pinsafe.running()
--   pinsafe.findings()      the findings now (pinsafe/advice.lua says what one is)
--   pinsafe.Checks          what makes them: a list of fn(add, cfg), each of which calls
--                           add(finding) for what it finds. A script may add one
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
-- finding's use). A knob on other pins, or with a wire in another hole, is only said, with
-- what to do: the walkthrough uses it there, as it asks first.
--
-- The parts, most of them data in and out, tested on the host with made-up
-- circuits (tests/host/pinsafe): pinsafe/header.lua (the header's pins),
-- survey.lua, watch.lua (what moves), advice.lua (the wiring), wifi.lua (the
-- network), pi.lua (the board, the power, the monitor), report.lua (the text).

local ffi = require "ffi"
local native = require "native"
local actions = require "actions"
local advice = require "pinsafe.advice"
local blink = require "pinsafe.blink"
local card = require "card"
local config = require "config"
local console = require "console"
local display = require "display"
local early = require "pinsafe.early"
local fault = require "fault"
local gpio = require "gpio"
local hardware = require "hardware"
local header = require "pinsafe.header"
local hooks = require "hooks"
local menu = require "menu"
local net = require "net"
local performance = require "performance"
local pi = require "pinsafe.pi"
local pinguard = require "pinguard"
local report = require "pinsafe.report"
local sched = require "sched"
local screen = require "screen"
local ui = require "ui"
local watch = require "pinsafe.watch"
local wifi = require "pinsafe.wifi"
local log = require("util").logger("wiring")
-- The walkthrough (pinsafe/guide.lua) and the page on the screen are required where used, if
-- they are wanted; and main, which requires this module.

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

---------------------------------------------------------------------------
-- What is known now

local result = early.result     -- the header as it was found; nil: not looked at
local page                      -- pinsafe/page.lua, if there is a screen
local watching                  -- watch.new's
local taken = {}                -- [slot] = the knob found elsewhere that it was given
local guide                     -- pinsafe/guide.lua, once the walkthrough is wanted
local walk_wanted = false       -- it is to begin
M.kept = {}                     -- [path] = true: the settings changed here, that a user may want to keep
local led_pins = {}             -- the LEDs' pins as the settings file has them
local wifi_file, board, monitor -- read once
local power_low, power_at = false, 0
local words = ffi.new("uint32_t[2]")

local function network_facts()
  local facts = net.state()
  facts.cfg, facts.file, facts.board = config.current, wifi_file, board
  return facts
end

local function wiring_facts()
  local turned, pressed, left_out = {}, {}, {}
  local encoders = config.given("controls.encoders") or {}
  for i in ipairs(encoders) do
    local slot = config.place("controls.encoders", i)
    if not slot then left_out[i] = true elseif ui.encoder_turns(slot) > 0 then turned[i] = true end
  end
  for pin in pairs(watching.pressed) do pressed[pin] = true end
  local knob
  for _, k in ipairs(watching.knobs) do if not k.slot then knob = knob or k end end
  local serial
  if native.md_serial_received(words, words + 1) ~= 0 then serial = { bytes = words[0], errors = words[1] } end
  -- (as the settings file has it: what is used in its place until the next start
  -- is still to be put right)
  return { cfg = config.loaded, encoders = encoders, left_out = left_out, followed = watching.followed, used = config.pins_used, bad = config.pins_bad, survey = result, moved = watching.moved,
           turned = turned, pressed = pressed, knob = knob, taken = taken, serial = serial, dac = hardware.dac() == true, led_pins = led_pins }
end

local started_at = 0

local function each(findings, add) for _, f in ipairs(findings) do add(f) end end
M.Checks = {
  function(add)                         -- the power
    if not pinguard.on() then return end
    local now = sched.now()
    if now - power_at >= M.SlowMs * 1000 or power_at == 0 then
      power_low, power_at = native.md_power_low() ~= 0, now
    end
    add(pi.power(power_low))
  end,
  function(add)                         -- the wiring
    if result then return each(advice.wiring(wiring_facts()), add) end
    add { id = "pins", level = "info", area = "Wiring", text = pinguard.on()
      and "looked at only as the Pi starts: restart it" or "not looked at (controls.guard is off, or this is no Pi)" }
  end,
  function(add, cfg)                    -- the sound
    local f = pi.sound(cfg, board, native.md_audio_failed() ~= 0)
    if f then add(f) end
  end,
  function(add, cfg)                    -- the HDMI screen
    each(pi.display { cfg = cfg, screen = screen.size() > 0, monitor = monitor.edid, asked = monitor.asked, socket = monitor.socket,
                      two = board and (board.name == "Pi 4B" or board.name == "Pi 5" or board.name == "Pi 400") }, add)
  end,
  function(add) each(wifi.network(network_facts()), add) end,
  function(add)                         -- USB MIDI
    local there, n = hardware.usb("midi")
    if there then
      add { id = "usb", level = "ok", area = "USB", text = n == 1 and "a MIDI device is there" or n .. " MIDI devices are there" }
    elseif sched.now() - started_at >= M.UsbSeconds * 1e6 then
      add { id = "usb", level = "info", area = "USB", text = "no USB MIDI keyboard is plugged in",
        fix = { "There is one? Try another lead (some only charge) and another socket, and see that it is on." } }
    end
  end,
  function(add)                         -- the settings file
    for i, w in ipairs(config.warnings or {}) do
      if i > 8 then break end
      add { id = "setting " .. w, level = "bad", area = "Settings", text = w, short = "see the report", told = true }
    end
  end,
  function(add)                         -- the SD card
    if card.locked() then
      add { id = "card", level = "info", area = "SD card", text = "read-only (boot.mode): no report is written on it" }
    end
  end,
}

function M.findings()
  local list = {}
  local function add(f) list[#list + 1] = f end
  for _, check in ipairs { unpack(M.Checks) } do
    if not fault.call("pinsafe", check, add, config.current) then     -- (it fails: no more of it)
      for i, c in ipairs(M.Checks) do if c == check then table.remove(M.Checks, i) break end end
    end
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
local latest                    -- the findings, as look last made them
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

-- The pins that nothing uses, and the controls'
local function spares()
  local spare, used, scripts = {}, {}, gpio.taken
  local miso = config.HardwarePins.spi_miso[config.current.spi.bus or -1]        -- (a script may read by it)
  for g = 4, 27 do
    local whose, p = config.pins_used[g], result.pins[g]
    if p.state ~= "skipped" and p.state ~= "busy" then
      if not whose then spare[g] = not scripts[g] and g ~= miso or nil elseif whose:find("^controls") then used[g] = true end
    end
  end
  return spare, used
end

-- Whether encoder i, as asked for, is in use and nothing has come from it. (By encoder_seen, not
-- its count: the walkthrough may have given it other pins, and what came from the ones before
-- says nothing of these)
local function unseen(i)
  local slot = config.place("controls.encoders", i)
  return slot ~= nil and not ui.encoder_seen(slot)
end

-- A knob on pins nothing uses, and one in the settings that nothing came from: that one it is.
-- The report says so; the walkthrough, which asks before it believes, uses it there
-- until the next start
local function take_knob()
  local walking = guide and guide.running()
  local k
  for _, one in ipairs(watching.knobs) do
    if (watching.spare[one[1]] or one.used) and (not one.slot or walking and one[3] and not one.given) then k = k or one end
  end
  if not k then return end
  local list = config.asked("controls.encoders") or {}
  -- (on a slot's own pins, by the settings file: this is that one, and the knob that was
  -- found first, and taken for it, is another)
  for own, e in ipairs(config.given("controls.encoders") or {}) do
    local first = taken[own]
    if first and first ~= k and walking and not guide.tried(own) and (e.clock == k[1] and e.data == k[2] or e.clock == k[2] and e.data == k[1]) then
      for i, x in ipairs(list) do
        if i ~= own and not taken[i] and unseen(i) then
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
  if not slot and asked and not taken[asked] and unseen(asked) then slot = asked end
  for i, e in ipairs(list) do
    if not slot and not taken[i] and unseen(i) and watching.moved[e.clock] < 2 and watching.moved[e.data] < 2 then slot = i end
  end
  if not slot then return end
  if not walking then
    k.slot, taken[slot] = slot, k
    return
  end
  -- (its two once: the walkthrough may have changed them round since)
  list[slot] = watch.rewired(list[slot], { clock = not k.slot and k[1] or nil, data = not k.slot and k[2] or nil, switch = k[3] })
  k.given = k[3] ~= nil
  local ok, why = config.set_for_now("controls.encoders", list)
  if not ok then log.warn("%s", tostring(why)) return end
  k.slot, k.used, taken[slot], M.kept["controls.encoders"] = slot, true, k, true
  watching:use(spares())
end

-- What the walkthrough works with here
local Shared = {
  kept = M.kept,
  result = function() return result end,
  watching = function() return watching end,
  findings = function() return latest or M.findings() end,
  picture = function() return picture() end,
  report_lines = function(changes) return report.settings(changes) end,
  serial_console = function() return early.serial_console or native.md_serial_received(words, words + 1) == 0 end,
  serial_errors = function()
    return native.md_serial_received(words, words + 1) ~= 0 and tonumber(words[1]) or nil
  end,
  changed = function() unwritten = true end,
  rewired = function() watching:use(spares()) end,
  opening = function()
    if page then page.close() end
    for slot, k in pairs(taken) do      -- (those only said: the walkthrough finds out)
      if not k.used then taken[slot], k.slot = nil, nil end
    end
  end,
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
  if on ~= lit then
    lit = on
    native.md_act_led(on and 1 or 0)
  end
end

local function look()
  local now = sched.now()
  if result then
    watching:use(spares())      -- (a script may have begun to use one)
    take_knob()
  end
  local findings = M.findings()
  latest = findings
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
  task, sign_task, lit = nil, nil, nil
  native.md_act_led(-1)         -- (MIDI's again)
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
  board, monitor = hardware.board(), hardware.monitor()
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
    watching = { moved = {}, followed = {}, pressed = {}, spare = {}, knobs = {} }
  end
  hooks.on("ui.input", used_control, { name = "pinsafe", owner = false, order = -1500 })
  if screen.size() > 0 then
    page = require "pinsafe.page"
    page_wanted = true
    actions.register("wiring", M.show, false)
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

  console.add("pinsafe", function(args)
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
