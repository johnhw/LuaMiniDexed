-- wavfont.lua (the core sampler): WAV files as a soundfont, so that the sampler plays them as it plays any other. Lua reads
-- each file's head and writes the soundfont's tables; the C++ reads the samples, in steps (font.h, New).
--
--   wavfont.zones(files, heads) which keys each plays (heads: wavhead.lua's): { lo, hi, root, drum, group } for each. One file has them all, and
--                               sounds as it is at its own key, else at middle C. Several are an instrument, if each names
--                               its key ("Cello C#2.wav", or in the file itself), and share the keys out; else a drum
--                               kit, a key each from C1 up, as they are listed
--   wavfont.image(zones, heads, reversed)   the soundfont without its samples, where they would be and how many
--                               bytes; and each file's place among them: { left, right (nil: mono) }
--   wavfont.job(n, files, reversed)  -> step(bytes): font n (native.md_font_new) made of them, a little in each call: how much
--                               is done, 0 to 1; or nil, why, and whether it is memory that is missing
--
-- And for what makes its zones itself (sfz.lua):
--   wavfont.gen(number, value)  a generator of a zone
--   wavfont.place(heads)        each file's place among the samples, and how many samples they are
--   wavfont.tables(regions, count)   the image of zones that are ready: { lo, hi, from, to, first, last (its loop), rate, root, cents, gens }
--   wavfont.run(n, plan)        -> step, as job. plan(pause) gives: paths, heads, places, image, hole_at, hole; or nil and why. It calls
--                               pause(part) every few ms, and is gone on with in the next step

local wavhead = require "wavhead"

local M = {}

M.FirstDrum = 36        -- C1
M.MostFiles = 128
local After = 46        -- zeros after each sample, by the format

local function le(n, bytes)
  n = math.floor(n) % 256 ^ bytes
  local t = {}
  for i = 1, bytes do t[i], n = string.char(n % 256), math.floor(n / 256) end
  return table.concat(t)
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

M.gen = gen

function M.place(heads)
  local places, at = {}, 0
  for i, w in ipairs(heads) do
    places[i] = { left = at }
    at = at + w.frames + After
    if w.channels > 1 then
      places[i].right = at
      at = at + w.frames + After
    end
  end
  return places, at
end

function M.tables(regions, count)
  local ibag, igen, shdr, gens = {}, {}, {}, 0
  for i, r in ipairs(regions) do
    shdr[i] = name20("s" .. i - 1) .. le(r.from, 4) .. le(r.to, 4) .. le(r.first, 4) .. le(r.last, 4)
      .. le(r.rate, 4) .. string.char(r.root) .. le(r.cents, 1) .. le(0, 2) .. le(1, 2)
    igen[i] = le(Range, 2) .. string.char(r.lo, r.hi) .. r.gens .. gen(Sample, i - 1)
    ibag[i] = le(gens, 2) .. le(0, 2)
    gens = gens + #igen[i] / 4
  end
  if gens > 65535 then return nil, "it has too many regions" end         -- (the format counts them in 16 bits)
  local none = ("\0"):rep(10)
  local phdr = name20 "WAV" .. ("\0"):rep(18) .. name20 "EOP" .. le(0, 4) .. le(1, 2) .. ("\0"):rep(12)
  local pdta = "pdta" .. chunk("phdr", phdr) .. chunk("pbag", le(0, 4) .. le(1, 4)) .. chunk("pmod", none)
    .. chunk("pgen", gen(Instrument, 0) .. le(0, 4)) .. chunk("inst", name20 "WAV" .. le(0, 2) .. name20 "EOI" .. le(#regions, 2))
    .. chunk("ibag", table.concat(ibag) .. le(gens, 2) .. le(0, 2)) .. chunk("imod", none)
    .. chunk("igen", table.concat(igen) .. le(0, 4)) .. chunk("shdr", table.concat(shdr) .. name20 "EOS" .. ("\0"):rep(26))
  local info = chunk("LIST", "INFO" .. chunk("ifil", le(2, 2) .. le(1, 2)))
  local hole = count * 2
  local after = chunk("LIST", pdta)
  local front = "sfbk" .. info .. "LIST" .. le(hole + 12, 4) .. "sdta" .. "smpl" .. le(hole, 4)
  local image = "RIFF" .. le(#front + hole + #after, 4) .. front .. after
  return image, 8 + #front, hole
end

function M.image(zones, heads, reversed)
  local places, count = M.place(heads)
  local regions = {}
  for i, w in ipairs(heads) do
    local z = zones[i]
    local first, last = 0, 0
    if w.loop and not z.drum then
      first, last = w.loop.first, w.loop.last + 1         -- (the format's is the first after it)
      if reversed then first, last = w.frames - last, w.frames - first end
    end
    for _, side in ipairs { "left", "right" } do
      local at = places[i][side]
      if at then
        local t = {}
        if places[i].right then t[#t + 1] = gen(Pan, side == "left" and -500 or 500) end
        -- (a drum sounds to its end, whenever its key goes up; what has a pitch stops in 50 ms)
        t[#t + 1] = gen(Release, timecents(z.drum and 100 or 0.05))
        if last > first then t[#t + 1] = gen(Loop, 1) end
        if z.drum then t[#t + 1] = gen(Scale, 0) end
        if (z.group or 0) > 0 then t[#t + 1] = gen(Group, z.group) end
        regions[#regions + 1] = { lo = z.lo, hi = z.hi, from = at, to = at + w.frames, first = at + first, last = at + last,
          rate = w.rate, root = z.root, cents = z.drum and 0 or w.cents or 0, gens = table.concat(t) }
      end
    end
  end
  local image, hole_at, hole = M.tables(regions, count)
  return image, hole_at, hole, places
end

function M.run(n, plan)
  local native, result = require "native", require("prepare").result
  local function go(bytes)
    local function pause(part) bytes = coroutine.yield(part * 0.05) end
    local paths, heads, places, image, hole_at, hole = plan(pause)
    if not paths then return nil, heads end
    local all = 0
    for _, w in ipairs(heads) do all = all + (w.frames + After) * math.min(w.channels, 2) * 2 end
    if all > 2 ^ 31 then return nil, "there is no memory for it", true end
    local got, why, memory = result(native.md_font_image(n, image, #image, hole_at, hole), native.md_font_error)
    if not got then return nil, why, memory end
    local done = 0
    for i, w in ipairs(heads) do
      got, why = result(native.md_font_part(n, paths[i], w.at, w.frames, w.format, w.channels, places[i].left,
        places[i].right or -1, paths.reversed and 1 or 0), native.md_font_error)
      local part = (w.frames + After) * math.min(w.channels, 2) * 2 / all
      if got then
        repeat
          bytes = coroutine.yield(0.05 + done * 0.94)
          got, why = result(native.md_font_step(n, bytes), native.md_font_error)
        until not got or got >= 1
      end
      if not got then return nil, (#paths > 1 and paths[i]:match("[^/]*$") .. ": " or "") .. why end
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

function M.job(n, files, reversed)
  return M.run(n, function(pause)
    local heads, kept = {}, { reversed = reversed }
    for i, path in ipairs(files) do             -- (a file's head takes a few ms)
      local w, why = wavhead.read(path)
      if w then heads[#heads + 1], kept[#kept + 1] = w, path
      elseif #files == 1 then return nil, why
      else require("fault").warn("Samples", ("%s: %s"):format(path, why)) end
      pause(i / #files)
    end
    if #kept == 0 then return nil, "no file in it can be played" end
    local image, hole_at, hole, places = M.image(M.zones(kept, heads), heads, reversed)
    if not image then return nil, hole_at end
    return kept, heads, places, image, hole_at, hole
  end)
end

return M
