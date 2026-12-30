-- segment-wiring.lua: build the panel's view of the boards from Lua's.
-- Run by the host Makefile in src/. The header lives beside panel.o.
package.path = "lua/?.lua"
local wiring = require "segments.wiring"
local bars = {}
for bar in ("ABCDEFGHIJKLMNP"):gmatch(".") do bars[#bars + 1] = bar end
io.write([[
struct TSegmentWiring
{
	unsigned Word[4], ColonAfter, ColonWord, ColonMask;
	unsigned ]], table.concat(bars, ", "), ";\n};\n")

for _, kind in ipairs { "seven", "alpha" } do
  local w = wiring[kind]
  local c = w.colon or { after = 0, word = 0, mask = 0 }
  local masks = {}
  for i, bar in ipairs(bars) do masks[i] = w.masks[bar] or 0 end
  io.write(("static constexpr TSegmentWiring s_%s = { { %s }, %d, %d, %d, %s };\n")
    :format(kind, table.concat(w.words, ", "), c.after, c.word, c.mask, table.concat(masks, ", ")))
end
