-- record.lua: recording the output to memory as it plays, saved as a WAV file.
--
--   record.boot(cfg)           the boot step: what was held forgotten, then
--                              configure
--   record.configure(cfg)      the record section (config.lua): the mode, its
--                              length and the memory for it; a loop starts
--   record.start()             once: from empty; loop: from empty again.
--                              true, or nil and why
--   record.stop([save])        stops recording; once: then saves, if
--                              record.save_on_stop (save true: saves whatever
--                              the mode and that say). true, or nil and why
--   record.toggle()            start if not recording, else stop
--   record.save([name])        writes what is held (loop: the last
--                              record.seconds) to a new file, NAME.wav in
--                              the folder (default: the next free
--                              NNNN.wav; a name already there is
--                              refused). The sound is
--                              muted and the instrument waits until it is
--                              written (about 2 s a minute of stereo, on a
--                              card with large clusters; half that as
--                              16-bit). true and the file's path, or nil
--                              and why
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
--                              byte is written; else nil) } while saving };
--                              state:
--                              "off", "idle", "recording", "full" (once:
--                              the memory filled), "held" (stopped, not saved
--                              since), "saving", "saved"
--
-- A loop goes on, from empty, once a save is done. After one aborted or failed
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
-- (USB:, mounted at the first save), else the card; "SD:" or "USB:" that
-- one only. While the card is read-only (boot.mode) a save needs a drive;
-- without one it is refused, and what was recorded is kept until there is.
--
-- With record.midi, the MIDI that came in ("in"), what each TG was given
-- ("out") or both, is kept as it is recorded (recmidi.lua) and saved beside
-- the WAV as a MIDI file, NAME.mid, the same window of time (loop: what the
-- WAV keeps); with record.patch, the performance as it was at the start
-- (once: the start; loop: since the last save, or the configure) as
-- NAME.lua. Both written when the WAV's save has finished. With
-- record.audio false no WAV is written: the recorder still runs (its
-- memory and clock set the window), and a save writes the other two at
-- once, with no wait.
--
-- The notes on how it was designed and measured: notes/recording.md.

local ffi = require "ffi"
local native = require "native"
local card = require "card"
local config = require "config"
local hooks = require "hooks"
local sched = require "sched"
local fault = require "fault"
local lfs = require "lfs"
local util = require "util"
local log = util.logger("record")
-- Menu is required where used: it requires actions, which requires this.

local M = {}

M.PollMs = 100                  -- how often a save and the state are looked at
M.Root = "recordings"           -- record.naming auto and basic: the folder they are in
M.Prefix = ""                   -- before the files' numbers: 0001.wav, ...
M.Digits = 4                    -- (more past 9999)

local info = ffi.new("md_record_info")
local settings = { mode = "off" }
local last_state = nil
local last_file = nil
local waiting = nil             -- the settings (configure's cfg) whose mode, length or memory
                                -- waits until what is held is saved (or a start)
local saving_file = nil
local recording_dry = false      -- what the recorder takes: the dry mix (since its start)
local saved = false             -- what is held was saved (since it was recorded)
local recmidi = require "recmidi"
local midi_pending = nil         -- { path, bytes }: the MIDI file, written when the WAV is
local making = nil               -- the coroutine making it (make_midi)
local patch_text = nil           -- the performance at the start (record.patch)
local patch_pending = nil        -- { path, bytes }: as midi_pending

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

-- A line on the display (the menu's message): the save's progress, its end
local function say(line1, line2, line3, ms)
  local menu = package.loaded.menu or require "menu"
  fault.call("record", menu.message, line1, line2, line3 or "", ms)
end

local function status_now()
  native.md_record_status(info)
  return info
end

local RecorderStates = { [0] = "idle", "recording", "full", "held" }

local function state_of(i)
  if settings.mode == "off" then return "off" end
  -- (a save just ended is one until poll has seen how: not "held" meanwhile)
  if i.save == 1 or saving_file then return "saving" end
  local s = RecorderStates[i.state] or "idle"
  if (s == "held" or s == "full") and saved then return "saved" end
  return s
end

-- While a save's file has its space reserved (slow on a card of small
-- clusters), before the first byte: how far, 0-1; else nil
local function preparing(i)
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
  }
  if i.save == 1 or saving_file then
    t.saving = { done = i.save_done, total = i.save_total, file = saving_file,
                 preparing = preparing(i) }
  end
  return t
end

local function changed(state)
  if state == last_state then return end
  last_state = state
  if hooks.lists["record.changed"] then hooks.run("record.changed", state, M.status()) end
end

-- The performance as the recording starts, kept for its .lua file; one being
-- loaded, once it is (part of each till then). turn: the recording it is for
local patch_turn = 0
local function take_patch(turn)
  if turn ~= patch_turn then return end         -- (another has started)
  local performance = require "performance"
  if performance.loading() then
    sched.after(20, take_patch, turn).keep = true
    return
  end
  local ok, text = pcall(performance.text)
  if ok then patch_text = text else log.warn("the patch: %s", tostring(text)) end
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

-- The settings (resolved: config.lua). The mode, the length and the reserve
-- set the memory and start again (what was held is forgotten); the others
-- apply to the next save.
local memory_key = nil
function M.configure(cfg)
  settings = util.copy(cfg.record)
  native.md_record_abort_on_panic(settings.abort_on_panic and 1 or 0)
  local key = ("%s %s %s"):format(settings.mode, settings.seconds, settings.reserve_mb)
  if key == memory_key then waiting = nil return end
  if waiting or status_now().save == 1 then     -- (the save reads the memory; if it fails,
    waiting = cfg                               -- what is held is kept)
    log("the new mode and length wait until what is held is saved")
    return
  end
  memory_key = key
  if settings.mode == "off" then
    recmidi.stop()
    native.md_record_clear()            -- (the memory stays set aside: Circle keeps it)
    native.md_record_configure(0, 0)
    changed("off")
    return
  end
  -- (the recorder stopped and emptied first: it takes no new memory, mode
  -- or length while it runs, and a loop always runs)
  recmidi.stop()
  native.md_record_clear()
  local got = native.md_record_alloc(settings.seconds, settings.reserve_mb)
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

function M.start()
  if settings.mode == "off" then return nil, "recording is off (record.mode)" end
  if status_now().save == 1 then return nil, "a save is running" end
  if saving_file then poll() end        -- (a save just ended: its files and its end first)
  if waiting then apply_waiting() end
  if not begin() then return nil, "no memory for recording" end
  saved = false
  changed("recording")
  return true
end

function M.stop(save)
  local i = status_now()
  if i.state ~= 1 and i.state ~= 2 then return nil, "not recording" end
  native.md_record_stop()
  recmidi.pause()
  changed(state_of(status_now()))
  if save or (settings.mode == "once" and settings.save_on_stop) then return M.save() end
  return true
end

function M.toggle()
  if status_now().state == 1 then return M.stop() end
  return M.start()
end

-- The volume to write to: "SD:" or a USB drive's, mounted
local function volume()
  local want = settings.target
  if want == "auto" or want == "USB:" then
    local mounted, why = require("storage").mounted("USB:")
    if mounted then return "USB:" end
    if want == "USB:" then
      return nil, mounted == false and "the USB drive: " .. tostring(why) or "no USB drive"
    end
  end
  if card.locked() then return nil, "read-only SD card: plug in a USB drive" end
  return "SD:"
end

-- The folder on the volume: by record.naming. A custom path: its parts as
-- names are (letters, digits, "-", "_", ".", " "), none ".." or empty.
local function folder()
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
  return M.Root .. "/" .. hardware.name() .. "/" .. (hardware.session_name or "session")
end

-- A recording's files: NAME.wav, NAME.mid, NAME.lua
local Extensions = { wav = true, mid = true, lua = true }

-- The next free NNNN in a folder, from the highest there (any of
-- its files: a .mid alone, with record.audio off, takes its number too)
-- (remembered: a save adds one; a change of folder or volume asks again)
local next_cache = {}            -- dir = the highest number there
local function next_name(dir)
  local top = next_cache[dir]
  if not top then
    top = 0
    local pattern = "^" .. M.Prefix:gsub("%p", "%%%0") .. "(%d+)%.(%a+)$"
    pcall(function()            -- (no folder yet; or a card error: M.save steps past what is there)
      for name in lfs.dir(dir) do
        local num, ext = name:match(pattern)
        local n = num and #num <= 9 and tonumber(num)  -- (longer: not one of ours; a double loses count)
        if n and n > top and Extensions[ext:lower()] then top = n end
      end
    end)
    next_cache[dir] = top
  end
  return ("%s%0" .. M.Digits .. "d"):format(M.Prefix, top + 1)
end

-- The first file a save writes: .wav, or with record.audio off .mid,
-- else .lua (nil: none)
local function first_extension()
  if settings.audio then return ".wav" end
  if settings.midi ~= "off" then return ".mid" end
  if settings.patch then return ".lua" end
end

-- Whether any of a recording's files is there (path without its extension)
local function taken(base)
  for ext in pairs(Extensions) do
    if lfs.attributes(base .. "." .. ext) then return true end
  end
  return false
end

-- Where the next save goes (nil and why if nowhere): its first file
function M.next_file()
  local vol, why = volume()
  if not vol then return nil, why end
  local dir = vol .. "/" .. folder()
  return dir .. "/" .. next_name(dir) .. (first_extension() or ".wav")
end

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

-- midi_pending made in the next passes, a step in each (or by finish_midi)
local function make_midi(base)
  local co = coroutine.create(function() midi_pending = midi_file(base, coroutine.yield) end)
  making = co
  local function go()
    if making ~= co then return end             -- (done, or the save's end)
    coroutine.resume(co)
    if coroutine.status(co) == "dead" then making = nil else sched.after(0, go).keep = true end
  end
  go()
end
local function finish_midi()
  while making do
    native.md_watchdog_kick()
    coroutine.resume(making)
    if coroutine.status(making) == "dead" then making = nil end
  end
end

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
  local i = status_now()
  if i.save == 1 then return nil, "a save is running" end
  if saving_file then poll() i = status_now() end       -- (as M.start)
  if i.frames == 0 then return nil, "nothing recorded" end
  local vol, why = volume()
  if not vol then return nil, why end
  local dir = vol .. "/" .. folder()
  if name and not name:match("^[%w%-_ %.]+$") then return nil, "not a file name: " .. name end
  lfs.mkdirs(dir)
  local numbered = not name
  local ext = first_extension()
  if not ext then return nil, "nothing to save (record.audio, record.midi and record.patch are off)" end
  local base = ("%s/%s"):format(dir, (name or next_name(dir)):gsub("%.[Ww][Aa][Vv]$", ""))
  if name and taken(base) then return nil, base .. " is there already" end
  -- (a numbered name is never one there: files put in since it was asked)
  while numbered and taken(base) do
    next_cache[dir] = (next_cache[dir] or 0) + 1
    base = ("%s/%s"):format(dir, next_name(dir))
  end
  local path = base .. ext
  if not settings.audio then
    -- no WAV: the window fixed (stopped), the files written now
    native.md_record_stop()
    if not write_files({ midi_file(base, native.md_watchdog_kick), patch_file(base) }) then
      for e in pairs(Extensions) do os.remove(base .. "." .. e) end     -- (none was there before)
      return nil, ("save %s: not written"):format(path)
    end
    if numbered then next_cache[dir] = (next_cache[dir] or 0) + 1 end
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
  if numbered then next_cache[dir] = (next_cache[dir] or 0) + 1 end
  -- the MIDI and the patch of the same window (the recorder stopped now:
  -- what is held is fixed), written when the WAV is
  patch_pending = patch_file(base)
  make_midi(base)
  require("storage").hold(vol, true)    -- (a drive not let go while written)
  saving_file = path
  log("saving %s (%.1f s)", path, i.frames / math.max(i.rate, 1))
  changed("saving")
  return true, path
end

function M.abort()
  if status_now().save ~= 1 then return nil, "no save is running" end
  native.md_record_abort()
  return true
end

-- A save's end (one M.save began: saving_file), and the states C++ changes
-- (once: full)
function poll()
  local i = status_now()
  if saving_file and i.save ~= 1 then
    if i.save == 2 then
      last_file = saving_file
      finish_midi()
      local all = write_files({ midi_pending or false, patch_pending or false })
      if not all then
        fault.warn("record", ("%s: saved, but not its MIDI file or patch"):format(saving_file))
      end
      say("Record", all and "Saved" or "Only WAV saved", saving_file:match("[^/]*$"), 3000)
      log("saved %s: %.1f MB in %.1f s%s", saving_file, i.save_total / 1048576, i.save_us / 1e6,
          i.save_runs == 0 and " (fragmented: written slowly)" or "")
      if i.save_clips > 0 then
        log.warn("%s: %d samples clipped (16-bit)", saving_file, i.save_clips)
      end
    elseif i.save == 4 then
      next_cache[saving_file:match("^(.*)/")] = nil    -- (its number free again)
      log("save %s aborted: what was recorded is kept", saving_file)
      say("Record", "Save aborted", "Kept: save again", 3000)
    else
      next_cache[saving_file:match("^(.*)/")] = nil
      fault.warn("record", ("save %s failed: %s"):format(saving_file, save_error(i.save_error)))
      say("Record", "Not saved", save_error(i.save_error), 5000)
    end
    require("storage").hold(saving_file:match("^(%w+:)"), false)
    saving_file = nil
    making = nil
    midi_pending = nil
    patch_pending = nil
    if i.save == 2 then
      done()
      i = status_now()
    end
  end
  if waiting and saved and i.save ~= 1 then     -- (nothing unsaved is held: they need not wait)
    apply_waiting()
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

-- A drive plugged in or taken out: its folders' numbers asked again
hooks.on("storage.changed", function(volume)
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
local function time_text(sec) return ("%d:%02d"):format(math.floor(sec / 60), sec % 60) end
hooks.on("menu.build", function(menus)
  local mode = ((config.current or {}).record or {}).mode
  if not mode or mode == "off" then return end
  local menu = require "menu"
  local main = menus.main
  main[#main + 1] = menu.submenu_item("Record", {
    menu.command_item { name = "Rec/Stop", run = function()
      local ok, why = M.toggle()
      if not ok then say("Record", "Not done", why, 3000) end
    end, format = function()
      local st = M.status()
      return ("%s %s"):format(st.state, time_text(math.floor(st.seconds)))
    end },
    -- where the next save goes (read only): its file's name
    menu.command_item { name = "File", run = function() end, format = function()
      local st = M.status()
      local f = (st.saving and st.saving.file) or st.next_file
      return f and f:match("[^/]*$"):gsub("%.%a+$", "") or "-"
    end },
    menu.command_item { name = "Save", run = function()
      local ok, why = M.save()
      if not ok then say("Record", "Not saved", why, 3000) end
    end, format = function() return last_file and last_file:match("[^/]*$") or "" end },
  })
end)

-- Lua starting again (a reset) forgets what was held; a save C++ is
-- running goes on, and is watched (its MIDI file and patch are lost)
function M.boot(cfg)
  local file = ffi.string(native.md_record_save_file())
  if file ~= "" then
    saving_file = file
    require("storage").hold(file:match("^(%w+:)"), true)
  end
  native.md_record_clear()
  memory_key, waiting = nil, nil
  saved = true                  -- (nothing held, though a save may still run)
  M.configure(cfg)
  sched.every(M.PollMs, function() fault.call("record", poll) end).keep = true
end

config.on_change("record", M.configure)

return M
