-- segments/view.lua: decide what to show. draw(view, now_us) updates the
-- image only. Each display has its own selection and idle times.
local display = require "display"
local fault = require "fault"
local format = require "segments.format"
local menu = require "menu"
local performance = require "performance"
local record = require "record"
local synth = require "synth"
local tempo = require "tempo"

local M = {}
M.Names = { volume = "Vol", pan = "Pan", cutoff = "Cut", resonance = "Res",
  reverb = "rEb", delay = "dEL", attack = "Att", release = "rEL", algorithm = "ALG",
  feedback = "FEd", ["master volume"] = "Vol", ["filter cutoff"] = "Cut" }

local function status(now)
  local last = fault.problems[#fault.problems]
  if last and now < last.time * 1e6 + 5000000 then return "E1", "Err" end
  if performance.loading() then return "02", "LoAd" end
  if performance.busy() then return "03", "buSY" end
  if record.status().state == "recording" then return "04", "rEC" end
  return "01", "rdy"
end

local function parameter(s)
  if s.target then
    local r = menu.target_value(s.target)
    return r and r.label or s.target, r
  end
  local edit = display.edit()
  if edit then return edit.label, edit end
  local item = menu.current()
  if not item then return "" end
  local r = menu.value()
  if not r then
    local list = menu.list()
    if list and not list.editing and list.highlight then r = menu.value_at(list.highlight) end
  end
  return item.name or "", r
end

local function picture(v, now)
  local s, n = v.settings, v.device.digits
  local mode = s.mode or "auto"
  if mode == "status" then
    local code, text = status(now)
    return n == 2 and code or text
  end
  if mode == "performance" then return format.number(performance.current(), n, s) end
  if mode == "tempo" then return format.number(tempo.bpm(), n, s) end
  if mode == "tg" then return format.number(menu.tg(), n, s) end
  if mode == "voice" then return format.number(synth.get(menu.tg(), "voice"), n, s) end
  local name, r = parameter(s)
  local value = r and (r.value or r.text)
  if name ~= v.name then
    v.name, v.until_us = name, now + (s.name_ms or 600) * 1000
  elseif value ~= v.value then v.until_us = 0 end
  v.value = value
  local label = M.Names[name:lower()] or name
  if mode == "name" then return label end
  local only = mode == "value" or n == 2
  if value == nil then return only and ("-"):rep(n) or label end
  if not only and n == 4 and now < v.until_us then return label end
  local function shown(width)
    if type(value) == "number" then return format.number(value * (r.p and r.p.shown_by or 1) + (r.p and r.p.shown_from or 0), width, s, r.p) end
    return tostring(value)
  end
  if not only and n == 8 then
    local right = shown(4)
    if right ~= "----" then return ("%-4.4s"):format(label) .. right end
  end
  return shown(n)
end

function M.draw(v, now)
  local s, d = v.settings, v.device
  local text = picture(v, now)
  if text ~= v.text then
    v.text, v.since = text, now
    d:text(text)
  end
  local idle = s.idle_ms and now - v.since >= s.idle_ms * 1000
  d:brightness(idle and (s.dim or 0) or s.brightness or 5)
end

return M
