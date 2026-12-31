-- learn.lua: MIDI learn: a CC moves a parameter that the menus edit.
--
--   learn.target(t)        the parameter the menus show (menu.lua calls
--                          it): t = { path = a target (targets.lua:
--                          "tg2.cutoff", "tg1.op3.level", "reverb.size",
--                          "performance.select_channel"), name = shown };
--                          it is then on the screen (learn.hidden(): it
--                          is not)
--   learn.current()        that target, or nil (learn.shown(): only if it is
--                          on the screen)
--   learn.arm()            the next control moved, on any channel, moves
--                          the target (once)
--   learn.disarm(), learn.armed()   (disarm: what is being learnt is dropped)
--   learn.left()           the value was left for a list: what was being learnt is, if
--                          a control has gone far enough, and the waiting ends
--   learn.prepare()        the menus' Learn CC is open, not yet pressed: what moves by itself
--                          is noted
--   learn.set_mode(on), learn.mode()
--                          learn mode: every parameter the menus show is
--                          armed in turn, until it is turned off
--   learn.listening()      a control moved now would be learnt
--   learn.cc(ch, cc, v, from, device)   from midi.lua (ch 1-16; from: nrpn.lua's; device: "umidi1"), before the TGs: true if
--                          the CC was learnt (it moves its parameter, and
--                          no TG gets it) or is being learnt
--   learn.tick()           from the main loop: ends a learning that is due
--   learn.settle()         ends it now, however little has moved (tests)
--   learn.list()           what is learnt: { { channel, cc, path, name,
--                          mode, button, usb }, ... }, by channel and CC
--   learn.forget([ch [, cc [, usb]]]) that CC forgotten (every CC of ch without cc; that device's
--                          alone with usb: its name, or false, of any); with no arguments, every one
--   learn.set(ch, cc, usb, mode)   that one is absolute, relative or offset from now on: what learning found was wrong
--   learn.others(path, ch, cc, usb)   another CC that moves the same: its entry of learn.list, or nil
--   learn.no_knob(ch)      from midi.lua: a note or a pitch bend came while a control is waited for
--   learn.count()          how many are learnt
--   learn.bind(path, name, mode)   an entry that moves a target: controllers.lua's are such
--   learn.mapped(ch, cc [, usb])   what the CC does now (learnt, in a controller file, or in the midi.cc
--                          map), as a name to show, or nil
--
-- The hook points it runs (hooks.lua):
--   learn.learnt (ch, cc, t, previous, mode, usb)   a CC was learnt (the menus
--                          show it): t the target learnt, previous what
--                          the CC did before (a name, or nil), mode
--                          "absolute", "relative" or "offset"
--   learn.several ()       several controls moved, and it was not plain which was meant;
--                          nothing was learnt
--   learn.refused (why, ch, cc)   a control was moved that is not learnt: why "nrpn" (its CCs
--                          are many controls'), "menu" (learn mode: it works the menus) or "note" (a note, or a bend)
--   learn.ended ()         learn mode turned itself off: nothing was learnt for M.ModeMs
--   learn.waits (t, tg, v) a knob (at v, 0-127) waits to reach its parameter's value (pickup)
--
-- Which control is learnt. One is taken for moved once
--   - its values are M.Travel apart or more: a knob, a fader, a button that sends 127 and 0; or
--   - it sends the steps of an endless encoder, three of them, however slowly.
-- So a pot that jitters by a step or two is none, nor a single stray message. Then learning waits, till
-- M.WindowMs from the first CC, or M.AfterMs from the moved one's if that is later, so that a control that sends more than
-- one CC (or a hand that brushes another) is seen whole. If one CC moved, it is learnt, even one
-- already mapped. If several did, the one that went farthest; one that does nothing yet goes before one that
-- does something, if it went half as far. If two went about as far and each does something already, none
-- is, and learning goes on.
-- A button that is held, or sends no 0, has not moved so: it is learnt M.StillMs after its last message,
-- if nothing else came.
-- What was moving already as learning began (Select, or in learn mode the value opened) is left out until
-- it is still for M.PauseMs, or goes M.Clear beyond where it was (a fader that jitters, now moved).
-- Of the two CCs of a 14-bit control (n and n + 32) the first is learnt: the fine one runs through its
-- range again and again.
--
-- Learn mode leaves alone what the CC map plays with (the pedals, the wheels, expression, bank
-- select: targets.Controls) and what works the menus. learn.arm() takes them. And in learn mode
-- the control that has the parameter shown moves it.
--
-- A learnt CC is absolute (0-127 scaled to the parameter's range as
-- targets.cc does it; an effect's by its steps, log steps logarithmically),
-- or relative, from an endless encoder: "relative" (1-15 up, 127-80 down, as two's
-- complement, or 65-79 down, as sign and size) or "offset" (64 is no change). Learning finds which
-- from what came in (M.Mode); the file can say. With midi.learn_pickup, an
-- absolute CC moves its parameter only once it has reached the parameter's
-- value (or passed it), so it does not jump; not a button's (button = true: it sent 0 and 127 alone).
--
-- The CCs of RPNs and NRPNs (nrpn.lua) are not learnt while one is chosen, known here or not.
--
-- Two controllers may send the same CC on the same channel. MIDI says nothing of who sent it, but a USB device says what
-- it is called (its product name, at whatever port): that is learnt with the CC (usb), and one from another USB device
-- does something else, or nothing. If the one that it was learnt from has not been seen since the start, any device's
-- CC moves it (a new keyboard in the place of the old). What was learnt from another input is any device's; two USB devices of one name are one.
--
-- What is learnt is kept in M.File, read at the start: { channel, cc, path,
-- name, mode, button, usb }. What an entry has besides stays with it, and one that moves nothing here (a parameter of a newer version, or
-- of a script that is not loaded) stays in the file: both until its CC is learnt again or
-- forgotten. A file with a mistake in it is not lost: ownfile.lua.
--
-- A MIDI System Reset ends learn mode, and a learning under way; what is learnt stays.

local datafile = require "datafile"
local channels = require "channels"
local controllers = require "controllers"
local targets = require "targets"
local fault = require "fault"
local native = require "native"
local nrpn = require "nrpn"
local card = require "card"
local config = require "config"
local synth = require "synth"
local inputnames = require "inputnames"
local hooks = require "hooks"
local ownfile = require "ownfile"
local sched = require "sched"
local log = require("util").logger("learn")

local M = {}

M.File = "SD:/midi-learn.lua"
M.WindowMs = 400                -- from the first CC, that learning watches at the least
M.AfterMs = 150                 -- ... and from when a control has moved
M.Travel = 4                    -- how far apart its values are then, of 127
M.PauseMs = 500                 -- one that moved before is taken again after so long still
M.Clear = 8                     -- ... or so far beyond where it was
M.StillMs = 1500                -- what a control sent is forgotten after so long; and a button's wait
M.ModeMs = 120000               -- learn mode ends by itself, nothing learnt for so long: else a knob turned on stage is learnt
M.pickup = false                -- midi.learn_pickup

local floor, abs = math.floor, math.abs
local idle = {}                 -- the file's entries of CCs that move nothing here
local map = {}                  -- [ch * 128 + cc] = { path, name, mode, t, move = fn(v), file = its entry there, usb, ...,
                                -- next = the same CC's from another USB device }
local target = nil
local shown = false             -- the target is on the screen
local armed = false             -- once
local mode_on = false           -- learn mode, and since when nothing was learnt (us)
local mode_at = 0
local prepared = false          -- Learn CC is open
local watching = false          -- any of these: each CC is looked at (else a CC costs this one test)
local capture = nil             -- what is being learnt: { from, at (us: its first and last CC), due (us, or nil:
                                -- none has moved), target, order = the CCs (heard's) }
local heard = {}                -- [ch * 128 + cc, + 4096 times who's number] = what that CC sent of late, while watching:
                                -- note(), below (one a CC and a USB device, kept)

-- The numbers of the USB devices' names, for heard; 0: no name
local numbers, names = {}, {}
local function number_of(usb)
  if not usb then return 0 end
  if not numbers[usb] then
    names[#names + 1] = usb
    numbers[usb] = #names
  end
  return numbers[usb]
end

-- Of e and those after it, a CC's, the one that a CC from the USB device usb (nil: another input) moves, or nil
local function of(e, usb)
  local any, gone
  while e do
    if usb and e.usb == usb then return e end
    if not e.usb then any = e
    elseif not inputnames.seen(e.usb) then gone = gone or e end
    e = e.next
  end
  return any or gone
end

local now = sched.now            -- (us)

-- A target with its mover (targets.cc), or nil and why
local function bind(path, name, mode)
  local t, why = targets.find(path)
  local move = t and targets.cc(t)
  if not move then return nil, why or (path .. ": a CC cannot move it") end
  if t.per_tg and not t.tg then return nil, ("%s: of which TG? tg1.%s, or all.%s"):format(path, path, path) end
  return { path = path, name = name, mode = mode or "absolute", t = t, move = move }
end

M.bind = bind                    -- (controllers.lua's entries are moved as the learnt ones are)

local function watch() watching = armed or mode_on or prepared end

-- Learning begins, for the target now: what moves already is no hand's answer to it
local Moving, Swing = 300000, 24        -- (us since its last CC; more than this apart is no jitter)
local function begin()
  local t = now()
  for _, h in pairs(heard) do
    h.muted = h.muted and t - h.at < M.PauseMs * 1000 or h.n >= 3 and t - h.at < Moving
    -- (a jitter goes to and fro; a hand still on another knob goes on)
    if h.n > 0 then h.was_lo, h.was_hi, h.jitter = h.lo, h.hi, h.turns >= 2 and h.hi - h.lo <= Swing end
    h.n = 0
  end
  capture = nil
end

local finish                    -- (below)

function M.target(t)
  local another = not (t and target and shown and t.path == target.path)
  if another and capture then finish() end
  target = t
  shown = t ~= nil
  if another and mode_on and not armed then begin() end
end
function M.hidden()
  shown, prepared = false, false
  watch()
end
function M.current() return target end
function M.shown() return shown and target or nil end
function M.prepare()
  prepared = true
  watch()
end
function M.arm()
  armed = target ~= nil
  begin()
  watch()
end
function M.disarm()
  armed = false
  capture = nil
  watch()
end
function M.left()
  if capture then finish() end
  M.disarm()
end
function M.armed() return armed end
function M.set_mode(on)
  mode_on = on and true or false
  mode_at = now()
  if mode_on then
    if not armed then begin() end
    watch()
  else
    M.disarm()
  end
end
function M.mode() return mode_on end
function M.listening()
  return target ~= nil and (armed or (mode_on and shown))
end

function M.count()
  local n = 0
  for _, e in pairs(map) do
    while e do n, e = n + 1, e.next end
  end
  return n
end

local function in_order(a, b)
  local x, y = a.channel * 128 + a.cc, b.channel * 128 + b.cc
  return x < y or x == y and tostring(a.usb or "") < tostring(b.usb or "")
end
function M.list()
  local list = {}
  for key, e in pairs(map) do
    while e do
      list[#list + 1] = { channel = floor(key / 128), cc = key % 128, path = e.path, name = e.name,
              mode = e.mode ~= "absolute" and e.mode or nil, button = e.button, usb = e.usb }
      e = e.next
    end
  end
  table.sort(list, in_order)
  return list
end

-- The entry of a CC of the USB device usb (false: any device's), and the one before it
local function entry(ch, cc, usb)
  local e, before = map[ch * 128 + cc], nil
  while e and (e.usb or false) ~= (usb or false) do e, before = e.next, e end
  return e, before
end

function M.others(path, ch, cc, usb)
  for _, x in ipairs(M.list()) do
    if x.path == path and not (x.channel == ch and x.cc == cc and x.usb == usb) then return x end
  end
end

local said_locked = false
local function save()
  if card.locked() then         -- (learnt until the power goes: said once)
    if not said_locked then fault.warn("learn", "not saved: read-only SD card (boot.mode)") end
    said_locked = true
    return
  end
  local list = M.list()
  for i, x in ipairs(list) do           -- (from the file: as it was there, with what this version does not know)
    list[i] = entry(x.channel, x.cc, x.usb).file or x
  end
  for _, x in ipairs(idle) do list[#list + 1] = x end
  table.sort(list, in_order)
  ownfile.save(M.File, "-- MIDI learn (learn.lua): CCs and what they move\nreturn "
               .. datafile.serialize(list, "") .. "\n")
end

-- (cc nil: every one of the channel; usb nil: whoever's)
local function forget_idle(ch, cc, usb)
  for i = #idle, 1, -1 do
    local x = idle[i]
    if x.channel == ch and (cc == nil or x.cc == cc) and (usb == nil or (x.usb or false) == usb) then table.remove(idle, i) end
  end
end

local function forget_one(ch, cc, usb)
  local e, before = entry(ch, cc, usb)
  if e and before then before.next = e.next elseif e then map[ch * 128 + cc] = e.next end
  forget_idle(ch, cc, usb)
end

function M.forget(ch, cc, usb)
  if ch and cc and usb ~= nil then forget_one(ch, cc, usb)
  elseif ch then
    for k in pairs(map) do if floor(k / 128) == ch and (cc == nil or k % 128 == cc) then map[k] = nil end end
    forget_idle(ch, cc)
  else
    map, idle = {}, {}
    M.disarm()
  end
  save()
end

function M.set(ch, cc, usb, mode)
  local e = entry(ch, cc, usb)
  if not e then return nil, "not learnt" end
  e.mode, e.button, e.pos, e.last, e.left = mode, nil, nil, nil, nil
  if e.file then e.file.mode, e.file.button = mode ~= "absolute" and mode or nil, nil end
  save()
  return true
end

-- What the midi.cc map has cc for: "menu" (an action or a MIDI button), "plays" (a control one plays with:
-- a pedal, a wheel, expression, bank select) or "other"; nil: nothing. Kept (till M.configure), as every CC asks while learning
local roles = {}
local function role(cc)
  local r = roles[cc]
  if r == nil then
    local what = (config.get("midi.cc") or {})[cc]
    if what == nil then r = false
    elseif type(what) == "table" or what:match("^action:") then r = "menu"
    else
      local name = what:gsub("^%-", ""):gsub("^tg%d+%.", ""):gsub("^all%.", "")
      r = targets.Controls[name] and name ~= "detune" and "plays" or "other"
    end
    roles[cc] = r
  end
  return r or nil
end

-- A menu control on that channel (ui.lua): learn mode lets it through, so the menus still work from
-- the controller
local function menu_control(ch, cc)
  return role(cc) == "menu" and not config.get("controls.midi_notes")
    and channels.matches(config.get("controls.midi_channel"), ch)
end

-- The midi.cc map's entry for cc, as a name to show
local function in_cc_map(ch, cc)
  local what = (config.get("midi.cc") or {})[cc]
  if role(cc) == "menu" and not menu_control(ch, cc) then return nil end
  if type(what) == "table" then return "a button" end
  if type(what) == "string" then return (what:gsub("^action:", "")) end
  return nil
end

function M.mapped(ch, cc, usb)
  local e = of(map[ch * 128 + cc], usb) or controllers.of_usb(ch, cc, usb)
  return e and e.name or in_cc_map(ch, cc)
end

-- The pedal (one of targets.Pedals: it holds notes) that cc is in the
-- midi.cc map, or nil
local function pedal(cc)
  if role(cc) ~= "plays" then return nil end
  local name = config.get("midi.cc")[cc]
  name = name:match("^tg%d+%.(.+)$") or name:match("^all%.(.+)$") or name
  for _, p in ipairs(targets.Pedals) do
    if p == name then return p end
  end
end

---------------------------------------------------------------------------
-- What a control sends

local MostValues = 16

-- "relative", "offset" or "absolute", from the first n values a control sent. An encoder sends
-- small steps, the smallest first, and the same again as it turns; a knob's values go on
function M.Mode(values, n)
  if n < 3 then return "absolute" end
  local relative, offset, units, repeats, climbs, falls = true, true, 0, 0, 0, 0
  for i = 1, n do
    local v, last = values[i], values[i - 1]
    if not (v >= 1 and v <= 15 or v >= 65 and v <= 79 or v >= 113) then relative = false end
    if v < 49 or v > 79 or v == 64 then offset = false end
    if v == 1 or v == 127 or v == 65 or v == 63 then units = units + 1 end
    if i > 1 then
      if v == last then repeats = repeats + 1 elseif v > last then climbs = climbs + 1 else falls = falls + 1 end
    end
  end
  if not (relative or offset) then return "absolute" end
  local first = values[1]
  local steps = units == n
    or units >= 2 and repeats >= 1 and (first == 1 or first == 127 or first == 65 or first == 63)
    -- (each value twice, on and on: a knob that repeats itself)
    or repeats * 2 >= n - 1 and not (units == 0 and climbs + falls > 0 and climbs * falls == 0)
  if not steps then return "absolute" end
  return offset and "offset" or "relative"
end

-- Whether cc may be the fine half of a 14-bit control (MIDI: of cc - 32)
local function is_fine(cc) return cc >= 32 and cc <= 63 end

-- A CC's value noted in its record h: { key, usb (whose), n, lo, hi, last, at (us), values, ends (it sent 0 and 127
-- alone), same (all the same), way (its small steps: up or down), turns (how often that changed),
-- saw (a fine half: it ran through its range, and began again), muted, was_lo, was_hi, jitter (begin), told }
local function note(key, v, t, usb)
  local h = heard[key]
  if not h then
    h = { key = key, usb = usb, n = 0, at = 0, values = {} }
    heard[key] = h
  end
  local still = t - h.at
  if h.muted and (still > M.PauseMs * 1000
     or h.jitter and (v < h.was_lo - M.Clear or v > h.was_hi + M.Clear)) then
    h.muted, h.n = false, 0
  end
  if h.n == 0 or still > M.StillMs * 1000 then
    h.n, h.lo, h.hi, h.last = 0, v, v, v
    h.ends, h.same, h.way, h.turns, h.saw, h.told = true, true, 0, 0, false, false
  end
  local d = v - h.last
  if d ~= 0 then
    h.same = false
    local way = d < 0 and -1 or 1
    if way == -h.way then h.turns = h.turns + 1 end
    if abs(d) < 64 then h.way = way
    elseif d * h.way < 0 and is_fine(key % 128) then h.saw = true end
  end
  if v < h.lo then h.lo = v end
  if v > h.hi then h.hi = v end
  if v ~= 0 and v ~= 127 then h.ends = false end
  h.n, h.last, h.at = h.n + 1, v, t
  if h.n <= MostValues then h.values[h.n] = v end
  return h
end

local function mode_of(h) return M.Mode(h.values, h.n < MostValues and h.n or MostValues) end

-- It has moved, as a control does that a hand moves
local function has_moved(h)
  if h.muted or h.saw and not h.ends then return false end
  return h.hi - h.lo >= M.Travel or h.n >= 3 and mode_of(h) ~= "absolute"
end

-- How far, to compare: a button's (it may be a fader's touch) is the least, an encoder's as half a turn of a knob
local function travel(h)
  if mode_of(h) ~= "absolute" then return 64 end
  return h.ends and 2 or math.max(h.hi - h.lo, 1)
end

-- The coarse CC's record, if h's is the fine one of a 14-bit control and that came too
local function coarse_of(h)
  if not is_fine(h.key % 128) or h.ends then return nil end
  for _, c in ipairs(capture.order) do
    if c.key == h.key - 32 and c.n > 0 and not c.muted then
      if h.saw or c.n >= 2 and c.same or c.hi - c.lo >= M.Travel and c.n * 2 >= h.n then return c end
    end
  end
end

---------------------------------------------------------------------------
-- Learning

-- The CC that is meant: its record; or nil, and true if it is one of several
local function choose(all)
  local best, most, free, free_most = nil, 0, nil, 0
  local rival = 0                       -- the farthest of the others that do something
  for _, h in ipairs(capture.order) do
    if h.n > 0 and not h.muted and (all or has_moved(h)) and not coarse_of(h) then
      local d = travel(h)
      if M.mapped(floor(h.key % 4096 / 128), h.key % 128, h.usb) then
        if d > most then best, most, rival = h, d, most
        elseif d > rival then rival = d end
      elseif d > free_most then free, free_most = h, d end
    end
  end
  if free and free_most * 2 >= most then return free end
  if best and rival * 2 < most then return best end
  return nil, best ~= nil
end

-- h's CC learnt for what the learning was for
local function learnt(h)
  local on = capture.target
  capture, armed, mode_at = nil, false, now()
  watch()
  local key, usb = h.key % 4096, h.usb
  local ch, cc = floor(key / 128), key % 128
  local mode = mode_of(h)
  h.n = 0                               -- (what it sends from now on is not that)
  local e, why = bind(on.path, on.name, mode)
  if not e then
    log.warn("%s", why)
    return
  end
  e.button = h.ends and mode == "absolute" or nil
  e.held = e.button and h.last == 127   -- (down still: its 0 is no press)
  local previous, was = M.mapped(ch, cc, usb), of(map[key], usb)
  e.usb = usb
  if not (was and was.path == e.path and was.mode == e.mode and was.button == e.button and was.usb == usb) then
    if was then forget_one(ch, cc, was.usb or false) end
    forget_one(ch, cc, usb or false)
    e.next, map[key] = map[key], e
    save()
  else
    was.held = e.held
  end
  local p = pedal(cc)
  if p then
    -- a pedal learnt: from now on it moves the parameter, so the TGs
    -- would never see it let go (their notes would hang): let go now
    for tg = 1, native.md_tg_count() do native.md_tg_control(tg, targets.Control[p], 0) end
  end
  log("CC%d on channel %d moves %s now (%s%s)", cc, ch, on.name, mode, previous and "; it did: " .. previous or "")
  hooks.run("learn.learnt", ch, cc, on, previous, mode, usb)
end

local function several()
  capture = nil                         -- (still listening)
  hooks.run("learn.several")
end

-- Ends a learning: learns the CC (above), or goes on waiting. all: with what has come, if it is not enough
local function settle(all)
  local h, more = choose(false)
  if not h and not more and all then h, more = choose(true) end
  if h then return learnt(h) end
  if more then return several() end
  capture.due = nil                     -- (not enough yet)
end
function M.settle()
  if not capture then return end
  settle(true)
  if capture then several() end
end

-- What was being learnt is left: learnt if it is plain, else dropped
function finish()
  local h = choose(false)
  if h then learnt(h) end
  capture = nil
end

-- Nothing came for M.StillMs: a button that is held, or that sends one value alone
local function gone_still()
  local one, more
  for _, h in ipairs(capture.order) do
    if h.n > 0 and not h.muted then
      if one then more = true end
      one = h
    end
  end
  if more then return several() end
  if one and not one.saw and (one.ends and one.hi == 127 or one.n >= 2 and one.lo == 0 or one.n >= 3 and one.same) then
    return learnt(one)
  end
  capture = nil
end

function M.tick()
  if mode_on and now() - mode_at > M.ModeMs * 1000 then
    M.set_mode(false)
    hooks.run("learn.ended")
  end
  if not capture then return end
  local t = now()
  if capture.due then
    if t >= capture.due then settle() end
  elseif t - capture.at >= M.StillMs * 1000 then
    gone_still()
  end
end

-- A CC that comes while watching: true if it is used up (being learnt), false if it is a parameter number's
-- (no learnt CC's either), nil if it does what it always does
local refused_at = -math.huge
local function watched(key, ch, cc, value, from, device)
  local t = now()
  if capture and capture.due and t >= capture.due then settle() end
  local listening = M.listening()
  if listening and nrpn.takes(ch, cc, from) then
    -- (a CC of an RPN's or NRPN's is many controls: learnt, each would move it)
    if t - refused_at > M.StillMs * 1000 then hooks.run("learn.refused", "nrpn", ch, cc) end
    refused_at = t
    return false
  end
  if not armed and mode_on and role(cc) == "plays" then return nil end
  local usb = inputnames.product(device)
  local h = note(number_of(usb) * 4096 + key, value, t, usb)
  local e = of(map[key], usb)
  if not armed and listening and e and e.path == target.path then return nil end
  if not armed and mode_on and menu_control(ch, cc) then
    if listening and not h.told and not h.ends and has_moved(h) then   -- (a knob, not a button)
      h.told = true
      hooks.run("learn.refused", "menu", ch, cc)
    end
    return nil
  end
  if not listening or h.muted then return nil end
  if not capture then capture = { from = t, target = target, order = {} } end
  local c = capture
  c.at = t
  if h.capture ~= c then                -- (its first here; its record may be older)
    h.capture = c
    c.order[#c.order + 1] = h
  end
  if not c.due and has_moved(h) and not coarse_of(h) then
    local least = c.from + M.WindowMs * 1000
    -- (perhaps the fine one of two, whose coarse one comes only as it changes: twice as long)
    if is_fine(cc) and not h.ends and mode_of(h) == "absolute" then least = least + M.WindowMs * 1000 end
    c.due = math.max(least, t + M.AfterMs * 1000)
  end
  -- (a pedal seen while listening: the TGs get it too, so a pedal let go
  -- then ends its notes; but not a learnt one: they would not see it come up
  -- once the learning is over)
  return not pedal(cc) or e ~= nil
end

-- The parameter's value as a CC's 0-127, or nil (not known)
local function position(e)
  return targets.position(e.t)
end

local function clamp(v) return v < 0 and 0 or v > 127 and 127 or v end

-- How far a step of an encoder goes, up or down. From 65 to 79 two's complement would be 63 to 49 down at once,
-- and in "offset" 1 to 15 the same: no hand's, but sign and size (1 up, 65 down)
local function step_of(e, v)
  if e.mode == "offset" then
    if v == 0 or v > 15 then return v - 64 end
    e.mode = "relative"                 -- (learnt turning left: it sent 65 alone)
    if e.file then e.file.mode = e.mode end
    save()
  end
  if v <= 64 then return v % 64 end
  return v < 80 and 64 - v or v - 128
end

-- Moves e's parameter for a CC's value (above)
local function move(e, v)
  if e.button then
    if v ~= 0 and v ~= 127 then e.button = nil end      -- (a knob after all)
    local held = e.held
    e.held = nil
    if held and v == 0 then return end
  end
  local p = position(e)
  -- in control: nothing else has moved the parameter since this CC did
  local held = p ~= nil and e.left ~= nil and abs(p - e.left) <= 1
  if e.mode ~= "absolute" then
    local delta = step_of(e, v)
    local base = (held and e.pos) or p or e.pos or 64
    v = clamp(base + delta)
    -- (detune's CC 0 is none, not the lowest: turned down past it, it jumped)
    if v == 0 and e.t.control == targets.Controls.detune then v = 1 end
    e.pos = v
  elseif M.pickup and p ~= nil and not held and not e.button then
    local last = e.last
    e.last = v
    if abs(v - p) > 2 and not (last and (last - p) * (v - p) <= 0) then
      if not e.told or abs(v - e.told) > 1 then         -- not there yet: said, but not for a jitter
        e.told = v
        hooks.run("learn.waits", e.t, e.t.tg, v)
      end
      return
    end
  end
  e.last, e.told = v, nil
  e.move(v)
  targets.moved(e.t, e.t.tg)
  e.left = position(e)
  synth.parameter_changed()   -- (synth requires this module)
end

function M.no_knob(ch)
  local t = now()
  if t - refused_at > M.StillMs * 1000 then hooks.run("learn.refused", "note", ch) end
  refused_at = t
end

function M.cc(ch, cc, value, from, device)
  if cc >= 120 then return false end    -- (the channel mode messages)
  local key = ch * 128 + cc
  if watching then
    local used = watched(key, ch, cc, value, from, device)
    if used ~= nil then return used end
  end
  local e = map[key]
  if e and (e.usb or e.next) then e = of(e, inputnames.product(device)) end
  e = e or controllers.entry(ch, cc, device)
  if not e then return false end
  move(e, value)
  return true
end

-- At the start (main.lua): what was learnt before
function M.start(cfg)
  if cfg then M.configure(cfg) end
  map, idle = {}, {}
  local function refuse(why)            -- (an entry left out: ownfile.lua keeps the file)
    ownfile.keep(M.File)
    fault.warn(M.File:match("[^/]*$"), why)
  end
  local list, err = ownfile.load(M.File, function() M.start() end)
  if not list then
    if err then fault.warn(M.File:match("[^/]*$"), err) end
    return
  end
  local Modes = { absolute = true, relative = true, offset = true }
  for _, x in ipairs(list) do
    if type(x) ~= "table" or type(x.channel) ~= "number" or type(x.cc) ~= "number"
       or type(x.path) ~= "string" then
      refuse("an entry is not { channel =, cc =, path = }")
    elseif x.channel % 1 ~= 0 or x.channel < 1 or x.channel > 16 or x.cc % 1 ~= 0 or x.cc < 0 or x.cc > 127 then
      refuse(("channel %s CC %s: not a channel (1-16) and a CC (0-127)"):format(x.channel, x.cc))
    else
      local mode = x.mode or "absolute"
      if not Modes[mode] then
        fault.warn(M.File:match("[^/]*$"), ("CC %d: mode %q is not absolute, relative or offset"):format(x.cc, tostring(mode)))
        mode = "absolute"
      end
      local key = x.channel * 128 + x.cc
      local e, why = bind(x.path, tostring(x.name or x.path), mode)
      if e then
        e.file, e.button, e.usb = x, x.button == true or nil, type(x.usb) == "string" and x.usb or nil
        local same, before = entry(x.channel, x.cc, e.usb)      -- (there twice: the later one)
        if same then e.next = same.next else e.next = map[key] end
        if before and same then before.next = e else map[key] = e end
      else
        fault.warn(M.File:match("[^/]*$"), why)
        idle[#idle + 1] = x
      end
    end
  end
end

function M.configure(cfg)
  M.pickup = cfg.midi.learn_pickup and true or false
  roles = {}
end

config.on_change({ "midi.learn_pickup", "midi.cc" }, M.configure)
hooks.on_release("learn", nil, function() M.set_mode(false) end)

return M
