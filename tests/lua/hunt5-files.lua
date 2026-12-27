-- Test of the faults the bug hunt of 24 December 2026 found in the files, each
-- as it would have shown: run with the console command "test hunt5-files".
-- (FatFs's part, power cuts and card errors: tests/host/fatfs.)
--
--   replace        a file written over another: no name but its own after it,
--                  nor beside it meanwhile; not over a folder, nor a file that
--                  is open
--   volumes        a drive that is not there is not mounted, and says why
--   performances   a file that came since the bank was listed is not written
--                  over by "Save new"; nor any, if the bank's folder cannot be
--                  read to its end; the current performance deleted: the first
--                  one there is loaded, or, if none is, what plays has no file
--   voices         a bank that cannot be read once is not written as 31 init
--                  voices and the one stored; one uploaded since keeps its
--                  voices; a bank received opens none of the others, and takes
--                  no number that came since
--   recordings     a file with a very long number does not stop the numbers
--                  (the next save hung); SysEx kept to M.SysExBytes
--
-- Its bank of performances and its files are removed after.

local datafile = require "datafile"
local ffi = require "ffi"
local lfs = require "lfs"
local native = require "native"
local perffile = require "perffile"
local performance = require "performance"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

local Dir = "SD:/t_h5files"

local function settle()
  local limit = native.md_clock_us() + 40000000    -- (a busy host)
  while performance.busy() do
    if native.md_clock_us() > limit then return false end
    native.md_watchdog_kick()
    performance.tick()
  end
  return true
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function names(dir)
  local t = {}
  for name in lfs.dir(dir) do t[#t + 1] = name end
  table.sort(t)
  return table.concat(t, " ")
end

local function empty(dir)
  if not lfs.attributes(dir) then return end
  for name, a in lfs.entries(dir) do
    local path = dir .. "/" .. name
    if a.mode == "directory" then empty(path) else os.remove(path) end
  end
  lfs.rmdir(dir)
end

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  empty(Dir)
  lfs.mkdir(Dir)

  section("replace", function()
    local path = Dir .. "/a_long_name_of_a_file.lua"
    check(datafile.write(path, "one") and read(path) == "one", "replace: a new file")
    local renames, rename = 0, os.rename
    os.rename = function(...) renames = renames + 1 return rename(...) end
    local ok = datafile.write(path, "two")
    os.rename = rename
    check(ok and read(path) == "two" and renames == 0, "replace: over the old one, in one step")
    check(names(Dir) == "a_long_name_of_a_file.lua", "replace: nothing left beside it")
    lfs.mkdir(Dir .. "/folder")
    local done, why = datafile.write(Dir .. "/folder", "x")
    check(not done and type(why) == "string" and lfs.attributes(Dir .. "/folder", "mode") == "directory",
          "replace: not over a folder")
    local f = io.open(path, "rb")
    done = datafile.write(path, "three")
    f:close()
    check(not done and read(path) == "two", "replace: not over a file that is open")
    check(names(Dir) == "a_long_name_of_a_file.lua folder", "replace: nor anything left then")
    check(datafile.write(path, "four") and read(path) == "four", "replace: closed, it is")
  end)

  section("volumes", function()
    check(native.md_fs_mount("USB3:", 1) < 0 and native.md_fs_mount("USB3:", 0) == 1
          and native.md_fs_mount("USB3:", 0) == 1, "volumes: one that is not there")
    check(native.md_fs_mount("SD:", 0) < 0, "volumes: never the card")
  end)

  section("performances", function()
    settle()
    local before, where = performance.capture(), performance.where()
    local entries = lfs.entries
    local bank                          -- a number no bank has
    for n = perffile.Banks, 1, -1 do
      if not performance.bank_valid(n) then bank = n break end
    end
    local folder = ("%s/%03d_Hunt5"):format(perffile.Dir, bank)
    empty(folder)
    lfs.mkdirs(folder)
    local st = performance.state
    local banks = st.banks
    st.banks = perffile.list_banks()
    local ok, err = pcall(function()
      performance.bank_select(bank)
      settle()
      local told
      local function done(ok, why) told = ok and "done" or why end

      -- one from a computer, since the bank was listed
      write(folder .. "/000001_Perf000001.lua", "return {} -- mine")
      performance.save_new(performance.new_name(), done)
      settle()
      check(told == "done" and read(folder .. "/000001_Perf000001.lua") == "return {} -- mine",
            "performances: one that came since is not written over")
      check(performance.current() == 2 and performance.name(2) == "Perf000002",
            "performances: the new one after it, by its own number")

      -- a card error part way through the folder
      lfs.entries = function(dir)
        local n = 0
        return function()
          n = n + 1
          if n == 1 then return "000001_Perf000001.lua", { mode = "file", attrib = 0x20 } end
          error(dir .. ": not read to its end: disk error", 0)
        end
      end
      performance.save_new("Lost", done)
      settle()
      lfs.entries = entries
      check(tostring(told):find("not read to its end", 1, true) ~= nil, "performances: a folder half read: refused")
      check(names(folder) == "000001_Perf000001.lua 000002_Perf000002.lua", "performances: nothing written then")

      -- a full bank: in the next with room (made if there is none), nothing loaded
      local most, had, said = perffile.PerBank, names(perffile.Dir), nil
      perffile.PerBank = 2
      synth.set(1, "volume", 44)
      performance.save_new("Room", function(ok, why) said = ok and why end)
      settle()
      perffile.PerBank = most
      local other, at = performance.bank(), performance.where().path
      check(other ~= bank and said == ("to bank %d %s"):format(other, performance.bank_name(other))
            and at:find("_Room.lua", 1, true) ~= nil and synth.get(1, "volume") == 44,
            "performances: a full bank: saved in another, told which")
      os.remove(at)
      if names(perffile.Dir) ~= had then lfs.rmdir(at:match("^(.*)/")) end
      st.banks = perffile.list_banks()

      -- a name with no number: not listed, and said (a Mac's own file: not)
      write(folder .. "/my song.lua", "return {}")
      write(folder .. "/._my song.lua", "x")
      local fault, n = require "fault", require("fault").problem_count
      performance.bank_select(bank)
      performance.bank_select(bank)
      settle()
      local last = fault.problems[#fault.problems]
      check(fault.problem_count == n + 1 and last.text:find("my song.lua is not listed", 1, true) ~= nil,
            "performances: one without a number is told of, once")
      os.remove(folder .. "/my song.lua")
      os.remove(folder .. "/._my song.lua")

      -- the current one deleted
      performance.bank_select(bank)
      performance.select(1)
      settle()
      performance.delete(1, bank, done)
      settle()
      check(told == "done" and performance.current() == 2 and performance.where().path
            and performance.where().path:find("000002_", 1, true) ~= nil,
            "performances: the first deleted: the next is loaded")
      performance.delete(2, bank, done)
      settle()
      check(told == "done" and performance.where().path == nil, "performances: none left: no file")
      performance.save_as(false, done)
      settle()
      check(told ~= "done" and names(folder) == "", "performances: a save brings none back")
    end)
    lfs.entries = entries
    st.banks = banks
    empty(folder)
    performance.apply_table(before, where)
    settle()
    if not ok then error(err, 0) end
  end)

  section("voices", function()
    local voices = require "voices"
    local dir, open = Dir .. "/voice", io.open
    lfs.mkdir(dir)
    local saved = voices.Dir
    local function voice(name)
      local v = ffi.new("uint8_t[?]", voices.VoiceSize)
      ffi.copy(v, voices.InitVoice, voices.VoiceSize)
      ffi.copy(v + voices.NameOffset, name, math.min(#name, 10))
      return v
    end
    local function data(name)
      local t = {}
      for i = 1, voices.PerBank do t[i] = voices.pack(voice(("%s %02d    "):format(name, i))) end
      return table.concat(t)
    end
    local function file(name)
      local d = data(name)
      return string.char(voices.bank_header(0)) .. d .. string.char(voices.checksum(d)) .. "\247", d
    end
    local path = dir .. "/000005_user.syx"
    write(path, (file("MINE")))
    write(dir .. "/000007_other.syx", (file("ELSE")))
    voices.Dir = dir
    local ok, err = pcall(function()
      local banks = voices.load(dir)
      local broken = true
      io.open = function(p, ...)
        if broken and p == path then return nil, p .. ": I/O error", 5 end
        return open(p, ...)
      end
      voices.get_voice(banks, 5, 1)
      local stored, why = voices.store(banks, 5, 9, voice("NEW       "))
      check(not stored and tostring(why):find("cannot be read", 1, true) ~= nil, "voices: not stored in a bank not read")
      broken = false
      check(voices.voice_name(banks, 5, 32) == "MINE 32   ", "voices: read again once it can be")

      -- another uploaded over it
      write(path, (file("LATE")))
      check(voices.store(banks, 5, 9, voice("NEW       ")) == true, "voices: stored")
      local now = voices.load(dir)
      check(voices.voice_name(now, 5, 1) == "LATE 01   " and voices.voice_name(now, 5, 9) == "NEW       "
            and voices.voice_name(now, 5, 32) == "LATE 32   ", "voices: with what was uploaded since")

      -- a bank received
      now = voices.load(dir)
      write(dir .. "/000008_since.syx", (file("SINCE")))
      local opened = 0
      io.open = function(p, mode, ...)
        if mode == "rb" then opened = opened + 1 end
        return open(p, mode, ...)
      end
      local _, got = file("GOT")
      local number = voices.add(now, got, "received")
      check(opened == 0, "voices: a bank received: no other opened")
      check(number == 9, "voices: nor a number that came since")
      check(voices.add(voices.load(dir), got, "received") == 9, "voices: the same again after a reset: that one")
    end)
    io.open, voices.Dir = open, saved
    if not ok then error(err, 0) end
  end)

  section("recordings", function()
    local config, record, recmidi = require "config", require "record", require "recmidi"
    local root, cfg = record.Root, require("util").copy(config.current)
    record.Root = "t_h5files/rec"
    lfs.mkdir(Dir .. "/rec")
    write(Dir .. "/rec/20261224151500123456.wav", "x")
    write(Dir .. "/rec/0007.wav", "x")
    cfg.record.mode, cfg.record.naming, cfg.record.target = "off", "basic", "SD:"
    local ok, err = pcall(function()
      record.configure(cfg)
      check(record.next_file() == "SD:/t_h5files/rec/0008.wav", "recordings: a very long number is not one of ours")
    end)
    record.Root = root
    record.configure(config.current)
    if not ok then error(err, 0) end

    -- the SysEx kept: the last of it
    local midi, most, capacity = require "midi", recmidi.SysExBytes, recmidi.Capacity
    local was = midi.capture
    recmidi.start(true, true, false)
    -- (a loop: 10 messages in 7 slots. Only now: its buffer is made at the start, and kept)
    recmidi.SysExBytes, recmidi.Capacity = 1000, 7
    local buf = ffi.new("uint8_t[300]")
    ffi.fill(buf, 300, 1)
    buf[0], buf[299] = 0xF0, 0xF7
    for i = 1, 10 do
      buf[1] = i
      midi.capture("test", native.md_clock_us() % 4294967296, buf, 300)
    end
    recmidi.pause()
    local now = native.md_record_clock_at(native.md_clock_us() % 4294967296)
    local text = recmidi.smf(now - 480000, now + 480000, 48000, 0)
    recmidi.SysExBytes, recmidi.Capacity = most, capacity
    recmidi.stop()
    midi.capture = was
    local function kept(i) return text:find(string.char(i) .. ("\1"):rep(20), 1, true) ~= nil end
    check(kept(8) and kept(9) and kept(10) and not kept(7) and not kept(2), "recordings: the last SysEx kept, not all")
  end)

  empty(Dir)
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
