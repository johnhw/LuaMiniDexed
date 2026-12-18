//
// effect_stereo.cpp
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
#include "effect_stereo.h"
#include <math.h>

const TEffectParameter CStereo::Parameters[CStereo::ParameterUnknown] =
{
	{ "width", 0.0f, 2.0f, 1.0f, 0.05f, "", 0, 0 },
	{ "position", -1.0f, 1.0f, 0.0f, 0.05f, "", 0, 0 },
};

static const float HalfPi = 1.5707963268f;

static float Clamp (float fValue, float fMin, float fMax)
{
	return fValue < fMin ? fMin : fValue > fMax ? fMax : fValue;
}

CStereo::CStereo (void)
{
	m_Applied[0] = m_Applied[3] = 1.0f;
	m_Applied[1] = m_Applied[2] = 0.0f;
	for (unsigned i = 0; i < ParameterUnknown; i++)
	{
		m_fParameter[i] = Parameters[i].fDefault;
	}
	Update ();
	Clear ();
}

void CStereo::SetParameter (TParameter Parameter, float fValue)
{
	if (Parameter >= ParameterUnknown)
	{
		return;
	}
	m_fParameter[Parameter] = Clamp (fValue, Parameters[Parameter].fMin,
					 Parameters[Parameter].fMax);
	Update ();
}

float CStereo::GetParameter (TParameter Parameter) const
{
	return Parameter < ParameterUnknown ? m_fParameter[Parameter] : 0.0f;
}

// The matrix: the width (mid and side), then the position
void CStereo::Update (void)
{
	float w = m_fParameter[ParameterWidth];
	float p = m_fParameter[ParameterPosition];

	// L1 = M + wS, R1 = M - wS (M = (L+R)/2, S = (L-R)/2)
	float a1 = (1.0f + w) / 2.0f, b1 = (1.0f - w) / 2.0f;
	float c1 = b1, d1 = a1;

	// the far channel crosses over at constant power: right (p > 0),
	// L2 = k L1, R2 = R1 + s L1; left, the mirror
	float k = cosf (fabsf (p) * HalfPi), s = sinf (fabsf (p) * HalfPi);
	if (p >= 0.0f)
	{
		m_Target[0] = k * a1;		m_Target[1] = k * b1;
		m_Target[2] = c1 + s * a1;	m_Target[3] = d1 + s * b1;
	}
	else
	{
		m_Target[0] = a1 + s * c1;	m_Target[1] = b1 + s * d1;
		m_Target[2] = k * c1;		m_Target[3] = k * d1;
	}
	if (w == 1.0f && p == 0.0f)		// exactly, not to float rounding
	{
		m_Target[0] = m_Target[3] = 1.0f;
		m_Target[1] = m_Target[2] = 0.0f;
	}
	m_bIdentity = m_Target[0] == 1.0f && m_Target[1] == 0.0f
		   && m_Target[2] == 0.0f && m_Target[3] == 1.0f;
	m_bSettled = false;
	for (unsigned i = 0; i < 4; i++)
	{
		if (m_Applied[i] != m_Target[i]) return;
	}
	m_bSettled = true;
}

void CStereo::Clear (void)
{
	for (unsigned i = 0; i < 4; i++)
	{
		m_Applied[i] = m_Target[i];
	}
	m_bSettled = true;
}

void CStereo::Process (float32_t *pL, float32_t *pR, unsigned nFrames)
{
	if (nFrames == 0)
	{
		return;
	}
	float a = m_Applied[0], b = m_Applied[1], c = m_Applied[2], d = m_Applied[3];
	if (m_bSettled)
	{
		for (unsigned n = 0; n < nFrames; n++)
		{
			float l = pL[n], r = pR[n];
			pL[n] = a * l + b * r;
			pR[n] = c * l + d * r;
		}
		return;
	}

	// to the target across the buffer, at it on the last frame
	float fStep = 1.0f / nFrames;
	float da = (m_Target[0] - a) * fStep, db = (m_Target[1] - b) * fStep;
	float dc = (m_Target[2] - c) * fStep, dd = (m_Target[3] - d) * fStep;
	for (unsigned n = 0; n < nFrames; n++)
	{
		a += da; b += db; c += dc; d += dd;
		float l = pL[n], r = pR[n];
		pL[n] = a * l + b * r;
		pR[n] = c * l + d * r;
	}
	Clear ();
}

void CStereo::GetMatrix (float *pA, float *pB, float *pC, float *pD) const
{
	*pA = m_Target[0];
	*pB = m_Target[1];
	*pC = m_Target[2];
	*pD = m_Target[3];
}
