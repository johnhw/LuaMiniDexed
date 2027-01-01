//
// tonegenerator.cpp (the core dexed)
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

#include "tonegenerator.h"
#include "synthengine.h"		// (BuildWaveTable)
#include "tgparam.h"
#include "common.h"
#include "trace.h"
#include "fm_core.h"
#include "fm_op_kernel.h"
#if defined (__circle__) && defined (__aarch64__) && !defined (FM_FAST_H)
#error "fm_core.h has not found fm_fast.h: a note would cost half as much again (core.mk)"
#endif
#include <stdio.h>
#include <math.h>

namespace dexed
{

// A modulation source's target as the engine has it (bit 0 pitch, 1
// amplitude, 2 EG bias), from its three switches (from nPitch on)
unsigned CToneGenerator::TargetBits (const float *pApplied, unsigned nPitch) const
{
	return   (ReadShared (pApplied[nPitch]) >= 0.5f ? 1 : 0)
	       | (ReadShared (pApplied[nPitch + 1]) >= 0.5f ? 2 : 0)
	       | (ReadShared (pApplied[nPitch + 2]) >= 0.5f ? 4 : 0);
}

int CToneGenerator::GetTGDefault (unsigned nParam, int nDefault)
{
	return nParam == TGParamCompressor ? 1 : nDefault;
}

void CToneGenerator::ApplyParam (unsigned nParam, const float *pApplied)
{
	Locked ([&] { Apply (nParam, pApplied); });
}

// Under the lock: a chunk has all of a change, or none of it
void CToneGenerator::Apply (unsigned nParam, const float *pApplied)
{
	const float fValue = ReadShared (pApplied[nParam]);
	int nValue = (int) lrintf (fValue);
	switch (nParam)
	{
	case TGParamCompressor:	setCompressor (nValue != 0);				return;
	case TGParamCompressorPreGain: case TGParamCompressorThreshold:
	case TGParamCompressorRatio: case TGParamCompressorAttack: case TGParamCompressorRelease:
		CompressorParameters (pApplied);
		return;
	case TGParamDetune:	setMasterTune ((int8_t) nValue);		return;
	case TGParamCutoff:	setFilterCutoff (fValue / 99.0f);		return;
	case TGParamResonance:	setFilterResonance (fValue / 99.0f);	return;
	case TGParamFilterMode:	setFilterMode ((uint8_t) nValue);		return;
	case TGParamFilterDrive: setFilterDrive (fValue / 99.0f);		return;
	case TGParamFilterOutput: setFilterOutput ((uint8_t) nValue);	return;
	case TGParamFilterPoles: setFilterPoles ((uint8_t) nValue);	return;
	case TGParamOverdrive:	setOverdrive (fValue);			return;
	case TGParamPitchBend:	setPitchbend ((int16_t) nValue);		return;
	case TGParamPhase:	setPhaseMode ((uint8_t) nValue);		return;
	case TGParamMono:
		Dexed::setMonoMode (nValue);
		doRefreshVoice ();
		return;
	case TGParamMonoPriority:	// (as the synth: a DX7's)
		Dexed::setMonoPriority (nValue == PriorityLast ? MonoLast : nValue == PriorityLowest ? MonoLowest : MonoHighest);
		return;
	}
	ApplyController (nParam, nValue, pApplied);
}

// The controllers' settings, under the lock: the render reads what they come to,
// which Controllers::refresh builds up from 0. A range alone, not its target
// with it: a curve sets it from the audio core as core 0 sets the target.
void CToneGenerator::ApplyController (unsigned nParam, int nValue, const float *pApplied)
{
	switch (nParam)
	{
	case TGParamPitchBendRange:	setPitchbendRange (nValue);	break;
	case TGParamPitchBendStep:	setPitchbendStep (nValue);		break;
	case TGParamPortaMode:		setPortamentoMode (nValue);	break;
	case TGParamPortaGliss:		setPortamentoGlissando (nValue);	break;
	case TGParamPortaTime:		setPortamentoTime (nValue);	break;
	case TGParamPortaSwitch:	setPortamentoSwitch (nValue != 0);	break;
	// (not setModWheelRange and its like: they hold it to 12)
	case TGParamMWRange:	controllers.wheel.setRange (nValue);	break;
	case TGParamFCRange:	controllers.foot.setRange (nValue);	break;
	case TGParamBCRange:	controllers.breath.setRange (nValue);	break;
	case TGParamATRange:	controllers.at.setRange (nValue);	break;
	// a target's switches (pitch, amplitude, EG bias) as the engine's bits
	case TGParamMWPitch: case TGParamMWAmplitude: case TGParamMWEGBias:
		setModWheelTarget (TargetBits (pApplied, TGParamMWPitch));		break;
	case TGParamFCPitch: case TGParamFCAmplitude: case TGParamFCEGBias:
		setFootControllerTarget (TargetBits (pApplied, TGParamFCPitch));	break;
	case TGParamBCPitch: case TGParamBCAmplitude: case TGParamBCEGBias:
		setBreathControllerTarget (TargetBits (pApplied, TGParamBCPitch));	break;
	case TGParamATPitch: case TGParamATAmplitude: case TGParamATEGBias:
		setAftertouchTarget (TargetBits (pApplied, TGParamATPitch));		break;
	default:
		return;
	}
	ControllersRefresh ();		// after each change
}

// The operators' amounts (a wave's: added to the voice's), levels (steps of 0.75 dB) and pitches (semitones)
const TCurveTarget CToneGenerator::CurveTarget[CurveTargets] =
{
	{"op1.amount", -99.0f, 99.0f}, {"op2.amount", -99.0f, 99.0f}, {"op3.amount", -99.0f, 99.0f},
	{"op4.amount", -99.0f, 99.0f}, {"op5.amount", -99.0f, 99.0f}, {"op6.amount", -99.0f, 99.0f},
	{"op1.gain", -99.0f, 99.0f}, {"op2.gain", -99.0f, 99.0f}, {"op3.gain", -99.0f, 99.0f},
	{"op4.gain", -99.0f, 99.0f}, {"op5.gain", -99.0f, 99.0f}, {"op6.gain", -99.0f, 99.0f},
	{"op1.pitch", -48.0f, 48.0f}, {"op2.pitch", -48.0f, 48.0f}, {"op3.pitch", -48.0f, 48.0f},
	{"op4.pitch", -48.0f, 48.0f}, {"op5.pitch", -48.0f, 48.0f}, {"op6.pitch", -48.0f, 48.0f},
};

void CToneGenerator::ApplyCurveTarget (unsigned n, float fValue)
{
	if (n >= 12)
	{
		setOpPitch ((uint8_t) (n - 12), fValue);
		return;
	}
	int nValue = (int) lrintf (fValue);
	if (n < 6) setOpAmountOffset ((uint8_t) n, nValue);
	else setOpGain ((uint8_t) (n - 6), nValue);
}

float CToneGenerator::GetCurveTarget (unsigned n)
{
	if (n >= 12) return getOpPitch ((uint8_t) (n - 12));
	return n < 6 ? getOpAmountOffset ((uint8_t) n) : getOpGain ((uint8_t) (n - 6));
}

unsigned CToneGenerator::Dump (char *pBuffer, unsigned nSize)
{
	return snprintf (pBuffer, nSize,
		  "gain %d pb %u %u mw %u %u fc %u %u bc %u %u at %u %u tune %d porta %u %u %u"
		  " mono %d filter %d %d comp %d transpose %u",
		  Micro (m_fGainSet), getPitchbendRange (), getPitchbendStep (),
		  getModWheelRange (), getModWheelTarget (),
		  getFootControllerRange (), getFootControllerTarget (),
		  getBreathControllerRange (), getBreathControllerTarget (),
		  getAftertouchRange (), getAftertouchTarget (),
		  getMasterTune (), getPortamentoMode (), getPortamentoGlissando (),
		  getPortamentoTime (), getMonoMode (),
		  Micro (getFilterCutoff ()), Micro (getFilterResonance ()),
		  getCompressor (), getVoiceDataElement (144));
}

// The largest value of each byte of a voice (the DX7's VCED order: OP6
// first, 21 bytes an operator; the algorithm up to 127: 33-128 are a
// script's, md_algorithm_set). The engine checks none of them: an
// algorithm above 127 indexes past its table of algorithms (and its signal
// buffers), a feedback above 7 shifts by a negative count. Every voice
// byte comes in through LoadVoice or WriteVoice, which hold to these, and
// Lua reads them (md_voice_byte_max: lua/voices.lua's Max). 0 past the voice.
uint8_t CToneGenerator::VoiceByteMax (unsigned nOffset)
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
	uint8_t uchMax = CToneGenerator::VoiceByteMax (nOffset);
	return uchValue < uchMax ? uchValue : uchMax;
}

void CToneGenerator::LoadVoice (const uint8_t *pVoice)
{
	uint8_t Voice[NUM_VOICE_PARAMETERS];
	for (unsigned i = 0; i < NUM_VOICE_PARAMETERS; i++)
	{
		Voice[i] = VoiceByte (i, pVoice[i]);
	}
	loadVoiceParameters (Voice);
	resetOpExt ();
	SetOPMask (0b111111);
}

// For saving a performance. Dexed loads only the
// first 155 and never sets the last, so it would be whatever the heap held.
void CToneGenerator::GetVoice (uint8_t *pVoice)
{
	getVoiceData (pVoice);
	pVoice[NUM_VOICE_PARAMETERS - 1] = 0;
}

void CToneGenerator::WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize)
{
	Locked ([&]					// (a note that starts has all of them, or none)
	{
		for (unsigned i = 0; i < nSize && nOffset + i < NUM_VOICE_PARAMETERS; i++)
		{
			setVoiceDataElement (nOffset + i, VoiceByte (nOffset + i, pData[i]));
		}
	});
}

void CToneGenerator::SetOPMask (uint8_t uchOPMask)
{
	TRACE (TraceSynth, "op_mask tg=%u mask=%u", m_nTG + 1, (unsigned) uchOPMask);

	Locked ([&] { setOPAll (uchOPMask); });
}

bool CToneGenerator::BuildWaveTable (CSynthEngine *pEngine, int nSlot, const float *pAmps,
				     const float *pPhases, unsigned nCount)
{
	// (those of this core: one set aside is given a voice before it plays again)
	for (unsigned nTG = 0; nTG < pEngine->GetToneGenerators (); nTG++)
	{
		CTG *pTG = pEngine->GetTG (nTG, Info);
		if (pTG != 0 && static_cast<CToneGenerator *> (pTG)->playsTable (nSlot)) return false;
	}
	return nCount <= (unsigned) FmOpKernel::MaxHarmonics
	       && FmOpKernel::build_table (nSlot, pAmps, pPhases, (int) nCount);
}

SYNTH_CORE (dexed)

}
