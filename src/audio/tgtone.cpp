//
// tgtone.cpp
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
#include "tgtone.h"
#include "tgparam.h"
#include <math.h>
#include <string.h>

CTGTone::CTGTone (float fSampleRate)
:	m_fSampleRate (fSampleRate),
	m_fLiftLow (1 - expf (-2 * (float) M_PI * 1000 / fSampleRate)),
	m_fLiftHold (1 - expf (-(float) Block / (0.15f * fSampleRate))),
	m_Left (fSampleRate), m_Right (fSampleRate)
{
	for (float &f : m_fCompNow) f = NAN;
	for (unsigned c = 0; c < 2; c++)
	{
		for (TFilter &rFilter : m_Filter)
		{
			rFilter.Fx[c].init (fSampleRate);
			rFilter.NL[c].init (fSampleRate);
		}
	}
}

bool CTGTone::ApplyParam (unsigned nParam, float f)
{
	switch (nParam)
	{
	case TGParamCutoff:		m_Set.fCutoff = f / 99.0f;	break;
	case TGParamResonance:		m_Set.fResonance = f / 99.0f;	break;
	case TGParamFilterMode:		m_Set.fMode = f;		break;
	case TGParamFilterDrive:	m_Set.fFilterDrive = f / 99.0f;	break;
	case TGParamFilterOutput:	m_Set.fOutput = f;		break;
	case TGParamFilterPoles:	m_Set.fPoles = f;		break;
	case TGParamLift:		m_Set.fLift = f / 99.0f;	break;
	case TGParamCompressor:		m_Set.fCompressor = f;		break;
	case TGParamCompressorPreGain:	m_Set.fComp[0] = f;		break;
	case TGParamCompressorThreshold: m_Set.fComp[1] = f;		break;
	case TGParamCompressorRatio:	m_Set.fComp[2] = f;		break;
	case TGParamCompressorAttack:	m_Set.fComp[3] = f;		break;
	case TGParamCompressorRelease:	m_Set.fComp[4] = f;		break;
	default:			return false;
	}
	return true;
}

void CTGTone::Clear (void)
{
	ClearFilters ();
	m_Left.resetStates ();
	m_Right.resetStates ();
	m_bHeld = false;
	m_bLift = false;
	m_fCompressed = 0;
	m_bCalm = false;
	m_bNew = true;
}

static unsigned Choice (float f, unsigned nMost)
{
	return !(f > 0) ? 0 : f < nMost ? (unsigned) (f + 0.5f) : nMost;
}

// The filter that is set. Another than the one that plays: that one goes on as it was, for a while
void CTGTone::TakeFilter (void)
{
	const unsigned nMode = Choice (m_Set.fMode, 2);
	const float fCutoff = m_Set.fCutoff, fResonance = m_Set.fResonance, fDrive = m_Set.fFilterDrive;
	const unsigned nPoles = Choice (m_Set.fPoles, 4), nOutput = Choice (m_Set.fOutput, 3);
	const unsigned nKind =   nMode == 1 ? FilterSVF + nOutput
			       : nMode == 2 ? FilterLadder + (nPoles < 1 ? 1 : nPoles)
			       : fCutoff < 1 ? FilterClassic : FilterNone;
	if (nKind != m_Filter[m_nFilter].nKind && m_nFade == 0)
	{
		const TFilter &rWas = m_Filter[m_nFilter];
		m_nFilter ^= 1;
		m_Filter[m_nFilter] = rWas;
		if (!m_bNew) m_nFade = FadeFrames;
		TFilter &rNow = m_Filter[m_nFilter];
		rNow.nKind = nKind;
		for (unsigned c = 0; c < 2; c++)
		{
			if (nMode == 0) rNow.Fx[c].clearFilter ();
			if (rNow.Fx[c].Mode != nMode) rNow.NL[c].reset ();	// (else it goes on: another output of the same)
			rNow.Fx[c].Mode = nMode;
			rNow.NL[c].Output = nOutput;
			rNow.NL[c].Poles = nPoles;
		}
	}
	TFilter &rNow = m_Filter[m_nFilter];
	const bool bAsSet = rNow.nKind == nKind;	// (not while the one before it still fades)
	for (unsigned c = 0; c < 2; c++)
	{
		if (bAsSet) rNow.Fx[c].Cutoff = fCutoff;
		rNow.Fx[c].Reso = fResonance;
		rNow.NL[c].Drive = fDrive;
	}
}

void CTGTone::Filter (TFilter &rFilter, float *pLeft, float *pRight, unsigned nFrames)
{
	if (rFilter.nKind == FilterNone) return;
	if (pRight == 0)
	{
		rFilter.Fx[0].process (pLeft, nFrames);
		if (rFilter.Fx[0].Mode != 0) rFilter.NL[0].process (rFilter.Fx[0], pLeft, nFrames);
		return;
	}
	PluginFx::processTwo (rFilter.Fx[0], rFilter.Fx[1], pLeft, pRight, nFrames);
	if (rFilter.Fx[0].Mode != 0) PluginFxNL::processTwo (rFilter.NL[0], rFilter.NL[1], rFilter.Fx[0], pLeft, pRight, nFrames);
}

void CTGTone::TakeCompressor (void)
{
	float f[5];
	for (unsigned i = 0; i < 5; i++) f[i] = m_Set.fComp[i];
	if (memcmp (f, m_fCompNow, sizeof f) == 0) return;
	memcpy (m_fCompNow, f, sizeof f);
	m_Left.setPreGain_dB (f[0]);
	m_Left.setThresh_dBFS (f[1]);
	m_Left.setCompressionRatio (f[2]);
	m_Left.setAttack_sec (f[3] / 1000.0f, m_fSampleRate);
	m_Left.setRelease_sec (f[4] / 1000.0f, m_fSampleRate);
}

void CTGTone::Lift (float *pLeft, float *pRight, unsigned nFrames)
{
	const float Most = 4.62f;			// (15 dB: that much of the top is added)
	float *const pSide[2] = { pLeft, pRight };
	const unsigned nSides = pRight == 0 ? 1 : 2;
	if (!m_bLift)					// (from off: nothing of what sounded before)
	{
		m_bLift = true;
		m_fLift = 0, m_fLiftGain = m_fLiftStep = 1;
		for (unsigned c = 0; c < 2; c++) m_fLow[c] = m_fPower[c] = 0;
	}
	for (unsigned i = 0; i + Block <= nFrames; i += Block)
	{
		// (some 10 ms from one setting to the next)
		float fTo = m_fLift + (m_Set.fLift - m_fLift) * 0.125f;
		if (fabsf (m_Set.fLift - fTo) < 0.001f) fTo = m_Set.fLift;
		const float fStep = (fTo - m_fLift) * (Most / Block);
		float fIn = 0, fOut = 0;
		for (unsigned c = 0; c < nSides; c++)
		{
			float *const p = pSide[c] + i;
			float fLow = m_fLow[c], fAdd = m_fLift * Most;
			for (unsigned n = 0; n < Block; n++)
			{
				const float x = p[n];
				fLow += (x - fLow) * m_fLiftLow;
				const float fHigh = x - fLow;
				fAdd += fStep;
				const float fMore = fHigh * (1 + fAdd), y = x + fHigh * fAdd;
				p[n] = y;
				// (the top counts for more, as it does to the ear)
				fIn += x * x + 0.5f * fHigh * fHigh;
				fOut += y * y + 0.5f * fMore * fMore;
			}
			m_fLow[c] = fLow;
		}
		// (an attack comes sooner than they follow: they begin again with it, as the mean since then. Its level is
		// held from its first sample)
		const bool bAttack = fIn > 10 * m_fPower[0] + 1e-6f;
		if (bAttack) m_fLiftStep = 1;
		for (unsigned k = 0; k < 2; k++) m_fPower[k] += ((k == 0 ? fIn : fOut) - m_fPower[k]) * m_fLiftStep;
		m_fLiftStep = fmaxf (m_fLiftStep / (1 + m_fLiftStep), m_fLiftHold);
		const float fGain = sqrtf ((m_fPower[0] + 1e-9f) / (m_fPower[1] + 1e-9f));
		if (bAttack && fGain < m_fLiftGain) m_fLiftGain = fGain;
		const float fGainStep = (fGain - m_fLiftGain) / Block;
		for (unsigned c = 0; c < nSides; c++)
		{
			float f = m_fLiftGain;
			for (unsigned n = 0; n < Block; n++) pSide[c][i + n] *= f += fGainStep;
		}
		m_fLiftGain = fGain;
		m_fLift = fTo;
	}
	// (back at 0 the level is still held, till the powers are alike again: off at once, it would step)
	if (m_fLift == 0 && m_Set.fLift == 0 && fabsf (m_fLiftGain - 1) < 0.0005f) m_bLift = false;
}

// Two blocks, the one going to the other in a line: fFrom to fTo of pWas is heard
static void Blend (float *pNow, const float *pWas, unsigned n, float fFrom, float fTo)
{
	const float fStep = (fTo - fFrom) / n;
	for (unsigned i = 0; i < n; i++)
	{
		fFrom += fStep;
		pNow[i] += (pWas[i] - pNow[i]) * fFrom;
	}
}

static bool IsSilent (const float *p, unsigned n)
{
	if (p == 0) return true;
	for (unsigned i = 0; i < n; i++) if (fabsf (p[i]) > 1e-5f) return false;
	return true;
}

void CTGTone::ClearFilters (void)
{
	for (unsigned c = 0; c < 2; c++)
	{
		for (TFilter &rFilter : m_Filter)
		{
			rFilter.Fx[c].clearAll ();
			rFilter.NL[c].reset ();
		}
	}
	m_nFade = 0;
}

void CTGTone::Compress (float *pLeft, float *pRight, unsigned nFrames)
{
	if (pRight == 0) m_Left.doCompression (pLeft, nFrames);
	else Compressor::doCompressionTwo (m_Left, m_Right, pLeft, pRight, nFrames);
}

void CTGTone::Process (float *pLeft, float *pRight, unsigned nFrames)
{
	float Was[2][Block];
	float *const pSide[2] = { pLeft, pRight };
	const unsigned nSides = pRight == 0 ? 1 : 2;
	auto Right = [&] (unsigned n) { return pRight == 0 ? 0 : pRight + n; };
	const float fStep = (float) Block / FadeFrames;

	const bool bNothing = (m_bCalm || m_bHeld) && IsSilent (pLeft, nFrames) && IsSilent (pRight, nFrames);
	if (m_bHeld && bNothing)
	{
		m_bCalm = false;			// (a second panic has nothing more to end)
		memset (pLeft, 0, nFrames * sizeof *pLeft);
		if (pRight != 0) memset (pRight, 0, nFrames * sizeof *pRight);
		return;
	}
	m_bHeld = false;
	TakeFilter ();
	unsigned i = 0;
	for (; m_nFade > 0 && i + Block <= nFrames; i += Block)
	{
		for (unsigned c = 0; c < nSides; c++) memcpy (Was[c], pSide[c] + i, sizeof Was[c]);
		Filter (m_Filter[m_nFilter ^ 1], Was[0], nSides == 1 ? 0 : Was[1], Block);
		Filter (m_Filter[m_nFilter], pLeft + i, Right (i), Block);
		const float f = (float) m_nFade / FadeFrames;
		for (unsigned c = 0; c < nSides; c++) Blend (pSide[c] + i, Was[c], Block, f, f - fStep);
		m_nFade -= Block;
	}
	if (i < nFrames) Filter (m_Filter[m_nFilter], pLeft + i, Right (i), nFrames - i);

	if (m_Set.fLift > 0 || m_bLift) Lift (pLeft, pRight, nFrames);

	if (m_bCalm && IsSilent (pLeft, nFrames) && IsSilent (pRight, nFrames))
	{
		m_bCalm = false;
		m_Left.resetStates ();
		m_Right.resetStates ();
	}
	else if (bNothing)				// (what the filters give by themselves: out in this chunk)
	{
		const float f = 1.0f / nFrames;
		for (i = 0; i < nFrames; i++)
		{
			pLeft[i] *= (nFrames - 1 - i) * f;
			if (pRight != 0) pRight[i] *= (nFrames - 1 - i) * f;
		}
		ClearFilters ();
		m_Left.resetStates ();
		m_Right.resetStates ();
		m_bCalm = false;
		m_bHeld = true;
	}
	const float fTo = m_Set.fCompressor >= 0.5f ? 1 : 0;
	if (fTo > 0 || m_fCompressed > 0)
	{
		TakeCompressor ();
		if (m_fCompressed == 0)			// (from off: as after a silence)
		{
			m_Left.resetStates ();
			m_Right.resetStates ();
			if (m_bNew) m_fCompressed = 1;
		}
		for (i = 0; m_fCompressed != fTo && i + Block <= nFrames; i += Block)
		{
			for (unsigned c = 0; c < nSides; c++) memcpy (Was[c], pSide[c] + i, sizeof Was[c]);
			Compress (pLeft + i, Right (i), Block);
			const float f = 1 - m_fCompressed, fNext = fTo > 0 ? f - fStep : f + fStep;
			for (unsigned c = 0; c < nSides; c++) Blend (pSide[c] + i, Was[c], Block, f, fNext);
			m_fCompressed = 1 - fNext;	// (quarters: exact)
		}
		if (m_fCompressed > 0 && i < nFrames) Compress (pLeft + i, Right (i), nFrames - i);
	}
	m_bNew = false;
}
