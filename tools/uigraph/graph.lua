-- graph.lua: a user interface as a graph: its states, and the arcs between them, one for each action that a user
-- can do in each state; and what can be counted of it. Nothing here knows of MiniDexed (walk.lua does).
--
--   local g = graph.new { "turn right", "click", ... }    the actions
--   g:state(name) -> n                the state of that name, made if it is new: numbered from 1, which is the start
--   g:arc(from, action, to)           (action: its number) an action that does nothing goes back to its own state
--   g.names[n], g.actions[a], g.to[n][a]
--
--   graph.distances(g, from [, back [, without]]) -> { [n] = least actions from there, or nil }
--                                     back: to it, not from it; without: { [a] = true }, actions nobody does
--   graph.components(g) -> the strongly connected components, { { n, ... }, ... }, largest first
--   graph.ways(g) -> { [n] = { n = how many states, from = , action = } }    the bridges in: state n
--                                     has one arc in that counts, and without it those states cannot be reached
--                                     from the start (nor n itself: it is one of them)
--   graph.hinges(g [, back]) -> { [n] = how many other states cannot be reached from the start but through n }
--                                     (back: cannot get back to the start)
--   graph.costs(g) -> { mean = , most = , worst = { from, to }, pairs = ,  between any two states;
--                       undo = { [a] = { arcs = , nothing = , mean = , most = , worst = from } },  to take one action back;
--                       overrun = { [a] = { arcs = , mean = , most = } } }        ... done once too often
--
-- "Actions" are counted as in Thimbleby and Gow's paper (notes/ui-graph.md): each is one, a detent as a press is.

local ffi = require "ffi"

local M = {}

local G = {}
G.__index = G

function M.new(actions)
  return setmetatable({ actions = actions, names = {}, to = {}, by_name = {} }, G)
end

function G:state(name)
  local n = self.by_name[name]
  if not n then
    n = #self.names + 1
    self.names[n], self.to[n], self.by_name[name] = name, {}, n
  end
  return n
end

function G:arc(from, action, to) self.to[from][action] = to end

-- [n] = { the states next to it }: forward, or back (those that lead to it)
local function neighbours(g, back, without)
  local next_to = {}
  for n = 1, #g.names do next_to[n] = {} end
  for n = 1, #g.names do
    for a = 1, #g.actions do
      local to = g.to[n][a]
      if to and to ~= n and not (without and without[a]) then
        local list = next_to[back and to or n]
        list[#list + 1] = back and n or to
      end
    end
  end
  return next_to
end

local function spread(next_to, from)
  local far, queue, i = { [from] = 0 }, { from }, 1
  while queue[i] do
    local n = queue[i]
    for _, to in ipairs(next_to[n]) do
      if not far[to] then
        far[to] = far[n] + 1
        queue[#queue + 1] = to
      end
    end
    i = i + 1
  end
  return far, queue
end

function M.distances(g, from, back, without) return (spread(neighbours(g, back, without), from)) end

-- (Each is what a state reaches and is reached by; there are few, so no cleverer way is needed)
function M.components(g)
  local forward, backward, seen, list = neighbours(g), neighbours(g, true), {}, {}
  for n = 1, #g.names do
    if not seen[n] then
      local one, there = {}, spread(forward, n)
      for m in pairs((spread(backward, n))) do
        if there[m] then
          one[#one + 1], seen[m] = m, true
        end
      end
      table.sort(one)
      list[#list + 1] = one
    end
  end
  table.sort(list, function(a, b) return #a > #b or #a == #b and a[1] < b[1] end)
  return list
end

-- [n] = the last state that every way from the start to n goes through (its dominator: Cooper, Harvey
-- and Kennedy's simple algorithm); size[n] = the states with n on every way to them, itself too
local function dominators(g, back)
  local next_to, before = neighbours(g, back), neighbours(g, not back)
  -- (in an order in which each comes after one that leads to it: the reverse of the postorder)
  local place, order, stack, at = {}, {}, { 1 }, { 1 }
  local seen = { true }
  while #stack > 0 do
    local n = stack[#stack]
    local to = next_to[n][at[#stack]]
    if to then
      at[#stack] = at[#stack] + 1
      if not seen[to] then
        seen[to] = true
        stack[#stack + 1], at[#stack + 1] = to, 1
      end
    else
      order[#order + 1] = n
      place[n] = #order
      stack[#stack] = nil
    end
  end
  local over, changed = { 1 }, true
  while changed do
    changed = false
    for i = #order - 1, 1, -1 do
      local n, new = order[i], nil
      for _, p in ipairs(before[n]) do
        if over[p] then
          local a, b = p, new or p
          while a ~= b do
            while place[a] < place[b] do a = over[a] end
            while place[b] < place[a] do b = over[b] end
          end
          new = a
        end
      end
      if over[n] ~= new then over[n], changed = new, true end
    end
  end
  local size = {}
  for _, n in ipairs(order) do
    size[n] = (size[n] or 0) + 1
    if n ~= 1 then size[over[n]] = (size[over[n]] or 0) + size[n] end
  end
  return over, size
end

function M.hinges(g, back)
  local _, size = dominators(g, back)
  local list = {}
  for n, behind in pairs(size) do if n ~= 1 and behind > 1 then list[n] = behind - 1 end end
  return list
end

function M.ways(g)
  local over, size = dominators(g)
  -- (n is reached by one arc alone, whatever comes back to it from the states behind it)
  local function behind(m, n)
    while m ~= 1 and m ~= n do m = over[m] end
    return m == n
  end
  local list, several = {}, {}
  for u = 1, #g.names do
    for a = 1, #g.actions do
      local n = g.to[u][a]
      if n and n ~= u and n ~= 1 and over[u] and not behind(u, n) then
        if list[n] then several[n] = true end
        list[n] = { n = size[n], from = u, action = a }
      end
    end
  end
  for n in pairs(several) do list[n] = nil end
  return list
end

local function tally() return { arcs = 0, nothing = 0, sum = 0, most = 0, never = 0 } end
local function add(t, cost, from)
  t.arcs = t.arcs + 1
  if cost == 255 then t.never = t.never + 1 return end          -- (there is no way back)
  t.sum = t.sum + cost
  if cost > t.most then t.most, t.worst = cost, from end
end

function M.costs(g)
  local count, kinds, next_to = #g.names, #g.actions, neighbours(g)
  -- (the arcs flat, for speed: every state is a start in turn. A cost is held in a byte, 255 for no way)
  local first, flat = ffi.new("int32_t[?]", count + 2), {}
  for n = 1, count do
    first[n] = #flat
    for _, to in ipairs(next_to[n]) do flat[#flat + 1] = to end
  end
  first[count + 1] = #flat
  local arcs = ffi.new("int32_t[?]", #flat + 1)
  for i, to in ipairs(flat) do arcs[i - 1] = to end
  local far, queue = ffi.new("uint8_t[?]", count + 1), ffi.new("int32_t[?]", count + 1)
  -- [n] = the arcs whose way back, or whose overrun's, starts at n: { a, from, ... }
  local back_from, over_from = {}, {}
  for n = 1, count do back_from[n], over_from[n] = {}, {} end
  local undo, overrun = {}, {}
  for a = 1, kinds do
    undo[a], overrun[a] = tally(), tally()
    for u = 1, count do
      local v = g.to[u][a]
      if v == u then undo[a].nothing = undo[a].nothing + 1
      elseif v then
        local list, w = back_from[v], g.to[v][a]
        list[#list + 1], list[#list + 2] = a, u
        if w and w ~= v then
          list = over_from[w]
          list[#list + 1], list[#list + 2] = a, v
        end
      end
    end
  end
  local sum, pairs_, most, worst, never = 0, 0, 0, nil, 0
  for from = 1, count do
    ffi.fill(far, count + 1, 255)
    far[from], queue[0] = 0, from
    local i, last = 0, 1
    while i < last do
      local n = queue[i]
      local next_far = far[n] + 1
      assert(next_far < 255, "graph.costs: states 255 actions apart")
      for k = first[n], first[n + 1] - 1 do
        local to = arcs[k]
        if far[to] == 255 then
          far[to], queue[last] = next_far, to
          last = last + 1
          sum = sum + next_far
        end
      end
      i = i + 1
    end
    pairs_, never = pairs_ + last - 1, never + count - last
    if far[queue[last - 1]] > most then most, worst = far[queue[last - 1]], { from, queue[last - 1] } end
    for _, what in ipairs { { back_from, undo }, { over_from, overrun } } do
      local list = what[1][from]
      for k = 1, #list, 2 do add(what[2][list[k]], far[list[k + 1]], list[k + 1]) end
    end
  end
  for _, list in ipairs { undo, overrun } do
    for _, t in ipairs(list) do t.mean = t.arcs > t.never and t.sum / (t.arcs - t.never) or 0 end
  end
  return { mean = pairs_ > 0 and sum / pairs_ or 0, most = most, worst = worst, pairs = pairs_, never = never,
           undo = undo, overrun = overrun }
end

return M
