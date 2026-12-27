-- menu.lua: the menus. The UI input (ui.lua) sends its menu events here,
-- and the display is written with display.write (lua/display.lua). The
-- state is read and changed through synth.lua.
--
-- The menus are data (menu/layout.lua): each menu is a list of items
--   { name, handler, menu = submenu, param = n or name, path = a target }
-- and each value that is edited is a target (targets.lua), stepped and
-- shown as menu/layout.lua says (range_of). This is the engine: the
-- handlers, navigation, display.
-- The text entry, note limits and unison handlers are modules of their
-- own (lua/menu/text.lua, notes.lua, unison.lua, take.lua: menu.text, ...).
-- Scripts add items with the menu.build hook (hooks.lua): a handler gets
-- the menu events (M.Events) and writes the display; M.value_item makes
-- an item that edits a value.
--
-- Redraws that synth.lua notes (a parameter changed, a performance
-- loaded) are done in M.tick().
--
--   menu.event(name)         a menu event (M.Events), as a button sends it
--   menu.go(path)            goes to an item by name: true, or nil and why
--   menu.current()           the item shown and true, or the one highlighted
--                            and false
--   menu.tg()                the TG whose menus are open, else 1
--   menu.path()              where the menus are ("/TG1/Cutoff")
--   menu.message(l1, l2, l3 [, ms [, passive]])   a short message over the menus, which go
--                            on underneath (display.over)
--   menu.dismiss()           it ends now: true if one showed
--   menu.message_text()      its three lines while it shows, or nil
--   menu.target_item(name, path), menu.value_item(spec),
--   menu.command_item(spec), menu.submenu_item(name, items),
--   menu.settings(name, cfg), menu.setting_item(cfg, key)
--                            items for scripts (below)
--   menu.undo(), menu.redo()  the last change made through the menus back,
--                            or again: true, or nil and why
--   menu.undo_count(), menu.undo_clear()
--   menu.put(path, v)        a target set from outside the menus as if in them, one step
--                            to undo (v: as its set takes it): true, or nil and why
--   menu.show_problems()     the boot's problems for a moment (below)
--   menu.UndoSteps, menu.UndoRun   the steps kept (200); changes of one
--                            item less than UndoRun ms apart are one step
--   menu.MessageTime, menu.ProblemTime   ms a message, and the boot's
--                            problems, stay
--   menu.welcome(text)       shows text on the display (lines split on
--                            "\n"; display.welcome) until the first input:
--                            a control or a PC key (the ui.input hook), used
--                            up, as are those that follow it until there
--                            has been none for M.WelcomeQuiet ms (the rest
--                            of a turn). A PC key held down from then may
--                            play with the next key pressed (its press was
--                            used up, so it counts as new). The menus go on
--                            underneath, and show then. ""/nil: it ends. At
--                            the start: the display.welcome setting's. With
--                            no display (display.type "none") and no view
--                            of the menus on the HDMI screen, nobody sees
--                            it: the first input ends it, and acts. The
--                            setting's, if it is one line, has the IP
--                            address put under it when the network comes
--                            up (the net.up hook); with no welcome
--                            showing, the address is a message
--   menu.WelcomeQuiet        (300 ms)
-- For a view that shows more than the LCD (the HDMI screen's, menuview.lua;
-- its keys, menukeys.lua):
--   menu.list()              the list shown (below)
--   menu.value_at(i [, r])   the value of item i of that list: a record
--                            (below), or nil (a submenu, a command); what its
--                            screen asks, while it asks ("Delete Main? No")
--   menu.Acts                the handlers of items that act as they are opened
--                            (Save), with no question and no undo
--   menu.value([r])          the value whose screen is shown: its record,
--                            with .item; nil in a list, or a screen that
--                            edits no value (Store, the performances)
--                            (r: a table to fill and return, not a new one)
--   menu.settle()            that value read next is its setting, not what a route
--                            makes of it now (modmatrix.lua): before a step from it
--   menu.set_value(v)        sets that value to v (held to its range, whole
--                            if its step is), through its own setter, as
--                            one step to undo: true, or nil and why
--   menu.shown_text()        the three lines the display shows
--   menu.choices()           names to choose from (below), or nil
--   menu.Pictures, menu.SwitchNames   how a value's kind is told (below)
--   menu.ChoicesMax, menu.NamesMax   the most steps of a value with
--                            choices, and of one shown as names
--   menu.menus, menu.handlers   the menus built (menu/layout.lua's, after
--                            the menu.build hook) and the items' handlers
--   menu.text(), menu.set_text(text, position)   a name typed (menu/text.lua)
-- The hook menu.shown (line1, line2, line3) runs after each write of the
-- display: a view redraws then.

local bit = require "bit"
local native = require "native"
local card = require "card"
local cores = require "cores"
local trace = require "trace"
local perfs = require "performance"
local hooks = require "hooks"
local jobs = require "jobs"
local learn = require "learn"
local targets = require "targets"
local sched = require "sched"           -- (its clock)
local S = require "synth"
local fx = require "fx"
local midi = require "midi"
local perffile = require "perffile"
local scriptdata = require "scriptdata"
local ui = require "ui"
local actions = require "actions"
local display = require "display"
local channels = require "channels"
local util = require "util"
local config = require "config"
local fault = require "fault"
local modmatrix = require "modmatrix"
local events = require "events"
local response = require "response"
-- The menus' data (menu/layout.lua: a card's SD:/lua/menu/layout.lua replaces it)
local D = require "menu.layout"
local log = util.logger("menu")

local M = {}

M.MessageTime = 1500                    -- ms a "Completed" message stays
M.EditQuiet = 2000                      -- ms after a key that a CC's or a SysEx
                                        -- edit is not shown (the menu stays)
M.ProblemTime = 6000                    -- ms the boot's problems message stays (M.show_problems)
M.WelcomeQuiet = 300                    -- ms with no input after which input acts again (M.welcome)

local PendingUpdate, PendingParameter = S.Redraw, S.RedrawParameter
local Disabled = channels.Disabled

-- The menu events, by name (the actions of the same names, actions.lua,
-- send them): update and update_parameter redraw
local Update, UpdateParameter = "update", "update_parameter"
local Select, Back, Home = "select", "back", "home"
local StepDown, StepUp, PressAndStepDown, PressAndStepUp = "down", "up", "press_down", "press_up"
local PgmUp, PgmDown, BankUp, BankDown = "program_up", "program_down", "bank_up", "bank_down"
local TGUp, TGDown = "tg_up", "tg_down"
local Redraw = { [Update] = true, [UpdateParameter] = true }
M.Events = { [Update] = Update, [UpdateParameter] = UpdateParameter }
for _, e in ipairs(actions.MenuEvents) do M.Events[e] = e end

local F = D.Format
M.Format = D.Format

local write = display.write
local shown_lines = { "", "", "" }      -- the screen last written
local message = nil     -- the message over it: { line 1, 2, 3, time (its end), passive }
-- What shows changed: another view of the menus (the HDMI screen's,
-- menuview.lua) redraws from the state (the menu.shown hook)
local function shown_again() hooks.run("menu.shown", M.shown_text()) end

-- Writes the screen; in learn mode a parameter's screen says "Learn" on
-- line 1, where its menu's name goes (learn.lua: moving a control learns it)
local function screen(menu, param, value, ...)
  if learn.mode() and learn.listening() then menu = "Learn" end
  local r = write(menu, param, value, ...)
  shown_lines[1], shown_lines[2], shown_lines[3] = menu, param, value
  shown_again()
  return r
end

---------------------------------------------------------------------------
-- Something the user asked for that cannot be: said on the display, and in the Problems
local function refused(why)
  fault.warn("menu", why)
  M.message("", "Not possible", why)
end

---------------------------------------------------------------------------
-- State. s.stack[d] (from 0) is the menu level d down: { parent, menu,
-- item, selection, parameter } as it was when its submenu opened (the
-- current level is s.parent, s.current, ...). Frames are not cleared when
-- popped: read only those below s.depth. item and selection are indexes
-- in their menus (from 1).

local s = {
  tgs = 1,              -- active tone generators
  parent = nil, current = nil, item = 1, selection = 1, parameter = 0,
  depth = 0,
  stack = {},
  input_text = "1234567890ABCD", input_position = 0,
  delete_mode = false, confirm_delete = false,
  selected_perf = 1, selected_perf_bank = 1,
  seen_perf_bank = nil, -- the bank listed when last looked at (perf_bank)
  store_bank = nil,     -- Store: the bank and voice chosen (nil: the TG's)
  store_voice = 1,
  unison = {},          -- [tg] = { voices, detune, spread }
  input_active = nil,   -- the text kind being typed (menu/text.lua; Back and Home end it)
}

local function at(menu, i) return menu and menu[i] end

-- The place of v in list, or 0
local function place(list, v)
  for k, x in ipairs(list) do
    if x == v then return k end
  end
  return 0
end

local handle                    -- M.event, forward
local flush                     -- the redraws C++ asked for, forward

-- A change that asks for a redraw (synth.lua notes it) is redrawn at once,
-- before the rest of the handler
local function tg_set(tg, name, v)
  S.set(tg, name, v)
  flush()
end

-- Redraws the screen shown (a view's change)
local function redraw(event)
  handle(event or UpdateParameter)
  flush()
end

---------------------------------------------------------------------------
-- The menus (menu/layout.lua's, built by M.reset): menus.main, menus.tg, ... The TG's are those
-- for the first synth core; for a TG that plays another there are as many again (menus_of:
-- built when one first does), of which its own menu and those below it are shown
local menus = {}
M.menus = menus
local menus_of
local function tg_menu(tg) return menus_of(cores.of(tg)).tg end

-- The TG whose menu the item is in (at any depth below it): the frame of
-- the stack in the TG menu; its depth too
local function tg_frame()
  for d = s.depth - 1, 0, -1 do
    local f = s.stack[d]
    if f.menu and f.menu.of_tg then return f.parameter, d end
  end
end
local function this_tg() return (tg_frame()) end

-- p: { min, max, step }, or { min, max, next = fn(value, up) } for steps
-- that are not even
local function step(value, p, event)
  local up = event ~= StepDown
  if p.next then
    value = p.next(value, up)
  else
    value = up and value + p.step or value - p.step
  end
  return util.clamp(value, p.min, p.max)
end

local function item_name() return at(s.parent, s.item).name end

-- The index in menu of the item that opens submenu with param
local function index_of(menu, submenu, param)
  for i, it in ipairs(menu or {}) do
    if it.menu == submenu and it.param == param then return i end
  end
end

-- Where TG tg's menu is (menu/layout.lua puts it, in Tone's groups, or a
-- script elsewhere): the items' places from the main menu down to it,
-- { i1, i2, ... }; nil if nowhere
local function tg_path(tg)
  local seen = {}
  local function find(menu, path)
    if seen[menu] then return end
    seen[menu] = true
    local i = index_of(menu, menus.tg, tg)
    if i then path[#path + 1] = i return path end
    for j, it in ipairs(menu) do
      if type(it.menu) == "table" and not it.menu.of_tg then
        path[#path + 1] = j
        if find(it.menu, path) then return path end
        path[#path] = nil
      end
    end
  end
  return find(menus.main, {})
end

-- The stack's frames 0 to #path - 1 made for path (tg_path's): the menus
-- opened from the main menu, each frame's parameter kept from params
-- (nil: 0); the parent, menu and item at the end
local function open_path(path, params)
  local parent, menu, item = menus.root, menus.main, 1
  for d = 0, #path - 1 do
    s.stack[d] = { parent = parent, menu = menu, item = item, selection = path[d + 1],
                   parameter = params and params[d] or 0 }
    local it = at(menu, path[d + 1])
    parent, menu, item = menu, it.menu.of_tg and tg_menu(it.param) or it.menu, path[d + 1]
  end
  return parent, menu, item
end

-- In a list of one of several parts alike (its menu's part: an operator, an
-- oscillator): that menu, else nil
local function part_menu()
  return s.depth > 0 and s.parent and s.parent.part and s.parent or nil
end

-- Press and turn: the same item of the next or previous part in a part's
-- list (an operator's), else of the next or previous TG (the TG menus are
-- wherever menu/layout.lua puts them)
local function is_shortcut(event)
  return event == PressAndStepDown or event == PressAndStepUp
end
local function shortcut(event)
  local by = event == PressAndStepDown and -1 or 1
  local part = part_menu()
  if part then
    local d = s.depth - 1
    local n = s.stack[d].parameter + by
    local i = index_of(s.stack[d].parent, part, n)
    if i then
      s.stack[d - 1].selection = i
      s.stack[d].item = i
      s.stack[d].parameter = n
      handle(Update)
    end
    return
  end
  local tg, d = tg_frame()
  if not tg then return end
  tg = tg + by
  local path = tg >= 1 and tg <= s.tgs and tg_path(tg)
  if path and #path == d then           -- (the same depth: the frames above made again)
    local params = {}
    for k = 0, d - 1 do params[k] = s.stack[k].parameter end
    local parent, _, item = open_path(path, params)
    s.stack[d].parent, s.stack[d].item, s.stack[d].parameter = parent, item, tg
    handle(Update)
  end
end

-- The name of the menu the current one is in
local function parent_name()
  local d = s.depth - 1
  return at(s.stack[d].parent, s.stack[d].item).name
end

---------------------------------------------------------------------------
-- Undo and redo (notes/hdmi.md): the changes made through the
-- menus, whichever control made them. A step is { path (the item's screen,
-- menu.path()), t (us), before, apply = fn(before) } and either
--   a value's: after, and apply its own setter (note_value), or
--   a whole state's: kind, and capture = fn() -> the state now; a move
--     applies before and keeps what it replaced (note_whole): TGs' voices
--     (a program, a bank, Randomize: voice_states), All TGs' values, or a
--     performance loaded (a checkpoint, taken by the load's job as it begins:
--     load_step).
-- Steps of one kind on one item less than M.UndoRun apart are one. A
-- performance loaded otherwise (MIDI, the console) clears the history.
-- What is set over MIDI by name (remote.lua) is recorded as the menus' (M.put), its path
-- the target's; CCs, OSC and scripts are not. Undo and redo wait while a
-- performance the menus asked for is loading.

M.UndoSteps = 200
M.UndoRun = 700                 -- ms
local undo, redo = {}, {}
local pushed = 0                -- steps noted so far
local checkpoint                -- (required when used: the boot does not load it)

-- The performances the menus asked for (a load, an undo) and not yet done: undo waits for
-- them. mine: one is being applied, so performance.applied is theirs, not a load from elsewhere
local loads, mine = 0, false

-- Asks for one: ask(done, before) -> true, or nil and why, as performance.select and the like.
-- before(): run as its turn comes, while all is as it was (steps noted after the number it
-- returns, or after it, are dropped as the load is done); ended(ok): when it is done, or not
-- to be. One that fails is said over the menus. (As MiniDexed's own: a script that turns the
-- menus' knob may go with this very load, and its done with it)
local function applying(ask, before, ended)
  local it = at(s.parent, s.item)
  local title = it and it.name or ""
  loads = loads + 1
  local begun                           -- the steps noted as it began (nil: it waits still)
  local function done(ok, why)
    loads = loads - 1
    if begun then mine = false end
    -- (a change made meanwhile was to what is half gone: it cannot be undone)
    while ok and begun and undo[#undo] and undo[#undo].number > begun do undo[#undo] = nil end
    if ended then ended(ok) end
    S.parameter_changed()               -- (shown as it is now, whatever came of it)
    if not ok and why ~= perfs.Replaced then M.message(title, "Not loaded", (tostring(why):gsub("^SD:.*/", "")), nil, true) end
  end
  local called, ok, why = hooks.as(false, ask, done, function()
    begun, mine = pushed, true
    begun = before and before() or pushed
  end)
  if not (called and ok) then done(nil, called and why or ok) end
end

-- (a step noted ends it; it comes back if the step turns out to have changed nothing: noted)
local cleared = {}              -- { the step, what could be redone }
local function clear_redo(step)
  cleared[1], cleared[2] = step, step and redo[1] and { unpack(redo) } or nil
  for k in pairs(redo) do redo[k] = nil end
end

-- The step on top, if a change of kind (nil: a value's) to the item shown
-- now joins it (a run); else nil
local function joins(path, kind, now)
  local top = undo[#undo]
  if top and top.path == path and top.kind == kind and (now - top.t) / 1000 < M.UndoRun then
    top.t = now
    return top
  end
end

local function push(step)
  pushed = pushed + 1
  step.number = pushed
  undo[#undo + 1] = step
  if #undo > M.UndoSteps then table.remove(undo, 1) end
end

-- The script whose setter a step has: when it goes, or is loaded again, so do the step
-- (what it sets are the old one's variables). [set] = the script
local set_owner = setmetatable({}, { __mode = "k" })
hooks.on_release("menu.undo", function(owner)
  for _, list in ipairs { undo, redo } do
    for i = #list, 1, -1 do
      if set_owner[list[i].apply] == owner then table.remove(list, i) end
    end
  end
end)

-- Notes a change about to be made to the item shown's value: before its
-- number now, set its setter. Returns the step, for noted. at: what it is a
-- change of, if not of the item shown (M.put)
local function note_value(before, set, at)
  local path, now = at or M.path(), sched.now()
  local step = joins(path, nil, now)
  if step then return step end
  step = { path = path, t = now, before = before, after = before, apply = set, new = true }
  push(step)
  return step
end

-- Notes a change of a whole state about to be made (kind: a name, the
-- same for each change a run joins): capture() the state now, apply(state)
-- to put one back (at: as note_value's). Returns the step, for noted
local function note_whole(kind, capture, apply, at)
  local path, now = at or M.path(), sched.now()
  local step = joins(path, kind, now)
  if step then
    clear_redo()
    return step
  end
  step = { path = path, t = now, kind = kind, before = capture(), capture = capture, apply = apply, new = true }
  push(step)
  clear_redo(step)
  return step
end

-- After the change that step was noted for (after: the value now, if it is a value's). A step
-- that changed nothing is dropped
local function noted(step, after)
  local same
  if step.capture then
    same = step.new and util.same(step.before, step.capture())
  else
    step.after = after
    same = after == step.before
    if not same then clear_redo() end
    same = same and step.new
  end
  if same and undo[#undo] == step then
    undo[#undo] = nil
    if cleared[1] == step then
      for i, x in ipairs(cleared[2] or {}) do redo[i] = x end
    end
  end
  cleared[1], cleared[2] = nil, nil
  step.new = nil
end

-- Notes a change of a value about to be made: of the value alone (before, set: note_value's), or, if there is an
-- undo (a source's: fn() -> note_whole's arguments), of the whole state. Returns the step, for noted
local function note(undo, before, set, at)
  if not undo then return note_value(before, set, at) end
  local kind, capture, apply = undo()
  return note_whole(kind, capture, apply, at)
end

-- A TG's voice, as the menus set it: its synth (and that one's own settings of the TG), its
-- bank and program, then the voice itself (edits and all); and what its file had that is not
-- understood (synth.kept: a change of synth ends some of it)
local function voice_state(tg)
  local own, schema = {}, perffile.schemas[cores.of(tg)]
  for path in pairs(schema.mine) do own[path] = S.get(tg, path) end
  own.bank, own.voice = nil, nil
  return { tg = tg, synth = S.synth(tg), own = own, bank = S.get(tg, "bank"), voice = S.get(tg, "voice"),
           copy = S.voice_copy(tg), kept = util.copy((S.kept(tg))) }
end
local function set_voice_state(v)
  local tg = v.tg
  if S.synth(tg) ~= v.synth then
    local ok, why = S.play_synth(tg, v.synth)
    if not ok then return refused(why) end
    for path, x in pairs(v.own) do S.set(tg, path, x) end
  end
  S.set(tg, "bank", v.bank)
  S.set(tg, "voice", v.voice)
  S.voice_paste(tg, v.copy)
  S.keep(tg, util.copy(v.kept), select(2, S.kept(tg)))
  midi.send_program(tg)
end
local function set_voice_states(list)
  for _, v in ipairs(list) do set_voice_state(v) end
  flush()
end

-- The undo of a change of the voices of TGs first to last (a program, a
-- bank, Randomize): note_whole's arguments
local function voices_undo(first, last)
  last = last or first
  return ("voices %d-%d"):format(first, last), function()
    local list = {}
    for tg = first, last do list[#list + 1] = voice_state(tg) end
    return list
  end, set_voice_states
end

-- A performance loaded is undone with a checkpoint, and where the performance was (Save goes
-- on writing to its file once the load is undone). It is taken by the load's own job, as it
-- begins: all of it is then of one moment, before the scripts, the TGs past this Pi's count or
-- anything else is the new performance's, whatever was loaded or changed while it waited.
-- (And the whole takes too long for a key's event)
local function whole_now(cp)
  checkpoint = checkpoint or require "checkpoint"
  local now = checkpoint.take { step = jobs.pause("checkpoint") }
  now.where = perfs.where()
  for k, v in pairs(now) do cp[k] = v end
end
local function apply_whole(cp, now)
  local asked = pushed
  applying(function(done, before) return checkpoint.restore(cp, done, before) end, function()
    whole_now(now)
    return asked                        -- (what was changed since goes too)
  end)
end

-- Loads a performance (ask: as applying's), as a step to undo: noted as it begins, after what
-- was changed while it waited, and only if it does
local function load_step(ask)
  local path, t = M.path(), sched.now()
  local step
  applying(ask, function()
    if joins(path, "performance", t) then return end
    local cp = {}
    whole_now(cp)
    step = { path = path, t = t, kind = "performance", before = cp, apply = apply_whole,
             capture = function() return {} end }       -- (filled in by apply_whole)
    push(step)
  end, function(ok)
    if ok then return clear_redo() end
    for i = #undo, 1, -1 do             -- (nothing changed)
      if undo[i] == step then table.remove(undo, i) end
    end
  end)
end

local function move(from, to, what)
  if loads > 0 then return nil, "menu: a performance is loading" end
  local step = table.remove(from)
  if not step then return nil, "menu: nothing to " .. what end
  if step.capture then          -- (the state it replaces: what the move back applies)
    local now = step.capture()
    step.apply(step.before, now)
    step.before = now
  else
    step.apply(step.before)
    step.before, step.after = step.after, step.before
  end
  step.t = 0                    -- (no step joins it)
  to[#to + 1] = step
  if step.path:sub(1, 1) == "/" then M.go(step.path) end        -- (to see what changed)
  return true
end

-- Undoes the last change made through the menus (and shows its item)
function M.undo() return move(undo, redo, "undo") end
-- Makes it again
function M.redo() return move(redo, undo, "redo") end
-- The steps that can be undone, and redone
function M.undo_count() return #undo, #redo end
function M.undo_clear()
  for k in pairs(undo) do undo[k] = nil end
  for k in pairs(redo) do redo[k] = nil end
end

-- What every item that edits a value does with an event: steps the value
-- (p: { min, max, step }) on down and up and writes it with set(value)
-- (undo, or p.undo, if set: fn() -> note_whole's arguments, for a change of
-- more than the value), and does the press-and-turn events (shortcut).
-- Returns the value to show, or nil if there is nothing more to do.
local function edit(event, p, value, set, undo)
  if event == StepDown or event == StepUp then
    local u = note(undo or p.undo, value, set)
    value = step(value, p, event)
    set(value)
    noted(u, value)
    return value
  elseif Redraw[event] then
    return value
  elseif is_shortcut(event) then
    shortcut(event)
  end
  return nil
end

-- What an item edits, read by its handler and by a view (M.value_at,
-- M.value) alike, so that the two cannot differ: a source,
--   { get = fn(r, it, up, tg) -> r: fills record r (below) for item it,
--           in a list whose own parameter is up (a part's list: which
--           operator, say), of TG tg; nil if it has no value there,
--     set = fn(it, up, tg) -> fn(v): its setter (an edit's: undo calls it
--           with the value before),
--     undo = fn(it, up, tg) -> as p.undo (edit), or nil: a change of more than
--           the value,
--     choices = fn(it, up, tg) -> names to choose from (M.choices), for an
--           item whose values are not its steps' names (a voice of the bank,
--           a performance), or nil,
--     tg = true if it has a value only in a TG's menus,
--   and for its screen (value_handler; each fn(it, up, tg)):
--     path = fn -> its target's path (targets.lua) and where that is
--           ("TG1 OP2"), for MIDI learn (nil: not a target) }
-- A source may have only choices and a get for its text (an item with a
-- screen of its own: the performances). An item's source is it.source
-- (value_item's), Target if it names one (it.path), else
-- Values[it.handler]; one with none shows no value.
local Values = setmetatable({}, { __mode = "k" })     -- (weak: menu.build makes some at each rebuild)
-- What an item's own screen asks, as the display does, in place of the value a view shows:
-- [handler] = fn(it, tg) -> the question ("Delete Main? No"), or nil while there is none
local Asks = {}
local Target                    -- (below)
local function source_of(it)
  return it.source or it.path and Target or Values[it.handler]
end

-- The item shown, its list's parameter and its TG: what a source is given
local function shown_where()
  return at(s.parent, s.item), s.depth > 0 and s.stack[s.depth - 1].parameter or nil, this_tg()
end

-- An item's screen through its source V (above): the value edited; the
-- part (an operator) or TG (else its menu) and the item's name (or what its wave calls
-- it: p.label), and its target for MIDI learn
local now_record = {}
local function show_value(event, V)
  local it, up, tg = shown_where()
  if event == StepDown or event == StepUp then
    S.settle(tg)                        -- (a step from the setting, not as a route moves it)
  end
  local r = V.get(now_record, it, up, tg)
  if not r then                         -- (a path that is no target)
    if Redraw[event] then screen(parent_name(), it.name, "?", false, false) end
    return
  end
  local label = r.p.label or it.name
  if V.path then
    local path, where = V.path(it, up, tg)
    learn.target { path = path, name = where ~= "" and where .. " " .. label or label }
  end
  -- (its setter is made only for a step: not for each redraw)
  local set = (event == StepDown or event == StepUp) and V.set(it, up, tg) or nil
  if not edit(event, r.p, r.value, set, set and V.undo and V.undo(it, up, tg)) then return end
  if set then
    r = V.get(now_record, it, up, tg)   -- (as it was taken)
    label = r.p.label or it.name
  end
  local part = part_menu()
  local header = part and part.part:format(up) or tg and "TG" .. tg or parent_name()
  if it.alone then header, label = it.name, "" end
  local v, p = r.value, r.p
  local number = type(v) == "number"
  screen(header, label, r.text, number and v > p.min, number and v < p.max)
end

-- The handler of the items with source V (it is their Values[] source)
local function value_handler(V)
  local function handler(event) show_value(event, V) end
  Values[handler] = V
  return handler
end

---------------------------------------------------------------------------
-- The targets (targets.lua) the items edit (it.path), bound once each and
-- kept by path, so that a redraw makes nothing:
--   { t = the target, path, tg (all.: 1), p = its range (layout.range_of),
--     get = its part's other parameters (an operator's), set = fn(v), undo = a source's }

-- A setting that changes another when it is set (synth.lua holds that one to the range it leaves)
local Moves = { ["note_filter.every"] = "note_filter.offset" }

-- "all.", every TG's (first to last), undone as a whole state (each TG's value before is
-- its own); and one of Moves', with the other
local function undo_all(t, first, last)
  local other = Moves[t.name]
  local function capture()
    local values = {}
    for tg = first, last or s.tgs do
      S.settle(tg, t.name)              -- (a route's: its setting)
      values[tg] = { t.get(tg), other and S.get(tg, other) }
    end
    return values
  end
  local function apply(values)
    for tg, v in pairs(values) do
      if v[1] ~= nil then t.set(tg, v[1]) end
      if other then S.set(tg, other, v[2]) end
    end
    flush()
  end
  return function() return t.path, capture, apply end
end

-- A voice parameter that sets others too (synth.voice_part): the part of the voice
-- they are in is put back (the rest of the voice as it is; the notes play on)
local function undo_part(tg, part)
  local function capture() return S.voice_copy(tg) end
  local function apply(was)
    S.voice_paste(tg, was, part)
    flush()
  end
  return function() return "voice part", capture, apply end
end

local bound = {}                -- [path] = the target bound, or false
local function bind(path)
  if bound[path] ~= nil then return bound[path] end
  bound[path] = false
  local t, why = targets.find(path)
  local p = t and D.range_of(t)
  if not p then
    log.warn("%s", why or path .. ": not a value the menus can step")
    return false
  end
  local all = t.tg == "all"
  local e = { t = t, path = path, tg = all and 1 or t.tg, p = p }
  if t.part then e.get = D.part_getter(e.tg, t.part.prefix) end
  local part = t.kind == "voice" and t.core.functions.voice_part((t.name:gsub("^voice%.", "")))
  if t.name == "synth" then             -- (its voice there too: what another step plays on that synth takes its place)
    e.undo = function() return voices_undo(e.tg, all and s.tgs or e.tg) end
  elseif all then e.undo = undo_all(t, 1)
  elseif Moves[t.name] then e.undo = undo_all(t, e.tg, e.tg)
  elseif part then e.undo = undo_part(e.tg, part) end
  function e.set(v)
    local x, ok, err = D.from_number(e.p, v), nil, nil
    for tg = e.tg or 1, all and s.tgs or e.tg or 1 do
      if not all or targets.at(t, tg) then ok, err = t.set(tg, x) end       -- (or its synth has none)
    end
    if not ok then refused(err) end
    flush()
  end
  bound[path] = e
  return e
end

-- The target of an item: {tg} of its path the TG, any other name its
-- list's parameter; nil if it has none there (kept by path and those:
-- places)
local places = {}
local function target_of(it, up, tg)
  local path = it.path
  if not path:find("{", 1, true) then return bind(path) or nil end
  if not tg then return nil end
  local by_up = places[path] or {}
  places[path] = by_up
  local by_tg = by_up[up or 0] or {}
  by_up[up or 0] = by_tg
  if by_tg[tg] == nil then
    by_tg[tg] = bind((path:gsub("{(%w+)}", function(k) return k == "tg" and tg or up end)))
  end
  return by_tg[tg] or nil
end

-- r: the value of target e, now
local function read(r, e)
  local v = e.t.get(e.tg)
  if v == nil then return nil end
  r.get = e.get
  r.p, r.value, r.text = D.shown(e.p, e.t, e.tg, v, e.get)
  return r
end

-- Where a target is, as a message says it: "TG1", "TG1 OP2", "Reverb", "All", ""
local function where_of(e)
  local t = e.t
  if t.kind == "effect" then return fx.label(t.effect) end
  if t.kind == "venue" then return "Venue EQ" end
  if t.tg == "all" then return "All" end
  return (e.tg and "TG" .. e.tg or "") .. (t.part and " " .. t.part.label or "")
end

Target = {
  get = function(r, it, up, tg)
    local e = target_of(it, up, tg)
    return e and read(r, e)
  end,
  set = function(it, up, tg) return target_of(it, up, tg).set end,
  undo = function(it, up, tg) return target_of(it, up, tg).undo end,
  path = function(it, up, tg)
    local e = target_of(it, up, tg)
    return e.path, where_of(e)
  end,
}

---------------------------------------------------------------------------
-- Handlers: handler(event)

local H = {}
M.handlers = H

-- An item passed over: a TG's menu, for a TG not in use, or a group of
-- them (Tone's: first, its first TG)
local function unused(menu, i)
  local it = at(menu, i)
  return it ~= nil and (type(it.menu) == "table" and it.menu.of_tg and it.param > s.tgs
                        or it.first ~= nil and it.first > s.tgs)
end

function H.menu(event)
  if event == Update then
    -- nothing
  elseif event == Select then           -- push the submenu
    local chosen = at(s.current, s.selection)
    if chosen and chosen.menu and chosen.menu.fill then chosen.menu.fill(chosen.menu) end
    if chosen and chosen.handler == H.menu and not at(chosen.menu or {}, 1) then
      return                    -- (a script's submenu with no items)
    end
    local d = s.depth
    s.stack[d] = { parent = s.parent, menu = s.current, item = s.item,
             selection = s.selection, parameter = s.parameter }
    s.depth = d + 1
    s.parent = s.current
    local it = at(s.current, s.selection)
    s.parameter = it.param or 0
    s.current = it.menu and it.menu.of_tg and tg_menu(it.param) or it.menu
    s.item = s.selection
    s.selection = 1
  elseif event == StepDown then
    local menu = s.current
    if s.selection == 1 then
      if menu.wrap then s.selection = #menu end -- wrap around
    else
      s.selection = s.selection - 1
    end
    while s.selection > 1 and unused(menu, s.selection) do
      s.selection = s.selection - 1
    end
  elseif event == StepUp then
    local menu = s.current
    local was = s.selection
    s.selection = s.selection + 1
    if not at(menu, s.selection) then
      s.selection = menu.wrap and 1 or s.selection - 1
    end
    while at(menu, s.selection + 1) and unused(menu, s.selection) do
      s.selection = s.selection + 1
    end
    if unused(menu, s.selection) then   -- (none in use after it: as it was, or round)
      s.selection = menu.wrap and 1 or was
    end
  else
    return
  end

  if s.current then
    learn.hidden()                      -- a list: nothing to learn
    learn.disarm()
    local wrap = s.current.wrap
    local it = at(s.current, s.selection)
    -- an item may show more on line 1 while it is chosen (detail())
    screen(item_name(), it.detail and it.detail() or "", it.name,
      s.selection > 1 or wrap,
      at(s.current, s.selection + 1) ~= nil or wrap)
  else
    learn.hidden()                      -- (a parameter's handler says it is shown)
    handle(Update)              -- a parameter: show it
  end
end

-- The macros by their names now
function H.macros_fill(m)
  for n, it in ipairs(m) do
    local _, name = modmatrix.macro(n)
    it.name = name ~= "" and name or "Macro " .. n
  end
end

-- An item that edits a target (its path)
function H.target(event) show_value(event, Target) end

-- Runs fn(...) as owner, a script (menu items run as the script that
-- made them): its results, or its error raised again (with the traceback)
local function owned(ok, ...)
  if not ok then error((...), 0) end
  return ...
end
local function as_owner(owner, fn, ...) return owned(hooks.as(owner, fn, ...)) end

-- An item that edits a target (targets.lua), for scripts:
--   menu.target_item("Cutoff", "tg{tg}.cutoff")
-- ({tg}: the TG whose menu it is in; menu/layout.lua), stepped and shown as
-- the menus' own (layout.Looks), learnt and undone as they are
function M.target_item(name, path)
  return { name = name, path = path, handler = H.target }
end

-- An item for scripts that edits a Lua value (see the menu.build hook):
--   menu.value_item { name = "Transpose", get = fn(), set = fn(v),
--                     min = -24, max = 24, step = 1, default = v,
--                     format = fn(v) }
-- get, set and format run as the script that made the item
-- (hooks.current), so the tasks and curves set starts are the script's,
-- and go when it is unloaded, and an error is the script's.
function M.value_item(spec)
  local format = spec.format or tostring
  local p = { min = spec.min or 0, max = spec.max or 127, step = spec.step or 1,
              default = spec.default, format = format }
  local owner = hooks.owner_now()
  local function set(v) as_owner(owner, spec.set, v) end
  set_owner[set] = owner
  local function read()
    local v = spec.get()
    return v, tostring(format(v))
  end
  local source = {
    get = function(r)
      r.p = p
      r.value, r.text = as_owner(owner, read)
      return r
    end,
    set = function() return set end,
  }
  return { name = spec.name, source = source, handler = value_handler(source) }
end

-- An item for scripts that does something on Select:
--   menu.command_item { name = "Store", run = fn(), format = fn() }
-- The line shows format() (again after run). run runs as the script that
-- made the item, as value_item's set does.
function M.command_item(spec)
  local format = spec.format or function() return "" end
  local owner = hooks.owner_now()
  return { name = spec.name, handler = function(event)
    if event == Select then
      as_owner(owner, spec.run)
    elseif not Redraw[event] then
      return
    end
    screen(parent_name(), item_name(), as_owner(owner, format), false, false)
  end }
end

-- A submenu for scripts: menu.submenu_item("Arpeggio", { item, ... })
function M.submenu_item(name, items)
  return { name = name, handler = H.menu, menu = items, param = 0 }
end

-- An item that edits a setting of a script (cfg: performance.script_settings), by its row: a number
-- in its range, a choice by its names, a switch On or Off; label, step and format are the row's own
function M.setting_item(cfg, key)
  local row = assert(scriptdata.row(cfg, key))
  local kind, choices = row[2], row.choices
  assert(kind ~= "data" and kind ~= "string", key .. ": not for a menu item")
  if kind == "bool" then choices = { false, true } elseif kind == "channel" then choices = channels.All end
  local function shown(v)
    if row.format then return row.format(v) end
    if kind == "bool" then return v and "On" or "Off" end
    return tostring(v)
  end
  return M.value_item {
    name = row.label or (key:gsub("_", " "):gsub("^%l", string.upper)),
    min = choices and 1 or row.min, max = choices and #choices or row.max, step = row.step,
    format = function(n) if choices then n = choices[n] end return shown(n) end,
    get = function()
      if not choices then return cfg[key] end
      for i, c in ipairs(choices) do if c == cfg[key] then return i end end
      return 1
    end,
    set = function(n)
      if choices then n = choices[n] end
      assert(scriptdata.put(cfg, key, n))
    end,
  }
end

-- A submenu of all of them, in the rows' order (but the data and texts)
function M.settings(name, cfg)
  local items = {}
  for _, row in ipairs(assert(scriptdata.rows(cfg))) do
    if row[2] ~= "data" and row[2] ~= "string" then items[#items + 1] = M.setting_item(cfg, row[1]) end
  end
  return M.submenu_item(name, items)
end

local function pad3(n) return ("%03d"):format(n) end

-- The banks (voice or performance) for a list to choose from (M.choices):
-- their names ("001 name") and their numbers, ids
local function pick_banks(names_of, ids)
  local names = {}
  for i, b in ipairs(ids) do names[i] = pad3(b) .. " " .. names_of(b) end
  return names, ids
end
-- The numbers from 1 to last that are valid
local function valid_to(last, valid)
  local ids = {}
  for b = 1, last do if valid(b) then ids[#ids + 1] = b end end
  return ids
end
-- The voices of a bank, as pick_banks' (a number that has none is left out)
local function voices_of(tg, bank)
  local names, ids = {}, {}
  for v = 1, cores.of(tg).PerBank do
    local name = S.bank_voice_name(bank, v, tg)
    if name ~= "" then names[#names + 1], ids[#ids + 1] = pad3(v) .. " " .. name, v end
  end
  return names, ids
end

-- A TG's voice bank: stepped through the banks loaded; one not loaded is
-- not set (valid). The TG's voice of the same number in it loads, as a
-- bank select and program change (sent out too: midi.send_program) do.
local function set_bank(tg, bank)
  tg_set(tg, "bank", bank)
  tg_set(tg, "voice", S.get(tg, "voice"))
  midi.send_program(tg)
end
local bank_ps = {}              -- [a synth core] = its p
local function bank_p(tg)
  local c = cores.of(tg)
  bank_ps[c] = bank_ps[c] or { min = 1, max = c.MaxBank, step = 1, next = c.functions.bank_next,
    undo = function() return voices_undo(this_tg()) end, valid = c.functions.bank_valid }
  return bank_ps[c]
end
local Bank = {
  tg = true,
  get = function(r, _, _, tg)
    local v = S.get(tg, "bank")
    r.p, r.value, r.text = bank_p(tg), v, v .. "=" .. S.bank_name(v, tg)
    return r
  end,
  set = function(_, _, tg) return function(v) set_bank(tg, v) end end,
  choices = function(_, _, tg)
    local names, ids = pick_banks(cores.of(tg).functions.bank_name, S.bank_numbers(tg))
    return { names = names, ids = ids, current = place(ids, S.get(tg, "bank")),
             choose = function(k) M.set_value(ids[k]) end }
  end,
  path = function(_, _, tg) return ("tg%d.bank"):format(tg), "TG" .. tg end,
}
H.voice_bank = value_handler(Bank)

-- Voice up or down in a TG, into the next bank at the ends, skipping empty
-- voices by their names (only the one stepped to is loaded). One pass round
-- the banks at most: if all are empty, it stops where it started.
local function step_program(tg, up)
  local bank0, value0 = S.get(tg, "bank"), S.get(tg, "voice")
  local core = cores.of(tg)
  local bank, value, tries = bank0, value0, 0
  repeat
    value = value + (up and 1 or -1)
    if value < 1 or value > core.PerBank then
      value = up and 1 or core.PerBank
      bank = S.bank_next(bank, up, tg)
    end
    tries = tries + 1
  until not D.of(core).EmptyVoices[S.bank_voice_name(bank, value, tg)]
        or (value == value0 and bank == bank0)
        or tries > (core.MaxBank + 1) * core.PerBank
  if bank ~= bank0 then tg_set(tg, "bank", bank) end
  tg_set(tg, "voice", value)
  return value
end

-- (the step changes the TG's voice, and its bank at the ends: a view
-- shows the voice by name, and sets no number)
local program_ps = {}           -- [tg] = its p (made once: a redraw makes nothing)
function H.program(event)
  local tg = this_tg()
  local p = program_ps[tg]
  if not p or p.max ~= cores.of(tg).PerBank then
    p = { min = 1, max = cores.of(tg).PerBank, undo = function() return voices_undo(tg) end,
          next = function(_, up) return step_program(tg, up) end,
          send = function() midi.send_program(tg) end }       -- (the setter: next set it)
    program_ps[tg] = p
  end
  local value = edit(event, p, S.get(tg, "voice"), p.send)
  if not value then return end

  local bank = S.get(tg, "bank")
  local left = pad3(bank) .. ":" .. pad3(value)
  local label = "TG" .. tg
  local pad = 0
  local columns = display.columns()
  if columns > #left + #label then pad = columns - (#left + #label) end
  -- (Up always has its arrow: it crosses into the next bank. Down does too
  -- at the first voice, but its arrow shows only above it, so that the
  -- first voice of a bank can be seen to be the first.)
  screen(left .. string.rep(" ", pad) .. label, "", S.voice_name(tg), value > 1, true)
end
Values[H.program] = {
  tg = true,
  get = function(r, _, _, tg)
    r.text = pad3(S.get(tg, "bank")) .. ":" .. pad3(S.get(tg, "voice")) .. " " .. S.voice_name(tg)
    return r
  end,
  choices = function(_, _, tg)
    local names, ids = voices_of(tg, S.get(tg, "bank"))
    return { names = names, ids = ids, current = place(ids, S.get(tg, "voice")),
      choose = function(k)
        local u = note_whole(voices_undo(tg))
        tg_set(tg, "voice", ids[k])
        midi.send_program(tg)
        noted(u)
        redraw()
      end }
  end,
}

-- Asks for a performance's save, delete or export, and shows how it went once
-- it is done (it takes some passes): word and name (nil: the file's), or "Error"
-- and why. ask(done) asks for it (performance.lua's requests)
local function show_done(title, word, name, ask)
  local asked, refused
  local function done(ok, why)
    handle(Update)              -- (what it changed: a name, the list)
    M.message(title, ok and word or "Error",
              ok and (why or name or asked:match("[^/]*$")) or tostring(why))
  end
  asked, refused = ask(done)
  if not asked then done(nil, refused) end
end

-- Overwrite ("overwrite") or save as the default ("default"), then back in
-- the list: the performance's name is shown once it is saved (the Save menu
-- shows it on Overwrite too). "export": the patch editor's JSON, in
-- SD:/export (performance.export_current)
function H.save(event)
  if event ~= Update then return end
  local title, what = item_name(), s.parameter
  handle(Back)
  if what == "export" then
    show_done(title, "Exported", nil, perfs.export_current)
    return
  end
  local default = what == "default"
  show_done(title, "Saved", default and perffile.DefaultName or perfs.name(),
            function(done) return perfs.save_as(default, done) end)
end

M.Acts = { [H.save] = true }

local function select_to_load()
  return config.get("performance.select_to_load")
end

-- The next valid performance (or bank) up or down, wrapping around (both
-- count from 1); where it started if there is none (an empty bank: last
-- 0; a start outside 1..last)
local function next_valid(value, start, last, up, valid)
  for _ = 1, last do
    if not up then
      if value <= 1 then value = last else value = value - 1 end
    else
      if value >= last then value = 1 else value = value + 1 end
    end
    if valid(value) or value == start then return value end
  end
  return start
end

-- The performance bank the menus show follows the bank listed
-- (perfs.bank(): the one chosen, by the menus or by MIDI) when that
-- changes; else it is the one last stepped to
local function perf_bank()
  local listed = perfs.bank()
  if listed ~= s.seen_perf_bank then
    s.seen_perf_bank = listed
    s.selected_perf_bank = listed
  end
  return s.selected_perf_bank
end

-- The bank listed, and its first performance loaded (not if list_only:
-- select_to_load, the performance chosen from the list loads)
local function change_perf_bank(bank, list_only)
  s.selected_perf_bank = bank
  s.selected_perf = 1           -- (what the bank change loads; not the old bank's place)
  perfs.choose_bank(bank)
  flush()
  if not list_only then load_step(perfs.first) end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id)
  load_step(function(done, before) return perfs.select(id, done, before) end)
end

-- The performance menu (H.performance) in three parts: browsing (and
-- loading, or asking to delete), confirming a delete, and drawing the
-- performance value. The first two return false when the event is not
-- theirs or the screen is already drawn; browsing returns the value too.
local function perf_browse(event, value)
  local to_load = select_to_load()
  if Redraw[event] then
    -- nothing
  elseif event == StepDown or event == StepUp then
    value = next_valid(value, value, perfs.last(), event == StepUp, perfs.valid)
    s.selected_perf = value
    if not to_load and s.parameter == "load" then
      load_perf(value)
    end
  elseif is_shortcut(event) then
    local bank = perf_bank()
    change_perf_bank(next_valid(bank, bank, perfs.last_bank(),
              event == PressAndStepUp, perfs.bank_valid), to_load)
  elseif event == Select then
    if s.parameter == "load" then
      if to_load then load_perf(value) end
    elseif s.parameter == "delete" and perfs.valid(value) then
      s.delete_mode = true
      s.delete_bank = perfs.bank()      -- (a bank select meanwhile: not deleted)
      s.confirm_delete = false
    end
  else
    return false
  end
  return true, value
end

local function perf_confirm_delete(event, value)
  if Redraw[event] then
    -- nothing
  elseif event == StepDown or event == StepUp then
    s.confirm_delete = event == StepUp
  elseif event == Select then
    s.delete_mode = false
    if s.confirm_delete then
      show_done("", "Delete", "Completed",
                function(done) return perfs.delete(value, s.delete_bank, done) end)
    end
  else
    return false
  end
  return true
end

local function perf_show(value)
  if s.delete_mode then
    screen("", "Delete?", s.confirm_delete and "Yes" or "No", false, false)
    return
  end
  local label = pad3(perfs.bank()) .. ":" .. pad3(value)
  if select_to_load() and value == perfs.current() and perfs.bank() == perfs.loaded_bank() then
    label = label .. " [L]"
  end
  screen(item_name(), label, perfs.name(value), true, true)
end

function H.performance(event)
  if not perfs.valid(s.selected_perf) then
    -- a bank change left the selection out of step
    s.selected_perf = perfs.wanted()
    s.delete_mode = false       -- (it asked about another)
  end
  -- a redraw starts again from the performance loaded, or asked for (not a
  -- parameter's redraw: a knob turned while browsing, or asked to delete)
  if event == Update then
    s.delete_mode = false
    s.selected_perf = perfs.wanted()
  end
  if not perfs.valid(s.selected_perf) then      -- (the number is another bank's: this one's first)
    s.selected_perf = next_valid(0, perfs.last() + 1, perfs.last(), true, perfs.valid)
    if not perfs.valid(s.selected_perf) then s.selected_perf = perfs.wanted() end
  end
  local value = s.selected_perf
  local handled
  if s.delete_mode then
    handled = perf_confirm_delete(event, value)
  else
    handled, value = perf_browse(event, value)
  end
  if handled then perf_show(value) end
end

function H.perf_bank(event)
  local to_load = select_to_load()
  local last = perfs.last_bank()
  local value = perf_bank()
  local start = value

  if event == Update then
    -- nothing
  elseif event == StepDown or event == StepUp then
    value = next_valid(value, start, last, event == StepUp, perfs.bank_valid)
    s.selected_perf_bank = value
    if not to_load then
      change_perf_bank(value)
    end
  elseif event == Select then
    if to_load then change_perf_bank(value) end
  else
    return
  end

  local label = pad3(value)
  if to_load and value == perfs.chosen_bank() then
    label = label .. " [L]"
  end
  screen(item_name(), label, perfs.bank_name(value), true, true)
end

-- The performance items' sources: the text a view shows (the performance
-- or bank chosen while its screen is shown, else the one loaded), and
-- the lists to choose from
local function own_screen(it) return not s.current and at(s.parent, s.item) == it end
Asks[H.performance] = function()
  if s.delete_mode then
    return ("Delete %s? %s"):format(perfs.name(s.selected_perf), s.confirm_delete and "Yes" or "No")
  end
end
Values[H.performance] = {
  get = function(r, it)
    if own_screen(it) then
      r.text = pad3(perfs.bank()) .. ":" .. pad3(s.selected_perf) .. " " .. perfs.name(s.selected_perf)
    else
      r.text = pad3(perfs.loaded_bank()) .. ":" .. pad3(perfs.current()) .. " " .. perfs.name()
    end
    return r
  end,
  choices = function(it)
    if s.delete_mode then return nil end
    local names, ids = pick_banks(perfs.name, valid_to(perfs.last(), perfs.valid))
    local bank = perfs.bank()
    return { names = names, current = place(ids, s.selected_perf),
      choose = function(k)
        -- (a bank select since the list was made: its numbers are another bank's)
        if perfs.bank() ~= bank then return redraw(Update) end
        s.selected_perf = ids[k]
        if it.param == "load" then load_perf(ids[k]) end
        redraw()
      end }
  end,
}
Values[H.perf_bank] = {
  get = function(r)
    local bank = perf_bank()
    r.text = pad3(bank) .. " " .. perfs.bank_name(bank)
    return r
  end,
  choices = function()
    local names, ids = pick_banks(perfs.bank_name, valid_to(perfs.last_bank(), perfs.bank_valid))
    return { names = names, current = place(ids, perf_bank()),
      choose = function(k)
        change_perf_bank(ids[k])
        redraw(Update)
      end }
  end,
}

-- A short message over the menus for ms (default M.MessageTime): they go on
-- underneath, and show as they are then
function M.message(menu, param, value, ms, passive)
  message = { menu, param, value, time = sched.now() + (ms or M.MessageTime) * 1000, passive = passive }
  display.over(menu, param, value)
  shown_again()
end

function M.dismiss()
  if not message then return false end
  message = nil
  display.over()
  shown_again()
  return true
end

function M.message_text()
  if message then return message[1], message[2], message[3] end
end

-- A value an edit from outside moved (a CC, SysEx), shown as M.message
-- does, but not while the user is at the keys (M.EditQuiet ms after one),
-- and a key does not end only it: it acts as well. (A stream of CCs, a
-- DAW's automation, made every key end the message and do no more: the
-- menus could not be moved while it ran.)
local keys_until = 0
local function edit_message(menu, param, value)
  if sched.now() < keys_until then return end
  M.message(menu, param, value, nil, not message or message.passive)
end

-- The welcome (M.welcome). The input hook stays until an input comes
-- M.WelcomeQuiet ms after the last one it used up.
local quiet_until = 0           -- (sched.now's time)

-- Someone sees the welcome: on the display, or in a view of the menus on
-- the HDMI screen (menuview.views; looked at only if it is loaded: the
-- menus do not load the screen's code)
local function welcome_seen()
  local view = package.loaded.menuview
  return config.get("display.type") ~= "none" or (type(view) == "table" and view.views > 0)
end

local function end_welcome()
  display.welcome(nil)
  shown_again()
end

local function welcome_input()
  local now = sched.now()
  if display.welcome_lines() then
    local seen = welcome_seen()
    end_welcome()
    if not seen then
      hooks.off("ui.input", welcome_input)
      return false
    end
  elseif now >= quiet_until then
    hooks.off("ui.input", welcome_input)
    return false
  end
  quiet_until = now + M.WelcomeQuiet * 1000
  return true
end

function M.welcome(text)
  if not text or text == "" then
    if display.welcome_lines() then end_welcome() end
    if sched.now() >= quiet_until then hooks.off("ui.input", welcome_input) end
    return true
  end
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  display.welcome(lines)
  -- (before a script's ui.input hook, which does not see what it uses up;
  -- after the screen's wake, screenui's at -2000, which only watches)
  hooks.on("ui.input", welcome_input, { name = "menu.welcome", owner = false, order = -1000 })
  shown_again()
  return true
end

-- The display.welcome setting's welcome, at the start. One line only: the
-- Pi's IP address goes under it when the network comes up (the net.up
-- hook, M.start); with a "\n" the text is all the user's
local welcome_text = nil
local function welcome_setting(text)
  welcome_text = text
  M.welcome(text)
end

-- The network came up (or back): its address under the setting's one-line
-- welcome while that shows; with no welcome, a message for a moment
local function net_up(ip, host)
  local w = display.welcome_lines()
  if not w then
    M.message(host, ip, "")
  elseif #w == 1 and w[1] == welcome_text then
    display.welcome({ w[1], ip })
    shown_again()
  end
end

-- If there were problems (fault.problems): how many, and the first (often
-- the cause of the rest), for M.ProblemTime. main.lua's boot shows them
-- once the start-up performance plays; the menu's Problems lists them. They
-- matter more than the welcome: it ends.
function M.show_problems()
  local first = fault.problems[1]
  if not first then return end
  M.welcome(nil)
  local n = fault.problem_count
  M.message(n == 1 and "1 problem" or n .. " problems", first.where, first.text, M.ProblemTime)
end

-- A value an edit from outside moved, shown for a moment (edit_message)
-- unless it is on the screen (redrawn there)
local shown_edit = {}
local labels_of                 -- (below)
local function show_edit(path)
  local on = learn.shown()
  if on and on.path == path then return end
  local e = bind(path)
  local r = e and read(shown_edit, e)
  if not r then return end
  local where, label = where_of(e), r.p.label or labels_of(e.t.core)[e.t.name] or e.p.name or e.t.name
  if where == "" then where, label = label, "" end
  edit_message(where, label, r.text)
end

-- A voice parameter that SysEx (an editor) changed (display.show_midi_edits)
local function show_voice_edit(tg, offset)
  local path = S.voice_path(offset, tg)
  if path then show_edit(("tg%d.%s"):format(tg, path)) end      -- (else the name, say)
end

-- A value a CC moved (targets.moved: the CC map, MIDI learn;
-- display.show_cc_edits): kept here, and shown by M.tick (a knob sends many
-- a second: one screen a pass)
local cc_edit = nil             -- { t, tg }
local function show_cc_edit()
  local t, tg = cc_edit[1], cc_edit[2]
  cc_edit = nil
  if tg == "all" then tg = 1 end
  show_edit(type(tg) == "number" and ("tg%d.%s"):format(tg, t.name) or t.path)
end

local items_to_choose           -- (below)
-- The library, text entry, note limits, unison, another performance's TGs: modules of their own (lua/menu/)
do
  local E = {
    s = s, screen = screen, item_name = item_name, tg = this_tg, shortcut = shortcut,
    Values = Values, Asks = Asks,
    value_handler = value_handler,
    handle = function(event) return handle(event) end,
    flush = function() return flush() end,
    note_value = note_value, noted = noted, note_whole = note_whole, refused = refused, applying = applying,
    voices_undo = voices_undo, item = function() return (shown_where()) end,
    items_to_choose = function() return items_to_choose() end,
    show_done = show_done, place = place, pick_banks = pick_banks, valid_to = valid_to,
    next_valid = next_valid, redraw = redraw, is_redraw = function(event) return Redraw[event] end, voice_state = voice_state, set_voice_state = set_voice_state,
    menu = M,
  }
  for _, name in ipairs { "menu.library", "menu.text", "menu.notes", "menu.unison", "menu.take" } do
    require(name).install(H, E)
  end
end

-- A source of an item that steps through names (a TG's, unless not_tg):
-- names_of(param) the names, get(tg, param) the value now, set(tg, param,
-- value) to change it, label(i, value) what to show (i: its place in
-- names, 0 if it is not one of them: a file's or a script's, shown as it is
-- until stepped off, and back when that is undone). Its number is i.
local function names_source(names_of, get, set, label, not_tg)
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p, set at each read
  return {
    tg = not not_tg,
    get = function(r, it, _, tg)
      local names, value = names_of(it.param), get(tg, it.param)
      local i = place(names, value)
      local p = ps[it]
      if not p then
        p = { step = 1 }
        p.format = function(k) return label(k, k == 0 and p.value or p.names[k]) end
        ps[it] = p
      end
      p.min, p.max, p.names, p.value = i == 0 and 0 or 1, #names, names, value
      p.names_key = i == 0 and value or names           -- (kind_of: its names changed)
      r.p, r.value, r.text = p, i, label(i, value)
      return r
    end,
    set = function(it, _, tg)
      local param = it.param
      local names, was = names_of(param), get(tg, param)
      return function(i)
        if i >= 1 then
          set(tg, param, names[i])
        elseif place(names, get(tg, param)) ~= 0 then
          set(tg, param, was)           -- (undone: the value not one of them, back)
        end
      end
    end,
  }
end

-- The MIDI devices registered so far (events.devices: those plugged in
-- since boot; never taken away), as lists to choose from: "" (none, or
-- any), then each but the menus' own ("ui"); outputs: not a PC keyboard
-- or a game controller either. Made again only when a device is added.
local devices = { seen = -1 }
local function device_names(outputs)
  if devices.seen < 0 or native.md_ev_device_name(devices.seen)[0] ~= 0 then
    local all = events.devices()
    devices = { seen = #all, [false] = { "" }, [true] = { "" } }
    for _, name in ipairs(all) do
      if name ~= "ui" then
        table.insert(devices[false], name)
        if not name:match("^ukbd") and not name:match("^upad") then table.insert(devices[true], name) end
      end
    end
  end
  return devices[outputs]
end

-- The MIDI inputs the TG plays from (midi.tg_device): Any, or one device;
-- a list set otherwise (a file, a script) shows as it is until stepped off
H.device = value_handler(names_source(function() return device_names(false) end,
  function(tg) return midi.tg_device_text(tg) end,
  function(tg, _, name) midi.tg_device(tg, name) end,
  function(_, text) return text == "" and "Any" or text end))

-- A MIDI thru route's input ("1.from") or output ("1.to"): Off, or a
-- device (device_names). A route is set once both ends are: the half
-- chosen is kept (thru_half[route] = { from, to }) until the other is.
local thru_half = {}
local function thru_end(param)
  local r, side = param:match("^(%d+)%.(%a+)$")
  return tonumber(r), side == "from" and 1 or 2
end
H.thru = value_handler(names_source(
  function(param) return device_names(select(2, thru_end(param)) == 2) end,
  function(_, param)
    local r, which = thru_end(param)
    local half = thru_half[r]
    return (half and half[which]) or midi.thru[r][which]
  end,
  function(_, param, name)
    local r, which = thru_end(param)
    local half = thru_half[r] or {}
    thru_half[r] = half
    half[which] = name
    local other = half[3 - which] or midi.thru[r][3 - which]
    if which == 1 then midi.set_thru(r, name, other) else midi.set_thru(r, other, name) end
  end,
  function(_, text) return text == "" and "Off" or text end, true))

-- A response (lua/response.lua): param is its source (response.Sources).
-- Steps through response.Shapes; a table (from a file, a script) shows as
-- "Custom" until stepped off.
H.response = value_handler(names_source(function() return response.Shapes end,
  response.get, response.set,
  function(i, text) return i > 0 and (D.ShapeNames[text] or text) or "Custom" end))

-- The voice ("voice") or bank ("bank") of all TGs: TG1's, stepped, copied
local function all_as_tg1()
  for t = 2, s.tgs do
    local ok, why = S.play_synth(t, S.synth(1))
    if ok then
      S.set(t, "bank", S.get(1, "bank"))
      S.set(t, "voice", S.get(1, "voice"))
    else refused(why) end               -- (it stays as it is)
  end
  flush()
  midi.send_program(1)
end
function H.all_voice(event)
  local function next_value(_, up)
    if s.parameter == "voice" then return step_program(1, up) end
    tg_set(1, "bank", S.bank_next(S.get(1, "bank"), up, 1))
    tg_set(1, "voice", S.get(1, "voice"))
    return 1
  end
  local p = { min = 1, max = cores.of(1).PerBank, next = next_value,
              undo = function() return voices_undo(1, s.tgs) end }
  if not edit(event, p, 1, all_as_tg1) then return end
  local bank, voice = S.get(1, "bank"), S.get(1, "voice")
  local text = s.parameter == "voice" and S.voice_name(1) or S.bank_name(bank, 1)
  screen(parent_name(), pad3(bank) .. ":" .. pad3(voice), text, true, true)
end
Values[H.all_voice] = { choices = function(it)
  local c = (it.param == "voice" and Values[H.program] or Bank).choices(nil, nil, 1)
  c.choose = function(k)
    local u = note_whole(voices_undo(1, s.tgs))
    tg_set(1, it.param, c.ids[k])
    all_as_tg1()
    noted(u)
    redraw(Update)
  end
  return c
end }

-- Store the TG's voice: Down/Up choose the voice, the shortcuts the bank,
-- Select stores it there (overwriting the voice shown)
function H.store(event)
  local tg = this_tg()
  local most = cores.of(tg).PerBank
  if event == Update then
    s.store_bank = S.get(tg, "bank")
    s.store_voice = S.get(tg, "voice")
  elseif event == StepDown or event == StepUp then
    s.store_voice = step(s.store_voice, { min = 1, max = most, step = 1 }, event)
  elseif is_shortcut(event) then
    s.store_bank = S.bank_next(s.store_bank, event == PressAndStepUp, tg)
  elseif event == Select then
    local ok, err = S.store_voice(tg, s.store_bank, s.store_voice)
    if not ok then log.warn("store: %s", tostring(err)) end
    handle(Back)
    M.message("TG" .. tg, ok and "Stored" or "Error", not ok and card.locked() and "Read-only SD card" or
              pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " " .. S.voice_name(tg))
    return
  elseif event ~= UpdateParameter then
    return
  end
  screen("TG" .. tg, item_name(),
    pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " "
      .. S.bank_voice_name(s.store_bank, s.store_voice, tg),
    s.store_voice > 1, s.store_voice < most)
end

-- Randomize: Select makes it (a random voice for the TG, "voice"; for
-- every TG, "every_tg": synth.voice_random); "init": a new voice (synth.voice_init)
function H.randomize(event)
  local all = s.parameter == "every_tg"
  local label = all and "Every TG" or "TG" .. this_tg()
  if event == Select then
    local first, last = 1, s.tgs
    if not all then first, last = this_tg(), this_tg() end
    note_whole(voices_undo(first, last))
    for t = first, last do
      if s.parameter == "init" then S.voice_init(t) else S.voice_random(t) end
    end
    local name = item_name()
    handle(Back)
    M.message(label, name, all and "Done" or S.voice_name(first))
  end
  if not Redraw[event] then return end
  screen(label, item_name(), s.parameter == "init" and "Select: start again" or "Select: random", false, false)
end

-- MIDI learn (learn.lua): the item's param says which of these it is
local Learn = {}
function H.learn(event) return Learn[s.parameter](event) end

-- "learn": Select waits for a control to move, for the parameter last shown in the menus
function Learn.learn(event)
  local t = learn.current()
  if event == Select then
    if t then learn.arm() end
  elseif not Redraw[event] then
    return
  end
  if not t then
    screen(parent_name(), item_name(), "Edit one first", false, false)
  elseif learn.armed() then
    screen("", "Move a control", t.name, false, false)
  else
    screen(item_name(), "Select:", t.name, false, false)
  end
end

-- "mode": learn mode, On or Off (Select flips it): then each parameter shown learns the control moved
local LearnModeP = { min = 0, max = 1, step = 1, format = F.on_off }
local LearnMode = {             -- (the "mode" item's value; the others have none)
  get = function(r, it)
    if it.param ~= "mode" then return nil end
    local v = learn.mode() and 1 or 0
    r.p, r.value, r.text = LearnModeP, v, F.on_off(v)
    return r
  end,
  set = function() return function(v) learn.set_mode(v == 1) end end,
}
function Learn.mode(event)
  if event == Select then
    learn.set_mode(not learn.mode())
    event = Update
  end
  show_value(event, LearnMode)
end

-- "list": each CC learnt in turn; Select forgets the one shown
local learn_index = 1
function Learn.list(event)
  local list = learn.list()
  if event == StepUp then
    learn_index = learn_index + 1
  elseif event == StepDown then
    learn_index = learn_index - 1
  elseif event == Select and list[learn_index] then
    local e = list[learn_index]
    learn.forget(e.channel, e.cc)
    M.message("CC" .. e.cc, "Forgotten", e.name)
    list = learn.list()
  elseif not Redraw[event] then
    return
  end
  if #list == 0 then
    screen(parent_name(), item_name(), "None", false, false)
    return
  end
  learn_index = util.clamp(learn_index, 1, #list)
  local e = list[learn_index]
  local cc = ("CC%d ch%d"):format(e.cc, e.channel)
  screen(cc, e.mode and "rel" or "", e.name, learn_index > 1, learn_index < #list)
end

-- "forget": Select forgets every CC learnt
function Learn.forget(event)
  local menu, name = parent_name(), item_name()
  if event == Select then
    learn.forget()
    handle(Back)
    M.message(menu, name, "Done")
  elseif Redraw[event] then
    screen(menu, name, learn.count() .. " learnt", false, false)
  end
end
Values[H.learn] = LearnMode

-- The problems (fault.problems: a setting, a performance or a script not
-- valid, an error), oldest first, to see without a serial console: turn
-- through them, a problem's text a screen at a time; Select writes the
-- whole log to the card (logging.File)

local problem_page = 1          -- of every problem's pages, in order
function H.problems(event)
  local list = fault.problems
  if event == StepUp then
    problem_page = problem_page + 1
  elseif event == StepDown then
    problem_page = problem_page - 1
  elseif event == Select then
    actions.run("save_log")
    return
  elseif not Redraw[event] then
    return
  end
  if #list == 0 then
    screen(parent_name(), item_name(), "None", false, false)
    return
  end
  local width = math.max(display.columns() - 2, 1)       -- (the arrows)
  local all = {}
  for i, p in ipairs(list) do
    for _, text in ipairs(util.wrap(p.text, width)) do all[#all + 1] = { i, p.where, text } end
  end
  problem_page = util.clamp(problem_page, 1, #all)
  local page = all[problem_page]
  -- (when, for one that came after the start)
  local time = list[page[1]].time or 0
  local when = time >= 60 and ("  %d:%02d:%02d"):format(time / 3600, time / 60 % 60, time % 60) or ""
  screen(("%d/%d%s"):format(page[1], #list, when), page[2], page[3], problem_page > 1, problem_page < #all)
end

-- The SD card, read-only (the item is there only then: boot.mode): turn to
-- Unlock? Yes, then Select: a reboot that opens it, for that boot
local unlock = false
function H.card(event)
  if event == StepUp or event == StepDown then
    unlock = event == StepUp
  elseif event == Select and unlock then
    screen("SD Card", "Restarting", "to unlock it", false, false)
    card.reboot("normal")
    return
  elseif not Redraw[event] then
    return
  elseif event == Update then
    unlock = false
  end
  screen("SD Card", card.mode() == "readonly" and "Read-only" or "Locked: " .. card.mode(),
         "Unlock? " .. (unlock and "Yes" or "No"), unlock, not unlock)
end

---------------------------------------------------------------------------
-- Program, bank and TG up/down (buttons)

-- The TG whose menus are open (at any depth: a TG's list shown too), or nil
local function list_tg()
  if s.current and s.current.of_tg then return s.parameter end
  return this_tg()
end

function M.tg() return list_tg() or 1 end

local function perf_select_channel_on()
  return perfs.select_channel() ~= Disabled
end

local function pgm_up_down(event)
  if perf_select_channel_on() then
    local value = perfs.wanted()
    value = next_valid(value, value, perfs.last(), event == PgmUp, perfs.valid)
    s.selected_perf = value
    load_perf(value)
  else
    local tg = list_tg() or 1
    if tg <= s.tgs then
      local u = note_whole(voices_undo(tg))
      step_program(tg, event == PgmUp)
      midi.send_program(tg)
      noted(u)
    end
  end
end

local function bank_up_down(event)
  if perf_select_channel_on() then
    local bank = perf_bank()
    bank = next_valid(bank, bank, perfs.last_bank(), event == BankUp, perfs.bank_valid)
    change_perf_bank(bank)
  else
    local tg = list_tg() or 1
    if tg <= s.tgs then
      local u = note_whole(voices_undo(tg))
      set_bank(tg, S.bank_next(S.get(tg, "bank"), event == BankUp, tg))
      noted(u)
    end
  end
end

-- Opens TG tg's menu (wherever it is: tg_path); false if it is nowhere
local function open_tg_menu(tg)
  local path = tg_path(tg)
  if not path then return false end
  local parent, _, item = open_path(path)
  s.parent, s.current = parent, tg_menu(tg)
  s.item, s.selection, s.parameter, s.depth = item, 1, tg, #path
  return true
end

local function tg_up_down(event)
  if s.tgs <= 1 then return end

  local tg = list_tg() or 1
  if event == TGDown then
    if tg > 1 then tg = tg - 1 end
  else
    if tg < s.tgs then tg = tg + 1 end
  end

  if not open_tg_menu(tg) then return end
  handle(Update)
end

local function open_main()
  s.parent, s.current = menus.root, menus.main
  s.item, s.selection, s.parameter, s.depth = 1, 1, 0, 0
end
local function home()
  -- Home is the TG1 menu if there is only one TG
  if s.tgs > 1 or not open_tg_menu(1) then open_main() end
end

---------------------------------------------------------------------------

local built, labels = {}, {}            -- [a synth core] = its menus; and the names of their items (D.labels)
local function build()
  built, labels = { [cores.first] = menus }, {}
  local m = D.build(H)
  for k in pairs(menus) do menus[k] = nil end
  for k, v in pairs(m) do menus[k] = v end

  -- Scripts add or change items here: hooks.on("menu.build", fn(menus))
  hooks.run("menu.build", menus)
end
function menus_of(core)
  if not built[core] then
    built[core] = D.build(H, D.of(core))
    hooks.run("menu.build", built[core])
  end
  return built[core]
end
function labels_of(core)
  core = core or cores.first
  labels[core] = labels[core] or D.labels(menus_of(core).main)
  return labels[core]
end

-- A TG plays another synth: its settings are others, and so is its menu. If that is open, the same item
-- of the new one (the one that chose the synth is in both), else its start
cores.on_change(function(tg)
  bound, places = {}, {}
  local open, d = tg_frame()
  if s.current and s.current.of_tg then open, d = s.parameter, nil end
  if open ~= tg or not built[cores.first] then return end
  local menu = tg_menu(tg)
  local was = d and at(s.stack[d].menu, s.stack[d].selection) or at(s.current, s.selection)
  local i = 1
  for k, it in ipairs(menu) do if it.name == was.name and it.path == was.path then i = k end end
  if not d then s.current, s.selection = menu, i
  elseif d == s.depth - 1 and was.path and menu[i].path == was.path then
    s.stack[d].menu, s.stack[d].selection = menu, i
    s.parent, s.item, s.selection = menu, i, 1
  else
    s.depth = d
    local f = s.stack[d]
    s.parent, s.item, s.parameter = f.parent, f.item, f.parameter
    s.current, s.selection = menu, i
  end
end)

-- Handles a menu event
function handle(event)
  if not Redraw[event] and trace.enabled("menu") then
    trace.write("menu", "event %s", event)
  end

  if event == Back or event == Home then s.input_active = nil end       -- (menu/text.lua)
  if event == Back then
    if s.depth > 0 then
      local d = s.depth - 1
      s.depth = d
      local f = s.stack[d]
      s.parent, s.current, s.item = f.parent, f.menu, f.item
      s.selection, s.parameter = f.selection, f.parameter
      handle(Update)
    end
  elseif event == Home then
    home()
    handle(Update)
  elseif event == PgmUp or event == PgmDown then
    pgm_up_down(event)
  elseif event == BankUp or event == BankDown then
    bank_up_down(event)
  elseif event == TGUp or event == TGDown then
    tg_up_down(event)
  else
    at(s.parent, s.item).handler(event)
  end
end

function flush()
  local pending = S.take_pending()
  if pending ~= 0 then
    if bit.band(pending, PendingParameter) ~= 0 then handle(UpdateParameter) end
    if bit.band(pending, PendingUpdate) ~= 0 then handle(Update) end
  end
end

-- Handles a menu event, then any redraws still asked for. While a message
-- shows, a key ends it: a menu key does no more, so that it does not act on
-- a screen not yet seen; the program, bank, TG and Home keys then act as
-- ever. A redraw keeps the message.
local Dismiss = { [Select] = true, [Back] = true, [StepDown] = true, [StepUp] = true,
      [PressAndStepDown] = true, [PressAndStepUp] = true }

function M.event(event)
  if not Redraw[event] then
    keys_until = sched.now() + M.EditQuiet * 1000
    local passive = message and message.passive
    if M.dismiss() and Dismiss[event] and not passive then return end
  end
  handle(event)
  flush()
end

-- Moves the highlight of the list shown to its item i, with the events a
-- user would send (Up and Down): true if it got there
local function highlight(i)
  local menu = s.current
  if not menu or not menu[i] or unused(menu, i) then return false end
  M.dismiss()
  for _ = 1, #menu do
    if s.selection == i then break end
    M.event(s.selection < i and StepUp or StepDown)
  end
  return s.selection == i
end

-- The item of menu that rest, names with "/" between, begins with: its place, and its name's length
local function item_for(menu, rest)
  local target, length = nil, 0
  for i, it in ipairs(menu) do
    local name = it.name
    if #name > length and (rest == name or rest:sub(1, #name + 1) == name .. "/") then
      target, length = i, #name
    end
  end
  return target, length
end

-- Goes to an item by name, with the events a user would send: for each
-- name of path, Up or Down to it in the menu shown, then Select. A path
-- starting with "/" starts at Home ("/TG1/Note Limits/Low"; with one TG,
-- Home is TG1's menu: "TG1" is passed over, and a path of the main menu's
-- starts there). "TGn" where the menu
-- shown has no such item goes the way to TG n's menu (in Tone and its
-- group: "/TG9" is "/Tone/TG9-16/TG9"). A name may hold a "/"
-- ("Poly/Mono"): the longest item name that the path goes on with is
-- taken. Returns true, or nil and a message (no more events are sent).
function M.go(path)
  local rest = path
  M.dismiss()                   -- (it would use up the first event)
  if rest:sub(1, 1) == "/" then
    M.event(Home)
    rest = rest:sub(2)
    if s.tgs == 1 then
      if rest == "TG1" or rest:sub(1, 4) == "TG1/" then rest = rest:sub(5)
      elseif item_for(menus.main, rest) then open_main() end
    end
  end
  while rest ~= "" do
    local menu = s.current
    if not menu then return nil, rest .. ": not in a menu" end
    local target, length = item_for(menu, rest)
    local word = not target and menu == menus.main and rest:match("^(TG%d+)/?")
    local tg = word and (rest == word or rest:sub(#word + 1, #word + 1) == "/")
               and tonumber(word:sub(3))
    local path = tg and tg_path(tg)
    if path and #path > 1 then          -- (the names on the way to it, then the rest)
      local names, m = {}, menu
      for _, i in ipairs(path) do names[#names + 1] = m[i].name m = m[i].menu end
      rest = table.concat(names, "/") .. rest:sub(#word + 1)
      for i, it in ipairs(menu) do
        if it.name == names[1] then target, length = i, #names[1] end
      end
    end
    if not target then return nil, ("no %s in %s"):format(rest:match("^[^/]*"), item_name()) end
    rest = rest:sub(length + 2)
    if not highlight(target) then return nil, menu[target].name .. ": not reached" end
    M.event(Select)
  end
  return true
end

-- What the menus show: the item whose screen is shown (a value, a name,
-- ...) and true, or the item highlighted in the list shown and false.
-- An item is { name, menu = submenu (if it opens one), ... }; up and
-- down step its value in the first case, move the highlight in the
-- second. Scripts that drive the menus their own way read this (as
-- examples/scripts/twoknobs.lua).
function M.current()
  local shown = at(s.parent, s.item)
  if shown and shown.handler ~= H.menu then return shown, true end
  return at(s.current, s.selection), false
end

-- The names of the items opened, frames 0 to last of the stack (from_tg:
-- those from a TG's menu on, if one was opened)
local function stack_names(last, from_tg)
  local names = {}
  for d = 0, last do
    local f = s.stack[d]
    local it = f and at(f.menu, f.selection)
    if from_tg and it and it.menu and it.menu.of_tg then names = {} end
    names[#names + 1] = it and it.name or "?"
  end
  return names
end

-- Where the menus are: the names of the items opened to get to the screen
-- shown, from Home ("/TG1/Cutoff" while Cutoff is edited, "/TG1" in TG1's
-- list, "/" at Home; a TG's menu as "TGn", not the way to it through Tone
-- and its group). M.go(M.path()) comes back to the same screen (the
-- highlight in a list aside: menu.current() has it).
function M.path()
  return "/" .. table.concat(stack_names(s.depth - 1, true), "/")
end

---------------------------------------------------------------------------
-- The values behind the items, for a view that shows a whole list (the
-- HDMI screen's: menuview.lua). A record is
--   { value = the number the item steps (nil: a value shown, not set by
--             number: a voice by name, a name typed),
--     p = its range: { min, max, step, default, next, format, undo, valid,
--           and kind, picture: below },
--     text = as the LCD shows it,
--     kind = "number", "names" (a few steps, each a word: Poly, Mono),
--            "switch" (Off, On) or "text" (no number),
--     names = the text of each step ("names", "switch"),
--     steps = how many steps it has (nil: stepped by p.next alone),
--     default = its default's number (nil: none),
--     picture = true if its text is a picture of it (Volume's bar),
--     cursor = the cursor's place in a name typed (from 0),
--     get = its part's other parameters (p.format's second argument) }

M.ChoicesMax = 2000             -- a value with more steps than this has no choices
M.NamesMax = 64                 -- one with more steps than this is a number, not names

-- A value whose text is a picture of it (Volume's and Pan's bars of
-- blocks), by its format, unless its p says (p.picture): a view shows its
-- number
M.Pictures = { [F.volume] = true, [F.pan] = true }
-- A value of two steps named so is a switch, unless its p says (p.kind):
-- [the least's name] = the most's
M.SwitchNames = { Off = "On" }

local function picture(p) return p.picture or M.Pictures[p.format] end

-- The number of steps of p, or nil (stepped by p.next alone)
local function steps_of(p)
  if not p.step or p.step <= 0 then return nil end
  return math.floor((p.max - p.min) / p.step + 0.5) + 1
end

-- The text of each of r's n steps, as its format shows it (a step it
-- fails on: the number, and the error reported once), or nil if it has
-- no format
local function step_names(r, n)
  local p = r.p
  if not p.format or not n then return nil end
  local names = {}
  for k = 1, n do
    local v = p.min + (k - 1) * p.step
    local ok, t = pcall(p.format, v, r.get)
    if not ok then fault.report("menu format", t) end
    names[k] = ok and tostring(t) or tostring(v)
  end
  return names
end

-- What r's value is: { kind, names, steps }, kept by its p while the range
-- (and p.names_key, if it has one) is the same: the names of a few steps
-- do not change. p.kind, if set, says: "number", "names" or "switch";
-- else the names say (a word, not "-3" or "1.5 ms": names; two named as
-- M.SwitchNames: a switch).
local kinds = setmetatable({}, { __mode = "k" })
local function kind_of(r)
  local p = r.p
  local k = kinds[p]
  if k and k.min == p.min and k.max == p.max and k.step == p.step
     and k.names_key == p.names_key then return k end
  local steps = steps_of(p)
  k = { kind = "number", steps = steps, min = p.min, max = p.max, step = p.step,
        names_key = p.names_key }
  kinds[p] = k
  if p.kind == "number" or picture(p) or not steps or steps > M.NamesMax then return k end
  local names = step_names(r, steps)
  if not names then return k end
  local words = p.kind ~= nil
  for _, t in ipairs(names) do
    if not tonumber(t) and not t:match("^[+-]?[%d%.]+") then words = true break end
  end
  if words then
    k.names = names
    k.kind = p.kind or (steps == 2 and M.SwitchNames[names[1]] == names[2] and "switch" or "names")
  end
  return k
end

-- Fills r (cleared first) with the value of item it from its source V (up,
-- tg: as a source's get is given): r, or nil if it has none there. A value
-- that is not a number (a script's get) is shown as text.
local function record(r, V, it, up, tg)
  for k in pairs(r) do r[k] = nil end
  if (V.tg and not tg) or not V.get or not V.get(r, it, up, tg) then return nil end
  local p, v = r.p, r.value
  if type(v) ~= "number" or v ~= v or not p then
    r.value, r.kind = nil, "text"
    if r.text == nil and v ~= nil then r.text = tostring(v) end
    return r
  end
  local k = kind_of(r)
  r.kind, r.names, r.steps = k.kind, k.names, k.steps
  r.picture = picture(p)
  if p.default ~= nil then r.default = D.to_number(p, p.default) end
  return r
end

-- The list a view shows: the one shown, or while a value's screen is
-- shown, the list it was opened from (with that item highlighted).
--   { items = the menu, shown = { i, ... } (the items not passed over:
--     unused TGs), highlight = i, editing = true while an item's own screen
--     is shown, path = { name, ... } (the items opened to get to the list) }
function M.list()
  local editing = s.current == nil
  local items = s.current or s.parent or {}
  local shown = {}
  for i = 1, #items do
    if not unused(items, i) then shown[#shown + 1] = i end
  end
  return { items = items, shown = shown, highlight = editing and s.item or s.selection,
           editing = editing, path = stack_names(s.depth - (editing and 2 or 1)) }
end

function M.value_at(i, r)
  local it, up, tg
  if s.current then
    it, up, tg = at(s.current, i), s.parameter, list_tg()
  elseif s.depth > 0 then
    it, up, tg = at(s.parent, i), s.stack[s.depth - 1].parameter, this_tg()
  end
  local V = it and source_of(it)
  r = V and record(r or {}, V, it, up, tg) or nil
  local asks = r and not s.current and i == s.item and Asks[it.handler]
  local question = asks and asks(it, tg)
  if question then
    for k in pairs(r) do r[k] = nil end
    r.text, r.kind = question, "text"
  end
  return r
end

function M.value(r)
  if s.current then return nil end
  local it, up, tg = shown_where()
  local V = it and source_of(it)
  r = V and record(r or {}, V, it, up, tg)
  if not r then return nil end
  r.item = it
  return r
end

-- The lines the LCD shows (a message's, else the menus' last): 1, 2, 3
function M.shown_text()
  local l = message or shown_lines
  return l[1], l[2], l[3]
end

-- The value whose screen is shown, as its setting is, not as a route has moved it: before it is
-- read to be stepped, compared or changed
function M.settle()
  if not s.current then S.settle(this_tg()) end
end

local set_record = {}
function M.set_value(v)
  if type(v) ~= "number" or v ~= v then
    return nil, ("menu: %s is not a number"):format(tostring(v))
  end
  M.dismiss()                   -- (as a key ends it)
  M.settle()
  local r = M.value(set_record)
  if not r then return nil, "menu: no value is shown" end
  local it, p = r.item, r.p
  if r.value == nil then return nil, ("menu: %s is not set by number"):format(it.name) end
  if p.step and p.step % 1 == 0 then v = util.round(v) end
  v = util.clamp(v, p.min, p.max)
  if p.valid and not p.valid(v) then
    return nil, ("menu: %s %s: not one it can have"):format(it.name, tostring(v))
  end
  local _, up, tg = shown_where()
  local V = source_of(it)
  local set = V.set(it, up, tg)
  local u = note(V.undo and V.undo(it, up, tg) or p.undo, r.value, set)
  set(v)
  noted(u, v)
  redraw()
  return true
end

-- What the menus do is the user's, also when a script turned them (twoknobs.lua): what they
-- ask for does not go with that script, nor is its answer lost, for which undo waits
local function users(fn)
  return function(...)
    if not hooks.owner_now() then return fn(...) end
    return as_owner(false, fn, ...)
  end
end
for _, name in ipairs { "event", "undo", "redo", "set_value" } do M[name] = users(M[name]) end

---------------------------------------------------------------------------
-- Set from outside the menus (remote.lua)

function M.put(path, v)
  local t, why = targets.find(path)
  if not t then return nil, why end
  local tg, name = t.tg, t.name
  if tg == "all" then return nil, path .. ": one TG at a time" end
  if tg and (name == "voice" or name == "bank") then
    if name == "bank" and not S.bank_valid(v, tg) then return nil, ("bank %s: not on the card"):format(tostring(v)) end
    local u = note(function() return voices_undo(tg) end, nil, nil, path)
    if name == "bank" then set_bank(tg, v)
    else
      S.set(tg, "voice", v)
      midi.send_program(tg)
    end
    flush()
    noted(u)
    return true
  end
  if not D.range_of(t) then return t.set(tg, v) end     -- (a text: the devices it hears)
  local e = bind(path)
  S.settle(tg, name)
  local u = note(e.undo, D.to_number(e.p, t.get(tg)), e.set, path)
  local ok
  ok, why = t.set(tg, v)
  flush()
  noted(u, D.to_number(e.p, t.get(tg)))
  if not ok then return nil, why end
  return true
end

---------------------------------------------------------------------------
-- Choosing by name (a view's list to choose from, and its search): the
-- names of what the item shown can be set to, or of the list's items.
--   { title, names = { text, ... }, current = k (the one now, or 0),
--     choose = fn(k): sets it (as the item's own setter would: undone as one
--     step) or, in a list, highlights it }

-- (a list may have its own: choices = fn(menu). A record may have moved = fn(k), called as
-- the highlight goes to one, and find = fn(text): the record to choose from while that is
-- typed, instead of those of names that hold it)

function items_to_choose()
  local l = M.list()
  local names, ids = {}, {}
  for _, i in ipairs(l.shown) do
    names[#names + 1] = l.items[i].name
    ids[#ids + 1] = i
  end
  return { title = l.path[#l.path] or "", names = names, current = place(ids, l.highlight),
           choose = function(k) highlight(ids[k]) end }
end

function M.choices()
  if s.current then                     -- a list: its items
    if s.current.choices then return s.current.choices(s.current) end
    return items_to_choose()
  end
  local it, up, tg = shown_where()
  if not it then return nil end
  local V = source_of(it)
  if V and V.choices then
    local c = V.choices(it, up, tg)
    if c then c.title, c.choose = it.name, users(c.choose) end
    return c
  end
  local r = M.value()
  if not r or r.value == nil or not r.steps or r.steps > M.ChoicesMax then return nil end
  local names = r.names or step_names(r, r.steps)
  if not names then return nil end
  local p, current = r.p, 0
  for k = 1, r.steps do
    if math.abs(p.min + (k - 1) * p.step - r.value) < p.step / 2 then current = k end
  end
  return { title = it.name, names = names, current = current,
           choose = function(k) M.set_value(p.min + (k - 1) * p.step) end }
end

-- Sets up the menus at the start
function M.reset()
  s.tgs = native.md_tg_count()
  build()
  home()
  s.input_active = nil
  cc_edit = nil
end

-- The menus built again (a script added items, or went), and the same place in them shown: a
-- knob being turned goes on. If it is gone, Home
local function rebuild()
  local names, last = stack_names(s.depth - 1), s.current and at(s.current, s.selection)
  local typing = s.input_active
  local function select(name)
    for i, it in ipairs(s.current or {}) do
      if it.name == name then s.selection = i return true end
    end
  end
  M.reset()
  open_main()
  s.input_active = typing               -- (a name being typed goes on: menu/text.lua)
  for _, name in ipairs(names) do
    local depth = s.depth
    if select(name) then H.menu(Select) end
    if s.depth == depth then
      s.input_active = nil
      home()
      break
    end
  end
  if last then select(last.name) end
  handle(Update)
end

-- Called from the main loop: a message's end and the redraws asked for
function M.tick()
  if message and sched.now() >= message.time then M.dismiss() end
  if cc_edit then show_cc_edit() end

  flush()
end

do
  local function cc_moved(t, tg)
    if not cc_edit or cc_edit[1] ~= t then cc_edit = { t, tg } end
  end

  -- Subscribes fn to hook point (on), or not (off)
  local function subscribe(on, point, fn)
    if on then
      hooks.on(point, fn, { name = "menu.shown_edits", owner = false })
    else
      hooks.off(point, fn)
    end
  end

  -- The display settings the menus read (again when they change: config.set)
  function M.configure(cfg)
    subscribe(cfg.display.show_midi_edits, "voice.edited", show_voice_edit)
    subscribe(cfg.display.show_cc_edits, "target.moved", cc_moved)
  end

  -- What was learnt, and what the CC did before (if anything). Line 1: the
  -- CC and "Learnt" (or what it did before), line 2: what it moves now
  local function learnt(ch, cc, t, previous, mode)
    S.parameter_changed()               -- (Learn CC's screen, under the message: it waits no more)
    local rel = (mode == "relative" or mode == "offset") and " rel" or ""
    if previous and previous ~= t.name then
      M.message("CC" .. cc, "was " .. previous, t.name .. rel)
    else
      M.message(("CC%d ch%d"):format(cc, ch), "Learnt", t.name .. rel)
    end
  end
  local function several() M.message("", "Several moved", "Move just one") end

  function M.start(cfg)
    display.configure(cfg)
    M.configure(cfg)
    subscribe(true, "learn.learnt", learnt)
    subscribe(true, "learn.several", several)
    M.reset()
    ui.set_menus(M)
    welcome_setting(cfg.display.welcome)
    handle(Update)
    hooks.on("net.up", net_up, { name = "menu.welcome", owner = false })
    -- a performance loaded otherwise than by the menus (MIDI, the console):
    -- what could be undone is gone
    hooks.on("performance.applied", function()
      if not mine then M.undo_clear() end
    end, { name = "menu.undo", owner = false })
    -- A script added or removed a menu.build hook
    hooks.watch("menu.build", rebuild)
  end
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "display.show_midi_edits", "display.show_cc_edits" }, M.configure)

return M
