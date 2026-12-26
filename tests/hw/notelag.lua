-- How long notes wait on the Pi while something else is done, whatever the synth core:
-- from the interrupt that brings a note's MIDI to Lua taking it (midi.lua's latency), a note
-- on or off every 10 ms from a timer; and whether a chunk of audio came late. Each row is
-- one thing done all the time, or again and again, while the notes play.
--
-- Usage: tools/deploy.py put tests/hw/notelag.lua lua/notelag.lua, a reset (the card's files
-- are listed as Lua starts), then on the console: lua require "notelag"
-- It takes about a minute, and ends with "notelag done". The core sampler: soundfonts on the
-- card whose names begin with notelag (large ones) are read as the notes play.
-- It changes voices and plays: reset afterwards.
local ffi, config, json = require "ffi", require "config", require "json"
local hooks = require "hooks"
local main, midi, native = require "main", require "midi", require "native"
local performance, remote, sched = require "performance", require "remote", require "sched"
local scripts = require "scripts"
local core, synth = require("cores").first, require "synth"

local Every = 10                        -- ms between the notes (a timer's tick)
local Scratch = "SD:/notelag.json"
local tgs = native.md_tg_count()

local fonts = {}                        -- the banks of the soundfonts for this
for b = 1, core.MaxBank do
  if synth.bank_valid(b) and synth.bank_name(b):match("^notelag%d$") then fonts[#fonts + 1] = b end
end

-- As a patch editor asks (scripts.lua's GET)
local function get(what)
  scripts.sysex("ttyS1", ffi.new("uint8_t[7]", { 0xF0, 0x7D, 0x4D, 0x44, scripts.Commands.get, what, 0xF7 }), 7, 0)
end

-- { what, seconds, how often (ms), fn(count) }
local count = 0
local Tests = {
  { "nothing else", 5 },
  { "a voice loaded, each TG in turn", 5, 20, function(n)
    synth.load_bank_voice(n % tgs + 1, 1, math.floor(n / tgs) % math.min(core.PerBank, 16) + 1)
  end },
  { "a voice loaded on every TG at once", 5, 250, function(n)
    for tg = 1, tgs do synth.load_bank_voice(tg, 1, (n + tg) % math.min(core.PerBank, 16) + 1) end
  end },
  { "the performance loaded", 6, 1500, function() performance.reload() end },
  { "the performance written to the card", 6, 1500, function() performance.export(Scratch) end },
  { "its description asked for over MIDI", 5, 1000, function() get(1) end },
  { "the performance asked for over MIDI", 5, 1500, function() get(0) end },
  { "every value watched over MIDI", 5, 2000, function()
    local all = {}
    for tg = 1, tgs do all[tg] = "tg" .. tg .. "." end
    remote.ask("ttyS1", 0, 1, json.encode { watch = all, text = true, seconds = 3 })
  end },
}
if synth.library then                   -- (what is in SD:/sysex/library: again each time)
  Tests[#Tests + 1] = { "the library of voices read", 8, 500, function()
    local L = synth.library()
    if L.ready() then hooks.run("file.changed", "SD:/sysex/library/x.syx", "write") end
    L.open()
  end }
  Tests[#Tests + 1] = { "voices of the library played in turn", 5, 100, function(n)
    local L = synth.library()
    if L.count() > 0 then L.play(1, (n * 1999) % L.count() + 1) end
  end }
end
for i = 1, math.min(2, #fonts) do       -- (in turn, with others between: read again each time)
  Tests[#Tests + 1] = { "a large soundfont read: " .. synth.bank_name(fonts[i]), 9, 20000, function()
    synth.load_bank_voice(tgs, fonts[i], 1)
  end }
end

local lines = {}
local function say(...) lines[#lines + 1] = string.format(...) end
local _, us = config.audio_chunk(config.current)
say("%s, %d TGs; a chunk is %d us", core.Name, tgs, us)
say("%-44s %7s %7s %7s %7s  %7s %s", "us", "notes", "mean", "99%", "most", "chunk", "late")

local function run(i)
  local t = Tests[i]
  if not t then
    os.remove(Scratch)
    print(table.concat(lines, "\n"))
    print "notelag done"
    return
  end
  count = 0
  local function go() t[4](count) count = count + 1 end
  local again = t[4] and sched.every(t[3], go)
  midi.reset_latency()
  native.md_audio_chunk_max(1)
  local late = native.md_audio_underruns()
  native.test.md_test_midi_gen("ttyS1", Every, t[2] * 1000 / Every)
  if t[4] then go() end
  sched.after(t[2] * 1000 + 100, function()
    if again then again:cancel() end
    local l = midi.latency
    say("%-44s %7d %7d %7s %7d  %7d %d", t[1], l.count, l.sum / math.max(1, l.count), "<" .. midi.percentile(0.99), l.max,
        native.md_audio_chunk_max(0), native.md_audio_underruns() - late)
    sched.after(1500, function() run(i + 1) end)
  end)
end
run(1)
