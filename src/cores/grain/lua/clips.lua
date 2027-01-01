-- clips.lua (the core grain): what synthcore.lua asks of a core's code. The sounds that grains are cut from: the card's WAV files
-- (samplefiles.lua: each is a voice, too), or some that are computed, got ready by prepare.lua in steps (the C++ side: clip.h);
-- and single grains for scripts.
--
--   clips.key(file, get, tg)   what a sound is known by: its file, or "/" and its shape; or "/live" and the TG that has it, as each
--                           that plays another's sound has a ring of its own (sound.tg)
--   synth.grain(tg, { at =, size =, pitch =, level =, pan =, shape =, reverse =, delay = })   one grain of the sound that TG has,
--                           each field optional: where it begins (%, 0), ms (100), semitones from the sound as it is (0), dB (0),
--                           -100 to 100 (0), the voice's shape (0), backwards, ms from now (0, to 10000; exact to the sample).
--                           true; or false (as many sound already as can), or nil and why

local samplefiles = require "samplefiles"
local files = samplefiles.of("grain", "sound")

local M = {}

M.StepBytes = 16384     -- of a file, in a pass of the main loop
M.RingSeconds = 10      -- of another TG's sound, kept to make grains of (1 to 120): 1 MB at 48 kHz, for each TG that listens
M.Keep = 30000          -- ms a sound that nobody plays is kept

function M.key(file, get, tg)
  if get("tg") > 0 then return "/live_sound_" .. tg end
  return file ~= "" and files.key(file) or "/" .. get("shape")
end

function M.start()
  require("native").md_clip_clear()             -- (Lua starts again: what was loaded is not known)
  files.read()
end

M.banks = files.banks

local function result(n)
  local native = require "native"
  return require("prepare").result(n, native.md_clip_error)
end

M.lists = {
  clips = {
    label = "Sound",
    keep = M.Keep,
    key = M.key,
    names = function() return files.names end,
    open = function(key)
      local native = require "native"
      if key:find "^/live_sound_" then return result(native.md_clip_ring(M.RingSeconds)) end
      if key:sub(1, 1) == "/" then return result(native.md_clip_shape(files.shape(key:sub(2)))) end
      local path = samplefiles.path(key)
      local w, why = require("wavhead").read(path)
      if not w then return nil, why end
      return result(native.md_clip_open(path, w.at, w.frames, w.format, w.channels, w.rate, w.root or 60))
    end,
    step = function(n) return result(require("native").md_clip_step(n, M.StepBytes)) end,
    close = function(n) return require("native").md_clip_close(n) ~= 0 end,
  },
}

M.looks = files.looks "Its Own"
M.looks["sound.tg"] = { format = function(v) return v == 0 and "None" or "TG" .. v end }

-- (a grain's numbers: the field, if it is not said, what is one in the C++, the least and the most)
local Fields = { { "delay", 0, 1, 0, 10000 }, { "at", 0, 0.01, 0, 100 }, { "size", 100, 1, 1, 20000 }, { "pitch", 0, 1, -96, 72 },
  { "level", 0, 1, -96, 24 }, { "pan", 0, 0.01, -100, 100 }, { "shape", 0, 0.01, -100, 100 } }

function M.api(synth, host)
  local native = require "native"
  local buf = require("ffi").new("float[8]")
  function synth.grain(tg, g)
    if not host.state(tg) then return host.no_tg(tg) end
    if type(g or {}) ~= "table" then return nil, "a grain: a table" end
    for i, field in ipairs(Fields) do
      local v = g and g[field[1]] or field[2]
      if type(v) ~= "number" or v ~= v then return nil, field[1] .. ": a number" end
      v = math.max(field[4], math.min(field[5], v))
      buf[i - 1] = field[1] == "level" and 10 ^ (v / 20) or v * field[3]
    end
    buf[7] = g and g.reverse and 1 or 0
    return native.md_grain_play(tg, buf) ~= 0
  end
end

return M
