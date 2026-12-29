//
// secondoutput.h
//
// A second sound output beside the sound device: the same stereo mix, resampled to that output's own clock
// (driftresampler.h), into a queue that it empties. HDMI's (core/minidexed.cpp, notes/hdmi.md) and a USB
// audio interface's (audio/usbsound.h, notes/usb-audio.md).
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
#ifndef _secondoutput_h
#define _secondoutput_h

#include <stdint.h>
#include "driftresampler.h"
#include "luaapi.h"

class CSecondOutput
{
public:
	static const unsigned MaxWriteFrames = 2048;	// (CConfig::MaxChunkSize's)

	// nTakeFrames: what the output takes from the queue at a time. bRightFirst: it wants a frame's right sample first
	CSecondOutput (unsigned nSampleRate, unsigned nTakeFrames, bool bRightFirst);
	virtual ~CSecondOutput (void) {}

	// A chunk of the stereo mix, on core 1; it waits for nothing. bSwapped: its channels are swapped
	void Write (const float *pStereo, unsigned nFrames, bool bSwapped);

	// The counts, on core 0 (each a word that core 1 publishes). "running" is the output's own to say
	void GetInfo (md_output_info *pInfo) const;

protected:
	// The queue's size for writes of nWriteFrames, and the loop at its start: core 1's (or before it runs)
	unsigned QueueFrames (unsigned nWriteFrames) const;
	void Reset (unsigned nWriteFrames);

private:
	// The output's own: the frames queued, and in *pTicks when it last took some; nFrames more, false: no room
	virtual unsigned GetFrames (unsigned *pTicks) = 0;
	virtual bool Queue (const int32_t *pFrames, unsigned nFrames) = 0;

private:
	static const unsigned Channels = CDriftResampler::Channels;
	static const unsigned MaxOut = CDriftResampler::MaxOut (MaxWriteFrames);

	const unsigned m_nSampleRate;
	const unsigned m_nTakeFrames;
	const bool m_bRightFirst;

	// core 1's
	CDriftResampler m_Drift;
	float m_Resampled[MaxOut * Channels];
	int32_t m_Out[MaxOut * Channels];

	// SHARED: core 1 writes, core 0 reads; guard: atomic
	volatile unsigned m_nFill = 0;		// the frames queued at the last write
	volatile unsigned m_nFillAvg = 0;
	volatile int m_nPPM = 0;
	volatile unsigned m_nDry = 0;
	volatile unsigned m_nRefused = 0;	// writes the queue had no room for
};

#endif
