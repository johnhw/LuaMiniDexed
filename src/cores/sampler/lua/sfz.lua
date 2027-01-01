-- sfz.lua (the core sampler): SFZ files, a text that says which WAV file each key and velocity plays. Lua reads it and writes
-- the tables of a soundfont of them (wavfont.lua), so that the sampler plays it as it plays any other.
--
--   sfz.regions(path, pause)    -> what the file asks for: its regions, each a table of all its opcodes ({ sample = "SD:/...", lokey = 36 }), and
--                               the values its controllers have; or nil and why
--   sfz.zones(regions, controls, heads, places)   the zones for wavfont.tables; heads, places: of each path
--   sfz.job(n, path)            -> step(bytes), as wavfont.job: font n made of the file. What it asks for and does not get is said
--                               once, in Problems
--
-- What is in it and what is not: this core's README.md. The format's words: https://sfzformat.com

local wavhead, wavfont = require "wavhead", require "wavfont"
local gen = wavfont.gen

local M = {}

M.MostBytes = 4 * 1024 * 1024   -- of text, with what it includes
M.MostIncludes = 256

-- Other names of the same
local Same = { loopmode = "loop_mode", loopstart = "loop_start", loopend = "loop_end", offby = "off_by", pitch = "tune",
  filtype = "fil_type", ampeg_attack_time = "ampeg_attack", bend_up = "bendup", bend_down = "benddown" }
-- Those that are played; and those that change nothing here that is heard, or only name things
local Played, Quiet = {}, {}
for name in ([[sample key lokey hikey lovel hivel pitch_keycenter pitch_keytrack tune transpose volume group_volume master_volume
  global_volume amplitude pan loop_mode loop_start loop_end offset end group off_by seq_length seq_position lorand hirand trigger
  amp_veltrack ampeg_delay ampeg_attack ampeg_hold ampeg_decay ampeg_sustain ampeg_release cutoff resonance fil_type
  fileg_delay fileg_attack fileg_hold fileg_decay fileg_sustain fileg_release fileg_depth
  xfin_lovel xfin_hivel xfout_lovel xfout_hivel xfin_lokey xfin_hikey xfout_lokey xfout_hikey
  sw_last sw_lolast sw_hilast sw_default sw_down sw_previous]]):gmatch "%S+" do Played[name] = true end
for name in ([[sw_lokey sw_hikey sw_up sw_label sw_vel lochan hichan lobend hibend lochanaft hichanaft lopolyaft hipolyaft bendup benddown
  off_mode off_time polyphony note_polyphony note_selfmask rt_dead rt_decay region_label group_label master_label global_label
  ampeg_start direction volume_label output count loop_count]]):gmatch "%S+" do Quiet[name] = true end

local Steps = { c = 0, d = 2, e = 4, f = 5, g = 7, a = 9, b = 11 }
local function key_of(text)     -- (c4 is middle C, 60, in this format)
  local letter, sharp, octave = text:match "^([A-Ga-g])([#b]?)(%-?%d+)$"
  if not letter then return tonumber(text) end
  return (octave + 1) * 12 + Steps[letter:lower()] + (sharp == "#" and 1 or sharp == "b" and -1 or 0)
end
local Keys = {}
for name in ([[key lokey hikey pitch_keycenter sw_last sw_lolast sw_hilast sw_default sw_down xfin_lokey xfin_hikey xfout_lokey
  xfout_hikey]]):gmatch "%S+" do Keys[name] = true end
local Texts = { sample = true, loop_mode = true, trigger = true, fil_type = true }

-- A path as the card has it: one kind of slash, no "..", which not every file system follows
local function plain(path)
  local out = {}
  for part in path:gsub("\\", "/"):gmatch "[^/]+" do
    if part == ".." and #out > 1 then out[#out] = nil
    elseif part ~= "." and part ~= ".." then out[#out + 1] = part end
  end
  return (path:sub(1, 1) == "/" and "/" or "") .. table.concat(out, "/")
end

local function copy(...)
  local t = {}
  for _, from in ipairs { ... } do for k, v in pairs(from) do t[k] = v end end
  return t
end

function M.regions(path, pause)
  local folder = path:match "^(.*/)" or ""
  local defines, regions = {}, {}
  local control = { default_path = "", note_offset = 0, octave_offset = 0 }
  local controls = { [7] = 100, [10] = 64, [11] = 127 }         -- (as a player starts)
  local Order = { global = 1, master = 2, group = 3, region = 4 }
  local levels = { {}, {}, {} }         -- what <global>, <master> and <group> pass down
  local into, header = {}, nil
  local bytes, files, lines = 0, 0, 0

  local function begin(name)
    header = name
    local level = Order[name]
    into = {}
    if level == 4 then
      into = copy(levels[1], levels[2], levels[3])
      regions[#regions + 1] = into
    elseif level then
      for i = level, 3 do levels[i] = {} end
      into = levels[level]
    end
  end

  local function opcode(name, value)
    name = Same[name] or name
    if header == "control" then
      local cc = name:match "^set_cc(%d+)$"
      if cc then controls[tonumber(cc)] = tonumber(value)
      elseif name == "default_path" then control.default_path = value
      elseif control[name] then control[name] = tonumber(value) or 0 end
      return
    end
    if not Order[header] then return end
    if name == "sample" and value == "" then into.sample = nil return end
    if name == "sample" then
      into.sample = value:sub(1, 1) == "*" and value or plain(folder .. control.default_path .. value)
      return
    elseif Texts[name] then into[name] = value:lower() return end
    if name == "pitch_keycenter" and value:lower() == "sample" then
      into[name] = false                -- (the file's own, whatever a level above says)
      return
    end
    local v = Keys[name] and key_of(value) or tonumber(value)
    if not v then return end
    if Keys[name] and v >= 0 then v = v + control.note_offset + 12 * control.octave_offset end
    if name == "key" then into.lokey, into.hikey, into.pitch_keycenter = v, v, v
    else into[name] = v end
  end

  local read
  local comment = false
  local function line_of(text, depth)
    if comment then
      local stop = select(2, text:find("*/", 1, true))
      if not stop then return true end
      comment, text = false, text:sub(stop + 1)
    end
    text = text:gsub("/%*.-%*/", " "):gsub("//.*", "")
    text = text:gsub("%s+", " ")        -- (what follows takes the square of a run of spaces)
    local open = text:find("/*", 1, true)
    if open then comment, text = true, text:sub(1, open - 1) end
    local name, value = text:match "^%s*#define%s+%$([%w_]+)%s+(%S+)"
    if name then defines[name] = value return true end
    local other = text:match '^%s*#include%s+"([^"]+)"'
    if other then return read(plain(folder .. other), depth + 1) end
    if text:find("$", 1, true) then
      text = text:gsub("%$([%w_]+)", function(word)             -- ($KEYS may be $KEY and an S)
        for n = #word, 1, -1 do
          local v = defines[word:sub(1, n)]
          if v then return v .. word:sub(n + 1) end
        end
      end)
    end
    local at = 1
    while true do
      at = text:find("%S", at)
      if not at then return true end
      local head, past = text:match("^<(%w+)>()", at)
      local key, from = text:match("^([%w_]+)=()", at)
      if head then
        begin(head:lower())
        at = past
      elseif key then           -- (a value may have spaces in it: to the next word with a = after it)
        local stop = math.min(text:find("%s+[%w_]+=", from) or #text + 1, text:find("%s*<%w+>", from) or #text + 1)
        opcode(key, (text:sub(from, stop - 1):gsub("%s+$", "")))
        at = stop
      else
        at = text:find("[%s<]", at + 1)
        if not at then return true end
      end
    end
  end

  function read(name, depth)
    files = files + 1
    if depth > 8 or files > M.MostIncludes then return nil, "it includes too much" end
    local f, why = io.open(name, "rb")
    if not f then return nil, why end
    bytes = bytes + f:seek "end"
    f:seek("set", 0)
    if bytes > M.MostBytes then f:close() return nil, "it is too long" end
    local text = f:read "*a" or ""
    f:close()
    for line in text:gmatch "[^\r\n]+" do
      local ok, err = line_of(line, depth)
      if not ok then return nil, err end
      lines = lines + 1
      if lines % 100 == 0 and pause then pause(0.1) end
    end
    return true
  end
  local ok, why = read(path, 0)
  if not ok then return nil, why end
  if #regions == 0 then return nil, "it has no regions" end
  return regions, controls
end

-- Whether a region plays at all: what chooses it has to be as it is at rest, as nothing here moves that; or nil and what it is
local function chosen(r, controls, switch)
  if r.trigger and r.trigger ~= "attack" and r.trigger ~= "first" then return nil, "trigger=" .. r.trigger end
  if (r["end"] or 0) < 0 or (r.lokey or 0) > (r.hikey or 127) or (r.lovel or 0) > (r.hivel or 127) then return nil end
  for name, v in pairs(r) do
    local which, n = name:match "^(%a*_?%a+)cc(%d+)$"
    if which then
      local now = controls[tonumber(n)] or 0
      if which:find "^on_" or which:find "^start_" then return nil, name end
      if which == "lo" and now < v or which == "hi" and now > v then return nil, name end
    end
  end
  if r.sw_down or r.sw_previous then return nil, r.sw_down and "sw_down" or "sw_previous" end
  local low, high = r.sw_last or r.sw_lolast, r.sw_last or r.sw_hilast
  if low and switch and (switch < low or switch > (high or low)) then return nil, "sw_last" end
  return true
end

-- A crossfade between two layers is a change from one to the other in its middle
local function faded(r, what, low, high)
  low, high = r["lo" .. what] or low, r["hi" .. what] or high
  local function middle(name)
    local a, b = r[name .. "_lo" .. what], r[name .. "_hi" .. what]
    return a and b and math.floor((a + b) / 2)
  end
  local from, to = middle "xfin", middle "xfout"
  return math.max(low, from and from > 0 and from + 1 or low), math.min(high, to or high)
end

local function limit(v, low, high) return math.max(low, math.min(high, v)) end
local function whole(v) return math.floor(v + 0.5) end
local function timecents(seconds) return seconds <= 0.001 and -12000 or whole(limit(1200 * math.log(seconds) / math.log(2), -12000, 8000)) end
local function decibels(gain) return gain <= 0 and -144 or 20 * math.log(gain) / math.log(10) end

-- The generators (the soundfont's numbers; from 200 on TinySoundFont has them of us: patches/tsf-sfz.diff)
local Velocities, Pan, Loop, Coarse, Fine, Scale, Group, Cutoff, Resonance = 44, 17, 54, 51, 52, 56, 57, 8, 9
local Turn, Chance, OffBy, Gain, VelocityLess = 200, 201, 202, 203, 204
local FilterDepth, Parts = 11, { "delay", "attack", "hold", "decay", "sustain", "release" }

local function pair(number, low, high) return gen(number, low + 256 * high) end
local function envelope(t, r, name, first, sustain)
  for i, part in ipairs(Parts) do
    local v = r[name .. part]
    if v then t[#t + 1] = gen(first + i - 1, part == "sustain" and sustain(limit(v, 0, 100) / 100) or timecents(v)) end
  end
end

function M.zones(regions, controls, heads, places, pause)
  local zones, left_out, groups, count = {}, {}, { [0] = 0 }, 0
  local function group(n)       -- (they may be any number: here 1, 2, 3)
    if not groups[n] then count = count + 1 groups[n] = count end
    return groups[n]
  end
  local switch = nil            -- the key switch that is on: as the file starts, else its first
  for _, r in ipairs(regions) do switch = switch or r.sw_default end
  for _, r in ipairs(regions) do switch = switch or r.sw_last or r.sw_lolast end

  for i, r in ipairs(regions) do
    if pause and i % 50 == 0 then pause(0.9 + 0.1 * i / #regions) end
    for name in pairs(r) do
      if not Played[name] and not Quiet[name] and not name:find "^[lh][oi]cc%d+$" then left_out[name:gsub("%d+", "N")] = true end
    end
    local plays, why = chosen(r, controls, switch)
    if why then left_out[why:gsub("%d+", "N")] = true end
    local w, place = heads[r.sample], places[r.sample]
    if r.sample and r.sample:sub(1, 1) == "*" and r.sample ~= "*silence" then left_out["sample=" .. r.sample] = true end
    local lo, hi = faded(r, "key", 0, 127)
    local low, high = faded(r, "vel", 1, 127)
    lo, hi, low, high = whole(limit(lo, 0, 127)), whole(limit(hi, 0, 127)), whole(limit(low, 0, 127)), whole(limit(high, 0, 127))
    if plays and w and lo <= hi and low <= high then
      local t = {}
      if low > 1 or high < 127 then t[1] = pair(Velocities, low, high) end
      if (r.seq_length or 1) > 1 then
        local length = whole(limit(r.seq_length, 2, 100))
        t[#t + 1] = pair(Turn, length, whole(limit(r.seq_position or 1, 1, length)))
      end
      if r.lorand or r.hirand then
        t[#t + 1] = pair(Chance, whole(limit(r.lorand or 0, 0, 1) * 255), whole(limit(r.hirand or 1, 0, 1) * 255))
      end
      if r.group or r.off_by then
        t[#t + 1] = gen(Group, r.group and r.group ~= 0 and group(r.group) or 0)
        t[#t + 1] = gen(OffBy, r.off_by and r.off_by ~= 0 and group(r.off_by) or 0)
      end
      if r.amp_veltrack then t[#t + 1] = gen(VelocityLess, whole(limit(100 - r.amp_veltrack, 0, 100))) end
      if (r.pitch_keytrack or 100) ~= 100 then t[#t + 1] = gen(Scale, whole(limit(r.pitch_keytrack, -1200, 1200))) end
      if r.transpose then t[#t + 1] = gen(Coarse, whole(limit(r.transpose, -127, 127))) end

      -- The pitch: the file's own key only where the region says none at all (pitch_keycenter=sample, or nothing)
      local root, cents = r.pitch_keycenter or w.root or 60, r.tune or 0
      if not r.pitch_keycenter then cents = cents + (w.cents or 0) end
      if cents ~= 0 then t[#t + 1] = gen(Fine, whole(limit(cents, -9600, 9600))) end

      -- From where to where, and its loop: the region's, else the file's
      local from = whole(limit(r.offset or 0, 0, w.frames - 1))
      local to = whole(limit(r["end"] and r["end"] + 1 or w.frames, from + 1, w.frames))
      local mode = r.loop_mode or w.loop and "loop_continuous" or "no_loop"
      local first, last = 0, 0
      if mode == "loop_continuous" or mode == "loop_sustain" then
        first = whole(limit(r.loop_start or w.loop and w.loop.first or 0, 0, w.frames))
        last = whole(limit((r.loop_end or w.loop and w.loop.last or to - 1) + 1, 0, to))
        if last - first > 1 then t[#t + 1] = gen(Loop, mode == "loop_sustain" and 3 or 1) else first, last = 0, 0 end
      end

      envelope(t, r, "ampeg_", 33, function(v) return v <= 0 and 1440 or whole(limit(-10 * decibels(v), 0, 1440)) end)
      if mode == "one_shot" then t[#t + 1] = gen(38, timecents(100))
      elseif not r.ampeg_release then t[#t + 1] = gen(38, timecents(0.05)) end
      if r.cutoff then
        if (r.fil_type or "lpf_2p"):find "^lpf" then
          t[#t + 1] = gen(Cutoff, whole(limit(1200 * math.log(math.max(r.cutoff, 20) / 8.176) / math.log(2), 1500, 13500)))
          if r.resonance then t[#t + 1] = gen(Resonance, whole(limit(r.resonance * 10, 0, 400))) end
          if r.fileg_depth then
            t[#t + 1] = gen(FilterDepth, whole(limit(r.fileg_depth, -12000, 12000)))
            envelope(t, r, "fileg_", 25, function(v) return whole((1 - v) * 1000) end)
          end
        else left_out["fil_type=" .. r.fil_type] = true end
      end

      local volume = (r.volume or 0) + (r.group_volume or 0) + (r.master_volume or 0) + (r.global_volume or 0)
        + (r.amplitude and decibels(r.amplitude / 100) or 0)
      local pan = limit(r.pan or 0, -100, 100) / 100
      for side = 1, place.right and 2 or 1 do
        local own, at, gain = {}, side == 1 and place.left or place.right, volume
        if place.right then             -- (two sides keep theirs: pan makes the other softer)
          own[1] = gen(Pan, side == 1 and -500 or 500)
          gain = gain + decibels(1 - math.max(0, side == 1 and pan or -pan))
        elseif pan ~= 0 then own[1] = gen(Pan, whole(pan * 500)) end
        if gain ~= 0 then own[#own + 1] = gen(Gain, whole(limit(gain, -144, 48) * 10)) end
        zones[#zones + 1] = { lo = lo, hi = hi, from = at + from, to = at + to, first = at + first, last = at + last, rate = w.rate,
          root = whole(limit(root, 0, 127)), cents = 0, gens = table.concat(t) .. table.concat(own) }
      end
    end
  end
  return zones, left_out
end

function M.job(n, path)
  local function warn(text) require("fault").warn("Soundfonts", ("%s: %s"):format(path:match "[^/]*$", text)) end
  return wavfont.run(n, function(pause)
    local regions, controls = M.regions(path, pause)
    if not regions then return nil, controls end
    local paths, heads, by, missing, first = {}, {}, {}, 0, nil
    for i, r in ipairs(regions) do
      local sample = r.sample
      if sample and by[sample] == nil and sample:sub(1, 1) ~= "*" then
        local w, why = wavhead.read(sample)
        by[sample] = w or false
        if w then paths[#paths + 1], heads[#heads + 1] = sample, w
        else
          missing = missing + 1
          local ending = (sample:match "%.(%w+)$" or ""):lower()
          first = first or sample:match "[^/]*$" .. ": " .. ((ending == "flac" or ending == "ogg") and "only WAV files are read" or (why:gsub("^.*: ", "")))
        end
        pause(0.1 + 0.8 * i / #regions)
      end
    end
    if #paths == 0 then return nil, first or "it names no sample" end
    if missing > 0 then warn(first .. (missing > 1 and (", and %d more like it"):format(missing - 1) or "")) end
    local list, count = wavfont.place(heads)
    local places = {}
    for i, sample in ipairs(paths) do places[sample] = list[i] end
    local zones, left_out = M.zones(regions, controls, by, places, pause)
    if #zones == 0 then return nil, "nothing in it can be played here" end
    local names = {}
    for name in pairs(left_out) do names[#names + 1] = name end
    table.sort(names)
    if #names > 0 then
      warn("not played here: " .. table.concat(names, ", ", 1, math.min(#names, 6)) .. (#names > 6 and (" and %d more"):format(#names - 6) or ""))
    end
    local image, hole_at, hole = wavfont.tables(zones, count)
    if not image then return nil, hole_at end
    return paths, heads, list, image, hole_at, hole
  end)
end

return M
