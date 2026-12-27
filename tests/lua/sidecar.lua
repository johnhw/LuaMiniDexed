-- Test of the banks' sidecars (lua/voices.lua; notes/waves.md
-- §6.3): the operators' extensions of a bank's voices, in a Lua file
-- beside its .syx. Run with the console command "test sidecar".
--
-- - voices.store writes a voice's extension into the sidecar (a new one
--   with a new bank), and a reload finds it again, byte for byte; a voice
--   stored without one is taken out of it, and the last one out removes
--   the file; the .syx stays a plain DX7 bank;
-- - a sidecar without its bank (another name, or no bank), and a voice's
--   entry that is not valid, are logged and ignored, and the rest read;
-- - through synth.lua: storing a TG's voice (synth.store_voice) and
--   selecting it again (a program change) gives back its extension; a
--   voice of a bank without a sidecar plays as a DX7 voice.
-- Cleans up its files, and leaves TG 1's voice as it was.

local ffi = require "ffi"
local lfs = require "lfs"
local N = require "native"
local voices = require "voices"
local synth = require "synth"
local patch = require "patch"
local hash = require "tests.hash"

local M = {}

local Dir = "SD:/test/sidecar"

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

local function exists(path) return lfs.attributes(path, "mode") == "file" end

local function clean()
  for name in lfs.entries(Dir) do os.remove(Dir .. "/" .. name) end
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function same(a, b) return a and b and ffi.string(a, 54) == ffi.string(b, 54) end

  lfs.mkdir(Dir)
  clean()
  local saved_dir = voices.Dir
  voices.Dir = Dir                      -- (a new bank's file goes there)

  local voice = ffi.new("uint8_t[156]")
  ffi.copy(voice, voices.InitVoice, 156)
  local ops3 = { [1] = { wave = "W5", eg_shift = 24 }, [4] = { wave = "res", centre = 3, width = 15 } }
  local ops7 = { [2] = { wave = "odd", amount = 40, amount_velocity = 5 },
           [6] = { tx81z = { mode = "fixed", coarse = 8, fine = 2, range = 3 } } }
  local banks = voices.load(Dir)
  check(voices.store(banks, 5, 3, voice, ops3) and voices.store(banks, 5, 7, voice, ops7)
        and voices.store(banks, 5, 9, voice, nil), "voices.store: three voices, two with an extension")
  check(exists(Dir .. "/000005_user.syx") and exists(Dir .. "/000005_user.ops.lua"), "the bank and its sidecar written")
  local syx = read(Dir .. "/000005_user.syx")
  check(syx and #syx == voices.FileSize, "the .syx: a plain DX7 bank")

  banks = voices.load(Dir)
  check(same(voices.get_ext(banks, 5, 3), patch.ops_to_ext(ops3))
        and same(voices.get_ext(banks, 5, 7), patch.ops_to_ext(ops7)), "reloaded: each voice's extension, byte for byte")
  check(voices.get_ext(banks, 5, 9) == nil and voices.get_ext(banks, 5, 1) == nil
        and voices.get_ext(banks, 6, 3) == nil, "voices without one: none")
  local t = loadstring(read(Dir .. "/000005_user.ops.lua"))()
  check(t[3][1].wave == "W5" and t[3][4].centre == 3 and t[7][6].tx81z.range == 3 and t[9] == nil,
        "the sidecar: Lua, by voice and operator")

  check(voices.store(banks, 5, 3, voice, {}), "voice 3 stored again without")
  banks = voices.load(Dir)
  check(voices.get_ext(banks, 5, 3) == nil and voices.get_ext(banks, 5, 7) ~= nil, "taken out of the sidecar; the rest kept")
  check(voices.store(banks, 5, 7, voice, nil) and not exists(Dir .. "/000005_user.ops.lua"),
        "the last one out: the sidecar removed")
  banks = voices.load(Dir)
  check(voices.get_ext(banks, 5, 7) == nil and #banks.log == 0, "no sidecar, nothing logged")

  -- a sidecar that cannot be written (a directory in its place): an
  -- error, and the bank keeps what the card has
  lfs.mkdir(Dir .. "/000005_user.ops.lua")
  local ok, err = voices.store(banks, 5, 7, voice, ops7)
  check(not ok and err and err:find("not its operators' extension", 1, true) ~= nil
        and voices.get_ext(banks, 5, 7) == nil, "a sidecar not written: an error, and the voice has none")
  lfs.rmdir(Dir .. "/000005_user.ops.lua")
  check(not lfs.attributes(Dir .. "/000005_user.ops.lua"), "(the directory removed)")

  -- sidecars without their bank, and entries that are not valid
  write(Dir .. "/000005_user.ops.lua", 'return { [2] = { [1] = { eg_shift = 30 } }, [40] = {},'
        .. ' [3] = { [2] = { wave = "W8" } }, [4] = { [1] = { wave = "nope", eg_shift = 24 } } }')
  write(Dir .. "/000005_other.ops.lua", "return { [1] = { [1] = { wave = \"W2\" } } }")
  write(Dir .. "/000009_lonely.ops.lua", "return {}")
  write(Dir .. "/000005_user.ops.lua.bak", "")
  banks = voices.load(Dir)
  local logged = table.concat(banks.log, "\n")
  check(logged:match("000005_other%.ops%.lua: no bank") and logged:match("000009_lonely%.ops%.lua: no bank"),
        "a sidecar without its bank: logged, ignored")
  check(voices.get_ext(banks, 5, 1) == nil, "another name's sidecar: not read")
  check(same(voices.get_ext(banks, 5, 3), patch.ops_to_ext { [2] = { wave = "W8" } }), "the valid entries read")
  logged = table.concat(banks.log, "\n")
  check(voices.get_ext(banks, 5, 2) == nil and logged:match("voice 2: .*eg_shift") and logged:match("%[40%]: not a voice"),
        "entries not valid: logged, left out")
  check(same(voices.get_ext(banks, 5, 4), patch.ops_to_ext { [1] = { eg_shift = 24 } }),
        "a wave no wave has: the sine, the rest kept")
  write(Dir .. "/000005_user.ops.lua", "return {")
  banks = voices.load(Dir)
  check(voices.get_ext(banks, 5, 3) == nil and table.concat(banks.log, "\n"):match("000005_user%.ops%.lua"),
        "a sidecar that does not load: logged, a DX7 bank")

  -- a file with more in it than its bank: the rest stays
  clean()
  local function dump(name)
    ffi.copy(voice + voices.NameOffset, name, #name)
    local data = voices.pack(voice):rep(voices.PerBank)
    return string.char(voices.bank_header(0)) .. data .. string.char(voices.checksum(data)) .. "\247"
  end
  local before, after = "\240\67\0\0\1\247", dump("SECOND    ") .. "\240\67\0\0\2\247"
  write(Dir .. "/000007_two.syx", before .. dump("FIRST     ") .. after)
  banks = voices.load(Dir)
  ffi.copy(voice + voices.NameOffset, "STORED    ", 10)
  check(voices.store(banks, 7, 32, voice, nil), "stored in a file of two banks")
  local whole = read(Dir .. "/000007_two.syx")
  check(whole and whole:sub(1, #before) == before and whole:sub(-#after) == after
        and #whole == #before + voices.FileSize + #after, "the other bank and the messages are there", whole and #whole)
  banks = voices.load(Dir)
  check(voices.voice_name(banks, 7, 32) == "STORED    " and voices.voice_name(banks, 7, 31) == "FIRST     "
        and voices.is_valid(banks, 7) and #banks.log == 0, "its bank has the voice, and its checksum is right")
  write(Dir .. "/000008_big.syx", dump("BIG       ") .. ("\240\67\247"):rep(21000))
  banks = voices.load(Dir)
  local size = lfs.attributes(Dir .. "/000008_big.syx", "size")
  check(size > voices.MaxFileSize and not voices.store(banks, 8, 1, voice, nil)
        and lfs.attributes(Dir .. "/000008_big.syx", "size") == size, "one too long to be read whole: refused")

  -- a bank received that the user has too: another copy, once; the user's keeps its waves
  clean()
  check(voices.store(voices.load(Dir), 5, 1, voice, ops3), "a bank of the user's, with waves")
  banks = voices.load(Dir)
  local data = banks.data[5]
  local got = voices.add(banks, data, "received")
  check(got and got ~= 5 and voices.add(banks, data, "received") == got, "the same bank received: its own, and once", got)
  check(voices.set_ops(banks, got, {}) and voices.get_ext(voices.load(Dir), 5, 1) ~= nil, "the user's waves are there")
  -- a sidecar whose bank is gone is not the next one's
  check(voices.set_ops(banks, got, { [2] = ops7 }), "waves for the bank received")
  os.remove(Dir .. "/" .. banks.file[got])
  banks = voices.load(Dir)
  local next_one = voices.add(banks, dump("NEXT      "):sub(7, 6 + voices.BankSize), "received")
  check(next_one and next_one ~= got and voices.get_ext(voices.load(Dir), next_one, 2) == nil,
        "the next bank received: another number, no waves", next_one)
  write(Dir .. "/000011_user.ops.lua", 'return { [2] = { [1] = { wave = "W2" } } }')
  banks = voices.load(Dir)
  check(voices.store(banks, 11, 1, voice, nil) and voices.get_ext(voices.load(Dir), 11, 2) == nil,
        "a voice stored as a new bank of that name: nor there")
  -- waves given to a bank: what else its sidecar has now stays
  check(voices.store(banks, 12, 3, voice, nil), "a bank")
  write(Dir .. "/000012_user.ops.lua", "return { voices = { [3] = { ops_on = 62 } } }")
  check(voices.set_ops(banks, 12, { [1] = ops3 }) and read(Dir .. "/000012_user.ops.lua"):find("ops_on = 62", 1, true),
        "set_ops: the operators that are off are kept")
  clean()
  voices.Dir = saved_dir

  -- through synth.lua, in a bank of the real directory
  local Bank = voices.MaxBank - 1
  local saved = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, saved)
  synth.voice_load(1, saved)
  synth.set_wave(1, 2, "odd", { amount = 40 })
  synth.voice_set(1, "op5.eg_shift", 2)
  local ext = synth.voice_ext(1)
  local stored = ffi.new("uint8_t[54]")
  ffi.copy(stored, ext, 54)
  check(synth.store_voice(1, Bank, 7), "synth.store_voice: a voice with an extension")
  local files = {}
  for name in lfs.entries(voices.Dir) do
    if name:match(("^%06d_"):format(Bank)) then files[#files + 1] = name end
  end
  table.sort(files)
  check(#files == 2 and files[1]:match("%.ops%.lua$") and files[2]:match("%.syx$"), "its bank and sidecar")
  synth.voice_load(1, saved)
  check(not select(2, synth.voice_ext(1)), "a voice load: no extension")
  synth.bank_select(1, Bank)
  synth.program_change(1, 6)
  check(same(synth.voice_ext(1), stored), "a program change: the voice's extension again")
  check(synth.wave(1, 2) == "odd" and synth.voice_get(1, "op5.eg_shift") == 2, "its wave and EG shift")
  synth.set(1, "ops", {})               -- (a performance's that has none)
  check(same(synth.voice_ext(1), stored), "a performance without ops: the voice's own kept")
  synth.program_change(1, 5)
  check(not select(2, synth.voice_ext(1)), "another voice of the bank: none")
  -- what else the .syx has no room for: an operator off, an algorithm of a script's
  check(require("algorithms").define(40, { mod = { [1] = { 2 }, [3] = { 4 } }, out = { 1, 3, 5, 6 }, dx7 = 5 }), "algorithm 40")
  synth.program_change(1, 6)
  synth.voice_set(1, "op2.on", 0)
  synth.voice_set(1, "algorithm", 39)
  local on, algorithm = synth.get(1, "ops_on"), synth.voice_get(1, "algorithm")
  check(on ~= 63 and algorithm == 39, "an operator off, algorithm 40")
  check(synth.store_voice(1, Bank, 9), "stored")
  synth.voice_load(1, saved)
  synth.bank_select(1, Bank)
  synth.program_change(1, 8)
  check(synth.get(1, "ops_on") == on and synth.voice_get(1, "algorithm") == algorithm
        and same(synth.voice_ext(1), stored), "a program change gives both back, and the waves")
  synth.set(1, "voice_data", "")        -- (as a performance does that has this bank's voice)
  synth.set(1, "ops_on", 63)
  check(synth.get(1, "ops_on") == on, "a performance with the bank's voice: its operators")
  synth.set(1, "ops_on", 63)
  check(synth.get(1, "ops_on") == 63, "all on when asked for")
  synth.program_change(1, 6)
  check(synth.get(1, "ops_on") == 63 and synth.voice_get(1, "algorithm") ~= 39, "the voice beside it: neither")
  require("algorithms").clear(40)
  synth.program_change(1, 8)
  check(synth.voice_get(1, "algorithm") == 4, "its script not there: the DX7 algorithm nearest")
  check(synth.store_voice(1, Bank, 10), "stored again without it")
  synth.voice_set(1, "algorithm", 7)
  check(synth.store_voice(1, Bank, 11), "and with another")
  check(require("algorithms").define(40, { out = { 1, 2, 3, 4, 5, 6 }, dx7 = 32 }), "the script again")
  synth.program_change(1, 9)
  local kept = synth.voice_get(1, "algorithm")
  synth.program_change(1, 10)
  check(kept == 39 and synth.voice_get(1, "algorithm") == 7, "it has its algorithm; the one changed, the other", kept)
  require("algorithms").clear(40)
  for _, name in ipairs(files) do os.remove(voices.Dir .. "/" .. name) end
  synth.voice_load(1, saved)

  log("hash " .. h:hex())
  return failed == 0
end

return M
