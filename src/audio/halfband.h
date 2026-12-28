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
		CState z = Load ();
		for (unsigned i = 0; i < nFrames; i++)
		{
			float At[2] = { pIn[2 * i + 1], pIn[2 * i] };
			Chains (c, z, At);
			pOut[i] = 0.5f * (At[0] + At[1]);
		}
		Store (z);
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
		// (before the last, only what would fold onto 0-20 kHz matters)
		static const float c2[3] = { 0.063787837f, 0.266780962f, 0.668548793f };	// -102 dB
		static const float c4[2] = { 0.110301210f, 0.536772124f };			// -102
		static const float c8[2] = { 0.106725608f, 0.530058306f };			// -133
		static const float c16[1] = { 0.333891961f };					// -95
		switch (nTimes)
		{
		case 32: m_16.Down (c16, pWork, pWork, 16 * nFrames);	// fall through
		case 16: m_8.Down (c8, pWork, pWork, 8 * nFrames);	// fall through
		case 8:	 m_4.Down (c4, pWork, pWork, 4 * nFrames);	// fall through
		case 4:	 m_2.Down (c2, pWork, pWork, 2 * nFrames);	// fall through
		case 2:	 m_1.Down (THalveLast::C (), pWork, pWork, nFrames);
		}
		memcpy (pOut, pWork, nFrames * sizeof *pOut);
	}

private:
	CHalving<7> m_1;
	CHalving<3> m_2;
	CHalving<2> m_4, m_8;
	CHalving<1> m_16;
};

#endif
