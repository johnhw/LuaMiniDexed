-- signature.lua: the time signatures that there are, for the settings (tempo.time_signature), a performance's
-- time_signature and tempo.lua, which says which one is.
--
--   signature.Names          "2/4", "3/4", ...: another needs a line here only
--   signature.beats(name)    a bar's length in beats, which are quarter notes: 3/4 has 3, 6/8 too, 7/8 has 3.5

local M = {}

M.Names = { "2/4", "3/4", "4/4", "5/4", "6/4", "7/4", "3/8", "5/8", "6/8", "7/8", "9/8", "10/8", "11/8", "12/8", "13/8", "15/8" }

function M.beats(name)
  local n, d = name:match("^(%d+)/(%d+)$")
  return n * 4 / d
end

return M
