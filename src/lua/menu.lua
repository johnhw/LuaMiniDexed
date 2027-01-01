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
-- The text entry, the library, note limits, unison and Take TGs are modules of their
-- own (lua/menu/).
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
local hooks = require "hooks"
local jobs = require "jobs"
local learn = require "learn"
local targets = require "targets"
local sched = require "sched"           -- (its clock)
local S = require "synth"
local fx = require "fx"
local midi = require "midi"
local scriptdata = require "scriptdata"
local ui = require "ui"
local actions = require "actions"
local asleft = require "asleft"
local display = require "display"
local channels = require "channels"
local util = require "util"
local config = require "config"
local fault = require "fault"
local modmatrix = require "modmatrix"
local events = require "events"
local response = require "response"
local scripts = require "scripts"
local sdram = require "sdram"
local tuning = require "tuning"
-- The menus' data (menu/layout.lua: a card's SD:/lua/menu/layout.lua replaces it)
local D = require "menu.layout"
local mutesolo = require "mutesolo"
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

local F = D.Format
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
-- Undo and redo (notes/hdmi.md): the changes made through the
-- menus, whichever control made them. A step is { path (the item's screen,
-- menu.path()), t (us), kind, before, capture = fn() -> the state now, apply =
-- fn(state) }. The state is a value's number (kind nil; apply is its own setter),
-- or more: TGs' voices (a program, a bank, Randomize: voices_undo), All TGs'
-- values, or a performance loaded (a checkpoint, taken by the load's job as it
-- begins: load_step). Undo puts before back and keeps what was there instead,
-- for redo. Every change goes through changing().
-- Steps of one kind on one item less than M.UndoRun apart are one. A performance loaded otherwise (MIDI, a
-- button, the console) is a step too (perfs.watch_load); one sent by the patch editor or a script's clears the history.
-- What is set over MIDI by name (remote.lua) is recorded as the menus' (M.put), its path
-- the target's, and so are program changes (midi.program); CCs, OSC and scripts are not. Undo and redo wait while a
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

local function clear_redo()
  for k in pairs(redo) do redo[k] = nil end
end

-- The step on top, if a change of kind (nil: a value's) to the item at path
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
  step.name = not s.current and step.path == M.path() and item_name() or step.path:match("[^/.]*$")
  if step.name == "" and step.kind == "performance" then step.name = "Performance" end  -- (a button's, at Home)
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

-- A change that was made, as a step
local function changed(before, kind, capture, apply, at)
  push { path = at or M.path(), t = sched.now(), kind = kind, before = before, capture = capture, apply = apply }
  clear_redo()
end

-- Does change(), as one step to undo, or part of the one before (a run), or none if
-- nothing changed by it. kind: a name, the same for each change a run joins;
-- capture() the state now, apply(state) to put one back; at: what it is a change of,
-- if not of the item shown (M.put)
local function changing(change, kind, capture, apply, at)
  at = at or M.path()
  local run = joins(at, kind, sched.now())
  local look, before = not run or redo[1] ~= nil, nil
  if look then before = capture() end
  change()
  if look and util.same(before, capture()) then return end
  if run then clear_redo() else changed(before, kind, capture, apply, at) end
end

-- A TG's sound put back (synth.sound)
local function set_sound(tg, x)
  local ok, why = S.set_sound(tg, x)
  if not ok then return refused(why) end
  midi.send_program(tg)
end
local function set_sounds(list)
  for _, x in ipairs(list) do set_sound(x[1], x[2]) end
  flush()
end

-- The undo of a change of the voices of TGs first to last (a program, a
-- bank, Randomize): changing's kind, capture, apply
local function voices_undo(first, last)
  last = last or first
  return ("voices %d-%d"):format(first, last), function()
    local list = {}
    for tg = first, last do list[#list + 1] = { tg, S.sound(tg) } end
    return list
  end, set_sounds
end

-- change() changes TG tg's sound: one step to undo (for what comes later than its item's Select: a voice asked for)
function M.sound_step(tg, change) changing(change, voices_undo(tg)) end

-- A performance loaded is undone with a checkpoint, and where the performance was (Save goes
-- on writing to its file once the load is undone). It is taken by the load's own job, as it
-- begins: all of it is then of one moment, before the scripts, the TGs past this Pi's count or
-- anything else is the new performance's, whatever was loaded or changed while it waited.
-- (And the whole takes too long for a key's event)
local function whole_now(cp)
  checkpoint = checkpoint or require "checkpoint"
  local now = checkpoint.take { step = jobs.pause("checkpoint") }
  now.where = perfs.where()
  -- (what a load does not change stays as it is set since: the volume turned down would jump up, and a
  -- changed record.mode would let the recording go)
  now.settings, now.master_volume, now.tune_offset = nil, nil, nil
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
local load_step
do
  local function load_begins(path, t)
    if joins(path, "performance", t) then return end
    local cp = {}
    whole_now(cp)
    local step = { path = path, t = t, kind = "performance", before = cp, apply = apply_whole,
                   capture = function() return {} end }   -- (filled in by apply_whole)
    push(step)
    return step
  end
  local function load_ended(step, ok)
    if ok then return clear_redo() end
    for i = #undo, 1, -1 do               -- (nothing changed)
      if undo[i] == step then table.remove(undo, i) end
    end
  end
  function load_step(ask)
    local path, t = M.path(), sched.now()
    local step
    applying(ask, function() step = load_begins(path, t) end, function(ok) load_ended(step, ok) end)
  end

  -- One that the menus did not ask for (a program change, a button, a script): a step too, and its name on
  -- the display, but not while the user is at the keys. Of these, M.OtherLoads are kept, with what is before the oldest
  -- of them dropped: a sequencer may send one a bar, all night, and each step is a whole performance
  M.OtherLoads = 8
  perfs.watch_load = function(id)
    loads = loads + 1
    local ok, step = pcall(load_begins, "", sched.now())  -- (an error here must not leave the count up)
    if not ok then
      loads = loads - 1
      return fault.warn("menu.undo", step)
    end
    local begun = pushed
    if step then
      step.other = true
      local n = 0
      for i = #undo, 1, -1 do
        n = n + (undo[i].other and 1 or 0)
        if n > M.OtherLoads then for _ = 1, i do table.remove(undo, 1) end break end
      end
    end
    mine = true
    M.other_loading(id)
    return function(done)
      loads, mine = loads - 1, false
      while done and undo[#undo] and undo[#undo].number > begun do undo[#undo] = nil end
      load_ended(step, done)
    end
  end

end

local function move(from, to, what, stay)
  if loads > 0 then return nil, "menu: a performance is loading" end
  local step = table.remove(from)
  if not step then return nil, "menu: nothing to " .. what end
  local now = step.capture()
  step.apply(step.before, now)
  if now ~= nil then step.before = now end      -- (nil: its TG plays a synth without it, by now)
  step.t = 0                    -- (no step joins it)
  to[#to + 1] = step
  if not stay and step.path:sub(1, 1) == "/" then M.go(step.path) end   -- (to see what changed)
  return true
end

-- Press and turn in a list: undo, or redo (again), said on the display; the list stays
local function turned_back(again)
  local from, to, what = undo, redo, "Undo"
  if again then from, to, what = redo, undo, "Redo" end
  local step = from[#from]
  if move(from, to, what, true) then
    M.message(again and "Redone" or "Undone", step.path:upper():match("TG%d+") or "", step.name, nil, true)
  else
    M.message(what, "", step and "Still loading" or again and "Nothing to redo" or "Nothing to undo", nil, true)
  end
end

-- Undoes the last change made through the menus (and shows its item)
function M.undo() return move(undo, redo, "undo") end
-- Makes it again
function M.redo() return move(redo, undo, "redo") end
-- The steps that can be undone, and redone
function M.undo_count() return #undo, #redo end
-- What the next undo is of; "": there is none
function M.undo_name() return undo[#undo] and undo[#undo].name or "" end
function M.undo_clear()
  for k in pairs(undo) do undo[k] = nil end
  for k in pairs(redo) do redo[k] = nil end
end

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
    text = ("%s \27[?25h\27[2;%dH"):format(text, r.cursor + 2)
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
    if chosen and chosen.menu and chosen.menu.fill then chosen.menu.fill(chosen.menu, chosen.param) end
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
    s.parameter = it.param or 0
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
  list.fill(list, s.parameter)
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
-- kept = true: what it sets stays on the card (a read-only one: the menus say that it does not).
-- path = "script.NAME.KEY": the target it is (targets.lua), for MIDI learn.
-- ask = fn(v) -> text or nil: asked before v is set, if what is lost by it cannot be had back
-- ("Lose 9:40?"; "What an item is", above).
-- or, for one of a list, choices = { 1, 2, 4, 8 } in place of min, max and step: get
-- gives, and set and format take, one of them (a value get gives that is not one shows as
-- the first).
-- get, set and format run as the script that made the item
-- (hooks.current), so the tasks and curves set starts are the script's,
-- and go when it is unloaded, and an error is the script's.
local function choice_item(spec)
  local choices, get, set, format = spec.choices, spec.get, spec.set, spec.format or tostring
  local function place(v)
    for i, c in ipairs(choices) do if c == v then return i end end
    return 1
  end
  return { name = spec.name, min = 1, max = #choices,
           default = spec.default ~= nil and place(spec.default) or nil,
           get = function() return place(get()) end,
           set = function(i) set(choices[i]) end,
           path = spec.path, ask = spec.ask and function(i) return spec.ask(choices[i]) end, kept = spec.kept,
           format = function(i) return format(choices[i]) end }
end
function M.value_item(spec)
  if spec.choices then spec = choice_item(spec) end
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
  return { name = spec.name, kept = spec.kept, handler = {
    get = function(r)
      r.p = p
      r.value, r.text = as_owner(owner, read)
      return r
    end,
    set = function() return set end,
    path = spec.path and function() return spec.path, "" end,
    ask = spec.ask and function(_, v) return as_owner(owner, spec.ask, v) end,
  } }
end

-- An item for scripts that does something on Select:
--   menu.command_item { name = "Store", run = fn(), format = fn(), live = true }
-- The line shows format() (again after run; live: and each second, while it is open). run runs as the script that
-- made the item, as value_item's set does.
-- ask = fn() -> text or nil: asked before run, if what is lost by it cannot be had back ("Clear loop 1?")
function M.command_item(spec)
  local format = spec.format or function() return "" end
  local owner = hooks.owner_now()
  return { name = spec.name, was = spec.was, handler = { own = true,
    get = function(r)
      r.title, r.text = parent_name(), as_owner(owner, format)
      return r
    end,
    select = function(it)
      local function run() as_owner(owner, spec.run) end
      local text = spec.ask and as_owner(owner, spec.ask)
      if text then return ask(it, text, nil, run) end
      run()
    end,
    live = spec.live,
  } }
end

-- Undo and Panic, to be found: a long press, or press and turn, is known to who has read of it
H.undo = { act = function()
  turned_back()
  redraw(Update)                -- (line 1 says what the next one takes back)
end }
H.panic = { act = function() actions.run("panic") end }

-- The panel locked (ui.lua)
H.lock = { own = true,
  get = function(r)
    r.title, r.text = parent_name(), require("ui").locked() and require("ui").how_to_unlock() or "Press: lock"
    return r
  end,
  select = function()
    actions.run("lock")
    redraw(Update)
  end,
}
-- The panel was unlocked (ui.lua): its screen has done its work
function M.unlocked()
  local it = s.parent and not s.current and at(s.parent, s.item)
  if it and it.handler == H.lock then handle(Back) end
end

-- Performance > Scripts: those of SD:/lua/library, and what this performance has: On loads one now, and with
-- the performance once that is saved (its load_scripts); Always, whatever performance plays, from now on (the
-- setting lua.always_load, kept as a menu's is)
local ScriptP = { min = 0, max = 2, step = 1, format = function(v) return ({ [0] = "Off", "On", "Always" })[v] end }
local function without(names, one)
  local list = {}
  for name in names:gmatch("%S+") do if name ~= one then list[#list + 1] = name end end
  return list
end
H.script = {
  get = function(r, it)
    local function has(names) return (" " .. names .. " "):find(" " .. it.param .. " ", 1, true) end
    r.p, r.value = ScriptP, has(config.get("lua.always_load")) and 2 or has(perfs.load_scripts) and 1 or 0
    r.text = ScriptP.format(r.value)
    return r
  end,
  set = function(it)
    return function(v)
      local always, names = without(config.get("lua.always_load"), it.param), without(perfs.load_scripts, it.param)
      if v == 2 then always[#always + 1] = it.param elseif v == 1 then names[#names + 1] = it.param end
      local function performance()
        for _, why in ipairs(perfs.set_load_scripts(table.concat(names, " "))) do
          M.message("Script", it.param, why)
          fault.warn("performance", "load_scripts: " .. why)
        end
      end
      -- (the one that takes it first: it runs on, with what it has)
      if v ~= 2 then performance() end
      asleft.set("lua.always_load", table.concat(always, " "))
      if v == 2 then
        performance()
        if card.mode() ~= "normal" then M.message("Script", it.param, "Till power off") end
      end
    end
  end,
}
function H.scripts_fill(m)
  for i = #m, 1, -1 do m[i] = nil end
  local seen = {}
  local function add(name)
    if not seen[name] then m[#m + 1] = { name = name, handler = H.script, param = name } end
    seen[name] = true
  end
  -- (the screen's dashboards have a place of their own, Screen > Dashboard: only one that this performance has)
  local dashboard = require("menu.screen").Dashboard
  for _, name in ipairs(scripts.library()) do if not name:find(dashboard) then add(name) end end
  for name in perfs.load_scripts:gmatch("%S+") do add(name) end
  if #m == 0 then m[1] = M.command_item { name = "None", run = function() end, format = function() return "in SD:/lua/library" end } end
end

-- A submenu for scripts: menu.submenu_item("Arpeggio", { item, ... })
function M.submenu_item(name, items)
  return { name = name, handler = H.menu, menu = items, param = 0 }
end

-- An item that edits a setting of a script (cfg: performance.script_settings), by its row: a number
-- in its range, a choice by its names, a switch On or Off; label, step and format are the row's own,
-- and its default is the item's
function M.setting_item(cfg, key)
  local row = assert(scriptdata.row(cfg, key))
  local kind, choices = row[2], row.choices
  assert(kind ~= "data" and kind ~= "string", key .. ": not for a menu item")
  if kind == "bool" then choices = { false, true } elseif kind == "channel" then choices = channels.All end
  return M.value_item {
    name = row.label or (key:gsub("_", " "):gsub("^%l", string.upper)), path = scriptdata.path(cfg, key),
    choices = choices, min = row.min, max = row.max, step = row.step, default = row[3],
    format = function(v)
      if row.format then return row.format(v) end
      if kind == "bool" then return v and "On" or "Off" end
      return tostring(v)
    end,
    get = function() return scriptdata.value(cfg, key) end,
    set = function(v) assert(scriptdata.put(cfg, key, v)) end,
  }
end

-- A submenu of the settings, in the rows' order (but the data and texts). items, if given, come
-- first, in their order: items of the script's own (a command, a state shown), and the names
-- of rows, which are their setting items there: { loop_item, "bars", stop_item }
function M.settings(name, cfg, items)
  local list, placed = {}, {}
  for _, it in ipairs(items or {}) do
    if type(it) == "string" then
      placed[it] = true
      it = M.setting_item(cfg, it)
    end
    list[#list + 1] = it
  end
  for _, row in ipairs(assert(scriptdata.rows(cfg))) do
    if not placed[row[1]] and row[2] ~= "data" and row[2] ~= "string" then
      list[#list + 1] = M.setting_item(cfg, row[1])
    end
  end
  return M.submenu_item(name, list)
end

-- A name longer than a row is cut on the display: said once in the log, for whoever writes the script
do
  local said_long = {}
  local function name_fits(item)
    local name = item.name
    if type(name) == "string" and #name > M.NameSize and not said_long[name] then
      said_long[name] = true
      log.warn("the item \"%s\" has %d letters: %d fit", name, #name, M.NameSize)
    end
    for _, it in ipairs(item.handler == H.menu and item.menu or {}) do name_fits(it) end
  end

  function M.add(list, item, after)
    name_fits(item)
    local at = #list + 1
    for i, it in ipairs(after ~= nil and list or {}) do
      if it.name == after then
        at = i + 1
        break
      end
    end
    table.insert(list, at, item)
    return item
  end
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
  if bank == S.get(tg, "bank") then return end          -- (turned at the end: the performance's own voice stays)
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
H.voice_bank = {
  tg = true,
  get = function(r, _, _, tg)
    local v = S.get(tg, "bank")
    r.p, r.value, r.at, r.text = bank_p(tg), v, pad3(v), S.bank_name(v, tg)
    r.label = r.at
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
end

H.program = {
  tg = true,
  get = function(r, _, _, tg)
    local value = S.get(tg, "voice")
    r.at = pad3(S.get(tg, "bank")) .. ":" .. pad3(value)
    r.title, r.label, r.text = "TG" .. tg, r.at, S.voice_name(tg)
    -- (Up always has its arrow: it crosses into the next bank. Down does too
    -- at the first voice, but its arrow shows only above it, so that the
    -- first voice of a bank can be seen to be the first.)
    r.less, r.more = value > 1, true
    return r
  end,
  step = function(more, _, tg)
    changing(function()
      step_program(tg, more)
      midi.send_program(tg)
    end, voices_undo(tg))
  end,
  choices = function(_, _, tg)
    local bank = S.get(tg, "bank")
    local names, ids = voices_of(tg, bank)
    return { names = names, ids = ids, bank = bank, current = place(ids, S.get(tg, "voice")),
      choose = function(k)
        if S.get(tg, "bank") ~= bank then return redraw(Update) end     -- (a bank select since: they are another's)
        changing(function()
          tg_set(tg, "voice", ids[k])
          midi.send_program(tg)
        end, voices_undo(tg))
        redraw()
      end }
  end,
}

-- Asks for a performance's save, delete or export, and shows how it went once
-- it is done (it takes some passes): what was done ("Saved") and name (nil: the file's), or that it was not ("Not saved")
-- and why. where(): what goes after the word, known only then. ask(done) asks for it (performance.lua's requests)
local function show_done(title, word, name, ask, where)
  local asked, refused
  local function done(ok, why)
    handle(Update)              -- (what it changed: a name, the list)
    M.message(title, not ok and "Not " .. word:lower() or where and word .. " " .. where() or word,
              ok and (why or name or asked:match("[^/]*$")) or tostring(why))
  end
  if perfs.loading() then return done(nil, "still loading") end         -- (it would be of the next one)
  asked, refused = ask(done)
  if not asked then done(nil, refused) end
end

-- Overwrite ("overwrite") or Use at start ("default": the start-up performance), each asked first, as nothing
-- brings back what was there. "export": the patch editor's JSON, in SD:/export (performance.export_current)
local function save_over(question, whole)
  return { own = true,
    begin = function(it, _, fresh)
      if not fresh then return end
      local function back() handle(Back) end
      ask(it, question, whole:format(it.param == "default" and perfs.name() or perfs.file_name()), function()
        back()
        local start = it.param == "default"
        M.message("", "Saving", "Keep power on", 30000, true)       -- (till it is done)
        show_done(start and "At start" or "", "Saved", perfs.name(), function(done) return perfs.save_as(start, done) end,
          not start and perfs.place or nil)
      end, back)
    end,
  }
end
H.save = { by = {
  overwrite = save_over("Overwrite?", "Overwrite %s?"),
  default = save_over("Use at start?", "Start with %s?"),
  export = { act = function(it)
    handle(Update)                      -- (its list again)
    show_done(it.name, "Exported", nil, perfs.export_current)
  end },
} }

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

-- The performance bank the menus show follows the bank chosen
-- (perfs.chosen_bank(), by the menus or by MIDI) when that
-- changes; else it is the one last stepped to
local function perf_bank()
  local chosen = perfs.chosen_bank()
  if chosen ~= s.seen_perf_bank then
    s.seen_perf_bank = chosen
    s.selected_perf_bank = chosen
  end
  return s.selected_perf_bank
end

-- The bank listed, and its first performance loaded (not if list_only:
-- select_to_load, the performance chosen from the list loads)
local function change_perf_bank(bank, list_only)
  s.selected_perf_bank = bank
  s.selected_perf = 1           -- (what the bank change loads; not the old bank's place)
  perfs.choose_bank(bank)
  s.seen_perf_bank = perfs.chosen_bank()        -- (another from elsewhere is then seen, also the one before)
  flush()
  if not list_only then load_step(perfs.first) end
end

-- A performance loaded from the menus: one step to undo
local function load_perf(id, told)
  local from = perfs.current()
  load_step(function(done, before)
    return perfs.select(id, function(ok, why)
      -- (one that cannot be loaded: a step up or down goes on from it, not to it again)
      s.broken = not ok and why ~= perfs.Replaced and { id = id, from = from } or nil
      done(ok, why)
      if ok and told then M.message("", "Loaded", perfs.name(), nil, true) end
    end, before)
  end)
end

-- Load and Delete (its param): turn through the bank's performances. Load loads each
-- as it is come to, or on Select (select_to_load); Delete asks first
H.performance = {
  begin = function(_, _, fresh)
    -- a redraw starts again from the performance loaded, or asked for (not a
    -- parameter's redraw: a knob turned while browsing, or asked to delete); so
    -- does a bank change that left the selection out of step
    if fresh or not perfs.valid(s.selected_perf) then
      s.selected_perf = perfs.wanted()
      if not fresh then s.asked = nil end       -- (it asked about another)
    end
    if not perfs.valid(s.selected_perf) then    -- (the number is another bank's: this one's first)
      s.selected_perf = next_valid(0, perfs.last() + 1, perfs.last(), true, perfs.valid)
      if not perfs.valid(s.selected_perf) then s.selected_perf = perfs.wanted() end
    end
  end,
  get = function(r, it)
    if not is_open(it) then
      r.at, r.text = pad3(perfs.loaded_bank()) .. ":" .. pad3(perfs.current()), perfs.name()
      return r
    end
    local value = s.selected_perf
    r.at, r.text = pad3(perfs.bank()) .. ":" .. pad3(value), perfs.name(value)
    local loaded = select_to_load() and value == perfs.current() and perfs.bank() == perfs.loaded_bank()
    r.title, r.label = it.name, r.at .. (loaded and " [L]" or "")
    r.less, r.more = true, true
    return r
  end,
  step = function(more, it)
    local value = s.selected_perf
    s.selected_perf = next_valid(value, value, perfs.last(), more, perfs.valid)
    if it.param == "load" and not select_to_load() then load_perf(s.selected_perf) end
  end,
  turn = function(more)                 -- (the bank)
    local bank = perf_bank()
    change_perf_bank(next_valid(bank, bank, perfs.last_bank(), more, perfs.bank_valid), select_to_load())
  end,
  select = function(it)
    local value = s.selected_perf
    if it.param == "load" then
      -- (turned to, it is loaded already: the press is answered, as many ask by it whether it is)
      if not select_to_load() and value == perfs.current() and not perfs.busy() then
        -- (as it is on the card? else the way back to that is asked, as nothing else on the display says that it was changed)
        perfs.ask_edited(function(_, _, edited)
          if not is_open(it) or s.selected_perf ~= value or value ~= perfs.current() then return end
          if not edited then return M.message("", "Loaded: play", perfs.name(value), nil, true) end
          ask(it, "Reload it?", ("Reload %s?"):format(perfs.name(value)), function() load_perf(value, true) end)
          redraw()
        end)
      elseif select_to_load() or value ~= perfs.wanted() then load_perf(value) end
    elseif perfs.valid(value) then
      local bank = perfs.bank()         -- (a bank select meanwhile: not deleted)
      if bank == 1 and value == 1 then return M.message("", "Not deleted", "Start-up sound") end
      local name, file = perfs.name(value), perfs.listed_file(value)      -- (its number may be another's by the answer)
      ask(it, "Delete?", ("Delete %s?"):format(name), function()
        show_done("", "Deleted", name, function(done) return perfs.delete(value, bank, done, file) end)
      end)
    end
  end,
  choices = function(it)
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

-- The bank of performances: each is listed as it is come to, or on Select (select_to_load)
H.perf_bank = {
  get = function(r, it)
    local bank = perf_bank()
    r.at, r.text = pad3(bank), perfs.bank_name(bank)
    r.title = it.name
    r.label = r.at .. (select_to_load() and bank == perfs.chosen_bank() and " [L]" or "")
    r.less, r.more = true, true
    return r
  end,
  step = function(more)
    local bank = perf_bank()
    s.selected_perf_bank = next_valid(bank, bank, perfs.last_bank(), more, perfs.bank_valid)
    if not select_to_load() then change_perf_bank(s.selected_perf_bank) end
  end,
  select = function()
    if select_to_load() then change_perf_bank(perf_bank()) end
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
H.device = names_item(function() return device_names(false) end,
  function(tg) return midi.tg_device_text(tg) end,
  function(tg, _, name) midi.tg_device(tg, name) end,
  function(_, text) return text == "" and "Any" or require("inputnames").label(text) end)

-- The TG's own tuning: the setting tuning.scale's, equal temperament, or a scale in SD:/tuning (looked for
-- as the item is opened, and once a minute at the most)
local scales = { at = -math.huge }
local function scale_names()
  if sched.now() - scales.at > 60e6 then
    scales = tuning.files()
    table.insert(scales, 1, "")
    table.insert(scales, 2, "equal")
    scales.at = sched.now()
  end
  return scales
end
H.tuning = names_item(scale_names, function(tg) return S.get(tg, "tuning") end,
  function(tg, _, name) S.set(tg, "tuning", name) end,
  function(_, text) return text == "" and "As settings" or text == "equal" and "Equal" or (text:gsub("%.scl$", "")) end)

-- A MIDI thru route's input ("1.from") or output ("1.to"): Off, or a
-- device (device_names). A route is set once both ends are: the half
-- chosen is kept (thru_half[route] = { from, to }) until the other is.
local thru_half = {}
local function thru_end(param)
  local r, side = param:match("^(%d+)%.(%a+)$")
  return tonumber(r), side == "from" and 1 or 2
end
H.thru = names_item(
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
  function(_, text) return text == "" and "Off" or require("inputnames").label(text) end, true)

-- A response (lua/response.lua): param is its source (response.Sources).
-- Steps through response.Shapes; a table (from a file, a script) shows as
-- "Custom" until stepped off.
H.response = names_item(function() return response.Shapes end,
  response.get, response.set,
  function(i, text) return i > 0 and (D.ShapeNames[text] or text) or "Custom" end)

-- A TG heard, muted or soloed, until a performance is loaded (mutesolo.lua)
H.mute_solo = names_item(function() return mutesolo.Ways end,
  function(tg) return mutesolo.way(tg) end, function(tg, _, way) mutesolo.set_way(tg, way) end,
  function(_, text) return text end)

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
H.all_voice = { own = true,
  get = function(r, it)
    local bank = S.get(1, "bank")
    r.at = it.param == "voice" and pad3(bank) .. ":" .. pad3(S.get(1, "voice")) or pad3(bank)
    r.label = r.at
    r.text = it.param == "voice" and S.voice_name(1) or S.bank_name(bank, 1)
    r.less, r.more = true, true
    return r
  end,
  step = function(more, it)
    changing(function()
      if it.param == "voice" then step_program(1, more)
      else
        tg_set(1, "bank", S.bank_next(S.get(1, "bank"), more, 1))
        tg_set(1, "voice", S.get(1, "voice"))
      end
      all_as_tg1()
    end, voices_undo(1, s.tgs))
  end,
  choices = function(it)
    local c = H[it.param == "voice" and "program" or "voice_bank"].choices(nil, nil, 1)
    c.choose = function(k)
      if c.bank and S.get(1, "bank") ~= c.bank then return redraw(Update) end
      changing(function()
        tg_set(1, it.param, c.ids[k])
        all_as_tg1()
      end, voices_undo(1, s.tgs))
      redraw(Update)
    end
    return c
  end,
}

-- Store the TG's voice: Down/Up choose the voice, the shortcuts the bank,
-- Select stores it there, asked first if there is a voice (an empty one apart)
H.store = { own = true,
  begin = function(_, tg, fresh)
    if not fresh then return end
    s.store_bank, s.store_voice = S.get(tg, "bank"), S.get(tg, "voice")
    -- (a synth with one bank to store in: there, and at its first free place, but for a voice of it)
    local own = cores.of(tg).OwnBank
    if own and s.store_bank ~= own then
      s.store_bank, s.store_voice = own, 1
      while s.store_voice < cores.of(tg).PerBank and S.bank_voice_name(own, s.store_voice, tg) ~= "" do s.store_voice = s.store_voice + 1 end
    end
  end,
  get = function(r, _, _, tg)
    r.text = ("%s:%s %s"):format(pad3(s.store_bank), pad3(s.store_voice), S.bank_voice_name(s.store_bank, s.store_voice, tg))
    r.less, r.more = s.store_voice > 1, s.store_voice < cores.of(tg).PerBank
    return r
  end,
  step = function(more, _, tg)
    s.store_voice = util.clamp(s.store_voice + (more and 1 or -1), 1, cores.of(tg).PerBank)
  end,
  turn = function(more, _, tg)
    if not cores.of(tg).OwnBank then s.store_bank = S.bank_next(s.store_bank, more, tg) end
  end,
  select = function(it, tg)
    local bank, voice = s.store_bank, s.store_voice
    local place, there = pad3(bank) .. ":" .. pad3(voice), S.bank_voice_name(bank, voice, tg)
    local function store()
      local name = S.voice_name(tg)
      local function done(ok)           -- (why not: the job has said it in Problems)
        local what = not ok and card.locked() and "Read-only card" or place .. " " .. name
        if ok then M.message("Stored in bank", "", what) else M.message("TG" .. tg, "Not stored", what) end
      end
      handle(Back)
      M.message("TG" .. tg, "Storing", "Keep power on", 30000, true)    -- (till it is done)
      local ok, err = S.store_voice(tg, bank, voice, done)
      if not ok then
        log.warn("store: %s", tostring(err))
        done(nil)
      end
    end
    if there == "" or D.of(cores.of(tg)).EmptyVoices[there] then return store() end
    ask(it, "Replace it?", ("Replace %s %s?"):format(place, there), store)
  end,
}

-- Randomize: Select makes it (a random voice for the TG, "voice"; for
-- every TG, "every_tg": synth.voice_random); "init": a new voice (synth.voice_init)
local function randomized(it, tg) return it.param == "every_tg" and "All" or "TG" .. tg end
H.randomize = { own = true,
  get = function(r, it, _, tg)
    r.title = randomized(it, tg)
    r.text = it.param == "init" and "Press: clear" or "Press: random"
    return r
  end,
  select = function(it, tg)
    local all = it.param == "every_tg"
    local first, last = all and 1 or tg, all and s.tgs or tg
    changing(function()
      for t = first, last do
        if it.param == "init" then S.voice_init(t) else S.voice_random(t) end
      end
    end, voices_undo(first, last))
    handle(Back)
    M.message(randomized(it, tg), it.param == "init" and "Cleared" or "Randomized", all and "Every TG" or S.voice_name(first))
  end,
}

-- The problems (fault.problems: a setting, a performance or a script not
-- valid, an error), oldest first, to see without a serial console: turn
-- through them, a problem's text a screen at a time; Select writes the
-- whole log to the card (logging.File)

local problem_page = 1          -- of every problem's pages, in order
H.problems = { own = true,
  get = function(r)
    local list = fault.problems
    if #list == 0 then
      r.title, r.label, r.at, r.text = "", "No problems", "None.", "Press: log"
      return r
    end
    -- (the arrows; with no display each is whole in a view, and a step goes to the next)
    local width = config.get("display.type") == "none" and math.huge or math.max(display.columns() - 2, 1)
    local all = {}
    for i, p in ipairs(list) do
      for _, text in ipairs(util.wrap(p.text, width)) do all[#all + 1] = { i, p.where, text } end
    end
    problem_page = util.clamp(problem_page, 1, #all)
    local i, where, text = unpack(all[problem_page])
    -- (when, for one that came after the start)
    local time = list[i].time or 0
    local when = time >= 60 and ("  %d:%02d:%02d"):format(time / 3600, time / 60 % 60, time % 60) or ""
    r.title, r.label, r.text = ("%d/%d%s"):format(i, #list, when), where, text
    r.at = ("%s, %s:"):format(r.title, where)
    r.whole = r.at .. " " .. list[i].text
    r.less, r.more = problem_page > 1, problem_page < #all
    return r
  end,
  step = function(more) problem_page = problem_page + (more and 1 or -1) end,
  select = function() actions.run("save_log") end,
}

-- The SD card, read-only or in RAM (the item is there only then: boot.mode, boot.sdram): turn to
-- Unlock? Yes, then Select: a reboot that opens it, for that boot. Or to Sync? Yes: what has
-- changed in RAM is written to it
local unlock = false
H.card = { own = true,
  begin = function(_, _, fresh) if fresh then unlock = false end end,
  get = function(r)
    local mode, ram = card.mode(), sdram.status()
    if mode == "normal" then
      r.at = ram.state == "on" and ("Unsaved: %d KB"):format(ram.unwritten) or ram.state == "loading" and "Loading" or "In use"
    else
      r.at = mode == "readonly" and "Read-only" or "Locked: " .. mode
    end
    r.title, r.label = "SD Card", r.at
    r.text = (mode == "normal" and "Sync? " or "Unlock? ") .. (unlock and "Yes" or "No")
    r.at = r.at .. "."
    r.less, r.more = unlock, not unlock
    return r
  end,
  step = function(more) unlock = more end,
  select = function()
    if not unlock then return end
    unlock = false
    if card.mode() == "normal" then actions.run("sync") return end
    M.message("SD", "Restarting", "to unlock it")
    card.reboot("normal")
  end,
}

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
require("menu.programs").install(M, {
  top = function() return undo[#undo] end, busy = function() return loads > 0 end, joined = clear_redo,
  changed = changed, sounds = set_sounds,
  keep = function(kind, n)
    local of_kind = 0
    for i = #undo, 1, -1 do
      if undo[i].kind == kind then of_kind = of_kind + 1 end
      if of_kind == n then table.remove(undo, i) return end
    end
  end,
}, edit_message)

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
--     own = true while it is a screen of its own (Store, a question): text only,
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

-- Fills r with what item it (V: what it is) shows, for a view: r, or nil if it has
-- nothing to show there. A value that is not a number (a script's get) is shown as text.
local function record(r, V, it, up, tg)
  if not look(r, V, it, up, tg) then return nil end
  if r.at then r.text = r.at .. " " .. r.text end
  r.own = r.own or V.own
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
--     unused TGs), round = true if it goes round at its ends,
--     highlight = i, back = true if a Back row ends it, on_back = true while that is highlighted (and
--     highlight is the last item), editing = true while an item's own screen is shown, path = { name, ... } (the items opened to get to the list) }
function M.list()
  local editing = s.current == nil
  local items = s.current or s.parent or {}
  local shown = {}
  for i = 1, #items do
    if not unused(items, i) then shown[#shown + 1] = i end
  end
  return { items = items, shown = shown, highlight = editing and s.item or s.selection, round = goes_round(items),
           back = s.depth > (editing and 1 or 0), on_back = on_back(),
           editing = editing, path = stack_names(s.depth - (editing and 2 or 1)) }
end

function M.value_at(i, r)
  local it, up, tg
  if s.current then
    it, up, tg = at(s.current, i), s.parameter, list_tg()
  elseif s.depth > 0 then
    it, up, tg = at(s.parent, i), s.stack[s.depth - 1].parameter, this_tg()
  end
  local V = it and described(it)
  local open = not s.current and i == s.item
  if V and (open or not V.own) then return record(r or {}, V, it, up, tg) end
  if s.current and it and it.detail and i == s.selection then     -- (what the LCD's line 1 says of it)
    r = r or {}
    for k in pairs(r) do r[k] = nil end
    r.text, r.kind, r.own = it.detail(), "text", true
    return r
  end
  if V or not open or it.handler == H.menu then return nil end
  r = r or {}                           -- (a script's own: the LCD's line)
  for k in pairs(r) do r[k] = nil end
  r.text, r.kind, r.own = value_line, "text", true
  return r
end

function M.value(r)
  if s.current then return nil end
  local it, up, tg = shown_where()
  local V = it and described(it)
  r = V and record(r or {}, V, it, up, tg)
  if not r or r.own then return nil end
  r.item = it
  return r
end

local set_record = {}
function M.set_value(v)
  if type(v) ~= "number" or v ~= v then
    return nil, ("menu: %s is not a number"):format(tostring(v))
  end
  M.dismiss()                   -- (as a key ends it)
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
  set_number(described(it), it, up, tg, r, v)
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
    local kind, capture, apply = voices_undo(tg)
    changing(function()
      if name == "bank" then return set_bank(tg, v) end
      S.set(tg, "voice", v)
      midi.send_program(tg)
      flush()
    end, kind, capture, apply, path)
    return true
  end
  if not D.range_of(t) then return t.set(tg, v) end     -- (a text: the devices it hears)
  local e = bind(path)
  local kind, capture, apply = nil, function()
    local now = read({}, e)
    return now and now.value
  end, e.set
  if e.undo then kind, capture, apply = e.undo() end
  local ok
  changing(function()
    ok, why = t.set(tg, v)
    flush()
  end, kind, capture, apply, path)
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
  local all                             -- (the other menus' items, looked up once a search)
  return { title = l.path[#l.path] or "", names = names, current = place(ids, l.highlight),
           choose = function(k) highlight(ids[k]) end,
           find = function(text)
             if text:find("^%s*$") then return nil end
             all = all or require("menu.find").items(l)
             return require("menu.find").find(all, text)
           end }
end

function M.choices()
  if s.current then                     -- a list: its items
    if s.current.choices then return s.current.choices(s.current) end
    return items_to_choose()
  end
  local it, up, tg = shown_where()
  if not it then return nil end
  if s.asked and s.asked.it == it then return nil end
  local V = described(it)
  if V and V.choices then
    local c = V.choices(it, up, tg)
    local choose = c and c.choose
    if c then
      c.title, c.choose = it.name, users(function(k)
        if this_tg() ~= tg then return redraw(Update) end       -- (the knob has gone on to another TG since)
        return choose(k)
      end)
    end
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
    if it and it.handler and it.handler.live then S.parameter_changed() end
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
      if not mine then M.undo_clear() end
    end, { name = "menu.undo", owner = false })
    -- A script added or removed a menu.build hook
    hooks.watch("menu.build", rebuild)
  end
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "display.show_midi_edits", "display.show_cc_edits" }, M.configure)

return M
