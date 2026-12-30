-- rectake.lua: recordings written to their files while they are played (record.save = "background").
--
--   rectake.begin(t)        a file for a stretch of the recorder's frames, t.from to t.to (nil: it
--                           goes on until rectake.finish). At once, or as soon as the one before it
--                           is written: the recorder's loop holds it till then. true and its path (nil: it
--                           waits), or nil and why. t has more: settings (the record section, a copy),
--                           name (a file's, or nil), patch, patch_end (the performance's text as it
--                           began and as it ended, or nil), dry
--                           (what it took), ended = fn(t, frames, last, why), when it is written:
--                           frames 0 if there is nothing of it; last: no other file goes on with it; why: it ended
--                           by itself (rectake.Full: no room)
--   rectake.finish(to)      the one that goes on ends at that frame
--   rectake.abort()         the one being written is given up and its file removed, if its end was
--                           known from the start (a loop's save); true, or nil and why
--   rectake.recording()     the t that goes on, or nil
--   rectake.busy()          a file is being written, or waits to be; the MIDI file and the patch too
--   rectake.state()         "recording" (one goes on), "saving" (one is being finished) or nil
--   rectake.path()          the file being written, or nil
--   rectake.poll()          looks how it goes (record.lua's poll, every record.PollMs)
--   rectake.adopt(path)     one that a Lua that was reset had begun: watched until it is written
--   rectake.mend(volume)    what a power cut left there of a recording is put right, if anything is
--   rectake.place, say      record.lua's: place(settings, name) gives a path without its extension and
--                           its volume, or nil and why; say(line1, line2, line3) a line on the display
--
-- C++ writes (src/core/takewriter.h): a task beside the main loop, so nothing is muted and no note waits. A file
-- can end before it was to: at WAV's 4 GB another goes on with the next sample; if the card was slower than the
-- sound for longer than the loop holds, another begins from now, and Problems says so; if the volume is
-- full, or fails, that was the recording. The MIDI file and the patch are written after it, a little in each pass.

local ffi = require "ffi"
local native = require "native"
local card = require "card"
local fault = require "fault"
local hooks = require "hooks"
local jobs = require "jobs"
local lfs = require "lfs"
local recmidi = require "recmidi"
local storage = require "storage"
local log = require("util").logger("record")

local M = {}

M.Restarts = 3                  -- new files for a recording whose card is too slow, before it is given up
M.AtEnd = "-end.lua"           -- a patch's name, as it was at the end or the save, after the file's
M.Unfinished = "recording-unfinished.txt"       -- (C++'s: at the volume's root while one is written there)

local Done, Aborted, Failed = 2, 4, 3           -- md_record_info's save
local NoRoom, Slow, Length, Unmended = -7, -105, -106, -107     -- and its save_error, done,
local Nothing = -100                            -- or failed
M.Full = "no room"
M.Errors = {
  [NoRoom] = M.Full, [Slow] = "the card is too slow", [-104] = "a write failed (a card or drive taken out)",
  [Nothing] = "nothing recorded", [-101] = "a save is running", [-102] = "a bad name or format", [-103] = "no memory for the save",
  [Unmended] = "a recording that was cut off there is not put right yet (" .. M.Unfinished .. ", at its root)",
}

local info = ffi.new("md_record_info")
local waiting = {}              -- for the writer, in order
local now = nil                 -- being written
local open = nil                -- the one that goes on: now, or the last that waits
local companions = 0            -- recordings whose MIDI file or patch is still to be written
local mending = nil             -- the volume of a mend that runs

function M.recording() return open end
function M.busy() return now ~= nil or #waiting > 0 or companions > 0 end
function M.path() return now and now.path end
function M.state()
  if open then return "recording" end
  if M.busy() then return "saving" end
end

local function error_text(code) return M.Errors[code] or lfs.error_text(-code) end

local function time_text(frames, rate)
  local s = math.floor(frames / math.max(rate, 1))
  if s >= 3600 then return ("%d:%02d:%02d"):format(math.floor(s / 3600), math.floor(s / 60) % 60, s % 60) end
  return ("%d:%02d"):format(math.floor(s / 60), s % 60)
end

-- A take's MIDI file and patch, through the jobs (a little in each pass); then the drive may go, and saved: the
-- file's name, to say that it is
local function beside(t, from, to, rate, saved)
  local left, all = 1, true
  companions = companions + 1
  local function done(ok)
    left, all = left - 1, all and ok
    if left > 0 then return end
    companions = companions - 1
    if saved then M.say("Record", all and "Saved" or t.path and "WAV only" or "Not all saved", saved) end
    -- (another file may be written there by now)
    if not (now and now.volume == t.volume) then storage.hold(t.volume, false) end
  end
  local s = t.settings
  if s.midi ~= "off" and recmidi.keeping() then
    left = left + 1
    jobs.write_file(t.base .. ".mid", function()
      local bytes, short = recmidi.smf(from, to, rate, nil, jobs.pause("a recording's MIDI"), s.midi)
      if short then
        fault.warn("record", ("%s.mid: only its last %d messages were kept"):format(t.base, recmidi.Capacity))
      end
      return bytes
    end, done)
  end
  if t.patch then
    left = left + 1
    jobs.write_file(t.base .. ".lua", t.patch, done)
  end
  if t.patch_end and t.patch_end ~= t.patch then
    left = left + 1
    jobs.write_file(t.base .. M.AtEnd, t.patch_end, done)
  end
  done(true)
end

-- A mend begun, if a note there says that there is something to mend
local function look(volume)
  if card.on_card(volume) and (card.mode() ~= "normal" or native.md_sdram_state() ~= 0) then return false end
  if lfs.absent(volume .. "/" .. M.Unfinished) then return false end
  if native.md_record_mend(volume) ~= 0 then return false end
  mending = volume
  return true
end

local function ended(t, frames, last, why)
  if open == t then open = nil end
  if t.ended then hooks.call({ owner = nil, timed = false }, "record: a take's end", t.ended, t, frames, last, why) end
end

-- The next that waits, if the writer is free: its path, or nil and why. mended: the volume whose mend has just
-- ended, not looked at again (if it failed, its note is there still, and C++ refuses the take: Unmended)
-- STEPS: 1 a recording that was cut there put right, 2 this one begun, 3 written, 4 its MIDI file and patch; cut after 2: 1 at the next start; retry: 1 once, else this one is refused
local function go_on(mended)
  while not now and not mending and waiting[1] do
    local t = waiting[1]
    local s = t.settings
    local base, volume = M.place(s, t.name)
    if base and volume ~= mended and look(volume) then return end       -- (first: there is one note to a volume)
    table.remove(waiting, 1)
    local why = volume
    if base and t.to and t.to <= t.from then why, t.told = "nothing recorded", false     -- (a stop at once)
    elseif base then
      t.base, t.volume = base, volume
      if not s.audio then       -- (its MIDI file and patch alone, once its end is known)
        now = t
        storage.hold(volume, true)
        return base .. (s.midi ~= "off" and ".mid" or ".lua")
      end
      local r = native.md_record_take(base .. ".wav", s.format == "16" and 1 or 0,
        ("MiniDexed recording, %s, %s, %s"):format(t.dry and "dry" or "mix",
          require("hardware").name(), require("hardware").session_name or "-"),
        "MiniDexed " .. tostring((package.loaded.buildinfo or require "buildinfo").describe), t.from, t.to or -1)
      if r == 0 then
        t.path, now = base .. ".wav", t
        storage.hold(volume, true)
        log("%s %s", t.to and "saving" or "recording to", t.path)
        return t.path
      end
      why = error_text(r)
    end
    ended(t, 0, true)
    if t.told then fault.warn("record", "not recorded: " .. tostring(why)) end
    if not waiting[1] then return nil, why end
  end
end

function M.begin(t)
  waiting[#waiting + 1] = t
  if not t.to then open = t end
  local path, why = go_on()
  t.told = true                 -- (from here on nobody waits for the answer)
  if not path and why then return nil, why end
  return true, path
end

function M.finish(to)
  local t = open
  if not t then return end
  open = nil
  t.to = math.max(to, t.from)
  if t == now and t.path then native.md_record_take_end(t.to) end
end

function M.abort()
  if not now then return nil, "no save is running" end
  if not now.window then return nil, "it is written as it plays: record.stop ends it" end
  native.md_record_abort()
  return true
end

-- Another file for the rest of t, from a frame on
local function another(t, from)
  local n = {}
  for k, v in pairs(t) do n[k] = v end
  n.from, n.path, n.base, n.volume, n.name, n.told = from, nil, nil, nil, nil, true
  table.insert(waiting, 1, n)
  if open == t then open = n end
  return n
end

local function written(t, i)
  local rate, good, code = i.take_rate, i.take_good, i.save_error
  local name = t.path:match("[^/]*$")
  if t.adopted then
    storage.hold(t.volume, false)
    log("%s: %s, ended by a reset", t.path, time_text(good, rate))
    return
  end
  local last, saved, cut = true, nil, nil
  if i.save == Aborted then
    if code ~= 0 then fault.warn("record", ("%s: aborted, but not removed: %s"):format(t.path, error_text(code)))
    else log("save %s aborted", t.path) end
    M.say("Record", "Aborted", code ~= 0 and "The file stays" or "")
  elseif i.save == Done and code == 0 then
    log("saved %s: %s, %.1f MB", t.path, time_text(good, rate), i.save_done / 1048576)
    saved = name                -- (said once all of it is)
  elseif i.save == Done and code == Length then
    log("%s: %s, as much as a WAV file holds: the next goes on with it", t.path, time_text(good, rate))
    last = false
    another(t, t.from + good)
  elseif code == Nothing then
    log("%s: nothing recorded, no file", t.path)
  else
    local text = good == 0 and ("%s: not recorded: %s"):format(t.path, error_text(code))
      or ("%s ended early: %s. It has %s"):format(t.path, error_text(code), time_text(good, rate))
    if code == Slow and i.save == Done and open == t and (t.restarts or 0) < M.Restarts then
      last = false
      local n = another(t, native.md_record_mark())
      n.restarts = (t.restarts or 0) + 1
      text = text .. ". Another file goes on from now"
    end
    cut = error_text(code)
    fault.warn("record", text)
    M.say("Record", last and "Cut short" or "A gap", error_text(code))
  end
  if i.save_clips > 0 then log.warn("%s: %d samples clipped (16-bit)", t.path, i.save_clips) end
  if good > 0 and i.save ~= Aborted then
    beside(t, t.from, t.from + good, rate, saved)
  else
    storage.hold(t.volume, false)
  end
  ended(t, i.save ~= Aborted and good or 0, last, cut)
end

function M.poll()
  if not now and not mending and #waiting == 0 then return end
  native.md_record_status(info)
  local mended
  if mending and info.save ~= 1 then
    if info.take == 2 and info.save == Done then
      local file = ffi.string(native.md_record_save_file())
      fault.warn("record", info.take_good > 0
        and ("%s: cut off as it was written (the power, or the card): it has %s"):format(file, time_text(info.take_good, info.take_rate))
        or ("%s: cut off as it began (the power, or the card): removed"):format(file))
    elseif info.take == 2 and info.save == Failed then
      fault.warn("record", ("%s: a recording that the power cut off is not put right: %s"):format(mending, error_text(info.save_error)))
    end
    mended, mending = mending, nil
  end
  local t = now
  if t and not t.path then      -- (record.audio = false: nothing but its end is waited for)
    if t.to then
      now = nil
      beside(t, t.from, t.to, info.rate, t.base:match("[^/]*$"))
      ended(t, t.to - t.from, true)
    end
  elseif t and info.save ~= 1 then
    now = nil
    written(t, info)
  end
  go_on(mended)
end

function M.adopt(path)
  open, waiting = nil, {}
  now = { path = path, volume = path:match("^(%w+:)"), adopted = true, from = 0, to = 0 }
  storage.hold(now.volume, true)
end

function M.mend(volume)
  if not now and not mending then look(volume) end
end

hooks.on("storage.changed", function(volume, mounted)
  if mounted then M.mend(volume) end
end)

return M
