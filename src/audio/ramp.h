//
// ramp.h: a gain that moves over an audio buffer, so a change does not click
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
#ifndef _ramp_h
#define _ramp_h

#include "dsp/dsp.h"

// The gain of sample i of a buffer whose gain goes from fFrom (the last
// buffer's) to fTo
static inline float RampGain (float fFrom, float fTo, unsigned i, unsigned nFrames)
{
	return fFrom == fTo ? fTo : fFrom + (fTo - fFrom) * (i + 1) / nFrames;
}

static inline void ScaleRamp (float *pBuffer, unsigned nFrames, float fFrom, float fTo)
{
	if (fFrom == fTo)
	{
		dsp::Scale (pBuffer, pBuffer, fTo, nFrames);
	}
	else
	{
		dsp::ScaleRamp (pBuffer, fFrom, fTo, nFrames);
	}
}

// After an effect is cleared, its input comes in over Frames frames: its lines and
// filters start from silence, and a sound arriving at once would click (a flanger's
// or a chorus's delay brings it in a step). Clear(); Gain(i) for the block's frame i;
// Done(n) after the block
class CFadeIn
{
public:
	static const unsigned Frames = 256;

	CFadeIn (void) : m_nDone (0) {}
	void Clear (void) { m_nDone = 0; }
	float Gain (unsigned nFrame) const
	{
		const unsigned n = m_nDone + nFrame + 1;
		return n >= Frames ? 1.0f : (float) n / Frames;
	}
	void Done (unsigned nFrames) { m_nDone = m_nDone + nFrames < Frames ? m_nDone + nFrames : Frames; }

private:
	unsigned m_nDone;		// frames since the clear, up to Frames
};

#endif
