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
#include "common.h"
#include <math.h>

static const float Pi = 3.14159265f;
static const float GlideTime = 0.05f;	// s: a change of time takes about this

const TEffectParameter CFeedbackDelay::Parameters[CFeedbackDelay::ParameterUnknown] =
{
	{ "time_left", 1.0f, 2000.0f, 375.0f, 1.03f, "ms", 0, TEffectParameter::FlagLog },
	{ "time_right", 1.0f, 2000.0f, 500.0f, 1.03f, "ms", 0, TEffectParameter::FlagLog },
	{ "feedback", 0.0f, 0.95f, 0.5f, 0.01f, "", 0, 0 },
	{ "tone", 100.0f, 20000.0f, 10000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },	// 20000: none
	{ "ping_pong", 0.0f, 1.0f, 0.0f, 0.05f, "", 0, 0 },
	{ "level", 0.0f, 4.0f, 0.0f, 0.01f, "", 0, 0 },		// off
	{ "reverb_send", 0.0f, 1.0f, 0.0f, 0.01f, "", 0, 0 },
};

CFeedbackDelay::CFeedbackDelay (float32_t fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_fLevel (0.0f),
	m_fLevelApplied (0.0f)
{
	for (unsigned i = 0; i < 2; i++)
	{
		m_Channel[i].Line.Allocate ((unsigned) (Parameters[ParameterTimeLeft].fMax * fSampleRate / 1000.0f));
	}

	m_fGlide = 1.0f - expf (-1.0f / (GlideTime * fSampleRate));

	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		SetParameter ((TParameter) i, Parameters[i].fDefault);
	}
	Clear ();
}

CFeedbackDelay::~CFeedbackDelay (void)
{
}

void CFeedbackDelay::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Parameters[Parameter].fMin, Parameters[Parameter].fMax);
	m_fParameter[Parameter] = fValue;

	switch (Parameter)
	{
	case ParameterTimeLeft:
	case ParameterTimeRight:
		m_Channel[Parameter - ParameterTimeLeft].fTarget = fValue * m_fSampleRate / 1000.0f;
		break;

	case ParameterFeedback:	m_fFeedback = fValue;	break;

	case ParameterTone:
		m_fTone = fValue >= Parameters[ParameterTone].fMax ? 1.0f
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
	for (unsigned i = 0; i < 2; i++)
	{
		m_Channel[i].fLowPass = 0.0f;
		m_Channel[i].fDelay = m_Channel[i].fTarget;	// silent: nothing to glide
	}
	m_nSince = 0;
}

void CFeedbackDelay::Process (const float32_t *pInL, const float32_t *pInR,
			      float32_t *pOutL, float32_t *pOutR, unsigned nFrames)
{
	TChannel &rL = m_Channel[0];
	TChannel &rR = m_Channel[1];
	float32_t fStraight = 1.0f - m_fCross;
	float32_t fHalfCross = 0.5f * m_fCross;
	float32_t fLevel = m_fLevelApplied;
	float32_t fLevelStep = (m_fLevel - m_fLevelApplied) / nFrames;
	const unsigned nSize = rL.Line.Size ();		// (both lines')
	unsigned nSince = m_nSince;
	const bool bAll = nSince >= nSize;		// (all written since Clear)

	for (unsigned i = 0; i < nFrames; i++)
	{
		rL.fDelay += m_fGlide * (rL.fTarget - rL.fDelay);
		rR.fDelay += m_fGlide * (rR.fTarget - rR.fDelay);

		// Each echo through the low pass: the output, and what feeds back
		float32_t fTapL = bAll ? rL.Line.TapLinear (rL.fDelay) : rL.Line.TapLinearSince (rL.fDelay, nSince);
		float32_t fTapR = bAll ? rR.Line.TapLinear (rR.fDelay) : rR.Line.TapLinearSince (rR.fDelay, nSince);
		rL.fLowPass += m_fTone * (fTapL - rL.fLowPass);
		rR.fLowPass += m_fTone * (fTapR - rR.fLowPass);

		// Ping-pong crosses the feedback, and sends the input (as mono)
		// into the left line only, so the first echo is on the left
		float32_t fFeedL = m_fFeedback * (fStraight * rL.fLowPass + m_fCross * rR.fLowPass);
		float32_t fFeedR = m_fFeedback * (fStraight * rR.fLowPass + m_fCross * rL.fLowPass);
		rL.Line.Write (pInL[i] + fHalfCross * (pInR[i] - pInL[i]) + fFeedL);
		rR.Line.Write (fStraight * pInR[i] + fFeedR);
		rL.Line.Advance ();
		rR.Line.Advance ();
		nSince++;

		fLevel += fLevelStep;
		pOutL[i] = fLevel * rL.fLowPass;
		pOutR[i] = fLevel * rR.fLowPass;
	}

	m_fLevelApplied = m_fLevel;
	m_nSince = nSince < nSize ? nSince : nSize;
}
