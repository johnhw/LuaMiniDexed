/**

   Copyright (c) 2013-2014 Pascal Gauthier.
   Copyright (c) 2013-2014 Filatov Vadim.

   Filter taken from the Obxd project :
     https://github.com/2DaT/Obxd

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 3 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software Foundation,
   Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301  USA

*/

#define _USE_MATH_DEFINES
#include <math.h>
#include <string.h>
#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif
#include "PluginFx.h"
#include "synth.h"

const float dc = 1e-18;


inline static float tptpc(float& state, float inp, float cutoff) {
  float v = (inp - state) * cutoff / (1 + cutoff);
  float res = v + state;
  state = res + v;
  return res;
}

inline static float tptlpupw(float & state , float inp , float cutoff , float srInv) {
  cutoff = (cutoff * srInv) * M_PI;
  float v = (inp - state) * cutoff / (1 + cutoff);
  float res = v + state;
  state = res + v;
  return res;
}

//static float linsc(float param,const float min,const float max) {
//    return (param) * (max - min) + min;
//}

static float logsc(float param, const float min, const float max, const float rolloff = 19.0f) {
  return ((EXP_FUNC(param * LOG_FUNC(rolloff + 1)) - 1.0f) / (rolloff)) * (max - min) + min;
}

PluginFx::PluginFx() {
  Cutoff = 1.0;
  Reso = 0.0;
  Gain = 1.0;
  aGain = 1.0;
  Mode = 0;
}

void PluginFx::init(FRAC_NUM sr) {
  mm = 0;
  s1 = s2 = s3 = s4 = c = d = 0;
  R24 = 0;

  mmch = (int)(mm * 3);
  mmt = mm * 3 - mmch;

  sampleRate = sr;
  sampleRateInv = 1 / sampleRate;
#if defined(ARM_SQRT_FUNC)
  float rcrate; ARM_SQRT_FUNC(44000 / sampleRate, &rcrate);
#else
  float rcrate = SQRT_FUNC((44000 / sampleRate));
#endif
  rcor24 = (970.0 / 44000) * rcrate;
  rcor24Inv = 1 / rcor24;

  bright = tanf((sampleRate * 0.5f - 10) * M_PI * sampleRateInv);

  R = 1;
  rcor = (480.0 / 44000) * rcrate;
  rcorInv = 1 / rcor;
  bandPassSw = false;

  pCutoff = -1;
  pReso = -1;

  dc_r = 1.0 - (126.0 / sr);
  dc_id = 0;
  dc_od = 0;
}

inline float PluginFx::NR24(float sample, float g, float lpc) {
  float ml = 1 / (1 + g);
  float S = (lpc * (lpc * (lpc * s1 + s2) + s3) + s4) * ml;
  float G = lpc * lpc * lpc * lpc;
  float y = (sample - R24 * S) / (1 + R24 * G);
  return y + 1e-8;
};

inline float PluginFx::NR(float sample, float g) {
  float y = ((sample - R * s1 * 2 - g * s1  - s2) / (1 + g * (2 * R + g))) + dc;
  return y;
}

void PluginFx::process(float *work, uint16_t sampleSize) {
  // very basic DC filter
  // (MiniDexed: its state held here meanwhile: written back at each sample,
  // as the compiler must with a member, it took twice the time)
  const float r = dc_r;
  float in = dc_id, out = dc_od;
  for (int i = 0; i < sampleSize; i++) {
    const float x = work[i];
    out = x - in + r * out;
    work[i] = out;
    in = x;
  }
  dc_id = in;
  dc_od = out;

  // MiniDexed: the gain goes to a new one in a line, 5 ms from nothing to
  // full. (By a 254th at each zero crossing it took a low note seconds, and
  // while the TG was silent it stood still, until the next note)
  if (Gain != aGain)
  {
    const float to = Gain, step = 200.0f * sampleRateInv;
    float g = aGain;
    for (uint16_t i = 0; i < sampleSize; i++ )
    {
      const float left = to - g;
      g = left > step ? g + step : left < -step ? g - step : to;
      work[i] *= g;
    }
    aGain = g;
  }
  else
  {
    if (aGain == 0.0)
    {
      for (uint16_t i = 0; i < sampleSize; i++ )
        work[i] = 0.0;
    }
    else if ( aGain != 1.0)
    {
      for (uint16_t i = 0; i < sampleSize; i++ )
        work[i] *= aGain;
    }
  }

  // MiniDexed: a nonlinear mode's filter is PluginFxNL's
  if (Mode != 0)
    return;

  // don't apply the LPF if the cutoff is to maximum
  if ( Cutoff == 1.0 )
    return;

  if ( Cutoff != pCutoff || Reso != pReso ) {
    rReso = (0.991 - logsc(1 - Reso, 0, 0.991));
    R24 = 3.5 * rReso;

    float cutoffNorm = logsc(Cutoff, 60, 19000);
    // MiniDexed: held below Nyquist, as PluginFxNL's (past it tan is
    // negative, and the filter blew up: below a 38 kHz sample rate)
    if (cutoffNorm > 0.45f * sampleRate)
      cutoffNorm = 0.45f * sampleRate;
    rCutoff = (float)tanf(cutoffNorm * sampleRateInv * M_PI);

    pCutoff = Cutoff;
    pReso = Reso;

    R = 1 - rReso;
  }

  // THIS IS MY FAVORITE 4POLE OBXd filter

  // maybe smooth this value
  float g = rCutoff;
  float lpc = g / (1 + g);

  for (uint16_t i = 0; i < sampleSize; i++ ) {
    float s = work[i];
    s = s - 0.45 * tptlpupw(c, s, 15, sampleRateInv);
    s = tptpc(d, s, bright);

    float y0 = NR24(s, g, lpc);

    //first low pass in cascade
    float v = (y0 - s1) * lpc;
    float res = v + s1;
    s1 = res + v;

    //damping
    s1 = atanf(s1 * rcor24) * rcor24Inv;
    float y1 = res;
    float y2 = tptpc(s2, y1, g);
    float y3 = tptpc(s3, y2, g);
    float y4 = tptpc(s4, y3, g);
    float mc = 0.0;

    switch (mmch) {
      case 0:
        mc = ((1 - mmt) * y4 + (mmt) * y3);
        break;
      case 1:
        mc = ((1 - mmt) * y3 + (mmt) * y2);
        break;
      case 2:
        mc = ((1 - mmt) * y2 + (mmt) * y1);
        break;
      case 3:
        mc = y1;
        break;
    }

    //half volume comp
    work[i] = mc * (1 + R24 * 0.45);
  }
}

/*

  // THIS IS THE 2POLE FILTER

  for(int i=0; i < sampleSize; i++ ) {
  float s = work[i];
  s = s - 0.45*tptlpupw(c,s,15,sampleRateInv);
  s = tptpc(d,s,bright);

  //float v = ((sample- R * s1*2 - g2*s1 - s2)/(1+ R*g1*2 + g1*g2));
  float v = NR(s,g);
  float y1 = v*g + s1;
  //damping
  s1 = atanf(s1 * rcor) * rcorInv;

  float y2 = y1*g + s2;
  s2 = y2 + y1*g;

  float mc;
  if(!bandPassSw)
  mc = (1-mm)*y2 + (mm)*v;
  else
  {

  mc =2 * ( mm < 0.5 ?
  ((0.5 - mm) * y2 + (mm) * y1):
  ((1-mm) * y1 + (mm-0.5) * v)
  );
  }

  work[i] = mc;
  }

*/

/*
  MiniDexed: the nonlinear modes. Both are TPT (trapezoidal) filters whose
  zero-delay feedback is solved in closed form: one square root and one
  division a sample, no other transcendental function. Cutoff and resonance
  are mapped as the classic filter's (60 Hz to 19 kHz, held below Nyquist;
  the same curve of resonance, on past self-oscillation at the top), so a
  TG sounds alike in each mode. The coefficients move linearly over a block
  from the last block's to the new (a cutoff moved by a curve glides), and
  the state is cleared at a change of mode.
*/

#define NL_FLOOR 2.0f           // the least drive past m = 0.9, a step of m
#define NL_SVF_DRIVE 2.0f       // the SVF's alpha at drive 1
#define NL_SSL_DRIVE 4.0f       // the ladder's saturation (D) at drive 1
#define NL_SSL_MAKEUP 0.75f     // the ladder's gain for its drive, a step of D

PluginFxNL::PluginFxNL() {
  Drive = 0;
  Output = 0;
  Poles = 4;
  Want = 0;
  sampleRate = 44100;
  sampleRateInv = 1 / sampleRate;
  reset();
}

void PluginFxNL::init(FRAC_NUM sr) {
  sampleRate = sr;
  sampleRateInv = 1 / sampleRate;
  reset();
}

// The coefficients wanted, at a change of a setting (once a block at most)
void PluginFxNL::targets(const PluginFx &fx) {
  // the resonance m: the classic filter's curve (its feedback / 4) up to
  // 0.85, then on to 1.1, past self-oscillation (1) in the top few steps
  float rReso = 0.991f - logsc(1 - fx.Reso, 0, 0.991f);    // 0 to 0.991
  float t = fx.Reso > 0.85f ? (fx.Reso - 0.85f) * (1 / 0.15f) : 0;
  float m = (3.5f * (rReso / 0.991f) + 0.9f * t * t) * 0.25f;
  float fc = logsc(fx.Cutoff, 60, 19000);
  if (fc > 0.45f * sampleRate)
    fc = 0.45f * sampleRate;
  float g = tanf(fc * sampleRateInv * (float) M_PI);
  float d = Drive < 0 ? 0 : Drive > 1 ? 1 : Drive;
  if (fx.Mode == 1) {
    // SVF: k the damping, 2 (none) to -0.2; alpha its growth with the level
    tG = g;
    tK = 2 - 2 * m;
    tD = NL_SVF_DRIVE * d * d;
  } else {
    // ladder: k the feedback, 0 to 4.4 (self-oscillates above 4); D the
    // saturator's, v / (1 + D |v|)
    tG = g / (1 + g);
    tK = 4 * m;
    tD = NL_SSL_DRIVE * d * d;
  }
  // near and past self-oscillation, a least drive that holds the level
  float least = m > 0.9f ? NL_FLOOR * (m - 0.9f) : 0;
  if (tD < least)
    tD = least;
  nCutoff = fx.Cutoff;
  nReso = fx.Reso;
  nDrive = Drive;
}

// At the start of a block: a new mode cleared, the settings' changes taken
void PluginFxNL::start(const PluginFx &fx) {
  if (nMode != fx.Mode) {
    nMode = fx.Mode;
    ns[0] = ns[1] = ns[2] = ns[3] = 0;
    targets(fx);
    nG = tG; nK = tK; nD = tD;
  } else if (fx.Cutoff != nCutoff || fx.Reso != nReso || Drive != nDrive)
    targets(fx);
}

void PluginFxNL::process(const PluginFx &fx, float *work, uint16_t sampleSize) {
  start(fx);
  if (fx.Mode == 1)
    processSVF(work, sampleSize);
  else
    processSSL(work, sampleSize);
  nG = tG; nK = tK; nD = tD;
}

void PluginFxNL::processSVF(float *work, uint16_t sampleSize) {
  float inv = 1.0f / sampleSize;
  float g = nG, k = nK, alpha = nD;
  float dg = (tG - g) * inv, dk = (tK - k) * inv, da = (tD - alpha) * inv;
  float s1 = ns[0], s2 = ns[1];
  uint8_t out = Output;
  for (uint16_t i = 0; i < sampleSize; i++) {
    g += dg; k += dk; alpha += da;
    float x = work[i];
    float A = 1 + g * (g + k);
    float B = s1 + g * (x - s2);
    float C = g * alpha;
    float bp = 2 * B / (A + sqrtf(A * A + 4 * C * fabsf(B)));
    float lp = s2 + g * bp;
    s1 = 2 * bp - s1;
    s2 = 2 * lp - s2;
    float y;
    switch (out) {
      case 0: y = lp; break;
      case 1: y = bp; break;
      case 2: y = x - lp - k * bp - alpha * bp * fabsf(bp); break;
      default: y = x - k * bp - alpha * bp * fabsf(bp); break;   // lp + hp
    }
    work[i] = y;
  }
  ns[0] = s1; ns[1] = s2;
}

void PluginFxNL::processSSL(float *work, uint16_t sampleSize) {
  float inv = 1.0f / sampleSize;
  float G = nG, k = nK, D = nD;
  float dG = (tG - G) * inv, dk = (tK - k) * inv, dD = (tD - D) * inv;
  float s0 = ns[0], s1 = ns[1], s2 = ns[2], s3 = ns[3];
  int tap = Poles < 1 ? 1 : Poles > 4 ? 4 : Poles;
  for (uint16_t i = 0; i < sampleSize; i++) {
    G += dG; k += dk; D += dD;
    float G2 = G * G;
    float S = (1 - G) * (s3 + G * (s2 + G * (s1 + G * s0)));
    float b = work[i] - k * S;
    float c = k * G2 * G2;
    float a = D * fabsf(b);
    float e = a - c;
    float u = 2 * b / (1 + a + c + sqrtf(e * e + 2 * (a + c) + 1));
    float v, y1, y2, y3, y4;
    v = G * (u - s0); y1 = s0 + v; s0 = y1 + v;
    v = G * (y1 - s1); y2 = s1 + v; s1 = y2 + v;
    v = G * (y2 - s2); y3 = s2 + v; s2 = y3 + v;
    v = G * (y3 - s3); y4 = s3 + v; s3 = y4 + v;
    float y = tap == 4 ? y4 : tap == 3 ? y3 : tap == 2 ? y2 : y1;
    // the bass lost to the resonance (1 / (1 + k)) made up in part, and
    // some of the level lost to the drive
    work[i] = y * (1 + 0.5f * k) * (1 + NL_SSL_MAKEUP * D);
  }
  ns[0] = s0; ns[1] = s1; ns[2] = s2; ns[3] = s3;
}

float PluginFx::getGain(void)
{
  return (Gain);
}

/*
  MiniDexed: the overdrive (PluginFx.h). The curve's mean from one sample's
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

PluginFxDrive::PluginFxDrive() {
  Want = 0;
  init(44100);
}

void PluginFxDrive::init(FRAC_NUM sr) {
  sampleRate = sr;
  dcR = 1 - 2 * (float) M_PI * 15 / sampleRate;
  aLow = 1 - expf(-2 * (float) M_PI * 120 / sampleRate);
  aUp = 1 - expf(-1 / (0.003f * sampleRate));
  aDown = 1 - expf(-1 / (0.06f * sampleRate));
  mix = 0;
  set(0);
  clear();
}

void PluginFxDrive::clear(void) {
  dcIn = dcOut = low = high = level = u1 = 0;
  s1 = 1;
  memset(in, 0, sizeof in);
  memset(at0, 0, sizeof at0);
  memset(at1, 0, sizeof at1);
}

void PluginFxDrive::set(float to) {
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

void PluginFxDrive::process(float *work, uint16_t sampleSize) {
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
void PluginFxDrive::block(float *work, float to, bool on) {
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

/*
  MiniDexed: the way down (PluginFx.h). The sections' coefficients, those of
  the two chains in turn: elliptic half-band filters by Valenzuela and
  Constantinides's method, as Laurent de Soras's HIIR designs them. The last
  halving's transition is from 20 to 28 kHz (at 48), so 24-28 kHz folds onto
  20-24; before it, only what would fold onto 0-20 kHz matters.
*/
static const float Halve1[7] = { 0.033397508f, 0.126292939f, 0.260582948f, 0.415885886f, 0.577350269f, 0.739707378f, 0.908403154f };  // -112 dB
static const float Halve2[3] = { 0.063787837f, 0.266780962f, 0.668548793f };  // -102 dB
static const float Halve4[2] = { 0.110301210f, 0.536772124f };  // -102 dB
static const float Halve8[2] = { 0.106725608f, 0.530058306f };  // -133 dB
static const float Halve16[1] = { 0.333891961f };  // -95 dB

void PluginFxDown::clear(void) {
  memset(stage, 0, sizeof stage);
}

// 2n samples of work into its first n. A section's last output is the next
// one's last input, so each chain needs one state more than it has sections.
template <int N>
void PluginFxDown::halve(const float (&c)[N], Stage &s, float *work, int n) {
  float z[N + 2];
  memcpy(z, s.z, sizeof z);
  for (int i = 0; i < n; i++) {
    float at[2] = { work[2 * i + 1], work[2 * i] };
    for (int k = 0; k < N; k++) {
      const float x = at[k & 1];
      at[k & 1] = z[k] + c[k] * (x - z[k + 2]);
      z[k] = x;
    }
    z[N] = at[N & 1];
    z[N + 1] = at[~N & 1];
    work[i] = 0.5f * (at[0] + at[1]);
  }
  for (int k = 0; k < N + 2; k++)               // (a sound long gone)
    s.z[k] = fabsf(z[k]) < 1e-15f ? 0 : z[k];
}

void PluginFxDown::process(float *work, float *out, int n, int lg_over) {
  switch (lg_over) {
    case 5: halve(Halve16, stage[4], work, n * 16);  // fall through
    case 4: halve(Halve8, stage[3], work, n * 8);    // fall through
    case 3: halve(Halve4, stage[2], work, n * 4);    // fall through
    case 2: halve(Halve2, stage[1], work, n * 2);    // fall through
    case 1: halve(Halve1, stage[0], work, n);
  }
  memcpy(out, work, n * sizeof *out);
}
