-- dx7menus.lua (the core dexed): how the DX7's values show, in menu/layout.lua. (The voice
-- editor's menus are made from dexed.lua, by synthcore.lua.)

local voices = require "voices"
local waves = require "waves"
local util = require "util"
local synth = require "synth"

-- M: layout.lua's table (its Format, Looks and Menus, to add to)
return function(M)
  local F = M.Format
  local names, choice = M.names, M.choice
  local to_note = util.note_name

  -- the voice parameters' formats (voices.lua's fields name them): of a parameter's number,
  -- as dexed.lua has it
  F.algorithm = function(v)               -- (33-128: a script's, with its name)
    local name = v > 32 and package.loaded.algorithms and package.loaded.algorithms.name(v)
    return name and ("%d %s"):format(v, name) or tostring(v)
  end
  -- (33 to 128 only where a script has defined some, or the voice has one: they play as the DX7's nearest)
  local algorithm
  M.Looks["voice.algorithm"] = { range = function(p, tg)
    algorithm = algorithm or require("targets").find "voice.algorithm"
    local most = math.max(32, tg and tonumber(algorithm.get(tg)) or 0)
    local a = package.loaded.algorithms
    for n in pairs(a and a.defined or {}) do most = math.max(most, n) end
    p.max = most
    return p
  end }
  F.lfo_wave = choice(voices.Waves, 1)     -- (Waves[0]: triangle)
  F.breakpoint = function(v) return to_note(v + 21) end        -- (0: A-1)
  F.curve = choice(voices.Curves, 1)
  F.osc_mode = names { "Ratio", "Fixed" }
  F.op_wave = function(i)                 -- (by its place in the list, from 0)
    local w = waves.List[i + 1]
    return w and w.label or "?"
  end
  F.freq_system = names { "DX7", "TX81Z Ratio", "TX81Z Fixed" }
  F.eg_shift = names { "Off", "48 dB", "24 dB", "12 dB" }
  F.peg_range = names { "8 Oct", "2 Oct", "1 Oct", "1/2 Oct" }
  F.key_curve = function(v) return v == 0 and "DX7" or "Curve " .. v end   -- (synth.key_curve)

  -- An operator's frequency (a format of coarse and fine: get(name) gives
  -- the operator's other parameters): its ratio, or its fixed frequency
  local FixedMultiplier = { [0] = 1, 10, 100, 1000 }
  function F.op_coarse(v, get)
    if get("mode") == 0 then return v == 0 and "0.50" or v .. ".00" end
    return tostring(FixedMultiplier[v % 4])
  end
  function F.op_fine(v, get)                      -- (a half rounds up: 0.605 is 0.61)
    local coarse = get("coarse")
    if get("mode") == 0 then
      return ("%.2f"):format((coarse == 0 and 0.5 or coarse) * (1 + v / 100) + 1e-9)
    end
    return ("%.3fHz"):format(FixedMultiplier[coarse % 4] * 1.023293 ^ v + 1e-9)
  end
  -- The TX81Z's (tx81z.lua), as its system is set: a ratio unless fixed
  local function tx81z_text(get)
    local tx81z = require "tx81z"
    local fixed = get("tx81z.mode") == tx81z.System.fixed
    local x = tx81z.frequency(fixed and tx81z.System.fixed or tx81z.System.ratio,
            get("tx81z.coarse"), get("tx81z.fine"), get("tx81z.range"))
    return fixed and ("%dHz"):format(x) or ("%.2f"):format(x)
  end
  function F.tx81z_freq(_, get) return tx81z_text(get) end
  function F.tx81z_range(v, get) return v .. " " .. tx81z_text(get) end

  -- An operator's wave parameter (slot 1 or 2): the range and the name its
  -- wave gives it
  local wave_params = setmetatable({}, { __mode = "k" })  -- [a wave's parameter] = its p
  local function wave_param(slot)
    return function(p, _, _, get)
      local prm = waves.param(waves.List[get "wave" + 1], slot)
      if not prm then return p end
      local wp = wave_params[prm]
      if not wp then
        wp = { min = prm.min or 0, max = prm.max, step = 1, label = prm.label }
        wave_params[prm] = wp
      end
      return wp
    end
  end

  local Looks = M.Looks
  -- (a voice's parameters: as voices.lua's rows say)
  local function format(name, f)
    local look = Looks[name] or {}
    Looks[name], look.format = look, F[f.format]
  end
  for name, f in pairs(voices.VoiceField) do format("voice." .. name, f) end
  for name, f in pairs(voices.OpField) do format("op." .. name, f) end
  Looks["op.p1"].range = wave_param(1)
  Looks["op.p2"].range = wave_param(2)

  -- Voice names that mean an empty slot (the program steps pass over them)
  M.EmptyVoices = {
    ["EMPTY     "] = true, ["          "] = true,
    ["----------"] = true, ["~~~~~~~~~~"] = true,
  }

  local Menus = M.Menus
  M.insert(Menus.tg, "polyphony", { "Phase", "phase" })
  M.insert(Menus.all_tgs, "polyphony", "phase")
  -- An operator's TX81Z items only while its frequency is a TX81Z's
  local op = Menus.operator
  op.fill = "fx_fill"
  for i, item in ipairs(op) do
    if item == "tx81z.coarse" or item == "tx81z.fine" or item == "tx81z.range" then
      op[i] = { false, item, when = function(tg, n) return synth.voice_number(tg, "op" .. n .. ".tx81z.mode") ~= 0 end }
    end
  end
  -- The pitch envelope and the LFO in menus of their own
  local function gather(label, pattern, also)
    local list, group, at = Menus.edit_voice, { prefix = Menus.edit_voice.prefix }, nil
    for i = #list, 1, -1 do
      local path = type(list[i]) == "table" and list[i][2] or list[i]
      if type(path) == "string" and (path:find(pattern) or path == also) then
        table.insert(group, 1, table.remove(list, i))
        at = i
      end
    end
    local name = "voice." .. label
    Menus[name] = group
    table.insert(list, at, { label, menu = name, inside = true })
  end
  gather("Pitch EG", "^pitch_eg")
  gather("LFO", "^lfo%.", "pitch_mod_sens")

  -- DX7 Exchange: voices and banks to a real one and from it (dx7swap.lua)
  M.insert(Menus.tg, "@device", { "DX7 Exchange", menu = "dx7_exchange" })
  Menus.dx7_exchange = { fill = function(m)
    for i = #m, 1, -1 do m[i] = nil end
    local config, menu, swap = require "config", require "menu", require "dx7swap"
    local events = require "events"
    local function whose() return "TG" .. menu.tg() end
    local function send(name, what, ask)
      return menu.command_item { name = name, title = whose, format = function() return "Press: send" end, ask = ask, run = function()
        local tg = menu.tg()
        local ok, why = swap["send_" .. what](tg)
        menu.message(name, ok and "Sent" or "Not sent", ok and (what == "voice" and synth.voice_name(tg) or "32 voices") or why)
      end }
    end
    local function get(name, what)
      return menu.command_item { name = name, title = whose, live = true,
        format = function() return swap.waits(menu.tg()) == what and "Press: stop" or "Press: get" end, run = function()
          if swap.waits(menu.tg()) == what then return swap.stop() end
          menu.message(name, "Asking", "", what == "bank" and swap.AskBankMs or swap.AskMs, true)
          swap.get(menu.tg(), what, function(how, more)
            if how == "wait" then menu.message(name, more and "Came damaged" or "No answer", more and "Send it again" or "Send it now", 6000, true)
            else menu.message(name, how and "Received" or "Not received", more, nil, true) end
          end)
        end }
    end
    -- (what a DX7 has not, asked first: it would sound another there)
    m[1] = send("Send Voice", "voice", function()
      local lacks = swap.lacks(menu.tg())
      if #lacks > 0 then return ("Lose %s%s?"):format(lacks[1], #lacks > 1 and " +" .. #lacks - 1 or "") end       -- (16 columns)
    end)
    m[2] = get("Get Voice", "voice")
    m[3] = send("Send Bank", "bank", function()      -- (its bank goes, unseen; and what ours has more)
      return swap.bank_lacks(menu.tg()) and "Lose 32 +waves?" or "Replace all 32?"
    end)
    m[4] = get("Get Bank", "bank")
    local ports, at = {}, config.get "midi.voice_dump_device"
    for _, name in ipairs(events.devices()) do
      if name ~= "ui" and not name:match("^ukbd") and not name:match("^upad") then ports[#ports + 1] = name end
    end
    local there = false
    for _, name in ipairs(ports) do there = there or name == at end
    if not there then table.insert(ports, 1, at) end
    local asleft = require "asleft"
    m[5] = menu.value_item { name = "Port", title = whose, choices = ports, kept = true,
      get = function() return config.get "midi.voice_dump_device" end,
      set = function(v) asleft.set("midi.voice_dump_device", v) end,
      format = function(v)
        for _, name in ipairs(events.devices()) do if name == v then return require("inputnames").label(v) end end
        return ("No " .. require("inputnames").label(v)):sub(1, 14)
      end }
    m[6] = menu.value_item { name = "Channel", title = whose, min = 1, max = 16, kept = true,
      get = function() return config.get "midi.dx7_channel" end,
      set = function(v) asleft.set("midi.dx7_channel", v) end }
  end }
end
