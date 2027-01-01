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
  local paths = { src .. "lua/?.lua", src .. "cores/dexed/lua/?.lua" }
  for _, core in ipairs(options.cores) do
    if core ~= "dexed" then paths[#paths + 1] = src .. "cores/" .. core .. "/lua/?.lua" end
  end
  package.path = table.concat(paths, ";")
  local pi = dofile(repo .. "/tests/host/world/natives.lua")(repo, out, options.cores)
  local N, text = pi.native, pi.text
  N.constants.files = nil               -- (what the jobs want of the card is done at once)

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
  local us = 1e6
  function N.md_clock_us() us = us + 1 return us end
  function N.md_log(level, line)
    line = type(line) == "string" and line or ffi.string(line)
    if level <= 2 then world.said[#world.said + 1] = line end
    if not world.quiet then io.write(line, "\n") end
  end
  function N.md_cells(s, n, cells, _, missing)          -- (no more than ASCII)
    for i = 1, n do cells[i - 1] = s:byte(i) < 128 and s:byte(i) or missing end
    return n
  end
  local devices = { "umidi1", "ttyS1" }
  function N.md_ev_device_name(i) return text(devices[i] or "") end
  function N.md_ev_device_product() return text("") end
  function N.md_audio_failed() return 0 end

  -- (the TGs: which synth)
  local core_of = {}
  function N.md_tg_core_set(tg, core)
    if world.no_core[tg] then return 0 end
    core_of[tg] = core
    return 1
  end
  function N.md_tg_count() return options.tgs end
  function N.md_tg_max() return 16 end

  -- (curves: at their last point at once)
  local params, applied, curves, fx = {}, {}, {}, {}
  function N.md_tg_param(tg, i, v)
    params[tg] = params[tg] or {}
    params[tg][i] = v
  end
  local function key(target, tg, arg) return target .. "/" .. tg .. "/" .. arg end
  function N.md_curve_target(target, tg, arg, is_applied)
    local now = is_applied == 1 and applied[key(target, tg, arg)]
    if now then return now end
    if target == 1 then return (params[tg] or {})[arg] or pi.params[arg + 1][4] end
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
  function N.md_fx_set(e, p, v) fx[e * 256 + p] = v end
  function N.md_wave_open() return 1 end
  function N.md_wave_step() return 1 end
  function N.md_wave_error() return text "none" end
  N.md_font_open, N.md_font_step, N.md_font_error = N.md_wave_open, N.md_wave_step, N.md_wave_error

  package.preload.native = function() return N end
  world.native = N

  local config = require "config"
  pi.platform.MaxEncoders = 0           -- (no knob is read: the tests, and tools/uigraph, do themselves what it would)
  local cfg = config.load("/nonexistent", pi.platform)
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
