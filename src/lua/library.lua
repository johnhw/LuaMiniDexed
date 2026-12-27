-- library.lua: a library of voices: files of any name, in folders and zip archives, on the card,
-- found by name and played, apart from the numbered banks (which a program change reaches).
-- A synth core says what is in its files (cores/api.md, library); synth.library () gives this one.
--
--   library.new(source, play)   (synthcore.lua makes the one there is)
--     source   { dir = "SD:/sysex/library", suffix = ".syx", name_size = 10,
--                beside = ".ops.lua" (nil: none), the ending, in place of suffix, of a file that
--                       says more of the one of its name beside it: side below, its text, or nil,
--                read = fn(data, add, side): add(name, blank, h1, h2) for each voice in a file's
--                       data. h1, h2: two whole numbers, the same for the same sound, whatever its
--                       name. blank: an empty place, passed over,
--                voice = fn(data, k, side) -> voice k of them (from 1), and what of it is not
--                       understood; or nil and why }
--     play     fn(tg, voice, kept): true, or nil and why
--
--   L.open()            reads what is there, in steps in the main loop, unless that is done and
--                       nothing has changed since (over FTP)
--   L.ready()           whether it is read (what has changed since is seen when it is next
--                       opened); L.progress()   how much is, 0 to 1
--   L.generation        another number each time it is read: folders, files and voices are
--                       numbers, good for that one
--   L.folder(i)         { name, folders = { i, ... }, files = { i, ... }, parent }, by name;
--                       1: the library's own. One with nothing but one folder in it is that folder
--   L.file(i)           { name, folder, first, count, ... }: its voices are first to
--                       first + count - 1
--   L.count()           the voices, blank ones too
--   L.name(id), L.blank(id), L.file_of(id)
--   L.where(id)         "Folder/File", and which voice of it
--   L.find(text [, max])   the voices whose name, file or folders have every word of text (any
--                       case): those by name alone first, each sound once, at most max
--                       (L.MostFound); and how many there are
--   L.play(tg, id)      true, or nil and why
--   L.current(tg)       the voice the TG has from here, or nil (another since)
--
-- Nothing is kept on the card: reading 1,300 banks takes the Pi 4 about 2 s, in the background, and
-- only once the library is opened. In memory a voice is its name and a few numbers: it is read
-- again to be played.

local ffi = require "ffi"
local bit = require "bit"
local fault = require "fault"
local hooks = require "hooks"
local lfs = require "lfs"
local native = require "native"
local sched = require "sched"
local util = require "util"
local zipfile = require "zipfile"
local log = util.logger("library")

local M = {}

M.MaxFile = 1024 * 1024         -- the largest file read
M.MaxVoices = 250000            -- (a search of so many takes a Pi 4 up to 80 ms: notes wait)
M.MaxDepth = 8                  -- folders in folders
M.MaxZipDepth = 32              -- the same within a zip (one made to do harm may have thousands)
M.StepUs = 2000                 -- of each pass of the main loop, while it is read
M.Piece = 32768                 -- bytes of a file read at once
M.MostFound = 1000

local band = bit.band

-- a, b in the order people expect: "Bank 2" before "Bank 10"
local function sort_key(name)
  return (name:lower():gsub("%d+", function(d) return ("0"):rep(9 - #d) .. d end))
end

-- A whole file, or nil and why
local function read_file(path, pause)
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local parts, size, data = {}, 0, nil
  repeat
    data, why = f:read(M.Piece)
    if data then
      parts[#parts + 1], size = data, size + #data
      if pause and #data == M.Piece then pause() end
    end
  until not data or #data < M.Piece or size > M.MaxFile
  f:close()
  if not data and why then return nil, why end
  if size > M.MaxFile then return nil, "too large" end
  return table.concat(parts)
end

-- A file of the library: { path = } or { zip =, entry = }
local function read_one(f, pause)
  if f.zip then return zipfile.read(f.zip, f.entry) end
  return read_file(f.path, pause)
end

function M.new(source, play)
  local L = { generation = 0, MostFound = M.MostFound }
  local Stride = source.name_size + 1           -- (a name, and a line's end after it)
  local lib = nil               -- what was read: { folders, files, count, names, lower, same, blank }
  local job = nil               -- reading: { thread, done, all }
  local stale = false
  local playing = {}            -- [tg] = { id, generation }
  local last = nil              -- the file played from last: { file, data } (one is stepped through)

  -------------------------------------------------------------------------
  -- Reading it (a coroutine: pause() gives the main loop its turn)

  local function read_all(job, pause)
    local new = { folders = {}, files = {}, count = 0 }
    local folders, files = new.folders, new.files
    local suffix = source.suffix
    local function add_folder(name, parent)
      local i = #folders + 1
      folders[i] = { name = name, parent = parent, folders = {}, files = {} }
      if parent then table.insert(folders[parent].folders, i) end
      return i
    end
    -- (beside: the files listed with it that say more of another, { [name, lower case] = file })
    local function add_file(folder, name, file, beside)
      file.side = beside[name:sub(1, -#suffix - 1):lower()]
      file.name, file.folder = name:sub(1, -#suffix - 1), folder
      files[#files + 1] = file
      file.index = #files
      table.insert(folders[folder].files, #files)
    end
    local function ends(name, suffix)   -- ("._NAME": what a Mac leaves beside a file)
      return name:sub(-#suffix):lower() == suffix and name:sub(1, 2) ~= "._" and #name > #suffix
    end
    local function is_ours(name) return ends(name, suffix) end
    local function add_beside(beside, name, file)
      if source.beside and ends(name, source.beside) then
        beside[name:sub(1, -#source.beside - 1):lower()] = file
      end
    end

    local function add_zip(path, name, parent)
      local list, why = zipfile.list(path, pause)
      if not list then return fault.warn("library", ("%s: %s"):format(path, why)) end
      local top = add_folder(name:sub(1, -5), parent)
      local within = { [""] = top }     -- [its path in the zip] = the folder
      local function folder_of(dir)
        if within[dir] then return within[dir] end
        local above, last_name = dir:match("^(.*)/([^/]*)$")
        within[dir] = add_folder(last_name or dir, folder_of(above or ""))
        return within[dir]
      end
      local beside = {}                 -- [folder in the zip] = add_file's
      local function parts(e)
        local dir, base = e.name:match("^(.*)/([^/]*)$")
        dir = dir or ""
        beside[dir] = beside[dir] or {}
        return dir, base or e.name
      end
      for i, e in ipairs(list) do
        local dir, base = parts(e)
        add_beside(beside[dir], base, { zip = path, entry = e })
        if i % zipfile.Some == 0 then pause() end
      end
      for i, e in ipairs(list) do
        local dir, base = parts(e)
        if is_ours(base) and not e.name:find("__MACOSX", 1, true)
           and select(2, dir:gsub("/", "/")) < M.MaxZipDepth then
          add_file(folder_of(dir), base, { zip = path, entry = e }, beside[dir])
        end
        if i % zipfile.Some == 0 then pause() end
      end
    end

    local function add_dir(path, i, depth)
      local ours, beside = {}, {}
      local ok, why = lfs.each(path, function(name, a)
        if band(a.attrib or 0, 6) ~= 0 then return end          -- (hidden, system)
        local full = path .. "/" .. name
        if a.mode == "directory" then
          if depth < M.MaxDepth then add_dir(full, add_folder(name, i), depth + 1) end
        elseif name:sub(-4):lower() == ".zip" then add_zip(full, name, i)
        elseif is_ours(name) then ours[#ours + 1] = name
        else add_beside(beside, name, { path = full }) end
      end, pause)
      for _, name in ipairs(ours) do add_file(i, name, { path = path .. "/" .. name }, beside) end
      if not ok then fault.warn("library", tostring(why)) end
      pause()
    end
    add_folder("Library")
    if lfs.attributes(source.dir, "mode") == "directory" then add_dir(source.dir, 1, 1) end

    -- the files in the order of their names, folder by folder: so are the voices then
    local order = {}
    local function sort(list, of)
      local keys = {}
      for _, i in ipairs(list) do keys[i] = sort_key(of[i].name) end
      table.sort(list, function(a, b)
        if keys[a] ~= keys[b] then return keys[a] < keys[b] end
        return a < b
      end)
      pause()
    end
    local function walk(i)
      sort(folders[i].folders, folders)
      sort(folders[i].files, files)
      for _, f in ipairs(folders[i].folders) do walk(f) end
      for _, f in ipairs(folders[i].files) do order[#order + 1] = f end
    end
    walk(1)

    -- the voices: their names, two numbers of each sound, and which were heard of before
    local room = 4096
    local names, blank = ffi.new("char[?]", room * Stride), ffi.new("uint8_t[?]", room)
    local h1, h2 = ffi.new("int32_t[?]", room), ffi.new("int32_t[?]", room)
    local same = ffi.new("int32_t[?]", room)            -- the first voice of the same sound
    local slots, places = 8192, nil     -- a table by h1: places[] a voice, or 0
    local count = 0
    local function grow()
      local more = room * 2
      local function larger(ct, old, each)
        local a = ffi.new(ct, more * each)
        ffi.copy(a, old, count * each * ffi.sizeof(ct, 1))
        pause()
        return a
      end
      names, blank = larger("char[?]", names, Stride), larger("uint8_t[?]", blank, 1)
      h1, h2, same = larger("int32_t[?]", h1, 1), larger("int32_t[?]", h2, 1), larger("int32_t[?]", same, 1)
      room = more
    end
    local function find_place(id)       -- (ids from 1, in the arrays from 0)
      local a, b = h1[id - 1], h2[id - 1]
      local at = band(a, slots - 1)
      while places[at] ~= 0 do
        local other = places[at]
        if h1[other - 1] == a and h2[other - 1] == b then return at, other end
        at = band(at + 1, slots - 1)
      end
      return at
    end
    local function table_again()
      places = ffi.new("int32_t[?]", slots)
      for id = 1, count do
        if same[id - 1] == id then places[(find_place(id))] = id end
        if id % 4096 == 0 then pause() end
      end
    end
    table_again()
    local function add(name, is_blank, a, b)
      if count >= M.MaxVoices then return end
      if count == room then grow() end
      count = count + 1
      local at = names + (count - 1) * Stride
      ffi.fill(at, Stride, 32)
      ffi.copy(at, name, math.min(#name, Stride - 1))
      at[Stride - 1] = 10
      blank[count - 1], h1[count - 1], h2[count - 1] = is_blank and 1 or 0, a, b
      local place, first = find_place(count)
      if first then same[count - 1] = first
      else
        same[count - 1], places[place] = count, count
        if 2 * count > slots then
          slots = 4 * slots
          table_again()
        end
      end
    end

    job.all = #order
    local damaged, first_of = 0, nil
    for n, i in ipairs(order) do
      local f = files[i]
      local data, why = read_one(f, pause)
      f.first = count + 1
      if data then source.read(data, add, f.side and read_one(f.side, pause)) end
      f.count = count - f.first + 1
      if f.count == 0 then              -- (nothing here to play)
        damaged = damaged + 1
        first_of = first_of or ("%s%s"):format(f.path or f.zip .. "/" .. f.entry.name, why and ": " .. why or "")
      end
      job.done = n
      pause()
    end
    if count >= M.MaxVoices then fault.warn("library", ("only the first %d voices"):format(M.MaxVoices)) end
    if damaged > 0 then log.warn("%d files with no voice in them, the first %s", damaged, first_of) end
    new.count, new.blank, new.same = count, blank, same
    pause()
    new.names = ffi.string(names, count * Stride)
    pause()
    new.lower = new.names:lower()
    pause()

    -- what has nothing in it left out; a folder with one folder alone in it is that one
    local function tidy(i)
      local x = folders[i]
      local subs, own = {}, {}
      for _, f in ipairs(x.folders) do if tidy(f) then subs[#subs + 1] = f end end
      for _, f in ipairs(x.files) do if files[f].count > 0 then own[#own + 1] = f end end
      x.folders, x.files = subs, own
      if #own == 0 and #subs == 1 and i ~= 1 then
        local only = folders[subs[1]]
        x.folders, x.files = only.folders, only.files
        for _, f in ipairs(x.folders) do folders[f].parent = i end
        for _, f in ipairs(x.files) do files[f].folder = i end
      end
      pause()
      return #x.folders + #x.files > 0
    end
    tidy(1)
    -- its files in the order of their voices; each file's place as text, to look for words in
    new.order = {}
    local function place_text(i)
      local x = folders[i]
      if not x.text then x.text = x.parent and place_text(x.parent) .. x.name .. "/" or "" end
      return x.text
    end
    for _, i in ipairs(order) do
      local f = files[i]
      if f.count > 0 then
        new.order[#new.order + 1] = i
        f.text = place_text(f.folder) .. f.name
        f.lower = f.text:lower()
        pause()
      end
    end
    return new
  end

  function L.open()
    if job or lib and not stale then return end
    stale = false
    local start
    local function pause()
      if native.md_clock_us() - start >= M.StepUs then coroutine.yield() end
    end
    local this = { done = 0, all = nil }
    job = this
    local thread = coroutine.create(function() return read_all(this, pause) end)
    local began = native.md_clock_us()
    local task = sched.every(1, function()
      start = native.md_clock_us()
      local ok, result = coroutine.resume(thread)
      if ok and coroutine.status(thread) ~= "dead" then return end
      job = nil
      if not ok then
        fault.report("library", debug.traceback(thread, result))
        result = { folders = { { name = "Library", folders = {}, files = {} } }, files = {}, order = {}, count = 0,
                   names = "", lower = "" }
      end
      lib, last, playing = result, nil, {}
      L.generation = L.generation + 1
      log("%d voices in %d files, read in %.1f s", lib.count, #lib.order,
          tonumber(native.md_clock_us() - began) / 1e6)
      return false
    end)
    task.keep = true                    -- (a System Reset does not stop it)
  end

  -- What came or went over FTP: read again when it is next opened
  hooks.on("file.changed", function(path)
    if path:sub(1, #source.dir + 1):lower() == source.dir:lower() .. "/" then stale = true end
  end, { name = "library", owner = false })

  -------------------------------------------------------------------------
  -- What is in it

  function L.ready() return lib ~= nil and job == nil end
  function L.progress()
    if L.ready() then return 1 end
    return job and job.all and job.all > 0 and job.done / job.all or 0
  end
  function L.count() return lib and lib.count or 0 end
  function L.folder(i) return lib and lib.folders[i] end
  function L.file(i) return lib and lib.files[i] end

  local function is_voice(id) return lib ~= nil and type(id) == "number" and id >= 1 and id <= lib.count end

  function L.name(id)
    if not is_voice(id) then return "" end
    return lib.names:sub((id - 1) * Stride + 1, id * Stride - 1)
  end
  function L.blank(id) return is_voice(id) and lib.blank[id - 1] ~= 0 end

  -- The file a voice is in (its number)
  function L.file_of(id)
    if not is_voice(id) then return nil end
    local lo, hi = 1, #lib.order
    while lo < hi do
      local mid = math.ceil((lo + hi) / 2)
      if lib.files[lib.order[mid]].first <= id then lo = mid else hi = mid - 1 end
    end
    return lib.order[lo]
  end
  function L.where(id)
    local f = L.file(L.file_of(id) or 0)
    if f then return f.text, id - f.first + 1 end
  end

  function L.find(text, max)
    max = max or L.MostFound
    local found, total = {}, 0
    local words = {}
    for w in text:lower():gmatch("%S+") do words[#words + 1] = w end
    if not lib or #words == 0 or lib.count == 0 then return found, total end
    -- has[id - 1]: how many of the words, from the first on, it has; by_place: one of them
    -- only its file's or a folder's name
    local count, lower = lib.count, lib.lower
    local has, by_place = ffi.new("uint8_t[?]", count), ffi.new("uint8_t[?]", count)
    for n = 1, math.min(#words, 255) do
      local w = words[n]
      local at = lower:find(w, 1, true)
      while at do
        local i = math.floor((at - 1) / Stride)
        if has[i] == n - 1 then has[i] = n end
        at = lower:find(w, (i + 1) * Stride + 1, true)
      end
      for _, fi in ipairs(lib.order) do
        local f = lib.files[fi]
        if f.lower:find(w, 1, true) then
          for i = f.first - 1, f.first + f.count - 2 do
            if has[i] == n - 1 then has[i], by_place[i] = n, 1 end
          end
        end
      end
    end
    local taken = ffi.new("uint8_t[?]", count)          -- (by its sound's first)
    for pass = 0, 1 do
      for i = 0, count - 1 do
        if has[i] == #words and by_place[i] == pass and lib.blank[i] == 0 and taken[lib.same[i] - 1] == 0 then
          taken[lib.same[i] - 1] = 1
          total = total + 1
          if total <= max then found[total] = i + 1 end
        end
      end
    end
    return found, total
  end

  function L.play(tg, id)
    if not is_voice(id) or L.blank(id) then return nil, "library: no such voice" end
    local i = L.file_of(id)
    local f = lib.files[i]
    if not last or last.file ~= f then
      local data, why = read_one(f)
      if not data then return nil, ("%s: %s"):format(f.text, why) end
      last = { file = f, data = data, side = f.side and read_one(f.side) or nil }
    end
    local voice, kept = source.voice(last.data, id - f.first + 1, last.side)
    if not voice then
      last, stale = nil, true           -- (another file than was read)
      return nil, ("%s: %s"):format(f.text, kept or "changed since it was read")
    end
    local ok, why = play(tg, voice, kept)
    if not ok then return nil, why end
    playing[tg] = id
    return true
  end

  function L.current(tg) return playing[tg] end
  -- (synthcore.lua: the TG has another voice; or id of that generation, a copy put back)
  function L.forget(tg) playing[tg] = nil end
  function L.has(tg, id, generation)
    playing[tg] = generation == L.generation and id or nil
  end

  return L
end

return M
