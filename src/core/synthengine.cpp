//
// synthengine.cpp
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
#include "synthengine.h"
#include "common.h"
#include "trace.h"
#include "ramp.h"
#include "tap.h"
#include "notemod.h"
#include "dsp/dsp.h"
#include <string.h>
#include <stdio.h>
#include <assert.h>
#include <math.h>

CSynthEngine::CSynthEngine (unsigned nToneGenerators, unsigned nPolyphony, unsigned nSampleRate,
			    unsigned nChunkFrames, unsigned nEngineType, unsigned nOversampling)
:	m_nToneGenerators (nToneGenerators),
	m_nPolyphony (nPolyphony),
	m_nSampleRate (nSampleRate),
	m_nVoices (CConfig::MaxNotes),
	m_nEngineType (nEngineType),
	m_nOversampling (nOversampling),
	m_nTuneOffset (0),
	nMasterVolume (1.0f),
	m_fMasterVolumeApplied (1.0f),
	m_nFramesToProcess (0),
	m_Effects (nSampleRate, nChunkFrames),
	m_fMasterVolumeSetting (1.0f),
	m_bMute (false),
	m_Curves (ApplyCurveStub, this)
{
	if (m_nToneGenerators < 1 || m_nToneGenerators > CConfig::AllToneGenerators)
	{
		m_nToneGenerators = CConfig::AllToneGenerators;
	}

	// Each TG has voices for the most notes (its core's nMaxVoices; a voice
	// that does not play costs no time) and plays engine.polyphony of them,
	// or its own polyphony setting (TGParamPolyphony), if it has as many
	static_assert (CConfig::MaxNotes == 64, "tgparam.h's polyphony range");
	if (m_nPolyphony < 1 || m_nPolyphony > CConfig::MaxNotes)
	{
		m_nPolyphony = DEFAULT_Polyphony;
	}

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			m_nTGParam[i][p] = GetTGDefault (p);
			m_fTGApplied[i][p] = GetTGDefault (p);
		}
		m_bTuned[i] = false;
		m_nNoteLimitLow[i] = 0;
		m_nNoteLimitHigh[i] = 127;
		m_nNoteShift[i] = 0;
		memset (m_nKeyPitch[i], -1, sizeof m_nKeyPitch[i]);
		memset (m_nDroned[i], 0, sizeof m_nDroned[i]);

		m_pTG[i] = 0;
		m_Played[i] = { 0, false };
	}

	tg_mixer = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);

	// The TGs' output delays, for the longest delay a TG may have
	m_nMaxTGDelay = (unsigned) ceilf (TGParamInfo[TGParamDelay].nMax * (float) nSampleRate / 100000.0f);
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_TGDelay[nTG][0].Allocate (m_nMaxTGDelay);
		m_nTGDelay[nTG] = 0;
		m_nTGDelayFrom[nTG] = m_nTGDelayTo[nTG] = 0;
		m_nTGDelayFade[nTG] = 0;
		m_nTGDelaySince[nTG] = m_nMaxTGDelay;	// (the line is new)
	}

	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_pTG[nTG] = GetSynth (nTG, 0);
		assert (m_pTG[nTG]);
		m_pTG[nTG]->SetVoices ((uint8_t) TGVoices (nTG));
		m_pNext[nTG] = m_pTG[nTG];
		m_Played[nTG] = { m_pTG[nTG], false };
	}

	// Every TG parameter's default (tgparam.h) applied, so that the engine
	// is as its stored parameters say before Lua sets anything
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			ApplyTGParam (p, nTG, (float) GetTGDefault (p));
		}
	}
}

const TCoreInfo *CSynthEngine::GetCoreInfo (unsigned nCore)
{
#define CORE_INFO(name)	&name::Info,
	static const TCoreInfo *const Cores[] = { SYNTH_CORES (CORE_INFO) };
#undef CORE_INFO
	static_assert (sizeof Cores / sizeof *Cores <= MaxCores, "MaxCores");
	return nCore < sizeof Cores / sizeof *Cores ? Cores[nCore] : 0;
}

int CSynthEngine::GetTGDefault (unsigned nParam, unsigned nCore)
{
	return (*GetCoreInfo (nCore)->GetTGDefault) (nParam, TGParamInfo[nParam].nDefault);
}

// A TG's synth of a core, made if it has not had one (md_tg_core_set sees that there is memory: a
// new that fails ends in a restart)
CTG *CSynthEngine::GetSynth (unsigned nTG, unsigned nCore)
{
	const TCoreInfo &rCore = *GetCoreInfo (nCore);
	assert (rCore.nMaxVoices >= 1 && rCore.nMaxVoices <= CConfig::MaxNotes);
	if (m_pSynth[nTG][nCore] == 0)
	{
		if (rCore.nChannels == 2 && !m_TGDelay[nTG][1].IsAllocated ()) m_TGDelay[nTG][1].Allocate (m_nMaxTGDelay);
		m_pSynth[nTG][nCore] = (*rCore.pCreate) (m_nSampleRate, m_nOversampling, nTG, m_nEngineType);
		if (m_pSynth[nTG][nCore] != 0) m_pSynth[nTG][nCore]->SetInfo (&rCore), m_pSynth[nTG][nCore]->SetNumber (nTG);
	}
	return m_pSynth[nTG][nCore];
}

// STEPS: 1 the old one's notes and curves end, 2 the new one is made and set, 3 core 1 is shown it; cut: no; retry: with no memory nothing has changed
// CRITICAL (race): the audio core renders a synth that is half set up; held by: the curves stopped first; m_pTG, the settings, then m_pNext; the old one has a last chunk, and no synth is ever freed
bool CSynthEngine::SetCore (unsigned nTG, unsigned nCore)
{
	if (nTG >= m_nToneGenerators || GetCoreInfo (nCore) == 0) return false;
	if (nCore == m_nCore[nTG]) return true;
	CTG *pNew = GetSynth (nTG, nCore);
	if (pNew == 0) return false;
	TRACE (TraceSynth, "core tg=%u %s", nTG + 1, GetCoreInfo (nCore)->pName);

	m_pTG[nTG]->Control (CTG::ControlPanic, 0);
	memset (m_nKeyPitch[nTG], -1, sizeof m_nKeyPitch[nTG]);
	memset (m_nDroned[nTG], 0, sizeof m_nDroned[nTG]);
	m_Curves.StopCores (nTG);
	pNew->ClearSound ();			// (what its filters still had as the TG left it)
	for (unsigned n = 0; n < pNew->GetInfo ()->nVoiceParams; n++) pNew->MoveVoiceParam (n, NAN);
	for (unsigned n = 0; n < pNew->GetInfo ()->nCurveTargets; n++) pNew->ApplyCurveTarget (n, 0.0f);
	m_nCore[nTG] = nCore;
	// (from here the TG's curves, on the audio's core, move the new one's settings; it
	// is rendered once m_pNext has it, all set)
	__atomic_store_n (&m_pTG[nTG], pNew, __ATOMIC_RELEASE);
	for (unsigned p = 0; p < TGParamCount; p++) ApplyTGParam (p, nTG, ReadShared (m_fTGApplied[nTG][p]));	// (as a curve left it)
	for (unsigned i = 0; i < 4; i++) pNew->SetResponse (i, m_bResponse[nTG][i] ? m_Response[nTG][i] : 0);
	ApplyTuning (nTG);
	static const unsigned Kept[] = { CTG::ControlSustain, CTG::ControlHold, CTG::ControlModWheel, CTG::ControlBreath,
					 CTG::ControlFoot, CTG::ControlAftertouch, CTG::ControlRefresh };
	for (unsigned nControl : Kept) pNew->Control (nControl, m_uchControl[nTG][nControl]);
	__atomic_store_n (&m_pNext[nTG], pNew, __ATOMIC_RELEASE);	// (it is ready for BeginChunk)
	return true;
}

// A change of a TG's output delay crossfades over this many samples
static const unsigned TGDelayFade = 512;

// The chunk

static_assert (CTap::TGs >= CConfig::AllToneGenerators && CTap::MostFrames >= CConfig::MaxChunkSize, "tap.h");

void CSynthEngine::BeginChunk (unsigned nFrames)
{
	assert (nFrames <= CConfig::MaxChunkSize);
	m_nFramesToProcess = nFrames;
	m_KeysLock.Acquire ();		// (keys together: all before this chunk, or all after. A fade's two likewise)
	m_nNextChunkFrame += nFrames;
	for (TFade &rFade : m_Fade) rFade.fTarget = rFade.fTargetSet, rFade.fStep = rFade.fStepSet;
	m_KeysLock.Release ();
	m_Curves.Process (nFrames, m_nSampleRate);
	CBeat::Advance (nFrames, m_nSampleRate);
	CTap::Begin ();

	m_nShareNext = 0;
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_bTGReady[nTG] = 0;

		TPlayed &rPlayed = m_Played[nTG];
		CTG *pTG = __atomic_load_n (&m_pNext[nTG], __ATOMIC_ACQUIRE);
		rPlayed.bLast = pTG != rPlayed.pTG && !rPlayed.bLast;
		// (a volume and an expression set at once, by a curve here and by core 0, each with the
		// other's from before: right again from here)
		pTG->SetGain (TGGain (nTG));
		if (pTG == rPlayed.pTG || rPlayed.bLast) continue;
		if (pTG->GetInfo ()->nChannels > rPlayed.pTG->GetInfo ()->nChannels) m_TGDelay[nTG][1].Clear ();
		pTG->SetFrame (m_nNextChunkFrame - nFrames);
		rPlayed.pTG = pTG;
	}
}

void CSynthEngine::RenderShare (unsigned nFrames, bool bMix)
{
	unsigned Due[4];		// rendered, to be finished (CTG::Render)
	unsigned nDue = 0;
	while (true)
	{
		if (bMix)
		{
			MixReady (false);
		}
		unsigned nTG = __atomic_fetch_add (&m_nShareNext, 1, __ATOMIC_RELAXED);
		if (nTG >= m_nToneGenerators)
		{
			break;
		}
		CTG *pTG = m_Played[nTG].pTG;
		if (pTG->Render (m_OutputLevel[nTG], nFrames))
		{
			// (four together are of one core)
			if (nDue > 0 && m_Played[Due[0]].pTG->GetInfo () != pTG->GetInfo ())
			{
				FinishTGs (Due, nDue, nFrames, true);
				nDue = 0;
			}
			Due[nDue++] = nTG;
			if (nDue == 4)
			{
				FinishTGs (Due, nDue, nFrames, true);
				nDue = 0;
			}
		}
		else
		{
			FinishTGs (&nTG, 1, nFrames, false);
		}
	}
	FinishTGs (Due, nDue, nFrames, true);
}

// Beyond any sound (full scale is 1): a TG's chunk with more than MaxSample is no sound, and it
// starts from silence. More than MostSample (+40 dB) is held to it, or the effects would have it for
// minutes: louder than any setting makes a TG (a DX7 of 64 notes with its compressor's gain at the
// most and its ratio at 1 comes to 62)
static const float MaxSample = 1e6f, MostSample = 100.0f;

// The largest of n samples; not a number if one of them is not. (As whole numbers: a float's size goes as its bits' does,
// and the compiler does four at a time)
static float Peak (const float *pSamples, unsigned n)
{
	int32_t nMost = 0;
	for (unsigned i = 0; i < n; i++)
	{
		int32_t nBits;
		memcpy (&nBits, pSamples + i, sizeof nBits);
		nBits &= 0x7FFFFFFF;
		nMost = nBits > nMost ? nBits : nMost;
	}
	float f;
	memcpy (&f, &nMost, sizeof f);
	return f;
}

// CRITICAL (race): a sample that is no number silences every TG for good; a flag not set stops core 1; held by: each TG's peak looked at; the flag after its samples, on every path
void CSynthEngine::FinishTGs (const unsigned *pTG, unsigned nCount, unsigned nFrames, bool bFinish)
{
	if (bFinish && nCount == 4)
	{
		CTG *pFour[4];
		float *pBuffer[4];
		for (unsigned k = 0; k < 4; k++)
		{
			pFour[k] = m_Played[pTG[k]].pTG;
			pBuffer[k] = m_OutputLevel[pTG[k]];
		}
		(*pFour[0]->GetInfo ()->pFinishFour) (pFour, pBuffer, nFrames);
	}
	else if (bFinish)
	{
		for (unsigned k = 0; k < nCount; k++)
		{
			m_Played[pTG[k]].pTG->FinishChunk (m_OutputLevel[pTG[k]], nFrames);
		}
	}

	for (unsigned k = 0; k < nCount; k++)
	{
		CTG *pSynth = m_Played[pTG[k]].pTG;
		const unsigned nSamples = pSynth->GetInfo ()->nChannels * nFrames;
		float *pSamples = m_OutputLevel[pTG[k]];
		// A sample that is no number, or beyond any sound: the TG's filter
		// (its drive, its compressor) has it in its state, and keeps it. It
		// would silence every TG, through the effects, for good. The TG
		// alone from silence instead.
		float fPeak = Peak (pSamples, nSamples);
		if (!(fPeak < MaxSample))
		{
			memset (pSamples, 0, nSamples * sizeof (float));
			pSynth->ClearSound ();
			__atomic_fetch_add (&m_nNotFinite, 1, __ATOMIC_RELAXED);
			fPeak = 0.0f;
		}
		else if (fPeak > MostSample)
		{
			for (unsigned i = 0; i < nSamples; i++) pSamples[i] = Clamp (pSamples[i], -MostSample, MostSample);
			fPeak = MostSample;
		}

		m_fTGPeak[pTG[k]] = DelayTG (pTG[k], pSamples, nFrames) ? Peak (pSamples, nSamples) : fPeak;
		// (its samples written before the flag is seen)
		__atomic_store_n (&m_bTGReady[pTG[k]], 1, __ATOMIC_RELEASE);
	}
}

void CSynthEngine::BeginMix (unsigned nFrames)
{
	tg_mixer->zeroFill ();
	m_Effects.BeginSends (nFrames);
	m_nMixNext = 0;
	m_fNotesFrom = m_Fade[FadeNotes].fNow;
	m_fNotesTo = FadeTo (FadeNotes, nFrames);
}

bool CSynthEngine::MixReady (bool bWait)
{
	while (m_nMixNext < m_nToneGenerators)
	{
		unsigned nTG = m_nMixNext;
		if (!__atomic_load_n (&m_bTGReady[nTG], __ATOMIC_ACQUIRE))
		{
			if (!bWait)
			{
				return false;
			}
			continue;
		}
		float *pLeft = m_OutputLevel[nTG], *pRight = pLeft + (GetChannels (nTG) - 1) * m_nFramesToProcess;
		if (m_fNotesFrom != 1.0f || m_fNotesTo != 1.0f)
		{
			ScaleRamp (pLeft, m_nFramesToProcess, m_fNotesFrom, m_fNotesTo);
			if (pRight != pLeft) ScaleRamp (pRight, m_nFramesToProcess, m_fNotesFrom, m_fNotesTo);
		}
		tg_mixer->doAddMix (nTG, pLeft, pRight);
		m_Effects.AddSends (nTG, pLeft, pRight);
		m_nMixNext++;
	}
	return true;
}

// One TG (the patch editor's own loop)
void CSynthEngine::RenderTG (unsigned nTG, unsigned nFrames)
{
	assert (nTG < m_nToneGenerators);
	bool bDue = m_Played[nTG].pTG->Render (m_OutputLevel[nTG], nFrames);
	FinishTGs (&nTG, 1, nFrames, bDue);
}

void CSynthEngine::MixStereo (float *pOut, unsigned nFrames, bool bSwap)
{
	BeginMix (nFrames);
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_bTGReady[nTG] = 1;
	}
	MixReady (true);
	FinishStereo (pOut, nFrames, bSwap);
}

void CSynthEngine::FinishStereo (float *pOut, unsigned nFrames, bool bSwap, float *pDry)
{
	float fMasterVolume = OutputGain (nFrames);

	uint8_t indexL=0, indexR=1;

	// the mix buffer of all TGs
	float *SampleBuffer[2];
	tg_mixer->getBuffers(SampleBuffer);

	// Dry: before the effects, at the master gain (ramped as below)
	if (pDry != 0)
	{
		const float *pL = SampleBuffer[bSwap ? 1 : 0], *pR = SampleBuffer[bSwap ? 0 : 1];
		for (unsigned i = 0; i < nFrames; i++)
		{
			float fGain = RampGain (m_fMasterVolumeApplied, fMasterVolume, i, nFrames);
			pDry[2 * i] = pL[i] * fGain;
			pDry[2 * i + 1] = pR[i] * fGain;
		}
	}

	// The effects, by their route (effects.h)
	m_Effects.ProcessSteps (SampleBuffer[indexL], SampleBuffer[indexR], nFrames);

	// swap stereo channels if needed prior to writing back out
	if (bSwap)
	{
		indexL=1;
		indexR=0;
	}

	// Interleaved, at the master gain
	if (fMasterVolume != m_fMasterVolumeApplied)
	{
		ScaleRamp (SampleBuffer[indexL], nFrames, m_fMasterVolumeApplied, fMasterVolume);
		ScaleRamp (SampleBuffer[indexR], nFrames, m_fMasterVolumeApplied, fMasterVolume);
		dsp::Interleave (pOut, SampleBuffer[indexL], SampleBuffer[indexR], 1.0f, nFrames);
	}
	else
	{
		dsp::Interleave (pOut, SampleBuffer[indexL], SampleBuffer[indexR], fMasterVolume, nFrames);
	}
	m_fMasterVolumeApplied = fMasterVolume;
}

// The two sides of a TG as one, in the place of the left (an output that is one TG's)
void CSynthEngine::ToMono (unsigned nTG, unsigned nFrames)
{
	float *p = m_OutputLevel[nTG];
	for (unsigned i = 0; GetChannels (nTG) == 2 && i < nFrames; i++) p[i] = 0.5f * (p[i] + p[nFrames + i]);
}

void CSynthEngine::MixEach (float *pOut, unsigned nChannels, unsigned nFrames)
{
	assert (nChannels <= m_nToneGenerators);
	const float fMasterVolume = OutputGain (nFrames) * FadeTo (FadeNotes, nFrames);	// (no effects here)
	for (unsigned c = 0; c < nChannels; c++)
	{
		float *p = m_OutputLevel[c];
		ToMono (c, nFrames);
		ScaleRamp (p, nFrames, m_fMasterVolumeApplied, fMasterVolume);
		for (unsigned i = 0; i < nFrames; i++) pOut[i * nChannels + c] = p[i];
	}
	m_fMasterVolumeApplied = fMasterVolume;
}

// The TG parameters (tgparam.h)
const TTGParamInfo TGParamInfo[TGParamCount] =
{
#define TG_PARAM_INFO(id, name, min, max, def, setting)	{name, min, max, def, setting},
	TG_PARAMETERS (TG_PARAM_INFO)
#undef TG_PARAM_INFO
};

void CSynthEngine::SetTGParam (unsigned nParam, int nValue, unsigned nTG)
{
	assert (nParam < TGParamCount);
	const TTGParamInfo &Info = TGParamInfo[nParam];
	TRACE (TraceSynth, "%s tg=%u v=%d", Info.pName, nTG + 1, nValue);

	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	nValue = Clamp (nValue, Info.nMin, Info.nMax);
	if (m_pEventHook != 0)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindParam, nTG, nParam, nValue, 0);
	}
	m_nTGParam[nTG][nParam] = nValue;
	ApplyTGParam (nParam, nTG, (float) nValue);
	if (nParam == TGParamDrone && nValue == 0) EndDrone (nTG, -1);
}

// A value to the engine, in the parameter's range (from a curve: between
// its steps)
void CSynthEngine::ApplyTGParam (unsigned nParam, unsigned nTG, float fValue)
{
	CTG *pTG = __atomic_load_n (&m_pTG[nTG], __ATOMIC_ACQUIRE);	// (from the audio's core too: a curve)
	assert (pTG);
	WriteShared (m_fTGApplied[nTG][nParam], fValue);
	switch (nParam)
	{
	case TGParamVolume: case TGParamExpression:	// (each as a curve may have it)
		pTG->SetGain (TGGain (nTG));
		break;
	case TGParamPan:
		tg_mixer->pan (nTG, fValue / 127.0f);
		m_Effects.SetPan (nTG, fValue / 127.0f);
		break;
	case TGParamReverbSend:	m_Effects.SetSend (CEffects::BusReverb, nTG, fValue / 99.0f);	break;
	case TGParamDelaySend:	m_Effects.SetSend (CEffects::BusDelay, nTG, fValue / 99.0f);	break;
	case TGParamDrone:	break;		// (SetTGParam's)
	case TGParamPolyphony:	pTG->SetVoices ((uint8_t) Voices (nTG, (unsigned) lrintf (fValue)));	break;
	case TGParamDelay:		// hundredths of a ms, to the nearest sample
		m_nTGDelay[nTG] = (unsigned) lrintf (lrintf (fValue) * (float) m_nSampleRate
						     / 100000.0f);
		break;
	default:			// the synth's own
		pTG->ApplyParam (nParam, m_fTGApplied[nTG]);
		break;
	}
}

void CSynthEngine::ResetControllers (unsigned nTG)
{
	static const unsigned Rest[] = {
		CTG::ControlModWheel, CTG::ControlFoot, CTG::ControlBreath, CTG::ControlAftertouch,
		CTG::ControlSustain, CTG::ControlSostenuto, CTG::ControlHold
	};

	SetTGParam (TGParamPitchBend, 0, nTG);
	for (unsigned nControl : Rest)
	{
		SetTGControl (nTG, nControl, 0);
	}
	SetTGParam (TGParamExpression, 127, nTG);
	SetTGParam (TGParamPortaSwitch, 1, nTG);
	SetTGControl (nTG, CTG::ControlRefresh, 0);
}

// A delay in us as frames
unsigned CSynthEngine::DelayFrames (unsigned nDelayUs) const
{
	return (unsigned) ((uint64_t) nDelayUs * m_nSampleRate / 1000000);
}

// A key to a TG: after nDelayUs, or (in KeysTogether) at its frame
void CSynthEngine::TGKeyUp (unsigned nTG, int16_t pitch, unsigned nDelayUs)
{
	if (m_bKeysTogether)
	{
		m_pTG[nTG]->keyupAt (pitch, m_nKeysFrame);
	}
	else
	{
		m_pTG[nTG]->keyup (pitch, DelayFrames (nDelayUs));
	}
}

void CSynthEngine::TGKeyDown (unsigned nTG, int16_t pitch, uint8_t velocity, unsigned nDelayUs,
			      float fGain)
{
	if (m_bKeysTogether)
	{
		m_pTG[nTG]->keydownAt (pitch, velocity, m_nKeysFrame, fGain);
	}
	else
	{
		m_pTG[nTG]->keydown (pitch, velocity, DelayFrames (nDelayUs), fGain);
	}
}

// CRITICAL (stall): its lock and a TG's in the other order: both cores wait for ever; held by: the keys' lock, then the TG's; core 1 has the keys' for a copy only
void CSynthEngine::KeysTogether (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs)
{
	if (nCount > 1)
	{
		m_KeysLock.Acquire ();
		m_nKeysFrame = m_nNextChunkFrame + DelayFrames (nDelayUs);
		m_bKeysTogether = true;
	}
	for (unsigned i = 0; i < nCount; i++, pKeys += KeyFields)
	{
		if (pKeys[0] < 1 || pKeys[0] > (int) m_nToneGenerators)	// (TGs from 1)
		{
			continue;
		}
		unsigned nTG = (unsigned) pKeys[0] - 1;
		if (pKeys[2] > 0)
		{
			const int nGain = pKeys[3];
			KeyDown (pKeys[1], (uint8_t) (pKeys[2] > 127 ? 127 : pKeys[2]), nTG, nDelayUs,
				 nGain >= FullGain ? 1.0f : nGain > 0 ? nGain * (1.0f / FullGain) : 0.0f);
		}
		else
		{
			KeyUp (pKeys[1], nTG, nDelayUs);
		}
	}
	if (nCount > 1)
	{
		m_bKeysTogether = false;
		m_KeysLock.Release ();
	}
}

void CSynthEngine::KeyUp (int16_t pitch, unsigned nTG, unsigned nDelayUs)
{
	if (nDelayUs != 0)
		TRACE (TraceSynth, "keyup tg=%u note=%d at=%u", nTG + 1, (int) pitch, nDelayUs);
	else
		TRACE (TraceSynth, "keyup tg=%u note=%d", nTG + 1, (int) pitch);

	if (nTG >= m_nToneGenerators) return;  // Not an active TG


	if (m_pEventHook != 0 && pitch >= 0 && pitch <= 127)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindKeyUp, nTG, pitch, 0, nDelayUs);
	}
	if (pitch >= 0 && pitch <= 127)
	{
		int nKey = pitch;
		if (IsDroned (nTG, nKey)) return;	// (it goes on: EndDrone)
		pitch = m_nKeyPitch[nTG][nKey];		// as it went down (-1: it did not)
		m_nKeyPitch[nTG][nKey] = -1;
	}
	else
	{
		pitch = ApplyNoteLimits (pitch, nTG);
	}
	if (pitch >= 0)
	{
		TGKeyUp (nTG, pitch, nDelayUs);
	}
}

void CSynthEngine::KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG, unsigned nDelayUs,
			    float fGain)
{
	if (nDelayUs != 0)
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u at=%u", nTG + 1, (int) pitch,
		       (unsigned) velocity, nDelayUs);
	else
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u", nTG + 1, (int) pitch, (unsigned) velocity);
	if (fGain != 1.0f)
		TRACE (TraceSynth, "keygain tg=%u note=%d gain=%.3f", nTG + 1, (int) pitch, (double) fGain);

	if (nTG >= m_nToneGenerators) return;  // Not an active TG


	if (m_pEventHook != 0 && pitch >= 0 && pitch <= 127)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindKeyDown, nTG, pitch, velocity, nDelayUs);
	}
	int nKey = pitch;
	if (nKey >= 0 && nKey <= 127 && IsDroned (nTG, nKey) && !IsKeyHeard (nTG, nKey))
	{
		m_nDroned[nTG][nKey / 32] &= ~(1u << nKey % 32);	// (its note has ended by itself: a drum's, or another took its voice)
	}
	if (nKey >= 0 && nKey <= 127 && IsDroned (nTG, nKey))	// played again: it ends
	{
		TGKeyUp (nTG, m_nKeyPitch[nTG][nKey], nDelayUs);
		m_nKeyPitch[nTG][nKey] = -1;
		m_nDroned[nTG][nKey / 32] &= ~(1u << nKey % 32);
		return;
	}
	pitch = ApplyNoteLimits (pitch, nTG);
	if (nKey >= 0 && nKey <= 127)
	{
		// Down again (no note off between: two controllers, or a DAW's
		// overlapping notes): the first voice is released, as the key's
		// one note off will find only the new one. (Kept, it sounded
		// until a panic: on, on, off, off left it held.)
		int nOld = m_nKeyPitch[nTG][nKey];
		if (nOld >= 0)
		{
			TGKeyUp (nTG, nOld, nDelayUs);
		}
		m_nKeyPitch[nTG][nKey] = pitch;
	}
	if (pitch >= 0)
	{
		TGKeyDown (nTG, pitch, velocity, nDelayUs, fGain);
		if (nKey >= 0 && nKey <= 127 && m_nTGParam[nTG][TGParamDrone] != 0)
		{
			m_nDroned[nTG][nKey / 32] |= 1u << nKey % 32;
			if (m_nTGParam[nTG][TGParamMono] != 0) EndDrone (nTG, nKey);	// (one note: the last)
		}
	}
}

// Whether the note of a key that is down sounds still
bool CSynthEngine::IsKeyHeard (unsigned nTG, int nKey)
{
	int nNote;
	bool bDown, bSustained, bSounding;
	float fLevel, fGain, fPitch;
	for (unsigned n = 0; GetVoiceInfo (nTG, n, nNote, bDown, bSustained, bSounding, fLevel, fGain, fPitch); n++)
	{
		if (nNote == m_nKeyPitch[nTG][nKey] && bDown && bSounding) return true;
	}
	return false;
}

// The notes that a TG's drone holds are let go, but for the key nBut (-1: all)
void CSynthEngine::EndDrone (unsigned nTG, int nBut)
{
	for (int nKey = 0; nKey < 128; nKey++)
	{
		if (nKey == nBut || !IsDroned (nTG, nKey)) continue;
		m_nDroned[nTG][nKey / 32] &= ~(1u << nKey % 32);
		if (m_nKeyPitch[nTG][nKey] >= 0) TGKeyUp (nTG, m_nKeyPitch[nTG][nKey], 0);
		m_nKeyPitch[nTG][nKey] = -1;
	}
}

// The peak of the TG's last chunk (a meter, a modulation source)
float CSynthEngine::GetTGPeak (unsigned nTG) const
{
	return nTG < m_nToneGenerators ? m_fTGPeak[nTG] : 0.0f;
}

void CSynthEngine::SetResponse (unsigned nTG, unsigned nSource, const uint8_t *pTable)
{
	if (nTG >= m_nToneGenerators || nSource >= 4) return;
	if (pTable != 0)
	{
		for (unsigned i = 0; i < 128; i++)
		{
			WriteShared (m_Response[nTG][nSource][i], (uint8_t) (pTable[i] > 127 ? 127 : pTable[i]));
		}
	}
	m_bResponse[nTG][nSource] = pTable != 0;
	m_pTG[nTG]->SetResponse (nSource, pTable != 0 ? m_Response[nTG][nSource] : 0);
}

// The engine's note for a key: as it went down if it is held (a change of
// shift since does not move it), else as it would go down now
int16_t CSynthEngine::HeldPitch (int16_t pitch, unsigned nTG)
{
	if (pitch >= 0 && pitch <= 127 && m_nKeyPitch[nTG][pitch] >= 0)
	{
		return m_nKeyPitch[nTG][pitch];
	}

	return ApplyNoteLimits (pitch, nTG);
}

void CSynthEngine::SetNoteGain (int16_t pitch, unsigned nTG, float fGain)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = HeldPitch (pitch, nTG);
	if (pitch < 0) return;
	if (!(fGain >= 0.0f)) fGain = 0.0f;		// also NaN
	if (fGain > 8.0f) fGain = 8.0f;			// +18 dB
	m_pTG[nTG]->SetNoteGain ((uint8_t) pitch, fGain);
}

// Within 4 octaves
void CSynthEngine::SetNotePitch (int16_t pitch, unsigned nTG, float fSemitones)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = HeldPitch (pitch, nTG);
	if (pitch < 0) return;
	if (!(fSemitones >= -48.0f)) fSemitones = -48.0f;
	if (fSemitones > 48.0f) fSemitones = 48.0f;
	m_pTG[nTG]->SetNotePitch ((uint8_t) pitch, fSemitones);
}

void CSynthEngine::SetNotePressure (int16_t pitch, unsigned nTG, uint8_t uchValue)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = HeldPitch (pitch, nTG);
	if (pitch >= 0) m_pTG[nTG]->SetNotePressure ((uint8_t) pitch, uchValue);
}

int16_t CSynthEngine::ApplyNoteLimits (int16_t pitch, unsigned nTG)
{
	if (nTG >= m_nToneGenerators) return -1;  // Not an active TG

	if (   pitch < (int16_t) m_nNoteLimitLow[nTG]
	    || pitch > (int16_t) m_nNoteLimitHigh[nTG])
	{
		return -1;
	}

	pitch += m_nNoteShift[nTG];

	if (   pitch < 0
	    || pitch > 127)
	{
		return -1;
	}

	return pitch;
}

// The trace name of each CTG::TControl, and whether it is a switch
static const struct
{
	const char *pName;
	bool bSwitch;
}
TGControls[CTG::ControlUnknown] =
{
	{"sustain", true}, {"sostenuto", true}, {"hold", true},
	{"panic", false}, {"notes_off", false}, {"mod_wheel", false},
	{"breath_control", false}, {"foot_control", false}, {"aftertouch", false},
	{"refresh", false},
};

const char *CSynthEngine::GetTGControlName (unsigned nControl)
{
	return nControl < CTG::ControlUnknown ? TGControls[nControl].pName : 0;
}

void CSynthEngine::SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue)
{
	if (nControl >= CTG::ControlUnknown)
	{
		return;
	}

	if (nControl == CTG::ControlRefresh)
		TRACE (TraceSynth, "%s tg=%u", TGControls[nControl].pName, nTG + 1);
	else if (TGControls[nControl].bSwitch)
		TRACE (TraceSynth, "%s tg=%u on=%d", TGControls[nControl].pName, nTG + 1, nValue ? 1 : 0);
	else
		TRACE (TraceSynth, "%s tg=%u v=%u", TGControls[nControl].pName, nTG + 1, nValue);

	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	if (m_pEventHook != 0)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindControl, nTG, nControl, (int) nValue, 0);
	}
	if (nControl == CTG::ControlPanic && nValue == 0)
		for (unsigned i = CTG::ControlSustain; i <= CTG::ControlHold; i++) m_uchControl[nTG][i] = 0;
	// (a drone outlives all notes off: a visitor's keyboard sends one. A key that was down before Drone was turned on is none
	// of its, and is let go)
	if (nControl == CTG::ControlNotesOff && nValue == 0 && m_nTGParam[nTG][TGParamDrone] != 0)
	{
		for (int nKey = 0; nKey < 128; nKey++)
		{
			if (m_nKeyPitch[nTG][nKey] < 0 || IsDroned (nTG, nKey)) continue;
			TGKeyUp (nTG, m_nKeyPitch[nTG][nKey], 0);
			m_nKeyPitch[nTG][nKey] = -1;
		}
		return;
	}
	// (their notes have ended: a key still held has none, and its key up must not end another key's
	// that is at the same pitch by now)
	if ((nControl == CTG::ControlPanic || nControl == CTG::ControlNotesOff) && nValue == 0)
	{
		memset (m_nKeyPitch[nTG], -1, sizeof m_nKeyPitch[nTG]);
		memset (m_nDroned[nTG], 0, sizeof m_nDroned[nTG]);
	}
	m_uchControl[nTG][nControl] = nValue > 255 ? 255 : (uint8_t) nValue;
	m_pTG[nTG]->Control (nControl, nValue > 255 ? 255 : (uint8_t) nValue);
	if (nControl == CTG::ControlPanic && nValue == 0) __atomic_store_n (&m_bTGDelayEnds[nTG], true, __ATOMIC_RELEASE);
}

void CSynthEngine::ClearEffects (void)
{
	TRACE (TraceSynth, "fx_clear");

	// (faded out, or a performance's load: nobody hears the inserts start again)
	m_Effects.Clear (GetFade () == 0.0f);
}

// A TG's samples, nFrames of each channel, m_nTGDelay[nTG] samples late: true if that changed
// them. The line is written even at 0, so that a delay set later starts from the TG's recent sound.
// A change of delay crossfades from the old tap to the new over TGDelayFade
// samples (about 10 ms), so moving it while the TG sounds does not click; a
// change during a crossfade waits for it to end. Steady, it is one tap.
//
// A panic ends what is in the line too: it fades over a chunk, and starts from silence after the
// next, by when the notes have ended (which may be in that one). The line is not cleared then, as this is
// on an audio core: what is older than m_nTGDelaySince samples is taken as silence.
bool CSynthEngine::DelayTG (unsigned nTG, float *pSamples, unsigned nFrames)
{
	const unsigned nTarget = m_nTGDelay[nTG], nTo = m_nTGDelayTo[nTG];
	unsigned &rSince = m_nTGDelaySince[nTG], &rFade = m_nTGDelayFade[nTG];
	bool &rRest = m_bTGDelayRest[nTG];
	bool bEnds = false;
	if (__atomic_load_n (&m_bTGDelayEnds[nTG], __ATOMIC_ACQUIRE))
	{
		__atomic_store_n (&m_bTGDelayEnds[nTG], false, __ATOMIC_RELAXED);
		bEnds = nTo != 0 || rFade != 0;
		rRest = bEnds;
		if (!bEnds) rSince = 0;
	}
	if (rRest && !bEnds)
	{
		memset (pSamples, 0, GetChannels (nTG) * nFrames * sizeof *pSamples);
		rRest = false;
		rSince = rFade = 0;
		m_nTGDelayTo[nTG] = nTarget;
		return true;
	}

	if (rFade == 0 && nTarget != nTo)
	{
		m_nTGDelayFrom[nTG] = nTo;
		m_nTGDelayTo[nTG] = nTarget;
		rFade = TGDelayFade;
	}
	const unsigned nNow = m_nTGDelayTo[nTG], nFrom = m_nTGDelayFrom[nTG];
	const bool bOld = rSince < m_nMaxTGDelay;	// (some of the line is from before a panic)
	unsigned nLeft = rFade;
	for (unsigned c = 0; c < GetChannels (nTG); c++)
	{
		CDelayLine &Line = m_TGDelay[nTG][c];
		unsigned nSince = rSince;
		auto Tap = [&] (unsigned nAgo) { return bOld && nAgo > nSince ? 0.0f : Line.Tap (nAgo); };
		nLeft = rFade;
		unsigned i = 0;
		for (; i < nFrames && nLeft > 0; i++, nLeft--, nSince++)
		{
			Line.Write (pSamples[i]);
			const float fOld = Tap (nFrom);
			pSamples[i] = fOld + (1.0f - nLeft * (1.0f / TGDelayFade)) * (Tap (nNow) - fOld);
			Line.Advance ();
		}
		for (; bOld && i < nFrames; i++, nSince++)
		{
			Line.Write (pSamples[i]);
			pSamples[i] = Tap (nNow);
			Line.Advance ();
		}
		for (; i < nFrames; i++)
		{
			Line.Write (pSamples[i]);
			pSamples[i] = Line.Tap (nNow);
			Line.Advance ();
		}
		if (bEnds) ScaleRamp (pSamples, nFrames, 1.0f, 0.0f);
		pSamples += nFrames;
	}
	const bool bDelayed = nNow != 0 || rFade != 0;
	rFade = nLeft;
	if (bOld) rSince += nFrames;
	return bDelayed;
}

void CSynthEngine::SetFade (float fTarget, float fMillis, TFadeOf Of)
{
	if (!(fTarget >= 0.0f))		// also NAN
	{
		fTarget = 0.0f;
	}
	if (fTarget > 1.0f)
	{
		fTarget = 1.0f;
	}
	// (at most a minute, also inf and NaN: a fade of 1e30 ms never came,
	// silent until a reset: E14)
	if (!(fMillis <= MaxFadeMs))
	{
		fMillis = isnan (fMillis) ? 0.0f : MaxFadeMs;
	}
	float fSamples = fMillis * m_nSampleRate / 1000.0f;

	TRACE (TraceSynth, "%s v=%d ms=%d", Of == FadeNotes ? "fade_notes" : "fade", (int) lrintf (fTarget * 1000.0f), (int) lrintf (fMillis));

	GiveFade (Of, fTarget, fSamples >= 1.0f ? 1.0f / fSamples : 1.0f);
}

// (together: the new target with the last fade's step was a click, a chunk long)
void CSynthEngine::GiveFade (TFadeOf Of, float fTarget, float fStep)
{
	m_KeysLock.Acquire ();
	m_Fade[Of].fTargetSet = fTarget;
	m_Fade[Of].fStepSet = fStep;
	m_KeysLock.Release ();
}

// A fade moves towards its target by its step a sample (the caller ramps to the result over the buffer)
float CSynthEngine::FadeTo (TFadeOf Of, unsigned nFrames)
{
	TFade &rFade = m_Fade[Of];
	const float fTarget = rFade.fTarget, fStep = rFade.fStep * nFrames;
	float fFade = rFade.fNow;
	if (fFade < fTarget)
	{
		fFade = fFade + fStep < fTarget ? fFade + fStep : fTarget;
	}
	else if (fFade > fTarget)
	{
		fFade = fFade - fStep > fTarget ? fFade - fStep : fTarget;
	}
	rFade.fNow = fFade;
	return fFade;
}

// The master volume (0 muted), times the output's fade
float CSynthEngine::OutputGain (unsigned nFrames)
{
	const float fFade = FadeTo (FadeOutput, nFrames);
	return m_bMute ? 0.0f : fFade * nMasterVolume.load (std::memory_order_relaxed);
}

void CSynthEngine::SetMasterVolume (float fVolume)
{
	if (isnan (fVolume))
	{
		return;			// (Clamp would make it 0: silence)
	}
	TRACE (TraceSynth, "master_volume v=%d", (int) (fVolume * 1000000.0f + 0.5f));

	fVolume = Clamp (fVolume, 0.0f, 1.0f);
	fVolume *= fVolume;		// to match perceived loudness

	m_fMasterVolumeSetting = fVolume;
	nMasterVolume.store (fVolume, std::memory_order_relaxed);
}

// Muted, the output ramps to silence; the master volume is kept (and may
// change meanwhile)
void CSynthEngine::SetMute (bool bMute)
{
	TRACE (TraceSynth, "mute v=%u", bMute ? 1 : 0);
	m_bMute = bMute;
}

void CSynthEngine::Silence (void)
{
	for (unsigned i = 0; i < CCurves::MaxCurves; i++)
	{
		unsigned nTarget, nTG;
		if (m_Curves.Stop (i, &nTarget, &nTG)) RestoreCurveTarget (nTarget, nTG);
	}

	for (unsigned i = 0; i < m_nToneGenerators; i++)
	{
		SetTGControl (i, CTG::ControlPanic, 0);
	}

	m_bMute = false;
	GiveFade (FadeOutput, 1.0f, 1.0f);
	GiveFade (FadeNotes, 1.0f, 1.0f);

	m_nTuneOffset = 0;
	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		m_bTuned[i] = false;
		if (i < m_nToneGenerators)
		{
			ApplyTuning (i);
		}
	}
}

// Microtuning, in log2 (Hz) * (1 << 24). Equal temperament (Synth_Dexed's rounding of
// it: midinote_to_logfreq)
static int32_t EqualLogFreq (unsigned nNote)
{
	return 50857777 + ((1 << 24) / 12) * (int32_t) nNote;
}

void CSynthEngine::SetTuning (unsigned nTG, const double *pHz)
{
	TRACE (TraceSynth, "tuning tg=%u %s", nTG + 1, pHz ? "table" : "equal");

	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	m_bTuned[nTG] = pHz != 0;
	if (pHz != 0)
	{
		for (unsigned n = 0; n < 128; n++)
		{
			// 1 Hz to 30 kHz, as lua/tuning.lua keeps a scale's (NAN: 1 Hz):
			// a bigger one (infinity, from a checkpoint file or a script)
			// overflowed the log frequency, and played garbage
			double fHz = pHz[n] > 1.0 ? (pHz[n] < 30000.0 ? pHz[n] : 30000.0) : 1.0;
			m_TuningBase[nTG][n] = (int32_t) lrint (log2 (fHz) * (1 << 24));
		}
	}
	ApplyTuning (nTG);
}

void CSynthEngine::SetTuneOffset (float fCents)
{
	if (!(fCents >= -2400.0f && fCents <= 2400.0f))	// also NAN
	{
		fCents = 0.0f;
	}
	TRACE (TraceSynth, "tune_offset c100=%d", (int) lrintf (fCents * 100.0f));

	m_nTuneOffset = (int32_t) lrint (fCents / 1200.0 * (1 << 24));
	for (unsigned i = 0; i < m_nToneGenerators; i++)
	{
		ApplyTuning (i);
	}
}

// The table the engine plays: none (its own equal temperament) unless the
// TG has a tuning or there is an offset. Written in place: a note started
// meanwhile may get a part old, part new table.
void CSynthEngine::ApplyTuning (unsigned nTG)
{
	if (!m_bTuned[nTG] && m_nTuneOffset == 0)
	{
		m_pTG[nTG]->SetTuning (0);
		return;
	}

	for (unsigned n = 0; n < 128; n++)
	{
		WriteShared (m_Tuning[nTG][n], (m_bTuned[nTG] ? m_TuningBase[nTG][n] : EqualLogFreq (n))
					       + m_nTuneOffset);
	}
	m_pTG[nTG]->SetTuning (m_Tuning[nTG]);
}

int32_t CSynthEngine::GetNoteLogFreq (unsigned nTG, unsigned nNote) const
{
	if (nTG >= m_nToneGenerators || nNote > 127)
	{
		return 0;
	}
	if (!m_bTuned[nTG] && m_nTuneOffset == 0)
	{
		return EqualLogFreq (nNote);
	}
	return m_Tuning[nTG][nNote];
}

void CSynthEngine::DumpEngine (int nTG, char *pBuffer, unsigned nSize)
{
	assert (pBuffer && nSize > 0);
	pBuffer[0] = '\0';

	if (nTG < 0)
	{
		unsigned n = snprintf (pBuffer, nSize, "master %d",
				       Micro (nMasterVolume.load (std::memory_order_relaxed)));
		if (n < nSize)
		{
			m_Effects.Dump (pBuffer + n, nSize - n);
		}
		return;
	}

	if ((unsigned) nTG >= m_nToneGenerators)
	{
		return;
	}

	unsigned n = m_pTG[nTG]->Dump (pBuffer, nSize);
	if (n >= nSize)
	{
		return;
	}
	snprintf (pBuffer + n, nSize - n, " mix %d %d %d send %d %d %d",
		  Micro (tg_mixer->getMultiplier (nTG)), Micro (tg_mixer->getPanorama (nTG, 0)),
		  Micro (tg_mixer->getPanorama (nTG, 1)),
		  Micro (m_Effects.GetSendMultiplier (CEffects::BusReverb, nTG)),
		  Micro (m_Effects.GetSendPanorama (CEffects::BusReverb, nTG, 0)),
		  Micro (m_Effects.GetSendPanorama (CEffects::BusReverb, nTG, 1)));
}

void CSynthEngine::SetNoteLimits (unsigned nLow, unsigned nHigh, int nShift, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	m_nNoteLimitLow[nTG] = nLow;
	m_nNoteLimitHigh[nTG] = nHigh;
	m_nNoteShift[nTG] = nShift;
}

// The voices TG nTG plays: its polyphony (engine.polyphony if 0), no more
// than the cap (SetVoices)
unsigned CSynthEngine::TGVoices (unsigned nTG) const
{
	return Voices (nTG, m_nTGParam[nTG][TGParamPolyphony]);
}

// A polyphony's voices (engine.polyphony if 0), no more than the cap, nor than the
// TG's synth core has
unsigned CSynthEngine::Voices (unsigned nTG, unsigned nVoices) const
{
	if (nVoices == 0)
	{
		nVoices = m_nPolyphony;
	}

	if (nVoices > m_nVoices) nVoices = m_nVoices;
	const unsigned nMost = m_pTG[nTG]->GetInfo ()->nMaxVoices;
	return nVoices < nMost ? nVoices : nMost;
}

// The cap on every TG's voices (lua/cpuguard.lua lowers it while the CPU
// is slowed), 1 to CConfig::MaxNotes; notes on voices given up stop. 0: no
// change.
unsigned CSynthEngine::SetVoices (unsigned nVoices)
{
	if (nVoices != 0)
	{
		m_nVoices = nVoices < CConfig::MaxNotes ? nVoices : CConfig::MaxNotes;
		for (unsigned i = 0; i < m_nToneGenerators; i++)
		{
			assert (m_pTG[i]);
			m_pTG[i]->SetVoices ((uint8_t) TGVoices (i));
		}
	}

	return m_nVoices;
}

unsigned CSynthEngine::GetVoices (unsigned nTG) const
{
	return nTG < m_nToneGenerators ? TGVoices (nTG) : 0;
}

// Curves (curves.h)

void CSynthEngine::ApplyCurveStub (unsigned nTarget, unsigned nTG, float fValue, void *pParam)
{
	static_cast<CSynthEngine *> (pParam)->ApplyCurve (nTarget, nTG, fValue);
}

// The curve targets' names (lua/curves.lua), as CCurves::TTarget; the synth cores' own
// follow, one core's after another's
static const char *CurveTargetNames[CCurves::TargetCore] =
{
	"", "tg_param", "master_volume", "fx", "voice_param",
};

// A core's own: which it is, and whose; false: there is none
static bool CoreTarget (unsigned nTarget, unsigned &rIndex, const TCoreInfo *&rpCore)
{
	rIndex = nTarget - CCurves::TargetCore;
	for (unsigned c = 0; (rpCore = CSynthEngine::GetCoreInfo (c)) != 0; rIndex -= rpCore->nCurveTargets, c++)
	{
		if (rIndex < rpCore->nCurveTargets) return true;
	}
	return false;
}

// A TG parameter target's argument, and a voice parameter's: the parameter and the TG
static unsigned ArgParam (unsigned nArg)	{ return nArg >> 8; }
static unsigned ArgTG (unsigned nArg)		{ return nArg & 0xFF; }

bool CSynthEngine::GetCurveTargetInfo (unsigned nTarget, const char **ppName,
				     float *pMin, float *pMax, bool *pPerTG)
{
	if (nTarget == CCurves::TargetNone || nTarget >= CCurves::TargetUnknown)
	{
		return false;
	}
	if (nTarget >= CCurves::TargetCore)
	{
		unsigned n;
		const TCoreInfo *pCore;
		if (!CoreTarget (nTarget, n, pCore)) return false;
		const TCurveTarget &Target = pCore->pCurveTarget[n];
		*ppName = Target.pName;
		*pMin = Target.fMin;
		*pMax = Target.fMax;
		*pPerTG = true;
		return true;
	}
	*ppName = CurveTargetNames[nTarget];
	*pPerTG = nTarget == CCurves::TargetTGParam || nTarget == CCurves::TargetVoiceParam;
	*pMin = 0.0f;
	*pMax = nTarget == CCurves::TargetMasterVolume ? 1.0f
		: NAN;		// a TG parameter's, an effect or a voice parameter's own
	return true;
}

// From the audio loop: the target only, not the setting (no trace, no
// menu redraw)
void CSynthEngine::ApplyCurve (unsigned nTarget, unsigned nTG, float fValue)
{
	switch (nTarget)
	{
	case CCurves::TargetTGParam: {
		unsigned nParam = ArgParam (nTG);
		nTG = ArgTG (nTG);
		// (mono and polyphony end the notes at each change: not moved)
		if (   nParam < TGParamCount && nTG < m_nToneGenerators
		    && nParam != TGParamMono && nParam != TGParamPolyphony)
		{
			const TTGParamInfo &Info = TGParamInfo[nParam];
			ApplyTGParam (nParam, nTG, Clamp (fValue, (float) Info.nMin, (float) Info.nMax));
		}
		} return;
	case CCurves::TargetMasterVolume: {
		float f01 = Clamp (fValue, 0.0f, 1.0f);
		nMasterVolume.store (f01 * f01, std::memory_order_relaxed);	// as SetMasterVolume
		} return;
	case CCurves::TargetFX:
		m_Effects.ApplyParameter (nTG >> 8, nTG & 0xFF, fValue);
		return;
	case CCurves::TargetVoiceParam:
		if (ArgTG (nTG) < m_nToneGenerators) m_pTG[ArgTG (nTG)]->MoveVoiceParam (ArgParam (nTG), fValue);
		return;
	}
	unsigned n;
	const TCoreInfo *pCore;
	if (CoreTarget (nTarget, n, pCore) && GetTG (nTG, *pCore) != 0)
	{
		const TCurveTarget &Target = pCore->pCurveTarget[n];
		m_pTG[nTG]->ApplyCurveTarget (n, Clamp (fValue, Target.fMin, Target.fMax));
	}
}

void CSynthEngine::RestoreCurveTarget (unsigned nTarget, unsigned nTG)
{
	switch (nTarget)
	{
	case CCurves::TargetTGParam: {
		unsigned nParam = ArgParam (nTG);
		nTG = ArgTG (nTG);
		if (nParam < TGParamCount && nTG < m_nToneGenerators)
		{
			SetTGParam (nParam, m_nTGParam[nTG][nParam], nTG);
		}
		} return;
	case CCurves::TargetMasterVolume:
		nMasterVolume.store (m_fMasterVolumeSetting, std::memory_order_relaxed);
		return;
	case CCurves::TargetFX:
		m_Effects.RestoreParameter (nTG >> 8, nTG & 0xFF);
		return;
	case CCurves::TargetVoiceParam:
		if (ArgTG (nTG) < m_nToneGenerators) m_pTG[ArgTG (nTG)]->MoveVoiceParam (ArgParam (nTG), NAN);
		return;
	}
	unsigned n;					// (no setting: 0)
	const TCoreInfo *pCore;
	if (CoreTarget (nTarget, n, pCore) && GetTG (nTG, *pCore) != 0)
	{
		m_pTG[nTG]->ApplyCurveTarget (n, 0.0f);
	}
}

float CSynthEngine::GetCurveTarget (unsigned nTarget, unsigned nTG, bool bApplied)
{
	switch (nTarget)
	{
	case CCurves::TargetTGParam: {	// the setting, or the value given the engine last
		unsigned nParam = ArgParam (nTG);
		nTG = ArgTG (nTG);
		if (nParam >= TGParamCount || nTG >= m_nToneGenerators)
		{
			return NAN;
		}
		return bApplied ? ReadShared (m_fTGApplied[nTG][nParam]) : (float) m_nTGParam[nTG][nParam];
		}
	case CCurves::TargetMasterVolume:
		return sqrtf (bApplied ? nMasterVolume.load (std::memory_order_relaxed)
				       : m_fMasterVolumeSetting);
	case CCurves::TargetFX:
		return bApplied ? m_Effects.GetApplied (nTG >> 8, nTG & 0xFF)
				: m_Effects.GetParameter (nTG >> 8, nTG & 0xFF);
	case CCurves::TargetVoiceParam:
		if (ArgTG (nTG) >= m_nToneGenerators || ArgParam (nTG) >= m_pTG[ArgTG (nTG)]->GetInfo ()->nVoiceParams) return NAN;
		return m_pTG[ArgTG (nTG)]->GetVoiceParam (ArgParam (nTG), bApplied);
	}
	unsigned n;					// (the setting: none, 0)
	const TCoreInfo *pCore;
	if (!CoreTarget (nTarget, n, pCore) || GetTG (nTG, *pCore) == 0)
	{
		return NAN;
	}
	return bApplied ? m_pTG[nTG]->GetCurveTarget (n) : 0.0f;
}
