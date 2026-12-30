-- menu/welcome.lua: what the display shows as the power comes on, over the menus: the welcome
-- (menu.welcome, the display.welcome setting), the network's address, the boot's problems.
--
--   welcome.install(M, own, shown)   adds M.welcome and M.show_problems to the menus (menu.lua, which says
--                            what they do); own: the menu events that a message uses up; shown(): what
--                            the display shows has changed
--   welcome.start(text)      the setting's welcome, and the address from now on

local actions = require "actions"
local config = require "config"
local display = require "display"
local fault = require "fault"
local hooks = require "hooks"
local sched = require("sched").own

local W = {}

function W.install(M, own, shown_again)
  -- The welcome (M.welcome). The input hook stays until an input comes
  -- M.WelcomeQuiet ms after the last one it used up.
  local quiet_until = 0           -- (sched.now's time)

  -- Someone sees the welcome: on the display, or in a view of the menus on
  -- the HDMI screen (menuview.views; looked at only if it is loaded: the
  -- menus do not load the screen's code)
  local function welcome_seen()
    local view = package.loaded.menuview
    return config.get("display.type") ~= "none" or (type(view) == "table" and view.views > 0)
  end

  local function end_welcome()
    display.welcome(nil)
    shown_again()
  end

  -- The menus' own input (those that a message uses up, and a knob's turn): what it does cannot be seen
  -- under the welcome. Whatever else a control does, the volume, mute, a panic, a note, ends the
  -- welcome and is done
  local menus_own = { menu = true, menu_press = true, arrow_up = true, arrow_down = true }
  for event in pairs(own) do menus_own[event] = true end
  local function welcome_input(source, action)
    if source ~= "keyboard" and action ~= nil and not menus_own[actions.parse(action)] then
      if display.welcome_lines() then end_welcome() end
      return false
    end
    local now = sched.now()
    if display.welcome_lines() then
      local seen = welcome_seen()
      end_welcome()
      if not seen then
        hooks.off("ui.input", welcome_input)
        return false
      end
    elseif now >= quiet_until then
      hooks.off("ui.input", welcome_input)
      return false
    end
    quiet_until = now + M.WelcomeQuiet * 1000
    return true
  end

  function M.welcome(text)
    if not text or text == "" then
      if display.welcome_lines() then end_welcome() end
      if sched.now() >= quiet_until then hooks.off("ui.input", welcome_input) end
      return true
    end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    display.welcome(lines)
    -- (before a script's ui.input hook, which does not see what it uses up;
    -- after the screen's wake, screenui's at -2000, which only watches)
    hooks.on("ui.input", welcome_input, { name = "menu.welcome", owner = false, order = -1000 })
    shown_again()
    return true
  end

  -- The display.welcome setting's welcome, at the start. One line only: the
  -- Pi's IP address goes under it when the network comes up (the net.up
  -- hook, M.start); with a "\n" the text is all the user's
  local welcome_text = nil

  -- The network came up (or back): its address under the setting's one-line
  -- welcome while that shows; with no welcome, a message for a moment, after the problems
  local problems                -- the first line of the problems' message
  local function net_up(ip, host)
    local w = display.welcome_lines()
    if problems and display.message_text() == problems then     -- (they are read first)
      return sched.after(M.NetWait, net_up, ip, host)
    end
    if not w then
      M.message(host, ip, "")
    elseif #w == 1 and w[1] == welcome_text then
      display.welcome({ w[1], ip })
      shown_again()
    end
  end

  -- If there were problems (fault.problems): how many, and the first (often
  -- the cause of the rest), for M.ProblemTime. main.lua's boot shows them
  -- once the start-up performance plays; the menu's Problems lists them. They
  -- matter more than the welcome: it ends.
  function M.show_problems()
    local first = fault.problems[1]
    if not first then return end
    M.welcome(nil)
    local n = fault.problem_count
    problems = n == 1 and "1 problem" or n .. " problems"
    M.message(problems, first.where, first.text, M.ProblemTime)
  end

  function W.start(text)
    welcome_text = text
    M.welcome(text)
    hooks.on("net.up", net_up, { name = "menu.welcome", owner = false })
  end
end

return W
