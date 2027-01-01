//
// click.cpp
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
#include "click.h"
#include <math.h>

CClick::CClick (float fSampleRate)
:	m_fSampleRate (fSampleRate)
{
}

bool CClick::Add (float fHz, float fLevel, float fMs, unsigned nDelayUs)
{
	if (!(fHz >= 20 && fHz < m_fSampleRate / 2 && fLevel > 0 && fLevel <= 1 && fMs >= 1 && fMs <= 5000)) return false;
	const TBeep Beep = { (unsigned) (nDelayUs * 1e-6f * m_fSampleRate), fLevel, powf (0.001f, 1000 / (fMs * m_fSampleRate)),
			     0, fHz / m_fSampleRate };
	m_SpinLock.Acquire ();
	const bool bRoom = m_nPending + __atomic_load_n (&m_nSounding, __ATOMIC_RELAXED) < Most;
	if (bRoom)
	{
		m_Pending[m_nPending] = Beep;
		__atomic_store_n (&m_nPending, m_nPending + 1, __ATOMIC_RELAXED);
	}
	m_SpinLock.Release ();
	return bRoom;
}

void CClick::Process (float *pSamples, unsigned nChannels, unsigned nFrames)
{
	if (__atomic_load_n (&m_nPending, __ATOMIC_RELAXED))	// (without the lock: at worst a chunk late)
	{
		m_SpinLock.Acquire ();
		for (TBeep &r : m_Beeps)
		{
			if (r.fLevel == 0 && m_nPending > 0)
			{
				r = m_Pending[m_nPending - 1];
				__atomic_store_n (&m_nPending, m_nPending - 1, __ATOMIC_RELAXED);
				__atomic_store_n (&m_nSounding, m_nSounding + 1, __ATOMIC_RELAXED);
			}
		}
		m_SpinLock.Release ();
	}
	if (m_nSounding == 0) return;

	const unsigned nSides = nChannels > 1 ? 2 : 1;
	unsigned nSounding = 0;
	for (TBeep &r : m_Beeps)
	{
		if (r.fLevel == 0) continue;
		unsigned i = r.nWait < nFrames ? r.nWait : nFrames;
		r.nWait -= i;
		for (; i < nFrames; i++)
		{
			const float f = r.fLevel * sinf (2 * (float) M_PI * r.fPhase);
			for (unsigned c = 0; c < nSides; c++) pSamples[i * nChannels + c] += f;
			r.fPhase += r.fStep;
			if (r.fPhase >= 1) r.fPhase -= 1;
			r.fLevel *= r.fDecay;
		}
		if (r.fLevel < 1e-5f) r.fLevel = 0;
		else nSounding++;
	}
	__atomic_store_n (&m_nSounding, nSounding, __ATOMIC_RELAXED);
}
