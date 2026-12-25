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

#endif
