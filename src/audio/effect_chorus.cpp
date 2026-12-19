//
// effect_chorus.cpp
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
#include "effect_chorus.h"
#include <math.h>

static const float Pi = 3.14159265f;
static const float Sin120 = 0.8660254f;		// sin (120 degrees)
static const float Centre = 0.70710678f;	// the centre tap, in each channel
static const float WetGain = 1.0f / (1.0f + Centre);	// a steady input: unity

const TEffectParameter CChorus::Parameters[CChorus::ParameterUnknown] =
{
	{ "rate", 0.05f, 5.0f, 0.6f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "depth", 0.0f, 10.0f, 2.0f, 0.1f, "ms", 0, 0 },
	{ "delay", 5.0f, 30.0f, 12.0f, 0.5f, "ms", 0, 0 },
	{ "level", 0.0f, 2.0f, 0.0f, 0.01f, "", 0, 0 },	// off
};

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : fValue > fMax ? fMax : fValue;
}

CChorus::CChorus (float32_t fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_fLevel (0.0f),
	m_fLevelApplied (0.0f)
{
	for (unsigned i = 0; i < 2; i++)
	{
		m_Line[i].Allocate ((unsigned) ((Parameters[ParameterDelay].fMax + Parameters[ParameterDepth].fMax)
					        * fSampleRate / 1000.0f) + 1);
	}

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter ((TParameter) i, Parameters[i].fDefault);
	}
	Clear ();
}

CChorus::~CChorus (void)
{
}

void CChorus::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Parameters[Parameter].fMin, Parameters[Parameter].fMax);
	m_fParameter[Parameter] = fValue;

	switch (Parameter)
	{
	case ParameterRate:
		m_fLFOStep = 2.0f * sinf (Pi * fValue / m_fSampleRate);
		break;

	case ParameterDepth:
	case ParameterDelay:
		ApplyDelay ();
		break;

	case ParameterLevel:
		if (IsOff () && fValue > 0.0f)	// what the line holds is stale
		{
			Clear ();
		}
		m_fLevel = fValue;
		break;

	default:
		break;
	}
}

float CChorus::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

// The taps stay at least 1 ms back
void CChorus::ApplyDelay (void)
{
	float fDelay = m_fParameter[ParameterDelay];
	float fDepth = m_fParameter[ParameterDepth];
	if (fDepth > fDelay - 1.0f)
	{
		fDepth = fDelay - 1.0f;
	}
	m_fDelay = fDelay * m_fSampleRate / 1000.0f;
	m_fExcursion = fDepth * m_fSampleRate / 1000.0f;
}

void CChorus::Clear (void)
{
	m_Line[0].Clear ();
	m_Line[1].Clear ();
	m_fSin = 0.0f;
	m_fCos = 1.0f;
}

void CChorus::Process (float32_t *pL, float32_t *pR, unsigned nFrames)
{
	// The LFO (a "magic circle" oscillator) drifts slowly in amplitude: set
	// it back to 1 once a block
	float32_t fNorm = 1.0f / sqrtf (m_fSin * m_fSin + m_fCos * m_fCos);
	m_fSin *= fNorm;
	m_fCos *= fNorm;

	float32_t fLevel = m_fLevelApplied * WetGain;
	float32_t fLevelStep = (m_fLevel - m_fLevelApplied) * WetGain / nFrames;

	for (unsigned i = 0; i < nFrames; i++)
	{
		m_Line[0].Write (pL[i]);
		m_Line[1].Write (pR[i]);

		m_fSin += m_fLFOStep * m_fCos;
		m_fCos -= m_fLFOStep * m_fSin;

		// The three phases: 0, 120 and 240 degrees
		float32_t fHalf = -0.5f * m_fSin;
		float32_t fSkew = Sin120 * m_fCos;
		float32_t fMiddleDelay = m_fDelay + m_fExcursion * (fHalf + fSkew);
		float32_t fLeft = m_Line[0].TapLinear (m_fDelay + m_fExcursion * m_fSin)
				+ Centre * m_Line[0].TapLinear (fMiddleDelay);
		float32_t fRight = m_Line[1].TapLinear (m_fDelay + m_fExcursion * (fHalf - fSkew))
				 + Centre * m_Line[1].TapLinear (fMiddleDelay);
		m_Line[0].Advance ();
		m_Line[1].Advance ();

		fLevel += fLevelStep;
		pL[i] += fLevel * fLeft;
		pR[i] += fLevel * fRight;
	}

	m_fLevelApplied = m_fLevel;
}
