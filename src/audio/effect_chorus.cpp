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
#include "common.h"
#include <math.h>

static const float Pi = 3.14159265f;
static const float Sin120 = 0.8660254f;		// sin (120 degrees)
static const float Centre = 0.70710678f;	// the centre tap, in each channel
static const float WetGain = 1.0f / (1.0f + Centre);	// a steady input: unity
static const float GlideTime = 0.05f;		// s, a change of delay or depth (its time constant)

const TEffectParameter CChorus::Parameters[CChorus::ParameterUnknown] =
{
	{ "rate", 0.05f, 5.0f, 0.6f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "depth", 0.0f, 10.0f, 2.0f, 0.1f, "ms", 0, 0 },
	{ "delay", 5.0f, 30.0f, 12.0f, 0.5f, "ms", 0, 0 },
	{ "level", 0.0f, 2.0f, 0.0f, 0.01f, "", 0, 0 },	// off
};

CChorus::CChorus (float fSampleRate)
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
		SetParameter (i, Parameters[i].fDefault);
	}
	Clear ();
}

CChorus::~CChorus (void)
{
}

void CChorus::SetParameter (unsigned nParam, float fValue)
{
	if (nParam >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Parameters[nParam].fMin, Parameters[nParam].fMax);
	m_fParameter[nParam] = fValue;

	switch (nParam)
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

float CChorus::GetParameter (unsigned nParam) const
{
	return nParam < ParameterUnknown ? m_fParameter[nParam] : 0.0f;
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
	m_fDelayTo = fDelay * m_fSampleRate / 1000.0f;
	m_fExcursionTo = fDepth * m_fSampleRate / 1000.0f;
}

void CChorus::Clear (void)
{
	m_Line[0].Clear ();
	m_Line[1].Clear ();
	m_fSin = 0.0f;
	m_fCos = 1.0f;
	m_fDelay = m_fDelayTo;			// silent: nothing to glide
	m_fExcursion = m_fExcursionTo;
	m_bFresh = true;
}

// Where a value on its way to fTo is, fShare of the way on: there, once within a hundredth of a sample
static float Towards (float fFrom, float fTo, float fShare)
{
	return fabsf (fTo - fFrom) < 0.01f ? fTo : fFrom + fShare * (fTo - fFrom);
}

void CChorus::Process (float *pL, float *pR, unsigned nFrames)
{
	// The LFO (a "magic circle" oscillator) drifts slowly in amplitude: set
	// it back to 1 once a block
	float fNorm = 1.0f / sqrtf (m_fSin * m_fSin + m_fCos * m_fCos);
	m_fSin *= fNorm;
	m_fCos *= fNorm;

	float fLevel = m_fLevelApplied * WetGain;
	float fLevelStep = (m_fLevel - m_fLevelApplied) * WetGain / nFrames;

	// The taps glide, in a line over each block (moved at once they click)
	float fDelay = m_fDelay, fExcursion = m_fExcursion;
	float fDelayStep = 0.0f, fExcursionStep = 0.0f;
	if (fDelay != m_fDelayTo || fExcursion != m_fExcursionTo)
	{
		const float fShare = 1.0f - expf (-(float) nFrames / (GlideTime * m_fSampleRate));
		m_fDelay = Towards (fDelay, m_fDelayTo, fShare);
		m_fExcursion = Towards (fExcursion, m_fExcursionTo, fShare);
		fDelayStep = (m_fDelay - fDelay) / nFrames;
		fExcursionStep = (m_fExcursion - fExcursion) / nFrames;
	}

	for (unsigned i = 0; i < nFrames; i++)
	{
		const float fIn = m_bFresh ? (i + 1.0f) / nFrames : 1.0f;
		m_Line[0].Write (fIn * pL[i]);
		m_Line[1].Write (fIn * pR[i]);

		m_fSin += m_fLFOStep * m_fCos;
		m_fCos -= m_fLFOStep * m_fSin;

		// The three phases: 0, 120 and 240 degrees
		float fHalf = -0.5f * m_fSin;
		float fSkew = Sin120 * m_fCos;
		fDelay += fDelayStep;
		fExcursion += fExcursionStep;
		float fMiddleDelay = fDelay + fExcursion * (fHalf + fSkew);
		float fLeft = m_Line[0].TapLinear (fDelay + fExcursion * m_fSin)
				+ Centre * m_Line[0].TapLinear (fMiddleDelay);
		float fRight = m_Line[1].TapLinear (fDelay + fExcursion * (fHalf - fSkew))
				 + Centre * m_Line[1].TapLinear (fMiddleDelay);
		m_Line[0].Advance ();
		m_Line[1].Advance ();

		fLevel += fLevelStep;
		pL[i] += fLevel * fLeft;
		pR[i] += fLevel * fRight;
	}

	m_fLevelApplied = m_fLevel;
	m_bFresh = false;
}
