//
// effect_compressor.cpp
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
#include "effect_compressor.h"
#include "common.h"
#include <math.h>

// The defaults are Synth_Dexed's Compressor's, but for a gentler
// threshold and ratio (-12 dB, 2:1: the master's is on the whole mix)
const TEffectParameter CCompressor::Parameters[CCompressor::ParameterUnknown] =
{
	{ "pre_gain", -24.0f, 24.0f, 0.0f, 0.5f, "dB", 0, 0 },
	{ "threshold", -60.0f, 0.0f, -12.0f, 0.5f, "dB", 0, 0 },
	{ "ratio", 1.0f, 20.0f, 2.0f, 1.06f, "", 0, TEffectParameter::FlagLog },
	{ "attack", 1.0f, 1000.0f, 5.0f, 1.12f, "ms", 0, TEffectParameter::FlagLog },
	{ "release", 10.0f, 5000.0f, 200.0f, 1.12f, "ms", 0, TEffectParameter::FlagLog },
};

static const double Pi = 3.14159265358979323846;
static const float Silence = 1.0e-13f;		// -130 dBFS: the level's floor
static const float Log2ToDB = 3.0102999566f;	// 10 log10 (2): power's log2 in dB
static const float DBToLog2 = 0.1660964047f;	// 1 / (20 log10 (2)): gain's dB to log2

CCompressor::CCompressor (float fSampleRate)
:	m_fSampleRate (fSampleRate)
{
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}

	// the DC blocker (the RBJ cookbook's high pass, Q 1/sqrt 2)
	double w = 2.0 * Pi * 20.0 / fSampleRate;
	double alpha = sin (w) / (2.0 * sqrt (0.5));
	double a0 = 1.0 + alpha;
	m_b0 = (float) ((1.0 + cos (w)) / 2.0 / a0);
	m_b1 = (float) (-(1.0 + cos (w)) / a0);
	m_b2 = m_b0;
	m_a1 = (float) (-2.0 * cos (w) / a0);
	m_a2 = (float) ((1.0 - alpha) / a0);

	Update ();
	Clear ();
}

void CCompressor::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown)
	{
		return;
	}
	m_fParameter[Parameter] = Clamp (fValue, Parameters[Parameter].fMin,
					 Parameters[Parameter].fMax);
	Update ();
}

float CCompressor::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

void CCompressor::Update (void)
{
	m_fPreGain = powf (10.0f, m_fParameter[ParameterPreGain] / 20.0f);
	m_fSlope = 1.0f / m_fParameter[ParameterRatio] - 1.0f;
	float fAttack = m_fParameter[ParameterAttack] / 1000.0f;
	float fRelease = m_fParameter[ParameterRelease] / 1000.0f;
	m_fAttack = expf (-1.0f / (fAttack * m_fSampleRate));
	m_fRelease = expf (-1.0f / (fRelease * m_fSampleRate));
	float fLevel = (fAttack < fRelease ? fAttack : fRelease) / 5.0f;
	if (fLevel < 0.002f) fLevel = 0.002f;
	m_fLevelConst = expf (-1.0f / (fLevel * m_fSampleRate));
}

void CCompressor::Clear (void)
{
	m_z[0][0] = m_z[0][1] = m_z[1][0] = m_z[1][1] = 0.0f;
	m_fPower = Silence;
	m_fGain = 0.0f;
	m_fPreGainApplied = m_fPreGain;
}

void CCompressor::Process (float *pL, float *pR, unsigned nFrames)
{
	float *pChannel[2] = { pL, pR };
	const float fThreshold = m_fParameter[ParameterThreshold];
	const float c1 = m_fLevelConst, c2 = 1.0f - m_fLevelConst;
	float fPower = m_fPower;
	float fGain = m_fGain;
	float fPreGain = m_fPreGainApplied;
	const float fPreGainStep = nFrames > 0 ? (m_fPreGain - fPreGain) / nFrames : 0.0f;

	for (unsigned n = 0; n < nFrames; n++)
	{
		// DC blocked, pre-gain, and the mean power of the two
		float fSum = 0.0f;
		fPreGain += fPreGainStep;
		for (unsigned c = 0; c < 2; c++)
		{
			float x = pChannel[c][n];
			float y = m_b0 * x + m_z[c][0];
			m_z[c][0] = m_b1 * x - m_a1 * y + m_z[c][1];
			m_z[c][1] = m_b2 * x - m_a2 * y;
			y *= fPreGain;
			pChannel[c][n] = y;
			fSum += y * y;
		}
		fPower = c1 * fPower + c2 * 0.5f * fSum;
		if (fPower < Silence) fPower = Silence;

		// the gain the level wants (attenuation only), then smoothed
		float fAbove = log2f (fPower) * Log2ToDB - fThreshold;
		float fTarget = fAbove > 0.0f ? fAbove * m_fSlope : 0.0f;
		float k = fTarget < fGain ? m_fAttack : m_fRelease;
		fGain = k * fGain + (1.0f - k) * fTarget;

		if (fGain < -0.0001f)
		{
			float g = exp2f (fGain * DBToLog2);
			pChannel[0][n] *= g;
			pChannel[1][n] *= g;
		}
	}

	m_fPower = fPower;
	m_fGain = fGain;
	m_fPreGainApplied = m_fPreGain;
}
