-- saves.lua: what a save leaves when the card fails, or the power goes, at each thing it does to the card.
-- Usage: luajit saves.lua REPO OUT (OUT has api.lua, as ../perfs has it).
--
-- Each save is done once, and what it does to the card counted. Then again from the same card for each of
-- those, which
--   fails once: the save says that it failed, unless it is done all the same; the files are as they were, or as they
--     were to be; nothing is left over; and the same save again does all of it
--   fails, and all after it: the same but for what could not be cleared away
--   is cut there: the files are as they were or as they were to be, each whole
-- and nothing of anybody else's is touched.

local repo, out = arg[1], arg[2]
local exit = os.exit
local world = dofile(repo .. "/tests/host/perfs/world.lua")(repo, out, {
  ["SD:/performance.lua"] = "return { tg = { { channel = 1, volume = 77 } } }",
  ["SD:/performance/001_Main/000002_Two.lua"] = "return { tg = { { channel = 1, volume = 20 } } }",
  ["SD:/minidexed.lua"] = "sound = { sample_rate = 48000 }\n",
})

local ffi = require "ffi"
local lfs = require "lfs"

local count, failed = 0, 0
local function check(name, ok, more)
  count = count + 1
  if ok then return end
  failed = failed + 1
  if failed <= 30 then print("FAILED " .. name .. (more and ": " .. tostring(more) or "")) end
end

local function list(dir)
  local t = {}
  for name, a in lfs.entries(dir) do
    if a.mode == "file" then t[dir .. "/" .. name] = world.read(dir .. "/" .. name) end
  end
  return t
end

-- save = { name, dir (all that is in it is looked at), start = fn() before each, run = fn(): true, or nil and why,
--          may = fn(files, how, ok, why): why what is there is wrong, or nil }
local function try(save)
  local first = list(save.dir)
  local function begin()
    world.op = nil
    for path in pairs(list(save.dir)) do if first[path] == nil then os.remove(path) end end
    for path, text in pairs(first) do world.write(path, text) end
    save.start()
  end
  begin()
  local n = 0
  world.op = function() n = n + 1 end
  local ok, why = save.run()
  world.op = nil
  check(save.name .. ": with a good card", ok, why)
  local last = list(save.dir)
  local function same(files, want)
    for path, text in pairs(files) do if want[path] ~= text then return false, path end end
    for path in pairs(want) do if files[path] == nil then return false, path end end
    return true
  end
  local most = n
  for _, how in ipairs { "once", "for good", "cut" } do
    for k = 1, most do
      begin()
      local at, said, gone = 0, nil, false
      world.op = function(what, path)
        at = at + 1
        if at == k then said = what .. " " .. path end
        if at < k or how == "once" and at > k then return end
        if how == "cut" and not gone then gone = true error("(the power goes)", 0) end
        return false
      end
      local ran
      ran, ok, why = pcall(save.run)
      if not ran then ok, why = nil, ok end
      world.op = nil
      local where = ("%s, %s at %s (%d of %d)"):format(save.name, how, tostring(said), k, most)
      local files, left = list(save.dir), nil
      for path in pairs(files) do if path:find("%.md%-tmp$") then left, files[path] = path, nil end end
      if how == "once" then check(where .. ": left behind", not left, left) end
      if ok then
        check(where .. ": said to be done, and is not", same(files, last))
      elseif how ~= "cut" then
        check(where .. ": no word why", type(why) == "string" and why ~= "", why)
      end
      local wrong
      if save.may then wrong = save.may(files, how, ok, why)
      elseif not (same(files, first) or same(files, last)) then
        local _, path = same(files, first)
        wrong = path .. " is neither the old one nor the new"
      end
      check(where, not wrong, wrong)
      if how ~= "cut" and not ok then
        ok, why = save.run()
        check(where .. ": the same again", ok, why)
        check(where .. ": the same again does all of it", same(list(save.dir), last))
      end
    end
  end
  begin()
end

---------------------------------------------------------------------------
-- A voice into a bank, and what else it has into the file beside it

local voices, patch = require "voices", require "patch"
local Dir = "SD:/sysex/voice"
voices.Dir = Dir
local function voice(name)
  local v = ffi.new("uint8_t[?]", voices.VoiceSize)
  ffi.copy(v, voices.InitVoice, voices.VoiceSize)
  ffi.copy(v + voices.NameOffset, (name .. "          "):sub(1, 10), 10)
  return v
end
local W5, Odd, Res = { [1] = { wave = "W5", eg_shift = 24 } }, { [2] = { wave = "odd", amount = 40 } },
  { [4] = { wave = "res", centre = 3, width = 15 } }
do
  local banks = voices.load(Dir)
  assert(voices.store(banks, 5, 3, voice "Three", W5))
  assert(voices.store(banks, 5, 7, voice "Seven", Odd))
end
local function text(ops) return ops and require("datafile").serialize(ops) or "none" end

for _, new in ipairs { Res, false } do          -- (with an extension of its own, and without)
  local banks
  try { name = "a voice stored" .. (new and "" or ", with nothing beside it"), dir = Dir,
    start = function() banks = voices.load(Dir) end,
    run = function() return voices.store(banks, 5, 3, voice "New", new or nil) end,
    may = function(_, how, ok, why)
      local function look(b, of)
        local name, ops = voices.voice_name(b, 5, 3):gsub(" *$", ""), text(voices.get_ops(b, 5, 3))
        if voices.voice_name(b, 5, 7) ~= "Seven     " or text(voices.get_ops(b, 5, 7)) ~= text(Odd) then
          return of .. ": another voice of the bank is not as it was"
        end
        if name == "New" and ops ~= text(new or nil) and ops ~= "none" or name == "Three" and ops ~= text(W5) and ops ~= "none" then
          return of .. ": " .. name .. " has another voice's extension"
        end
        if how == "once" and not ok then
          -- (what was said, and what is so)
          local stored = tostring(why):find("the voice is stored", 1, true) ~= nil
          if stored ~= (name == "New") then return of .. ": it was said that " .. tostring(why) end
          if not stored and ops ~= text(W5) then return of .. ": not stored, and the voice that is there has lost its extension" end
        end
      end
      return look(voices.load(Dir), "the card") or how ~= "cut" and look(banks, "the memory") or nil
    end }
end

---------------------------------------------------------------------------
-- Performances, through the jobs

local perf = require "performance"
local S = require "synth"
local function job(ask)
  local ok, why, told
  told = false
  local asked, no = ask(function(o, w) ok, why, told = o, w, true end)
  if not asked then return nil, no end
  world.settle()
  if not told then return nil, "(no answer)" end
  return ok, why
end
local Bank = "SD:/performance/001_Main"
local function select(n)
  perf.select(n)
  world.settle()
end
try { name = "a performance saved", dir = Bank,
  start = function() select(2) S.set(1, "volume", 21) end,
  run = function() return job(function(done) return perf.save_as(false, done) end) end }
try { name = "a performance saved as new", dir = Bank,
  start = function() select(1) S.set(1, "volume", 33) end,
  run = function() return job(function(done) return perf.save_new("Fresh", done) end) end }
try { name = "a performance deleted", dir = Bank,
  start = function()                    -- (listed again, as after an upload)
    require("hooks").run("file.changed", Bank .. "/000002_Two.lua", "write")
    world.wait(perf.ListWaitMs + 10)
    select(2)
  end,
  run = function() return job(function(done) return perf.delete(2, nil, done) end) end }

---------------------------------------------------------------------------
-- What is written at once: a script stored, a checkpoint, the settings added to

local scripts = require "scripts"
lfs.mkdirs(scripts.Dir)
world.write(scripts.Dir .. "/mine.lua", "return {}")
try { name = "a script stored", dir = scripts.Dir, start = function() end,
  run = function() return scripts.store("mine", "return { new = true }") end }

world.write(scripts.Dir .. "/mine.lua.bak", "return { good = true }")
try { name = "a script deleted", dir = scripts.Dir, start = function() end,
  run = function() return scripts.delete("mine") end,
  may = function(files, how, ok, why)
    local there, good = files[scripts.Dir .. "/mine.lua"], files[scripts.Dir .. "/mine.lua.bak"]
    if there and not good then return "it is there still, and its last good version is lost" end
    if there and how ~= "cut" and tostring(why):find("no such script", 1, true) then return "it is there, and it is said that there is none" end
  end }

local checkpoint = require "checkpoint"
lfs.mkdirs(checkpoint.Dir)
world.write(checkpoint.Dir .. "/one.lua", "return {}")
try { name = "a checkpoint", dir = checkpoint.Dir, start = function() end,
  run = function() return job(function(done)
    local jobs = require "jobs"
    local write = jobs.write_file
    jobs.write_file = function(path, make, tell)
      return write(path, make, function(ok, why) tell(ok, why) done(ok, why) end)
    end
    local ok, why = checkpoint.save("one")
    jobs.write_file = write
    return ok, why
  end) end }

local config = require "config"
config.load(config.File, config.platform)
try { name = "the settings added to", dir = "SD:", start = function() end,
  run = function() return config.append({ ["midi.program_change"] = false }, "a test") end,
  may = function(files, how, ok)        -- (two files: the one as it was is kept first)
    local was, now = "sound = { sample_rate = 48000 }\n", files["SD:/minidexed.lua"]
    if now ~= was and not now:find("program_change", 1, true) then return "the settings file is neither the old one nor the new" end
    if how ~= "cut" and not ok and now ~= was then return "said to have failed, and it is written" end
    if files["SD:/minidexed.before.lua"] and files["SD:/minidexed.before.lua"] ~= was then return "the one kept is not whole" end
  end }

print(("%d checks, %d failed"):format(count, failed))
exit(failed == 0 and 0 or 1)
