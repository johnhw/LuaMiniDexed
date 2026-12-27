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
#include "ramp.h"
#include "trace.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>

const TEffectParameter CEffects::ReverbParameters[ReverbParameterUnknown] =
{
	{ "type", 0.0f, 1.0f, 0.0f, 1.0f, "", "plate,dattorro", 0 },
	{ "size", 0.0f, 1.0f, 0.7f, 0.01f, "", 0, 0 },
	{ "high_damp", 0.0f, 1.0f, 0.5f, 0.01f, "", 0, 0 },
	{ "low_damp", 0.0f, 1.0f, 0.5f, 0.01f, "", 0, 0 },
	{ "low_pass", 0.0f, 1.0f, 0.3f, 0.01f, "", 0, 0 },
	{ "diffusion", 0.0f, 1.0f, 0.65f, 0.01f, "", 0, 0 },
	{ "level", 0.0f, 4.0f, 1.0f, 0.01f, "", 0, 0 },	// up to +12 dB
};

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
	{ "reverb", "reverb", true, false, false, CEffects::ReverbParameters, CEffects::ReverbParameterUnknown },
	{ "dattorro", "reverb.dattorro", false, false, false, CDattorroReverb::Parameters, CDattorroReverb::ParameterUnknown },
	{ "delay", "delay", true, false, false, CFeedbackDelay::Parameters, CFeedbackDelay::ParameterUnknown },
	{ "chorus", "chorus", true, true, false, CChorus::Parameters, CChorus::ParameterUnknown },
	{ "eq", "eq", true, true, false, CEqualizer::Parameters, CEqualizer::ParameterUnknown },
	{ "stereo", "stereo", true, true, false, CStereo::Parameters, CStereo::ParameterUnknown },
	{ "compressor", "compressor", true, true, true, CCompressor::Parameters, CCompressor::ParameterUnknown },
};

static const char *BusNames[CEffects::BusUnknown] = { "main", "reverb", "delay" };

CEffects::CEffects (float fSampleRate, unsigned nChunkFrames)
:	m_nSetSteps (0),
	m_bParamsPending (false),
	m_fTempoPending (0.0f),
	m_nPendingSteps (0),
	m_bRoutePending (false),
	m_bClearPending (false),
	m_bClearAllPending (false),
	m_nNotFinite (0),
	m_fSampleRate (fSampleRate),
	m_nReverbType (0),
	m_fReverbLevelApplied (0.0f),
	m_nSteps (0),
	m_nRest (0)
{
	memset (m_bPending, 0, sizeof m_bPending);
	memset (m_fIn, 0, sizeof m_fIn);
	memset (m_bStale, 0, sizeof m_bStale);

	static_assert (CPlateReverb::MaxFrames >= CConfig::MaxChunkSize, "the plate's buffers");
	m_pPlate = new CPlateReverb (fSampleRate);
	m_pEffect[EffectReverb] = 0;
	m_pEffect[EffectDattorro] = m_pDattorro = new CDattorroReverb (fSampleRate);
	m_pEffect[EffectDelay] = m_pDelay = new CFeedbackDelay (fSampleRate);
	m_pEffect[EffectChorus] = new CChorus (fSampleRate);
	m_pEffect[EffectEQ] = new CEqualizer (fSampleRate);
	m_pEffect[EffectStereo] = new CStereo ();
	m_pEffect[EffectCompressor] = new CCompressor (fSampleRate);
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
	m_pPlate->Clear ();	// (the others are so from the start)
	TakeChanges ();		// (now: the audio core does not run yet)
}

CEffects::~CEffects (void)
{
	delete m_pSend[BusDelay];
	delete m_pSend[BusReverb];
	for (CEffect *p : m_pEffect) delete p;
	delete m_pPlate;
}

const char *CEffects::GetName (unsigned nEffect)
{
	return nEffect < EffectUnknown ? Effects[nEffect].pName : 0;
}

const char *CEffects::GetSection (unsigned nEffect)
{
	return nEffect < EffectUnknown ? Effects[nEffect].pSection : 0;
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
	m_fTempoPending = fBPM;
	m_SpinLock.Release ();
}

// Into the mailbox (a later value of the same parameter replaces it)
void CEffects::Post (unsigned nEffect, unsigned nParam, float fValue)
{
	m_SpinLock.Acquire ();
	m_fPending[nEffect][nParam] = fValue;
	m_bPending[nEffect][nParam] = true;
	m_bParamsPending = true;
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
	bool bPending = m_bPending[nEffect][nParam];
	float fPending = m_fPending[nEffect][nParam];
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
	if (nEffect == EffectReverb)
	{
		return i == ReverbLevel ? m_pPlate->get_level () : m_fReverbApplied[i];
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

	if (nEffect != EffectReverb)
	{
		m_pEffect[nEffect]->SetParameter (i, fValue);
		return;
	}

	// The reverb: two, which take the same as each can
	m_fReverbApplied[i] = fValue;
	switch (i)
	{
	case ReverbType:			// (BeginSends takes it, once the other has faded)
		break;
	case ReverbSize:
		m_pPlate->size (fValue);
		m_pDattorro->SetSize (fValue);
		break;
	case ReverbHighDamp:
		m_pPlate->hidamp (fValue);
		m_pDattorro->SetHighDamp (fValue);
		break;
	case ReverbLowDamp:
		m_pPlate->lodamp (fValue);
		break;
	case ReverbLowPass:
		m_pPlate->lowpass (fValue);
		m_pDattorro->SetLowPass (fValue);
		break;
	case ReverbDiffusion:
		m_pPlate->diffusion (fValue);
		m_pDattorro->SetDiffusion (fValue);
		break;
	case ReverbLevel:
		m_pPlate->level (fValue);
		break;
	}
}

// What it holds is gone: true once all is (Dattorro's lines take several chunks)
bool CEffects::ClearEffect (unsigned nEffect)
{
	if (nEffect != EffectReverb)
	{
		m_pEffect[nEffect]->Clear ();
		return true;
	}
	m_fReverbLevelApplied = 0.0f;
	bool &rUsed = m_bReverbUsed[m_nReverbType];
	if (!rUsed)
	{
		return true;
	}
	if (m_nReverbType == 1)
	{
		rUsed = !m_pDattorro->ClearSome ();
		return !rUsed;
	}
	m_pPlate->Clear ();
	rUsed = false;
	return true;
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
	float fValue[EffectUnknown][MaxParameters];
	bool bValue[EffectUnknown][MaxParameters];
	TStep Route[MaxSteps];
	unsigned nSteps = 0;

	m_SpinLock.Acquire ();
	bool bParams = m_bParamsPending;
	bool bRoute = m_bRoutePending;
	bool bClear = m_bClearPending;
	const bool bClearAll = m_bClearAllPending;
	if (bParams)
	{
		memcpy (fValue, m_fPending, sizeof fValue);
		memcpy (bValue, m_bPending, sizeof bValue);
		memset (m_bPending, 0, sizeof m_bPending);
	}
	if (bRoute)
	{
		nSteps = m_nPendingSteps;
		memcpy (Route, m_PendingRoute, nSteps * sizeof *Route);
	}
	const float fTempo = m_fTempoPending;
	m_fTempoPending = 0.0f;
	m_bParamsPending = m_bRoutePending = m_bClearPending = m_bClearAllPending = false;
	m_SpinLock.Release ();

	if (fTempo > 0.0f)
	{
		m_pDelay->SetTempo (fTempo);
	}
	if (bParams)
	{
		for (unsigned e = 0; e < EffectUnknown; e++)
		{
			for (unsigned p = 0; p < m_nParams[e]; p++)
			{
				if (bValue[e][p])
				{
					Apply (e, m_Param[e][p], fValue[e][p]);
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
	static const TStep Default[] =
	{
		{ EffectChorus, BusMain, BusMain },
		{ EffectDelay, BusDelay, BusMain },
		{ EffectReverb, BusReverb, BusMain },
		{ EffectEQ, BusMain, BusMain },
		{ EffectStereo, BusMain, BusMain },
		{ EffectCompressor, BusMain, BusMain },
	};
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

// It does nothing as it is set: its level is 0, say (and what ramps is there)
bool CEffects::IsIdle (unsigned nEffect)
{
	if (nEffect == EffectReverb)
	{
		return m_pPlate->get_level () == 0.0f && m_fReverbLevelApplied == 0.0f;
	}
	return m_pEffect[nEffect]->IsOff ();
}

// Whether an effect of the route runs in this chunk. Turned on or off, the reverb's type changed,
// all cleared: it goes over one chunk, is cleared when it is no longer heard, and comes over one
bool CEffects::Prepare (unsigned nEffect)
{
	float &rIn = m_fIn[nEffect];
	if (rIn > 0.0f && IsIdle (nEffect))
	{
		rIn = 0.0f;
		m_bStale[nEffect] = true;
	}
	const unsigned nType = (unsigned) m_fReverbApplied[ReverbType];
	const bool bOther = nEffect == EffectReverb && nType != m_nReverbType;
	if (rIn == 0.0f)
	{
		if (bOther)
		{
			m_nReverbType = nType;
			m_bStale[nEffect] = true;
		}
		if (m_bStale[nEffect] && m_nRest == 0)
		{
			m_bStale[nEffect] = !ClearEffect (nEffect);
		}
	}
	const bool bIn = m_bEnabled[nEffect] && !m_bStale[nEffect] && !(bOther && rIn > 0.0f) && !IsIdle (nEffect);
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

		switch (s.nEffect)
		{
		default:			// an insert
			static_cast<CInsert *> (m_pEffect[s.nEffect])->Process (pIn[0], pIn[1], nFrames);
			for (unsigned n = 0; fFrom != fTo && n < nFrames; n++)
			{
				const float fIn = RampGain (fFrom, fTo, n, nFrames);
				pOut[0][n] = m_Before[0][n] + fIn * (pOut[0][n] - m_Before[0][n]);
				pOut[1][n] = m_Before[1][n] + fIn * (pOut[1][n] - m_Before[1][n]);
			}
			break;

		case EffectDelay: {
			float (&Wet)[2][CConfig::MaxChunkSize] = m_Wet;
			m_pDelay->Process (pFrom[0], pFrom[1], Wet[0], Wet[1], nFrames);
			if (fTo < fFrom)
			{
				ScaleRamp (Wet[0], nFrames, fFrom, fTo);
				ScaleRamp (Wet[1], nFrames, fFrom, fTo);
			}
			dsp::Add (pOut[0], pOut[0], Wet[0], nFrames);
			dsp::Add (pOut[1], pOut[1], Wet[1], nFrames);
			// the echoes on into the reverb (if it is to read them)
			float fSend = m_pDelay->GetParameter (CFeedbackDelay::ParameterReverbSend);
			if (bNeed[BusReverb] && fSend > 0.0f)
			{
				for (unsigned n = 0; n < nFrames; n++)
				{
					Bus[BusReverb][0][n] += fSend * Wet[0][n];
					Bus[BusReverb][1][n] += fSend * Wet[1][n];
				}
			}
			} break;

		case EffectReverb: {
			float (&Wet)[2][CConfig::MaxChunkSize] = m_Wet;
			m_bReverbUsed[m_nReverbType] = true;
			if (m_nReverbType == 1)
			{
				m_pDattorro->Process (pFrom[0], pFrom[1], Wet[0], Wet[1], nFrames);
			}
			else
			{
				m_pPlate->Process (pFrom[0], pFrom[1], Wet[0], Wet[1], nFrames);
			}
			if (fTo < fFrom)
			{
				ScaleRamp (Wet[0], nFrames, fFrom, fTo);
				ScaleRamp (Wet[1], nFrames, fFrom, fTo);
			}
			// by the level (a change ramps over the buffer)
			float fLevel = m_pPlate->get_level ();
			ScaleRamp (Wet[0], nFrames, m_fReverbLevelApplied, fLevel);
			ScaleRamp (Wet[1], nFrames, m_fReverbLevelApplied, fLevel);
			dsp::Add (pOut[0], pOut[0], Wet[0], nFrames);
			dsp::Add (pOut[1], pOut[1], Wet[1], nFrames);
			m_fReverbLevelApplied = fLevel;
			} break;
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
	m_pPlate->get_state (Reverb);
	unsigned n = snprintf (pBuffer, nSize, " reverb");
	for (unsigned i = 0; i < 10 && n < nSize; i++)
	{
		n += snprintf (pBuffer + n, nSize - n, " %d", Micro (Reverb[i]));
	}
	for (unsigned e = EffectReverb + 1; e < EffectUnknown; e++)	// in thousandths
	{
		if (   !m_pEffect[e]->IsSet ()
		    || (e == EffectDattorro && m_fReverbApplied[ReverbType] != 1.0f)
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
