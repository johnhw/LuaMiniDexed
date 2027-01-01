-- fonts.lua (the core sampler): the soundfonts on the card, SD:/soundfonts/*.sf2 (and in folders
-- in it): what synthcore.lua asks of a core's code. Listed once, as Lua starts (a reset lists
-- them again), from the end of each file, where the names of its presets are; their samples are
-- read when a voice names the file (native.md_font_open, _step; the C++ side: font.h).
--
-- Each of a file's own banks is a voice bank, after the kernel's, by the files' names: "Grand",
-- "Grand 8" (its variations of bank 8), "Grand Drums" (128). Voice n is program n - 1, so that
-- a program change means what it does to any player of soundfonts; a number may have none.
--
-- And the WAV files of SD:/samples, which the pad reads too: each folder with some in it is a voice of the bank "Kits",
-- "samples/808/" (an instrument, or a drum kit: wavfont.lua), and each file not in a folder one of the bank "Samples". A voice
-- may name any other by its path on the card or a drive: a file in a folder, a recording.
--
-- And SFZ files (sfz.lua), with their WAV files beside them, in either place: each is a voice of the bank "SFZ".
--
--   fonts.Dir       where they are
--   fonts.kits      { ["samples/808/"] = its files }
--   fonts.files     { [name] = { [bank] = { [program] = its name } } }: what each file has
--   fonts.presets(path) -> that of one file; or nil and why

local M = {}

M.Dir = "SD:/soundfonts"
M.StepBytes = 16384     -- of a file, read in one pass of the main loop, which has the notes to see to
M.files, M.kits = {}, {}
M.Samples = "samples"   -- (SD:/)

local jobs = {}         -- [n] = step: the fonts being made of WAV files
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
    for _ = 1, 16 do            -- (a file has three; where it is only zeros they would have no end)
      if at + 12 > stop then break end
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

-- What was recorded last: in the list of files from then on, and an item of the Soundfont menu puts it in the TG
local function take()
  local record = package.loaded.record
  local path = record and record.status().file
  path = path and path:gsub("^SD:/+", "")
  return path and path:lower():find "%.wav$" and #path <= require("filelist").MaxPath and path or nil
end
local title
local function take_item(menus)
  if not menus["voice.font"] then return end    -- (another synth's)
  local menu = require "menu"
  menu.add(menus["voice.font"], { name = "Last Take", handler = { own = true, live = true,
    get = function(r, _, _, tg)
      local path = take()
      r.title, r.text = "TG" .. tg, path and "Use " .. path:match("([^/]*)%.%w+$") or "None"
      return r
    end,
    select = function(_, tg)
      local path, at = take(), nil
      if not path then return end
      for i, name in ipairs(names) do if name == path then at = i end end
      if not at then
        at = #names + 1
        names[at] = path
      end
      local S, name = require "synth", title(path)
      local ok, why
      menu.sound_step(tg, function()            -- (one step to undo, its name with it)
        ok, why = S.voice_put(tg, "font.file", at - 1)
        if ok then S.set_voice_name(tg, "Take " .. name) end
      end)
      if not ok then menu.message("", "Not used", tostring(why)) return end
      -- (a performance saved with it needs that drive then)
      menu.message("", "Taken", path:find(":", 1, true) and "Keep its drive" or name)
    end } })
end

function M.start()
  require("hooks").on("menu.build", take_item)
  jobs = {}
  require("native").md_font_clear()             -- (Lua starts again: what was loaded is not known)
  M.files = {}
  for i = #names, 1, -1 do names[i] = nil end
  names[1] = ""
  for _, path in ipairs(require("filelist").read(M.Dir, ".sf2", "Soundfonts")) do
    local banks, err = M.presets(M.Dir .. "/" .. path)
    if banks and next(banks) then
      M.files[path], names[#names + 1] = banks, path
    else
      require("fault").warn("Soundfonts", ("%s: %s"):format(path, err or "it has no presets"))
    end
  end
  for _, folder in ipairs { M.Dir, "SD:/" .. M.Samples } do
    for _, path in ipairs(require("filelist").read(folder, ".sfz", "Soundfonts")) do names[#names + 1] = folder:sub(5) .. "/" .. path end
  end
  M.kits = {}
  local alone = {}
  for _, path in ipairs(require("filelist").read("SD:/" .. M.Samples, ".wav", "Samples")) do
    path = M.Samples .. "/" .. path
    local folder = path:match("^(.*/)")
    if folder ~= M.Samples .. "/" then
      if not M.kits[folder] then M.kits[folder], names[#names + 1] = {}, folder end
      table.insert(M.kits[folder], path)
    end
    alone[#alone + 1] = path
  end
  for _, path in ipairs(alone) do names[#names + 1] = path end
end

local function is_font(name) return name:sub(-4):lower() == ".sf2" end
local function is_sfz(name) return name:sub(-4):lower() == ".sfz" end
function title(path) return require("filelist").title(path:sub(-1) == "/" and path:sub(1, -2) .. ".x" or path) end
local function on_card(path) return path:find(":", 1, true) and path or "SD:/" .. path end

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
  local most = require("corespec").MostVoices
  local function bank(name, of)                 -- (more than a bank holds go on in another)
    local voices = {}
    for _, path in ipairs(names) do
      if of(path) then
        if #voices % most == 0 then
          voices = {}
          out[#out + 1] = { name = name, voices = voices }
        end
        voices[#voices + 1] = { name = title(path):sub(1, 20), font = { file = path } }
      end
    end
  end
  bank("SFZ", is_sfz)
  bank("Kits", function(path) return path:sub(-1) == "/" end)
  bank("Samples", function(path) return path:lower():match("^" .. M.Samples .. "/[^/]*%.wav$") end)
  return out
end

-- The files that a voice's name stands for: a folder's, listed anew if it is not one of those found as Lua started
local function files_of(name)
  if name:sub(-1) ~= "/" then return { on_card(name) } end
  local files = {}
  for i, path in ipairs(M.kits[name] or {}) do files[i] = on_card(path) end
  if #files == 0 then
    for _, path in ipairs(require("filelist").read(on_card(name):sub(1, -2), ".wav", "Samples")) do
      if not path:find("/", 1, true) then files[#files + 1] = on_card(name) .. path end
    end
  end
  return files
end

-- What is prepared: a soundfont by its name; WAV files, and whether they are backwards
function M.key(file, get)
  if file ~= "" then                            -- (with its drive in front, if it is read from one)
    local path = is_font(file) and M.Dir .. "/" .. file or on_card(file)
    local there = require("stick").where(path)
    if there ~= path then file = there end
  end
  if file == "" or is_font(file) or is_sfz(file) or not get("reverse") then return file end
  return file .. "\nreversed"
end

M.lists = {
  fonts = {
    label = "Soundfont",
    names = function() return names end,
    key = M.key,
    open = function(key)
      local native, result = require "native", require("prepare").result
      if is_font(key) then return result(native.md_font_open(key:find(":", 1, true) and key or M.Dir .. "/" .. key), native.md_font_error) end
      local files, wavfont = files_of(key:match("^[^\n]*")), require "wavfont"
      if is_sfz(files[1] or "") then
        local n, why, memory = result(native.md_font_new(), native.md_font_error)
        if n then jobs[n] = require("sfz").job(n, files[1]) end
        return n, why, memory
      end
      if #files == 0 then return nil, "there is no WAV file in it" end
      for i = #files, wavfont.MostFiles + 1, -1 do files[i] = nil end
      local n, why, memory = result(native.md_font_new(), native.md_font_error)
      if n then jobs[n] = wavfont.job(n, files, key:find("\n", 1, true) ~= nil) end
      return n, why, memory
    end,
    step = function(n)
      if jobs[n] then return jobs[n](M.StepBytes) end
      local native = require "native"
      return require("prepare").result(native.md_font_step(n, M.StepBytes), native.md_font_error)
    end,
    close = function(n)
      if require("native").md_font_close(n) == 0 then return false end
      jobs[n] = nil
      return true
    end,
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
