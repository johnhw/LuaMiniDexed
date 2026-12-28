//
// overdrive.h: the overdrive, one channel of it: each TG's in the DX7's engine (Synth_Dexed's
// PluginFx.h), and the drive on the whole mix (effect_drive.h). Whole, here, so that each
// compiles it with what includes it: the engine's builds need nothing more.
//
// MiniDexed's, first written for Synth_Dexed's PluginFx (in its style, which it keeps).
// GNU General Public License, version 3 or later, as Synth_Dexed:
//
// This program is free software; you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation; either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
#ifndef _overdrive_h
#define _overdrive_h

#include <math.h>
#include <stdint.h>
#include <string.h>
#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// (its helpers in a namespace of their own, as every file of the engine sees this)
namespace overdrive {

// The overdrive, on one channel. 0 dB: off, the sound untouched.
// A DC filter; the lows eased; the gain, up to 60 dB; x / sqrt(1 + x^2),
// leaning to one side as the level rises (even harmonics); the highs eased;
// and the level made up again. The curve runs at twice the rate, on its mean
// between samples, not on the samples: less of it folds back as aliasing.
// The sound is 15 samples late in it, so it fades in and out.
class COverdrive {
    static const int Block = 64;        // (process takes whole ones: the rest is left as it is)
    static const int Late = 15;         // the samples each half-band filter looks back
    float sampleRate;
    float dB;                           // the drive at the last block's end
    float mix;                          // how much of it is heard: 0 off, 1 all
    float rGain, rOut, rKnee, rLow;     // at dB: the gain, the make-up, the curve's bend
                                        // (0 a line, 1 all) and the share of the lows cut
    float aHigh;                        // the highs' lowpass
    float dcR, aLow, aUp, aDown;        // the DC filter; the lows; the level's rise and fall
    float dcIn, dcOut, low, high, level;    // the state
    float in[Late + Block];             // the driven input, the last block's end first
    float at0[Late + Block], at1[Late + Block];         // the curve's output, both phases
    float u1, s1;                       // its last input, and sqrt(1 + u1^2)
    void set(float dB);
    void clear(void);
    void block(float *work, float to, bool on);

  public:
    COverdrive();
    float Want;                         // dB, 0-60 (set from another core)
    void init(float sampleRate);
    // whether there is anything to do: when off, one test a chunk
    bool active(void) const { return Want > 0 || mix > 0; }
    void process(float *work, uint16_t sampleSize);
    void stop(void) { mix = 0; }        // at once (process starts it from silence)
};

/*
  The overdrive (above). The curve's mean from one sample's
  input to the next is its integral's difference over the input's:
  (S(u) - S(v)) / (u - v), where S(u) = sqrt(1 + u^2). That is
  (u + v) / (S(u) + S(v)), which has no small difference to divide by.
*/

// The level made up at each 5 dB: the median change of loudness (K-weighted,
// ITU-R BS.1770) of 248 DX7 voices, a note and a chord of four, undone
static const float DriveMakeUp[13] = { 0, -4.3f, -8.2f, -11.5f, -14.1f, -15.8f, -17.0f, -17.7f, -18.1f, -18.3f, -18.5f, -18.6f, -18.7f };
#define DRIVE_MAX 60.0f
#define DRIVE_BEND 6.0f         // dB over which the curve bends, from none
#define DRIVE_LEAN 0.35f        // the lean, of the level
#define DRIVE_LOW 0.6f          // the lows (below 120 Hz) cut at the most drive
#define DRIVE_FADE 256          // samples to fade in or out
#define DRIVE_STEP 2.0f         // dB the drive moves in a block at most: its gain and the
                                // make-up move in lines, and further would not cancel

// The half-band filter (31 taps, a Blackman window): its even taps' first
// half (the second mirrors it); the odd ones are 0 but the middle, 1/2
static const float HalfBand[8] = { -7.46483878e-05f, 0.000854046689f, -0.00322940453f, 0.00879046267f,
                                   -0.0201733346f, 0.0424733895f, -0.0919225349f, 0.313313377f };

// Four floats at once, where the processor can (elsewhere the compiler does
// them in turn)
typedef float Four __attribute__((vector_size(16)));
static inline Four load4(const float *p) { Four v; memcpy(&v, p, sizeof v); return v; }
static inline void store4(float *p, Four v) { memcpy(p, &v, sizeof v); }
static inline Four all4(float f) { return (Four) { f, f, f, f }; }

#if defined(__aarch64__) && defined(__ARM_NEON)
// 1 / sqrt(x) and 1 / x, x at least 1: the processor's estimate and one step
// (within 2^-15: what is left is 90 dB below the sound)
static inline Four rsqrt4(Four x) {
  const float32x4_t v = (float32x4_t) x, e = vrsqrteq_f32(v);
  return (Four) vmulq_f32(e, vrsqrtsq_f32(vmulq_f32(v, e), e));
}
static inline Four recip4(Four x) {
  const float32x4_t v = (float32x4_t) x, e = vrecpeq_f32(v);
  return (Four) vmulq_f32(e, vrecpsq_f32(v, e));
}
static inline Four abs4(Four x) { return (Four) vabsq_f32((float32x4_t) x); }
// a, then b: b n samples late
#define LATE4(a, b, n) ((Four) vextq_f32((float32x4_t) (a), (float32x4_t) (b), 4 - (n)))
static inline float larger(float a, float b) { return __builtin_fmaxf(a, b); }
#else
static inline Four rsqrt4(Four x) {
  return (Four) { 1 / sqrtf(x[0]), 1 / sqrtf(x[1]), 1 / sqrtf(x[2]), 1 / sqrtf(x[3]) };
}
static inline Four recip4(Four x) { return all4(1) / x; }
static inline Four abs4(Four x) { return (Four) { fabsf(x[0]), fabsf(x[1]), fabsf(x[2]), fabsf(x[3]) }; }
static inline Four late4(Four a, Four b, int n) {
  const float v[8] = { a[0], a[1], a[2], a[3], b[0], b[1], b[2], b[3] };
  return load4(v + 4 - n);
}
#define LATE4(a, b, n) late4(a, b, n)
static inline float larger(float a, float b) { return a > b ? a : b; }
#endif

// y = x + r * (the y before), four at a time: each from the last four's y,
// not from the one before it, which it would have to wait for
struct OnePole {
  const Four r1, r2, r4;
  Four y;
  OnePole(float r, float last)
    : r1(all4(r)), r2(all4(r * r)), r4((Four) { r, r * r, r * r * r, r * r * r * r }), y(all4(last)) {}
  inline Four next(Four x) {
    const Four none = all4(0);
    x += r1 * LATE4(none, x, 1);
    x += r2 * LATE4(none, x, 2);
    return y = x + r4 * all4(y[3]);
  }
  float last(void) const { return fabsf(y[3]) < 1e-15f ? 0 : y[3]; }    // (a sound long gone)
};

// The half-band filter's even taps over p[0..3] and the 15 before each
static inline Four halfBand(const float *p) {
  Four y = all4(HalfBand[0]) * (load4(p) + load4(p - 15));
  for (int i = 1; i < 8; i++)
    y += all4(HalfBand[i]) * (load4(p - i) + load4(p - 15 + i));
  return y;
}

inline COverdrive::COverdrive() {
  Want = 0;
  init(44100);
}

inline void COverdrive::init(float sr) {
  sampleRate = sr;
  dcR = 1 - 2 * (float) M_PI * 15 / sampleRate;
  aLow = 1 - expf(-2 * (float) M_PI * 120 / sampleRate);
  aUp = 1 - expf(-1 / (0.003f * sampleRate));
  aDown = 1 - expf(-1 / (0.06f * sampleRate));
  mix = 0;
  set(0);
  clear();
}

inline void COverdrive::clear(void) {
  dcIn = dcOut = low = high = level = u1 = 0;
  s1 = 1;
  memset(in, 0, sizeof in);
  memset(at0, 0, sizeof at0);
  memset(at1, 0, sizeof at1);
}

inline void COverdrive::set(float to) {
  dB = to;
  int i = (int) (dB / 5);
  if (i > 11)
    i = 11;
  float makeup = DriveMakeUp[i] + (dB / 5 - i) * (DriveMakeUp[i + 1] - DriveMakeUp[i]);
  rGain = expf(dB * 0.115129255f);              // 10^(dB / 20)
  rOut = expf(makeup * 0.115129255f);
  rKnee = dB < DRIVE_BEND ? dB / DRIVE_BEND : 1;
  rLow = DRIVE_LOW * (dB < 40 ? dB : 40) / 40;  // (both ease no more past 40 dB)
  aHigh = 1 - expf(-2 * (float) M_PI * (16000 - 10000 * (dB < 40 ? dB : 40) / 40) / sampleRate);
}

inline void COverdrive::process(float *work, uint16_t sampleSize) {
  float to = Want;              // (read once: another core sets it)
  bool on = to > 0;
  if (mix == 0) {
    if (!on)
      return;
    clear();                    // from off: from silence, at the drive wanted
    dcIn = work[0];
    set(to < DRIVE_MAX ? to : DRIVE_MAX);
  }
  if (!on)
    to = dB;                    // (to off: it fades out as it was)
  else if (to > DRIVE_MAX)
    to = DRIVE_MAX;
  for (uint16_t i = 0; i + Block <= sampleSize && (on || mix > 0); i += Block)
    block(work + i, to, on);
}

// A block; the drive moves towards the one wanted
inline void COverdrive::block(float *work, float to, bool on) {
  const float step = 1.0f / Block;
  const Four Ramp = { 1, 2, 3, 4 };
  const float gain = rGain, out = rOut, knee = rKnee, cut = rLow;
  if (to != dB)
    set(to > dB + DRIVE_STEP ? dB + DRIVE_STEP : to < dB - DRIVE_STEP ? dB - DRIVE_STEP : to);
  const float dGain = (rGain - gain) * step, dOut = (rOut - out) * step;
  const float dKnee = (rKnee - knee) * step, dCut = (rLow - cut) * step;

  // the input driven (after the last block's end: both filters look back)
  float *x = in + Late;
  float rise[Block], fall[Block];       // (the level's steps up and down, less the last level)
  {
    OnePole dc(dcR, dcOut), lows(1 - aLow, low);
    Four last = all4(dcIn), g = all4(gain) + all4(dGain) * Ramp, c = all4(cut) + all4(dCut) * Ramp;
    for (int i = 0; i < Block; i += 4) {
      const Four w = load4(work + i), y = dc.next(w - LATE4(last, w, 1));
      const Four v = (y - c * lows.next(all4(aLow) * y)) * g;
      last = w;
      g += all4(4 * dGain); c += all4(4 * dCut);
      store4(x + i, v);
      const Four a = abs4(v);
      store4(rise + i, a * all4(aUp));
      store4(fall + i, a * all4(aDown));
    }
    dcIn = last[3]; dcOut = dc.last(); low = lows.last();
  }

  // twice the rate: between the samples (a0), and the samples (a1, 7 late),
  // each with the lean, a share of the level (a rise is quicker than a fall,
  // so the larger of the two is the one to take). Then the curve, its mean
  // from each input to the next, less what it makes of the lean alone
  {
    const float keepUp = 1 - aUp, keepDown = 1 - aDown;
    float e = level;
    Four k = all4(knee) + all4(dKnee) * Ramp, before = all4(u1), rootBefore = all4(s1);
    for (int i = 0; i < Block; i += 4) {
      Four b;
      for (int j = 0; j < 4; j++) {
        e = larger(rise[i + j] + keepUp * e, fall[i + j] + keepDown * e);
        b[j] = e;
      }
      b *= all4(DRIVE_LEAN);
      const Four k2 = k * k;
      k += all4(4 * dKnee);
      const Four a0 = all4(2) * halfBand(x + i) + b, a1 = load4(x + i - 7) + b;
      const Four v0 = all4(1) + k2 * a0 * a0, v1 = all4(1) + k2 * a1 * a1;
      const Four r0 = v0 * rsqrt4(v0), r1 = v1 * rsqrt4(v1);
      const Four o = b * rsqrt4(all4(1) + k2 * b * b);
      store4(at0 + Late + i, (a0 + LATE4(before, a1, 1)) * recip4(r0 + LATE4(rootBefore, r1, 1)) - o);
      store4(at1 + Late + i, (a1 + a0) * recip4(r1 + r0) - o);
      before = a1; rootBefore = r1;
    }
    level = e < 1e-15f ? 0 : e; u1 = before[3]; s1 = rootBefore[3];
  }

  // back to the rate, the highs eased (as the bend comes in), the level made
  // up; and faded with the sound as it was
  {
    OnePole highs(1 - aHigh, high);
    Four o = all4(out) + all4(dOut) * Ramp, k = all4(knee) + all4(dKnee) * Ramp;
    const float dm = on ? 1.0f / DRIVE_FADE : -1.0f / DRIVE_FADE;
    const bool steady = on && mix >= 1;
    for (int i = 0; i < Block; i += 4) {
      const Four y = halfBand(at1 + Late + i) + all4(0.5f) * load4(at0 + Late + i - 7);
      const Four h = highs.next(all4(aHigh) * y), v = (y + k * (h - y)) * o;
      o += all4(4 * dOut); k += all4(4 * dKnee);
      if (steady)
        store4(work + i, v);
      else
        for (int j = 0; j < 4; j++) {
          mix += dm;
          mix = mix < 0 ? 0 : mix > 1 ? 1 : mix;
          work[i + j] += mix * (v[j] - work[i + j]);
        }
    }
    high = highs.last();
  }

  memcpy(in, in + Block, Late * sizeof in[0]);
  memcpy(at0, at0 + Block, Late * sizeof at0[0]);
  memcpy(at1, at1 + Block, Late * sizeof at1[0]);
}

} // namespace overdrive

using overdrive::COverdrive;

#undef DRIVE_MAX
#undef DRIVE_BEND
#undef DRIVE_LEAN
#undef DRIVE_LOW
#undef DRIVE_FADE
#undef DRIVE_STEP
#undef LATE4

#endif
