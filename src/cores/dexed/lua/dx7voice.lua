-- dx7voice.lua (the core dexed): the voice of each TG, put in synth.lua's table.
--
-- The engine keeps the voice: 156 bytes (voices.lua), the operators' extension past
-- the DX7 (ExtSize bytes each) and the operators on. Here are its loading and its
-- changes, its parameters by path, its SysEx as bytes, the key curves, and the voice
-- banks. For scripts, beside the functions core.lua lists:
--
--   synth.voice_update(tg, voice, ext)   the TG's voice changed to this one,
--                                writing only what differs: the notes playing
--                                go on, with the new voice (voice_load ends
--                                them). voice: voices.VoiceSize bytes, the
--                                last the operators on (its bits as op_mask's;
--                                0, as voice_bytes gives it: left as they are);
--                                ext: 6 * voices.ExtSize bytes (nil: none):
--                                true, or nil and why
--   synth.voice_load, voice_bytes, voice_ext, op_ext, op_mask, set_wave, wave,
--   amount_offset, op_gain, key_curve   (below)

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local voices = require "voices"
local waves = require "waves"
local fault = require "fault"
local util = require "util"
local keep = require "kept"
local channels = require "channels"
local config = require "config"
local targets = require "targets"
local scripts = require "scripts"       -- (MiniDexed's SysEx header)
local hooks = require "hooks"
-- Patch and tx81z are required where used: the boot does not load them.
local log = util.logger("synth")
local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift
local clamp = util.clamp

-- M: synth.lua's table; host: core.voice's. Returns what core.voice does.
return function(M, host)
  local state, changed, no_tg, whole = host.state, host.changed, host.no_tg, host.whole
  local function no_op(op) return nil, ("OP%s: not an operator (1-6)"):format(tostring(op)) end
  local function is_op(op) return type(op) == "number" and op >= 1 and op <= 6 end

  local tgs = M.tgs
  local banks = nil                     -- voices.load()
  local compressor = nil                -- sound.compressor: nil, or forced on or off
  local voice_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
  local op_buf = ffi.new("uint8_t[?]", voices.ExtSize)          -- an operator's extension
  local no_ext = ffi.new("uint8_t[?]", voices.ExtSize)          -- and none (never written)
  local ext_buf = ffi.new("uint8_t[?]", 6 * voices.ExtSize)     -- a voice's (a sidecar's, SysEx's)

  -- The compressor: as the settings force it (sound.compressor), if they
  -- do; the state keeps the TG's own (a performance's, saved with it)
  local set_compressor
  do
    local c = M.params["compressor.enabled"]
    function set_compressor(tg, on)
      local v = (on == true or (type(on) == "number" and on ~= 0)) and 1 or 0
      local forced = compressor == nil and v or (compressor and 1 or 0)
      native.md_tg_param(tg, c.id, forced)
      local s = state(tg)
      if s then
        s["compressor.enabled"] = v
        changed()
      end
    end
  end

  local function force_compressor(cfg)
    local forced = compressor
    compressor = cfg.sound.compressor
    if forced ~= compressor then          -- each TG's again, or forced
      for tg, s in pairs(M.tgs) do set_compressor(tg, s["compressor.enabled"]) end
    end
  end
  config.on_change("sound.compressor", force_compressor)

  ---------------------------------------------------------------------------
  -- The voice of each TG. The engine keeps it: md_tg_voice_get reads it,
  -- md_tg_voice_load loads a whole one (with all operators on) and
  -- md_tg_voice_write changes some bytes. The voice SysEx, the voice dump and
  -- the menus' voice parameters are done here.

  local NameOffset, NameSize = voices.NameOffset, voices.NameSize
  local OpSize, OpsOn, OpEnable = voices.OpSize, voices.OpsOn, voices.OpEnable
  local read_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
  local write_buf = ffi.new("uint8_t[?]", voices.VoiceSize)

  -- The voice of an active TG (in a buffer the next call reuses), else nil
  local function voice_of(tg)
    if not state(tg) then return nil end
    native.md_tg_voice_get(tg, read_buf)
    return read_buf
  end

  local function write_byte(tg, offset, value)
    write_buf[0] = value
    native.md_tg_voice_write(tg, offset, write_buf, 1)
  end

  -- The operator mask (bit 5: OP1 ... bit 0: OP6, as the DX7's)
  function M.op_mask(tg, mask)
    local s = state(tg)
    if not s then return no_tg(tg) end
    mask = clamp(whole(mask), 0, voices.AllOps)
    native.md_tg_op_mask(tg, mask)
    s.op_mask = mask
    return true
  end

  -- An operator's extension (voices.ExtFields: ExtSize bytes) set in the
  -- engine, and its table if its wave is a table wave (waves.assign). On
  -- the TX81Z's frequencies, the voice's own mode, coarse and
  -- fine are set to the DX7's nearest (tx81z.dx7_of), so the voice
  -- plays near its pitch without its extension (a .syx, a DX7 dump).
  local ExtSize = voices.ExtSize
  local function op_ext_set(tg, op, bytes)
    native.md_tg_op_ext_set(tg, op, bytes)
    native.md_tg_op_ext_get(tg, op, op_buf)                       -- (as the engine keeps it)
    waves.assign(tg, op, op_buf)               -- (a table wave's table)
    local mode, c, f = require("tx81z").dx7_of(op_buf)
    if not mode then return end
    local base = (6 - op) * OpSize
    write_buf[0], write_buf[1], write_buf[2] = mode, c, f
    native.md_tg_voice_write(tg, base + 17, write_buf, 3) -- (mode, coarse, fine)
  end

  -- A whole voice (156 bytes, the engine uses 155), all operators on, and
  -- its operators' extension (6 * voices.ExtSize bytes, OP1 first; nil: a
  -- DX7 voice, none). Everything that puts a voice into a TG comes here, so
  -- that none gets half a voice. True, or nil and why.
  function M.voice_load(tg, voice, ext)
    local s = state(tg)
    if not s then return no_tg(tg) end
    M.settle(tg)
    native.md_tg_voice_load(tg, voice)            -- (the extension reset)
    if ext then
      for op = 1, 6 do op_ext_set(tg, op, ext + (op - 1) * ExtSize) end
    end
    s.op_mask = voices.AllOps
    s.voice_kept = nil                            -- (another's: synth.keep)
    return true
  end

  -- A TG's operators' extension into out (6 * voices.ExtSize bytes, OP1
  -- first; new if nil), and whether any operator has one (all 0 for an
  -- inactive TG)
  function M.voice_ext(tg, out)
    M.settle(tg)
    out = out or ffi.new("uint8_t[?]", 6 * ExtSize)
    local any = false
    for op = 1, 6 do
      local p = out + (op - 1) * ExtSize
      native.md_tg_op_ext_get(tg, op, p)
      for i = 0, ExtSize - 1 do if p[i] ~= 0 then any = true end end
    end
    return out, any
  end

  -- A TG's voice into out (voices.VoiceSize bytes; new if nil): INIT VOICE
  -- for an inactive TG
  function M.voice_bytes(tg, out)
    M.settle(tg)
    out = out or ffi.new("uint8_t[?]", voices.VoiceSize)
    ffi.copy(out, voice_of(tg) or voices.InitVoice, voices.VoiceSize)
    return out
  end

  -- (see the top)
  function M.voice_update(tg, voice, ext)
    local s = state(tg)
    if not voice_of(tg) then return no_tg(tg) end
    M.settle(tg)
    local moved = false
    -- (the extension first: a TX81Z operator's sets the DX7's mode, coarse and
    -- fine, which are the voice's to say)
    for op = 1, 6 do
      native.md_tg_op_ext_get(tg, op, op_buf)
      local base = (op - 1) * ExtSize
      for k = 0, ExtSize - 1 do
        if op_buf[k] ~= (ext and ext[base + k] or 0) then
          op_ext_set(tg, op, ext and ext + base or no_ext)
          moved = true
          break
        end
      end
    end
    local now, i = voice_of(tg), 0
    while i < OpsOn do                    -- (the runs of bytes that differ)
      local j = i
      while j < OpsOn and voice[j] ~= now[j] do j = j + 1 end
      if j > i then
        native.md_tg_voice_write(tg, i, voice + i, j - i)
        moved = true
      end
      i = j + 1
    end
    if voice[OpsOn] ~= 0 and voice[OpsOn] ~= s.op_mask then
      M.op_mask(tg, voice[OpsOn])
      moved = true
    end
    if moved then M.display_changed() end
    return true
  end

  -- The modulation of an operator's amount (a blend's: waves.lua), -99 to
  -- 99, added to every note's; never saved, and 0 again at a voice load or a
  -- System Reset.
  -- The "opN.amount" curve targets (modmatrix) set it too.
  function M.amount_offset(tg, op, x)
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    native.md_tg_op_amount_offset(tg, op, math.floor(x))
    return true
  end

  -- An operator's gain, -99 to 99 steps of 0.75 dB (-74 to +74 dB) added to
  -- its level in every note (after its envelope); never saved, and 0 again
  -- at a voice load or a System Reset. The "opN.gain" curve targets (modmatrix) set it too:
  -- a tremolo, a fade or a crossfade of one operator, at audio rate.
  function M.op_gain(tg, op, x)
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    native.md_tg_op_gain(tg, op, math.floor(x))
    return true
  end

  -- A System Reset: none of a script's gains and amount offsets is left (an
  -- operator, or a whole TG, silent until its next voice)
  hooks.on_release("operators", nil, function()
    for tg = 1, native.md_tg_count() do
      for op = 1, 6 do
        native.md_tg_op_gain(tg, op, 0)
        native.md_tg_op_amount_offset(tg, op, 0)
      end
    end
  end)

  -- One operator's extension (ExtSize bytes; all 0: none)
  function M.op_ext(tg, op, bytes)
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    op_ext_set(tg, op, bytes)
    return true
  end

  -- An operator's wave (waves.lua: a name or an id) and its parameters by
  -- name ({ amount = 40 }; a missing one: its default; each held to its
  -- range). true, or nil and an error.
  function M.set_wave(tg, op, wave, params)
    local w = waves.find(wave)
    if not w then return nil, "no wave " .. tostring(wave) end
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    params = params or {}
    native.md_tg_op_ext_get(tg, op, op_buf)
    op_buf[voices.ExtWave] = w.id
    for _, p in ipairs(w.params) do
      local v = tonumber(params[p.name]) or p.default
      op_buf[voices.ExtParam[p.slot]] = clamp(whole(v), p.min or 0, p.max)
    end
    op_ext_set(tg, op, op_buf)
    return true
  end

  -- An operator's wave (its name; its id if no wave has it) and its
  -- parameters by name; or nil and why
  function M.wave(tg, op)
    if not state(tg) then return no_tg(tg) end
    if not is_op(op) then return no_op(op) end
    native.md_tg_op_ext_get(tg, op, op_buf)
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

  -- A voice parameter by its path (voices.lua's fields): the voice's own
  -- ("algorithm", "lfo.speed") or an operator's ("op3.level", "op1.on").
  -- M.voice_field(path) -> op (0: the voice's own; 1-6), the field; nil if
  -- there is none. An operator's byte is in its OpSize bytes (the voice
  -- keeps OP6 first); "on" is its bit of the operator mask (bit 5: OP1).
  local field_cache = {}
  function M.voice_field(path)
    local e = field_cache[path]
    if e then return e[1], e[2] end
    local op, name = tostring(path):match("^op([1-6])%.(.+)$")
    local f
    if op then
      op, f = tonumber(op), voices.OpField[name]
    else
      op, f = 0, voices.VoiceField[path]
    end
    if not f then return nil end
    field_cache[path] = { op, f }
    return op, f
  end

  local function offset_of(op, f)
    return op == 0 and f[2] or (6 - op) * OpSize + f[2]
  end

  -- The parameter's value as the voice keeps it (0 to voices.field_max), 0
  -- for an inactive TG or no such parameter
  function M.voice_get(tg, path)
    local s, op, f = state(tg), M.voice_field(path)
    if not s or not op then return 0 end
    if f.ext then                 -- (the voice's own: OP1's block)
      native.md_tg_op_ext_get(tg, op == 0 and 1 or op, op_buf)
      return op_buf[f[2]]
    end
    if f[2] == OpEnable then return band(rshift(s.op_mask, 6 - op), 1) end
    return voice_of(tg)[offset_of(op, f)]
  end

  -- Sets the parameter (as voice_get has it), held to 0 to voices.field_max.
  -- true, or nil and why (not a voice parameter, or the TG is not playing)
  function M.voice_set(tg, path, value)
    local s, op, f = state(tg), M.voice_field(path)
    if not op then return nil, tostring(path) .. " is not a voice parameter" end
    if not s then return nil, ("TG%s is not playing"):format(tostring(tg)) end
    M.settle(tg, path)
    value = clamp(whole(value), 0, voices.field_max(f))   -- (held to its range)
    if f.ext then
      if op == 0 then op = 1 end  -- (the voice's own: OP1's block)
      trace.write("synth", "voice_set tg=%d op=%d ext=%d v=%d", tg, op, f[2], value)
      native.md_tg_op_ext_get(tg, op, op_buf)
      if f[2] == voices.ExtWave and value ~= op_buf[voices.ExtWave] then
        -- a new wave: its parameters' defaults (the old wave's may be
        -- past their ranges)
        local w = waves.find(value)
        if w then M.set_wave(tg, op, w.id) return true end
      end
      op_buf[f[2]] = value
      op_ext_set(tg, op, op_buf)
      return true
    end
    trace.write("synth", "voice_set tg=%d op=%d offset=%d v=%d", tg, op, f[2] - (op == 0 and voices.Common or 0), value)
    if f[2] == OpEnable then
      local mask = lshift(1, 6 - op)
      M.op_mask(tg, value ~= 0 and bor(s.op_mask, mask)
        or band(s.op_mask, bxor(mask, 255)))
    else
      write_byte(tg, offset_of(op, f), value)
    end
    return true
  end

  -- The voice name, up to 10 characters ("" for an inactive TG); a control
  -- character or a byte above 126 shown as a space (an ESC would reach the
  -- display as a command)
  function M.voice_name(tg)
    local v = voice_of(tg)
    if not v then return "" end
    local n = 0
    while n < NameSize and v[NameOffset + n] ~= 0 do n = n + 1 end
    return (ffi.string(v + NameOffset, n):gsub("[\1-\31\127-\255]", " "))
  end

  function M.set_voice_name(tg, name)
    if not state(tg) then return no_tg(tg) end
    name = tostring(name)
    trace.write("synth", "voice_name tg=%d name=%s", tg, name)
    ffi.fill(write_buf, NameSize)
    ffi.copy(write_buf, name, math.min(#name, NameSize))
    native.md_tg_voice_write(tg, NameOffset, write_buf, NameSize)
    return true
  end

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
    elseif n == 4104 then                 -- a bank
      if band(msg[3], 0x7F) ~= 9 then return nil, "not a bank bulk upload" end
      if bor(lshift(msg[4], 7), msg[5]) ~= 0x1000 then return nil, "wrong bank bulk upload length" end
      if checksum(msg, 6, 4096) ~= msg[n - 2] then return nil, "bank checksum error" end
      return "bank"
    end
    return nil, "unknown message"
  end

  -- A single voice dump (voices.VoiceDumpSize bytes, checked) loaded into a TG; name
  -- characters above 126 become spaces
  function M.sysex_voice_load(tg, msg)
    if not state(tg) then return end
    M.settle(tg)                          -- (here, for it uses write_buf)
    ffi.copy(write_buf, msg + 6, OpsOn)
    write_buf[OpsOn] = 0
    for i = NameOffset, NameOffset + NameSize - 1 do
      if write_buf[i] > 126 then write_buf[i] = 32 end
    end
    local name = ffi.string(write_buf + NameOffset, NameSize):match("^[^%z]*")
    trace.write("synth", "voice_load tg=%d name=%s", tg, name)
    M.voice_load(tg, write_buf)
    changed()
  end

  -- A voice parameter change: the byte at offset (0..155). The engine holds
  -- each byte to its range (CToneGenerator::WriteVoice: an algorithm to 31, a
  -- feedback to 7, a name character to 127); the hook point voice.edited
  -- (tg, offset, value) is told the value kept (the menus show it).
  function M.sysex_voice_data(tg, offset, value)
    if not state(tg) then return end
    offset, value = whole(offset), band(whole(value), 0x7F)       -- (a SysEx byte)
    trace.write("synth", "voice_data tg=%d n=%d v=%d", tg, offset, value)
    if offset >= 0 and offset <= OpsOn then
      write_byte(tg, offset, value)
      hooks.run("voice.edited", tg, offset, voice_of(tg)[offset])
    end
    changed()
  end

  -- A single voice dump (voices.VoiceDumpSize bytes) of a TG's voice: INIT
  -- VOICE for an inactive TG
  function M.voice_dump(tg, out)
    local s = tgs[tg]
    if not s then return end
    M.settle(tg)
    ffi.copy(out + 6, voice_of(tg) or voices.InitVoice, OpsOn)
    out[0], out[1], out[2], out[3], out[4], out[5] = voices.voice_header(channels.sysex(s.channel))
    out[6 + OpsOn], out[7 + OpsOn] = checksum(out, 6, OpsOn), 0xF7
  end

  -- The operators' extension over SysEx (notes/waves.md §7): our
  -- own messages, F0 7D 4D 44 cmd 0n ... F7 (scripts.Header: as the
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
  local ExtVoiceSize = 6 * ExtSize

  -- A TG's extension message (M.ExtDumpSize bytes into out); and whether
  -- the voice has an extension
  function M.ext_dump(tg, out)
    local s = tgs[tg]
    if not s then return end
    scripts.put_header(out)
    out[4], out[5], out[6] = M.ExtSysEx.dump, channels.sysex(s.channel), voices.ExtVersion
    local _, any = M.voice_ext(tg, out + 7)
    out[7 + ExtVoiceSize], out[8 + ExtVoiceSize] = checksum(out, 7, ExtVoiceSize), 0xF7
    return any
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
    ffi.fill(ext_buf, 6 * ExtSize)
    local n = math.min(stride, ExtSize)
    for op = 0, 5 do ffi.copy(ext_buf + op * ExtSize, p + op * stride, n) end
    return ext_buf
  end

  -- An extension message (checked: M.ext_stride) given to a TG's voice
  function M.sysex_ext_load(tg, msg, stride)
    if not state(tg) then return end
    M.settle(tg)
    ext_read(msg + 7, stride)
    trace.write("synth", "ext_load tg=%d", tg)
    for op = 1, 6 do op_ext_set(tg, op, ext_buf + (op - 1) * ExtSize) end
    changed()
  end

  -- An operator's byte (11): op 1-6, the byte's offset (voices.ExtFields)
  function M.sysex_ext_param(tg, op, offset, value)
    if not state(tg) or op < 1 or op > 6 or offset < 0 or offset >= ExtSize then return end
    trace.write("synth", "ext_param tg=%d op=%d n=%d v=%d", tg, op, offset, value)
    native.md_tg_op_ext_get(tg, op, op_buf)
    op_buf[offset] = band(value, 0x7F)
    op_ext_set(tg, op, op_buf)
    changed()
  end

  -- The bank last received over SysEx (M.sysex_bank_add), which a bank's
  -- extension message (13) goes with
  local received_bank

  -- A bank's extension message (checked: M.ext_stride) written as the
  -- sidecar of the bank last received (voices.set_ops). Returns that bank,
  -- or nil and an error.
  function M.sysex_bank_ext(msg, stride)
    if not received_bank then return nil, "no bank received for it" end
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
  -- Voice banks (voices.lua)

  function M.bank_valid(bank)
    return voices.is_valid(banks, bank)
  end

  -- The next loaded bank up or down from bank, wrapping around
  function M.bank_next(bank, up)
    if bank < 1 or bank > voices.MaxBank then return 1 end
    return up and voices.next_up(banks, bank) or voices.next_down(banks, bank)
  end

  function M.bank_name(bank)
    if bank < 1 or bank > voices.MaxBank then return "" end
    return voices.bank_name(banks, bank)
  end

  -- Voice n (1-32) of a bank into a TG, with its sidecar's extension
  function M.load_bank_voice(tg, bank, n)
    local ok, why = M.voice_load(tg, voices.get_voice(banks, bank, n, voice_buf), voices.get_ext(banks, bank, n, ext_buf))
    local ops = ok and voices.get_ops(banks, bank, n)
    if ops then                           -- (its waves that no script has defined)
      local _, in_voice = require("patch").unknown_fields({ ops = ops })
      state(tg).voice_kept = in_voice and { voice = in_voice }
    end
    return ok, why
  end

  -- The name of voice n (1-32) of a bank, as the bank has it
  function M.bank_voice_name(bank, n)
    return voices.voice_name(banks, bank, n)
  end

  -- Stores a TG's voice as it is now (edits and all) as voice n (1-32) of a
  -- bank, and writes the bank's file, and its operators' extension into the
  -- bank's sidecar (voices.store); the TG then has that bank and voice.
  -- Returns true, or nil and an error.
  function M.store_voice(tg, bank, n)
    M.settle(tg)
    local v = voice_of(tg)
    if not v then return no_tg(tg) end
    local ext, any = M.voice_ext(tg)
    local s = state(tg)
    local ops = any and require("patch").ops_from_ext(ext) or nil
    for _, e in ipairs(s.voice_kept and s.voice_kept.voice or {}) do
      if e.fields then                    -- (a wave no script has defined, for when one has)
        ops = ops or {}
        keep.merge({ e }, { ops = ops })
      end
    end
    local ok, err = voices.store(banks, bank, n, v, ops)
    trace.write("synth", "store_voice tg=%d bank=%d voice=%d ok=%d", tg, bank, n, ok and 1 or 0)
    if not ok then return nil, err end
    s.bank, s.voice = bank, n
    changed()
    return true
  end

  -- A bank bulk dump (4104 bytes, checked by M.sysex_kind) saved as a new
  -- bank (voices.add). Returns its number, or nil and an error.
  function M.sysex_bank_add(msg)
    local bank, err = voices.add(banks, ffi.string(msg + 6, voices.BankSize), "received")
    trace.write("synth", "bank_add bank=%d", bank or 0)
    received_bank = bank
    return bank, err
  end

  ---------------------------------------------------------------------------
  -- What the menus do with a voice, whatever it is (core.lua)

  -- A TG's voice as it is: its bytes (edits and all), its operators' extension
  -- and mask, and what its file had that is not understood (kept.lua); put back whole (its notes end), or part of it ("op3": the rest as it
  -- is, and the notes play on)
  function M.voice_copy(tg)
    local ext, any = M.voice_ext(tg)
    local s = state(tg)
    return { bytes = M.voice_bytes(tg), ext = any and ext or nil, mask = s and s.op_mask or voices.AllOps,
             kept = s and s.voice_kept }
  end
  function M.voice_paste(tg, v, part)
    local op = part and tonumber(part:match("^op([1-6])$"))
    if not op then
      local ok, why = M.voice_load(tg, v.bytes, v.ext)
      if ok then
        M.op_mask(tg, v.mask)
        state(tg).voice_kept = v.kept
      end
      return ok, why
    end
    local bytes, ext = M.voice_bytes(tg), (M.voice_ext(tg))
    local at, ext_at = (6 - op) * OpSize, (op - 1) * ExtSize
    ffi.copy(bytes + at, v.bytes + at, OpSize)
    if v.ext then ffi.copy(ext + ext_at, v.ext + ext_at, ExtSize) else ffi.fill(ext + ext_at, ExtSize) end
    bytes[OpsOn] = 0                      -- (the operators on: as they are)
    return M.voice_update(tg, bytes, ext)
  end

  -- The part of the voice that setting a parameter may change more of: an
  -- operator's wave sets P1 and P2, and the TX81Z's frequencies the DX7's mode,
  -- coarse and fine; nil: the parameter alone
  function M.voice_part(path)
    local op, f = M.voice_field(path)
    if f and f.ext then return "op" .. (op == 0 and 1 or op) end
  end

  -- The parameter's path that byte n of the voice is (the hook voice.edited's);
  -- nil: none (the name, the operators on)
  function M.voice_path(n)
    local op, f = voices.field_at(n)
    if f then return op == 0 and "voice." .. f[1] or ("op%d.%s"):format(op, f[1]) end
  end

  local random_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
  function M.voice_random(tg) return M.voice_load(tg, voices.random(random_buf)) end

  local dump_buf = ffi.new("uint8_t[?]", voices.VoiceDumpSize)
  function M.voice_hash(tg)
    M.voice_dump(tg, dump_buf)
    local h = 0                           -- exact in a double: h * 31 < 2^37
    for i = 0, voices.VoiceDumpSize - 1 do h = (h * 31 + dump_buf[i]) % 4294967296 end
    return h
  end

  ---------------------------------------------------------------------------
  -- The performance's settings that are the voice's (synth.Bindings)

  -- A voice as text, "AB 01 ..." (its bytes as hex), and back
  -- (voices.from_hex)
  local text_buf = ffi.new("uint8_t[?]", voices.VoiceSize)
  local function voice_text(tg)
    local v = voice_of(tg)
    if not v then return "" end
    return util.hex(v, voices.VoiceSize)
  end

  local bindings = {
    { "compressor.enabled", set = set_compressor,
      get = function(_, s) return s["compressor.enabled"] ~= 0 end },
    { "voice_data",               -- (its byte 155 not used: ops_on is the operators on)
      set = function(tg, text)
      if text == "" or not state(tg) then return end
      local v = voices.from_hex(text, text_buf)
      if v then
        M.voice_load(tg, v)
      else
        fault.warn("performance", ("TG%d voice_data is not 156 hex bytes: ignored"):format(tg))
      end
      end,
      get = voice_text },
    -- the operators' extension (after voice_data: a voice load resets
    -- it), as patch.ops_from_ext has it: { [op] = { wave = , ... } }; none
    -- (empty): the voice's own (its bank's sidecar's, if any)
    { "ops",
      set = function(tg, ops)
      if not state(tg) or ops == nil or next(ops) == nil then return end
      local patch = require "patch"
      local ext, err = patch.ops_to_ext(ops)
      if not ext then
        fault.warn("performance", ("TG%d ops: %s: ignored"):format(tg, err))
        return
      end
      for op = 1, 6 do op_ext_set(tg, op, ext + (op - 1) * ExtSize) end
      end,
      get = function(tg)
      if not state(tg) then return {} end
      return require("patch").ops_from_ext((M.voice_ext(tg)))
      end },
    -- (after voice_data and ops: a voice load turns them all on)
    { "ops_on", set = function(tg, mask)
      local s = state(tg)
      if s and s.op_mask ~= mask then M.op_mask(tg, mask) end
      end, get = function(_, s) return s.op_mask end },
  }

  return {
    bindings = bindings,
    start = function(cfg)
      banks = voices.load(nil, cfg.midi.headerless_sysex_voices)  -- (at boot only)
      for _, line in ipairs(banks.log) do log.warn("%s", line) end
      force_compressor(cfg)
      if next(cfg.synth.params) then fault.warn("synth.params", "the DX7's parameters do not take it yet") end
    end,
    boot = function(tg, s) set_compressor(tg, s["compressor.enabled"]) end,
  }
end
