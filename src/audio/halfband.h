//
// halfband.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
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
#ifndef _halfband_h
#define _halfband_h

#include <math.h>
#include <stdint.h>
#include <string.h>

// Down from a higher rate to the audio rate, by halves: each an elliptic half-band filter as two chains of allpass
// sections, by Valenzuela and Constantinides's method, as Laurent de Soras's HIIR designs them (notes/oversampling.md).
// The one way down of every synth core, the DX7's too.

// One of them, of N sections. The coefficients are those of the two chains in turn
template <unsigned N> class CHalving
{
public:
	void Clear (void)	{ memset (m_z, 0, sizeof m_z); }

	// 2 * nFrames samples of pIn into nFrames of pOut (which may be pIn)
	void Down (const float (&c)[N], const float *pIn, float *pOut, unsigned nFrames)
	{
		// (a filter of few sections: one sound gains nothing by the two sides' way, and loses by its loads)
		if (N <= 3 || nFrames < Stages) DownPlain (c, pIn, pOut, nFrames);
		else DownTwo (c, *this, *this, pIn, pIn, pOut, pOut, nFrames);
	}
	// As it is meant, a section after another
	void DownPlain (const float (&c)[N], const float *pIn, float *pOut, unsigned nFrames)
	{
		CState z = Load ();
		for (unsigned i = 0; i < nFrames; i++)
		{
			float At[2] = { pIn[2 * i + 1], pIn[2 * i] };
			Chains (c, z, At);
			pOut[i] = 0.5f * (At[0] + At[1]);
		}
		Store (z);
	}
	// The same samples, of two sounds, left and right, in less time than one: Stages frames at least. rLeft and rRight may be
	// one, with the same sound.
	// The two chains go side by side: a section of each is a stage. And the stages are at work on a frame each, one behind the
	// other, as a stage waits for its own last output, and else for the stage before it too
	static void DownTwo (const float (&c)[N], CHalving &rLeft, CHalving &rRight, const float *pLeft, const float *pRight,
			     float *pOutLeft, float *pOutRight, unsigned nFrames)
	{
		struct TStage { V4 fIn, fOut; } z[Stages];	// (what each was given last, and gave)
		V4 fBy[Stages], fLast[Stages];
		const float *l = rLeft.m_z, *r = rRight.m_z;
		for (unsigned s = 0; s < Stages; s++)
		{
			const unsigned k = 2 * s, o = k + 1 < N ? k + 1 : k;	// (the last may be of one chain: the other half does nothing)
			fBy[s] = (V4) { c[k], c[o], c[k], c[o] };
			z[s].fIn = (V4) { l[k], l[k + 1], r[k], r[k + 1] };
			z[s].fOut = (V4) { l[k + 2], l[o + 2], r[k + 2], r[o + 2] };
		}
		// (the one chain's end; and the other's, which a last stage of one section has only been given)
		TStage &rEnd = z[Stages - 1];
		const V4 &fEven = rEnd.fOut, &fOdd = N % 2 != 0 ? rEnd.fIn : rEnd.fOut;
		auto Step = [&] (V4 x, unsigned nTo = Stages)
		{
			#pragma GCC unroll 4
			for (unsigned s = nTo; s-- > 0;)
			{
				const V4 fIn = s > 0 ? z[s - 1].fOut : x;
				z[s].fOut = z[s].fIn + fBy[s] * (fIn - z[s].fOut);
				z[s].fIn = fIn;
			}
		};
		auto Read = [&] (unsigned i) { return (V4) { pLeft[2 * i + 1], pLeft[2 * i], pRight[2 * i + 1], pRight[2 * i] }; };
		auto Write = [&] (unsigned i)
		{
			pOutLeft[i] = 0.5f * (fEven[0] + fOdd[1]);
			pOutRight[i] = 0.5f * (fEven[2] + fOdd[3]);
		};
		unsigned i = 0, nOut = 0;
		#pragma GCC unroll 4
		for (; i < Stages - 1; i++) Step (Read (i), i + 1);	// (as many as have a frame yet)
		for (; i + 2 <= nFrames; i += 2, nOut += 2)
		{
			V4 a, b, e[2], o[2];
			memcpy (&a, pLeft + 2 * i, sizeof a);
			memcpy (&b, pRight + 2 * i, sizeof b);
			a = __builtin_shuffle (a, a, (I4) { 1, 0, 3, 2 });
			b = __builtin_shuffle (b, b, (I4) { 1, 0, 3, 2 });
			Step (__builtin_shuffle (a, b, (I4) { 0, 1, 4, 5 }));
			e[0] = fEven, o[0] = fOdd;
			Step (__builtin_shuffle (a, b, (I4) { 2, 3, 6, 7 }));
			e[1] = fEven, o[1] = fOdd;
			const V4 y = 0.5f * (__builtin_shuffle (e[0], e[1], (I4) { 0, 4, 2, 6 }) + __builtin_shuffle (o[0], o[1], (I4) { 1, 5, 3, 7 }));
			const V2 yl = { y[0], y[1] }, yr = { y[2], y[3] };
			memcpy (pOutLeft + nOut, &yl, sizeof yl);
			memcpy (pOutRight + nOut, &yr, sizeof yr);
		}
		if (i < nFrames) Step (Read (i)), Write (nOut++);
		// (and the last frames out: each stage is taken as its last one left it)
		fLast[0] = z[0].fIn;
		#pragma GCC unroll 4
		for (unsigned s = 1; s < Stages; s++)
		{
			Step ((V4) { 0, 0, 0, 0 });
			Write (nOut++);
			fLast[s] = z[s].fIn;
		}
		auto Keep = [] (float f) { return fabsf (f) > 1e-15f ? f : 0; };	// (a sound long gone)
		for (unsigned k = 0; k < N + 2; k++)
		{
			const V4 &f = k < 2 * Stages ? fLast[k / 2] : rEnd.fOut;
			rLeft.m_z[k] = Keep (f[k % 2]), rRight.m_z[k] = Keep (f[2 + k % 2]);
		}
	}

	// The other way, with a filter of its own: nFrames samples of pIn into 2 * nFrames of pOut,
	// which may not be pIn
	void Up (const float (&c)[N], const float *pIn, float *pOut, unsigned nFrames)
	{
		CState z = Load ();
		for (unsigned i = 0; i < nFrames; i++)
		{
			float At[2] = { pIn[i], pIn[i] };
			Chains (c, z, At);
			pOut[2 * i] = At[0];
			pOut[2 * i + 1] = At[1];
		}
		Store (z);
	}

private:
	static const unsigned Stages = (N + 1) / 2;
	typedef float V2 __attribute__ ((vector_size (8)));
	typedef float V4 __attribute__ ((vector_size (16)));
	typedef int32_t I4 __attribute__ ((vector_size (16)));

	// (a section's last output is the next one's last input: each chain has one state more than it has sections)
	struct CState { float z[N + 2]; };		// (a copy while it runs: in registers)
	CState Load (void) const	{ CState s; memcpy (s.z, m_z, sizeof m_z); return s; }
	void Store (const CState &s)
	{
		for (unsigned k = 0; k < N + 2; k++) m_z[k] = fabsf (s.z[k]) > 1e-15f ? s.z[k] : 0;	// (a sound long gone)
	}
	static inline void Chains (const float (&c)[N], CState &s, float (&At)[2])
	{
		for (unsigned k = 0; k < N; k++)
		{
			const float x = At[k & 1];
			At[k & 1] = s.z[k] + c[k] * (x - s.z[k + 2]);
			s.z[k] = x;
		}
		s.z[N] = At[N & 1];
		s.z[N + 1] = At[~N & 1];
	}

	float m_z[N + 2] = { 0 };
};

// The last halving's coefficients. At 48 kHz it is flat to 22 kHz, and what would fold onto 0-20 kHz is
// 112 dB down; 24-28 kHz folds onto 20-24
struct THalveLast
{
	static const float (&C (void))[7]
	{
		static const float c[7] = { 0.033397508f, 0.126292939f, 0.260582948f, 0.415885886f, 0.577350269f, 0.739707378f, 0.908403154f };
		return c;
	}
};

// Twice the audio rate, down to it and up again (the plate, effect_plate.h: each way with one of its own)
class CHalfBand
{
public:
	void Clear (void)	{ m_Halving.Clear (); }
	void Process (const float *pIn, float *pOut, unsigned nFrames)	{ m_Halving.Down (THalveLast::C (), pIn, pOut, nFrames); }
	void Up (const float *pIn, float *pOut, unsigned nFrames)	{ m_Halving.Up (THalveLast::C (), pIn, pOut, nFrames); }

private:
	CHalving<7> m_Halving;
};

// 2, 4, 8, 16 or 32 times the audio rate, down to it (engine.oversampling). What folds onto 0-20 kHz is 95 dB down
// or more
#define HALVINGS(HALVE)					\
	switch (nTimes)					\
	{						\
	case 32: HALVE (m_16, C16 (), 16);	/* fall through */ \
	case 16: HALVE (m_8, C8 (), 8);		/* fall through */ \
	case 8:	 HALVE (m_4, C4 (), 4);		/* fall through */ \
	case 4:	 HALVE (m_2, C2 (), 2);		/* fall through */ \
	case 2:	 HALVE (m_1, THalveLast::C (), 1);		\
	}
class CDownsample
{
public:
	static const unsigned Most = 32;

	// nWanted as this can do it: the power of two there or below, 1 to Most
	static unsigned Times (unsigned nWanted)
	{
		unsigned n = 1;
		while (2 * n <= nWanted && n < Most) n *= 2;
		return n;
	}

	void Clear (void)	{ m_1.Clear (), m_2.Clear (), m_4.Clear (), m_8.Clear (), m_16.Clear (); }

	// nFrames * nTimes samples of pWork, which is used up, into nFrames of pOut
	void Process (float *pWork, float *pOut, unsigned nFrames, unsigned nTimes)
	{
		#define HALVE(m, c, n)	m.Down (c, pWork, pWork, (n) * nFrames)
		HALVINGS (HALVE)
		#undef HALVE
		memcpy (pOut, pWork, nFrames * sizeof *pOut);
	}
	// The same for two sounds, in less time than one after the other
	static void ProcessTwo (CDownsample &rLeft, CDownsample &rRight, float *pLeft, float *pRight, float *pOutLeft, float *pOutRight,
				unsigned nFrames, unsigned nTimes)
	{
		#define HALVE(m, c, n)	decltype (rLeft.m)::DownTwo (c, rLeft.m, rRight.m, pLeft, pRight, pLeft, pRight, (n) * nFrames)
		HALVINGS (HALVE)
		#undef HALVE
		memcpy (pOutLeft, pLeft, nFrames * sizeof *pOutLeft);
		memcpy (pOutRight, pRight, nFrames * sizeof *pOutRight);
	}

private:
	CHalving<7> m_1;
	CHalving<3> m_2;
	CHalving<2> m_4, m_8;
	CHalving<1> m_16;

	// Before the last, only what would fold onto 0-20 kHz matters: -102, -102, -133 and -95 dB
	static const float (&C2 (void))[3]	{ static const float c[3] = { 0.063787837f, 0.266780962f, 0.668548793f }; return c; }
	static const float (&C4 (void))[2]	{ static const float c[2] = { 0.110301210f, 0.536772124f }; return c; }
	static const float (&C8 (void))[2]	{ static const float c[2] = { 0.106725608f, 0.530058306f }; return c; }
	static const float (&C16 (void))[1]	{ static const float c[1] = { 0.333891961f }; return c; }
};
#undef HALVINGS

#endif
