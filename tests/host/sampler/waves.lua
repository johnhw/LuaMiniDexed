-- wavfont.lua over waves.py's files, with the natives written down for "sampler-test waves": waves.lua DIR
package.path = "lua/?.lua;cores/sampler/lua/?.lua;" .. package.path
local D = arg[1] .. "/"
local said, error_text = {}, ""
package.loaded.fault = { warn = function(_, text) said[#said + 1] = text end, clock = function() return 0 end }
local out, count
package.loaded.native = {
  md_font_image = function(_, image, size, at, hole)
    assert(size == #image)
    local f = assert(io.open(D .. out .. ".image", "wb"))
    f:write(image)
    f:close()
    count:write(("image %d %d\n"):format(at, hole))
    return 1
  end,
  md_font_part = function(_, path, at, frames, format, channels, left, right, reversed)
    count:write(("part %d %d %d %d %d %d %d %s\n"):format(at, frames, format, channels, left, right, reversed, path))
    return 1
  end,
  md_font_step = function(_, bytes) assert(bytes == 16384) return 1 end,
  md_font_made = function() return 1 end,
  md_font_error = function() return error_text end,
}
local W, Sfz = require "wavfont", require "sfz"

local function make(name, files, reversed)
  out = name
  count = assert(io.open(D .. name .. ".parts", "w"))
  local step
  if type(files) == "string" then step = Sfz.job(1, D .. files)
  else
    for i, f in ipairs(files) do files[i] = D .. f end
    step = W.job(1, files, reversed)
  end
  local done, why, before = 0, nil, 0
  for _ = 1, 1000 do
    done, why = step(16384)
    if not done then break end
    assert(done >= before - 1e-9 and done <= 1, "it goes on to 1")
    before = done
    if done == 1 then break end
  end
  count:close()
  return done, why
end
for _, name in ipairs { "form8", "form16", "form24", "form32", "formfloat", "mono", "cut", "looped", "steps", "fast" } do
  assert(make(name, { name .. ".wav" }) == 1, name)
end
assert(make("backwards", { "steps.wav" }, true) == 1)
assert(make("kit", { "kit/0 broken.wav", "kit/1 kick.wav", "kit/2 snare.wav", "kit/3 hh closed.wav", "kit/4 hh open.wav", "kit/5 chat.wav" }) == 1)
assert(#said == 1 and said[1]:find "broken.*missing", "the one that is none is said, and the rest plays")
assert(make("tuned", { "tuned/low_C2.wav", "tuned/low_C4.wav" }) == 1)
for name, why in pairs { text = "no WAV", empty = "no WAV", nothing = "nothing in it", law = "kind that is not read", gone = "not on the card" } do
  local done, got = make("bad", { name .. ".wav" })
  assert(done == nil and got:find(why), ("%s: %s"):format(name, tostring(got)))
end

-- Which key each file has
local function zones(files, roots)
  local heads, t = {}, {}
  for i = 1, #files do heads[i] = { root = roots and roots[i] } end
  for i, z in ipairs(W.zones(files, heads)) do t[i] = ("%d-%d:%d%s"):format(z.lo, z.hi, z.root, (z.group or 0) > 0 and "h" or "") end
  return table.concat(t, " ")
end
local function is(got, want) if got ~= want then error(got .. "\nnot " .. want, 2) end end
is(zones { "a.wav" }, "0-127:60")
is(zones({ "a.wav" }, { 72 }), "0-127:72")
is(zones { "x/Piano C3.wav", "x/Piano_G#3.wav", "x/piano-eb2.WAV" }, "56-64:60 65-127:68 0-55:51")
is(zones({ "a.wav", "b.wav" }, { 60, 48 }), "55-127:60 0-54:48")
is(zones({ "a.wav", "b.wav" }, { 60, 60 }), "36-36:36 37-37:37")
is(zones { "kick1.wav", "snare.wav", "Hi-Hat open.wav", "CHH.wav", "what.wav", "ohh_2.wav" }, "36-36:36 37-37:37 38-38:38h 39-39:39h 40-40:40 41-41:41h")
local many = {}
for i = 1, 100 do many[i] = ("%d x.wav"):format(i) end
assert(zones(many):find "^28%-28:28 .* 127%-127:127$", "more than there are from C1 up: from lower")
print("wavfont.lua: ok")

-- SFZ: what "sampler-test waves" plays, and what is said of the rest
local function write(name, text)
  local f = assert(io.open(D .. name, "wb"))
  f:write(text)
  f:close()
end
write("more.sfz", "<region> key=$HIT sample=5 chat.wav seq_position=3\r\n")
write("rig.sfz", [[
/* All of it: <region> sample=none.wav
   and still a comment */ <control> default_path=kit\
#define $HIT 36
#define $HITS 38
<global> loop_mode=one_shot  // (drums)
<group> seq_length=3
<region> key=$HIT sample=1 kick.wav
<region>
key=$HIT
seq_position=2
sample=2 snare.wav
#include "more.sfz"
<group> key=$HITS
<region> sample=1 kick.wav hirand=0.5 <region> sample=2 snare.wav lorand=0.5
<group> key=40
<region> sample=1 kick.wav hivel=63 amp_veltrack=0
<region> sample=2 snare.wav lovel=64 volume=6
<group>
<region> key=42 group=1000001 sample=3 hh closed.wav
<region> key=46 group=7 off_by=1000001 sample=4 hh open.wav
<region> key=47 sample=5 chat.wav trigger=release
<region> key=47 sample=5 chat.wav locc64=64
<region> key=47 sample=5 chat.wav end=-1
<region> key=47 sample=5 chat.wav sw_last=24
<region> key=47 sample=gone.wav
<region> key=47 sample=gone.flac
<region> key=47 sample=*noise
<region> key=48 sample=5 chat.wav sw_last=23 sw_default=23 hicc64=63
<control> default_path=
<master> loop_mode=no_loop
<group> lokey=c4 hikey=b4 pitch_keycenter=c4
<region> sample=mono.wav transpose=12 cutoff=18000 fil_veltrack=100 cutoff_oncc74=200
<group>
<region> key=90 pitch_keycenter=90 sample=kit/../steps.wav offset=4800 end=14399
<region> key=92 pitch_keycenter=92 sample=steps.wav loop_mode=loop_continuous loop_start=4800 loop_end=9599
<region> key=94 sample=form16.wav pan=100 pitch_keycenter=94
<region> key=95 pitch_keycenter=95 sample=mono.wav cutoff=65 ampeg_sustain=50 ampeg_decay=0.01
<region> key=96 sample=mono.wav xfin_lovel=40 xfin_hivel=80
<region> key=96 sample=steps.wav xfout_lovel=40 xfout_hivel=80
]])
said = {}
assert(make("rig", "rig.sfz") == 1)
table.sort(said)
assert(#said == 2 and said[1]:find "^rig.sfz: gone.wav: it is not on the card, and 1 more like it$" or error(table.concat(said, "\n")))
local names = "rig.sfz: not played here: cutoff_onccN, fil_veltrack, loccN, sample=*noise, sw_last, trigger=release"
assert(said[2] == names or error(said[2]))
write("loopsteps.sfz", "<region> sample=steps.wav loop_mode=loop_continuous loop_start=4800 loop_end=14399")
write("root1.sfz", "<group> pitch_keycenter=60\n<region> sample=looped.wav pitch_keycenter=sample")
write("root2.sfz", "<global> pitch_keycenter=60\n<group> pitch_keycenter=sample\n<region> sample=looped.wav")
write("root3.sfz", "<group> pitch_keycenter=sample\n<region> sample=looped.wav pitch_keycenter=71")
write("root4.sfz", "<group> pitch_keycenter=72\n<region> sample=mono.wav pitch_keycenter=sample")
for _, name in ipairs { "loopsteps", "root1", "root2", "root3", "root4" } do assert(make(name, name .. ".sfz") == 1, name) end
write("none.sfz", "a text\n<region> sample=")
write("flac.sfz", "<region> sample=x.flac\n<region> sample=y.ogg")
write("round.sfz", '#include "round.sfz"')
write("heads.sfz", "<global> sample=mono.wav <group> key=60")
for name, why in pairs { none = "names no sample", flac = "x%.flac: only WAV", round = "includes too much", heads = "no regions", ["not there"] = "No such" } do
  local done, got = make("bad", name .. ".sfz")
  assert(done == nil and got:find(why), ("%s: %s"):format(name, tostring(got)))
end
-- (whatever it says, it ends, and no number of it is outside the tables)
math.randomseed(7)
local text = assert(io.open(D .. "rig.sfz")):read "*a"
local played = 0
for _ = 1, 300 do
  local t = {}
  for i = 1, #text do t[i] = text:sub(i, i) end
  for _ = 1, 20 do
    local at = math.random(#t)
    t[at] = math.random(3) == 1 and "" or math.random(2) == 1 and tostring(math.random(-99999, 99999)) or string.char(math.random(0, 255))
  end
  write("hurt.sfz", table.concat(t))
  if make("bad", "hurt.sfz") and played < 20 then
    make(("hurt%d"):format(played), "hurt.sfz")
    played = played + 1
  end
end
assert(played == 20)
print("sfz.lua: ok")
