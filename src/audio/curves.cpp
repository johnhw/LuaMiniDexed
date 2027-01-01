//
// curves.cpp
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
#include "curves.h"
#include <math.h>
#include <assert.h>

CCurves::CCurves (TApplyHandler *pHandler, void *pParam)
:	m_pHandler (pHandler),
	m_pParam (pParam),
	m_SpinLock (TASK_LEVEL)
{
	assert (m_pHandler != 0);
	for (unsigned i = 0; i < MaxCurves; i++)
	{
		m_Curves[i].State = StateNone;
		m_Curves[i].nPoints = 0;
	}
}

bool CCurves::Start (unsigned nSlot, unsigned nTarget, unsigned nTG, unsigned nInterp,
		     bool bLoop, unsigned nPoints, const float *pTimes, const float *pValues)
{
	if (   nSlot >= MaxCurves
	    || nTarget == TargetNone || nTarget >= TargetUnknown
	    || nInterp >= InterpUnknown
	    || nPoints < 1 || nPoints > MaxPoints
	    || pTimes == 0 || pValues == 0)
	{
		return false;
	}

	for (unsigned i = 0; i < nPoints; i++)
	{
		if (   !isfinite (pTimes[i]) || !isfinite (pValues[i])
		    || pTimes[i] < 0.0f
		    || (i > 0 && pTimes[i] < pTimes[i-1]))
		{
			return false;
		}
	}

	m_SpinLock.Acquire ();

	TCurve *pCurve = &m_Curves[nSlot];
	pCurve->nTarget = nTarget;
	pCurve->nTG = nTG;
	pCurve->nInterp = nInterp;
	pCurve->bLoop = bLoop;
	pCurve->nPoints = nPoints;
	for (unsigned i = 0; i < nPoints; i++)
	{
		pCurve->Times[i] = pTimes[i];
		pCurve->Values[i] = pValues[i];
	}
	pCurve->fTime = 0.0;
	pCurve->fValue = pValues[0];
	pCurve->State = StateRunning;
	if (nSlot >= m_nEnd) m_nEnd = nSlot + 1;

	m_SpinLock.Release ();

	return true;
}

bool CCurves::Stop (unsigned nSlot, unsigned *pTarget, unsigned *pTG)
{
	if (nSlot >= MaxCurves)
	{
		return false;
	}

	m_SpinLock.Acquire ();

	TCurve *pCurve = &m_Curves[nSlot];
	bool bWas = pCurve->State != StateNone;
	pCurve->State = StateNone;
	if (pTarget != 0) *pTarget = pCurve->nTarget;
	if (pTG != 0) *pTG = pCurve->nTG;

	m_SpinLock.Release ();

	return bWas;
}

void CCurves::StopCores (unsigned nTG)
{
	m_SpinLock.Acquire ();
	for (TCurve &rCurve : m_Curves)
	{
		if (   (rCurve.nTarget == TargetVoiceParam && (rCurve.nTG & 0xFF) == nTG)
		    || (rCurve.nTarget >= TargetCore && rCurve.nTG == nTG))
		{
			rCurve.State = StateNone;
		}
	}
	m_SpinLock.Release ();
}

CCurves::TState CCurves::GetState (unsigned nSlot, float *pValue, float *pTime)
{
	if (nSlot >= MaxCurves)
	{
		return StateNone;
	}

	m_SpinLock.Acquire ();

	TCurve *pCurve = &m_Curves[nSlot];
	TState State = pCurve->State;
	if (pValue != 0) *pValue = pCurve->fValue;
	if (pTime != 0) *pTime = (float) pCurve->fTime;

	m_SpinLock.Release ();

	return State;
}

// CRITICAL (stall): called from an interrupt, or with a TG's lock held, it waits for ever; held by: its own lock, then a TG's; a panic uses no curve
void CCurves::Process (unsigned nFrames, unsigned nSampleRate)
{
	double fStep = nFrames * 1000.0 / nSampleRate;

	m_SpinLock.Acquire ();

	while (m_nEnd > 0 && m_Curves[m_nEnd - 1].State != StateRunning) m_nEnd--;
	for (unsigned i = 0; i < m_nEnd; i++)
	{
		TCurve *pCurve = &m_Curves[i];
		if (pCurve->State != StateRunning)
		{
			continue;
		}

		float fEnd = pCurve->Times[pCurve->nPoints - 1];
		bool bEnded = !pCurve->bLoop && pCurve->fTime >= fEnd;
		float fTime = bEnded ? fEnd : (float) pCurve->fTime;

		pCurve->fValue = Evaluate (pCurve->nInterp, pCurve->bLoop, pCurve->nPoints,
					   pCurve->Times, pCurve->Values, fTime);
		(*m_pHandler) (pCurve->nTarget, pCurve->nTG, pCurve->fValue, m_pParam);

		if (bEnded)
		{
			pCurve->State = StateEnded;
			continue;
		}

		pCurve->fTime += fStep;
		if (pCurve->bLoop && fEnd > 0.0f && pCurve->fTime >= fEnd)
		{
			pCurve->fTime = fmod (pCurve->fTime, (double) fEnd);
		}
	}

	m_SpinLock.Release ();
}

// The slope at point k, from its neighbours (a looping curve's ends are
// neighbours: the last point is the first again)
static float Slope (bool bLoop, unsigned nPoints, const float *t, const float *v, unsigned k)
{
	unsigned n = nPoints;
	float dt, dv;
	if (k > 0 && k < n - 1)
	{
		dt = t[k+1] - t[k-1];
		dv = v[k+1] - v[k-1];
	}
	else if (bLoop && n >= 3)
	{
		dt = (t[1] - t[0]) + (t[n-1] - t[n-2]);
		dv = v[1] - v[n-2];
	}
	else if (k == 0)
	{
		dt = t[1] - t[0];
		dv = v[1] - v[0];
	}
	else
	{
		dt = t[n-1] - t[n-2];
		dv = v[n-1] - v[n-2];
	}

	return dt > 0.0f ? dv / dt : 0.0f;
}

float CCurves::Evaluate (unsigned nInterp, bool bLoop, unsigned nPoints,
			 const float *pTimes, const float *pValues, float fTime)
{
	if (nPoints == 0)
	{
		return 0.0f;
	}

	unsigned n = nPoints;
	float fEnd = pTimes[n-1];
	if (bLoop && fEnd > 0.0f)
	{
		fTime = fmodf (fTime, fEnd);
		if (fTime < 0.0f)
		{
			fTime += fEnd;
		}
	}

	if (n == 1 || fTime <= pTimes[0])
	{
		return pValues[0];
	}
	if (fTime >= fEnd)
	{
		return pValues[n-1];
	}

	// the segment k .. k+1 with pTimes[k] <= fTime < pTimes[k+1]
	unsigned k = 0;
	while (k + 1 < n - 1 && pTimes[k+1] <= fTime)
	{
		k++;
	}

	float h = pTimes[k+1] - pTimes[k];
	if (nInterp == InterpStep || h <= 0.0f)
	{
		return h <= 0.0f ? pValues[k+1] : pValues[k];
	}

	float s = (fTime - pTimes[k]) / h;
	float v0 = pValues[k], v1 = pValues[k+1];
	if (nInterp == InterpLinear)
	{
		return v0 + (v1 - v0) * s;
	}

	// cubic Hermite through the points
	float m0 = Slope (bLoop, n, pTimes, pValues, k) * h;
	float m1 = Slope (bLoop, n, pTimes, pValues, k + 1) * h;
	float s2 = s * s, s3 = s2 * s;
	return   (2*s3 - 3*s2 + 1) * v0 + (s3 - 2*s2 + s) * m0
	       + (-2*s3 + 3*s2) * v1 + (s3 - s2) * m1;
}
