-- midimap.lua: what comes in, changed before anything else has it: by input and channel, to another channel, transposed,
-- softer or louder, one controller as another, or left out.
--
-- Menu: MIDI Map (at the end of the main menu), Rule 1 to 4. A message goes through each rule that it fits, in order:
--   Input       which one; Any
--   From Ch     which channel; 0: All
--   To Ch       the channel it is then on; 0: Same; 17: Nothing (it is left out)
--   Transpose   notes, in semitones. One moved off the keys' range is left out
--   Velocity    of 100 %: 50 is half as hard, 200 twice
--   From CC     which controller; -1: none of them changes
--   To CC       the controller that it is then; -1: Nothing
--
-- The settings are the box's, for every performance (SD:/scripts/midimap.lua): they are about your keyboards and not about
-- a song. Choose Always in Performance > Scripts. A key that is let go ends what it struck, whatever was turned
-- meanwhile. The MIDI clock, and SysEx, are not changed.

local hooks = require "hooks"
local inputnames = require "inputnames"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"

local Rules, Nothing = 4, 17
local Inputs = { "Any", "umidi1", "umidi2", "umidi3", "umidi4", "ttyS1", "ttyS2", "rtp", "udp", "ble" }
local Keys = { "input", "from", "to", "transpose", "velocity", "cc", "to_cc" }

local rows = { box = true }
for n = 1, Rules do
  for _, row in ipairs {
    { "input", "choice", "Any", choices = Inputs, format = function(v) return v == "Any" and v or inputnames.label(v) end },
    { "from", "number", 0, min = 0, max = 16, label = "From Ch", format = function(v) return v == 0 and "All" or tostring(v) end },
    { "to", "number", 0, min = 0, max = Nothing, label = "To Ch",
      format = function(v) return v == 0 and "Same" or v == Nothing and "Nothing" or tostring(v) end },
    { "transpose", "number", 0, min = -48, max = 48, format = function(v) return require("kinds").number_text({ min = -48, max = 48, unit = "st" }, v) end },
    { "velocity", "number", 100, min = 10, max = 300, step = 5, format = function(v) return v .. "%" end },
    { "cc", "number", -1, min = -1, max = 119, label = "From CC", format = function(v) return v < 0 and "None" or tostring(v) end },
    { "to_cc", "number", -1, min = -1, max = 119, label = "To CC", format = function(v) return v < 0 and "Nothing" or tostring(v) end },
  } do
    row.label = row.label or row[1]:gsub("^%l", string.upper)
    row[1] = row[1] .. n
    rows[#rows + 1] = row
  end
end

local used = {}                 -- the rules that change something: { input =, from =, ... } each
local function look(cfg)
  used = {}
  for n = 1, Rules do
    local r = {}
    for _, key in ipairs(Keys) do r[key] = cfg[key .. n] end
    if r.to ~= 0 or r.transpose ~= 0 or r.velocity ~= 100 or r.cc >= 0 then used[#used + 1] = r end
  end
end
local cfg = performance.script_settings("midimap", rows, look, look)
look(cfg)

local playing = {}              -- [the key, as it came in] = what it plays, channel * 128 + note; false: nothing

local NoteOff, NoteOn, KeyPressure, Control, SysEx = 0x80, 0x90, 0xA0, 0xB0, 0xF0
hooks.on("midi.in", function(device, data, n, cable)
  local status = data[0]
  if status >= SysEx or n < 2 or #used == 0 and next(playing) == nil then return end
  local ch, kind, d1 = status % 16 + 1, status - status % 16, data[1]
  local key = device .. ":" .. tostring(cable) .. ":" .. ch * 128 + d1
  if kind == NoteOn and data[2] == 0 then kind = NoteOff end

  if kind == NoteOff or kind == KeyPressure then        -- to the note that the key struck
    local to = playing[key]
    if kind == NoteOff then playing[key] = nil end
    if to == nil then return end
    if not to then return true end
    data[0], data[1] = status - ch + math.floor(to / 128), to % 128
    return
  end

  local d2 = n > 2 and data[2] or 0
  for _, r in ipairs(used) do
    if (r.input == "Any" or r.input == device) and (r.from == 0 or r.from == ch) then
      if r.to == Nothing then ch = nil
      elseif r.to ~= 0 then ch = r.to end
      if kind == NoteOn then
        d1, d2 = d1 + r.transpose, math.max(1, math.min(127, math.floor(d2 * r.velocity / 100 + 0.5)))
        if d1 < 0 or d1 > 127 then ch = nil end
      elseif kind == Control and r.cc == d1 then
        if r.to_cc < 0 then ch = nil else d1 = r.to_cc end
      end
      if not ch then break end
    end
  end
  if kind == NoteOn then
    local before = playing[key]         -- (struck again with no note off)
    if before and before ~= (ch and ch * 128 + d1) then midi.note_off(math.floor(before / 128), before % 128) end
    playing[key] = ch and ch * 128 + d1 or false
  end
  if not ch then return true end
  data[0], data[1] = kind + ch - 1, d1
  if n > 2 then data[2] = d2 end
end, { order = -50 })

-- (ch nil: every channel)
hooks.on("midi.panic", function(ch)
  for key, to in pairs(playing) do
    if ch == nil or to and math.floor(to / 128) == ch then playing[key] = nil end
  end
end)

hooks.on("menu.build", function(menus)
  local items = {}
  for n = 1, Rules do
    local rule = {}
    for i, key in ipairs(Keys) do rule[i] = menu.setting_item(cfg, key .. n) end
    items[n] = menu.submenu_item("Rule " .. n, rule)
  end
  menu.add(menus.main, menu.submenu_item("MIDI Map", items))
end)

return {
  unload = function()
    for _, to in pairs(playing) do if to then midi.note_off(math.floor(to / 128), to % 128) end end
  end,
}
