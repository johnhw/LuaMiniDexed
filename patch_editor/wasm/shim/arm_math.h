// The browser build's stand-in for CMSIS-DSP's arm_math.h: the functions the
// engine and the effects use, as CMSIS's plain C code does them. arm_sin_f32
// and arm_cos_f32 are CMSIS's table interpolation in the Pi build; here they
// are sinf and cosf (the mixer's pan law: differences near 1e-6)
#ifndef _arm_math_h
#define _arm_math_h
#include <stdint.h>
#include <string.h>
#include <math.h>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
typedef float float32_t;
typedef int16_t q15_t;
typedef int32_t q31_t;

static inline void arm_add_f32 (const float32_t *a, const float32_t *b, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = a[i] + b[i]; }
static inline void arm_sub_f32 (const float32_t *a, const float32_t *b, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = a[i] - b[i]; }
static inline void arm_mult_f32 (const float32_t *a, const float32_t *b, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = a[i] * b[i]; }
static inline void arm_scale_f32 (const float32_t *a, float32_t s, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = a[i] * s; }
static inline void arm_offset_f32 (const float32_t *a, float32_t o, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = a[i] + o; }
static inline void arm_fill_f32 (float32_t v, float32_t *d, uint32_t n)
	{ for (uint32_t i = 0; i < n; i++) d[i] = v; }
static inline void arm_copy_f32 (const float32_t *a, float32_t *d, uint32_t n)
	{ memmove (d, a, n * sizeof *d); }
static inline float32_t arm_sin_f32 (float32_t x) { return sinf (x); }
static inline float32_t arm_cos_f32 (float32_t x) { return cosf (x); }
static inline void arm_float_to_q15 (const float32_t *a, q15_t *d, uint32_t n)
{
	for (uint32_t i = 0; i < n; i++)
	{
		float32_t v = a[i] * 32768.0f;
		v += v > 0.0f ? 0.5f : -0.5f;
		d[i] = (q15_t) (v > 32767.0f ? 32767 : v < -32768.0f ? -32768 : (int32_t) v);
	}
}

// Biquads, direct form 1 (Synth_Dexed's compressor)
typedef struct
{
	uint32_t numStages;
	float32_t *pState;
	const float32_t *pCoeffs;
} arm_biquad_casd_df1_inst_f32;

static inline void arm_biquad_cascade_df1_init_f32 (arm_biquad_casd_df1_inst_f32 *S, uint8_t numStages,
						    const float32_t *pCoeffs, float32_t *pState)
{
	S->numStages = numStages;
	S->pCoeffs = pCoeffs;
	memset (pState, 0, 4u * numStages * sizeof *pState);
	S->pState = pState;
}

static inline void arm_biquad_cascade_df1_f32 (const arm_biquad_casd_df1_inst_f32 *S,
					       const float32_t *pSrc, float32_t *pDst, uint32_t n)
{
	const float32_t *c = S->pCoeffs;
	float32_t *s = S->pState;
	const float32_t *in = pSrc;
	for (uint32_t st = 0; st < S->numStages; st++, c += 5, s += 4)
	{
		float32_t x1 = s[0], x2 = s[1], y1 = s[2], y2 = s[3];
		for (uint32_t i = 0; i < n; i++)
		{
			float32_t x0 = in[i];
			float32_t y0 = c[0] * x0 + c[1] * x1 + c[2] * x2 + c[3] * y1 + c[4] * y2;
			x2 = x1; x1 = x0; y2 = y1; y1 = y0;
			pDst[i] = y0;
		}
		s[0] = x1; s[1] = x2; s[2] = y1; s[3] = y2;
		in = pDst;
	}
}
#endif
