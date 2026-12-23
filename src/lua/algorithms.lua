-- algorithms.lua: FM algorithms of a script's own, 33 to 128, beside the
-- DX7's 32. A voice whose algorithm byte is 32-127 plays one (the menus,
-- voice tables and single voice dumps count them 33-128).
--
--   algorithms.define(n, def)   algorithm n (33-128) as def says; true, or
--                               nil and why (nothing changed then)
--   algorithms.clear(n)         n plays as algorithm 1 again
--   algorithms.name(n)          its name, or nil (not defined)
--   algorithms.fallback(n)      the DX7 algorithm (1-32) a packed bank
--                               keeps for n (def.dx7; 1 if none)
--   algorithms.compile(def)     the engine's program (bytes, as
--                               md_algorithm_set takes them), or nil and
--                               why
--
-- A definition:
--
--   { name = "3 pairs",
--     mod = { [1] = { 4 }, [2] = { 5 }, [3] = { 6 } },  -- [op] = the operators
--                                       -- modulating it (their outputs summed)
--     out = { 1, 2, 3 },                -- the operators heard
--     feedback = 6,                     -- one operator onto itself (the
--                                       -- voice's feedback level); nil: none
--     dx7 = 5 }                         -- the nearest DX7 algorithm, for a
--                                       -- packed bank (which holds 1-32)
--
-- Any shape of the six operators, but a ring: numbered any way, each heard
-- or modulating or both, and feedback loops through several of them:
--
--     feedback = { from = 4, to = 6, level = 5, trim = 1 }
--     feedback = { { from = 1, to = 3 }, { from = 4, to = 6, level = 5 }, 2 }
--
-- OP4's output fed back into OP6, which must lead to OP4 through mod
-- (OP6 -> OP5 -> OP4: each modulating only the next, and only the last,
-- OP4, heard or modulating anything else); the operators of the loop are
-- played together, a sample at a time. from = to: one operator onto
-- itself. level: the loop's feedback 0-7 (nil: the voice's); trim: that
-- much less again, each step half (nil: one less for each operator past
-- the first, as a longer loop feeds back harder). A list: several loops
-- (each an operator onto itself, or { from, to, level, trim }), no
-- operator in two.
--
-- The engine plays the program a step at a time (FmCore::set_extended),
-- with the msfa engine's operators on every engine: a DX7 algorithm
-- defined again here sounds the same on msfa, sample for sample, and as
-- msfa has it on mki and opl. The DX7's own 32 are not played this way.
--
-- The definitions are not saved: a script defines them (SD:/lua/scripts,
-- run at boot), and they go when it is unloaded (hooks.on_release): what
-- one replaced is back. A voice on an algorithm no script has defined
-- plays as algorithm 1.

local ffi = require "ffi"
local native = require "native"
local bit = require "bit"
local hooks = require "hooks"
local util = require "util"

local M = {}

M.First, M.Last = 33, 128
M.defined = {}                  -- [n] = { name, dx7, def, program, owner,
                                -- replaced: another's it took the place of }

local function bad_op(op) return type(op) ~= "number" or op ~= math.floor(op) or op < 1 or op > 6 end

local function op_list(v, what)
  if type(v) == "number" then v = { v } end
  if type(v) ~= "table" then return nil, what .. ": an operator or a list of them" end
  local out, seen = {}, {}
  for _, op in ipairs(v) do
    if bad_op(op) then
      return nil, ("%s: %s is not an operator (1-6)"):format(what, tostring(op))
    end
    if not seen[op] then seen[op] = true; out[#out + 1] = op end
  end
  table.sort(out)
  return out
end

function M.compile(def)
  if type(def) ~= "table" then return nil, "a definition: a table" end
  if def.mod ~= nil and type(def.mod) ~= "table" then return nil, "mod: { [op] = { operators } }" end
  -- mods [op]: the operators modulating it (none: nil); targets [op]:
  -- those it modulates
  local mods, targets, heard = {}, {}, {}
  for op = 1, 6 do targets[op] = {} end
  for t, list in pairs(def.mod or {}) do
    if bad_op(t) then return nil, ("mod[%s]: not an operator (1-6)"):format(tostring(t)) end
    local l, err = op_list(list, ("mod[%d]"):format(t))
    if not l then return nil, err end
    for _, m in ipairs(l) do
      if m == t then return nil, ("OP%d modulates itself: that is feedback"):format(t) end
      table.insert(targets[m], t)
    end
    if #l > 0 then mods[t] = l end
  end
  local out, err = op_list(def.out, "out")
  if not out then return nil, err end
  if #out == 0 then return nil, "out: no operator is heard" end
  for _, op in ipairs(out) do heard[op] = true end
  for op = 1, 6 do
    if not heard[op] and #targets[op] == 0 then
      return nil, ("OP%d is neither heard nor modulates anything"):format(op)
    end
  end

  -- the loops: each one's operators in order, to first
  local fbs = def.feedback
  if type(fbs) == "number" or (type(fbs) == "table" and (fbs.from ~= nil or fbs.to ~= nil)) then
    fbs = { fbs }
  end
  if fbs ~= nil and type(fbs) ~= "table" then
    return nil, "feedback: an operator, { from = op, to = op }, or a list of them"
  end
  local loops, loop_of = {}, {}         -- loop_of[op]: its loop
  for _, fb in ipairs(fbs or {}) do
    if type(fb) == "number" then fb = { from = fb, to = fb } end
    if type(fb) ~= "table" then return nil, "feedback: an operator, or { from = op, to = op }" end
    local from, to = fb.from, fb.to
    if bad_op(from) or bad_op(to) then return nil, "feedback: from and to, operators (1-6)" end
    local chain = { to }
    local cur = to
    while cur ~= from do
      if #targets[cur] == 0 then
        return nil, ("feedback from OP%d to OP%d: OP%d does not lead to OP%d"):format(from, to, to, from)
      end
      if heard[cur] or #targets[cur] ~= 1 then
        return nil, ("feedback from OP%d to OP%d: OP%d must modulate one operator only, on the way to OP%d"):format(
          from, to, cur, from)
      end
      cur = targets[cur][1]
      if #chain >= 6 or cur == to then
        return nil, ("feedback from OP%d to OP%d: OP%d does not lead to OP%d"):format(from, to, to, from)
      end
      chain[#chain + 1] = cur
    end
    local x = { ops = chain, level = 8, trim = #chain - 1 }
    if fb.level ~= nil then
      if type(fb.level) ~= "number" or fb.level ~= math.floor(fb.level) or fb.level < 0 or fb.level > 7 then
        return nil, "feedback.level: 0-7 (nil: the voice's)"
      end
      x.level = fb.level
    end
    if fb.trim ~= nil then
      if type(fb.trim) ~= "number" or fb.trim ~= math.floor(fb.trim) or fb.trim < -8 or fb.trim > 8 then
        return nil, "feedback.trim: -8 to 8"
      end
      x.trim = fb.trim
    end
    for _, op in ipairs(chain) do
      if loop_of[op] then return nil, ("OP%d is in two feedback loops"):format(op) end
      loop_of[op] = x
    end
    loops[#loops + 1] = x
  end
  local prev = {}                       -- the operator before in its loop
  for _, x in ipairs(loops) do
    for i, op in ipairs(x.ops) do prev[op] = x.ops[i - 1] end
  end

  -- the nodes: each loop, each other operator; node[op]
  local nodes, node = {}, {}
  for _, x in ipairs(loops) do
    x.loop = true
    nodes[#nodes + 1] = x
    for _, op in ipairs(x.ops) do node[op] = x end
  end
  for op = 6, 1, -1 do
    if not node[op] then
      local x = { ops = { op } }
      nodes[#nodes + 1] = x
      node[op] = x
    end
  end

  -- their order: each after what modulates it (the higher numbers first
  -- where it may: the DX7's order)
  local before, after = {}, {}
  for _, x in ipairs(nodes) do before[x], after[x] = 0, {} end
  for t, l in pairs(mods) do
    for _, m in ipairs(l) do
      if prev[t] ~= m then
        local a, b = node[m], node[t]
        if a == b then return nil, ("OP%d modulates OP%d in its own feedback loop"):format(m, t) end
        table.insert(after[a], b)
        before[b] = before[b] + 1
      end
    end
  end
  local order, done = {}, {}
  while #order < #nodes do
    local pick
    for _, x in ipairs(nodes) do
      if not done[x] and before[x] == 0 then pick = x break end
    end
    if not pick then return nil, "the operators modulate each other in a ring: only feedback may" end
    done[pick] = true
    order[#order + 1] = pick
    pick.step = #order
    for _, b in ipairs(after[pick]) do before[b] = before[b] - 1 end
  end

  -- the sums: one for each set of modulators (but the loop's own), held
  -- from its first writer's step to its last reader's, in a signal 1-6
  local sums, by_key, sum_of = {}, {}, {}
  for t = 1, 6 do
    local l = {}
    for _, m in ipairs(mods[t] or {}) do if prev[t] ~= m then l[#l + 1] = m end end
    if #l > 0 then
      local key = table.concat(l, ",")
      local x = by_key[key]
      if not x then
        x = { key = key, writers = l, first = 7, last = 0 }
        for _, m in ipairs(l) do x.first = math.min(x.first, node[m].step) end
        by_key[key] = x
        sums[#sums + 1] = x
      end
      x.last = math.max(x.last, node[t].step)
      sum_of[t] = x
    end
  end
  table.sort(sums, function(a, b) return a.first < b.first or (a.first == b.first and a.key < b.key) end)
  local held = {}                       -- [signal] = the sum
  for _, x in ipairs(sums) do
    for b = 1, 6 do
      if held[b] and held[b].last < x.first then held[b] = nil end
    end
    for b = 1, 6 do
      if not held[b] then held[b], x.signal = x, b break end
    end
    if not x.signal then return nil, "more than six sums held at once" end
  end

  -- the program
  local bytes = { #order }
  for _, x in ipairs(order) do
    local last = x.ops[#x.ops]
    local outm, fresh = heard[last] and 1 or 0, 0
    for _, s in ipairs(sums) do
      for _, m in ipairs(s.writers) do
        if m == last then
          outm = bit.bor(outm, bit.lshift(1, s.signal))
          if s.first == x.step then fresh = bit.bor(fresh, bit.lshift(1, s.signal)) end
        end
      end
    end
    bytes[#bytes + 1] = #x.ops
    bytes[#bytes + 1] = x.loop and 1 or 0
    bytes[#bytes + 1] = x.loop and x.level or 0
    bytes[#bytes + 1] = (x.loop and x.trim or 0) + 8
    bytes[#bytes + 1] = outm
    bytes[#bytes + 1] = fresh
    for k = 1, 6 do bytes[#bytes + 1] = x.ops[k] and 6 - x.ops[k] or 0 end
    for k = 1, 6 do
      local op = x.ops[k]
      bytes[#bytes + 1] = op and sum_of[op] and sum_of[op].signal or 0
    end
  end
  return bytes
end

local function slot(n)
  if type(n) ~= "number" or n ~= math.floor(n) or n < M.First or n > M.Last then
    return nil, ("algorithm %s: a script's are %d-%d"):format(tostring(n), M.First, M.Last)
  end
  return n
end

-- Algorithm n in the engine as definition d (M.defined's) has it, or as
-- algorithm 1 (nil); false if the engine refused it
local function send(n, d)
  local p = d and d.program
  return native.md_algorithm_set(n, p and ffi.new("uint8_t[?]", #p, p), p and #p or 0) == 1
end

function M.define(n, def)
  local ok, err = slot(n)
  if not ok then return nil, err end
  if type(def) ~= "table" then return nil, ("algorithm %d: a definition: a table"):format(n) end
  if def.name ~= nil and type(def.name) ~= "string" then return nil, "name: text" end
  local dx7 = def.dx7 or 1
  if type(dx7) ~= "number" or dx7 ~= math.floor(dx7) or dx7 < 1 or dx7 > 32 then
    return nil, "dx7: a DX7 algorithm, 1-32"
  end
  local program
  program, err = M.compile(def)
  if not program then return nil, ("algorithm %d: %s"):format(n, err) end
  local d = { name = def.name, dx7 = dx7, def = def, program = program, owner = hooks.owner_now() }
  if not send(n, d) then return nil, ("algorithm %d: the engine refused it"):format(n) end
  -- (another script's, back when this one goes; not its own from before.
  -- MiniDexed's own, the console's, never goes)
  d.replaced = d.owner and util.unstack(M.defined[n], d.owner)
  M.defined[n] = d
  return true
end

function M.clear(n)
  local ok, err = slot(n)
  if not ok then return nil, err end
  send(n, nil)
  M.defined[n] = nil
  return true
end

-- A script's definitions go with it (hooks.release)
function M.release(owner)
  for n, d in pairs(M.defined) do
    local top = util.unstack(d, owner)
    if top ~= d then
      M.defined[n] = top
      send(n, top)
    end
  end
end
hooks.on_release("algorithms", M.release)

function M.name(n)
  local d = M.defined[n]
  return d and d.name
end

function M.fallback(n)
  if type(n) == "number" and n >= 1 and n <= 32 then return n end
  local d = M.defined[n]
  return d and d.dx7 or 1
end

for n = M.First, M.Last do send(n, nil) end     -- (none until a script's)

return M
