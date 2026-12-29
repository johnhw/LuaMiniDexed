-- segments.lua: auxiliary HT16K33 displays (docs/segments.md).
--   open(settings)   an independent device, or nil, why. Draw, then flush().
--   take(i)          borrow configured display i until release(i) or unload.
--   message(text, ms [, i])   temporarily replace the automatic view(s).
--   status(code, ms)          as message, with a two-digit code.
--   test(i, on)      alternate all segments and the digits in order (pinsafe).
-- On a borrowed device draw without flushing. The same scheduler that drives
-- the automatic views sends its changes. A released handle cannot write.
local board = require "segments.board"
local config = require "config"
local device = require "segments.device"
local fault = require "fault"
local hooks = require "hooks"
local sched = require "sched"
local util = require "util"
local view = require "segments.view"

local M = {}
M.Names = view.Names
M.RefreshMs = 40
M.RetryMs = 2000
M.RedrawMs = 10000              -- a board can lose power without a write failing
M.MessageMs = 1500

local views, task, cursor = {}, nil, 0
local function conflict(layout, cfg)
  local kind = cfg.display.type
  for _, a in ipairs(layout.addresses) do
    if a == (config.loaded or cfg).sound.dac_i2c_address
        or (cfg[kind] and a == cfg[kind].i2c_address) then
      return ("0x%02X is already in use"):format(a)
    end
  end
end

function M.open(s)
  local l, why = board.layout(s)
  if not l then return nil, why end
  if config.current then
    why = conflict(l, config.current)
    if why then return nil, why end
  end
  for _, v in ipairs(views) do
    for _, c in ipairs(v.device.chips) do
      for _, a in ipairs(l.addresses) do
        if c.address == a then return nil, "configured display: use segments.take" end
      end
    end
  end
  return device.new(l, s)
end

local function owner() return hooks.owner_now() or false end
local function drop(v)
  v.owner, v.handle, v.text = nil, nil, nil
  v.device:clear():brightness(v.settings.brightness or 5)
end

function M.take(i)
  local v = views[i]
  if not v then return nil, "no such segment display" end
  if v.blocked then return nil, v.blocked end
  if v.owner ~= nil and v.owner ~= owner() then return nil, "display in use" end
  if not v.handle then
    v.owner = owner()
    v.handle = device.new(v.device.layout, v.settings)
    v.handle.flush = function() return nil, "configured displays flush automatically" end
  end
  return v.handle
end

function M.release(i)
  local v = views[i]
  if not v or v.owner ~= owner() then return nil, "display not held" end
  drop(v)
  return true
end

hooks.on_release("segments", function(who)
  for _, v in ipairs(views) do
    if v.owner == who then drop(v) end
    if v.message_owner == who then v.message = nil end
  end
end)

function M.message(text, ms, i)
  ms = ms or M.MessageMs
  if type(ms) ~= "number" or not (ms >= 0 and ms < math.huge) then return nil, "invalid duration" end
  if i and not views[i] then return nil, "no such segment display" end
  for j, v in ipairs(views) do
    if not i or i == j then
      v.message, v.message_owner, v.until_message = tostring(text), owner(), sched.now() + ms * 1000
    end
  end
  return true
end

function M.status(code, ms)
  if type(code) ~= "number" or code % 1 ~= 0 or code < 0 or code > 99 then return nil, "expected 0-99" end
  return M.message(("%02d"):format(code), ms)
end

function M.test(i, on)
  if not views[i] then return nil, "no such segment display" end
  if views[i].blocked then return nil, views[i].blocked end
  views[i].testing = on
  return true
end

local function update(v, now)
  local d = v.device
  if v.testing or v.handle or v.message and now < v.until_message then v.text = nil end
  if v.testing then
    d:clear():brightness(v.settings.brightness or 5)
    if now % 2000000 < 1000000 then
      for i = 1, d.digits do d:raw(i, d.layout.alpha and 0x7fff or 0xff) end
      if d.layout.colon then for i in ipairs(d.chips) do d:colon(true, i) end end
    else d:text("12345678") end
  elseif v.handle then
    d.level = v.handle.level
    for i, c in ipairs(d.chips) do c.ram = v.handle.chips[i].ram end
  elseif v.message and now < v.until_message then
    d:brightness(v.settings.brightness or 5):text(v.message)
  elseif v.settings.mode == "custom" then d:clear()
  else view.draw(v, now) end
  if not v.redraw or now >= v.redraw then
    d:restart()
    v.redraw = now + M.RedrawMs * 1000
  end
  local ok, why = d:flush()
  if not ok then
    if not v.failed then fault.warn("segments", why) end
    v.due = now + M.RetryMs * 1000
  end
  v.failed = not ok
end

local function refresh()
  local now = sched.now()
  for _ = 1, #views do
    cursor = cursor % #views + 1
    local v = views[cursor]
    if now >= v.due then
      v.due = now + M.RefreshMs * 1000
      if not fault.call("segments", update, v, now) then v.due = now + M.RetryMs * 1000 end
      return
    end
  end
end

function M.start(cfg)
  if task then task:cancel() task = nil end
  local previous, used = views, {}
  views, cursor = {}, 0
  for i, s in ipairs(cfg.display.segments or {}) do
    local layout = board.layout(s)
    local why = conflict(layout, cfg)
    if why then
      fault.warn("segments", why)
      views[i] = { settings = s, device = device.new(layout, s), blocked = why, due = math.huge }
    elseif previous[i] and not previous[i].blocked and util.same(previous[i].settings, s) then
      views[i] = previous[i]
    else
      views[i] = { settings = s, device = device.new(layout, s), due = 0 }
    end
    for _, a in ipairs(layout.addresses) do used[a] = true end
  end
  for _, v in ipairs(previous) do
    if not v.failed and not v.blocked then
      for _, c in ipairs(v.device.chips) do
        if not used[c.address] and not conflict({ addresses = { c.address } }, cfg) then
          local ok, why = device.off(c.address)
          if not ok then fault.warn("segments", why) end
        end
      end
    end
  end
  if #views > 0 then task = sched.every(math.max(1, math.floor(M.RefreshMs / #views)), refresh) end
end

return M
