-- segments/device.lua: one logical display. Drawing changes RAM here only.
-- flush() sends changed boards, or returns nil, why. A failed board gets
-- a complete start and redraw on the next try, even if the image is unchanged.
local format = require "segments.format"
local board = require "segments.board"
local i2c = require "i2c"
local bit = require "bit"

local D = {}
D.__index = D

function D.new(layout, s)
  local d = setmetatable({ layout = layout, digits = layout.n, level = s.brightness or 5,
    point_bit = layout.point, chips = {} }, D)
  for i, a in ipairs(layout.addresses) do d.chips[i] = { address = a } end
  return d:clear()
end

function D:clear()
  for _, c in ipairs(self.chips) do
    c.ram = { 0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0, 0,0 }
  end
  return self
end

local function position(d, i)
  if type(i) ~= "number" or i % 1 ~= 0 or i < 1 or i > d.digits then return end
  local l = d.layout
  return d.chips[math.ceil(i / l.width)].ram, 2 + 2 * l.words[(i - 1) % l.width + 1]
end

function D:raw(i, mask)
  local ram, j = position(self, i)
  if not ram then return nil, "no such digit" end
  if type(mask) ~= "number" or mask % 1 ~= 0 or mask < 0 or mask > 65535 then
    return nil, "expected a 16-bit mask"
  end
  ram[j], ram[j + 1] = mask % 256, math.floor(mask / 256)
  return self
end

function D:digit(i, c)
  return self:raw(i, board.glyph(self.layout.alpha, tostring(c)))
end

function D:point(i, on)
  local ram, j = position(self, i)
  if not ram then return nil, "no such digit" end
  local mask = ram[j] + 256 * ram[j + 1]
  return self:raw(i, on and bit.bor(mask, self.point_bit) or bit.band(mask, bit.bnot(self.point_bit)))
end

function D:colon(on, which)
  local chip = self.chips[which or 1]
  if not self.layout.colon or not chip then return nil, "no such colon" end
  local colon = self.layout.colon
  local mask, j = on and colon.mask or 0, 2 + 2 * colon.word
  chip.ram[j], chip.ram[j + 1] = mask % 256, math.floor(mask / 256)
  return self
end

function D:text(text)
  self:clear()
  local i = 0
  for c in tostring(text):gmatch(".") do
    if c == "." and i > 0 then self:point(i, true)
    elseif i == self.digits then break
    else
      i = i + 1
      self:digit(i, c)
    end
  end
  return self
end

function D:number(v)
  return self:text(format.number(v, self.digits, {}))
end

function D:hex(v)
  return self:text(format.number(v, self.digits, { format = "hex" }))
end

function D:brightness(n)
  if type(n) ~= "number" or n % 1 ~= 0 or n < 0 or n > 15 then return nil, "brightness is 0-15" end
  self.level = n
  return self
end

local function send(c, level, image)
  local function write(bytes) return i2c.write(c.address, bytes) end
  if not c.sent then
    local ok, why = write({ 0x21 })
    if not ok then return nil, why end
  end
  if level ~= c.level then
    local ok, why = write({ 0xe0 + level })
    if not ok then return nil, why end
  end
  if image ~= c.sent then
    local ok, why = write(image)
    if not ok then return nil, why end
  end
  if not c.sent then return write({ 0x81 }) end
  return true
end

function D.off(address) return i2c.write(address, { 0x80 }) end

function D:restart()
  for _, c in ipairs(self.chips) do c.sent, c.level = nil, nil end
  return self
end

function D:flush()
  local error_text
  for _, c in ipairs(self.chips) do
    local image = string.char(unpack(c.ram))
    local ok, why = send(c, self.level, image)
    if ok then c.sent, c.level = image, self.level
    else
      c.sent, c.level = nil, nil
      error_text = ("0x%02X: %s"):format(c.address, why)
    end
  end
  if error_text then return nil, error_text end
  return true
end

return D
