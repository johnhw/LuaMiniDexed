-- fickle.lua: every seventh click does nothing, for uigraph-test.sh

local n = 0
require("hooks").on("ui.event", function(event)
  if event ~= "select" then return false end
  n = n + 1
  return n % 7 == 0
end)
