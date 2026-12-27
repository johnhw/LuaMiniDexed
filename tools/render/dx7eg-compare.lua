-- dx7eg-compare.lua: how close examples/scripts/dx7eg.lua comes to the
-- engine's own EG, as heard: a one-operator voice (a sine carrier) played
-- on TG 1 with its EG, and on TG 2 with the EG opened up as the script does
-- and the gain moved along the script's curve, once a block of 256 frames
-- at 48 kHz (a Pi's buffer is 128 at chunk 256: this is the coarser), as
-- curves.lua would. Prints each EG's points (note on + key up), the mean
-- and worst difference of the two TGs' peaks a block (dB, where either is
-- above -60 dB), the worst past the first 30 ms, and the time to work out
-- the curve.
--
-- Usage (from the repository, after tools/render/render.sh has built the
-- engine into $TMPDIR/minidexed-render/):
--   LUAJIT tools/render/dx7eg-compare.lua /tmp/minidexed-render/librender.so \
--          examples/scripts/dx7eg.lua [LEAD_MS]
-- LEAD_MS: the curve's lead (the script uses half a buffer: 2.667 here)
local ffi = require "ffi"
local E = ffi.load(arg[1])
local Model = loadfile(arg[2])("model")
ffi.cdef [[
int r_init (unsigned nTGs, unsigned nNotes, unsigned nRate, unsigned nEngine, unsigned nOver);
void md_tg_voice_load (unsigned nTG, const uint8_t *pVoice);
void r_key (unsigned nTG, unsigned nNote, unsigned nVelocity, float fGain);
void r_run (unsigned nFrames);
void r_settle (void);
void md_tg_op_gain (unsigned nTG, unsigned nOp, int nGain);
unsigned r_tg_last (unsigned nTG, float *pOut);
]]
local Rate, Chunk = 48000, 256
local LEAD = tonumber(arg[3] or 2.667)
assert(E.r_init(2, 8, Rate, 0, 1) == 1)
local buf = ffi.new("float[256]")

local function voice(r, l, opts)
  local v = ffi.new("uint8_t[156]")
  for op = 1, 6 do
    local o = (6 - op) * 21
    for i = 0, 3 do v[o + i] = 99 end
    v[o + 4], v[o + 5], v[o + 6], v[o + 7] = 99, 99, 99, 0
    v[o + 8] = 39 v[o + 18] = 1 v[o + 20] = 7
    v[o + 16] = 0
  end
  local o = 5 * 21
  for i = 0, 3 do v[o + i], v[o + 4 + i] = r[i + 1], l[i + 1] end
  v[o + 16] = opts.ol or 99
  v[o + 13] = opts.rs or 0
  v[o + 15] = opts.kvs or 0
  for i = 126, 129 do v[i] = 99 end
  for i = 130, 133 do v[i] = 50 end
  v[134] = 31 v[144] = 24
  v[137] = 35 v[142] = 0
  return v
end

local function interp(pts, ms)
  if ms <= pts[1][1] then return pts[1][2] end
  for i = 2, #pts do
    if ms <= pts[i][1] then
      local a, b = pts[i - 1], pts[i]
      return a[2] + (b[2] - a[2]) * (ms - a[1]) / (b[1] - a[1])
    end
  end
  return pts[#pts][2]
end
local function round(x) return x >= 0 and math.floor(x + 0.5) or -math.floor(-x + 0.5) end

local function peak(tg)
  E.r_tg_last(tg, buf)
  local p = 0
  for i = 0, Chunk - 1 do p = math.max(p, math.abs(buf[i])) end
  return p
end
local function db(x) return x > 0 and 20 * math.log10(x) or -200 end

local function case(name, r, l, opts)
  local v = voice(r, l, opts)
  local r2, l2 = Model.opened(r, l)
  local open = voice(r2, l2, opts)
  E.md_tg_voice_load(1, v) E.md_tg_voice_load(2, open)
  E.md_tg_op_gain(2, 1, 0)
  E.r_settle()
  local note, vel = opts.note or 69, opts.vel or 100
  local hold, total = opts.hold or 1.5, opts.total or 4
  local ol, rs = Model.outlevel(ffi.cast("uint8_t*", v), 1, note, vel), Model.rate_scaling(v, 1, note)
  local t0 = os.clock()
  local target = Model.env(r, l, ol, rs, Rate)
  local own = Model.env(r2, l2, ol, rs, Rate)
  local pts = Model.curve(target, own, Rate, 60 * Rate / 64, LEAD)
  local tdown = os.clock() - t0
  local npts_down = #pts
  E.r_key(1, note, vel, 1) E.r_key(2, note, vel, 1)
  local frame, released, rel_pts, rel_at = 0, false, nil, 0
  local worst, sum, n, worst_t, gains = 0, 0, 0, 0, {}
  local worst30 = 0
  while frame < total * Rate do
    local ms = frame / Rate * 1000
    if not released and frame >= hold * Rate then
      released = true
      E.r_key(1, note, 0, 1) E.r_key(2, note, 0, 1)
      local blocks = math.floor(frame / 64)
      local t2 = Model.env(r, l, ol, rs, Rate)
      local o2 = Model.env(r2, l2, ol, rs, Rate)
      t2:skip(blocks) o2:skip(blocks)
      t2:keyup() o2:keyup()
      rel_pts = Model.curve(t2, o2, Rate, 60 * Rate / 64, LEAD)
      rel_at = ms
    end
    local g = released and interp(rel_pts, ms - rel_at) or interp(pts, ms)
    g = math.max(-99, math.min(99, round(g)))
    E.md_tg_op_gain(2, 1, g)
    E.r_run(Chunk)
    frame = frame + Chunk
    local a, b = db(peak(1)), db(peak(2))
    if a > -60 or b > -60 then
      local d = math.abs(a - b)
      sum, n = sum + d, n + 1
      if d > worst then worst, worst_t = d, ms end
      if ms >= 30 and d > (worst30 or 0) then worst30 = d end
    end
  end
  print(("%-28s points %2d+%-2d  mean %.2f dB  worst %.2f dB at %5.0f ms, %.2f after 30 ms (curve %.2f ms)"):format(
    name, npts_down, rel_pts and #rel_pts or 0, sum / math.max(n, 1), worst, worst_t, worst30, tdown * 1000))
  E.r_key(1, note, 0, 1) E.r_key(2, note, 0, 1)
  E.r_run(Rate * 2)
end

case("epiano 96 25 25 67/99 75 0 0", { 96, 25, 25, 67 }, { 99, 75, 0, 0 }, {})
case("brass 72 76 99 71/99 88 96 0", { 72, 76, 99, 71 }, { 99, 88, 96, 0 }, {})
case("pad 45 30 20 40/99 80 70 0", { 45, 30, 20, 40 }, { 99, 80, 70, 0 }, { hold = 3, total = 7 })
case("slow attack 30 50 50 50/99 90 90 0", { 30, 50, 50, 50 }, { 99, 90, 90, 0 }, { hold = 0.4 })
case("perc 99 40 30 60/99 0 0 0", { 99, 40, 30, 60 }, { 99, 0, 0, 0 }, {})
case("L1 0 static 50 50 50 50/0 99 99 0", { 50, 50, 50, 50 }, { 0, 99, 99, 0 }, {})
case("rate scaling 7, note 96", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, { rs = 7, note = 96 })
case("velocity 30, kvs 7", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, { kvs = 7, vel = 30 })
case("ol 60", { 60, 40, 30, 50 }, { 99, 70, 50, 0 }, { ol = 60 })
case("release level 4 = 50", { 60, 40, 30, 50 }, { 99, 70, 20, 50 }, {})
