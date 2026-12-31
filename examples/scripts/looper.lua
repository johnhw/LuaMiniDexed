-- looper.lua: a phrase looper, of up to four loops. Record what you play for a few bars, in
-- time with the tempo; it then plays it round and round while you play
-- over it, and you can add more (overdub).
--
-- One button does most of it (the action loop), for the loop that Track says:
--   empty     -> armed     recording starts at the next bar line (a note
--                          played just before it counts as on it)
--   recording -> playing   (or it plays by itself once its length is recorded)
--   playing   -> overdub   what you play is added to the loop
--   overdub   -> playing
--   stopped   -> playing
-- loop_stop stops it, also as it records (or plays it again), loop_clear
-- throws it away; loop_next goes to the next track, and loop_all stops every loop, or
-- plays them all.
--
-- **Loops that drift apart:** give each track a length of its own in Beats (7, 8 and 9, say): each
-- goes round by itself. With Free on they keep their places to each other when a clock from
-- outside starts again or jumps; with it off each goes back to its bar line.
--
-- It records the keys you play, and plays them back through the other
-- scripts, so with autochord or arpeggio on, the loop plays chords or
-- arpeggios too, as they are set when it plays. Each note goes to the TGs that heard it when it was
-- played: one whose Device is another keyboard stays out of it. The bar lines and the
-- tempo are tempo.lua's (MIDI menu > Tempo, or a MIDI clock).
--
-- Menu: Looper (at the end of the main menu)
--   Loop      Press: as the loop action; the line shows the track and its state
--   Track     which loop the others are about, 1 to 4
--   Bars      the loop's length: 1, 2, 4 or 8 bars, of MIDI > Time Sig
--             (from the next recording)
--   Beats     the length in beats instead, 1 to 64; 0: Bars
--   Stop      Press: stop, or play again
--   All       Press: stop every loop, or play them all
--   Clear     Press: throw the loop away (asked first; the action loop_clear, for a pedal, does not ask)
--   Free      On: as above
--
-- controls.buttons = { { pin = 16, click = "loop", long_press = "loop_clear" } }
-- and a knob for the length: midi.cc[20] = "script.looper.bars"     (both in minidexed.lua)
--
-- The settings and the loops are saved with the performance (Performance > Save), and are there, stopped,
-- when it is loaded: loop_all plays them. A performance with no loops stops those of the one
-- before, and they are gone if they were not saved (an undo of the load has them again, stopped).
-- All Notes Off stops the loops that play on its channel (with midi.notes_off_by_device, those that its keyboard played in); System Reset and the panic action, all.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local actions = require "actions"
local config = require "config"
local performance = require "performance"
local tempo = require "tempo"

local Tracks = 4
local Early = 0.125             -- beats before the start that count as on it

local loaded                    -- (below)
local cfg = performance.script_settings("looper", {
  { "bars", "choice", 2, choices = { 1, 2, 4, 8 } },
  { "beats", "number", 0, min = 0, max = 64, format = function(v) return v == 0 and "As Bars" or tostring(v) end },
  { "track", "number", 1, min = 1, max = Tracks },
  { "free", "bool", false },
  { "loops", "data" },          -- [track] = { length, { t, note, vel, ch, from } ..., from = { device, ... } }: vel 0: let go;
                                -- from: which of those it was played on (none: a loop saved before there was one)
}, function() loaded() end)

-- A loop. Its state: empty, armed, recording, playing, overdub or stopped
local loops = {}
for n = 1, Tracks do
  loops[n] = {
    n = n, state = "empty", from = {},  -- (from: the inputs whose notes are in it: { name, ..., [name] = its place })
    start = 0,                  -- the beat it started on
    length = 8,                 -- in beats
    events = {},                -- { t (beats into the loop), on, key, vel, skip }, by t
    nexti = 1,                  -- the next event to play
    last = nil,                 -- its position at the last pass
    held = {},                  -- [key] = true: keys down while recording (key_of)
    sounding = {},              -- [key] = true: notes it is playing
  }
end

local Names = { empty = "Empty", armed = "Armed", recording = "Recording",
    playing = "Playing", overdub = "Overdub", stopped = "Stopped" }

local function length_text(L)
  local bars = L.length / tempo.bar()
  return bars % 1 == 0 and bars .. " bars" or L.length .. " beats"
end
local function show(L)
  menu.message("Looper " .. L.n, Names[L.state], L.state == "empty" and "" or length_text(L))
end

---------------------------------------------------------------------------
-- Playing: as keys that come in from a device "looper", so through the
-- other scripts too (not this one's hooks), and for the TGs that hear the input it was played on

-- A key of one of the inputs in the loop: from is its place in L.from (0: not known)
local function key_of(from, ch, note) return (from * 16 + ch - 1) * 128 + note end
local function parts(key)
  local place = math.floor(key / 128)
  return math.floor(place / 16), place % 16 + 1, key % 128
end

local function play(L, on, key, vel)
  if on and L.sounding[key] then play(L, false, key) end        -- (struck again: one note on at a time)
  L.sounding[key] = on or nil
  local from, ch, note = parts(key)
  midi.input("looper", (on and 0x90 or 0x80) + ch - 1, note, on and vel or 0, L.from[from])
end

-- Every note it plays now, let go
local function release(L)
  local keys = {}
  for key in pairs(L.sounding) do keys[#keys + 1] = key end
  for _, key in ipairs(keys) do play(L, false, key) end
end

---------------------------------------------------------------------------
-- What the performance keeps

local function keep()
  local all
  for n, L in ipairs(loops) do
    if L.state == "playing" or L.state == "stopped" or L.state == "overdub" then
      local t = { L.length }
      for i, e in ipairs(L.events) do
        local from, ch, note = parts(e.key)
        t[i + 1] = { math.floor(e.t * 1e5 + 0.5) / 1e5, note, e.on and e.vel or 0, ch, from > 0 and from or nil }
      end
      for key in pairs(L.held) do       -- (keys down as it is saved, overdubbing: let go at the loop's end, as close does)
        local from, ch, note = parts(key)
        t[#t + 1] = { L.length - 1e-6, note, 0, ch, from > 0 and from or nil }
      end
      if L.from[1] then t.from = { unpack(L.from) } end
      all = all or {}
      all[n] = t
    end
  end
  cfg.loops = all
end

local function number(v, lo, hi) return type(v) == "number" and v >= lo and v <= hi end
function loaded()
  local kept = cfg.loops or {}          -- (none: those of the performance before stop, and are not saved with this one)
  for n, L in ipairs(loops) do
    release(L)
    L.state, L.events, L.held, L.nexti, L.last, L.from, L.stood = "empty", {}, {}, 1, nil, {}, nil
    local t = kept[n]
    if type(t) == "table" and number(t[1], 1, 1024) then
      L.length, L.state = t[1], "stopped"
      for i, name in ipairs(type(t.from) == "table" and t.from or {}) do
        if type(name) ~= "string" then break end
        L.from[i], L.from[name] = name, i
      end
      for i = 2, #t do
        local e = t[i]
        if type(e) == "table" and number(e[1], 0, t[1]) and number(e[2], 0, 127) and number(e[3], 0, 127)
           and number(e[4], 1, 16) then
          L.events[#L.events + 1] = { t = e[1], on = e[3] > 0, vel = e[3],
            key = key_of(type(e[5]) == "number" and L.from[e[5]] and e[5] or 0, e[4], e[2]) }
        end
      end
      table.sort(L.events, function(a, b)
        if a.t ~= b.t then return a.t < b.t end
        return not a.on and b.on
      end)
    end
  end
end

---------------------------------------------------------------------------
-- Recording

-- Adds an event at the position now, after those there already. It was
-- just played by hand: overdubbing, it is skipped this time round
local function add(L, on, key, vel)
  local t = (tempo.beat() - L.start) % L.length
  if L.state == "recording" and tempo.beat() < L.start then t = 0 end       -- (early)
  local events = L.events
  local i = #events + 1
  while i > 1 and events[i - 1].t > t do i = i - 1 end
  local e = { t = t, on = on, key = key, vel = vel }
  table.insert(events, i, e)
  if i < L.nexti then L.nexti = L.nexti + 1
  elseif L.state == "overdub" then e.skip = true end
end

-- A recording armed or under way starts at this beat instead
local function begin_at(L, beat)
  L.start, L.events, L.held, L.nexti, L.from = beat, {}, {}, 1, {}
end

-- The place in the loop of the input that a key came from
local function place(L, device)
  if not device then return 0 end
  if not L.from[device] then
    L.from[#L.from + 1] = device
    L.from[device] = #L.from
  end
  return L.from[device]
end

local function recording(L)
  if L.stood then return false end      -- (what is played while a sequencer stands is not in the song)
  return L.state == "recording" or L.state == "overdub"
    or (L.state == "armed" and tempo.beat() >= L.start - Early)
end

hooks.on("midi.note_on", function(ch, note, vel, m)
  if m.device == "looper" then return end
  for _, L in ipairs(loops) do
    if L.state == "armed" and recording(L) then
      L.state = "recording"
      show(L)
    end
    if recording(L) then
      local key = key_of(place(L, m.device), ch, note)
      add(L, true, key, vel)
      L.held[key] = true
    end
  end
end, { order = -100 })          -- (before the scripts that use keys up)

hooks.on("midi.note_off", function(ch, note, _, m)
  if m.device == "looper" then return end
  for _, L in ipairs(loops) do
    local key = key_of(L.from[m.device] or 0, ch, note)
    if recording(L) and L.held[key] then add(L, false, key, 0) end
    L.held[key] = nil
  end
end, { order = -100 })

-- Keys still down when recording ends: let go at the loop's end
local function close(L)
  for key in pairs(L.held) do
    L.events[#L.events + 1] = { t = L.length - 1e-6, on = false, key = key, vel = 0 }
  end
  L.held = {}
end

---------------------------------------------------------------------------
-- Each pass: start recording on the bar line, end it after its length, and
-- play the events passed since the last pass

local function fire(L, from, to)        -- (from, to]
  local events = L.events
  while L.nexti <= #events and events[L.nexti].t <= to do
    local e = events[L.nexti]
    L.nexti = L.nexti + 1
    if e.skip then e.skip = nil
    elseif e.t > from or from < 0 then play(L, e.on, e.key, e.vel) end
  end
end

-- (to: the beat that the transport has just jumped to, and the loop with it)
local function run(L, beat, to)
  if L.state == "empty" or L.state == "stopped" or L.stood then return end
  -- (the beat went back, as a DAW does with Song Position: the bar line waited for would not come)
  if (L.state == "armed" or L.state == "recording") and beat < L.start - tempo.bar() then begin_at(L, tempo.next()) end
  if L.state == "armed" then
    if beat < L.start then return end
    L.state = "recording"
    show(L)
  end
  if L.state == "recording" and beat >= L.start + L.length then
    close(L)
    L.state = "playing"
    L.last, L.nexti = -1e-9, 1          -- (from the top: the notes on the 1 too)
    keep()
    show(L)
  end
  if L.state == "recording" then return end
  local events, last = L.events, L.last
  local pos = (beat - L.start) % L.length
  if to or last == nil or (pos - last) % L.length > 1 then      -- (the beat jumped: on from here,
    release(L)                          -- its note offs may be among what is passed over)
    for _, e in ipairs(events) do e.skip = nil end
    -- (the transport's jump: what is on the beat it went to is played, the 1 of a Start; this pass may be a little after it)
    local from = to and (to - L.start) % L.length or pos
    if to and L.length - from < 1e-6 then from = 0 end
    L.last, L.nexti = to and from - 1e-6 or pos, 1
    while L.nexti <= #events and events[L.nexti].t <= L.last do L.nexti = L.nexti + 1 end
    if not to or pos < from then return end
    last = L.last
  end
  if pos < last then                    -- round again
    fire(L, last, L.length)
    L.nexti = 1
    fire(L, -1, pos)
  else
    fire(L, last, pos)
  end
  L.last = pos
end

-- A loop that a Stop holds stands from L.stood until a Start or a Continue (or Loop is pressed). The beat may go on meanwhile:
-- the internal tempo's does, once a sequencer's clock has gone with its Stop. Then it goes on from its place; but where the
-- transport has jumped (Start, Song Position) and Free is off, it is where the beat has it. to: the beat to go on from, if it jumped
local function go_on(L, beat, to)
  if tempo.default.jumps ~= L.jumps then
    if L.state == "armed" or L.state == "recording" then        -- (what was recorded belongs to another place: from the next bar)
      begin_at(L, tempo.next())
      L.state, L.stood = "armed", nil
      return nil
    elseif not cfg.free then
      L.stood = nil
      return to or beat
    end
  end
  L.start, L.stood = L.start + (to or beat) - L.stood, nil
end

local last_beat, jumps = nil, tempo.default.jumps
hooks.on("tick", function()
  local T, beat = tempo.default, tempo.beat()
  local step = beat - (last_beat or beat)
  local jumped = T.jumps ~= jumps       -- (a long pass is no jump)
  if not tempo.moving() then            -- (its MIDI clock went with no Stop, a cable pulled out: no note off comes)
    for _, L in ipairs(loops) do if next(L.sounding) then release(L) end end
  end
  -- (a sequencer's first clock comes a little after its Start, and puts the beat right: what was played is not played again)
  if not jumped and step < 0 and step > -0.5 then return end
  last_beat, jumps = beat, T.jumps
  local to = jumped and beat - T.jumped < 1 and beat >= T.jumped and T.jumped or nil
  for _, L in ipairs(loops) do
    local from = not cfg.free and to or nil
    if L.stood then
      if T.goes ~= L.goes then from = go_on(L, beat, to) end
    -- (Free: a jump of the beat moves them all with it)
    elseif cfg.free and (step < 0 or jumped) and (L.state == "playing" or L.state == "overdub") then L.start = L.start + step end
    run(L, beat, from)
  end
end)

-- Armed or recording, then a DAW's start: from its first beat (the beat goes back to 0)
hooks.on("tempo.start", function()
  for _, L in ipairs(loops) do
    if L.state == "armed" or L.state == "recording" then
      begin_at(L, 0)
      L.state, L.stood = "armed", nil
    end
  end
end)

---------------------------------------------------------------------------
-- The controls

local function now() return loops[cfg.track] end

local function clear(L)
  release(L)
  L.events, L.held, L.nexti, L.last = {}, {}, 1, nil
  L.state, L.stood = "empty", nil
  keep()
end

local function loop()
  local L = now()
  local state = L.state
  if L.stood then                       -- (it goes on, with no Continue)
    L.start, L.stood = L.start + tempo.beat() - L.stood, nil
    if state == "playing" then return show(L) end
  end
  if state == "empty" then
    L.length = cfg.beats > 0 and cfg.beats or cfg.bars * tempo.bar()
    begin_at(L, tempo.next())
    L.last = nil
    L.state = "armed"
  elseif state == "armed" then
    L.state = "empty"
  elseif state == "recording" or state == "overdub" then
    close(L)
    L.state = "playing"
  elseif state == "playing" then
    L.state = "overdub"
  elseif state == "stopped" then
    L.last = nil
    L.state = "playing"
  end
  if L.state == "playing" then keep() end
  show(L)
end

local function stop_one(L)
  if L.state == "armed" then
    L.state = "empty"
  elseif L.state == "playing" or L.state == "overdub" or L.state == "recording" then
    close(L)
    release(L)
    L.state, L.stood = "stopped", nil
    keep()
  end
end

local function stop()
  local L = now()
  if L.state == "stopped" then
    L.last = nil
    L.state = "playing"
  else stop_one(L) end
  show(L)
end

-- Every loop stopped; or, if none goes, played, each from its beginning
local function all()
  local any = false
  for _, L in ipairs(loops) do any = any or L.state ~= "empty" and L.state ~= "stopped" end
  local count, beat = 0, tempo.beat()
  for _, L in ipairs(loops) do
    if any then stop_one(L)
    elseif L.state == "stopped" then
      L.start, L.last, L.nexti, L.state = beat, -1e-9, 1, "playing"
      count = count + 1
    end
  end
  menu.message("Looper", any and "Stopped" or count > 0 and "Playing" or "Empty", count > 0 and count .. " loops" or "")
end

actions.register("loop", loop)
actions.register("loop_stop", stop)
actions.register("loop_clear", function() clear(now()) show(now()) end)
actions.register("loop_next", function() cfg.track = cfg.track % Tracks + 1 show(now()) end)
actions.register("loop_all", all)

-- The transport stopped: the loops stand (go_on). Keys down in a recording end there
hooks.on("tempo.stop", function()
  for _, L in ipairs(loops) do
    release(L)
    if L.state ~= "empty" and L.state ~= "stopped" then
      if recording(L) then for key in pairs(L.held) do add(L, false, key, 0) end end
      L.held, L.goes = {}, tempo.default.goes
      if not L.stood then L.stood, L.jumps = tempo.beat(), tempo.default.jumps end
    end
  end
end)

-- What is overdubbed since the last change of state is in a save too. (Nobody's handler: with one of its own, a script says
-- all that is saved of it, and what a later version had put there would go)
hooks.on("performance.save", keep, { name = "looper", owner = false })

-- (an All Notes Off of a channel that a loop has nothing on is not for it)
-- (nor, with midi.notes_off_by_device, one from a keyboard that played nothing in it)
hooks.on("midi.panic", function(ch, cc, device)
  local own = cc == 123 and device ~= nil and device ~= "script" and config.get("midi.notes_off_by_device")
  for _, L in ipairs(loops) do
    local mine = ch == nil
    for _, e in ipairs(L.events) do mine = mine or select(2, parts(e.key)) == ch end
    mine = mine and (not own or L.from[device] ~= nil)
    if mine then
      release(L)
      if L.state == "armed" or L.state == "recording" then
        clear(L)
      elseif L.state ~= "empty" then
        close(L)                -- (keys down overdubbing: let go at the loop's end)
        L.state, L.stood = "stopped", nil
        keep()
      end
    end
    if mine or L.state == "empty" then L.held = {} end
  end
end)

loaded()                        -- (what this performance has)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Looper", cfg, {
    menu.command_item { name = "Loop", run = loop, live = true, format = function() return now().n .. " " .. Names[now().state] end },
    "track", "bars", "beats",
    menu.command_item { name = "Stop", run = stop,
      format = function() return now().state == "stopped" and "Press: play" or "Press: stop" end },
    menu.command_item { name = "All", run = all, format = function() return "Stop or play" end },
    menu.command_item { name = "Clear", run = function() clear(now()) end,
      ask = function() return now().state ~= "empty" and ("Clear loop %d?"):format(now().n) or nil end,
      format = function() return #now().events .. " events" end },
  }))
end)

return { unload = function() hooks.off("performance.save", "looper", false) end }
