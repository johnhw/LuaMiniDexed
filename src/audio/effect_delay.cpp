//
// effect_delay.cpp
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
#include "effect_delay.h"
#include <math.h>
#include <string.h>
#include <assert.h>

static const float Pi = 3.14159265f;
static const float GlideTime = 0.05f;	// s: a change of time takes about this

static const struct
{
	float fMin;
	float fMax;
	float fDefault;
}
Range[CFeedbackDelay::ParameterUnknown] =
{
	{ 1.0f, 2000.0f, 375.0f },	// TimeLeft (ms)
	{ 1.0f, 2000.0f, 500.0f },	// TimeRight (ms)
	{ 0.0f, 0.95f, 0.4f },		// Feedback
	{ 100.0f, 20000.0f, 3000.0f },	// Tone (Hz)
	{ 0.0f, 1.0f, 0.0f },		// PingPong
	{ 0.0f, 1.0f, 0.0f },		// Level: off
	{ 0.0f, 1.0f, 0.0f },		// ReverbSend
};

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : fValue > fMax ? fMax : fValue;
}

CFeedbackDelay::CFeedbackDelay (float32_t fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_nWrite (0),
	m_fLevel (0.0f),
	m_fLevelApplied (0.0f)
{
	// A power of two holding the longest time and the sample after it
	unsigned nSize = 1;
	while (nSize < (unsigned) (Range[ParameterTimeLeft].fMax * fSampleRate / 1000.0f) + 2)
	{
		nSize <<= 1;
	}
	m_nMask = nSize - 1;
	m_pPool = new float32_t[2 * nSize];
	assert (m_pPool);
	m_Line[0].pBuffer = m_pPool;
	m_Line[1].pBuffer = m_pPool + nSize;

	m_fGlide = 1.0f - expf (-1.0f / (GlideTime * fSampleRate));

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter ((TParameter) i, Range[i].fDefault);
	}
	Clear ();
}

CFeedbackDelay::~CFeedbackDelay (void)
{
	delete [] m_pPool;
}

void CFeedbackDelay::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Range[Parameter].fMin, Range[Parameter].fMax);
	m_fParameter[Parameter] = fValue;

	switch (Parameter)
	{
	case ParameterTimeLeft:
	case ParameterTimeRight:
		m_Line[Parameter - ParameterTimeLeft].fTarget = fValue * m_fSampleRate / 1000.0f;
		break;

	case ParameterFeedback:	m_fFeedback = fValue;	break;

	case ParameterTone:
		m_fTone = fValue >= Range[ParameterTone].fMax ? 1.0f
			  : 1.0f - expf (-2.0f * Pi * fValue / m_fSampleRate);
		break;

	case ParameterPingPong:	m_fCross = fValue;	break;
	case ParameterLevel:
		if (IsOff () && fValue > 0.0f)	// the echoes from before are stale
		{
			Clear ();
		}
		m_fLevel = fValue;
		break;

	default:
		break;
	}
}

float CFeedbackDelay::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

void CFeedbackDelay::Clear (void)
{
	memset (m_pPool, 0, 2 * (m_nMask + 1) * sizeof *m_pPool);
	for (unsigned i = 0; i < 2; i++)
	{
		m_Line[i].fLowPass = 0.0f;
		m_Line[i].fDelay = m_Line[i].fTarget;	// silent: nothing to glide
	}
}

// Linear interpolation, fDelay (>= 1) samples before the write position
float32_t CFeedbackDelay::Read (const TLine &rLine) const
{
	unsigned nWhole = (unsigned) rLine.fDelay;
	float32_t fFraction = rLine.fDelay - nWhole;
	float32_t a = rLine.pBuffer[(m_nWrite - nWhole) & m_nMask];
	float32_t b = rLine.pBuffer[(m_nWrite - nWhole - 1) & m_nMask];
	return a + fFraction * (b - a);
}

void CFeedbackDelay::Process (const float32_t *pInL, const float32_t *pInR,
			      float32_t *pOutL, float32_t *pOutR, unsigned nFrames)
{
	TLine &rL = m_Line[0];
	TLine &rR = m_Line[1];
	float32_t fStraight = 1.0f - m_fCross;
	float32_t fHalfCross = 0.5f * m_fCross;
	float32_t fLevel = m_fLevelApplied;
	float32_t fLevelStep = (m_fLevel - m_fLevelApplied) / nFrames;

	for (unsigned i = 0; i < nFrames; i++)
	{
		rL.fDelay += m_fGlide * (rL.fTarget - rL.fDelay);
		rR.fDelay += m_fGlide * (rR.fTarget - rR.fDelay);

		// Each echo through the low pass: the output, and what feeds back
		rL.fLowPass += m_fTone * (Read (rL) - rL.fLowPass);
		rR.fLowPass += m_fTone * (Read (rR) - rR.fLowPass);

		// Ping-pong crosses the feedback, and sends the input (as mono)
		// into the left line only, so the first echo is on the left
		float32_t fFeedL = m_fFeedback * (fStraight * rL.fLowPass + m_fCross * rR.fLowPass);
		float32_t fFeedR = m_fFeedback * (fStraight * rR.fLowPass + m_fCross * rL.fLowPass);
		rL.pBuffer[m_nWrite & m_nMask] = pInL[i] + fHalfCross * (pInR[i] - pInL[i]) + fFeedL;
		rR.pBuffer[m_nWrite & m_nMask] = fStraight * pInR[i] + fFeedR;
		m_nWrite++;

		fLevel += fLevelStep;
		pOutL[i] = fLevel * rL.fLowPass;
		pOutR[i] = fLevel * rR.fLowPass;
	}

	m_fLevelApplied = m_fLevel;
}
