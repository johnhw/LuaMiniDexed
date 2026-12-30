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
#include <initializer_list>
#include "arctan.h"
#include "tgfilter.h"

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

const float dc = 1e-18;


typedef double TwoDoubles __attribute__((vector_size(16)));
static inline double wide(float x) { return x; }
static inline float narrow(double x) { return (float) x; }
static inline TwoDoubles wide(Two x) { return __builtin_convertvector(x, TwoDoubles); }
static inline Two narrow(TwoDoubles x) { return __builtin_convertvector(x, Two); }

template <class V>
inline static V tptpc(V& state, V inp, float cutoff, float one_cutoff) {
  V v = (inp - state) * cutoff / one_cutoff;    // (1 + cutoff)
  V res = v + state;
  state = res + v;
  return res;
}

//static float linsc(float param,const float min,const float max) {
//    return (param) * (max - min) + min;
//}

static float logsc(float param, const float min, const float max, const float rolloff = 19.0f) {
  return ((expf(param * logf(rolloff + 1)) - 1.0f) / (rolloff)) * (max - min) + min;
}

PluginFx::PluginFx() {
  Cutoff = 1.0;
  Reso = 0.0;
  Gain = 1.0;
  aGain = 1.0;
  Mode = 0;
}

void PluginFx::init(float sr) {
  mm = 0;
  s1 = s2 = s3 = s4 = c = d = 0;
  R24 = 0;

  mmch = (int)(mm * 3);
  mmt = mm * 3 - mmch;

  sampleRate = sr;
  sampleRateInv = 1 / sampleRate;
  float rcrate = sqrtf((44000 / sampleRate));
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

inline float PluginFx::NR(float sample, float g) {
  float y = ((sample - R * s1 * 2 - g * s1  - s2) / (1 + g * (2 * R + g))) + dc;
  return y;
}

// What comes before the classic filter: the DC filter and the gain. False: that is all, the filter
// is not wanted (a nonlinear mode's is, or it is open)
inline bool PluginFx::before(float *work, uint16_t sampleSize) {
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
    return false;

  // don't apply the LPF if the cutoff is to maximum
  if ( Cutoff == 1.0 )
    return false;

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

  return true;
}

// THIS IS MY FAVORITE 4POLE OBXd filter: a block of one side, or of two. Nearly every step
// waits for the one before, so one side leaves the processor half idle: the second is
// nearly free. (MiniDexed: the state is held here meanwhile, as in before. The multimode
// mix, mm, was never set: the fourth pole's output is the filter's)
template <class V, class Get, class Put>
inline void PluginFx::classic(const Classic &p, V (&s)[6], uint16_t sampleSize, const Get &get, const Put &put) {
  V s1 = s[0], s2 = s[1], s3 = s[2], s4 = s[3], low = s[4], high = s[5];
  for (uint16_t i = 0; i < sampleSize; i++) {
    V x = get(i);
    x = narrow(wide(x) - 0.45 * wide(tptpc(low, x, p.low, p.one_low)));
    x = tptpc(high, x, p.bright, p.one_bright);

    // the feedback, solved
    V S = (p.lpc * (p.lpc * (p.lpc * s1 + s2) + s3) + s4) * p.ml;
    V y0 = narrow(wide((x - p.R24 * S) / p.one_G) + 1e-8);

    //first low pass in cascade
    V v = (y0 - s1) * p.lpc;
    V y1 = v + s1;
    s1 = y1 + v;

    //damping
    s1 = arctan(s1 * p.damp) * p.damp_inv;
    V y2 = tptpc(s2, y1, p.g, p.one_g);
    V y3 = tptpc(s3, y2, p.g, p.one_g);
    V y4 = tptpc(s4, y3, p.g, p.one_g);

    //half volume comp
    put(i, narrow(wide(y4) * p.level));
  }
  s[0] = s1; s[1] = s2; s[2] = s3; s[3] = s4; s[4] = low; s[5] = high;
}

// What the classic filter needs, the same for the whole block
inline PluginFx::Classic PluginFx::coefficients(void) const {
  Classic p;
  // maybe smooth this value
  p.g = rCutoff;
  p.one_g = 1 + p.g;
  p.lpc = p.g / (1 + p.g);
  p.ml = 1 / (1 + p.g);
  p.R24 = R24;
  p.one_G = 1 + R24 * (p.lpc * p.lpc * p.lpc * p.lpc);
  p.low = (15 * sampleRateInv) * M_PI;
  p.one_low = 1 + p.low;
  p.bright = bright;
  p.one_bright = 1 + bright;
  p.damp = rcor24;
  p.damp_inv = rcor24Inv;
  p.level = 1 + R24 * 0.45;
  return p;
}

void PluginFx::process(float *work, uint16_t sampleSize) {
  if (!before(work, sampleSize))
    return;
  float s[6] = { s1, s2, s3, s4, c, d };
  classic(coefficients(), s, sampleSize, [=] (int i) { return work[i]; }, [=] (int i, float y) { work[i] = y; });
  s1 = s[0]; s2 = s[1]; s3 = s[2]; s4 = s[3]; c = s[4]; d = s[5];
}

// (a sound long gone)
static inline float gone(float x) { return fabsf(x) < 1e-15f ? 0 : x; }

void PluginFx::processTwo(PluginFx &l, PluginFx &r, float *left, float *right, uint16_t sampleSize) {
  const bool on = l.before(left, sampleSize);
  const bool same = r.before(right, sampleSize);
  for (PluginFx *f : { &l, &r }) {
    f->dc_od = gone(f->dc_od);
    f->c = gone(f->c);
    f->d = gone(f->d);
  }
  if (!on || !same)
    return;
  Two s[6] = { { l.s1, r.s1 }, { l.s2, r.s2 }, { l.s3, r.s3 }, { l.s4, r.s4 }, { l.c, r.c }, { l.d, r.d } };
  classic(l.coefficients(), s, sampleSize, [=] (int i) { return (Two) { left[i], right[i] }; },
          [=] (int i, Two y) { left[i] = y[0]; right[i] = y[1]; });
  for (int k = 0; k < 2; k++) {
    PluginFx &f = k ? r : l;
    f.s1 = s[0][k]; f.s2 = s[1][k]; f.s3 = s[2][k]; f.s4 = s[3][k]; f.c = s[4][k]; f.d = s[5][k];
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

void PluginFxNL::init(float sr) {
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

static inline float root(float x) { return sqrtf(x); }
static inline float size(float x) { return fabsf(x); }
#if defined(__aarch64__) && defined(__ARM_NEON)
static inline Two root(Two x) { return (Two) vsqrt_f32((float32x2_t) x); }
static inline Two size(Two x) { return (Two) vabs_f32((float32x2_t) x); }
#else
static inline Two root(Two x) { return (Two) { sqrtf(x[0]), sqrtf(x[1]) }; }
static inline Two size(Two x) { return (Two) { fabsf(x[0]), fabsf(x[1]) }; }
#endif

// A sample of the SVF; V: float, or Two. Linear: alpha is 0. The root is then A, exactly
// (of a square, rounded, it gives the number back), and is what the rest waits for longest
template <bool Linear, class V>
static inline V svf(V x, V &s1, V &s2, float g, float k, float alpha, uint8_t out) {
  float A = 1 + g * (g + k);
  V B = s1 + g * (x - s2);
  float C = g * alpha;
  V bp;
  if (Linear)
    bp = 2.0f * B / (A + A);
  else
    bp = 2.0f * B / (A + root(A * A + 4 * C * size(B)));
  V lp = s2 + g * bp;
  s1 = 2.0f * bp - s1;
  s2 = 2.0f * lp - s2;
  switch (out) {
    case 0: return lp;
    case 1: return bp;
    case 2: return x - lp - k * bp - alpha * bp * size(bp);
    default: return x - k * bp - alpha * bp * size(bp);   // lp + hp
  }
}

// And of the ladder, its state s[0] to s[3]. Linear: D is 0 (its root then waits for no sample)
template <bool Linear, class V>
static inline V ladder(V x, V (&s)[4], float G, float k, float D, int tap) {
  float G2 = G * G;
  V S = (1 - G) * (s[3] + G * (s[2] + G * (s[1] + G * s[0])));
  V b = x - k * S;
  float c = k * G2 * G2;
#if defined(__aarch64__)
  if (Linear && sizeof(V) > sizeof c)   // (rounded here, as with a drive: GCC would fuse it into the sums below)
    __asm__ ("" : "+w" (c));
#endif
  V a = Linear ? V {} : D * size(b);
  V e = a - c;
  V u = 2.0f * b / (1.0f + a + c + root(e * e + 2.0f * (a + c) + 1.0f));
  V v, y1, y2, y3, y4;
  v = G * (u - s[0]); y1 = s[0] + v; s[0] = y1 + v;
  v = G * (y1 - s[1]); y2 = s[1] + v; s[1] = y2 + v;
  v = G * (y2 - s[2]); y3 = s[2] + v; s[2] = y3 + v;
  v = G * (y3 - s[3]); y4 = s[3] + v; s[3] = y4 + v;
  V y = tap == 4 ? y4 : tap == 3 ? y3 : tap == 2 ? y2 : y1;
  // the bass lost to the resonance (1 / (1 + k)) made up in part, and
  // some of the level lost to the drive
  return y * (1 + 0.5f * k) * (1 + NL_SSL_MAKEUP * D);
}

// A block of one side, or of two; the coefficients move over it. (s: the caller's own, not a member)
template <bool Linear, class V, class Get, class Put>
inline __attribute__ ((always_inline)) void PluginFxNL::block(bool isSVF, V (&s)[4], uint16_t sampleSize, const Get &get, const Put &put) const {
  float inv = 1.0f / sampleSize;
  float g = nG, k = nK, a = nD;                 // (the ladder's G, k and D)
  float dg = (tG - g) * inv, dk = (tK - k) * inv, da = (tD - a) * inv;
  uint8_t out = Output;
  int tap = Poles < 1 ? 1 : Poles > 4 ? 4 : Poles;
  if (isSVF)
    for (uint16_t i = 0; i < sampleSize; i++) {
      g += dg; k += dk; a += da;
      put(i, svf<Linear>(get(i), s[0], s[1], g, k, a, out));
    }
  else
    for (uint16_t i = 0; i < sampleSize; i++) {
      g += dg; k += dk; a += da;
      put(i, ladder<Linear>(get(i), s, g, k, a, tap));
    }
}

void PluginFxNL::process(const PluginFx &fx, float *work, uint16_t sampleSize) {
  start(fx);
  float s[4] = { ns[0], ns[1], ns[2], ns[3] };
  auto get = [=] (int i) { return work[i]; };
  auto put = [=] (int i, float y) { work[i] = y; };
  if (nD == 0 && tD == 0)
    block<true>(fx.Mode == 1, s, sampleSize, get, put);
  else
    block<false>(fx.Mode == 1, s, sampleSize, get, put);
  for (int n = 0; n < 4; n++)
    ns[n] = s[n];
  nG = tG; nK = tK; nD = tD;
}

void PluginFxNL::processTwo(PluginFxNL &l, PluginFxNL &r, const PluginFx &fx, float *left, float *right,
                            uint16_t sampleSize) {
  l.start(fx);
  r.start(fx);
  Two s[4];
  for (int n = 0; n < 4; n++)
    s[n] = (Two) { l.ns[n], r.ns[n] };
  auto get = [=] (int i) { return (Two) { left[i], right[i] }; };
  auto put = [=] (int i, Two y) { left[i] = y[0]; right[i] = y[1]; };
  if (l.nD == 0 && l.tD == 0)
    l.block<true>(fx.Mode == 1, s, sampleSize, get, put);
  else
    l.block<false>(fx.Mode == 1, s, sampleSize, get, put);
  for (int n = 0; n < 4; n++) {
    l.ns[n] = gone(s[n][0]);
    r.ns[n] = gone(s[n][1]);
  }
  l.nG = r.nG = l.tG; l.nK = r.nK = l.tK; l.nD = r.nD = l.tD;
}

float PluginFx::getGain(void)
{
  return (Gain);
}
