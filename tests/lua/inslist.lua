-- Test of the instrument list for DAWs (inslist.lua). Run with the console command "test inslist".
--
-- Written in the background, it is read as a DAW would: its sections in order, each bank's and each performance
-- bank's list named once, with the bank select's number, and what those numbers select here; no line that
-- is not one of the format's.

local inslist = require "inslist"
local datafile = require "datafile"
local N = require "native"
local performance = require "performance"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
  end
  local path, ended, why = "SD:/test-ins/list.ins", nil, nil
  check(inslist.write(path, function(ok, w) ended, why = ok, w end), "asked for")
  local limit = N.md_clock_us() + 20000000
  while ended == nil and why == nil and N.md_clock_us() < limit do N.md_watchdog_kick() performance.tick() end
  check(ended, "written", why)
  local text = datafile.read(path) or ""
  local section, name, sections, lists, bad = nil, nil, {}, {}, nil
  for line in text:gmatch("([^\r\n]*)\r\n") do
    if line:sub(1, 1) == "." then
      section, name = line:sub(2), nil
      sections[#sections + 1] = section
      lists[section] = {}
    elseif line:match("^%[.+%]$") then
      name = line:sub(2, -2)
      if not section or lists[section][name] then bad = line end
      lists[section or ""][name] = {}
    elseif line:match("^[%w%[%]]+=.") and name then
      local k, v = line:match("^([^=]+)=(.*)$")
      lists[section][name][tonumber(k) or k] = v
    elseif line:sub(1, 1) ~= ";" then bad = line end
  end
  check(not bad, "its lines", bad)
  check(table.concat(sections, ", ") == "Patch Names, Note Names, Controller Names, RPN Names, NRPN Names, Instrument Definitions", "its sections")
  local patches, mine = lists["Patch Names"], lists["Instrument Definitions"]["MiniDexed"]
  local count, wrong = 0, nil
  for _, b in ipairs(synth.bank_numbers()) do
    count = count + 1
    local list = patches[mine[("Patch[%d]"):format(b - 1)] or ""]
    for v = 1, 32 do
      local want = synth.bank_voice_name(b, v):gsub("[%c%[%]=]", " "):gsub("^%s+", ""):gsub("%s+$", "")
      if not list or (list[v - 1] or "") ~= want then wrong = wrong or ("%d:%d"):format(b, v) end
    end
  end
  check(count > 0 and not wrong, "each bank and its voices", wrong)
  local perfs = lists["Instrument Definitions"]["MiniDexed performances"]
  local first = perfs and patches[perfs["Patch[0]"] or ""]
  check(first and first[0] ~= nil and (performance.bank() ~= 1 or first[1] == nil or first[1] == performance.name(2)), "the performances")
  check(lists["Controller Names"].MiniDexed[7] == "Volume" and lists["RPN Names"].MiniDexed[0] ~= nil, "the CCs and RPNs")
  os.remove(path)
  require("lfs").rmdir("SD:/test-ins")
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
