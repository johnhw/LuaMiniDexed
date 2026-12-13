-- performance.lua: the performances (the banks, the performances of the
-- bank, the current one and its file) and what is done with them: select
-- and load, bank select, save, save as new, delete.
--
-- Requests are done later, from M.tick() in the main loop, first come
-- these: save, save as new, bank select (then the first performance
-- of the bank, if asked for), performance select, delete. Each runs as a
-- coroutine that does one step per main-loop pass (one TG, one directory
-- scan, one piece of a file), so MIDI is handled between the steps
-- (events.drain() comes first in main.tick()).
--
-- Files are read and written with perf.lua. After any load, if no TG has a MIDI channel, TG 1 is set to
-- omni, so that something plays.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local perf = require "perf"
local lfs = require "lfs"
local hooks = require "hooks"

local N = native
local S = require "synth"
local M = {}

local Disabled = perf.Disabled
local Omni = perf.Omni
local SelectChannel = S.G.PerformanceSelectChannel
local response = require "response"

-- Bytes read or written per main-loop pass (one SD card sector)
M.ReadChunk = 512
M.WriteChunk = 512

-- ms the output fades out before a performance is applied, and in after
-- (config's performance.fade_ms); 0: no fade, and the notes go on
M.fade_ms = 20


---------------------------------------------------------------------------
-- State

local st = {
	banks = nil,		-- perf.list_banks(); nil: no performance directory
	bank = 0,		-- m_nPerformanceBank: the bank listed in perfs
	actual_bank = 0,	-- m_nActualPerformanceBank
	perfs = { names = {}, files = {}, last = 0 },	-- the bank's performances
	actual = 0,		-- the current performance
	path = nil,		-- its file (m_Properties), set when selected
	new_name = "",		-- name for the next "save as new"
	bank_msb = 0,		-- performance select channel: bank MSB
	voice_bank = 0,		-- and the bank selected with it
}
M.state = st

-- Requests waiting for M.tick()
local req = {
	save = false, save_default = false, save_new = false,
	bank = false, bank_id = 0, first = false,
	select = false, select_id = 0,
	delete = false, delete_id = 0,
	apply = nil,		-- a table to apply (M.apply_table)
	writes = {},		-- { path, text, done }: files to write (M.write_file)
}
M.requests = req

local job = nil			-- the coroutine of the request being done

local function strace(fmt, ...)
	trace.write("synth", fmt, ...)
end


---------------------------------------------------------------------------
-- Queries

-- A performance file "000003_.lua" has the name "": it is valid, and is
-- shown as "Perf000003"
local function valid(id)
	return id >= 0 and id < perf.PerBank and st.perfs.names[id] ~= nil
end

local function bank_valid(b)
	return st.banks ~= nil and b >= 0 and b < perf.Banks and st.banks.names[b] ~= nil
end

function M.current()
	return st.actual
end

function M.last()
	return st.perfs.last
end

function M.valid(id)
	return valid(id)
end

function M.name(id)
	if st.bank == 0 and id == 0 then return perf.DefaultName end
	local name = st.perfs.names[id]
	if name == "" then return ("Perf%06d"):format(id + 1) end
	return name or ""
end

function M.bank()
	return st.bank
end

function M.last_bank()
	return st.banks and st.banks.last or 0
end

function M.bank_valid(b)
	return bank_valid(b)
end

function M.bank_name(b)
	return bank_valid(b) and st.banks.names[b] or ""
end

-- "Perf000005": the default name for a new performance
function M.new_name()
	return ("Perf%06d"):format(st.perfs.last + 2)
end

-- Something is being done or waits to be (the console holds back its
-- commands meanwhile)
-- The start-up performance waits to be applied (M.apply_startup)
local startup = false
local booted = false		-- the first performance applied (a boot mark)

function M.busy()
	if job or startup then return true end
	return req.save or req.save_new or req.bank or req.first
	       or req.select or req.delete or req.apply ~= nil or #req.writes > 0
end

---------------------------------------------------------------------------
-- Requests

-- SetNewPerformance
local function request_select(id)
	strace("perf_set id=%u", id)
	req.select, req.select_id = true, id
end

local function request_bank(id)
	strace("perf_bank_set id=%u", id)
	req.bank, req.bank_id = true, id
end

function M.select(id)
	request_select(id)
end

function M.bank_select(b)
	request_bank(b)
end

-- Load the bank's first performance after the next bank select
function M.first()
	req.first = true
end

-- SavePerformance: to the current file, or as the default performance
function M.save_as(default)
	if not st.banks then return false end
	req.save, req.save_default = true, default and true or false
	return true
end

-- SetNewPerformanceName then SavePerformanceNewFile
function M.save_new(name)
	strace("perf_name name=%s", name)
	-- trailing spaces off (all spaces: "")
	st.new_name = name:match("^(.-) *$")
	-- a failed request cancels a waiting one
	req.save_new = st.banks ~= nil and st.perfs.last < perf.PerBank - 1
	return req.save_new
end

function M.delete(id)
	strace("perf_delete id=%u", id)
	if valid(id) and st.banks then
		req.delete, req.delete_id = true, id
		return true
	end
	return false
end

-- Performance select channel (midi.lua): bank MSB and LSB, program change.
-- BankSelectMSBPerformance, BankSelectLSBPerformance, BankSelectPerformance
-- and ProgramChangePerformance.
local function constrain(v, lo, hi)
	return v < lo and lo or (v > hi and hi or v)
end

-- Also for the performance bank global parameter (synth.lua)
local function bank_perf(b)
	strace("bank_perf bank=%u", b)
	b = constrain(b, 0, 16383)
	if bank_valid(b) then
		st.voice_bank = b
		request_bank(b)
		S.parameter_changed()
	end
end

M.bank_perf = bank_perf

function M.bank_msb(v)
	strace("bank_msb_perf msb=%u", v)
	st.bank_msb = constrain(v, 0, 127)
end

function M.bank_lsb(v)
	strace("bank_lsb_perf lsb=%u", v)
	bank_perf(st.bank_msb * 128 + constrain(v, 0, 127))
end

local function program(pgm)
	strace("program_perf pgm=%u", pgm)
	if S.md_global_get(SelectChannel) ~= Disabled then
		if valid(pgm) then request_select(pgm) end
		S.parameter_changed()
	end
end

function M.program(pgm)
	program(pgm)
end

---------------------------------------------------------------------------
-- Doing the requests. Each function runs in a coroutine; yield() ends a
-- step.

local yield = coroutine.yield

-- Selects a performance: the file is fixed here, from the
-- bank listed now (a later bank change does not move it: Save then writes
-- to this file)
local function set_performance(id)
	st.actual = id
	st.path = perf.performance_path(st.banks, st.perfs, st.bank, id)
end

-- Selects a bank: only a valid bank is listed
local function set_bank(b)
	if bank_valid(b) then
		st.bank, st.actual_bank = b, b
		st.perfs = perf.list_performances(st.banks, b)
		yield("list bank")
	end
end

-- "AB 01 ..." (156 bytes as hex, separated by spaces) to bytes; nil if
-- the text is not that
local voice = ffi.new("uint8_t[156]")
local function voice_from_text(text)
	local i = 0
	for byte in text:gmatch("%S+") do
		if i >= 156 or not byte:match("^%x%x$") then return nil end
		voice[i] = tonumber(byte, 16)
		i = i + 1
	end
	if i ~= 156 then return nil end
	return voice
end

-- Before a performance is applied. Its TGs change over several main-loop
-- passes, and a voice changed under a sounding note can crack: so the output
-- fades out first, then the notes stop and the effects' tails (of the
-- performance before) are cleared. Without a fade, the notes go on. Either
-- way the controllers come to rest: a wheel left up does not carry its
-- modulation into the new performance.
local function quiet()
	local midi = require "midi"	-- (midi.lua requires this module)
	local ms = M.fade_ms
	if ms > 0 then
		N.md_fade(0, ms)
		-- if the audio is not running, the fade does not move: not for ever
		local limit = tonumber(N.md_clock_us()) + (2 * ms + 50) * 1000
		while N.md_fade(-1, 0) > 0 and tonumber(N.md_clock_us()) < limit do
			yield("fade out")
		end
		midi.panic()
		N.md_fx_clear()
	else
		for t = 0, N.md_tg_count() - 1 do midi.reset_controllers(t) end
	end
end

local function voice_text(bytes)
	local t = {}
	for i = 0, 155 do t[#t + 1] = ("%02X"):format(bytes[i]) end
	return table.concat(t, " ")
end

-- A TG's voice as hex text
local voice_buf = ffi.new("uint8_t[156]")
local function tg_voice_text(t)
	N.md_tg_voice(t, voice_buf)
	return voice_text(voice_buf)
end

-- How each TG setting of a performance (perf.tg_schema) is set and read:
-- { path, ..., set = fn(tg, value, ...), get = fn(tg, state) -> value, ...
-- }, the values as the synthesizer has them (perf.memory). A row with a
-- synth parameter (its param) is bound to it; the others are here, and a
-- binding of several settings sets them together. They are applied in
-- the order of perf.tg_schema (each binding where its first setting is).
local function state(...)
	local keys = { ... }
	return function(_, s)
		local out = {}
		for i, key in ipairs(keys) do out[i] = s[key] end
		return unpack(out)
	end
end
local function midi() return require "midi" end	-- (midi.lua requires this module)
-- synth.lua's setter by name, looked up when called (a script may wrap it)
local function synth(name) return function(...) return S[name](...) end end

local Special = {
	{ "bank", set = synth "md_bank_select", get = state "bank" },
	{ "voice", set = synth "md_program", get = state "program" },
	{ "channel", set = synth "md_midi_channel", get = state "channel" },
	{ "note_low", "note_high", "note_shift", set = synth "md_note_limits",
	  get = state("note_low", "note_high", "note_shift") },
	{ "note_filter.every", "note_filter.offset", set = synth "note_filter",
	  get = state("note_every", "note_offset") },
	{ "delay_ms", set = synth "md_delay", get = state "delay" },
	{ "device", set = function(t, v) midi().tg_device(t, v) end,
	  get = function(t) return midi().tg_device_text(t) end },
	{ "voice_data",
	  set = function(t, text)
		if text == "" or t >= N.md_tg_count() then return end
		local v = voice_from_text(text)
		if v then
			S.md_voice_load(t, v)
		else
			print(("performance: TG%d voice_data is not 156 hex bytes: ignored"):format(t + 1))
		end
	  end,
	  get = tg_voice_text },
}
-- The responses: one binding
do
	local paths = {}
	for i, source in ipairs(response.Sources) do paths[i] = "response." .. source end
	paths.set = function(t, ...)
		for i, source in ipairs(response.Sources) do
			local ok, err = response.set(t, source, (select(i, ...)))
			if not ok then
				print(("performance: TG%d %s response: %s: linear"):format(t + 1, source, err))
				response.set(t, source, "linear")
			end
		end
	end
	paths.get = function(t)
		local out = {}
		for i, source in ipairs(response.Sources) do out[i] = response.get(t, source) end
		return unpack(out)
	end
	Special[#Special + 1] = paths
end
-- Each controller's pitch, amplitude and EG bias: the bits of its target,
-- set together
for _, c in ipairs(perf.Controllers) do
	local file, name = c[1], c[2]
	local target = name .. "_target"
	Special[#Special + 1] = {
		file .. ".pitch", file .. ".amplitude", file .. ".eg_bias",
		set = function(t, pitch, amplitude, eg_bias)
			S["md_" .. target](t, pitch + 2 * amplitude + 4 * eg_bias)
		end,
		get = function(_, s)
			local v = s[target]
			return bit.band(v, 1), bit.band(bit.rshift(v, 1), 1), bit.band(bit.rshift(v, 2), 1)
		end,
	}
end

-- M.Bindings: in perf.tg_schema's order
M.Bindings = {}
do
	local special = {}
	for _, b in ipairs(Special) do special[b[1]] = b end
	local bound = {}
	for _, s in ipairs(perf.tg_schema) do
		local path = s[1]
		if special[path] then
			M.Bindings[#M.Bindings + 1] = special[path]
			for _, p in ipairs(special[path]) do bound[p] = true end
		elseif not bound[path] then
			assert(s.param, "performance setting with no binding: " .. path)
			M.Bindings[#M.Bindings + 1] = { path, set = synth("md_" .. s.param), get = state(s.param) }
			bound[path] = true
		end
	end
end

-- One TG setting by its path in a performance file, in the file's form
-- ("voice", 1-32; "channel", 1-16 or "omni"; "portamento.mode",
-- "full_time"): set_tg is true, or nil and why; get_tg is the value, or
-- nil for a path that is not a TG setting
local binding_of = {}		-- [path] = { binding, index }
for _, b in ipairs(M.Bindings) do
	for i, path in ipairs(b) do binding_of[path] = { b, i } end
end

function M.set_tg(t, path, v)
	local e = binding_of[path]
	if not e then return nil, path .. " is not a TG setting" end
	local value = perf.check(path, v)
	if value == nil then return nil, ("%s: %s is not a value of it"):format(path, tostring(v)) end
	local state = S.tg_state(t)
	if not state then return nil, ("TG%d is not playing"):format(t + 1) end
	local b, i = e[1], e[2]
	local values = { b.get(t, state) }
	values[i] = perf.memory(path, value)
	b.set(t, unpack(values, 1, #b))
	return true
end

function M.get_tg(t, path)
	local e = binding_of[path]
	if not e or not S.tg_state(t) then return nil end
	return perf.file(path, (select(e[2], e[1].get(t, S.tg_state(t)))))
end

-- A TG's settings (perf.parse's form) into the synthesizer
local function apply_tg(t, tg)
	for _, b in ipairs(M.Bindings) do
		local n = #b
		if n == 1 then
			b.set(t, perf.memory(b[1], perf.lookup(tg, b[1])))
		else
			local values = {}
			for i = 1, n do
				values[i] = perf.memory(b[i], perf.lookup(tg, b[i]))
			end
			b.set(t, unpack(values, 1, n))
		end
	end
end

-- A TG's settings from the synthesizer, in perf.parse's form
local function gather_tg(t)
	local s = S.tg_state(t)
	local tg = {}
	for _, b in ipairs(M.Bindings) do
		local values = { b.get(t, s) }
		for i, path in ipairs(b) do
			perf.put(tg, path, perf.file(path, values[i]))
		end
	end
	return tg
end

-- LoadPerformanceParameters, one TG per step
local function apply(p)
	quiet()
	for t = 0, N.md_tg_max() - 1 do
		apply_tg(t, p.tg[t])
		yield("apply TG")
	end

	-- the effects: the settings', with the performance's own values
	for _, name in ipairs(require("fx").apply(p.effects)) do
		print(("performance: effects.%s: not an effect parameter, or not a value of it: ignored"):format(name))
	end
	-- MIDI thru route 1: the performance's, else the settings'
	local midi = require "midi"
	local thru = p.midi_thru
	if thru.from ~= "" and thru.to ~= "" then
		midi.set_thru(1, thru.from, thru.to)
	else
		midi.set_thru(1, midi.thru_settings[1][1], midi.thru_settings[1][2])
	end
	if M.fade_ms > 0 then N.md_fade(1, M.fade_ms) end
	S.display_changed()
	if not booted then
		booted = true
		N.md_boot_mark("performance applied")
	end
	hooks.run("performance.applied", p)
end

-- A file's contents, M.ReadChunk bytes per step; nil if it cannot be read
local function read_file(path)
	local f = io.open(path, "rb")
	if not f then return nil end
	local parts = {}
	while true do
		local chunk = f:read(M.ReadChunk)
		if not chunk then break end
		parts[#parts + 1] = chunk
		yield("read chunk")
	end
	f:close()
	return table.concat(parts)
end

-- perf.load, in steps. Values that are not valid are logged (their
-- defaults are used).
local function load_file(path)
	local text = read_file(path)
	if not text then return nil, "cannot be read" end
	local root, err = perf.run(text, path)
	yield("run")
	if not root then return nil, err end
	local p, has_channels, warnings = perf.parse(root, N.md_tg_max(),
						     function() yield("parse TG") end)
	if #warnings > 0 then
		print(("performance: %s: not valid, the default used: %s")
			:format(path, table.concat(warnings, ", ")))
	end
	hooks.run("performance.load", p, root)
	yield("settings")
	return p, has_channels
end

-- If no active TG has a MIDI channel, TG 1 goes to omni
local function ensure_playable()
	for t = 0, N.md_tg_count() - 1 do
		if S.channel(t) ~= Disabled then return end
	end
	S.md_midi_channel(0, Omni)
end

-- Loads a performance file and applies it to the TGs. A file that
-- cannot be read or parsed is not applied (the settings stay as they
-- were) and is logged.
local function load_current()
	local p, err = load_file(st.path)
	if p then
		apply(p)
	else
		print(("performance: %s: %s"):format(tostring(st.path), err))
	end
	ensure_playable()
	return p ~= nil
end

-- Writes text to path, M.WriteChunk bytes per step
-- Written to path .. ".tmp" over several passes, then put in place of
-- the old file in one pass: a reset (or a Lua failure) part way through
-- leaves the old file whole, not cut short
local function write_file(path, text)
	local tmp = path .. ".tmp"
	local f = io.open(tmp, "wb")
	if not f then return false end
	yield("open")
	local ok = true
	for i = 1, #text, M.WriteChunk do
		if not f:write(text:sub(i, i + M.WriteChunk - 1)) then ok = false break end
		yield("write chunk")
	end
	ok = f:close() and ok
	if ok then
		os.remove(path)			-- FAT's rename does not replace
		ok = os.rename(tmp, path) and true or false
	end
	if not ok then os.remove(tmp) end
	yield("close")
	return ok
end


-- The synthesizer's settings as a performance (perf.parse's form), and
-- the scripts' additions (hooks: performance.save). step, if given, is
-- called after each TG (to yield).
local function gather(step)
	local p = { tg = {} }
	for t = 0, N.md_tg_count() - 1 do
		p.tg[t] = gather_tg(t)
		if step then step() end
	end
	p.effects = require("fx").overrides()
	-- MIDI thru route 1, if not as the settings have it
	local midi = require "midi"
	local thru, set = midi.thru[1], midi.thru_settings[1]
	p.midi_thru = { from = "", to = "" }
	if thru[1] ~= set[1] or thru[2] ~= set[2] then
		p.midi_thru.from, p.midi_thru.to = thru[1], thru[2]
	end
	local extra = {}
	hooks.run("performance.save", p, extra)
	return p, extra
end

-- The synthesizer's settings now, as a performance file's table (what
-- saving would write, as data): to keep, change, serialize or apply
function M.capture()
	local p, extra = gather()
	local root = assert(perf.run(perf.serialize(p, N.md_tg_count(), extra)))
	return root
end

-- Writes text to path a sector per main-loop pass, as saving a
-- performance does (a card write can take a long time: one at once could
-- hold up MIDI, or the watchdog). done(ok), if given, is called after.
function M.write_file(path, text, done)
	req.writes[#req.writes + 1] = { path, text, done }
end

-- Applies a performance file's table (M.capture's, or one a script made),
-- as loading a file does (the next main-loop passes), without changing
-- the current performance's file. Returns false if it is not a table.
function M.apply_table(root)
	if type(root) ~= "table" then return false end
	req.apply = root
	return true
end

-- DoSavePerformance: the synthesizer's settings into the file
local function do_save(default)
	local tg_count = N.md_tg_count()
	local p, extra = gather(function() yield("gather TG") end)
	if default then
		set_bank(0)
		set_performance(0)
	end
	if not st.path then return false end
	local text = perf.serialize(p, tg_count, extra,
				    function() yield("serialize TG") end)
	yield("serialize")
	return write_file(st.path, text)
end

-- CreateNewPerformanceFile, then SavePerformance (which only asks for the
-- save: it is done after the requests already passed)
local function do_save_new()
	if not st.banks then return false end
	local last = st.perfs.last
	if last >= perf.PerBank then return false end

	local name = st.new_name
	st.new_name = ""
	local id = last + 1
	local index = ("%06d"):format(id + 1)
	name = name == "" and "Perf" .. index or name
	local file = index .. "_" .. name .. perf.Extension
	st.perfs.names[id], st.perfs.files[id] = name, file	-- as listing the bank would give it
	local path = perf.bank_dir(st.banks, st.bank) .. "/" .. file

	local f = io.open(path, "wb")
	if not f then
		st.perfs.names[id], st.perfs.files[id] = nil, nil
		return false
	end
	f:close()
	yield("create file")

	st.perfs.last = id
	st.actual = id
	st.path = path
	req.save, req.save_default = true, false
	return true
end

-- DeletePerformance, then load the bank's first performance
local function do_delete(id)
	if not st.banks then return false end
	if st.bank == 0 and id == 0 then return false end	-- the default
	local path = perf.performance_path(st.banks, st.perfs, st.bank, id)
	if not lfs.attributes(path) then return false end
	if not os.remove(path) then return false end
	yield("remove file")

	set_performance(0)
	st.perfs.names[id], st.perfs.files[id] = nil, nil
	if id == st.perfs.last then
		-- the one before it that is there
		local last = 0
		for i = id - 1, 1, -1 do
			if valid(i) then last = i break end
		end
		st.perfs.last = last
	end
	return load_current()
end

local function do_bank()
	req.bank = false
	if not bank_valid(req.bank_id) then
		print(("performance: no bank %d"):format(req.bank_id + 1))
		req.first = false
		return
	end
	set_bank(req.bank_id)
	if not req.select and req.first then
		-- DoSetFirstPerformance
		local id = 0
		for i = 0, perf.PerBank - 1 do
			if valid(i) then id = i break end
		end
		request_select(id)
		req.first = false
	end
end

local function do_select()
	-- done (or failed) once; a new select meanwhile sets req.select again
	local id = req.select_id
	req.select = false
	set_performance(id)
	load_current()
end

-- The next request, in the order above
local function next_job()
	if startup then
		startup = false
		return load_current
	end
	if #req.writes > 0 then
		local w = table.remove(req.writes, 1)
		return function()
			local ok = write_file(w[1], w[2])
			if not ok then print(("performance: %s: cannot be written"):format(w[1])) end
			if w[3] then w[3](ok) end
		end
	end
	if req.apply then
		local root = req.apply
		req.apply = nil
		return function()
			local p, _, warnings = perf.parse(root, N.md_tg_max(),
							  function() yield("parse TG") end)
			if #warnings > 0 then
				print(("performance: a table: not valid, the default used: %s")
					:format(table.concat(warnings, ", ")))
			end
			hooks.run("performance.load", p, root)
			apply(p)
			ensure_playable()
		end
	end
	if req.save then
		req.save = false
		local default = req.save_default
		return function() do_save(default) end
	elseif req.save_new then
		req.save_new = false
		return do_save_new
	elseif req.bank then
		return do_bank
	elseif req.select and not req.bank then
		return do_select
	elseif req.delete then
		req.delete = false
		local id = req.delete_id
		return function() do_delete(id) end
	end
end

-- The longest time of each kind of step, in microseconds ("perf stats")
M.step_us = {}

-- From main.tick(): one step of the current request, or the start of the
-- next one
function M.tick()
	if not job then
		local fn = next_job()
		if not fn then return end
		job = coroutine.create(fn)
	end
	local t0 = N.md_clock_us()
	local ok, step = coroutine.resume(job)
	if not ok then
		job = nil
		error(step, 0)
	end
	if type(step) ~= "string" then step = "last" end	-- the job's result
	local us = tonumber(N.md_clock_us() - t0)
	if us > (M.step_us[step] or 0) then M.step_us[step] = us end
	if coroutine.status(job) == "dead" then job = nil end
end

---------------------------------------------------------------------------

-- From main.lua's start-up: applies the start-up performance (or sets TG 1
-- to omni if it has no MIDI channel), as the first request
function M.apply_startup()
	startup = true
end

-- Lists the banks; the current performance is the default one (bank 0,
-- performance 0: performance.lua)
function M.start(cfg)
	if not lfs.attributes(perf.DefaultFile) and lfs.attributes("SD:/performance.ini") then
		print("performance: SD:/performance.ini is not read any more: convert it with tools/ini2lua.py")
	end
	st.banks = perf.list_banks()
	st.bank, st.actual_bank = 0, 0
	if bank_valid(0) then
		st.perfs = perf.list_performances(st.banks, 0)
	end
	set_performance(0)
	M.fade_ms = cfg.performance.fade_ms
end

-- The settings this module applies at once when they change (config.set)
local on_change = require("config").on_change
on_change("performance.select_channel", function(cfg)
	local synth = require "synth"
	synth.md_global_set(synth.G.PerformanceSelectChannel,
			    require("channels").from_file(cfg.performance.select_channel))
end)
on_change("performance.select_to_load", function() end)	-- the menus read it as they go
on_change("performance.fade_ms", function(cfg) M.fade_ms = cfg.performance.fade_ms end)

return M
