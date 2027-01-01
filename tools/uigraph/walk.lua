-- walk.lua: MiniDexed's menus walked by their knob, every way there is, and what was met as a graph (graph.lua).
-- The menus are the real ones (src/lua/), over the host test menus' stand-in for the rest of a Pi
-- (tests/host/menus/world.lua); what the knob does is what the settings say (controls.encoders).
--
--   local ui = walk(repo, out [, options])      options: tgs (8), cores ({ "dexed" }), change = a Lua file run before
--                                     the menus are built, as SD:/lua/startup.lua is; condition = a name of
--                                     walk.Conditions, what is not as usual: then of ui.changes only what changes,
--                                     not what takes it back
--     ui.g            the graph; its state 1 is what shows after the start
--     ui.states[n]    { path, item, open, depth, kind, asks, says, text, tg, place, items, at }: below
--     ui.changes      what the actions change, below
--     ui.turned[n]    { [a] = true } of the actions that stay in state n but show something else there (a value steps);
--                     nil: none
--     ui.time         the states that end by themselves, { [n] = true }
--     ui.how[n]       the actions that led there first, by the fewest: { a, ... }
--     ui.told[n]      what a message in passing said on that way (one that the next press does not end, and so is no
--                     state: a read-only card, how long a change lasts), or nil
--     ui.said[n]      { [a] = text }: what such a message says as an action is done there that leads nowhere
--     ui.restarts     the actions that ask for a restart of the Pi, { { state = , action = }, ... }
--     ui.strange      what the model did not foresee, each a line: if there is any, the rest is not to be believed (and ui.changes is empty)
--
-- A state is what the menus are doing, whatever the values are: an item highlighted in a list, or an item's own
-- screen open; on that, whether it asks something (and which answer is chosen), or waits for a key or a control;
-- or a message over any of these. An arc is one action: a detent, a click, a double click, a long press, a detent
-- with the knob pressed. Turning a value changes the value, not the state: an arc back to the same state.
--
-- ui.states[n]:
--   path     as menu.path() has it; item: the name of what is highlighted or open; open: its own screen shows
--   depth    how many items were opened to get there
--   kind     "list", "value" (a number, names, a switch), "screen" (any other: Store, a voice, a question), "message"
--   asks     the text shown, when it asks or waits
--   place    path and item, with TGn and OPn for any TG and operator
--   says     the text of a message; text: what the display shows (shows), and the value's number
--   items    how many items the list has (at: which this one is), or that it is in
--
-- ui.changes: for the first state of each place, each action that changed anything:
--   { state = n, action = a, back = b }           action b at once after it puts all back as it was
--   { state = n, action = a, undo = true }        no action of the knob does, but the menus' undo does
--     knob = true    and the knob can ask for that: back to the list, then press and turn left
--     reload = true  from a performance that is saved, loading it again does, by the knob: with all else that is not saved
--     saved = true   ... or one action of the knob does: what is lost is only what was not saved
--   { state = n, action = a }                     nor that
--     card = "file"  it wrote or deleted that file of the card; new = true: one that was not there
--     near = true    turned back, the value is not quite what it was, which was between its steps
-- "All" is the performance as its file would have it, what was learnt, the MIDI thru routes and the card.

local graph = require "graph"

local M = {}

M.Triggers = { { "click", "click" }, { "double_click", "double click" }, { "long_press", "long press" } }
M.Turns = { { "turn", "turn" }, { "press_turn", "press and turn" } }
M.Wait = 10000                  -- ms: what goes by itself has gone by then

-- What may be not as usual, and could be known from the start: { name, what it is }
M.Conditions = {
  { "readonly", "the card is read-only (boot.mode)" },
  { "empty", "nothing on the card but the first performance and an empty bank, no MIDI device, nothing edited yet" },
  { "one", "one TG" },
}

-- The effects' steps, which the stand-in has not: from C++'s rows (src/audio/effect_*.h)
local function real_steps(repo, native)
  local rows, effects = {}, dofile(repo .. "/src/lua/fxparams.lua")
  for _, e in ipairs(effects) do
    local f = assert(io.open(("%s/src/audio/effect_%s.h"):format(repo, e.name)))
    rows[e.name] = {}
    for name, numbers, flags in f:read("*a"):gmatch '\n\tX %(%w+, "([%w_]+)", ([^"]+), "[^"]*", [^\n]-(Flag%w+)' do
      local step = numbers:match "([%d.]+)f?$"
      if step then rows[e.name][name] = { tonumber(step), flags == "FlagLog" and 2 or 0 } end
    end
    f:close()
  end
  local info_of = native.md_fx_param_info
  function native.md_fx_param_info(e, p, info)
    local param = effects[e + 1] and effects[e + 1].params[p + 1]
    local row = param and rows[effects[e + 1].name][param.name]
    local there = info_of(e, p, info)
    if row then info.step, info.flags = row[1], row[2] end
    return there
  end
end

-- The master volume, which the stand-in forgets, and the MIDI devices plugged in, which it counts from 1, as C++ does not
local function real_values(native, devices)
  local volume, target_of, ffi = 0, native.md_curve_target, require "ffi"
  function native.md_master_volume(v) volume = v end
  function native.md_curve_target(target, tg, arg, applied)
    if target == 2 and applied ~= 1 then return volume end
    return target_of(target, tg, arg, applied)
  end
  local names = {}
  for i = 1, #devices + 1 do names[i] = ffi.new("char[16]", devices[i] or "") end
  function native.md_ev_device_name(i) return ffi.cast("const char *", names[i + 1] or names[#names]) end
end

-- The files' sizes, which the stand-in gives as 0 (a voice bank is known by its size)
local function real_sizes()
  local lfs = require "lfs"
  local each = lfs.each
  function lfs.each(folder, fn)
    return each(folder, function(name, attrs)
      local f = attrs.mode == "file" and io.open(folder .. "/" .. name, "rb")
      if f then
        attrs.size = f:seek "end"
        f:close()
      end
      return fn(name, attrs)
    end)
  end
end

-- What the controls do, from the settings: { { name, spec, steps }, ... }. (Not hold, which restarts the Pi, nor
-- press and release, which are for pedals)
local function actions_of(controls)
  local list = {}
  local function add(whose, c, names, steps, way)
    for _, x in ipairs(names) do
      if c[x[1]] then list[#list + 1] = { whose .. x[2] .. way, c[x[1]], steps } end
    end
  end
  for i, e in ipairs(controls.encoders) do
    local whose = #controls.encoders > 1 and "knob " .. i .. ": " or ""
    add(whose, e, { M.Turns[1] }, 1, " right")
    add(whose, e, { M.Turns[1] }, -1, " left")
    if e.switch then
      add(whose, e, M.Triggers, nil, "")
      add(whose, e, { M.Turns[2] }, 1, " right")
      add(whose, e, { M.Turns[2] }, -1, " left")
    end
  end
  for i, b in ipairs(controls.buttons) do add("button " .. i .. ": ", b, M.Triggers, nil, "") end
  return list
end

-- What the card has: a few performances in two banks, two voice banks, a library of a folder and three files, and a CC learnt, so that no
-- list is empty
local function furnish(world)
  local function bank(name)             -- (32 voices, their values within their ranges)
    local voice, all = ("\25"):rep(118), {}
    for i = 1, 32 do all[i] = voice .. ("%-10s"):format(name .. " " .. i) end
    return "\240\67\0\9\32\0" .. table.concat(all) .. "\0\247"
  end
  world.put("SD:/sysex/voice/000001_mine.syx", bank "MINE")
  world.put("SD:/sysex/voice/000003_more.syx", bank "MORE")
  world.put("SD:/sysex/library/Basses/deep.syx", bank "DEEP")
  world.put("SD:/sysex/library/Basses/round.syx", bank "ROUND")
  world.put("SD:/sysex/library/bells.syx", bank "BELL")
  for bank, folder in ipairs { "001_One", "002_Two" } do
    for id = bank == 1 and 2 or 1, 4 do
      world.put(("SD:/performance/%s/%06d_P%d.lua"):format(folder, id, id),
                ("return { tg = { { channel = 1, volume = %d } } }"):format(id * 10 + bank))
    end
  end
  world.put("SD:/midi-learn.lua", 'return { { channel = 1, cc = 21, path = "tg1.pan", name = "TG1 Pan" } }')
end

return setmetatable(M, { __call = function(_, repo, out, options)
  options = options or {}
  local condition = options.condition
  local tgs, card = condition == "one" and 1 or options.tgs or 8, out .. "/card"
  local print = print
  _G.print = function() end             -- (what the modules say as they start)
  local world = dofile(repo .. "/tests/host/menus/world.lua")(repo, out, card, { cores = options.cores or { "dexed" }, tgs = tgs })
  world.native.md_tg_max = function() return tgs end
  real_steps(repo, world.native)
  real_sizes()
  real_values(world.native, condition == "empty" and {} or { "umidi1", "ttyS1" })
  os.execute(("mkdir -p '%s/performance/002_Two' '%s/sysex/voice' '%s/sysex/library/Basses' '%s/export'")
    :format(card, card, card, card))
  world.put("SD:/performance.lua", "return { tg = { { channel = 1 } } }")
  if condition ~= "empty" then furnish(world) end
  local locked = false                  -- (once the card has what the walk starts from)
  if condition == "readonly" then world.native.md_boot_mode = function() return 1 end end
  world.native.md_card_locked = function() return locked and 1 or 0 end
  if options.change then dofile(options.change) end
  world.start()

  local actions = require "actions"
  local lock = require "card"
  local hooks = require "hooks"
  local learn = require "learn"
  local menu = require "menu"
  local midi = require "midi"
  local performance = require "performance"
  local synth = require "synth"
  local targets = require "targets"

  -- (every write to the card is noted: [path] = true)
  local written = {}
  local open, remove, rename = io.open, os.remove, os.rename
  io.open = function(path, mode)
    if mode and mode:find "[wa+]" then
      local why = lock.refusal(path, true)      -- (as lfs.lua, which is not here, has it)
      if why then return nil, why, 13 end
      written[path] = true
    end
    return open(path, mode)
  end
  os.remove = function(path)
    if locked then return nil, lock.refusal(path), 13 end
    written[path] = true
    return remove(path)
  end
  os.rename = function(a, b)
    if locked then return nil, lock.refusal(b), 13 end
    written[b] = true
    return rename(a, b)
  end
  -- (whether Load asks "Reload it?" hangs on what was changed since, which a state here does not hold: it always asks)
  performance.ask_edited = function(done) done(nil, nil, true) end
  -- (the users' own banks are read as Lua starts, which it does not here: [bank] = the voices it had)
  local ownvoices, banks = require "ownvoices", {}
  local store = ownvoices.store
  ownvoices.store = function(core, bank, n, voice)
    banks[bank] = banks[bank] or bank.voices
    return store(core, bank, n, voice)
  end
  local restarted = false
  world.native.md_reboot = function() restarted = true end
  world.native.md_reboot_as = function() restarted = true return 1 end

  -- A performance in which no TG is like another, saved; and on it work that is not: so that what is lost shows
  local unsaved = true
  local function begin()
    performance.choose_bank(2)          -- (so that the lists are read again)
    world.settle()
    performance.choose_bank(1)
    performance.select(condition == "empty" and 1 or 2)
    world.settle()
    if unsaved then
      for tg = 1, tgs do synth.set_voice_name(tg, "EDITED " .. tg) end
      synth.set_master_volume(50)
      synth.set(1, "note_shift", 3)
    end
    learn.start()
    world.settle()
    menu.undo_clear()
  end
  local function saved()
    for tg = 1, tgs do
      for _, it in ipairs(menu.menus.all_tgs) do
        local t = it.path and targets.find((it.path:gsub("^all", "tg" .. tg)))
        if t and t.min and t.max and t.max - t.min > 2 * tgs and not t.numbers then
          t.set(tg, math.floor((t.min + t.max) / 2) - tgs + tg)
        end
      end
    end
    performance.save_as(false)
    world.settle()
  end
  -- (the library is read as its menu is first opened, and the venue EQ's file written as it first changes)
  menu.go "/TG1/Library"
  for _ = 1, 20 do world.tick(200) end
  menu.go "/Venue EQ"
  menu.event "select"
  menu.event "up"
  world.wait(M.Wait)
  performance.choose_bank(1)
  performance.select(condition == "empty" and 1 or 2)
  world.settle()
  saved()
  begin()
  os.execute(("rm -rf '%s.was' && cp -a '%s' '%s.was'"):format(card, card, card))
  for path in pairs(written) do written[path] = nil end
  locked = condition == "readonly"

  local controls = actions_of(world.cfg.controls)
  local names = {}
  for a, c in ipairs(controls) do names[a] = c[1] end
  local ui = { g = graph.new(names), states = {}, changes = {}, turned = {}, time = {}, restarts = {}, strange = {} }
  local g = ui.g
  local said = {}
  local function strange(text)
    if not said[text] then ui.strange[#ui.strange + 1] = text end
    said[text] = true
  end

  -- (and what goes on by itself, a voice being stored: else it would be written after the card is put back)
  local jobs = require "jobs"
  local function settle()
    if performance.busy() then world.settle() end
    while jobs.busy() do jobs.tick() end
  end
  local function act(a)
    local ok, why = actions.run(controls[a][2], controls[a][3])
    if ok == nil then strange(("%s: %s"):format(names[a], tostring(why))) end
    settle()
  end

  -------------------------------------------------------------------------
  -- The state shown

  local function question(line) return line and (line:match "%?$" or line:match "%? %a+$") end
  local Waits = { ["Play a key"] = true, ["Move a control"] = true }
  local said_passing
  local function shown()
    said_passing = nil
    if select(4, menu.message_text()) then
      said_passing = table.concat({ menu.message_text() }, " ", 1, 3):gsub("^%s+", "")
      menu.dismiss()
    end
    local list, item, is_open = menu.list(), menu.current()
    local items = list.items
    local x = { path = menu.path(), item = item and item.name or "", open = is_open, items = #list.shown, at = 1,
                depth = #list.path + (is_open and 1 or 0) }
    for i, k in ipairs(list.shown) do if k == list.highlight then x.at = i end end
    x.text = table.concat({ menu.shown_text() }, " "):gsub("%c[^ ]*", ""):gsub("%s+", " ")
    x.shows = x.text
    if is_open and x.kind ~= "message" then x.text = x.text .. " " .. tostring((menu.value() or {}).value or "") end
    for name in x.path:gmatch "[^/]+" do x.tg = tonumber(name:match "^TG(%d+)$") or x.tg end
    if menu.message_text() then
      x.kind, x.says = "message", table.concat({ menu.message_text() }, " "):gsub("%s+", " ")
    elseif is_open then
      local r = menu.value()
      x.kind = r and r.value and "value" or "screen"
      local _, label, text = menu.shown_text()
      if question(label) or question(text) or Waits[text] or Waits[label] then
        x.asks = Waits[label] and label or question(label) and label .. " " .. text or text
      end
    else
      x.kind = "list"
      x.items = #items > 0 and x.items or 0
      x.back = list.on_back or nil      -- (the Back row: no item, though one can be on it)
    end
    x.place = ((is_open and x.path or x.path:gsub("/$", "") .. "/" .. x.item)
      :gsub("^/TG%d+", "/TGn"):gsub("/OP%d+", "/OPn"))
    local name = x.path .. (is_open and "" or " > " .. x.item) .. (x.asks and " [" .. x.asks .. "]" or "")
    if x.kind == "message" then name = name .. " (a message)" end
    return name, x
  end

  -------------------------------------------------------------------------
  -- To a state again, from the start, all as it was

  local function put_back_card()
    if not next(written) then return end
    os.execute(("rm -rf '%s' && cp -a '%s.was' '%s'"):format(card, card, card))
    for b, voices in pairs(banks) do b.voices = voices end
    synth.start(world.cfg)              -- (the voice banks are listed only at the start)
    begin()
    for path in pairs(written) do written[path] = nil end
  end
  local how = {}                        -- [n] = { the actions that lead to it from the start }
  local function reset()
    menu.dismiss()
    settle()
    while menu.undo_count() > 0 do
      if not menu.undo() then break end
      settle()
    end
    learn.set_mode(false)
    menu.event "home"
    hooks.run("midi.note_on", 1, 60, 100)       -- (a limit that waits for a key waits on after its screen is left)
    menu.dismiss()
    put_back_card()
    if performance.bank() ~= 1 then     -- (an empty one is listed, though nothing of it loads: no step to undo)
      menu.go "/Performance/Bank"       -- (the menus look at the bank listed only there)
      performance.choose_bank(1)
      world.settle()
      menu.go "/Performance/Bank"
    end
    menu.undo_clear()
    menu.event "home"
    if locked then learn.start() end    -- (what was forgotten is not on the card, which would say so)
    if condition == "empty" then learn.target(nil) end
    restarted = false
    math.randomseed(1)                  -- (Randomize makes the same again)
  end
  local function to(n)
    reset()
    for _, a in ipairs(how[n]) do act(a) end
    local name = shown()
    if name ~= g.names[n] then strange(("%s: another time, the same actions came to %s"):format(g.names[n], name)) end
  end

  -------------------------------------------------------------------------
  -- Every action in every state

  ui.how, ui.told, ui.said = how, {}, {}
  reset()
  local first, x = shown()
  how[g:state(first)], ui.states[1] = {}, x
  local n = 1
  while g.names[n] do
    for a = 1, #controls do
      to(n)
      act(a)
      local name, there = shown()
      local m = g:state(name)
      if not how[m] then
        how[m] = { unpack(how[n]) }
        how[m][#how[m] + 1], ui.states[m] = a, there
        ui.told[m] = said_passing or ui.told[n]
      end
      g:arc(n, a, m)
      if m == n and said_passing then
        ui.said[n] = ui.said[n] or {}
        ui.said[n][a] = said_passing
      end
      if m == n and there.text ~= ui.states[n].text then 
        ui.turned[n] = ui.turned[n] or {}
        ui.turned[n][a] = true
      end
      if restarted then ui.restarts[#ui.restarts + 1] = { state = n, action = a } end
    end
    to(n)
    world.wait(M.Wait)
    local name = shown()
    if name ~= g.names[n] then
      ui.time[n] = true
      if ui.states[n].kind ~= "message" then strange(("%s: goes to %s by itself"):format(g.names[n], name)) end
    end
    n = n + 1
  end
  _G.print = print
  if #ui.strange > 0 then return ui end

  -------------------------------------------------------------------------
  -- What each action changes, and what takes it back

  local function text_of(path, at)
    local f = open((path:gsub("^SD:", at)), "rb")
    local text = f and f:read "*a"
    if f then f:close() end
    return text
  end
  -- (the files as they are, of those that are not as they were)
  local function files()
    local list = {}
    for path in pairs(written) do
      path = path:gsub("%.md%-tmp$", "")
      if path:find "^SD:" and not path:find "%.log$" and text_of(path, card) ~= text_of(path, card .. ".was") then
        list[#list + 1] = path
      end
    end
    table.sort(list)
    return list
  end
  local function all()
    world.wait(M.Wait)                  -- (some are saved a while after)
    world.settle()
    local t = { performance.text(), performance.name(), synth.master_volume(), tostring(performance.select_channel()), tostring(learn.mode()), learn.count() }
    for r, x in pairs(midi.thru) do
      if type(x) == "table" then t[#t + 1] = ("%s %s>%s"):format(r, tostring(x[1]), tostring(x[2])) end
    end
    for _, path in ipairs(files()) do t[#t + 1] = path .. "\n" .. (text_of(path, card) or "") end
    return table.concat(t, "\n")
  end
  local function after(n, ...)
    to(n)
    for _, a in ipairs { ... } do act(a) end
    return all()
  end
  begin()                               -- (the walk's own changes, if undo did not take all of them back)
  reset()
  local before, done = all(), {}
  for n, x in ipairs(ui.states) do
    local place = x.place .. (x.asks or "") .. x.kind .. tostring(x.open)
    if not done[place] then
      done[place] = true
      local was = after(n)
      for a = 1, #controls do
        if after(n, a) ~= was then
          local change = { state = n, action = a }
          for _, path in ipairs(files()) do     -- (one written over, before any that are new)
            local new = text_of(path, card .. ".was") == nil or nil
            if not change.card or change.new and not new then change.card, change.new = path, new end
          end
          for b = 1, condition and 0 or #controls do
            if not change.back and after(n, a, b) == was then change.back = b end
          end
          if not change.back and not condition then
            to(n)
            act(a)
            change.undo = menu.undo() and all() == was or nil
            to(n)
            act(a)
            menu.dismiss()
            if select(2, menu.current()) then menu.event "back" end
            menu.event "press_down"
            settle()
            change.knob = change.undo and all() == was or nil
            to(n)
            local function now() return (menu.value() or {}).value end
            local value = now()
            for b = 1, #controls do
              if value and controls[b][1] == controls[a][1]:gsub("%a+$", { left = "right", right = "left" }) then
                act(a)
                local other = now()
                act(b)
                change.near = other and now() and value ~= now() and math.abs(value - now()) <= math.abs(value - other) + 1e-9 or nil
              end
            end
          end
          ui.changes[#ui.changes + 1] = change
          if after(n) ~= was then begin() end   -- (undo did not take it back)
        end
      end
    end
  end
  -- (again, from the performance as it is saved: what its reload would bring back, by the knob)
  local load = g.by_name["/Performance/Load"]
  if not condition and load then
    local right, left
    for a, name in ipairs(names) do
      if name == "turn right" then right = a elseif name == "turn left" then left = a end
    end
    unsaved = false
    begin()
    for _, c in ipairs(ui.changes) do
      if not c.back and not c.card and right and left then
        local was = after(c.state)
        for b = 1, #controls do
          if not c.saved and after(c.state, c.action, b) == was then c.saved = true end
        end
        to(c.state)
        act(c.action)
        menu.dismiss()
        menu.event "home"
        for _, a in ipairs(how[load]) do act(a) end
        act(right)
        act(left)
        c.reload = all() == was or nil
        begin()
      end
    end
    unsaved = true
    reset()
    begin()
  end
  reset()
  if all() ~= before then strange "the performance is not as it was before the walk" end
  return ui
end })
