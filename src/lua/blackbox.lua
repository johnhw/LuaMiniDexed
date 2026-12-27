-- blackbox.lua: what went wrong lately, and what came before a crash.
--
--   blackbox.add(a, b)         a script's own event in it (two whole numbers); blackbox.Texts.script
--                              says what they are
--   blackbox.events([last])    { { time = s since the start, kind =, count =, a =, b =, text = }, ... },
--                              oldest first: this boot's, or (last true) the last boot's
--   blackbox.text([last])      the same as lines, then the end of the log
--   blackbox.last_end()        how the last boot ended: "well", "badly", or nil (not known: a power
--                              cut leaves nothing). Then C++'s word for it: "crashed", "hung", "power dip"
--                              or "unsaid" (a reset by hand, or a hang that nothing could mark)
--   blackbox.chunk_times([since])  how the audio's chunks took: { count =, late =, p50 =, p99 =, p999 =,
--                              bins = }: late: over the time there is; p99: the percent of that
--                              time that 99% of them were under (200: more than one and a half). since:
--                              an earlier result, for those after it
--
-- C++ keeps it (support/blackbox.h) where a reset leaves it: up to some 1500 events (100 on a 32-bit
-- Pi) and the end of the log. Events are for what explains trouble, not for what
-- goes on all the time: late sound, slow passes of the main loop, what was loaded, the CPU guard,
-- errors, resets.
--
-- After a crash or a hang the next boot writes both to M.File, for a person to read or send (the one
-- before it is kept as M.OldFile; a read-only card: the console's "blackbox last" shows it).
-- And while MiniDexed runs, sound that came late and input that was lost, which
-- nothing said before, are a problem the first time (fault.warn), then a line in the log at most
-- every M.SayEvery seconds.

local ffi = require "ffi"
local native = require "native"
local fault = require "fault"
local files = require "files"
local sched = require("sched").own
local hooks = require "hooks"
local config = require "config"
local card = require "card"
local lfs = require "lfs"
local jobs = require "jobs"
local performance = require "performance"
local log = require("util").logger("blackbox")

local M = {}

M.File = "SD:/minidexed-crash.log"
M.OldFile = "SD:/minidexed-crash-old.log"
M.WatchMs = 1000
M.SayEvery = 60                 -- s

-- What each kind's two numbers are, as string.format has them (a, then b); a function gives the text
M.Texts = {
  boot = "the start (safe boot level %d)",
  late = "the sound came late: a chunk took up to %d us; %d late so far",
  refused = "the sound device had no room for a chunk (%d us); %d so far",
  ["not finite"] = "a sound that was no number was silenced (%d us); %d so far",
  ["slow pass"] = "the main loop took %d us (Lua %d of them): notes waited",
  reset = function(a) return a == 1 and "a full reset, in safe mode" or "a full reset" end,
  ["audio stopped"] = "the audio stopped",
  load = "performance: bank %d, number %d",
  guard = "the CPU guard: %d notes per TG (%d C)",
  problem = function(_, b) return ("a problem or an error, number %d: the log has it"):format(b) end,
  lost = "input was lost, a queue was full: %d, %d so far",
  drive = function(a, b)
    return ("USB drive %d: %s"):format(a, b > 0 and "mounted" or b == 0 and "not readable" or "taken out")
  end,
  script = "a script's: %d, %d",
}

function M.add(a, b)
  native.md_box_add("script", a or 0, b or 0)
end

function M.last_end()
  local e = ffi.string(native.md_box_last_end())
  if e == "cut" then return nil end
  return e == "well" and e or "badly", e
end

local function describe(kind, a, b)
  local text = M.Texts[kind]
  if type(text) == "function" then return text(a, b) end
  return text and text:format(a, b) or ("%s: %d, %d"):format(kind, a, b)
end

function M.events(last)
  local most = native.constants.BoxEvents
  local buf = ffi.new("md_box_event[?]", most)
  local list = {}
  for i = 1, native.md_box_events(last and 1 or 0, buf, most) do
    local e = buf[i - 1]
    local kind = ffi.string(native.md_box_kind(e.kind))
    list[i] = { time = e.time / 1000, kind = kind, count = e.count, a = e.a, b = e.b,
                text = describe(kind, e.a, e.b), at = i }
  end
  table.sort(list, function(x, y)
    if x.time ~= y.time then return x.time < y.time end
    return x.at < y.at
  end)
  return list
end

-- As the log's times: 01:02:03.45
local function clock_text(s)
  return ("%02d:%02d:%05.2f"):format(math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end

function M.text(last)
  local out = {}
  for _, e in ipairs(M.events(last)) do
    out[#out + 1] = ("%s  %s%s"):format(clock_text(e.time), e.text,
                                        e.count > 1 and (" (%d within a second)"):format(e.count) or "")
  end
  if #out == 0 then out[1] = "(no events)" end
  local size = native.constants.BoxLogSize
  local buf = ffi.new("char[?]", size)
  local text = ffi.string(buf, native.md_box_log(last and 1 or 0, buf, size))
  -- (without the colours a panic is written in; nor bytes that came through a reset damaged)
  text = text:gsub("\27%[[%d;]*m", ""):gsub("[%z\1-\8\11-\31\127]", "?")
  return table.concat(out, "\n") .. "\n\nThe end of the log:\n\n" .. text .. "\n"
end

function M.chunk_times(since)
  local n = native.md_audio_chunk_times(nil, 0)
  local buf = ffi.new("uint32_t[?]", n)
  native.md_audio_chunk_times(buf, n)
  local t = { bins = {}, count = 0 }
  for i = 1, n do
    -- (they wrap, after some years)
    t.bins[i] = buf[i - 1] - (since and since.total[i] or 0)
    t.count = t.count + t.bins[i]
  end
  t.total = {}
  for i = 1, n do t.total[i] = buf[i - 1] end
  t.late = t.bins[n - 1] + t.bins[n]
  local function percentile(p)
    local seen = 0
    for i = 1, n do
      seen = seen + t.bins[i]
      if seen >= p * t.count then return i <= 10 and i * 10 or i == 11 and 150 or 200 end
    end
  end
  t.p50, t.p99, t.p999 = percentile(0.5), percentile(0.99), percentile(0.999)
  return t
end

-- What has gone wrong unheard of so far (the tests give their own). With no sound device
-- every chunk is late, and nobody hears it
function M.sense()
  local silent = config.current.sound.device == "null" or native.md_audio_failed() ~= 0
  return { late = silent and 0 or native.md_audio_underruns(),
           refused = silent and 0 or native.md_audio_dropped(),
           lost = native.md_ev_dropped() }
end

local Said = {
  late = "the sound came late, and was silent for a moment: %d times",
  refused = "the sound device had no room for the sound: %d times",
  lost = "input was lost, more came than could be taken: %d messages",
}
local seen = {}                 -- [what] = { n = when last looked, said = then said, at = when (us) }

-- One look (the boot starts it every M.WatchMs)
function M.look()
  local now = M.sense()
  for what, text in pairs(Said) do
    local s = seen[what]
    local n = now[what]
    if not s then
      s = { n = n, said = n }
      seen[what] = s
    end
    if n < s.n then s.n, s.said = n, n end
    if n > s.n and what == "lost" then native.md_box_add("lost", n - s.n, n) end
    s.n = n
    if n > s.said and (not s.at or sched.now() - s.at >= M.SayEvery * 1e6) then
      local line = text:format(n - s.said)
      if s.at then log.warn("%s", line) else fault.warn(what == "lost" and "input" or "sound", line) end
      s.said, s.at = n, sched.now()
    end
  end
end

-- What the last boot left, to the card. why: its reason ("": none, then last_end's word). done(ok, err)
-- STEPS: 1 the last file put aside, 2 the new one written; cut after 1: the last is in OldFile, this one is lost; retry: none
function M.save_last(why, word, done)
  local found, build = pcall(require, "buildinfo")      -- (made at build time; that boot's too, most likely)
  local head = ("What came before MiniDexed stopped and started again.\nWhy: %s\nThis build: %s\n"
                .. "(times: hours, minutes and seconds since that start)\n\n")
               :format(why ~= "" and why or word == "unsaid" and "not known: a hang, or a reset by hand" or word, found and build.describe or "?")
  local text = head .. M.text(true)
  jobs.write_file(M.File, function()
    if files.beside(lfs.attributes, M.File) then files.beside(lfs.replace, M.File, M.OldFile) end
    return text
  end, done)
end

-- What came before the last boot's end, if that was a bad one, to the card (main.lua: once the
-- start-up performance plays)
function M.keep_last()
  local how, word = M.last_end()
  if native.restarted or how ~= "badly" then return end
  if card.locked() then
    log("what came before the last boot's end: the console's \"blackbox last\"")
    return
  end
  M.save_last(ffi.string(native.md_boot_reason()), word, function(ok, err)
    if ok then
      log("what came before the last boot's end: %s", M.File)
    else
      log.warn("%s cannot be written: %s", M.File, tostring(err))
    end
  end)
end

-- The boot step
function M.start()
  if not native.restarted then
    native.md_box_add("boot", native.md_boot_level(), 0)
    local how, word = M.last_end()
    if how == "badly" and word == "unsaid" then
      log.warn("the last boot ended with no word: a hang, or a reset by hand")
    end
  end
  seen = {}
  sched.every(M.WatchMs, function() fault.call("blackbox", M.look) end)
  hooks.on("performance.applied", function()
    local at = performance.where()
    native.md_box_add("load", at.bank or 0, at.id or 0)
  end, { owner = false, name = "blackbox" })
  hooks.on("storage.changed", function(volume, mounted)
    native.md_box_add("drive", tonumber(volume:match("%d")) or 1, mounted and 1 or mounted == false and 0 or -1)
  end, { owner = false, name = "blackbox" })
end

return M
