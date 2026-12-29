//
// nullsoundbasedevice.h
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
#ifndef _nullsoundbasedevice_h
#define _nullsoundbasedevice_h

#include <circle/sound/soundbasedevice.h>
#include <circle/types.h>

// Sound device without hardware (sound.device = "null" in minidexed.lua).
// Samples written to the queue are consumed and discarded at the
// configured sample rate, paced by the system timer. Useful for running
// MiniDexed in QEMU, which does not emulate the PWM/I2S/HDMI audio
// hardware, or for testing without a DAC.
class CNullSoundBaseDevice : public CSoundBaseDevice
{
public:
	CNullSoundBaseDevice (unsigned nSampleRate, unsigned nChunkSize);
	~CNullSoundBaseDevice (void);

	boolean Start (void) override;
	void Cancel (void) override;
	boolean IsActive (void) const override;

private:
	void Update (void);
	static void PeriodicHandler (void);

private:
	unsigned m_nSampleRate;
	unsigned m_nChunkSize;		// in frames
	u32 *m_pBuffer;			// m_nChunkSize stereo frames
	// SHARED: core 0 sets, its timer's interrupt reads; guard: atomic
	volatile boolean m_bActive;
	u64 m_nLastTicks;
	u64 m_nFrameRemainder;		// fractional frames, scaled by 1000000

	static CNullSoundBaseDevice *s_pThis;
	static boolean s_bHandlerRegistered;
};

#endif
