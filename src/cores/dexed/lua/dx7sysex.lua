-- dx7sysex.lua (the core dexed): Yamaha's SysEx for the TGs, in midi.lua.
--
--   F0 43 0n ...   a voice (163 bytes) or a bank (4104) for the TGs on channel n
--   F0 43 1n ...   a voice parameter changed; a voice asked for
--   F0 43 2n 00 F7, 2n 09 F7   the voice, or its whole bank, asked for (dump requests)
--   F0 43 1n 04    a TX816's performance parameters (midi.tx816)
--   F0 7D 4D 44 10-13   the operators' extension's (synth.ExtSysEx)

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local voices = require "voices"
local channels = require "channels"
local targets = require "targets"
local scripts = require "scripts"
local log = require("util").logger("midi")
local band, rshift = bit.band, bit.rshift
local spread = targets.spread
local C = targets.Control
local md_tg_control, md_tg_count = native.md_tg_control, native.md_tg_count
local Omni = channels.Omni
local SysExEnd = 0xF7

-- M: midi.lua's table; S: synth. Returns what core.sysex does.
return function(M, S)
  local tg_channel, send = S.channel, M.send

  -- TX816/TX216 performance parameters: F0 43 1n 04 pp vv F7, n = the TG's
  -- channel. [pp] = an engine parameter's name (synth.param: the value as
  -- the engine takes it), or function(tg, value)
  local function sens(name)               -- 0..15 to 0..99
    return function(tg, v) S.param(tg, name, spread(v, 0, 15, 0, 99)) end
  end
  local function moves(controller)        -- bits: 1 pitch, 2 amplitude, 4 EG bias
    return function(tg, v)
      S.param(tg, controller .. ".pitch", band(v, 1))
      S.param(tg, controller .. ".amplitude", band(rshift(v, 1), 1))
      S.param(tg, controller .. ".eg_bias", band(rshift(v, 2), 1))
    end
  end
  M.tx816 = {
    [2] = "mono",
    [3] = "pitch_bend.range",
    [4] = "pitch_bend.step",
    [5] = "portamento.time",
    [6] = "portamento.glissando",
    [7] = "portamento.mode",
    [9] = sens "mod_wheel.range",
    [10] = moves "mod_wheel",
    [11] = sens "foot_control.range",
    [12] = moves "foot_control",
    [13] = sens "aftertouch.range",
    [14] = moves "aftertouch",
    [15] = sens "breath_control.range",
    [16] = moves "breath_control",
    [26] = function(tg, v)
      -- Output level attenuator 0..7, exponential as on the TX816:
      -- 7=127, 6=63, ... 1=1, and 0 is like 1 (never silent)
      local a = band(v, 7)
      S.param(tg, "volume", a == 0 and 1 or rshift(127, 7 - a))
    end,
    [64] = function(tg, v)        -- master tuning (the TX816 has -75..75 cents)
      S.param(tg, "detune", spread(v, 1, 127, -37, 37))
    end,
  }

  local voice_dump = ffi.new("uint8_t[?]", voices.VoiceDumpSize)

  -- The operators' extension's commands (0x10-0x13: synth.ExtSysEx) of our own
  -- messages, F0 7D 4D 44 cmd ..., go to the TGs as a DX7 voice dump does
  local ExtCommand = {}                   -- [cmd] = true
  for _, cmd in pairs(S.ExtSysEx) do ExtCommand[cmd] = true end
  local function is_ext_sysex(data, n)
    return scripts.is_ours(data, n) and ExtCommand[data[4]] == true
  end

  -- A TG's voice out: its DX7 dump, then its extension's (synth.ext_dump)
  -- if it has one (other gear ignores ours). Returns as M.send does for
  -- the DX7 dump.
  function M.send_voice(tg, device, cable)
    S.voice_dump(tg, voice_dump)
    local ok, why = send(device, voice_dump, voices.VoiceDumpSize, cable)
    if why ~= "no device" and S.ext_dump(tg, voice_dump) then
      send(device, voice_dump, S.ExtDumpSize, cable)
    end
    return ok, why
  end
  local send_voice = M.send_voice

  -- A TG's bank out: its DX7 dump, then its voices' extensions if any has one
  local function send_bank(tg, device, cable)
    local dump, ext = S.bank_dump(tg)
    local _, why = send(device, dump, #dump, cable)
    if why ~= "no device" and ext then send(device, ext, #ext, cable) end
  end

  local Algorithm = voices.Algorithm   -- a change stops the notes

  local OpsOn = voices.OpsOn   -- the byte of the operators on (OP1-OP6 bits)
  local VoiceRequest = 200                        -- a parameter change from here up to 299: a voice request

  -- Dexed voice SysEx for one TG;
  -- "bank" for a bank, or nil and why it was refused
  local function voice_sysex(tg, data, n, device, cable)
    if n == 5 and data[1] == 0x43 then    -- F0 43 2n ff F7: a dump request
      if data[3] == 0x00 then
        send_voice(tg, device, cable)
        return
      end
      if data[3] == 0x09 then return send_bank(tg, device, cable) end
    end
    local kind, x = S.sysex_kind(tg, data, n)
    if kind == "voice" then
      S.sysex_voice_load(tg, data)
    elseif kind == "bank" then            -- saved as a new one
      local index, err = S.sysex_bank_add(data)
      if index then
        log("bank received: saved as bank %d", index)
      else
        log("bank received, not saved: %s", tostring(err))
      end
      return "bank"
    elseif kind == "param" then
      if x == OpsOn then
        S.op_mask(tg, data[5])
      elseif x < VoiceRequest then
        S.sysex_voice_data(tg, x, data[5])
        if x == Algorithm then md_tg_control(tg, C.notes_off, 0) end
      elseif x < VoiceRequest + 100 then
        send_voice(tg, device, cable)
      end
    elseif not kind and x then
      return nil, x
    end
  end

  -- The operators' extension's messages (synth.ExtSysEx) for one TG:
  -- "once" if no other TG is to have it, or nil and why it was refused
  local Ext = S.ExtSysEx
  local function ext_sysex(tg, data, n, device, cable)
    local cmd = data[4]
    if cmd == Ext.request then
      if n ~= 7 or data[6] ~= SysExEnd then return nil, "unknown message" end
      S.ext_dump(tg, voice_dump)
      send(device, voice_dump, S.ExtDumpSize, cable)
      return "once"
    elseif cmd == Ext.param then
      if n ~= 10 or data[9] ~= SysExEnd then return nil, "unknown message" end
      if data[6] > 5 then return nil, "no such operator" end
      if data[7] >= voices.ExtSize then return nil, "unknown operator parameter" end
      S.sysex_ext_param(tg, data[6] + 1, data[7], data[8])
    else
      local stride, why = S.ext_stride(data, n, cmd == Ext.bank and 32 or 1)
      if not stride then return nil, why end
      if cmd == Ext.dump then
        S.sysex_ext_load(tg, data, stride)
      else                                -- a bank's: the bank received last
        local bank, err = S.sysex_bank_ext(data, stride)
        if bank then
          log("bank extension received: saved with bank %d", bank)
        else
          log("bank extension received, not saved: %s", tostring(err))
        end
        return "once"
      end
    end
  end

  -- SysEx for the TGs on the channel of byte 2 (or omni; byte 5 in our
  -- own: ext_sysex). One that no TG takes is logged once, not once a TG.
  local plays = require("cores").by.dexed.plays
  local function tg_sysex(data, n, device, cable)
    local swap = package.loaded.dx7swap         -- (one that the menus asked a DX7 for)
    if swap and swap.take(data, n) then return end
    local ext = is_ext_sysex(data, n)
    local channel = band(data[ext and 5 or 2], 15) + 1
    local refused, refusals
    -- a TX816 parameter: F0 43 1n 04 pp vv F7, all of it checked
    local tx816 = n == 7 and data[1] == 0x43 and band(data[2], 0xF0) == 0x10
            and data[3] == 0x04 and data[6] == SysExEnd
    for tg = 1, md_tg_count() do
      local tgch = tg_channel(tg)
      if (tgch == channel or tgch == Omni) and plays(tg) then
        if ext then
          local r, err = ext_sysex(tg, data, n, device, cable)
          if err then
            refused, refusals = refused or err, (refusals or 0) + 1
          end
          if r == "once" then break end
        elseif tx816 then
          local set = M.tx816[data[4]]
          if type(set) == "string" then S.param(tg, set, data[5])
          elseif set then set(tg, data[5]) end
        else
          -- a dump request is answered once, by the first TG;
          -- a bank is saved once
          local r, err = voice_sysex(tg, data, n, device, cable)
          if err then
            refused, refusals = refused or err, (refusals or 0) + 1
          end
          if r == "bank" or n == 5 then break end
        end
      end
    end
    if refused then
      log("SysEx refused: %s (%d TG%s)", refused, refusals, refusals > 1 and "s" or "")
    end
  end

  return {
    take = tg_sysex,
    commands = ExtCommand,
    entries = {
      { name = "tx816_channel", n = 7,      -- F0 43 1n 04 01 cc F7: TG n+1 to channel cc
        bytes = { [1] = 0x43, [3] = 0x04, [4] = 0x01, [6] = SysExEnd },
        fn = function(data)
        S.set(band(data[2], 15) + 1, "channel", band(data[5], 15) + 1)
        return true
        end },
    },
  }
end
