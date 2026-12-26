//
// venue_eq.h: an EQ of the output for the room, after everything else (venue.lua)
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
#ifndef _venue_eq_h
#define _venue_eq_h

#include "effect_eq.h"
#include "config.h"
#include <circle/spinlock.h>

// The effects' equalizer (effect_eq.h) on the samples as they go out: after the master volume and after the
// recorder has had them, so a recording is without the room's. Flat, it is out of the path.
class CVenueEQ
{
public:
	CVenueEQ (float fSampleRate);

	// Core 0: a parameter of CEqualizer's, taken at the next chunk
	void SetParameter (unsigned nParam, float fValue);

	// The audio core: nFrames of nChannels interleaved (1 or 2), in place
	void Process (float *pSamples, unsigned nChannels, unsigned nFrames);

private:
	CEqualizer m_EQ;			// the audio core's
	float m_Buffer[2][CConfig::MaxChunkSize];

	CSpinLock m_SpinLock;			// guards what is pending
	float m_fPending[CEqualizer::ParameterUnknown];
	bool m_bPending[CEqualizer::ParameterUnknown];
	volatile bool m_bAny;
};

#endif
