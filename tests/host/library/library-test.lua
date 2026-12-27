-- library-test.lua REPO OUT: library-test.sh runs it, on the files make-files.py made in OUT/card
-- lualint: globals print (what the modules print is kept; or left out)
local repo, out = arg[1], arg[2]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua"
local ffi = require "ffi"
local card = out .. "/card"

ffi.cdef "long Inflate (void *pOut, size_t nOutSize, const void *pIn, size_t nInSize);"
local C = ffi.load(out .. "/inflate.so")
local maxes = {}
do
  local op = { 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 3, 3, 7, 3, 7, 99, 1, 31, 99, 14 }
  for i = 0, 5 do for j, m in ipairs(op) do maxes[i * 21 + j - 1] = m end end
  for i, m in ipairs { 99, 99, 99, 99, 99, 99, 99, 99, 127, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48 } do maxes[125 + i] = m end
  for i = 145, 154 do maxes[i] = 127 end
  maxes[155] = 63
end
-- (each step's time is up at once: every pause is one)
local clock = 0
package.preload.native = function()
  return setmetatable({
    md_voice_byte_max = function(i) return maxes[i] end,
    md_inflate = function(o, n, i, m) return tonumber(C.Inflate(o, n, i, m)) end,
    md_op_ext_max = function(i) return ({ [0] = 127, 99, 99, 7, 2, 63, 15, 7, 3, 16, 7, 3, 1 })[i] or 0 end,
    md_clock_us = function() clock = clock + 5000 return clock end,
  }, { __index = function() return function() return 0 end end })
end
local lfs = {}
package.preload.lfs = function() return lfs end
local real_open, real_remove = io.open, os.remove
local function here(path) return (path:gsub("^SD:", card)) end
io.open = function(p, m) return real_open(here(p), m) end
os.remove = function(p) return real_remove(here(p)) end
local function quoted(p) return "'" .. here(p):gsub("'", "'\\''") .. "'" end
function lfs.attributes(p, what)
  local f = io.popen("stat -c %F " .. quoted(p) .. " 2>/dev/null")
  local kind = f:read "*l"
  f:close()
  if not kind then return nil, "none", 4 end
  return kind == "directory" and "directory" or "file"
end
function lfs.absent(p) return lfs.attributes(p) == nil end
function lfs.each(p, fn, pause)
  local list = {}
  for line in io.popen("find " .. quoted(p) .. " -mindepth 1 -maxdepth 1 -printf '%y %s %f\\n'"):lines() do
    local kind, size, name = line:match("^(%a) (%d+) (.*)$")
    list[#list + 1] = { name, { mode = kind == "d" and "directory" or "file", size = tonumber(size), attrib = 0 } }
  end
  for _, e in ipairs(list) do fn(e[1], e[2]) if pause then pause() end end
  return true
end
function lfs.replace(tmp, path) return os.rename(here(tmp), here(path)) end
local task
package.preload.sched = function()
  -- (work: as sched.lua's, a part each time task is called)
  return { own = { work = function(fn, done)
    local from
    local co = coroutine.create(function()
      return fn(function() if require("native").md_clock_us() - from >= 2000 then coroutine.yield() end end)
    end)
    task = function()
      from = require("native").md_clock_us()
      local ok, result = coroutine.resume(co)
      if coroutine.status(co) ~= "dead" then return end
      done(ok, result)
      return false
    end
  end } }
end
package.preload.trace = function() return { write = function() end, enabled = function() return false end } end
local quiet = {}
package.preload.config = function() return { current = { midi = { headerless_sysex_voices = false } } } end
local real_print = print
print = function() end
package.preload.card = function() return { refusal = function() end } end
local problems, changed = {}, nil
package.preload.fault = function()
  return { warn = function(where, text) problems[#problems + 1] = text end, report = function(_, e) error(e, 0) end,
           call = function(_, fn, ...) return true, fn(...) end }
end
package.preload.hooks = function()
  return { on = function(point, fn) if point == "file.changed" then changed = fn end end, owner_now = function() end,
           on_release = function() end, lists = {}, run = function() end }
end

local failed = 0
local function check(ok, what, ...)
  if ok then real_print("ok: " .. what) return end
  failed = failed + 1
  real_print("FAILED: " .. what, ...)
end

local voices = require "voices"
local library = require "library"
local source = require "dx7library"
local tg_voice = {}
local L
local function play(tg, v, kept)
  tg_voice[tg] = { v, kept }
  L.forget(tg)
  return true
end
local function read()
  L.open()
  local steps = 0
  while task do
    steps = steps + 1
    if task() == false then task = nil end
  end
  return steps
end
L = library.new(source, play)
check(not L.ready() and L.progress() == 0, "nothing read before it is opened")
local steps = read()
check(L.ready() and L.progress() == 1 and steps > 30, "read in steps", steps)

local function names(list, of)
  local t = {}
  for i, k in ipairs(list) do t[i] = of(k).name end
  return table.concat(t, ",")
end
local root = L.folder(1)
check(names(root.folders, L.folder) == "Brass,Damaged,Pack,Stored", "the folders", names(root.folders, L.folder))
check(names(root.files, L.file) == "Bank 2,Bank 10,odd,short,singles,two", "the files", names(root.files, L.file))
local pack = L.folder(root.folders[3])
check(names(pack.folders, L.folder) == "A,B" and #pack.files == 0, "a zip: its one folder is it", names(pack.folders, L.folder))
check(names(L.folder(pack.folders[1]).files, L.file) == "one,three", "a folder in a zip")
local brass = L.folder(root.folders[1])
check(names(brass.folders, L.folder) == "deep" and names(brass.files, L.file) == "loud", "a folder in a folder")
check(names(L.folder(root.folders[2]).files, L.file) == "d0,d2", "a zip with a damaged file: the others")
local said = table.concat(problems, "\n")
check(#problems == 2 and said:find("Cut.zip", 1, true) and said:find("NoZip.zip", 1, true), "zips that are none", said)

-- every voice once, in its file
local total = 0
for i = 1, 100 do local f = L.file(i) if f and f.count then total = total + f.count end end
check(L.count() == total and L.count() == 32 * 14 + 2, "the voices", L.count(), total)
local ok = true
for id = 1, L.count() do
  local f = L.file(L.file_of(id))
  ok = ok and id >= f.first and id < f.first + f.count
end
check(ok, "each voice's file")

local function id_of(name)
  for id = 1, L.count() do if L.name(id):match("^(.-) *$") == name then return id end end
end
local function where(id) local f, n = L.where(id) return f .. ":" .. n end
check(where(id_of "SOUND 1005") == "Bank 10:6" and where(id_of "SOUND 2051") == "Pack/B/two:2"
      and where(id_of "SOUND 741") == "two:34" and where(id_of "SINGLE B") == "singles:2", "where a voice is")
check(L.name(id_of "ODD 0" + 3) == "A   B     ", "a name of odd bytes", L.name(id_of "ODD 0" + 3))
check(L.blank(id_of "EMPTY") and L.blank(id_of "----------") and not L.blank(id_of "ODD 0"), "blank places")

-- finding
local function found(text, max)
  local ids, n = L.find(text, max)
  local t = {}
  for i, id in ipairs(ids) do t[i] = L.name(id):match("^(.-) *$") end
  return table.concat(t, ","), n
end
check(found "single" == "SINGLE A,SINGLE B", "by name", found "single")
check(found "b SINGLE" == "SINGLE B", "each word, any case, any order")
check(select(2, found "sound") == 32 * 12, "by name, many", (select(2, found "sound")))
check(found "junk" == "JUNK BITS" and found "brass 200" == "brass 200", "one there already, by its own name")
do
  local some = "," .. found "n" .. ","
  check(some:find(",SOUND 201,", 1, true) and not some:find("JUNK", 1, true) and not some:find(",brass", 1, true),
        "a sound once, by whatever name; junk in the spare bits is none of it")
end
local all, n = found("brass", 5)
check(n == 65 and all:match("^brass 200,"), "by its folder, after those by name; at most so many", all, n)
check(select(2, found "deep 41") == 10, "a word of the name and one of the folder", (select(2, found "deep 41")))
check(select(2, found "") == 0 and select(2, found "   ") == 0 and select(2, found "empty") == 0
      and select(2, found "nowhere") == 0 and select(2, found "%d[") == 0, "nothing to find")
check(select(2, found "2 sound") > 0 and not found("sound"):find("ODD"), "no match across two names")

-- playing
local function played(name)
  local id = id_of(name)
  local ok, why = L.play(1, id)
  if not ok then return nil, why end
  return tg_voice[1][1], L.current(1) == id
end
local v, now = played "SOUND 2052"
check(v and now and ffi.string(v.bytes + 145, 10) == "SOUND 2052" and v.bytes[134] == 2052 % 32, "one from a zip")
do      -- no more of a file read between two pauses than zipfile.Piece
  local zipfile = require "zipfile"
  local piece, pauses = zipfile.Piece, 0
  local function pause() pauses = pauses + 1 end
  zipfile.Piece = 512
  local path = "SD:/sysex/library/Stored.zip"
  local list = assert(zipfile.list(path, pause))
  local in_list = pauses
  local data = assert(zipfile.read(path, list[1], pause))
  zipfile.Piece = piece
  check(#data == list[1].size and data == zipfile.read(path, list[1]) and in_list > 20000 / 512
        and pauses - in_list >= #data / 512, "a zip read in pieces", in_list .. " " .. pauses)
end
v = played "SINGLE B"
check(v and v.bytes[134] == 601 % 32 and ffi.string(v.bytes + 145, 8) == "SINGLE B" and v.bytes[155] == 63, "a single one")
v = played "SOUND 402"
check(v and v.ext[voices.ExtWave] ~= 0, "with its bank's sidecar")
v = played "SOUND 403"
check(v and v.ext[voices.ExtWave] == 0, "one the sidecar has wrong: without")
check(played "SOUND 200" and L.current(1), "the TG has it")
L.forget(1)
check(L.current(1) == nil, "and another since")
check(not L.play(1, id_of "EMPTY") and not L.play(1, 0) and not L.play(1, L.count() + 1) and not L.play(1), "none there")

-- a change over FTP: read again when it is opened
check(L.ready(), "as it was")
os.execute("rm " .. quoted "SD:/sysex/library/Bank 2.syx" .. "; cp " .. quoted "SD:/sysex/library/Bank 10.syx" .. " " .. quoted "SD:/sysex/library/Bank 11.syx")
changed("SD:/sysex/voice/000001_x.syx", "write")
check(L.ready(), "another folder's change is none")
changed("SD:/sysex/library/Bank 2.syx", "delete")
check(L.ready() and L.count() == 450, "still there until it is opened again")
local g = L.generation
read()
check(L.generation == g + 1 and names(L.folder(1).files, L.file) == "Bank 10,Bank 11,odd,short,singles,two", "read again")
read()
check(L.generation == g + 1, "and not again with nothing changed")
-- a change while it is read: what was read is there, and it is read again when it is next opened
changed("SD:/sysex/library/x.syx", "write")
L.open()
for _ = 1, 20 do task() end
check(not L.ready(), "being read")
changed("SD:/sysex/library/y.syx", "write")
while task do if task() == false then task = nil end end
check(L.ready() and L.generation == g + 2, "a change while it is read does not stop it")
read()
check(L.ready() and L.generation == g + 3, "the change is seen the next time")
read()
check(L.generation == g + 3, "once")
-- a file gone with no word of it
played "ODD 0"
os.execute("rm " .. quoted "SD:/sysex/library/two.syx")
local none, why = played "SOUND 741"
check(none == nil and why:find("two"), "a file that is gone", why)

-- the favourites
local banks = voices.load("SD:/sysex/voice")
voices.Dir = "SD:/sysex/voice"
local kept = {}
for i = 0, 33 do
  local id = id_of("SOUND " .. 1000 + i % 32)
  L.play(1, id)
  local b, n, there = voices.keep(banks, tg_voice[1][1].bytes)
  kept[#kept + 1] = ("%s:%s%s"):format(tostring(b), tostring(n), there and "!" or "")
end
check(kept[1] == "2:1" and kept[32] == "2:32" and kept[33] == "2:1!" and kept[34] == "2:2!", "kept, each once", table.concat(kept, " "))
L.play(1, id_of "ODD 0")
local b, n = voices.keep(banks, tg_voice[1][1].bytes)
check(b == 3 and n == 1, "one more: another bank", b, n)
b, n = voices.keep(banks, tg_voice[1][1].bytes, { [1] = { wave = "W5" } })
check(b == 3 and n == 2, "the same with a wave: another voice", b, n)
banks = voices.load("SD:/sysex/voice")
check(voices.voice_name(banks, 2, 5) == "SOUND 1004" and voices.voice_name(banks, 3, 3) == voices.EmptyName
      and voices.get_ops(banks, 3, 2)[1].wave == "W5" and voices.bank_name(banks, 3) == "Favourites", "on the card")

-- what a bank's file cannot hold: an operator off, a script's algorithm (its sidecar's)
L.play(1, id_of "ODD 0")
local whole = ffi.new("uint8_t[156]")
ffi.copy(whole, tg_voice[1][1].bytes, 156)
package.loaded.algorithms = { fallback = function() return 5 end, defined = { [40] = {} } }
whole[155], whole[voices.Algorithm] = 21, 39
b, n = voices.keep(banks, whole)
check(b == 3 and n == 3, "with an operator off: another voice", b, n)
check(select(3, voices.keep(banks, whole)) and select(2, voices.keep(banks, whole)) == 3, "kept once")
banks = voices.load("SD:/sysex/voice")
local back = voices.get_voice(banks, 3, 3, ffi.new("uint8_t[156]"))
check(back[155] == 21 and back[voices.Algorithm] == 39, "both come back", back[155], back[voices.Algorithm])
check(banks.data[3]:byte(2 * 128 + 111) == 4, "the .syx has the DX7 algorithm nearest", banks.data[3]:byte(2 * 128 + 111))
package.loaded.algorithms.defined = {}
back = voices.get_voice(banks, 3, 3, ffi.new("uint8_t[156]"))
check(back[155] == 21 and back[voices.Algorithm] == 4, "no script has it now: the DX7's", back[voices.Algorithm])
package.loaded.algorithms.defined = { [40] = {} }
back = voices.get_voice(banks, 3, 1, ffi.new("uint8_t[156]"))
check(back[155] == 63 and voices.get_ops(banks, 3, 2)[1].wave == "W5", "the others as they were")
voices.store(banks, 3, 3, tg_voice[1][1].bytes)
back = voices.get_voice(voices.load("SD:/sysex/voice"), 3, 3, ffi.new("uint8_t[156]"))
check(back[155] == 63 and back[voices.Algorithm] == tg_voice[1][1].bytes[voices.Algorithm], "a plain one in its place: neither")

-- sounds that are alike but for their sidecars
source.dir = "SD:/waves/sysex/library"
L = library.new(source, play)
read()
local all, n = found "t"
check(n == 37 and all:match("^TD 0,TD 1,.*,TD 29,TA 1,TB 2,TB 3,TB 5,TB 6,TB 7,INIT VOICE$"),
      "each once: another wave, one no script has, an operator off, another algorithm, INIT VOICE with a wave", all, n)
check(found "tc 2" == "TC 2,TC 12,TC 20,TC 21,TC 22,TC 23,TC 24,TC 25,TC 26,TC 27,TC 28,TC 29", "a repeat by its own name", found "tc 2")
check(select(2, found "init") == 1, "INIT VOICE alone is none", (found "init"))
v = played "TD 1"
check(v and v.ext[voices.ExtWave] ~= 0, "and played with it")
v = played "TB 6"
check(v and v.bytes[155] == 62, "played with its operator off", v and v.bytes[155])
v = played "TB 7"
check(v and v.bytes[voices.Algorithm] == 39, "and with its algorithm", v and v.bytes[voices.Algorithm])

-- a library that is not there
source.dir = "SD:/nowhere"
L = library.new(source, play)
read()
check(L.ready() and L.count() == 0 and #L.folder(1).files == 0 and select(2, L.find("x")) == 0, "none")

-- a real collection
local counts = real_open(card .. "/real/counts")
if counts then
  local want, sounds = counts:read("*n", "*n")
  source.dir = "SD:/real/sysex/library"
  L = library.new(source, play)
  local t = os.clock()
  read()
  local t2 = os.clock()
  check(L.count() == want, "the collection's voices", L.count(), want)
  local bad = 0
  for id = 1, L.count(), 250 do
    if not L.blank(id) then
      L.play(1, id)
      if voices.pack(tg_voice[1][1].bytes):sub(-10):gsub("[%z\1-\31\127-\255]", " ") ~= L.name(id) then bad = bad + 1 end
    end
  end
  check(bad == 0, "played as named", bad)
  local _, n = L.find("all", 1e9)               -- (the zip's name: every one)
  check(n == sounds, "its sounds", n, sounds)
  local t3 = os.clock()
  for _ = 1, 20 do L.find("brass") end
  real_print(("read in %.2f s; a search %.1f ms"):format(t2 - t, (os.clock() - t3) / 20 * 1000))
end

real_print(failed == 0 and "library: passed" or ("library: %d FAILED"):format(failed))
os.exit(failed == 0 and 0 or 1)
