//
// effects.cpp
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
#include "effects.h"
#include "fromlua.h"
#include "ramp.h"
#include "trace.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>

const TEffectParameter CReverb::Parameters[] = { REVERB_PARAMETERS (EFFECT_ROW) };

static const TEffectParameter EnabledInfo = { "enabled", 0.0f, 1.0f, 1.0f, 1.0f, "", "off,on", 0 };
static const TEffectParameter DisabledInfo = { "enabled", 0.0f, 1.0f, 0.0f, 1.0f, "", "off,on", 0 };

static const struct
{
	const char *pName;
	const char *pSection;
	bool bRouted;
	bool bInsert;		// changes its input in place (a CInsert)
	bool bOff;		// routed, and off until enabled
	const TEffectParameter *pParams;
	unsigned nParams;
}
Effects[CEffects::EffectUnknown] =
{
	{ "reverb", "reverb", true, false, false, CReverb::Parameters, CReverb::ParameterUnknown },
	{ "dattorro", "reverb.dattorro", false, false, false, CDattorroReverb::Parameters, CDattorroReverb::ParameterUnknown },
	{ "delay", "delay", true, false, false, CFeedbackDelay::Parameters, CFeedbackDelay::ParameterUnknown },
	{ "chorus", "chorus", true, true, false, CChorus::Parameters, CChorus::ParameterUnknown },
	{ "eq", "eq", true, true, false, CEqualizer::Parameters, CEqualizer::ParameterUnknown },
	{ "stereo", "stereo", true, true, false, CStereo::Parameters, CStereo::ParameterUnknown },
	{ "compressor", "compressor", true, true, true, CCompressor::Parameters, CCompressor::ParameterUnknown },
	{ "drive", "drive", true, true, false, CDrive::Parameters, CDrive::ParameterUnknown },
	{ "phaser", "phaser", true, true, false, CPhaser::Parameters, CPhaser::ParameterUnknown },
};

static const char *BusNames[CEffects::BusUnknown] = { "main", "reverb", "delay" };

CEffects::CEffects (float fSampleRate, unsigned nChunkFrames)
:	m_nSetSteps (0),
	m_nPendingSteps (0),
	m_bRoutePending (false),
	m_bClearPending (false),
	m_bClearAllPending (false),
	m_nNotFinite (0),
	m_fSampleRate (fSampleRate),
	m_nSteps (0),
	m_nRest (0)
{
	memset (m_fIn, 0, sizeof m_fIn);
	memset (m_bStale, 0, sizeof m_bStale);

	static_assert (CPlateReverb::MaxFrames >= CConfig::MaxChunkSize, "the plate's buffers");
	CDattorroReverb *pDattorro = new CDattorroReverb (fSampleRate);
	m_pEffect[EffectDattorro] = pDattorro;
	m_pEffect[EffectReverb] = m_pReverb = new CReverb (fSampleRate, pDattorro);
	m_pEffect[EffectDelay] = m_pDelay = new CFeedbackDelay (fSampleRate);
	m_pEffect[EffectChorus] = new CChorus (fSampleRate);
	m_pEffect[EffectEQ] = new CEqualizer (fSampleRate);
	m_pEffect[EffectStereo] = new CStereo ();
	m_pEffect[EffectCompressor] = new CCompressor (fSampleRate);
	m_pEffect[EffectDrive] = new CDrive (fSampleRate);
	m_pEffect[EffectPhaser] = new CPhaser (fSampleRate);
	m_pSend[BusMain] = 0;
	m_pSend[BusReverb] = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);
	m_pSend[BusDelay] = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);

	for (unsigned e = 0; e < EffectUnknown; e++)
	{
		unsigned n = 0;
		for (unsigned i = 0; i < Effects[e].nParams; i++)
		{
			if (!(Effects[e].pParams[i].nFlags & TEffectParameter::FlagHidden))
			{
				assert (n < MaxParameters);
				m_Param[e][n++] = { &Effects[e].pParams[i], i };
			}
		}
		if (Effects[e].bRouted)
		{
			assert (n < MaxParameters);
			m_Param[e][n++] = { Effects[e].bOff ? &DisabledInfo : &EnabledInfo, Enabled };
		}
		m_nParams[e] = n;
		m_bEnabled[e] = true;

		for (unsigned p = 0; p < n; p++)
		{
			m_fSetting[e][p] = m_Param[e][p].pInfo->fDefault;
			Apply (e, m_Param[e][p], m_fSetting[e][p]);
		}
	}

	SetDefaultRoute ();
	m_pReverb->Clear ();	// (the others are so from the start)
	TakeChanges ();		// (now: the audio core does not run yet)
}

CEffects::~CEffects (void)
{
	delete m_pSend[BusDelay];
	delete m_pSend[BusReverb];
	for (CEffect *p : m_pEffect) delete p;
}

const char *CEffects::GetName (unsigned nEffect)
{
	return nEffect < EffectUnknown ? Effects[nEffect].pName : 0;
}

const char *CEffects::GetSection (unsigned nEffect)
{
	return nEffect < EffectUnknown ? Effects[nEffect].pSection : 0;
}

bool CEffects::IsRouted (unsigned nEffect)
{
	return nEffect < EffectUnknown && Effects[nEffect].bRouted;
}

bool CEffects::IsInsert (unsigned nEffect)
{
	return nEffect < EffectUnknown && Effects[nEffect].bInsert;
}

const char *CEffects::GetBusName (unsigned nBus)
{
	return nBus < BusUnknown ? BusNames[nBus] : 0;
}

unsigned CEffects::GetParameterCount (unsigned nEffect) const
{
	return nEffect < EffectUnknown ? m_nParams[nEffect] : 0;
}

const TEffectParameter *CEffects::GetParameterInfo (unsigned nEffect, unsigned nParam) const
{
	if (nEffect >= EffectUnknown || nParam >= m_nParams[nEffect])
	{
		return 0;
	}
	return m_Param[nEffect][nParam].pInfo;
}

float CEffects::Clamp (const TEffectParameter *pInfo, float fValue) const
{
	if (fValue < pInfo->fMin) fValue = pInfo->fMin;
	if (fValue > pInfo->fMax) fValue = pInfo->fMax;
	if (pInfo->pChoices)
	{
		fValue = floorf (fValue + 0.5f);
	}
	if (pInfo->nFlags & TEffectParameter::FlagWhole)
	{
		fValue = pInfo->fMin + pInfo->fStep * floorf ((fValue - pInfo->fMin) / pInfo->fStep + 0.5f);
	}
	return fValue;
}

void CEffects::SetParameter (unsigned nEffect, unsigned nParam, float fValue)
{
	const TEffectParameter *pInfo = GetParameterInfo (nEffect, nParam);
	if (!pInfo || isnan (fValue))
	{
		return;
	}
	fValue = Clamp (pInfo, fValue);

	TRACE (TraceSynth, "fx %s.%s v=%d", Effects[nEffect].pName, pInfo->pName,
	       (int) lrintf (fValue * 1000.0f));

	m_fSetting[nEffect][nParam] = fValue;
	Post (nEffect, nParam, fValue);
}

void CEffects::SetTempo (float fBPM)
{
	if (!(fBPM > 0.0f)) return;
	m_SpinLock.Acquire ();
	m_Pending.Put (Tempo, fBPM);
	m_SpinLock.Release ();
}

// Into the mailbox (a later value of the same parameter replaces it)
void CEffects::Post (unsigned nEffect, unsigned nParam, float fValue)
{
	m_SpinLock.Acquire ();
	m_Pending.Put (nEffect * MaxParameters + nParam, fValue);
	m_SpinLock.Release ();
}

float CEffects::GetParameter (unsigned nEffect, unsigned nParam) const
{
	if (nEffect >= EffectUnknown || nParam >= m_nParams[nEffect])
	{
		return NAN;
	}
	return m_fSetting[nEffect][nParam];
}

void CEffects::ApplyParameter (unsigned nEffect, unsigned nParam, float fValue)
{
	const TEffectParameter *pInfo = GetParameterInfo (nEffect, nParam);
	if (!pInfo || isnan (fValue))
	{
		return;
	}
	Post (nEffect, nParam, Clamp (pInfo, fValue));
}

void CEffects::RestoreParameter (unsigned nEffect, unsigned nParam)
{
	if (nEffect < EffectUnknown && nParam < m_nParams[nEffect])
	{
		ApplyParameter (nEffect, nParam, m_fSetting[nEffect][nParam]);
	}
}

float CEffects::GetApplied (unsigned nEffect, unsigned nParam) const
{
	if (nEffect >= EffectUnknown || nParam >= m_nParams[nEffect])
	{
		return NAN;
	}
	m_SpinLock.Acquire ();
	const bool bPending = m_Pending.Has (nEffect * MaxParameters + nParam);
	const float fPending = m_Pending.Get (nEffect * MaxParameters + nParam);
	m_SpinLock.Release ();
	if (bPending)
	{
		return fPending;
	}
	unsigned i = m_Param[nEffect][nParam].nIndex;
	if (i == Enabled)
	{
		return m_bEnabled[nEffect] ? 1.0f : 0.0f;
	}
	return m_pEffect[nEffect]->GetParameter (i);
}

// To the effect (on the audio core, or in the constructor)
void CEffects::Apply (unsigned nEffect, const TParam &Param, float fValue)
{
	unsigned i = Param.nIndex;
	if (i == Enabled)
	{
		m_bEnabled[nEffect] = fValue >= 0.5f;	// (it comes and goes: BeginSends)
		return;
	}

	m_pEffect[nEffect]->SetParameter (i, fValue);
}

void CEffects::Clear (bool bInserts)
{
	m_SpinLock.Acquire ();
	m_bClearPending = true;
	m_bClearAllPending = m_bClearAllPending || bInserts;
	m_SpinLock.Release ();
}

bool CEffects::SetRoute (const TStep *pSteps, unsigned nSteps)
{
	if (nSteps > MaxSteps)
	{
		return false;
	}
	bool bUsed[EffectUnknown] = { false };
	for (unsigned i = 0; i < nSteps; i++)
	{
		const TStep &s = pSteps[i];
		if (   s.nEffect >= EffectUnknown || !Effects[s.nEffect].bRouted
		    || bUsed[s.nEffect]
		    || s.nFrom >= BusUnknown || s.nTo >= BusUnknown
		    || (Effects[s.nEffect].bInsert && s.nFrom != s.nTo))
		{
			return false;
		}
		bUsed[s.nEffect] = true;
	}

	TRACE (TraceSynth, "fx route n=%u", nSteps);

	memcpy (m_SetRoute, pSteps, nSteps * sizeof *pSteps);
	m_nSetSteps = nSteps;

	m_SpinLock.Acquire ();
	memcpy (m_PendingRoute, pSteps, nSteps * sizeof *pSteps);
	m_nPendingSteps = nSteps;
	m_bRoutePending = true;
	m_SpinLock.Release ();

	return true;
}

unsigned CEffects::GetRoute (TStep *pSteps, unsigned nMax) const
{
	unsigned n = m_nSetSteps < nMax ? m_nSetSteps : nMax;
	memcpy (pSteps, m_SetRoute, n * sizeof *pSteps);
	return m_nSetSteps;
}

// The audio core: the route in use; what an effect out of it holds would be stale when it comes
// back
void CEffects::ApplyRoute (const TStep *pSteps, unsigned nSteps)
{
	bool bUsed[EffectUnknown] = { false };
	for (unsigned i = 0; i < nSteps; i++)
	{
		bUsed[pSteps[i].nEffect] = true;
	}
	memcpy (m_Route, pSteps, nSteps * sizeof *pSteps);
	m_nSteps = nSteps;
	for (unsigned e = 0; e < EffectUnknown; e++)
	{
		if (!bUsed[e] && m_fIn[e] > 0.0f)
		{
			m_fIn[e] = 0.0f;
			m_bStale[e] = true;
		}
	}
}

// The audio core: the mailbox copied out under the lock, then applied
// without it
void CEffects::TakeChanges (void)
{
	TStep Route[MaxSteps];
	unsigned nSteps = 0;

	m_SpinLock.Acquire ();
	if (!m_Pending.Any () && !m_bRoutePending && !m_bClearPending)
	{
		m_SpinLock.Release ();
		return;
	}
	const auto Changes = m_Pending.Take ();
	bool bRoute = m_bRoutePending;
	bool bClear = m_bClearPending;
	const bool bClearAll = m_bClearAllPending;
	if (bRoute)
	{
		nSteps = m_nPendingSteps;
		memcpy (Route, m_PendingRoute, nSteps * sizeof *Route);
	}
	m_bRoutePending = m_bClearPending = m_bClearAllPending = false;
	m_SpinLock.Release ();

	if (Changes.Has (Tempo))
	{
		m_pDelay->SetTempo (Changes.Get (Tempo));
	}
	if (Changes.Any ())
	{
		for (unsigned e = 0; e < EffectUnknown; e++)
		{
			for (unsigned p = 0; p < m_nParams[e]; p++)
			{
				if (Changes.Has (e * MaxParameters + p))
				{
					Apply (e, m_Param[e][p], Changes.Get (e * MaxParameters + p));
				}
			}
		}
	}
	if (bRoute)
	{
		ApplyRoute (Route, nSteps);
	}
	if (bClear)
	{
		for (unsigned e = 0; e < EffectUnknown; e++)
		{
			if (bClearAll || !Effects[e].bInsert)
			{
				m_bStale[e] = e != EffectDattorro;	// (it goes with the reverb)
			}
		}
		m_nRest = (unsigned) (RestTime * m_fSampleRate);
	}
}

void CEffects::SetDefaultRoute (void)
{
	static const TStep Default[] = { DEFAULT_ROUTE };	// (made from lua/fx.lua)
	SetRoute (Default, sizeof Default / sizeof Default[0]);
}

void CEffects::SetSend (unsigned nBus, unsigned nTG, float fGain)
{
	if (nBus < BusUnknown && m_pSend[nBus] && nTG < CConfig::AllToneGenerators)
	{
		m_pSend[nBus]->gain (nTG, fGain > 0.0f ? fGain * fGain : 0.0f);
	}
}

void CEffects::SetPan (unsigned nTG, float fPan)
{
	if (nTG < CConfig::AllToneGenerators)
	{
		m_pSend[BusReverb]->pan (nTG, fPan);
		m_pSend[BusDelay]->pan (nTG, fPan);
	}
}

float CEffects::GetSendMultiplier (unsigned nBus, unsigned nTG) const
{
	if (nBus < BusUnknown && m_pSend[nBus] && nTG < CConfig::AllToneGenerators)
	{
		return m_pSend[nBus]->getMultiplier (nTG);
	}
	return NAN;
}

float CEffects::GetSendPanorama (unsigned nBus, unsigned nTG, unsigned nSide) const
{
	if (nBus < BusUnknown && m_pSend[nBus] && nTG < CConfig::AllToneGenerators && nSide < 2)
	{
		return m_pSend[nBus]->getPanorama (nTG, nSide);
	}
	return NAN;
}

// Whether an effect of the route runs in this chunk. Turned on or off, the reverb's type changed,
// all cleared: it goes over one chunk, is cleared when it is no longer heard, and comes over one
bool CEffects::Prepare (unsigned nEffect)
{
	float &rIn = m_fIn[nEffect];
	CEffect *pEffect = m_pEffect[nEffect];
	if (rIn > 0.0f && pEffect->IsOff ())
	{
		rIn = 0.0f;
		m_bStale[nEffect] = true;
	}
	if (rIn == 0.0f)
	{
		if ((m_bStale[nEffect] || pEffect->IsChanging ()) && m_nRest == 0)
		{
			m_bStale[nEffect] = !pEffect->ClearSome ();
		}
	}
	const bool bIn = m_bEnabled[nEffect] && !m_bStale[nEffect] && !pEffect->IsChanging () && !pEffect->IsOff ();
	m_fTo[nEffect] = bIn ? 1.0f : 0.0f;
	return bIn || rIn > 0.0f;
}

void CEffects::BeginSends (unsigned nFrames)
{
	assert (nFrames <= CConfig::MaxChunkSize);
	TakeChanges ();

	bool *bActive = m_bActiveNow;
	bool *bNeed = m_bNeedNow;
	for (unsigned e = 0; e < EffectUnknown; e++)
	{
		bActive[e] = false;
	}
	bNeed[BusMain] = true;
	for (unsigned b = BusReverb; b < BusUnknown; b++)
	{
		bNeed[b] = false;
	}
	for (unsigned i = 0; i < m_nSteps; i++)
	{
		const TStep &s = m_Route[i];
		bActive[s.nEffect] = Prepare (s.nEffect);
		if (bActive[s.nEffect])
		{
			bNeed[s.nFrom] = true;
			bNeed[s.nTo] = true;	// (one nothing reads is written too: NULL)
		}
	}
	m_nRest = m_nRest > nFrames ? m_nRest - nFrames : 0;

	for (unsigned b = BusReverb; b < BusUnknown; b++)
	{
		m_pBus[b][0] = m_pBus[b][1] = 0;
		if (bNeed[b])
		{
			m_pSend[b]->getBuffers (m_pBus[b]);
			m_pSend[b]->zeroFill ();
		}
	}
}

void CEffects::AddSends (unsigned nTG, float *pLeft, float *pRight)
{
	for (unsigned b = BusReverb; b < BusUnknown; b++)
	{
		if (m_bNeedNow[b])
		{
			m_pSend[b]->doAddMix (nTG, pLeft, pRight);
		}
	}
}

// A buffer's last frame not a finite number: an effect's state has a NaN
// or an inf, and its feedback keeps it for ever (all silent after the
// conversion). (Once in the state, every later frame has it.)
static inline bool NotFinite (const float *pL, const float *pR, unsigned nFrames)
{
	return !isfinite (pL[nFrames - 1]) || !isfinite (pR[nFrames - 1]);
}

void CEffects::ProcessSteps (float *pMainL, float *pMainR, unsigned nFrames)
{
	const bool *bActive = m_bActiveNow;
	const bool *bNeed = m_bNeedNow;
	float *(&Bus)[BusUnknown][2] = m_pBus;
	Bus[BusMain][0] = pMainL;
	Bus[BusMain][1] = pMainR;

	for (unsigned i = 0; i < m_nSteps; i++)
	{
		const TStep &s = m_Route[i];
		if (!bActive[s.nEffect])
		{
			continue;
		}
		float **pIn = Bus[s.nFrom];
		float **pOut = Bus[s.nTo];

		// It comes, or goes (Prepare): an insert's sound goes over from its input to what it
		// makes of it, or back. Another's input comes in, and what it makes goes out
		const float fFrom = m_fIn[s.nEffect], fTo = m_fTo[s.nEffect];
		const bool bInsert = Effects[s.nEffect].bInsert;
		const float *pFrom[2] = { pIn[0], pIn[1] };
		m_fIn[s.nEffect] = fTo;
		if (fFrom != fTo && (bInsert || fTo > fFrom))
		{
			for (unsigned c = 0; c < 2; c++)
			{
				memcpy (m_Before[c], pIn[c], nFrames * sizeof (float));
				if (!bInsert) ScaleRamp (m_Before[c], nFrames, fFrom, fTo);
				pFrom[c] = m_Before[c];
			}
		}
		if (fTo == 0.0f)
		{
			m_bStale[s.nEffect] = true;
		}

		if (bInsert)
		{
			static_cast<CInsert *> (m_pEffect[s.nEffect])->Process (pIn[0], pIn[1], nFrames);
			for (unsigned n = 0; fFrom != fTo && n < nFrames; n++)
			{
				const float fIn = RampGain (fFrom, fTo, n, nFrames);
				pOut[0][n] = m_Before[0][n] + fIn * (pOut[0][n] - m_Before[0][n]);
				pOut[1][n] = m_Before[1][n] + fIn * (pOut[1][n] - m_Before[1][n]);
			}
		}
		else
		{
			CReturn *pReturn = static_cast<CReturn *> (m_pEffect[s.nEffect]);
			pReturn->Process (pFrom[0], pFrom[1], m_Wet[0], m_Wet[1], nFrames);
			if (fTo < fFrom)
			{
				ScaleRamp (m_Wet[0], nFrames, fFrom, fTo);
				ScaleRamp (m_Wet[1], nFrames, fFrom, fTo);
			}
			pReturn->ApplyLevel (m_Wet[0], m_Wet[1], nFrames);
			dsp::Add (pOut[0], pOut[0], m_Wet[0], nFrames);
			dsp::Add (pOut[1], pOut[1], m_Wet[1], nFrames);
			// the echoes on into the reverb (if it is to read them)
			const float fSend = s.nEffect == EffectDelay ? m_pDelay->GetParameter (CFeedbackDelay::ParameterReverbSend) : 0.0f;
			for (unsigned n = 0; bNeed[BusReverb] && fSend > 0.0f && n < nFrames; n++)
			{
				Bus[BusReverb][0][n] += fSend * m_Wet[0][n];
				Bus[BusReverb][1][n] += fSend * m_Wet[1][n];
			}
		}

		// A NaN or inf (from a TG, or the effect's own state): the
		// effect cleared and this chunk's buses silenced, so that it
		// does not latch (a panic did not clear the effects)
		if (nFrames > 0 && (NotFinite (pIn[0], pIn[1], nFrames) || NotFinite (pOut[0], pOut[1], nFrames)))
		{
			m_fIn[s.nEffect] = 0.0f;
			m_bStale[s.nEffect] = true;
			memset (pIn[0], 0, nFrames * sizeof (float));
			memset (pIn[1], 0, nFrames * sizeof (float));
			memset (pOut[0], 0, nFrames * sizeof (float));
			memset (pOut[1], 0, nFrames * sizeof (float));
			m_nNotFinite++;
		}
	}
}

static int Milli (float fValue)
{
	return (int) lrintf (fValue * 1000.0f);
}

unsigned CEffects::Dump (char *pBuffer, unsigned nSize)
{
	float Reverb[10];
	m_pReverb->GetPlateState (Reverb);
	unsigned n = snprintf (pBuffer, nSize, " reverb");
	for (unsigned i = 0; i < 10 && n < nSize; i++)
	{
		n += snprintf (pBuffer + n, nSize - n, " %d", Micro (Reverb[i]));
	}
	for (unsigned e = EffectReverb + 1; e < EffectUnknown; e++)	// in thousandths
	{
		if (   !m_pEffect[e]->IsSet ()
		    || (e == EffectDattorro && m_pReverb->GetParameter (CReverb::ParameterType) != 1.0f)
		    || (e == EffectCompressor && !m_bEnabled[e]))
		{
			continue;
		}
		if (n < nSize)
		{
			n += snprintf (pBuffer + n, nSize - n, " %s", Effects[e].pName);
		}
		for (unsigned i = 0; i < Effects[e].nParams && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d", Milli (m_pEffect[e]->GetParameter (i)));
		}
	}
	return n < nSize ? n : nSize - 1;
}
