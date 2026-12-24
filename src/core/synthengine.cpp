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
#include "fm_core.h"
#include "ramp.h"
#include "arm_scale_zip_f32.h"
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
	m_nTuneOffset (0),
	nMasterVolume (1.0f),
	m_fMasterVolumeApplied (1.0f),
	m_nFramesToProcess (0),
	m_Effects (nSampleRate, nChunkFrames),
	m_fMasterVolumeSetting (1.0f),
	m_bMute (false),
	m_fFadeTarget (1.0f),
	m_fFadeStep (1.0f),
	m_fFade (1.0f),
	m_Curves (ApplyCurveStub, this)
{
	if (m_nToneGenerators < 1 || m_nToneGenerators > CConfig::AllToneGenerators)
	{
		m_nToneGenerators = CConfig::AllToneGenerators;
	}

	// Each TG has voices for the most notes (CConfig::MaxNotes; a voice
	// that does not play costs no time) and plays engine.polyphony of them,
	// or its own polyphony setting (TGParamPolyphony)
	static_assert (CConfig::MaxNotes == CDexedAdapter::MaxVoices, "a TG's voices");
	static_assert (CConfig::MaxNotes == 64, "tgparam.h's polyphony range");
	if (m_nPolyphony < 1 || m_nPolyphony > CConfig::MaxNotes)
	{
		m_nPolyphony = CConfig::DefaultNotes;
	}

	for (unsigned i = 0; i < CConfig::AllToneGenerators; i++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			m_nTGParam[i][p] = TGParamInfo[p].nDefault;
			m_fTGApplied[i][p] = TGParamInfo[p].nDefault;
		}
		m_bTuned[i] = false;
		m_nNoteLimitLow[i] = 0;
		m_nNoteLimitHigh[i] = 127;
		m_nNoteShift[i] = 0;
		memset (m_nKeyPitch[i], -1, sizeof m_nKeyPitch[i]);

		m_pTG[i] = 0;
		if (i < m_nToneGenerators)
		{
			m_pTG[i] = new CDexedAdapter (CConfig::MaxNotes, nSampleRate, nOversampling);
			assert (m_pTG[i]);
			m_pTG[i]->SetVoices ((uint8_t) m_nPolyphony);

			m_pTG[i]->setEngineType (nEngineType);
			m_pTG[i]->seedPhase (0x9E3779B9u * (i + 1));	// each TG its own random phases
			m_pTG[i]->activate ();
		}
	}

	tg_mixer = new AudioStereoMixer<CConfig::AllToneGenerators> (nChunkFrames);

	// The TGs' output delays, for the longest delay a TG may have
	unsigned nMaxDelay = (unsigned) ceilf (TGParamInfo[TGParamDelay].nMax
					       * (float) nSampleRate / 100000.0f);
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_TGDelay[nTG].Allocate (nMaxDelay);
		m_nTGDelay[nTG] = 0;
		m_nTGDelayFrom[nTG] = m_nTGDelayTo[nTG] = 0;
		m_nTGDelayFade[nTG] = 0;
	}

	// Every TG parameter's default (tgparam.h) applied, so that the engine
	// is as its stored parameters say before Lua sets anything
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		for (unsigned p = 0; p < TGParamCount; p++)
		{
			ApplyTGParam (p, nTG, (float) TGParamInfo[p].nDefault);
		}
	}
}

// A change of a TG's output delay crossfades over this many samples
static const unsigned TGDelayFade = 512;

// The chunk

void CSynthEngine::BeginChunk (unsigned nFrames)
{
	assert (nFrames <= CConfig::MaxChunkSize);
	m_nFramesToProcess = nFrames;
	m_KeysLock.Acquire ();		// (keys together: all before this chunk, or all after)
	m_nNextChunkFrame += nFrames;
	m_KeysLock.Release ();
	m_Curves.Process (nFrames, m_nSampleRate);

	m_nShareNext = 0;
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_bTGReady[nTG] = 0;
	}
}

void CSynthEngine::RenderShare (unsigned nFrames, bool bMix)
{
	unsigned Due[4];		// rendered, their compressors due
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
		assert (m_pTG[nTG]);
		if (m_pTG[nTG]->getSamples (m_OutputLevel[nTG], nFrames, true))
		{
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

static const float32_t MaxSample = 1e6f;		// (full scale is 1)

void CSynthEngine::FinishTGs (const unsigned *pTG, unsigned nCount, unsigned nFrames, bool bCompress)
{
	if (bCompress && nCount == 4)
	{
		CDexedAdapter *pAdapter[4];
		float32_t *pBuffer[4];
		for (unsigned k = 0; k < 4; k++)
		{
			pAdapter[k] = m_pTG[pTG[k]];
			pBuffer[k] = m_OutputLevel[pTG[k]];
		}
		CDexedAdapter::Compress4 (pAdapter, pBuffer, nFrames);
	}
	else if (bCompress)
	{
		for (unsigned k = 0; k < nCount; k++)
		{
			m_pTG[pTG[k]]->Compress (m_OutputLevel[pTG[k]], nFrames);
		}
	}

	for (unsigned k = 0; k < nCount; k++)
	{
		// A sample that is no number, or beyond any sound: the TG's filter
		// (its drive, its compressor) has it in its state, and keeps it. It
		// would silence every TG, through the effects, for good. The TG
		// alone from silence instead.
		if (!(fabsf (m_OutputLevel[pTG[k]][nFrames - 1]) < MaxSample))
		{
			memset (m_OutputLevel[pTG[k]], 0, nFrames * sizeof (float32_t));
			m_pTG[pTG[k]]->clearSound ();
			__atomic_fetch_add (&m_nNotFinite, 1, __ATOMIC_RELAXED);
		}

		DelayTG (pTG[k], m_OutputLevel[pTG[k]], nFrames);
		// (its samples written before the flag is seen)
		__atomic_store_n (&m_bTGReady[pTG[k]], 1, __ATOMIC_RELEASE);
	}
}

void CSynthEngine::BeginMix (unsigned nFrames)
{
	tg_mixer->zeroFill ();
	m_Effects.BeginSends (nFrames);
	m_nMixNext = 0;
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
		tg_mixer->doAddMix (nTG, m_OutputLevel[nTG]);
		m_Effects.AddSends (nTG, m_OutputLevel[nTG]);
		m_nMixNext++;
	}
	return true;
}

// One TG (MixMono's, and the patch editor's own loop)
void CSynthEngine::RenderTG (unsigned nTG, unsigned nFrames)
{
	assert (nTG < m_nToneGenerators);
	assert (m_pTG[nTG]);
	bool bDue = m_pTG[nTG]->getSamples (m_OutputLevel[nTG], nFrames, true);
	FinishTGs (&nTG, 1, nFrames, bDue);
}

void CSynthEngine::MixStereo (float32_t *pOut, unsigned nFrames, bool bSwap)
{
	BeginMix (nFrames);
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		m_bTGReady[nTG] = 1;
	}
	MixReady (true);
	FinishStereo (pOut, nFrames, bSwap);
}

void CSynthEngine::FinishStereo (float32_t *pOut, unsigned nFrames, bool bSwap, float32_t *pDry)
{
	float32_t fMasterVolume = OutputGain (nFrames);

	uint8_t indexL=0, indexR=1;

	// the mix buffer of all TGs
	float32_t *SampleBuffer[2];
	tg_mixer->getBuffers(SampleBuffer);

	// Dry: before the effects, at the master gain (ramped as below)
	if (pDry != 0)
	{
		const float32_t *pL = SampleBuffer[bSwap ? 1 : 0], *pR = SampleBuffer[bSwap ? 0 : 1];
		for (unsigned i = 0; i < nFrames; i++)
		{
			float32_t fGain = RampGain (m_fMasterVolumeApplied, fMasterVolume, i, nFrames);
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
		arm_scale_zip_f32(SampleBuffer[indexL], SampleBuffer[indexR], 1.0f, pOut, nFrames);
	}
	else
	{
		arm_scale_zip_f32(SampleBuffer[indexL], SampleBuffer[indexR], fMasterVolume, pOut, nFrames);
	}
	m_fMasterVolumeApplied = fMasterVolume;
}

void CSynthEngine::Mix8 (float32_t *pOut, unsigned nFrames)
{
	// This is only supported when there are 8 TGs
	assert (m_nToneGenerators == 8);

	float32_t fMasterVolume = OutputGain (nFrames);

	// No mixing: one TG per audio channel; output=mono; no processing.
	const int Channels = 8;  // One TG per channel
	for(uint16_t i=0; i<nFrames;i++)
	{
		// TGs will alternate on L/R channels for each output
		// reading directly from the TG OutputLevel buffer with
		// no additional processing.
		for (uint8_t tg = 0; tg < Channels; tg++)
		{
			pOut[(i*Channels)+tg]=m_OutputLevel[tg][i]
				* RampGain (m_fMasterVolumeApplied, fMasterVolume, i, nFrames);
		}
	}

	m_fMasterVolumeApplied = fMasterVolume;
}

void CSynthEngine::MixMono (float32_t *pOut, unsigned nFrames)
{
	RenderTG (0, nFrames);
	memcpy (pOut, m_OutputLevel[0], nFrames * sizeof *pOut);

	float32_t fMasterVolume = OutputGain (nFrames);
	ScaleRamp (pOut, nFrames, m_fMasterVolumeApplied, fMasterVolume);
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

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	nValue = Clamp (nValue, Info.nMin, Info.nMax);
	if (m_pEventHook != 0)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindParam, nTG, nParam, nValue, 0);
	}
	m_nTGParam[nTG][nParam] = nValue;
	ApplyTGParam (nParam, nTG, (float) nValue);
}

// A modulation source's target as the engine has it (bit 0 pitch, 1
// amplitude, 2 EG bias), from its three switches (from nPitch on)
unsigned CSynthEngine::TargetBits (unsigned nTG, unsigned nPitch) const
{
	return   (m_fTGApplied[nTG][nPitch] >= 0.5f ? 1 : 0)
	       | (m_fTGApplied[nTG][nPitch + 1] >= 0.5f ? 2 : 0)
	       | (m_fTGApplied[nTG][nPitch + 2] >= 0.5f ? 4 : 0);
}

// A value to the engine, in the parameter's range (from a curve: between
// its steps)
void CSynthEngine::ApplyTGParam (unsigned nParam, unsigned nTG, float fValue)
{
	CDexedAdapter *pTG = m_pTG[nTG];
	assert (pTG);
	m_fTGApplied[nTG][nParam] = fValue;
	int nValue = (int) lrintf (fValue);
	switch (nParam)
	{
	case TGParamVolume: case TGParamExpression:	// (each as a curve may have it)
		pTG->setGain (m_fTGApplied[nTG][TGParamVolume] * m_fTGApplied[nTG][TGParamExpression]
			      / (127.0f * 127.0f));
		return;
	case TGParamPan:
		tg_mixer->pan (nTG, fValue / 127.0f);
		m_Effects.SetPan (nTG, fValue / 127.0f);
		return;
	case TGParamReverbSend:	m_Effects.SetSend (CEffects::BusReverb, nTG, fValue / 99.0f);	return;
	case TGParamDelaySend:	m_Effects.SetSend (CEffects::BusDelay, nTG, fValue / 99.0f);	return;
	case TGParamCompressor:	pTG->setCompressor (nValue != 0);				return;
	case TGParamCompressorPreGain: case TGParamCompressorThreshold:
	case TGParamCompressorRatio: case TGParamCompressorAttack: case TGParamCompressorRelease:
		pTG->setCompressorParameters (m_fTGApplied[nTG][TGParamCompressorPreGain],
					      m_fTGApplied[nTG][TGParamCompressorThreshold],
					      m_fTGApplied[nTG][TGParamCompressorRatio],
					      m_fTGApplied[nTG][TGParamCompressorAttack] / 1000.0f,
					      m_fTGApplied[nTG][TGParamCompressorRelease] / 1000.0f);
		return;
	case TGParamPolyphony:	pTG->SetVoices ((uint8_t) Voices ((unsigned) nValue));		return;
	case TGParamDelay:		// hundredths of a ms, to the nearest sample
		m_nTGDelay[nTG] = (unsigned) lrintf (nValue * (float) m_nSampleRate
						     / 100000.0f);
		return;
	case TGParamDetune:	pTG->setMasterTune ((int8_t) nValue);		return;
	case TGParamCutoff:	pTG->setFilterCutoff (fValue / 99.0f);		return;
	case TGParamResonance:	pTG->setFilterResonance (fValue / 99.0f);	return;
	case TGParamFilterMode:	pTG->setFilterMode ((uint8_t) nValue);		return;
	case TGParamFilterDrive: pTG->setFilterDrive (fValue / 99.0f);		return;
	case TGParamFilterOutput: pTG->setFilterOutput ((uint8_t) nValue);	return;
	case TGParamFilterPoles: pTG->setFilterPoles ((uint8_t) nValue);	return;
	case TGParamOverdrive:	pTG->setOverdrive (fValue);			return;
	case TGParamPitchBend:	pTG->setPitchbend ((int16_t) nValue);		return;
	case TGParamPhase:	pTG->setPhaseMode ((uint8_t) nValue);		return;
	case TGParamMono:
		pTG->setMonoMode (nValue);
		pTG->doRefreshVoice ();
		return;
	case TGParamPitchBendRange:	pTG->setPitchbendRange (nValue);	break;
	case TGParamPitchBendStep:	pTG->setPitchbendStep (nValue);		break;
	case TGParamPortaMode:		pTG->setPortamentoMode (nValue);	break;
	case TGParamPortaGliss:		pTG->setPortamentoGlissando (nValue);	break;
	case TGParamPortaTime:		pTG->setPortamentoTime (nValue);	break;
	case TGParamPortaSwitch:	pTG->setPortamentoSwitch (nValue != 0);	break;
	case TGParamMWRange:	pTG->setMWController (nValue, pTG->getModWheelTarget (), 0);	 break;
	case TGParamFCRange:	pTG->setFCController (nValue, pTG->getFootControllerTarget (), 0); break;
	case TGParamBCRange:	pTG->setBCController (nValue, pTG->getBreathControllerTarget (), 0); break;
	case TGParamATRange:	pTG->setATController (nValue, pTG->getAftertouchTarget (), 0);	 break;
	// a target's switches (pitch, amplitude, EG bias) as the engine's bits
	case TGParamMWPitch: case TGParamMWAmplitude: case TGParamMWEGBias:
		pTG->setModWheelTarget (TargetBits (nTG, TGParamMWPitch));		break;
	case TGParamFCPitch: case TGParamFCAmplitude: case TGParamFCEGBias:
		pTG->setFootControllerTarget (TargetBits (nTG, TGParamFCPitch));	break;
	case TGParamBCPitch: case TGParamBCAmplitude: case TGParamBCEGBias:
		pTG->setBreathControllerTarget (TargetBits (nTG, TGParamBCPitch));	break;
	case TGParamATPitch: case TGParamATAmplitude: case TGParamATEGBias:
		pTG->setAftertouchTarget (TargetBits (nTG, TGParamATPitch));		break;
	default:
		return;
	}
	pTG->ControllersRefreshNow ();	// the controllers: after each change
}

void CSynthEngine::ResetControllers (unsigned nTG)
{
	static const unsigned Rest[] = {
		TGControlModWheel, TGControlFoot, TGControlBreath, TGControlAftertouch,
		TGControlSustain, TGControlSostenuto, TGControlHold
	};

	SetTGParam (TGParamPitchBend, 0, nTG);
	for (unsigned nControl : Rest)
	{
		SetTGControl (nTG, nControl, 0);
	}
	SetTGParam (TGParamExpression, 127, nTG);
	SetTGParam (TGParamPortaSwitch, 1, nTG);
	SetTGControl (nTG, TGControlRefresh, 0);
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

void CSynthEngine::TGKeyDown (unsigned nTG, int16_t pitch, uint8_t velocity, unsigned nDelayUs)
{
	if (m_bKeysTogether)
	{
		m_pTG[nTG]->keydownAt (pitch, velocity, m_nKeysFrame);
	}
	else
	{
		m_pTG[nTG]->keydown (pitch, velocity, DelayFrames (nDelayUs));
	}
}

void CSynthEngine::KeysTogether (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs)
{
	if (nCount > 1)
	{
		m_KeysLock.Acquire ();
		m_nKeysFrame = m_nNextChunkFrame + DelayFrames (nDelayUs);
		m_bKeysTogether = true;
	}
	for (unsigned i = 0; i < nCount; i++, pKeys += 3)
	{
		if (pKeys[0] < 1 || pKeys[0] > (int) m_nToneGenerators)	// (TGs from 1)
		{
			continue;
		}
		unsigned nTG = (unsigned) pKeys[0] - 1;
		if (pKeys[2] > 0)
		{
			KeyDown (pKeys[1], (uint8_t) (pKeys[2] > 127 ? 127 : pKeys[2]), nTG, nDelayUs);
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

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	if (m_pEventHook != 0 && pitch >= 0 && pitch <= 127)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindKeyUp, nTG, pitch, 0, nDelayUs);
	}
	if (pitch >= 0 && pitch <= 127)
	{
		int nKey = pitch;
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

void CSynthEngine::KeyDown (int16_t pitch, uint8_t velocity, unsigned nTG, unsigned nDelayUs)
{
	if (nDelayUs != 0)
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u at=%u", nTG + 1, (int) pitch,
		       (unsigned) velocity, nDelayUs);
	else
		TRACE (TraceSynth, "keydown tg=%u note=%d vel=%u", nTG + 1, (int) pitch, (unsigned) velocity);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);

	if (m_pEventHook != 0 && pitch >= 0 && pitch <= 127)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindKeyDown, nTG, pitch, velocity, nDelayUs);
	}
	int nKey = pitch;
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
		TGKeyDown (nTG, pitch, velocity, nDelayUs);
	}
}

// The peak of the TG's last chunk, as rendered (read while the next may
// be: a meter)
float CSynthEngine::GetTGPeak (unsigned nTG) const
{
	if (nTG >= m_nToneGenerators) return 0.0f;
	unsigned nFrames = m_nFramesToProcess;
	if (nFrames > CConfig::MaxChunkSize) nFrames = CConfig::MaxChunkSize;
	float fPeak = 0.0f;
	for (unsigned i = 0; i < nFrames; i++)
	{
		float f = fabsf (m_OutputLevel[nTG][i]);
		if (f > fPeak) fPeak = f;
	}
	return fPeak;
}

void CSynthEngine::SetResponse (unsigned nTG, unsigned nSource, const uint8_t *pTable)
{
	if (nTG >= m_nToneGenerators || nSource >= 4) return;
	if (pTable != 0)
	{
		for (unsigned i = 0; i < 128; i++)
		{
			m_Response[nTG][nSource][i] = pTable[i] > 127 ? 127 : pTable[i];
		}
	}
	m_pTG[nTG]->setControllerCurve ((uint8_t) nSource, pTable != 0 ? m_Response[nTG][nSource] : 0);
	m_pTG[nTG]->ControllersRefreshNow ();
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
	m_pTG[nTG]->setNoteGain ((uint8_t) pitch, fGain);
}

// Semitones to logfreq (1 << 24 an octave), within 4 octaves
void CSynthEngine::SetNotePitch (int16_t pitch, unsigned nTG, float fSemitones)
{
	if (nTG >= m_nToneGenerators) return;
	pitch = HeldPitch (pitch, nTG);
	if (pitch < 0) return;
	if (!(fSemitones >= -48.0f)) fSemitones = -48.0f;
	if (fSemitones > 48.0f) fSemitones = 48.0f;
	m_pTG[nTG]->setNotePitch ((uint8_t) pitch, (int32_t) lrintf (fSemitones * (16777216.0f / 12.0f)));
}

int16_t CSynthEngine::ApplyNoteLimits (int16_t pitch, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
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

// The trace name of each TTGControl, and whether it is a switch
static const struct
{
	const char *pName;
	bool bSwitch;
}
TGControls[CSynthEngine::TGControlUnknown] =
{
	{"sustain", true}, {"sostenuto", true}, {"hold", true},
	{"panic", false}, {"notes_off", false}, {"mod_wheel", false},
	{"breath_control", false}, {"foot_control", false}, {"aftertouch", false},
	{"refresh", false},
};

const char *CSynthEngine::GetTGControlName (unsigned nControl)
{
	return nControl < TGControlUnknown ? TGControls[nControl].pName : 0;
}

void CSynthEngine::SetTGControl (unsigned nTG, unsigned nControl, unsigned nValue)
{
	if (nControl >= TGControlUnknown)
	{
		return;
	}

	if (nControl == TGControlRefresh)
		TRACE (TraceSynth, "%s tg=%u", TGControls[nControl].pName, nTG + 1);
	else if (TGControls[nControl].bSwitch)
		TRACE (TraceSynth, "%s tg=%u on=%d", TGControls[nControl].pName, nTG + 1, nValue ? 1 : 0);
	else
		TRACE (TraceSynth, "%s tg=%u v=%u", TGControls[nControl].pName, nTG + 1, nValue);

	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG

	assert (m_pTG[nTG]);
	if (m_pEventHook != 0)
	{
		(*m_pEventHook) (m_pEventParam, CEventLog::KindControl, nTG, nControl, (int) nValue, 0);
	}
	m_pTG[nTG]->Control (nControl, nValue > 255 ? 255 : (uint8_t) nValue);
}

void CSynthEngine::SetOPMask (uint8_t uchOPMask, uint8_t nTG)
{
	TRACE (TraceSynth, "op_mask tg=%u mask=%u", (unsigned) nTG + 1, (unsigned) uchOPMask);

	m_pTG[nTG]->setOPAll (uchOPMask);
}

void CSynthEngine::ClearEffects (void)
{
	TRACE (TraceSynth, "fx_clear");

	m_Effects.Clear ();

	// The TGs' delays: while the fade is down, so a race with the audio
	// cores is silent
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_TGDelay[nTG].Clear ();
		m_nTGDelayFrom[nTG] = m_nTGDelayTo[nTG] = m_nTGDelay[nTG];
		m_nTGDelayFade[nTG] = 0;
	}
}

// A TG's samples, nFrames, m_nTGDelay[nTG] samples late. The line is written
// even at 0, so that a delay set later starts from the TG's recent sound. A
// change of delay crossfades from the old tap to the new over TGDelayFade
// samples (about 10 ms), so moving it while the TG sounds does not click; a
// change during a crossfade waits for it to end. Steady, it is one tap.
void CSynthEngine::DelayTG (unsigned nTG, float32_t *pSamples, unsigned nFrames)
{
	CDelayLine &Line = m_TGDelay[nTG];
	unsigned nTarget = m_nTGDelay[nTG];
	// (a copy, written back once: ClearEffects on core 0 sets it to 0 at
	// any time, and a decrement across that wrapped it to 0xFFFFFFFF: E9)
	unsigned nFade = m_nTGDelayFade[nTG];
	if (nFade > TGDelayFade)
	{
		nFade = 0;
	}
	if (nFade == 0 && nTarget != m_nTGDelayTo[nTG])
	{
		m_nTGDelayFrom[nTG] = m_nTGDelayTo[nTG];
		m_nTGDelayTo[nTG] = nTarget;
		nFade = TGDelayFade;
	}
	unsigned nTo = m_nTGDelayTo[nTG];
	unsigned i = 0;
	if (nFade > 0)
	{
		unsigned nFrom = m_nTGDelayFrom[nTG];
		const float32_t fStep = 1.0f / TGDelayFade;
		for (; i < nFrames && nFade > 0; i++, nFade--)
		{
			Line.Write (pSamples[i]);
			float32_t fOld = Line.Tap (nFrom);
			pSamples[i] = fOld + (1.0f - nFade * fStep) * (Line.Tap (nTo) - fOld);
			Line.Advance ();
		}
	}
	m_nTGDelayFade[nTG] = nFade;
	for (; i < nFrames; i++)
	{
		Line.Write (pSamples[i]);
		pSamples[i] = Line.Tap (nTo);
		Line.Advance ();
	}
}

void CSynthEngine::SetFade (float fTarget, float fMillis)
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

	TRACE (TraceSynth, "fade v=%d ms=%d", (int) lrintf (fTarget * 1000.0f), (int) lrintf (fMillis));

	m_fFadeStep = fSamples >= 1.0f ? 1.0f / fSamples : 1.0f;
	m_fFadeTarget = fTarget;
}

// The master volume (0 muted), times the fade, which moves towards its
// target by its step a sample (the caller ramps to the result over the
// buffer)
float32_t CSynthEngine::OutputGain (unsigned nFrames)
{
	float32_t fTarget = m_fFadeTarget;
	float32_t fStep = m_fFadeStep * nFrames;
	float32_t fFade = m_fFade;
	if (fFade < fTarget)
	{
		fFade = fFade + fStep < fTarget ? fFade + fStep : fTarget;
	}
	else if (fFade > fTarget)
	{
		fFade = fFade - fStep > fTarget ? fFade - fStep : fTarget;
	}
	m_fFade = fFade;

	return m_bMute ? 0.0f : fFade * nMasterVolume.load (std::memory_order_relaxed);
}

void CSynthEngine::SetMasterVolume (float32_t fVolume)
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
		m_Curves.Stop (i, 0, 0);	// synth.boot() sets the targets again
	}

	for (unsigned i = 0; i < m_nToneGenerators; i++)
	{
		SetTGControl (i, TGControlPanic, 0);
	}

	m_bMute = false;
	m_fFadeStep = 1.0f;
	m_fFadeTarget = 1.0f;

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

// Microtuning. Synth_Dexed's equal temperament (midinote_to_logfreq)
static int32_t EqualLogFreq (unsigned nNote)
{
	return 50857777 + ((1 << 24) / 12) * (int32_t) nNote;
}

void CSynthEngine::SetTuning (unsigned nTG, const double *pHz)
{
	TRACE (TraceSynth, "tuning tg=%u %s", nTG + 1, pHz ? "table" : "equal");

	assert (nTG < CConfig::AllToneGenerators);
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
	assert (m_pTG[nTG]);
	if (!m_bTuned[nTG] && m_nTuneOffset == 0)
	{
		m_pTG[nTG]->setTuning (0);
		return;
	}

	for (unsigned n = 0; n < 128; n++)
	{
		m_Tuning[nTG][n] = (m_bTuned[nTG] ? m_TuningBase[nTG][n] : EqualLogFreq (n))
				   + m_nTuneOffset;
	}
	m_pTG[nTG]->setTuning (m_Tuning[nTG]);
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

	CDexedAdapter *pTG = m_pTG[nTG];
	assert (pTG);
	snprintf (pBuffer, nSize,
		  "gain %d pb %u %u mw %u %u fc %u %u bc %u %u at %u %u tune %d porta %u %u %u"
		  " mono %d filter %d %d comp %d transpose %u mix %d %d %d send %d %d %d",
		  Micro (pTG->getGain ()), pTG->getPitchbendRange (), pTG->getPitchbendStep (),
		  pTG->getModWheelRange (), pTG->getModWheelTarget (),
		  pTG->getFootControllerRange (), pTG->getFootControllerTarget (),
		  pTG->getBreathControllerRange (), pTG->getBreathControllerTarget (),
		  pTG->getAftertouchRange (), pTG->getAftertouchTarget (),
		  pTG->getMasterTune (), pTG->getPortamentoMode (), pTG->getPortamentoGlissando (),
		  pTG->getPortamentoTime (), pTG->getMonoMode (),
		  Micro (pTG->getFilterCutoff ()), Micro (pTG->getFilterResonance ()),
		  pTG->getCompressor (), pTG->getVoiceDataElement (144),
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

// The largest value of each byte of a voice (the DX7's VCED order: OP6
// first, 21 bytes an operator; the algorithm up to 127: 33-128 are a
// script's, md_algorithm_set). The engine checks none of them: an
// algorithm above 127 indexes past its table of algorithms (and its signal
// buffers), a feedback above 7 shifts by a negative count. Every voice
// byte comes in through LoadVoice or WriteVoice, which hold to these, and
// Lua reads them (md_voice_byte_max: lua/voices.lua's Max). 0 past the voice.
uint8_t CSynthEngine::VoiceByteMax (unsigned nOffset)
{
	static const uint8_t OpMax[21] =
	{
		99, 99, 99, 99,	99, 99, 99, 99,	// EG rates, levels
		99, 99, 99, 3, 3,		// breakpoint, depths, curves
		7, 3, 7, 99, 1, 31, 99, 14	// rate scaling, AMS, KVS, level,
						// mode, coarse, fine, detune
	};
	static const uint8_t VoiceMax[] =
	{
		99, 99, 99, 99, 99, 99, 99, 99,	// 126: pitch EG rates, levels
		FmCore::Algorithms - 1, 7, 1,	// 134: algorithm, feedback, osc sync
		99, 99, 99, 99, 1, 5, 7,	// 137: LFO speed .. wave, pitch mod sens
		48				// 144: transpose
	};

	if (nOffset < 126)
	{
		return OpMax[nOffset % 21];
	}
	if (nOffset < 145)
	{
		return VoiceMax[nOffset - 126];
	}
	if (nOffset < NUM_VOICE_PARAMETERS)
	{
		return 127;		// the name; 155, the operators on (unused)
	}
	return 0;
}

static uint8_t VoiceByte (unsigned nOffset, uint8_t uchValue)
{
	uint8_t uchMax = CSynthEngine::VoiceByteMax (nOffset);
	return uchValue < uchMax ? uchValue : uchMax;
}

// A voice's 156 bytes, each held to its largest (VoiceByteMax); no trace.
// An inactive TG (no Dexed) takes none.
void CSynthEngine::LoadVoice (const uint8_t *pVoice, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;
	assert (m_pTG[nTG]);

	uint8_t Voice[NUM_VOICE_PARAMETERS];
	for (unsigned i = 0; i < NUM_VOICE_PARAMETERS; i++)
	{
		Voice[i] = VoiceByte (i, pVoice[i]);
	}
	m_pTG[nTG]->loadVoiceParameters (Voice);
	m_pTG[nTG]->resetOpExt ();		// a DX7 voice: no extension
	SetOPMask (0b111111, nTG);
}

void CSynthEngine::SetOpExt (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;	// not an active TG
	m_pTG[nTG]->setOpExt ((uint8_t) nOp, pExt);
}

// Zeros for a TG that is not active
void CSynthEngine::GetOpExt (unsigned nTG, unsigned nOp, uint8_t *pExt)
{
	memset (pExt, 0, OP_EXT_SIZE);
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->getOpExt ((uint8_t) nOp, pExt);
}

void CSynthEngine::SetOpTable (unsigned nTG, unsigned nOp, int nSlot)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpTable ((uint8_t) nOp, nSlot);	// (-1 past the slots)
}

int CSynthEngine::GetOpTable (unsigned nTG, unsigned nOp)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return -1;
	return m_pTG[nTG]->getOpTable ((uint8_t) nOp);
}

void CSynthEngine::SetOpTable2 (unsigned nTG, unsigned nOp, int nSlot)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpTable2 ((uint8_t) nOp, nSlot);	// (-1 past the slots)
}

int CSynthEngine::GetOpTable2 (unsigned nTG, unsigned nOp)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return -1;
	return m_pTG[nTG]->getOpTable2 ((uint8_t) nOp);
}

bool CSynthEngine::BuildWaveTable (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	// (the active TGs: the others are never made, and never render)
	for (unsigned nTG = 0; nTG < m_nToneGenerators; nTG++)
	{
		for (unsigned nOp = 0; nOp < 6; nOp++)
		{
			if (m_pTG[nTG]->getOpTable ((uint8_t) nOp) == nSlot
			    || m_pTG[nTG]->getOpTable2 ((uint8_t) nOp) == nSlot) return false;
		}
	}
	return nCount <= (unsigned) FmOpKernel::MaxHarmonics
	       && FmOpKernel::build_table (nSlot, pAmps, pPhases, (int) nCount);
}

void CSynthEngine::SetOpAmountOffset (unsigned nTG, unsigned nOp, int nOffset)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpAmountOffset ((uint8_t) nOp, nOffset);	// (held to -99..99)
}

void CSynthEngine::SetOpGain (unsigned nTG, unsigned nOp, int nGain)
{
	if (nTG >= m_nToneGenerators || nOp >= 6) return;
	m_pTG[nTG]->setOpGain ((uint8_t) nOp, nGain);		// (held to -99..99)
}

// A TG's voice (156 bytes), for saving a performance. Dexed loads only the
// first 155 and never sets the last, so it would be whatever the heap held.
void CSynthEngine::GetVoice (unsigned nTG, uint8_t *pVoice)
{
	assert (nTG < m_nToneGenerators);
	m_pTG[nTG]->getVoiceData (pVoice);
	pVoice[NUM_VOICE_PARAMETERS - 1] = 0;
}

void CSynthEngine::WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	if (nTG >= m_nToneGenerators) return;  // Not an active TG
	assert (m_pTG[nTG]);

	for (unsigned i = 0; i < nSize && nOffset + i < NUM_VOICE_PARAMETERS; i++)
	{
		m_pTG[nTG]->setVoiceDataElement (nOffset + i,
						 VoiceByte (nOffset + i, pData[i]));
	}
}

// The voices TG nTG plays: its polyphony (engine.polyphony if 0), no more
// than the cap (SetVoices)
unsigned CSynthEngine::TGVoices (unsigned nTG) const
{
	return Voices (m_nTGParam[nTG][TGParamPolyphony]);
}

// A polyphony's voices (engine.polyphony if 0), no more than the cap
unsigned CSynthEngine::Voices (unsigned nVoices) const
{
	if (nVoices == 0)
	{
		nVoices = m_nPolyphony;
	}

	return nVoices < m_nVoices ? nVoices : m_nVoices;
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

// The curve targets' names (lua/curves.lua), as CCurves::TTarget
static const char *CurveTargetNames[CCurves::TargetUnknown] =
{
	"", "tg_param", "master_volume", "fx",
	"op1.amount", "op2.amount", "op3.amount", "op4.amount", "op5.amount", "op6.amount",
	"op1.gain", "op2.gain", "op3.gain", "op4.gain", "op5.gain", "op6.gain",
};

// An operator's amount offset target: its operator (0..5), else 6
static unsigned CurveOp (unsigned nTarget)
{
	return nTarget >= CCurves::TargetOp1Amount && nTarget <= CCurves::TargetOp6Amount
		? nTarget - CCurves::TargetOp1Amount : 6;
}

// An operator's gain target: its operator (0..5), else 6
static unsigned CurveGainOp (unsigned nTarget)
{
	return nTarget >= CCurves::TargetOp1Gain && nTarget <= CCurves::TargetOp6Gain
		? nTarget - CCurves::TargetOp1Gain : 6;
}

// A TG parameter target's argument: the parameter and the TG
static unsigned ArgParam (unsigned nArg)	{ return nArg >> 8; }
static unsigned ArgTG (unsigned nArg)		{ return nArg & 0xFF; }

bool CSynthEngine::GetCurveTargetInfo (unsigned nTarget, const char **ppName,
				     float *pMin, float *pMax, bool *pPerTG)
{
	if (nTarget == CCurves::TargetNone || nTarget >= CCurves::TargetUnknown)
	{
		return false;
	}
	*ppName = CurveTargetNames[nTarget];
	bool bOp = CurveOp (nTarget) < 6 || CurveGainOp (nTarget) < 6;
	*pPerTG = bOp || nTarget == CCurves::TargetTGParam;
	*pMin = bOp ? -99.0f : 0.0f;
	*pMax = bOp ? 99.0f : nTarget == CCurves::TargetMasterVolume ? 1.0f
		: NAN;		// a TG parameter's, an effect parameter's own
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
	}
	if (CurveOp (nTarget) < 6)
	{
		SetOpAmountOffset (nTG, CurveOp (nTarget), (int) lrintf (Clamp (fValue, -99.0f, 99.0f)));
	}
	else if (CurveGainOp (nTarget) < 6)
	{
		SetOpGain (nTG, CurveGainOp (nTarget), (int) lrintf (Clamp (fValue, -99.0f, 99.0f)));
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
	}
	if (CurveOp (nTarget) < 6)
	{
		SetOpAmountOffset (nTG, CurveOp (nTarget), 0);
	}
	else if (CurveGainOp (nTarget) < 6)
	{
		SetOpGain (nTG, CurveGainOp (nTarget), 0);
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
		return bApplied ? m_fTGApplied[nTG][nParam] : (float) m_nTGParam[nTG][nParam];
		}
	case CCurves::TargetMasterVolume:
		return sqrtf (bApplied ? nMasterVolume.load (std::memory_order_relaxed)
				       : m_fMasterVolumeSetting);
	case CCurves::TargetFX:
		return bApplied ? m_Effects.GetApplied (nTG >> 8, nTG & 0xFF)
				: m_Effects.GetParameter (nTG >> 8, nTG & 0xFF);
	}
	if (CurveOp (nTarget) < 6)	// (the setting: none, 0)
	{
		if (nTG >= m_nToneGenerators) return NAN;
		return bApplied ? m_pTG[nTG]->getOpAmountOffset ((uint8_t) CurveOp (nTarget)) : 0.0f;
	}
	if (CurveGainOp (nTarget) < 6)
	{
		if (nTG >= m_nToneGenerators) return NAN;
		return bApplied ? m_pTG[nTG]->getOpGain ((uint8_t) CurveGainOp (nTarget)) : 0.0f;
	}
	return NAN;
}
