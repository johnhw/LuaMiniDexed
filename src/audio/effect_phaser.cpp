//
// effect_phaser.cpp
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
#include "effect_phaser.h"
#include "common.h"
#include <math.h>

static const float Pi = 3.14159265f;
static const float Octaves = 3.0f;		// the phaser's sweep either side, at depth 1
static const float MostSweep = 0.95f;		// the flanger's, of its delay, at depth 1
static const float LeastDelay = 2.0f;		// samples (the cubic reads one sample nearer)
static const float GlideTime = 0.05f;		// s, a change of the sweep's middle or depth
static const float Tiny = 1e-15f;		// a state smaller is silence (no denormals)

const TEffectParameter CPhaser::Parameters[] = { PHASER_PARAMETERS (EFFECT_ROW) };

CPhaser::CPhaser (float fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_nType (TypePhaser),
	m_nWantType (TypePhaser),
	m_nStages (6),
	m_fMix (0.0f),
	m_fMixApplied (0.0f),
	m_fPhase (0.0f),
	m_nFresh (0)
{
	const float fLongest = Parameters[ParameterDelay].fMax * (1.0f + MostSweep) * fSampleRate / 1000.0f;
	for (unsigned c = 0; c < 2; c++)
	{
		m_Line[c].Allocate ((unsigned) fLongest + 3);
	}
	m_fGlide = 1.0f - expf (-(float) Step / (GlideTime * fSampleRate));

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

CPhaser::~CPhaser (void)
{
}

void CPhaser::SetParameter (unsigned nParam, float fValue)
{
	if (nParam >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (fValue, Parameters[nParam].fMin, Parameters[nParam].fMax);

	switch (nParam)
	{
	case ParameterType:
		fValue = floorf (fValue + 0.5f);
		m_nWantType = fValue >= 1.0f ? TypeFlanger : TypePhaser;
		break;

	case ParameterStages:		// (a change clicks a little, as a switch on a pedal does)
	{
		const unsigned nStages = 2 * (unsigned) (fValue / 2.0f + 0.5f);
		for (unsigned c = 0; c < 2; c++)	// (the stages that come in, from silence)
		{
			for (unsigned i = m_nStages; i < nStages; i++)
			{
				m_fState[c][i] = 0.0f;
			}
		}
		m_nStages = nStages;
		fValue = (float) nStages;
		break;
	}

	case ParameterMix:
		if (IsOff () && fValue > 0.0f)	// what it holds is stale
		{
			Clear ();
		}
		m_fMix = fValue;
		break;

	default:
		break;
	}
	m_fParameter[nParam] = fValue;
}

float CPhaser::GetParameter (unsigned nParam) const
{
	return nParam < ParameterUnknown ? m_fParameter[nParam] : 0.0f;
}

// The sweep's middle (Hz, and samples) and depth, as set
void CPhaser::Targets (float *pFreq, float *pDelay, float *pDepth) const
{
	*pFreq = m_fParameter[ParameterFreq];
	*pDelay = m_fParameter[ParameterDelay] * m_fSampleRate / 1000.0f;
	*pDepth = m_fParameter[ParameterDepth];
}

void CPhaser::Clear (void)
{
	m_nType = m_nWantType;
	Targets (&m_fFreq, &m_fDelay, &m_fDepth);
	m_fPhase = 0.0f;
	m_nFresh = 0;
	for (unsigned c = 0; c < 2; c++)
	{
		m_fCoef[c] = 0.0f;
		m_fAt[c] = m_fDelay;
		m_fLast[c] = 0.0f;
		for (unsigned i = 0; i < MaxStages; i++)
		{
			m_fState[c][i] = 0.0f;
		}
		m_Line[c].Clear ();
	}
}

// The share of the input that goes in, nFrame frames into this Step: all, unless it was cleared
// just now
inline float CPhaser::Fresh (unsigned nFrame) const
{
	const unsigned n = m_nFresh + nFrame + 1;
	return n >= FreshFrames ? 1.0f : (float) n / FreshFrames;
}

// The wet signal's gain: the peaks that feedback makes, brought down
static float WetGain (float fFeedback)
{
	return sqrtf (1.0f - fFeedback * fFeedback);
}

// nFrames of one channel; its allpass coefficient goes in a line to fCoef
void CPhaser::Phaser (unsigned nChannel, float *pBuffer, unsigned nFrames, float fCoef, float fMix, float fMixStep)
{
	float *pState = m_fState[nChannel];
	const unsigned nStages = m_nStages;
	const float fFeedback = m_fParameter[ParameterFeedback];
	const float fWet = WetGain (fFeedback);
	float a = m_fCoef[nChannel];
	const float fStep = (fCoef - a) / nFrames;
	float fLast = m_fLast[nChannel];

	for (unsigned n = 0; n < nFrames; n++)
	{
		a += fStep;
		const float fIn = pBuffer[n];
		float x = Fresh (n) * fIn + fFeedback * fLast;
		for (unsigned i = 0; i < nStages; i++)	// (y = a x + s; s = x - a y: a first-order allpass)
		{
			const float y = a * x + pState[i];
			pState[i] = x - a * y;
			x = y;
		}
		fLast = x;
		fMix += fMixStep;
		pBuffer[n] = fIn + fMix * (fWet * x - fIn);
	}

	for (unsigned i = 0; i < nStages; i++)
	{
		if (fabsf (pState[i]) < Tiny) pState[i] = 0.0f;
	}
	m_fLast[nChannel] = fabsf (fLast) < Tiny ? 0.0f : fLast;
	m_fCoef[nChannel] = fCoef;
}

// nFrames of one channel; its delay goes in a line to fDelay (samples)
void CPhaser::Flanger (unsigned nChannel, float *pBuffer, unsigned nFrames, float fDelay, float fMix, float fMixStep)
{
	CDelayLine &rLine = m_Line[nChannel];
	const float fFeedback = m_fParameter[ParameterFeedback];
	const float fWet = WetGain (fFeedback);
	float d = m_fAt[nChannel];
	const float fStep = (fDelay - d) / nFrames;

	for (unsigned n = 0; n < nFrames; n++)
	{
		d += fStep;
		// a cubic (Catmull-Rom) through the samples either side of d
		const unsigned i = (unsigned) d;
		const float t = d - i;
		const float y0 = rLine.Tap (i - 1), y1 = rLine.Tap (i), y2 = rLine.Tap (i + 1), y3 = rLine.Tap (i + 2);
		const float fOut = y1 + 0.5f * t * (y2 - y0 + t * (2.0f * y0 - 5.0f * y1 + 4.0f * y2 - y3
								  + t * (3.0f * (y1 - y2) + y3 - y0)));
		const float fIn = pBuffer[n];
		const float fBack = fFeedback * fOut;
		rLine.Write (Fresh (n) * fIn + (fabsf (fBack) < Tiny ? 0.0f : fBack));
		rLine.Advance ();
		fMix += fMixStep;
		pBuffer[n] = fIn + fMix * (fWet * fOut - fIn);
	}

	m_fAt[nChannel] = fDelay;
}

// Where a value on its way to fTo is, fShare of the way on
static float Towards (float fFrom, float fTo, float fShare)
{
	return fFrom + fShare * (fTo - fFrom);
}

void CPhaser::Process (float *pL, float *pR, unsigned nFrames)
{
	float *pChannel[2] = { pL, pR };
	const float fRate = m_fParameter[ParameterRate] / m_fSampleRate;	// cycles a frame
	const float fSpread = m_fParameter[ParameterSpread] / 360.0f;
	const float fLongest = (float) (m_Line[0].Size () - 3);
	float fFreq, fDelay, fDepth;
	Targets (&fFreq, &fDelay, &fDepth);

	float fMix = m_fMixApplied;
	const float fMixStep = (m_fMix - m_fMixApplied) / nFrames;

	for (unsigned nDone = 0; nDone < nFrames; )
	{
		const unsigned n = nFrames - nDone < Step ? nFrames - nDone : Step;
		m_fFreq = Towards (m_fFreq, fFreq, m_fGlide);
		m_fDelay = Towards (m_fDelay, fDelay, m_fGlide);
		m_fDepth = Towards (m_fDepth, fDepth, m_fGlide);
		m_fPhase += fRate * n;
		m_fPhase -= floorf (m_fPhase);

		for (unsigned c = 0; c < 2; c++)
		{
			const float fLFO = sinf (2.0f * Pi * (m_fPhase + (c ? fSpread : 0.0f)));
			float *p = pChannel[c] + nDone;
			if (m_nType == TypePhaser)
			{
				// the stages' corner, and its coefficient: (tan (pi f / fs) - 1) / (tan + 1)
				float f = m_fFreq * exp2f (Octaves * m_fDepth * fLFO);
				f = Clamp (f, 20.0f, 0.45f * m_fSampleRate);
				const float w = tanf (Pi * f / m_fSampleRate);
				Phaser (c, p, n, (w - 1.0f) / (w + 1.0f), fMix, fMixStep);
			}
			else
			{
				const float d = m_fDelay * (1.0f + MostSweep * m_fDepth * fLFO);
				Flanger (c, p, n, Clamp (d, LeastDelay, fLongest), fMix, fMixStep);
			}
		}
		fMix += n * fMixStep;
		m_nFresh = m_nFresh + n < FreshFrames ? m_nFresh + n : FreshFrames;
		nDone += n;
	}

	m_fMixApplied = m_fMix;
}
