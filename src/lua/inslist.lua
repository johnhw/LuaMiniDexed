-- inslist.lua: an instrument list for a DAW (.ins, Cakewalk's: also REAPER's, Ardour's and others'), so that it
-- shows the banks, the voices and the performances by name.
--
--   inslist.write([path [, done]])   writes it to path (M.File), in the background: true, or nil and why;
--                        done(ok, why) once it has ended
--   inslist.text([step])             its text. step(): called often, if given (each bank is read)
--
-- It has two instruments: "MiniDexed", each voice bank with its voices (a TG's channel), and
-- "MiniDexed performances", the performance banks (the performance.select_channel). A bank's
-- number is bank select's as MIDI has it, CC 0 * 128 + CC 32, one less than here. The library
-- has no numbers, so it is not in it.

local config = require "config"
local cores = require "cores"
local fx = require "fx"
local lfs = require "lfs"
local perffile = require "perffile"
local jobs = require "jobs"
local performance = require "performance"

local M = {}

M.File = "SD:/export/MiniDexed.ins"

-- A name as the file may have it: no line ends, nor what its own lines are made of
local function clean(name) return (tostring(name):gsub("[%c%[%]=]", " "):gsub("^%s+", ""):gsub("%s+$", "")) end

function M.text(step)
  step = step or function() end
  local out = { "; MiniDexed's banks, voices and performances (inslist.lua)", ".Patch Names" }
  local function add(...) out[#out + 1] = (...):format(select(2, ...)) end
  -- [an instrument] = { the bank select's number, its list's name }; one for each synth there is
  local instruments, perfs = {}, {}
  for i, core in ipairs(cores.list) do
    local fns, banks = core.functions, {}
    local own = i > 1 and core.Label .. " " or ""       -- (the names of the lists: each its own)
    instruments[i] = { i > 1 and "MiniDexed " .. core.Label or "MiniDexed", banks }
    for _, b in ipairs(fns.bank_numbers()) do
      local title = clean(("%s%03d %s"):format(own, b, fns.bank_name(b)))
      banks[#banks + 1] = { b - 1, title }
      add("[%s]", title)
      for v = 1, core.PerBank do
        local name = clean(fns.bank_voice_name(b, v))
        if name ~= "" then add("%d=%s", v - 1, name) end
      end
      step()
    end
  end
  instruments[#instruments + 1] = { "MiniDexed performances", perfs }
  local all = performance.state.banks
  for b = 1, all and all.last or 0 do
    if all.names[b] then
      local list = perffile.list_performances(all, b)
      local title = clean(("Performances %03d %s"):format(b, all.names[b]))
      perfs[#perfs + 1] = { b - 1, title }
      add("[%s]", title)
      for n = 1, math.min(list.last, 128) do
        local name = list.names[n]
        if name then add("%d=%s", n - 1, name ~= "" and clean(name) or ("Perf%06d"):format(n)) end
      end
      step()
    end
  end

  add(".Note Names")
  add(".Controller Names")
  add("[MiniDexed]")
  local map = config.get("midi.cc")
  for cc = 0, 119 do
    local what = map[cc]
    if type(what) == "string" then
      add("%d=%s", cc, clean(fx.label((what:gsub("^action:", ""):gsub("%.", " ")))))
    end
  end
  add(".RPN Names")
  add("[MiniDexed]")
  add("0=Pitch bend range")
  add("1=Fine tuning")
  add("2=Coarse tuning")
  add(".NRPN Names")
  add(".Instrument Definitions")
  for _, x in ipairs(instruments) do
    if #x[2] > 0 then
      add("[%s]", x[1])
      add("Control=MiniDexed")
      add("RPN=MiniDexed")
      add("BankSelMethod=0")
      for _, b in ipairs(x[2]) do add("Patch[%d]=%s", b[1], b[2]) end
    end
  end
  return table.concat(out, "\r\n") .. "\r\n"
end

function M.write(path, done)
  path = path or M.File
  local folder = path:match("^(.*)/[^/]*$")
  if folder and not folder:match(":$") then lfs.mkdirs(folder) end
  return jobs.write_file(path, function() return M.text(function() coroutine.yield("instrument list") end) end, done)
end

return M
