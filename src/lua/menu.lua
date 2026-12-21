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
--                            address put under it once the network is up
--   menu.WelcomeQuiet        (300 ms)
--   menu.WelcomeIPCheck      ms between looks for the IP address (500)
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
M.Events = { [Update] = Update, [UpdateParameter] = UpdateParameter }
for _, e in ipairs(actions.MenuEvents) do M.Events[e] = e end

local F = D.Format
local MaxVoiceBank, VoicesPerBank = D.MaxVoiceBank, D.VoicesPerBank
M.Format = D.Format
M.SettingParameters, M.TGParameters = D.SettingParameters, D.TGParameters
M.VoiceParameters, M.OPParameters = D.VoiceParameters, D.OPParameters
local columns = 16                      -- display.columns (M.reset)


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

local function voice_name(tg) return S.voice_name(tg) end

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
  seen_perf_bank = nil, -- the loaded bank when last looked at
  splash = false,
  timer = nil,          -- { time, handler }
  store_bank = nil,     -- Store: the bank and voice chosen (nil: the TG's)
  store_voice = 1,
  confirm = false,      -- Randomize: Select again to do it
  unison = {},          -- [tg] = { voices, detune, spread }
}
M.state = s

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
  if value < p.min then value = p.min elseif value > p.max then value = p.max end
  return value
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
-- applied: performance.applied is theirs, not a load from elsewhere. One
-- not applied by LoadWait (a request replaced by the next, a file not
-- read) is forgotten. awaiting: the checkpoint whose performance the
-- next load takes (before_load).
local LoadWait = 3000           -- ms
local loads, loads_until, awaiting = 0, 0, nil
local function loading()
  if loads > 0 and sched.now() > loads_until then loads, awaiting = 0, nil end
  return loads > 0
end
local function own_load()
  loads = (loading() and loads or 0) + 1
  loads_until = sched.now() + LoadWait * 1000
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
-- settings restore applies at once), and its performance taken by the
-- load job before it applies (the performance.load hook, M.start): a
-- whole capture is too slow for a key's event
local function before_load()
  checkpoint = checkpoint or require "checkpoint"
  awaiting = checkpoint.take { performance = false }
  return awaiting
end
local function load_checkpoint(cp)
  if not cp.performance then return end         -- (its load never ran: nothing changed)
  own_load()
  checkpoint.restore(cp)
end

-- Notes a performance about to be loaded by the menus, as a step to undo
local function note_load()
  note_whole("performance", before_load, load_checkpoint)
  own_load()
end

local function move(from, to, what)
  if loading() then return nil, "menu: a performance is loading" end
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
  elseif event == Update or event == UpdateParameter then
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
--     tg = true if it has a value only in a TG's menus }
-- A source may have only choices (an item with a screen of its own: the
-- performances). An item's source is it.source (value_item's, an
-- effect's), else Values[it.handler]; one with neither shows no value.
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
}
function H.setting(event)
  learn.target { path = s.parameter, name = item_name() }
  value_screen(event, Setting, parent_name())
end
Values[H.setting] = Setting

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
  return { name = spec.name, source = source, handler = function(event)
    value_screen(event, source, parent_name())
  end }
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
    elseif event ~= Update and event ~= UpdateParameter then
      return
    end
    screen(parent_name(), item_name(), format(), false, false)
  end }
end

-- A submenu for scripts: menu.submenu_item("Arpeggio", { item, ... })
function M.submenu_item(name, items)
  return { name = name, handler = H.menu, menu = items, param = 0 }
end

-- A TG's voice bank: stepped through the banks loaded; one not loaded is
-- not set (valid)
local BankP = { min = 1, max = MaxVoiceBank, step = 1, next = S.bank_next,
                undo = function() return voices_undo(this_tg()) end, valid = S.bank_valid }
local function bank_text(v) return v .. "=" .. S.bank_name(v) end
local Bank = {
  tg = true,
  get = function(r, _, _, tg)
    local v = S.get(tg, "bank")
    r.p, r.value, r.text = BankP, v, bank_text(v)
    return r
  end,
  set = function(_, _, tg)
    return function(v)
      tg_set(tg, "bank", v)
      midi.send_program(tg)
    end
  end,
}
function H.voice_bank(event) value_screen(event, Bank, "TG" .. this_tg(), tg_shortcut) end
Values[H.voice_bank] = Bank

local function pad3(n)
  return ("000" .. n):sub(-3)
end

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
  until not D.EmptyVoices[voice_name(tg)]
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

  if D.EmptyVoices[voice_name(tg)] then
    return                      -- shown empty on an update: nothing written
  end

  local bank = S.get(tg, "bank")
  local left = pad3(bank) .. ":" .. pad3(value)
  local label = "TG" .. tg
  local pad = 0
  if columns > #left + #label then pad = columns - (#left + #label) end
  screen(left .. string.rep(" ", pad) .. label, "", voice_name(tg),
    value > 1, value <= VoicesPerBank)  -- (as before: up crosses into the next bank)
end
Values[H.program] = {
  tg = true,
  get = function(r, _, _, tg)
    r.text = pad3(S.get(tg, "bank")) .. ":" .. pad3(S.get(tg, "voice")) .. " " .. voice_name(tg)
    return r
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
local function tg_parameter(event, V, tg, name)
  learn.target { path = ("tg%d.%s"):format(tg, name), name = "TG" .. tg .. " " .. item_name() }
  value_screen(event, V, "TG" .. tg, tg_shortcut)
end

-- A TG setting (its param: its path), at any depth of the TG's menu
local TGSetting = {
  tg = true,
  get = function(r, it, _, tg) return tg_record(r, it.param, tg) end,
  set = function(it, _, tg) return tg_setter(it.param, tg) end,
}
function H.tg(event) return tg_parameter(event, TGSetting, this_tg(), s.parameter) end
Values[H.tg] = TGSetting

---------------------------------------------------------------------------
-- The effects (fx.lua): an item per parameter, made from C++'s tables

-- "high_damp" as a menu shows it: "High damp"; "eq" and "q" in capitals
-- (menus.FXLabels: those that would not fit)
local function fx_label(name)
  if D.FXLabels[name] then return D.FXLabels[name] end
  name = name:gsub("_", " "):gsub("^eq$", "EQ"):gsub(" q$", " Q")
  return name:sub(1, 1):upper() .. name:sub(2)
end
M.fx_label = fx_label

-- A value as the display shows it: a choice's name, else the number (as
-- many places as the step has; log steps: 3 figures) and the unit
function M.fx_text(param, v)
  if param.switch then return v >= 0.5 and "On" or "Off" end
  if param.choices then return fx_label(param.choices[v + 1] or tostring(v)) end
  local text
  if param.log then
    local a = math.abs(v)
    text = a >= 100 and ("%d"):format(math.floor(v + 0.5))
      or a >= 10 and ("%.1f"):format(v) or ("%.2f"):format(v)
  else
    local places = 0
    local st = param.step
    while places < 4 and math.abs(st - math.floor(st + 0.5)) > 1e-6 do
      st = st * 10
      places = places + 1
    end
    text = ("%." .. places .. "f"):format(v)
  end
  if text:match("%.") then text = text:gsub("0+$", ""):gsub("%.$", "") end
  return param.unit ~= "" and text .. " " .. param.unit or text
end

-- The next value up or down: on the step's grid (a value between steps
-- goes to the next one), or (log) times or over the step's ratio, to 3
-- figures
function M.fx_step(param, v, up)
  local n
  if param.log then
    n = up and v * param.step or v / param.step
    local r = tonumber(("%.3g"):format(n))
    if (up and r > v) or (not up and r < v) then n = r end
  else
    local q = v / param.step
    n = (up and math.floor(q + 1e-6) + 1 or math.ceil(q - 1e-6) - 1) * param.step
  end
  return math.max(param.min, math.min(param.max, n))
end

local function fx_item(effect, param)
  local e, pn = effect.name, param.name
  -- (a log step is a ratio, not a step of the grid)
  local p = { min = param.min, max = param.max, step = not param.log and param.step or nil,
              default = param.default,
              next = function(v, up) return M.fx_step(param, v, up) end,
              format = function(v) return M.fx_text(param, v) end }
  local function set(v) fx.set(e, pn, v); flush() end
  local source = {
    get = function(r)
      local v = fx.get(e, pn)
      r.p, r.value, r.text = p, v, M.fx_text(param, v)
      return r
    end,
    set = function() return set end,
  }
  return { name = fx_label(pn), source = source, handler = function(event)
    learn.target { path = e .. "." .. pn, name = fx_label(e) .. " " .. fx_label(pn) }
    value_screen(event, source, parent_name())
  end }
end

-- An effect's menu: its parameters, then the effects whose settings are
-- in its section (reverb: Dattorro's)
local function fx_menu(effect)
  local menu = {}
  for _, param in ipairs(effect.params) do menu[#menu + 1] = fx_item(effect, param) end
  for _, other in ipairs(fx.effects) do
    if other.section:match("^(.*)%.[%w_]+$") == effect.section then
      menu[#menu + 1] = { name = fx_label(other.name), handler = H.menu,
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
}
function H.modulation(event)
  return tg_parameter(event, Modulation, this_tg(), s.stack[s.depth - 1].parameter .. "." .. s.parameter)
end
Values[H.modulation] = Modulation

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
}
function H.voice(event)
  local tg = this_tg()
  learn.target { path = ("tg%d.voice.%s"):format(tg, s.parameter), name = "TG" .. tg .. " " .. item_name() }
  value_screen(event, Voice, "TG" .. tg, tg_shortcut)
end
Values[H.voice] = Voice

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
  local prm = waves.param(waves.find(S.voice_get(tg, ("op%d.wave"):format(op))), name == "p1" and 1 or 2)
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
function H.op(event)
  local tg = this_tg()
  local op = s.stack[s.depth - 1].parameter
  local name = op_param(tg, op, s.parameter).label or item_name()      -- (a wave's p1, p2)
  learn.target { path = ("tg%d.op%d.%s"):format(tg, op, s.parameter),
                 name = ("TG%d OP%d %s"):format(tg, op, name) }
  value_screen(event, Op, "OP" .. op, op_shortcut, name)
end
Values[H.op] = Op

-- Overwrite ("overwrite") or save as the default ("default"): at once, showing the
-- performance's name (the Save menu shows it on Overwrite too). "export":
-- the patch editor's JSON, in SD:/export (performance.export_current)
function H.save(event)
  if event ~= Update then return end
  if s.parameter == "export" then
    local path = perfs.export_current() -- (a failed write is logged)
    screen(item_name(), "Exported", path:match("[^/]*$"), false, false)
    start_timer(function() handle(Back) end)
    return
  end

  local default = s.parameter == "default"
  local name = default and perffile.DefaultName or perfs.name(perfs.current())
  local ok = perfs.save_as(default)
  screen(item_name(), ok and "Saved" or "Error", name, false, false)
  start_timer(function() handle(Back) end)
end

local function select_to_load()
  return M.config ~= nil and M.config.performance.select_to_load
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

local function perf_valid(id) return perfs.valid(id) end
local function bank_valid(bank) return perfs.bank_valid(bank) end

-- The performance bank the menus show follows the loaded one when that
-- changes (at the start, or by MIDI); else it is the one last chosen
local function perf_bank()
  local loaded = perfs.bank()
  if loaded ~= s.seen_perf_bank then
    s.seen_perf_bank = loaded
    s.selected_perf_bank = loaded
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
    perfs.first()
  end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id)
  note_load()
  perfs.select(id)
end

-- The performance menu (H.performance) in three parts: browsing (and
-- loading, or asking to delete), confirming a delete, and drawing the
-- performance value. The first two return false when the event is not
-- theirs or the screen is already drawn; browsing returns the value too.
local function perf_browse(event, value)
  local to_load = select_to_load()
  if event == Update or event == UpdateParameter then
    -- nothing
  elseif event == StepDown or event == StepUp then
    value = next_valid(value, value, perfs.last(), event == StepUp, perf_valid)
    s.selected_perf = value
    if not to_load and s.parameter == "load" then
      load_perf(value)
    end
  elseif is_shortcut(event) then
    local bank = perf_bank()
    change_perf_bank(next_valid(bank, bank, perfs.last_bank(),
              event == PressAndStepUp, bank_valid), to_load)
  elseif event == Select then
    if s.parameter == "load" then
      if to_load then load_perf(value) end
    elseif s.parameter == "delete" and perf_valid(value) then
      s.delete_mode = true
      s.confirm_delete = false
    end
  else
    return false
  end
  return true, value
end

local function perf_confirm_delete(event, value)
  if event == Update or event == UpdateParameter then
    -- nothing
  elseif event == StepDown or event == StepUp then
    s.confirm_delete = event == StepUp
  elseif event == Select then
    s.delete_mode = false
    if s.confirm_delete then
      s.selected_perf = 1
      s.confirm_delete = false
      local ok = perfs.delete(value)
      screen("", "Delete", ok and "Completed" or "Error", false, false)
      s.splash = true
      start_timer(function()
        s.splash = false
        handle(Update)
      end)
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
  if not perf_valid(s.selected_perf) then
    -- a bank change left the selection out of step
    s.selected_perf = perfs.current()
  end
  -- the selection as it was: a redraw shows it, then starts again from
  -- the performance loaded (not a parameter's redraw: a knob turned
  -- while browsing, or asked to delete)
  local value = s.selected_perf
  if event == Update then
    s.delete_mode = false
    s.selected_perf = perfs.current()
  end
  if s.splash then return end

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
    value = next_valid(value, start, last, event == StepUp, bank_valid)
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

local MasterP = { min = 0, max = 127, format = F.volume }
local MasterVolume = {
  get = function(r)
    local v = S.master_volume()
    MasterP.step = S.VolumeStep         -- (a constant a user may change)
    r.p, r.value, r.text = MasterP, v, F.volume(v)
    return r
  end,
  set = function() return S.set_master_volume end,
}
function H.master_volume(event)                 -- (both arrows always, as the LCD has had them)
  if edit_value(event, MasterVolume) then
    screen("Master Volume", "", value_now(MasterVolume).text, true, true)
  end
end
Values[H.master_volume] = MasterVolume

-- A short message, then the screen as it was (after ms, default
-- M.MessageTime). A timed screen's follow-up waiting (a splash's end, the
-- Back after a save) runs after it, not instead.
function M.message(menu, param, value, ms)
  screen(menu, param, value, false, false)
  local after = s.timer and s.timer.fn
  start_timer(after or function() handle(Update) end, ms)
end

-- The welcome (M.welcome). The input hook stays until an input comes
-- M.WelcomeQuiet ms after the last one it used up.
local quiet_until = 0           -- (sched.now's time)

-- Someone sees the welcome: on the display, or in a view of the menus on
-- the HDMI screen (menuview.views; looked at only if it is loaded: the
-- menus do not load the screen's code)
local function welcome_seen()
  local view = package.loaded.menuview
  return M.config.display.type ~= "none" or (type(view) == "table" and view.views > 0)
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
-- Pi's IP address goes under it once the network is up (looked for every
-- M.WelcomeIPCheck ms while the welcome shows); with a "\n" the text is all
-- the user's
M.WelcomeIPCheck = 500
local function welcome_setting(text)
  M.welcome(text)
  if not text or text == "" or text:find("\n", 1, true) then return end
  local lines = display.welcome_lines()
  local task
  local function ip()
    if display.welcome_lines() ~= lines then return task:cancel() end   -- (ended, or another welcome)
    if bit.band(native.md_net_state(), 4) == 0 then return end         -- (not up yet)
    local n = native.md_net_ip()
    if n == 0 then return end
    lines = { lines[1], require("net").format_ip(n) }
    display.welcome(lines)
    shown_again()
    task:cancel()
  end
  task = sched.every(M.WelcomeIPCheck, ip)
  ip()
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
  local op, f, params
  if offset < voices.Common then
    op = 6 - math.floor(offset / voices.OpSize) -- OP6 first
    for _, x in ipairs(voices.OpFields) do
      if x[2] == offset % voices.OpSize then f = x end
    end
    params = M.OPParameters
  else
    op, f, params = 0, voices.FieldAt[offset], M.VoiceParameters
  end
  if not f then return end              -- the name, the operators on
  local param = f[1]
  local it = at(s.parent, s.item)
  if not s.current and it and s.parameter == param
     and ((op == 0 and it.handler == H.voice)
    or (op ~= 0 and it.handler == H.op and s.stack[s.depth - 1].parameter == op)) then
    return                      -- on the screen: redrawn
  end
  M.message("TG" .. tg .. (op ~= 0 and " OP" .. op or ""), f[3],
      format_value(params, param, value, op ~= 0 and op_getter(tg, op) or nil))
end

-- A value a CC moved (targets.moved: the CC map, MIDI learn), shown for a
-- moment (display.show_cc_edits) unless it is on the screen: kept here,
-- and shown by M.tick (a knob sends many a second: one screen a pass)
local cc_edit = nil             -- { t, tg }
local tg_labels = nil           -- [TG setting path] = its item's name (the menus')
local function tg_label(name)
  if not tg_labels then
    tg_labels = {}
    local function walk(menu, depth)
      for _, it in ipairs(menu) do
        if it.handler == H.tg and type(it.param) == "string" and not tg_labels[it.param] then
          tg_labels[it.param] = it.name
        end
        if type(it.menu) == "table" and depth < 8 then walk(it.menu, depth + 1) end
      end
    end
    walk(menus.tg or {}, 1)
  end
  return tg_labels[name]
end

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
    M.message(where, tg_label(t.name) or t.name,
        p and format_value(M.TGParameters, t.name, D.to_number(p, v)) or tostring(v))
  elseif t.kind == "voice" then
    local op, f = S.voice_field(t.name:match("^voice%.(.+)$") or t.name)
    if not op then return end
    local params = op ~= 0 and M.OPParameters or M.VoiceParameters
    M.message(where .. (op ~= 0 and " OP" .. op or ""), f[3],
        format_value(params, f[1], S.voice_get(tg, t.name:match("^voice%.(.+)$") or t.name),
          op ~= 0 and op_getter(tg, op) or nil))
  elseif t.kind == "effect" then
    local _, param = fx.find(t.effect, t.param)
    local v = t.get()
    M.message(fx_label(t.effect), fx_label(t.param),
        param and type(v) == "number" and M.fx_text(param, v) or tostring(v))
  elseif t.name == "master_volume" then
    M.message("Master Volume", "", F.volume(S.master_volume()))
  else
    local ok, v = pcall(t.get, tg)
    M.message(where, t.name, ok and tostring(v) or "?")
  end
end

-- Text entry, note limits, unison: modules of their own (lua/menu/)
do
  local E = {
    s = s, S = S, F = F, display = screen, item_name = item_name,
    tg = this_tg, tg_shortcut = tg_shortcut,
    Values = Values, edit_value = edit_value, value_now = value_now, value_screen = value_screen,
    start_timer = start_timer, voice_name = voice_name,
    handle = function(event) return handle(event) end,
    flush = function() return flush() end,
    note_value = note_value, noted = noted, menu = M,
  }
  for _, name in ipairs { "menu.text", "menu.notes", "menu.unison" } do
    require(name).install(H, E)
  end
end

-- A source of an item that steps through names (a TG's): names() the
-- names, get(tg, param) the value now, set(tg, param, value) to change it,
-- label(i, value) what to show (i: its place in names, 0 if it is not one
-- of them: a file's or a script's, shown as it is until stepped off, and
-- back when that is undone). Its number is i.
local function names_source(names_of, get, set, label)
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p, set at each read
  return {
    tg = true,
    get = function(r, it, _, tg)
      local names, value = names_of(), get(tg, it.param)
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
      local names, was = names_of(), get(tg, param)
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
local function list_edit(event, V) value_screen(event, V, "TG" .. this_tg(), tg_shortcut) end

-- The MIDI inputs the TG plays from (midi.tg_device): Any, or one device;
-- a list set otherwise (a file, a script) shows as it is until stepped off.
-- The list is made again only when a device is added (they are never
-- taken away: events.devices)
local device_list, devices_seen = nil, 0
local function device_names()
  if not device_list or native.md_ev_device_name(devices_seen)[0] ~= 0 then
    local all = events.devices()
    devices_seen = #all
    device_list = { "" }
    for _, name in ipairs(all) do
      if name ~= "ui" then device_list[#device_list + 1] = name end
    end
  end
  return device_list
end
local Device = names_source(device_names, function(tg) return midi.tg_device_text(tg) end,
  function(tg, _, name) midi.tg_device(tg, name) end,
  function(_, text) return text == "" and "Any" or text end)
function H.device(event) list_edit(event, Device) end
Values[H.device] = Device

-- A response (lua/response.lua): param is its source (response.Sources).
-- Steps through response.Shapes; a table (from a file, a script) shows as
-- "Custom" until stepped off.
local Response = names_source(function() return response.Shapes end, response.get, response.set,
  function(i, text) return i > 0 and (D.ShapeNames[text] or text) or "Custom" end)
function H.response(event) list_edit(event, Response) end
Values[H.response] = Response

-- The TG's output delay, ms (a layered TG a little behind another). Steps
-- of 0.1 ms below 1 ms, 1 ms up to 20, then 5 ms; a value between steps
-- (from a file or a script) goes to the next step. The steps are counted
-- in hundredths of a ms, so that they are exact.
local function hundredths(ms) return util.round(ms * 100) end
local function delay_next(ms, up)
  local h, step = hundredths(ms), nil
  if up then
    step = h < 100 and 10 or h < 2000 and 100 or 500
    return (math.floor(h / step) + 1) * step / 100
  end
  step = h <= 100 and 10 or h <= 2000 and 100 or 500
  return (math.ceil(h / step) - 1) * step / 100
end

local function delay_text(ms)
  local h = hundredths(ms)
  if h % 100 == 0 then return ("%d ms"):format(h / 100) end
  return (("%.2f"):format(h / 100):gsub("0$", "")) .. " ms"
end

local DelayP = { min = 0, max = S.DelayMax, next = delay_next, format = delay_text }
local Delay = {
  tg = true,
  get = function(r, _, _, tg)
    local ms = hundredths(S.tg_state(tg).delay) / 100
    r.p, r.value, r.text = DelayP, ms, delay_text(ms)
    return r
  end,
  set = function(_, _, tg) return function(ms) tg_set(tg, "delay_ms", ms) end end,
}
function H.tg_delay(event) value_screen(event, Delay, "TG" .. this_tg(), tg_shortcut) end
Values[H.tg_delay] = Delay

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
}
function H.all(event) value_screen(event, All, "All TGs") end
Values[H.all] = All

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
  local text = s.parameter == "voice" and voice_name(1) or S.bank_name(bank)
  screen("All TGs", pad3(bank) .. ":" .. pad3(voice), text, true, true)
end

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
      pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " " .. voice_name(tg),
      false, false)
    start_timer(function() handle(Back) end)
    return
  elseif event ~= UpdateParameter then
    return
  end
  screen("TG" .. tg, item_name(),
    pad3(s.store_bank) .. ":" .. pad3(s.store_voice) .. " "
      .. S.bank_voice_name(s.store_bank, s.store_voice),
    s.store_voice > 1, s.store_voice < VoicesPerBank)
end

-- Randomize: Select makes it (a random voice for the TG, parameter 0; a
-- random voice for every TG, 1): each field as its random says
-- (voices.lua), kept to the engine's range
local random_voice = ffi.new("uint8_t[156]")
local function random_value(f, r)
  local x = f.random
  if type(x) == "table" then x = r(x[1], x[2])
  elseif type(x) == "function" then x = x(r)
  elseif x == nil then x = r(0, voices.field_max(f)) end
  return math.min(x, voices.field_max(f))
end
local function randomize_voice(tg)
  local r = math.random
  for op = 0, 5 do
    for _, f in ipairs(voices.OpFields) do
      if f[2] < voices.OpSize then random_voice[op * voices.OpSize + f[2]] = random_value(f, r) end
    end
  end
  for _, f in ipairs(voices.VoiceFields) do random_voice[f[2]] = random_value(f, r) end
  local name = "RANDOM " .. ("%03d"):format(r(0, 999))
  for i = 0, voices.NameSize - 1 do random_voice[voices.NameOffset + i] = name:byte(i + 1) end
  random_voice[voices.OpsOn] = 63
  S.voice_load(tg, random_voice)
end

function H.randomize(event)
  local all = s.parameter == "every_tg"
  local label = all and "Every TG" or "TG" .. this_tg()
  if event == Update or event == UpdateParameter then
    s.confirm = false
  elseif event == Select then
    local first, last = 1, s.tgs
    if not all then first, last = this_tg(), this_tg() end
    note_whole(voices_undo(first, last))
    for t = first, last do randomize_voice(t) end
    flush()                     -- the redraw it asks for, before the message
    screen(label, item_name(), all and "Done" or voice_name(this_tg()), false, false)
    start_timer(function() handle(Back) end)
    return
  else
    return
  end
  screen(label, item_name(), "Select: random", false, false)
end

-- A MIDI thru route's input ("1.from") or output ("1.to"): off, a MIDI
-- device registered so far (events.devices: those plugged in since boot),
-- or the one the route has; a PC keyboard (ukbd) is not an output
function H.thru(event)
  local r, side = s.parameter:match("^(%d+)%.(%a+)$")
  r = tonumber(r)
  local which = side == "from" and 1 or 2
  s.thru_half = s.thru_half or {}
  local half = s.thru_half[r]
  local list = { "" }
  local function add(d)
    if d == "" or d == "ui" or (which == 2 and d:match("^ukbd")) then return end
    for _, x in ipairs(list) do if x == d then return end end
    list[#list + 1] = d
  end
  for _, d in ipairs(events.devices()) do add(d) end
  add(midi.thru[r][which])
  if half and half[which] then add(half[which]) end
  local now = midi.thru[r][which]
  local i = 1
  for k, d in ipairs(list) do if d == now then i = k end end
  if event == StepDown or event == StepUp then
    i = step(i, { min = 1, max = #list, step = 1 }, event)
    local route = { midi.thru[r][1], midi.thru[r][2] }
    route[which] = list[i]
    -- a route is set once both ends are: keep the half chosen
    half = half or {}
    s.thru_half[r] = half
    half[which] = list[i]
    local other = half[3 - which] or route[3 - which]
    if which == 1 then midi.set_thru(r, list[i], other)
    else midi.set_thru(r, other, list[i]) end
  elseif event ~= Update and event ~= UpdateParameter then
    return
  end
  local shown = (half and half[which]) or midi.thru[r][which]
  screen(parent_name(), item_name(), shown == "" and "Off" or shown, true, true)
end

-- MIDI learn (learn.lua), by s.parameter:
--   "learn"   Select waits for a control to move, for the parameter last
--             shown in the menus
--   "mode"    learn mode, On or Off: then each parameter shown learns the
--             control moved
--   "list"    each CC learnt in turn; Select forgets the one shown
--   "forget"  Select forgets every CC learnt
local learn_index = 1
function H.learn(event)
  local what = s.parameter
  if what == "mode" then
    if event == Select then
      learn.set_mode(not learn.mode())
    elseif event == StepUp or event == StepDown then
      learn.set_mode(event == StepUp)
    elseif event ~= Update and event ~= UpdateParameter then
      return
    end
    screen(parent_name(), item_name(), learn.mode() and "On" or "Off", learn.mode(), not learn.mode())
    return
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
    elseif event ~= Update and event ~= UpdateParameter then
      return
    end
    if #list == 0 then
      screen(parent_name(), item_name(), "None", false, false)
      return
    end
    learn_index = math.max(1, math.min(#list, learn_index))
    local e = list[learn_index]
    local cc = ("CC%d ch%d"):format(e.cc, e.channel)
    screen(cc, e.mode and "rel" or "", e.name, learn_index > 1, learn_index < #list)
    return
  end
  if event == Select then
    if what == "forget" then
      learn.forget()
      screen(parent_name(), item_name(), "Done", false, false)
      start_timer(function() handle(Back) end)
      return
    end
    if learn.current() then learn.arm() end
  elseif event ~= Update and event ~= UpdateParameter then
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
  elseif event ~= Update and event ~= UpdateParameter then
    return
  end
  if #list == 0 then
    screen(parent_name(), item_name(), "None", false, false)
    return
  end
  local width = math.max(display.get_columns() - 2, 1)       -- (the arrows)
  local all = {}
  for i, p in ipairs(list) do
    for _, text in ipairs(pages(p.text, width)) do all[#all + 1] = { i, p.where, text } end
  end
  problem_page = math.max(1, math.min(#all, problem_page))
  local page = all[problem_page]
  screen(("%d/%d"):format(page[1], #list), page[2], page[3], problem_page > 1, problem_page < #all)
end

---------------------------------------------------------------------------
-- Program, bank and TG up/down (buttons)

-- The TG whose menus are open (at any depth), else TG1
local function current_tg()
  if s.current == menus.tg then return s.parameter end
  return this_tg() or 1
end

local function perf_select_channel_on()
  return perfs.select_channel() ~= Disabled
end

local function pgm_up_down(event)
  if perf_select_channel_on() then
    local value = perfs.current()
    value = next_valid(value, value, perfs.last(), event == PgmUp, perf_valid)
    s.selected_perf = value
    load_perf(value)
  else
    local tg = current_tg()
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
    bank = next_valid(bank, bank, perfs.last_bank(), event == BankUp, bank_valid)
    change_perf_bank(bank)
  else
    local tg = current_tg()
    if tg <= s.tgs then
      note_whole(voices_undo(tg))
      local bank = S.get(tg, "bank")
      tg_set(tg, "bank", S.bank_next(bank, event == BankUp))
      midi.send_program(tg)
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

  local tg = current_tg()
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
  local m = D.build { H = H, fx_label = fx_label, fx_menu = fx_menu }
  for k in pairs(menus) do menus[k] = nil end
  for k, v in pairs(m) do menus[k] = v end

  -- Scripts add or change items here: hooks.on("menu.build", fn(menus))
  hooks.run("menu.build", menus)
end

-- Handles a menu event
function handle(event)
  if event ~= Update and event ~= UpdateParameter and trace.enabled("menu") then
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
  if s.timer then
    if event == Update or event == UpdateParameter then return end
    if dismiss() and Dismiss[event] then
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
function M.path()
  local names = {}
  for d = 0, s.depth - 1 do
    local f = s.stack[d]
    local it = f and at(f.menu, f.selection)
    if it and it.menu == menus.tg then names = {} end
    names[#names + 1] = it and it.name or "?"
  end
  return "/" .. table.concat(names, "/")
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
  local path = {}
  for d = 0, s.depth - (editing and 2 or 1) do
    local f = s.stack[d]
    local it = f and at(f.menu, f.selection)
    path[#path + 1] = it and it.name or "?"
  end
  return { items = items, shown = shown, highlight = editing and s.item or s.selection,
           editing = editing, path = path }
end

function M.value_at(i, r)
  local it, up, tg
  if s.current then
    it, up = at(s.current, i), s.parameter
    tg = s.current == menus.tg and s.parameter or this_tg()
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

local function redraw(event)
  handle(event or UpdateParameter)
  flush()
end

local set_record = {}
function M.set_value(v)
  if type(v) ~= "number" or v ~= v then return nil, ("menu: %s is not a number"):format(tostring(v)) end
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
local function voices_of(bank)
  local names = {}
  for v = 1, VoicesPerBank do names[v] = pad3(v) .. " " .. S.bank_voice_name(bank, v) end
  return names
end

-- The choices of the items whose values are not their steps' names (the
-- sources' choices; the performances' items have no other source)
Values[H.program].choices = function(_, _, tg)
  return { names = voices_of(S.get(tg, "bank")), current = S.get(tg, "voice"),
    choose = function(k)
      note_whole(voices_undo(tg))
      tg_set(tg, "voice", k)
      midi.send_program(tg)
      redraw()
    end }
end
Bank.choices = function(_, _, tg)
  local names, ids = pick_banks(S.bank_name, S.bank_valid, MaxVoiceBank)
  return { names = names, current = place(ids, S.get(tg, "bank")),
           choose = function(k) M.set_value(ids[k]) end }
end
Values[H.all_voice] = { choices = function(it)
  local function chosen(name, v)
    note_whole(voices_undo(1, s.tgs))
    tg_set(1, name, v)
    all_as_tg1()
    redraw(Update)
  end
  if it.param == "voice" then
    return { names = voices_of(S.get(1, "bank")), current = S.get(1, "voice"),
             choose = function(k) chosen("voice", k) end }
  end
  local names, ids = pick_banks(S.bank_name, S.bank_valid, MaxVoiceBank)
  return { names = names, current = place(ids, S.get(1, "bank")),
           choose = function(k) chosen("bank", ids[k]) end }
end }
Values[H.performance] = { choices = function(it)
  if s.delete_mode or s.splash then return nil end
  local names, ids = pick_banks(perfs.name, perf_valid, perfs.last())
  return { names = names, current = place(ids, s.selected_perf),
    choose = function(k)
      s.selected_perf = ids[k]
      if it.param == "load" then load_perf(ids[k]) end
      redraw()
    end }
end }
Values[H.perf_bank] = { choices = function()
  local names, ids = pick_banks(perfs.bank_name, bank_valid, perfs.last_bank())
  return { names = names, current = place(ids, perf_bank()),
    choose = function(k)
      change_perf_bank(ids[k])
      redraw(Update)
    end }
end }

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
function M.reset(cfg)
  M.config = cfg
  columns = cfg.display.columns
  D.columns = columns
  s.tgs = native.md_tg_count()
  build()
  s.parent, s.current = menus.root, menus.main
  s.item, s.selection, s.parameter, s.depth = 1, 1, 0, 0
  s.timer, s.input_active, s.splash = nil, nil, false
  cc_edit, tg_labels = nil, nil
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

-- The display settings the menus read (again when they change: config.set)
function M.configure(cfg)
  display.Activity = cfg.display.midi_activity
  S.on_voice_edit = cfg.display.show_midi_edits and show_voice_edit or nil
  targets.on_moved = cfg.display.show_cc_edits and function(t, tg)
    if not cc_edit or cc_edit[1] ~= t then cc_edit = { t, tg } end
  end or nil
end

function M.start(cfg)
  M.config = cfg
  M.configure(cfg)
  -- what was learnt, and what the CC did before (if anything)
  -- line 1: the CC and "Learnt" (or what it did before), line 2: what
  -- it moves now
  learn.on_learnt = function(ch, cc, t, previous, mode)
    local rel = (mode == "relative" or mode == "offset") and " rel" or ""
    if previous and previous ~= t.name then
      M.message("CC" .. cc, "was " .. previous, t.name .. rel)
    else
      M.message(("CC%d ch%d"):format(cc, ch), "Learnt", t.name .. rel)
    end
  end
  learn.on_several = function()
    M.message("", "Several moved", "Move just one")
  end
  M.reset(cfg)
  ui.set_menus(M)
  welcome_setting(cfg.display.welcome)
  handle(Update)
  -- a performance loaded otherwise than by the menus (MIDI, the console):
  -- what could be undone is gone
  hooks.on("performance.applied", function()
    if loading() then loads = loads - 1 else M.undo_clear() end
  end, { name = "menu.undo", owner = false })
  -- a load the menus asked for: the performance it replaces, for undo
  -- (note_load), taken in the load job before it applies (first of the
  -- hooks: they may change it)
  hooks.on("performance.load", function()
    if awaiting and loading() then
      awaiting.performance = perfs.capture()
      awaiting = nil
    end
  end, { name = "menu.undo", owner = false, order = -1000 })
  -- A script added or removed a menu.build hook: build the menus again
  -- (back at the main menu)
  hooks.watch("menu.build", function()
    M.reset(M.config)
    handle(Update)
  end)
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "display.midi_activity", "display.show_midi_edits", "display.show_cc_edits" },
  M.configure)

return M
