-- circuit.lua: a made-up circuit on the Pi's header, for pinsafe-test.lua: the
-- pins are nodes, joined to each other, the supply and ground by resistors, with
-- capacitors on them; the Pi pulls a pin by 50 kOhm or drives it by 50 Ohm, and
-- reads it with the threshold of a real one. What the circuit offers is
-- pinguard.io's (levels, pull, try, watch, probe, recover, wait, kick, shorted).
--
--   local c = circuit.new { threshold = 1.3 }
--   c:wire(5, "ground", 0)     a resistor (Ohm; 0: a wire) from a GPIO to another,
--                              "ground", "3.3V", "5V", or a node of any other name
--                              (a module's own: "module +")
--   c:capacitor(5, 100e-9)     farads from a GPIO to ground
--   c:signal(5)                a clock on it: it changes at every look
--   c:device(sda, scl, address)   an I2C device, with its pull-ups to the supply
--                              (pulls = false: none); stuck = true: it holds SDA
--                              until it is clocked
--   c.everything = true        every I2C address answers (noise); c.held_after = n: the
--                              clock stays low after n of them; c.probes: how many were asked
--   c.driven_against           the longest (us) a pin was driven against a wire to
--                              ground or the supply: what a test holds short
--   c.io                       for survey.run

local M = {}
M.__index = M

local Rails = { ground = 0, ["3.3V"] = 3.3, ["5V"] = 5 }
local Pull, Drive = 50e3, 50

function M.new(opts)
  local c = setmetatable({ resistors = {}, capacitors = {}, signals = {}, devices = {}, pulls = {}, volts = {},
                           threshold = 1.3, driven_against = 0, tries = 0, clock = 0 }, M)
  for k, v in pairs(opts or {}) do c[k] = v end
  c:wire(2, "3.3V", 1800)               -- (every Pi's own)
  c:wire(3, "3.3V", 1800)
  c.io = c:make_io()
  c:solve(100)
  return c
end

function M:wire(a, b, ohm)
  self.resistors[#self.resistors + 1] = { a, b, ohm or 0 }
  return self
end
function M:capacitor(pin, farad) self.capacitors[pin] = farad return self end
function M:signal(pin) self.signals[pin] = true return self end
function M:device(sda, scl, address, opts)
  opts = opts or {}
  if opts.pulls ~= false then self:wire(sda, "3.3V", 4700):wire(scl, "3.3V", 4700) end
  self.devices[#self.devices + 1] = { sda = sda, scl = scl, address = address, stuck = opts.stuck }
  return self
end

-- The voltages, by relaxation; a capacitor goes towards where its node would
-- settle, for us microseconds
function M:solve(us, driven, level)
  -- (what a wire joins is one node, a rail's if a rail is on it)
  local same = {}
  local function node_of(n)
    while same[n] do n = same[n] end
    return n
  end
  for _, r in ipairs(self.resistors) do
    if r[3] == 0 then
      local a, b = node_of(r[1]), node_of(r[2])
      if Rails[a] then a, b = b, a end
      if a ~= b then same[a] = b end
    end
  end
  local joined, nodes = {}, {}
  local function join(node, other, ohm)
    node, other = node_of(node), node_of(other)
    if Rails[node] or node == other then return end
    if not joined[node] then joined[node] = {} nodes[#nodes + 1] = node end
    table.insert(joined[node], { other, 1 / ohm })
  end
  for pin = 0, 27 do join(pin, "ground", 1e9) end
  for _, r in ipairs(self.resistors) do
    if r[3] > 0 then
      join(r[1], r[2], r[3])
      join(r[2], r[1], r[3])
    end
  end
  for pin, pull in pairs(self.pulls) do
    if pull ~= 0 and pin ~= driven then join(pin, pull > 0 and "3.3V" or "ground", Pull) end
  end
  if driven then join(driven, level == 1 and "3.3V" or "ground", Drive) end
  for _, d in ipairs(self.devices) do
    if d.stuck then join(d.sda, "ground", 30) end
  end
  local v = {}
  for _, n in ipairs(nodes) do v[n] = self.volts[n] or 0 end
  for name, volt in pairs(Rails) do v[name] = volt end
  local function towards(node)
    local sum, g = 0, 0
    for _, j in ipairs(joined[node]) do
      sum, g = sum + (v[j[1]] or 0) * j[2], g + j[2]
    end
    return sum / g, 1 / g
  end
  for _ = 1, 3000 do
    local most = 0
    for _, n in ipairs(nodes) do
      local to, ohm = towards(n)
      local farad = self.capacitors[n]
      if farad then
        local was = self.volts[n] or 0
        to = was + (to - was) * (1 - math.exp(-us * 1e-6 / (ohm * farad)))
      end
      most = math.max(most, math.abs(to - v[n]))
      v[n] = to
    end
    if most < 1e-5 then break end
  end
  for pin = 0, 27 do v[pin] = v[node_of(pin)] end
  self.volts = v
  return v
end

function M:read()
  local bits = 0
  for pin = 0, 27 do
    self.flip = not self.flip
    local high = (self.volts[pin] or 0) > self.threshold
    if self.signals[pin] then high = self.flip end
    if high then bits = bits + 2 ^ pin end
  end
  return bits
end

function M:make_io()
  local c = self
  local io = {}
  function io.pull(pin, pull) c.pulls[pin] = pull end
  function io.wait(us) c.clock = c.clock + us c:solve(us) end
  function io.levels() return c:read() end
  function io.try(pin, level, us)
    c.pulls[pin] = 0
    c.tries = c.tries + 1
    c.clock = c.clock + us
    local v = c:solve(us, pin, level)
    if math.abs(v[pin] - (level == 1 and 3.3 or 0)) > 1.5 then
      c.driven_against = math.max(c.driven_against, us)
    end
    return c:read()
  end
  function io.watch(us)
    c:solve(us)
    c.clock = c.clock + us
    local n = {}
    for pin = 0, 27 do n[pin] = c.signals[pin] and math.floor(us / 2) or 0 end
    return n
  end
  function io.probe(sda, scl, address)
    c.clock = c.clock + 500
    c.probes = (c.probes or 0) + 1
    if c.held_after and c.probes > c.held_after then return -1 end
    if c.everything then return 1 end
    c.pulls[sda], c.pulls[scl] = 1, 1
    local v = c:solve(100)
    if v[sda] <= c.threshold or v[scl] <= c.threshold then return -1 end
    for _, d in ipairs(c.devices) do
      if d.sda == sda and d.scl == scl and d.address == address then return 1 end
    end
    return 0
  end
  function io.recover()
    c.pulls[2], c.pulls[3] = 1, 1
    local v = c:solve(100)
    local bits = (v[2] <= c.threshold and 1 or 0) + (v[3] <= c.threshold and 2 or 0)
    if bits == 1 then
      for _, d in ipairs(c.devices) do
        if d.scl == 3 then d.stuck = false end
      end
      v = c:solve(100)
    end
    return bits + (v[2] <= c.threshold and 4 or 0) + (v[3] <= c.threshold and 8 or 0)
  end
  function io.kick() end
  local shorted = 0
  function io.shorted(pins) shorted = require("bit").bor(shorted, pins) return shorted end
  return io
end

-- What newcomers buy
-- A KY-040 knob: its + (and with it 10 kOhm on clock and data) on supply (nil:
-- nowhere), its ground on ground
function M:ky040(clock, data, switch, supply, ground)
  self.modules = (self.modules or 0) + 1
  local plus, minus = "module + " .. self.modules, "module - " .. self.modules
  self:wire(clock, plus, 10e3):wire(data, plus, 10e3)
  if supply then self:wire(plus, supply, 0) end
  if ground then self:wire(minus, ground, 0) end
  self.knobs = self.knobs or {}
  self.knobs[#self.knobs + 1] = { clock = clock, data = data, switch = switch, minus = minus }
  return self
end

return M
