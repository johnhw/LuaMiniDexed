-- menu/stick.lua: the menus' USB Drive (H.stick_fill): what is done with a drive that has sounds on it (stick.lua), and the word
-- that one is there when it is plugged in.
--
--   Install   copies it to the card, over nothing that is there
--   Scripts   whether its scripts may run (Off until somebody turns it On, each time it is plugged in); only if it has any
--
-- With several drives, each has these in a menu of its name.
--
--   stick.install(E)   adds H.stick_fill (E: the menu engine, menu.lua)

local hooks = require "hooks"
local perfs = require "performance"
local stick = require "stick"

local M = {}

function M.install(E)
  local H = E.items
  local menu = E.menu

  local function items(d)
    local list = { menu.command_item { name = "Install", format = function() return "to the card" end, run = function()
      E.handle("update")
      menu.message("", "Installing", "Keep it in", 600000, true)      -- (till it is done)
      E.show_done("Install", "Installed", nil, function(done)
        local ok, why = stick.install(d.root, done)
        return ok and d.title, why
      end)
    end } }
    for _, x in ipairs(stick.dirs("lua/library")) do
      if x.root == d.root then
        list[2] = menu.value_item { name = "Scripts", min = 0, max = 1, default = 0,
          format = function(v) return v == 1 and "On" or "Off" end,
          get = function() return stick.allowed(d.root) and 1 or 0 end,
          set = function(v)
            stick.allow(d.root, v == 1)
            for _, why in ipairs(v == 1 and perfs.set_load_scripts(perfs.load_scripts) or {}) do menu.message("Script", d.title, why) end
          end }
      end
    end
    return list
  end

  function H.stick_fill(m)
    for i = #m, 1, -1 do m[i] = nil end
    local drives = stick.drives()
    for _, d in ipairs(drives) do
      if #drives == 1 then
        for _, it in ipairs(items(d)) do m[#m + 1] = it end
      else
        m[#m + 1] = menu.submenu_item(d.title:sub(1, 14), items(d))
      end
    end
    if #m == 0 then m[1] = menu.command_item { name = "None", run = function() end, format = function() return "with sounds" end } end
  end

  local titles = {}                     -- [volume] = the name of one with sounds that is there
  hooks.on("storage.changed", function(volume, mounted)
    if not mounted then
      if titles[volume] then menu.message("USB Drive", titles[volume], "Taken out", nil, true) end
      titles[volume] = nil
      return
    end
    for _, d in ipairs(stick.drives()) do
      if d.root == volume then
        titles[volume] = d.title
        menu.message("USB Drive", d.title, "Sounds ready", nil, true)
      end
    end
  end, { name = "menu.stick", owner = false })
end

return M
