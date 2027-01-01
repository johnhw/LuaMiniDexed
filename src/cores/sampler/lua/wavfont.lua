-- wavfont.lua (the core sampler): WAV files as a soundfont, so that the sampler plays them as it plays any other. Lua reads
-- each file's head and writes the soundfont's tables; the C++ reads the samples, in steps (font.h, New).
--
--   wavfont.head(path)          what a WAV file says of itself: { at, frames, rate, format (the bytes of a sample, 5 for a
--                               float), channels, root (its key, if it has one), cents, loop = { first, last } }; or nil and why
--   wavfont.zones(files, heads) which keys each plays: { lo, hi, root, drum, group } for each. One file has them all, and
--                               sounds as it is at its own key, else at middle C. Several are an instrument, if each names
--                               its key ("Cello C#2.wav", or in the file itself), and share the keys out; else a drum
--                               kit, a key each from C1 up, as they are listed
--   wavfont.image(zones, heads, reversed)   the soundfont without its samples, where they would be and how many
--                               bytes; and each file's place among them: { left, right (nil: mono) }
--   wavfont.job(n, files, reversed)  -> step(bytes): font n (native.md_font_new) made of them, a little in each call: how much
--                               is done, 0 to 1; or nil, why, and whether it is memory that is missing

local M = {}

M.FirstDrum = 36        -- C1
M.MostFiles = 128
local After = 46        -- zeros after each sample, by the format

local function u16(s, at) return s:byte(at) + s:byte(at + 1) * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end
local function le(n, bytes)
  n = math.floor(n) % 256 ^ bytes
  local t = {}
  for i = 1, bytes do t[i], n = string.char(n % 256), math.floor(n / 256) end
  return table.concat(t)
end

function M.head(path)
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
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

-- The key that a file's name ends with, as the menus name keys (C3 is middle C): "Cello_C#2.wav", "pad eb3.WAV"
local Steps = { c = 0, d = 2, e = 4, f = 5, g = 7, a = 9, b = 11 }
local function named(path)
  local before, letter, sharp, octave = path:gsub("%.%w+$", ""):match("^(.-)([A-Ga-g])([#bs]?)(%-?%d)$")
  if not letter or before:match("%a$") then return nil end
  local key = (octave + 2) * 12 + Steps[letter:lower()] + (sharp == "" and 0 or sharp == "b" and -1 or 1)
  return key >= 0 and key < 128 and key or nil
end

-- (an open hi-hat is ended by a closed one)
local function is_hat(path)
  local name = path:match("[^/]*$"):lower()
  return name:find("hi?[ _-]?hat") ~= nil or name:find("%f[%a]hats?%f[%A]") ~= nil or name:find("%f[%a][hco]hh?%f[%A]") ~= nil
end

function M.zones(files, heads)
  local zones = {}
  if #files == 1 then return { { lo = 0, hi = 127, root = heads[1].root or 60 } } end
  for _, by in ipairs { function(i) return named(files[i]) end, function(i) return heads[i].root end } do
    local all, roots = true, {}
    for i = 1, #files do
      local key = by(i)
      if not key or roots[key] then all = false break end
      roots[key], roots[#roots + 128] = i, key
    end
    if all then
      local order = {}
      for key = 0, 127 do if roots[key] then order[#order + 1] = key end end
      for n, key in ipairs(order) do            -- (each to half way to the next)
        local i = roots[key]
        zones[i] = { root = key, lo = n == 1 and 0 or zones[roots[order[n - 1]]].hi + 1,
          hi = n == #order and 127 or math.floor((key + order[n + 1]) / 2) }
      end
      return zones
    end
  end
  local first = math.max(0, math.min(M.FirstDrum, 128 - #files))
  for i, path in ipairs(files) do
    local key = first + i - 1
    zones[i] = { lo = key, hi = key, root = key, drum = true, group = is_hat(path) and 1 or 0 }
  end
  return zones
end

local function chunk(name, data) return name .. le(#data, 4) .. data .. (#data % 2 == 1 and "\0" or "") end
local function name20(s) return (s:sub(1, 19) .. ("\0"):rep(20)):sub(1, 20) end
local function gen(number, value) return le(number, 2) .. le(value, 2) end      -- (le: one below 0 too)
local Range, Pan, Release, Loop, Scale, Group, Sample, Instrument = 43, 17, 38, 54, 56, 57, 53, 41
local function timecents(seconds) return math.floor(1200 * math.log(seconds) / math.log(2)) end

function M.image(zones, heads, reversed)
  local at, places = 0, {}
  local ibag, igen, shdr, gens, bags, samples = {}, {}, {}, 0, 0, 0
  for i, w in ipairs(heads) do
    local z, place = zones[i], {}
    places[i] = place
    local stereo = w.channels > 1
    local first, last = 0, 0
    if w.loop and not z.drum then
      first, last = w.loop.first, w.loop.last + 1         -- (the format's is the first after it)
      if reversed then first, last = w.frames - last, w.frames - first end
    end
    for side = 1, stereo and 2 or 1 do
      place[side == 1 and "left" or "right"] = at
      shdr[#shdr + 1] = name20("s" .. samples) .. le(at, 4) .. le(at + w.frames, 4) .. le(at + first, 4) .. le(at + last, 4)
        .. le(w.rate, 4) .. string.char(z.root) .. le(z.drum and 0 or w.cents or 0, 1) .. le(0, 2) .. le(1, 2)
      local t = { le(Range, 2) .. string.char(z.lo, z.hi) }
      if stereo then t[#t + 1] = gen(Pan, side == 1 and -500 or 500) end
      -- (a drum sounds to its end, whenever its key goes up; what has a pitch stops in 50 ms)
      t[#t + 1] = gen(Release, timecents(z.drum and 100 or 0.05))
      if last > first then t[#t + 1] = gen(Loop, 1) end
      if z.drum then t[#t + 1] = gen(Scale, 0) end
      if (z.group or 0) > 0 then t[#t + 1] = gen(Group, z.group) end
      t[#t + 1] = gen(Sample, samples)
      igen[#igen + 1], ibag[#ibag + 1] = table.concat(t), le(gens, 2) .. le(0, 2)
      gens, bags, samples = gens + #t, bags + 1, samples + 1
      at = at + w.frames + After
    end
  end
  local none = ("\0"):rep(10)
  local phdr = name20 "WAV" .. ("\0"):rep(18) .. name20 "EOP" .. le(0, 4) .. le(1, 2) .. ("\0"):rep(12)
  local pdta = "pdta" .. chunk("phdr", phdr) .. chunk("pbag", le(0, 4) .. le(1, 4)) .. chunk("pmod", none)
    .. chunk("pgen", gen(Instrument, 0) .. le(0, 4)) .. chunk("inst", name20 "WAV" .. le(0, 2) .. name20 "EOI" .. le(bags, 2))
    .. chunk("ibag", table.concat(ibag) .. le(gens, 2) .. le(0, 2)) .. chunk("imod", none)
    .. chunk("igen", table.concat(igen) .. le(0, 4)) .. chunk("shdr", table.concat(shdr) .. name20 "EOS" .. ("\0"):rep(26))
  local info = chunk("LIST", "INFO" .. chunk("ifil", le(2, 2) .. le(1, 2)))
  local hole = at * 2
  local after = chunk("LIST", pdta)
  local front = "sfbk" .. info .. "LIST" .. le(hole + 12, 4) .. "sdta" .. "smpl" .. le(hole, 4)
  local image = "RIFF" .. le(#front + hole + #after, 4) .. front .. after
  return image, 8 + #front, hole, places
end

function M.job(n, files, reversed)
  local native, result = require "native", require("prepare").result
  local function go(bytes)
    local heads, kept = {}, {}
    for i, path in ipairs(files) do             -- (a file's head takes a few ms)
      local w, why = M.head(path)
      if w then heads[#heads + 1], kept[#kept + 1] = w, path
      elseif #files == 1 then return nil, why
      else require("fault").warn("Samples", ("%s: %s"):format(path, why)) end
      bytes = coroutine.yield(i / #files * 0.05)
    end
    if #kept == 0 then return nil, "no file in it can be played" end
    local all = 0
    for _, w in ipairs(heads) do all = all + (w.frames + After) * math.min(w.channels, 2) * 2 end
    if all > 2 ^ 31 then return nil, "there is no memory for it", true end
    local image, hole_at, hole, places = M.image(M.zones(kept, heads), heads, reversed)
    local got, why, memory = result(native.md_font_image(n, image, #image, hole_at, hole), native.md_font_error)
    if not got then return nil, why, memory end
    local done = 0
    for i, w in ipairs(heads) do
      got, why = result(native.md_font_part(n, kept[i], w.at, w.frames, w.format, w.channels, places[i].left,
        places[i].right or -1, reversed and 1 or 0), native.md_font_error)
      local part = (w.frames + After) * math.min(w.channels, 2) * 2 / all
      if got then
        repeat
          bytes = coroutine.yield(0.05 + done * 0.94)
          got, why = result(native.md_font_step(n, bytes), native.md_font_error)
        until not got or got >= 1
      end
      if not got then return nil, (#files > 1 and kept[i]:match("[^/]*$") .. ": " or "") .. why end
      done = done + part
    end
    return result(native.md_font_made(n), native.md_font_error)
  end
  local co = coroutine.create(go)
  return function(bytes)
    local ok, a, b, c = coroutine.resume(co, bytes)
    if not ok then error(a, 0) end
    return a, b, c
  end
end

return M
