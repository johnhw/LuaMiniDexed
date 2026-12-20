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

local ffi = require "ffi"
local native = require "native"
local trace = require "trace"
local perfs = require "performance"
local hooks = require "hooks"
local learn = require "learn"
local targets = require "targets"
local sched = require "sched"           -- (its clock)
local bit = require "bit"

local S = require "synth"
local fx = require "fx"
local midi = require "midi"
local perffile = require "perffile"
local ui = require "ui"
local waves = require "waves"
local actions = require "actions"
local display = require "display"
local M = {}

local PendingUpdate, PendingParameter = S.Redraw, S.RedrawParameter

-- The menu events, by name (the actions of the same names, actions.lua,
-- send them): update and update_parameter redraw
local Update, UpdateParameter = "update", "update_parameter"
local Select, Back, Home = "select", "back", "home"
local StepDown, StepUp, PressAndStepDown, PressAndStepUp = "down", "up", "press_down", "press_up"
local PgmUp, PgmDown, BankUp, BankDown = "program_up", "program_down", "bank_up", "bank_down"
local TGUp, TGDown = "tg_up", "tg_down"
M.Events = { [Update] = Update, [UpdateParameter] = UpdateParameter }
for _, e in ipairs(actions.MenuEvents) do M.Events[e] = e end

local channels = require "channels"
local Disabled = channels.Disabled
local voices = require "voices"
M.MessageTime = 1500                    -- ms a "Completed" message stays
M.ProblemTime = 6000                    -- ms the boot's problems message stays (M.show_problems)


-- The menus' data (menu/layout.lua: a card's SD:/lua/menu/layout.lua replaces it)
local D = require "menu.layout"
local config = require "config"
local fault = require "fault"
local log = require("util").logger("menu")
local events = require "events"
local response = require "response"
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
local function op_getter(tg, op)
  return function(name) return S.voice_get(tg, ("op%d.%s"):format(op, name)) end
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

-- Press and turn: the same item of the next or previous TG (the TG
-- menus are wherever menu/layout.lua puts them)
local function tg_shortcut(event)
  local tg, d = tg_frame()
  if not tg then return end
  tg = tg + (event == PressAndStepDown and -1 or 1)
  local i = tg >= 1 and tg <= s.tgs and index_of(s.stack[d].parent, menus.tg, tg)
  if i then
    s.stack[d - 1].selection = i
    s.stack[d].item = i
    s.stack[d].parameter = tg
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
-- menu.path()), t (us), before, after, apply = fn(state) }: a value's own
-- setter and the numbers before and after, or for a change of a whole
-- voice or performance (a program, a bank, Randomize, a performance
-- loaded) checkpoint.take()s (the state after taken when it is undone:
-- capture). Steps on one item less than M.UndoRun apart are one. A
-- performance loaded otherwise (MIDI, the console) clears the history;
-- CCs, OSC and scripts are not recorded.

M.UndoSteps = 200
M.UndoRun = 700000              -- us
local undo, redo = {}, {}
local menu_load_until = 0       -- (a performance the menus load: not from elsewhere)
local checkpoint                -- (required when used)

local function own_load()
  menu_load_until = sched.now() + 3000000
end

-- Notes a change about to be made to the item shown: p its range (p.undo
-- "checkpoint", or steps_only: a whole state), before its number now, set
-- its setter. Returns the step to note the value after in (a number's), or
-- nil.
local function note_change(p, before, set)
  local path, now = M.path(), sched.now()
  for k in pairs(redo) do redo[k] = nil end
  local top = undo[#undo]
  if top and top.path == path and now - top.t < M.UndoRun then
    top.t = now
    return top.capture == nil and top or nil
  end
  local step
  if p == "checkpoint" or p.steps_only or p.undo == "checkpoint" then
    checkpoint = checkpoint or require "checkpoint"
    step = { path = path, t = now, before = checkpoint.take(), capture = checkpoint.take,
             apply = function(cp) own_load(); checkpoint.restore(cp) end }
  else
    step = { path = path, t = now, before = before, after = before, apply = set, new = true }
  end
  undo[#undo + 1] = step
  if #undo > M.UndoSteps then table.remove(undo, 1) end
  return step.capture == nil and step or nil
end

-- After a number's change: its value after (a step that changed nothing
-- is dropped)
local function noted(step, after)
  if not step then return end
  step.after = after
  if step.new and after == step.before and undo[#undo] == step then undo[#undo] = nil end
  step.new = nil
end

local function move(from, to)
  local step = table.remove(from)
  if not step then return false end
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

-- Undoes the last change made through the menus (and shows its item);
-- false if there is none
function M.undo() return move(undo, redo) end
-- Makes it again; false if there is none
function M.redo() return move(redo, undo) end
-- The steps that can be undone, and redone
function M.undo_count() return #undo, #redo end
function M.undo_clear()
  for k in pairs(undo) do undo[k] = nil end
  for k in pairs(redo) do redo[k] = nil end
end

-- What every item that edits a value does with an event: steps the value
-- (p: { min, max, step }) on down and up and writes it with set(value),
-- and passes the shortcut events to shortcut(event). Returns the value to
-- show, or nil if there is nothing more to do. It also notes what is being
-- edited (s.editing: the item, p, the value, set), for M.set_value.
local function edit(event, p, value, set, shortcut)
  s.editing = { item = at(s.parent, s.item), p = p, set = set }
  if event == StepDown or event == StepUp then
    local u = note_change(p, value, set)
    value = step(value, p, event)
    set(value)
    noted(u, value)
    return value
  elseif event == Update or event == UpdateParameter then
    return value
  elseif shortcut and is_shortcut(event) then
    shortcut(event)
  end
  return nil
end

---------------------------------------------------------------------------
-- Handlers: handler(event)

local H = {}
M.handlers = H

-- An item passed over: a TG's menu, for a TG not in use
local function unused(menu, i)
  local it = at(menu, i)
  return it ~= nil and it.menu == menus.tg and it.param > s.tgs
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
    s.selection = s.selection + 1
    if not at(menu, s.selection) then
      s.selection = menu.wrap and 1 or s.selection - 1
    end
    while at(menu, s.selection + 1) and unused(menu, s.selection) do
      s.selection = s.selection + 1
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
function H.setting(event)
  local path = s.parameter
  local p = M.SettingParameters[path]
  learn.target { path = path, name = item_name() }
  local value = edit(event, p, D.to_number(p, config.get(path)),
    function(v) setting_set(path, D.from_number(p, v)) end)
  if not value then return end
  screen(parent_name(), item_name(),
    format_value(M.SettingParameters, path, D.to_number(p, config.get(path))),
    value > p.min, value < p.max)
end

-- Runs fn(...) as owner, a script (menu items run as the script that
-- made them)
local function as_owner(owner, fn, ...)
  local previous = hooks.current
  hooks.current = owner or false
  local ok, err = pcall(fn, ...)
  hooks.current = previous
  if not ok then error(err, 0) end
end

-- An item for scripts that edits a Lua value (see the menu.build hook):
--   menu.value_item { name = "Transpose", get = fn(), set = fn(v),
--                     min = -24, max = 24, step = 1, format = fn(v) }
-- set runs as the script that made the item (hooks.current), so the tasks
-- and curves it starts are the script's, and go when it is unloaded.
function M.value_item(spec)
  local format = spec.format or tostring
  local p = { min = spec.min or 0, max = spec.max or 127, step = spec.step or 1,
              default = spec.default, format = format }
  local owner = hooks.owner_now()
  local function set(v) as_owner(owner, spec.set, v) end
  return { name = spec.name, handler = function(event)
    if not edit(event, p, spec.get(), set) then return end
    local value = spec.get()
    screen(parent_name(), item_name(), format(value), value > p.min, value < p.max)
  end, value = function()
    local v = spec.get()
    return { value = v, p = p, text = format(v) }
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

function H.voice_bank(event)
  local tg = this_tg()
  local p = { min = 1, max = MaxVoiceBank, next = S.bank_next, undo = "checkpoint" }
  local value = edit(event, p, S.get(tg, "bank"), function(v)
    tg_set(tg, "bank", v)
    midi.send_program(tg)
  end, tg_shortcut)
  if not value then return end
  screen("TG" .. tg, item_name(),
    value .. "=" .. S.bank_name(value),
    value > 1, value < MaxVoiceBank)
end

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

-- (the step changes the TG's voice, and its bank at the ends)
function H.program(event)
  local tg = this_tg()
  local p = { min = 1, max = VoicesPerBank, steps_only = true,
              next = function(_, up) return step_program_skip(tg, up) end }
  local value = edit(event, p, S.get(tg, "voice"),
    function() midi.send_program(tg) end, tg_shortcut)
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

local function tg_parameter(event, tg, param)
  local p = M.TGParameters[param]
  learn.target { path = ("tg%d.%s"):format(tg, param), name = "TG" .. tg .. " " .. item_name() }
  local value = edit(event, p, D.to_number(p, S.get(tg, param)),
    function(v) tg_set(tg, param, D.from_number(p, v)) end, tg_shortcut)
  if not value then return end
  screen("TG" .. tg, item_name(),
    format_value(M.TGParameters, param, D.to_number(p, S.get(tg, param))),
    value > p.min, value < p.max)
end

-- A TG setting (s.parameter: its path), at any depth of the TG's menu
function H.tg(event) return tg_parameter(event, this_tg(), s.parameter) end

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
  local p = { min = param.min, max = param.max, step = param.step, default = param.default,
              next = function(v, up) return M.fx_step(param, v, up) end,
              format = function(v) return M.fx_text(param, v) end }
  local function set(v) fx.set(e, pn, v); flush() end
  return { name = fx_label(pn), handler = function(event)
    learn.target { path = e .. "." .. pn, name = fx_label(e) .. " " .. fx_label(pn) }
    if not edit(event, p, fx.get(e, pn), set) then return end
    local v = fx.get(e, pn)
    screen(parent_name(), item_name(), M.fx_text(param, v), v > param.min, v < param.max)
  end, value = function()
    local v = fx.get(e, pn)
    return { value = v, p = p, text = M.fx_text(param, v), choices = param.choices and true }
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

function H.modulation(event)    -- the controller ("mod_wheel") and the parameter ("range")
  return tg_parameter(event, this_tg(), s.stack[s.depth - 1].parameter .. "." .. s.parameter)
end

function H.voice(event)
  local tg = this_tg()
  local param = s.parameter
  local p = M.VoiceParameters[param]
  learn.target { path = ("tg%d.voice.%s"):format(tg, param), name = "TG" .. tg .. " " .. item_name() }
  local value = edit(event, p, S.voice_get(tg, param),
    function(v) S.voice_set(tg, param, v) end, tg_shortcut)
  if not value then return end

  screen("TG" .. tg, item_name(), format_value(M.VoiceParameters, param, value),
    value > p.min, value < p.max)
end

-- The wave (stepping through waves.List), and its parameters p1 and p2
-- (named, and held to the range, as the operator's wave has them)
local function op_wave_param(tg, op, param)
  local p = M.OPParameters[param]
  if param == "wave" then
    local w = waves.find(S.voice_get(tg, ("op%d.wave"):format(op)))
    return { min = 1, max = #waves.List, step = 1 }, waves.index_of(w and w.id or -1) or 1,
           function(i) return waves.List[i] and waves.List[i].id or 0 end
  end
  local w = waves.find(S.voice_get(tg, ("op%d.wave"):format(op)))
  local prm = waves.param(w, param == "p1" and 1 or 2)
  if not prm then return p end
  return { min = prm.min or 0, max = prm.max, step = 1, label = prm.label }
end

function H.op(event)
  local tg = this_tg()
  local op = s.stack[s.depth - 1].parameter
  local param = s.parameter
  local p = M.OPParameters[param]
  local path = ("op%d.%s"):format(op, param)
  local index, to_id
  if param == "wave" or param == "p1" or param == "p2" then p, index, to_id = op_wave_param(tg, op, param) end
  local name = p.label or item_name()
  learn.target { path = ("tg%d.%s"):format(tg, path), name = ("TG%d OP%d %s"):format(tg, op, name) }
  local value, step_at          -- (the wave: its id, and its place in the list)
  if to_id then
    step_at = edit(event, p, index, function(v) S.voice_set(tg, path, to_id(v)) end, op_shortcut)
    value = step_at and to_id(step_at)
  else
    value = edit(event, p, S.voice_get(tg, path),
      function(v) S.voice_set(tg, path, v) end, op_shortcut)
  end
  if not value then return end

  local text = format_value(M.OPParameters, param, value, op_getter(tg, op))
  value = step_at or value

  screen("OP" .. op, name, text, value > p.min, value < p.max)
end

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
    note_change("checkpoint")
    own_load()
    perfs.first()
  end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id)
  note_change("checkpoint")
  own_load()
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

function H.master_volume(event)
  local p = { min = 0, max = 127, step = S.VolumeStep }
  if not edit(event, p, S.master_volume(), S.set_master_volume) then return end
  screen("Master Volume", "", F.volume(S.master_volume()), true, true)
end

-- A short message, then the screen as it was (after ms, default
-- M.MessageTime). A timed screen's follow-up waiting (a splash's end, the
-- Back after a save) runs after it, not instead.
function M.message(menu, param, value, ms)
  screen(menu, param, value, false, false)
  local after = s.timer and s.timer.fn
  start_timer(after or function() handle(Update) end, ms)
end

-- If there were problems (fault.problems): how many, and the first (often
-- the cause of the rest), for M.ProblemTime. main.lua's boot shows them
-- once the start-up performance plays; the menu's Problems lists them.
function M.show_problems()
  local first = fault.problems[1]
  if not first then return end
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
    tg = this_tg, tg_shortcut = tg_shortcut, edit = edit,
    start_timer = start_timer, voice_name = voice_name,
    handle = function(event) return handle(event) end,
    flush = function() return flush() end,
    note_change = note_change, noted = noted, menu = M,
  }
  for _, name in ipairs { "menu.text", "menu.notes", "menu.unison" } do
    require(name).install(H, E)
  end
end

-- An item that steps through names (a TG's): get() the value now, set(name)
-- to change it, label(i, value) what to show (i: its place in names, 0 if
-- it is not one of them: a file's or a script's, shown until stepped off)
local function list_edit(event, header, names, get, set, label)
  local function find()
    local value, index = get(), 0
    for i, name in ipairs(names) do
      if name == value then index = i end
    end
    return index, value
  end
  local index = find()
  local p = { min = index == 0 and 0 or 1, max = #names, step = 1 }
  if not edit(event, p, index, function(v) if v >= 1 then set(names[v]) end end,
        tg_shortcut) then
    return
  end
  local i, value = find()
  screen(header, item_name(), label(i, value), i > 1, i < #names)
end

-- The MIDI inputs the TG plays from (midi.tg_device): Any, or one device;
-- a list set otherwise (a file, a script) shows as it is until stepped off
local function device_names()
  local names = { "" }
  for _, name in ipairs(events.devices()) do
    if name ~= "ui" then names[#names + 1] = name end
  end
  return names
end
local function device_label(i, text) return text == "" and "Any" or text end
function H.device(event)
  local tg = this_tg()
  list_edit(event, "TG" .. tg, device_names(), function() return midi.tg_device_text(tg) end,
      function(name) midi.tg_device(tg, name) end, device_label)
end

-- A response (lua/response.lua): param is its source (response.Sources). Steps through response.Shapes; a table (from a file,
-- a script) shows as "Custom" until stepped off.
local function response_label(i, text) return i > 0 and (D.ShapeNames[text] or text) or "Custom" end
function H.response(event)
  local tg = this_tg()
  local source = s.parameter
  list_edit(event, "TG" .. tg, response.Shapes, function() return response.get(tg, source) end,
      function(name) response.set(tg, source, name) end, response_label)
end

-- The TG's output delay, ms (a layered TG a little behind another). Steps
-- of 0.1 ms below 1 ms, 1 ms up to 20, then 5 ms; a value between steps
-- (from a file or a script) goes to the next step. In hundredths of a ms
-- here, so that the steps are exact.
local function delay_next(h, up)
  local step
  if up then
    step = h < 100 and 10 or h < 2000 and 100 or 500
    return (math.floor(h / step) + 1) * step
  end
  step = h <= 100 and 10 or h <= 2000 and 100 or 500
  return (math.ceil(h / step) - 1) * step
end

local function delay_text(h)
  if h % 100 == 0 then return ("%d ms"):format(h / 100) end
  return (("%.2f"):format(h / 100):gsub("0$", "")) .. " ms"
end

function H.tg_delay(event)
  local tg = this_tg()
  local function now() return math.floor(S.tg_state(tg).delay * 100 + 0.5) end
  local p = { min = 0, max = S.DelayMax * 100, next = delay_next }
  if not edit(event, p, now(), function(h) tg_set(tg, "delay_ms", h / 100) end, tg_shortcut) then
    return
  end
  local h = now()
  screen("TG" .. tg, item_name(), delay_text(h), h > 0, h < p.max)
end

-- All TGs at once: the value shown is TG1's
function H.all(event)
  local param = s.parameter
  local p = M.TGParameters[param]
  local value = edit(event, p, D.to_number(p, S.get(1, param)), function(v)
    for t = 1, s.tgs do S.set(t, param, D.from_number(p, v)) end
  end)
  flush()
  if not value then return end
  screen("All TGs", item_name(),
    format_value(M.TGParameters, param, D.to_number(p, S.get(1, param))),
    value > p.min, value < p.max)
end

-- The voice ("voice") or bank ("bank") of all TGs: TG1's, stepped, copied
function H.all_voice(event)
  local function next_value(_, up)
    if s.parameter == "voice" then return step_program_skip(1, up) end
    tg_set(1, "bank", S.bank_next(S.get(1, "bank"), up))
    tg_set(1, "voice", S.get(1, "voice"))
    return 1
  end
  local p = { min = 1, max = VoicesPerBank, next = next_value, steps_only = true }
  if not edit(event, p, 1, function()
    for t = 2, s.tgs do
      S.set(t, "bank", S.get(1, "bank"))
      S.set(t, "voice", S.get(1, "voice"))
    end
    flush()
    midi.send_program(1)
  end) then return end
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
    note_change("checkpoint")
    if all then
      for t = 1, s.tgs do randomize_voice(t) end
    else
      randomize_voice(this_tg())
    end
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
      note_change("checkpoint")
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
      note_change("checkpoint")
      local bank = S.get(tg, "bank")
      tg_set(tg, "bank", S.bank_next(bank, event == BankUp))
      midi.send_program(tg)
    end
  end
end

-- Opens TG tg's menu, item i of the main menu (one level down)
local function open_tg_menu(tg, i)
  s.parent, s.current = menus.main, menus.tg
  s.item, s.selection, s.parameter, s.depth = i, 1, tg, 1
  s.stack[0] = { parent = menus.root, menu = menus.main, item = 1, selection = i, parameter = 0 }
end

local function tg_up_down(event)
  if s.tgs <= 1 then return end

  local tg = current_tg()
  if event == TGDown then
    if tg > 1 then tg = tg - 1 end
  else
    if tg < s.tgs then tg = tg + 1 end
  end

  local i = index_of(menus.main, menus.tg, tg)
  if not i then return end
  open_tg_menu(tg, i)
  handle(Update)
end

local function home()
  if s.tgs == 1 then
    -- Home is the TG1 menu if there is only one TG
    open_tg_menu(1, index_of(menus.main, menus.tg, 1) or 1)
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
function M.event(event)
  local t = s.timer
  if t then
    if event == Update or event == UpdateParameter then return end
    s.timer = nil
    t.fn()
    if Dismiss[event] then
      flush()
      return
    end
  end
  handle(event)
  flush()
end

-- Goes to an item by name, with the events a user would send: for each
-- name of path, Up or Down to it in the menu shown, then Select. A path
-- starting with "/" starts at Home ("/TG1/Note Limits/Low"; with one TG,
-- Home is TG1's menu, and "TG1" is passed over). A name may hold a "/"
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
    if not target then return nil, ("no %s in %s"):format(rest:match("^[^/]*"), item_name()) end
    rest = rest:sub(length + 2)
    for _ = 1, #menu do
      if s.selection == target then break end
      M.event(s.selection < target and StepUp or StepDown)
    end
    if s.selection ~= target then return nil, menu[target].name .. ": not reached" end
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
-- list, "/" at Home). M.go(M.path()) comes back to the same screen (the
-- highlight in a list aside: menu.current() has it).
function M.path()
  local names = {}
  for d = 0, s.depth - 1 do
    local f = s.stack[d]
    local it = f and at(f.menu, f.selection)
    names[#names + 1] = it and it.name or "?"
  end
  return "/" .. table.concat(names, "/")
end

---------------------------------------------------------------------------
-- The values behind the items, for a view that shows a whole list (the
-- HDMI screen's: menuview.lua). A value is
--   { value = n, p = { min, max, step, default, next, steps_only, format },
--     text = as the LCD shows it, format = fn(n) -> the text of any n }
-- or { text = ... } alone (a value shown, not a number: a device, a
-- voice's name), or nil (no value: a submenu, a command).

-- A record for p and the number v (format_value's get: an operator's)
local function record(p, v, params, name, get)
  local function format(n)
    if params then return format_value(params, name, n, get) end
    return p.format and p.format(n, get) or tostring(n)
  end
  return { value = v, p = p, text = format(v), format = format }
end

-- A list_edit's value: its place in names (0: not one of them), as the
-- handler steps it
local function names_record(names, value, label)
  local index = 0
  for i, name in ipairs(names) do
    if name == value then index = i end
  end
  local p = { min = index == 0 and 0 or 1, max = #names, step = 1 }
  local function format(i) return label(i, i == 0 and value or names[i]) end
  return { value = index, p = p, text = format(index), format = format }
end

-- The value of item it, in a list whose own parameter is up (an
-- operator's list: the operator; a controller's: its name), of TG tg
local function value_of(it, up, tg)
  if it.value then return it.value() end
  local h, param = it.handler, it.param
  if h == H.tg or h == H.modulation or h == H.all then
    if h == H.modulation then param = up .. "." .. param end
    if h == H.all then tg = 1 end
    local p = M.TGParameters[param]
    if not p or not tg then return nil end
    return record(p, D.to_number(p, S.get(tg, param)), M.TGParameters, param)
  elseif h == H.setting then
    local p = M.SettingParameters[param]
    return p and record(p, D.to_number(p, config.get(param)), M.SettingParameters, param)
  elseif h == H.voice then
    local p = M.VoiceParameters[param]
    return p and tg and record(p, S.voice_get(tg, param), M.VoiceParameters, param)
  elseif h == H.op then
    if not tg or type(up) ~= "number" then return nil end
    local get = op_getter(tg, up)
    if param == "wave" or param == "p1" or param == "p2" then
      local p, index = op_wave_param(tg, up, param)
      local v = S.voice_get(tg, ("op%d.%s"):format(up, param))
      local r = { value = index or v, p = p, text = format_value(M.OPParameters, param, v, get) }
      if param == "wave" then
        r.format = function(i)
          local w = waves.List[i]
          return w and (w.label or tostring(w.id)) or tostring(i)
        end
      end
      return r
    end
    local p = M.OPParameters[param]
    return p and record(p, S.voice_get(tg, ("op%d.%s"):format(up, param)), M.OPParameters, param, get)
  elseif h == H.voice_bank and tg then
    local v = S.get(tg, "bank")
    return { value = v, p = { min = 1, max = MaxVoiceBank, step = 1 }, text = v .. "=" .. S.bank_name(v) }
  elseif h == H.program and tg then
    return { text = pad3(S.get(tg, "bank")) .. ":" .. pad3(S.get(tg, "voice")) .. " " .. voice_name(tg) }
  elseif h == H.tg_delay and tg then
    local hd = math.floor(S.tg_state(tg).delay * 100 + 0.5)
    return { value = hd, p = { min = 0, max = S.DelayMax * 100, next = delay_next }, text = delay_text(hd) }
  elseif h == H.response and tg then
    return names_record(response.Shapes, response.get(tg, param), response_label)
  elseif h == H.device and tg then
    return names_record(device_names(), midi.tg_device_text(tg), device_label)
  elseif h == H.text then
    if s.input_active == param and at(s.parent, s.item) == it then
      return { text = s.input_text, cursor = s.input_position }
    end
    return param == "voice_name" and tg and { text = voice_name(tg) } or nil
  elseif h == H.master_volume then
    local v = S.master_volume()
    return { value = v, p = { min = 0, max = 127, step = S.VolumeStep }, text = F.volume(v) }
  end
  return nil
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

-- The value of item i of M.list()'s list (nil: none). Errors are the
-- caller's (a view calls it with pcall).
function M.value_at(i)
  if s.current then
    local it = at(s.current, i)
    if not it then return nil end
    local tg = s.current == menus.tg and s.parameter or this_tg()
    return value_of(it, s.parameter, tg)
  end
  local it = at(s.parent, i)
  if not it or s.depth == 0 then return nil end
  return value_of(it, s.stack[s.depth - 1].parameter, this_tg())
end

-- What is being edited (a value's screen shown), or nil (a list): { item,
-- p, value (a record, as M.value_at's, or nil), text (the LCD's line 2) }
function M.editing()
  local e = s.editing
  local it = at(s.parent, s.item)
  if s.current or not e or e.item ~= it then return nil end
  local up = s.depth > 0 and s.stack[s.depth - 1].parameter or nil
  local ok, v = pcall(value_of, it, up, this_tg())
  return { item = it, p = e.p, value = ok and v or nil, text = shown_lines[3] }
end

-- The lines the menus last wrote: line 1, line 2 (the LCD's)
function M.shown_text() return shown_lines[1], shown_lines[2], shown_lines[3] end

-- Sets the value being edited to v (held to its range), through its own
-- setter, and redraws: as a turn of the encoder would, but to any value.
-- false: nothing is being edited, or the value only steps (a program).
function M.set_value(v)
  local e = M.editing()
  if not e or type(v) ~= "number" or v ~= v or e.p.steps_only then return false end
  local t = s.timer             -- a message showing ends, as a key ends it
  if t then
    s.timer = nil
    t.fn()
    e = M.editing()
    if not e then return false end
  end
  local p = e.p
  v = math.max(p.min, math.min(p.max, v))
  local u = note_change(p, e.value and e.value.value, s.editing.set)
  s.editing.set(v)
  noted(u, v)
  handle(UpdateParameter)
  flush()
  return true
end

-- Steps the value being edited n steps up (n < 0: down), as n turns of the
-- encoder; fine: by 1 where the step is larger (else as a step). Then the
-- current value's record. false: nothing is being edited.
function M.nudge(n, fine)
  local e = M.editing()
  if not e then return false end
  local p = e.p
  if fine and not p.next and (p.step or 1) > 1 and e.value and e.value.value then
    return M.set_value(e.value.value + (n < 0 and -1 or 1) * math.abs(n))
  end
  for _ = 1, math.abs(n) do M.event(n < 0 and StepDown or StepUp) end
  return true
end

-- Sets the value being edited to its default, if it has one
function M.set_default()
  local e = M.editing()
  if not e or e.p.default == nil then return false end
  return M.set_value(D.to_number(e.p, e.p.default))
end

-- Moves the highlight of the list shown to its item i, with the events a
-- user would send (Up and Down); true if it got there
function M.highlight(i)
  local menu = s.current
  if not menu or not menu[i] or unused(menu, i) then return false end
  for _ = 1, #menu do
    if s.selection == i then break end
    M.event(s.selection < i and StepUp or StepDown)
  end
  return s.selection == i
end

---------------------------------------------------------------------------
-- Choosing by name (a view's list to choose from, and its search): the
-- names of what the item edited can be set to, or of the list's items.
--   { title, names = { text, ... }, current = k (the one now, or 0),
--     choose = fn(k): sets it (as the item's own setter would: undone as one
--     step) or, in a list, highlights it }

M.ChoicesMax = 2000             -- a value with more steps than this has none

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
local function place(ids, v)
  for k, id in ipairs(ids) do if id == v then return k end end
  return 0
end
local function voices_of(bank)
  local names = {}
  for v = 1, VoicesPerBank do names[v] = pad3(v) .. " " .. S.bank_voice_name(bank, v) end
  return names
end
local function redraw()
  handle(UpdateParameter)
  flush()
end

-- [handler] = fn(): the choices of the items that are not plain values
local Choosers = {}
Choosers[H.program] = function()
  local tg = this_tg()
  return { names = voices_of(S.get(tg, "bank")), current = S.get(tg, "voice"),
    choose = function(k)
      note_change("checkpoint")
      tg_set(tg, "voice", k)
      midi.send_program(tg)
      redraw()
    end }
end
Choosers[H.voice_bank] = function()
  local names, ids = pick_banks(S.bank_name, S.bank_valid, MaxVoiceBank)
  return { names = names, current = place(ids, S.get(this_tg(), "bank")),
           choose = function(k) M.set_value(ids[k]) end }
end
Choosers[H.all_voice] = function()
  local set = s.editing.set
  local function chosen(name, v)
    note_change("checkpoint")
    tg_set(1, name, v)
    set()
    handle(Update)
    flush()
  end
  if s.parameter == "voice" then
    return { names = voices_of(S.get(1, "bank")), current = S.get(1, "voice"),
             choose = function(k) chosen("voice", k) end }
  end
  local names, ids = pick_banks(S.bank_name, S.bank_valid, MaxVoiceBank)
  return { names = names, current = place(ids, S.get(1, "bank")),
           choose = function(k) chosen("bank", ids[k]) end }
end
Choosers[H.performance] = function()
  if s.delete_mode or s.splash then return nil end
  local names, ids = pick_banks(perfs.name, perf_valid, perfs.last())
  return { names = names, current = place(ids, s.selected_perf),
    choose = function(k)
      s.selected_perf = ids[k]
      if s.parameter == "load" then load_perf(ids[k]) end
      redraw()
    end }
end
Choosers[H.perf_bank] = function()
  local names, ids = pick_banks(perfs.bank_name, bank_valid, perfs.last_bank())
  return { names = names, current = place(ids, perf_bank()),
    choose = function(k)
      change_perf_bank(ids[k])
      handle(Update)
      flush()
    end }
end

function M.choices()
  if s.current then                     -- a list: its items
    local l = M.list()
    local names, ids = {}, {}
    for _, i in ipairs(l.shown) do
      names[#names + 1] = l.items[i].name
      ids[#ids + 1] = i
    end
    return { title = l.path[#l.path] or "", names = names, current = place(ids, l.highlight),
             choose = function(k) M.highlight(ids[k]) end }
  end
  local e = M.editing()
  if not e or s.timer then return nil end
  local title = e.item.name
  local chooser = Choosers[e.item.handler]
  if chooser then
    local c = chooser()
    if c then c.title = title end
    return c
  end
  local r, p = e.value, e.p
  local format = r and (r.format or p.format)
  if not r or type(r.value) ~= "number" or p.steps_only or not format or not p.step or p.step <= 0 then
    return nil
  end
  local n = math.floor((p.max - p.min) / p.step + 0.5) + 1
  if n > M.ChoicesMax then return nil end
  local names, current = {}, 0
  for k = 1, n do
    local v = p.min + (k - 1) * p.step
    local ok, t = pcall(format, v)
    names[k] = ok and tostring(t) or tostring(v)
    if math.abs(v - r.value) < p.step / 2 then current = k end
  end
  return { title = title, names = names, current = current,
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
  handle(Update)
  -- a performance loaded otherwise than by the menus (MIDI, the console):
  -- what could be undone is gone
  hooks.on("performance.applied", function()
    if sched.now() > menu_load_until then M.undo_clear() end
    menu_load_until = 0
  end, { name = "menu.undo" })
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
