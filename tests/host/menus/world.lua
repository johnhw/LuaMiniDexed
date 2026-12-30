-- world.lua: MiniDexed's Lua on this computer, for the tests beside it: the real modules over natives that do nothing, or
-- just enough (they keep what they are given, and give it back). The card is a folder, the clock the test's own.
--
--   local world = dofile(HERE .. "/world.lua")(repo, out, card, { cores = { "dexed", ... }, tgs = 8 })
--   world.put(path, text)    writes a file of the card ("SD:/...")
--   world.start()            the modules started, as main.lua's boot does
--   world.tick([n])          n passes of the main loop, 2 ms each
--   world.settle()           passes until no performance is loading or being saved
--   world.wait(ms)           time passes, in one step
--   world.no_core[tg] = true   no memory for another synth on that TG
--   world.quiet              false: what the modules log is printed (warnings and errors always are, in world.said)

local ffi = require "ffi"

return function(repo, out, card, options)
  local world = { no_core = {}, said = {}, quiet = true }
  local src = repo .. "/src/"
  package.path = src .. "lua/?.lua;" .. src .. "cores/dexed/lua/?.lua;" .. src .. "cores/pad/lua/?.lua;"
    .. src .. "cores/sid/lua/?.lua;" .. src .. "cores/sampler/lua/?.lua;" .. src .. "cores/square/lua/?.lua"
  local api = dofile(out .. "/api.lua")
  ffi.cdef(api.cdef)

  -- The card
  os.execute(("rm -rf '%s' && mkdir -p '%s/performance/001_One' '%s/checkpoints'"):format(card, card, card))
  local function real(path) return (path:gsub("^SD:", card)) end
  local open, remove, rename, load = io.open, os.remove, os.rename, loadfile
  io.open = function(path, mode) return open(real(path), mode) end
  os.remove = function(path) return remove(real(path)) end
  os.rename = function(a, b) return rename(real(a), real(b)) end
  rawset(_G, "loadfile", function(path, ...) return load(real(path), ...) end)
  function world.put(path, text)
    local f = assert(open(real(path), "wb"))
    f:write(text)
    f:close()
  end
  local function kind_of(path)
    local f = open(real(path), "rb")
    if not f then return nil end
    local _, _, code = f:read(0)
    f:close()
    return code == 21 and "directory" or "file"         -- (EISDIR)
  end
  local function mkdir(path) return os.execute(("mkdir -p '%s'"):format(real(path))) == 0 end
  package.preload.lfs = function()
    return {
      attributes = function(path, field)
        local kind = kind_of(path)
        if not kind then return nil, "none", 4 end
        if field then return kind end
        return { mode = kind, attrib = 0, size = 0 }
      end,
      absent = function(path) return kind_of(path) == nil end,
      mkdir = mkdir, mkdirs = mkdir,
      replace = function(a, b) return rename(real(a), real(b)) end,
      each = function(folder, fn)
        local list = io.popen(("ls '%s' 2>/dev/null"):format(real(folder)))
        for name in list:lines() do fn(name, { mode = kind_of(folder .. "/" .. name), attrib = 0, size = 0 }) end
        list:close()
        return true
      end,
    }
  end

  -- The natives
  local N = { test = setmetatable({}, { __index = function() return function() return 0 end end }), safe = false }
  N.constants = setmetatable({
    ChannelOmni = 16, ChannelDisabled = 17, MaxSysEx = 4104, CurveStep = 0, CurveLinear = 1, CurveCubic = 2,
    CurveMaxPoints = 32, CurveSlots = 256, FXFlagLog = 2, FXFlagWhole = 4, LogSize = 4096, LongBufferSize = 16384, RecoveryTempSuffix = ".t",
    RecoveryOldSuffix = ".o", BoxEvents = 64, BoxLogSize = 1000, MaxPads = 4, PaletteSize = 256, ScreenMaxText = 224,
    ScreenSourceWidth = 12, BlockFrames = 64, DisplayMaxColumns = 40, DisplayMaxRows = 8,
    trace = { synth = 1, midi = 2, lcd = 4, menu = 8, event = 16, display = 32, net = 64, gpio = 128 },
  }, { __index = function() return 16 end })
  for _, row in ipairs(api.natives) do
    local pointer, nothing = row[2]:find("*", 1, true), row[2] == "void"
    N[row[1]] = function() if not pointer and not nothing then return 0 end end
  end
  local strings = {}
  local function text(s)
    if not s then return nil end
    strings[s] = strings[s] or ffi.new("char[?]", #s + 1, s)
    return ffi.cast("const char *", strings[s])
  end
  local us = 1e6
  function N.md_clock_us() us = us + 1 return us end
  function N.md_log(level, line)
    line = type(line) == "string" and line or ffi.string(line)
    if level <= 2 then world.said[#world.said + 1] = line end
    if not world.quiet then io.write(line, "\n") end
  end
  function N.md_gpio_read() return 1 end
  function N.md_cells(s, n, cells, _, missing)          -- (no more than ASCII)
    for i = 1, n do cells[i - 1] = s:byte(i) < 128 and s:byte(i) or missing end
    return n
  end
  local devices = { "umidi1", "ttyS1" }
  function N.md_ev_device_name(i) return text(devices[i] or "") end
  function N.md_ev_device_product() return text("") end
  function N.md_audio_failed() return 0 end

  -- (the TGs: which synth, their parameters and voices)
  local cores, core_of = options.cores, {}
  function N.md_core_name(i) return text(cores[i]) end
  function N.md_core_tone(i) return cores[i] ~= "square" and 1 or 0 end
  function N.md_tg_core_set(tg, core)
    if world.no_core[tg] then return 0 end
    core_of[tg] = core
    return 1
  end
  function N.md_tg_count() return options.tgs end
  function N.md_tg_max() return 16 end
  function N.md_tg_voices() return 16 end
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
  local names = {}
  function N.md_voice_param_name(core, i)
    names[core] = names[core] or require("corespec").names(require(cores[core]))
    return text(names[core][i + 1])
  end
  local voices = {}
  local function voice(tg)
    voices[tg] = voices[tg] or ffi.new("uint8_t[156]")
    return voices[tg]
  end
  function N.md_tg_voice_get(tg, to) ffi.copy(to, voice(tg), 156) end
  function N.md_tg_voice_load(tg, from) ffi.copy(voice(tg), from, 156) end
  function N.md_tg_voice_write(tg, at, from, n) ffi.copy(voice(tg) + at, from, n) end
  function N.md_voice_byte_max(i) return i == 134 and 127 or 99 end
  function N.md_op_ext_max(i) return ({ [0] = 127, 99, 99, 7, 2, 63, 15, 7, 3, 16, 7, 3, 1 })[i] or 0 end
  function N.md_wave_table_slots() return 32 end

  -- (curves: at their last point at once)
  local params, applied, curves, fx = {}, {}, {}, {}
  function N.md_tg_param(tg, i, v)
    params[tg] = params[tg] or {}
    params[tg][i] = v
  end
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
  local function key(target, tg, arg) return target .. "/" .. tg .. "/" .. arg end
  function N.md_curve_target(target, tg, arg, is_applied)
    local now = is_applied == 1 and applied[key(target, tg, arg)]
    if now then return now end
    if target == 1 then return (params[tg] or {})[arg] or api.params[arg + 1][4] end
    return target == 3 and fx[arg] or 0
  end
  function N.md_curve_start(slot, target, tg, arg, _, _, n, _, values)
    curves[slot] = key(target, tg, arg)
    applied[curves[slot]] = values[n - 1]
    return 1
  end
  function N.md_curve_stop(slot)
    if not curves[slot] then return 0 end
    applied[curves[slot]], curves[slot] = nil, nil
    return 1
  end
  function N.md_curve_state(slot) return curves[slot] and 2 or 0 end
  function N.md_curve_eval(_, _, _, _, values) return values[0] end

  local Effects = dofile(src .. "lua/fxparams.lua")
  function N.md_fx_name(e) return text(Effects[e + 1] and Effects[e + 1].name) end
  function N.md_fx_section(e) return text(Effects[e + 1].section) end
  function N.md_fx_kind(e) return (Effects[e + 1].routed and 1 or 0) + (Effects[e + 1].insert and 2 or 0) end
  function N.md_fx_param_info(e, p, info)
    local row = Effects[e + 1].params[p + 1]
    if not row then return 0 end
    info.name, info.min, info.max, info.def, info.step = text(row.name), row.min, row.max, row.default, 1
    info.unit, info.choices, info.flags = text "", text(row.choices), 0
    return 1
  end
  function N.md_fx_set(e, p, v) fx[e * 256 + p] = v end
  function N.md_fx_bus_name(i) return text(({ "main", "reverb", "delay" })[i + 1]) end
  function N.md_fx_route_set() return 1 end
  function N.md_wave_open() return 1 end
  function N.md_wave_step() return 1 end
  function N.md_wave_error() return text "none" end
  N.md_font_open, N.md_font_step, N.md_font_error = N.md_wave_open, N.md_wave_step, N.md_wave_error
  function N.md_record_save_file() return text "" end

  package.preload.native = function() return N end
  world.native = N
  N.restarted = false

  local config = require "config"
  local cfg = config.load("/nonexistent", { Model = 4, AllToneGenerators = 16, MaxNotes = 64, MultiCore = true,
    ThruRoutes = 32, MaxEncoders = 0, MaxPanes = 16, BlockFrames = 64 })
  config.current = cfg
  cfg.display.type, cfg.display.welcome, cfg.performance.fade_ms = "hd44780", "", 0
  world.cfg = cfg

  function world.start()
    local sched, performance, menu = require "sched", require "performance", require "menu"
    local synth, midi, modmatrix, all = require "synth", require "midi", require "modmatrix", require "cores"
    local ui = require "ui"
    synth.start(cfg)
    midi.start(cfg)
    ui.start(cfg)
    menu.start(cfg)
    require("learn").start(cfg)
    performance.start(cfg)
    synth.boot(cfg)
    function world.tick(n)
      for _ = 1, n or 1 do
        us = us + 2000
        sched.run()
        modmatrix.run()
        performance.tick()
        for _, core in ipairs(all.list) do if core.tick then core.tick() end end
        ui.tick()
        require("learn").tick()
        menu.tick()
      end
    end
    function world.settle()
      for _ = 1, 5000 do
        world.tick()
        if not performance.busy() then break end
      end
      assert(not performance.busy(), "a performance's job that does not end")
      world.tick(3)
    end
    function world.wait(ms)
      us = us + ms * 1000
      world.tick()
    end
    world.settle()
  end
  return world
end
