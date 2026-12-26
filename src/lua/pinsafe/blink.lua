-- blink.lua: the Pi's own green LED as a sign of life while a new Pi is looked at: what
-- pinsafe is doing, for someone with nothing else that works. Data only.
--
--   blink.lit(sign, ms, n)   whether it is lit ms into the sign:
--     "look"    a quick flicker: it looks at the wiring
--     "well"    two short blinks every two seconds, as a heart: nothing is wrong
--     "wrong"   n long blinks, then a pause, over and over: n things are wrong
--     "ask"     slowly on and off, half a second each: it waits for you
--     "works"   a quick flicker (as long as the caller shows it): that worked

local M = {}

M.Most = 9                      -- blinks counted out at most

function M.lit(sign, ms, n)
  if sign == "look" or sign == "works" then return ms % 120 < 60 end
  if sign == "ask" then return ms % 1000 < 500 end
  if sign == "wrong" then
    n = math.max(1, math.min(n or 1, M.Most))
    local t = ms % (n * 600 + 1600)
    return t < n * 600 and t % 600 < 350
  end
  local t = ms % 2000
  return t < 80 or (t >= 240 and t < 320)
end

return M
