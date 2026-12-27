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

// From twice the audio rate down to it: an elliptic half-band filter as two chains of
// allpass sections. At 48 kHz it is flat to 22 kHz, and what would fold onto 0-20 kHz is
// 112 dB down (notes/oversampling.md, where the DX7's engine has the same one). For a synth
// core that makes its sound at twice the rate: one of these a TG. And up again (the plate, effect_plate.h).
class CHalfBand
{
public:
	void Clear (void)	{ memset (m_z, 0, sizeof m_z); }

	// 2 * nFrames samples of pIn into nFrames of pOut (which may be pIn)
	void Process (const float *pIn, float *pOut, unsigned nFrames)
	{
		for (unsigned i = 0; i < nFrames; i++)
		{
			float At[2] = { pIn[2 * i + 1], pIn[2 * i] };
			Chains (At);
			pOut[i] = 0.5f * (At[0] + At[1]);
		}
		Flush ();
	}

	// The other way, with a filter of its own: nFrames samples of pIn into 2 * nFrames of pOut,
	// which may not be pIn
	void Up (const float *pIn, float *pOut, unsigned nFrames)
	{
		for (unsigned i = 0; i < nFrames; i++)
		{
			float At[2] = { pIn[i], pIn[i] };
			Chains (At);
			pOut[2 * i] = At[0];
			pOut[2 * i + 1] = At[1];
		}
		Flush ();
	}

private:
	static const unsigned Sections = 7;

	void Chains (float (&At)[2])
	{
		static const float Coefficient[Sections] =
		{
			0.033397508f, 0.126292939f, 0.260582948f, 0.415885886f,
			0.577350269f, 0.739707378f, 0.908403154f
		};
		// (a section's last output is the next one's last input)
		for (unsigned k = 0; k < Sections; k++)
		{
			const float x = At[k & 1];
			At[k & 1] = m_z[k] + Coefficient[k] * (x - m_z[k + 2]);
			m_z[k] = x;
		}
		m_z[Sections] = At[Sections & 1];
		m_z[Sections + 1] = At[~Sections & 1];
	}

	void Flush (void)
	{
		for (float &z : m_z) if (!(fabsf (z) > 1e-15f)) z = 0;	// (a sound long gone)
	}

	float m_z[Sections + 2] = { 0 };
};

#endif
