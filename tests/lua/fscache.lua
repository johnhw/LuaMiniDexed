-- Test of the SD card's files as FatFs and its sector cache (Circle's
-- addon/fatfs/diskio.cpp, src/patches/circle-fatfs-cache.diff) keep them:
-- run with the console command "test fscache".
--
-- In SD:/test/fscache and three folders in it: files written, added to,
-- renamed, removed and read back, in an order a seeded random generator
-- gives, against a model of what each file holds; the folders listed
-- against it every so often; a file larger than the cache (1024 sectors)
-- written and read back between, so that cached sectors are replaced.
-- Every file and folder is removed at the end.

local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}

M.Dir = "SD:/test/fscache"
M.Ops = 600
M.Seed = 12345

-- A small, seeded generator (the same sequence on every build)
local function generator(seed)
  local x = seed
  return function(n)
    x = (x * 1103515245 + 12345) % 2147483648
    return x % n
  end
end

local function content(rnd, size)
  local t = {}
  for i = 1, size do t[i] = string.char(32 + rnd(95)) end
  return table.concat(t)
end

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function write(path, text, mode)
  local f = io.open(path, mode or "wb")
  if not f then return false end
  f:write(text)
  f:close()
  return true
end

local function clean(dir)
  if not lfs.attributes(dir) then return end
  for name, a in lfs.entries(dir) do
    if a.mode == "directory" then clean(dir .. "/" .. name)
    else os.remove(dir .. "/" .. name) end
  end
  lfs.rmdir(dir)
end

function M.run(log)
  local h = hash.new()
  local failed, checks = 0, 0
  local function check(cond, what)
    checks = checks + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end

  clean(M.Dir)
  lfs.mkdir(M.Dir)
  local folders = { M.Dir }
  for i = 1, 3 do
    folders[#folders + 1] = ("%s/folder %d with a long name"):format(M.Dir, i)
    lfs.mkdir(folders[#folders])
  end
  local rnd = generator(M.Seed)
  local model = {}              -- [path] = text
  local count = 0

  local function some_file()
    local paths = {}
    for p in pairs(model) do paths[#paths + 1] = p end
    if #paths == 0 then return nil end
    table.sort(paths)
    return paths[rnd(#paths) + 1]
  end
  local function new_path()
    count = count + 1
    return ("%s/file %04d, a long name %s.dat"):format(folders[rnd(#folders) + 1], count,
      string.rep("x", rnd(30)))
  end
  local function listing_matches()
    for _, dir in ipairs(folders) do
      local want = {}
      for p in pairs(model) do
        local d, name = p:match("^(.*)/([^/]*)$")
        if d == dir then want[name] = true end
      end
      for name, a in lfs.entries(dir) do
        if a.mode == "file" then
          if not want[name] then return false, dir .. ": " .. name .. " listed" end
          if a.size ~= #model[dir .. "/" .. name] then return false, name .. ": size" end
          want[name] = nil
        end
      end
      local missing = next(want)
      if missing then return false, dir .. ": " .. missing .. " not listed" end
    end
    return true
  end
  local function big_round(n)
    local path = M.Dir .. "/big.dat"
    local text = content(rnd, 600 * 1024 + rnd(1000))
    local ok = write(path, text)
    check(ok and read(path) == text, ("big file %d: written and read back"):format(n))
    os.remove(path)
    check(io.open(path, "rb") == nil, ("big file %d: removed"):format(n))
  end

  local bad = 0
  for op = 1, M.Ops do
    local what = rnd(10)
    local path = some_file()
    if what <= 2 or not path then               -- a new file
      local p, text = new_path(), content(rnd, rnd(2600))
      if write(p, text) then model[p] = text else bad = bad + 1 end
    elseif what == 3 then                       -- added to
      local more = content(rnd, rnd(700))
      if write(path, more, "ab") then model[path] = model[path] .. more else bad = bad + 1 end
    elseif what == 4 then                       -- written again, shorter or longer
      local text = content(rnd, rnd(1800))
      if write(path, text) then model[path] = text else bad = bad + 1 end
    elseif what == 5 then                       -- renamed, perhaps to another folder
      local p = new_path()
      if os.rename(path, p) then model[p], model[path] = model[path], nil
      else bad = bad + 1 end
    elseif what == 6 then                       -- removed
      if os.remove(path) then model[path] = nil else bad = bad + 1 end
    else                                        -- read back
      if read(path) ~= model[path] then bad = bad + 1 end
    end
    if op % 100 == 0 then
      local ok, why = listing_matches()
      check(ok, ("after %d steps: the folders list what they hold"):format(op))
      if not ok then log(why) end
      check(bad == 0, ("after %d steps: every step did what it should"):format(op))
      bad = 0
      if op % 200 == 0 then big_round(op / 200) end
    end
  end

  -- Every file read back as the model has it
  local wrong, n = 0, 0
  for p, text in pairs(model) do
    n = n + 1
    if read(p) ~= text then wrong = wrong + 1 log("differs: " .. p) end
  end
  check(wrong == 0, "every file reads back as written")
  clean(M.Dir)
  check(lfs.attributes(M.Dir) == nil, "all removed")

  log(("%d checks, %d failed (%d files at the end)"):format(checks, failed, n))
  log("hash " .. h:hex())
  return failed == 0
end

return M
