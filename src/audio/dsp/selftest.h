//
// selftest.h: the loops of dsp.h against what they should give, on any processor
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
#ifndef _dsp_selftest_h
#define _dsp_selftest_h

// dsp::SelfTest (pWhy, nSize): true if both kinds of each loop there are here (the plain, and those by hand) give
// what they should; else false, and what is wrong in pWhy. At every length from 0 to 67 and some
// longer; with the buffers at any place in memory; with the output an input where that is
// allowed; the samples on either side untouched. tests/host/dsp runs it on a computer, and
// the test "dsp" (tests/lua) in the kernel.

#include "dsp.h"
#include <math.h>
#include <stdio.h>
#include <string.h>

namespace dsp {

struct TLoops
{
	const char *pName;
	void (*pFill) (float *, float, unsigned);
	void (*pTwo[3]) (float *, const float *, const float *, unsigned);
	void (*pOne[2]) (float *, const float *, float, unsigned);
	void (*pMix) (float *, const float *, float, unsigned);
	void (*pMixRamp) (float *, const float *, float, float, unsigned);
	void (*pScaleRamp) (float *, float, float, unsigned);
	void (*pInterleave) (float *, const float *, const float *, float, unsigned);
	void (*pToQ23) (int32_t *, const float *, unsigned);
	void (*pToQ15) (int16_t *, const float *, unsigned);
};

#define DSP_LOOPS(name) { #name, name::Fill, { name::Add, name::Subtract, name::Multiply }, { name::Scale, name::Offset }, \
			  name::Mix, name::MixRamp, name::ScaleRamp, name::Interleave, name::ToQ23, name::ToQ15 }

class CSelfTest
{
public:
	bool Run (char *pWhy, unsigned nSize)
	{
		static const TLoops Loops[] = {
			DSP_LOOPS (portable),
#if defined (__aarch64__) && defined (__ARM_NEON)
			DSP_LOOPS (neon),
#endif
		};
		static const unsigned Longer[] = { 96, 127, 128, 129, 255, 256, 511, Most };
		m_pWhy = pWhy;
		m_nSize = nSize;
		m_bGood = true;
		m_nRandom = 1;
		for (const TLoops &l : Loops)
		{
			for (unsigned n = 0; n < 68; n++) Length (l, n);
			for (unsigned n : Longer) Length (l, n);
			Whole (l);
		}
		Filter ();
		return m_bGood;
	}

private:
	enum { Most = 512, Room = Most + 16, Guard = 6 };

	float Random (void)
	{
		m_nRandom = m_nRandom * 1664525u + 1013904223u;
		return (int32_t) m_nRandom * (1.0f / 2147483648.0f);
	}

	void Check (bool bGood, const char *pLoops, const char *pWhat, unsigned n, unsigned i, double fIs, double fShould)
	{
		if (bGood || !m_bGood) return;
		m_bGood = false;
		snprintf (m_pWhy, m_nSize, "%s %s, %u long, at %u: %d millionths, not %d", pLoops, pWhat, n, i,
			  (int) (fIs * 1e6), (int) (fShould * 1e6));
	}

	// A buffer of random samples (a few 0, a few past full scale), nAt samples past an aligned place
	float *Samples (unsigned nWhich, unsigned nAt)
	{
		float *p = m_Samples[nWhich];
		for (unsigned i = 0; i < Room; i++) p[i] = i % 13 == 5 ? 0.0f : Random () * (i % 7 == 3 ? 3.0f : 0.9f);
		return p + Guard + nAt;
	}

	// pOut as pShould says, to within fNear of its size (0: the same to the bit), and no sample before
	// or after it changed (pWas: as it was, from Guard before)
	void Compare (const TLoops &l, const char *pWhat, const float *pOut, const float *pShould, const float *pWas,
		      unsigned n, float fNear = 0.0f)
	{
		for (unsigned i = 0; i < n; i++)
		{
			const float d = fabsf (pOut[i] - pShould[i]);
			Check (d <= fNear * (1.0f + fabsf (pShould[i])), l.pName, pWhat, n, i, pOut[i], pShould[i]);
		}
		Check (memcmp (pOut - Guard, pWas, Guard * sizeof *pOut) == 0, l.pName, pWhat, n, 0, 0, 0);
		Check (memcmp (pOut + n, pWas + Guard + n, 4 * sizeof *pOut) == 0, l.pName, pWhat, n, n, 0, 0);
	}

	void Length (const TLoops &l, unsigned n)
	{
		const float fNear = 2.4e-7f;		// (two roundings, or one)
		static const char *const Twos[] = { "Add", "Subtract", "Multiply" }, *const Ones[] = { "Scale", "Offset" };
		const unsigned nAtA = n % 4, nAtB = (n / 2) % 4, nAtOut = (n / 3) % 4;
		float *pWas = m_Was, *pShould = m_Should;

		for (unsigned nAlias = 0; nAlias < 3; nAlias++)		// (apart, the output the first, the second)
		{
			for (unsigned k = 0; k < 3; k++)
			{
				float *pA = Samples (0, nAtA), *pB = Samples (1, nAtB);
				float *pOut = nAlias == 0 ? Samples (2, nAtOut) : nAlias == 1 ? pA : pB;
				for (unsigned i = 0; i < n; i++)
					pShould[i] = k == 0 ? pA[i] + pB[i] : k == 1 ? pA[i] - pB[i] : pA[i] * pB[i];
				memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
				l.pTwo[k] (pOut, pA, pB, n);
				Compare (l, Twos[k], pOut, pShould, pWas, n);
			}
		}
		for (unsigned nAlias = 0; nAlias < 2; nAlias++)
		{
			for (unsigned k = 0; k < 2; k++)
			{
				const float f = Random ();
				float *pA = Samples (0, nAtA), *pOut = nAlias == 0 ? Samples (2, nAtOut) : pA;
				for (unsigned i = 0; i < n; i++) pShould[i] = k == 0 ? pA[i] * f : pA[i] + f;
				memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
				l.pOne[k] (pOut, pA, f, n);
				Compare (l, Ones[k], pOut, pShould, pWas, n);
			}
		}

		const float fFrom = Random (), fTo = n % 5 == 0 ? 0.0f : Random ();
		float *pIn = Samples (0, nAtA), *pOut = Samples (2, nAtOut);
		memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
		for (unsigned i = 0; i < n; i++) pShould[i] = pOut[i] + pIn[i] * fTo;
		l.pMix (pOut, pIn, fTo, n);
		Compare (l, "Mix", pOut, pShould, pWas, n, fNear);

		pOut = Samples (2, nAtOut);
		memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
		for (unsigned i = 0; i < n; i++)
			pShould[i] = (float) (pOut[i] + (double) pIn[i] * (fFrom + (double) (fTo - fFrom) * (i + 1) / n));
		l.pMixRamp (pOut, pIn, fFrom, fTo, n);
		Compare (l, "MixRamp", pOut, pShould, pWas, n, 3 * fNear);

		pOut = Samples (2, nAtOut);
		memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
		for (unsigned i = 0; i < n; i++)
			pShould[i] = (float) ((double) pOut[i] * (fFrom + (double) (fTo - fFrom) * (i + 1) / n));
		l.pScaleRamp (pOut, fFrom, fTo, n);
		Compare (l, "ScaleRamp", pOut, pShould, pWas, n, 3 * fNear);

		pOut = Samples (2, nAtOut);
		memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
		for (unsigned i = 0; i < n; i++) pShould[i] = fFrom;
		l.pFill (pOut, fFrom, n);
		Compare (l, "Fill", pOut, pShould, pWas, n);

		const unsigned nFrames = n / 2;
		const float *pLeft = Samples (0, nAtA), *pRight = Samples (1, nAtB);
		pOut = Samples (2, nAtOut);
		memcpy (pWas, pOut - Guard, (n + Guard + 4) * sizeof *pWas);
		for (unsigned i = 0; i < nFrames; i++)
		{
			pShould[2 * i] = pLeft[i] * fFrom;
			pShould[2 * i + 1] = pRight[i] * fFrom;
		}
		l.pInterleave (pOut, pLeft, pRight, fFrom, nFrames);
		Compare (l, "Interleave", pOut, pShould, pWas, 2 * nFrames);
	}

	static int32_t Cut (float f, int32_t nFull)
	{
		const double x = (double) f * nFull;
		return f != f ? 0 : x >= nFull ? nFull - 1 : x < -nFull ? -nFull : (int32_t) x;
	}

	// The whole numbers: random samples, then each of those at an edge at each place of a vector
	void Whole (const TLoops &l)
	{
		const float e = 1.0f / 8388608.0f, h = 1.0f / 32768.0f;
		const float Edges[] = { 0.0f, -0.0f, 1.0f, -1.0f, 1.0f - e / 2, -1.0f + e / 2, 1.0f + 2 * e, -1.0f - 2 * e, e, -e, 0.6f * e, -0.6f * e,
					1.5f * e, -1.5f * e, h, -h, 0.5f * h, -0.5f * h, 1.0f - h, 1.0f - 0.4f * h, -1.0f + 0.4f * h, 255.9f, -256.0f, 256.0f,
					70000.0f, -70000.0f, 1e30f, -1e30f, INFINITY, -INFINITY, NAN, -NAN, 1e-40f };
		const unsigned nEdges = sizeof Edges / sizeof *Edges;
		for (unsigned n = 0; n < 68; n++)
		{
			float *pIn = Samples (0, n % 4);
			for (unsigned i = 0; i < n; i++) if (i % 3 != 0) pIn[i] = Edges[(i + n) % nEdges];
			int32_t Q23[70];
			int16_t Q15[70];
			for (unsigned i = 0; i < 70; i++) Q23[i] = Q15[i] = 77;
			l.pToQ23 (Q23 + 1, pIn, n);
			l.pToQ15 (Q15 + 1, pIn, n);
			for (unsigned i = 0; i < n; i++)
			{
				const int32_t n23 = Cut (pIn[i], 8388608), n15 = Cut (pIn[i], 32768);
				Check (Q23[i + 1] == n23, l.pName, "ToQ23", n, i, Q23[i + 1] * 1e-6, n23 * 1e-6);
				Check (Q15[i + 1] == n15, l.pName, "ToQ15", n, i, Q15[i + 1] * 1e-6, n15 * 1e-6);
			}
			Check (Q23[0] == 77 && Q23[n + 1] == 77, l.pName, "ToQ23: past the end", n, 0, 0, 0);
			Check (Q15[0] == 77 && Q15[n + 1] == 77, l.pName, "ToQ15: past the end", n, 0, 0, 0);
		}
	}

	// The filter: in one piece, in pieces and in place alike, and as reckoned in doubles
	void Filter (void)
	{
		static const float Coeffs[5] = { 0.9f, -1.7f, 0.85f, 1.6f, -0.7f };
		const float *pIn = Samples (0, 1);
		float State[4] = { 0.0f }, Pieces[4] = { 0.0f };
		float *pOut = m_Samples[2], *pPlace = m_Samples[1];
		memcpy (pPlace, pIn, Most * sizeof *pPlace);
		Biquad (pOut, pIn, Coeffs, State, Most);
		for (unsigned i = 0, n = 0; i < Most; i += n, n = n % 9 + 1)
			Biquad (pPlace + i, pPlace + i, Coeffs, Pieces, n < Most - i ? n : Most - i);
		double x1 = 0, x2 = 0, y1 = 0, y2 = 0;
		for (unsigned i = 0; i < Most; i++)
		{
			const double x = pIn[i], y = Coeffs[0] * x + Coeffs[1] * x1 + Coeffs[2] * x2 + Coeffs[3] * y1 + Coeffs[4] * y2;
			x2 = x1;
			x1 = x;
			y2 = y1;
			y1 = y;
			Check (fabs (pOut[i] - y) < 1e-5, "", "Biquad", Most, i, pOut[i], y);
			Check (pOut[i] == pPlace[i], "", "Biquad in pieces", Most, i, pPlace[i], pOut[i]);
		}
	}

	float m_Samples[3][Room], m_Was[Room], m_Should[Room];
	char *m_pWhy;
	unsigned m_nSize;
	bool m_bGood;
	uint32_t m_nRandom;
};

static inline bool SelfTest (char *pWhy, unsigned nSize)
{
	CSelfTest *pTest = new CSelfTest;		// (8 KB: not for a task's stack)
	const bool bGood = pTest->Run (pWhy, nSize);
	delete pTest;
	return bGood;
}

}

#endif
