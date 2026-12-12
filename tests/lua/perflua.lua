-- Test of the performance file format (lua/perf.lua, Step 11). Run with the
-- console command "test perflua".
--
-- Parses hand-written performance files and checks the settings, the
-- defaults, the warnings and the errors, and that a saved file reads back
-- the same, scripts' data included. Each check logs a line only if it
-- fails; the hash covers every check's name and result.

local perf = require "perf"
local hash = require "tests.hash"

local M = {}

local TGs = 8

-- Parses a file's text: perf, has_channels, warnings, error
local function parse(text)
	local root, err = perf.run(text, "test")
	if not root then return nil, nil, "", err end
	local p, has_channels, warnings = perf.parse(root, TGs)
	return p, has_channels, table.concat(warnings, ", ")
end

function M.run(log)
	local h = hash.new()
	local count, failed = 0, 0
	local function check(name, got, want)
		count = count + 1
		if got ~= want then
			failed = failed + 1
			log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
		end
		h:add(name):add(tostring(got))
	end

	-- Empty: every setting has its default, no TG has a channel
	local p, hc, w, e = parse("return {}")
	check("empty: loads", p ~= nil, true)
	check("empty: no channels", hc, false)
	check("empty: volume", p.tg[0].Volume, 100)
	check("empty: voice", p.tg[0].VoiceNumber, 0)
	check("empty: channel", p.tg[0].MIDIChannel, perf.Disabled)
	check("empty: last TG", p.tg[TGs - 1].Cutoff, 99)
	check("empty: compressor", p.tg[0].Compressor, true)
	check("empty: delay send", p.tg[0].DelaySend, 50)
	check("empty: effects as the settings", p.effects, nil)
	check("empty: no warnings", w, "")

	-- A few settings; the rest, and the TGs left out, have their defaults
	p, hc, w = parse([[
		return {
			tg = {
				{ voice = 5, channel = 1, volume = 80, pitch_bend = { range = 12 } },
				{ channel = "omni", detune = -7, mono = true },
				{ channel = "off" },
				{ channel = 17 },
				{ channel = 0 },
			},
			reverb = { size = 20 },
			compressor = false,
		}
	]])
	check("some: no warnings", w, "")
	check("some: channels", hc, true)
	check("voice 1-based", p.tg[0].VoiceNumber, 4)
	check("channel 1", p.tg[0].MIDIChannel, 0)
	check("volume", p.tg[0].Volume, 80)
	check("group", p.tg[0].PitchBendRange, 12)
	check("group default", p.tg[0].PitchBendStep, 0)
	check("omni", p.tg[1].MIDIChannel, perf.Omni)
	check("signed", p.tg[1].Detune, -7)
	check("bool", p.tg[1].MonoMode, true)
	check("off", p.tg[2].MIDIChannel, perf.Disabled)
	check("17: omni", p.tg[3].MIDIChannel, perf.Omni)
	check("0: off", p.tg[4].MIDIChannel, perf.Disabled)
	check("TG left out", p.tg[5].Volume, 100)
	-- earlier versions' reverb (0-99) and compressor
	check("reverb", p.effects.reverb.size, 0.202)
	check("reverb default", p.effects.reverb.level, nil)
	check("compressor", p.tg[0].Compressor, false)
	check("compressor, TG left out", p.tg[TGs - 1].Compressor, false)

	-- Assignments rather than a returned table
	p, hc, w = parse([[ tg = { { volume = 1 } }; reverb = { level = 5 } ]])
	check("globals: volume", p.tg[0].Volume, 1)
	check("globals: reverb", p.effects.reverb.level, 0.0505)

	-- The effects: kept as they are (fx.apply checks them); an earlier
	-- version's reverb is not read if effects has one
	p, hc, w = parse([[ return { effects = { delay = { level = 0.3 }, reverb = { type = "dattorro" } },
				     reverb = { size = 20 }, tg = { { compressor = true } }, compressor = false } ]])
	check("effects", p.effects.delay.level, 0.3)
	check("effects: reverb", p.effects.reverb.type .. " " .. tostring(p.effects.reverb.size), "dattorro nil")
	check("effects: TG's own compressor", tostring(p.tg[0].Compressor) .. " " .. tostring(p.tg[1].Compressor), "true false")

	-- Values that are not valid: the default, and a warning
	p, hc, w = parse([[
		return {
			tg = { { volume = -1, detune = 2.5, channel = "all", mono = "yes", voice_data = 5 } },
			reverb = { size = "big" },
		}
	]])
	check("bad volume", p.tg[0].Volume, 100)
	check("bad detune", p.tg[0].Detune, 0)
	check("bad channel", p.tg[0].MIDIChannel, perf.Disabled)
	check("bad bool", p.tg[0].MonoMode, false)
	check("bad voice data", p.tg[0].VoiceData, "")
	check("bad: warnings", w, "channel, volume, detune, mono, voice_data, reverb.size")

	-- Errors
	p, hc, w, e = parse("return { tg = ")
	check("syntax error", p == nil and e ~= nil, true)
	p, hc, w, e = parse("error('oops')")
	check("runtime error", e and e:match("oops") ~= nil, true)
	p, hc, w, e = parse("return { tg = { { volume = io and 1 or os and 2 or 3 } } }")
	check("sandbox", p.tg[0].Volume, 3)

	-- Saved and read back: the same settings, scripts' data included
	p = parse([[
		return {
			tg = {
				{ voice = 32, channel = 16, volume = 127, pan = 0, detune = -99,
				  note_low = 36, note_high = 96, note_shift = -24, mono = true,
				  voice_data = "00 01 02" },
				{ channel = "omni" },
			},
			effects = { reverb = { enabled = false, diffusion = 0.5, dattorro = { predelay = 12.5 } } },
		}
	]])
	p.tg[1].Compressor, p.tg[1].DelaySend = false, 20
	local extra = { arp = { rate = 4, pattern = { 1, 3, 5 }, on = true }, ["odd key"] = "a \"b\"\n" }
	local text = perf.serialize(p, TGs, extra)
	local root = perf.run(text, "saved")
	local q = perf.parse(root, TGs)
	check("saved: loads", q ~= nil, true)
	check("saved: same text", perf.serialize(q, TGs, root.scripts), text)
	check("saved: voice", q.tg[0].VoiceNumber, 31)
	check("saved: channel", q.tg[0].MIDIChannel, 15)
	check("saved: omni", q.tg[1].MIDIChannel, perf.Omni)
	check("saved: shift", q.tg[0].NoteShift, -24)
	check("saved: data", q.tg[0].VoiceData, "00 01 02")
	check("saved: reverb", q.effects.reverb.enabled, false)
	check("saved: dattorro", q.effects.reverb.dattorro.predelay, 12.5)
	check("saved: compressor", tostring(q.tg[0].Compressor) .. " " .. tostring(q.tg[1].Compressor), "true false")
	check("saved: delay send", q.tg[1].DelaySend, 20)
	check("saved: scripts", root.scripts.arp.rate, 4)
	check("saved: scripts list", table.concat(root.scripts.arp.pattern, ","), "1,3,5")
	check("saved: scripts string", root.scripts["odd key"], "a \"b\"\n")
	check("saved: perf.scripts", q.scripts == root.scripts, true)
	check("saved: no scripts", perf.serialize(q, TGs, {}):find("scripts") == nil, true)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
