//
// venue_eq.cpp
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
#include "venue_eq.h"
#include "dsp/dsp.h"
#include <math.h>
#include <string.h>

CVenueEQ::CVenueEQ (float fSampleRate)
:	m_EQ (fSampleRate)
{
}

void CVenueEQ::SetParameter (unsigned nParam, float fValue)
{
	if (nParam >= CEqualizer::ParameterUnknown || isnan (fValue)) return;
	m_SpinLock.Acquire ();
	m_Pending.Put (nParam, fValue);
	m_SpinLock.Release ();
}

void CVenueEQ::Process (float *pSamples, unsigned nChannels, unsigned nFrames)
{
	if (m_Pending.Any ())
	{
		m_SpinLock.Acquire ();
		const auto Changes = m_Pending.Take ();
		m_SpinLock.Release ();
		for (unsigned i = 0; i < CEqualizer::ParameterUnknown; i++)
		{
			if (Changes.Has (i)) m_EQ.SetParameter (i, Changes.Get (i));
		}
	}
	if (m_EQ.IsOff () || nChannels > 2 || nFrames == 0 || nFrames > CConfig::MaxChunkSize) return;

	float *pL = m_Buffer[0], *pR = m_Buffer[1];
	for (unsigned i = 0; i < nFrames; i++)
	{
		pL[i] = pSamples[nChannels * i];
		pR[i] = pSamples[nChannels * i + nChannels - 1];
	}
	m_EQ.Process (pL, pR, nFrames);
	// (a filter that has something that is no number keeps it, silent, for ever)
	if (!isfinite (pL[nFrames - 1]) || !isfinite (pR[nFrames - 1]))
	{
		m_EQ.Clear ();
		return;
	}
	if (nChannels == 2) dsp::Interleave (pSamples, pL, pR, 1.0f, nFrames);
	else memcpy (pSamples, pL, nFrames * sizeof *pSamples);
}
