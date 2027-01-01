-- samples.lua (the core pad): what synthcore.lua asks of a core's code. The WAV files on the card
-- that a wave can be made from (samplefiles.lua: each is a voice, too), and the making of one, by
-- prepare.lua, in steps (native.md_wave_open, _step; the C++ side: wave.h).
--
--   samples.key(file, get)     what a wave is known by: the file (or the shape, which is what is shown),
--                   and on a line of its own all that it is made with. The same key is the same wave, which
--                   TGs share

local samplefiles = require "samplefiles"
local files = samplefiles.of("pad", "wave")

local M = {}

M.StepUs = 1500         -- of a pass of the main loop, which has the notes to see to
M.Keep = 10000          -- ms a wave that nobody plays is kept: it is soon made again, and has 5 MB

-- What the wave is made with, in the order of the C++'s TWaveSpec, and what is one there
local Fields = { { "shape" }, { "place", 0.01 }, { "root" }, { "bandwidth" }, { "spread", 0.01 }, { "stretch", 0.001 },
  { "tilt" }, { "odd", 0.01 }, { "formants", 0.01 } }

-- (what a wave does not depend on is left out: the shape of a file's, the place in no file)
function M.key(file, get)
  local t = {}
  for i, field in ipairs(Fields) do
    local v, name = get(field[1]), field[1]
    if file ~= "" and name == "shape" or file == "" and (name == "place" or name == "root") then v = "-" end
    t[i] = tostring(v)
  end
  return (file ~= "" and files.key(file) or "/" .. get("shape")) .. "\n" .. table.concat(t, " ")
end

function M.start()
  require("native").md_wave_clear()             -- (Lua starts again: what was made is not known)
  files.read()
end

M.banks = files.banks

M.lists = {
  samples = {
    label = "Wave",
    keep = M.Keep,
    key = M.key,
    names = function() return files.names end,
    open = function(key)
      local file, rest = key:match("^([^\n]*)\n(.*)$")
      local spec, n = require("ffi").new("float[?]", #Fields), 0
      for word in rest:gmatch("%S+") do
        n = n + 1
        spec[n - 1] = n == 1 and files.shape(word) or (tonumber(word) or 0) * (Fields[n][2] or 1)
      end
      local native, path, w, why = require "native", nil, { at = 0, frames = 0, format = 0, channels = 0, rate = 0 }, nil
      if file:sub(1, 1) ~= "/" then
        path = samplefiles.path(file)
        w, why = require("wavhead").read(path)
        if not w then return nil, why end
      end
      return require("prepare").result(native.md_wave_open(path, spec, n, w.at, w.frames, w.format, w.channels, w.rate),
        native.md_wave_error)
    end,
    step = function(n)
      local native = require "native"
      return require("prepare").result(native.md_wave_step(n, M.StepUs), native.md_wave_error)
    end,
    close = function(n) return require("native").md_wave_close(n) ~= 0 end,
  },
}

M.looks = files.looks "Found"

return M
