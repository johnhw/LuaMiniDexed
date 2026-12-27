-- watch.lua: what moves on the header while its owner turns the knobs and
-- presses the buttons: each pin's changes counted, and a knob found on pins that
-- nothing uses. Looked at every main-loop pass (quicker than a hand by far, and
-- free: one read of the pins); no natives, so that the host test plays a knob.
--
--   local w = watch.new(spare, used, levels)   { [gpio] = true }: pins that nothing
--                                uses, and the controls'; levels: as they are now
--   w:step(levels, now)          the pins' levels at now (us)
--   w.moved[gpio]                its changes so far
--   w.followed[gpio]             those of them that came after another pin's change, as a turned knob's
--                                do: of a press's two, one at most
--   w.pressed[gpio]              true: it went low and came back (a button)
--   w.knobs                      a list of { clock, data }: two spare pins that turned
--                                as a knob's do, one after the other, watch.Alternate
--                                times with less than watch.GapUs between; the
--                                one that goes low first is the clock, as when it
--                                is turned to the right; then also a third, its
--                                switch, if one is pressed next
--   watch.misfit(e, moved, followed, spare)   an encoder ({ clock, data, switch }) one wire of
--                                which is on another pin, by what moved (moved(pin),
--                                followed(pin): its changes) as it was turned: the fields that fit,
--                                and "swapped" (its own pins) or "elsewhere" (one of
--                                the list spare), nil and nil if none does; then the
--                                field that is still, "clock" or "data"; nil alone
--                                if there is nothing to say
--   watch.rewired(e, fields)     a copy of the encoder with these pins. One that another of
--                                its wires had goes to that one in exchange: no two are
--                                ever the same (config.lua leaves out one with such)
--   watch.take(list, slot, fields)   a copy of the encoders' list with slot's rewired so;
--                                another encoder's wire that was on one of these pins
--                                gets the pin that slot gave up (their wires crossed)
--   w:use(spare, used)           other pins from here on (what was seen stays)

local bit = require "bit"

local M = {}
M.__index = M

M.Alternate = 10                -- (two clicks and a half: no two buttons do that, as each
                                -- goes down and up before the other)
M.GapUs = 3000000               -- (someone turns it a click at a time, and looks up between)
M.SettleUs = 2000               -- a contact bounces for so long: one change

local band, bxor, lshift = bit.band, bit.bxor, bit.lshift

M.Turned, M.Still = 6, 4        -- changes of the wire that is right; and of the one astray

function M.misfit(e, moved, followed, spare)
  local mc, md = moved(e.clock), moved(e.data)
  local quiet = mc >= M.Turned and md == 0 and "data" or md >= M.Turned and mc == 0 and "clock"
  if not quiet then return nil end
  -- (in turn with the wire that is right, that is: a switch pressed a few times moves too)
  local function astray(g) return moved(g) >= M.Still and followed(g) * 4 >= moved(g) * 3 end
  if e.switch and astray(e.switch) then
    return { [quiet] = e.switch, switch = e[quiet] }, "swapped", quiet
  end
  local best
  for _, g in ipairs(spare) do
    if astray(g) and (not best or moved(g) > moved(best)) then best = g end
  end
  return best and { [quiet] = best } or nil, best and "elsewhere" or nil, quiet
end

local Wires = { "clock", "data", "switch" }
function M.rewired(e, fields)
  local out = {}
  for k, v in pairs(e) do out[k] = v end
  for _, wire in ipairs(Wires) do
    local pin = fields[wire]
    if pin then
      for _, other in ipairs(Wires) do
        if other ~= wire and out[other] == pin then out[other] = out[wire] end
      end
      out[wire] = pin
    end
  end
  if fields.resolution then out.resolution = fields.resolution end
  return out
end

function M.take(list, slot, fields)
  local out, gave, has = {}, {}, {}
  for i, e in ipairs(list) do out[i] = M.rewired(e, i == slot and fields or {}) end
  for _, wire in ipairs(Wires) do has[out[slot][wire] or 0] = true end
  for _, wire in ipairs(Wires) do
    local was = list[slot][wire]
    if was and not has[was] then gave[#gave + 1] = was end
  end
  for i, e in ipairs(out) do
    for _, wire in ipairs(Wires) do
      if i ~= slot and e[wire] and has[e[wire]] then e[wire] = table.remove(gave, 1) or e[wire] end
    end
  end
  return out
end

function M.new(spare, used, levels)
  local w = setmetatable({ moved = {}, followed = {}, pressed = {}, at = {}, last = levels, turns = {}, before = -1, before_at = 0, knobs = {}, with = {}, leads = {} }, M)
  for g = 0, 27 do w.moved[g], w.followed[g], w.at[g] = 0, 0, -math.huge end
  w:use(spare, used)
  return w
end

function M:use(spare, used)
  self.spare, self.mask = spare, 0
  for g = 0, 27 do
    if spare[g] or used[g] then self.mask = bit.bor(self.mask, lshift(1, g)) end
  end
end

-- The pair a pin last moved in (0: none yet)
function M:pair(g) return self.with[g] or 0 end

-- The knob that a pin is one of
function M:knob_on(g)
  for _, k in ipairs(self.knobs) do
    if k[1] == g or k[2] == g or k[3] == g then return k end
  end
end

-- A spare pin changed: the one before it another, and not long ago? Counted by pair
function M:follow(g, now, levels)
  local before = self.before
  if before >= 0 and before ~= g and now - self.before_at < M.GapUs then
    local pair = math.min(before, g) * 32 + math.max(before, g)
    self.with[g], self.with[before] = pair, pair
    local n = (self.turns[pair] or 0) + 1
    self.turns[pair] = n
    -- (g goes low while the other is still high: it leads)
    if band(levels, lshift(1, g)) == 0 and band(levels, lshift(1, before)) ~= 0 then
      self.leads[pair] = (self.leads[pair] or 0) + (g < before and 1 or -1)
    end
    if n >= M.Alternate and not self:knob_on(g) and not self:knob_on(before) then
      local low, high = math.min(before, g), math.max(before, g)
      if (self.leads[pair] or 0) < 0 then low, high = high, low end
      self.knobs[#self.knobs + 1] = { low, high }
    end
  elseif before ~= g then
    for pair in pairs(self.turns) do self.turns[pair], self.leads[pair] = 0, 0 end
  else                          -- (twice the same: a button, or a knob turned back)
    local pair = self:pair(g)
    self.turns[pair] = math.max((self.turns[pair] or 0) - 2, 0)
  end
  self.before, self.before_at = g, now
end

function M:step(levels, now)
  local changed = band(bxor(levels, self.last), self.mask)
  self.last = levels
  if changed == 0 then return end
  for g = 0, 27 do
    if band(changed, lshift(1, g)) ~= 0 and now - self.at[g] >= M.SettleUs then
      self.at[g] = now
      self.moved[g] = self.moved[g] + 1
      if self.latest ~= g then self.followed[g], self.latest = self.followed[g] + 1, g end
      local up = band(levels, lshift(1, g)) ~= 0
      if up and self.moved[g] >= 2 then self.pressed[g] = true end
      if self.spare[g] then
        local before = self.before
        self:follow(g, now, levels)
        -- (a pin that goes down and up by itself, just after a knob was found: its switch)
        local k = self.knobs[#self.knobs]
        if k and not k[3] and up and before == g and not self:knob_on(g) then
          k[3] = g
        end
      end
    end
  end
end

return M
