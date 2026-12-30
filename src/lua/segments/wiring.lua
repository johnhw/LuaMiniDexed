-- segments/wiring.lua: the Adafruit backpacks, also read at build time by
-- tests/hostkernel/segment-wiring.lua. Words count from 0. Letters in
-- order from bit 0 name the bars as seen from the front. P is the point.
--
--    A          A
--   F B       F IJK B
--    G          GH
--   E C       E LMN C
--    D P        D    P
--
-- On a seven the two halves of the middle bar light together.
local function wiring(words, bars, colon)
  local masks = {}
  for i = 1, #bars do masks[bars:sub(i, i)] = 2 ^ (i - 1) end
  masks.H = masks.H or masks.G
  return { words = words, masks = masks, all = 2 ^ #bars - 1, colon = colon }
end

return {
  seven = wiring({ 0, 1, 3, 4 }, "ABCDEFGP", { word = 2, mask = 2, after = 2 }),
  alpha = wiring({ 0, 1, 2, 3 }, "ABCDEFGHIJKLMNP"),
}
