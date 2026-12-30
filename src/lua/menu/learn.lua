-- menu/learn.lua: MIDI learn (learn.lua) in the menus: Learn CC, Learn Mode, Learnt CCs, Forget CCs (H.learn),
-- and what the display says of it: a CC learnt, or why none was, and a knob that waits (midi.learn_pickup).
--
--   learn.install(H, E)      adds H.learn (E: the menu engine, menu.lua), takes learn.lua's hook points, and adds to the menus
--                            M.knob_waits(t, tg, v), for learn.waits, and M.show_waits(), which M.tick runs (a
--                            knob sends many a second: one screen a pass)

local card = require "card"
local hooks = require "hooks"
local layout = require "menu.layout"
local learn = require "learn"
local S = require "synth"
local util = require "util"

local L = {}

local function kept(text) return card.mode() ~= "normal" and "Till power off" or text end

function L.install(H, E)
  local M = E.menu
  local ModeP = { min = 0, max = 1, step = 1, format = layout.Format.on_off }
  local index = 1                       -- (of the list's)

  H.learn = { by = {
    -- Select waits for a control to move, for the parameter last shown in the menus
    learn = { own = true,
      begin = function() learn.prepare() end,
      get = function(r, it)
        local t = learn.current()
        if not t then r.text = "Edit one first"
        elseif learn.armed() then
          r.at, r.text = "Move a control:", t.name
          r.title, r.label = "", "Move a control"
        else
          r.at, r.text = "Select:", t.name
          r.title, r.label = it.name, r.at
        end
        return r
      end,
      select = function() if learn.current() then learn.arm() end end,
    },
    -- learn mode, On or Off (Select flips it): then each parameter shown learns the control moved
    mode = { aside = true,
      get = function(r)
        local v = learn.mode() and 1 or 0
        r.p, r.value, r.text = ModeP, v, ModeP.format(v)
        return r
      end,
      set = function() return function(v) learn.set_mode(v == 1) end end,
      select = function() learn.set_mode(not learn.mode()) end,
    },
    -- each CC learnt in turn; Select asks, and forgets the one shown
    list = { own = true,
      get = function(r)
        local list = learn.list()
        index = util.clamp(index, 1, math.max(#list, 1))
        local e = list[index]
        if not e then r.text = "None" return r end
        r.at, r.text = ("CC%d ch%d"):format(e.cc, e.channel), e.name
        r.title, r.label = r.at, e.mode and "rel" or ""
        r.less, r.more = index > 1, index < #list
        return r
      end,
      step = function(more) index = index + (more and 1 or -1) end,
      select = function(it)
        local e = learn.list()[index]
        if not e then return end
        E.ask(it, ("Forget CC%d?"):format(e.cc), ("Forget CC%d ch%d, %s?"):format(e.cc, e.channel, e.name), function()
          learn.forget(e.channel, e.cc)
          M.message("CC" .. e.cc, "Forgotten", kept(e.name))
        end)
      end,
    },
    -- Select asks, and forgets every CC learnt
    forget = { own = true,
      get = function(r)
        r.text = learn.count() .. " learnt"
        return r
      end,
      select = function(it)
        local n = learn.count()
        if n == 0 then return E.handle "back" end
        E.ask(it, "Forget all?", ("Forget all %d?"):format(n), function()
          learn.forget()
          E.handle "back"
          M.message("", it.name, kept "Done")
        end)
      end,
    },
  } }

  -- What was learnt, and what the CC did before (if anything). Line 1: the
  -- CC and "Learnt" (or what it did before), line 2: what it moves now. The value that the same turn of the
  -- knob moves next is not shown over it
  hooks.on("learn.learnt", function(ch, cc, t, previous, mode)
    S.parameter_changed()               -- (Learn CC's screen, under the message: it waits no more)
    local rel = mode ~= "absolute" and " rel" or ""
    if previous and previous ~= t.name then
      M.message("CC" .. cc, "was " .. previous, t.name .. rel)
    else
      M.message(("CC%d ch%d"):format(cc, ch), "Learnt", t.name .. rel)
    end
    E.hush(M.MessageTime)
  end, { name = "menu.learn", owner = false })
  hooks.on("learn.several", function() M.message("", "Several moved", "Move just one") end,
           { name = "menu.learn", owner = false })
  hooks.on("learn.refused", function(why, _, cc)
    if why == "nrpn" then M.message("", "Not learnt", "It sends NRPNs", nil, true)
    else M.message("CC" .. cc, "Menu key", "Use Learn CC", nil, true) end
  end, { name = "menu.learn", owner = false })

  -- A knob that waits: "TG1 Cutoff", "50, knob 61", each as the menus show that value
  local waits, record = {}, {}
  function M.knob_waits(t, tg, v) waits.t, waits.tg, waits.v = t, tg, v end
  function M.show_waits()
    local t, tg, v = waits.t, waits.tg, waits.v
    if not t then return end
    waits.t = nil
    if tg == "all" then tg = 1 end
    local r, e = M.target_value(type(tg) == "number" and ("tg%d.%s"):format(tg, t.name) or (t.path:gsub("^%-", "")), record)
    local from = e and e.t.from_cc
    if not from then return end
    if t.turned then v = 127 - v end
    local _, value, text = layout.shown(e.p, e.t, e.tg, from(v), e.get)
    local now = r.text
    if r.p.picture or M.Pictures[r.p.format] then now, text = r.value, value end       -- (a bar: its number)
    local line = ("%s, knob %s"):format(now, text)
    if #line > 14 then line = value > r.value and "Knob is higher" or "Knob is lower" end
    E.say(e, r.label, line)
  end
end

return L
