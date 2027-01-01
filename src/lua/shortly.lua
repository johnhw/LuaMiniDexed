-- shortly.lua: a reason in the few words that a small display has room for.
--
--   shortly.say(text, width)   text, if it is no longer than width; else what is said there in its place ("the USB drive it is
--                              from is not here: save as new": "Drive not here"); or text, and true: nothing is
--                              shorter, and it will be cut
--   shortly.Reasons            { pattern, short }, the first that fits: a script may put its own in front
--
-- A name is no reason, though it may have such words in it: whoever shows one cuts it first.
-- The whole of a reason is in Problems or in the log, where it was said in full. display.message asks this for its last line, so
-- whoever has a reason hands it on as it is. A short one has at most 15 signs: 16 columns, less the place of an arrow.

local M = {}

M.Reasons = {
  -- a drive, the card (%1: what the brackets have; it is no longer than that by itself)
  { "USB drive it is from is not here", "Drive not here" }, { "it was taken out", "Drive taken out" },
  { "plug in a USB drive", "Needs USB drive" },
  { "^no USB drive called (%S+)", "No %1" }, { "not on the card", "Not on the card" }, { "is not on SD:", "Not on the card" },
  { "^read%-only", "Read-only card" }, { "boot%.mode", "Read-only card" }, { "card is too slow", "Card too slow" },
  { "a write failed", "Write failed" }, { "not written", "Write failed" }, { "no[t enough]* room", "Card full" }, { "no space", "Card full" },
  { "^(%d+ new, %d+ kept)", "%1" }, { "every bank of the card", "No free bank" },
  -- banks
  { "every bank", "No free bank" }, { "the bank is full", "Bank full" }, { "is full", "Bank full" }, { "not in this bank", "Not in the bank" },
  { "has its number now", "Number is taken" }, { "has the number %d+ now", "Number is taken" }, { "no such voice", "Voice is gone" },
  { "default performance cannot", "Start-up sound" }, { "no bank asked for", "No bank" }, { "no file", "No file yet" },
  { "banks are not to be written", "Use plain Save" }, { "is not to be written", "Use plain Save" }, { "bank %d+ is listed now", "Bank changed" },
  -- a file
  { "too long for a WAV", "Too long" }, { "over %d+ bytes", "Too large" }, { "too large", "Too large" }, { "too long", "Too long" },
  { "cannot be read", "Cannot be read" }, { "could not be read", "Cannot be read" }, { "no memory", "No memory" }, { "no soundfont", "No soundfont" },
  { "compressed", "Is compressed" }, { "damaged", "Is damaged" }, { "cut short", "Is damaged" }, { "a part of it is missing", "Part is missing" },
  { "no WAV file", "No WAV file" }, { "not a MIDI file", "No MIDI file" }, { "only 0 and 1", "Kind not played" }, { "SMPTE", "Kind not played" },
  { "no pitch is found", "Set its Root" }, { "not a MiniDexed file", "No such file" }, { "version .- which", "Is too new" },
  { "too many", "Too many" }, { "another is being", "Busy: try again" }, { "^an error", "Error: see log" },
  -- recordings
  { "saved as it is recorded", "Stop ends it" }, { "written as it plays", "Stop ends it" }, { "a save is running", "Still saving" },
  { "no save is running", "None is running" }, { "nothing recorded", "Nothing there" }, { "nothing to save", "Nothing to save" },
  { "recording is off", "Record is off" }, { "cut off there", "One unfinished" },
  -- the rest
  { "performance is loading", "Still loading" }, { "not loaded", "Not loaded" }, { "watchdog", "Too slow" }, { "may not run", "Scripts are off" },
  { "no button to unlock", "No button set" }, { "no synth", "No such synth" }, { "no value is edited", "No value here" }, { "no default here", "No default" },
  { "nothing to choose", "No list here" }, { "TG%S* is not playing", "TG not playing" }, { "no source", "Not on the card" },
  { "not a file name", "Bad name" }, { "bad script name", "Bad name" },
}

function M.say(text, width)
  if #text <= width then return text end
  for _, r in ipairs(M.Reasons) do
    local a, b, one = text:find(r[1])
    if a then
      local short = r[2]:gsub("%%1", one or "")
      return short, #short > width
    end
  end
  return text, true
end

return M
