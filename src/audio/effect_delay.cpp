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
#include <string.h>

static const float Pi = 3.14159265f;
static const float GlideTime = 0.05f;	// s: a change of time takes about this,
static const float TempoGlideTime = 0.5f;	// and one of the tempo this

// The beats of the notes a side may be in time with (sync_left's names, below): dotted (d) half as long
// again, three of a triplet's (t) in the time of two. (Performances have the names: add, do not change)
static const float Beats[] = { 0.0f, 0.125f, 1.0f / 6.0f, 0.25f, 1.0f / 3.0f, 0.375f, 0.5f, 2.0f / 3.0f,
			       0.75f, 1.0f, 4.0f / 3.0f, 1.5f, 2.0f, 3.0f, 4.0f };

const TEffectParameter CFeedbackDelay::Parameters[CFeedbackDelay::ParameterUnknown] =
{
	{ "time_left", 1.0f, 2000.0f, 375.0f, 1.03f, "ms", 0, TEffectParameter::FlagLog },
	{ "time_right", 1.0f, 2000.0f, 500.0f, 1.03f, "ms", 0, TEffectParameter::FlagLog },
	{ "sync_left", 0.0f, 14.0f, 0.0f, 1.0f, "", "off,1/32,1/16t,1/16,1/8t,1/16d,1/8,1/4t,1/8d,1/4,1/2t,1/4d,1/2,1/2d,1/1", 0 },
	{ "sync_right", 0.0f, 14.0f, 0.0f, 1.0f, "", "off,1/32,1/16t,1/16,1/8t,1/16d,1/8,1/4t,1/8d,1/4,1/2t,1/4d,1/2,1/2d,1/1", 0 },
	{ "feedback", 0.0f, 0.95f, 0.5f, 0.01f, "", 0, 0 },
	{ "tone", 100.0f, 20000.0f, 10000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },	// 20000: none
	{ "ping_pong", 0.0f, 1.0f, 0.0f, 0.05f, "", 0, 0 },
	{ "level", 0.0f, 4.0f, 0.0f, 0.01f, "", 0, 0 },		// off
	{ "reverb_send", 0.0f, 1.0f, 0.0f, 0.01f, "", 0, 0 },
};

CFeedbackDelay::CFeedbackDelay (float fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_fTempo (120.0f),
	m_fLevel (0.0f),
	m_fLevelApplied (0.0f)
{
	for (unsigned i = 0; i < 2; i++)
	{
		m_Channel[i].Line.Allocate ((unsigned) (Parameters[ParameterTimeLeft].fMax * fSampleRate / 1000.0f));
	}

	memset (m_fParameter, 0, sizeof m_fParameter);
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
	case ParameterSyncLeft:		SetTime (0, GlideTime);	break;
	case ParameterTimeRight:
	case ParameterSyncRight:	SetTime (1, GlideTime);	break;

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

void CFeedbackDelay::SetTempo (float fBPM)
{
	if (!(fBPM > 0.0f) || fBPM == m_fTempo) return;
	m_fTempo = fBPM;
	for (unsigned i = 0; i < 2; i++)
	{
		if (m_fParameter[ParameterSyncLeft + i] > 0.0f) SetTime (i, TempoGlideTime);
	}
}

void CFeedbackDelay::SetTime (unsigned i, float fGlideTime)
{
	float fTime = m_fParameter[ParameterTimeLeft + i];
	const unsigned nNote = (unsigned) m_fParameter[ParameterSyncLeft + i];
	if (nNote > 0)
	{
		// (a note longer than the line, at a slow tempo: half of it, or a quarter, is still in time)
		fTime = Beats[nNote] * 60000.0f / m_fTempo;
		while (fTime > Parameters[ParameterTimeLeft].fMax) fTime *= 0.5f;
	}
	m_Channel[i].fTarget = fTime * m_fSampleRate / 1000.0f;
	m_Channel[i].fGlide = 1.0f - expf (-1.0f / (fGlideTime * m_fSampleRate));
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

void CFeedbackDelay::Process (const float *pInL, const float *pInR,
			      float *pOutL, float *pOutR, unsigned nFrames)
{
	TChannel &rL = m_Channel[0];
	TChannel &rR = m_Channel[1];
	float fStraight = 1.0f - m_fCross;
	float fHalfCross = 0.5f * m_fCross;
	float fLevel = m_fLevelApplied;
	float fLevelStep = (m_fLevel - m_fLevelApplied) / nFrames;
	const unsigned nSize = rL.Line.Size ();		// (both lines')
	unsigned nSince = m_nSince;
	const bool bAll = nSince >= nSize;		// (all written since Clear)

	for (unsigned i = 0; i < nFrames; i++)
	{
		rL.fDelay += rL.fGlide * (rL.fTarget - rL.fDelay);
		rR.fDelay += rR.fGlide * (rR.fTarget - rR.fDelay);

		// Each echo through the low pass: the output, and what feeds back
		float fTapL = bAll ? rL.Line.TapLinear ((float) rL.fDelay) : rL.Line.TapLinearSince ((float) rL.fDelay, nSince);
		float fTapR = bAll ? rR.Line.TapLinear ((float) rR.fDelay) : rR.Line.TapLinearSince ((float) rR.fDelay, nSince);
		rL.fLowPass += m_fTone * (fTapL - rL.fLowPass);
		rR.fLowPass += m_fTone * (fTapR - rR.fLowPass);

		// Ping-pong crosses the feedback, and sends the input (as mono)
		// into the left line only, so the first echo is on the left
		float fFeedL = m_fFeedback * (fStraight * rL.fLowPass + m_fCross * rR.fLowPass);
		float fFeedR = m_fFeedback * (fStraight * rR.fLowPass + m_fCross * rL.fLowPass);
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
