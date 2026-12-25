//
// portable.h: the loops of dsp.h in plain C++, for any processor (dsp.h says what each does)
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
#ifndef _dsp_portable_h
#define _dsp_portable_h

#include <stdint.h>

namespace dsp {
namespace portable {

static inline void Fill (float *pOut, float fValue, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = fValue;
}

static inline void Add (float *pOut, const float *pA, const float *pB, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = pA[i] + pB[i];
}

static inline void Subtract (float *pOut, const float *pA, const float *pB, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = pA[i] - pB[i];
}

static inline void Multiply (float *pOut, const float *pA, const float *pB, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = pA[i] * pB[i];
}

static inline void Scale (float *pOut, const float *pIn, float fGain, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = pIn[i] * fGain;
}

static inline void Offset (float *pOut, const float *pIn, float fValue, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = pIn[i] + fValue;
}

static inline void Mix (float *pSum, const float *pIn, float fGain, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pSum[i] += pIn[i] * fGain;
}

static inline void MixRamp (float *pSum, const float *pIn, float fFrom, float fTo, unsigned n)
{
	const float fStep = (fTo - fFrom) / n;
	for (unsigned i = 0; i < n; i++) pSum[i] += pIn[i] * (fFrom + fStep * (i + 1));
}

static inline void ScaleRamp (float *pBuffer, float fFrom, float fTo, unsigned n)
{
	const float fStep = (fTo - fFrom) / n;
	for (unsigned i = 0; i < n; i++) pBuffer[i] *= fFrom + fStep * (i + 1);
}

static inline void Interleave (float *pOut, const float *pLeft, const float *pRight, float fGain, unsigned nFrames)
{
	for (unsigned i = 0; i < nFrames; i++)
	{
		pOut[2 * i] = pLeft[i] * fGain;
		pOut[2 * i + 1] = pRight[i] * fGain;
	}
}

// A sample as a whole number of Bits bits
template <unsigned Bits> static inline int32_t ToWhole (float fSample)
{
	const float fFull = (float) (1 << (Bits - 1));
	const float f = fSample * fFull;
	return f >= fFull ? (1 << (Bits - 1)) - 1 : f >= -fFull ? (int32_t) f : f < 0.0f ? -(1 << (Bits - 1)) : 0;
}

static inline void ToQ23 (int32_t *pOut, const float *pIn, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = ToWhole<24> (pIn[i]);
}

static inline void ToQ15 (int16_t *pOut, const float *pIn, unsigned n)
{
	for (unsigned i = 0; i < n; i++) pOut[i] = (int16_t) ToWhole<16> (pIn[i]);
}

} }

#endif
