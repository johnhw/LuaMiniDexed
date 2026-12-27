//
// effect_eq.cpp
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
#include "effect_eq.h"
#include "common.h"
#include <math.h>
#include <string.h>

static const double Pi = 3.14159265358979323846;

const TEffectParameter CEqualizer::Parameters[CEqualizer::ParameterUnknown] =
{
	{ "low_freq", 20.0f, 20000.0f, 100.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "low_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },		// off
	{ "mid1_freq", 20.0f, 20000.0f, 400.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "mid1_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },
	{ "mid1_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, TEffectParameter::FlagLog },
	{ "mid2_freq", 20.0f, 20000.0f, 1500.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "mid2_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },
	{ "mid2_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, TEffectParameter::FlagLog },
	{ "mid3_freq", 20.0f, 20000.0f, 5000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "mid3_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },
	{ "mid3_q", 0.1f, 10.0f, 1.0f, 1.12f, "", 0, TEffectParameter::FlagLog },
	{ "high_freq", 20.0f, 20000.0f, 8000.0f, 1.06f, "Hz", 0, TEffectParameter::FlagLog },
	{ "high_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },
};

// Each band's parameters: its frequency, its gain and its Q (-1: a shelf)
static const struct
{
	int nFreq;
	int nGain;
	int nQ;
}
BandParameters[] =
{
	{ CEqualizer::ParameterLowFreq, CEqualizer::ParameterLowGain, -1 },
	{ CEqualizer::ParameterMid1Freq, CEqualizer::ParameterMid1Gain, CEqualizer::ParameterMid1Q },
	{ CEqualizer::ParameterMid2Freq, CEqualizer::ParameterMid2Gain, CEqualizer::ParameterMid2Q },
	{ CEqualizer::ParameterMid3Freq, CEqualizer::ParameterMid3Gain, CEqualizer::ParameterMid3Q },
	{ CEqualizer::ParameterHighFreq, CEqualizer::ParameterHighGain, -1 },
};

// The band containing each parameter
static const unsigned ParameterBand[CEqualizer::ParameterUnknown] =
{
	0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4
};

CEqualizer::CEqualizer (float fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_nBandsOn (0)
{
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	for (TFilter &r : m_Band)
	{
		r.bOn = false;
		r.Applied = { 1.0f, 0.0f, 0.0f };
	}
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		ApplyBand ((TBand) i);
	}
	Clear ();
}

void CEqualizer::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown || isnan (fValue))
	{
		return;
	}
	m_fParameter[Parameter] = Clamp (fValue, Parameters[Parameter].fMin, Parameters[Parameter].fMax);
	ApplyBand ((TBand) ParameterBand[Parameter]);
}

float CEqualizer::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

bool CEqualizer::IsFlat (TBand Band) const
{
	return fabsf (m_fParameter[BandParameters[Band].nGain]) < 0.01f;
}

bool CEqualizer::IsFlat (void) const
{
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		if (!IsFlat ((TBand) i)) return false;
	}
	return true;
}

// The band's filter (in double: a low band's poles sit close to 1), with the responses of the RBJ
// cookbook's peak and shelves. The shelves have slope 1, the steepest without a bump.
void CEqualizer::ApplyBand (TBand Band)
{
	TFilter &r = m_Band[Band];
	if (IsFlat (Band))
	{
		r.Output = { 1.0f, 0.0f, 0.0f };	// (Process ends it)
		return;
	}
	if (!r.bOn)				// what the state holds is stale
	{
		r.z[0][0] = r.z[0][1] = r.z[1][0] = r.z[1][1] = 0.0f;
		r.bOn = true;
		m_nBandsOn++;
	}

	// At most 0.45 of the sample rate: the filter bends near Nyquist
	double fFreq = m_fParameter[BandParameters[Band].nFreq];
	if (fFreq > 0.45 * m_fSampleRate)
	{
		fFreq = 0.45 * m_fSampleRate;
	}

	const double A = pow (10.0, m_fParameter[BandParameters[Band].nGain] / 40.0);
	double g = tan (Pi * fFreq / m_fSampleRate);
	double k = sqrt (2.0);				// 1 / Q
	double fIn, fBand, fLow;			// the output's shares of the input, band and low pass
	if (BandParameters[Band].nQ >= 0)		// a peak
	{
		k = 1.0 / (m_fParameter[BandParameters[Band].nQ] * A);
		fIn = 1.0, fBand = k * (A * A - 1.0), fLow = 0.0;
	}
	else if (Band == BandLow)
	{
		g /= sqrt (A);
		fIn = 1.0, fBand = k * (A - 1.0), fLow = A * A - 1.0;
	}
	else
	{
		g *= sqrt (A);
		fIn = A * A, fBand = k * (1.0 - A) * A, fLow = 1.0 - A * A;
	}

	// The band and low pass are the means of each state before and after the sample (Filter)
	const double h = 1.0 / (1.0 + g * (g + k));
	r.a = 2.0 * h - 1.0;
	r.b = 2.0 * h * g;
	r.c = 2.0 * h * g * g;
	r.Output.fIn = fIn + fBand * h * g + fLow * h * g * g;
	r.Output.fState1 = fBand * h + fLow * h * g;
	r.Output.fState2 = fLow - fBand * h * g - fLow * h * g * g;
}

void CEqualizer::Clear (void)
{
	m_nBandsOn = 0;
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		TFilter &r = m_Band[i];
		r.z[0][0] = r.z[0][1] = r.z[1][0] = r.z[1][1] = 0.0f;
		r.Applied = r.Output;
		r.bOn = !IsFlat ((TBand) i);
		m_nBandsOn += r.bOn;
	}
}

// A band over the block, both channels in step (each waits for its own last sample: together they
// take little longer than one)
template <bool bMoving> void CEqualizer::Filter (TFilter &rFilter, float *pL, float *pR, unsigned nFrames)
{
	const float a = rFilter.a, b = rFilter.b, c = rFilter.c;
	TOutput Out = bMoving ? rFilter.Applied : rFilter.Output;
	const TOutput Step = { (rFilter.Output.fIn - Out.fIn) / nFrames, (rFilter.Output.fState1 - Out.fState1) / nFrames,
			       (rFilter.Output.fState2 - Out.fState2) / nFrames };
	float l1 = rFilter.z[0][0], l2 = rFilter.z[0][1], r1 = rFilter.z[1][0], r2 = rFilter.z[1][1];
	for (unsigned n = 0; n < nFrames; n++)
	{
		if (bMoving)
		{
			Out.fIn += Step.fIn;
			Out.fState1 += Step.fState1;
			Out.fState2 += Step.fState2;
		}
		const float l = pL[n], r = pR[n];
		pL[n] = Out.fIn * l + Out.fState1 * l1 + Out.fState2 * l2;
		pR[n] = Out.fIn * r + Out.fState1 * r1 + Out.fState2 * r2;
		const float dl = l - l2, dr = r - r2;
		l2 += b * l1 + c * dl;
		r2 += b * r1 + c * dr;
		l1 = a * l1 + b * dl;
		r1 = a * r1 + b * dr;
	}
	rFilter.z[0][0] = l1, rFilter.z[0][1] = l2, rFilter.z[1][0] = r1, rFilter.z[1][1] = r2;
}

// Each band that is on, in turn, over the block
void CEqualizer::Process (float *pL, float *pR, unsigned nFrames)
{
	if (nFrames == 0) return;
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		TFilter &r = m_Band[i];
		if (!r.bOn) continue;
		if (memcmp (&r.Applied, &r.Output, sizeof r.Output) != 0)
		{
			Filter<true> (r, pL, pR, nFrames);
			r.Applied = r.Output;
		}
		else
		{
			Filter<false> (r, pL, pR, nFrames);
		}
		if (IsFlat ((TBand) i))
		{
			r.bOn = false;
			m_nBandsOn--;
		}
	}
}
