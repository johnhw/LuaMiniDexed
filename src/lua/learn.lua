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
--   learn.disarm(), learn.armed()
--   learn.set_mode(on), learn.mode()
--                          learn mode: every parameter the menus show is
--                          armed in turn, until it is turned off
--   learn.listening()      a control moved now would be learnt
--   learn.cc(ch, cc, v, from)   from midi.lua (ch 1-16; from: nrpn.lua's), before the TGs: true if
--                          the CC was learnt (it moves its parameter, and
--                          no TG gets it) or is being learnt
--   learn.tick()           from the main loop: ends a learning that is due
--   learn.settle()         ends it now (tests)
--   learn.list()           what is learnt: { { channel, cc, path, name,
--                          mode }, ... }, by channel and CC
--   learn.forget([ch [, cc]]) that CC forgotten (every CC of ch without cc);
--                          with no arguments, every one
--   learn.count()          how many are learnt
--   learn.mapped(ch, cc)   what the CC does now (learnt, or in the midi.cc
--                          map), as a name to show, or nil
--
-- The hook points it runs (hooks.lua):
--   learn.learnt (ch, cc, t, previous, mode)   a CC was learnt (the menus
--                          show it): t the target learnt, previous what
--                          the CC did before (a name, or nil), mode
--                          "absolute", "relative" or "offset"
--   learn.several ()       several controls moved, each already doing
--                          something; nothing was learnt
--
-- Learning waits M.WindowMs from the first CC that comes in, so a
-- control that sends more than one CC (or a hand that brushes another) is
-- seen whole. If one CC moved, it is learnt, even one already mapped. If
-- several moved, the one that moved most of those that do nothing yet is
-- learnt; if each does something already, none is, and learning goes on.
--
-- A learnt CC is absolute (0-127 scaled to the parameter's range as
-- targets.cc does it; an effect's by its steps, log steps logarithmically),
-- or relative, from an endless encoder: "relative" (1-63 up, 65-127 down,
-- as two's complement) or "offset" (64 is no change). Learning finds which
-- from what came in (an encoder repeats the same value as it turns; a
-- knob's values change); the file can say. With midi.learn_pickup, an
-- absolute CC moves its parameter only once it has reached the parameter's
-- value (or passed it), so it does not jump.
--
-- The CCs of RPNs and NRPNs (nrpn.lua) are not learnt while they are that.
--
-- What is learnt is kept in M.File, read at the start: { channel, cc, path,
-- name, mode }. An entry that moves nothing here (a parameter of a newer version, or
-- of a script that is not loaded) stays in the file, until its CC is learnt again or
-- forgotten. A file with a mistake in it is not lost: ownfile.lua.
--
-- A MIDI System Reset ends learn mode, and a learning under way; what is learnt stays.

local datafile = require "datafile"
local targets = require "targets"
local fault = require "fault"
local native = require "native"
local nrpn = require "nrpn"
local card = require "card"
local config = require "config"
local synth = require "synth"
local hooks = require "hooks"
local ownfile = require "ownfile"
local sched = require "sched"
local log = require("util").logger("learn")

local M = {}

M.File = "SD:/midi-learn.lua"
M.WindowMs = 400                -- from the first CC, that learning watches
M.pickup = false                -- midi.learn_pickup

local floor, abs = math.floor, math.abs
local idle = {}                 -- [ch * 128 + cc] = the file's entry, of a CC that moves nothing here
local map = {}                  -- [ch * 128 + cc] = { path, name, mode, t, move = fn(v), ... }
local target = nil
local shown = false             -- the target is on the screen
local armed = false             -- once
local mode_on = false           -- learn mode
local capture = nil             -- { due = us, target, seen = { [key] = { n, values } }, order }

local now = sched.now            -- (us)

-- A target with its mover (targets.cc), or nil and why
local function bind(path, name, mode)
  local t, why = targets.find(path)
  local move = t and targets.cc(t)
  if not move then return nil, why or (path .. ": a CC cannot move it") end
  if t.per_tg and not t.tg then return nil, ("%s: of which TG? tg1.%s, or all.%s"):format(path, path, path) end
  return { path = path, name = name, mode = mode or "absolute", t = t, move = move }
end

function M.target(t)
  target = t
  shown = t ~= nil
end
function M.hidden() shown = false end
function M.current() return target end
function M.shown() return shown and target or nil end
function M.arm() armed = target ~= nil end
function M.disarm()
  armed = false
  capture = nil
end
function M.armed() return armed end
function M.set_mode(on)
  mode_on = on and true or false
  if not mode_on then M.disarm() end
end
function M.mode() return mode_on end
function M.listening()
  return target ~= nil and (armed or (mode_on and shown))
end

function M.count()
  local n = 0
  for _ in pairs(map) do n = n + 1 end
  return n
end

function M.list()
  local list = {}
  for key, e in pairs(map) do
    list[#list + 1] = { channel = floor(key / 128), cc = key % 128, path = e.path, name = e.name,
            mode = e.mode ~= "absolute" and e.mode or nil }
  end
  table.sort(list, function(a, b) return a.channel * 128 + a.cc < b.channel * 128 + b.cc end)
  return list
end

local said_locked = false
local function save()
  if card.locked() then         -- (learnt until the power goes: said once)
    if not said_locked then fault.warn("learn", "not saved: read-only SD card (boot.mode)") end
    said_locked = true
    return
  end
  local list = M.list()
  for key, x in pairs(idle) do if not map[key] then list[#list + 1] = x end end
  for _, x in ipairs(list) do           -- (a mode that is not known: as the file has it)
    local e = map[x.channel * 128 + x.cc]
    if e and e.file_mode then x.mode = e.file_mode end
  end
  table.sort(list, function(a, b) return a.channel * 128 + a.cc < b.channel * 128 + b.cc end)
  local ok, err = ownfile.save(M.File, "-- MIDI learn (learn.lua): CCs and what they move\nreturn "
               .. datafile.serialize(list, "") .. "\n")
  if not ok then fault.warn("learn", M.File .. ": " .. tostring(err)) end
end

function M.forget(ch, cc)
  if ch and cc then
    map[ch * 128 + cc], idle[ch * 128 + cc] = nil, nil
  elseif ch then
    for _, t in ipairs { map, idle } do
      for k in pairs(t) do if math.floor(k / 128) == ch then t[k] = nil end end
    end
  else
    map, idle = {}, {}
    M.disarm()
  end
  save()
end

-- The midi.cc map's entry for cc (any channel), as a name to show
local function in_cc_map(cc)
  local what = (config.get("midi.cc") or {})[cc]
  if type(what) == "table" then return "a button" end
  if type(what) == "string" then return (what:gsub("^action:", "")) end
  return nil
end

-- A menu control (an action or a MIDI button in the midi.cc map): learn
-- mode lets it through, so the menus still work from the controller
local function menu_control(cc)
  local what = (config.get("midi.cc") or {})[cc]
  return type(what) == "table" or (type(what) == "string" and what:match("^action:") ~= nil)
end

function M.mapped(ch, cc)
  local e = map[ch * 128 + cc]
  return e and e.name or in_cc_map(cc)
end

-- Relative or absolute, from the values one control sent: an encoder sends
-- the same value again as it turns (a step at a time); a knob never does
local function detect(values)
  local n, repeats = #values, 0
  if n < 3 then return "absolute" end
  local twos, offset = true, true
  for i, v in ipairs(values) do
    if i > 1 and v == values[i - 1] then repeats = repeats + 1 end
    if not (v >= 1 and v <= 15) and not (v >= 113 and v <= 127) then twos = false end
    if not (v >= 49 and v <= 79) or v == 64 then offset = false end
  end
  if repeats * 2 < n - 1 then return "absolute" end
  return twos and "relative" or offset and "offset" or "absolute"
end

-- The pedal (one of targets.Pedals: it holds notes) that cc is in the
-- midi.cc map, or nil
local function pedal(cc)
  local name = (config.get("midi.cc") or {})[cc]
  if type(name) ~= "string" then return nil end
  name = name:match("^tg%d+%.(.+)$") or name:match("^all%.(.+)$") or name
  for _, p in ipairs(targets.Pedals) do
    if p == name then return p end
  end
end

-- Ends a learning: learns the CC (above), or goes on waiting
function M.settle()
  local c = capture
  capture = nil
  if not c then return end
  local chosen
  if #c.order == 1 then
    chosen = c.order[1]
  else
    local most = 0
    for _, key in ipairs(c.order) do
      if c.seen[key].n > most and not M.mapped(floor(key / 128), key % 128) then
        chosen, most = key, c.seen[key].n
      end
    end
  end
  if not chosen then                    -- several moved: still listening
    hooks.run("learn.several")
    return
  end
  armed = false
  local ch, cc = floor(chosen / 128), chosen % 128
  local mode = detect(c.seen[chosen].values)
  local e, why = bind(c.target.path, c.target.name, mode)
  if not e then
    log.warn("%s", why)
    return
  end
  local previous = M.mapped(ch, cc)
  map[chosen], idle[chosen] = e, nil
  save()
  local p = pedal(cc)
  if p then
    -- a pedal learnt: from now on it moves the parameter, so the TGs
    -- would never see it let go (their notes would hang): let go now
    for tg = 1, native.md_tg_count() do native.md_tg_control(tg, targets.Control[p], 0) end
  end
  hooks.run("learn.learnt", ch, cc, c.target, previous, mode)
end

function M.tick()
  if capture and now() >= capture.due then M.settle() end
end

-- The parameter's value as a CC's 0-127, or nil (not known)
local function position(e)
  return targets.position(e.t)
end

local function clamp(v) return v < 0 and 0 or v > 127 and 127 or v end

-- Moves e's parameter for a CC's value (above)
local function move(e, v)
  synth.settle(e.t.tg == "all" and 1 or e.t.tg or 1, e.t.name)  -- (its setting, not as a route moves it)
  local p = position(e)
  -- in control: nothing else has moved the parameter since this CC did
  local held = p ~= nil and e.left ~= nil and abs(p - e.left) <= 1
  if e.mode ~= "absolute" then
    local delta = e.mode == "relative" and (v < 64 and v or v - 128) or v - 64
    local base = (held and e.pos) or p or e.pos or 64
    v = clamp(base + delta)
    -- (detune's CC 0 is none, not the lowest: turned down past it, it jumped)
    if v == 0 and e.t.control == targets.Controls.detune then v = 1 end
    e.pos = v
  elseif M.pickup and p ~= nil and not held then
    local last = e.last
    e.last = v
    if abs(v - p) > 2 and not (last and (last - p) * (v - p) <= 0) then
      return                    -- not there yet
    end
  end
  e.last = v
  e.move(v)
  targets.moved(e.t, e.t.tg)
  e.left = position(e)
  synth.parameter_changed()   -- (synth requires this module)
end

function M.cc(ch, cc, value, from)
  if cc >= 120 then return false end    -- (the channel mode messages)
  local key = ch * 128 + cc
  if capture and now() >= capture.due then M.settle() end
  if M.listening() and nrpn.takes(ch, cc, from) then
    -- (a CC of an RPN's or NRPN's is many controls: learnt, each would move it)
    if capture == nil and cc == 6 then log("%s on channel %d is not learnt: midi.nrpn has what NRPNs move", nrpn.chosen(ch, from), ch) end
    return false
  end
  if M.listening() and (armed or not menu_control(cc)) then
    if not capture then
      capture = { due = now() + M.WindowMs * 1000, target = target, seen = {}, order = {} }
    end
    local s = capture.seen[key]
    if not s then
      s = { n = 0, values = {} }
      capture.seen[key] = s
      capture.order[#capture.order + 1] = key
    end
    s.n = s.n + 1
    if #s.values < 16 then s.values[#s.values + 1] = value end
    -- (a pedal seen while listening: the TGs get it too, so a pedal let go
    -- then ends its notes; but not a learnt one: they would not see it come up
    -- once the learning is over)
    return not pedal(cc) or map[key] ~= nil
  end
  local e = map[key]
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
  local list, err = ownfile.load(M.File)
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
        map[key], idle[key] = e, nil
        if mode ~= x.mode then e.file_mode = x.mode end
      else
        fault.warn(M.File:match("[^/]*$"), why)
        if not map[key] then idle[key] = x end
      end
    end
  end
end

function M.configure(cfg)
  M.pickup = cfg.midi.learn_pickup and true or false
end

config.on_change({ "midi.learn_pickup" }, M.configure)
hooks.on_release("learn", nil, function() M.set_mode(false) end)

return M
