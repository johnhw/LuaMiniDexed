-- actions.lua: named actions that controls run (the buttons and encoders
-- of the controls settings, ui.lua) and scripts can run or add.
--
--   actions.run(spec [, steps])  runs an action, as its owner's
--                                (hooks.call): true; false if it had
--                                nothing to do (its fn returned false,
--                                and perhaps why: a key bound to it then
--                                does what it would unbound,
--                                pckeyboard.lua); or nil and "no action
--                                NAME", or "action NAME failed" (a
--                                script's then goes, and what it
--                                replaced is back). spec: "name" or
--                                "name:arg" (amount: arg as a number, or
--                                nil), or a list of them run in order
--                                ({ "perf:2", "set:reverb.level=0.6" }:
--                                the error names the first that is not an
--                                action, if one is not); steps: an encoder's turn (+n
--                                clockwise, -n), nil for a button
--   actions.register(name, fn [, owner])
--                                adds or replaces one: fn(amount, steps,
--                                arg), false if it had nothing to do.
--                                owner: default the script making it
--                                (hooks.owner_now), which takes it away when
--                                it goes (what it replaced is back); false:
--                                MiniDexed's own. fn nil: a script's go
--   actions.list()               the names, sorted
--   actions.set(path, value [, step])
--                                what set:PATH does (below), for scripts
--                                (osc.lua): value, or the value now plus
--                                step; true, or nil and why
--
-- Built in (amount: its default):
--   mute, mute_on, mute_off      the output (a full reset or System Reset
--                                unmutes)
--   tg_mute:N, tg_solo:N         TG N silent, or heard again; only the soloed TGs heard, or all again
--                                (mutesolo.lua; no N: the TG whose menus are open)
--   solo_off                     no TG soloed any more
--   volume_up, volume_down (synth.VolumeStep)   master volume, of 127; up unmutes
--   volume (1)                   encoder: steps x amount
--   tune_up, tune_down (1)       tune offset (every TG), cents
--   tune (1)                     encoder: steps x amount cents
--   tune_reset                   back to the tuning.offset setting
--   tap                          a tap in time, for the internal tempo (tempo.tap); while a MIDI clock drives
--                                it only says so
--   lock, unlock                 the panel's knobs, buttons and menus do nothing (but panic), until one is
--                                held for 2 s (ui.lua)
--   panic                        every TG silent (as System Reset), the demo stopped
--   voice_keep                   the voice of the TG whose menus are open (else TG 1;
--                                voice_keep:N: TG N) kept in the favourites, in their first
--                                free place (synth.keep_voice)
--   select, back, home, up, down, press_up, press_down, program_up,
--   program_down, perf_up, perf_down, bank_up, bank_down, tg_up, tg_down
--                                the menu events (menu.lua)
--   arrow_up, arrow_down         an arrow key's: up and down through a list as it is read, up to the item
--                                before; on a value, up is more
--   menu, menu_press             encoder: up or down, a step each (press_:
--                                as turned with the switch held: shortcuts)
--   reset, safe_reset            a full reset (in safe mode)
--   checkpoint_save (1)          the configuration into checkpoint slot N
--   checkpoint_restore (1)       and back (checkpoint.lua)
--   undo, redo                   the last change made through the menus,
--                                back or again (menu.undo, menu.redo)
--   reboot                       restart the Pi
--   reboot_normal, reboot_readonly, reboot_iron, reboot_lockdown, reboot_headless_lockdown
--                                restart it in that mode, for that boot only,
--                                whatever boot.mode says (card.lua):
--                                reboot_normal opens a read-only SD card. Give
--                                it to a button's hold, with a long hold_time
--   console                      the screen's Lua console takes the keys,
--                                or gives them back (screenconsole.lua,
--                                while one is shown)
--   console_view                 a Lua console over the whole screen, or the
--                                dashboard again (consoleview.lua)
--   learn                        MIDI learn: the next control moved moves
--                                the parameter last shown (learn.lua)
--   learn_mode                   learn mode on or off: each parameter the
--                                menus show learns the control moved
--   record_start, record_stop, record_toggle, record_save, record_abort
--                                recording the output (record.lua): a
--                                stop in once mode saves too
--                                (record.save_on_stop); a toggle stops, saves what
--                                is held and unsaved, or starts
--   play_recording               play the last recording's MIDI file
--                                (its .mid) into the TGs as they are now,
--                                or stop it (smfplay.lua)
--   save_log                     the recent log to the card
--                                (logging.File, SD:/minidexed.log), to
--                                read on a computer
--   sync                         the card in RAM (boot.sdram): what has changed written to the card
--   goto:PATH                    show a menu item: PATH by its names, as
--                                menu.go takes it ("goto:/TG1/Voice";
--                                spaces are fine: "/TG1/Note Limits")
--   perf:N                       select performance N of the bank (after perf_bank:N, of that)
--   perf_bank:N                  select performance bank N, and its first
--                                performance
--   perf_reload                  load the current performance again, as it
--                                was saved last: a way back when its volumes,
--                                channels or limits have been left silent
--                                (which a panic does not touch)
--   set:PATH=V, set:PATH+N, set:PATH-N
--                                set a value, or step it (an encoder: N
--                                a detent). PATH: a TG setting of the
--                                performance file, in its form ("cutoff"
--                                or "all.cutoff", every TG; "tg2.cutoff",
--                                TG 2; "voice=5", "channel=omni",
--                                "portamento.mode=full_time"), a
--                                performance control as its CC sets it
--                                ("sustain=127", "mod_wheel=64": = only),
--                                or an effect's parameter ("reverb.level"),
--                                as lua/fx.lua names it

local native = require "native"
local card = require "card"
local fault = require "fault"
local config = require "config"
local buttons = require "buttons"
local logging = require "logging"
local tuning = require "tuning"
local util = require "util"
local hooks = require "hooks"
local synth = require "synth"
local learn = require "learn"
local performance = require "performance"
local targets = require "targets"
local record = require "record"
local sdram = require "sdram"
-- Checkpoint and smfplay are required where used, as the boot does not load
-- them; menu, midi, ui and gamepad too, as they require this module.

local M = {}

local list = {}                 -- name -> { fn, owner, replaced }

-- A control that names something that is not there (a problem: the menu's
-- Problems, fault.lua)
local function warn(text) fault.warn("controls", text) end

function M.parse(spec)
  if type(spec) ~= "string" then return nil end
  local name, arg = spec:match("^%s*([%w_.]+)%s*:%s*(%S.-)%s*$")
  if name then return name, tonumber(arg), arg end
  return spec:match("^%s*([%w_.]+)%s*$"), nil, nil
end

-- The menu events, each an action of its name (menu.lua's events too)
M.MenuEvents = { "select", "back", "home", "up", "down", "press_up", "press_down",
     "program_up", "program_down", "perf_up", "perf_down", "bank_up", "bank_down", "tg_up", "tg_down" }

local builtin                   -- name -> fn (below)

function M.register(name, fn, owner)
  assert(fn == nil or type(fn) == "function", "actions.register: not a function")
  if owner == nil then owner = hooks.owner_now() else owner = owner or nil end
  if fn == nil then
    list[name] = util.unstack(list[name], owner)
  else
    list[name] = { fn = fn, owner = owner, replaced = util.unstack(list[name], owner), timed = false }
  end
end

-- A script's actions (scripts.unload): what each replaced is back
function M.release(owner)
  for name, a in pairs(list) do list[name] = util.unstack(a, owner) end
end

function M.list()
  local names = {}
  for name in pairs(list) do names[#names + 1] = name end
  table.sort(names)
  return names
end

-- set:'s argument: PATH, its = + or -, and the text after that; nil: it is none
function M.set_parts(arg)
  local path, op, text = arg:match("^(script%.[%w_-]+%.[%w_]+)([=+-])(.+)$")     -- (a script's name may have a -)
  if path then return path, op, text end
  return arg:match("^([%w_.]+)([=+-])(.+)$")
end

-- What the settings cfg bind to an action that is not there, or to a script's setting
-- ("script.NAME.KEY", by a CC, an NRPN or set:PATH) that no script has, each a problem: once the
-- start-up performance plays, whose scripts add some (without scripts, not looked at)
function M.check(cfg)
  if native.safe or not config.has("scripts") then return end
  local function setting(where, path)
    local why = targets.missing(path)
    if why then warn(("%s: \"%s\" moves nothing: %s"):format(where, path, why)) end
  end
  local function look(where, spec)
    for _, one in ipairs(type(spec) == "table" and spec or { spec }) do
      local name, _, arg = M.parse(one)
      if not (name and list[name]) then
        warn(("%s: no action \"%s\" (yet: a script may add it)"):format(where, tostring(one)))
      elseif name == "set" and arg then
        setting(where, M.set_parts(arg) or arg)
      end
    end
  end
  local function control(where, c)
    for _, field in ipairs { "turn", "press_turn", unpack(buttons.Triggers) } do
      if c[field] then look(where .. "." .. field, c[field]) end
    end
  end
  for _, kind in ipairs { "encoders", "buttons" } do
    for i, c in ipairs(cfg.controls[kind] or {}) do control(("controls.%s[%d]"):format(kind, i), c) end
  end
  for cc, t in pairs(cfg.midi.cc or {}) do
    local where = ("midi.cc[%d]"):format(cc)
    if type(t) == "table" then control(where, t)
    elseif t:match("^action:") then look(where, t:match("^action:%s*(.*)$"))
    else setting(where, t) end
  end
  for key, t in pairs(cfg.midi.nrpn or {}) do
    if type(t) == "string" then setting(("midi.nrpn[%s]"):format(tostring(key)), t) end
  end
  for name, t in pairs(cfg.gamepad.bindings or {}) do
    for _, one in ipairs(type(t) == "table" and t or { t or nil }) do
      local plays, why = require("gamepad").midi(one)
      if why then warn(("gamepad.bindings.%s: %s"):format(name, why))
      elseif not plays then look("gamepad.bindings." .. name, one) end
    end
  end
end

function M.run(spec, steps)
  if type(spec) == "table" then
    local why = nil
    for _, one in ipairs(spec) do
      local ok, err = M.run(one, steps)
      if not ok then why = why or err end
    end
    if why then return nil, why end
    return true
  end
  local name, amount, arg = M.parse(spec)
  local a = name and list[name]
  if not a then return nil, "no action " .. tostring(spec) end
  local ok, r, why = hooks.call(a, "action " .. name, a.fn, amount, steps, arg)
  if not ok then
    if a.owner then list[name] = util.unstack(list[name], a.owner) end
    return nil, ("action %s failed"):format(name)
  end
  if r == false then return false, why end
  return true
end

---------------------------------------------------------------------------
-- The built-in actions

-- (a message a key does not only end: the volume is turned as the menus are used)
local function tell(menu, param, value) require("menu").message(menu, param, value, nil, true) end
local function volume(delta)
  synth.set_master_volume(synth.master_volume() + delta)
  if delta > 0 and synth.muted() then synth.mute(false) end     -- (turned up to be heard)
  synth.parameter_changed()     -- (the Master Volume screen's value)
  tell("Volume", synth.muted() and "Muted" or "", tostring(synth.master_volume()))
end
local function mute(on)
  synth.mute(on)
  tell("Sound", on and "Muted" or "On", on and "" or "Volume " .. synth.master_volume())
end

-- A TG muted or soloed, or no more: what it is now is said
local function tg_way(what, tg)
  tg = tg or require("menu").tg()
  local mutesolo = require "mutesolo"
  local on = mutesolo[what](tg)
  if on == nil then return tell("TG" .. tg, "Not there", "") end
  tell("TG" .. tg, what == "mute" and "Mute" or "Solo", on and (what == "mute" and "Muted" or "Only this") or "Off")
end

local function tune(cents)
  tuning.set_offset(tuning.offset() + cents)
  local now = tuning.offset()
  require("menu").message("All TGs", "Tuning", (now > 0 and "+" or "") .. util.number_text(now) .. " cents", nil, true)
end

local function menu(event)
  return function() require("ui").menu_event(event) end
end

-- An encoder's steps as menu events, one a step
local function menu_steps(up, down)
  return function(_, steps)
    steps = steps or 1
    local ui = require "ui"
    for _ = 1, math.abs(steps) do ui.menu_event(steps > 0 and up or down) end
  end
end

-- An arrow: in a list, up is the item before (an encoder's step on is the next one)
local function arrow(event, in_list)
  return function()
    local _, editing = require("menu").current()
    require("ui").menu_event(editing and event or in_list)
  end
end

-- set:PATH=V, set:PATH+N, set:PATH-N (above)
local function set_value(_, steps, arg)
  local path, op, text = M.set_parts(arg or "")
  if not path then
    warn(("set: %q is not PATH=V, PATH+N or PATH-N"):format(tostring(arg)))
    return
  end
  local value = tonumber(text)
  if text == "true" or text == "false" then value = text == "true" end
  if value == nil then value = text end
  local step = op ~= "=" and type(value) == "number" and value * (steps or 1) * (op == "-" and -1 or 1)
  if op ~= "=" and not step then
    warn(("set: %s: %s is not a number"):format(path, text))
    return
  end
  local ok, why = M.set(path, value, step or nil)
  if not ok then warn("set: " .. why) end
end

function M.set(path, value, step)
  local t, why = targets.find(path)  -- (targets.lua: the names)
  if not t then return nil, why end
  if value ~= value or (step and step ~= step) then return nil, path .. ": NaN is not a value" end
  -- the TGs: "tgN.path" one, "all.path" or "path" every one; one call
  -- for a target that is not a TG's. A TG setting in the performance
  -- file's form ("voice=5", "channel=omni"); a control as its CC sets
  -- it, 0-127 ("sustain=127"; a TG setting of the same name, "detune",
  -- is the setting)
  local tgs = { false }
  if type(t.tg) == "number" then
    tgs[1] = t.tg
  elseif t.per_tg then
    tgs = {}
    for tg = 1, native.md_tg_count() do tgs[#tgs + 1] = tg end
  end
  local function set_one(tg)
    local v, ok, err = value, nil, nil
    if step then
      local now = t.get and t.get(tg)
      v = type(now) == "number" and now + step or nil
    end
    if v ~= nil then ok, err = t.set(tg or nil, v) end
    if ok then return true end
    return nil, err or t.name .. ": a number, set with ="
  end
  for _, tg in ipairs(tgs) do
    -- (every TG's: those whose synth has none are left alone)
    if not tg or t.tg == tg or targets.at(t, tg) then
      local ok, err = set_one(tg)
      if not ok then return nil, err end
    end
  end
  synth.parameter_changed()
  return true
end

local function select_performance(n)
  -- (a bank asked for just before, perf_bank:5: the number is one of its, which is listed as it loads)
  if n and (performance.bank_asked() or performance.valid(n)) then performance.select(n)
  else warn(("perf: %s is not a performance of the bank"):format(tostring(n))) end
end

local function select_bank(n)
  if n and performance.bank_valid(n) then
    performance.select(nil, nil, nil, n)
  else
    warn(("perf_bank: %s is not a performance bank"):format(tostring(n)))
  end
end

local function reload_performance()
  local ok, why = performance.reload()
  if not ok then require("menu").message("", "Not loaded", why) end
end

-- Recording (record.lua): what happened, or why not, on the display
local RecordNot = { start = "Not recording", stop = "Not stopped", save = "Not saved", abort = "Not aborted" }
local RecordSaid = { start = "Recording", stop = "Stopped", save = "Saving", abort = "Aborting" }
local function undo_action(what)        -- (says why not)
  local menu = require "menu"
  local ok, why = menu[what]()
  if not ok then menu.message(what == "undo" and "Undo" or "Redo", "", (why:gsub("^menu: ", ""))) end
end
local function record_action(what)
  local ok, why = record[what]()
  local state = record.status().state
  local said = RecordSaid[what] or state == "recording" and "Recording" or state == "saving" and "Saving" or "Stopped"
  local note = not ok and why or what == "toggle" and record.unsaved() and said == "Stopped" and "Again: save it" or ""
  if said == "Recording" and not record.next_file() then note = "No drive" end
  if ok then require("menu").message("Record", said, note)
  else require("menu").message("", RecordNot[what] or state == "recording" and "Not stopped" or "Not recording", note) end
end

builtin = {
  mute = function() mute(not synth.muted()) end,
  mute_on = function() mute(true) end,
  mute_off = function() mute(false) end,
  tg_mute = function(tg) tg_way("mute", tg) end,
  tg_solo = function(tg) tg_way("solo", tg) end,
  solo_off = function()
    require("mutesolo").solo_off()
    tell("Solo", "Off", "")
  end,
  lock = function()
    local ok, why = require("ui").lock()
    if not ok then tell("Lock", "Not locked", why) end
  end,
  unlock = function() require("ui").unlock() end,
  volume_up = function(a) volume(a or synth.VolumeStep) end,
  volume_down = function(a) volume(-(a or synth.VolumeStep)) end,
  volume = function(a, steps) volume((steps or 1) * (a or 1)) end,
  tune_up = function(a) tune(a or 1) end,
  tune_down = function(a) tune(-(a or 1)) end,
  tune = function(a, steps) tune((steps or 1) * (a or 1)) end,
  tune_reset = function()
    tuning.set_offset(tuning.base_offset())
    tune(0)                             -- (says it)
  end,
  tap = function()
    local tempo = require "tempo"
    local bpm, taps = tempo.tap()
    if not bpm then return tell("Tempo", "Not tapped", "On MIDI clock") end
    synth.parameter_changed()           -- (the Tempo screen's value)
    tell("Tempo", taps > 1 and "Tapped" or "Tap again", ("%.0f bpm"):format(bpm))
  end,
  voice_keep = function(n)
    local menu = require "menu"
    local tg = n or menu.tg()
    local name = synth.voice_name(tg)
    local function done(bank, voice, there)
      menu.message("TG" .. tg, bank and (there and "Kept already" or "Kept") or "Not kept",
                   bank and ("%03d:%03d %s"):format(bank, voice, name) or tostring(voice))
    end
    local ok, why = synth.keep_voice(tg, done)
    if not ok then done(nil, why) end
  end,
  panic = function()
    require("midi").panic()
    tell("Panic", "", "All notes off")
  end,
  menu = menu_steps("up", "down"),
  arrow_up = arrow("up", "down"),
  arrow_down = arrow("down", "up"),
  menu_press = menu_steps("press_up", "press_down"),
  reset = function() native.md_system_reset(0) end,
  safe_reset = function() native.md_system_reset(1) end,
  reboot = function() card.reboot() end,
  set = set_value,
  ["goto"] = function(_, _, path)
    local ok, err = require("menu").go(path or "")
    if ok == nil then warn("goto: " .. tostring(err)) end
  end,
  perf = select_performance,
  perf_bank = select_bank,
  perf_reload = reload_performance,
  checkpoint_save = function(_, _, slot)
    local ok, err = require("checkpoint").save(slot)
    if not ok then warn("checkpoint: " .. tostring(err)) end
  end,
  checkpoint_restore = function(_, _, slot)
    local ok, err = require("checkpoint").load(slot)
    if not ok then warn("checkpoint: " .. tostring(err)) end
  end,
  learn = function()
    local t = learn.current()
    if not t then return tell("Learn", "", "Edit one first") end
    learn.arm()
    require("menu").message("", "Move a control", t.name)
  end,
  learn_mode = function()
    learn.set_mode(not learn.mode())
    require("menu").message("MIDI", "Learn Mode", learn.mode() and "On" or "Off")
  end,
  undo = function() undo_action("undo") end,
  redo = function() undo_action("redo") end,
  record_start = function() record_action("start") end,
  record_stop = function() record_action("stop") end,
  record_toggle = function() record_action("toggle") end,
  record_save = function() record_action("save") end,
  record_abort = function() record_action("abort") end,
  play_recording = function()
    local smfplay = require "smfplay"
    local menu = require "menu"
    if smfplay.status().state ~= "stopped" then
      smfplay.stop()
      menu.message("Play", "Stopped", "")
      return
    end
    local file = record.status().file
    local mid = file and file:gsub("%.%w+$", "") .. ".mid"
    local ok, why = nil, "None saved yet"
    if mid then ok, why = smfplay.play(mid) end
    menu.message("Play", ok and "Playing" or "Not played", ok and mid:match("[^/]*$") or why)
  end,
  sync = function()
    local ok, why = sdram.sync()
    if not ok then require("menu").message("SD", "Not written", why, card.ShowTime) end
  end,
  save_log = function()         -- (a sector a main-loop pass: a card write can be slow)
    logging.save(nil, function(ok, why)
      require("menu").message("Log", ok and "Saved" or "Not saved",
        ok and logging.File:match("[^/]*$") or (tostring(why):gsub("^cannot be written: ", "")))
    end)
  end,
}
for _, mode in ipairs(card.Modes) do    -- (reboot_normal, reboot_headless_lockdown, ...)
  builtin["reboot_" .. mode:gsub("-", "_")] = function() card.reboot(mode) end
end
for _, event in ipairs(M.MenuEvents) do builtin[event] = menu(event) end
for name, fn in pairs(builtin) do list[name] = { fn = fn, timed = false } end

hooks.on_release("actions", M.release)       -- (scripts.unload)

return M
