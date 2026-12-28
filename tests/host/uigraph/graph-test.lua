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
os.exit(failed == 0 and 0 or 1)
