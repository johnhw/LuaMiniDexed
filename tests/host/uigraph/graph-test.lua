-- graph-test.lua REPO: tools/uigraph/graph.lua's measures: those of a small graph known by heart, then those of
-- graphs made at random, each worked out again in the plainest way (an arc or a state is taken away, and one looks
-- what can still be reached).

package.path = arg[1] .. "/tools/uigraph/?.lua;" .. package.path
local graph = require "graph"

local failed = 0
local function check(what, got, want)
  if type(got) == "number" and type(want) == "number" and math.abs(got - want) < 1e-9 or got == want then return end
  failed = failed + 1
  print(("FAILED: %s: %s, want %s"):format(what, tostring(got), tostring(want)))
end

-- 1 <-> 2 <-> 3 <-> 4, by "on" and "back"; "home" to 1 from each; and 4's "on" goes to 5, which has no way out
do
  local g = graph.new { "on", "back", "home" }
  for i = 1, 5 do g:state("s" .. i) end
  for i = 1, 4 do g:arc(i, 1, i + 1) g:arc(i, 2, math.max(i - 1, 1)) g:arc(i, 3, 1) end
  for a = 1, 3 do g:arc(5, a, 5) end
  check("a trap: components", #graph.components(g), 2)
  check("a trap: its state", graph.components(g)[2][1], 5)
  check("far", graph.distances(g, 1)[5], 4)
  check("not without on", graph.distances(g, 1, false, { [1] = true })[2], nil)
  check("back without back", graph.distances(g, 1, true, { [2] = true })[4], 1)
  check("a bridge: behind 3", graph.ways(g)[3].n, 3)
  check("a bridge: its arc", graph.ways(g)[3].from * 10 + graph.ways(g)[3].action, 21)
  check("a hinge: behind 2", graph.hinges(g)[2], 3)
  local costs = graph.costs(g)
  check("the most", costs.most, 4)
  check("undo on: once there is no way back", costs.undo[1].never, 1)
  check("undo on: else one", costs.undo[1].mean, 1)
  check("undo home: from 4 it is 3", costs.undo[3].most, 3)
  check("undo home: that is state 4", costs.undo[3].worst, 4)
  check("overrun back: from 3, then 2, to 1", costs.overrun[2].mean, 1)
end

-- 1 -> 2 -> 3 by "on", and "back" but from 3; "home" to 1: 3 has no way back but home. 4, after 3, has none at all
do
  local g = graph.new { "on", "back", "home" }
  for i = 1, 4 do g:state("s" .. i) end
  local to = { { 2, 1, 1 }, { 3, 1, 1 }, { 4, 3, 1 }, { 4, 4, 4 } }
  for n, x in ipairs(to) do for a, m in ipairs(x) do g:arc(n, a, m) end end
  local ways = graph.one_way(g, { [3] = true })
  check("one way: how many", #ways, 1)
  check("one way: which", ways[1] and ways[1][1] * 10 + ways[1][3], 23)
  g:arc(3, 2, 2)
  check("one way: none, once back does it", #graph.one_way(g, { [3] = true }), 0)
end

-- A railroad: 1 leads to 2 and to 6; 2 to 3 to 4 to 5, with nothing else to do but back
do
  local g = graph.new { "on", "other" }
  for i = 1, 6 do g:state("s" .. i) end
  local to = { { 2, 6 }, { 3, 1 }, { 4, 2 }, { 5, 3 }, { 5, 4 }, { 6, 1 } }
  for n, x in ipairs(to) do for a, m in ipairs(x) do g:arc(n, a, m) end end
  local runs = graph.corridors(g)
  check("a railroad: one", #runs, 1)
  check("a railroad: as long", #runs[1], 3)
  check("a railroad: from", runs[1][1], 2)
  check("a railroad: cut by a choice", #graph.corridors(g, { [3] = 1 })[1], 1)
  check("a railroad: not by what is alike", #graph.corridors(g, nil, { 1, 2, 3, 4, 4, 6 })[1], 2)
end

math.randomseed(1)
local function reached(g, gone_state, gone_from, gone_action)
  local seen, queue, n = { true }, { 1 }, 0
  while #queue > 0 do
    local u = table.remove(queue)
    n = n + 1
    for a = 1, #g.actions do
      local v = g.to[u][a]
      if v ~= gone_state and not seen[v] and not (u == gone_from and a == gone_action) then
        seen[v] = true
        queue[#queue + 1] = v
      end
    end
  end
  return n, seen
end
for round = 1, 300 do
  local g, count = graph.new { "a", "b" }, math.random(2, 14)
  for n = 1, count do g:state(tostring(n)) end
  for n = 1, count do for a = 1, 2 do g:arc(n, a, math.random(count)) end end
  local all = reached(g)
  local ways, hinges, what = graph.ways(g), graph.hinges(g), "round " .. round
  local _, there = reached(g)
  for n = 2, count do
    if there[n] then
      local lost = all - reached(g, n) - 1
      check(what .. ": hinge " .. n, hinges[n] or 0, lost)
    end
  end
  for u = 1, count do
    for a = 1, 2 do
      local v = g.to[u][a]
      if there[u] and v ~= 1 then
        local w = ways[v]
        local mine = w and w.from == u and w.action == a and w.n or 0
        check(("%s: bridge %d %d"):format(what, u, a), mine, all - reached(g, nil, u, a))
      end
    end
  end
  local far, sum, pairs_, most = {}, 0, 0, 0
  for n = 1, count do
    far[n] = graph.distances(g, n)
    for m, d in pairs(far[n]) do if m ~= n then sum, pairs_, most = sum + d, pairs_ + 1, math.max(most, d) end end
  end
  local costs = graph.costs(g)
  check(what .. ": the mean", costs.mean, pairs_ > 0 and sum / pairs_ or 0)
  check(what .. ": the most", costs.most, most)
  local alike = 0
  for _, c in ipairs(graph.components(g)) do alike = alike + #c * #c end
  local both = 0
  for n = 1, count do for m = 1, count do if far[n][m] and far[m][n] then both = both + 1 end end end
  check(what .. ": components", alike, both)
  for a = 1, 2 do
    local undo, over = 0, 0
    for u = 1, count do
      local v = g.to[u][a]
      local w = g.to[v][a]
      if v ~= u then undo = undo + (far[v][u] or 0) end
      if v ~= u and w ~= v then over = over + (far[w][v] or 0) end
    end
    check(what .. ": undo", costs.undo[a].sum, undo)
    check(what .. ": overrun", costs.overrun[a].sum, over)
  end
end

-- Hierarchies at random: the actions to their leaves, in a graph made of each; and with each list put in its parent's place
local function actions_to_leaves(top)
  local g, leaves = graph.new { "turn", "turn back", "click" }, {}
  local count = 0
  local function add(list)              -- its first state
    local at = {}
    for i = 1, #list do
      count = count + 1
      at[i] = g:state(tostring(count))
    end
    for i, it in ipairs(list) do
      g:arc(at[i], 1, at[i + 1] or list.round and at[1] or at[i])
      g:arc(at[i], 2, at[i - 1] or list.round and at[#list] or at[i])
      if it.list then g:arc(at[i], 3, add(it.list)) else
        count = count + 1
        local leaf = g:state(tostring(count))
        for a = 1, 3 do g:arc(leaf, a, leaf) end
        g:arc(at[i], 3, leaf)
        leaves[#leaves + 1] = leaf
      end
    end
    return at[1]
  end
  add(top)
  local far, sum = graph.distances(g, 1), 0
  for _, n in ipairs(leaves) do sum = sum + far[n] end
  return sum
end
local function random_list(depth)
  local list = { round = math.random(2) == 1 }
  for i = 1, math.random(5) do
    list[i] = depth < 4 and math.random(3) == 1 and { list = random_list(depth + 1) } or { leaves = 1 }
  end
  return list
end
local lifted = 0
for round = 1, 200 do
  local top = random_list(1)
  local cost, lifts = graph.lifts(top)
  check("hierarchy " .. round, cost, actions_to_leaves(top))
  local better = 0
  local function look(of)
    for i, it in ipairs(of) do
      if it.list then
        table.remove(of, i)
        for k, x in ipairs(it.list) do table.insert(of, i + k - 1, x) end
        if actions_to_leaves(top) < cost then better = better + 1 end
        for _ = 1, #it.list do table.remove(of, i) end
        table.insert(of, i, it)
        look(it.list)
      end
    end
  end
  look(top)
  check(("hierarchy %d: lists too many"):format(round), #lifts, better)
  lifted = lifted + better
end
check("some lists are one too many", lifted > 20, true)
os.exit(failed == 0 and 0 or 1)
