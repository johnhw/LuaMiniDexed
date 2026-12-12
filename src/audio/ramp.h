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

#include <arm_math.h>

// The gain of sample i of a buffer whose gain goes from fFrom (the last
// buffer's) to fTo
static inline float32_t RampGain (float32_t fFrom, float32_t fTo, unsigned i, unsigned nFrames)
{
	return fFrom == fTo ? fTo : fFrom + (fTo - fFrom) * (i + 1) / nFrames;
}

static inline void ScaleRamp (float32_t *pBuffer, unsigned nFrames, float32_t fFrom, float32_t fTo)
{
	if (fFrom == fTo)
	{
		arm_scale_f32 (pBuffer, fTo, pBuffer, nFrames);
		return;
	}

	for (unsigned i = 0; i < nFrames; i++)
	{
		pBuffer[i] *= RampGain (fFrom, fTo, i, nFrames);
	}
}

#endif
