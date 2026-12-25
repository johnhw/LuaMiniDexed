//
// neon.h: the loops of dsp.h for a 64-bit Pi, in its vector instructions (dsp.h says what each does)
//
// LuaMiniDexed - FM synthesizer for bare metal Raspberry Pi
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#ifndef _dsp_neon_h
#define _dsp_neon_h

#include <arm_neon.h>
#include <stdint.h>

namespace dsp {
namespace neon {

// pOut[i] = Op (pA[i], pB[i], i + 1), four at a time, 16 a turn of the loop, the last few one at a
// time: nothing past n is read or written, and each sample is reckoned in the same way whatever n
// is. All of a turn is read before any of it is written: pOut may be pA or pB
template <class TOp> static inline void Map (float *pOut, const float *pA, const float *pB, unsigned n, TOp Op)
{
	const float First[4] = { 1.0f, 2.0f, 3.0f, 4.0f };
	float32x4_t I = vld1q_f32 (First);
	const float32x4_t Four = vdupq_n_f32 (4.0f), Eight = vdupq_n_f32 (8.0f), Sixteen = vdupq_n_f32 (16.0f);

	for (; n >= 16; n -= 16, pOut += 16, pA += 16, pB += 16)
	{
		const float32x4_t A0 = vld1q_f32 (pA), A1 = vld1q_f32 (pA + 4), A2 = vld1q_f32 (pA + 8), A3 = vld1q_f32 (pA + 12);
		const float32x4_t B0 = vld1q_f32 (pB), B1 = vld1q_f32 (pB + 4), B2 = vld1q_f32 (pB + 8), B3 = vld1q_f32 (pB + 12);
		const float32x4_t I1 = vaddq_f32 (I, Four), I2 = vaddq_f32 (I, Eight), I3 = vaddq_f32 (I1, Eight);
		vst1q_f32 (pOut, Op (A0, B0, I));
		vst1q_f32 (pOut + 4, Op (A1, B1, I1));
		vst1q_f32 (pOut + 8, Op (A2, B2, I2));
		vst1q_f32 (pOut + 12, Op (A3, B3, I3));
		I = vaddq_f32 (I, Sixteen);
	}

	for (; n >= 4; n -= 4, pOut += 4, pA += 4, pB += 4)
	{
		vst1q_f32 (pOut, Op (vld1q_f32 (pA), vld1q_f32 (pB), I));
		I = vaddq_f32 (I, Four);
	}

	const float32x4_t One = vdupq_n_f32 (1.0f);
	for (; n > 0; n--)
	{
		vst1q_lane_f32 (pOut++, Op (vld1q_dup_f32 (pA++), vld1q_dup_f32 (pB++), I), 0);
		I = vaddq_f32 (I, One);
	}
}

typedef float32x4_t V;

// A product, rounded here: without it the compiler fuses it with the sum it goes into, which rounds
// once where the plain loops' two steps round twice (dsp.h, Mix)
static inline V Rounded (V v)
{
	asm ("" : "+w" (v));
	return v;
}

static inline void Fill (float *pOut, float fValue, unsigned n)
{
	const V Value = vdupq_n_f32 (fValue);
	for (; n >= 8; n -= 8, pOut += 8)
	{
		vst1q_f32 (pOut, Value);
		vst1q_f32 (pOut + 4, Value);
	}
	if (n & 4) { vst1q_f32 (pOut, Value); pOut += 4; }
	if (n & 2) { vst1_f32 (pOut, vget_low_f32 (Value)); pOut += 2; }
	if (n & 1) *pOut = fValue;
}

static inline void Add (float *pOut, const float *pA, const float *pB, unsigned n)
{
	Map (pOut, pA, pB, n, [] (V a, V b, V) { return vaddq_f32 (a, b); });
}

static inline void Subtract (float *pOut, const float *pA, const float *pB, unsigned n)
{
	Map (pOut, pA, pB, n, [] (V a, V b, V) { return vsubq_f32 (a, b); });
}

static inline void Multiply (float *pOut, const float *pA, const float *pB, unsigned n)
{
	Map (pOut, pA, pB, n, [] (V a, V b, V) { return vmulq_f32 (a, b); });
}

static inline void Scale (float *pOut, const float *pIn, float fGain, unsigned n)
{
	Map (pOut, pIn, pIn, n, [=] (V a, V, V) { return vmulq_n_f32 (a, fGain); });
}

static inline void Offset (float *pOut, const float *pIn, float fValue, unsigned n)
{
	const V Value = vdupq_n_f32 (fValue);
	Map (pOut, pIn, pIn, n, [=] (V a, V, V) { return vaddq_f32 (a, Value); });
}

static inline void Mix (float *pSum, const float *pIn, float fGain, unsigned n)
{
	Map (pSum, pSum, pIn, n, [=] (V Sum, V In, V) { return vaddq_f32 (Sum, Rounded (vmulq_n_f32 (In, fGain))); });
}

static inline void MixRamp (float *pSum, const float *pIn, float fFrom, float fTo, unsigned n)
{
	const V From = vdupq_n_f32 (fFrom);
	const float fStep = (fTo - fFrom) / n;
	Map (pSum, pSum, pIn, n, [=] (V Sum, V In, V i)
	{
		return vaddq_f32 (Sum, Rounded (vmulq_f32 (In, vfmaq_n_f32 (From, i, fStep))));
	});
}

static inline void ScaleRamp (float *pBuffer, float fFrom, float fTo, unsigned n)
{
	const V From = vdupq_n_f32 (fFrom), Length = vdupq_n_f32 ((float) n);
	const float fRange = fTo - fFrom;
	Map (pBuffer, pBuffer, pBuffer, n, [=] (V a, V, V i)
	{
		return vmulq_f32 (a, vaddq_f32 (From, vdivq_f32 (vmulq_n_f32 (i, fRange), Length)));
	});
}

static inline void Interleave (float *pOut, const float *pLeft, const float *pRight, float fGain, unsigned nFrames)
{
	for (; nFrames >= 8; nFrames -= 8, pOut += 16, pLeft += 8, pRight += 8)
	{
		const V L0 = vmulq_n_f32 (vld1q_f32 (pLeft), fGain), L1 = vmulq_n_f32 (vld1q_f32 (pLeft + 4), fGain);
		const V R0 = vmulq_n_f32 (vld1q_f32 (pRight), fGain), R1 = vmulq_n_f32 (vld1q_f32 (pRight + 4), fGain);
		vst1q_f32 (pOut, vzip1q_f32 (L0, R0));
		vst1q_f32 (pOut + 4, vzip2q_f32 (L0, R0));
		vst1q_f32 (pOut + 8, vzip1q_f32 (L1, R1));
		vst1q_f32 (pOut + 12, vzip2q_f32 (L1, R1));
	}
	for (; nFrames > 0; nFrames--)
	{
		*pOut++ = *pLeft++ * fGain;
		*pOut++ = *pRight++ * fGain;
	}
}

// (the conversion keeps to 32 bits by itself, and makes a NaN 0)
static inline int32x4_t Q23 (V a)
{
	const int32x4_t Most = vdupq_n_s32 (0x7FFFFF), Least = vdupq_n_s32 (-0x800000);
	return vmaxq_s32 (vminq_s32 (vcvtq_n_s32_f32 (a, 23), Most), Least);
}

static inline void ToQ23 (int32_t *pOut, const float *pIn, unsigned n)
{
	for (; n >= 16; n -= 16, pOut += 16, pIn += 16)
	{
		const V A0 = vld1q_f32 (pIn), A1 = vld1q_f32 (pIn + 4), A2 = vld1q_f32 (pIn + 8), A3 = vld1q_f32 (pIn + 12);
		vst1q_s32 (pOut, Q23 (A0));
		vst1q_s32 (pOut + 4, Q23 (A1));
		vst1q_s32 (pOut + 8, Q23 (A2));
		vst1q_s32 (pOut + 12, Q23 (A3));
	}
	for (; n >= 4; n -= 4, pOut += 4, pIn += 4) vst1q_s32 (pOut, Q23 (vld1q_f32 (pIn)));
	for (; n > 0; n--) vst1q_lane_s32 (pOut++, Q23 (vld1q_dup_f32 (pIn++)), 0);
}

static inline void ToQ15 (int16_t *pOut, const float *pIn, unsigned n)
{
	for (; n >= 8; n -= 8, pOut += 8, pIn += 8)
	{
		const int16x4_t Low = vqmovn_s32 (vcvtq_n_s32_f32 (vld1q_f32 (pIn), 15));
		vst1q_s16 (pOut, vqmovn_high_s32 (Low, vcvtq_n_s32_f32 (vld1q_f32 (pIn + 4), 15)));
	}
	for (; n > 0; n--) *pOut++ = vget_lane_s16 (vqmovn_s32 (vcvtq_n_s32_f32 (vdupq_n_f32 (*pIn++), 15)), 0);
}

} }

#endif
