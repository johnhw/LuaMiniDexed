-- clips.lua (the core grain): what synthcore.lua asks of a core's code. The sounds that grains are cut from: the card's WAV files,
-- SD:/samples/*.wav (and in folders in it), or some that are computed, got ready by prepare.lua in steps (the C++ side: clip.h);
-- and single grains for scripts.
--
-- Each folder is a voice bank after the kernel's, each file in it a voice: that file with all else at its
-- default. A folder of more than 128 goes on in the next bank.
--
--   clips.Dir               where they are
--   clips.key(file, get)    what a sound is known by: its file, or "/" and its shape
--   synth.grain(tg, { at =, size =, pitch =, level =, pan =, shape =, reverse =, delay = })   one grain of the sound that TG has,
--                           each field optional: where it begins (%, 0), ms (100), semitones from the sound as it is (0), dB (0),
--                           -100 to 100 (0), the voice's shape (0), backwards, ms from now (0, to 10000; exact to the sample).
--                           true; or false (as many sound already as can), or nil and why

local M = {}

M.Dir = "SD:/samples"
M.StepBytes = 16384     -- of a file, in a pass of the main loop
M.Keep = 30000          -- ms a sound that nobody plays is kept

local names = { "" }    -- the files, in order; first none

local function shape_number(name)
  for _, group in ipairs(require("cores").by.grain.spec.voice) do
    for _, row in ipairs(group.group == "sound" and group or {}) do
      if row[1] == "shape" then for i, c in ipairs(row.choices) do if c == name then return i - 1 end end end
    end
  end
  return 0
end

function M.key(file, get) return file ~= "" and file or "/" .. get("shape") end

function M.start()
  require("native").md_clip_clear()             -- (Lua starts again: what was loaded is not known)
  for i = #names, 1, -1 do names[i] = nil end
  names[1] = ""
  for _, path in ipairs(require("filelist").read(M.Dir, ".wav", "Samples")) do names[#names + 1] = path end
end

local function title(path) return require("filelist").title(path) end

function M.banks()
  local banks, by, most = {}, {}, require("corespec").MostVoices
  for i = 2, #names do
    local folder = names[i]:match("^(.*)/[^/]*$") or ""
    local bank = by[folder]
    if not bank or #bank.voices >= most then
      bank = { name = folder == "" and "Samples" or folder:match("[^/]*$"):gsub("_", " "), voices = {} }
      banks[#banks + 1], by[folder] = bank, bank
    end
    bank.voices[#bank.voices + 1] = { name = title(names[i]):sub(1, 20), sound = { file = names[i] } }
  end
  return banks
end

local function result(n)
  local native = require "native"
  return require("prepare").result(n, native.md_clip_error)
end

M.lists = {
  clips = {
    label = "Sound",
    keep = M.Keep,
    key = M.key,
    names = function() return names end,
    open = function(key)
      local native = require "native"
      if key:sub(1, 1) == "/" then return result(native.md_clip_shape(shape_number(key:sub(2)))) end
      local path = M.Dir .. "/" .. key
      local w, why = require("wavhead").read(path)
      if not w then return nil, why end
      return result(native.md_clip_open(path, w.at, w.frames, w.format, w.channels, w.rate, w.root or 60))
    end,
    step = function(n) return result(require("native").md_clip_step(n, M.StepBytes)) end,
    close = function(n) return require("native").md_clip_close(n) ~= 0 end,
  },
}

M.looks = {
  ["sound.file"] = { format = function(v)
    local path = names[v + 1]
    return (not path or path == "") and "None" or title(path)
  end },
  ["sound.root"] = { format = function(v) return v == 0 and "Its Own" or require("util").note_name(v) end },
  ["env.breakpoint"] = { format = function(v) return require("util").note_name(v + 21) end },   -- (0: A-1, as the DX7 has it)
}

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
