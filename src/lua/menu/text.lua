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

-- Adds the item to H; E: the menu engine (menu.lua, "What an item is")
function M.install(H, E)
  local s, this_tg, handle = E.s, E.tg, E.handle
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
      done = function(name)
        handle("back")
        E.menu.message("", "Saving", "Keep power on", 30000, true)
        E.show_done("", function() return "Saved " .. perfs.place() end, name,
                    function(done) return perfs.save_new(name, done) end)
      end,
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
      any = true,               -- (any may be typed)
    },
  }
  -- (an encoder steps through letters, figures and the marks in voices' names)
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
    local function set(v) S.set_voice_name(tg, v) end
    E.changing(function() set(text) end, nil, function() return voice_name(tg) end, set)
  end

  -- The text a kind starts from, padded to its size
  local function size_of(kind)
    if type(kind.size) == "function" then return kind.size(this_tg()) end
    return kind.size
  end
  local function initial(kind, tg)
    local size = size_of(kind)
    return (kind.initial(tg) .. (" "):rep(size)):sub(1, size)
  end

  local function typing(it) return s.input_active == it.param end

  H.text = {
    begin = function(it, tg, fresh)
      local kind = TextKinds[it.param]
      -- (a redraw while a name is typed: the text and the cursor kept, unless a voice's
      -- name changed from elsewhere, as one loaded. menu.lua clears input_active on Back
      -- and Home)
      if not fresh or typing(it) and (it.param ~= "voice_name" or initial(kind, tg) == s.input_text) then return end
      s.input_text, s.input_position, s.input_active = initial(kind, tg), 0, it.param
    end,
    get = function(r, it, _, tg)
      if E.is_open(it) and typing(it) then
        r.text, r.cursor = s.input_text, s.input_position
        r.label, r.title = TextKinds[it.param].title(tg)
      elseif it.param == "voice_name" and tg then
        r.text = voice_name(tg)
      else
        return nil
      end
      return r
    end,
    step = function(more, it, tg)       -- (the character at the cursor)
      local text, at = s.input_text, s.input_position
      local char = step_char(text:byte(at + 1) or 0, more, TextKinds[it.param].invalid)
      s.input_text = text:sub(1, at) .. string.char(char) .. text:sub(at + 2)
      if it.param == "voice_name" then set_voice_name(tg, s.input_text) end
    end,
    turn = function(more, it)
      s.input_position = util.clamp(s.input_position + (more and 1 or -1), 0, size_of(TextKinds[it.param]) - 1)
    end,
    select = function(it)
      local kind = TextKinds[it.param]
      if kind.done then kind.done(s.input_text) else handle("back") end
    end,
  }

  local menu = E.menu
  local function entering()
    local kind = TextKinds[s.parameter]
    local it = E.item()
    if not kind or s.current or not it or it.handler ~= H.text or not typing(it) then return nil end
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
      if (c < 32 or c > 126 or kind.invalid[c] and not kind.any) and c ~= s.input_text:byte(i) then c = 32 end
      out[i] = string.char(c)
    end
    menu.dismiss()
    s.input_text = table.concat(out)
    s.input_position = util.clamp(math.floor(position or s.input_position), 0, size_of(kind) - 1)
    if s.parameter == "voice_name" then set_voice_name(this_tg(), s.input_text) end
    E.redraw()
    return true
  end
end

return M
