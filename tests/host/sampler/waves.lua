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
local W = require "wavfont"

local function make(name, files, reversed)
  out = name
  count = assert(io.open(D .. name .. ".parts", "w"))
  for i, f in ipairs(files) do files[i] = D .. f end
  local step, done, why, before = W.job(1, files, reversed), 0, nil, 0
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
for name, why in pairs { text = "no WAV", empty = "no WAV", nothing = "nothing in it", law = "kind that is not read", gone = "No such" } do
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
