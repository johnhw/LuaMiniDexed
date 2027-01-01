-- dx7voice.lua (the core dexed): the DX7's voice banks, for synthcore.lua, and what scripts
-- have in synth.lua's table beside the functions of every core. A voice is dx7store.lua's.
--
--   M.banks             the voice banks (voices.lua): what synthcore.lua asks of them
--   M.api(synth, host)  puts these in synth:
--     voice_load, voice_update, voice_bytes, voice_ext   the voice as the DX7's bytes
--     voice_get, voice_set      a parameter as the voice keeps it (an algorithm 0-31)
--     op_mask, op_ext, set_wave, wave, amount_offset, op_gain, op_pitch, key_curve   (below)
--     sysex_kind, sysex_voice_load, voice_dump, ext_dump, ...   for dx7sysex.lua
--   M.live(tg, path, v)   opN.amount, opN.gain and opN.pitch

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"
local waves = require "waves"
local dx7 = require "dx7store"
local fault = require "fault"
local util = require "util"
local keep = require "kept"
local channels = require "channels"
local upload = require "upload"       -- (MiniDexed's SysEx header)
local hooks = require "hooks"
local jobs = require "jobs"
-- Patch is required where used: the boot does not load it.
local log = util.logger("synth")
local band, bor, lshift, rshift = bit.band, bit.bor, bit.lshift, bit.rshift
local clamp = util.clamp

local VoiceSize, OpsOn, ExtSize = voices.VoiceSize, voices.OpsOn, voices.ExtSize
local ExtVoiceSize = 6 * ExtSize

local D = {}

---------------------------------------------------------------------------
-- The voice banks. Numbered from 1 to voices.MaxBank, as the files are: many are not there

local banks                             -- voices.load(), at the start (D.api)
local voice_buf, ext_buf = ffi.new("uint8_t[?]", VoiceSize), ffi.new("uint8_t[?]", ExtVoiceSize)

local function in_range(bank) return bank >= 1 and bank <= voices.MaxBank end

-- A voice's extension as a sidecar has it, or nil
local function ops_of(v, kept)
  local ops = dx7.has_ext(v) and require("patch").ops_from_ext(v.ext) or nil
  for _, e in ipairs(kept and kept.voice or {}) do
    if e.fields then                    -- (a wave no script has defined, for when one has)
      ops = ops or {}
      keep.merge({ e }, { ops = ops })
    end
  end
  return ops
end

-- The algorithm a voice came with that no script has defined, if it has the one it plays in its
-- place still
local function algorithm_of(v, kept)
  local a = kept and kept.algorithm
  return a and v.bytes[voices.Algorithm] == a.used and a.raw or nil
end

D.banks = {
  valid = function(bank) return voices.is_valid(banks, bank) end,
  numbers = function() return voices.numbers(banks) end,
  -- the next one loaded, up or down, wrapping around
  next = function(bank, up)
    if not in_range(bank) then return 1 end
    return up and voices.next_up(banks, bank) or voices.next_down(banks, bank)
  end,
  name = function(bank) return in_range(bank) and voices.bank_name(banks, bank) or "" end,
  voice_name = function(bank, n) return voices.voice_name(banks, bank, n) end,

  -- Voice n (1-32), with its sidecar's extension; and its waves and its algorithm that no
  -- script has defined
  load = function(bank, n)
    local ext = voices.get_ext(banks, bank, n, ext_buf)
    local v = dx7.of_bytes(voices.get_voice(banks, bank, n, voice_buf), ext)
    if voice_buf[OpsOn] ~= 0 then v.bytes[OpsOn] = voice_buf[OpsOn] end     -- (of_bytes: all on)
    local ops, algorithm = voices.get_ops(banks, bank, n), voices.unknown_algorithm(banks, bank, n)
    local _, in_voice
    if ops then _, in_voice = require("patch").unknown_fields({ ops = ops }) end
    return v, (in_voice or algorithm)
      and { voice = in_voice, algorithm = algorithm and { raw = algorithm, used = v.bytes[voices.Algorithm] } } or nil
  end,

  -- A TG's voice as voice n, in the bank's file, and its extension in the bank's sidecar
  store = function(bank, n, v, kept, tg)
    local ops = ops_of(v, kept)
    local ok, err = voices.store(banks, bank, n, v.bytes, ops, algorithm_of(v, kept))
    trace.write("synth", "store_voice tg=%d bank=%d voice=%d ok=%d", tg, bank, n, ok and 1 or 0)
    return ok, err
  end,

  -- The same in the first free place of the favourites (voices.keep)
  keep = function(v, kept) return voices.keep(banks, v.bytes, ops_of(v, kept), algorithm_of(v, kept)) end,
}

-- "brighter" and "longer" (coreasked.lua's feel). Brighter: the operators that modulate, louder; where none does,
-- the carriers above the lowest. Longer: every operator's release
local Carriers = {}             -- [algorithm, 1-32] = the operators that are heard
for a in ("13 13 14 14 135 135 13 13 13 14 14 13 13 13 13 1 1 1 145 124 1245 1345 1245 12345 12345 124 124 136 1235 1236 12345 123456")
  :gmatch("%d+") do Carriers[#Carriers + 1] = a end
function D.feel(v, name)
  local moves = {}
  local function raw(op, what) return dx7.raw(v, ("op%d.%s"):format(op, what)) end
  if name == "longer" then
    for op = 1, 6 do moves[("op%d.rate4"):format(op)] = -35 end
    return moves
  end
  local n = v.bytes[voices.Algorithm] + 1
  local own = n > 32 and require("algorithms").defined[n]       -- (a script's own says it: an operator, or a list)
  local out = own and own.def.out
  local heard, lowest = out and (type(out) == "table" and table.concat(out) or tostring(out)) or Carriers[n] or "1", 99
  for op = 1, 6 do
    if raw(op, "level") > 0 then
      if not heard:find(op, 1, true) then moves[("op%d.level"):format(op)] = 9
      else lowest = math.min(lowest, raw(op, "coarse")) end
    end
  end
  if next(moves) == nil then
    for op = 1, 6 do
      if raw(op, "level") > 0 and raw(op, "coarse") > lowest then moves[("op%d.level"):format(op)] = 12 end
    end
  end
  return moves
end

-- opN.amount, opN.gain and opN.pitch, as a value set (a curve moves them in the engine)
function D.live(tg, path, x)
  local op, what = path:match("^op(%d)%.(%a+)$")
  if what == "pitch" then return native.md_tg_op_pitch(tg, tonumber(op), x) end
  local set = what == "gain" and native.md_tg_op_gain or native.md_tg_op_amount_offset
  set(tg, tonumber(op), math.floor(x))
end

---------------------------------------------------------------------------

-- M: synth.lua's table, with every core's functions in it; host: synthcore.lua's (voice (tg):
-- the TG's, or INIT VOICE; heard (tg [, path]): that with what the matrix has moved for now, asked
-- for once it is changed, and sent; play (tg, v): another; put (tg, v): the same one changed).
-- Returns the performance settings that are the voice's, and what is to be done at the start
function D.api(M, host)
  local state, changed, no_tg, whole = host.state, host.changed, host.no_tg, host.whole
  local voice_of, heard = host.voice, host.heard
  local function no_op(op) return nil, ("OP%s: not an operator (1-6)"):format(tostring(op)) end
  local function is_op(op) return type(op) == "number" and op >= 1 and op <= 6 end
  -- The TG's voice, if it plays and op is one: else nil and why
  local function operator(tg, op)
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    return voice_of(tg)
  end

  ---------------------------------------------------------------------------
  -- The voice as bytes

  -- A whole voice (VoiceSize bytes, the last not used: all operators on), and its operators'
  -- extension (6 * voices.ExtSize bytes, OP1 first; nil: a DX7 voice, none). Its notes end.
  -- True, or nil and why
  function M.voice_load(tg, voice, ext)
    if not state(tg) then return no_tg(tg) end
    return host.play(tg, dx7.of_bytes(voice, ext))
  end

  -- The TG's voice changed to this one, writing only what differs: the notes playing go on,
  -- with the new voice. voice: the last byte the operators on (its bits as op_mask's; 0, as
  -- voice_bytes gives it: left as they are); ext: as voice_load's. True, or nil and why
  function M.voice_update(tg, voice, ext)
    if not state(tg) then return no_tg(tg) end
    local now, v = heard(tg), dx7.of_bytes(voice, ext, true)
    v.bytes[OpsOn] = band(voice[OpsOn] ~= 0 and voice[OpsOn] or voice_of(tg).bytes[OpsOn], voices.AllOps)
    host.put(tg, v)
    if dx7.update(tg, now, v) then M.display_changed() end
    return true
  end

  -- A TG's voice into out (VoiceSize bytes, the last 0; new if nil): INIT VOICE for one that
  -- does not play. And its extension (6 * voices.ExtSize bytes), and whether it has any
  function M.voice_bytes(tg, out)
    out = out or ffi.new("uint8_t[?]", VoiceSize)
    ffi.copy(out, voice_of(tg).bytes, VoiceSize)
    out[OpsOn] = 0
    return out
  end
  function M.voice_ext(tg, out)
    out = out or ffi.new("uint8_t[?]", ExtVoiceSize)
    local v = voice_of(tg)
    ffi.copy(out, v.ext, ExtVoiceSize)
    return out, dx7.has_ext(v)
  end

  -- A parameter as the voice keeps it (0 to voices.field_max), by its path; 0 if there is
  -- none, or the TG does not play. Set: held to that range; true, or nil and why
  function M.voice_get(tg, path)
    if not state(tg) or not M.voice_field(path) then return 0 end
    return dx7.raw(voice_of(tg), path)
  end
  function M.voice_set(tg, path, value)
    local op = M.voice_field(path)
    if not op then return nil, tostring(path) .. " is not a voice parameter" end
    if not state(tg) then return nil, ("TG%s is not playing"):format(tostring(tg)) end
    local v = voice_of(tg)
    local field = op > 0 and voices.OpField[path:sub(5)] or voices.VoiceField[path]
    dx7.set_raw(v, path, clamp(whole(value), 0, voices.field_max(field)))
    dx7.send_one(tg, heard(tg, path), path)
    return true
  end

  -- The operators on (bit 5: OP1 ... bit 0: OP6, as the DX7's)
  function M.op_mask(tg, mask)
    if not state(tg) then return no_tg(tg) end
    mask = clamp(whole(mask), 0, voices.AllOps)
    voice_of(tg).bytes[OpsOn] = mask
    native.md_tg_op_mask(tg, heard(tg).bytes[OpsOn])
    return true
  end

  -- An operator's extension set from bytes (ExtSize)
  local function set_ext(tg, v, op, bytes)
    ffi.copy(v.ext + (op - 1) * ExtSize, bytes, ExtSize)
    dx7.clamp(v)
    dx7.nearest(v, op)
    v = heard(tg)
    dx7.send_ext(tg, v, op)
    dx7.send_nearest(tg, v, op)
  end
  function M.op_ext(tg, op, bytes)
    local v, why = operator(tg, op)
    if not v then return nil, why end
    set_ext(tg, v, op, bytes)
    return true
  end

  -- The modulation of an operator's amount (a blend's: waves.lua), -99 to 99, added to every
  -- note's; and its gain, -99 to 99 steps of 0.75 dB (-74 to +74 dB) added to its level in
  -- every note (after its envelope): a tremolo, a fade or a crossfade of one operator; and its pitch, -48
  -- to 48 semitones (not in whole ones only) added to its own, a fixed frequency's too. Never
  -- saved, and 0 again at a voice load or a System Reset. The curve targets "opN.amount",
  -- "opN.gain" and "opN.pitch" (modmatrix) set them too, at audio rate.
  local function moved(what)
    return function(tg, op, x)
      if not state(tg) then return no_tg(tg) end
      if not is_op(op) then return no_op(op) end
      D.live(tg, ("op%d.%s"):format(op, what), x)
      return true
    end
  end
  M.amount_offset, M.op_gain, M.op_pitch = moved "amount", moved "gain", moved "pitch"

  -- A System Reset: none of a script's gains, pitches and amount offsets is left (an operator, or a
  -- whole TG, silent until its next voice)
  hooks.on_release("operators", nil, function()
    for tg = 1, native.md_tg_count() do
      for op = 1, 6 do
        native.md_tg_op_gain(tg, op, 0)
        native.md_tg_op_pitch(tg, op, 0)
        native.md_tg_op_amount_offset(tg, op, 0)
      end
    end
  end)

  local op_buf = ffi.new("uint8_t[?]", ExtSize)
  local function op_ext(tg, op)         -- (into op_buf)
    ffi.copy(op_buf, voice_of(tg).ext + (op - 1) * ExtSize, ExtSize)
    return op_buf
  end

  -- An operator's wave (waves.lua: a name or an id) and its parameters by name ({ amount =
  -- 40 }; a missing one: its default; each held to its range). True, or nil and why
  function M.set_wave(tg, op, wave, params)
    local w = waves.find(wave)
    if not w then return nil, "no wave " .. tostring(wave) end
    local v, why = operator(tg, op)
    if not v then return nil, why end
    params = params or {}
    op_ext(tg, op)[voices.ExtWave] = w.id
    for _, p in ipairs(w.params) do
      local x = tonumber(params[p.name]) or p.default
      op_buf[voices.ExtParam[p.slot]] = clamp(whole(x), p.min or 0, p.max)
    end
    set_ext(tg, v, op, op_buf)
    return true
  end

  -- An operator's wave (its name; its id if no wave has it) and its
  -- parameters by name; or nil and why
  function M.wave(tg, op)
    local v, why = operator(tg, op)
    if not v then return nil, why end
    op_ext(tg, op)
    local w = waves.find(op_buf[voices.ExtWave])
    if not w then return op_buf[voices.ExtWave], {} end
    local params = {}
    for _, p in ipairs(w.params) do
      params[p.name] = op_buf[voices.ExtParam[p.slot]]
    end
    return w.name, params
  end

  -- Key curve n (1 to M.KeyCurves): the output level an operator with
  -- key_curve = n has at each note, in place of the DX7's level scaling (the
  -- DX7II's fractional scaling), every TG's. A unit is an output level step
  -- of the DX7's scaling (about 0.75 dB), -127 to 127: negative quieter.
  -- spec: a function(note) -> offset (note 0-127); a list of { note, offset }
  -- points (straight between them, the ends held); 128 numbers (note 0
  -- first); nil: none (0 everywhere). true, or nil and why. Lua's start sets
  -- every curve to none: scripts define them (SD:/lua/scripts).
  -- A script's goes when it is unloaded: the curve it replaced is back.
  M.KeyCurves = voices.OpField.key_curve.max
  M.key_curves = {}               -- [n] = the 128 offsets set (note 0 first)
  local key_curve_top = {}        -- [n] = { values, owner =, replaced = }: who set it
  local curve_buf = ffi.new("int8_t[128]")
  local function play_key_curve(n)
    local values = key_curve_top[n] and key_curve_top[n].values
    M.key_curves[n] = values
    for i = 1, 128 do curve_buf[i - 1] = values and values[i] or 0 end
    native.md_key_curve_set(n, curve_buf)
  end
  function M.key_curve(n, spec)
    if type(n) ~= "number" or n ~= math.floor(n) or n < 1 or n > M.KeyCurves then
      return nil, ("key curve: %s is not 1-%d"):format(tostring(n), M.KeyCurves)
    end
    local values = {}
    if spec == nil then
      for i = 1, 128 do values[i] = 0 end
    elseif type(spec) == "function" then
      for i = 1, 128 do
        local ok, v = pcall(spec, i - 1)
        if not ok then return nil, "key curve: " .. tostring(v) end
        values[i] = v
      end
    elseif type(spec) == "table" and type(spec[1]) == "table" then
      local pts = {}
      for i, p in ipairs(spec) do
        if type(p[1]) ~= "number" or type(p[2]) ~= "number" then
          return nil, ("key curve: point %d is not { note, offset }"):format(i)
        end
        pts[i] = p
      end
      table.sort(pts, function(a, b) return a[1] < b[1] end)
      for i = 1, 128 do
        local x, v = i - 1, nil
        if x <= pts[1][1] then v = pts[1][2]
        elseif x >= pts[#pts][1] then v = pts[#pts][2]
        else
          for k = 2, #pts do
            local a, b = pts[k - 1], pts[k]
            if x <= b[1] then v = a[2] + (b[2] - a[2]) * (x - a[1]) / (b[1] - a[1]) break end
          end
        end
        values[i] = v
      end
    elseif type(spec) == "table" and #spec == 128 then
      for i = 1, 128 do values[i] = spec[i] end
    else
      return nil, "key curve: a function, a list of { note, offset } or 128 numbers"
    end
    for i = 1, 128 do
      local v = values[i]
      if type(v) ~= "number" or v ~= v then
        return nil, ("key curve: note %d: %s is not a number"):format(i - 1, tostring(v))
      end
      values[i] = math.max(-127, math.min(127, math.floor(v + 0.5)))
    end
    local owner = hooks.owner_now()
    -- (over another script's, not the same one's before; MiniDexed's own: over none)
    local below = owner and util.unstack(key_curve_top[n], owner) or nil
    key_curve_top[n] = { values = spec ~= nil and values or nil, owner = owner, replaced = below }
    play_key_curve(n)
    return true
  end
  hooks.on_release("key curves", function(owner)
    for n, top in pairs(key_curve_top) do
      local left = util.unstack(top, owner)
      if left ~= top then
        key_curve_top[n] = left
        play_key_curve(n)
      end
    end
  end)
  for n = 1, M.KeyCurves do native.md_key_curve_set(n, nil) end   -- (none until a script's)
  require "algorithms"            -- (and algorithms 33-128 as 1, until a script's)

  ---------------------------------------------------------------------------
  -- SysEx (dx7sysex.lua)

  local checksum = voices.checksum

  -- What a Yamaha voice SysEx message of n bytes is (as Dexed checks it):
  -- "voice" (one voice), "bank" (32), "param", offset (a voice parameter
  -- change: the byte, 0-511) or "function", number (a function parameter);
  -- else nil and why it is refused. Just nil for an inactive TG.
  function M.sysex_kind(tg, msg, n)
    if not state(tg) then return nil end
    if n < 2 or msg[n - 1] ~= 0xF7 then return nil, "end status byte not detected" end
    if msg[1] ~= 0x43 then return nil, "vendor not Yamaha" end
    if n == 7 then                                -- parameter change
      local group = rshift(band(msg[3], 0x7C), 2)
      if group == 0 then
        return "param", band(msg[4], 0x7F) + band(msg[3], 3) * 128
      elseif group == 2 then
        return "function", msg[4]
      end
      return nil, "unknown parameter change"
    elseif n == voices.VoiceDumpSize then         -- one voice
      local ok, why = voices.check_voice_dump(msg, n)
      if not ok then return nil, why end
      return "voice"
    elseif n == voices.FileSize then      -- a bank
      local ok, why = voices.check_bank_dump(msg, n)
      if not ok then return nil, why end
      return "bank"
    end
    return nil, "unknown message"
  end

  -- A single voice dump (voices.VoiceDumpSize bytes, checked) loaded into a TG
  local dump_buf = ffi.new("uint8_t[?]", voices.VoiceDumpSize)
  function M.sysex_voice_load(tg, msg)
    if not state(tg) then return end
    ffi.copy(voice_buf, msg + 6, OpsOn)
    trace.write("synth", "voice_load tg=%d name=%s", tg,
      voices.clean_name(ffi.string(voice_buf + voices.NameOffset, voices.NameSize)))
    M.voice_load(tg, voice_buf)
    changed()
  end

  -- A voice parameter change: the byte at offset (0..155), held to its range (an algorithm
  -- to 127, a feedback to 7, a name character that cannot be shown to a space); the hook point voice.edited (tg,
  -- offset, value) is told the value kept (the menus show it).
  function M.sysex_voice_data(tg, offset, value)
    if not state(tg) then return end
    offset, value = whole(offset), band(whole(value), 0x7F)       -- (a SysEx byte)
    trace.write("synth", "voice_data tg=%d n=%d v=%d", tg, offset, value)
    if offset >= 0 and offset < OpsOn then
      if offset >= voices.NameOffset and (value < 32 or value > 126) then value = 32 end
      local bytes = voice_of(tg).bytes
      bytes[offset] = math.min(value, voices.Max[offset])
      native.md_tg_voice_write(tg, offset, heard(tg, M.voice_path(offset)).bytes + offset, 1)
      hooks.run("voice.edited", tg, offset, bytes[offset])
    end
    changed()
  end
  -- (the parameter's target that byte n is; nil: none, the name)
  function M.voice_path(n)
    local op, f = voices.field_at(n)
    if f then return op == 0 and "voice." .. f[1] or ("op%d.%s"):format(op, f[1]) end
  end

  -- A single voice dump (voices.VoiceDumpSize bytes) of a TG's voice
  function M.voice_dump(tg, out)
    local s = M.tgs[tg]
    if not s then return end
    ffi.copy(out + 6, voice_of(tg).bytes, OpsOn)
    out[0], out[1], out[2], out[3], out[4], out[5] = voices.voice_header(channels.sysex(s.channel))
    out[6 + OpsOn], out[7 + OpsOn] = checksum(out, 6, OpsOn), 0xF7
  end
  function M.voice_hash(tg)
    M.voice_dump(tg, dump_buf)
    local h = 0                         -- exact in a double: h * 31 < 2^37
    for i = 0, voices.VoiceDumpSize - 1 do h = (h * 31 + dump_buf[i]) % 4294967296 end
    return h
  end

  -- The operators' extension over SysEx (notes/waves.md §7): our
  -- own messages, F0 7D 4D 44 cmd 0n ... F7 (upload.Header: as the
  -- script upload's). n is the channel, as in a DX7 voice dump; vv the
  -- format (voices.ExtVersion); cs a DX7 checksum of the data before it.
  --   10 0n vv <6 x ExtSize bytes, OP1 first> cs   a voice's (87 bytes)
  --   11 0n op ff xx                               an operator's byte: op
  --                                                0-5 (OP1-OP6), ff the
  --                                                byte (0-12), xx its value
  --   12 0n                                        a request: answered with a 10
  --   13 0n vv <32 x 6 x ExtSize bytes> cs         a bank's (2505 bytes)
  -- A DX7 voice dump resets a TG's extension, so the DX7 dump goes first,
  -- then the extension. A newer format's message (more bytes an operator)
  -- is read for the bytes this one knows; format 1's (voices.ExtSizeV1 bytes
  -- an operator) with the rest 0.
  M.ExtSysEx = { dump = 0x10, param = 0x11, request = 0x12, bank = 0x13 }
  M.ExtDumpSize = 9 + 6 * ExtSize

  -- A TG's extension message (M.ExtDumpSize bytes into out); and whether
  -- the voice has an extension
  function M.ext_dump(tg, out)
    local s = M.tgs[tg]
    if not s then return end
    upload.put_header(out)
    out[4], out[5], out[6] = M.ExtSysEx.dump, channels.sysex(s.channel), voices.ExtVersion
    local _, any = M.voice_ext(tg, out + 7)
    out[7 + ExtVoiceSize], out[8 + ExtVoiceSize] = checksum(out, 7, ExtVoiceSize), 0xF7
    return any
  end

  -- A TG's bank as the messages that send it: a DX7 bank dump, and its extension message (13; nil if
  -- none of its voices has one)
  function M.bank_dump(tg)
    local s = M.tgs[tg]
    if not s then return end
    local bank, n = M.get(tg, "bank"), channels.sysex(s.channel)
    local size, ext = voices.PerBank * ExtVoiceSize, nil
    for v = 1, voices.PerBank do
      local one = voices.get_ext(banks, bank, v)
      if one then
        ext = ext or ffi.new("uint8_t[?]", size + 9)
        ffi.copy(ext + 7 + (v - 1) * ExtVoiceSize, one, ExtVoiceSize)
      end
    end
    if ext then
      upload.put_header(ext)
      ext[4], ext[5], ext[6] = M.ExtSysEx.bank, n, voices.ExtVersion
      ext[7 + size], ext[8 + size] = checksum(ext, 7, size), 0xF7
    end
    return voices.bank_dump(banks, bank, n), ext and ffi.string(ext, size + 9)
  end

  -- The bytes an operator takes in an extension message (a dump of count
  -- voices, n bytes): ExtSize, more in a newer format, ExtSizeV1 in format
  -- 1; or nil and why
  function M.ext_stride(msg, n, count)
    local size = n - 9
    if n < 10 or msg[n - 1] ~= 0xF7 then return nil, "end status byte not detected" end
    local version = msg[6]
    if version < 1 then return nil, "extension format 0" end
    if size % (6 * count) ~= 0 then return nil, "wrong extension length" end
    local stride = size / (6 * count)
    local want = version == 1 and voices.ExtSizeV1 or ExtSize
    if stride < want or (version <= voices.ExtVersion and stride ~= want) then
      return nil, "wrong extension length"
    end
    if checksum(msg, 7, size) ~= msg[n - 2] then return nil, "extension checksum error" end
    return stride
  end

  -- A voice's extension from p (6 operators of stride bytes) into ext_buf
  local function ext_read(p, stride)
    ffi.fill(ext_buf, ExtVoiceSize)
    local n = math.min(stride, ExtSize)
    for op = 0, 5 do ffi.copy(ext_buf + op * ExtSize, p + op * stride, n) end
    return ext_buf
  end

  -- An extension message (checked: M.ext_stride) given to a TG's voice
  function M.sysex_ext_load(tg, msg, stride)
    if not state(tg) then return end
    ext_read(msg + 7, stride)
    trace.write("synth", "ext_load tg=%d", tg)
    for op = 1, 6 do set_ext(tg, voice_of(tg), op, ext_buf + (op - 1) * ExtSize) end
    changed()
  end

  -- An operator's byte (11): op 1-6, the byte's offset (voices.ExtFields)
  function M.sysex_ext_param(tg, op, offset, value)
    if not state(tg) or op < 1 or op > 6 or offset < 0 or offset >= ExtSize then return end
    trace.write("synth", "ext_param tg=%d op=%d n=%d v=%d", tg, op, offset, value)
    op_ext(tg, op)[offset] = band(value, 0x7F)
    set_ext(tg, voice_of(tg), op, op_buf)
    changed()
  end

  -- The bank last received over SysEx, which a bank's extension message (13) goes with
  local received_bank

  -- A bank bulk dump (4104 bytes, checked by M.sysex_kind) saved as a new
  -- bank (voices.add). Returns its number, or nil and an error.
  function M.sysex_bank_add(msg)
    jobs.finish("voice")                -- (one being kept may be about to take the same number)
    local bank, err = voices.add(banks, ffi.string(msg + 6, voices.BankSize), "received")
    trace.write("synth", "bank_add bank=%d", bank or 0)
    received_bank = bank
    return bank, err
  end

  -- A bank's extension message (checked: M.ext_stride) written as the
  -- sidecar of the bank last received (voices.set_ops). Returns that bank,
  -- or nil and an error.
  function M.sysex_bank_ext(msg, stride)
    if not received_bank then return nil, "no bank received for it" end
    jobs.finish("voice")
    local all, patch = {}, require "patch"
    for v = 1, voices.PerBank do
      local ops = patch.ops_from_ext(ext_read(msg + 7 + (v - 1) * 6 * stride, stride))
      if next(ops) then all[v] = ops end
    end
    local ok, err = voices.set_ops(banks, received_bank, all)
    trace.write("synth", "bank_ext bank=%d ok=%d", received_bank, ok and 1 or 0)
    if not ok then return nil, err end
    return received_bank
  end

  ---------------------------------------------------------------------------
  -- The performance's settings that are the voice's (synthcore.lua: settings)

  local text_buf = ffi.new("uint8_t[?]", VoiceSize)
  local of_bank = {}            -- [tg]: a performance gives it its bank's voice (voice_data "")
  local settings = {
    -- its bytes as hex, "AB 01 ..." (the last not used: ops_on is the operators on)
    voice_data = {
      set = function(tg, text)
        of_bank[tg] = text == "" or nil
        if text == "" or not state(tg) then return end
        local v = voices.from_hex(text, text_buf)
        if v then
          M.voice_load(tg, v)
        else
          fault.warn("performance", ("TG%d voice_data is not 156 hex bytes: ignored"):format(tg))
        end
      end,
      get = function(tg) return state(tg) and util.hex(M.voice_bytes(tg, text_buf), VoiceSize) or "" end },
    -- the operators' extension (after voice_data: a voice load resets
    -- it), as patch.ops_from_ext has it: { [op] = { wave = , ... } }; none
    -- (empty): the voice's own (its bank's sidecar's, if any)
    ops = {
      set = function(tg, ops)
        if not state(tg) or ops == nil or next(ops) == nil then return end
        local ext, err = require("patch").ops_to_ext(ops)
        if not ext then
          fault.warn("performance", ("TG%d ops: %s: ignored"):format(tg, err))
          return
        end
        for op = 1, 6 do set_ext(tg, voice_of(tg), op, ext + (op - 1) * ExtSize) end
      end,
      get = function(tg) return state(tg) and require("patch").ops_from_ext((M.voice_ext(tg))) or {} end },
    -- (after voice_data and ops: a voice load turns them all on). A performance that has its
    -- bank's voice and says nothing of them: the voice's own (its bank's sidecar's, if any)
    ops_on = {
      set = function(tg, mask)
        local own = of_bank[tg] and mask == voices.AllOps
        of_bank[tg] = nil
        if not own and state(tg) and voice_of(tg).bytes[OpsOn] ~= mask then M.op_mask(tg, mask) end
      end,
      get = function(tg) return voice_of(tg).bytes[OpsOn] end },
  }

  return {
    settings = settings,
    start = function(cfg)
      banks = voices.load(nil, cfg.midi.headerless_sysex_voices)  -- (at boot only)
      for _, line in ipairs(banks.log) do log.warn("%s", line) end
      -- (synth.tg_state (tg).op_mask, as lua-1.6 has it: cards have its dx7eg.lua)
      for tg, s in pairs(M.tgs) do
        setmetatable(s, { __index = function(_, k) if k == "op_mask" then return voice_of(tg).bytes[OpsOn] end end })
      end
    end,
  }
end

return D
