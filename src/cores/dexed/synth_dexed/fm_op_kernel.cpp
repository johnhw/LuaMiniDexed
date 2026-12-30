/*
   Copyright 2012 Google Inc.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

        http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
*/

#include <math.h>
#include <cstdlib>
#include <stdint.h>
#include "synth.h"
#include "sin.h"
#include "fm_op_kernel.h"

#ifdef __ARM_NEON
#include <arm_neon.h>
extern "C"
void neon_fm_kernel(const int32_t *in, const int32_t *busin, int32_t *out, int32_t count,
  int32_t phase0, int32_t freq, int32_t gain1, int32_t dgain);

const int32_t __attribute__ ((aligned(16))) const_0_1_2_3_arg[4] = {0, 1, 2, 3};
const int32_t __attribute__ ((aligned(16))) mask23_arg = 0x7fffff;
const float __attribute__ ((aligned(16))) coeffs_arg[4] = {
        -0.01880853017455781, 0.25215252666796095, -1.2333439964934032, 1.0
};
const int32_t __attribute__ ((aligned(16))) zeros[_N_] = {0};


void neon_fm_kernel(const int32_t *in, const int32_t *busin, int32_t *out, int32_t count,
    int32_t phase0, int32_t freq_arg, int32_t gain1_arg, int32_t dgain_arg) {
  int32x4_t phase = vld1q_dup_s32(&phase0);
  int32x4_t freq = vld1q_dup_s32(&freq_arg);
  int32x4_t const_0_1_2_3 = vld1q_s32(const_0_1_2_3_arg);
  phase = vmlaq_s32(phase, freq, const_0_1_2_3);
  int32x4_t gain1 = vld1q_dup_s32(&gain1_arg);
  int32x4_t dgain = vld1q_dup_s32(&dgain_arg);
  gain1 = vmlaq_s32(gain1, dgain, const_0_1_2_3);
  int32x4_t mask23 = vld1q_dup_s32(&mask23_arg);
  float32x4_t coeffs = vld1q_f32(coeffs_arg);
  float32x4_t gainf = vcvtq_n_f32_s32(gain1, 24);
  int32x4_t freq4 = vshlq_n_s32(freq, 2);
  float32x4_t dgainf = vcvtq_n_f32_s32(dgain, 22);

  count -= 4;
  int32x4_t q15 = vmovq_n_s32(0x800000);
  int32x4_t q7 = vmovq_n_s32(0x400000);
  while (true) {
    int32x4_t phase4 = vaddq_s32(phase, freq4);
    int32x4_t phase8 = vaddq_s32(phase4, freq4);
    int32x4_t data1a = vld1q_s32(in);
    data1a = vaddq_s32(data1a, phase);
    int32x4_t data1b = vld1q_s32(in + 4);
    data1b = vaddq_s32(data1b, phase4);
    int32x4_t data1c = vld1q_s32(in + 8);
    data1c = vaddq_s32(data1c, phase8);
    phase = vaddq_s32(phase8, freq4);
    in += 12;
    int32x4_t data4a = (int32x4_t)vtstq_s32(data1a, q15);
    int32x4_t data4b = (int32x4_t)vtstq_s32(data1b, q15);
    int32x4_t data4c = (int32x4_t)vtstq_s32(data1c, q15);
    data1a = vandq_s32(data1a, mask23);
    data1b = vandq_s32(data1b, mask23);
    data1c = vandq_s32(data1c, mask23);
    data1a = vsubq_s32(data1a, q7);
    data1b = vsubq_s32(data1b, q7);
    data1c = vsubq_s32(data1c, q7);
    float32x4_t fdata1a = vcvtq_n_f32_s32(data1a, 22);
    float32x4_t fdata1b = vcvtq_n_f32_s32(data1b, 22);
    float32x4_t fdata1c = vcvtq_n_f32_s32(data1c, 22);
    fdata1a = vmulq_f32(fdata1a, fdata1a);
    fdata1b = vmulq_f32(fdata1b, fdata1b);
    fdata1c = vmulq_f32(fdata1c, fdata1c);
    float32x4_t fdata2a = vdupq_lane_f32(vget_low_f32(coeffs), 1);
    float32x4_t fdata2b = vdupq_lane_f32(vget_low_f32(coeffs), 1);
    float32x4_t fdata2c = vdupq_lane_f32(vget_low_f32(coeffs), 1);
    fdata2a = vmlaq_lane_f32(fdata2a, fdata1a, vget_low_f32(coeffs), 0);
    fdata2b = vmlaq_lane_f32(fdata2b, fdata1b, vget_low_f32(coeffs), 0);
    fdata2c = vmlaq_lane_f32(fdata2c, fdata1c, vget_low_f32(coeffs), 0);
    float32x4_t fdata3a = vdupq_lane_f32(vget_high_f32(coeffs), 0);
    float32x4_t fdata3b = vdupq_lane_f32(vget_high_f32(coeffs), 0);
    float32x4_t fdata3c = vdupq_lane_f32(vget_high_f32(coeffs), 0);
    fdata3a = vmlaq_f32(fdata3a, fdata1a, fdata2a);
    fdata3b = vmlaq_f32(fdata3b, fdata1b, fdata2b);
    fdata3c = vmlaq_f32(fdata3c, fdata1c, fdata2c);
    fdata2a = vdupq_lane_f32(vget_high_f32(coeffs), 1);
    fdata2b = vdupq_lane_f32(vget_high_f32(coeffs), 1);
    fdata2c = vdupq_lane_f32(vget_high_f32(coeffs), 1);
    fdata2a = vmlaq_f32(fdata2a, fdata1a, fdata3a);
    fdata2b = vmlaq_f32(fdata2b, fdata1b, fdata3b);
    fdata2c = vmlaq_f32(fdata2c, fdata1c, fdata3c);
    fdata3a = vaddq_f32(gainf, dgainf);
    fdata3b = vaddq_f32(fdata3a, dgainf);
    fdata2a = vmulq_f32(fdata2a, gainf);
    fdata2b = vmulq_f32(fdata2b, fdata3a);
    fdata2c = vmulq_f32(fdata2c, fdata3b);
    gainf = vaddq_f32(fdata3b, dgainf);
    int32x4_t data3a = vcvtq_n_s32_f32(fdata2a, 24);
    int32x4_t data3b = vcvtq_n_s32_f32(fdata2b, 24);
    int32x4_t data3c = vcvtq_n_s32_f32(fdata2c, 24);
    data1a = vld1q_s32(busin);
    data1b = vld1q_s32(busin + 4);
    data1c = vld1q_s32(busin + 8);
    busin += 12;
    data3a = veorq_s32(data3a, data4a);
    data3b = veorq_s32(data3b, data4b);
    data3c = veorq_s32(data3c, data4c);
    data3a = vaddq_s32(data3a, data1a);
    data3b = vaddq_s32(data3b, data1b);
    data3c = vaddq_s32(data3c, data1c);
    vst1q_s32(out, data3a);
    vst1q_s32(out + 4, data3b);
    vst1q_s32(out + 8, data3c);
    out += 12;
    count -= 12;
    if (count <= 0) {
      if (count == 0) {
        // finish last chunk of 4
        data1a = vld1q_s32(in);
        data1a = vaddq_s32(data1a, phase);
        data4a = (int32x4_t)vtstq_s32(data1a, q15);
        data1a = vandq_s32(data1a, mask23);
        data1a = vsubq_s32(data1a, q7);
        fdata1a = vcvtq_n_f32_s32(data1a, 22);
        fdata1a = vmulq_f32(fdata1a, fdata1a);
        fdata2a = vdupq_lane_f32(vget_low_f32(coeffs), 1);
        fdata2a = vmlaq_lane_f32(fdata2a, fdata1a, vget_low_f32(coeffs), 0);
        fdata3a = vdupq_lane_f32(vget_high_f32(coeffs), 0);
        fdata3a = vmlaq_f32(fdata3a, fdata1a, fdata2a);
        fdata2a = vdupq_lane_f32(vget_high_f32(coeffs), 1);
        fdata2a = vmlaq_f32(fdata2a, fdata1a, fdata3a);
        fdata2a = vmulq_f32(fdata2a, gainf);
        data3a = vcvtq_n_s32_f32(fdata2a, 24);
        data1a = vld1q_s32(busin);
        data3a = veorq_s32(data3a, data4a);
        data3a = vaddq_s32(data3a, data1a);
        vst1q_s32(out, data3a);
      }
      break;
    }
  }
}

// MiniDexed: N vectors side by side, each operation done for all of them before
// the next. A vector's operations each wait for the last (3 to 7 cycles), and a
// Pi 4's core looks only some eight float operations ahead: written a vector
// after another, the kernels below took twice the time.
enum { SideBySide = sizeof(void *) == 8 ? 4 : 2 };    // (N: as the registers allow)
template <int N> struct Floats { float32x4_t v[N]; };
template <int N> struct Ints { int32x4_t v[N]; };
#define BY_N(type, name, args, one) \
  template <int N> static inline __attribute__ ((always_inline)) type<N> name args { \
    type<N> r; \
    for (int k = 0; k < N; k++) r.v[k] = one; \
    return r; \
  }
BY_N(Floats, operator*, (const Floats<N> &a, const Floats<N> &b), vmulq_f32(a.v[k], b.v[k]))
BY_N(Floats, operator*, (const Floats<N> &a, float32x4_t b), vmulq_f32(a.v[k], b))
// a + b * c and a - b * c, the product rounded and then the sum (a sum and a product as
// operators the compiler would fuse, and the samples be others)
BY_N(Floats, plus, (float32x4_t a, const Floats<N> &b, const Floats<N> &c), vmlaq_f32(a, b.v[k], c.v[k]))
BY_N(Floats, plus, (float32x4_t a, const Floats<N> &b, float32x4_t c), vmlaq_f32(a, b.v[k], c))
BY_N(Floats, minus, (const Floats<N> &a, const Floats<N> &b, const Floats<N> &c), vmlsq_f32(a.v[k], b.v[k], c.v[k]))
BY_N(Ints, operator+, (const Ints<N> &a, const Ints<N> &b), vaddq_s32(a.v[k], b.v[k]))
BY_N(Ints, operator-, (const Ints<N> &a, const Ints<N> &b), vsubq_s32(a.v[k], b.v[k]))
BY_N(Ints, operator^, (const Ints<N> &a, const Ints<N> &b), veorq_s32(a.v[k], b.v[k]))
BY_N(Ints, but, (const Ints<N> &a, const Ints<N> &b), vbicq_s32(a.v[k], b.v[k]))
BY_N(Ints, twice, (const Ints<N> &a), vshlq_n_s32(a.v[k], 1))
BY_N(Ints, has, (const Ints<N> &a, int32x4_t bits), (int32x4_t) vtstq_s32(a.v[k], bits))
BY_N(Ints, load, (const int32_t *p), vld1q_s32(p + 4 * k))
BY_N(Floats, load_f, (const float *p), vld1q_f32(p + 4 * k))
BY_N(Floats, all_f, (float a), vdupq_n_f32(a))
BY_N(Ints, to_q24, (const Floats<N> &a), vcvtq_n_s32_f32(a.v[k], 24))
// a, with the sign changed where the ones are
BY_N(Floats, flip, (const Floats<N> &a, const Ints<N> &ones), vreinterpretq_f32_s32(veorq_s32(vreinterpretq_s32_f32(a.v[k]),
     vandq_s32(ones.v[k], vdupq_n_s32((int32_t) 0x80000000)))))
// a phase's distance from the peak of its half cycle, -1..1. Its low 23 bits
// are a float's fraction, with the exponent of 2..4: less 3, exactly
BY_N(Floats, from_peak, (const Ints<N> &p), vsubq_f32(vreinterpretq_f32_s32(vbslq_s32(vdupq_n_u32(0x7fffff), p.v[k],
     vdupq_n_s32(0x40000000))), vdupq_n_f32(3.0f)))
#undef BY_N
template <int N> static inline __attribute__ ((always_inline)) void store(int32_t *p, const Ints<N> &a) {
  for (int k = 0; k < N; k++)
    vst1q_s32(p + 4 * k, a.v[k]);
}

// The sine's size (its sign is the half cycle's), x2 the square of from_peak:
// neon_fm_kernel's polynomial, each product and sum rounded
template <int N> static inline __attribute__ ((always_inline)) Floats<N> sine_size(const Floats<N> &x2) {
  const Floats<N> y = plus(vdupq_n_f32(coeffs_arg[1]), x2, vdupq_n_f32(coeffs_arg[0]));
  return plus(vdupq_n_f32(coeffs_arg[3]), x2, plus(vdupq_n_f32(coeffs_arg[2]), x2, y));
}

// What moves on a step a sample, N vectors at a time: a phase
template <int N> struct Phases {
  int32x4_t p, step;
  Phases(int32_t from, int32_t a_sample)
    : p(vmlaq_s32(vdupq_n_s32(from), vdupq_n_s32(a_sample), vld1q_s32(const_0_1_2_3_arg))),
      step(vshlq_n_s32(vdupq_n_s32(a_sample), 2)) {}
  inline __attribute__ ((always_inline)) Ints<N> next() {
    Ints<N> r;
    for (int k = 0; k < N; k++) {
      r.v[k] = p;
      p = vaddq_s32(p, step);
    }
    return r;
  }
};
// and a gain, as neon_fm_kernel moves it
template <int N> struct Gains {
  float32x4_t g, step;
  Gains(int32_t gain, int32_t dgain)
    : g(vcvtq_n_f32_s32(vmlaq_s32(vdupq_n_s32(gain), vdupq_n_s32(dgain), vld1q_s32(const_0_1_2_3_arg)), 24)),
      step(vcvtq_n_f32_s32(vdupq_n_s32(dgain), 22)) {}
  inline __attribute__ ((always_inline)) Floats<N> next() {
    Floats<N> r;
    for (int k = 0; k < N; k++) {
      r.v[k] = g;
      g = vaddq_f32(g, step);
    }
    return r;
  }
};

// A block of a wave (its next: the samples at N vectors of phases, its gain in
// them), W::Abreast vectors at a time: in the modulation (In), added to busin
// (Add). Every load of a pass is before its stores: they may be the same buffer
template <bool In, bool Add, class W>
static inline void neon_block(W wave, const int32_t *in, const int32_t *busin, int32_t *out,
                              int32_t phase0, int32_t freq) {
  enum { N = W::Abreast };
  static_assert(_N_ % (4 * N) == 0, "a block is whole passes");
  Phases<N> phases(phase0, freq);
  for (int i = 0; i < _N_; i += 4 * N) {
    Ints<N> p = phases.next();
    if (In)
      p = load<N>(in + i) + p;
    Ints<N> y = wave.next(p);
    if (Add)
      y = y + load<N>(busin + i);
    store(out + i, y);
  }
}

// The TX81Z's waves (Wave, below), and the sine (W 0)
template <int W> struct NeonWave {
  enum { Abreast = SideBySide };
  Gains<Abreast> gains;
  NeonWave(int32_t gain, int32_t dgain) : gains(gain, dgain) {}
  inline __attribute__ ((always_inline)) Ints<Abreast> next(Ints<Abreast> p) {
    const int32x4_t half = vdupq_n_s32(0x800000);
    Ints<Abreast> silent;
    if (W >= 2)
      silent = has(p, half);
    if (W >= 4)
      p = twice(p);
    const Ints<Abreast> negative = has(p, half);
    const Floats<Abreast> x = from_peak(p);
    Floats<Abreast> y = sine_size(x * x);
    if (W & 1)
      y = y * y;
    Ints<Abreast> r = to_q24(y * gains.next());
    if (W < 6)
      r = r ^ negative;
    return W >= 2 ? but(r, silent) : r;
  }
};
#endif

void FmOpKernel::compute(int32_t *output, const int32_t *input,
                         int32_t phase0, int32_t freq,
                         int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
#ifdef __ARM_NEON
    if (add)
      neon_block<true, true>(NeonWave<0>(gain, dgain), input, output, output, phase0, freq);
    else
      neon_block<true, false>(NeonWave<0>(gain, dgain), input, zeros, output, phase0, freq);
#else
  int32_t phase = phase0;
    if (add) {
      for (int i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = Sin::lookup(phase + input[i]);
        int32_t y1 = ((int64_t)y * (int64_t)gain) >> 24;
        output[i] += y1;
        phase += freq;
      }
    } else {
      for (int i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = Sin::lookup(phase + input[i]);
        int32_t y1 = ((int64_t)y * (int64_t)gain) >> 24;
        output[i] = y1;
        phase += freq;
      }
    }
#endif
  }

void FmOpKernel::compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
#ifdef __ARM_NEON
    if (add)
      neon_block<false, true>(NeonWave<0>(gain, dgain), zeros, output, output, phase0, freq);
    else
      neon_block<false, false>(NeonWave<0>(gain, dgain), zeros, zeros, output, phase0, freq);
#else
  int32_t phase = phase0;
    if (add) {
      for (int i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = Sin::lookup(phase);
        int32_t y1 = ((int64_t)y * (int64_t)gain) >> 24;
        output[i] += y1;
        phase += freq;
      }
    } else {
      for (int i = 0; i < _N_; i++) {
        gain += dgain;
        int32_t y = Sin::lookup(phase);
        int32_t y1 = ((int64_t)y * (int64_t)gain) >> 24;
        output[i] = y1;
        phase += freq;
      }
    }
#endif
}

#define noDOUBLE_ACCURACY
#define HIGH_ACCURACY

template <class Last>
static void fb_block(int32_t *output, int32_t phase0, int32_t freq,
                     int32_t gain1, int32_t gain2,
                     int32_t *fb_buf, int32_t fb_shift, bool add, int over) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
  int32_t phase = phase0;
  Last last(fb_buf, over);
  if (add) {
    for (int i = 0; i < _N_; i++) {
      gain += dgain;
      int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
      int32_t y = Sin::lookup(phase + scaled_fb);
      y = ((int64_t)y * (int64_t)gain) >> 24;
      last.next(i, y);
      output[i] += y;
      phase += freq;
    }
  } else {
    for (int i = 0; i < _N_; i++) {
      gain += dgain;
      int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
      int32_t y = Sin::lookup(phase + scaled_fb);
      y = ((int64_t)y * (int64_t)gain) >> 24;
      last.next(i, y);
      output[i] = y;
      phase += freq;
    }
  }
  last.done();
}

void FmOpKernel::compute_fb(int32_t *output, int32_t phase0, int32_t freq,
                            int32_t gain1, int32_t gain2,
                            int32_t *fb_buf, int32_t fb_shift, bool add, int over) {
  if (over == 1)
    fb_block<FmLast>(output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  else
    fb_block<FmLastOver>(output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
}

// MiniDexed: the operators' waves (notes/waves.md). Each kernel
// below is one of these loops, with a lookup in place of Sin::lookup (a
// functor: phase, 1 << 24 a cycle, to the wave in Q24), but for the NEON
// ones, which compute four samples at a time.

// The gain's step a sample, from gain1 to gain2 over a block (as compute)
static inline int32_t gain_step(int32_t gain1, int32_t gain2) {
  return (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
}

#ifndef __ARM_NEON
static const int32_t zeros[_N_] = {0};
#endif

// As compute and compute_pure's C code: in the modulation, busin added
// (zeros: none of either)
template <class L>
static void kernel(const L &lookup, const int32_t *in, const int32_t *busin, int32_t *out,
                   int32_t phase, int32_t freq, int32_t gain1, int32_t gain2) {
  int32_t gain = gain1, dgain = gain_step(gain1, gain2);
  for (int i = 0; i < _N_; i++) {
    gain += dgain;
    int32_t y = lookup(phase + in[i]);
    out[i] = busin[i] + (int32_t) (((int64_t) y * (int64_t) gain) >> 24);
    phase += freq;
  }
}

// As compute_fb
template <class Last, class L>
static void fb_wave_block(const L &lookup, int32_t *output, int32_t phase, int32_t freq,
                          int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_shift, bool add,
                          int over) {
  int32_t gain = gain1, dgain = gain_step(gain1, gain2);
  Last last(fb_buf, over);
  for (int i = 0; i < _N_; i++) {
    gain += dgain;
    int32_t scaled_fb = last.sum(i) >> (fb_shift + 1);
    int32_t y = lookup(phase + scaled_fb);
    y = ((int64_t) y * (int64_t) gain) >> 24;
    last.next(i, y);
    output[i] = add ? output[i] + y : y;
    phase += freq;
  }
  last.done();
}

template <class L>
static void kernel_fb(const L &lookup, int32_t *output, int32_t phase, int32_t freq,
                      int32_t gain1, int32_t gain2, int32_t *fb_buf, int32_t fb_shift, bool add,
                      int over) {
  if (over == 1)
    fb_wave_block<FmLast>(lookup, output, phase, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  else
    fb_wave_block<FmLastOver>(lookup, output, phase, freq, gain1, gain2, fb_buf, fb_shift, add, over);
}

// The TX81Z's waves, W2..W8. Each is the sine with up to four steps,
// which wave W (1..7: W2..W8) has: the second half of the cycle silent
// (W3..W8: W >= 2), the phase at twice the rate (W5..W8: W >= 4), the
// absolute value (W7, W8: W >= 6), and squared with the sign kept (W2,
// W4, W6, W8: W odd). Every wave peaks at the sine's level.
template <int W> struct Wave {
  static const bool Half = W >= 2;
  static const bool Double = W >= 4;
  static const bool Abs = W >= 6;
  static const bool Square = (W & 1) != 0;

  // The wave at phase, from the sine table
  int32_t operator()(int32_t phase) const {
    if (Half && (phase & (1 << 23)))
      return 0;
    if (Double)
      phase = (int32_t) ((uint32_t) phase << 1);
    int32_t y = Sin::lookup(phase);
    if (Abs && y < 0)
      y = -y;
    if (Square) {
      int32_t y2 = (int32_t) (((int64_t) y * (int64_t) y) >> 24);
      y = y < 0 ? -y2 : y2;
    }
    return y;
  }
};

#ifdef __ARM_NEON
template <int W>
static void wave_kernel(const int32_t *in, const int32_t *busin, int32_t *out,
                        int32_t phase, int32_t freq, int32_t gain1, int32_t gain2) {
  neon_block<true, true>(NeonWave<W>(gain1, gain_step(gain1, gain2)), in, busin, out, phase, freq);
}
#else
template <int W>
static void wave_kernel(const int32_t *in, const int32_t *busin, int32_t *out,
                        int32_t phase, int32_t freq, int32_t gain1, int32_t gain2) {
  kernel(Wave<W>(), in, busin, out, phase, freq, gain1, gain2);
}
#endif

template <int W>
static void wave_kernel_fb(int32_t *output, int32_t phase, int32_t freq, int32_t gain1, int32_t gain2,
                           int32_t *fb_buf, int32_t fb_shift, bool add, int over) {
  kernel_fb(Wave<W>(), output, phase, freq, gain1, gain2, fb_buf, fb_shift, add, over);
}

typedef void (*WaveKernel)(const int32_t *, const int32_t *, int32_t *,
                           int32_t, int32_t, int32_t, int32_t);
typedef void (*WaveKernelFb)(int32_t *, int32_t, int32_t, int32_t, int32_t,
                             int32_t *, int32_t, bool, int);
static const WaveKernel wave_kernels[] = {
  0, wave_kernel<1>, wave_kernel<2>, wave_kernel<3>,
  wave_kernel<4>, wave_kernel<5>, wave_kernel<6>, wave_kernel<7>
};
static const WaveKernelFb wave_kernels_fb[] = {
  0, wave_kernel_fb<1>, wave_kernel_fb<2>, wave_kernel_fb<3>,
  wave_kernel_fb<4>, wave_kernel_fb<5>, wave_kernel_fb<6>, wave_kernel_fb<7>
};

// MiniDexed: the blends (notes/waves.md): the sine s plus
// harmonics 2 and 3 by the amount a (1..99, as a / 99), scaled to the
// sine's peak (BlendScale: 1 / the peak, from tools/blend-scale.py):
//   even  sin p + a sin 2p             = s (1 + 2a c)
//   odd   sin p + a sin 3p             = s (1 + a (3 - 4 s^2))
//   rich  sin p + a sin 2p + a^2 sin 3p
// where c = cos p. Each is y = s (A + B c + C s^2), A, B and C per block
// (with the scale); the kernels need c only when B is not 0 (but odd).
static const float BlendScale[3][100] = {
  // even
  1.0000000f, 0.9997961f, 0.9991861f, 0.9981751f, 0.9967716f, 0.9949869f, 0.9928350f, 0.9903319f,
  0.9874955f, 0.9843450f, 0.9809003f, 0.9771819f, 0.9732104f, 0.9690064f, 0.9645897f, 0.9599798f,
  0.9551955f, 0.9502545f, 0.9451738f, 0.9399692f, 0.9346559f, 0.9292476f, 0.9237576f, 0.9181977f,
  0.9125794f, 0.9069127f, 0.9012074f, 0.8954720f, 0.8897146f, 0.8839426f, 0.8781626f, 0.8723808f,
  0.8666027f, 0.8608334f, 0.8550775f, 0.8493391f, 0.8436221f, 0.8379297f, 0.8322652f, 0.8266312f,
  0.8210302f, 0.8154643f, 0.8099357f, 0.8044459f, 0.7989966f, 0.7935890f, 0.7882245f, 0.7829039f,
  0.7776282f, 0.7723981f, 0.7672143f, 0.7620772f, 0.7569874f, 0.7519451f, 0.7469506f, 0.7420041f,
  0.7371056f, 0.7322553f, 0.7274531f, 0.7226988f, 0.7179926f, 0.7133340f, 0.7087231f, 0.7041595f,
  0.6996430f, 0.6951733f, 0.6907500f, 0.6863730f, 0.6820417f, 0.6777558f, 0.6735150f, 0.6693188f,
  0.6651669f, 0.6610587f, 0.6569939f, 0.6529720f, 0.6489926f, 0.6450552f, 0.6411593f, 0.6373045f,
  0.6334904f, 0.6297165f, 0.6259822f, 0.6222872f, 0.6186309f, 0.6150129f, 0.6114328f, 0.6078900f,
  0.6043841f, 0.6009147f, 0.5974812f, 0.5940833f, 0.5907205f, 0.5873923f, 0.5840983f, 0.5808381f,
  0.5776112f, 0.5744172f, 0.5712556f, 0.5681261f,
  // odd
  1.0000000f, 1.0102041f, 1.0206186f, 1.0312500f, 1.0421053f, 1.0531915f, 1.0645161f, 1.0760870f,
  1.0879121f, 1.1000000f, 1.1123596f, 1.1250000f, 1.1360751f, 1.1441162f, 1.1496150f, 1.1529726f,
  1.1545190f, 1.1545285f, 1.1532307f, 1.1508189f, 1.1474569f, 1.1432842f, 1.1384200f, 1.1329665f,
  1.1270120f, 1.1206325f, 1.1138940f, 1.1068536f, 1.0995613f, 1.0920604f, 1.0843887f, 1.0765794f,
  1.0686615f, 1.0606602f, 1.0525978f, 1.0444938f, 1.0363652f, 1.0282270f, 1.0200923f, 1.0119726f,
  1.0038779f, 0.9958170f, 0.9877976f, 0.9798262f, 0.9719086f, 0.9640500f, 0.9562545f, 0.9485258f,
  0.9408671f, 0.9332811f, 0.9257699f, 0.9183355f, 0.9109792f, 0.9037024f, 0.8965060f, 0.8893906f,
  0.8823567f, 0.8754047f, 0.8685346f, 0.8617464f, 0.8550399f, 0.8484150f, 0.8418712f, 0.8354080f,
  0.8290249f, 0.8227213f, 0.8164966f, 0.8103499f, 0.8042806f, 0.7982878f, 0.7923706f, 0.7865283f,
  0.7807599f, 0.7750645f, 0.7694411f, 0.7638889f, 0.7584068f, 0.7529940f, 0.7476495f, 0.7423722f,
  0.7371613f, 0.7320158f, 0.7269346f, 0.7219170f, 0.7169618f, 0.7120683f, 0.7072354f, 0.7024622f,
  0.6977478f, 0.6930913f, 0.6884918f, 0.6839484f, 0.6794603f, 0.6750265f, 0.6706463f, 0.6663188f,
  0.6620431f, 0.6578184f, 0.6536440f, 0.6495191f,
  // rich
  1.0000000f, 0.9998979f, 0.9995907f, 0.9990759f, 0.9983491f, 0.9974046f, 0.9962352f, 0.9948325f,
  0.9931872f, 0.9912892f, 0.9891283f, 0.9866942f, 0.9839769f, 0.9809675f, 0.9776582f, 0.9740425f,
  0.9701161f, 0.9658765f, 0.9613235f, 0.9564590f, 0.9512876f, 0.9458156f, 0.9400514f, 0.9340055f,
  0.9276898f, 0.9211174f, 0.9143027f, 0.9072608f, 0.9000075f, 0.8925587f, 0.8849308f, 0.8771399f,
  0.8692022f, 0.8611332f, 0.8529485f, 0.8446627f, 0.8362904f, 0.8278450f, 0.8193399f, 0.8107872f,
  0.8021989f, 0.7935859f, 0.7849587f, 0.7763271f, 0.7677001f, 0.7590862f, 0.7504934f, 0.7419288f,
  0.7333993f, 0.7249111f, 0.7164697f, 0.7080806f, 0.6997483f, 0.6914773f, 0.6832715f, 0.6751344f,
  0.6670692f, 0.6590787f, 0.6511655f, 0.6433318f, 0.6355796f, 0.6279106f, 0.6203262f, 0.6128278f,
  0.6054163f, 0.5980925f, 0.5908573f, 0.5837110f, 0.5766541f, 0.5696868f, 0.5628091f, 0.5560211f,
  0.5493226f, 0.5427135f, 0.5361933f, 0.5297617f, 0.5234181f, 0.5171622f, 0.5109932f, 0.5049106f,
  0.4989135f, 0.4930013f, 0.4871731f, 0.4814281f, 0.4757655f, 0.4701843f, 0.4646837f, 0.4592627f,
  0.4539204f, 0.4486558f, 0.4434678f, 0.4383556f, 0.4333181f, 0.4283543f, 0.4234632f, 0.4186438f,
  0.4138951f, 0.4092160f, 0.4046056f, 0.4000628f,
};

// (and in Q24 for the scalar code: feedback is a chain of dependent
// samples, where float conversions cost more than integer multiplies)
struct BlendCoeffs { float a, b, c; int32_t ia, ib, ic; };

static BlendCoeffs blend_coeffs(uint8_t wave, uint8_t amount) {
  int k = wave - FmOpKernel::WaveEven;
  float x = amount / 99.0f, scale = BlendScale[k][amount];
  float k2 = k == 1 ? 0.0f : 2.0f * x;               // sin 2p's: 2 s c
  float k3 = k == 0 ? 0.0f : (k == 1 ? x : x * x);    // sin 3p's: s (3 - 4 s^2)
  BlendCoeffs r = { (1.0f + 3.0f * k3) * scale, k2 * scale, -4.0f * k3 * scale, 0, 0, 0 };
  r.ia = (int32_t) (r.a * (1 << 24) + 0.5f);
  r.ib = (int32_t) (r.b * (1 << 24) + 0.5f);
  r.ic = (int32_t) (r.c * (1 << 24) - 0.5f);
  return r;
}

#ifdef __ARM_NEON
// sin (pi x / 2) on -1..1, an odd polynomial (least squares; within 6e-7)
static const float sinq_arg[4] = {
  1.5707909877351383f, -0.6458926627133289f, 0.07943397081305151f, -0.0043328816394043535f
};

// x is the distance from the sine's peak in its half cycle (-1..1), and
// |s| = cos (pi x / 2) its polynomial (sine_size). In the same terms
// c = cos p = -sign (s) sin (pi x / 2), so with q = sin (pi x / 2)
//   y = s (A + B c + C s^2) = sign (s) |s| (A + C s^2) - B |s| q
// one sign to apply, and no second phase. Cos: B is not 0; Third: C is not
template <bool Cos, bool Third> struct NeonBlend {
  enum { Abreast = SideBySide };
  Gains<Abreast> gains;
  const float32x4_t a, b, c;
  NeonBlend(const BlendCoeffs &k, int32_t gain, int32_t dgain)
    : gains(gain, dgain), a(vdupq_n_f32(k.a)), b(vdupq_n_f32(k.b)), c(vdupq_n_f32(k.c)) {}
  inline __attribute__ ((always_inline)) Ints<Abreast> next(const Ints<Abreast> &p) {
    const Floats<Abreast> x = from_peak(p), x2 = x * x, size = sine_size(x2);
    Floats<Abreast> y = flip(Third ? size * plus(a, size * size, c) : size * a, has(p, vdupq_n_s32(0x800000)));
    if (Cos) {
      Floats<Abreast> q = plus(vdupq_n_f32(sinq_arg[2]), x2, vdupq_n_f32(sinq_arg[3]));
      q = plus(vdupq_n_f32(sinq_arg[0]), x2, plus(vdupq_n_f32(sinq_arg[1]), x2, q));
      y = minus(y, size * b, q * x);
    }
    return to_q24(y * gains.next());
  }
};
template <bool Cos, bool Third>
static void blend_kernel(const int32_t *in, const int32_t *busin, int32_t *out,
                         int32_t phase, int32_t freq, int32_t gain1, int32_t gain2,
                         const BlendCoeffs &k) {
  neon_block<true, true>(NeonBlend<Cos, Third>(k, gain1, gain_step(gain1, gain2)), in, busin, out, phase, freq);
}
#endif

// The blend from the sine table, in Q24: s (A + B c + C s^2), c only for
// B (Cos)
template <bool Cos> struct Blend {
  BlendCoeffs k;
  explicit Blend(const BlendCoeffs &coeffs) : k(coeffs) {}
  int32_t operator()(int32_t phase) const {
    int32_t s = Sin::lookup(phase);
    int32_t s2 = (int32_t) (((int64_t) s * s) >> 24);
    int32_t h = k.ia + (int32_t) (((int64_t) k.ic * s2) >> 24);
    if (Cos)
      h += (int32_t) (((int64_t) k.ib * Sin::lookup(phase + (1 << 22))) >> 24);
    return (int32_t) (((int64_t) s * h) >> 24);
  }
};

#ifndef __ARM_NEON
template <bool Cos, bool Third>
static void blend_kernel(const int32_t *in, const int32_t *busin, int32_t *out,
                         int32_t phase, int32_t freq, int32_t gain1, int32_t gain2,
                         const BlendCoeffs &k) {
  kernel(Blend<Cos>(k), in, busin, out, phase, freq, gain1, gain2);
}
#endif

// MiniDexed: the harmonic tables (build_table). Their kernels are the
// scalar loops but for NEON's (table_at), and with feedback everywhere.
static int32_t __attribute__ ((aligned(64)))
  wave_tables[FmOpKernel::TableSlots][FmOpKernel::TableSize << 1];

const int32_t *FmOpKernel::table(int slot) {
  return slot >= 0 && slot < TableSlots ? wave_tables[slot] : NULL;
}

bool FmOpKernel::build_table(int slot, const float *amps, const float *phases, int n) {
  if (slot < 0 || slot >= TableSlots || n < 1 || n > MaxHarmonics || amps == NULL)
    return false;
  static double s[TableSize], c[TableSize], y[TableSize];
  static bool made = false;             // (s and c: once; a long morph builds 8 tables)
  for (int i = 0; i < TableSize; i++) {
    if (!made) {
      s[i] = sin(2 * M_PI * i / TableSize);
      c[i] = cos(2 * M_PI * i / TableSize);
    }
    y[i] = 0;
  }
  made = true;
  for (int k = 0; k < n; k++) {         // harmonic k + 1
    if (amps[k] == 0.0f)
      continue;
    double ph = phases ? phases[k] : 0.0;
    double a = amps[k] * cos(ph), b = amps[k] * sin(ph);  // sin (x + ph)
    for (int i = 0; i < TableSize; i++) {
      int m = (i * (k + 1)) & (TableSize - 1);
      y[i] += a * s[m] + b * c[m];
    }
  }
  double peak = 0;
  for (int i = 0; i < TableSize; i++)
    peak = fabs(y[i]) > peak ? fabs(y[i]) : peak;
  if (peak < 1e-9)
    return false;
  int32_t *tab = wave_tables[slot];
  int32_t first = (int32_t) floor(y[0] / peak * (1 << 24) + 0.5), v = first;
  for (int i = 0; i < TableSize; i++) {
    int32_t next = i + 1 < TableSize ? (int32_t) floor(y[i + 1] / peak * (1 << 24) + 0.5) : first;
    tab[(i << 1) + 1] = v;
    tab[i << 1] = next - v;
    v = next;
  }
  return true;
}

// A table, as Sin::lookup
struct Table {
  const int32_t *tab;
  explicit Table(const int32_t *t) : tab(t) {}
  int32_t operator()(int32_t phase) const {
    const int32_t SHIFT = 24 - 10;      // (TableSize: 1 << 10)
    int32_t lowbits = phase & ((1 << SHIFT) - 1);
    int32_t phase_int = (phase >> (SHIFT - 1)) & ((FmOpKernel::TableSize - 1) << 1);
    return tab[phase_int + 1] + (int32_t) (((int64_t) tab[phase_int] * lowbits) >> SHIFT);
  }
};

// MiniDexed: a morph's mix this block: from where the last block's ended (m)
// to the amount's among last + 1 tables (Q16: 65536 a table), dm a sample
static inline void morph_glide(FmOpTables *t, uint8_t amount, int32_t last, int32_t &m, int32_t &dm) {
  int32_t to = ((int32_t) (amount > 99 ? 99 : amount) * 65536 * last + 49) / 99;
  m = t->mix < 0 ? to : t->mix;
  if (to - m < _N_ && to - m > -_N_)    // (the last of a glide: there exactly)
    m = to;
  dm = t->runs > 1 ? (to - m) / (_N_ * t->runs) : (to - m) / _N_;
  t->mix = m + dm * _N_;
}

// MiniDexed: two tables mixed (FmOpTables' a and b), the mix moving each
// sample
struct Morph {
  Table a, b;
  mutable int32_t m;
  int32_t dm;
  Morph(const int32_t *ta, const int32_t *tb, int32_t from, int32_t step) : a(ta), b(tb), m(from), dm(step) {}
  Morph(FmOpTables *t, uint8_t amount) : a(t->a), b(t->b) { morph_glide(t, amount, 1, m, dm); }
  int32_t operator()(int32_t phase) const {
    m += dm;
    int32_t ya = a(phase);
    return ya + (int32_t) (((int64_t) (b(phase) - ya) * m) >> 16);
  }
};

#ifdef __ARM_NEON
// The tables, the same to the bit as Table's and Morph's. (A product's shift is
// vqdmulhq_s32's, (2 a b) >> 32, of factors shifted up to make it the one wanted.
// None overflows: a table's values are within 1 << 24, a gain within 1 << 29)
// The values of tab at N vectors of phases; part: their places between two (part_of)
template <int N> static inline __attribute__ ((always_inline)) Ints<N> part_of(const Ints<N> &p) {
  Ints<N> r;                            // (the low 14 bits, << 17)
  for (int k = 0; k < N; k++)
    r.v[k] = vreinterpretq_s32_u32(vshrq_n_u32(vreinterpretq_u32_s32(vshlq_n_s32(p.v[k], 18)), 1));
  return r;
}
template <int N> static inline __attribute__ ((always_inline)) Ints<N> table_at(const int32_t *tab, const Ints<N> &p,
                                                                               const Ints<N> &part) {
  int32x4_t two[N][2];                  // (a delta, then the value, of two samples)
  for (int k = 0; k < N; k++) {
    const uint64x2_t at = vreinterpretq_u64_u32(vandq_u32(vshrq_n_u32(vreinterpretq_u32_s32(p.v[k]), 24 - 10),
                                                          vdupq_n_u32(FmOpKernel::TableSize - 1)));
    const uint64_t at01 = vgetq_lane_u64(at, 0), at23 = vgetq_lane_u64(at, 1);
    two[k][0] = vcombine_s32(vld1_s32(tab + 2 * (uint32_t) at01), vld1_s32(tab + 2 * (at01 >> 32)));
    two[k][1] = vcombine_s32(vld1_s32(tab + 2 * (uint32_t) at23), vld1_s32(tab + 2 * (at23 >> 32)));
  }
  Ints<N> r;
  for (int k = 0; k < N; k++) {
    const int32x4x2_t v = vuzpq_s32(two[k][0], two[k][1]);
    r.v[k] = vaddq_s32(v.val[1], vqdmulhq_s32(v.val[0], part.v[k]));
  }
  return r;
}
// (y * gain) >> 24, the gains twice what they are
template <int N> static inline __attribute__ ((always_inline)) Ints<N> with_gain(const Ints<N> &y, const Ints<N> &twice_gain) {
  Ints<N> r;
  for (int k = 0; k < N; k++)
    r.v[k] = vqdmulhq_s32(vshlq_n_s32(y.v[k], 6), twice_gain.v[k]);
  return r;
}
struct NeonTable {
  enum { Abreast = SideBySide };
  const int32_t *const tab;
  Phases<Abreast> gains;                // (as kernel's: a step on at the first sample)
  NeonTable(const int32_t *t, int32_t gain, int32_t dgain) : tab(t), gains(2 * (gain + dgain), 2 * dgain) {}
  inline __attribute__ ((always_inline)) Ints<Abreast> next(const Ints<Abreast> &p) {
    return with_gain(table_at(tab, p, part_of(p)), gains.next());
  }
};
struct NeonMorph {
  enum { Abreast = SideBySide };
  const int32_t *const a, *const b;
  Phases<Abreast> gains, mix;           // (mix: Q30)
  NeonMorph(const int32_t *ta, const int32_t *tb, int32_t m, int32_t dm, int32_t gain, int32_t dgain)
    : a(ta), b(tb), gains(2 * (gain + dgain), 2 * dgain), mix((m + dm) * (1 << 14), dm * (1 << 14)) {}
  inline __attribute__ ((always_inline)) Ints<Abreast> next(const Ints<Abreast> &p) {
    const Ints<Abreast> part = part_of(p), ya = table_at(a, p, part), m = mix.next();
    Ints<Abreast> y = twice(table_at(b, p, part) - ya);
    for (int k = 0; k < Abreast; k++)
      y.v[k] = vqdmulhq_s32(y.v[k], m.v[k]);
    return with_gain(ya + y, gains.next());
  }
};
#endif


// mixed: as Morph, going on to the next two where the glide passes a table
// (at most one a sample: 7 tables in a block of 64)
struct SeqState {
  const int8_t *slots;
  const int32_t *a, *b;
  int32_t m, dm, at;                    // m: from table at (0) to the next (65536)
  void pair() {
    a = wave_tables[slots[at]];
    b = wave_tables[slots[at + 1]];
  }
  void start(FmOpTables *t, uint8_t amount) {
    const int32_t last = t->seq->n - 1;
    slots = t->seq->slots;
    morph_glide(t, amount, last, m, dm);
    at = m >> 16;
    if (at >= last)
      at = last - 1;
    m -= at << 16;
    pair();
  }
  int32_t next(int32_t phase) {
    m += dm;
    if (__builtin_expect((uint32_t) m > 65536u, 0)) {
      const int32_t way = m < 0 ? -1 : 1;
      at += way;
      m -= way * 65536;
      pair();
    }
    int32_t ya = Table(a)(phase);
    return ya + (int32_t) (((int64_t) (Table(b)(phase) - ya) * m) >> 16);
  }
};
struct Sequence {
  mutable SeqState s;
  Sequence(FmOpTables *t, uint8_t amount) { s.start(t, amount); }
  int32_t operator()(int32_t phase) const { return s.next(phase); }
};

static void table_kernel(const int32_t *tab, const int32_t *in, const int32_t *busin, int32_t *out,
                         int32_t phase, int32_t freq, int32_t gain1, int32_t gain2) {
#ifdef __ARM_NEON
  neon_block<true, true>(NeonTable(tab, gain1, gain_step(gain1, gain2)), in, busin, out, phase, freq);
#else
  kernel(Table(tab), in, busin, out, phase, freq, gain1, gain2);
#endif
}

// Two tables mixed, from m on, dm a sample
static void morph_kernel(const int32_t *a, const int32_t *b, int32_t m, int32_t dm,
                         const int32_t *in, const int32_t *busin, int32_t *out,
                         int32_t phase, int32_t freq, int32_t gain1, int32_t gain2) {
#ifdef __ARM_NEON
  neon_block<true, true>(NeonMorph(a, b, m, dm, gain1, gain_step(gain1, gain2)), in, busin, out, phase, freq);
#else
  kernel(Morph(a, b, m, dm), in, busin, out, phase, freq, gain1, gain2);
#endif
}

static inline bool is_table(uint8_t wave, const FmOpTables *tables) {
  return wave >= FmOpKernel::FirstTableWave && tables != NULL && tables->a != NULL;
}

// MiniDexed: the noise wave: a band of noise around the operator's
// frequency, i sin p + q cos p, where i and q are two noises, independent,
// as Csound's randi makes them: PCG (noise_values) draws a value rate
// times a sample, and each noise moves in a straight line from one to the next (its spectrum
// falls 12 dB an octave above about the rate). In quadrature the band is
// steady: a single noise times the sine would be noise gated by the sine,
// silent at each of its zeros, a buzz at twice the frequency. Narrow, it is
// the sine wavering; wide, a plain noise. The amount m mixes it with the
// sine: (1 - m + m i) sin p + m q cos p.
//
// The rate is the operator's frequency times 0.02 * 2^(width / 9) (width
// 0: 2%, 99: 40 times), at most a value every 2 samples (a hiss: down 3 dB
// at about a fifth of the sample rate, 10 kHz at 48 kHz). The band is
// (oversampled, over times as rarely: the same noise)
// scaled to the sine's level (its RMS, whatever the width). The values are
// drawn four at a time, the noises filled four at a time where their lines
// are long, and the sines and the products are NEON's.
// GCC's vectors (NEON on the Pi; plain code where there is none)
typedef float Float4 __attribute__ ((vector_size (16)));
typedef uint32_t Uint4 __attribute__ ((vector_size (16)));
typedef int32_t Int4 __attribute__ ((vector_size (16)));
static inline Float4 load4(const float *p) { Float4 v; __builtin_memcpy(&v, p, 16); return v; }
static inline void store4(float *p, Float4 v) { __builtin_memcpy(p, &v, 16); }
static inline Float4 splat4(float x) { Float4 v = { x, x, x, x }; return v; }

// PCG's 32-bit member (O'Neill, pcg-random.org: RXS M XS, 32 bits of
// state and of output), four streams at once
static inline Uint4 pcg32x4(Uint4 &state) {
  Uint4 old = state;
  state = old * 747796405u + 2891336453u;
  Uint4 word = ((old >> ((old >> 28u) + 4u)) ^ old) * 277803737u;
  return (word >> 22u) ^ word;
}

void FmOpKernel::seed_noise(FmNoise *noise, uint64_t seed) {
  // (splitmix64, so that neighbouring seeds give unrelated streams)
  for (int k = 0; k < 4; k += 2) {
    uint64_t z = (seed += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    z ^= z >> 31;
    noise->rng[k] = (uint32_t) z;
    noise->rng[k + 1] = (uint32_t) (z >> 32);
  }
  noise->t = 0;
  for (int k = 0; k < 2; k++)
    noise->a[k] = noise->b[k] = 0;
  noise->primed = false;
}

// The noises' next count values (rounded up to four; none for 0), i into
// e0 and q into e1: the halves of each PCG value (16 bits are plenty)
static int noise_values(FmNoise *n, int count, float *e0, float *e1) {
  Uint4 state;
  __builtin_memcpy(&state, n->rng, 16);
  for (int k = 0; k < count; k += 4) {
    Uint4 r = pcg32x4(state);
    Int4 i = (Int4) r >> 16, q = (Int4) (r << 16) >> 16;
    store4(e0 + k, __builtin_convertvector(i, Float4) * (1.0f / 32768));
    store4(e1 + k, __builtin_convertvector(q, Float4) * (1.0f / 32768));
  }
  __builtin_memcpy(n->rng, &state, 16);
  return count > 0 ? (count + 3) & ~3 : 0;
}

static const float Ks[_N_ + 8] = { 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69,70,71,72 };
static const int MaxValues = _N_ / 2 + 8;  // a block's (at most _N_ / 2 + 1)

// At a low rate (long lines): a line at a time, its samples c + s * k (k =
// 1, 2, ...) four at a time; the last four of a line may run on past it,
// and the next line, or the padding (sn and cs have _N_ + 4), takes them
static void noise_lines(FmNoise *n, float rate, float dry, float g, float *sn, float *cs) {
  float step = 1 / rate;
  float t = n->t, a0 = n->a[0], d0 = n->b[0] - a0, a1 = n->a[1], d1 = n->b[1] - a1;
  float e0[MaxValues], e1[MaxValues];
  int made = noise_values(n, (int) (t + rate * _N_), e0, e1), used = 0;
  for (int i = 0; i < _N_;) {
    // the samples before the line's end: t + rate * k < 1 (t: -rate..1)
    float before = (1 - t) * step;
    int m = before > _N_ ? _N_ : (before > 0 ? (int) before : 0);
    if (t + rate * (m + 1) < 1)
      m++;                              // (rounding)
    if (m > _N_ - i)
      m = _N_ - i;
    Float4 c0 = splat4(dry + g * (a0 + d0 * t)), s0 = splat4(g * d0 * rate);
    Float4 c1 = splat4(g * (a1 + d1 * t)), s1 = splat4(g * d1 * rate);
    for (int k = 0; k < m; k += 4) {
      Float4 kk = load4(Ks + k);
      store4(sn + i + k, c0 + s0 * kk);
      store4(cs + i + k, c1 + s1 * kk);
    }
    i += m;
    t += rate * m;
    if (i < _N_) {                      // the next sample is on the next lines
      if (used == made)                 // (more than the rounded count foresaw)
        made += noise_values(n, 1, e0 + made, e1 + made);
      t -= 1;
      a0 += d0;
      d0 = e0[used] - a0;
      a1 += d1;
      d1 = e1[used] - a1;
      used++;
    }
  }
  n->t = t;
  n->a[0] = a0;
  n->b[0] = a0 + d0;
  n->a[1] = a1;
  n->b[1] = a1 + d1;
}

#ifdef __ARM_NEON
// a + b * c, fused where the FPU can (vmlaq_f32 is a multiply, then an add)
static inline float32x4_t madd4(float32x4_t a, float32x4_t b, float32x4_t c) {
#ifdef __ARM_FEATURE_FMA
  return vfmaq_f32(a, b, c);
#else
  return vmlaq_f32(a, b, c);
#endif
}

// p[idx]: four floats from p's first four (idx: their bytes' places)
static inline float32x4_t pick4(const float *p, uint8x16_t idx) {
#ifdef __aarch64__
  return vreinterpretq_f32_u8(vqtbl1q_u8(vld1q_u8((const uint8_t *) p), idx));
#else
  uint8x8x2_t t = { { vld1_u8((const uint8_t *) p), vld1_u8((const uint8_t *) (p + 2)) } };
  return vreinterpretq_f32_u8(vcombine_u8(vtbl2_u8(t, vget_low_u8(idx)), vtbl2_u8(t, vget_high_u8(idx))));
#endif
}
#endif

// At a high rate (short lines): the values the block needs first, then each
// line's start and slope (the mix and the gain in them), then each sample
// from its place (8.24 fixed point: a block spans at most 33 lines): a
// lookup and a multiply-add a noise. With NEON, four samples at once: they
// are on the first's line and at most the two after (the rate is at most
// 0.5), so each table's four from the first's line, shuffled (tbl)
static void noise_samples(FmNoise *n, float rate, float dry, float g, float *sn, float *cs) {
  const float Q = 1.0f / (1 << 24);
  uint32_t step = (uint32_t) (rate * (1 << 24));
  // (t below 0 from noise_lines: the last sample on the line before, by
  // less than a sample; taken as at this line's start)
  uint32_t place = n->t > 0 ? (uint32_t) (n->t * (1 << 24)) : 0;
  int draws = (int) ((place + step * _N_) >> 24);
  float e0[MaxValues + 2], e1[MaxValues + 2];
  e0[0] = n->a[0];
  e0[1] = n->b[0];
  e1[0] = n->a[1];
  e1[1] = n->b[1];
  noise_values(n, draws, e0 + 2, e1 + 2);
  // (+ 4: the NEON loop reads four from a block's last line)
  float c0[MaxValues + 4], s0[MaxValues + 4], c1[MaxValues + 4], s1[MaxValues + 4];
  for (int k = 0; k <= draws; k++) {
    c0[k] = dry + g * e0[k];
    s0[k] = g * (e0[k + 1] - e0[k]) * Q;
    c1[k] = g * e1[k];
    s1[k] = g * (e1[k + 1] - e1[k]) * Q;
  }
#ifdef __ARM_NEON
  static const uint32_t Lanes[4] = { 1, 2, 3, 4 };
  uint32x4_t pos = vmlaq_n_u32(vdupq_n_u32(place), vld1q_u32(Lanes), step);
  const uint32x4_t step4 = vdupq_n_u32(4 * step), bytes = vdupq_n_u32(0x03020100);
  const uint32x4_t frac = vdupq_n_u32(0xffffff);
  for (int i = 0; i < _N_; i += 4) {
    uint32x4_t line = vshrq_n_u32(pos, 24);
    uint32_t first = vgetq_lane_u32(line, 0);
    // each lane's line from the first's (0 to 2), as its float's bytes
    uint8x16_t idx = vreinterpretq_u8_u32(vmlaq_n_u32(bytes, vsubq_u32(line, vdupq_n_u32(first)), 0x04040404));
    float32x4_t f = vcvtq_f32_u32(vandq_u32(pos, frac));
    vst1q_f32(sn + i, madd4(pick4(c0 + first, idx), pick4(s0 + first, idx), f));
    vst1q_f32(cs + i, madd4(pick4(c1 + first, idx), pick4(s1 + first, idx), f));
    pos = vaddq_u32(pos, step4);
  }
#else
  for (int i = 0; i < _N_; i++) {
    uint32_t p = place + step * (i + 1), line = p >> 24;
    float f = (float) (p & 0xffffff);
    sn[i] = c0[line] + s0[line] * f;
    cs[i] = c1[line] + s1[line] * f;
  }
#endif
  n->t = (float) ((place + step * _N_) & 0xffffff) * Q;
  n->a[0] = e0[draws];
  n->b[0] = e0[draws + 1];
  n->a[1] = e1[draws];
  n->b[1] = e1[draws + 1];
}

// A block's multipliers of the sine (sn) and the cosine (cs)
static void noise_scale(FmNoise *n, int32_t freq, uint8_t amount, uint8_t width, float *sn, float *cs,
                        int over) {
  // the band's RMS: the sine's (1 / sqrt(2)); each noise's is 1 / sqrt(2)
  // times uniform values' (variance 1/3) between them, 2/9 on average
  const float Gain = 0.70710678f * 2.1213203f;  // (1 / sqrt(2/9))
  static const float Ninth[9] = {       // 2^(k / 9)
    1.0f, 1.0800597f, 1.1665290f, 1.2599210f, 1.3607900f,
    1.4697344f, 1.5874011f, 1.7144747f, 1.8517092f
  };
  if (width > 99)
    width = 99;
  float wet = (float) (amount > 99 ? 99 : amount) * (1.0f / 99), dry = 1 - wet;
  if (!n->primed) {
    float i[4], q[4];
    noise_values(n, 2, i, q);
    n->a[0] = i[0];
    n->b[0] = i[1];
    n->a[1] = q[0];
    n->b[1] = q[1];
    n->primed = true;
  }
  // the rate, in values a sample: freq (1 << 24 a cycle a sample) * 0.02
  // * 2^(width / 9)
  float rate = (float) (freq < 0 ? -freq : freq) * (0.02f / (1 << 24))
               * (float) (1 << (width / 9)) * Ninth[width % 9];
  const float most = 0.5f / over;
  rate = rate > most ? most : (rate < 1e-6f ? 1e-6f : rate);
  if (rate < 0.1f)
    noise_lines(n, rate, dry, wet * Gain, sn, cs);
  else
    noise_samples(n, rate, dry, wet * Gain, sn, cs);
}

// sin p * sn + cos p * cs, the next of each (for the C kernels, which call
// it once a sample, in order), in integers: with feedback each sample waits
// for the last, and conversions to float and back would add to the wait
struct Quadrature {
  int32_t sn[_N_], cs[_N_];             // (Q24)
  mutable int i;
  Quadrature(const float *s, const float *c) : i(0) {
    for (int k = 0; k < _N_; k++) {
      sn[k] = (int32_t) (s[k] * (1 << 24));
      cs[k] = (int32_t) (c[k] * (1 << 24));
    }
  }
  int32_t operator()(int32_t phase) const {
    int64_t y = (int64_t) Sin::lookup(phase) * sn[i] + (int64_t) Sin::lookup(phase + (1 << 22)) * cs[i];
    i++;
    return (int32_t) (y >> 24);
  }
};

#ifdef __ARM_NEON
template <int N> static inline __attribute__ ((always_inline)) Floats<N> fused(const Floats<N> &a, const Floats<N> &b, float32x4_t c) {
  Floats<N> r;                          // (a * b + c)
  for (int k = 0; k < N; k++)
    r.v[k] = madd4(c, a.v[k], b.v[k]);
  return r;
}
// The sine, its polynomial fused
template <int N> static inline __attribute__ ((always_inline)) Floats<N> sine_fused(const Ints<N> &p) {
  const Floats<N> x = from_peak(p), x2 = x * x;
  const Floats<N> y = fused(x2, fused(x2, fused(x2, all_f<N>(coeffs_arg[0]), vdupq_n_f32(coeffs_arg[1])),
                                      vdupq_n_f32(coeffs_arg[2])), vdupq_n_f32(coeffs_arg[3]));
  return flip(y, has(p, vdupq_n_s32(0x800000)));
}

// The wave sin p * sn + cos p * cs, the next of each
struct NeonNoise {
  enum { Abreast = SideBySide / 2 };    // (two sines each)
  Gains<Abreast> gains;
  const float *sn, *cs;
  NeonNoise(const float *s, const float *c, int32_t gain, int32_t dgain) : gains(gain, dgain), sn(s), cs(c) {}
  inline __attribute__ ((always_inline)) Ints<Abreast> next(const Ints<Abreast> &p) {
    Ints<Abreast> later;
    for (int k = 0; k < Abreast; k++)
      later.v[k] = vaddq_s32(p.v[k], vdupq_n_s32(0x400000));
    const Floats<Abreast> s = sine_fused(p), c = sine_fused(later);
    Floats<Abreast> y = s * load_f<Abreast>(sn);
    const Floats<Abreast> q = load_f<Abreast>(cs);
    for (int k = 0; k < Abreast; k++)
      y.v[k] = madd4(y.v[k], c.v[k], q.v[k]);
    sn += 4 * Abreast;
    cs += 4 * Abreast;
    return to_q24(y * gains.next());
  }
};
#endif

static inline bool is_noise(uint8_t wave, uint8_t amount, const FmNoise *noise) {
  return wave == FmOpKernel::WaveNoise && amount > 0 && noise != NULL;
}

static inline bool is_blend(uint8_t wave, uint8_t amount) {
  return wave >= FmOpKernel::WaveEven && wave <= FmOpKernel::WaveRich && amount > 0 && amount <= 99;
}

void FmOpKernel::compute_wave(uint8_t wave, uint8_t amount, FmOpTables *tables, int32_t *output,
                              const int32_t *input, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add,
                              FmNoise *noise, uint8_t width, int over) {
  const int32_t *in = input ? input : zeros, *busin = add ? output : zeros;
  if (is_table(wave, tables)) {
    if (tables->b == NULL)
      table_kernel(tables->a, in, busin, output, phase0, freq, gain1, gain2);
    else if (tables->seq != NULL) {
      const Sequence list(tables, amount);
      const int32_t end = list.s.m + list.s.dm * _N_;
      if (list.s.m >= 0 && end >= 0 && list.s.m <= 65536 && end <= 65536)       // (between two all the block)
        morph_kernel(list.s.a, list.s.b, list.s.m, list.s.dm, in, busin, output, phase0, freq, gain1, gain2);
      else
        kernel(list, in, busin, output, phase0, freq, gain1, gain2);
    } else {
      const Morph two(tables, amount);
      morph_kernel(tables->a, tables->b, two.m, two.dm, in, busin, output, phase0, freq, gain1, gain2);
    }
  }
  else if (is_noise(wave, amount, noise)) {
    float sn[_N_ + 4] __attribute__ ((aligned(16))), cs[_N_ + 4] __attribute__ ((aligned(16)));
    noise_scale(noise, freq, amount, width, sn, cs, over);
#ifdef __ARM_NEON
    neon_block<true, true>(NeonNoise(sn, cs, gain1, gain_step(gain1, gain2)), in, busin, output, phase0, freq);
#else
    kernel(Quadrature(sn, cs), in, busin, output, phase0, freq, gain1, gain2);
#endif
  }
  else if (is_blend(wave, amount)) {
    BlendCoeffs k = blend_coeffs(wave, amount);
    if (wave == WaveEven)
      blend_kernel<true, false>(in, busin, output, phase0, freq, gain1, gain2, k);
    else if (wave == WaveOdd)
      blend_kernel<false, true>(in, busin, output, phase0, freq, gain1, gain2, k);
    else
      blend_kernel<true, true>(in, busin, output, phase0, freq, gain1, gain2, k);
  } else if (wave >= 1 && wave <= MaxWave)
    wave_kernels[wave](in, busin, output, phase0, freq, gain1, gain2);
  else if (input)       // (the sine; a blend at amount 0 too)
    compute(output, input, phase0, freq, gain1, gain2, add);
  else
    compute_pure(output, phase0, freq, gain1, gain2, add);
}

void FmOpKernel::compute_fb_wave(uint8_t wave, uint8_t amount, FmOpTables *tables, int32_t *output,
                                 int32_t phase0, int32_t freq, int32_t gain1, int32_t gain2,
                                 int32_t *fb_buf, int32_t fb_shift, bool add,
                                 FmNoise *noise, uint8_t width, int over) {
  if (is_table(wave, tables)) {
    if (tables->b == NULL)
      kernel_fb(Table(tables->a), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
    else if (tables->seq != NULL)
      kernel_fb(Sequence(tables, amount), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
    else
      kernel_fb(Morph(tables, amount), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  }
  else if (is_noise(wave, amount, noise)) {
    float sn[_N_ + 4], cs[_N_ + 4];
    noise_scale(noise, freq, amount, width, sn, cs, over);
    kernel_fb(Quadrature(sn, cs), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  }
  else if (is_blend(wave, amount)) {
    BlendCoeffs k = blend_coeffs(wave, amount);
    if (wave != WaveOdd)
      kernel_fb(Blend<true>(k), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
    else
      kernel_fb(Blend<false>(k), output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  } else if (wave >= 1 && wave <= MaxWave)
    wave_kernels_fb[wave](output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
  else
    compute_fb(output, phase0, freq, gain1, gain2, fb_buf, fb_shift, add, over);
}

// As compute_fb_wave chooses
bool FmOpKernel::is_sine_fb(uint8_t wave, uint8_t amount, const FmOpTables *tables, const FmNoise *noise) {
  return !is_table(wave, tables) && !is_noise(wave, amount, noise)
         && !is_blend(wave, amount) && !(wave >= 1 && wave <= MaxWave);
}

// MiniDexed: compute_loop's operators, each its wave as compute_wave
// chooses it, a sample at a time (the C kernels' functors, in one switch)
namespace {
struct LoopState {
  enum Kind { Sine, Steps, Tab, Mor, BlendCos, BlendOdd, Noise, Seq } kind;
  int w;
  const int32_t *a, *b;
  int32_t m, dm;
  BlendCoeffs k;
  const int32_t *in;
  int32_t phase, freq, gain, dgain;
  int32_t sn[_N_], cs[_N_];
  SeqState seq;
};
}

static inline int32_t steps_at(int w, int32_t phase) {
  switch (w) {
  case 1: return Wave<1>()(phase);
  case 2: return Wave<2>()(phase);
  case 3: return Wave<3>()(phase);
  case 4: return Wave<4>()(phase);
  case 5: return Wave<5>()(phase);
  case 6: return Wave<6>()(phase);
  default: return Wave<7>()(phase);
  }
}

static inline int32_t loop_at(LoopState &s, int32_t phase, int i) {
  switch (s.kind) {
  case LoopState::Steps: return steps_at(s.w, phase);
  case LoopState::Tab: return Table(s.a)(phase);
  case LoopState::Mor: {
    s.m += s.dm;
    int32_t ya = Table(s.a)(phase);
    return ya + (int32_t) (((int64_t) (Table(s.b)(phase) - ya) * s.m) >> 16);
  }
  case LoopState::Seq: return s.seq.next(phase);
  case LoopState::BlendCos: return Blend<true>(s.k)(phase);
  case LoopState::BlendOdd: return Blend<false>(s.k)(phase);
  case LoopState::Noise: {
    int64_t y = (int64_t) Sin::lookup(phase) * s.sn[i] + (int64_t) Sin::lookup(phase + (1 << 22)) * s.cs[i];
    return (int32_t) (y >> 24);
  }
  default: return Sin::lookup(phase);
  }
}

// Its samples: each operator in turn, the feedback as Last has it
template <class Last>
static void loop_block(int n, LoopState *st, int32_t *output, bool add,
                       int32_t *fb_buf, int32_t fb_shift, int over) {
  const bool fb = fb_shift < 16;
  Last last(fb_buf, over);
  for (int i = 0; i < _N_; i++) {
    int32_t x = fb ? last.sum(i) >> (fb_shift + 1) : 0;
    for (int k = 0; k < n; k++) {
      LoopState &s = st[k];
      s.gain += s.dgain;
      // (the phase's sums wrap: in unsigned, where that is defined)
      uint32_t p = (uint32_t) s.phase + (uint32_t) x + (uint32_t) (s.in ? s.in[i] : 0);
      int32_t v = loop_at(s, (int32_t) p, i);
      x = (int32_t) (((int64_t) v * (int64_t) s.gain) >> 24);
      s.phase = (int32_t) ((uint32_t) s.phase + (uint32_t) s.freq);
    }
    last.next(i, x);
    output[i] = add ? output[i] + x : x;
  }
  last.done();
}

void FmOpKernel::compute_loop(int n, const LoopOp *ops, int32_t *output, bool add,
                              int32_t *fb_buf, int32_t fb_shift, int over) {
  LoopState st[6];
  if (n < 1 || n > 6)
    return;
  for (int k = 0; k < n; k++) {
    const LoopOp &o = ops[k];
    LoopState &s = st[k];
    s.in = o.input;
    s.phase = o.phase;
    s.freq = o.freq;
    s.gain = o.gain1;
    s.dgain = gain_step(o.gain1, o.gain2);
    if (is_table(o.wave, o.tables)) {
      s.a = o.tables->a;
      s.b = o.tables->b;
      if (s.b == NULL) {
        s.kind = LoopState::Tab;
      } else if (o.tables->seq != NULL) {
        s.kind = LoopState::Seq;
        s.seq.start(o.tables, o.amount);
      } else {
        const Morph morph(o.tables, o.amount);
        s.kind = LoopState::Mor;
        s.m = morph.m;
        s.dm = morph.dm;
      }
    } else if (is_noise(o.wave, o.amount, o.noise)) {
      float sn[_N_ + 4], cs[_N_ + 4];
      noise_scale(o.noise, o.freq, o.amount, o.width, sn, cs, over);
      for (int j = 0; j < _N_; j++) {
        s.sn[j] = (int32_t) (sn[j] * (1 << 24));
        s.cs[j] = (int32_t) (cs[j] * (1 << 24));
      }
      s.kind = LoopState::Noise;
    } else if (is_blend(o.wave, o.amount)) {
      s.k = blend_coeffs(o.wave, o.amount);
      s.kind = o.wave != WaveOdd ? LoopState::BlendCos : LoopState::BlendOdd;
    } else if (o.wave >= 1 && o.wave <= MaxWave) {
      s.kind = LoopState::Steps;
      s.w = o.wave;
    } else {
      s.kind = LoopState::Sine;
    }
  }
  if (over == 1)
    loop_block<FmLast>(n, st, output, add, fb_buf, fb_shift, over);
  else
    loop_block<FmLastOver>(n, st, output, add, fb_buf, fb_shift, over);
}

// compute_loop_many's K loops of N operators each, a sample of each in
// turn (as compute_loop: the feedback off for a shift of 16)
template <int K, int N>
static void compute_loop_k(const FmOpKernel::LoopJob *const *jobs) {
  int32_t gain[K][N], dgain[K][N];
  uint32_t phase[K][N], freq[K][N];     // (they wrap: unsigned, where that is defined)
  int32_t y0[K], y[K], shift[K], mask[K];
  int32_t *out[K];
  for (int k = 0; k < K; k++) {
    const FmOpKernel::LoopJob &j = *jobs[k];
    for (int o = 0; o < N; o++) {
      gain[k][o] = j.gain1[o];
      dgain[k][o] = gain_step(j.gain1[o], j.gain2[o]);
      phase[k][o] = j.phase[o];
      freq[k][o] = j.freq[o];
    }
    y0[k] = j.fb_buf[0];
    y[k] = j.fb_buf[1];
    bool fb = j.fb_shift < 16;
    shift[k] = fb ? j.fb_shift + 1 : 0;
    mask[k] = fb ? -1 : 0;
    out[k] = j.output;
  }
  for (int i = 0; i < _N_; i++) {
    int32_t x[K];
    for (int k = 0; k < K; k++)
      x[k] = ((y0[k] + y[k]) >> shift[k]) & mask[k];
    for (int o = 0; o < N; o++) {
      for (int k = 0; k < K; k++) {
        gain[k][o] += dgain[k][o];
        int32_t v = Sin::lookup((int32_t) (phase[k][o] + (uint32_t) x[k]));
        x[k] = (int32_t) (((int64_t) v * (int64_t) gain[k][o]) >> 24);
        phase[k][o] += freq[k][o];
      }
    }
    for (int k = 0; k < K; k++) {
      y0[k] = y[k];
      y[k] = x[k];
      out[k][i] = x[k];
    }
  }
  for (int k = 0; k < K; k++) {
    jobs[k]->fb_buf[0] = y0[k];
    jobs[k]->fb_buf[1] = y[k];
  }
}

template <int N>
static void compute_loop_n(const FmOpKernel::LoopJob *const *jobs, int count) {
  for (; count >= 4; count -= 4, jobs += 4)
    compute_loop_k<4, N>(jobs);
  if (count == 3)
    compute_loop_k<3, N>(jobs);
  else if (count == 2)
    compute_loop_k<2, N>(jobs);
  else if (count == 1)
    compute_loop_k<1, N>(jobs);
}

void FmOpKernel::compute_loop_many(const LoopJob *jobs, int count) {
  const LoopJob *by_n[24];               // (FmCore::MaxLoopJobs at most)
  for (int n = 1; n <= 6; n++) {
    int c = 0;
    for (int i = 0; i < count && c < 24; i++)
      if (jobs[i].n == n)
        by_n[c++] = &jobs[i];
    switch (n) {
    case 1: compute_loop_n<1>(by_n, c); break;
    case 2: compute_loop_n<2>(by_n, c); break;
    case 3: compute_loop_n<3>(by_n, c); break;
    case 4: compute_loop_n<4>(by_n, c); break;
    case 5: compute_loop_n<5>(by_n, c); break;
    default: compute_loop_n<6>(by_n, c); break;
    }
  }
}

// compute_fb (not adding) for K jobs, a sample of each in turn (their
// outputs one after another: compute_fb_many)
template <int K>
static void compute_fb_k(const FmOpKernel::FbJob *jobs) {
  int32_t *out = jobs[0].output;
  int32_t gain[K], dgain[K], phase[K], freq[K], y0[K], y[K], shift[K];
  for (int k = 0; k < K; k++) {
    const FmOpKernel::FbJob &j = jobs[k];
    gain[k] = j.gain1;
    dgain[k] = gain_step(j.gain1, j.gain2);
    phase[k] = j.phase;
    freq[k] = j.freq;
    y0[k] = j.fb_buf[0];
    y[k] = j.fb_buf[1];
    shift[k] = j.fb_shift + 1;
  }
  for (int i = 0; i < _N_; i++) {
    for (int k = 0; k < K; k++) {
      gain[k] += dgain[k];
      int32_t scaled_fb = (y0[k] + y[k]) >> shift[k];
      y0[k] = y[k];
      int32_t s = Sin::lookup(phase[k] + scaled_fb);
      y[k] = ((int64_t)s * (int64_t)gain[k]) >> 24;
      out[k * _N_ + i] = y[k];
      phase[k] += freq[k];
    }
  }
  for (int k = 0; k < K; k++) {
    jobs[k].fb_buf[0] = y0[k];
    jobs[k].fb_buf[1] = y[k];
  }
}

void FmOpKernel::compute_fb_many(const FbJob *jobs, int n) {
  for (; n >= 4; n -= 4, jobs += 4)
    compute_fb_k<4>(jobs);
  if (n == 3)
    compute_fb_k<3>(jobs);
  else if (n == 2)
    compute_fb_k<2>(jobs);
  else if (n == 1)
    compute_fb_k<1>(jobs);
}

////////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////////
////////////////////////////////////////////////////////////////////////////////////

// Experimental sine wave generators below
#if 0
// Results: accuracy 64.3 mean, 170 worst case
// high accuracy: 5.0 mean, 49 worst case
void FmOpKernel::compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
  int32_t phase = phase0;
#ifdef HIGH_ACCURACY
  int32_t u = Sin::compute10(phase << 6);
  u = ((int64_t)u * gain) >> 30;
  int32_t v = Sin::compute10((phase << 6) + (1 << 28));  // quarter cycle
  v = ((int64_t)v * gain) >> 30;
  int32_t s = Sin::compute10(freq << 6);
  int32_t c = Sin::compute10((freq << 6) + (1 << 28));
#else
  int32_t u = Sin::compute(phase);
  u = ((int64_t)u * gain) >> 24;
  int32_t v = Sin::compute(phase + (1 << 22));  // quarter cycle
  v = ((int64_t)v * gain) >> 24;
  int32_t s = Sin::compute(freq) << 6;
  int32_t c = Sin::compute(freq + (1 << 22)) << 6;
#endif
  for (int i = 0; i < _N_; i++) {
    output[i] = u;
    int32_t t = ((int64_t)v * (int64_t)c - (int64_t)u * (int64_t)s) >> 30;
    u = ((int64_t)u * (int64_t)c + (int64_t)v * (int64_t)s) >> 30;
    v = t;
  }
}
#endif

#if 0
// Results: accuracy 392.3 mean, 15190 worst case (near freq = 0.5)
// for freq < 0.25, 275.2 mean, 716 worst
// high accuracy: 57.4 mean, 7559 worst
//  freq < 0.25: 17.9 mean, 78 worst
void FmOpKernel::compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
  int32_t phase = phase0;
#ifdef HIGH_ACCURACY
  int32_t u = floor(gain * sin(phase * (M_PI / (1 << 23))) + 0.5);
  int32_t v = floor(gain * cos((phase - freq * 0.5) * (M_PI / (1 << 23))) + 0.5);
  int32_t a = floor((1 << 25) * sin(freq * (M_PI / (1 << 24))) + 0.5);
#else
  int32_t u = Sin::compute(phase);
  u = ((int64_t)u * gain) >> 24;
  int32_t v = Sin::compute(phase + (1 << 22) - (freq >> 1));
  v = ((int64_t)v * gain) >> 24;
  int32_t a = Sin::compute(freq >> 1) << 1;
#endif
  for (int i = 0; i < _N_; i++) {
    output[i] = u;
    v -= ((int64_t)a * (int64_t)u) >> 24;
    u += ((int64_t)a * (int64_t)v) >> 24;
  }
}
#endif

#if 0
// Results: accuracy 370.0 mean, 15480 worst case (near freq = 0.5)
// with FRAC_NUM accuracy initialization: mean 1.55, worst 58 (near freq = 0)
// with high accuracy: mean 4.2, worst 292 (near freq = 0.5)
void FmOpKernel::compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
  int32_t phase = phase0;
#ifdef DOUBLE_ACCURACY
  int32_t u = floor((1 << 30) * sin(phase * (M_PI / (1 << 23))) + 0.5);
  FRAC_NUM a_d = sin(freq * (M_PI / (1 << 24)));
  int32_t v = floor((1LL << 31) * a_d * cos((phase - freq * 0.5) *
                    (M_PI / (1 << 23))) + 0.5);
  int32_t aa = floor((1LL << 31) * a_d * a_d + 0.5);
#else
#ifdef HIGH_ACCURACY
  int32_t u = Sin::compute10(phase << 6);
  int32_t v = Sin::compute10((phase << 6) + (1 << 28) - (freq << 5));
  int32_t a = Sin::compute10(freq << 5);
  v = ((int64_t)v * (int64_t)a) >> 29;
  int32_t aa = ((int64_t)a * (int64_t)a) >> 29;
#else
  int32_t u = Sin::compute(phase) << 6;
  int32_t v = Sin::compute(phase + (1 << 22) - (freq >> 1));
  int32_t a = Sin::compute(freq >> 1);
  v = ((int64_t)v * (int64_t)a) >> 17;
  int32_t aa = ((int64_t)a * (int64_t)a) >> 17;
#endif
#endif

  if (aa < 0) aa = (1 << 31) - 1;
  for (int i = 0; i < _N_; i++) {
    gain += dgain;
    output[i] = ((int64_t)u * (int64_t)gain) >> 30;
    v -= ((int64_t)aa * (int64_t)u) >> 29;
    u += v;
  }
}
#endif

#if 0
// Results:: accuracy 112.3 mean, 4262 worst (near freq = 0.5)
// high accuracy 2.9 mean, 143 worst
void FmOpKernel::compute_pure(int32_t *output, int32_t phase0, int32_t freq,
                              int32_t gain1, int32_t gain2, bool add) {
  int32_t dgain = (gain2 - gain1 + (_N_ >> 1)) >> LG_N;
  int32_t gain = gain1;
  int32_t phase = phase0;
#ifdef HIGH_ACCURACY
  int32_t u = Sin::compute10(phase << 6);
  int32_t lastu = Sin::compute10((phase - freq) << 6);
  int32_t a = Sin::compute10((freq << 6) + (1 << 28)) << 1;
#else
  int32_t u = Sin::compute(phase) << 6;
  int32_t lastu = Sin::compute(phase - freq) << 6;
  int32_t a = Sin::compute(freq + (1 << 22)) << 7;
#endif
  if (a < 0 && freq < 256) a = (1 << 31) - 1;
  if (a > 0 && freq > 0x7fff00) a = -(1 << 31);
  for (int i = 0; i < _N_; i++) {
    gain += dgain;
    output[i] = ((int64_t)u * (int64_t)gain) >> 30;
    //output[i] = u;
    int32_t newu = (((int64_t)u * (int64_t)a) >> 30) - lastu;
    lastu = u;
    u = newu;
  }
}
#endif
