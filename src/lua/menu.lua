-- menu.lua: the menus. The UI input (ui.lua) sends its menu events here,
-- and the display is written with display.write (lua/display.lua). The
-- state is read and changed through synth.lua.
--
-- The menus are data (menu/layout.lua): each menu is a list of items
--   { name, handler, menu = submenu, param = n or name }
-- and each editable parameter has a { min, max, step, format } entry
-- (M.SettingParameters, M.TGParameters, M.VoiceParameters, M.OPParameters:
-- menu/layout.lua's). This is the engine: the handlers, navigation, display.
-- The text entry, note limits and unison handlers are modules of their
-- own (lua/menu/text.lua, notes.lua, unison.lua: menu.text, ...).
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
--   menu.path()              where the menus are ("/TG1/Cutoff")
--   menu.message(l1, l2, l3 [, ms])   a short message, then the screen again
--   menu.value_item(spec), menu.command_item(spec),
--   menu.submenu_item(name, items)    items for scripts (below)
--   menu.undo(), menu.redo()  the last change made through the menus back,
--                            or again: true, or nil and why
--   menu.undo_count(), menu.undo_clear()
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
--                            (below), or nil (a submenu, a command)
--   menu.value([r])          the value whose screen is shown: its record,
--                            with .item; nil in a list, or a screen that
--                            edits no value (Store, the performances)
--                            (r: a table to fill and return, not a new one)
--   menu.set_value(v)        sets that value to v (held to its range, whole
--                            if its step is), through its own setter, as
--                            one step to undo: true, or nil and why
--   menu.shown_text()        the three lines last written to the display
--   menu.choices()           names to choose from (below), or nil
--   menu.Pictures, menu.SwitchNames   how a value's kind is told (below)
--   menu.ChoicesMax, menu.NamesMax   the most steps of a value with
--                            choices, and of one shown as names
--   menu.menus, menu.handlers   the menus built (menu/layout.lua's, after
--                            the menu.build hook) and the items' handlers
--   menu.text(), menu.set_text(text, position)   a name typed (menu/text.lua)
-- The hook menu.shown (line1, line2, line3) runs after each write of the
-- display: a view redraws then.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local perfs = require "performance"
local hooks = require "hooks"
local learn = require "learn"
local targets = require "targets"
local sched = require "sched"           -- (its clock)
local S = require "synth"
local fx = require "fx"
local midi = require "midi"
local perffile = require "perffile"
local ui = require "ui"
local waves = require "waves"
local actions = require "actions"
local display = require "display"
local channels = require "channels"
local voices = require "voices"
local util = require "util"
local config = require "config"
local fault = require "fault"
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
local MaxVoiceBank, VoicesPerBank = D.MaxVoiceBank, D.VoicesPerBank
M.Format = D.Format
M.SettingParameters, M.TGParameters = D.SettingParameters, D.TGParameters
M.VoiceParameters, M.OPParameters = D.VoiceParameters, D.OPParameters


-- get(name), for an operator's: its other parameters (menu/layout.lua's formats)
local function format_value(params, n, value, get)
  local p = params[n]
  return p and p.format and p.format(value, get) or tostring(value)
end
local op_getters = {}           -- [tg][op] (made once: the views read them every frame)
local function op_getter(tg, op)
  local by_op = op_getters[tg]
  if not by_op then
    by_op = {}
    op_getters[tg] = by_op
  end
  local get = by_op[op]
  if not get then
    get = function(name) return S.voice_get(tg, ("op%d.%s"):format(op, name)) end
    by_op[op] = get
  end
  return get
end

-- Writes the screen; in learn mode a parameter's screen says "Learn" on
-- line 1, where its menu's name goes (learn.lua: moving a control learns it)
-- Then runs the menu.shown hook (menu, param, value): another view of the
-- menus (the HDMI screen's, menuview.lua) redraws from the state
local write = display.write
local shown_lines = { "", "", "" }      -- the screen last written (M.shown_text)
local function screen(menu, param, value, ...)
  if learn.mode() and learn.listening() then menu = "Learn" end
  local r = write(menu, param, value, ...)
  shown_lines[1], shown_lines[2], shown_lines[3] = menu, param, value
  hooks.run("menu.shown", menu, param, value)
  return r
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
  timer = nil,          -- { time, handler }
  store_bank = nil,     -- Store: the bank and voice chosen (nil: the TG's)
  store_voice = 1,
  confirm = false,      -- Randomize: Select again to do it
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

local function setting_set(path, v)
  local ok, err = config.set(path, v)
  if not ok then log.warn("%s", err) end
  flush()
end

local function start_timer(fn, ms)
  s.timer = { time = sched.now() + (ms or M.MessageTime) * 1000, fn = fn }
end
-- Back to the list once the message shown has had its time
local function back_later() start_timer(function() handle(Back) end) end

-- Redraws the screen shown (a view's change)
local function redraw(event)
  handle(event or UpdateParameter)
  flush()
end

---------------------------------------------------------------------------
-- The menus (menu/layout.lua's, built by M.reset): menus.main, menus.tg, ...
local menus = {}
M.menus = menus

-- The TG whose menu the item is in (at any depth below it): the frame of
-- the stack in the TG menu; its depth too
local function tg_frame()
  for d = s.depth - 1, 0, -1 do
    local f = s.stack[d]
    if f.menu == menus.tg then return f.parameter, d end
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
      if type(it.menu) == "table" and it.menu ~= menus.tg then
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
    parent, menu, item = menu, at(menu, path[d + 1]).menu, path[d + 1]
  end
  return parent, menu, item
end

-- Press and turn: the same item of the next or previous TG (the TG
-- menus are wherever menu/layout.lua puts them)
local function tg_shortcut(event)
  local tg, d = tg_frame()
  if not tg then return end
  tg = tg + (event == PressAndStepDown and -1 or 1)
  local path = tg >= 1 and tg <= s.tgs and tg_path(tg)
  if path and #path == d then           -- (the same depth: the frames above made again)
    local params = {}
    for k = 0, d - 1 do params[k] = s.stack[k].parameter end
    local parent, _, item = open_path(path, params)
    s.stack[d].parent, s.stack[d].item, s.stack[d].parameter = parent, item, tg
    handle(Update)
  end
end

-- Press and turn: the same item of the next or previous OP
local function op_shortcut(event)
  local d = s.depth - 1
  local op = s.stack[d].parameter + (event == PressAndStepDown and -1 or 1)
  local i = op >= 1 and index_of(s.stack[d].parent, menus.operator, op)
  if i then
    s.stack[d - 1].selection = i
    s.stack[d].item = i
    s.stack[d].parameter = op
    handle(Update)
  end
end

local function is_shortcut(event)
  return event == PressAndStepDown or event == PressAndStepUp
end

-- The name of the menu the current one is in
local function parent_name()
  local d = s.depth - 1
  return at(s.stack[d].parent, s.stack[d].item).name
end

---------------------------------------------------------------------------
-- Undo and redo (notes/hdmi-menu.md §4): the changes made through the
-- menus, whichever control made them. A step is { path (the item's screen,
-- menu.path()), t (us), before, apply = fn(before) } and either
--   a value's: after, and apply its own setter (note_value), or
--   a whole state's: kind, and capture = fn() -> the state now; a move
--     applies before and keeps what it replaced (note_whole): TGs' voices
--     (a program, a bank, Randomize: voice_states), All TGs' values, or a
--     performance loaded (a checkpoint, its performance taken by the load
--     job itself: before_load).
-- Steps of one kind on one item less than M.UndoRun apart are one. A
-- performance loaded otherwise (MIDI, the console) clears the history;
-- CCs, OSC and scripts are not recorded. Undo and redo wait while a
-- performance the menus asked for is loading.

M.UndoSteps = 200
M.UndoRun = 700                 -- ms
local undo, redo = {}, {}
local checkpoint                -- (required when used: the boot does not load it)

-- The performances the menus asked for (a load, an undo) and not yet
-- done (load_done: the request's done): performance.applied is theirs, not
-- a load from elsewhere. awaiting: the checkpoint whose performance the
-- next load takes (before_load).
local loads, awaiting = 0, nil
local function load_done()
  loads = loads - 1
  if loads == 0 then awaiting = nil end
end

local function clear_redo()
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
  undo[#undo + 1] = step
  if #undo > M.UndoSteps then table.remove(undo, 1) end
end

-- Notes a change about to be made to the item shown's value: before its
-- number now, set its setter. Returns the step to note the value after in
-- (noted).
local function note_value(before, set)
  local path, now = M.path(), sched.now()
  local step = joins(path, nil, now)
  if step then return step end
  step = { path = path, t = now, before = before, after = before, apply = set, new = true }
  push(step)
  return step
end

-- After a value's change: its value after (a step that changed nothing
-- is dropped)
local function noted(step, after)
  step.after = after
  if after ~= step.before then clear_redo() end
  if step.new and after == step.before and undo[#undo] == step then undo[#undo] = nil end
  step.new = nil
end

-- Notes a change of a whole state about to be made (kind: a name, the
-- same for each change a run joins): capture() the state now, apply(state)
-- to put one back
local function note_whole(kind, capture, apply)
  clear_redo()
  local path, now = M.path(), sched.now()
  if joins(path, kind, now) then return end
  push { path = path, t = now, kind = kind, before = capture(), capture = capture, apply = apply }
end

-- A TG's voice, as the menus set it: its bank and program, then the
-- voice's bytes (edits and all), its operators' extension and mask
local function voice_state(tg)
  local ext, any = S.voice_ext(tg)
  return { tg = tg, bank = S.get(tg, "bank"), voice = S.get(tg, "voice"),
           bytes = S.voice_bytes(tg), ext = any and ext or nil, mask = S.tg_state(tg).op_mask }
end
local function set_voice_state(v)
  local tg = v.tg
  S.set(tg, "bank", v.bank)
  S.set(tg, "voice", v.voice)
  S.voice_load(tg, v.bytes, v.ext)
  S.op_mask(tg, v.mask)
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

-- A performance loaded: a checkpoint of all but its performance now (the
-- settings restore applies at once) with where it is (Save goes on writing
-- to its file once the load is undone), and its performance taken by the
-- load job before it applies (the performance.load hook, M.start): a
-- whole capture is too slow for a key's event
local function before_load()
  checkpoint = checkpoint or require "checkpoint"
  awaiting = checkpoint.take { performance = false }
  awaiting.where = perfs.where()
  return awaiting
end
local function load_checkpoint(cp)
  if not cp.performance then return end         -- (its load never ran: nothing changed)
  loads = loads + 1
  checkpoint.restore(cp, load_done)
end

-- Notes a performance about to be loaded by the menus, as a step to undo
-- (its request's done: load_done)
local function note_load()
  note_whole("performance", before_load, load_checkpoint)
  loads = loads + 1
end

local function move(from, to, what)
  if loads > 0 then return nil, "menu: a performance is loading" end
  local step = table.remove(from)
  if not step then return nil, "menu: nothing to " .. what end
  if step.capture then          -- (the state it replaces: what the move back applies)
    local now = step.capture()
    step.apply(step.before)
    step.before = now
  else
    step.apply(step.before)
    step.before, step.after = step.after, step.before
  end
  step.t = 0                    -- (no step joins it)
  to[#to + 1] = step
  M.go(step.path)               -- (to see what changed)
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
-- (p.undo, if set: fn() -> note_whole's arguments, for a change of more
-- than the value), and passes the shortcut events to shortcut(event).
-- Returns the value to show, or nil if there is nothing more to do.
local function edit(event, p, value, set, shortcut)
  if event == StepDown or event == StepUp then
    local u
    if p.undo then note_whole(p.undo()) else u = note_value(value, set) end
    value = step(value, p, event)
    set(value)
    if u then noted(u, value) end
    return value
  elseif Redraw[event] then
    return value
  elseif shortcut and is_shortcut(event) then
    shortcut(event)
  end
  return nil
end

-- What an item edits, read by its handler and by a view (M.value_at,
-- M.value) alike, so that the two cannot differ: a source,
--   { get = fn(r, it, up, tg) -> r: fills record r (below) for item it,
--           in a list whose own parameter is up (an operator's list: the
--           operator), of TG tg; nil if it has no value there,
--     set = fn(it, up, tg) -> fn(v): its setter (an edit's: undo calls it
--           with the value before),
--     choices = fn(it, up, tg) -> names to choose from (M.choices), for an
--           item whose values are not its steps' names (a voice of the bank,
--           a performance), or nil,
--     tg = true if it has a value only in a TG's menus,
--   and for its screen (value_handler; each fn(it, up, tg)):
--     path = fn -> the target's path (targets.lua) and name, for MIDI learn
--           (nil: not a target),
--     header = fn -> line 1 (default "TG<n>" if tg, else the menu's name),
--     label = fn -> line 2 (default the item's name),
--     shortcut = the press-and-turn (default the next TG's, if tg) }
-- A source may have only choices and a get for its text (an item with a
-- screen of its own: the performances). An item's source is it.source
-- (value_item's, an effect's), else Values[it.handler]; one with neither
-- shows no value.
local Values = {}
local function source_of(it) return it.source or Values[it.handler] end

-- The item shown, its list's parameter and its TG: what a source is given
local function shown_where()
  return at(s.parent, s.item), s.depth > 0 and s.stack[s.depth - 1].parameter or nil, this_tg()
end

-- The value of the item shown, now (a record, reused: read it at once)
local now_record = {}
local function value_now(V)
  local it, up, tg = shown_where()
  return V.get(now_record, it, up, tg)
end

-- edit() for the item shown through its source V: the value to show and
-- its p, or nil (its setter is made only for a step: not for each redraw)
local function edit_value(event, V, shortcut)
  local it, up, tg = shown_where()
  local r = V.get(now_record, it, up, tg)
  local p = r.p
  local set = (event == StepDown or event == StepUp) and V.set(it, up, tg) or nil
  return edit(event, p, r.value, set, shortcut), p
end

-- What most value items' handlers do: edit_value, then the value's screen
-- (header on line 1, label on line 2: the item's name if nil), with the
-- arrows of the value read back
local function value_screen(event, V, header, shortcut, label)
  if not edit_value(event, V, shortcut) then return end
  local now = value_now(V)
  local v, p = now.value, now.p
  local number = type(v) == "number"
  screen(header, label or item_name(), now.text, number and v > p.min, number and v < p.max)
end

-- An item's screen through its source V (above): the value edited, its
-- header, label and shortcut, and its target for MIDI learn
local function show_value(event, V)
  local it, up, tg = shown_where()
  local path, name = V.path and V.path(it, up, tg)
  if path then
    learn.target { path = path, name = name or (V.tg and "TG" .. tg .. " " or "") .. it.name }
  end
  value_screen(event, V, V.header and V.header(it, up, tg) or (V.tg and "TG" .. tg or parent_name()),
               V.shortcut or (V.tg and tg_shortcut or nil), V.label and V.label(it, up, tg))
end

-- The handler of the items with source V (it is their Values[] source)
local function value_handler(V)
  local function handler(event) show_value(event, V) end
  Values[handler] = V
  return handler
end

-- A record of value name of a parameter table (M.TGParameters, ...): its
-- range p, the number v, its text (get: an operator's other parameters,
-- for its format)
local function param_record(r, p, params, name, v, get)
  if not p then return nil end
  r.p, r.value, r.get = p, v, get
  r.text = format_value(params, name, v, get)
  return r
end

---------------------------------------------------------------------------
-- Handlers: handler(event)

local H = {}
M.handlers = H

-- An item passed over: a TG's menu, for a TG not in use, or a group of
-- them (Tone's: first, its first TG)
local function unused(menu, i)
  local it = at(menu, i)
  return it ~= nil and (it.menu == menus.tg and it.param > s.tgs
                        or it.first ~= nil and it.first > s.tgs)
end

function H.menu(event)
  if event == Update then
    -- nothing
  elseif event == Select then           -- push the submenu
    local chosen = at(s.current, s.selection)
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
    s.current = it.menu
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

-- A setting (configschema.lua's path; M.SettingParameters)
local Setting = {
  get = function(r, it)
    local path = it.param
    local p = M.SettingParameters[path]
    if not param_record(r, p, M.SettingParameters, path, p and D.to_number(p, config.get(path))) then
      return nil
    end
    local default = config.default(path)
    if default ~= nil then r.default = D.to_number(p, default) end
    return r
  end,
  set = function(it)
    local path = it.param
    local p = M.SettingParameters[path]
    return function(v) setting_set(path, D.from_number(p, v)) end
  end,
  path = function(it) return it.param end,
}
H.setting = value_handler(Setting)

-- Runs fn(...) as owner, a script (menu items run as the script that
-- made them): its results, or its error raised again (with the traceback)
local function owned(ok, ...)
  if not ok then error((...), 0) end
  return ...
end
local function as_owner(owner, fn, ...) return owned(hooks.as(owner, fn, ...)) end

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
-- The line shows format() (again after run, unless run showed a message:
-- then when the message goes). run runs as the script that made the
-- item, as value_item's set does.
function M.command_item(spec)
  local format = spec.format or function() return "" end
  local owner = hooks.owner_now()
  return { name = spec.name, handler = function(event)
    if event == Select then
      as_owner(owner, spec.run)
      if s.timer then return end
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

local function pad3(n) return ("%03d"):format(n) end

-- The banks (voice or performance) for a list to choose from (M.choices):
-- their names ("001 name") and numbers, those valid of 1 to last
local function pick_banks(names_of, valid, last)
  local names, ids = {}, {}
  for b = 1, last do
    if valid(b) then
      names[#names + 1] = pad3(b) .. " " .. names_of(b)
      ids[#ids + 1] = b
    end
  end
  return names, ids
end
-- The voices of a bank, as pick_banks' names
local function voices_of(bank)
  local names = {}
  for v = 1, VoicesPerBank do names[v] = pad3(v) .. " " .. S.bank_voice_name(bank, v) end
  return names
end

-- A TG's voice bank: stepped through the banks loaded; one not loaded is
-- not set (valid). The TG's voice of the same number in it loads, as a
-- bank select and program change (sent out too: midi.send_program) do.
local function set_bank(tg, bank)
  tg_set(tg, "bank", bank)
  tg_set(tg, "voice", S.get(tg, "voice"))
  midi.send_program(tg)
end
local BankP = { min = 1, max = MaxVoiceBank, step = 1, next = S.bank_next,
                undo = function() return voices_undo(this_tg()) end, valid = S.bank_valid }
local Bank = {
  tg = true,
  get = function(r, _, _, tg)
    local v = S.get(tg, "bank")
    r.p, r.value, r.text = BankP, v, v .. "=" .. S.bank_name(v)
    return r
  end,
  set = function(_, _, tg) return function(v) set_bank(tg, v) end end,
  choices = function(_, _, tg)
    local names, ids = pick_banks(S.bank_name, S.bank_valid, MaxVoiceBank)
    return { names = names, ids = ids, current = place(ids, S.get(tg, "bank")),
             choose = function(k) M.set_value(ids[k]) end }
  end,
  path = function(_, _, tg) return ("tg%d.bank"):format(tg) end,
}
H.voice_bank = value_handler(Bank)

-- Voice up or down in a TG, changing the bank at the ends
local function step_program(tg, value, up)
  if not up then
    value = value - 1
    if value < 1 then
      value = VoicesPerBank
      tg_set(tg, "bank", S.bank_next(S.get(tg, "bank"), false))
    end
  else
    value = value + 1
    if value > VoicesPerBank then
      value = 1
      tg_set(tg, "bank", S.bank_next(S.get(tg, "bank"), true))
    end
  end
  tg_set(tg, "voice", value)
  return value
end

-- Program up or down, skipping empty voices. One pass round the banks at
-- most: if all are empty, it stops where it started.
local function step_program_skip(tg, up)
  local bank0, value0 = S.get(tg, "bank"), S.get(tg, "voice")
  local value, tries = value0, 0
  repeat
    value = step_program(tg, value, up)
    tries = tries + 1
  until not D.EmptyVoices[S.voice_name(tg)]
        or (value == value0 and S.get(tg, "bank") == bank0)
        or tries > (MaxVoiceBank + 1) * VoicesPerBank
  return value
end

-- (the step changes the TG's voice, and its bank at the ends: a view
-- shows the voice by name, and sets no number)
local program_ps = {}           -- [tg] = its p (made once: a redraw makes nothing)
function H.program(event)
  local tg = this_tg()
  local p = program_ps[tg]
  if not p then
    p = { min = 1, max = VoicesPerBank, undo = function() return voices_undo(tg) end,
          next = function(_, up) return step_program_skip(tg, up) end,
          send = function() midi.send_program(tg) end }       -- (the setter: next set it)
    program_ps[tg] = p
  end
  local value = edit(event, p, S.get(tg, "voice"), p.send, tg_shortcut)
  if not value then return end

  if D.EmptyVoices[S.voice_name(tg)] then
    return                      -- shown empty on an update: nothing written
  end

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
    return { names = voices_of(S.get(tg, "bank")), current = S.get(tg, "voice"),
      choose = function(k)
        note_whole(voices_undo(tg))
        tg_set(tg, "voice", k)
        midi.send_program(tg)
        redraw()
      end }
  end,
}

-- A TG setting (name: its path, M.TGParameters)
local function tg_record(r, name, tg)
  local p = M.TGParameters[name]
  return param_record(r, p, M.TGParameters, name, p and D.to_number(p, S.get(tg, name)))
end
local function tg_setter(name, tg)
  local p = M.TGParameters[name]
  return function(v) tg_set(tg, name, D.from_number(p, v)) end
end

-- A TG setting (its param: its path), at any depth of the TG's menu
local TGSetting = {
  tg = true,
  get = function(r, it, _, tg) return tg_record(r, it.param, tg) end,
  set = function(it, _, tg) return tg_setter(it.param, tg) end,
  path = function(it, _, tg) return ("tg%d.%s"):format(tg, it.param) end,
}
H.tg = value_handler(TGSetting)

---------------------------------------------------------------------------
-- The effects (fx.lua): an item per parameter, made from C++'s tables

local function fx_item(effect, param)
  local e, pn = effect.name, param.name
  -- (a log step is a ratio, not a step of the grid)
  local p = { min = param.min, max = param.max, step = not param.log and param.step or nil,
              default = param.default,
              next = function(v, up) return fx.step(param, v, up) end,
              format = function(v) return fx.text(param, v) end }
  local function set(v) fx.set(e, pn, v); flush() end
  local source = {
    get = function(r)
      local v = fx.get(e, pn)
      r.p, r.value, r.text = p, v, fx.text(param, v)
      return r
    end,
    set = function() return set end,
    path = function() return e .. "." .. pn, fx.label(e) .. " " .. fx.label(pn) end,
  }
  return { name = fx.label(pn), source = source, handler = value_handler(source) }
end

-- An effect's menu: its parameters, then the effects whose settings are
-- in its section (reverb: Dattorro's)
local function fx_menu(effect)
  local menu = {}
  for _, param in ipairs(effect.params) do menu[#menu + 1] = fx_item(effect, param) end
  for _, other in ipairs(fx.effects) do
    if other.section:match("^(.*)%.[%w_]+$") == effect.section then
      menu[#menu + 1] = { name = fx.label(other.name), handler = H.menu,
              menu = fx_menu(other), param = 0 }
    end
  end
  return menu
end

-- A modulation setting: the controller ("mod_wheel", the list's parameter)
-- and the parameter ("range")
local Modulation = {
  tg = true,
  get = function(r, it, up, tg) return tg_record(r, up .. "." .. it.param, tg) end,
  set = function(it, up, tg) return tg_setter(up .. "." .. it.param, tg) end,
  path = function(it, up, tg) return ("tg%d.%s.%s"):format(tg, up, it.param) end,
}
H.modulation = value_handler(Modulation)

local Voice = {
  tg = true,
  get = function(r, it, _, tg)
    local name = it.param
    return param_record(r, M.VoiceParameters[name], M.VoiceParameters, name, S.voice_get(tg, name))
  end,
  set = function(it, _, tg)
    local name = it.param
    return function(v) S.voice_set(tg, name, v) end
  end,
  path = function(it, _, tg) return ("tg%d.voice.%s"):format(tg, it.param) end,
}
H.voice = value_handler(Voice)

-- An operator's (the list's parameter: the operator). The wave steps
-- through waves.List (its number: the place in the list); its parameters
-- p1 and p2 are named, and held to the range, as the wave has them.
local WaveP = { min = 1, step = 1, format = function(i)
  local w = waves.List[i]
  return w and (w.label or tostring(w.id)) or tostring(i)
end }
local wave_params = setmetatable({}, { __mode = "k" })  -- [a wave's parameter] = its p
local function op_param(tg, op, name)
  if name == "wave" then
    WaveP.max = #waves.List     -- (scripts may add waves)
    return WaveP
  end
  local p = M.OPParameters[name]
  if name ~= "p1" and name ~= "p2" then return p end
  local wave = waves.find(S.voice_get(tg, ("op%d.wave"):format(op)))
  local prm = waves.param(wave, name == "p1" and 1 or 2)
  if not prm then return p end
  local wp = wave_params[prm]
  if not wp then
    wp = { min = prm.min or 0, max = prm.max, step = 1, label = prm.label }
    wave_params[prm] = wp
  end
  return wp
end
local Op = {
  tg = true,
  get = function(r, it, op, tg)
    if type(op) ~= "number" then return nil end
    local name = it.param
    local get = op_getter(tg, op)
    local v = S.voice_get(tg, ("op%d.%s"):format(op, name))
    param_record(r, op_param(tg, op, name), M.OPParameters, name, v, get)
    if name == "wave" then
      local w = waves.find(v)
      r.value = waves.index_of(w and w.id or -1) or 1
    end
    return r
  end,
  set = function(it, op, tg)
    local name = it.param
    local path = ("op%d.%s"):format(op, name)
    if name == "wave" then
      return function(i) S.voice_set(tg, path, waves.List[i] and waves.List[i].id or 0) end
    end
    return function(v) S.voice_set(tg, path, v) end
  end,
}
-- (line 2: a wave's p1 and p2 by the wave's names for them)
function Op.label(it, op, tg) return op_param(tg, op, it.param).label or it.name end
function Op.header(_, op) return "OP" .. op end
function Op.path(it, op, tg)
  return ("tg%d.op%d.%s"):format(tg, op, it.param),
         ("TG%d OP%d %s"):format(tg, op, Op.label(it, op, tg))
end
Op.shortcut = op_shortcut
H.op = value_handler(Op)

-- Asks for a performance's save, delete or export, and shows how it went once
-- it is done (it takes some passes): word and name (nil: the file's), or "Error"
-- and why. ask(done) asks for it (performance.lua's requests)
local function show_done(title, word, name, ask)
  local asked, refused
  local function done(ok, why)
    M.message(title, ok and word or "Error",
              ok and (name or asked:match("[^/]*$")) or tostring(why))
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
  show_done(title, "Saved", default and perffile.DefaultName or perfs.name(perfs.current()),
            function(done) return perfs.save_as(default, done) end)
end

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
  if not list_only then
    note_load()
    if not perfs.first(load_done) then load_done() end
  end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id)
  note_load()
  perfs.select(id, load_done)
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
      return false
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
  end
  -- a redraw starts again from the performance loaded, or asked for (not a
  -- parameter's redraw: a knob turned while browsing, or asked to delete)
  if event == Update then
    s.delete_mode = false
    s.selected_perf = perfs.wanted()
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
Values[H.performance] = {
  get = function(r, it)
    local id = own_screen(it) and s.selected_perf or perfs.current()
    r.text = pad3(perfs.bank()) .. ":" .. pad3(id) .. " " .. perfs.name(id)
    return r
  end,
  choices = function(it)
    if s.delete_mode then return nil end
    local names, ids = pick_banks(perfs.name, perfs.valid, perfs.last())
    return { names = names, current = place(ids, s.selected_perf),
      choose = function(k)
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
    local names, ids = pick_banks(perfs.bank_name, perfs.bank_valid, perfs.last_bank())
    return { names = names, current = place(ids, perf_bank()),
      choose = function(k)
        change_perf_bank(ids[k])
        redraw(Update)
      end }
  end,
}

local MasterP = { min = 0, max = 127, format = F.volume }
local MasterVolume = {
  get = function(r)
    local v = S.master_volume()
    MasterP.step = S.VolumeStep         -- (a constant a user may change)
    r.p, r.value, r.text = MasterP, v, F.volume(v)
    return r
  end,
  set = function() return S.set_master_volume end,
  path = function() return "master_volume" end,
  header = function(it) return it.name end,     -- (the item's name on line 1, none on line 2)
  label = function() return "" end,
}
H.master_volume = value_handler(MasterVolume)

-- A short message, then the screen as it was (after ms, default
-- M.MessageTime). A timed screen's follow-up waiting (the Back after
-- Store) runs after it, not instead.
function M.message(menu, param, value, ms)
  screen(menu, param, value, false, false)
  local after = s.timer and s.timer.fn
  start_timer(after or function() handle(Update) end, ms)
end

-- A value an edit from outside moved (a CC, SysEx), shown as M.message
-- does, but not while the user is at the keys (M.EditQuiet ms after one),
-- and a key does not end only it: it acts as well. (A stream of CCs, a
-- DAW's automation, made every key end the message and do no more: the
-- menus could not be moved while it ran.)
local keys_until = 0
local function edit_message(menu, param, value)
  if sched.now() < keys_until then return end
  local passive = not s.timer or s.timer.passive
  M.message(menu, param, value)
  if s.timer then s.timer.passive = passive end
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

-- The views (the menu.shown hook) redraw: the welcome came or went
local function shown_again()
  hooks.run("menu.shown", shown_lines[1], shown_lines[2], shown_lines[3])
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

-- A voice parameter that SysEx (an editor) changed, shown for a moment
-- (display.show_midi_edits) unless that parameter is on the screen
local function show_voice_edit(tg, offset, value)
  local op, f = voices.field_at(offset)
  if not f then return end              -- the name, the operators on
  local params = op ~= 0 and M.OPParameters or M.VoiceParameters
  local param = f[1]
  local it = at(s.parent, s.item)
  if not s.current and it and s.parameter == param
     and ((op == 0 and it.handler == H.voice)
    or (op ~= 0 and it.handler == H.op and s.stack[s.depth - 1].parameter == op)) then
    return                      -- on the screen: redrawn
  end
  edit_message("TG" .. tg .. (op ~= 0 and " OP" .. op or ""), f[3],
      format_value(params, param, value, op ~= 0 and op_getter(tg, op) or nil))
end

-- A value a CC moved (targets.moved: the CC map, MIDI learn), shown for a
-- moment (display.show_cc_edits) unless it is on the screen: kept here,
-- and shown by M.tick (a knob sends many a second: one screen a pass)
local cc_edit = nil             -- { t, tg }
local tg_labels = {}            -- [TG setting path] = its item's name (the menus', build)

local function show_cc_edit()
  local t, tg = cc_edit[1], cc_edit[2]
  cc_edit = nil
  if tg == "all" then tg = 1 end
  local path = type(tg) == "number" and ("tg%d.%s"):format(tg, t.name) or t.path
  local on = learn.shown()
  if on and on.path == path then return end     -- (on the screen: redrawn)
  local where = type(tg) == "number" and ("TG" .. tg) or ""
  if t.kind == "setting" then
    local p = M.TGParameters[t.name]
    local v = S.get(tg, t.name)
    edit_message(where, tg_labels[t.name] or t.name,
        p and format_value(M.TGParameters, t.name, D.to_number(p, v)) or tostring(v))
  elseif t.kind == "voice" then
    local name = t.name:match("^voice%.(.+)$") or t.name
    local op, f = S.voice_field(name)
    if not op then return end
    local params = op ~= 0 and M.OPParameters or M.VoiceParameters
    edit_message(where .. (op ~= 0 and " OP" .. op or ""), f[3],
        format_value(params, f[1], S.voice_get(tg, name), op ~= 0 and op_getter(tg, op) or nil))
  elseif t.kind == "effect" then
    local _, param = fx.find(t.effect, t.param)
    local v = t.get()
    edit_message(fx.label(t.effect), fx.label(t.param),
        param and type(v) == "number" and fx.text(param, v) or tostring(v))
  elseif t.name == "master_volume" then
    local name = "master_volume"
    for _, it in ipairs(menus.main) do
      if it.handler == H.master_volume then name = it.name end
    end
    edit_message(name, "", F.volume(S.master_volume()))
  else
    local ok, v = pcall(t.get, tg)
    edit_message(where, t.name, ok and tostring(v) or "?")
  end
end

-- Text entry, note limits, unison: modules of their own (lua/menu/)
do
  local E = {
    s = s, screen = screen, item_name = item_name,
    tg = this_tg, tg_shortcut = tg_shortcut,
    Values = Values, edit_value = edit_value, show_value = show_value,
    value_handler = value_handler, back_later = back_later,
    handle = function(event) return handle(event) end,
    flush = function() return flush() end,
    note_value = note_value, noted = noted, note_whole = note_whole,
    show_done = show_done, voice_state = voice_state, set_voice_state = set_voice_state,
    menu = M,
  }
  for _, name in ipairs { "menu.text", "menu.notes", "menu.unison" } do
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

-- All TGs at once: the value shown is TG1's. Undone as a whole state: each
-- TG's value before is its own.
local all_params = {}           -- [TG parameter] = it, undone as a whole state
local function all_param(name)
  local p = M.TGParameters[name]
  if not p then return nil end
  local a = all_params[p]
  if not a then
    local function capture()
      local values = {}
      for t = 1, s.tgs do values[t] = S.get(t, name) end
      return values
    end
    local function apply(values)
      for t, v in ipairs(values) do S.set(t, name, v) end
      flush()
    end
    a = setmetatable({ undo = function() return "all " .. name, capture, apply end },
                     { __index = p })
    all_params[p] = a
  end
  return a
end
local All = {
  get = function(r, it)
    local name = it.param
    local p = all_param(name)
    return param_record(r, p, M.TGParameters, name, p and D.to_number(p, S.get(1, name)))
  end,
  set = function(it)
    local name = it.param
    local p = all_param(name)
    return function(v)
      for t = 1, s.tgs do S.set(t, name, D.from_number(p, v)) end
      flush()
    end
  end,
  path = function(it) return "all." .. it.param, "All " .. it.name end,
}
H.all = value_handler(All)

-- The voice ("voice") or bank ("bank") of all TGs: TG1's, stepped, copied
local function all_as_tg1()
  for t = 2, s.tgs do
    S.set(t, "bank", S.get(1, "bank"))
    S.set(t, "voice", S.get(1, "voice"))
  end
  flush()
  midi.send_program(1)
end
function H.all_voice(event)
  local function next_value(_, up)
    if s.parameter == "voice" then return step_program_skip(1, up) end
    tg_set(1, "bank", S.bank_next(S.get(1, "bank"), up))
    tg_set(1, "voice", S.get(1, "voice"))
    return 1
  end
  local p = { min = 1, max = VoicesPerBank, next = next_value,
              undo = function() return voices_undo(1, s.tgs) end }
  if not edit(event, p, 1, all_as_tg1) then return end
  local bank, voice = S.get(1, "bank"), S.get(1, "voice")
  local text = s.parameter == "voice" and S.voice_name(1) or S.bank_name(bank)
  screen(parent_name(), pad3(bank) .. ":" .. pad3(voice), text, true, true)
end
Values[H.all_voice] = { choices = function(it)
  local voice = it.param == "voice"
  local c = (voice and Values[H.program] or Bank).choices(nil, nil, 1)
  c.choose = function(k)
    note_whole(voices_undo(1, s.tgs))
    tg_set(1, it.param, voice and k or c.ids[k])
    all_as_tg1()
    redraw(Update)
  end
  return c
end }

-- Store the TG's voice: Down/Up choose the voice, the shortcuts the bank,
-- Select stores it there (overwriting the voice shown)
function H.store(event)
  local tg = this_tg()
  if event == Update then
    s.store_bank = S.get(tg, "bank")
    s.store_voice = S.get(tg, "voice")
  elseif event == StepDown or event == StepUp then
    s.store_voice = step(s.store_voice, { min = 1, max = VoicesPerBank, step = 1 }, event)
  elseif is_shortcut(event) then
    s.store_bank = S.bank_next(s.store_bank, event == PressAndStepUp)
  elseif event == Select then
    local ok, err = S.store_voice(tg, s.store_bank, s.store_voice)
    if not ok then log.warn("store: %s", tostring(err)) end
    flush()                     -- the redraw it asks for, before the message
    screen("TG" .. tg, ok and "Stored" or "Error",
      pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " " .. S.voice_name(tg),
      false, false)
    back_later()
    return
  elseif event ~= UpdateParameter then
    return
  end
  screen("TG" .. tg, item_name(),
    pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " "
      .. S.bank_voice_name(s.store_bank, s.store_voice),
    s.store_voice > 1, s.store_voice < VoicesPerBank)
end

-- Randomize: Select makes it (a random voice for the TG, "voice"; for
-- every TG, "every_tg": voices.random)
local random_voice = ffi.new("uint8_t[?]", voices.VoiceSize)
function H.randomize(event)
  local all = s.parameter == "every_tg"
  local label = all and "Every TG" or "TG" .. this_tg()
  if Redraw[event] then
    s.confirm = false
  elseif event == Select then
    local first, last = 1, s.tgs
    if not all then first, last = this_tg(), this_tg() end
    note_whole(voices_undo(first, last))
    for t = first, last do S.voice_load(t, voices.random(random_voice)) end
    flush()                     -- the redraw it asks for, before the message
    screen(label, item_name(), all and "Done" or S.voice_name(this_tg()), false, false)
    back_later()
    return
  else
    return
  end
  screen(label, item_name(), "Select: random", false, false)
end

-- MIDI learn (learn.lua), by s.parameter:
--   "learn"   Select waits for a control to move, for the parameter last
--             shown in the menus
--   "mode"    learn mode, On or Off: then each parameter shown learns the
--             control moved
--   "list"    each CC learnt in turn; Select forgets the one shown
--   "forget"  Select forgets every CC learnt
local learn_index = 1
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
function H.learn(event)
  local what = s.parameter
  if what == "mode" then
    if event == Select then             -- (flips it)
      learn.set_mode(not learn.mode())
      event = Update
    end
    return show_value(event, LearnMode)
  end
  if what == "list" then
    local list = learn.list()
    if event == StepUp then
      learn_index = learn_index + 1
    elseif event == StepDown then
      learn_index = learn_index - 1
    elseif event == Select and list[learn_index] then
      local e = list[learn_index]
      learn.forget(e.channel, e.cc)
      M.message("CC" .. e.cc, "Forgotten", e.name)
      return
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
    return
  end
  if event == Select then
    if what == "forget" then
      learn.forget()
      screen(parent_name(), item_name(), "Done", false, false)
      back_later()
      return
    end
    if learn.current() then learn.arm() end
  elseif not Redraw[event] then
    return
  end
  if what == "forget" then
    screen(parent_name(), item_name(), learn.count() .. " learnt", false, false)
    return
  end
  local t = learn.current()
  if not t then
    screen(parent_name(), item_name(), "Edit one first", false, false)
  elseif learn.armed() then
    screen("", "Move a control", t.name, false, false)
  else
    screen(item_name(), "Select:", t.name, false, false)
  end
end
Values[H.learn] = LearnMode

-- The problems (fault.problems: a setting, a performance or a script not
-- valid, an error), oldest first, to see without a serial console: turn
-- through them, a problem's text a screen at a time; Select writes the
-- whole log to the card (logging.File)

-- text in pieces of at most width characters, broken at spaces where it can
local function pages(text, width)
  local out, line = {}, ""
  for word in text:gmatch("%S+") do
    while #word > width do                      -- (a word wider than the screen)
      if #line > 0 then out[#out + 1] = line; line = "" end
      out[#out + 1] = word:sub(1, width)
      word = word:sub(width + 1)
    end
    if #line == 0 then line = word
    elseif #line + 1 + #word <= width then line = line .. " " .. word
    else out[#out + 1] = line; line = word end
  end
  if #line > 0 or #out == 0 then out[#out + 1] = line end
  return out
end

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
    for _, text in ipairs(pages(p.text, width)) do all[#all + 1] = { i, p.where, text } end
  end
  problem_page = util.clamp(problem_page, 1, #all)
  local page = all[problem_page]
  screen(("%d/%d"):format(page[1], #list), page[2], page[3], problem_page > 1, problem_page < #all)
end

---------------------------------------------------------------------------
-- Program, bank and TG up/down (buttons)

-- The TG whose menus are open (at any depth: a TG's list shown too), or nil
local function list_tg()
  if s.current == menus.tg then return s.parameter end
  return this_tg()
end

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
      note_whole(voices_undo(tg))
      step_program_skip(tg, event == PgmUp)
      midi.send_program(tg)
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
      note_whole(voices_undo(tg))
      set_bank(tg, S.bank_next(S.get(tg, "bank"), event == BankUp))
    end
  end
end

-- Opens TG tg's menu (wherever it is: tg_path); false if it is nowhere
local function open_tg_menu(tg)
  local path = tg_path(tg)
  if not path then return false end
  local parent, _, item = open_path(path)
  s.parent, s.current = parent, menus.tg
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

local function home()
  if s.tgs == 1 then
    -- Home is the TG1 menu if there is only one TG
    open_tg_menu(1)
  else
    s.parent, s.current = menus.root, menus.main
    s.item, s.selection, s.parameter, s.depth = 1, 1, 0, 0
  end
end

---------------------------------------------------------------------------

local function build()
  local m = D.build { H = H, fx_menu = fx_menu }
  for k in pairs(menus) do menus[k] = nil end
  for k, v in pairs(m) do menus[k] = v end

  -- Scripts add or change items here: hooks.on("menu.build", fn(menus))
  hooks.run("menu.build", menus)
  tg_labels = D.tg_labels(menus.tg or {})
end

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
  if s.timer then return end    -- (a message shows: redrawn when it goes)
  local pending = S.take_pending()
  if pending ~= 0 then
    if bit.band(pending, PendingParameter) ~= 0 then handle(UpdateParameter) end
    if bit.band(pending, PendingUpdate) ~= 0 then handle(Update) end
  end
end

-- Handles a menu event, then any redraws still asked for (tg_set and
-- setting_set do theirs at once). While a message shows (a timer, as
-- after Save or Store), a key first ends it, as its time would (back to
-- the menu, or the screen redrawn): a menu key does no more, so that it
-- does not act on a screen not yet seen (nor go back twice); the program,
-- bank, TG and Home keys then act as ever. A redraw keeps the message.
local Dismiss = { [Select] = true, [Back] = true, [StepDown] = true, [StepUp] = true,
      [PressAndStepDown] = true, [PressAndStepUp] = true }

-- The message showing ends, as its time would: true if one showed
local function dismiss()
  local t = s.timer
  if not t then return false end
  s.timer = nil
  t.fn()
  return true
end

function M.event(event)
  if not Redraw[event] then keys_until = sched.now() + M.EditQuiet * 1000 end
  if s.timer then
    if Redraw[event] then return end
    local passive = s.timer.passive
    if dismiss() and Dismiss[event] and not passive then
      flush()
      return
    end
  end
  handle(event)
  flush()
end

-- Moves the highlight of the list shown to its item i, with the events a
-- user would send (Up and Down): true if it got there
local function highlight(i)
  local menu = s.current
  if not menu or not menu[i] or unused(menu, i) then return false end
  for _ = 1, #menu do
    if s.selection == i then break end
    M.event(s.selection < i and StepUp or StepDown)
  end
  return s.selection == i
end

-- Goes to an item by name, with the events a user would send: for each
-- name of path, Up or Down to it in the menu shown, then Select. A path
-- starting with "/" starts at Home ("/TG1/Note Limits/Low"; with one TG,
-- Home is TG1's menu, and "TG1" is passed over). "TGn" where the menu
-- shown has no such item goes the way to TG n's menu (in Tone and its
-- group: "/TG9" is "/Tone/TG9-16/TG9"). A name may hold a "/"
-- ("Poly/Mono"): the longest item name that the path goes on with is
-- taken. Returns true, or nil and a message (no more events are sent).
function M.go(path)
  local rest = path
  if rest:sub(1, 1) == "/" then
    M.event(Home)
    rest = rest:sub(2)
    if s.tgs == 1 and (rest == "TG1" or rest:sub(1, 4) == "TG1/") then rest = rest:sub(5) end
  end
  while rest ~= "" do
    local menu = s.current
    if not menu then return nil, rest .. ": not in a menu" end
    local target, length = nil, 0
    for i, it in ipairs(menu) do
      local name = it.name
      if #name > length and (rest == name or rest:sub(1, #name + 1) == name .. "/") then
        target, length = i, #name
      end
    end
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

-- Where the menus are: the names of the items opened to get to the screen
-- shown, from Home ("/TG1/Cutoff" while Cutoff is edited, "/TG1" in TG1's
-- list, "/" at Home; a TG's menu as "TGn", not the way to it through Tone
-- and its group). M.go(M.path()) comes back to the same screen (the
-- highlight in a list aside: menu.current() has it).
-- The names of the items opened, frames 0 to last of the stack (from_tg:
-- those from a TG's menu on, if one was opened)
local function stack_names(last, from_tg)
  local names = {}
  for d = 0, last do
    local f = s.stack[d]
    local it = f and at(f.menu, f.selection)
    if from_tg and it and it.menu == menus.tg then names = {} end
    names[#names + 1] = it and it.name or "?"
  end
  return names
end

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
--     get = an operator's other parameters (p.format's second argument) }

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
  if k and k.min == p.min and k.max == p.max and k.names_key == p.names_key then return k end
  local steps = steps_of(p)
  k = { kind = "number", steps = steps, min = p.min, max = p.max, names_key = p.names_key }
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
  return V and record(r or {}, V, it, up, tg) or nil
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

-- The lines the menus last wrote: line 1, line 2, line 3 (the LCD's)
function M.shown_text() return shown_lines[1], shown_lines[2], shown_lines[3] end

local set_record = {}
function M.set_value(v)
  if type(v) ~= "number" or v ~= v then
    return nil, ("menu: %s is not a number"):format(tostring(v))
  end
  dismiss()                     -- (a message showing ends, as a key ends it)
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
  local set = source_of(it).set(it, up, tg)
  local u
  if p.undo then note_whole(p.undo()) else u = note_value(r.value, set) end
  set(v)
  if u then noted(u, v) end
  redraw()
  return true
end

---------------------------------------------------------------------------
-- Choosing by name (a view's list to choose from, and its search): the
-- names of what the item shown can be set to, or of the list's items.
--   { title, names = { text, ... }, current = k (the one now, or 0),
--     choose = fn(k): sets it (as the item's own setter would: undone as one
--     step) or, in a list, highlights it }

function M.choices()
  if s.current then                     -- a list: its items
    local l = M.list()
    local names, ids = {}, {}
    for _, i in ipairs(l.shown) do
      names[#names + 1] = l.items[i].name
      ids[#ids + 1] = i
    end
    return { title = l.path[#l.path] or "", names = names, current = place(ids, l.highlight),
             choose = function(k) highlight(ids[k]) end }
  end
  local it, up, tg = shown_where()
  if not it or s.timer then return nil end
  local V = source_of(it)
  if V and V.choices then
    local c = V.choices(it, up, tg)
    if c then c.title = it.name end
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
  s.parent, s.current = menus.root, menus.main
  s.item, s.selection, s.parameter, s.depth = 1, 1, 0, 0
  s.timer, s.input_active = nil, nil
  cc_edit = nil
  if s.tgs == 1 then
    home()
  end
end

-- Called from the main loop: the timers and redraws C++ asked for
function M.tick()
  local t = s.timer
  if t and sched.now() >= t.time then
    s.timer = nil
    t.fn()
  end
  if cc_edit then show_cc_edit() end

  flush()
end

do
  local function cc_moved(t, tg)
    if not cc_edit or cc_edit[1] ~= t then cc_edit = { t, tg } end
  end

  -- Subscribes fn to hook point (on), or not (off). (field: the module's
  -- single callback field the point replaces, set too while a branch still
  -- calls it: module[field] = fn or nil)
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
      if loads == 0 then M.undo_clear() end
    end, { name = "menu.undo", owner = false })
    -- a load the menus asked for: the performance it replaces, for undo
    -- (note_load), taken in the load job before it applies (first of the
    -- hooks: they may change it)
    hooks.on("performance.load", function()
      if awaiting then
        awaiting.performance = perfs.capture()
        awaiting = nil
      end
    end, { name = "menu.undo", owner = false, order = -1000 })
    -- A script added or removed a menu.build hook: build the menus again
    -- (back at the main menu)
    hooks.watch("menu.build", function()
      M.reset()
      handle(Update)
    end)
  end
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "display.show_midi_edits", "display.show_cc_edits" }, M.configure)

return M
