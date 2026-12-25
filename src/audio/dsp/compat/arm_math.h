//
// arm_math.h: for Synth_Dexed, which was written for ARM's CMSIS-DSP: the names it uses of that library, for
// the loops in dsp.h. (MiniDexed's own code uses dsp.h.)
//
#ifndef _arm_math_h
#define _arm_math_h

#include <math.h>
#include <stdint.h>
#include <string.h>
#include "../dsp.h"

typedef float float32_t;
typedef int16_t q15_t;

static inline void arm_fill_f32 (float fValue, float *pOut, uint32_t n) { dsp::Fill (pOut, fValue, n); }
static inline void arm_sub_f32 (const float *pA, const float *pB, float *pOut, uint32_t n) { dsp::Subtract (pOut, pA, pB, n); }
static inline void arm_mult_f32 (const float *pA, const float *pB, float *pOut, uint32_t n) { dsp::Multiply (pOut, pA, pB, n); }
static inline void arm_scale_f32 (const float *pIn, float fGain, float *pOut, uint32_t n) { dsp::Scale (pOut, pIn, fGain, n); }
static inline void arm_offset_f32 (const float *pIn, float fValue, float *pOut, uint32_t n) { dsp::Offset (pOut, pIn, fValue, n); }
static inline void arm_float_to_q15 (const float *pIn, q15_t *pOut, uint32_t n) { dsp::ToQ15 (pOut, pIn, n); }

struct arm_biquad_casd_df1_inst_f32
{
	uint32_t numStages;
	float *pState;			// four for each stage
	const float *pCoeffs;		// five for each stage
};

static inline void arm_biquad_cascade_df1_init_f32 (arm_biquad_casd_df1_inst_f32 *pFilter, uint8_t nStages,
						    const float *pCoeffs, float *pState)
{
	pFilter->numStages = nStages;
	pFilter->pState = pState;
	pFilter->pCoeffs = pCoeffs;
	memset (pState, 0, 4 * nStages * sizeof *pState);
}

static inline void arm_biquad_cascade_df1_f32 (const arm_biquad_casd_df1_inst_f32 *pFilter,
					       const float *pIn, float *pOut, uint32_t n)
{
	for (uint32_t i = 0; i < pFilter->numStages; i++, pIn = pOut)
	{
		dsp::Biquad (pOut, pIn, pFilter->pCoeffs + 5 * i, pFilter->pState + 4 * i, n);
	}
}

#endif
