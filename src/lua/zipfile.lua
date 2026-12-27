-- zipfile.lua: a zip archive on the card, its files listed and read where they are:
-- nothing is unpacked to the card.
--
--   zipfile.list(path [, pause])  its files, in its own order: { { name = "folder/a.syx",
--                       size, packed (its bytes in the archive), method, at }, ... }; or nil
--                       and why. pause: called every so often (M.Piece bytes read, M.Some
--                       files), for a coroutine to yield in
--   zipfile.read(path, entry [, pause])   what one of them holds, or nil and why
--
-- Left out of the list: folders, what is encrypted, packed in another way than zip's own
-- (deflate; or not packed), or larger than M.MaxSize; and archives over 4 GB (zip64).

local ffi = require "ffi"
local native = require "native"

local M = {}

M.MaxSize = 1024 * 1024         -- the largest file read out of one
M.MaxDirectory = 16 * 1024 * 1024       -- the largest list of files read
M.Piece = 8192                  -- bytes read at once
M.Some = 100                    -- files listed at once

local EndSize, HeadSize, LocalSize = 22, 46, 30         -- the records' fixed parts
local MaxComment = 65535
local Stored, Deflated = 0, 8

local function u16(s, at) local a, b = s:byte(at, at + 1) return a + b * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

-- n bytes from at (from 0), or nil and why
local function read_at(f, at, n, pause)
  local ok, why = f:seek("set", at)
  if not ok then return nil, why end
  local parts = {}
  for from = 0, n - 1, M.Piece do
    local want = math.min(M.Piece, n - from)
    local data
    data, why = f:read(want)
    if not data or #data < want then return nil, why or "cut short" end
    if from == 0 and want == n then return data end
    parts[#parts + 1] = data
    if pause then pause() end
  end
  return table.concat(parts)
end

-- Where the list of files is: how many, its size and its place. It is said at the end, before
-- a comment that is seldom there
local function find_list(f)
  local size, why = f:seek("end")
  if not size then return nil, why end
  for _, back in ipairs { EndSize, EndSize + MaxComment } do
    local n = math.min(back, size)
    local tail
    tail, why = read_at(f, size - n, n)
    if not tail then return nil, why end
    for i = n - EndSize + 1, 1, -1 do
      if tail:byte(i) == 0x50 and tail:sub(i, i + 3) == "PK\5\6"
         and i - 1 + EndSize + u16(tail, i + 20) == n then      -- (its comment to the end: not a like one in it)
        local count, bytes, at = u16(tail, i + 10), u32(tail, i + 12), u32(tail, i + 16)
        if at + bytes <= size and bytes <= M.MaxDirectory then return count, bytes, at end
        return nil, "too large, or damaged"
      end
    end
  end
  return nil, "no zip archive, or cut short"
end

function M.list(path, pause)
  pause = pause or function() end
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local function list()
    pause()
    local count, bytes, at = find_list(f)
    if not count then return nil, bytes end
    pause()
    local dir, err = read_at(f, at, bytes, pause)
    if not dir then return nil, err end
    local files, p = {}, 1
    for i = 1, count do
      if p + HeadSize - 1 > #dir or dir:sub(p, p + 3) ~= "PK\1\2" then return nil, "its list of files is damaged" end
      local flags, method = u16(dir, p + 8), u16(dir, p + 10)
      local packed, size = u32(dir, p + 20), u32(dir, p + 24)
      local n = u16(dir, p + 28)
      local name = dir:sub(p + HeadSize, p + HeadSize + n - 1)
      if flags % 2 == 0 and (method == Deflated or method == Stored and packed == size) and size <= M.MaxSize
         and packed <= 2 * M.MaxSize and name:sub(-1) ~= "/" then
        files[#files + 1] = { name = name, size = size, packed = packed, method = method, at = u32(dir, p + 42) }
      end
      p = p + HeadSize + n + u16(dir, p + 30) + u16(dir, p + 32)
      if i % M.Some == 0 then pause() end
    end
    return files
  end
  local files, err = list()
  f:close()
  if not files then return nil, err or "cannot be read" end
  return files
end

local out, room = nil, 0        -- (what is unpacked, kept for the next)

function M.read(path, entry, pause)
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local data
  local head
  head, why = read_at(f, entry.at, LocalSize)
  if head and head:sub(1, 4) ~= "PK\3\4" then head, why = nil, "damaged, or another archive now" end
  if head then          -- (its name and more come again here, not always as long as in the list)
    data, why = read_at(f, entry.at + LocalSize + u16(head, 27) + u16(head, 29), entry.packed, pause)
  end
  f:close()
  if not data then return nil, why end
  if pause then pause() end
  if entry.method == Stored then return data end
  if room < entry.size then
    out, room = ffi.new("uint8_t[?]", entry.size), entry.size
  end
  if native.md_inflate(out, entry.size, data, #data) ~= entry.size then return nil, "damaged" end
  return ffi.string(out, entry.size)
end

return M
