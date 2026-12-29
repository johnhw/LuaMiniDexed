//
// nullsoundbasedevice.cpp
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
#include "nullsoundbasedevice.h"
#include <circle/timer.h>
#include <assert.h>

CNullSoundBaseDevice *CNullSoundBaseDevice::s_pThis = 0;
boolean CNullSoundBaseDevice::s_bHandlerRegistered = FALSE;

CNullSoundBaseDevice::CNullSoundBaseDevice (unsigned nSampleRate, unsigned nChunkSize)
:	CSoundBaseDevice (SoundFormatSigned24_32, 0, nSampleRate),
	m_nSampleRate (nSampleRate),
	m_nChunkSize (nChunkSize / 2 > 0 ? nChunkSize / 2 : 1),
	m_bActive (FALSE),
	m_nLastTicks (0),
	m_nFrameRemainder (0)
{
	m_pBuffer = new u32[m_nChunkSize * 2];
	assert (m_pBuffer != 0);

	assert (s_pThis == 0);
	s_pThis = this;
}

CNullSoundBaseDevice::~CNullSoundBaseDevice (void)
{
	m_bActive = FALSE;
	s_pThis = 0;

	delete [] m_pBuffer;
}

boolean CNullSoundBaseDevice::Start (void)
{
	m_nLastTicks = CTimer::GetClockTicks64 ();
	m_nFrameRemainder = 0;
	m_bActive = TRUE;

	if (!s_bHandlerRegistered)
	{
		// handlers cannot be unregistered, so this is done once
		CTimer::Get ()->RegisterPeriodicHandler (PeriodicHandler);
		s_bHandlerRegistered = TRUE;
	}

	return TRUE;
}

void CNullSoundBaseDevice::Cancel (void)
{
	m_bActive = FALSE;
}

boolean CNullSoundBaseDevice::IsActive (void) const
{
	return m_bActive;
}

void CNullSoundBaseDevice::PeriodicHandler (void)
{
	if (s_pThis != 0)
	{
		s_pThis->Update ();
	}
}

// called from the timer IRQ (HZ times per second) on core 0
void CNullSoundBaseDevice::Update (void)
{
	if (!m_bActive)
	{
		return;
	}

	u64 nTicks = CTimer::GetClockTicks64 ();	// 1 MHz
	u64 nElapsed = nTicks - m_nLastTicks;
	m_nLastTicks = nTicks;

	u64 nScaled = nElapsed * m_nSampleRate + m_nFrameRemainder;
	unsigned nFrames = nScaled / CLOCKHZ;
	m_nFrameRemainder = nScaled % CLOCKHZ;

	// do not try to catch up more than ~100 ms after a stall
	if (nFrames > m_nSampleRate / 10)
	{
		nFrames = m_nSampleRate / 10;
	}

	while (nFrames > 0)
	{
		unsigned nChunk = nFrames < m_nChunkSize ? nFrames : m_nChunkSize;

		// GetChunk() takes the size in words (2 per stereo frame) and
		// returns 0 if the queue is empty (underrun, nothing to discard)
		if (GetChunk (m_pBuffer, nChunk * 2) == 0)
		{
			break;
		}
#ifdef HOST_KERNEL
		extern void HostSound (const u32 *pWords, unsigned nWords, unsigned nRate);
		HostSound (m_pBuffer, nChunk * 2, m_nSampleRate);	// (tests/hostkernel/panel.cpp: HOST_WAV)
#endif

		nFrames -= nChunk;
	}
}
