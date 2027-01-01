-- Test of shortly.lua, a reason in the words that a small display has room for: run with the console command "test shortly".
--
--   every short form fits beside an arrow, and every pattern is one
--   the reasons that are really said come out short; one that is not known is as it was, and known to be cut
--   a message shows the short one, and message_text has the whole
--   a sound that could not be had: its name handed on, once (prepare.lua)

local display = require "display"
local prepare = require "prepare"
local shortly = require "shortly"

local M = {}

local log = require("util").logger("test shortly")
local Width = 15

function M.run()
  local checks = require("tests.check").new(log)
  local check = checks.ok
  for _, r in ipairs(shortly.Reasons) do
    check(#r[2] <= Width and pcall(string.find, "", r[1]), "short: " .. r[2], r[1])
  end
  for text, short in pairs {
    ["the USB drive it is from is not here: save as new"] = "Drive not here",
    ["every bank is full"] = "No free bank", ["the bank is full"] = "Bank full",
    ["not enough room on the card"] = "Card full", ["read-only: boot.mode"] = "Read-only card",
    ["Short enough"] = "Short enough",
  } do
    local got, cut = shortly.say(text, Width)
    check(got == short and not cut, "said: " .. short, got)
  end
  local odd = "a reason that nobody has written yet"
  local got, cut = shortly.say(odd, Width)
  check(got == odd and cut, "an unknown one: whole, and cut")

  local lines = {}
  local raw = display.lines
  display.lines = function(columns, menu, param, value, ...)
    lines[#lines + 1] = value
    return raw(columns, menu, param, value, ...)
  end
  local long = "the bank is full, and so on and on"
  display.message("", "Not saved", long, 1000)
  display.lines = raw
  local _, _, whole = display.message_text()
  check(lines[1] == "Bank full", "a message: the short one shown", lines[1])
  check(whole == long, "and the whole kept", whole)
  display.dismiss()

  local failed = {}
  local p = prepare.new("Soundfont", { open = function() return nil, "damaged" end }, function() end, function() end,
    function(title) failed[#failed + 1] = title end)
  local settle = prepare.Settle
  prepare.Settle = 0
  p.want(1, 1, "samples/Strings.sf2")
  p.tick()
  p.tick()
  prepare.Settle = settle
  check(p.state("samples/Strings.sf2") == "failed" and #failed == 1 and failed[1]:find("^Strings") ~= nil, "not loaded: its name, once", failed[1])
  return checks.done()
end

return M
