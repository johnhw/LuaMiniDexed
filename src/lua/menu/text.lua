-- menu/text.lua: the menus' text entry (H.text): a new performance's name,
-- or a TG's voice name. Each detent steps the character at the cursor;
-- with the button pressed, it moves the cursor. A keyboard types it
-- (menukeys.lua) through the engine's:
--   menu.text()   the text being entered: { text, position, size } (the
--           text is always size long, padded with spaces), or nil
--   menu.set_text(text, position)   sets it (characters it may not have
--           become spaces, unless they were there; held to its size) and
--           the cursor, and redraws: true, or nil and why. A voice name is
--           written at once, and undone as other changes.

local M = {}

-- Adds the handlers to H; E: the menu engine (menu.lua)
function M.install(H, E)
  local perfs = require "performance"
  local util = require "util"
  local s, S, display, this_tg = E.s, E.S, E.display, E.tg
  local start_timer, voice_name, handle = E.start_timer, E.voice_name, E.handle
  local note_change, noted = E.note_change, E.noted
  -- the menu events (menu.lua's M.Events)
  local Update, Select, Back = "update", "select", "back"
  local StepDown, StepUp, PressAndStepDown, PressAndStepUp = "down", "up", "press_down", "press_up"
  local PerfNameInvalid = { [92] = true, [47] = true, [58] = true, [42] = true,
          [63] = true, [34] = true, [60] = true, [62] = true, [124] = true }
  local VoiceNameInvalid = { [127] = true }

  -- The two texts: for each, the characters it may not have, its length,
  -- its title (left, right), and the text to start from
  local TextKinds = {
    performance_name = {        -- a new performance's name
      invalid = PerfNameInvalid, size = 14,
      title = function() return "Performance Name", "" end,
      initial = function() return perfs.new_name() end,
    },
    voice_name = {              -- the voice name of the TG two menus up
      invalid = VoiceNameInvalid, size = require("voices").NameSize,
      title = function(tg) return "Name", "TG" .. tg end,
      initial = function(tg) return voice_name(tg) end,
    },
  }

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
    local u = note_change({}, before, set)
    set(text)
    noted(u, text)
  end

  local SetText = "text"        -- (the event menu.set_text sends: a redraw)

  -- The text a kind starts from, padded to its size
  local function initial(kind, tg)
    return (kind.initial(tg) .. (" "):rep(kind.size)):sub(1, kind.size)
  end

  function H.text(event)
    local kind = TextKinds[s.parameter]
    if not kind then return end
    local tg = s.parameter == "voice_name" and this_tg() or 1

    local position = s.input_position
    local function char_at(i) return s.input_text:byte(i + 1) or 0 end
    local char = char_at(position)

    if event == Update and s.input_active == "performance_name" and s.parameter == "performance_name" then
      -- a redraw while a name is typed (a performance loaded): the
      -- text kept (menu.lua clears input_active on Back and Home)
    elseif event == Update and s.input_active == "voice_name" and s.parameter == "voice_name"
           and initial(kind, tg) == s.input_text then
      -- a redraw while the voice name is typed: the cursor kept (unless
      -- the name changed from elsewhere: a voice loaded)
    elseif event == Update then
      s.input_text = initial(kind, tg)
      s.input_position, position = 0, 0
      char = char_at(0)
      s.input_active = s.parameter
    elseif event == StepDown or event == StepUp then
      char = step_char(char, event == StepUp, kind.invalid)
    elseif event == Select then
      if s.parameter == "performance_name" then
        local ok = perfs.save_new(s.input_text)
        display("", "New Performance", ok and "Completed" or "Error", false, false)
        start_timer(function() handle(Back) end)
        return
      end
      -- the voice name: shown again
    elseif event == SetText then
      position = s.input_position
      char = char_at(position)
    elseif event == PressAndStepDown or event == PressAndStepUp then
      if event == PressAndStepDown then
        position = math.max(position - 1, 0)
      else
        position = math.min(position + 1, kind.size - 1)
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
    if s.parameter == "voice_name" and (event == StepDown or event == StepUp or event == SetText) then
      set_voice_name(tg, text)
    end

    -- cursor on and moved to the character: ESC [?25h ESC [2;<column>H
    local cursor = "\27[?25h\27[2;" .. (position + 2) .. "H"
    local left, right = kind.title(tg)
    display(right, left, text .. " " .. cursor, false, false)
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
    return { text = s.input_text, position = s.input_position, size = kind.size }
  end

  function menu.set_text(text, position)
    local kind = entering()
    if not kind then return nil, "menu: no name is being typed" end
    local out = {}
    for i = 1, kind.size do
      local c = text:byte(i) or 32
      if (c < 32 or c > 126 or kind.invalid[c]) and c ~= s.input_text:byte(i) then c = 32 end
      out[i] = string.char(c)
    end
    s.input_text = table.concat(out)
    s.input_position = util.clamp(math.floor(position or s.input_position), 0, kind.size - 1)
    handle(SetText)
    E.flush()
    return true
  end
end

return M
