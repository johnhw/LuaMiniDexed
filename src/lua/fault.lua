-- fault.lua: errors in the built-in code, reported but not fatal.
--
--   fault.call(where, fn, ...)   calls fn(...); on an error logs it and
--                                returns false, else true and fn's results
--   fault.report(where, err)     logs an error caught elsewhere
--   fault.counts                 { [where] = errors so far }
--   fault.last                   { where =, error =, time = } or nil
--   fault.signal()               lights the fault LED (fault_led) for a
--                                while: report does, and the other places
--                                that catch errors (hooks, sched, scripts)
--
-- A performance instrument must not stop: main.tick() runs each part of
-- the main loop through fault.call, and events.lua each event (a MIDI
-- message whose handling fails is dropped). If main.tick() itself fails,
-- the kernel resets Lua (in safe mode if it fails again within 10 s).
-- The same error from the same place is logged in full once, then counted
-- and summed up at most every M.RepeatSeconds.

local native = require "native"

local M = {}

M.RepeatSeconds = 5
M.counts = {}
M.last = nil

local traceback = debug.traceback
local seen = {}			-- [where] = { error =, logged = time, quiet = n }

local function now_s()
	return tonumber(native.md_clock_us()) / 1e6
end

function M.signal()
	native.md_fault_led()
end

function M.report(where, err)
	M.signal()
	err = tostring(err)
	M.counts[where] = (M.counts[where] or 0) + 1
	local t = now_s()
	M.last = { where = where, error = err, time = t }
	local s = seen[where]
	-- the first line of the message identifies it (the traceback varies)
	local first = err:match("^[^\n]*")
	if not s or s.first ~= first then
		seen[where] = { first = first, logged = t, quiet = 0 }
		native.md_log(1, ("fault: %s: %s"):format(where, err))
	elseif t - s.logged >= M.RepeatSeconds then
		native.md_log(1, ("fault: %s: %d more times: %s"):format(where, s.quiet + 1, first))
		s.logged, s.quiet = t, 0
	else
		s.quiet = s.quiet + 1
	end
end

local function results(where, ok, ...)
	if not ok then
		M.report(where, (...))
		return false
	end
	return true, ...
end

function M.call(where, fn, ...)
	return results(where, xpcall(fn, traceback, ...))
end

-- For the console: "where: count" lines
function M.summary()
	local t = {}
	for where, n in pairs(M.counts) do t[#t + 1] = ("%s: %d"):format(where, n) end
	table.sort(t)
	return t
end

return M
