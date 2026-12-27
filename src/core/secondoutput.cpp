//
// secondoutput.cpp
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
#include "secondoutput.h"
#include <circle/timer.h>
#include <assert.h>
#include "dsp/dsp.h"

CSecondOutput::CSecondOutput (unsigned nSampleRate, unsigned nTakeFrames, bool bRightFirst)
:	m_nSampleRate (nSampleRate),
	m_nTakeFrames (nTakeFrames),
	m_bRightFirst (bRightFirst)
{
}

unsigned CSecondOutput::QueueFrames (unsigned nWriteFrames) const
{
	return CDriftResampler::QueueFrames (nWriteFrames, m_nTakeFrames);
}

void CSecondOutput::Reset (unsigned nWriteFrames)
{
	m_Drift.Reset (CDriftResampler::TargetFrames (nWriteFrames, m_nTakeFrames));
}

void CSecondOutput::Write (const float *pStereo, unsigned nFrames, bool bSwapped)
{
	assert (nFrames <= MaxWriteFrames);

	// the frames waiting, and (for the loop) those and what is left of what was taken last: smooth, where the
	// queue alone steps, and beats against these writes
	unsigned nTicks;
	unsigned nFill = GetFrames (&nTicks);
	unsigned nPlayed = (unsigned) ((uint64_t) (CTimer::GetClockTicks () - nTicks) * m_nSampleRate / CLOCKHZ);
	unsigned nSeen = CDriftResampler::SmoothFill (nFill, nPlayed, m_nTakeFrames);

	// the queue empty (the first write, or it ran dry): silence first, up to the loop's target
	unsigned nSilence = m_Drift.Refill (nFill);
	nFill += nSilence;
	nSeen += nSilence;
	static const int32_t Silence[CDriftResampler::DMAFrames * Channels] = { 0 };
	while (nSilence > 0)
	{
		unsigned n = nSilence < CDriftResampler::DMAFrames ? nSilence : CDriftResampler::DMAFrames;
		Queue (Silence, n);
		nSilence -= n;
	}

	unsigned nOut = m_Drift.Process (pStereo, nFrames, m_Resampled, MaxOut, nSeen);
	m_nFill = nFill;
	m_nFillAvg = m_Drift.FillAverage ();
	m_nPPM = m_Drift.AdjustPPM ();
	m_nDry = m_Drift.DrySpells ();

	dsp::ToQ23 (m_Out, m_Resampled, nOut * Channels);
	if (bSwapped != m_bRightFirst)
	{
		for (unsigned i = 0; i < nOut; i++)
		{
			int32_t l = m_Out[2 * i];
			m_Out[2 * i] = m_Out[2 * i + 1];
			m_Out[2 * i + 1] = l;
		}
	}
	if (!Queue (m_Out, nOut))
	{
		m_nRefused = m_nRefused + 1;
	}
}

void CSecondOutput::GetInfo (md_output_info *pInfo) const
{
	pInfo->fill = m_nFill;
	pInfo->fill_avg = m_nFillAvg;
	pInfo->ppm = m_nPPM;
	pInfo->dry = m_nDry;
	pInfo->refused = m_nRefused;
}
