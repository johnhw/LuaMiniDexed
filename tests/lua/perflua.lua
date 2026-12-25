-- Test of the performance file format (lua/perffile.lua). Run with the
-- console command "test perflua".
--
-- Parses hand-written performance files and checks the settings, the
-- defaults, the warnings and the errors, and that a saved file reads back
-- the same, scripts' data included. Each check logs a line only if it
-- fails; the hash covers every check's name and result.

local perf = require "perffile"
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
  check("empty: volume", p.tg[1].volume, 100)
  check("empty: voice", p.tg[1].voice, 1)
  check("empty: channel", p.tg[1].channel, "off")
  check("empty: last TG", p.tg[TGs].cutoff, 99)
  check("empty: compressor", p.tg[1].compressor.enabled, true)
  check("empty: compressor threshold", p.tg[1].compressor.threshold, -20)
  check("empty: delay send", p.tg[1].delay_send, 50)
  check("empty: effects as the settings", p.effects, nil)
  check("empty: no warnings", w, "")

  -- A few settings; the rest, and the TGs left out, have their defaults
  p, hc, w = parse([[
		return {
			tg = {
				{ voice = 5, channel = 1, volume = 80, pitch_bend = { range = 12 } },
				{ channel = "omni", detune = -7, mono = true },
				{ channel = "off" },
				{ portamento = { mode = "full_time", glissando = true },
				  mod_wheel = { pitch = false, eg_bias = true } },
			},
		}
	]])
  check("some: no warnings", w, "")
  check("some: channels", hc, true)
  check("voice 1-based", p.tg[1].voice, 5)
  check("channel 1", p.tg[1].channel, 1)
  check("volume", p.tg[1].volume, 80)
  check("group", p.tg[1].pitch_bend.range, 12)
  check("group default", p.tg[1].pitch_bend.step, 0)
  check("omni", p.tg[2].channel, "omni")
  check("signed", p.tg[2].detune, -7)
  check("bool", p.tg[2].mono, true)
  check("off", p.tg[3].channel, "off")
  check("portamento mode", p.tg[4].portamento.mode, "full_time")
  check("glissando", p.tg[4].portamento.glissando, true)
  check("mod wheel", tostring(p.tg[4].mod_wheel.pitch) .. " " .. tostring(p.tg[4].mod_wheel.eg_bias), "false true")
  check("mod wheel default", tostring(p.tg[1].mod_wheel.pitch) .. " " .. tostring(p.tg[1].mod_wheel.amplitude), "true false")
  check("TG left out", p.tg[6].volume, 100)

  -- Assignments rather than a returned table
  p, hc, w = parse([[ tg = { { volume = 1 } } ]])
  check("globals: volume", p.tg[1].volume, 1)

  -- The effects: kept as they are (fx.apply checks them)
  p, hc, w = parse([[ return { effects = { delay = { level = 0.3 }, reverb = { type = "dattorro" } },
				     tg = { { compressor = false }, {}, { compressor = { ratio = 8 } } } } ]])
  check("effects", p.effects.delay.level, 0.3)
  check("effects: reverb", p.effects.reverb.type, "dattorro")
  check("effects: TG's own compressor (an older file's)",
        tostring(p.tg[1].compressor.enabled) .. " " .. tostring(p.tg[2].compressor.enabled), "false true")
  check("compressor: an older file's, no warning", w, "")
  check("compressor: ratio", p.tg[3].compressor.ratio .. " " .. tostring(p.tg[3].compressor.enabled), "8 true")

  -- Values that are not valid: the default, and a warning; numbers out
  -- of range are kept to it; names that are not settings are warned of
  p, hc, w = parse([[
		return {
			tg = { { volume = -1, detune = 2.5, channel = "all", mono = "yes", voice_data = 5,
				 note_shift = 30, portamento = { mode = 1 }, mod_wheel = { target = 3 }, colour = "red" },
			       { channel = 17 }, { channel = 0 } },
		}
	]])
  check("low volume", p.tg[1].volume, 0)
  check("high shift", p.tg[1].note_shift, 24)
  check("bad detune", p.tg[1].detune, 0)
  check("bad channel", p.tg[1].channel, "off")
  check("channel 17", p.tg[2].channel, "off")
  check("channel 0", p.tg[3].channel, "off")
  check("bad bool", p.tg[1].mono, false)
  check("bad choice", p.tg[1].portamento.mode, "fingered")
  check("bad voice data", p.tg[1].voice_data, "")
  local list = {}
  for item in w:gmatch("[^,]+") do list[#list + 1] = item:match("^%s*(.-)%s*$") end
  table.sort(list)
  check("bad: warnings", table.concat(list, ", "),
        "tg[1].channel, tg[1].colour (not a setting), tg[1].detune, tg[1].mod_wheel.target (not a setting), "
        .. "tg[1].mono, tg[1].note_shift (kept to its range), tg[1].portamento.mode, "
        .. "tg[1].voice_data, tg[1].volume (kept to its range), tg[2].channel, tg[3].channel")

  -- Misspelt names, everywhere in the file
  p, hc, w = parse([[ return { efects = {}, midi_thru = { form = "umidi1" }, name = "X", scripts = {},
    tg = { { tempo = 90, filter = {}, voice_data = { algoritm = 5, lfo = { sped = 3 }, ops = { { levl = 9, wave = "even", amount = 9 },
      { wave = "no such wave", its_own = 1 } } } } } } ]])
  list = {}
  for item in w:gmatch("[^,]+") do list[#list + 1] = item:match("^%s*(.-)%s*$") end
  table.sort(list)
  check("misspelt: warnings", table.concat(list, ", "),
        "efects (not a setting), midi_thru.form (not a setting), tg[1].tempo (not a setting), "
        .. "tg[1].voice_data.algoritm (not a voice's), tg[1].voice_data.lfo.sped (not a voice's), "
        .. "tg[1].voice_data.ops[1].levl (not a voice's), "
        .. "tg[1].voice_data.ops[2].wave (no wave no such wave: is its script loaded? A save keeps it)")

  -- Errors
  p, hc, w, e = parse("return { tg = ")
  check("syntax error", p == nil and e ~= nil, true)
  p, hc, w, e = parse("error('oops')")
  check("runtime error", e and e:match("oops") ~= nil, true)
  p, hc, w, e = parse("return { tg = { { volume = io and 1 or os and 2 or 3 } } }")
  check("sandbox", p.tg[1].volume, 3)

  -- Saved and read back: the same settings, scripts' data included
  p = parse([[
		return {
			tg = {
				{ voice = 32, channel = 16, volume = 127, pan = 0, detune = -99,
				  note_low = 36, note_high = 96, note_shift = -24, mono = true,
				  voice_data = "00 01 02", response = { velocity = { power = 1.5 } } },
				{ channel = "omni" },
			},
			effects = { reverb = { enabled = false, diffusion = 0.5, dattorro = { predelay = 12.5 } } },
		}
	]])
  p.tg[2].compressor.enabled, p.tg[2].compressor.threshold, p.tg[2].delay_send = false, -30, 20
  local extra = { arp = { rate = 4, pattern = { 1, 3, 5 }, on = true }, ["odd key"] = "a \"b\"\n" }
  local text = perf.serialize(p, TGs, extra)
  local root = perf.run(text, "saved")
  local q = perf.parse(root, TGs)
  check("saved: loads", q ~= nil, true)
  check("saved: same text", perf.serialize(q, TGs, root.scripts), text)
  check("saved: voice", q.tg[1].voice, 32)
  check("saved: channel", q.tg[1].channel, 16)
  check("saved: omni", q.tg[2].channel, "omni")
  check("saved: shift", q.tg[1].note_shift, -24)
  -- (no voice: the bank's plays, and a save has it as it was: lua/kept.lua)
  check("saved: data", q.tg[1].voice_data, "")
  check("saved: data as given", q.tg[1].voice_kept.whole.voice_data, "00 01 02")
  check("saved: reverb", q.effects.reverb.enabled, false)
  check("saved: dattorro", q.effects.reverb.dattorro.predelay, 12.5)
  check("saved: compressor", tostring(q.tg[1].compressor.enabled) .. " " .. tostring(q.tg[2].compressor.enabled)
        .. " " .. q.tg[2].compressor.threshold, "true false -30")
  check("saved: delay send", q.tg[2].delay_send, 20)
  check("saved: response table", q.tg[1].response.velocity.power, 1.5)
  check("saved: only what differs", text:find("cutoff") == nil and text:find("{},  %-%- TG 3") ~= nil, true)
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
