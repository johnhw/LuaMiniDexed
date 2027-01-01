-- menu/undo.lua: undo and redo (notes/hdmi.md): the changes made through the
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
--
--   local history = undo.install(M, E)     M: menu.lua, which gets M.undo, M.redo, M.undo_count, M.undo_name,
--                                 M.undo_clear and M.sound_step; E: what it asks of it
--   history.changing(change, kind, capture, apply, at), .changed, .applying, .load_step, .voices(first, last)
--   history.turned_back(again)    press and turn in a list
--   history.own_load()            a performance the menus (or a step) asked for is being applied
--   history.set_owner             [a setter] = the script that it is of
--   history.set_sound(tg, sound)  a TG's sound put back
--   history.top(), .busy(), .joined(), .sounds(list), .keep(kind, n)    for menu/programs.lua

local fault = require "fault"
local hooks = require "hooks"
local jobs = require "jobs"
local midi = require "midi"
local perfs = require "performance"
local S = require "synth"
local sched = require "sched"
local util = require "util"

local Module = {}

function Module.install(M, E)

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
  local title = E.item_shown()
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
  step.name = E.name_of(step.path)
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
  if not ok then return E.refused(why) end
  midi.send_program(tg)
end
local function set_sounds(list)
  for _, x in ipairs(list) do set_sound(x[1], x[2]) end
  E.flush()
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
  now.settings, now.master_volume, now.tune_offset, now.tunings = nil, nil, nil, false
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
    applying(ask, function()
      local noted, why = pcall(function() step = load_begins(path, t) end)
      -- (the load is done all the same, and then what was before it cannot be undone: a box with one knob would stay in
      -- a performance that cannot be written down)
      if not noted then
        fault.warn("menu.undo", why)
        M.undo_clear()
      end
    end, function(ok) load_ended(step, ok) end)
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

local function keep(kind, n)            -- (the n-th of a kind from the newest, if there is one, goes)
  local of_kind = 0
  for i = #undo, 1, -1 do
    if undo[i].kind == kind then of_kind = of_kind + 1 end
    if of_kind == n then table.remove(undo, i) return end
  end
end

return { changing = changing, changed = changed, applying = applying, load_step = load_step, voices = voices_undo,
         turned_back = turned_back, set_owner = set_owner, set_sound = set_sound, sounds = set_sounds, joined = clear_redo, keep = keep,
         top = function() return undo[#undo] end, busy = function() return loads > 0 end,
         own_load = function() return mine end }
end

return Module
