//
// effect_drive.cpp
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
#include "effect_drive.h"
#include "common.h"
#include <math.h>

const TEffectParameter CDrive::Parameters[] = { DRIVE_PARAMETERS (EFFECT_ROW) };

CDrive::CDrive (float fSampleRate)
{
	for (unsigned c = 0; c < 2; c++)
	{
		m_Channel[c].init (fSampleRate);
	}
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter (i, Parameters[i].fDefault);
	}
}

void CDrive::SetParameter (unsigned nParam, float fValue)
{
	if (nParam >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Parameters[nParam].fMin, Parameters[nParam].fMax);
	m_fParameter[nParam] = fValue;

	if (nParam == ParameterGain)
	{
		m_Channel[0].Want = m_Channel[1].Want = fValue;
	}
}

float CDrive::GetParameter (unsigned nParam) const
{
	return nParam < ParameterUnknown ? m_fParameter[nParam] : 0.0f;
}

void CDrive::Clear (void)
{
	m_Channel[0].stop ();
	m_Channel[1].stop ();
}

void CDrive::Process (float *pL, float *pR, unsigned nFrames)
{
	m_Channel[0].process (pL, (uint16_t) nFrames);
	m_Channel[1].process (pR, (uint16_t) nFrames);
}
