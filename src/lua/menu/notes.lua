-- menu/notes.lua: the menus' note limits, note shift and note filter of a
-- TG (H.notes), and setting the limits from a key played.

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
  local hooks = require "hooks"
  local channels = require "channels"
  local Omni, Disabled = channels.Omni, channels.Disabled
  local s, S, F = E.s, E.S, E.F
  local display, item_name, this_tg, tg_shortcut = E.display, E.item_name, E.tg, E.tg_shortcut
  local edit_value, value_screen = E.edit_value, E.value_screen
  local handle, flush = E.handle, E.flush
  -- the menu events (menu.lua's M.Events)
  local Update, UpdateParameter, Select = "update", "update_parameter", "select"
  local StepDown, StepUp, PressAndStepDown, PressAndStepUp = "down", "up", "press_down", "press_up"
  -- Note limits and the note filter:
  -- [param] = { the TG state's key, the performance file's path (the
  -- range: lua/perffile.lua), the format }
  local TGRows = require("perffile").by_path
  local NoteItems = {
    low = { "note_low", "note_low", F.note }, high = { "note_high", "note_high", F.note },
    shift = { "note_shift", "note_shift", F.signed },
    filter = { "note_every", "note_filter.every", F.every },
    filter_pos = { "note_offset", "note_filter.offset" },
  }

  -- Note limits from a key: Select on Low, High or Split waits for the next
  -- note on (from any device or channel, and not played), while the menu
  -- stays on that item. Split: the TG plays from that key up, and the other
  -- TGs on its channel that played it stop just below.
  local learning                -- { tg, param, parent, item }, while waiting
  local function set_limits(tg, low, high)
    local st = S.tg_state(tg)
    S.note_limits(tg, low or st.note_low, high or st.note_high, st.note_shift)
  end

  local learn_key
  local Notes                   -- (the note items' source, below)

  local function stop_learning()
    learning = nil
    hooks.off("midi.note_on", learn_key)
  end

  -- Select on a key item: waits for a key, or stops waiting
  local function toggle_learning(tg, param)
    if learning then
      stop_learning()
    else
      learning = { tg = tg, param = param, parent = s.parent, item = s.item }
      hooks.on("midi.note_on", learn_key, { order = -1000 })
    end
  end

  function learn_key(_, key, velocity)
    local l = learning
    if not l or velocity == 0 then return end
    stop_learning()
    if s.parent ~= l.parent or s.item ~= l.item or this_tg() ~= l.tg then
      return                    -- the menu moved on: the note plays
    end
    local tg = l.tg
    local st = S.tg_state(tg)
    if l.param == "low" then
      set_limits(tg, key, math.max(key, st.note_high))
    elseif l.param == "high" then
      set_limits(tg, math.min(key, st.note_low), key)
    else
      set_limits(tg, key, math.max(key, st.note_high))
      local ch = S.channel(tg)
      for t = 1, s.tgs do
        local o = S.tg_state(t)
        local och = S.channel(t)
        if t ~= tg and (och == ch or och == Omni or ch == Omni) and och ~= Disabled
           and o.note_low < key and o.note_high >= key then
          set_limits(t, o.note_low, key - 1)
        end
      end
    end
    handle(Update)
    flush()
    return true         -- used: not played
  end

  -- The value of a note item (not Split: a key played sets it)
  local ps = setmetatable({}, { __mode = "k" })  -- [item] = its p (its range set at each read)
  Notes = {
    tg = true,
    get = function(r, it, _, tg)
      local n = NoteItems[it.param]
      if not n then return nil end
      local st = S.tg_state(tg)
      local row = TGRows[n[2]]
      local v = st[n[1]]
      local p = ps[it] or { step = 1, format = n[3], default = row[3] }
      ps[it] = p
      p.min, p.max = row.min, n[1] == "note_offset" and st.note_every - 1 or row.max
      r.p = p
      r.value, r.text = v, n[3] and n[3](v) or tostring(v)
      return r
    end,
    set = function(it, _, tg)
      local key = NoteItems[it.param][1]
      return function(v)
        local st = S.tg_state(tg)
        local t = { note_low = st.note_low, note_high = st.note_high,
              note_shift = st.note_shift, note_every = st.note_every,
              note_offset = st.note_offset }
        t[key] = v
        if key:match("^note_[lhs]") then
          S.note_limits(tg, t.note_low, t.note_high, t.note_shift)
        else
          S.note_filter(tg, t.note_every, t.note_offset)
        end
      end
    end,
  }

  function H.notes(event)
    local tg = this_tg()
    if s.parameter == "split" then
      if event == Select then
        toggle_learning(tg, "split")
      elseif event == PressAndStepDown or event == PressAndStepUp then
        tg_shortcut(event)
        return
      elseif event ~= Update and event ~= UpdateParameter then
        return
      end
      local st = S.tg_state(tg)
      display("TG" .. tg, item_name(),
        learning and "Play a key" or F.note(st.note_low) .. ".." .. F.note(st.note_high),
        false, false)
      return
    end
    if event == Select and (s.parameter == "low" or s.parameter == "high") then
      toggle_learning(tg, s.parameter)
      event = Update
    elseif learning and learning.param == s.parameter and (event == StepDown or event == StepUp) then
      stop_learning()
    end
    if learning and learning.param == s.parameter and learning.tg == tg then
      if edit_value(event, Notes, tg_shortcut) then
        display("TG" .. tg, item_name(), "Play a key", false, false)
      end
      return
    end
    value_screen(event, Notes, "TG" .. tg, tg_shortcut)
  end
  E.Values[H.notes] = Notes
end

return M
