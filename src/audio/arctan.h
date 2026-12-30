//
// arctan.h
//
// The classic filter's atanf (tgfilter.cpp), for one side or both at once
//
#ifndef _arctan_h
#define _arctan_h

#include <math.h>
#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif

// Left and right, side by side: what takes a V in tgfilter.cpp takes a float, or these two
typedef float Two __attribute__((vector_size(8)));

// atanf, in line and two at once: the library's own steps for up to 7 / 16 (newlib's
// atanf; no sum is fused there, nor in vmla and vmls), past which
// the library's is called. The same bits, for every float: tests/lua/filters.lua
#if defined(__aarch64__) && defined(__ARM_NEON)
static inline Two arctan(Two in) {
  const float32x2_t x = (float32x2_t) in, size = vabs_f32(x);
  if (__builtin_expect(!(size[0] < 0.4375f && size[1] < 0.4375f), 0))
    return (Two) { atanf(in[0]), atanf(in[1]) };
  auto more = [] (float a, float32x2_t sum, float32x2_t w) { return vmla_f32(vdup_n_f32(a), sum, w); };
  const float32x2_t z = vmul_f32(x, x), w = vmul_f32(z, z);
  const float32x2_t odd = more(3.3333334327e-01f, more(1.4285714924e-01f, more(9.0908870101e-02f,
                          more(6.6610731184e-02f, more(4.9768779427e-02f, vdup_n_f32(1.6285819933e-02f), w), w), w), w), w);
  const float32x2_t even = more(-2.0000000298e-01f, more(-1.1111110449e-01f, more(-7.6918758452e-02f,
                           more(-5.8335702866e-02f, vdup_n_f32(-3.6531571299e-02f), w), w), w), w);
  const float32x2_t y = vmls_f32(x, x, vmla_f32(vmul_f32(even, w), odd, z));
  return (Two) vbsl_f32(vclt_f32(size, vdup_n_f32(0x1p-29f)), x, y);    // (so small: itself)
}
static inline float arctan(float x) { return arctan((Two) { x, 0 })[0]; }
#else
static inline Two arctan(Two x) { return (Two) { atanf(x[0]), atanf(x[1]) }; }
static inline float arctan(float x) { return atanf(x); }
#endif

#endif
