-- watch.lua: what moves on the header while its owner turns the knobs and
-- presses the buttons: each pin's changes counted, and a knob found on pins that
-- nothing uses. Looked at every main-loop pass (quicker than a hand by far, and
-- free: one read of the pins); no natives, so that the host test plays a knob.
--
--   local w = watch.new(spare, used, levels)   { [gpio] = true }: pins that nothing
--                                uses, and the controls'; levels: as they are now
--   w:step(levels, now)          the pins' levels at now (us)
--   w.moved[gpio]                its changes so far
--   w.pressed[gpio]              true: it went low and came back (a button)
--   w.knob                       { clock, data }: two spare pins that turned as a
--                                knob's do, one after the other, watch.Alternate
--                                times with less than watch.GapUs between; then
--                                also a third, its switch, if one is pressed
--   w:use(spare, used)           other pins from here on (what was seen stays)

local bit = require "bit"

local M = {}
M.__index = M

M.Alternate = 10                -- (two clicks and a half: no two buttons do that)
M.GapUs = 300000
M.SettleUs = 2000               -- a contact bounces for so long: one change

local band, bxor, lshift = bit.band, bit.bxor, bit.lshift

function M.new(spare, used, levels)
  local w = setmetatable({ moved = {}, pressed = {}, at = {}, last = levels, turns = {}, before = -1, before_at = 0 }, M)
  for g = 0, 27 do w.moved[g], w.at[g] = 0, -math.huge end
  w:use(spare, used)
  return w
end

function M:use(spare, used)
  self.spare, self.mask = spare, 0
  for g = 0, 27 do
    if spare[g] or used[g] then self.mask = bit.bor(self.mask, lshift(1, g)) end
  end
end

-- A spare pin changed: the one before it another, and not long ago? Counted by pair
function M:follow(g, now)
  local before = self.before
  if before >= 0 and before ~= g and now - self.before_at < M.GapUs then
    local pair = math.min(before, g) * 32 + math.max(before, g)
    local n = (self.turns[pair] or 0) + 1
    self.turns[pair] = n
    if n >= M.Alternate and not self.knob then
      self.knob = { math.min(before, g), math.max(before, g) }
    end
  elseif before ~= g then
    for pair in pairs(self.turns) do self.turns[pair] = 0 end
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
      local up = band(levels, lshift(1, g)) ~= 0
      if up and self.moved[g] >= 2 then self.pressed[g] = true end
      if self.spare[g] then
        local k = self.knob
        if not k then self:follow(g, now)
        elseif not k[3] and up and g ~= k[1] and g ~= k[2] then k[3] = g end
      end
    end
  end
end

return M
