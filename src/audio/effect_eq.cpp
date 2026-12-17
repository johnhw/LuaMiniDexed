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
#include <math.h>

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

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : fValue > fMax ? fMax : fValue;
}

CEqualizer::CEqualizer (float32_t fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_nBandsOn (0)
{
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		m_Band[i].bOn = false;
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

// The band's coefficients, from the cookbook (in double: a low band's poles
// sit close to 1). The shelves have slope 1, the steepest without a bump.
void CEqualizer::ApplyBand (TBand Band)
{
	TBiquad &b = m_Band[Band];
	double fGain = m_fParameter[BandParameters[Band].nGain];
	bool bOn = fabs (fGain) >= 0.01;		// 0 dB: off

	if (bOn && !b.bOn)			// what the state holds is stale
	{
		b.z[0][0] = b.z[0][1] = b.z[1][0] = b.z[1][1] = 0.0f;
	}
	m_nBandsOn += (int) bOn - (int) b.bOn;
	b.bOn = bOn;

	// At most 0.45 of the sample rate: a cookbook filter bends near Nyquist
	double fFreq = m_fParameter[BandParameters[Band].nFreq];
	if (fFreq > 0.45 * m_fSampleRate)
	{
		fFreq = 0.45 * m_fSampleRate;
	}

	double A = pow (10.0, fGain / 40.0);
	double w0 = 2.0 * Pi * fFreq / m_fSampleRate;
	double c = cos (w0);
	double s = sin (w0);
	double b0, b1, b2, a0, a1, a2;

	int nQ = BandParameters[Band].nQ;
	if (nQ >= 0)					// a peak
	{
		double alpha = s / (2.0 * m_fParameter[nQ]);
		b0 = 1.0 + alpha * A;
		b1 = -2.0 * c;
		b2 = 1.0 - alpha * A;
		a0 = 1.0 + alpha / A;
		a1 = -2.0 * c;
		a2 = 1.0 - alpha / A;
	}
	else
	{
		double k = 2.0 * sqrt (A) * s / sqrt (2.0);	// 2 sqrt(A) alpha
		if (Band == BandLow)
		{
			b0 = A * ((A + 1.0) - (A - 1.0) * c + k);
			b1 = 2.0 * A * ((A - 1.0) - (A + 1.0) * c);
			b2 = A * ((A + 1.0) - (A - 1.0) * c - k);
			a0 = (A + 1.0) + (A - 1.0) * c + k;
			a1 = -2.0 * ((A - 1.0) + (A + 1.0) * c);
			a2 = (A + 1.0) + (A - 1.0) * c - k;
		}
		else
		{
			b0 = A * ((A + 1.0) + (A - 1.0) * c + k);
			b1 = -2.0 * A * ((A - 1.0) + (A + 1.0) * c);
			b2 = A * ((A + 1.0) + (A - 1.0) * c - k);
			a0 = (A + 1.0) - (A - 1.0) * c + k;
			a1 = 2.0 * ((A - 1.0) - (A + 1.0) * c);
			a2 = (A + 1.0) - (A - 1.0) * c - k;
		}
	}

	b.b0 = b0 / a0;
	b.b1 = b1 / a0;
	b.b2 = b2 / a0;
	b.a1 = a1 / a0;
	b.a2 = a2 / a0;
}

void CEqualizer::Clear (void)
{
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		TBiquad &b = m_Band[i];
		b.z[0][0] = b.z[0][1] = b.z[1][0] = b.z[1][1] = 0.0f;
	}
}

// Each band that is on, in turn, over the block (transposed direct form II)
void CEqualizer::Process (float32_t *pL, float32_t *pR, unsigned nFrames)
{
	for (unsigned i = 0; i < BandUnknown; i++)
	{
		TBiquad &b = m_Band[i];
		if (!b.bOn)
		{
			continue;
		}

		for (unsigned ch = 0; ch < 2; ch++)
		{
			float32_t *p = ch == 0 ? pL : pR;
			float32_t z1 = b.z[ch][0];
			float32_t z2 = b.z[ch][1];
			for (unsigned n = 0; n < nFrames; n++)
			{
				float32_t x = p[n];
				float32_t y = b.b0 * x + z1;
				z1 = b.b1 * x - b.a1 * y + z2;
				z2 = b.b2 * x - b.a2 * y;
				p[n] = y;
			}
			b.z[ch][0] = z1;
			b.z[ch][1] = z2;
		}
	}
}
