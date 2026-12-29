-- planted.lua: faults in the TG's menu, one for each thing that the tool looks for, for uigraph-test.sh (run as
-- SD:/lua/startup.lua is)

local hooks = require "hooks"

local function write(path, text)
  local f, why = io.open(path, "w")
  if not f then return nil, why end
  f:write(text)
  f:close()
  return true
end

hooks.on("menu.build", function(menus)
  local menu, synth = require "menu", require "synth"
  local function add(item) menu.add(menus.tg, item) end
  local function command(name, run) return menu.command_item { name = name, run = run or function() end } end
  add(command "Trap")                   -- (no way out: below)
  add(command "Pit")                    -- (no way out but Home: below)
  add(command("Wipe", function() write("SD:/performance.lua", "return {}") end))
  add(command("Send", function()        -- (rude: that the card is read-only is said only here)
    local ok = write("SD:/export/sent.txt", "sent")
    menu.message("Send", ok and "Sent" or "Error", "")
  end))
  local kept = 0
  add(menu.value_item { name = "Keeper", get = function() return kept end, set = function(v)
    kept = v
    if not require("card").locked() then write("SD:/keeper.lua", "return " .. v) end    -- (else it says nothing)
  end })
  add(menu.value_item { name = "Smash", min = 10, max = 90, get = function() return synth.get(1, "volume") end,
    set = function(v)
      synth.set(1, "volume", v)
      synth.set(1, "pan", 1)            -- (which turning back does not mend)
    end })
  local rail = command "Station"
  for i = 5, 1, -1 do rail = menu.submenu_item("Rail" .. i, { rail }) end
  add(rail)
end)

hooks.on("ui.event", function(event)
  local path = require("menu").path()
  return path == "/TG1/Trap" or path == "/TG1/Pit" and event == "back"
end)
