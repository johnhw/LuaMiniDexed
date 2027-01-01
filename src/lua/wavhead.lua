-- wavhead.lua: what a WAV file says of itself, for the synths that read samples. The samples are C++'s (audio/wavsamples.h).
--
--   wavhead.read(path)   { at, frames, rate, format (the bytes of a sample, 5 for a float), channels, root (its key, if it
--                        has one), cents, loop = { first, last } }; or nil and why

local M = {}

local function u16(s, at) return s:byte(at) + s:byte(at + 1) * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

function M.read(path)
  local f, why = io.open(path, "rb")
  if not f then return nil, why:find "No such" and "it is not on the card" or why end
  local function read()
    local size = f:seek "end"
    f:seek("set", 0)
    local riff = f:read(12) or ""
    if #riff < 12 or riff:sub(1, 4) ~= "RIFF" or riff:sub(9, 12) ~= "WAVE" then return nil, "it is no WAV file" end
    local w, at = {}, 12
    for _ = 1, 64 do            -- (where it is only zeros, its chunks would have no end)
      f:seek("set", at)
      local chunk = f:read(8)
      if not chunk or #chunk < 8 then break end
      local id, bytes = chunk:sub(1, 4), u32(chunk, 5)
      if id == "fmt " and not w.format then
        local s = f:read(math.min(bytes, 40)) or ""
        if #s < 16 then break end
        local kind, bits = u16(s, 1), u16(s, 15)
        if kind == 0xFFFE and #s >= 26 then kind = u16(s, 25) end       -- (extensible: what it is comes after)
        w.channels, w.rate = u16(s, 3), u32(s, 5)
        if kind == 1 and (bits == 8 or bits == 16 or bits == 24 or bits == 32) then w.format = bits / 8
        elseif kind == 3 and bits == 32 then w.format = 5
        else return nil, "its samples are of a kind that is not read" end
        if w.channels < 1 or w.channels > 64 or w.rate < 1000 or w.rate > 384000 then return nil, "it is damaged" end
      elseif id == "data" and not w.at then
        w.at, w.bytes = at + 8, math.min(bytes, size - at - 8)          -- (one cut short has what there is)
      elseif id == "smpl" and not w.smpl then
        w.smpl = f:read(math.min(bytes, 60)) or ""
      end
      at = at + 8 + bytes + bytes % 2
    end
    if not w.format or not w.at then return nil, "a part of it is missing" end
    w.frames = math.floor(w.bytes / (w.channels * (w.format == 5 and 4 or w.format)))
    if w.frames < 8 then return nil, "there is nothing in it" end
    local s = w.smpl
    if s and #s >= 36 then
      local key, count = u32(s, 13), u32(s, 29)
      if key > 0 and key < 128 then w.root, w.cents = key, math.floor(u32(s, 17) / 2 ^ 32 * 100 + 0.5) end
      if count > 0 and #s >= 60 then
        local first, last = u32(s, 45), u32(s, 49)
        if first < last and last < w.frames and last - first >= 8 then w.loop = { first = first, last = last } end
      end
    end
    return w
  end
  local w, err = read()
  f:close()
  return w, err
end

return M
