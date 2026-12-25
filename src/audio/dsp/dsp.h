//
// dsp.h: the loops over buffers of samples that the mixer, the effects, the output and the synth cores share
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
// n is any number, 0 too; nothing past it is read or written, and no buffer need be aligned. Where an
// output may be an input too it says so; any other overlap is not allowed.
//
//   Fill (pOut, fValue, n)
//   Add, Subtract, Multiply (pOut, pA, pB, n)   pOut[i] = pA[i] + pB[i], ...; pOut may be pA or pB
//   Scale (pOut, pIn, fGain, n)                 pOut[i] = pIn[i] * fGain; pOut may be pIn
//   Offset (pOut, pIn, fValue, n)               pOut[i] = pIn[i] + fValue; pOut may be pIn
//   Mix (pSum, pIn, fGain, n)                   pSum[i] += pIn[i] * fGain
//   MixRamp (pSum, pIn, fFrom, fTo, n)          the same, the gain going from the last buffer's, fFrom, to
//                      fTo: a step along at the first sample, there at the last
//   ScaleRamp (pBuffer, fFrom, fTo, n)          pBuffer[i] *= that gain
//   Interleave (pOut, pLeft, pRight, fGain, nFrames)   L, R, L, R, ... times fGain
//   ToQ23, ToQ15 (pOut, pIn, n)                 1.0 as 2^23 (in 32 bits), 2^15, cut towards 0 and kept to
//                      the least and the most there is; a NaN is 0
//   Biquad (pOut, pIn, pCoeffs, pState, n)      a filter of the second order, y = b0 x + b1 x1 + b2 x2 + a1 y1
//                      + a2 y2 (pCoeffs: b0, b1, b2, a1, a2; pState: x2, x1, y2, y1, 0 at first), the
//                      buffers of one signal one after another; pOut may be pIn
//
// Each is there twice, and gives the same: portable.h's, plain C++, for the 32-bit Pis, the tests and tools
// on a computer and the browser; and neon.h's, by hand for a 64-bit Pi. Which one is used is chosen as
// it is built: make DSP_BACKEND=portable has the plain ones on any Pi. In Mix and the ramps a product goes
// into a sum with one rounding on a 64-bit Pi (a fused multiply-add), and two elsewhere: the last bit may
// differ. A test may call either by its own name, dsp::neon::Mix. selftest.h checks both.
//
#ifndef _dsp_h
#define _dsp_h

#include "portable.h"
#if defined (__aarch64__) && defined (__ARM_NEON)
	#include "neon.h"
	#ifndef DSP_PORTABLE
		#define DSP_NEON
	#endif
#endif

namespace dsp {

#ifdef DSP_NEON
using namespace neon;
#else
using namespace portable;
#endif

// (one sample waits for the last: no vectors here)
static inline float RoundedProduct (float fA, float fB)
{
	float f = fA * fB;
#ifdef __aarch64__
	asm ("" : "+w" (f));		// (else the compiler fuses it with the sum)
#endif
	return f;
}

// (the sum's order is the one of Synth_Dexed's four compressors at once, synth-dexed-speed.diff: a TG's
// chunk may go either way)
static inline void Biquad (float *pOut, const float *pIn, const float *pCoeffs, float *pState, unsigned n)
{
	const float b0 = pCoeffs[0], b1 = pCoeffs[1], b2 = pCoeffs[2], a1 = pCoeffs[3], a2 = pCoeffs[4];
	float x2 = pState[0], x1 = pState[1], y2 = pState[2], y1 = pState[3];
	for (unsigned i = 0; i < n; i++)
	{
		const float x = pIn[i];
		const float y = (RoundedProduct (b1, x1) + RoundedProduct (a2, y2))
				+ ((RoundedProduct (b0, x) + RoundedProduct (b2, x2)) + RoundedProduct (a1, y1));
		x2 = x1;
		x1 = x;
		y2 = y1;
		y1 = y;
		pOut[i] = y;
	}
	pState[0] = x2;
	pState[1] = x1;
	pState[2] = y2;
	pState[3] = y1;
}

}

#endif
