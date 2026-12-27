-- guide.lua: the walkthrough (the setting debug.walkthrough): after pinsafe's look at the
-- wiring, everything a new Pi has is tried with its owner, a step at a time, on
-- whatever they can read: the HDMI screen, the small display, the serial console, telnet.
-- This runs it: it hands the knobs, keys, notes and words to walk.lua and answers.lua,
-- shows what they say, and does what steps.lua asks for.
--
--   guide.start(pinsafe)     begins: true, or false and why not (nothing to read it on).
--                            pinsafe: what it works with there (pinsafe.lua's Shared)
--   guide.running()
--   guide.slot()             which encoder is asked of now (its place in controls.encoders as
--                            asked for, as every slot here), or nil: one found
--                            on other pins meanwhile is that one
--   guide.tried(slot)        true: that encoder has been seen to work
--   guide.say_again()        what is asked now is logged again
--   guide.stop(why)          ends it: what was switched off is off from here on
--   guide.report()           lines for the report: how each step went, and what to copy
--   guide.sign()             for the green LED: "ask", "works", or nil
--
-- While it runs, the knobs and buttons work it, not the menus; notes sound as always. Esc, or the
-- console's "pinsafe off", ends it.

local config = require "config"
local card = require "card"
local fault = require "fault"
local hardware = require "hardware"
local hooks = require "hooks"
local keycodes = require "keycodes"
local log = require("util").logger("walkthrough")
local menu = require "menu"
local midi = require "midi"
local native = require "native"
local net = require "net"
local pckeyboard = require "pckeyboard"
local pinguard = require "pinguard"
local sched = require "sched"
local screen = require "screen"
local ui = require "ui"
local util = require "util"
local display = require "display"
local answers = require "pinsafe.answers"
local small = require "pinsafe.small"
local steps = require "pinsafe.steps"
local walk = require "pinsafe.walk"
-- Console, demo and pinsafe.page are required where used.

local M = {}

M.TickMs = 20
M.EndMs = 8000                  -- how it ended, on the small display
M.ChoiceMs = 6000               -- the choice is shown there so long after the knob moved it
M.TelnetSeconds = 90            -- with nothing but the network to read it on: waited for
M.RebootMs = 4000

local w, a, shared              -- the walk, the answers, pinsafe's part
local task
local counts, blocked           -- MIDI messages by kind; those ignored
local later, reboot, restart    -- done as it ends; a kept setting needs a restart ("now": it comes); once more
local knob_slot, knob_net       -- the proven knob, and where it was
local switch_pin
local told, view_text           -- the step and text last logged and shown
local frame_at, frame_till = 0, 0       -- the small display's frame (small.frames), and until when
local below = {}                -- its rows 3 on
local choice_till = 0
local ending                    -- two lines for it: how the last question ended
local report_lines = {}
local began                     -- ms: when it was asked to begin
local works_till = 0
local screen_told               -- why the page could not be shown, logged once
local how_told
local listeners = 0             -- on telnet
local undo = {}                 -- what the last walkthrough switched off, on again
local tried = {}                -- [encoder slot] = true

local function now_ms() return sched.now() / 1000 end

function M.running() return w ~= nil end
function M.report() return w and M.course() or report_lines end
function M.tried(slot) return w ~= nil and tried[slot] == true end
function M.slot()
  local step = w and not w.note and w:step()
  return step and step.slot or nil
end

function M.sign()
  if not w then return nil end
  return now_ms() < works_till and "works" or "ask"
end

---------------------------------------------------------------------------
-- What the steps reach the Pi through (steps.lua says what each does)

local env = {}

local function kind_of(device) return device:find("^umidi") and "usb" or device == "ttyS1" and "serial" or nil end

env.get = config.asked
function env.set(path, value)
  shared.kept[path] = true
  local was = config.asked(path)
  local how, why = config.set_for_now(path, value)
  -- (a list that lost one, as two of its pins were the same: rather as it was)
  if type(value) == "table" and #value > #(config.asked(path) or {}) then
    log.warn("%s: not taken: left as it was", path)
    config.set_for_now(path, was)
  end
  if not how then log.warn("%s", tostring(why)) end
  if how == "reboot" and path == "sound.device" then reboot = true end
  if path:find("^controls") then shared.rewired() end
  return how, why
end
function env.set_for_now(path, value)
  local section = path:match("^[^.]+%.")
  for kept in pairs(shared.kept) do
    if kept:find(section, 1, true) == 1 then shared.kept[kept] = nil end
  end
  local was = config.asked(path)
  later[#later + 1] = { function() config.set_for_now(path, value) end, function() config.set_for_now(path, was) end }
end
function env.leave_out(pins)
  later[#later + 1] = { function() config.leave_out(pins, "switched off in the walkthrough") end,
                        function() config.leave_out(pins, nil) end }
end
function env.leave_switch(slot)
  local was
  later[#later + 1] = { function()
    was = config.asked("controls.encoders")
    local list = config.asked("controls.encoders")
    local e = list[slot]
    if not e then return end
    list[slot] = { clock = e.clock, data = e.data, turn = e.turn, resolution = e.resolution }
    config.set_for_now("controls.encoders", list)
  end, function() if was then config.set_for_now("controls.encoders", was) end end }
end
function env.state(pin)
  local p = shared.result() and shared.result().pins[pin]
  return p and p.state
end
function env.spare()
  local out = {}
  -- (whatever was found there: a knob may rest with its contact closed)
  for g in pairs(shared.watching().spare) do out[#out + 1] = g end
  return out
end
function env.net(slot)
  local place = config.place("controls.encoders", slot)
  return place and ui.encoder_net(place) or 0
end
function env.in_use(setting, i) return config.place(setting, i) ~= nil end
function env.moved(pin) return shared.watching().moved[pin] or 0 end
function env.followed(pin) return shared.watching().followed[pin] or 0 end
function env.level(pin) return math.floor(pinguard.io.levels() / 2 ^ pin) % 2 end
function env.midi(kind) return counts[kind] end
function env.usb_midi() return select(2, hardware.usb("midi")) or 0 end
env.errors = function() return shared.serial_errors() end
function env.block(kind)
  for device in pairs(midi.counts.device) do            -- (what it holds: its note offs come no more)
    if kind_of(device) == kind then native.md_midi_release(device) end
  end
  blocked[kind] = true
end
function env.pin(setting) return config.current[setting].pin end
function env.led(setting, high)
  local pin = env.pin(setting)
  if pin then native.md_gpio_write(pin, high and 1 or 0) end
end
function env.led_back(setting)
  local led = config.current[setting]
  if not led.pin then return end
  if setting == "midi_led" then native.md_midi_led(led.pin, led.flash, led.active_low and 1 or 0)
  else native.md_gpio_write(led.pin, led.active_low and 1 or 0) end
end
function env.play(on)
  local demo = require "demo"
  if on then demo.start() else demo.stop() end
end
function env.advice(id)
  for _, f in ipairs(shared.findings()) do
    if f.id == id and f.level ~= "ok" then return { f.shown or f.text, unpack(f.fix or {}) } end
  end
  return {}
end
function env.brief(id)
  for _, f in ipairs(shared.findings()) do
    if f.id == id and (f.level == "bad" or f.level == "check") and not f.ask then return f.short or f.text end
  end
end
function env.unused_dac()
  for _, f in ipairs(shared.findings()) do
    if f.id == "dac" and f.use and f.use["sound.device"] then return true end
  end
  return false
end
function env.proven(kind, name, x)
  if kind == "knob" then tried[x] = true end
  if kind == "knob" and not a.knob then
    a.knob, knob_slot, knob_net = name, x, env.net(x)
  elseif kind == "switch" then
    if a.knob ~= name and not a.knob_switch then        -- (rather one that can be pressed)
      a.knob, knob_slot, knob_net = name, M.slot(), env.net(M.slot())
    end
    if a.knob == name then a.knob_switch, switch_pin = true, x end
  elseif kind == "button" and not a.knob then
    a.button, switch_pin = name, x
  elseif kind == "midi" then
    a.midi = true
  end
end
function env.changes()
  local out = {}
  for path in pairs(shared.kept) do
    local v = config.asked(path)
    if not util.same(v, config.given(path)) then out[path] = v end
  end
  return out
end
function env.lines() return shared.report_lines(env.changes()) end
function env.locked() return card.locked() end
function env.again() restart = true end
function env.unsolved()
  local out = {}
  for _, r in ipairs(w.results) do
    if r.state == "off" or r.state == "unsure" then out[#out + 1] = r.title end
  end
  return out
end
function env.keep(again)
  local changes = env.changes()
  if not again then changes["debug.walkthrough"] = false
  elseif next(changes) == nil then return true end
  local ok, why = config.append(changes, "Found by the walkthrough (docs/wiring.md), and kept")
  if not ok then fault.warn("walkthrough", why) return nil, why end
  log("kept in %s; the file as it was: %s", config.File, config.Before)
  if reboot then
    log("restarting, to use it")
    reboot = "now"
    sched.after(M.RebootMs, function() net.goodbye() native.md_reboot() end).keep = true
  end
  return true
end

---------------------------------------------------------------------------
-- What comes in

-- The small display's frames from the first again, at once
local function small_again() frame_at, frame_till = 0, 0 end

-- (a fault of ours must not hold anyone here: it ends, and all is given back)
local function guarded(fn, ...)
  if not fault.call("walkthrough", fn, ...) and w then M.stop("a fault of its own (the log has it)") end
end

local function answer(what)
  if not (w and what) then return end
  guarded(w.answer, w, what, now_ms())
  if not w then return end
  -- (asked again: from the first choice, for someone who cannot read a display that shows nonsense)
  if what == "again" then
    a:begin()
    choice_till = 0
    small_again()
  end
end

-- (true: the control does nothing else)
local function on_control(source) return w ~= nil and source == "control" end

local function midi_in(device, data, n)
  local kind = kind_of(device)
  if not kind then return false end
  if blocked and blocked[kind] then return true end
  if w and data[0] < 0xF0 then
    counts[kind] = counts[kind] + 1
    local step = w:step()
    if step and step.asks and n >= 3 and data[0] >= 0x90 and data[0] < 0xA0 and data[2] > 0 then answer(a:note(data[1], now_ms())) end
  end
  return false
end

local Focus = {
  key = function(code, mods, pad)
    -- (a game pad's B: "again". Ending it all is too much for a button that means "no")
    if code == keycodes.Escape and pad then answer("again") return true end
    if code == keycodes.Escape then M.stop("ended at the keyboard") return true end
    local char = (code == keycodes.Enter or code == keycodes.KeypadEnter) and "\n" or keycodes.char(code, mods or 0)
    answer(a:key(char))
    return true
  end,
  repeats = function() return false end,
}

local function word(text)
  return function()
    if not w then return nil, "nothing is asked now" end
    answer(a:word(text))
  end
end

---------------------------------------------------------------------------
-- What is shown

-- What a step is passed over with: the proven switch, unless it is what the step tries. Once
-- nothing came for a while, or if it may not be there: that is when it is offered, too
local function hold_with(v)
  local step = w:step()
  if not v.hints and not v.optional then return nil end
  if not switch_pin or not step or step.asks or step.pin == switch_pin or step.slot and step.slot == knob_slot then return nil end
  return a.knob_switch and "knob" or "button"
end

local function draw_below(rows)
  for r = 3, #rows do rows[r] = below[r - 2] or "" end
end

-- (sent again with each frame: a value that a CC moves, or the network's address, may have come over it)
local function show_small(v, now)
  if config.current.display.type == "none" or now < frame_till then return end
  local say = { knob = a.knob ~= nil, switch = a.knob_switch, button = a.button ~= nil, midi = a.midi,
                keyboard = (hardware.usb("keyboard")) == true, at = a.at, moved = now < choice_till, hold = hold_with(v) }
  local frames = small.frames(v, say, display.columns(), display.rows())
  frame_at = frame_at % #frames + 1
  local f = frames[frame_at]
  below = f.extra
  frame_till = now + (f.ms or walk.NoteMs)
  menu.message(f[1], f[2], f[3], frame_till - now + 300, true)
end

local function show(now)
  local v = w:view(now)
  if not v then return end
  if v.note then
    if told ~= v.note then
      told = v.note
      ending = v.note.quiet and v.note.brief or nil
      small_again()
      if v.note.state == "works" then works_till = now + walk.NoteMs end
      log("%s: %s%s", v.note.title, v.note.state, v.note.text and ": " .. v.note.text or "")
      shared.changed()          -- (the report has it, should the power go)
    end
  else
    local text = v.n .. v.text
    if text ~= view_text then
      view_text = text
      small_again()
      log("%d of %d, %s: %s", v.n, v.count, v.title, v.text)
      for _, l in ipairs(v.help or {}) do log("   %s", l) end
      if v.asks then
        log("   y: %s; n: %s; d: %s", v.labels.yes, v.labels.again, v.labels.off)
        local how = table.concat(a:how(), "|")
        if how ~= how_told then                 -- (once, and when there is another way)
          how_told = how
          for _, l in ipairs(a:how()) do log("   %s", l) end
        end
      else
        log("   (n: try again; d: switch it off for now%s)", switch_pin and "; or, if nothing comes, hold what works" or "")
      end
    end
  end
  show_small(v, now)
  if screen.size() > 0 then
    v.results, v.how, v.at = w.results, a:how(), a.at
    v.chooses = a.knob ~= nil
    local ok, why = require("pinsafe.page").walk(v, shared.picture())
    if not ok and why ~= screen_told then
      screen_told = why
      log("the HDMI page: %s", tostring(why))
    end
  end
end

---------------------------------------------------------------------------
-- Its course

-- Something to read it on: a screen, a display that answers (or one that cannot be asked),
-- a console on the serial port, someone on telnet
local function readable()
  if screen.size() > 0 or shared.serial_console() or net.clients("telnet") > 0 then return true end
  return config.current.display.type ~= "none" and display.answers(config.current) ~= false
end

-- Someone could answer a question: one of these works
local function can_answer()
  return a:can() or (hardware.usb("keyboard")) == true or net.clients("telnet") > 0 or shared.serial_console()
end

local function begin()
  w, restart = walk.new(steps.build(env), { can_answer = can_answer }), false
  view_text, told, how_told, tried = nil, nil, nil, {}
  later, blocked = {}, {}       -- (all is tried again: what the last round was to switch off is not)
end

local last_step
local function pass()
  local now = now_ms()
  if w:step() ~= last_step then
    last_step = w:step()
    a:begin()
    if knob_slot then knob_net = env.net(knob_slot) end
  end
  if knob_slot then
    local n = env.net(knob_slot)
    if n ~= knob_net then
      if w:step() and w:step().asks and not w.note then
        a:turn(n - knob_net, now)
        choice_till = now + M.ChoiceMs
        small_again()
        w:active(now)
      end
      knob_net = n
    end
  end
  if switch_pin and w:step() and not w.note then
    local level = env.level(switch_pin)
    if w:step().asks then answer(a:switch(level, now))
    elseif a:hold(level, now) and hold_with(w:view(now)) then answer("off") end
  end
  answer(a:tick(now))
  if not w then return end
  -- (someone joins by telnet: what is asked now, and how to answer, said again)
  local n = net.clients("telnet") or 0
  if n > listeners then view_text, how_told = nil, nil end
  listeners = n
  local going = w:tick(now)
  if restart then begin() return end
  if not going then M.stop(w.ended) return end
  show(now)
end

local function tick() guarded(pass) end

local Ends = { done = "all tried", nobody = "nothing came in for a while, so it stops here. The report has what to look at" }
-- (on the small display, where the last question did not say it)
local SmallEnds = { done = { "All tried", "" }, nobody = { "Stopped:", "no one there" } }
local States = { works = "works", off = "SWITCHED OFF", unsure = "not known", skipped = "not tried" }

-- How each step went, and what was found and is not in the settings file
function M.course()
  local out = {}
  for _, r in ipairs(w.results) do
    out[#out + 1] = ("%s: %s%s"):format(r.title, States[r.state], r.text and " (" .. r.text .. ")" or "")
  end
  for _, title in ipairs(w:rest()) do out[#out + 1] = title .. ": not tried yet" end
  local lines = env.lines()
  if #lines > 0 then
    out[#out + 1] = "Found, and not kept yet. To keep it, put this at the end of minidexed.lua:"
    for _, l in ipairs(lines) do out[#out + 1] = "   " .. l end
  end
  return out
end

function M.stop(why)
  if not w then return end
  local last = w
  if task then task:cancel() task = nil end
  fault.call("walkthrough", last.stop, last, why)       -- (a step's own end may fail: the rest is given back)
  fault.call("walkthrough", function() report_lines = M.course() end)
  w = nil
  hooks.off("ui.input", "walkthrough", false)
  hooks.off("display.draw", "walkthrough", false)
  if not next(blocked) then hooks.off("midi.in", "walkthrough", false) end      -- (nothing to do for it now)
  pckeyboard.leave(Focus)
  if screen.size() > 0 then require("pinsafe.page").close() end
  menu.dismiss()
  if config.current.display.type ~= "none" then
    local e = why == "done" and ending or SmallEnds[why]
    if e then menu.message("", e[1], reboot == "now" and "Restarting..." or e[2], M.EndMs, true) end
  end
  for _, l in ipairs(later) do
    fault.call("walkthrough", l[1])
    undo[#undo + 1] = l[2]
  end
  later = {}
  log("ended: %s", Ends[why] or why)
  for _, l in ipairs(report_lines) do log("%s", l) end
  if not card.locked() then require("logging").save() end      -- (the whole of it, for whoever helps)
  shared.ended()
end

-- What is asked now, in the log again (the console's pinsafe)
function M.say_again() view_text, how_told = nil, nil end

-- Called twice a second until it says true (it runs), or false and why not
function M.start(with)
  shared = with
  began = began or now_ms()
  if not readable() then
    local telnet = config.current.network.enabled and config.current.network.telnet
    if telnet and now_ms() - began < M.TelnetSeconds * 1000 then return nil end
    began = nil
    return false, "nothing to read it on: no monitor, display, serial console" .. (telnet and ", or anyone on telnet" or "")
  end
  began = nil
  -- (what the last one switched off is there to be tried again)
  for i = #undo, 1, -1 do fault.call("walkthrough", undo[i]) end
  undo = {}
  a = answers.new()
  a:begin()
  counts, reboot = { usb = 0, serial = 0 }, false
  knob_slot, switch_pin, last_step, ending, below = nil, nil, nil, nil, {}
  shared.rewired()
  hooks.on("ui.input", on_control, { name = "walkthrough", owner = false, order = -3000 })
  hooks.on("display.draw", draw_below, { name = "walkthrough", owner = false })
  menu.welcome(nil)             -- (it lies over all else until a control is used, and those are the walkthrough's now)
  hooks.on("midi.in", midi_in, { name = "walkthrough", owner = false, order = -3000 })
  shared.opening()              -- (pinsafe's own page goes, and gives the keyboard back)
  pckeyboard.take(Focus)
  local console = require "console"
  console.add("y", word("y"), "", "the walkthrough's question: yes, it works")
  console.add("n", word("n"), "", "the walkthrough's question: no, try again")
  console.add("d", word("d"), "", "the walkthrough's question: no, switch it off for now")
  log("each part is tried with you now. Answer with y, n or d; \"pinsafe off\" ends it")
  begin()
  task = sched.every(M.TickMs, tick)
  task.keep = true
  return true
end

return M
