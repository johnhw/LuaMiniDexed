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

// A float that two cores have
static inline void SetShared (float &rTo, float f)	{ __atomic_store (&rTo, &f, __ATOMIC_RELAXED); }
static inline float GetShared (const float &rFrom)	{ float f; __atomic_load (&rFrom, &f, __ATOMIC_RELAXED); return f; }

CTGTone::CTGTone (float fSampleRate)
:	m_fSampleRate (fSampleRate),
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

bool CTGTone::ApplyParam (unsigned nParam, const float *pApplied)
{
	const float f = pApplied[nParam];
	switch (nParam)
	{
	case TGParamCutoff:		SetShared (m_Set.fCutoff, f / 99.0f);	break;
	case TGParamResonance:		SetShared (m_Set.fResonance, f / 99.0f);	break;
	case TGParamFilterMode:		SetShared (m_Set.fMode, f);		break;
	case TGParamFilterDrive:	SetShared (m_Set.fFilterDrive, f / 99.0f);	break;
	case TGParamFilterOutput:	SetShared (m_Set.fOutput, f);		break;
	case TGParamFilterPoles:	SetShared (m_Set.fPoles, f);		break;
	case TGParamCompressor:		SetShared (m_Set.fCompressor, f);		break;
	case TGParamCompressorPreGain:	SetShared (m_Set.fComp[0], f);		break;
	case TGParamCompressorThreshold: SetShared (m_Set.fComp[1], f);		break;
	case TGParamCompressorRatio:	SetShared (m_Set.fComp[2], f);		break;
	case TGParamCompressorAttack:	SetShared (m_Set.fComp[3], f);		break;
	case TGParamCompressorRelease:	SetShared (m_Set.fComp[4], f);		break;
	default:			return false;
	}
	return true;
}

void CTGTone::Clear (void)
{
	for (unsigned c = 0; c < 2; c++)
	{
		for (TFilter &rFilter : m_Filter)
		{
			rFilter.Fx[c].clearAll ();
			rFilter.NL[c].reset ();
		}
	}
	m_Left.resetStates ();
	m_Right.resetStates ();
	m_nFade = 0;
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
	const unsigned nMode = Choice (GetShared (m_Set.fMode), 2);
	const float fCutoff = GetShared (m_Set.fCutoff), fResonance = GetShared (m_Set.fResonance), fDrive = GetShared (m_Set.fFilterDrive);
	const unsigned nPoles = Choice (GetShared (m_Set.fPoles), 4), nOutput = Choice (GetShared (m_Set.fOutput), 3);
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
	for (unsigned i = 0; i < 5; i++) f[i] = GetShared (m_Set.fComp[i]);
	if (memcmp (f, m_fCompNow, sizeof f) == 0) return;
	memcpy (m_fCompNow, f, sizeof f);
	m_Left.setPreGain_dB (f[0]);
	m_Left.setThresh_dBFS (f[1]);
	m_Left.setCompressionRatio (f[2]);
	m_Left.setAttack_sec (f[3] / 1000.0f, m_fSampleRate);
	m_Left.setRelease_sec (f[4] / 1000.0f, m_fSampleRate);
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

	if (m_bCalm && IsSilent (pLeft, nFrames) && IsSilent (pRight, nFrames))
	{
		m_bCalm = false;
		m_Left.resetStates ();
		m_Right.resetStates ();
	}
	const float fTo = GetShared (m_Set.fCompressor) >= 0.5f ? 1 : 0;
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
