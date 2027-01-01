-- menu.lua: the menus. The UI input (ui.lua) sends its menu events here,
-- and the display is written with display.write (lua/display.lua). The
-- state is read and changed through synth.lua.
--
-- The menus are data (menu/layout.lua): each menu is a list of items
--   { name, handler, menu = submenu, param = n or name, path = a target }
-- and each value that is edited is a target (targets.lua), stepped and
-- shown as menu/layout.lua says (range_of). This is the engine:
-- navigation, what an item does with an event, how it shows, undo.
-- An item says once what it is: its handler is a table, with functions for what it
-- shows and what each event does ("What an item is", below). The LCD's lines and
-- the HDMI screen's outline (menuview.lua) are both made from that.
-- What it is in parts, and the items that need code, are modules of their own: menu/README.md has them all.
-- Scripts add items with the menu.build hook (hooks.lua): M.value_item, M.command_item
-- (below), or an item whose handler is a function, which gets the menu events
-- (M.Events) and writes the display itself.
--
-- Redraws that synth.lua notes (a parameter changed, a performance
-- loaded) are done in M.tick().
--
--   menu.event(name)         a menu event (M.Events), as a button sends it
--   menu.go(path [, stay])   goes to an item by name (stay: highlighted in its list, not opened): true, or nil and why; false and why, in its list, if it is not
--                            shown as it would do nothing now (and it is said on the display)
--   menu.current()           the item shown and true, or the one highlighted
--                            and false
--   menu.tg()                the TG whose menus are open, else 1
--   menu.path()              where the menus are ("/TG1/Cutoff")
--   menu.message(l1, l2, l3 [, ms [, passive]])   a short message over the menus, which go
--                            on underneath (display.message)
--   menu.dismiss()           it ends now: true if one showed
--   menu.message_text()      its three lines while it shows, and whether it is passive; or nil
--   menu.target_item(name, path), menu.value_item(spec),
--   menu.command_item(spec), menu.submenu_item(name, items),
--   menu.settings(name, cfg [, items]), menu.setting_item(cfg, key)
--                            items for scripts (below)
--   menu.add(list, item [, after])   item put into a menu's list (in the menu.build
--                            hook: menus.main, menus.tg, ...) after the item named after,
--                            else at the end: item
--   menu.undo(), menu.redo()  the last change made through the menus back,
--                            or again: true, or nil and why. In a list, press and turn does it too
--                            (left: undo, right: redo), and says what, with the list left as it is
--   menu.undo_count(), menu.undo_clear()
--   menu.put(path, v)        a target set from outside the menus as if in them, one step
--                            to undo (v: as its set takes it): true, or nil and why
--   menu.show_problems()     the boot's problems for a moment (below)
--   menu.UndoSteps, menu.UndoRun   the steps kept (200); changes of one
--                            item less than UndoRun ms apart are one step
--   menu.ProgramSteps        of these, how many may be program changes that came over MIDI (20)
--   menu.MessageTime, menu.ProblemTime   ms a message, and the boot's
--                            problems, stay
--   menu.welcome(text)       shows text on the display (lines split on
--                            "\n"; display.welcome) until the first input:
--                            a control or a PC key (the ui.input hook). The menus' own (a
--                            turn, a click) and a PC key are used
--                            up (and, if M.WelcomeQuiet is above 0, those that follow until there
--                            has been none for so many ms); any other, the volume or a panic, acts. A PC key held down from then may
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
--   menu.WelcomeQuiet        (0 ms: the first click or step alone is used up)
-- For a view that shows more than the LCD (the HDMI screen's, menuview.lua;
-- its keys, menukeys.lua):
--   menu.list()              the list shown (below)
--   menu.value_at(i [, r])   the value of item i of that list: a record
--                            (below), or nil (a submenu, a command). What has a
--                            screen of its own (Store, a command) has one while
--                            that is open, with .own: its text, and what it
--                            asks ("Delete Main? No")
--   menu.selects(it)         true if a click on item it's own screen does something there; on
--                            another's it goes back to the list
--   menu.acts(it)            true if item it acts as it is opened (Save), with no
--                            question and no undo
--   menu.target_value(path)  a named target as the menus show it, or nil
--   menu.value([r])          the value whose screen is shown: its record,
--                            with .item; nil in a list, or a screen that
--                            edits no value (Store, the performances)
--                            (r: a table to fill and return, not a new one)
--   menu.set_value(v)        sets that value to v (held to its range, whole
--                            if its step is), through its own setter, as
--                            one step to undo: true, or nil and why
--   menu.shown_text()        the three lines the display shows
--   menu.choices()           names to choose from (below), or nil
--   menu.Pictures, menu.SwitchNames   how a value's kind is told (below)
--   menu.ChoicesMax, menu.NamesMax   the most steps of a value with
--                            choices, and of one shown as names
--   menu.menus, menu.handlers   the menus built (menu/layout.lua's, after
--                            the menu.build hook) and what their items are, by the
--                            names layout.lua has ("@store")
--   menu.text(), menu.set_text(text, position)   a name typed (menu/text.lua)
-- The hook menu.shown (line1, line2, line3) runs after each write of the
-- display: a view redraws then.

local bit = require "bit"
local native = require "native"
local card = require "card"
local cores = require "cores"
local trace = require "trace"
local perfs = require "performance"
local kinds = require "kinds"
local hooks = require "hooks"
local learn = require "learn"
local targets = require "targets"
local sched = require "sched"           -- (its clock)
local S = require "synth"
local fx = require "fx"
local midi = require "midi"
local ui = require "ui"
local actions = require "actions"
local asleft = require "asleft"
local display = require "display"
local channels = require "channels"
local util = require "util"
local config = require "config"
local fault = require "fault"
local modmatrix = require "modmatrix"
-- The menus' data (menu/layout.lua: a card's SD:/lua/menu/layout.lua replaces it)
local D = require "menu.layout"
local log = util.logger("menu")

local M = {}

M.MessageTime = 1500                    -- ms a "Completed" message stays
M.NameSize = 14                         -- letters an item's name may have: 16 columns, with the marker
M.EditQuiet = 2000                      -- ms after a key that a CC's or a SysEx
                                        -- edit is not shown (the menu stays)
M.ProblemTime = 6000                    -- ms the boot's problems message stays (M.show_problems)
M.NetWait = 500                         -- ms after which the network's address looks again if the problems still show
M.WelcomeQuiet = 0                      -- ms with no input after which input acts again (M.welcome); 0: the next acts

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

M.Format = D.Format

local write = display.write
local value_line = ""                   -- (its third line, as last written: under a message too)
-- The lines the display shows (a message's, else the menus' last); and its message (display.lua)
M.shown_text, M.message_text, M.dismiss = display.shown_text, display.message_text, display.dismiss
-- What shows changed: another view of the menus (the HDMI screen's,
-- menuview.lua) redraws from the state (the menu.shown hook)
local function shown_again() hooks.run("menu.shown", M.shown_text()) end

-- Writes the screen; in learn mode a parameter's screen says "Learn" on
-- line 1, where its menu's name goes (learn.lua: moving a control learns it)
local function screen(menu, param, value, down, up, part)
  if learn.mode() and learn.listening() then menu, part = display.marked("Learn", menu, part) end
  write(menu, param, value, down, up, part)
  value_line = value
  shown_again()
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
  selected_perf = 1, selected_perf_bank = 1,
  seen_perf_bank = nil, -- the bank chosen when last looked at (perf_bank)
  store_bank = nil,     -- Store: the bank and voice chosen (nil: the TG's)
  store_voice = 1,
  unison = {},          -- [tg] = { voices, detune, spread }
  input_active = nil,   -- the text kind being typed (menu/text.lua; Back and Home end it)
  -- What the item shown asks before it does something that cannot be taken back (ask): "No" till it is
  -- turned to "Yes"; Select then answers. It goes as the item is left, or shown afresh
  asked = nil,          -- { it, label, at, yes, no, answer }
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
local flush                     -- the redraws asked for (synth.lua notes them), forward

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
M.tg_menu = tg_menu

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
local function step(value, p, up)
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
local to_menu                           -- (below: a TG's menu, as its synth has it)
local function shortcut(event)
  local by = event == PressAndStepDown and -1 or 1
  local part = part_menu()
  if part then
    local last = s.depth - 1
    local d = last
    while d > 0 and at(s.stack[d].parent, s.stack[d].item).same do d = d - 1 end       -- (from a page of it to its own list)
    local n = s.stack[d].parameter + by
    local list = s.stack[d].parent
    local i = index_of(list, s.stack[d].menu, n)
    for _, other in ipairs(not i and list.siblings and list.siblings() or {}) do       -- (it is in the next list, of so many)
      i = index_of(other, s.stack[d].menu, n)
      if i then
        local above = s.stack[d - 1]
        for k, it in ipairs(above.parent or {}) do
          if it.menu == other then above.item, s.stack[d - 2].selection = k, k end
        end
        s.stack[d].parent, above.menu = other, other
        if other.fill then other.fill(other, above.parameter, M.tg()) end
        break
      end
    end
    if i then
      s.stack[d - 1].selection = i
      s.stack[d].item = i
      for k = d, last do s.stack[k].parameter = n end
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
    if tg_menu(tg) ~= s.stack[d].menu then to_menu(tg, d) end   -- (it plays another synth)
    handle(Update)
  end
end

-- The name of the menu the current one is in
local function parent_name()
  local d = s.depth - 1
  return at(s.stack[d].parent, s.stack[d].item).name
end

---------------------------------------------------------------------------
-- Undo and redo (menu/undo.lua)

local history = require("menu.undo").install(M, {
  flush = function() return flush() end, refused = function(why) return refused(why) end,
  item_shown = function() local it = at(s.parent, s.item) return it and it.name or "" end,
  -- what the step at path is called: the item shown, if it is that one's
  name_of = function(path) return not s.current and path == M.path() and item_name() or path:match("[^/.]*$") end,
})
local applying, changing, changed = history.applying, history.changing, history.changed
local voices_undo, load_step, turned_back = history.voices, history.load_step, history.turned_back
local set_sound = history.set_sound

---------------------------------------------------------------------------
-- What an item is: its handler, a table (H has the menus' by name: menu/layout.lua's
-- "@store" is H.store). Everything in it may be left out. it: the item, with its param;
-- up: the parameter of the list it is in (which operator, say); tg: the TG whose menu it
-- is in; more: true for Up, false for Down.
--
--   what it shows, on the LCD and in a view alike:
--     get = fn(r, it, up, tg) -> r: fills record r, or nil: nothing to show there.
--           r.text    what it is now: the LCD's line 3
--           r.at      which that is, or where ("001:002", "CC21 ch3", "Delete Main?").
--                     A view, which has only one line for it, puts it before the text;
--                     the LCD shows only text, title and label
--           r.title, r.label   the LCD's lines 1 and 2, if not the TG (or the
--                     part, or menu) it is in, and its name
--           r.less, r.more     the LCD's arrows
--           r.whole   all of a text that the LCD shows a part of: a view shows that, on as many
--                     rows as it takes
--           r.value, r.p       of a value: its number, and how it steps (M.value's record)
--           r.cursor  the cursor's place in a name typed
--     own = true  it is a screen of its own: a view shows it only while that is open
--                 (r.own: now)
--     tg = true   only in a TG's menus
--   a value:
--     set = fn(it, up, tg) -> fn(v): its setter (undo calls it with the
--           number before)
--     ask = fn(it, v) -> a question of up to 14 characters, or nil: what is lost by that value. It is
--           then set on a Yes; and no change of such a value is a step to undo
--     undo = fn(it, up, tg) -> fn() -> changing's kind, capture, apply, or nil:
--           for a change of more than the value (or its p.undo, such a fn)
--     path = fn(it, up, tg) -> its target's path (targets.lua) and where that is
--           ("TG1 OP2"), for MIDI learn. aside = true: none, and what was shown before may be learnt still
--     choices = fn(it, up, tg) -> names to choose from (M.choices), if they are not its
--           steps' names (a voice of the bank, a performance), or nil
--   what the events do (it is shown again after each):
--     begin = fn(it, tg, fresh)   before each event; fresh: it was opened, or all may
--                                 have changed
--     step = fn(more, it, tg)     Up and Down, if it is no value
--     turn = fn(more, it, tg)     press and turn (else the same item of the next TG, or part)
--     select = fn(it, tg)         (without one, a click goes back to the list)
--     act = fn(it, tg)            it is done as the item is chosen: it has no screen
--   by = { [param] = one such table }   what it is goes by its param
local Target                    -- a target's (below)
local function described(it)
  local h = it.handler
  if type(h) == "table" then return h.by and h.by[it.param] or h end
  return it.path and Target or nil
end

-- The item shown, its list's parameter and its TG: what a source is given
local function shown_where()
  return at(s.parent, s.item), s.depth > 0 and s.stack[s.depth - 1].parameter or nil, this_tg()
end

-- Item it asks (label: the LCD's line 1; at: the same for a view, which has the room to say more;
-- nil: the label). yes(), or no() (nil: nothing), is run at the answer
local function ask(it, label, at, yes, no)
  s.asked = { it = it, label = label, at = at or label, yes = yes, no = no, answer = false }
end

-- Item it's value (V: what it is) set to number v (r: its record now), as a step to undo
local function set_number(V, it, up, tg, r, v)
  local set = V.set(it, up, tg)
  if V.ask then
    local text = v ~= r.value and V.ask(it, v)
    if text then return ask(it, text, nil, function() set(v) end) end
    return set(v)
  end
  local undo = V.undo and V.undo(it, up, tg) or r.p.undo
  local function change() set(v) end
  if undo then return changing(change, undo()) end
  changing(change, nil, function()
    local now = V.get({}, it, up, tg)
    return now and now.value
  end, set)
end

-- Whether item it's screen is the one shown
local function is_open(it) return not s.current and at(s.parent, s.item) == it end

-- r (cleared) filled with what item it (V: what it is) shows: r, or nil
local function look(r, V, it, up, tg)
  for k in pairs(r) do r[k] = nil end
  if s.asked and s.asked.it == it and is_open(it) then
    r.title, r.label, r.at, r.text = "", s.asked.label, s.asked.at, s.asked.answer and "Yes" or "No"
    r.less, r.more = s.asked.answer, not s.asked.answer
    return r
  end
  if V.tg and not tg or not V.get then return nil end
  return V.get(r, it, up, tg)
end

-- The display, from what the item open shows
local now_record = {}
local function show()
  if s.current then return end          -- (an event took it back to its list)
  local it, up, tg = shown_where()
  local V = described(it)
  local r = V and look(now_record, V, it, up, tg)
  if not r then return screen(parent_name(), it.name, "?", false, false) end    -- (a path that is no target)
  local p, value = r.p, r.value
  if V.path and p then
    local label = p.label or it.name
    local path, where = V.path(it, up, tg)
    learn.target { path = path, name = where ~= "" and where .. " " .. label or label }
  elseif not V.own and not V.aside then
    learn.target(nil)                   -- (not one a control can learn: nor the one shown before it, under its name)
  end
  local list, part = part_menu(), nil
  if list and not r.title and not it.alone then
    part = display.part(tg and s.tgs > 1 and tg or nil, list.part:format(up), list.short and list.short:format(up))
  end
  local title = r.title or it.alone and it.name or part and part.forms[1] or tg and "TG" .. tg or parent_name()
  local label = r.label or it.alone and "" or p and p.label or it.name
  local text = r.text
  if r.cursor then                      -- (on, and at the character: ESC [?25h ESC [2;<column>H)
    local room = display.columns() - 2          -- (a name that is longer: the part with the cursor)
    local first = math.max(0, r.cursor + 1 - room)
    text = ("%s \27[?25h\27[2;%dH"):format(text:sub(first + 1, first + room), r.cursor - first + 2)
  end
  if type(value) == "number" and p then
    screen(title, label, text, value > p.min, value < p.max, part)
  else
    screen(title, label, text, r.less or false, r.more or false, part)
  end
end

-- A step of item it's value
local function step_value(V, more, it, up, tg)
  local r = look(now_record, V, it, up, tg)
  if r then set_number(V, it, up, tg, r, step(r.value, r.p, more)) end
end

-- What item it, whose screen is open, does with an event (V: what it is)
local function serve(event, V)
  local it, up, tg = shown_where()
  if s.asked and (event == Update or s.asked.it ~= it) then s.asked = nil end
  if V.begin then V.begin(it, tg, event == Update) end
  if s.asked and not Redraw[event] then
    if event == Select then
      local answered = s.asked
      s.asked = nil
      local act = answered.answer and answered.yes or answered.no
      if act then act() end
    elseif event == StepDown or event == StepUp then
      s.asked.answer = event == StepUp
    end
    return show()
  end
  if event == StepDown or event == StepUp then
    if V.step then V.step(event == StepUp, it, tg)
    elseif V.set then step_value(V, event == StepUp, it, up, tg)
    else return end
  elseif is_shortcut(event) then
    if not V.turn then return shortcut(event) end
    V.turn(event == PressAndStepUp, it, tg)
  elseif event == Select then
    if not V.select then return handle(Back) end        -- (a value set: the way back is a click)
    V.select(it, tg)
  elseif not Redraw[event] then
    return
  end
  show()
end

---------------------------------------------------------------------------
-- The targets (targets.lua) the items edit (it.path), bound once each and
-- kept by path, so that a redraw makes nothing:
--   { t = the target, path, tg (all.: 1), p = its range (layout.range_of),
--     get = its part's other parameters (an operator's), set = fn(v), undo = as an item's }

-- A setting that changes another when it is set (synth.lua holds that one to the range it leaves)
local Moves = { ["note_filter.every"] = "note_filter.offset" }

-- "all.", every TG's (first to last), undone as a whole state (each TG's value before is
-- its own); and one of Moves', with the other
local function undo_all(t, first, last)
  local other = Moves[t.name]
  local function capture()
    local values = {}
    for tg = first, last or s.tgs do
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
  local was, row = bound[path], targets.script_row(path)
  -- (a script's setting: bound again if the script has come, gone, or been loaded again)
  if was ~= nil and (was and was.row or nil) == row then return was end
  bound[path] = false
  local t, why = targets.find(path)
  local p = t and D.range_of(t)
  if not p then
    log.warn("%s", why or path .. ": not a value the menus can step")
    return false
  end
  local all = t.tg == "all"
  local e = { t = t, path = path, tg = all and 1 or t.tg, p = p, row = row }
  if t.part then e.get = D.part_getter(e.tg, t.part.prefix) end
  local part = t.kind == "voice" and t.core.functions.voice_part((t.name:gsub("^voice%.", "")))
  if t.name == "synth" then             -- (its voice there too: what another step plays on that synth takes its place)
    e.undo = function() return voices_undo(e.tg, all and s.tgs or e.tg) end
  elseif all then e.undo = undo_all(t, 1)
  elseif Moves[t.name] then e.undo = undo_all(t, e.tg, e.tg)
  elseif part then e.undo = undo_part(e.tg, part) end
  local set = t.kind == "config" and function(_, x) return asleft.set(path, x) end or t.set    -- (a setting is kept)
  function e.set(v)
    local x, ok, err = D.from_number(e.p, v), nil, nil
    for tg = e.tg or 1, all and s.tgs or e.tg or 1 do
      if not all or targets.at(t, tg) then ok, err = set(tg, x) end         -- (or its synth has none)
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
  local tg, v = e.tg, e.t.get(e.tg)
  if v == nil and e.t.tg == "all" then  -- (TG 1's synth has none: the first TG's that has)
    for other = 2, s.tgs do
      tg, v = other, e.t.get(other)
      if v ~= nil then break end
    end
  end
  if v == nil then return nil end
  r.get = e.get
  r.p, r.value, r.text = D.shown(e.p, e.t, tg, v, e.get)
  return r
end

-- Where a target is, as a message says it: "TG1", "TG1 OP2", "Reverb", "All", ""
local function where_of(e)
  local t = e.t
  if t.kind == "effect" then return fx.label(t.effect) end
  if t.kind == "venue" then return "Venue EQ" end
  if t.kind == "script" then return kinds.title(t.name:match("^script%.([^.]+)")) end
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
-- What the menus' items are, by name (menu/layout.lua)

local H = {}
M.handlers = H

-- An item passed over: a TG's menu, for a TG not in use, or a group of
-- them (Tone's: first, its first TG)
local function unused(menu, i)
  local it = at(menu, i)
  return it ~= nil and (type(it.menu) == "table" and it.menu.of_tg and it.param > s.tgs
                        or it.first ~= nil and it.first > s.tgs)
end

-- Whether a list goes round at its ends
local function goes_round(menu)
  return menu.wrap ~= false and at(menu, 2) ~= nil and not unused(menu, 2)
end

-- The Back row: last in every list but the top one, on the display as on the HDMI screen. It is no
-- item of the list: while it is highlighted, s.back_menu is that list, and s.selection its last item
local BackItem = { name = "Back" }
local function on_back()
  return s.back_menu ~= nil and s.back_menu == s.current and s.back_at == s.selection
end
local function set_back(on)
  s.back_menu, s.back_at = on and s.current or nil, s.selection
end

-- The item of menu in use next to i (d: 1 after it, -1 before), or nil
local function next_to(menu, i, d)
  repeat i = i + d until not at(menu, i) or not unused(menu, i)
  return at(menu, i) and i or nil
end

-- The highlight a step on (d 1) or back (-1): past an end is the Back row, and past that the other end,
-- if the list goes round
local function move_highlight(d)
  local menu, back = s.current, on_back()
  set_back(false)
  local i = not back and next_to(menu, s.selection, d)
  if i then s.selection = i return end
  local round, first, last = goes_round(menu), next_to(menu, 0, 1), next_to(menu, #menu + 1, -1)
  if back then                          -- (s.selection is the last)
    if d > 0 and round then s.selection = first else set_back(d > 0) end
  elseif s.depth > 0 and (d > 0 or round) then
    s.selection = last
    set_back(true)
  elseif round then
    s.selection = d > 0 and first or last
  end
end

-- What item it needs of the SD card (layout.lua's writes, kept) and has not: "refused", or "lasting": what it
-- does is gone when the power goes (a read-only card, or one in RAM that is not to be written). Nil: nothing
local function card_lacks(it)
  if not (it.writes or it.kept) or card.mode() == "normal" then return nil end
  return it.writes and card.locked() and "refused" or "lasting"
end

-- A list: an item with a menu
function H.menu(event)
  if event == Update then
    -- nothing
  elseif event == Select and on_back() then
    return handle(Back)
  elseif event == Select then           -- push the submenu
    local chosen = at(s.current, s.selection)
    if chosen and chosen.menu and chosen.menu.fill then chosen.menu.fill(chosen.menu, chosen.same and s.parameter or chosen.param, M.tg()) end
    if chosen and chosen.handler == H.menu and not at(chosen.menu or {}, 1) then
      return                    -- (a script's submenu with no items)
    end
    local lacks = chosen and card_lacks(chosen)
    if lacks then
      M.message("", "Read-only card", lacks == "refused" and "Not possible" or "Till power off", nil, true)
      if lacks == "refused" then return end
    end
    if chosen and M.acts(chosen) then return described(chosen).act(chosen, this_tg()) end
    local d = s.depth
    s.stack[d] = { parent = s.parent, menu = s.current, item = s.item,
             selection = s.selection, parameter = s.parameter }
    s.depth = d + 1
    s.parent = s.current
    local it = at(s.current, s.selection)
    if not it.same then s.parameter = it.param or 0 end         -- (a page of a part: it is the same one)
    s.current = it.menu and it.menu.of_tg and tg_menu(it.param) or it.menu
    s.item = s.selection
    s.selection = 1
  elseif event == StepDown or event == StepUp then
    move_highlight(event == StepUp and 1 or -1)
  elseif is_shortcut(event) then
    turned_back(event == PressAndStepUp)
    H.fill_again()
  else
    return
  end

  if s.current then
    learn.hidden()                      -- a list: nothing to learn
    learn.left()
    local wrap = goes_round(s.current)
    if on_back() then return screen(item_name(), "", BackItem.name, true, wrap) end
    local it = at(s.current, s.selection)
    -- an item may show more on line 1 while it is chosen (detail()), or that the card refuses it (alone: no room)
    local no = card_lacks(it) == "refused"
    screen(no and "" or item_name(), no and "Read-only card" or it.detail and it.detail() or "", it.name,
      s.selection > 1 or wrap,
      s.depth > 0 or wrap or next_to(s.current, s.selection, 1) ~= nil)
  else
    learn.hidden()                      -- (a parameter's handler says it is shown)
    handle(Update)              -- a parameter: show it
  end
end

-- An effect's parameters that do something now (fx.When): those of another type are left out,
-- as the type is when the menu is opened, or come back to; and so is an item whose when(tg) says no
function H.fx_fill(m, n)
  local tg = M.tg()
  m.all = m.all or { unpack(m) }
  for i = #m, 1, -1 do m[i] = nil end
  for _, it in ipairs(m.all) do
    local shown, when = true, it.when
    if type(when) == "function" then shown, when = when(tg, n), nil end
    for choice, value in pairs(when and when[2] or {}) do
      shown = shown and fx.value(it.when[1], choice) == value
    end
    if shown then m[#m + 1] = it end
  end
end

-- All TGs: what no TG's synth has is not there
function H.all_fill(m)
  m.all = m.all or { unpack(m) }
  for i = #m, 1, -1 do m[i] = nil end
  for _, it in ipairs(m.all) do
    if not it.path or Target.get({}, it) then m[#m + 1] = it end
  end
end

-- The macros by their names now
function H.macros_fill(m)
  for n, it in ipairs(m) do
    local _, name = modmatrix.macro(n)
    it.name = name ~= "" and name or "Macro " .. n
    it.was = it.name ~= "Macro " .. n and "Macro " .. n or nil          -- (a path that a button has: found still)
  end
end

-- The list shown again, where what was changed may have brought items, or taken them; the highlight stays on its item
function H.fill_again()
  local list = s.current
  if not (list and list.all) then return end
  local it = at(list, s.selection)
  list.fill(list, s.parameter, M.tg())
  s.selection = math.min(s.selection, #list)
  for i, x in ipairs(list) do if x == it then s.selection = i end end
end

function M.acts(it)
  local V = described(it)
  return V ~= nil and V.act ~= nil
end

H.target = Target               -- an item that edits a target (its path)

-- Runs fn(...) as owner, a script (menu items run as the script that
-- made them): its results, or its error raised again (with the traceback)
local function owned(ok, ...)
  if not ok then error((...), 0) end
  return ...
end
local function as_owner(owner, fn, ...) return owned(hooks.as(owner, fn, ...)) end

-- The items that scripts make, and those that do something (menu/items.lua)
require("menu.items").install(M, H, { Back = Back, Update = Update, as_owner = as_owner, ask = ask, at = at,
  handle = function(event) return handle(event) end, history = history, parent_name = parent_name, redraw = redraw,
  s = s, turned_back = turned_back })

-- The voices, banks and performances (menu/sounds.lua)
local sounds = require("menu.sounds").install(M, H, { Back = Back, Update = Update, ask = ask, changing = changing,
  flush = function() return flush() end, handle = function(event) return handle(event) end, is_open = is_open,
  load_step = load_step, place = place, redraw = redraw, refused = refused, s = s, tg_set = tg_set,
  this_tg = this_tg, voices_undo = voices_undo })
local pad3, pick_banks, valid_to, set_bank, step_program =
  sounds.pad3, sounds.pick_banks, sounds.valid_to, sounds.set_bank, sounds.step_program
local show_done, next_valid, perf_bank, change_perf_bank =
  sounds.show_done, sounds.next_valid, sounds.perf_bank, sounds.change_perf_bank
local load_perf = sounds.load_perf

-- A short message over the menus for ms (default M.MessageTime): they go on
-- underneath, and show as they are then
function M.message(menu, param, value, ms, passive)
  display.message(menu, param, value, ms or M.MessageTime, passive)
end

-- A value an edit from outside moved (a CC, SysEx), shown as M.message
-- does, but not while the user is at the keys (M.EditQuiet ms after one),
-- and a key does not end only it: it acts as well. (A stream of CCs, a
-- DAW's automation, made every key end the message and do no more: the
-- menus could not be moved while it ran.)
local keys_until = 0
-- (it ends the welcome: a set begun by program changes from a DAW would show none of its songs. A voice or a value does not)
function M.other_loading(id)
  if display.welcome_lines() then M.welcome(nil) end
  if sched.now() >= keys_until then M.message("Performance", pad3(id), perfs.name(id), nil, true) end
end
local function edit_message(menu, param, value, record, ms, part)
  if sched.now() < keys_until then return end
  local shown, _, _, passive = M.message_text()
  display.message(menu, param, value, ms or M.MessageTime, not shown or passive, record, part)
end

-- How far something is that goes on by itself (a sound made ready): said only to who is not at the keys, and a turn
-- goes to the menus under it
function M.progress(menu, param, value, ms)
  local shown, _, _, passive = M.message_text()
  if sched.now() >= keys_until and (not shown or passive) then M.message(menu, param, value, ms, true) end
end

-- The record also lets an auxiliary display show the number in its own base.
local labels_of                 -- (below)
function M.target_value(path, r)
  local e = bind(path)
  if not e or (e.t.per_tg and not S.is_tg(e.tg)) then return nil end
  r = read(r or {}, e)
  if not r then return nil end
  r.label = r.p.label or labels_of(e.t.core)[e.t.name] or e.p.name or e.t.name
  return r, e
end

-- (label: of what e is, value: the line under it)
local function say_edit(e, label, value, record, ms)
  local where = where_of(e)
  if where == "" then where, label = label, "" end
  local part = e.t.part
  edit_message(where, label, value, record, ms, part and display.part(e.tg, part.label, part.short))
end

-- (the last one: { path, text, before = the text before that, at, till = when its message ends (us) })
local edit = { at = 0, till = 0 }
local function show_edit(path)
  local on = learn.shown()
  if on and on.path == path then return end
  local r, e = M.target_value(path)
  if not r then return end
  -- one that is as it was, or goes to and fro between two values (a pot that jitters), does not keep its message up, nor
  -- bring it back
  local now = sched.now()
  local still = edit.path == path and now - edit.at < 2e6 and (r.text == edit.text or r.text == edit.before)
  if edit.path ~= path then edit.path, edit.text, edit.before = path, r.text, nil
  elseif r.text ~= edit.text then edit.text, edit.before = r.text, edit.text end
  edit.at = now
  if not still then edit.till = now + M.MessageTime * 1000
  elseif now >= edit.till then return end
  say_edit(e, r.label, r.text, r, (edit.till - now) / 1000)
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

-- An item that steps through names (a TG's, unless not_tg):
-- names_of(param) the names, get(tg, param) the value now, set(tg, param,
-- value) to change it, label(i, value) what to show (i: its place in
-- names, 0 if it is not one of them: a file's or a script's, shown as it is
-- until stepped off, and back when that is undone). Its number is i.
local function names_item(names_of, get, set, label, not_tg)
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p, set at each read
  return {
    tg = not not_tg,
    get = function(r, it, _, tg)
      local names, value = names_of(it.param), get(tg, it.param)
      local i = place(names, value)
      local p = ps[it]
      if not p then
        p = { step = 1 }
        p.format = function(k) return label(k, k == 0 and p.value or p.names[k], p.tg) end
        ps[it] = p
      end
      p.min, p.max, p.names, p.value = i == 0 and 0 or 1, #names, names, value
      p.tg = tg
      p.names_key = i == 0 and value or names           -- (kind_of: its names changed)
      r.p, r.value, r.text = p, i, label(i, value, tg)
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

local items_to_choose           -- (below)
-- The library, text entry, note limits, unison, another performance's TGs, the HDMI screen: modules of their own (lua/menu/)
do
  local E = {
    s = s, tg = this_tg, ask = ask, is_open = is_open, step_value = step_value,
    handle = function(event) return handle(event) end,
    flush = function() return flush() end,
    changing = changing, changed = changed, refused = refused, applying = applying,
    voices_undo = voices_undo, item = function() return (shown_where()) end,
    items_to_choose = function() return items_to_choose() end,
    show_done = show_done, place = place, pick_banks = pick_banks, valid_to = valid_to,
    names_item = names_item, next_valid = next_valid, redraw = redraw, set_sound = set_sound,
    say = say_edit, hush = function(ms) keys_until = math.max(keys_until, sched.now() + ms * 1000) end,
    menu = M,
  }
  for _, name in ipairs { "menu.library", "menu.text", "menu.notes", "menu.unison", "menu.take", "menu.stick", "menu.learn",
                         "menu.screen" } do
    require(name).install(H, E)
  end
end

-- The box's own: devices, tuning, problems, the card (menu/box.lua)
require("menu.box").install(M, H, { ask = ask, is_open = is_open,
  names_item = names_item, redraw = redraw })

---------------------------------------------------------------------------
-- Program, performance (the next and its name, whatever is shown), bank and TG up/down (buttons)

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
  local perf = event == "perf_up" or event == "perf_down"
  if perf or perf_select_channel_on() then
    local value = perfs.wanted()
    if s.broken and s.broken.from == value then value = s.broken.id end
    value = next_valid(value, value, perfs.last(), event == PgmUp or event == "perf_up", perfs.valid)
    s.selected_perf = value
    if perf then M.message("Performance", pad3(value), perfs.name(value), nil, true) end
    load_perf(value)
  else
    local tg = list_tg() or 1
    if tg <= s.tgs then
      changing(function()
        step_program(tg, event == PgmUp)
        midi.send_program(tg)
      end, voices_undo(tg))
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
      changing(function() set_bank(tg, S.bank_next(S.get(tg, "bank"), event == BankUp, tg)) end, voices_undo(tg))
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
function to_menu(tg, d)                 -- (d: its frame, if an item of it or a menu below it is open)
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
end
cores.on_change(function(tg)
  bound, places = {}, {}
  local open, d = tg_frame()
  if s.current and s.current.of_tg then open, d = s.parameter, nil end
  if open == tg and built[cores.first] then to_menu(tg, d) end
end)

-- Handles a menu event
function handle(event)
  if not Redraw[event] and trace.enabled("menu") then
    trace.write("menu", "event %s", event)
  end

  if event == Back or event == Home then s.input_active = nil set_back(false) end       -- (menu/text.lua)
  if event == Back then
    if s.depth > 0 then
      local d = s.depth - 1
      s.depth = d
      local f = s.stack[d]
      s.parent, s.current, s.item = f.parent, f.menu, f.item
      s.selection, s.parameter = f.selection, f.parameter
      H.fill_again()
      handle(Update)
    end
  elseif event == Home then
    home()
    handle(Update)
  elseif event == PgmUp or event == PgmDown or event == "perf_up" or event == "perf_down" then
    pgm_up_down(event)
  elseif event == BankUp or event == BankDown then
    bank_up_down(event)
  elseif event == TGUp or event == TGDown then
    tg_up_down(event)
  else
    local it = at(s.parent, s.item)
    if type(it.handler) == "function" then it.handler(event) else serve(event, described(it)) end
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
local welcome = require "menu.welcome"
welcome.install(M, Dismiss, shown_again)
require("menu.programs").install(M, history, edit_message)

function M.event(event)
  if not Redraw[event] then
    keys_until = sched.now() + M.EditQuiet * 1000
    local _, _, _, passive = M.message_text()
    if M.dismiss() and Dismiss[event] and not passive then return end
    -- (what is asked is about the sound as it was then: a performance that has come since, or is to, is
    -- not saved over the file that was named. The screen may be behind: main.lua's tasks with wait)
    local asked = event == Select and s.asked
    if asked then
      flush()
      if s.asked ~= asked or asked.answer and perfs.loading() then
        return M.message("", "Not done", perfs.loading() and "Still loading" or "Sound changed")
      end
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
  M.dismiss()
  for _ = 0, #menu do
    if s.selection == i and not on_back() then break end
    M.event(s.selection < i and StepUp or StepDown)
  end
  return s.selection == i and not on_back()
end

-- The item of menu that rest, names with "/" between, begins with: its place, and its name's length
local function item_for(menu, rest)
  local target, length = nil, 0
  for i, it in ipairs(menu) do
    for _, name in ipairs { it.name, it.was } do
      if #name > length and (rest == name or rest:sub(1, #name + 1) == name .. "/") then
        target, length = i, #name
      end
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
-- stay: the last is only highlighted in its list, not opened (nothing is set off)
function M.go(path, stay)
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
    for i, it in ipairs(target and {} or menu) do       -- (an item that has a menu of its own now)
      if it.inside and item_for(it.menu, rest) then
        rest, target, length = it.name .. "/" .. rest, i, #it.name
        break
      end
    end
    if not target and rest:match("^TG%d+%-%d+/") then   -- (a group of Tone's, where there are too few TGs for groups)
      rest = rest:match("/(.*)")
      target, length = item_for(menu, rest)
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
    local hidden = not target and menu.all and item_for(menu.all, rest)
    if hidden then
      M.message("", menu.all[hidden].name, "No use now", nil, true)
      return false, menu.all[hidden].name .. ": does nothing now, so it is not shown"
    end
    if not target then return nil, ("no %s in %s"):format(rest:match("^[^/]*"), item_name()) end
    rest = rest:sub(length + 2)
    if not highlight(target) then return nil, menu[target].name .. ": not reached" end
    if stay and rest == "" then return true end
    M.event(Select)
    if card_lacks(menu[target]) == "refused" then return nil, menu[target].name .. ": the SD card is read-only" end
  end
  return true
end

-- Whether a click on item it's screen does something there, not only goes back
function M.selects(it)
  local V = described(it)
  return type(it.handler) == "function" or V ~= nil and V.select ~= nil
end

-- What the menus show: the item whose screen is shown (a value, a name,
-- ...) and true, or the item highlighted in the list shown and false.
-- An item is { name, menu = submenu (if it opens one), ... }; up and
-- down step its value in the first case, move the highlight in the
-- second (on the Back row the item is { name = "Back" }). Scripts that drive the menus their own way read this (as
-- examples/scripts/twoknobs.lua).
function M.current()
  local shown = at(s.parent, s.item)
  if shown and shown.handler ~= H.menu then return shown, true end
  if on_back() then return BackItem, false end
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
-- The values behind the items, and to choose from by name (menu/values.lua)
items_to_choose = require("menu.values").install(M, H, { Update = Update, as_owner = as_owner, at = at, bind = bind,
  changing = changing, described = described, flush = function() return flush() end, goes_round = goes_round,
  highlight = highlight, list_tg = list_tg, look = look, on_back = on_back, place = place, read = read,
  redraw = redraw, s = s, set_bank = set_bank, set_number = set_number, shown_where = shown_where,
  stack_names = stack_names, this_tg = this_tg, unused = unused, voices_undo = voices_undo,
  value_line = function() return value_line end }).items_to_choose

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
  local names, last, back = stack_names(s.depth - 1), s.current and at(s.current, s.selection), on_back()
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
      s.input_active, back = nil, false
      -- (an item that is only not shown now, H.fx_fill: its list; else it has gone)
      local hidden = false
      for _, it in ipairs(s.current and s.current.all or {}) do hidden = hidden or it.name == name end
      if not hidden then home() end
      break
    end
  end
  if last then select(last.name) end
  if back then                          -- (a click is still the way back, not the last item's)
    s.selection = next_to(s.current, #s.current + 1, -1) or s.selection
    set_back(true)
  end
  handle(Update)
end

-- Called from the main loop: a message's end and the redraws asked for
local live_at = 0               -- (an item whose line changes by itself, last drawn: command_item's live)
local columns                   -- (the display's, as last drawn for)
function M.tick()
  display.tick()
  if display.columns() ~= columns then
    if columns then handle(Update) end
    columns = display.columns()
  end
  M.show_waits()                        -- (first: one that moved is what one hears)
  if cc_edit then show_cc_edit() end
  M.programs()
  if sched.now() - live_at >= 1e6 and not M.message_text() and not s.current then
    live_at = sched.now()
    local it = shown_where()
    if it and type(it.handler) == "table" and it.handler.live then S.parameter_changed() end
  end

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
    subscribe(cfg.display.show_cc_edits, "learn.waits", M.knob_waits)
  end

  function M.start(cfg)
    display.configure(cfg)
    M.configure(cfg)
    M.reset()
    ui.set_menus(M)
    welcome.start(cfg.display.welcome)
    handle(Update)
    -- a performance put in otherwise (the patch editor's, a script's table): what could be undone is gone
    hooks.on("performance.applied", function()
      if not history.own_load() then M.undo_clear() end
    end, { name = "menu.undo", owner = false })
    -- A script added or removed a menu.build hook
    hooks.watch("menu.build", rebuild)
  end
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "display.show_midi_edits", "display.show_cc_edits" }, M.configure)

return M
