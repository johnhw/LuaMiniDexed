-- natives.lua: what the made-up Pis of the host tests (../menus/world.lua, ../perfs/world.lua) have in common: the facts,
-- which are not theirs to choose. A native that is not here does nothing (it gives 0, or nil); each world adds its own.
--
--   local pi = dofile(repo .. "/tests/host/world/natives.lua")(repo, out, cores)
--                      out: has api.lua (lib.sh's make_api); cores: the synths' names
--   pi.native          for package.preload.native
--   pi.text(s)         s as a C string that stays (nil: none)
--   pi.params          the TGs' parameters: { name, min, max, default, setting }, from 1
--   pi.platform        what C++ tells config.lua of the Pi

local ffi = require "ffi"

return function(repo, out, cores)
  local api = dofile(out .. "/api.lua")
  ffi.cdef(api.cdef)
  local strings = {}
  local function text(s)                -- (kept: C has a pointer to it)
    if not s then return nil end
    strings[s] = strings[s] or ffi.new("char[?]", #s + 1, s)
    return ffi.cast("const char *", strings[s])
  end

  local N = { constants = api.constants, safe = false, restarted = false,
              test = setmetatable({}, { __index = function() return function() return 0 end end }) }
  for _, row in ipairs(api.natives) do
    local nothing = row[2] == "void" or row[2]:find("*", 1, true)
    N[row[1]] = function() if not nothing then return 0 end end
  end

  -- The synths, the TGs' parameters and controls
  function N.md_core_name(i) return text(cores[i]) end
  function N.md_core_tone(i) return require(cores[i]).tone == false and 0 or 1 end
  local names = {}
  function N.md_voice_param_name(core, i)
    names[core] = names[core] or require("corespec").names(require(cores[core]))
    return text(names[core][i + 1])
  end
  function N.md_tg_param_info(core, i, info)
    local row = api.params[i + 1]
    if not row then return 0 end
    info.name, info.min, info.max, info.def, info.setting = text(row[1]), row[2], row[3], row[4], row[5]
    local tone = require(cores[core]).tone     -- (GetTGDefault)
    if type(tone) == "table" and tone[row[1]] ~= nil then info.def = tone[row[1]] and 1 or 0 end
    return 1
  end
  local controls = { "sustain", "sostenuto", "hold", "panic", "notes_off", "mod_wheel", "breath_control", "foot_control",
                     "aftertouch", "refresh" }
  function N.md_tg_control_name(i) return text(controls[i + 1]) end
  function N.md_tg_voices() return 16 end

  -- The DX7's voices
  local voices = {}
  local function voice(tg)
    voices[tg] = voices[tg] or ffi.new("uint8_t[156]")
    return voices[tg]
  end
  function N.md_tg_voice_get(tg, to) ffi.copy(to, voice(tg), 156) end
  function N.md_tg_voice_load(tg, from) ffi.copy(voice(tg), from, 156) end
  function N.md_tg_voice_write(tg, at, from, n) ffi.copy(voice(tg) + at, from, n) end
  local most = {}
  local of_op = { 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 3, 3, 7, 3, 7, 99, 1, 31, 99, 14 }
  for op = 0, 5 do for i, v in ipairs(of_op) do most[op * 21 + i - 1] = v end end
  for i, v in ipairs { 99, 99, 99, 99, 99, 99, 99, 99, 31, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48 } do most[125 + i] = v end
  for i = 145, 154 do most[i] = 127 end
  most[155] = 63
  function N.md_voice_byte_max(i) return most[i] or 0 end
  local ext_most = { 127, 99, 99, 7, 2, 63, 15, 7, 3, 16, 7, 3, 1 }     -- (Dexed::getOpExtMax)
  function N.md_op_ext_max(i) return ext_most[i + 1] or 0 end
  function N.md_wave_table_slots() return 32 end

  -- What a curve moves
  local curve_targets = { { "tg_param", 0 / 0, 0 / 0, 1 }, { "master_volume", 0, 1, 0 }, { "fx", 0 / 0, 0 / 0, 0 },
                          { "voice_param", 0 / 0, 0 / 0, 1 } }
  for _, what in ipairs { "amount", "gain" } do
    for op = 1, 6 do curve_targets[#curve_targets + 1] = { ("op%d.%s"):format(op, what), -99, 99, 1 } end
  end
  function N.md_curve_target_info(i, info)
    local row = curve_targets[i]
    if not row then return 0 end
    info.name, info.min, info.max, info.per_tg = text(row[1]), row[2], row[3], row[4]
    return 1
  end
  function N.md_curve_eval(_, _, _, _, values) return values[0] end

  -- The effects
  local effects = dofile(repo .. "/src/lua/fxparams.lua")
  function N.md_fx_name(e) return text(effects[e + 1] and effects[e + 1].name) end
  function N.md_fx_section(e) return text(effects[e + 1].section) end
  function N.md_fx_kind(e) return (effects[e + 1].routed and 1 or 0) + (effects[e + 1].insert and 2 or 0) end
  function N.md_fx_param_info(e, p, info)
    local row = effects[e + 1].params[p + 1]
    if not row then return 0 end
    info.name, info.min, info.max, info.def, info.step = text(row.name), row.min, row.max, row.default, 1
    info.unit, info.choices, info.flags = text "", text(row.choices), 0
    return 1
  end
  function N.md_fx_bus_name(i) return text(({ "main", "reverb", "delay" })[i + 1]) end
  function N.md_fx_route_set() return 1 end

  -- The rest of the Pi
  function N.md_gpio_read() return 1 end
  function N.md_record_save_file() return text "" end

  return { native = N, text = text, params = api.params, platform = { Model = 4, AllToneGenerators = 16, MaxNotes = 64,
    MultiCore = true, SafeLevel = 0, ThruRoutes = 32, MaxEncoders = 16, MaxPanes = 16, BlockFrames = N.constants.BlockFrames } }
end
