-- setlist.lua: the performances of a gig, in order, stepped through with a
-- button or a footswitch.
--
-- The list is SD:/setlist.lua:
--
--   return {
--     { bank = 1, perf = 3, name = "Opener" },
--     { bank = 1, perf = 7 },                 -- name: the performance's
--     { bank = 2, perf = 1, name = "Ballad" },
--   }
--
-- bank and perf are as the Performance menu numbers them (bank 1 if left
-- out). Copying a new list to the card over FTP reads it again at once.
--
-- Each step loads that song's performance and shows its place and name
-- ("3/12  Ballad").
--
-- The place in the list is kept on the card (SD:/setlist-place.lua): after a
-- restart the first step, either way, loads the song that was on. A
-- performance of the list loaded otherwise, by a program change or from the
-- menus, moves the place to it, so that the next step goes on from there.
--
-- Menu: Set List (at the end of the main menu): up and down step through
-- the songs, loading each.
--
-- Actions (minidexed.lua's controls), for a footswitch say:
--   song_next, song_prev   the next song, the one before
--   song:N                 song N
--
-- controls.buttons = { { pin = 16, click = "song_next", long_press = "song_prev" } }

local hooks = require "hooks"
local menu = require "menu"
local actions = require "actions"
local performance = require "performance"
local datafile = require "datafile"
local fault = require "fault"
local main = require "main"

local Path = "SD:/setlist.lua"
local PlacePath = "SD:/setlist-place.lua"

local songs = {}                -- { bank, perf, name }
local pos = 0                   -- the song last chosen (0: none yet)
local resumed = false           -- pos is from before the restart: its song is not loaded yet
local announce = false          -- show the song once its performance is in

local function read()
  songs = {}
  local text = datafile.read(Path)
  if not text then return end           -- (no list: nothing to step)
  local t, err = datafile.run(text, Path, {})
  if not t then fault.warn("setlist", err) return end
  if type(t) ~= "table" then fault.warn("setlist", "the file must return a list of songs") return end
  for i, s in ipairs(t) do
    local bank, perf = type(s) == "table" and (s.bank or 1), type(s) == "table" and s.perf
    if type(bank) ~= "number" or type(perf) ~= "number" then
      fault.warn("setlist", ("song %d: bank and perf must be numbers"):format(i))
    else
      songs[#songs + 1] = { bank = math.floor(bank), perf = math.floor(perf),
                name = type(s.name) == "string" and s.name or nil }
    end
  end
  if pos > #songs then pos = #songs end
end

local function is_song(n, bank, perf)
  return songs[n] and songs[n].bank == bank and songs[n].perf == perf
end

-- Where in the list a performance is: the first place from pos on, round the end (a song may be in it twice)
local function find(bank, perf)
  for i = 0, #songs - 1 do
    local n = (math.max(pos, 1) - 1 + i) % #songs + 1
    if is_song(n, bank, perf) then return n end
  end
end

local kept                      -- the place on the card, as text
local function keep()
  local s = songs[pos]
  local text = s and ("return { place = %d, bank = %d, perf = %d }\n"):format(pos, s.bank, s.perf)
  if not text or text == kept then return end
  kept = text
  performance.write_file(PlacePath, text, function() end)       -- (a card that is read-only: not kept)
end

-- A list sent while one is played: the song that was on, wherever it is now
local function read_again()
  local s = songs[pos]
  read()
  if s and not is_song(pos, s.bank, s.perf) then pos = find(s.bank, s.perf) or pos end
end

local function resume()
  kept = datafile.read(PlacePath)
  local t = kept and datafile.run(kept, PlacePath, {})
  if type(t) ~= "table" then return end
  if is_song(t.place, t.bank, t.perf) then pos = t.place
  else pos = find(t.bank, t.perf) or 0 end      -- (the list was changed since)
  resumed = pos > 0
end

local function label(n)
  local s = songs[n]
  if not s then return "-" end
  if s.name then return s.name end
  if s.bank == performance.bank() then return performance.name(s.perf) end
  return ("Bank %d Perf %d"):format(s.bank, s.perf)     -- (its name: once loaded)
end

local function show()
  if pos == 0 then return end
  menu.message("Set List", ("%d/%d"):format(pos, #songs), label(pos))
end

local function choose(n)
  if #songs == 0 then
    menu.message("Set List", "Empty", Path)
    return
  end
  n = math.max(1, math.min(n, #songs))
  pos, resumed = n, false
  local s = songs[n]
  if s.bank ~= performance.bank() then
    if not performance.bank_valid(s.bank) then
      menu.message("Set List", "No bank", tostring(s.bank))
      return
    end
  elseif not performance.valid(s.perf) then
    menu.message("Set List", "Missing", tostring(s.perf))
    return
  end
  -- (one that does not load: the next step goes past it, and another load is not taken for it)
  local asked = {}
  announce = asked
  performance.select(s.perf, function(ok) if not ok and announce == asked then announce = false end end, nil, s.bank)
  show()
end

-- Once the performance is in: its own name, if the list gives none
hooks.on("performance.applied", function()
  if announce then
    announce = false
    show()
  elseif main.settled then              -- (not the start-up performance)
    local where = performance.where()
    pos = find(where.bank, where.id) or pos
    if is_song(pos, where.bank, where.id) then resumed = false end
  end
  keep()
end)

hooks.on("file.changed", function(path)
  if path:lower() == Path:lower() then
    read_again()
    menu.message("Set List", "Read", #songs .. " songs")
  end
end)

-- Past either end: the song stays (not loaded again)
local function step(d)
  if resumed then
    resumed = false
    local where = performance.where()
    if not is_song(pos, where.bank, where.id) then return choose(pos) end
  end
  if pos + d < 1 or pos + d > #songs then
    if #songs > 0 then show() else choose(1) end
    return
  end
  choose(pos + d)
end

actions.register("song_next", function() step(1) end)
actions.register("song_prev", function() step(-1) end)
actions.register("song", function(n) choose(math.floor(n or 1)) end)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.value_item {
    name = "Set List", min = 0, max = 999,
    get = function() return pos end,
    set = function(v)
      if v ~= pos then step(v > pos and 1 or -1) end
    end,
    format = function(v)
      if #songs == 0 then return "No songs" end
      if v == 0 then return "Up: song 1" end
      return ("%d/%d %s"):format(v, #songs, label(v))
    end,
  })
end)

read()
resume()
