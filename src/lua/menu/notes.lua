-- menu/notes.lua: the menus' note limits of a TG set from a key played: Low
-- and High (H.note_key: items with a path too, stepped as any), Split.
--
--   notes.install(H, E)   adds H.note_key, H.split (E: the menu engine,
--                         menu.lua)

local hooks = require "hooks"
local channels = require "channels"
local S = require "synth"
local util = require "util"

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua). The events are
-- menu.lua's (menu.Events: each named as it is).
function M.install(H, E)
  local Omni, Disabled = channels.Omni, channels.Disabled
  local s, screen, item_name, this_tg = E.s, E.screen, E.item_name, E.tg
  local handle, flush = E.handle, E.flush

  -- Note limits from a key: Select on Low, High or Split waits for the next
  -- note on (from any device or channel, and not played), while the menu
  -- stays on that item. Split: the TG plays from that key up, and the other
  -- TGs on its channel that played it stop just below.
  local learning                -- { tg, param, parent, item }, while waiting
  local function set_limits(tg, low, high)
    local st = S.tg_state(tg)
    S.note_limits(tg, low or st.note_low, high or st.note_high, st.note_shift)
  end

  -- Every TG's limits, for undo (Split changes several)
  local function every_limits()
    local list = {}
    for t = 1, s.tgs do
      local st = S.tg_state(t)
      list[t] = { st.note_low, st.note_high }
    end
    return list
  end
  local function set_every_limits(list)
    for t, x in ipairs(list) do set_limits(t, x[1], x[2]) end
    flush()
  end

  local learn_key

  local function stop_learning()
    learning = nil
    hooks.off("midi.note_on", learn_key)
  end

  -- Waiting for a key for TG tg's item param (not for one left meanwhile)
  local function waiting(tg, param)
    return learning and learning.tg == tg and learning.param == param
  end

  -- Select on a key item: waits for a key, or stops waiting
  local function toggle_learning(tg, param)
    if waiting(tg, param) then
      stop_learning()
    else
      learning = { tg = tg, param = param, parent = s.parent, item = s.item }
      hooks.on("midi.note_on", learn_key, { name = "menu.notes", owner = false, order = -1000 })
    end
  end

  function learn_key(_, key, velocity)
    local l = learning
    if not l or velocity == 0 then return end
    stop_learning()
    if s.parent ~= l.parent or s.item ~= l.item or this_tg() ~= l.tg then
      return                    -- the menu moved on: the note plays
    end
    E.changing(function()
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
    end, "note limits", every_limits, set_every_limits)
    handle("update")
    flush()
    return true         -- used: not played
  end

  -- Low, High (param "low", "high"): a value, or the key played
  function H.note_key(event)
    local tg, param = this_tg(), s.parameter
    if event == "select" then
      toggle_learning(tg, param)
      event = "update"
    elseif waiting(tg, param) and (event == "down" or event == "up") then
      stop_learning()
    end
    H.target(event)
    if waiting(tg, param) then screen("TG" .. tg, item_name(), "Play a key", false, false) end
  end

  E.Asks[H.note_key] = function(it, tg)
    if waiting(tg, it.param) then return "Play a key" end
  end

  function H.split(event)
    local tg = this_tg()
    if event == "select" then
      toggle_learning(tg, "split")
    elseif not E.is_redraw(event) then
      if event ~= "down" and event ~= "up" then E.shortcut(event) end
      return
    end
    local st = S.tg_state(tg)
    screen("TG" .. tg, item_name(), waiting(tg, "split") and "Play a key"
           or util.note_name(st.note_low) .. ".." .. util.note_name(st.note_high), false, false)
  end
end

return M
