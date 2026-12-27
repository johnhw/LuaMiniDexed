-- menu/library.lua: the library of voices (library.lua) in a TG's menus: Library, its folders as
-- menus, filled as they are opened, and its files as lists of voices, each heard as it is stepped
-- to. Nothing changes until then: a file opened says how many voices it has.
--
--   Library / Find / Text    a name typed, or part of one, or of a file's or folder's
--                  / Found   the voices that have it, stepped through
--           / Keep           the TG's voice into the favourites (synth.keep_voice)
--           / (folders, files)
--
-- Select on a voice keeps it. On the screen, Ctrl+F searches the whole library from anywhere in it:
-- the arrows play what they go to, Enter closes the list.
--
--   library.install(H, E)    adds H.library_fill, H.library_voice, H.keep (E: the menu engine,
--                            menu.lua), and E.find_text (what is typed in Text: menu/text.lua)

local actions = require "actions"
local sched = require "sched"
local S = require "synth"

local M = {}

M.ProgressMs = 300              -- how often the menu says how much is read
M.TextSize = 16                 -- the longest text looked for with an encoder

function M.install(H, E)
  local s, menu = E.s, E.menu
  local found, found_text, found_in = {}, "", 0         -- the last search's voices; of which generation
  local function lib() return S.library and S.library() end

  local function look_for(text)
    local ids, n = lib().find(text)
    found, found_text, found_in = ids, text, lib().generation
    return ids, n
  end

  -------------------------------------------------------------------------
  -- The voices of a file, or those found: how many, the i-th, which is id

  local function voices_of(what)
    local L = lib()
    if what == "found" then return found end
    local list, f = {}, L.file(what)
    if f then
      for id = f.first, f.first + f.count - 1 do if not L.blank(id) then list[#list + 1] = id end end
    end
    return list
  end
  -- (kept: a step looks at the same one again and again)
  local list, list_of, list_in
  local function voices_in(what)
    if found_in ~= lib().generation then found, found_in = {}, lib().generation end     -- (read again since)
    local generation = what == "found" and found or lib().generation
    if list_of ~= what or list_in ~= generation then
      list, list_of, list_in = voices_of(what), what, generation
    end
    return list
  end
  local function place(ids, id)         -- (nil: not there)
    local i = E.place(ids, id)
    return i > 0 and i or nil
  end

  local function name(id) return (lib().name(id):gsub("%s+$", "")) end

  local function hear(tg, id)
    local step = E.note_whole(E.voices_undo(tg))
    local ok, why = lib().play(tg, id)
    E.noted(step)
    if not ok then menu.message("Library", "Not read", tostring(why)) end
    return ok
  end

  local function keep(tg) actions.run("voice_keep:" .. tg) end

  -- A list to choose from (menu.choices): ids, by name (and where: the file); moved to, each is heard
  local function to_choose(title, ids, current, where)
    local L, names = lib(), {}
    for i, id in ipairs(ids) do
      if where then                     -- (the file first: a screen's list cuts what is long)
        local f = L.file(L.file_of(id))
        names[i] = ("%s  %s, %s"):format(L.name(id), f.name, L.folder(f.folder).name)
      else names[i] = name(id) end
    end
    local tg = E.tg()
    local function play(k)
      hear(tg, ids[k])
      E.flush()
    end
    return { title = title, names = names, current = current or 0, choose = play, moved = play }
  end
  local function find(text)
    if not text:find("%S") then return nil end
    if not lib().ready() then
      return to_choose(("Reading: %d%%"):format(lib().progress() * 100), {})
    end
    local ids, n = lib().find(text)     -- (Found keeps what Text looked for)
    return to_choose(("Library: %d"):format(n), ids, 0, true)
  end

  function H.library_voice(event)
    local it, tg = E.item(), E.tg()
    local L = lib()
    local ids = voices_in(it.param)
    local at = place(ids, L.current(tg))
    if event == "up" or event == "down" then
      local to = not at and (event == "up" and 1 or #ids) or at + (event == "up" and 1 or -1)
      if ids[to] and hear(tg, ids[to]) then at = to end
      E.flush()
    elseif event == "select" then
      if at then keep(tg) end
      return
    elseif event == "press_down" or event == "press_up" then
      return E.shortcut(event)
    elseif not E.is_redraw(event) then
      return
    end
    local found_here = it.param == "found"
    if not at then
      E.screen("TG" .. tg, found_here and found_text or it.name,
               #ids == 0 and "None" or #ids == 1 and "1 voice" or #ids .. " voices", false, #ids > 0)
      return
    end
    E.screen("TG" .. tg, ("%d/%d"):format(at, #ids), name(ids[at]), at > 1, at < #ids)
  end
  E.Values[H.library_voice] = {
    tg = true,
    get = function(r, it, _, tg)
      if not (S.library and lib().ready()) then return nil end
      local id = lib().current(tg)
      local f = id and it.param ~= "found" and lib().file(it.param)
      if not id or (f and (id < f.first or id >= f.first + f.count))
         or not f and not place(voices_in(it.param), id) then return nil end
      r.text = name(id)
      return r
    end,
    choices = function(it, _, tg)
      local ids = voices_in(it.param)
      local c = to_choose(it.name, ids, place(ids, lib().current(tg)))
      c.find = find
      return c
    end,
  }

  function H.keep(event)
    if event == "select" then return keep(E.tg()) end
    if event == "press_down" or event == "press_up" then return E.shortcut(event) end
    if not E.is_redraw(event) then return end
    E.screen("TG" .. E.tg(), "Select: keep", S.voice_name(E.tg()), false, false)
  end

  -------------------------------------------------------------------------
  -- The folders, filled as they are opened (menu.lua: a menu's fill)

  local function choices_of(m)
    local c = E.items_to_choose(m)
    c.find = find
    return c
  end

  local folder_items
  local function open_folder(i)
    return { choices = choices_of, fill = function(m) folder_items(m, i) end }
  end
  function folder_items(m, i)
    local L = lib()
    local folder = L.folder(i)
    if not folder then return end               -- (read again since: it has another number)
    for k = #m, 1, -1 do m[k] = nil end
    if i == 1 then
      m[1] = { name = "Find", handler = H.menu, param = 0, menu = {
        { name = "Text", handler = H.text, param = "library_find" },
        { name = "Found", handler = H.library_voice, param = "found" } } }
      m[2] = { name = "Keep", handler = H.keep }
    end
    -- (a folder and a file, or a zip, may be of one name; menu.go goes by names, and so does undo)
    local taken = {}
    for _, it in ipairs(m) do taken[it.name] = true end
    local function unique(name)
      local one, n = name, 1
      while taken[one] do
        n = n + 1
        one = ("%s (%d)"):format(name, n)
      end
      taken[one] = true
      return one
    end
    for _, k in ipairs(folder.folders) do
      m[#m + 1] = { name = unique(L.folder(k).name), handler = H.menu, param = 0, menu = open_folder(k) }
    end
    for _, k in ipairs(folder.files) do
      m[#m + 1] = { name = unique(L.file(k).name), handler = H.library_voice, param = k }
    end
    if L.count() == 0 then m[#m + 1] = { name = "No voices in it", handler = H.menu, menu = {}, param = 0 } end
  end

  -- The library's own menu: while it is read, how much of it is
  local waiting = nil
  function H.library_fill(m)
    local L = lib()
    m.choices = choices_of
    L.open()
    if L.ready() then return folder_items(m, 1) end
    local function tell()
      for k = #m, 1, -1 do m[k] = nil end
      m[1] = { name = ("Reading: %d%%"):format(L.progress() * 100), handler = H.menu, menu = {}, param = 0 }
    end
    tell()
    if waiting then waiting:cancel() end
    waiting = sched.every(M.ProgressMs, function()
      if L.ready() then folder_items(m, 1) else tell() end
      if s.current == m then
        s.selection = 1
        E.handle("update")
      end
      if L.ready() then
        waiting = nil
        return false
      end
    end)
    waiting.keep = true
  end

  -- What is typed in Text, looked for (menu/text.lua)
  E.find_text = {
    initial = function() return found_text end,
    done = function(text)
      local _, n = look_for((text:gsub("%s+$", "")))
      E.handle("back")
      E.handle("up")                    -- (on Found)
      menu.message("Library", found_text, n == 1 and "1 voice" or n .. " voices")
    end,
  }
end

return M
