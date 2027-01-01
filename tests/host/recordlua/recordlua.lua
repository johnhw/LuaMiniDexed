-- recordlua.lua: the recorder's Lua (record.lua, rectake.lua) over made-up natives (../menus/world.lua), where a drive can be
-- pulled at any moment; and prepare.lua's shared memory. Usage: luajit recordlua.lua REPO OUT pulled|full|reset|hand|memory
local repo, out, what = arg[1], arg[2], arg[3]
local ffi = require "ffi"
local failed = 0
local function check(name, got, want)
  local ok = got == want
  if not ok then failed = failed + 1 end
  print(("%s: %s: %s"):format(ok and "ok" or "FAILED", name, tostring(got)))
end

-- A synth takes what another one no longer uses, and not only its own
if what == "memory" then
  package.path = repo .. "/src/lua/?.lua"
  local t, free = 0, 60                 -- (MB that the recorder leaves, all the synths')
  package.preload.fault = function()
    return { clock = function() return t * 1000 end, call = function(_, f, ...) return pcall(f, ...) end, warn = function() end }
  end
  local prepare = require "prepare"
  local function synth(mb)
    local n = 0
    return prepare.new("Sound", {
      open = function()
        if mb > free then return nil, "there is no memory for it", true end
        free, n = free - mb, n + 1
        return n
      end,
      step = function() return 1 end,
      close = function() free = free + mb return true end }, function() end, function() end)
  end
  local pad, font = synth(5), synth(40)
  local function run(ms) for _ = 1, ms / 10 do t = t + 10 pad.tick() font.tick() end end
  for tg = 1, 8 do pad.want(tg, tg, "wave" .. tg) end
  run(5000)
  check("eight pads, what is free", free, 20)
  for tg = 1, 8 do pad.want(tg, tg, "") end
  font.want(1, 1, "piano.sf2")
  run(5000)
  check("a font in the place of waves that nobody plays", font.state("piano.sf2"), "ready")
  os.exit(failed == 0)
end

local world = dofile(repo .. "/tests/host/menus/world.lua")(repo, out, out .. "/card-" .. what, { cores = { "dexed" }, tgs = 8 })
local N = world.native
-- The recorder, as recordapi.cpp has it: one that runs, or is read by a save, takes no start, clear or settings
local R = { state = 0, total = 0, save = 0, error = 0, take = 0, file = "", room = 0, good = 0 }
local begun = {}                        -- the takes: { from, to }
local function read() return R.save == 1 and R.take ~= 2 end
N.md_record_alloc = function(s) if R.state ~= 1 and not read() then R.room, R.total, R.state = s, 0, 0 end return R.room end
N.md_record_configure = function(loop) if read() then return 0 end R.loop = loop return 1 end
N.md_record_start = function() if read() or R.room == 0 then return 0 end R.state, R.total = 1, 0 return 1 end
N.md_record_stop = function() if R.state == 1 then R.state = 3 end end
N.md_record_clear = function() if not read() then R.state, R.total = 0, 0 end end
N.md_record_dry = function() return 0 end
N.md_record_mark = function() return R.total end
N.md_record_clock_at = function() return R.total end
N.md_sdram_state = function() return 0 end
N.md_boot_mode = function() return 0 end
N.md_card_locked = function() return 0 end
N.md_fs_free_kb = function() return 1e6 end
N.md_record_mend = function() if R.save == 1 then return -101 end R.take, R.save, R.good = 2, 2, 0 return 0 end
N.md_record_save_file = function() return ffi.cast("const char *", (R.save == 1 or R.take == 2) and R.file or "") end
N.md_record_take = function(path, _, _, _, from, to)
  if R.save == 1 then return -101 end
  begun[#begun + 1] = { from = tonumber(from), to = tonumber(to) }
  R.take, R.save, R.error, R.file, R.good = 1, 1, 0, path, 0
  return 0
end
N.md_record_take_end = function() end
N.md_record_abort = function() R.save = 4 end
N.md_record_status = function(i)
  ffi.fill(i, ffi.sizeof "md_record_info")
  i.state, i.loop, i.channels, i.rate, i.total, i.frames, i.peak = R.state, R.loop or 0, 2, 48000, R.total, R.total, 1
  i.save, i.save_error, i.take, i.take_rate, i.take_good = R.save, R.error, R.take, 48000, R.good
end
world.start()

local record, rectake = require "record", require "rectake"
local cfg = require("config").current
local loop = what == "pulled" or what == "full"
cfg.record.mode, cfg.record.save, cfg.record.target, cfg.record.seconds = loop and "loop" or "once", "background", "SD:", 60
cfg.record.midi, cfg.record.patch = "off", false
local function run(ms)
  for _ = 1, ms / 2 do
    if R.state == 1 then R.total = R.total + 96 end
    world.tick()
  end
end

if loop then                            -- a loop's save that fails part way: all of it can be saved again
  record.boot(cfg)
  run(30000)
  check("30 s held: saved", (record.save()), true)
  run(500)
  R.save, R.error, R.good = 3, what == "full" and -7 or -104, 5 * 48000
  run(400)
  check("saved again", (record.save()), true)
  check("from its beginning", begun[2] and begun[2].from, begun[1].from)
else                                    -- a reset while it recorded: the start asked for meanwhile comes when that take is finished
  if what == "reset" then record.start() end    -- (a start-up script's)
  R.room, R.state, R.loop, R.total = 60, 1, 1, 48000 * 100
  N.md_record_take("SD:/recordings/0001.wav", 0, "", "", 0, -1)
  record.boot(cfg)
  if what == "hand" then check("Rec at once", (record.start()), true) end
  run(200)
  R.save, R.good = 2, 48000 * 100
  run(1000)
  check("it records", rectake.recording() ~= nil, true)
  check("one take, and no more", #begun, 2)
end
os.exit(failed == 0)
