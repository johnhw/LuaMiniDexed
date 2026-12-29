-- samples.lua (the core pad): what synthcore.lua asks of a core's code. The WAV files on the card
-- that a wave can be made from, SD:/samples/*.wav (and in folders in it), and the making of one, by
-- prepare.lua, in steps (native.md_wave_open, _step; the C++ side: wave.h). Listed once, as Lua starts.
--
-- Each folder is a voice bank after the kernel's, each file in it a voice: that file with all else at its
-- default. A folder of more than 128 goes on in the next bank.
--
--   samples.Dir     where they are
--   samples.key(file, get)     what a wave is known by: the file (or the shape, which is what is shown),
--                   and on a line of its own all that it is made with. The same key is the same wave, which
--                   TGs share

local M = {}

M.Dir = "SD:/samples"
M.StepUs = 1500         -- of a pass of the main loop, which has the notes to see to
M.Keep = 10000          -- ms a wave that nobody plays is kept: it is soon made again, and has 5 MB

-- What the wave is made with, in the order of the C++'s TWaveSpec, and what is one there
local Fields = { { "shape" }, { "place", 0.01 }, { "root" }, { "bandwidth" }, { "spread", 0.01 }, { "stretch", 0.001 },
  { "tilt" }, { "odd", 0.01 }, { "formants", 0.01 } }

local names = { "" }    -- the files, in order; first none

local function shape_number(name)
  for _, group in ipairs(require("cores").by.pad.spec.voice) do
    for _, row in ipairs(group.group == "wave" and group or {}) do
      if row[1] == "shape" then for i, c in ipairs(row.choices) do if c == name then return i - 1 end end end
    end
  end
  return 0
end

-- (what a wave does not depend on is left out: the shape of a file's, the place in no file)
function M.key(file, get)
  local t = {}
  for i, field in ipairs(Fields) do
    local v, name = get(field[1]), field[1]
    if file ~= "" and name == "shape" or file == "" and (name == "place" or name == "root") then v = "-" end
    t[i] = tostring(v)
  end
  return (file ~= "" and file or "/" .. get("shape")) .. "\n" .. table.concat(t, " ")
end

function M.start()
  require("native").md_wave_clear()             -- (Lua starts again: what was made is not known)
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
      by[folder], banks[#banks + 1] = bank, bank
    end
    bank.voices[#bank.voices + 1] = { name = title(names[i]):sub(1, 20), wave = { file = names[i] } }
  end
  return banks
end

M.lists = {
  samples = {
    label = "Wave",
    keep = M.Keep,
    key = M.key,
    names = function() return names end,
    open = function(key)
      local file, rest = key:match("^([^\n]*)\n(.*)$")
      local spec, n = require("ffi").new("float[?]", #Fields), 0
      for word in rest:gmatch("%S+") do
        n = n + 1
        spec[n - 1] = n == 1 and shape_number(word) or (tonumber(word) or 0) * (Fields[n][2] or 1)
      end
      local native = require "native"
      return require("prepare").result(native.md_wave_open(file:sub(1, 1) ~= "/" and M.Dir .. "/" .. file or nil, spec, n),
        native.md_wave_error)
    end,
    step = function(n)
      local native = require "native"
      return require("prepare").result(native.md_wave_step(n, M.StepUs), native.md_wave_error)
    end,
    close = function(n) return require("native").md_wave_close(n) ~= 0 end,
  },
}

M.looks = {
  ["wave.file"] = { format = function(v)
    local path = names[v + 1]
    return (not path or path == "") and "None" or title(path)
  end },
  ["wave.root"] = { format = function(v) return v == 0 and "Found" or require("util").note_name(v) end },
  ["env.breakpoint"] = { format = function(v) return require("util").note_name(v + 21) end },   -- (0: A-1, as the DX7 has it)
}

return M
