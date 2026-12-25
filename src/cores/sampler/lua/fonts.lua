-- fonts.lua (the core sampler): the soundfonts on the card, SD:/soundfonts/*.sf2 (and in folders
-- in it): what synthcore.lua asks of a core's code. Listed once, as Lua starts (a reset lists
-- them again), from the end of each file, where the names of its presets are; their samples are
-- read when a voice names the file (native.md_font_open, _step; the C++ side: font.h).
--
-- Each of a file's own banks is a voice bank, after the kernel's, by the files' names: "Grand",
-- "Grand 8" (its variations of bank 8), "Grand Drums" (128). Voice n is program n - 1, so that
-- a program change means what it does to any player of soundfonts; a number may have none.
--
--   fonts.Dir       where they are
--   fonts.files     { [name] = { [bank] = { [program] = its name } } }: what each file has
--   fonts.presets(path) -> that of one file; or nil and why

local M = {}

M.Dir = "SD:/soundfonts"
M.MaxDepth = 3          -- folders in folders
M.StepBytes = 16384     -- of a file, read in one pass of the main loop, which has the notes to see to
M.files = {}

local names = { "" }    -- the files, in order; first the kernel's own

local function u16(s, at) return s:byte(at) + s:byte(at + 1) * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

-- The chunk whose head is at: its name, its size and (a list's) what it is a list of
local function chunk(f, at)
  f:seek("set", at)
  local head = f:read(12)
  if not head or #head < 12 then return nil end
  return head:sub(1, 4), u32(head, 5), head:sub(9, 12)
end

function M.presets(path)
  local f, why = io.open(path, "rb")
  if not f then return nil, why end
  local function read()
    local id, size, form = chunk(f, 0)
    if id ~= "RIFF" or form ~= "sfbk" then return nil, "no soundfont (SF2)" end
    local at, stop = 12, 8 + size
    while at + 12 <= stop do
      id, size, form = chunk(f, at)
      if not id then break end
      if id == "LIST" and form == "pdta" then
        id, size = chunk(f, at + 12)            -- (phdr is its first, by the format)
        if id ~= "phdr" or size > 38 * 65536 then return nil, "no list of presets" end
        f:seek("set", at + 20)
        local data = f:read(size) or ""
        local banks = {}
        for i = 1, #data - 2 * 38 + 1, 38 do    -- (the last ends the list)
          local program, bank = u16(data, i + 20), u16(data, i + 22)
          local name = data:sub(i, i + 19):match("^[^%z]*"):gsub("[^\32-\126]", " "):match("^%s*(.-)%s*$")
          banks[bank] = banks[bank] or {}
          banks[bank][program] = name ~= "" and name or "Preset " .. program
        end
        return banks
      end
      at = at + 8 + size + size % 2
    end
    return nil, "a part of it is missing"
  end
  local banks, err = read()
  f:close()
  return banks, err
end

local function scan(dir, prefix, depth)
  local lfs, fault = require "lfs", require "fault"
  if lfs.attributes(dir, "mode") ~= "directory" then return end
  local ok, why = lfs.each(dir, function(name, attrs)
    local path = prefix .. name
    if name:sub(1, 1) == "." then return
    elseif attrs.mode == "directory" then
      if depth < M.MaxDepth then scan(dir .. "/" .. name, path .. "/", depth + 1) end
    elseif name:lower():match("%.sf2$") then
      if #path > 100 then fault.warn("Soundfonts", path .. ": its name is too long") return end
      local banks, err = M.presets(dir .. "/" .. name)
      if banks and next(banks) then
        M.files[path] = banks
        names[#names + 1] = path
      else
        fault.warn("Soundfonts", ("%s: %s"):format(path, err or "it has no presets"))
      end
    end
  end)
  if not ok then fault.warn("Soundfonts", why) end
end

function M.start()
  require("native").md_font_clear()             -- (Lua starts again: what was loaded is not known)
  M.files = {}
  for i = #names, 1, -1 do names[i] = nil end
  scan(M.Dir, "", 0)
  table.sort(names, function(a, b) return a:lower() < b:lower() end)
  table.insert(names, 1, "")
end

local function title(path)              -- "pianos/grand_1.sf2": "grand 1"
  return (path:match("([^/]*)%.%w+$"):gsub("_", " "))
end

function M.banks()
  local out = {}
  for _, path in ipairs(names) do
    local order = {}
    for bank in pairs(M.files[path] or {}) do order[#order + 1] = bank end
    table.sort(order)
    for _, bank in ipairs(order) do
      local voices = {}
      for program, name in pairs(M.files[path][bank]) do
        if program < 128 then
          voices[program + 1] = { name = name, font = { file = path, bank = bank, program = program } }
        end
      end
      if bank <= 255 and next(voices) then
        out[#out + 1] = { name = title(path) .. (bank == 128 and " Drums" or bank > 0 and " " .. bank or ""), voices = voices }
      end
    end
  end
  return out
end

M.lists = {
  fonts = {
    label = "Soundfont",
    names = function() return names end,
    open = function(name)
      local ffi, native = require "ffi", require "native"
      local n = native.md_font_open(M.Dir .. "/" .. name)
      if n > 0 then return n end
      return nil, ffi.string(native.md_font_error()), n < 0
    end,
    step = function(n)
      local done = require("native").md_font_step(n, M.StepBytes)
      if done >= 0 then return done end
      return nil, require("ffi").string(require("native").md_font_error()), done == -2
    end,
    close = function(n) return require("native").md_font_close(n) ~= 0 end,
  },
}

-- How the font's own three show: the file by its name, the preset by its name in that file
local function named(bank_of, program_of)
  return function(v, get)
    local banks = M.files[names[get("file") + 1]]
    local bank = banks and banks[bank_of(v, get)]
    return bank and bank[program_of(v, get)]
  end
end
local preset = named(function(_, get) return get("bank") end, function(v) return v end)
M.looks = {
  ["font.file"] = { format = function(v)
    local path = names[v + 1]
    if not path or path == "" then return "Built-in" end
    return title(path)
  end },
  ["font.program"] = { format = function(v, get)
    local name = get and preset(v, get)
    return v + 1 .. (name and " " .. name or "")
  end },
}

return M
