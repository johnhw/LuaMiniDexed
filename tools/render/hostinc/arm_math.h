// Host stand-in for CMSIS's arm_math.h: what Synth_Dexed, the mixer and
// the effects use (tools/render)
#ifndef _arm_math_h
#define _arm_math_h
#include <string.h>
#include <math.h>
#include <stdint.h>
typedef float float32_t;
typedef int16_t q15_t;
typedef bool boolean;
typedef struct { uint32_t numStages; float32_t *pState; const float32_t *pCoeffs; } arm_biquad_casd_df1_inst_f32;
static inline void arm_biquad_cascade_df1_init_f32(arm_biquad_casd_df1_inst_f32 *S, uint8_t n, const float32_t *c, float32_t *st)
{ S->numStages = n; S->pCoeffs = c; S->pState = st; memset(st, 0, 4 * n * sizeof(float32_t)); }
static inline void arm_biquad_cascade_df1_f32(const arm_biquad_casd_df1_inst_f32 *S, const float32_t *in, float32_t *out, uint32_t n)
{
	const float32_t *src = in;
	for (uint32_t s = 0; s < S->numStages; s++) {
		const float32_t *c = S->pCoeffs + 5 * s; float32_t *st = S->pState + 4 * s;
		float32_t x1 = st[0], x2 = st[1], y1 = st[2], y2 = st[3];
		for (uint32_t i = 0; i < n; i++) {
			float32_t x = src[i], y = c[0]*x + c[1]*x1 + c[2]*x2 + c[3]*y1 + c[4]*y2;
			x2 = x1; x1 = x; y2 = y1; y1 = y; out[i] = y;
		}
		st[0] = x1; st[1] = x2; st[2] = y1; st[3] = y2; src = out;
	}
}
static inline void arm_fill_f32(float32_t v, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = v; }
static inline void arm_float_to_q15(const float32_t *s, q15_t *d, uint32_t n)
{ for (uint32_t i = 0; i < n; i++) { float v = s[i] * 32768.0f; d[i] = v > 32767 ? 32767 : v < -32768 ? -32768 : (q15_t) v; } }
static inline void arm_mult_f32(const float32_t *a, const float32_t *b, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = a[i] * b[i]; }
static inline void arm_offset_f32(const float32_t *a, float32_t o, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = a[i] + o; }
static inline void arm_scale_f32(const float32_t *a, float32_t k, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = a[i] * k; }
static inline void arm_sub_f32(const float32_t *a, const float32_t *b, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = a[i] - b[i]; }
static inline void arm_add_f32(const float32_t *a, const float32_t *b, float32_t *d, uint32_t n) { for (uint32_t i = 0; i < n; i++) d[i] = a[i] + b[i]; }
static inline void arm_copy_f32(const float32_t *a, float32_t *d, uint32_t n) { memmove(d, a, n * sizeof *d); }
static inline float32_t arm_sin_f32(float32_t x) { return sinf(x); }
static inline float32_t arm_cos_f32(float32_t x) { return cosf(x); }
#endif
