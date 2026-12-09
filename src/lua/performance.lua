-- performance.lua: the current performance and what is done with it
-- (phase H1 of notes/lua-plan.md): select and load, bank select, save, save
-- as new, delete.
--
-- While Lua owns the performances (M.enable(true): the LuaPerformance
-- setting or "perf on"), this module holds what CPerformanceConfig held at
-- run time (the banks, the performances of the bank, the current one and
-- its file) and does what CMiniDexed::Process deferred. Otherwise each
-- function asks C++, as before. The menus and midi.lua call this module
-- either way.
--
-- Requests are done later, from M.tick() in the main loop, in the order
-- C++ did them: save, save as new, bank select (then the first performance
-- of the bank, if asked for), performance select, delete. Each runs as a
-- coroutine that does one step per main-loop pass (one TG, one directory
-- scan, one piece of a file), so MIDI is handled between the steps
-- (events.drain() comes first in main.tick()).
--
-- C++ code that asks for a performance or a bank (the C++ MIDI handler,
-- md_global_set of the performance bank) has its request forwarded here
-- as a raw event on the "perf" device (MD_EV_PERF).
--
-- Behaviour and trace lines are C++'s, quirks included (see the notes at
-- the functions); files are read and written with perf.lua (phase B).

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local trace = require "trace"
local events = require "events"
local perf = require "perf"
local properties = require "properties"
local lfs = require "lfs"

local N = native
local S = require "synth"
local M = {}

local Disabled = perf.Disabled
local Omni = perf.Omni
local RouteRaw = 0x10000		-- MD_ROUTE_RAW
local EvPerf = 4			-- MD_EV_PERF
local OpSelect, OpBank, OpProgram = 1, 2, 3
local SelectChannel = 8			-- CMiniDexed::ParameterPerformanceSelectChannel

-- Bytes read or written per main-loop pass (one SD card sector)
M.ReadChunk = 512
M.WriteChunk = 512

M.enabled = false

---------------------------------------------------------------------------
-- State (CPerformanceConfig's, while Lua owns the performances)

local st = {
	banks = nil,		-- perf.list_banks(); nil: no performance directory
	bank = 0,		-- m_nPerformanceBank: the bank listed in perfs
	actual_bank = 0,	-- m_nActualPerformanceBank
	perfs = { names = {}, last = 0 },	-- the bank's performances
	actual = 0,		-- the current performance
	path = nil,		-- its file (m_Properties), set when selected
	new_name = "",		-- name for the next "save as new"
	bank_msb = 0,		-- performance select channel: bank MSB
	voice_bank = 0,		-- and the bank selected with it
}
M.state = st

-- Requests waiting for M.tick(), as CMiniDexed's flags
local req = {
	save = false, save_default = false, save_new = false,
	bank = false, bank_id = 0, first = false,
	select = false, select_id = 0,
	delete = false, delete_id = 0,
}
M.requests = req

local job = nil			-- the coroutine of the request being done
local bank_stuck = false	-- a bank request that cannot be done (see tick)

local function strace(fmt, ...)
	trace.write("synth", fmt, ...)
end

local buffer = ffi.new("char[256]")

---------------------------------------------------------------------------
-- Queries (as the CPerformanceConfig getters)

local function valid(id)
	return id >= 0 and id < perf.PerBank and (st.perfs.names[id] or "") ~= ""
end

local function bank_valid(b)
	return st.banks ~= nil and b >= 0 and b < perf.Banks and st.banks.names[b] ~= nil
end

function M.current()
	if not M.enabled then return N.md_perf_current() end
	return st.actual
end

function M.last()
	if not M.enabled then return N.md_perf_last() end
	return st.perfs.last
end

function M.valid(id)
	if not M.enabled then return N.md_perf_valid(id) ~= 0 end
	return valid(id)
end

function M.name(id)
	if not M.enabled then
		N.md_perf_name(id, buffer, 256)
		return ffi.string(buffer)
	end
	if st.bank == 0 and id == 0 then return perf.DefaultName end
	return st.perfs.names[id] or ""
end

function M.bank()
	if not M.enabled then return N.md_perf_bank() end
	return st.bank
end

function M.last_bank()
	if not M.enabled then return N.md_perf_last_bank() end
	return st.banks and st.banks.last or 0
end

function M.bank_valid(b)
	if not M.enabled then return N.md_perf_bank_valid(b) ~= 0 end
	return bank_valid(b)
end

function M.bank_name(b)
	if not M.enabled then
		N.md_perf_bank_name(b, buffer, 256)
		return ffi.string(buffer)
	end
	return bank_valid(b) and st.banks.names[b] or ""
end

-- "Perf000005": the default name for a new performance
function M.new_name()
	if not M.enabled then
		N.md_perf_new_name(buffer, 256)
		return ffi.string(buffer)
	end
	return ("Perf%06d"):format(st.perfs.last + 2)
end

-- Something is being done or waits to be (the console holds back its
-- commands meanwhile, as C++ did the whole request in one main-loop pass)
-- The start-up performance waits to be applied (M.apply_startup)
local startup = false

function M.busy()
	if job or startup then return true end
	return req.save or req.save_new or (req.bank and not bank_stuck) or req.first
	       or req.select or req.delete
end

---------------------------------------------------------------------------
-- Requests

-- SetNewPerformance; traced unless C++ did (forwarded)
local function request_select(id, traced)
	if not traced then strace("perf_set id=%u", id) end
	req.select, req.select_id = true, id
end

local function request_bank(id, traced)
	if not traced then strace("perf_bank_set id=%u", id) end
	req.bank, req.bank_id = true, id
	bank_stuck = false
end

function M.select(id)
	if not M.enabled then return N.md_perf_select(id) end
	request_select(id)
end

function M.bank_select(b)
	if not M.enabled then return N.md_perf_bank_select(b) end
	request_bank(b)
end

-- Load the bank's first performance after the next bank select
function M.first()
	if not M.enabled then return N.md_perf_first() end
	req.first = true
end

-- SavePerformance: to the current file, or as the default performance
function M.save_as(default)
	if not M.enabled then return N.md_perf_save_as(default and 1 or 0) ~= 0 end
	if not st.banks then return false end
	req.save, req.save_default = true, default and true or false
	return true
end

-- SetNewPerformanceName then SavePerformanceNewFile
function M.save_new(name)
	if not M.enabled then return N.md_perf_save_new(name) ~= 0 end
	strace("perf_name name=%s", name)
	-- trailing spaces off (all spaces: "", as C++'s npos + 1 == 0)
	st.new_name = name:match("^(.-) *$")
	-- an assignment in C++: a failed request cancels a waiting one
	req.save_new = st.banks ~= nil and st.perfs.last < perf.PerBank - 1
	return req.save_new
end

function M.delete(id)
	if not M.enabled then return N.md_perf_delete(id) ~= 0 end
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

local function bank_perf(b)
	strace("bank_perf bank=%u", b)
	b = constrain(b, 0, 16383)
	if bank_valid(b) then
		st.voice_bank = b
		request_bank(b)
		N.md_parameter_changed()
	end
end

function M.bank_msb(v)
	if not M.enabled then return N.md_perf_bank_msb(v) end
	strace("bank_msb_perf msb=%u", v)
	st.bank_msb = constrain(v, 0, 127)
end

function M.bank_lsb(v)
	if not M.enabled then return N.md_perf_bank_lsb(v) end
	strace("bank_lsb_perf lsb=%u", v)
	bank_perf(st.bank_msb * 128 + constrain(v, 0, 127))
end

local function program(pgm, traced)
	if not traced then strace("program_perf pgm=%u", pgm) end
	if S.md_global_get(SelectChannel) ~= Disabled then
		if valid(pgm) then request_select(pgm) end
		N.md_parameter_changed()
	end
end

function M.program(pgm)
	if not M.enabled then return N.md_perf_program(pgm) end
	program(pgm)
end

-- A request forwarded by C++ (already traced there)
local function raw(event, data, n)
	if event.kind ~= EvPerf or n < 3 then return end
	local op, value = data[0], data[1] + data[2] * 256
	if op == OpSelect then
		request_select(value, true)
	elseif op == OpBank then
		request_bank(value, true)
	elseif op == OpProgram then
		program(value, true)
	end
end

---------------------------------------------------------------------------
-- Doing the requests. Each function runs in a coroutine; yield() ends a
-- step.

local yield = coroutine.yield

-- CPerformanceConfig::SetNewPerformance: the file is fixed here, from the
-- bank listed now (a later bank change does not move it: Save then writes
-- to this file)
local function set_performance(id)
	st.actual = id
	st.path = perf.performance_path(st.banks, st.perfs, st.bank, id)
end

-- CPerformanceConfig::SetNewPerformanceBank: only a valid bank is listed
local function set_bank(b)
	if bank_valid(b) then
		st.bank, st.actual_bank = b, b
		st.perfs = perf.list_performances(st.banks, b)
		yield("list bank")
	end
end

-- "AB 01 ..." (156 bytes as hex) to bytes, as GetVoiceDataFromTxt: a
-- character that is not a hex digit counts as C++'s npos (the high digit
-- then adds 0xF0, the low one 0xFF); past the end of the text C++ reads
-- the string's terminating zero, then whatever follows it (taken as zero)
local function hex_digit(c)
	if not c then return nil end
	c = c:upper()
	local v = ("0123456789ABCDEF"):find(c, 1, true)
	return v and v - 1
end

local voice = ffi.new("uint8_t[156]")
local function voice_from_text(text)
	for i = 0, 155 do
		local hi = hex_digit(text:sub(3 * i + 1, 3 * i + 1))
		local lo = hex_digit(text:sub(3 * i + 2, 3 * i + 2))
		local h = hi and hi * 16 or 0xF0
		local l = lo or 0xFF
		voice[i] = bit.band(h + l, 0xFF)
	end
	return voice
end

-- LoadPerformanceParameters, one TG per step
local function apply(p)
	for t = 0, N.md_tg_max() - 1 do
		local tg = p.tg[t]
		S.md_bank_select(t, tg.BankNumber)
		S.md_program(t, tg.VoiceNumber)
		S.md_midi_channel(t, tg.MIDIChannel)
		S.md_volume(t, tg.Volume)
		S.md_pan(t, tg.Pan)
		S.md_master_tune(t, tg.Detune)
		S.md_cutoff(t, tg.Cutoff)
		S.md_resonance(t, tg.Resonance)
		S.md_pb_range(t, tg.PitchBendRange)
		S.md_pb_step(t, tg.PitchBendStep)
		S.md_porta_mode(t, tg.PortamentoMode)
		S.md_porta_gliss(t, tg.PortamentoGlissando)
		S.md_porta_time(t, tg.PortamentoTime)
		S.md_note_limits(t, tg.NoteLimitLow, tg.NoteLimitHigh, tg.NoteShift)
		if tg.VoiceData ~= "" then
			N.md_perf_voice_load(t, voice_from_text(tg.VoiceData))
		end
		S.md_mono(t, tg.MonoMode and 1 or 0)
		S.md_reverb_send(t, tg.ReverbSend)
		S.md_mw_range(t, tg.ModulationWheelRange)
		S.md_mw_target(t, tg.ModulationWheelTarget)
		S.md_fc_range(t, tg.FootControlRange)
		S.md_fc_target(t, tg.FootControlTarget)
		S.md_bc_range(t, tg.BreathControlRange)
		S.md_bc_target(t, tg.BreathControlTarget)
		S.md_at_range(t, tg.AftertouchRange)
		S.md_at_target(t, tg.AftertouchTarget)
		yield("apply TG")
	end

	for i, s in ipairs(perf.global_settings) do
		local v = p[s[1]]
		if s[3] == "bool" then v = v and 1 or 0 end
		S.md_global_set(i - 1, v)	-- ParameterCompressorEnable ...
	end
	N.md_display_changed()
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

-- perf.load, in steps
local function load_file(path)
	local text = read_file(path)
	if not text then return nil end
	local props, err = properties.parse(text)
	yield("parse")
	if err then return nil end
	local p, has_channels = perf.parse(props, N.md_tg_max())
	yield("settings")
	return p, has_channels
end

-- CPerformanceConfig::Load then LoadPerformanceParameters. A performance
-- without any MIDI channel (Load returns false) is not applied: TG 1 is
-- set to omni instead, as after a load error.
local function load_current()
	local p, has_channels = load_file(st.path)
	if p and has_channels then
		apply(p)
		return true
	end
	S.md_midi_channel(0, Omni)
	return false
end

-- Writes text to path, M.WriteChunk bytes per step
local function write_file(path, text)
	local f = io.open(path, "wb")
	if not f then return false end
	yield("open")
	local ok = true
	for i = 1, #text, M.WriteChunk do
		if not f:write(text:sub(i, i + M.WriteChunk - 1)) then ok = false break end
		yield("write chunk")
	end
	f:close()
	yield("close")
	return ok
end

local function voice_text(bytes)
	local t = {}
	for i = 0, 155 do t[#t + 1] = ("%02X"):format(bytes[i]) end
	return table.concat(t, " ")
end

-- DoSavePerformance: the synthesizer's settings into the file
local tgp = ffi.new("md_tg_perf")
local function do_save(default)
	local tg_count = N.md_tg_count()
	local p = { tg = {} }
	for t = 0, tg_count - 1 do
		N.md_tg_perf_get(t, tgp)
		p.tg[t] = {
			BankNumber = tgp.bank, VoiceNumber = tgp.program,
			MIDIChannel = tgp.channel, Volume = tgp.volume, Pan = tgp.pan,
			Detune = tgp.detune, Cutoff = tgp.cutoff, Resonance = tgp.resonance,
			NoteLimitLow = tgp.note_low, NoteLimitHigh = tgp.note_high,
			NoteShift = tgp.note_shift, ReverbSend = tgp.reverb_send,
			PitchBendRange = tgp.pb_range, PitchBendStep = tgp.pb_step,
			PortamentoMode = tgp.porta_mode,
			PortamentoGlissando = tgp.porta_gliss,
			PortamentoTime = tgp.porta_time,
			VoiceData = voice_text(tgp.voice), MonoMode = tgp.mono ~= 0,
			ModulationWheelRange = tgp.mw_range,
			ModulationWheelTarget = tgp.mw_target,
			FootControlRange = tgp.fc_range, FootControlTarget = tgp.fc_target,
			BreathControlRange = tgp.bc_range,
			BreathControlTarget = tgp.bc_target,
			AftertouchRange = tgp.at_range, AftertouchTarget = tgp.at_target,
		}
		yield("gather TG")
	end
	for i, s in ipairs(perf.global_settings) do
		local v = S.md_global_get(i - 1)
		if s[3] == "bool" then v = v ~= 0 end
		p[s[1]] = v
	end

	if default then
		set_bank(0)
		set_performance(0)
	end
	if not st.path then return false end
	local text = perf.serialize(p, tg_count)
	yield("serialize")
	return write_file(st.path, text)
end

-- CreateNewPerformanceFile, then SavePerformance (which only asks for the
-- save: it is done after the requests already passed, in C++ in the next
-- Process call)
local function do_save_new()
	if not st.banks then return false end
	local last = st.perfs.last
	if last >= perf.PerBank then return false end

	local name = st.new_name
	st.new_name = ""
	local id = last + 1
	local index = ("%06d"):format(id + 1)
	local file = index .. "_" .. (name == "" and "Perf" .. index or name:sub(1, 14)) .. ".ini"
	-- the name as given (not cut to 14), "" if none: then the new
	-- performance counts as invalid until the bank is listed again
	st.perfs.names[id] = name
	local path = perf.bank_dir(st.banks, st.bank) .. "/" .. file

	local f = io.open(path, "wb")
	if not f then
		st.perfs.names[id] = nil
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
	local dir = perf.bank_dir(st.banks, st.bank)
	local path = ("%s/%06d_%s.ini"):format(dir, id + 1, st.perfs.names[id] or "")
	if not lfs.attributes(path) then return false end
	if not os.remove(path) then return false end
	yield("remove file")

	set_performance(0)
	st.perfs.names[id] = nil
	if id == st.perfs.last then
		-- C++ counted down to the next valid one (wrapping past 0 when
		-- deleting performance 1 of a bank: the result is the same)
		local last = 0
		for i = id - 1, 1, -1 do
			if valid(i) then last = i break end
		end
		st.perfs.last = last
	end
	return load_current()
end

local function do_bank()
	set_bank(req.bank_id)
	if req.bank_id == st.actual_bank then
		req.bank = false
		bank_stuck = false
	else
		-- an invalid bank: C++ tried again on every pass, and selected
		-- no performance meanwhile. So does this, but the console does
		-- not wait for it.
		bank_stuck = true
	end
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
	local id = req.select_id
	set_performance(id)
	load_current()
	if req.select_id == st.actual then req.select = false end
end

-- The next request, in CMiniDexed::Process's order
local function next_job()
	if startup then
		startup = false
		return load_current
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
	if not M.enabled then return end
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
	step = step or "last"
	local us = tonumber(N.md_clock_us() - t0)
	if us > (M.step_us[step] or 0) then M.step_us[step] = us end
	if coroutine.status(job) == "dead" then job = nil end
end

---------------------------------------------------------------------------

-- Lua takes the performances over from C++ (on), or hands them back
function M.enable(on)
	on = on and true or false
	if on == M.enabled then return end
	if on then
		-- what C++ has now
		st.banks = perf.list_banks()
		st.bank = N.md_perf_bank()
		st.actual_bank = st.bank
		if bank_valid(st.bank) then
			st.perfs = perf.list_performances(st.banks, st.bank)
		else
			st.perfs = { names = {}, last = 0 }
		end
		set_performance(N.md_perf_current())
		st.new_name = ""
		for k, v in pairs(req) do
			if type(v) == "boolean" then req[k] = false else req[k] = 0 end
		end
		job, bank_stuck = nil, false
		M.enabled = true
		N.md_midi_route("perf", RouteRaw)
	else
		N.md_midi_route("perf", 0)
		job = nil
		M.enabled = false
		N.md_perf_sync(st.bank, st.actual)
	end
end

-- With LuaSynth, main.lua at start: applies the start-up performance, which
-- CMiniDexed::Initialize read but left to Lua (or sets TG 1 to omni if it
-- has no MIDI channel), as the first request
function M.apply_startup()
	startup = true
end

function M.start(cfg)
	events.on("raw", raw)
	if cfg and cfg.LuaPerformance then M.enable(true) end
end

return M
