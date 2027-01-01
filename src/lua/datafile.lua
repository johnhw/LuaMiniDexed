-- datafile.lua: Lua files that hold data, such as the settings
-- (minidexed.lua, config.lua) and the performances (perffile.lua).
--
-- datafile.run(source, name, env, opts) runs the text of such a file in a
-- sandbox: what the file assigns goes into env (its global table), and it
-- can read only a few safe libraries (no require, io, os, natives or
-- debug), plus opts.lib. The result is the table the file returns, if it
-- returns one, else env. So a file may be written either way:
--
--   sound = { device = "i2s" }           return {
--   sound.sample_rate = 44100              sound = { device = "i2s" },
--                                         }
--
-- opts.unset(name): called for each name the file reads that nothing has set
-- (a value without its quotes: device = i2s), whose value is nil.
-- opts.replaced(name, old): called when the file gives a name that env had, or that
-- it gave before, another value (sound = { ... } twice): old is what it had.
--
-- A file that runs more than opts.max_instructions (default
-- M.MaxInstructions; false: no limit but the Lua watchdog) is stopped: it
-- runs in the interpreter, where the count holds, and a file that loops is
-- stopped in tens of ms.
--
-- datafile.serialize(value, indent) writes a value back as Lua source.
--
-- datafile.replace and the recover functions, below, are how a file is written so
-- that a power cut leaves the old one or the new.

local util = require "util"
local ffi = require "ffi"

local M = {}

local sethook = debug.sethook   -- (a script may set the global debug to anything)

M.MaxInstructions = 10000000    -- the settings, performances, checkpoints...

local Safe = {
  math = math, string = string, table = table,
  tonumber = tonumber, tostring = tostring, type = type,
  pairs = pairs, ipairs = ipairs, next = next, select = select,
  unpack = unpack, error = error, assert = assert, print = print,
}

-- Returns the file's table, or nil and an error message
function M.run(source, name, env, opts)
  opts = opts or {}
  -- text only ("t"): LuaJIT does not check bytecode, and a file of it
  -- (made so, or cut from another) can crash the Pi
  local chunk, err = load(source, "@" .. name, "t")
  if not chunk then return nil, err end

  local lib = {}
  for k, v in pairs(Safe) do
    -- (the libraries copied: a file that changes string.format changes
    -- its own, not every module's)
    if type(v) == "table" then
      local t = {}
      for name, fn in pairs(v) do t[name] = fn end
      v = t
    end
    lib[k] = v
  end
  for k, v in pairs(opts.lib or {}) do lib[k] = v end
  local unset, replaced = opts.unset, opts.replaced
  local given = {}              -- (with opts.replaced: env's values, kept out of it while it runs)
  if replaced then
    for k, v in pairs(env) do given[k] = v end
    for k in pairs(given) do env[k] = nil end
  end
  setmetatable(env, {
    __index = (unset or replaced) and function(_, name)
      local v = given[name]
      if v ~= nil then return v end
      if unset and lib[name] == nil then unset(name) end
      return lib[name]
    end or lib,
    __newindex = replaced and function(_, name, v)
      if given[name] ~= nil and given[name] ~= v then replaced(name, given[name]) end
      given[name] = v
    end or nil,
  })
  setfenv(chunk, env)
  jit.off(chunk, true)

  local ok, result
  local limit = opts.max_instructions
  if limit == nil then limit = M.MaxInstructions end
  if limit then
    sethook(function() error("runs too long", 2) end, "", limit)
    ok, result = pcall(chunk)
    sethook()
  else
    ok, result = pcall(chunk)
  end
  setmetatable(env, nil)
  for k, v in pairs(given) do env[k] = v end
  if not ok then return nil, tostring(result) end
  if type(result) == "table" then return result end
  return env
end

-- A file is written as PATH.md-tmp, and that, whole, put in place of the old
-- one (M.replace) in one step: a power cut leaves PATH the old file or the
-- new (circle-fatfs-safe.diff's f_replace). Kernels up to December 2026 did it
-- with two renames, the old one PATH.md-old meanwhile: one of those left with
-- no PATH is put back by M.recover(path) (the readers here, and a bank's
-- listing, call it). (Suffixes of our own: a NAME.old is a user's. An FTP
-- upload's, net/ftpworker.cpp, are the same.)
M.Old = ".md-old"
M.Tmp = ".md-tmp"

local function exists(path)
  local f = io.open(path, "rb")
  if f then f:close() return true end
  return false
end

-- The old file back, if only it is left (see above): true if it was.
-- missing: path is known not to be there (it did not open), which saves
-- looking (a file that is not there can take ms to look for)
function M.recover(path, missing)
  local old = path .. M.Old
  if (not missing and exists(path)) or not exists(old) then return false end
  local lfs = package.loaded.lfs                -- (not in the host's tools)
  if lfs and lfs.absent and not lfs.absent(path) then return false end          -- (there, and not to be read)
  return os.rename(old, path) and true or false
end

-- file, a name in dir: if it is a NAME.md-old a reset left alone (see above),
-- it is put back as NAME, which is returned. A NAME.md-old or NAME.md-tmp
-- beside its NAME, and any NAME.md-tmp, is what a reset left of a write that was done, or never put in
-- place: removed (one still being written is open, and stays), and false returned (the name is not a file to list;
-- they were warned of at every boot). Else nil.
function M.recover_old(dir, file)
  local old = file:sub(-#M.Old) == M.Old
  if not old and file:sub(-#M.Tmp) ~= M.Tmp then return nil end
  local base = file:sub(1, old and -#M.Old - 1 or -#M.Tmp - 1)
  if base == "" then return nil end
  if old and M.recover(dir .. "/" .. base) then return base end
  if not old or exists(dir .. "/" .. base) then
    os.remove(dir .. "/" .. file)
    return false
  end
end

-- Every such file in the folder dir (without a "/" at its end: "SD:"): the
-- names put back, and how many were removed
function M.recover_dir(dir)
  local left, back, removed = {}, {}, 0
  for file in require("lfs").dir(dir .. "/") do         -- (the host tools load this module without it)
    if file:sub(-#M.Old) == M.Old or file:sub(-#M.Tmp) == M.Tmp then left[#left + 1] = file end
  end
  for _, file in ipairs(left) do
    local name = M.recover_old(dir, file)
    if name then
      back[#back + 1] = name
    elseif name == false and not exists(dir .. "/" .. file) then
      removed = removed + 1
    end
  end
  return back, removed
end

-- tmp (written whole) in place of path; true, or nil and an error (path
-- is then as it was, and tmp removed)
-- STEPS: 1 the new one in the place of the old (f_replace, in one), 2 tmp removed if that failed; cut: the old one or the new; retry: write it again
-- CRITICAL (transaction): every settings file, voice and performance: both the old one and the new lost; held by: f_replace, in one; the new one is whole before
function M.replace(tmp, path)
  local lfs = package.loaded.lfs                -- (not in the host's tools: rename replaces there)
  local ok, err = (lfs and lfs.replace or os.rename)(tmp, path)
  if not ok then
    os.remove(tmp)
    return nil, err
  end
  return true
end

-- lfs, if this is within files.beside (a job's: the task does it, and the job yields meanwhile); else nil
local function beside()
  local files = package.loaded.files            -- (not in the host's tools)
  return files and files.is_beside() and package.loaded.lfs or nil
end

-- Reads a whole file; nil, error if it cannot be read. most (a job's: within files.beside): more bytes
-- than that are not read; then the third value is files.Large
function M.read(path, most)
  local lfs = beside()
  if lfs then
    local text, why, code = lfs.read(path, most)
    if not text and M.recover(path) then text, why, code = lfs.read(path, most) end
    if not text and lfs.absent(path) then text = lfs.read(path .. M.Old, most) end      -- (as below)
    if text then return text end
    return nil, why, code
  end
  local f, err = io.open(path, "rb")
  if not f and M.recover(path, true) then f, err = io.open(path, "rb") end
  -- (a read-only card: not put back. One that cannot be read now is not what it was before)
  local lfs = package.loaded.lfs
  if not f and not (lfs and lfs.absent and not lfs.absent(path)) then f = io.open(path .. M.Old, "rb") end
  if not f then return nil, err end
  local text
  text, err = f:read("*a")
  f:close()
  if not text then return nil, ("%s: cannot be read: %s"):format(path, tostring(err)) end
  return text
end

-- Writes a whole file; true, or nil and an error. Written to path ..
-- M.Tmp, then put in place of the old file (M.replace): a reset part way
-- through leaves the old file whole, not cut short. ready, if given: a function run once
-- the new one is whole, before it is put there; nil and why from it: it is not
-- STEPS: 1 all of it to PATH.md-tmp, 2 ready (), 3 replace; cut after 1: the old one is whole, recover_dir removes the rest; retry: from 1
function M.write(path, text, ready)
  local tmp = path .. M.Tmp
  local lfs = not ready and beside()
  if lfs then return lfs.write(path, tmp, text) end
  local f, err = io.open(tmp, "wb")
  if not f then return nil, err end
  -- (a write that is cut short, as the card is full, sets no error: the last one's words were given for it)
  ffi.errno(0)
  local ok, code
  ok, err, code = f:write(text)
  local closed, cerr, ccode = f:close()
  if ok and not closed then ok, err, code = nil, cerr, ccode end
  if not ok and (code or 0) == 0 then err = "no space left on the card" end
  if ok and ready then ok, err = ready() end
  if not ok then
    os.remove(tmp)
    return nil, err
  end
  return M.replace(tmp, path)
end

---------------------------------------------------------------------------
-- Writing values as Lua

local Keywords = {}
for w in ([[and break do else elseif end false for function if in local
            nil not or repeat return then true until while goto]]):gmatch("%a+") do
  Keywords[w] = true
end

local function key_text(k)
  if type(k) == "string" and k:match("^[%a_][%w_]*$") and not Keywords[k] then
    return k
  end
  return "[" .. M.value_text(k) .. "]"
end

-- A number, string or boolean as Lua source
function M.value_text(v)
  local t = type(v)
  if t == "number" then
    if v ~= v then return "0/0" end
    if v == math.huge then return "math.huge" end
    if v == -math.huge then return "-math.huge" end
    return util.number_text(v)
  elseif t == "string" then
    local s = ("%q"):format(v):gsub("\\\n", "\\n")
    return s
  elseif t == "boolean" or t == "nil" then
    return tostring(v)
  end
  error("cannot write a " .. t, 0)
end

local function sorted_keys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then return ta < tb end
    if ta == "number" or ta == "string" then return a < b end
    return tostring(a) < tostring(b)
  end)
  return keys
end

-- A value (tables nested, no cycles; functions are an error) as Lua source.
-- Keys in order: the array part first, then the others sorted.
function M.serialize(v, indent, seen)
  if type(v) ~= "table" then return M.value_text(v) end
  indent = indent or ""
  seen = seen or {}
  if seen[v] then error("a table that contains itself", 0) end
  seen[v] = true
  local inner = indent .. "  "
  local out = {}
  local n = #v
  for i = 1, n do
    out[#out + 1] = inner .. M.serialize(v[i], inner, seen) .. ","
  end
  for _, k in ipairs(sorted_keys(v)) do
    local array = type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)
    if not array then
      out[#out + 1] = inner .. key_text(k) .. " = " .. M.serialize(v[k], inner, seen) .. ","
    end
  end
  seen[v] = nil
  if #out == 0 then return "{}" end
  return "{\n" .. table.concat(out, "\n") .. "\n" .. indent .. "}"
end

M.key_text = key_text

return M
