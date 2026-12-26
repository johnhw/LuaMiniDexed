-- menu/text.lua: the menus' text entry (H.text): a new performance's name,
-- a TG's voice name, or what to look for in the library. Each detent steps the character at the cursor;
-- with the button pressed, it moves the cursor. A keyboard types it
-- (menukeys.lua) through the engine's:
--   menu.text()   the text being entered: { text, position, size } (the
--           text is always size long, padded with spaces), or nil
--   menu.set_text(text, position)   sets it (characters it may not have
--           become spaces, unless they were there; held to its size) and
--           the cursor, and redraws: true, or nil and why. A voice name is
--           written at once, and undone as other changes.

--   text.install(H, E)   adds H.text (E: the menu engine, menu.lua)

local perfs = require "performance"
local S = require "synth"
local util = require "util"
local cores = require "cores"

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua). The events are
-- menu.lua's (menu.Events: each named as it is).
function M.install(H, E)
  local s, screen, this_tg, handle = E.s, E.screen, E.tg, E.handle
  local note_value, noted = E.note_value, E.noted
  local voice_name = S.voice_name
  -- the characters a name may not have: [byte] = true (a performance's:
  -- those FAT forbids in a file name, performance.Forbidden)
  local PerfNameInvalid = {}
  for c in perfs.Forbidden:gmatch(".") do PerfNameInvalid[c:byte()] = true end
  local VoiceNameInvalid = { [127] = true }

  -- The two texts: for each, the characters it may not have, its length,
  -- its title (left, right), and the text to start from
  local TextKinds = {
    performance_name = {        -- a new performance's name
      invalid = PerfNameInvalid, size = perfs.NameSize,
      title = function() return "Performance Name", "" end,
      initial = function() return perfs.new_name() end,
    },
    voice_name = {              -- the voice name of the TG two menus up
      invalid = VoiceNameInvalid, size = function(tg) return cores.of(tg).NameSize end,
      title = function(tg) return "Name", "TG" .. tg end,
      initial = function(tg) return voice_name(tg) end,
    },
    library_find = {            -- what to look for in the library (menu/library.lua)
      invalid = {}, size = require("menu.library").TextSize,
      title = function() return "Find", "Library" end,
      initial = function() return E.find_text.initial() end,
      done = function(text) return E.find_text.done(text) end,
    },
  }
  -- (an encoder steps through letters, figures and the marks in voices' names; any may be typed)
  for c = 33, 126 do
    if not string.char(c):find("[%u%d%.%-]") then TextKinds.library_find.invalid[c] = true end
  end

  -- The next printable character up or down that the text may have; one
  -- outside them (a voice name may have any byte) goes to the nearest end
  local function step_char(char, up, invalid)
    if char < 32 then return 32 end
    if char > 126 then return 126 end
    if not up then
      if char > 32 then
        repeat char = char - 1 until not invalid[char] or char == 32
      end
    elseif char < 126 then
      repeat char = char + 1 until not invalid[char] or char == 126
    end
    return char
  end

  -- A voice name changed (by the encoder or typed): written, as an undo step
  local function set_voice_name(tg, text)
    local before = voice_name(tg)
    local function set(v) S.set_voice_name(tg, v) end
    if before == text then set(text) return end         -- (written all the same, as ever)
    local u = note_value(before, set)
    set(text)
    noted(u, text)
  end

  local SetText = "text"        -- (the event menu.set_text sends: a redraw)

  -- The text a kind starts from, padded to its size
  local function size_of(kind)
    if type(kind.size) == "function" then return kind.size(this_tg()) end
    return kind.size
  end
  local function initial(kind, tg)
    local size = size_of(kind)
    return (kind.initial(tg) .. (" "):rep(size)):sub(1, size)
  end

  function H.text(event)
    local kind = TextKinds[s.parameter]
    if not kind then return end
    local tg = s.parameter == "voice_name" and this_tg() or 1

    local position = s.input_position
    local function char_at(i) return s.input_text:byte(i + 1) or 0 end
    local char = char_at(position)

    local typing = s.input_active == s.parameter
    if event == "update" and typing and s.parameter ~= "voice_name" then
      -- a redraw while a name is typed (a performance loaded): the
      -- text kept (menu.lua clears input_active on Back and Home)
    elseif event == "update" and typing and s.parameter == "voice_name"
           and initial(kind, tg) == s.input_text then
      -- a redraw while the voice name is typed: the cursor kept (unless
      -- the name changed from elsewhere: a voice loaded)
    elseif event == "update" then
      s.input_text = initial(kind, tg)
      s.input_position, position = 0, 0
      char = char_at(0)
      s.input_active = s.parameter
    elseif event == "down" or event == "up" then
      char = step_char(char, event == "up", kind.invalid)
    elseif event == "select" then
      if s.parameter == "performance_name" then
        local name = s.input_text
        handle("back")
        E.show_done("", "New Performance", "Completed",
                    function(done) return perfs.save_new(name, done) end)
        return
      end
      if kind.done then return kind.done(s.input_text) end
      -- the voice name: shown again
    elseif event == SetText then
      position = s.input_position
      char = char_at(position)
    elseif event == "press_down" or event == "press_up" then
      if event == "press_down" then
        position = math.max(position - 1, 0)
      else
        position = math.min(position + 1, size_of(kind) - 1)
      end
      s.input_position = position
      char = char_at(position)
    else
      return
    end

    local text = s.input_text
    text = text:sub(1, position) .. string.char(char) .. text:sub(position + 2)
    s.input_text = text

    -- the voice name is written when a character changes, not when viewed
    if s.parameter == "voice_name" and (event == "down" or event == "up" or event == SetText) then
      set_voice_name(tg, text)
    end

    -- cursor on and moved to the character: ESC [?25h ESC [2;<column>H
    local cursor = "\27[?25h\27[2;" .. (position + 2) .. "H"
    local left, right = kind.title(tg)
    screen(right, left, text .. " " .. cursor, false, false)
  end

  -- For a view: the name being typed, with its cursor; else a TG's voice
  -- name (menu.lua's sources)
  E.Values[H.text] = {
    get = function(r, it, _, tg)
      if s.input_active == it.param and not s.current and s.parent and s.parent[s.item] == it then
        r.text, r.cursor = s.input_text, s.input_position
        return r
      end
      if it.param == "voice_name" and tg then
        r.text = voice_name(tg)
        return r
      end
    end,
  }

  local menu = E.menu
  local function entering()
    local kind = TextKinds[s.parameter]
    if not kind or s.current or s.input_active ~= s.parameter then return nil end
    local it = s.parent and s.parent[s.item]
    if not it or it.handler ~= H.text then return nil end
    return kind
  end

  function menu.text()
    local kind = entering()
    if not kind then return nil end
    return { text = s.input_text, position = s.input_position, size = size_of(kind) }
  end

  function menu.set_text(text, position)
    local kind = entering()
    if not kind then return nil, "menu: no name is being typed" end
    local out = {}
    for i = 1, size_of(kind) do
      local c = text:byte(i) or 32
      if (c < 32 or c > 126 or kind.invalid[c] and not kind.done) and c ~= s.input_text:byte(i) then c = 32 end
      out[i] = string.char(c)
    end
    menu.dismiss()
    s.input_text = table.concat(out)
    s.input_position = util.clamp(math.floor(position or s.input_position), 0, size_of(kind) - 1)
    handle(SetText)
    E.flush()
    return true
  end
end

return M
