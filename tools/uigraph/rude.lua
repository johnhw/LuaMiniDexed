-- rude.lua: the walks that end where nothing can be done, and could have been told so before. A situation is rude, as the
-- user of this tool has it from Thimbleby's Press On (notes/ui-graph.md), when a long walk ends in an invalid state that
-- could have been detected earlier. Here: something was so from the start (the card is read-only, say: walk.Conditions),
-- no step of the walk changed it, and at the walk's end
--   refused   an action that does something in the usual walk does nothing
--   nothing   the item's screen has nothing to do: no action changes what it shows, or leads on from it
--   not kept  it is done, and is not written to the card, where the usual walk's is, and nothing on the way said so
--
--   rude.gather(ui) -> t          what the walk ui (walk.lua's) has of this, of which rude.text(t) is a Lua file
--   rude.compare(usual, t) -> { { at = , from = , ends = { { item = , steps = , what = , says = }, ... } }, ... }
--                                 what of t (gathered under a condition; usual itself: its own) is rude, and not so as
--                                 usual too, the longest walk first. at: the first item on the way behind which every end is so: it could have said
--                                 so, or not been there. from: how many actions away that is; steps: the walk, all of it

local graph = require "graph"

local M = {}

local function bare(action) return (action:gsub(" right$", ""):gsub(" left$", "")) end
local function key(x) return x.place .. "|" .. x.kind .. (x.asks or "") end

function M.gather(ui)
  local g, states, far = ui.g, ui.states, graph.distances(ui.g, 1)
  local t = { screens = {}, told = {}, items = {}, acts = {}, nothing = {} }
  -- screens[key] = steps to it, told[key] = what was said on the way, items[place] = steps to it in its list, acts["key|action"] = { what it does }
  local first = {}
  for n, x in ipairs(states) do
    if x.kind == "list" then t.items[x.place] = t.items[x.place] or far[n] end
    if not first[key(x)] then
      first[key(x)], t.screens[key(x)], t.told[key(x)] = n, far[n], ui.told[n]
    end
  end
  local changed = {}
  for _, c in ipairs(ui.changes) do
    local x = states[c.state]
    changed[c.state] = true
    if x.kind ~= "message" then
      local name = key(x) .. "|" .. bare(g.actions[c.action])
      local was = t.acts[name]
      t.acts[name] = { place = x.place, screen = key(x), card = c.card or was and was.card, change = true }
    end
  end
  for _, n in pairs(first) do
    local x = states[n]
    local on = changed[n] or ui.turned[n]
    for a in pairs(ui.turned[n] or {}) do
      local name = key(x) .. "|" .. bare(g.actions[a])
      t.acts[name] = t.acts[name] or { place = x.place, screen = key(x) }
      t.acts[name].turned = true        -- (it shows something else there)
    end
    for a, action in ipairs(g.actions) do
      local y = states[g.to[n][a]]
      if y.kind == "message" and x.kind ~= "message" then
        local name = key(x) .. "|" .. bare(action)
        t.acts[name] = t.acts[name] or { place = x.place, screen = key(x) }
        t.acts[name].says = y.says
      end
      -- (the same item of another TG is no way on)
      on = on or far[g.to[n][a]] > far[n] and (y.place ~= x.place or y.kind ~= x.kind or y.asks ~= x.asks)
    end
    if x.open and not x.asks and x.kind ~= "message" and not on then
      t.nothing[x.place] = { screen = key(x), says = x.shows }
    end
  end
  return t
end

-- t as a Lua file, for another process
function M.text(t)
  local out = {}
  local function put(v)
    if type(v) ~= "table" then out[#out + 1] = type(v) == "string" and ("%q"):format(v) or tostring(v) return end
    out[#out + 1] = "{"
    for k, x in pairs(v) do
      out[#out + 1] = ("[%s]="):format(type(k) == "string" and ("%q"):format(k) or tostring(k))
      put(x)
      out[#out + 1] = ","
    end
    out[#out + 1] = "}"
  end
  put(t)
  return "return " .. table.concat(out)
end

function M.compare(usual, t)
  local ends, all = {}, {}              -- all: every place where something is usually done, or nothing is, and is there
  for name, act in pairs(usual.acts) do
    local there = t.acts[name] or {}
    if act.change and t.screens[act.screen] then
      all[act.place] = true
      local done = there.change or act.card and there.turned
      local what = not done and "refused" or act.card and not there.card and not t.told[act.screen] and "not kept" or nil
      local e = { what = what, says = there.says, steps = t.screens[act.screen] + 1, name = name }
      local was = ends[act.place]
      if what and not t.nothing[act.place]
         and (not was or e.steps > was.steps or e.steps == was.steps and name < was.name) then
        ends[act.place] = e
      end
    end
  end
  for place, x in pairs(t.nothing) do
    all[place] = true
    if t == usual or not usual.nothing[place] then ends[place] = { what = "nothing", says = x.says, steps = t.screens[x.screen] } end
  end
  -- The first item on the way behind which all are so
  local groups, by_name = {}, {}
  for place, e in pairs(ends) do
    local at = place
    local up = at
    while true do
      up = up:match "^(.+)/[^/]*$"
      if not up or not t.items[up] then break end
      local whole = true
      for other in pairs(all) do
        whole = whole and (other:sub(1, #up + 1) ~= up .. "/" or ends[other] ~= nil and ends[other].what == e.what)
      end
      if not whole then break end
      at = up
    end
    local group = by_name[at .. e.what]
    if not group then
      group = { at = at, from = t.items[at] or e.steps, what = e.what, ends = {}, most = 0 }
      by_name[at .. e.what] = group
      groups[#groups + 1] = group
    end
    e.item = place ~= at and place:sub(#at + 2) or nil
    group.ends[#group.ends + 1] = e
    group.most = math.max(group.most, e.steps)
  end
  for _, group in ipairs(groups) do
    table.sort(group.ends, function(a, b) return a.steps < b.steps or a.steps == b.steps and (a.item or "") < (b.item or "") end)
  end
  table.sort(groups, function(a, b) return a.most > b.most or a.most == b.most and a.at < b.at end)
  return groups
end

return M
