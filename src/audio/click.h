//
// click.h: short beeps in the output for who plays: a metronome, a signal (lua/click.lua)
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
#ifndef _click_h
#define _click_h

#include <circle/spinlock.h>

// Sines that begin at once and die away, added after the recorder and the venue EQ have had the sound: no
// recording has them, and they take no note of a TG's. None sounding, a chunk costs a look at a word.
class CClick
{
public:
	static const unsigned Most = 16;	// at once, those that wait for their time too

	CClick (float fSampleRate);

	// Core 0: one of fHz, as loud as fLevel (1: the most there is), 60 dB down after fMs, nDelayUs from the next
	// chunk. False: there are too many
	bool Add (float fHz, float fLevel, float fMs, unsigned nDelayUs);

	// The audio core: added to the first two of nChannels interleaved
	void Process (float *pSamples, unsigned nChannels, unsigned nFrames);

private:
	struct TBeep
	{
		unsigned nWait;			// frames until it begins
		float fLevel, fDecay;		// (0: none); each frame's
		float fPhase, fStep;		// in cycles
	};

	const float m_fSampleRate;
	TBeep m_Beeps[Most] = {};		// the audio core's

	// SHARED: core 0 puts, core 1 takes; guard: lock m_SpinLock
	CSpinLock m_SpinLock;
	TBeep m_Pending[Most];
	unsigned m_nPending = 0;

	// SHARED: core 1 writes, core 0 reads; guard: atomic
	unsigned m_nSounding = 0;
};

#endif
