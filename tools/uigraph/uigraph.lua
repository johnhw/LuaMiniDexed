-- uigraph.lua REPO OUT [-t TGS] [-s SYNTH,...] [-c FILE] [-a] [-u]: the report of tools/uigraph/uigraph.sh, whose header says what these are.
-- With -w CONDITION it only walks the menus as they are then (walk.Conditions), and prints what rude.lua gathers of it.
-- walk.lua makes the graph, graph.lua measures it, and this says it in words; notes/ui-graph.md, what each measure means.

local repo, out = arg[1], arg[2]
package.path = repo .. "/tools/uigraph/?.lua;" .. package.path
local graph = require "graph"
local rude = require "rude"
local walk = require "walk"

local options, every = {}, false
do
  local i = 3
  while arg[i] do
    if arg[i] == "-a" then every = true
    elseif arg[i] == "-u" then options.usual = true
    elseif arg[i] == "-w" then i = i + 1 options.condition = arg[i]
    elseif arg[i] == "-t" then i = i + 1 options.tgs = assert(tonumber(arg[i]), "-t: a number of TGs")
    elseif arg[i] == "-s" then
      i = i + 1
      options.cores = {}
      for name in assert(arg[i], "-s: synths"):gmatch "[^,]+" do table.insert(options.cores, name) end
    elseif arg[i] == "-c" then i = i + 1 options.change = assert(arg[i], "-c: a file")
    else error("uigraph: " .. arg[i] .. "?", 0) end
    i = i + 1
  end
end
local Few, Dodgy = 6, 30                -- lines of a long list, and of the dodgy places, without -a
local Long = 12                         -- items in a list, from which it is a long one
local Worth = 0.005                     -- of all the actions to all the items: a level that costs less is no matter
local Rare = 0.2                        -- what a control does in no more of the states than this is an exception

local ui = walk(repo, out, options)
local g, states = ui.g, ui.states
local function say(text, ...) print(select("#", ...) > 0 and text:format(...) or text) end
local function heading(text) say("\n%s\n%s", text, ("-"):rep(#text)) end
local function percent(n, of) return of == 0 and "0%" or ("%.0f%%"):format(100 * n / of) end
local function name(n) return g.names[n] end
local function size(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

if #ui.strange > 0 then
  say "The walk met what its model has not, so the graph is not to be believed: mend walk.lua, or the menus."
  for i = 1, math.min(every and #ui.strange or Few, #ui.strange) do say("  %s", ui.strange[i]) end
  os.exit(1)
end
if options.condition then
  local t = rude.gather(ui)
  t.restarts = {}
  for _, x in ipairs(ui.restarts) do
    if states[x.state].kind ~= "message" then t.restarts[g.names[x.state]] = g.actions[x.action] end
  end
  io.write(rude.text(t))
  os.exit(0)
end

-- The first state of each place (one TG, one operator, for all), and what changes there: [n][a] = the change
local first, places, changes = {}, {}, {}
local function key(x) return x.place .. "|" .. x.kind .. tostring(x.open) .. (x.asks or "") end
for n, x in ipairs(states) do
  if not first[key(x)] then
    first[key(x)] = n
    places[#places + 1] = n
  end
end
for _, c in ipairs(ui.changes) do
  changes[c.state] = changes[c.state] or {}
  changes[c.state][c.action] = c
end

---------------------------------------------------------------------------
local arcs, nothing = 0, 0
for n in ipairs(states) do
  for a in ipairs(g.actions) do
    arcs = arcs + 1
    if g.to[n][a] == n then nothing = nothing + 1 end
  end
end
heading "The graph"
say("%d states, %d without the TGs and operators alike; %d actions in each: %s", #states, #places, #g.actions,
    table.concat(g.actions, ", "))
say("%d arcs, of which %s go back to their own state (a value is turned, or nothing happens)", arcs, percent(nothing, arcs))

---------------------------------------------------------------------------
heading "Can one get everywhere, and back?"
local components = graph.components(g)
say(#components == 1 and "Yes: from every state there is a way to every other (one strongly connected component)."
    or "No: %d strongly connected components, the largest of %d states. Not in it:", #components, #components[1])
for i = 2, #components do say("  %s%s", name(components[i][1]), #components[i] > 1 and (" and %d more"):format(#components[i] - 1) or "") end
local ways = graph.ways(g)
say("Bridges: %d of the %d states are reached by one arc only. Hinges: %d states are on the only way to others; on the\nonly way back to the start: %d.",
    size(ways), #states, size(graph.hinges(g)), size(graph.hinges(g, true)))
say "What part of the states can be reached, and what part can get back to the start, if some action is not known"
say "(all of them, both ways, without any other one of them):"
local function known(text, without)
  local there, back = size(graph.distances(g, 1, false, without)), size(graph.distances(g, 1, true, without))
  if there < #states or back < #states then say("  %-34s %5s %5s", text, percent(there, #states), percent(back, #states)) end
end
local hidden = {}
for a, action in ipairs(g.actions) do
  known("without " .. action, { [a] = true })
  if not action:find "^turn" and action ~= "click" then hidden[a] = true end
end
known("knowing only the turns and the click", hidden)
local list = {}
for n, w in pairs(ways) do if states[n].kind == "list" and g.actions[w.action]:find "click" then list[#list + 1] = { n, w } end end
table.sort(list, function(a, b) return a[2].n > b[2].n or a[2].n == b[2].n and a[1] < b[1] end)
say "The bridges with the most behind them (a click that nothing else does):"
for i = 1, math.min(every and #list or Few, #list) do
  say("  %-32s %5d states", name(list[i][2].from), list[i][2].n)
end

---------------------------------------------------------------------------
heading "How far"
local from_start, costs = graph.distances(g, 1), graph.costs(g)
local sum, far = 0, {}
for _, n in ipairs(places) do
  local x = states[n]
  if x.open and not x.asks and x.kind ~= "message" then
    sum = sum + from_start[n]
    far[#far + 1] = n
  end
end
table.sort(far, function(a, b) return from_start[a] > from_start[b] or from_start[a] == from_start[b] and a < b end)
say("An item's screen is %.1f actions from the start on average (TG1's and OP1's; %d items). The farthest:", sum / #far, #far)
for i = 1, math.min(every and #far or Few, #far) do say("  %3d  %s", from_start[far[i]], name(far[i])) end
say("From any state to any other: %.1f on average (the characteristic path length); the most %d (the diameter):", costs.mean, costs.most)
say("  %s  to  %s", name(costs.worst[1]), name(costs.worst[2]))

-- (the lists: how many items, and whether turning on from the last comes to the first)
local lists = {}
local turn = 1
local function turned_on(n)             -- (past the Back row)
  local m = g.to[n][turn]
  return states[m].back and g.to[m][turn] or m
end
for _, n in ipairs(places) do
  local x = states[n]
  if x.kind == "list" and x.at == x.items and not x.back then
    local to = states[turned_on(n)]
    lists[#lists + 1] = { path = x.place:match "^(.*)/" ~= "" and x.path or "/", items = x.items,
                          round = x.items > 1 and to.path == x.path and to.at == 1 }
  end
end
table.sort(lists, function(a, b) return a.items > b.items or a.items == b.items and a.path < b.path end)
say "The longest lists:"
for i = 1, math.min(every and #lists or Few, #lists) do
  local l = lists[i]
  say("  %3d items  %-28s %s", l.items, l.path, l.round and "goes round" or "stops at its ends")
end

---------------------------------------------------------------------------
heading "Railroads: long ways with nothing to choose"
local choices, alike = {}, {}
for n, x in ipairs(states) do           -- (to change what is there is a choice)
  local m = first[key(x)]
  choices[n] = (changes[m] or ui.turned[m]) and 1 or 0
  alike[n] = not x.back and key(x)      -- (the same item of the next TG is no way on, nor is a Back row)
end
local corridors = graph.corridors(g, choices, alike)
local longest = corridors[1] or {}
say("States in a row in which one thing alone leads on, and nothing else can be done: %d at the most%s", #longest,
    longest[1] and (", from %s"):format(name(longest[1])) or "")
local runs, all_runs, all_steps = {}, 0, 0
for _, n in ipairs(far) do
  local most, run, of, last = 0, 0, nil, nil
  for _, a in ipairs(ui.how[n]) do
    run = a == last and run + 1 or 1
    if run > most then most, of = run, a end
    last = a
  end
  runs[#runs + 1] = { n = n, run = most, of = of }
  all_runs, all_steps = all_runs + most, all_steps + #ui.how[n]
end
table.sort(runs, function(a, b) return a.run > b.run or a.run == b.run and a.n < b.n end)
say("Of the way to an item's screen, %s is one action again and again, each time past an item that is not wanted; the most:",
    percent(all_runs, all_steps))
say("  %d of the %d actions to %s are \"%s\"", runs[1].run, #ui.how[runs[1].n], name(runs[1].n), g.actions[runs[1].of])

---------------------------------------------------------------------------
heading "Depth: is the hierarchy deeper than its items need?"
-- The lists as a tree, by what a click leads to
local function tree()
  local by_path, top = {}, nil
  local function list_of(x)
    by_path[x.path] = by_path[x.path] or { path = x.path, place = x.place:match "^(.*)/" }
    return by_path[x.path]
  end
  local click = 1
  for a, action in ipairs(g.actions) do if action:find "click$" and not action:find "double" then click = a break end end
  for n, x in ipairs(states) do
    if x.kind == "list" and not x.back then
      local list, m = list_of(x), g.to[n][click]
      local y = states[m]
      if x.at == x.items and x.items > 1 then
        local z = states[turned_on(n)]
        list.back = states[g.to[n][turn]].back
        list.round = z.path == x.path and z.at == 1
      end
      list[x.at] = y.kind == "list" and y.depth > x.depth and { list = list_of(y) } or { leaves = 1 }
      if x.depth == 0 then top = list end
    end
  end
  return top
end
local top = tree()
local deep, leaves, deepest = {}, 0, 0
local function count_depth(list, d)
  for _, it in ipairs(list) do
    if it.list then count_depth(it.list, d + 1) else
      deep[d], leaves, deepest = (deep[d] or 0) + 1, leaves + 1, math.max(deepest, d)
    end
  end
end
count_depth(top, 1)
local parts, need = {}, 1
for d = 1, deepest do parts[#parts + 1] = ("%d at %d"):format(deep[d] or 0, d) end
while Long ^ need < leaves do need = need + 1 end
say("%d items (every TG's) by how many lists deep they are: %s.", leaves, table.concat(parts, ", "))
say("Lists of %d items would hold as many in %d levels; there are %d.", Long, need, deepest)
local whole, lifts = graph.lifts(top)
local flat = {}                         -- (the same list of each TG and operator: one)
for _, l in ipairs(lifts) do
  local f = flat[l.list.place]
  if not f then
    f = { place = l.list.place, has = #l.list, items = l.items, of = l.of.place, saves = 0, places = 0 }
    flat[l.list.place], flat[#flat + 1] = f, f
  end
  f.saves, f.places = f.saves + l.saves / whole, f.places + 1
end
table.sort(flat, function(a, b) return a.saves > b.saves or a.saves == b.saves and a.place < b.place end)
say "Lists whose items would be nearer, on average, in their parent's place (the longer list counted):"
for i = 1, math.min(every and #flat or Few, #flat) do
  local f = flat[i]
  if f.saves < Worth / 10 and not every then break end
  say("  %-28s its %2d items in %-16s which then has %2d: %4.1f%% less to all items", f.place, f.has,
      f.of == "" and "/," or f.of .. ",", f.items, 100 * f.saves)
end
if #flat == 0 then say "  none" end
local tiny = {}
local seen_tiny = {}
local function look_tiny(list)
  for _, it in ipairs(list) do
    if it.list then
      if #it.list <= 2 and not seen_tiny[it.list.place] then
        seen_tiny[it.list.place] = true
        tiny[#tiny + 1] = it.list
      end
      look_tiny(it.list)
    end
  end
end
look_tiny(top)
for i, l in ipairs(tiny) do tiny[i] = ("%s (%d)"):format(l.place, #l) end
say("Levels of one or two items: %s", #tiny > 0 and table.concat(tiny, ", ") or "none")

---------------------------------------------------------------------------
heading "Mistakes: what it costs to take an action back"
say "(moving about: arcs that lead to another state. Most: the worst case, and where)"
say("  %-22s %6s %6s %5s %7s  %s", "", "moves", "mean", "most", "overrun", "worst where")
local sum_undo, count = 0, 0
for a, action in ipairs(g.actions) do
  local u, o = costs.undo[a], costs.overrun[a]
  sum_undo, count = sum_undo + u.sum, count + u.arcs - u.never
  say("  %-22s %6s %6.1f %5d %7s  %s", action, percent(u.arcs, #states), u.mean, u.most,
      o.arcs > 0 and ("%.1f"):format(o.mean) or "-", u.worst and name(u.worst) or "")
end
say("  %-22s %6s %6.1f", "all (the undo cost)", "", sum_undo / math.max(count, 1))
local function twice(a, b)              -- (a then b: of how many states where a moves is it back)
  local moved, back = 0, 0
  for n in ipairs(states) do
    local m = g.to[n][a]
    if m ~= n then
      moved = moved + 1
      if g.to[m][b] == n then back = back + 1 end
    end
  end
  return back, moved
end
local function number(action) for a, x in ipairs(g.actions) do if x == action then return a end end end
for _, p in ipairs { { "turn right", "turn left" }, { "click", "long press" },
                     { "press and turn right", "press and turn left" } } do
  local a, b = number(p[1]), number(p[2])
  if a and b then
    local back, moved = twice(a, b)
    say("  %s, then %s, is back where it was in %s of the states where it moved", p[1], p[2], percent(back, moved))
  end
end

---------------------------------------------------------------------------
-- What an action does in a state, in a word or two
local function does(n, a)
  local m = g.to[n][a]
  local x, y = states[n], states[m]
  local change = changes[n] and changes[n][a]
  if y.kind == "message" then return "does something, with a message" end
  if m == n then return change and "changes it" or ui.said[n] and ui.said[n][a] and "says so in passing (undo, a refusal)" or "nothing" end
  if m == 1 and g.actions[a] == "double click" then return "goes to the start" end
  if (y.asks or x.asks) and y.path == x.path then return y.asks and "asks, or waits" or "answers" end
  if y.depth > x.depth then return "opens it" end
  if y.depth < x.depth then return change and "changes it, and goes back" or "goes back" end
  return y.path == x.path and "moves" or "goes to the next one alike"
end
heading "Does a control do the same everywhere?"
say("(of the %d places; what it does in at most %s of a kind of screen is an exception, and named below.", #places, percent(Rare, 1))
say " Turns to the left are left out: they do as those to the right)"
local exceptions = {}
local Kinds = { { "list", "in a list" }, { "value", "on a value" }, { "screen", "on another screen" } }
for a, action in ipairs(g.actions) do
  for _, kind in ipairs(action:find " left$" and {} or Kinds) do
    local what, of = {}, 0
    for _, n in ipairs(places) do
      if states[n].kind == kind[1] and not states[n].asks then
        local d = does(n, a)
        what[d] = what[d] or {}
        table.insert(what[d], n)
        of = of + 1
      end
    end
    local order = {}
    for d in pairs(what) do order[#order + 1] = d end
    table.sort(order, function(p, q) return #what[p] > #what[q] or #what[p] == #what[q] and p < q end)
    local text = {}
    for _, d in ipairs(order) do
      text[#text + 1] = ("%s %s"):format(d, percent(#what[d], of))
      if d ~= order[1] and #what[d] / of <= Rare and d ~= "nothing" then
        exceptions[#exceptions + 1] = { action = action, kind = kind[2], does = d, usual = order[1], where = what[d] }
      end
    end
    say("  %-22s %-18s %s", action, kind[2], table.concat(text, ", "))
  end
end

---------------------------------------------------------------------------
-- What the walks under the other conditions gave (uigraph.sh), and where they, and this one, are rude
local conditions = {}
do
  local usual = rude.gather(ui)
  local function add_condition(what, t)
    conditions[#conditions + 1] = { what = what, t = t, groups = rude.compare(usual, t) }
  end
  usual.restarts = {}
  add_condition("all is as usual, and nothing done yet", usual)
  for _, c in ipairs(walk.Conditions) do
    local f = loadfile(("%s/%s/rude.lua"):format(out, c[1]))
    if f then add_condition(c[2], f()) end
  end
end

---------------------------------------------------------------------------
-- The dodgy places, worst first
local dodgy = {}
local function add(rank, weight, where, why) dodgy[#dodgy + 1] = { rank = rank, weight = weight, where = where, why = why } end
local tally = { changes = #ui.changes, back = 0, undo = 0, near = 0, lost = 0, reset = 0, unsaved = 0, knob = 0 }

local reset = {}                        -- (the actions that lead to the start from most states)
for a in ipairs(g.actions) do
  local n = 0
  for u in ipairs(states) do if g.to[u][a] == 1 then n = n + 1 end end
  if n > #states / 2 then reset[a] = true end
end
local one_way = graph.one_way(g, reset)
for i = 2, #components do
  add(1, #components[i], name(components[i][1]), "no way back from it to the start, or no way to it")
end
-- (one too many of the action that led there, and it is done)
local function overrun(n, a)
  for from in ipairs(states) do
    if from ~= n and g.to[from][a] == n and not states[from].asks and states[from].kind ~= "message" then return from end
  end
end
local by_list = {}                      -- (the items of one list with the same fault: one line)
for _, c in ipairs(ui.changes) do
  local x, action = states[c.state], g.actions[c.action]
  local asked = x.asks ~= nil or x.kind == "message"
  if c.back then tally.back = tally.back + 1
  elseif c.near then tally.near = tally.near + 1
  elseif c.undo then tally.undo = tally.undo + 1
  else tally.lost = tally.lost + 1 end
  local kind = c.saved and "unsaved" or c.reload and "reset" or c.undo and "undo" or c.new and "new" or "lost"
  if not c.back and not c.near and c.knob then kind, tally.knob = "knob", tally.knob + 1
  elseif not c.back and not c.near and (c.saved or c.reload) then tally[kind] = tally[kind] + 1 end
  if not c.back and not asked and not (c.knob and not c.near) then
    local what = c.near and "near" or kind
    local from = action == "click" and overrun(c.state, c.action)
    action = action:gsub(" right$", ""):gsub(" left$", "")
    local list = table.concat({ x.place:match "^(.*)/", what, from and "again" or "", action }, "|")
    local l = by_list[list]
    if not l then
      l = { path = x.place:match "^(.*)/", what = what, items = {}, seen = {}, from = from, action = action, card = c.card }
      by_list[list] = l
      by_list[#by_list + 1] = l
    end
    local item = x.open and x.path:match "[^/]*$" or x.item
    if not l.seen[item] then
      l.seen[item] = true
      l.items[#l.items + 1] = item
    end
  end
end
local Why = {
  lost = { 2, "%s: done at once, without a question, and nothing takes it back" },
  reset = { 3, "%s: the knob brings it back only by loading the performance again, which throws away all else that is not saved" },
  unsaved = { 3, "%s: what was changed there and not saved is gone: turning back finds it as it was saved" },
  undo = { 3, "%s: no one action of the knob brings back what was there (the menus' undo does)" },
  new = { 9, "%s: a file that was not there, without a question: nothing is lost by it" },
  near = { 10, "%s: turned back it is not quite what it was (its value was between its steps)" },
}
for _, l in ipairs(by_list) do
  local why = Why[l.what]
  local text = why[2]:format(l.action) .. (l.card and l.what == "lost" and " (" .. l.card:gsub("^SD:/", "") .. ")" or "")
  if l.from then text = text .. ("; one click too many at %s does it"):format(name(l.from)) end
  add(why[1], #l.items + (l.from and 100 or 0), (l.path == "" and "/" or l.path) .. ": " .. table.concat(l.items, ", "), text)
end
for _, l in ipairs(lists) do
  if l.items > Long and not l.round then
    add(6, l.items, l.path, ("a list of %d items that stops at its ends: its last is %d detents away, and would be 1 if it went round")
      :format(l.items, l.items - 1))
  end
end
for _, x in ipairs(one_way) do
  add(3, 1, name(x[1]), ("%s: the only way back is through a reset, to the start"):format(g.actions[x[2]]))
end
local Ends = {
  ["not kept"] = { 4, "done, but not kept, which the display does not say" },
  refused = { 5, "a walk to a refusal, which was so from the start" },
  nothing = { 5, "a walk to a screen where nothing can be done, which was so from the start" },
}
for _, c in ipairs(conditions) do
  local of = {}                         -- [what] = its places, the longest walk first
  for _, x in ipairs(c.groups) do
    of[x.what] = of[x.what] or { most = x.most }
    table.insert(of[x.what], ("%s (%d)"):format(x.at, x.most))
  end
  for what, list in pairs(of) do
    add(Ends[what][1], list.most, table.concat(list, ", "), ("when %s: %s (the actions to its end)"):format(c.what, Ends[what][2]))
  end
end
if #longest > 3 then
  add(7, #longest, name(longest[1]), ("%d states in a row in which one thing alone leads on: a railroad"):format(#longest))
end
for _, f in ipairs(flat) do
  if f.has == 1 then add(7, f.saves, f.place, "a level for one item, which could be in the list above it")
  elseif f.saves >= Worth and f.items <= Long then
    add(7, f.saves, f.place, ("a level for %d items, which would be nearer in the list above it (then of %d)"):format(f.has, f.items))
  end
end
for _, e in ipairs(exceptions) do
  local where = {}
  for _, n in ipairs(e.where) do where[#where + 1] = states[n].place end
  add(8, 100 - #where, table.concat(where, ", ", 1, math.min(#where, every and #where or 4)) .. (not every and #where > 4 and ", ..." or ""),
      ("%s %s %s, and %s nearly everywhere else"):format(e.action, e.kind, e.does, e.usual == "nothing" and "does nothing" or e.usual))
end
table.sort(dodgy, function(a, b)
  if a.rank ~= b.rank then return a.rank < b.rank end
  if a.weight ~= b.weight then return a.weight > b.weight end
  return a.where < b.where
end)

heading "What is changed, and what takes it back"
say("%d (place, action) pairs change something. Taken back at once by one action: %d; nearly: %d; only by undo: %d; by nothing: %d.",
    tally.changes, tally.back, tally.near, tally.undo, tally.lost)
say("Of those by undo, the knob has it for %d: back to the list, then press and turn left.", tally.knob)

heading "Reset dependency: a way back, but only one that throws away more"
local named = {}
for a in pairs(reset) do named[#named + 1] = g.actions[a] end
say("In the menus: %d arcs whose only way back is through a reset (%s).%s", #one_way, table.concat(named, ", "),
    one_way[1] and (" The first: %s, %s"):format(name(one_way[1][1]), g.actions[one_way[1][2]]) or "")
say("What an action changed: %d of the pairs above come back only as the performance is loaded again, with all else that is not saved;",
    tally.reset)
say("for %d more what is lost is what was not saved. (The menus' undo has neither fault.)", tally.unsaved)
for _, c in ipairs(conditions) do
  for where, action in pairs(c.t.restarts) do
    say("When %s: %s, %s, restarts the Pi: what is not saved is lost, and it is the only way there to a card that can be written.",
        c.what, where, action)
  end
end

heading "Rude: a walk that ends where nothing can be done, which was so before it began"
for _, c in ipairs(conditions) do
  say("When %s:%s", c.what, #c.groups == 0 and " none" or "")
  for i = 1, math.min(every and #c.groups or Few, #c.groups) do
    local x = c.groups[i]
    local list = {}
    for _, e in ipairs(x.ends) do list[#list + 1] = e.item and ("%s %d"):format(e.item, e.steps) or nil end
    if not every and #list > 6 then list[7] = "..." for k = 8, #list do list[k] = nil end end
    say("  %3d  %-9s %s%s", x.most, x.what, x.at, #list > 0 and (" (from %d on): %s"):format(x.from, table.concat(list, ", ")) or "")
    if every and x.ends[#x.ends].says then say("       \"%s\"", x.ends[#x.ends].says) end
  end
  if not every and #c.groups > Few then say("  (%d more: -a)", #c.groups - Few) end
end

heading "The dodgy places, worst first"
for i = 1, math.min(every and #dodgy or Dodgy, #dodgy) do
  say("%2d. %s\n      %s", i, dodgy[i].where, dodgy[i].why)
end
if not every and #dodgy > Dodgy then say("(%d more: -a)", #dodgy - Dodgy) end
