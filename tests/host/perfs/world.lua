-- world.lua: the real Lua of MiniDexed on the host, for tests of the performances, the menus and
-- scripts together: natives that do nothing but keep what is set, a folder as the card, and a
-- clock that moves as the test says.
--
--   local world = dofile(HERE .. "/world.lua")(repo, out, files [, cores [, task]])
--                                out: a folder for the card, with api.lua (api.cpp's); files: {
--                                ["SD:/performance.lua"] = text }, on the card before the boot; cores:
--                                { "dexed", "pad" }, the synths (without: the first)
--                                task: what the jobs want of the card is done a step at a time, as by
--                                the kernel's task (md_file_ask); without: at once
--   world.pass([ms])             a pass of the main loop
--   world.settle()               until nothing waits to be done
--   world.wait(ms)               passes for so long
--   world.write(path, text), read(path), exists(path)      files of the card
--   world.keys[tg]               the keys down: { [note] = velocity }
--   world.no_memory              true: no TG gets another synth
--   world.fail(path)             what cannot be opened to write: a function(path), or nil
--   world.op(what, path)         asked before each thing that writes to the card ("open", "write", "close",
--                                "remove", "rename", "replace", "mkdir"): false, and it fails; or nil
--   world.look(what, path)       the same of what only reads it ("open", "stat", "list")

return function(repo, out, files, cores, task)
  cores = cores or { "dexed" }
  local ffi = require "ffi"
  local open, remove, rename, load_file = io.open, os.remove, os.rename, loadfile
  local world = { keys = {}, tgs = 4 }

  local src = repo .. "/src/"
  package.path = src .. "lua/?.lua"
  for _, name in ipairs(cores) do package.path = package.path .. ";" .. src .. "cores/" .. name .. "/lua/?.lua" end

  ---------------------------------------------------------------------------
  -- The card
  local card = out .. "/card"
  local function real(path) return (tostring(path):gsub("^SD:/?", card .. "/")) end
  function world.write(path, text)
    os.execute(("mkdir -p '%s'"):format(real(path):match("(.*)/")))
    local f = assert(open(real(path), "wb"))
    f:write(text)
    f:close()
  end
  function world.read(path)
    local f = open(real(path), "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
  end
  function world.exists(path) return world.read(path) ~= nil end
  os.execute(("rm -rf '%s' && mkdir -p '%s/performance' '%s/sysex/voice'"):format(card, card, card))
  for path, text in pairs(files) do world.write(path, text) end
  -- Whether the card takes this (world.op), and what is said if not
  local function op(what, path)
    if world.op and world.op(what, path) == false then return false end
    return true
  end
  local function look(what, path)
    return not (world.look and world.look(what, path) == false)
  end
  -- A file open to write: each write, and the close, may fail
  local function writer(f, path)
    local w = {}
    function w:write(...)
      if not op("write", path) then
        local text = tostring((...))
        f:write(text:sub(1, math.floor(#text / 2)))     -- (a part of it is there)
        return nil, path .. ": failed", 5
      end
      return f:write(...) and w
    end
    function w:close()
      local ok = op("close", path)
      f:close()
      if not ok then return nil, path .. ": failed", 5 end
      return true
    end
    for _, name in ipairs { "read", "seek", "lines", "flush", "setvbuf" } do
      w[name] = function(_, ...) return f[name](f, ...) end
    end
    return w
  end
  io.open = function(path, mode)
    if (mode or "r"):find("[wa+]") then
      if world.fail and world.fail(path) or not op("open", path) then return nil, path .. ": failed", 5 end
      local f, why, code = open(real(path), mode)
      if not f then return f, why, code end
      return writer(f, path)
    end
    if not look("open", path) then return nil, path .. ": failed", 5 end
    return open(real(path), mode)
  end
  os.remove = function(path)
    if not op("remove", path) then return nil, path .. ": failed", 5 end
    return remove(real(path))
  end
  os.rename = function(from, to)
    if not op("rename", to) then return nil, to .. ": failed", 5 end
    return rename(real(from), real(to))
  end
  _G.loadfile = function(path, ...) return load_file(path and real(path), ...) end

  ---------------------------------------------------------------------------
  -- The natives: 0 or nothing, but for those here
  local api = dofile(out .. "/api.lua")
  ffi.cdef(api.cdef)
  local strings = {}
  local function text(s)                -- (kept: C has a pointer to it)
    strings[s] = strings[s] or ffi.new("char[?]", #s + 1, s)
    return ffi.cast("const char *", strings[s])
  end
  local constants = { ChannelOmni = 16, ChannelDisabled = 17, MaxSysEx = 4104, CurveStep = 0, CurveLinear = 1,
    CurveCubic = 2, CurveMaxPoints = 32, CurveSlots = 256, FXFlagLog = 2, FXFlagWhole = 4, LogSize = 4096, LongBufferSize = 16384, MaxPads = 4,
    PaletteSize = 256, ScreenMaxText = 224, ScreenSourceWidth = 12, BlockFrames = 64, DisplayMaxColumns = 40,
    DisplayMaxRows = 8, trace = { synth = 1, midi = 2, lcd = 4, menu = 8, event = 16, display = 32, net = 64, gpio = 128 } }
  local N = { constants = setmetatable(constants, { __index = function() return 16 end }), safe = false,
              test = setmetatable({}, { __index = function() return function() return 0 end end }) }
  for _, f in ipairs(api.funcs) do
    local pointer, void = f[2]:find("*", 1, true), f[2] == "void"
    N[f[1]] = function() if not pointer and not void then return 0 end end
  end

  local clock = 1e6
  N.md_clock_us = function() clock = clock + 1 return clock end
  N.md_core_name = function(i) return cores[i] and text(cores[i]) or nil end
  N.md_core_tone = function() return 1 end
  N.md_voice_param_name = function(c, i)
    local names = require("corespec").names(require(cores[c]))
    return names[i + 1] and text(names[i + 1]) or nil
  end
  N.md_tg_core_set = function() return world.no_memory and 0 or 1 end
  N.md_tg_count = function() return world.tgs end
  N.md_tg_max = function() return world.tgs end
  N.md_tg_param_info = function(core, i, p)
    local r = api.params[i + 1]
    if not r then return 0 end
    p.name, p.min, p.max, p.def, p.setting = text(r[1]), r[2], r[3], r[4], r[5]
    local tone = require(cores[core]).tone     -- (GetTGDefault)
    if type(tone) == "table" and tone[r[1]] ~= nil then p.def = tone[r[1]] and 1 or 0 end
    return 1
  end
  local controls = { "sustain", "sostenuto", "hold", "panic", "notes_off", "mod_wheel", "breath_control", "foot_control",
                     "aftertouch", "refresh" }
  N.md_tg_control_name = function(i) return controls[i + 1] and text(controls[i + 1]) or nil end
  N.md_tg_control = function(tg, control)
    if control == 3 or control == 4 then world.keys[tg] = {} end        -- (panic, notes off)
  end
  N.md_tg_voices = function() return 16 end
  N.md_tg_voice_count = function(tg, down, playing)
    local n = 0
    for _ in pairs(world.keys[tg] or {}) do n = n + 1 end
    if down ~= nil then down[0] = n end
    if playing ~= nil then playing[0] = 0 end
    return n
  end
  N.md_fade_get = function() return 1 end
  N.md_wave_table_slots = function() return 32 end
  N.md_curve_target_info = function(i, p)
    local names = { "tg_param", "master_volume", "fx", "voice_param" }
    for k = 1, 6 do names[#names + 1] = ("op%d.amount"):format(k) end
    for k = 1, 6 do names[#names + 1] = ("op%d.gain"):format(k) end
    if not names[i] then return 0 end
    p.name, p.min, p.max, p.per_tg = text(names[i]), -99, 99, 1
    return 1
  end
  N.md_curve_eval = function(_, _, _, _, v) return v[0] end
  local effects = dofile(src .. "lua/fxparams.lua")
  N.md_fx_name = function(e) return effects[e + 1] and text(effects[e + 1].name) or nil end
  N.md_fx_section = function(e) return text(effects[e + 1].section) end
  N.md_fx_kind = function(e) return (effects[e + 1].routed and 1 or 0) + (effects[e + 1].insert and 2 or 0) end
  N.md_fx_param_info = function(e, p, i)
    local r = effects[e + 1].params[p + 1]
    if not r then return 0 end
    i.name, i.min, i.max, i.def, i.step, i.unit = text(r.name), r.min, r.max, r.default, 1, text ""
    i.choices = r.choices and text(r.choices) or nil
    i.flags = 0
    return 1
  end
  local buses = { "main", "reverb", "delay" }
  N.md_fx_bus_name = function(b) return buses[b + 1] and text(buses[b + 1]) or nil end
  N.md_fx_route_set = function() return 1 end

  -- the DX7's voices
  local voices = {}
  local function voice(tg)
    voices[tg] = voices[tg] or ffi.new("uint8_t[156]")
    return voices[tg]
  end
  N.md_tg_voice_get = function(tg, p) ffi.copy(p, voice(tg), 156) end
  N.md_tg_voice_load = function(tg, p) ffi.copy(voice(tg), p, 156) end
  N.md_tg_voice_write = function(tg, offset, p, n) ffi.copy(voice(tg) + offset, p, n) end
  local most = {}
  local of_op = { 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 3, 3, 7, 3, 7, 99, 1, 31, 99, 14 }
  for op = 0, 5 do for i, v in ipairs(of_op) do most[op * 21 + i - 1] = v end end
  for i, v in ipairs { 99, 99, 99, 99, 99, 99, 99, 99, 31, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48 } do most[125 + i] = v end
  for i = 145, 154 do most[i] = 127 end
  most[155] = 63
  local ext_most = { 127, 99, 99, 7, 2, 63, 15, 7, 3, 16, 7, 3, 1 }     -- (Dexed::getOpExtMax)
  N.md_op_ext_max = function(i) return ext_most[i + 1] or 0 end
  N.md_voice_byte_max = function(i) return most[i] or 0 end

  -- files and folders
  ffi.cdef [[
    typedef struct { uint64_t ino; int64_t off; uint16_t size; uint8_t type; char name[256]; } host_dirent;
    void *opendir (const char *); host_dirent *readdir (void *); int closedir (void *);
    int mkdir (const char *, unsigned); int rmdir (const char *); int unlink (const char *);
    int rename (const char *, const char *);
  ]]
  local C, dirs = ffi.C, {}
  local function stat(path, info)
    local d = C.opendir(path)
    info.date, info.time = 0x5a21, 0
    if d ~= nil then
      C.closedir(d)
      info.attrib, info.size = 0x10, 0
      return 1
    end
    local f = open(path, "rb")
    if not f then return 0 end
    info.attrib, info.size = 0, f:seek("end")
    f:close()
    return 1
  end
  N.md_fs_stat = function(path, info) return not look("stat", ffi.string(path)) and -1 or stat(real(path), info) end
  N.md_fs_dir_open = function(path)
    if not look("list", ffi.string(path)) then return -1 end
    local d = C.opendir(real(path))
    if d == nil then return -1 end
    dirs[#dirs + 1] = { d, real(path) }
    return #dirs
  end
  N.md_fs_dir_next = function(h, info)
    while true do
      local e = C.readdir(dirs[h][1])
      if e == nil then return 0 end
      local name = ffi.string(e.name)
      if name ~= "." and name ~= ".." then
        ffi.copy(info.name, name)
        info.altname[0] = 0
        stat(dirs[h][2] .. "/" .. name, info)
        return 1
      end
    end
  end
  N.md_fs_dir_close = function(h) C.closedir(dirs[h][1]) end
  N.md_fs_mkdir = function(path) return not op("mkdir", ffi.string(path)) and -1 or C.mkdir(real(path), 493) == 0 and 1 or -8 end
  N.md_fs_unlink = function(path) return not op("remove", ffi.string(path)) and -1 or (C.unlink(real(path)) == 0 or C.rmdir(real(path)) == 0) and 1 or -4 end
  N.md_fs_replace = function(from, to) return not op("replace", ffi.string(to)) and -1 or C.rename(real(from), real(to)) == 0 and 1 or -4 end

  -- the same for the jobs (support/filework.cpp), a step each time its result is asked for
  if task then
    local works = { "write", "read", "list", "stat", "mkdir", "remove", "replace" }
    constants.files = { Full = 100, Large = 101 }
    for i, name in ipairs(works) do constants.files[name] = i - 1 end
    local now                           -- { step = coroutine, result = , data = }
    local steps = {}
    local function part() coroutine.yield() end
    function steps.write(path, other, data)
      local f = io.open(other, "wb")
      if not f then return -1 end
      part()
      local ok = f:write(data)
      part()
      ok = f:close() and ok
      part()
      local r = ok and N.md_fs_replace(other, path) or -1
      if r ~= 1 then N.md_fs_unlink(other) end
      return r
    end
    function steps.read(path, _, _, most)
      if not look("open", path) then return -1 end
      local text = world.read(path)
      if not text then return -4 end
      if #text > most then return -101 end
      return 1, text
    end
    function steps.stat(path)
      local info = ffi.new("md_fileinfo")
      local r = N.md_fs_stat(path, info)
      if r == 1 then return 1, ffi.string(info, ffi.sizeof(info)) end
      return r == 0 and -4 or r
    end
    function steps.list(path)
      local h, list = N.md_fs_dir_open(path), {}
      if h < 0 then return -1 end
      local info = ffi.new("md_fileinfo")
      while N.md_fs_dir_next(h, info) == 1 do list[#list + 1] = ffi.string(info, ffi.sizeof(info)) part() end
      N.md_fs_dir_close(h)
      return 1, table.concat(list)
    end
    function steps.mkdir(path) return N.md_fs_mkdir(path) end
    function steps.remove(path) return N.md_fs_unlink(path) end
    function steps.replace(path, other) return N.md_fs_replace(other, path) end
    function N.md_file_ask(work, path, other, data, size)
      if now and not now.result then return 0 end
      world.asked = (world.asked or 0) + 1
      now = { step = coroutine.create(steps[works[work + 1]]), args = { path, other, data, size } }
      return 1
    end
    function N.md_file_result()
      if now and not now.result then
        local ok, r, data = coroutine.resume(now.step, unpack(now.args, 1, 4))
        if not ok then now = nil error(r, 0) end
        if r then now.result, now.data = r, data or "" end
        return 0                        -- (seen at the next look)
      end
      return now and now.result or 0
    end
    function N.md_file_finish() while now and not now.result do N.md_file_result() end end
    function N.md_file_data() return ffi.cast("const char *", now.data) end
    function N.md_file_size() return now and now.data and #now.data or 0 end
    function N.md_file_drop() if now and now.result then now = nil end end
    N.md_loop_pass = function() return world.passes or 0 end
  end

  -- the rest of the Pi
  N.md_log = function(level, line) if world.log then world.log(level, ffi.string(line)) end end
  N.md_lcd_chunk_get = function() return 8 end
  N.md_gpio_read = function() return 1 end
  N.md_ev_device_name = function(i) return text(({ [0] = "ui", "ttyS1", "umidi1" })[i] or "") end
  N.md_boot_reason = function() return text "" end
  N.md_record_save_file = function() return text "" end
  package.preload.native = function() return N end
  world.native = N

  ---------------------------------------------------------------------------
  -- The boot (main.lua's steps that matter here), and the main loop
  N.restarted = false
  local config = require "config"
  local platform = { Model = 4, AllToneGenerators = 16, MaxNotes = 64, MultiCore = true, SafeLevel = 0, ThruRoutes = 32,
                     MaxEncoders = 16, MaxPanes = 16, BlockFrames = 64 }
  local cfg = config.resolve({}, platform)
  cfg.display.type, cfg.display.welcome, cfg.controls.encoders = "hd44780", "", {}
  config.current, config.loaded, config.platform = cfg, cfg, platform

  local synth, performance = require "synth", require "performance"
  local menu, midi, ui = require "menu", require "midi", require "ui"
  local tempo, scripts, learn = require "tempo", require "scripts", require "learn"
  local modmatrix, sched, fault = require "modmatrix", require "sched", require "fault"
  synth.start(cfg) midi.start(cfg) ui.start(cfg) menu.start(cfg) tempo.configure(cfg)
  performance.start(cfg) synth.boot(cfg) scripts.start(cfg)
  require("venue").start()
  learn.start(cfg)

  local display = require "display"
  local tasks = {                       -- (true: not while a performance is loaded or saved)
    { "sched", sched.run }, { "tempo", tempo.run }, { "modmatrix", modmatrix.run }, { "performance", performance.tick },
    { "ui", ui.tick }, { "learn", learn.tick }, { "menu", menu.tick, true }, { "scripts", scripts.poll, true },
    { "display", display.flush } }
  function world.pass(ms)
    world.passes = (world.passes or 0) + 1
    clock = clock + (ms or 1) * 1000
    local busy = performance.busy()
    for _, t in ipairs(tasks) do
      if not (t[3] and busy) then fault.call(t[1], t[2]) end
    end
  end
  function world.wait(ms) for _ = 1, ms do world.pass() end end
  function world.settle()
    for _ = 1, 20000 do
      world.pass()
      if not performance.busy() then
        world.wait(3)
        if not performance.busy() then return end
      end
    end
    error("never idle", 0)
  end
  performance.apply_startup()
  world.settle()
  return world
end
