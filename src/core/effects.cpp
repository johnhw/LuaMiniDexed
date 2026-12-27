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
	bool bOff;		// routed, and off until enabled
	const TEffectParameter *pParams;
	unsigned nParams;
}
Effects[CEffects::EffectUnknown] =
{
	{ "reverb", "reverb", true, false, CEffects::ReverbParameters, CEffects::ReverbParameterUnknown },
	{ "dattorro", "reverb.dattorro", false, false, CDattorroReverb::Parameters, CDattorroReverb::ParameterUnknown },
	{ "delay", "delay", true, false, CFeedbackDelay::Parameters, CFeedbackDelay::ParameterUnknown },
	{ "chorus", "chorus", true, false, CChorus::Parameters, CChorus::ParameterUnknown },
	{ "eq", "eq", true, false, CEqualizer::Parameters, CEqualizer::ParameterUnknown },
	{ "stereo", "stereo", true, false, CStereo::Parameters, CStereo::ParameterUnknown },
	{ "compressor", "compressor", true, true, CCompressor::Parameters, CCompressor::ParameterUnknown },
};

static const char *BusNames[CEffects::BusUnknown] = { "main", "reverb", "delay" };

// Inserts change their input in place
static bool IsInsert (unsigned nEffect)
{
	return    nEffect == CEffects::EffectChorus || nEffect == CEffects::EffectEQ
	       || nEffect == CEffects::EffectStereo || nEffect == CEffects::EffectCompressor;
}

CEffects::CEffects (float fSampleRate, unsigned nChunkFrames)
:	m_nSetSteps (0),
	m_bParamsPending (false),
	m_fTempoPending (0.0f),
	m_nPendingSteps (0),
	m_bRoutePending (false),
	m_bClearPending (false),
	m_nNotFinite (0),
	m_nReverbType (0),
	m_fReverbLevelApplied (0.0f),
	m_nSteps (0)
{
	memset (m_bPending, 0, sizeof m_bPending);

	m_pPlate = new AudioEffectPlateReverb (fSampleRate);
	m_pDattorro = new CDattorroReverb (fSampleRate);
	m_pDelay = new CFeedbackDelay (fSampleRate);
	m_pChorus = new CChorus (fSampleRate);
	m_pEQ = new CEqualizer (fSampleRate);
	m_pStereo = new CStereo ();
	m_pCompressor = new CCompressor (fSampleRate);
	m_pSend[BusMain] = 0;
	m_pSend[BusReverb] = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);
	m_pSend[BusDelay] = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);
	m_pPlate->set_bypass (false);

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
	Clear ();
	TakeChanges ();		// (now: the audio core does not run yet)
}

CEffects::~CEffects (void)
{
	delete m_pSend[BusDelay];
	delete m_pSend[BusReverb];
	delete m_pCompressor;
	delete m_pStereo;
	delete m_pEQ;
	delete m_pChorus;
	delete m_pDelay;
	delete m_pDattorro;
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
	switch (nEffect)
	{
	case EffectReverb:
		return i == ReverbLevel ? m_pPlate->get_level () : m_fReverbApplied[i];
	case EffectDattorro:	return m_pDattorro->GetParameter ((CDattorroReverb::TParameter) i);
	case EffectDelay:	return m_pDelay->GetParameter ((CFeedbackDelay::TParameter) i);
	case EffectChorus:	return m_pChorus->GetParameter ((CChorus::TParameter) i);
	case EffectEQ:		return m_pEQ->GetParameter ((CEqualizer::TParameter) i);
	case EffectStereo:	return m_pStereo->GetParameter ((CStereo::TParameter) i);
	case EffectCompressor:	return m_pCompressor->GetParameter ((CCompressor::TParameter) i);
	}
	return NAN;
}

// To the effect (on the audio core, or in the constructor)
void CEffects::Apply (unsigned nEffect, const TParam &Param, float fValue)
{
	unsigned i = Param.nIndex;
	if (i == Enabled)
	{
		bool bOn = fValue >= 0.5f;
		if (bOn && !m_bEnabled[nEffect])	// what it holds is stale
		{
			ClearEffect (nEffect);
		}
		m_bEnabled[nEffect] = bOn;
		return;
	}

	switch (nEffect)
	{
	case EffectReverb:
		m_fReverbApplied[i] = fValue;
		switch (i)
		{
		case ReverbType:
			if ((unsigned) fValue != m_nReverbType)
			{
				m_nReverbType = (unsigned) fValue;
				ClearEffect (EffectReverb);	// the new one's tail is stale
			}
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
			if (fValue > 0.0f && m_pPlate->get_level () == 0.0f
			    && m_fReverbLevelApplied == 0.0f)
			{
				ClearEffect (EffectReverb);	// the tail stopped at 0: stale
			}
			m_pPlate->level (fValue);
			break;
		}
		break;

	case EffectDattorro:
		m_pDattorro->SetParameter ((CDattorroReverb::TParameter) i, fValue);
		break;
	case EffectDelay:
		m_pDelay->SetParameter ((CFeedbackDelay::TParameter) i, fValue);
		break;
	case EffectChorus:
		m_pChorus->SetParameter ((CChorus::TParameter) i, fValue);
		break;
	case EffectEQ:
		m_pEQ->SetParameter ((CEqualizer::TParameter) i, fValue);
		break;
	case EffectStereo:
		m_pStereo->SetParameter ((CStereo::TParameter) i, fValue);
		break;
	case EffectCompressor:
		m_pCompressor->SetParameter ((CCompressor::TParameter) i, fValue);
		break;
	}
}

void CEffects::ClearEffect (unsigned nEffect)
{
	switch (nEffect)
	{
	case EffectReverb:
		m_pPlate->clear ();
		m_pDattorro->Clear ();
		m_fReverbLevelApplied = 0.0f;
		break;
	case EffectDelay:	m_pDelay->Clear ();	break;
	case EffectChorus:	m_pChorus->Clear ();	break;
	case EffectEQ:		m_pEQ->Clear ();	break;
	case EffectStereo:	m_pStereo->Clear ();	break;
	case EffectCompressor:	m_pCompressor->Clear ();	break;
	}
}

void CEffects::Clear (void)
{
	m_SpinLock.Acquire ();
	m_bClearPending = true;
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
		    || (IsInsert (s.nEffect) && s.nFrom != s.nTo))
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

// The audio core: the route in use; an effect out of it is cleared (what
// it holds would be stale when it comes back)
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
		if (!bUsed[e])
		{
			ClearEffect (e);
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
	m_bParamsPending = m_bRoutePending = m_bClearPending = false;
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
			ClearEffect (e);
		}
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

// Whether the effect runs in this buffer (on, and not silent)
bool CEffects::IsActive (unsigned nEffect)
{
	if (!m_bEnabled[nEffect])
	{
		return false;
	}
	switch (nEffect)
	{
	case EffectReverb:
		return m_pPlate->get_level () > 0.0f || m_fReverbLevelApplied > 0.0f;
	case EffectDelay:	return !m_pDelay->IsOff ();
	case EffectChorus:	return !m_pChorus->IsOff ();
	case EffectEQ:		return !m_pEQ->IsOff ();
	case EffectStereo:	return !m_pStereo->IsOff ();
	case EffectCompressor:	return true;
	}
	return false;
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
		bActive[s.nEffect] = IsActive (s.nEffect);
		if (bActive[s.nEffect])
		{
			bNeed[s.nFrom] = true;
			bNeed[s.nTo] = true;	// (one nothing reads is written too: NULL)
		}
	}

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

		switch (s.nEffect)
		{
		case EffectChorus:
			m_pChorus->Process (pIn[0], pIn[1], nFrames);
			break;

		case EffectEQ:
			m_pEQ->Process (pIn[0], pIn[1], nFrames);
			break;

		case EffectStereo:
			m_pStereo->Process (pIn[0], pIn[1], nFrames);
			break;

		case EffectCompressor:
			m_pCompressor->Process (pIn[0], pIn[1], nFrames);
			break;

		case EffectDelay: {
			float (&Wet)[2][CConfig::MaxChunkSize] = m_Wet;
			m_pDelay->Process (pIn[0], pIn[1], Wet[0], Wet[1], nFrames);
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
			if (m_nReverbType == 1)
			{
				m_pDattorro->Process (pIn[0], pIn[1], Wet[0], Wet[1], nFrames);
			}
			else
			{
				m_pPlate->doReverb (pIn[0], pIn[1], Wet[0], Wet[1], nFrames);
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
			ClearEffect (s.nEffect);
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
	if (m_nReverbType == 1 && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " dattorro");	// in thousandths
		for (unsigned i = 0; i < CDattorroReverb::ParameterUnknown && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d",
				       Milli (m_pDattorro->GetParameter ((CDattorroReverb::TParameter) i)));
		}
	}
	if (m_pDelay->GetParameter (CFeedbackDelay::ParameterLevel) > 0.0f && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " delay");
		for (unsigned i = 0; i < CFeedbackDelay::ParameterUnknown && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d",
				       Milli (m_pDelay->GetParameter ((CFeedbackDelay::TParameter) i)));
		}
	}
	if (m_pChorus->GetParameter (CChorus::ParameterLevel) > 0.0f && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " chorus");
		for (unsigned i = 0; i < CChorus::ParameterUnknown && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d",
				       Milli (m_pChorus->GetParameter ((CChorus::TParameter) i)));
		}
	}
	if (!m_pEQ->IsFlat () && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " eq");
		for (unsigned i = 0; i < CEqualizer::ParameterUnknown && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d",
				       Milli (m_pEQ->GetParameter ((CEqualizer::TParameter) i)));
		}
	}
	if (!m_pStereo->IsOff () && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " stereo %d %d",
			       Milli (m_pStereo->GetParameter (CStereo::ParameterWidth)),
			       Milli (m_pStereo->GetParameter (CStereo::ParameterPosition)));
	}
	if (m_bEnabled[EffectCompressor] && n < nSize)
	{
		n += snprintf (pBuffer + n, nSize - n, " compressor");
		for (unsigned i = 0; i < CCompressor::ParameterUnknown && n < nSize; i++)
		{
			n += snprintf (pBuffer + n, nSize - n, " %d",
				       Milli (m_pCompressor->GetParameter ((CCompressor::TParameter) i)));
		}
	}
	return n < nSize ? n : nSize - 1;
}
