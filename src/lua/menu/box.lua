-- menu/box.lua: the menus' items of the box itself: the MIDI devices, thru, a TG's tuning and response, mute and solo, the
-- problems, the SD card.
--
--   box.install(E)   adds to menu.lua's M and to E.items, the items by name (E: the menu engine, menu.lua)

local D = require "menu.layout"
local S = require "synth"
local actions = require "actions"
local card = require "card"
local config = require "config"
local display = require "display"
local events = require "events"
local fault = require "fault"
local midi = require "midi"
local mutesolo = require "mutesolo"
local native = require "native"
local perfs = require "performance"
local response = require "response"
local sched = require "sched"
local sdram = require "sdram"
local storage = require "storage"
local tuning = require "tuning"
local util = require "util"

local Module = {}

function Module.install(E)
local M, H = E.menu, E.items
local ask, is_open, names_item, redraw =
  E.ask, E.is_open, E.names_item, E.redraw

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
  function(_, text, tg) return mutesolo.text(tg, text) end)
-- ... and every TG heard again (All TGs)
H.all_heard = { act = function()
  local any = mutesolo.mark() ~= nil
  mutesolo.clear()
  M.message("", "Every TG", any and "is heard again" or "is heard")
end }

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
-- A restart loses what was changed and cannot be saved on a card that is locked: it is saved on a USB drive, if there is
-- one; else that is asked first, as it is of other files that are in RAM alone
local function unlock_card(it)
  local function restart(said)
    M.message("SD", "Restarting", said or "to unlock it")
    card.reboot("normal")
  end
  local function if_sure(lost, said)
    if not lost then return restart(said) end
    if is_open(it) then
      ask(it, "Lose changes?", nil, restart)
      redraw()
    end
  end
  local ram = sdram.status()
  local files = ram.state == "on" and ram.unwritten > 0
  perfs.ask_edited(function(_, _, edited)
    local drive = edited and storage.first()
    if not drive then return if_sure(edited or files) end
    M.message("", "Saving", "on the USB drive", 30000, true)
    local function done(ok, why)
      if not ok then fault.warn("unlock", tostring(why)) end
      if_sure(not ok or files, "Saved on USB")
    end
    local path, why = perfs.save_aside(drive, done)
    if not path then done(nil, why) end
  end)
end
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
  select = function(it)
    if not unlock then return end
    unlock = false
    if card.mode() == "normal" then actions.run("sync") return end
    unlock_card(it)
  end,
}
end

return Module
