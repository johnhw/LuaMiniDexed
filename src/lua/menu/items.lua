-- menu/items.lua: the items that scripts make (menu.value_item, target_item, command_item, setting_item, settings,
-- submenu_item, add), and the menus' own that do something: Undo, Panic, Lock, Performance > Scripts.
--
--   items.install(M, H, E)   into menu.lua's M and H (the items by name); E: what it asks of the engine

local kinds = require "kinds"
local actions = require "actions"
local asleft = require "asleft"
local card = require "card"
local channels = require "channels"
local config = require "config"
local fault = require "fault"
local hooks = require "hooks"
local perfs = require "performance"
local scriptdata = require "scriptdata"
local scripts = require "scripts"
local util = require "util"
local log = util.logger("menu")

local Module = {}

function Module.install(M, H, E)
local Back, Update, as_owner, ask, at, handle, history =
  E.Back, E.Update, E.as_owner, E.ask, E.at, E.handle, E.history
local parent_name, redraw, s, turned_back =
  E.parent_name, E.redraw, E.s, E.turned_back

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
-- title = fn(): what line 1 has at its right, if not the name of the menu that it is in (command_item too).
-- kept = true: what it sets stays on the card (a read-only one: the menus say that it does not).
-- path = "script.NAME.KEY": the target it is (targets.lua), for MIDI learn.
-- ask = fn(v) -> text or nil: asked before v is set, if what is lost by it cannot be had back
-- ("Lose 9:40?"; "What an item is", above).
-- or, for one of a list, choices = { 1, 2, 4, 8 } in place of min, max and step: get
-- gives, and set and format take, one of them (a value get gives that is not one shows as
-- the first). choices may be a function that gives them: what there is changes (drives).
-- get, set and format run as the script that made the item
-- (hooks.current), so the tasks and curves set starts are the script's,
-- and go when it is unloaded, and an error is the script's.
local function choice_item(spec)
  local of, get, set, format = spec.choices, spec.get, spec.set, spec.format or tostring
  local choices = type(of) == "function" and of() or of
  local function place(v)
    for i, c in ipairs(choices) do if c == v then return i end end
    return 1
  end
  return { name = spec.name, was = spec.was, min = 1, max = #choices,
           default = spec.default ~= nil and place(spec.default) or nil,
           count = type(of) == "function" and function() choices = of() return #choices end,
           get = function() return place(get()) end,
           set = function(i) set(choices[i]) end,
           path = spec.path, title = spec.title, ask = spec.ask and function(i) return spec.ask(choices[i]) end, kept = spec.kept,
           format = function(i) return format(choices[i]) end }
end
function M.value_item(spec)
  if spec.choices then spec = choice_item(spec) end
  local format = spec.format or tostring
  local p = { min = spec.min or 0, max = spec.max or 127, step = spec.step or 1,
              default = spec.default, format = format }
  local owner = hooks.owner_now()
  local function set(v) as_owner(owner, spec.set, v) end
  history.set_owner[set] = owner
  local function read()
    if spec.count then p.max = spec.count() end
    local v = spec.get()
    return v, tostring(format(v))
  end
  return { name = spec.name, was = spec.was ~= spec.name and spec.was or nil, kept = spec.kept, handler = {
    get = function(r)
      r.p = p
      r.value, r.text = as_owner(owner, read)
      if spec.title then r.title = as_owner(owner, spec.title) end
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
      r.title, r.text = spec.title and as_owner(owner, spec.title) or parent_name(), as_owner(owner, format)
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
-- One loaded from SD:/lua/scripts, as Lua starts, whatever is set here: often a copy of an example that an older version's
-- docs asked for, which goes on in the place of the library's newer one
local StartP = { min = 0, max = 0, step = 1, format = function() return "At start" end }
local function at_start(name)
  local s = scripts.loaded[name]
  return s and s.from and s.from:sub(1, #scripts.Dir + 1) == scripts.Dir .. "/"
end
H.script = {
  get = function(r, it)
    local function has(names) return (" " .. names .. " "):find(" " .. it.param .. " ", 1, true) end
    r.p, r.value = ScriptP, has(config.get("lua.always_load")) and 2 or has(perfs.load_scripts) and 1 or 0
    r.text = ScriptP.format(r.value)
    if at_start(it.param) then r.p, r.value, r.text = StartP, 0, "At start" end
    return r
  end,
  set = function(it)
    return function(v)
      if at_start(it.param) then return end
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
  for _, name in ipairs(scripts.list()) do if at_start(name) and not name:find(dashboard) then add(name) end end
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
    name = row.label or kinds.title(key), was = not row.label and (key:gsub("_", " "):gsub("^%l", string.upper)) or nil, path = scriptdata.path(cfg, key),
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
end

return Module
