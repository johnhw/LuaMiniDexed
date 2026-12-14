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
--   fault.slow(entry, us, owner) after a handler ran (a hook, a timed task, a
--                                modulation source): true if it should go
--                                for being too slow (see below)
--   fault.clock()                microseconds, for timing a handler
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

-- Microseconds, for timing a handler (32 bits: it wraps every 71 minutes)
function M.clock()
	return tonumber(native.md_clock_us())
end
local clock = M.clock

function M.signal()
	native.md_fault_led()
end

function M.report(where, err)
	M.signal()
	err = tostring(err)
	M.counts[where] = (M.counts[where] or 0) + 1
	local t = clock()
	M.last = { where = where, error = err, time = t / 1e6 }
	local s = seen[where]
	-- the first line of the message identifies it (the traceback varies)
	local first = err:match("^[^\n]*")
	if not s or s.first ~= first then
		seen[where] = { first = first, logged = t, quiet = 0 }
		native.md_log(1, ("fault: %s: %s"):format(where, err))
	elseif (t - s.logged) % 4294967296 >= M.RepeatSeconds * 1e6 then
		native.md_log(1, ("fault: %s: %d more times: %s"):format(where, s.quiet + 1, first))
		s.logged, s.quiet = t, 0
	else
		s.quiet = s.quiet + 1
	end
end

-- A handler that is slow every time it runs holds up the main loop (MIDI,
-- the menus) without ever running long enough for the watchdog: at 400 ms
-- a pass no note on is in time, and the instrument goes silent. One that
-- takes over M.SlowMs, M.SlowTimes times in a row, goes, as one that fails
-- does: if a script's (owner: a loaded script's name, or always); a
-- built-in one is only logged. Scripts may change the limits.
M.SlowMs = 100
M.SlowTimes = 3

function M.slow(entry, us, owner)
	if us <= M.SlowMs * 1000 then
		entry.slow = nil
		return false
	end
	entry.slow = (entry.slow or 0) + 1
	if entry.slow < M.SlowTimes then return false end
	entry.slow = nil
	if owner == true then return true end
	local scripts = package.loaded.scripts
	if scripts and scripts.is_loaded(owner) then return true end
	native.md_log(2, ("fault: a built-in handler took %d ms, %d times in a row"):format(
		us / 1000, M.SlowTimes))
	return false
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
