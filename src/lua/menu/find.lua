-- menu/find.lua: a search of all the menus (Ctrl+F in a list on the HDMI screen: menukeys.lua), and of the settings that no
-- item sets by that name (the volume at the start, say). Words in any order: of an item's name, of the menus it is in, and of what it sets ("reverb_send"). Found first
-- is the list it was asked in, then the names that hold every word, then the rest, then the settings of the file alone.
--
-- An item chosen is highlighted in its own list, never opened: nothing is set off. A setting of the file says its
-- value, and where it is set. Of the TGs, only the one whose menus are open is looked in (else TG 1), as they are alike.
--
--   find.items(l)          everything there is to find, from the list l (menu.list()): made once a search
--   find.find(all, text)   the record to choose from (menu.choices's)
--   find.Secret            a setting whose name has this does not show its value

local config = require "config"
local datafile = require "datafile"
local menu = require "menu"

local M = {}

M.Secret = "password"
M.SayMs = 6000                  -- (a setting's value and where it is set: longer to read than a message)
M.Skip = { ["Learn Mode"] = true }      -- (the same items again, to learn)

-- What a setting of the file says of itself, shown as it is written there
local function say(row)
  local path = row[1]
  local v = config.get(path)
  local text = path:find(M.Secret, 1, true) and "(not shown)" or v == nil and "not set"
               or type(v) == "table" and datafile.serialize(v):gsub("%s+", " ") or datafile.value_text(v)
  menu.message(path, text, "(minidexed.lua)", M.SayMs)
end

function M.items(l)
  local all, seen, set = {}, {}, {}
  local tg = menu.tg()
  local function add(rank, name, where, what, choose)
    all[#all + 1] = { rank = rank, name = name:lower(), hay = (name .. " " .. where .. " " .. (what or "")):lower(),
                      text = where == "" and name or name .. "  " .. where, choose = choose }
  end
  -- (a list that is there twice, as an operator's is for each of them, is looked in once)
  local function walk(list, path)
    if seen[list] then return end
    seen[list] = true
    for i, it in ipairs(list) do
      local sub, here = it.menu, list == l.items
      if it.path then set[it.path] = true end
      local where = path .. "/" .. it.name
      add(here and 1 or 2, it.name, path:sub(2), it.path, function() menu.go(where, true) end)
      if type(sub) == "table" and not M.Skip[it.name] then
        if sub.of_tg then sub = it.param == tg and menu.tg_menu(tg) end
        if sub and not sub.choices then walk(sub, where) end    -- (a list with a search of its own is the library's)
      end
    end
    for _, it in ipairs(list.all or {}) do if it.path then set[it.path] = true end end
  end
  -- (from here first: what is in several places, as an operator's items, is found in the one that is open)
  walk(l.items, (menu.path():gsub("/$", "")))
  walk(menu.menus.main, "")
  for _, row in ipairs(config.schema) do
    if not set[row[1]] then add(4, row[1], "minidexed.lua", nil, function() say(row) end) end
  end
  return all
end

function M.find(all, text)
  local words, found = {}, { {}, {}, {}, {} }
  for w in text:lower():gmatch("%S+") do words[#words + 1] = w end
  for _, x in ipairs(all) do
    local named, held = true, true
    for _, w in ipairs(words) do
      named = named and x.name:find(w, 1, true) ~= nil
      held = held and x.hay:find(w, 1, true) ~= nil
    end
    if held then
      local group = found[x.rank ~= 4 and not named and 3 or x.rank]
      group[#group + 1] = x
    end
  end
  local names, hits = {}, {}
  for _, group in ipairs(found) do
    for _, x in ipairs(group) do names[#names + 1], hits[#hits + 1] = x.text, x end
  end
  return { title = "All menus", names = names, current = 0, choose = function(k) hits[k].choose() end }
end

return M
