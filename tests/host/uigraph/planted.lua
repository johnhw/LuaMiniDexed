-- planted.lua: two faults in the TG's menu, for uigraph-test.sh (run as SD:/lua/startup.lua is)

local hooks = require "hooks"

hooks.on("menu.build", function(menus)
  local menu = require "menu"
  menu.add(menus.tg, menu.command_item { name = "Trap", run = function() end })
  menu.add(menus.tg, menu.command_item { name = "Wipe", run = function()
    local f = assert(io.open("SD:/performance.lua", "w"))
    f:write "return {}"
    f:close()
  end })
end)
-- (every control is used up there)
hooks.on("ui.event", function() return require("menu").path() == "/TG1/Trap" end)
