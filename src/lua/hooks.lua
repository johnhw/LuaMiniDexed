-- hooks.lua: named hook points, each with an ordered list of handlers.
--
--   hooks.on(point, fn [, opts])   add fn to a point; returns fn
--   hooks.off(point, fn_or_name [, owner])  remove a handler; true if one
--                                  went. Only owner's (default
--                                  hooks.owner_now(): from a script, one
--                                  of its own; false: MiniDexed's own); from
--                                  MiniDexed's code with no owner given, anyone's.
--                                  A function that owner has not there: anyone's
--   hooks.run(point, ...)          call the handlers in order (see below)
--   hooks.call(entry, where, fn, ...)  runs fn(...) as entry.owner's
--                                  (hooks.as), timed: true and fn's
--                                  results; or false and why, reported as
--                                  where (fault.report; where may be a
--                                  function(entry) giving it, made only on
--                                  a failure) and entry.owner's script
--                                  told (hooks.failed). Why: an error, or
--                                  too slow time after time (fault.slow,
--                                  over entry.slow_ms if set): for a
--                                  script's entry, or one with
--                                  entry.slow_stops; a built-in one is
--                                  only logged. entry.timed == false: not
--                                  timed. The caller removes the entry.
--                                  The runner of hooks, tasks, setting
--                                  handlers, commands and actions
--   hooks.remove_owner(owner)      remove every handler of a script
--   hooks.on_release(name, fn, reset)  a module's release, fn(owner) (nil: none):
--                                  what it keeps of a script's goes (its
--                                  tasks, curves, routes, actions,
--                                  commands, ...); reset(), if given: all
--                                  of it (a MIDI reset: midi.ResetSteps)
--   hooks.resets()                 the modules' resets, { name, fn }
--   hooks.release(owner)           everything of a script's: its handlers,
--                                  then each module's release
--   hooks.watch(point, fn)         fn(point) after the point's list changes
--   hooks.owner_now()              the script that owns what is made now
--   hooks.as(owner, fn, ...)       runs fn(...) as owner's (false or nil:
--                                  MiniDexed's): what is made then is
--                                  theirs; returns xpcall's results (with
--                                  the traceback; a yield is an error)
--   hooks.point(name [, kind])     declares a point of a script's own, so
--                                  that hooks.on takes it without a
--                                  warning. kind: "used" (the default) or
--                                  "tell" (hooks.Points)
--   hooks.failed(owner, err)       a script's thing failed (hooks.call):
--                                  scripts.lua sets it, to undo a reload
--                                  that fails
--   hooks.removed(points)          set by midi.lua: called after a
--                                  script's handlers went, { [point] = true }
--   hooks.describe(entry)          "owner:name" of a handler or task
--   hooks.list()                   { point = { "owner:name", ... } }
--   hooks.lists                    point -> its handlers (nil: none), to
--                                  test cheaply before hooks.run
--   hooks.errors                   handlers failed so far
--   hooks.Points                   the points known: { [name] = kind }:
--                                  "used", a handler's true means used up
--                                  and ends the run, or "tell", it means
--                                  nothing: every handler runs
--
-- opts (or a string, the name):
--   name   a name, unique for its owner in this point: adding a handler
--          with the same owner and name replaces the old one, as adding the
--          same function again does
--   order  a number, default 0: lower runs first; equal orders run in the
--          order they were added
--   owner  the script it belongs to; default hooks.owner_now(); false:
--          MiniDexed's own, whoever is running
--
-- hooks.run calls each handler with the arguments. At a "used" point the
-- first that returns a true value ends the run, and run returns that value:
-- used up (marked "true:" below). At a "tell" point (the others) every
-- handler runs, whatever they return, and run returns nil. A handler that raises an error
-- is logged and removed; the others, and the built-in handling, go on. So
-- is a script's handler that is too slow time after time (fault.slow). With
-- a script's handler of a MIDI message go its others (every midi. point but
-- midi.panic): half a transpose would leave every note held.
--
-- The points that MiniDexed runs (scripts may run their own as well):
--
--   midi.in (device, data, n, cable)
--       every MIDI message but the panic ones (below), before anything
--       else. data is a uint8_t pointer, valid only during the call; its
--       bytes may be changed in place (a change that leaves no message, a
--       data byte over 127 say, is undone and reported: midi.lua's repair).
--       true: the message is used up.
--   midi.note_on, midi.note_off (channel, note, velocity, msg)
--   midi.poly_aftertouch (channel, note, value, msg)
--   midi.cc (channel, controller, value, msg)
--   midi.program (channel, program, msg)
--   midi.aftertouch (channel, value, msg)
--   midi.pitch_bend (channel, value -8192..8191, msg)
--   midi.sysex, midi.system (msg)
--       after midi.in, by message type (a note on with velocity 0 is a
--       note off). Channels are 1-16; program 0-127, as sent. msg = { device, data, n, cable },
--       reused for each message. true: used up.
--   midi.after (device, data, n, cable)
--       after the built-in handling of a message that was not used up
--   midi.panic (channel, cc, device)
--       notes were ended by a panic message (always handled, before any
--       hook): All Sound Off or All Notes Off (cc 120, 123) on channel, or
--       System Reset (channel and cc nil: every channel; the scripts are as
--       at boot by then: scripts.reset); or by midi.panic (the panic action:
--       nil too); or by a flood that lost note offs
--       (nil too), or the script's MIDI handlers went, as one failed (channel
--       and cc nil too, only that script's run, with device "script").
--       Drop the notes held on channel. Not
--       run for Reset All Controllers (cc 121), nor for an All Notes Off
--       that midi.ignore_all_notes_off ignores: they end no note
--   midi.out (device, data, n, cable)
--       a message Lua sends (midi.send). true: not sent.
--   ui.event (name)
--       a menu event (menu.lua's M.Events: "select", "up", "press_up",
--       ...), before the menus. true: used up.
--   ui.input (source)
--       someone at the controls: "control" (a button's trigger, an
--       encoder's detent, a MIDI button: before its action), "keyboard"
--       (a PC keyboard's report with a key down, before the keys hook) or
--       "gamepad" (a button pressed, after the gamepad hook).
--       For a welcome message or a screen saver. true: used up (the input
--       does nothing; a button's press fires nothing more).
--   keys (report, n, device)
--       a USB PC keyboard's key report (pckeyboard.lua plays it, unless
--       used up): report[0] the modifier bits (0x01 left Ctrl, 0x02 left
--       Shift, 0x04 left Alt, 0x08 left GUI, 0x10-0x80 the right ones),
--       report[1..6] the USB HID codes of the keys down (0: none); a
--       uint8_t pointer, valid only during the call. Each report is the
--       whole state: a key is pressed when its code first appears.
--       true: used up.
--   gamepad (n, name, down, state)
--       a USB game controller's button pressed (down true) or let go:
--       pad n (1-4), the button's name ("a", "start", "up", ...: a
--       generic pad's "b1", ...), state as gamepad.state(n) (gamepad.lua
--       runs its binding, unless used up). true: used up.
--   display.draw (rows, columns)
--       a screen is about to be shown (display.lua): rows[1] and rows[2]
--       are the menu's two lines, rows[3..#rows] blank (#rows: the
--       display.rows setting). Set any of them to a string: each is cut
--       or padded to columns. display.redraw() draws again.
--   menu.build (menus)
--       the menus were built (menu.lua, M.menus): add or change items.
--       Adding a handler here rebuilds the menus.
--   menu.shown (line1, line2, line3)
--       the menus wrote the display (menu.lua): another view of them (the
--       HDMI screen's, menuview.lua) redraws from menu.list(),
--       menu.value_at(i) and menu.shown_text()
--   performance.load (perf, data)
--       a performance file was read, before it is applied; perf may be
--       changed. data: the file's table (perffile.lua), with what scripts
--       saved in data.scripts (also perf.scripts).
--   performance.applied (perf)
--       a performance was applied
--   performance.save (perf, extra)
--       before a performance is written: what a script puts in the table
--       extra (extra.myscript = { rate = 4 }, say: values, strings,
--       booleans and tables of them) is saved as the file's scripts
--   tempo.start, tempo.stop, tempo.continue ()
--       the transport started, stopped or continued (tempo.lua), from MIDI
--       or from tempo.start() and the like
--   tick (now_us)
--       every pass of the main loop: return quickly
--   file.changed (path, op)
--       a file was written (op "write") or deleted ("delete") from
--       outside: over FTP (live.lua). path: "SD:/lua/x.lua", say
--   system.stable ()
--       the boot has run 60 s without a halt or Lua failing (main.stable:
--       C++'s boot-loop guard counts it a good boot)
--   net.up (ip, name)
--       the network came up, came back after going down, or its mDNS name
--       or address changed (net.lua; and once after a full reset): ip the address as text ("192.168.1.20"), name
--       the name on the network (net.name(): network.hostname, or
--       "MiniDexed-Llama" if another host has that)
--   net.down ()
--       the network went down (the notes and pedals held over it are let go)
--   osc.message (address, args, msg)
--       an OSC message (osc.lua), before osc.map and the built-in
--       addresses. true: used up.
--   screen.layout (panes)
--       the HDMI screen's background was cleared and its frames drawn
--       (screen.lua): draw what a script keeps there (headers, pictures).
--       Run after each layout, and again whenever its handlers change
--   print (text)
--       a line printed (logging.lua: print's arguments joined by tabs, as
--       print writes them), also when the log level is off: the screen's
--       Lua console shows them. Return quickly; what a handler prints
--       runs no handler
--   voice.edited (tg, offset, value)
--       a TG's voice byte was changed by a DX7 parameter change over
--       SysEx (synth.lua): offset 0..155, the value the engine kept
--   target.moved (t, tg)
--       a CC (the midi.cc map, MIDI learn) moved a target (targets.lua:
--       t as targets.find gives it; tg the TG, "all" or nil), but not a
--       playing control (the wheel, a pedal) or the pitch bend
--   learn.learnt (ch, cc, t, previous, mode)
--       MIDI learn learnt a CC (learn.lua): t the target, previous what
--       the CC did before (a name, or nil), mode "absolute", "relative"
--       or "offset"
--   learn.several ()
--       several controls moved while learning, each already doing
--       something: nothing was learnt
--   storage.changed (volume, mounted)
--       a USB drive plugged in or taken out (storage.lua): volume "USB:"
--       (or "USB2:", "USB3:"); mounted true, false (not mountable) or nil
--       (taken out)
--   record.changed (state, status)
--       recording's state changed (record.lua): "off", "idle",
--       "recording", "full", "held", "saving" or "saved"; status as
--       record.status() gives it
--
-- hooks.on warns of a point that is none of these and was not declared
-- (hooks.point) or run before: a misspelt name would otherwise do nothing.
-- It adds the handler all the same (the script that runs the point may
-- load later).

local util = require "util"
-- Fault is required where used: the host tools load this module (through
-- response.lua), and fault needs the natives.
local fault

-- fault.call, fault loaded on first use
local function call(where, fn, ...)
  fault = fault or require "fault"
  return fault.call(where, fn, ...)
end

local M = {}

M.current = nil         -- the owner of the handler running, or the script loading;
      -- false: MiniDexed's own handler is running

-- Whose is what is made now: the one whose handler, task or menu item is
-- running, or the script loading (nil: MiniDexed's own). A handler of
-- MiniDexed's that runs while a script loads (a config.on_change, say)
-- makes MiniDexed's, which stay when the script goes.
function M.owner_now()
  return M.current or nil
end

local traceback = debug.traceback

local function restore(previous, ...)
  M.current = previous
  return ...
end

-- xpcall with the traceback. In a coroutine (a performance load's), fn
-- runs in one of its own: a yield from it (across xpcall, which LuaJIT
-- allows) left M.current its script's for all that ran until the job went
-- on (UI-5), or held the job for good. It is a failure instead.
local isyieldable, cocreate, coresume, costatus =
  coroutine.isyieldable, coroutine.create, coroutine.resume, coroutine.status
local nested = 0                -- (protected: how many deep)
local function no_yield(co, ok, ...)
  nested = nested - 1
  if costatus(co) == "suspended" then return false, "a script may not yield (coroutine.yield)" end
  if not ok then return false, (...) end
  return ...
end
-- (One in another in another: each takes some of the C stack. Deeper than
-- M.MaxNested it is endless recursion, a display.draw handler that calls
-- display.redraw, say.)
M.MaxNested = 50
local function protected(fn, ...)
  if not (isyieldable and isyieldable()) then return xpcall(fn, traceback, ...) end
  if nested >= M.MaxNested then return false, "stack overflow (handlers calling each other without end)" end
  local co = cocreate(function(...) return xpcall(fn, traceback, ...) end)
  nested = nested + 1
  return no_yield(co, coresume(co, ...))
end

function M.as(owner, fn, ...)
  local previous = M.current
  M.current = owner or false
  return restore(previous, protected(fn, ...))
end

-- point -> array of { fn, name, owner, order, seq }. An array is never
-- changed: a change makes a new one, so a run in progress is not upset.
-- A point without handlers has no entry, so callers can test
-- hooks.lists[point] cheaply before calling run.
local lists = {}
M.lists = lists

local watchers = {}
local seq = 0

-- The points MiniDexed runs (above), and those declared or run since
M.Points = {}
for _, p in ipairs { "midi.in", "midi.note_on", "midi.note_off", "midi.poly_aftertouch",
        "midi.cc", "midi.program", "midi.aftertouch", "midi.pitch_bend",
        "midi.sysex", "midi.system", "midi.out", "ui.event", "ui.input", "keys", "gamepad",
        "osc.message" } do
  M.Points[p] = "used"
end
for _, p in ipairs { "midi.after", "midi.panic", "net.up", "net.down", "voice.edited", "target.moved",
        "learn.learnt", "learn.several", "display.draw", "menu.build", "menu.shown",
        "performance.load", "performance.applied", "performance.save", "tempo.start",
        "tempo.stop", "tempo.continue", "tick", "file.changed", "screen.layout",
        "system.stable", "print", "record.changed", "storage.changed" } do
  M.Points[p] = "tell"
end

function M.point(name, kind)
  assert(type(name) == "string", "hook point must be a string")
  assert(kind == nil or kind == "used" or kind == "tell", 'hook point\'s kind must be "used" or "tell"')
  M.Points[name] = kind or "used"
end

local log = util.logger("hooks")

local function changed(point)
  local w = watchers[point]
  if not w then return end
  for i = 1, #w do call("hooks watcher of " .. point, w[i], point) end
end

-- A copy of point's list without the entries for which drop(e) is true
local function filtered(point, drop)
  local old = lists[point]
  if not old then return nil, false end
  local new = {}
  for i = 1, #old do
    if not drop(old[i]) then new[#new + 1] = old[i] else old[i].gone = true end
  end
  return new, #new ~= #old
end

local function set(point, list)
  lists[point] = #list > 0 and list or nil
  changed(point)
end

function M.on(point, fn, opts)
  assert(type(point) == "string", "hook point must be a string")
  assert(type(fn) == "function", "hook handler must be a function")
  if type(opts) == "string" then opts = { name = opts } end
  opts = opts or {}
  local owner = opts.owner
  if owner == nil then owner = M.owner_now() else owner = owner or nil end
  if not M.Points[point] then
    M.Points[point] = "used"            -- (warned of once)
    local text = ("%s%s: no such hook point (hooks.point declares a script's own)")
                 :format(owner and (owner .. ": ") or "", point)
    log.warn("%s", text)
    fault = fault or require "fault"
    fault.warn("hooks", text)
  end
  local name = opts.name
  local order = opts.order or 0
  assert(type(order) == "number" and order == order, "hook order must be a number")
  seq = seq + 1
  local e = { fn = fn, name = name, owner = owner, order = order, seq = seq, point = point }

  local list = filtered(point, function(o)
    return o.owner == owner and (o.fn == fn or name ~= nil and o.name == name)
  end) or {}
  list[#list + 1] = e
  table.sort(list, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.seq < b.seq
  end)
  set(point, list)
  return fn
end

function M.off(point, what, owner)
  if what == nil then return false end  -- (not every handler without a name)
  local any = owner == nil and M.owner_now() == nil     -- (MiniDexed's code: anyone's)
  if owner == nil then owner = M.owner_now() else owner = owner or nil end
  local list, removed = filtered(point, function(o)
    return (any or o.owner == owner) and (o.fn == what or o.name == what)
  end)
  if not removed then list, removed = filtered(point, function(o) return o.fn == what end) end
  if removed then set(point, list) end
  return removed
end

-- A script's handlers gone (one failed, or its script went):
-- M.removed(points) after, { [point] = true }. midi.lua's ends the notes,
-- for a handler that changed notes on the way in (a transpose) would leave
-- its note offs unchanged, and its notes held.
M.removed = function() end

-- Every point's handlers for which drop(e) is true
local function remove(drop)
  local points, gone = {}, {}
  for point in pairs(lists) do points[#points + 1] = point end
  for _, point in ipairs(points) do
    local list, removed = filtered(point, drop)
    if removed then
      set(point, list)
      gone[point] = true
    end
  end
  if next(gone) ~= nil then M.removed(gone) end
end

function M.remove_owner(owner)
  remove(function(o) return o.owner == owner end)
end

-- The modules' releases, { name, fn(owner) }, each added when its module
-- loads (a module not loaded keeps nothing of a script's)
local releases = {}
function M.on_release(name, fn, reset)
  for _, r in ipairs(releases) do
    if r[1] == name then r[2], r.reset = fn, reset return end
  end
  releases[#releases + 1] = { name, fn, reset = reset }
end

function M.resets()
  local list = {}
  for _, r in ipairs(releases) do
    if r.reset then list[#list + 1] = { r[1], r.reset } end
  end
  return list
end

function M.release(owner)
  M.remove_owner(owner)
  for _, r in ipairs(releases) do
    if r[2] then call(("%s: releasing %s"):format(r[1], tostring(owner)), r[2], owner) end
  end
end

function M.watch(point, fn)
  local w = watchers[point] or {}
  w[#w + 1] = fn
  watchers[point] = w
end

local function describe(e)
  return ("%s%s"):format(e.owner and (e.owner .. ":") or "", e.name or ("#" .. e.seq))
end
M.describe = describe

M.errors = 0

M.failed = function() end

-- hooks.call's end: fn's results, or the failure reported and false, why
local function place(where, entry)
  if type(where) == "function" then return where(entry) end
  return where
end
local function finish(entry, where, t0, previous, ok, ...)
  local us = fault.clock() - t0
  M.current = previous
  local why
  if not ok then
    why = util.error_text((...))
  elseif entry.timed ~= false and fault.slow(entry, us, entry.slow_ms) then
    why = ("too slow: %d ms, %d times in a row"):format(us / 1000, fault.SlowTimes)
    if not (entry.owner or entry.slow_stops) then
      log.warn("%s: a built-in one, %s", place(where, entry), why)
      return true, ...
    end
  else
    return true, ...
  end
  fault.report(place(where, entry), why)
  if entry.owner then M.failed(entry.owner, why) end
  return false, why
end

function M.call(entry, where, fn, ...)
  fault = fault or require "fault"
  local previous = M.current
  M.current = entry.owner or false
  return finish(entry, where, fault.clock(), previous, protected(fn, ...))
end
local call_entry = M.call

local function handler_where(e) return e.point .. " handler " .. describe(e) end

-- A script's handler failed. One of a MIDI message takes the script's other
-- MIDI handlers with it: a transpose whose note off handler alone went
-- went on changing the note ons, and every later note hung (RT-3). Every
-- TG's notes were ended (M.removed), so the script's midi.panic handlers
-- then run, to drop the notes it holds (an arpeggio's, say).
local function on_messages(e)
  return e.point:sub(1, 5) == "midi." and e.point ~= "midi.panic"
end
local remove_failed
function remove_failed(e)
  if e.gone then return end             -- (its script went meanwhile, or was replaced)
  local messages = on_messages(e)
  remove(function(o)
    return o == e or (messages and o.owner == e.owner and on_messages(o))
  end)
  if not messages then return end
  for _, o in ipairs(lists["midi.panic"] or {}) do
    if o.owner == e.owner and not o.gone
       and not call_entry(o, handler_where, o.fn, nil, nil, "script") then
      remove_failed(o)
    end
  end
end

function M.run(point, ...)
  local list = lists[point]
  if not list then
    M.Points[point] = M.Points[point] or "used"
    return nil
  end
  local tell = M.Points[point] == "tell"
  for i = 1, #list do
    local e = list[i]
    -- (one taken away by a handler before it in this pass, by hooks.off or
    -- its script's unload, runs no more: UI-8)
    local ok, r = true, nil
    if not e.gone then ok, r = call_entry(e, handler_where, e.fn, ...) end
    if not ok then
      -- failed or too slow: it goes; the others, and the built-in, go on
      M.errors = M.errors + 1
      if e.owner then
        remove_failed(e)
      else
        local rest, removed = filtered(point, function(o) return o == e end)
        if removed then set(point, rest) end
      end
    elseif r and not tell then
      return r
    end
  end
  return nil
end

-- { point = { "owner:name", ... }, ... } for the console
function M.list()
  local t = {}
  for point, list in pairs(lists) do
    local names = {}
    for i = 1, #list do names[i] = describe(list[i]) end
    t[point] = names
  end
  return t
end

return M
