-- record.lua: recording the output to memory as it plays, saved as a WAV file.
--
--   record.boot(cfg)           the boot step: what was held forgotten, then
--                              configure
--   record.configure(cfg)      the record section (config.lua): the mode, its
--                              length and the memory for it; a loop starts
--   record.start()             once: from empty; loop: from empty again.
--                              true, or nil and why. In the background, while
--                              one is recorded: it ends, and another file goes
--                              on with the next sample
--   record.stop([save])        stops recording; once: then saves, if
--                              record.save_on_stop (save true: saves whatever
--                              the mode and that say). true, or nil and why
--   record.toggle()            stops, if it records; saves what it holds, if that is not saved;
--                              else starts: pressed again and again, it loses nothing
--   record.unsaved()           the seconds held that a start, or another mode, would lose; nil: none
--   record.save([name])        writes what is held (loop: the last
--                              record.seconds) to a new file, NAME.wav in
--                              the folder (default: the next free
--                              NNNN.wav, one more than the highest in any
--                              session's folder: recnumber.lua; a name
--                              already there is refused). The sound is
--                              muted and the instrument waits until it is
--                              written (about 2 s a minute of stereo, on a
--                              card with large clusters; half that as
--                              16-bit). true and the file's path, or nil
--                              and why
--   record.finish()            what is written as it is recorded ends here
--                              (a reboot asks for it, then waits for the file)
--   record.abort()             stops a save; its file is removed, what was
--                              recorded is kept (save it again)
--   record.status()            { mode, state, seconds (held), max_seconds,
--                              midi (MIDI messages kept: record.midi),
--                              source ("mix" or "dry": what it takes),
--                              recorded (seconds since the start: a loop's
--                              more than it holds), peak, clips, file (the
--                              last saved), next_file (where the next save
--                              goes), card_mhz (the SD card's bus:
--                              50 with cmdline.txt's sdfast=1), saving =
--                              { done, total, file, preparing (0-1: the
--                              file's space reserved so far, before the first
--                              byte is written; else nil) } while saving,
--                              writing: the file that a recording goes to
--                              as it is made (record.save = "background"),
--                              room (seconds that a recording from a start to a
--                              stop can still last: what the volume has free, or the
--                              memory; nil: not known, or a loop's),
--                              cut (the last one ended by itself: why; till
--                              the next start) }; state:
--                              "off", "idle", "recording", "full" (once:
--                              the memory filled), "held" (stopped, not saved
--                              since), "saving", "saved"
--
-- record.save = "background" (rectake.lua): nothing is muted, and nobody waits for a save. Once: the file is begun
-- at the start and written as it is recorded, as long as there is room; a stop ends it, and there is no other
-- save. Loop: a save writes the last record.seconds while the recorder goes on; the next save begins where
-- it ended, with no gap. The recorder is then always a loop, M.BackgroundMB larger, which bridges the card's
-- pauses. A panic does not touch it. A change of the setting holds from the next recording.
--
-- With "stop", a loop goes on, from empty, once a save is done. After one aborted or failed
-- it waits, stopped, holding what was recorded, until that is saved or
-- record.start() starts it from empty.
--
-- C++ (core/recording.h) does the copying, the memory and the writing; this
-- decides what, when, where and in which format, and says how it went: the
-- hook point record.changed (state, status) runs at each change of state,
-- and a failed save is a problem (fault.warn). A reset (Lua started again)
-- forgets what was held: a reset is meant to bring the instrument back to a
-- known state quickly. While a save runs, a panic message (CC 120 or 123,
-- System Reset) aborts it, if record.abort_on_panic.
--
-- The folder: record.naming "auto", recordings/NAME/SESSION
-- (hardware.name() and hardware.session_name: recordings/tiger/acre-ruby,
-- the session new each boot); "basic", recordings; "custom", record.path.
--
-- Where: record.target "auto" uses the first USB drive if one is plugged in
-- (storage.lua mounts it), else the card; "SD:", "USB:", "USB2:" or "USB3:" that
-- one only. While the card is read-only (boot.mode), or has no room in RAM (boot.sdram), a save needs a drive;
-- without one it is refused, and what was recorded is kept until there is.
--
-- With record.midi, the MIDI that came in ("in"), what each TG was given
-- ("out") or both, is kept as it is recorded (recmidi.lua) and saved beside
-- the WAV as a MIDI file, NAME.mid, the same window of time (loop: what the
-- WAV keeps); with record.patch, the performance as it was at the start
-- (once: the start; loop: since the last save, or the configure) as
-- NAME.lua, and if it is another by then, as it is at the save (once in the
-- background: at the stop) as NAME-end.lua. Written when the WAV's save has finished. With
-- record.audio false no WAV is written: the recorder still runs (its
-- memory and clock set the window), and a save writes the other two at
-- once, with no wait.
--
-- The notes on how it was designed and measured: notes/recording.md.

local ffi = require "ffi"
local native = require "native"
local asleft = require "asleft"
local card = require "card"
local config = require "config"
local display = require "display"
local hooks = require "hooks"
local sched = require("sched").own
local fault = require "fault"
local lfs = require "lfs"
local performance = require "performance"
local util = require "util"
local log = util.logger("record")
-- Menu is required where used: it requires actions, which requires this module.

local M = {}

M.MendMs = 5000                 -- after the start: a recording that the power cut off is looked for
M.LookMs = 1000                 -- after the start: the recordings there are counted
M.PollMs = 100                  -- how often a save and the state are looked at
M.SayRoom = 3600                -- a start says how long there is room for, if it is less than so many seconds
M.Root = "recordings"           -- record.naming auto and basic: the folder they are in
M.Prefix = ""                   -- before the files' numbers: 0001.wav, ...
M.Digits = 4                    -- (more past 9999)
M.KeepFreeKB = 4096             -- of a volume, that a recording leaves (CGrowFile::KeepFree)
M.BackgroundMB = 16             -- memory beside a loop's own, for the card's pauses (stereo: 43 s, and one
                                -- on a Pi 4 paused for up to 2.7)

local info = ffi.new("md_record_info")
local settings = { mode = "off" }
local last_state = nil
local last_file = nil
local cut = nil                 -- { why, seconds }: the last take ended by itself (no room, a card that failed)
local waiting = nil             -- the settings (configure's cfg) whose mode, length or memory
                                -- waits until what is held is saved (or a start)
local saving_file = nil
local recording_dry = false      -- what the recorder takes: the dry mix (since its start)
local saved = false             -- what is held was saved (since it was recorded)
local background = false        -- record.save, as the recorder was set up
local held_seconds = 0          -- background, a loop: what a save keeps
local mark = 0                  -- background, a loop: the frame that a save goes back to at the most
local recmidi = require "recmidi"
local recnumber = require "recnumber"
local rectake = require "rectake"
local midi_pending = nil         -- { path, bytes }: the MIDI file, written when the WAV is
local making = nil               -- the work that makes it (make_midi)
local patch_text = nil           -- the performance at the start (record.patch)
local patch_pending, patch_end_pending = nil, nil       -- { path, bytes }: as midi_pending

-- C++'s save errors (md_record_info's save_error) as text
local SaveErrors = {
  [-100] = "nothing recorded", [-101] = "a save is running",
  [-102] = "too long for a WAV file", [-103] = "no memory for the save",
  [-104] = "a write failed (a full card, or one taken out)",
}
local function save_error(code)
  if SaveErrors[code] then return SaveErrors[code] end
  if code == -7 then return "not enough room" end
  return lfs.error_text(-code)
end

-- A message on the display: the save's progress, its end
local function say(menu, param, value, ms)
  fault.call("record", display.message, menu, param, value or "", ms)
end

local function status_now()
  native.md_record_status(info)
  return info
end

local RecorderStates = { [0] = "idle", "recording", "full", "held" }

local function state_of(i)
  if settings.mode == "off" then return "off" end
  if background then
    local s = rectake.state()
    if s then return s end
    if settings.mode == "loop" and i.state == 1 then return "recording" end
    return saved and (last_file and "saved" or "idle") or settings.mode == "loop" and "held" or "idle"
  end
  if saving_file == nil and i.take ~= 0 then i.save = 0 end     -- (not a save of this kind: a mend)
  -- (a save just ended is one until poll has seen how: not "held" meanwhile)
  if i.save == 1 or saving_file then return "saving" end
  local s = RecorderStates[i.state] or "idle"
  if (s == "held" or s == "full") and saved then return "saved" end
  return s
end

-- While a save's file has its space reserved (slow on a card of small
-- clusters), before the first byte: how far, 0-1; else nil
local function preparing(i)
  if i.take ~= 0 then return end
  if i.save == 1 and i.save_done == 0 and i.save_reserved < i.save_total then
    return i.save_reserved / i.save_total
  end
end

function M.status()
  local i = status_now()
  local rate = i.rate > 0 and i.rate or 48000
  local t = {
    mode = settings.mode,
    state = state_of(i),
    seconds = i.frames / rate,
    max_seconds = i.limit / rate,
    recorded = i.total / rate,
    peak = i.peak,
    midi = recmidi.count(),
    clips = i.clips,
    source = recording_dry and "dry" or "mix",  -- (what this recording took)
    file = last_file,
    next_file = M.next_file(),
    card_mhz = native.md_card_mhz(),
    room = M.room(i),
    cut = cut and cut.why,
  }
  if background then
    local open = rectake.recording()
    if open then
      t.seconds, t.max_seconds = math.max(i.total - open.from, 0) / rate, 0     -- (0: while there is room)
      t.writing = rectake.path()
    else
      if settings.mode == "loop" then
        t.seconds = math.min((i.total - mark) / rate, held_seconds)
        t.max_seconds = held_seconds
      else
        t.seconds, t.max_seconds = i.take == 1 and i.take_good / rate or 0, 0
      end
      if rectake.busy() then
        t.saving = { done = i.save_done, total = math.max(i.save_total, i.save_done), file = rectake.path() }
      end
    end
    if settings.mode == "once" then t.recorded = t.seconds end
  elseif i.save == 1 or saving_file then
    t.saving = { done = i.save_done, total = i.save_total, file = saving_file,
                 preparing = preparing(i) }
  end
  return t
end

local volume                    -- (below)

-- How long a recording that is started now, or goes on, can last: in seconds; nil: not known, or a loop
function M.room(i)
  if settings.mode ~= "once" then return nil end
  i = i or status_now()
  local rate = i.rate > 0 and i.rate or 48000
  local most = not background and i.limit > 0 and i.limit / rate or nil
  local vol = settings.audio and volume(settings)
  local kb = vol and native.md_fs_free_kb(vol) or -1
  if kb >= 0 then
    kb = math.max(kb - M.KeepFreeKB, 0)
    local seconds = kb * 1024 / (rate * i.channels * (settings.format == "16" and 2 or 4))
    most = math.min(most or seconds, seconds)
  end
  return most
end

local function changed(state)
  if state == last_state then return end
  last_state = state
  if hooks.lists["record.changed"] then hooks.run("record.changed", state, M.status()) end
end

-- The performance as the recording starts, kept for its .lua file; one being
-- loaded, once it is (part of each till then). turn: the recording it is for
local patch_turn = 0
local function take_patch(turn, of, field)      -- (of: a take in the background, whose field gets it)
  if not of and turn ~= patch_turn then return end      -- (another has started)
  if performance.loading() then
    sched.after(20, take_patch, turn, of, field)
    return
  end
  local ok, text = pcall(performance.text)
  if not ok then log.warn("the patch: %s", tostring(text))
  elseif of then of[field] = text
  else patch_text = text end
end

-- The take that goes on in the background ends at a frame, with the performance as it is now
local function finish_take(to)
  local t = rectake.recording()
  if t and t.settings.patch then take_patch(0, t, "patch_end") end
  rectake.finish(to)
end

-- The recorder started (from empty), from the source set now: a change of
-- record.source waits for the next start. Whether it started.
local function begin()
  recording_dry = native.md_record_dry(settings.source == "dry" and 1 or 0) == 1
  if settings.source == "dry" and not recording_dry then
    log.warn("record.source = dry: the stereo output only; recording the output")
  end
  if settings.midi ~= "off" then
    recmidi.start(settings.mode == "loop", settings.midi ~= "out", settings.midi ~= "in")
  else
    recmidi.stop()
  end
  patch_text, patch_turn = nil, patch_turn + 1
  if settings.patch then take_patch(patch_turn) end
  return native.md_record_start() == 1
end

-- In the background: the recorder's loop, which then always runs, from empty
local function begin_ring()
  recording_dry = native.md_record_dry(settings.source == "dry" and 1 or 0) == 1
  if settings.midi ~= "off" then recmidi.start(true) else recmidi.stop() end
  mark = 0
  if native.md_record_start() ~= 1 then return false end
  patch_text, patch_turn = nil, patch_turn + 1
  if settings.mode == "loop" and settings.patch then take_patch(patch_turn) end
  return true
end

-- The settings (resolved: config.lua). The mode, the length and the reserve
-- set the memory and start again (what was held is forgotten); the others
-- apply to the next save.
-- Another record.save lets nothing go: it holds once what is recorded now is saved.
local memory_key, memory_save, memory_mode, memory_seconds
local waiting_key               -- (the mode and length that wait, or the same as before)
local function unsaved(i)
  if background then
    return rectake.busy() or settings.mode == "loop" and not saved and i.total > mark
  end
  return not saved and i.frames > 0
end

-- What is left for others (-1: a third of it all, what they have by now counted): a kernel with synths beside the DX7
-- has sounds that need it. On a Pi with 512 MB a loop of 15 minutes left them none
local function reserve_mb()
  if settings.reserve_mb >= 0 then return settings.reserve_mb end
  return #require("cores").list > 1 and -1 or 0
end

function M.configure(cfg)
  settings = util.copy(cfg.record)
  native.md_record_abort_on_panic(settings.abort_on_panic and 1 or 0)
  local key = ("%s %s %s"):format(settings.mode, settings.seconds, settings.reserve_mb)
  if key == memory_key and settings.save == memory_save then waiting = nil return end
  local i = status_now()
  -- (a save reads the memory; if it fails, what is held is kept: also from the next change of
  -- something else. Another mode or length lets go what is held, whatever waited: the menu has asked)
  if rectake.busy() or i.save == 1 and i.take == 0 or waiting and key == waiting_key
      or key == memory_key and unsaved(i) then
    waiting, waiting_key = cfg, key
    settings.save = memory_save
    if background then settings.mode, settings.seconds = memory_mode, memory_seconds end        -- (as it runs)
    log("the new mode, length or way of saving waits until what is held is saved")
    return
  end
  waiting = nil
  memory_key, memory_save, memory_mode, memory_seconds = key, settings.save, settings.mode, settings.seconds
  background = settings.mode ~= "off" and settings.save == "background"
  if settings.mode == "off" then
    recmidi.stop()
    native.md_record_clear()
    native.md_record_alloc(0, 0)        -- (its memory, for others)
    native.md_record_configure(0, 0)
    changed("off")
    return
  end
  -- (the recorder stopped and emptied first: it takes no new memory, mode
  -- or length while it runs, and a loop always runs)
  recmidi.stop()
  native.md_record_clear()
  if background then
    local i = status_now()
    local extra = M.BackgroundMB * 1048576 / 4 / i.channels / math.max(i.rate, 1)
    local want = settings.mode == "loop" and settings.seconds or 0
    local got = native.md_record_alloc(want + extra, reserve_mb())
    held_seconds = math.max(math.min(got - extra, want), 0)
    if got < extra or want > 0 and held_seconds == 0 then
      fault.warn("record", "no memory for recording (record.reserve_mb)")
    elseif held_seconds + 0.5 < want then
      log.warn("%d s of memory, not record.seconds' %d", held_seconds, want)
    end
    native.md_record_configure(1, 0)
    saved = true                -- (nothing is, yet: a loop's first frames change that)
    log("%s, in the background, %s", settings.mode == "loop" and ("loop, %g s"):format(held_seconds) or settings.mode,
        settings.format)
    begin_ring()
    if settings.mode == "loop" then saved = false end
    changed(state_of(status_now()))
    return
  end
  local got = native.md_record_alloc(settings.seconds, reserve_mb())
  if got <= 0 then
    fault.warn("record", "no memory for recording (record.reserve_mb)")
  elseif got + 0.5 < settings.seconds then
    log.warn("%d s of memory, not record.seconds' %d", got, settings.seconds)
  end
  local seconds = math.min(got, settings.seconds)
  if native.md_record_configure(settings.mode == "loop" and 1 or 0, seconds) ~= 1 then
    log.warn("the recorder kept its mode and length: it would not stop")
  end
  saved = false
  log("%s, %g s, %s", settings.mode, seconds, settings.format)
  if settings.mode == "loop" then begin() end
  changed(state_of(status_now()))
end

local function apply_waiting()
  local cfg = waiting
  waiting = nil
  M.configure(cfg)
end

-- What is held is saved: the settings that waited for it, and a loop from empty
local function done()
  saved = true
  if waiting then
    apply_waiting()
  elseif settings.mode == "loop" then
    begin()
    saved = false
  end
end

local poll                      -- (below)

-- In the background. A take's end (rectake.lua): what is told of it, and the settings that waited
local function take_ended(t, frames, last, why)
  if why and last then cut = { why = why, seconds = frames / math.max(status_now().rate, 1) } end
  if frames > 0 then last_file = t.path or t.base .. (t.settings.midi ~= "off" and ".mid" or ".lua") end
  if t.window and (frames == 0 or why and last) then   -- (a drive pulled or full half way too: all of it)
    mark = math.min(mark, t.mark)       -- (what is still held of it can be saved again)
    return
  end
  if last then saved = true end
end

local ready, start_wanted = false, false       -- the recorder is set up (M.boot); a start came before
local function start_take()
  if status_now().state ~= 1 and (rectake.busy() or not begin_ring()) then
    return nil, rectake.busy() and "a save is running" or "no memory for recording"
  end
  if settings.midi ~= "off" and not recmidi.keeping() then recmidi.start(true) end
  local was = recording_dry
  recording_dry = native.md_record_dry(settings.source == "dry" and 1 or 0) == 1
  local from = native.md_record_mark()
  if recording_dry ~= was then from = from + config.audio_chunk(config.current) end     -- (one may be under way)
  if settings.mode == "loop" then
    mark = from
    patch_text, patch_turn = nil, patch_turn + 1
    if settings.patch then take_patch(patch_turn) end
    saved = false
    return true
  end
  local t = { from = from, settings = util.copy(settings), dry = recording_dry, ended = take_ended }
  if settings.patch then take_patch(0, t, "patch") end
  -- (first: a start with nowhere to write leaves the one that runs alone)
  local ok, why = volume(settings)
  if not ok then return nil, why end
  finish_take(from)
  ok, why = rectake.begin(t)
  if not ok then return nil, why end
  saved = false
  return true
end

local function save_window(name)
  if settings.mode ~= "loop" then
    if rectake.recording() then return nil, "it is saved as it is recorded: a stop ends it" end
    return nil, rectake.busy() and "a save is running" or "nothing recorded"
  end
  if rectake.busy() then return nil, "a save is running" end
  local i = status_now()
  local from = math.max(mark, i.total - math.floor(held_seconds * i.rate))
  if i.total <= from then return nil, "nothing recorded" end
  local t = { from = from, to = i.total, settings = util.copy(settings), dry = recording_dry, patch = patch_text,
              name = name, window = true, mark = mark, ended = take_ended }
  if settings.patch then take_patch(0, t, "patch_end") end
  local ok, path = rectake.begin(t)
  if not ok then return nil, path end
  mark = i.total                -- (the next has no overlap, and no gap)
  patch_text, patch_turn = nil, patch_turn + 1
  if settings.patch then take_patch(patch_turn) end
  return true, path
end


local function time_text(sec) return ("%d:%02d"):format(math.floor(sec / 60), sec % 60) end
-- A recording began: how long it can last, if that is not long
local function begun()
  cut = nil
  local room = M.room()
  if room and room < M.SayRoom then
    say("Record", "Recording", room < 60 and ("Room: %d s"):format(room) or ("Room: %d min"):format(room / 60), 3000)
  end
end

function M.start()
  if not ready then             -- (a script's, as the start-up performance plays: as soon as it can)
    if config.get("record.mode") == "off" then return nil, "recording is off (record.mode)" end
    start_wanted = true
    return true
  end
  if settings.mode == "off" then return nil, "recording is off (record.mode)" end
  start_wanted = false
  if waiting and not background and rectake.busy() then        -- (the take of before a reset is being finished: then)
    start_wanted = true
    say("Record", "Waits", "A take ends")
    return true
  end
  if background then
    if waiting and not rectake.busy() then apply_waiting() end
    if background then
      local ok, why = start_take()
      if ok then begun() end
      changed(state_of(status_now()))
      return ok, why
    end
  end
  local i = status_now()
  if i.save == 1 and i.take == 0 then return nil, "a save is running" end
  if saving_file then poll() end        -- (a save just ended: its files and its end first)
  if waiting then
    apply_waiting()
    if background then return M.start() end
  end
  if not begin() then return nil, "no memory for recording" end
  saved = false
  begun()
  changed("recording")
  return true
end

function M.stop(save)
  if start_wanted then                  -- (one that waits: not now)
    start_wanted = false
    return true
  end
  local i = status_now()
  if background and settings.mode ~= "loop" then
    if not rectake.recording() then return nil, "not recording" end
    finish_take(i.total)
    changed(state_of(i))
    return true
  end
  if i.state ~= 1 and i.state ~= 2 then return nil, "not recording" end
  native.md_record_stop()
  if not background then recmidi.pause() end
  changed(state_of(status_now()))
  if save or (settings.mode == "once" and settings.save_on_stop) then return M.save() end
  return true
end

function M.finish()
  if background then finish_take(status_now().total) end
end

function M.toggle()
  if start_wanted then return M.stop() end
  if background and settings.mode ~= "loop" then
    if rectake.recording() then return M.stop() end
  else
    local i = status_now()
    if i.state == 1 then return M.stop() end
    if unsaved(i) then return M.save() end
  end
  return M.start()
end

function M.unsaved()
  local i = status_now()
  -- (a take in the background is on the card already)
  if settings.mode == "off" or background and settings.mode ~= "loop" or not unsaved(i) then return nil end
  return M.status().seconds
end

-- The volume to write to: "SD:" or a USB drive's, mounted
function volume(settings)
  local want = settings.target
  if not want then return nil, "not set up yet" end       -- (a screen asks before M.boot)
  local storage = require "storage"
  if want == "auto" then
    local drive = storage.first()
    if drive then return drive end
  elseif want ~= "SD:" and not want:find(":", 1, true) then        -- (a drive by its name)
    local drive = storage.named(want)
    if drive then return drive end
    return nil, ("no USB drive called %s"):format(want)
  elseif want ~= "SD:" then
    local mounted, why = storage.mounted(want)
    if mounted then return want end
    local which = want == "USB:" and "USB drive" or "USB drive " .. want
    return nil, mounted == false and ("the %s: %s"):format(which, tostring(why)) or "no " .. which
  end
  -- (in RAM too: it would be gone at power off)
  if card.mode() ~= "normal" then return nil, "read-only SD card: plug in a USB drive" end
  if settings.save == "background" and native.md_sdram_state() ~= 0 then
    return nil, "the SD card is in RAM (boot.sdram): plug in a USB drive"
  end
  return "SD:"
end

-- The folder of the sessions' folders (record.naming auto)
local function sessions() return M.Root .. "/" .. require("hardware").name() end

-- The folder on the volume: by record.naming. A custom path: its parts as
-- names are (letters, digits, "-", "_", ".", " "), none ".." or empty.
local function folder(settings)
  if settings.naming == "basic" then return M.Root end
  if settings.naming == "custom" then
    local parts = {}
    for part in tostring(settings.path):gmatch("[^/\\]+") do
      part = part:gsub("[^%w%-_%. ]", "-")
      if part ~= ".." and part ~= "." and part:match("%S") then parts[#parts + 1] = part end
    end
    if #parts > 0 then return table.concat(parts, "/") end
    return M.Root
  end
  local hardware = require "hardware"
  return sessions() .. "/" .. (hardware.session_name or "session")
end

-- A recording's files: NAME.wav, NAME.mid, NAME.lua, NAME-end.lua
local Endings = { ".wav", ".mid", ".lua", rectake.AtEnd }

-- The highest NNNN there is: of a folder (any of its files: a .mid alone, with record.audio off, takes its number
-- too), and of the other sessions' (recnumber.lua, as far as it has looked)
-- (remembered: a save adds one; a change of folder or volume asks again)
local next_cache = {}            -- dir = the highest number there, or taken
local function top_of(settings, dir)
  local top = next_cache[dir]
  if not top then
    top = 0
    -- (no folder yet, or a card error: M.save steps past what is there)
    local _ = lfs.each(dir, function(name) top = math.max(top, recnumber.of(name) or 0) end)
    next_cache[dir] = top
  end
  if settings.naming == "auto" then
    local all = dir:match("^(.*)/")
    top = math.max(top, recnumber.top(all))
    for other, n in pairs(next_cache) do        -- (a session that was renamed since the look)
      if n > top and other:match("^(.*)/") == all then top = n end
    end
  end
  return top
end
local function took_next(settings, dir) next_cache[dir] = top_of(settings, dir) + 1 end
local function next_name(settings, dir)
  return ("%s%0" .. M.Digits .. "d"):format(M.Prefix, top_of(settings, dir) + 1)
end

-- The first file a save writes: .wav, or with record.audio off .mid,
-- else .lua (nil: none)
local function first_extension(settings)
  if settings.audio then return ".wav" end
  if settings.midi ~= "off" then return ".mid" end
  if settings.patch then return ".lua" end
end

-- Whether any of a recording's files is there (path without its extension); and why that is not known
local function taken(base)
  for _, ending in ipairs(Endings) do
    local free, why = lfs.absent(base .. ending)
    if not free then return true, why end
  end
  return false
end

-- Where the next save goes (nil and why if nowhere): its first file
function M.next_file()
  local vol, why = volume(settings)
  if not vol then return nil, why end
  local dir = vol .. "/" .. folder(settings)
  return dir .. "/" .. next_name(settings, dir) .. (first_extension(settings) or ".wav")
end

-- A new file's path without its extension, its folder made; its volume, its folder and that extension; or nil and why. name: nil for the next number
local function new_file(settings, name)
  local vol, why = volume(settings)
  if not vol then return nil, why end
  local dir = vol .. "/" .. folder(settings)
  if name and not name:match("^[%w%-_ %.]+$") then return nil, "not a file name: " .. name end
  lfs.mkdirs(dir)
  local ext = first_extension(settings)
  if not ext then return nil, "nothing to save (record.audio, record.midi and record.patch are off)" end
  local base = ("%s/%s"):format(dir, (name or next_name(settings, dir)):gsub("%.[Ww][Aa][Vv]$", ""))
  -- (a numbered name is never one there: files put in since it was asked)
  while true do
    local is, unread = taken(base)
    if not is then break end
    if unread then return nil, unread end
    if name then return nil, base .. " is there already" end
    took_next(settings, dir)
    base = ("%s/%s"):format(dir, next_name(settings, dir))
  end
  return base, vol, dir, ext
end

-- (rectake.lua's: the number is taken with it)
local function place(settings, name)
  local base, vol, dir = new_file(settings, name)
  if base and not name then took_next(settings, dir) end
  return base, vol
end
rectake.place = place
function rectake.say(line1, line2, line3) say(line1, line2, line3, 3000) end

-- The MIDI file of what is held (the recorder stopped: the window fixed),
-- for base (the path without its extension): { path, bytes }, or false. A
-- long recording's takes a second or more: step is called every so often
local function midi_file(base, step)
  recmidi.pause()
  if settings.midi == "off" then return false end
  local h = status_now()
  local ok, bytes = pcall(recmidi.smf, h.held_start, h.held_start + h.frames, math.max(h.rate, 1), nil, step)
  if ok then return { path = base .. ".mid", bytes = bytes } end
  fault.warn("record", ("%s.mid: not made: %s"):format(base, tostring(bytes)))
  return false
end
local function patch_file(base)         -- (the patch's, the same)
  return patch_text and { path = base .. ".lua", bytes = patch_text } or false
end
-- And as it is now, if it is another: what gives its file (one that is being loaded is there once it is loaded)
local function patch_end_file(base)
  local t = {}
  if settings.patch then take_patch(0, t, "text") end
  return function()
    return t.text and t.text ~= patch_text and { path = base .. rectake.AtEnd, bytes = t.text } or false
  end
end

-- midi_pending made in the next passes (what is left of it, at the save's end)
local function make_midi(base)
  making = sched.work(function(step) midi_pending = midi_file(base, step) end)
  making:go()
end

-- STEPS: 1 the MIDI file, 2 the patch as it began, 3 as it ended, each at once under its own new name; cut: a part of one; retry: none, the user is told
local function write_files(files)
  local all = true
  for _, file in ipairs(files) do
    if file then
      local f, err = io.open(file.path, "wb")
      local ok = f
      if f then
        ok, err = f:write(file.bytes)
        -- (a small file is written only now: a full card shows here)
        local closed, close_err = f:close()
        if ok and not closed then ok, err = false, close_err end
      end
      if not ok then
        all = false
        log.warn("%s: %s", file.path, tostring(err or "not written"))
      end
    end
  end
  return all
end

function M.save(name)
  if background then
    local ok, path = save_window(name)
    changed(state_of(status_now()))
    return ok, path
  end
  local i = status_now()
  if i.save == 1 and i.take == 0 then return nil, "a save is running" end
  if saving_file then poll() i = status_now() end       -- (as M.start)
  if i.frames == 0 then return nil, "nothing recorded" end
  local base, vol, dir, ext = new_file(settings, name)
  if not base then return nil, vol end
  local numbered = not name
  local path = base .. ext
  if not settings.audio then
    -- no WAV: the window fixed (stopped), the files written now
    native.md_record_stop()
    if not write_files({ midi_file(base, native.md_watchdog_kick), patch_file(base), patch_end_file(base)() }) then
      for _, e in ipairs(Endings) do os.remove(base .. e) end     -- (none was there before)
      return nil, ("save %s: not written"):format(path)
    end
    if numbered then took_next(settings, dir) end
    last_file = path
    log("saved %s (%.1f s, no audio: record.audio)", path, i.frames / math.max(i.rate, 1))
    say("Record", "Saved", path:match("[^/]*$"), 3000)
    done()
    changed(state_of(status_now()))
    return true, path
  end
  -- (a Broadcast WAV bext chunk: the time reference, the first sample in
  -- samples since the boot, places consecutive saves on a DAW's timeline)
  local build = package.loaded.buildinfo or require "buildinfo"
  -- (a file is written whole, or not begun)
  local kb = i.frames * i.channels * (settings.format == "16" and 2 or 4) / 1024
  if card.in_ram() and vol == "SD:" and kb > native.md_sdram_kb(1) then
    return nil, ("no room in RAM (boot.sdram) for %.0f MB: plug in a USB drive"):format(kb / 1024)
  end
  local r = native.md_record_save(path, settings.format == "16" and 1 or 0,
    -- (the Pi and the session in the description too: a file copied out
    -- of its folder still says where it came from)
    ("MiniDexed recording, %s, %s, %s"):format(recording_dry and "dry" or "mix",
      require("hardware").name(), require("hardware").session_name or "-"),
    "MiniDexed " .. tostring(build.describe))
  if r ~= 0 then
    local text = ("save %s: %s"):format(path, save_error(r))
    log.error("%s", text)
    return nil, text
  end
  if numbered then took_next(settings, dir) end
  -- the MIDI and the patch of the same window (the recorder stopped now:
  -- what is held is fixed), written when the WAV is
  patch_pending, patch_end_pending = patch_file(base), patch_end_file(base)
  make_midi(base)
  require("storage").hold(vol, true)    -- (a drive not let go while written)
  saving_file = path
  log("saving %s (%.1f s)", path, i.frames / math.max(i.rate, 1))
  changed("saving")
  return true, path
end

function M.abort()
  if background then return rectake.abort() end
  if status_now().save ~= 1 then return nil, "no save is running" end
  native.md_record_abort()
  return true
end

-- A save's end (one M.save began: saving_file), and the states C++ changes
-- (once: full)
function poll()
  rectake.poll()
  local i = status_now()
  if background then
    if waiting and saved and not rectake.busy() then
      apply_waiting()
    elseif settings.mode == "loop" and saved and not rectake.busy() then
      saved = false             -- (a loop goes on; one that was stopped, from empty)
      if i.state ~= 1 then begin_ring() end
    end
    changed(state_of(status_now()))
    return
  end
  if saving_file and i.save ~= 1 then
    if i.save == 2 then
      last_file = saving_file
      if making then making:finish() end
      local all = write_files({ midi_pending or false, patch_pending or false, patch_end_pending and patch_end_pending() or false })
      if not all then
        fault.warn("record", ("%s: saved, but not its MIDI file or patch"):format(saving_file))
      end
      say("Record", all and "Saved" or "WAV only", saving_file:match("[^/]*$"), 3000)
      log("saved %s: %.1f MB in %.1f s%s", saving_file, i.save_total / 1048576, i.save_us / 1e6,
          i.save_runs == 0 and " (fragmented: written slowly)" or "")
      if i.save_clips > 0 then
        log.warn("%s: %d samples clipped (16-bit)", saving_file, i.save_clips)
      end
    elseif i.save == 4 then
      next_cache[saving_file:match("^(.*)/")] = nil    -- (its number free again)
      if i.save_error ~= 0 then
        fault.warn("record", ("%s: aborted, but not removed: %s"):format(saving_file, save_error(i.save_error)))
      end
      log("save %s aborted: what was recorded is kept", saving_file)
      say("Record", "Aborted", "Save it again", 3000)      -- (it is kept)
    else
      next_cache[saving_file:match("^(.*)/")] = nil
      fault.warn("record", ("save %s failed: %s"):format(saving_file, save_error(i.save_error)))
      say("Record", "Not saved", save_error(i.save_error), 5000)
    end
    require("storage").hold(saving_file:match("^(%w+:)"), false)
    saving_file = nil
    if making then making:cancel() making = nil end
    midi_pending = nil
    patch_pending, patch_end_pending = nil, nil
    if i.save == 2 then
      done()
      i = status_now()
    end
  end
  if waiting and saved and not rectake.busy() and (i.save ~= 1 or i.take ~= 0) then     -- (nothing unsaved is held: they need not wait)
    apply_waiting()
    if start_wanted then
      local ok, why = M.start()
      if not ok then fault.warn("record", "the start asked for meanwhile: " .. tostring(why)) end
    end
    i = status_now()
  end
  if i.save == 1 and saving_file then
    local reserved = preparing(i)
    local part = reserved or i.save_total > 0 and i.save_done / i.save_total or 0
    local pct = math.floor(100 * part)
    say((reserved and "Preparing " or "Saving ") .. pct .. "%", saving_file:match("[^/]*$"),
        "Back: abort", 2000)
  end
  changed(state_of(i))
end

M.poll = poll                   -- (tests: the poll at once)

-- The recordings of all sessions counted, where the next would go
local function count()
  local vol = settings.mode ~= "off" and settings.naming == "auto" and volume(settings)
  if vol then recnumber.look(vol .. "/" .. sessions()) end
end

-- A drive plugged in or taken out: its folders' numbers asked again
hooks.on("storage.changed", function(volume)
  recnumber.forget(volume)
  if ready then count() end
  for dir in pairs(next_cache) do
    if dir:sub(1, #volume) == volume then next_cache[dir] = nil end
  end
end)

-- While a save runs, Back (or Home) aborts it, and the menus wait
hooks.on("ui.event", function(name)
  if not saving_file then return end
  if name == "back" or name == "home" then M.abort() end
  return true
end)

-- The Record menu, in the main menu when record.mode is not off (at the
-- boot: a mode set while running shows it after a reset)
local Ways = config.row("record.save").choices
local Places = require("configschema").RecordPlaces
-- The place that record.target is: a name's drive, or the name if it is not there
local function drive_set()
  local want = config.current.record.target
  for _, place in ipairs(Places) do if place == want then return place end end
  return require("storage").named(want) or want
end
local function save_text(sec) return ("Save %s?"):format(time_text(sec)) end
hooks.on("menu.build", function(menus)
  local mode = ((config.current or {}).record or {}).mode
  if not mode or mode == "off" then return end
  local menu = require "menu"
  local main = menus.main
  main[#main + 1] = menu.submenu_item("Record", {
    menu.command_item { name = "Save", run = function()
      local ok, why = M.save()
      if not ok then say("Record", "Not saved", why, 3000) end
    end, live = true, format = function()
      local sec = M.unsaved()
      if saving_file or rectake.busy() then return "Saving" end
      return sec and save_text(sec) or last_file and last_file:match("[^/]*$") or "Nothing held"
    end },
    menu.command_item { name = "Rec/Stop", run = function()
      local was = M.status().state
      local ok, why = M.toggle()
      local now = M.status().state
      if not ok then say("", now == "recording" and "Not stopped" or "Not recording", why, 3000)
      elseif was ~= now and (now == "recording" or was == "recording") then
        say("Record", now == "recording" and "Recording" or "Stopped", "", 1500)
      end
    end, live = true, format = function()
      local st = M.status()
      if st.state == "idle" or st.state == "saved" then
        return cut and (cut.why == rectake.Full and "Full at " or "Cut at ") .. time_text(cut.seconds) or "Not recording"
      end
      if (st.state == "held" or st.state == "full") and M.unsaved() then return save_text(st.seconds) end
      return ("%s %s"):format(st.state:gsub("^%l", string.upper), time_text(math.floor(st.seconds)))
    end },
    -- record.mode: from a start to a stop, or always the last record.seconds
    menu.value_item { name = "Mode", min = 1, max = 2, kept = true,
      -- (the recorder starts afresh. What was silent all along, under -80 dB, is no loss)
      ask = function()
        local sec = status_now().peak > 1e-4 and M.unsaved()
        return sec and ("Lose %s?"):format(time_text(sec)) or nil
      end,
      get = function() return config.current.record.mode == "loop" and 2 or 1 end,
      set = function(n)
        local ok, why = asleft.set("record.mode", n == 2 and "loop" or "once")
        if not ok then say("Record", "Not set", tostring(why), 4000) end
      end,
      format = function(n) return n == 2 and "Last " .. time_text(config.current.record.seconds) or "Start to stop" end },
    -- where the next save goes (read only): its file's name
    menu.command_item { name = "Next file", was = "File", run = function() end, format = function()
      local st = M.status()
      local f = st.writing or (st.saving and st.saving.file) or st.next_file
      return f and f:match("[^/]*$"):gsub("%.%a+$", "") or "-"
    end },
    -- record.target: the card, a drive by its name (whichever port it is in then), or by its port if it has none
    -- (those plugged in, and the one that is set)
    menu.value_item { name = "Drive", kept = true,
      choices = function()
        local storage, list, at = require "storage", {}, drive_set()
        local listed = false
        for _, place in ipairs(Places) do
          if place == "auto" or place == "SD:" or place == at or storage.mounted(place) then
            list[#list + 1], listed = place, listed or place == at
          end
        end
        if not listed then table.insert(list, 1, at) end
        return list
      end,
      get = drive_set,
      set = function(place)
        if place == drive_set() then return end
        local storage = require "storage"
        local name = storage.label(place)
        if name and storage.named(name) ~= place then name = nil end        -- (another has the name too)
        local ok, why = asleft.set("record.target", name or place)
        if not ok then say("Record", "Not set", tostring(why), 4000) end
      end,
      format = function(place)
        if place == "auto" then return "Auto" elseif place == "SD:" then return "SD card" end
        local storage = require "storage"
        if not storage.mounted(place) then return place:gsub(":$", "") .. "?" end       -- (it is not there)
        return storage.label(place) or place .. " no name"
      end },
    -- record.save: whether the sound waits for a file, or the file for nobody
    menu.value_item { name = "Saving", min = 1, max = #Ways, kept = true,
      get = function() return config.current.record.save == Ways[2] and 2 or 1 end,
      set = function(n)
        local ok, why = asleft.set("record.save", Ways[n])
        if not ok then say("Record", "Not set", tostring(why), 4000)
        elseif waiting then say("Record", "Next take", "Save it first", 3000) end
      end,
      format = function(n) return n == 2 and "Background" or "With a mute" end },
  })
end)

-- Lua starting again (a reset) forgets what was held; a save C++ is
-- running goes on, and is watched (its MIDI file and patch are lost)
function M.boot(cfg)
  local file = ffi.string(native.md_record_save_file())
  local i = status_now()
  rectake.place = place
  if i.take ~= 0 then           -- (written as it was recorded: whole up to here)
    if i.take == 1 and i.save == 1 then
      native.md_record_take_end(i.total)
      rectake.adopt(file)
    end
  elseif file ~= "" then
    saving_file = file
    require("storage").hold(file:match("^(%w+:)"), true)
  end
  native.md_record_clear()
  memory_key, memory_save, waiting, background = nil, nil, nil, false
  saved = true                  -- (nothing held, though a save may still run)
  M.configure(cfg)
  ready = true
  if start_wanted then
    start_wanted = false
    local ok, why = M.start()
    if not ok then fault.warn("record", "the start asked for at the start-up: " .. tostring(why)) end
  end
  sched.every(M.PollMs, function() fault.call("record", poll) end)
  sched.after(M.LookMs, function() fault.call("record", count) end)
  sched.after(M.MendMs, function() rectake.mend("SD:") end)
end

config.on_change("record", M.configure)

return M
