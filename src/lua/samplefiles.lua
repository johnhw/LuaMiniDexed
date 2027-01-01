-- samplefiles.lua: the card's WAV files, SD:/samples/*.wav (and in folders in it), as what a synth core's voices name and as
-- voice banks, for a core that makes its sound of one of them (the pad, the granular synth).
--
-- Each folder is a voice bank after the kernel's, each file in it a voice: that file with all else at its
-- default. A folder of more than 128 goes on in the next bank. The files are listed once, as Lua starts.
--
--   samplefiles.Dir           where they are
--   samplefiles.path(key)     the path of what .key gave
--   samplefiles.of(core, group)   for a core whose voices name one as GROUP.file, and a computed sound, if it is empty, as GROUP.shape:
--     .names                  the files, in order; first none (""): a list's names (cores/api.md)
--     .read()                 lists them (the core's start)
--     .banks()                the voice banks of them
--     .key(file)              what is prepared for it: the file, with its drive in front if it is read from one (stick.lua)
--     .shape(name)            the number of a shape, from 0
--     .looks(no_root)         how its file and its root show; no_root: what a root of 0 is

local M = {}

M.Dir = "SD:/samples"

function M.path(key) return key:find(":", 1, true) and key or M.Dir .. "/" .. key end

local function title(path) return require("filelist").title(path) end

function M.of(core, group)
  local names = { "" }
  local L = { names = names }

  function L.read()
    for i = #names, 1, -1 do names[i] = nil end
    names[1] = ""
    for _, path in ipairs(require("filelist").read(M.Dir, ".wav", "Samples")) do names[#names + 1] = path end
  end

  function L.banks()
    local banks, by, most = {}, {}, require("corespec").MostVoices
    for i = 2, #names do
      local folder = names[i]:match("^(.*)/[^/]*$") or ""
      local bank = by[folder]
      if not bank or #bank.voices >= most then
        bank = { name = folder == "" and "Samples" or folder:match("[^/]*$"):gsub("_", " "), voices = {} }
        banks[#banks + 1], by[folder] = bank, bank
      end
      bank.voices[#bank.voices + 1] = { name = title(names[i]):sub(1, 20), [group] = { file = names[i] } }
    end
    return banks
  end

  function L.key(file)
    local path = M.Dir .. "/" .. file
    local there = require("stick").where(path)
    return there == path and file or there
  end

  function L.shape(name)
    for _, rows in ipairs(require("cores").by[core].spec.voice) do
      for _, row in ipairs(rows.group == group and rows or {}) do
        if row[1] == "shape" then for i, c in ipairs(row.choices) do if c == name then return i - 1 end end end
      end
    end
    return 0
  end

  function L.looks(no_root)
    return {
      [group .. ".file"] = { format = function(v)
        local path = names[v + 1]
        return (not path or path == "") and "None" or title(path)
      end },
      [group .. ".root"] = { format = function(v) return v == 0 and no_root or require("util").note_name(v) end },
    }
  end

  return L
end

return M
