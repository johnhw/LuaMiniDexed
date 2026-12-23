//
// synthapi.cpp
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
// The synthesizer part of the Lua API (see luaapi.h): the natives over
// CMiniDexed and its CSynthEngine. Invalid arguments are ignored.
//
#include "luaapi.h"
#include "bootmark.h"
#include "bootguard.h"
#include "minidexed.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "mididevice.h"
#include "midiparser.h"
#include "effect_param.h"
#include "userinterface.h"
#include "luaengine.h"
#include "gpio.h"
#include "encoder.h"
#include "gamepad.h"
#include <circle/bcmrandom.h>
#include <circle/devicenameservice.h>
#include <circle/cputhrottle.h>
#include <circle/koptions.h>
#include <circle/bcmpropertytags.h>
#include <string.h>
#include <stddef.h>
#include <math.h>
#include <circle/synchronize.h>
#include <circle/gpiopin.h>
#include <circle/startup.h>
#include <circle/logger.h>
#include <circle/memory.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include "screenconsole.h"
#include <assert.h>

extern "C"
{
#include <lua.h>
}

static CMiniDexed *s_pSynth = 0;
static CSynthEngine *s_pEngine = 0;		// s_pSynth's (synthengine.h)

void CLuaAPI::SetSynthesizer (CMiniDexed *pSynthesizer)
{
	s_pSynth = pSynthesizer;
	s_pEngine = pSynthesizer != 0 ? pSynthesizer->GetEngine () : 0;
}

unsigned CLuaAPI::GetTGEventsDropped (void)
{
	return s_pEngine != 0 ? s_pEngine->GetEventsDropped () : 0;
}

// The number of active tone generators (0 before the synthesizer exists)
unsigned md_tg_count (void)
{
	return s_pSynth != 0 ? s_pSynth->GetToneGenerators () : 0;
}

unsigned md_tg_max (void)
{
	return CConfig::AllToneGenerators;
}

static inline bool ValidTG (unsigned nTG)
{
	return nTG < md_tg_count ();
}

// Passes a MIDI message to a MIDI device's handler, as if the device had
// received it. Returns 0 if there is no device with that name.
int md_midi_inject (const char *pDevice, const uint8_t *pMessage,
		    unsigned nLength, unsigned nCable)
{
	if (pDevice == 0 || pMessage == 0) return 0;
	return CMIDIDevice::InjectMessage (pDevice, pMessage, nLength, nCable) ? 1 : 0;
}

// Passes raw input (MIDI bytes, a key report) to a device, as if its
// transport had received it. Returns 0 if there is no such device or it
// has no raw input.
int md_midi_inject_raw (const char *pDevice, const uint8_t *pData, unsigned nLength)
{
	if (pDevice == 0 || pData == 0) return 0;
	return CMIDIDevice::InjectRaw (pDevice, pData, nLength) ? 1 : 0;
}

// Passes a transport packet (USB MIDI: the bytes of one packet) on a cable
// to a device, for tests. Returns 0 if there is no such device or it has no
// packets.
int md_midi_inject_packet (const char *pDevice, const uint8_t *pData, unsigned nLength,
			   unsigned nCable)
{
	if (pDevice == 0 || pData == 0) return 0;
	return CMIDIDevice::InjectPacket (pDevice, pData, nLength, nCable) ? 1 : 0;
}

// MIDI thru route nRoute (from 1), from one device to another
void md_midi_thru (unsigned nRoute, const char *pFrom, const char *pTo, unsigned nIgnore)
{
	CMIDIDevice::SetThru (nRoute - 1, pFrom, pTo, nIgnore);	// (0 becomes no route)
}

void md_midi_panic (const uint8_t *pMessage, unsigned nLength)
{
	if (s_pSynth != 0 && pMessage != 0) s_pSynth->Panic (pMessage, nLength);
}

void md_midi_ignore_all_notes_off (int bIgnore)
{
	if (s_pSynth != 0) s_pSynth->SetIgnoreAllNotesOff (bIgnore != 0);
}

void md_midi_network_reset (int bAllow)
{
	CMIDIDevice::s_bNetworkReset = bAllow != 0;
}

void md_tg_reset_controllers (unsigned nTG)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->ResetControllers (nTG);
}

int md_midi_send (const char *pDevice, const uint8_t *pMessage,
		  unsigned nLength, unsigned nCable)
{
	if (pDevice == 0 || pMessage == 0) return 0;
	return CMIDIDevice::SendTo (pDevice, pMessage, nLength, nCable) ? 1 : 0;
}

// The keys need no guard against a panic from a MIDI IRQ (CMiniDexed::
// Panic): the TG's event queue masks IRQs itself (CDexedAdapter::Event),
// and the keys' pitches (CSynthEngine::m_nKeyPitch) are the main loop's.
void md_tg_keydown (unsigned nTG, int nNote, unsigned nVelocity)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->KeyDown ((int16_t) nNote, (uint8_t) nVelocity, nTG);
}

void md_tg_keyup (unsigned nTG, int nNote)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->KeyUp ((int16_t) nNote, nTG);
}

void CLuaAPI::SetConstants (lua_State *L)
{
	static const struct { const char *pName; unsigned nValue; } Constants[] =
	{
		{"MaxSysEx", CMIDIParser::MaxSysEx},
		{"ChannelOmni", CMiniDexed::OmniMode}, {"ChannelDisabled", CMiniDexed::Disabled},
		{"CurveStep", CCurves::InterpStep}, {"CurveLinear", CCurves::InterpLinear},
		{"CurveCubic", CCurves::InterpCubic},
		{"FXFlagHidden", TEffectParameter::FlagHidden}, {"FXFlagLog", TEffectParameter::FlagLog},
		{"CurveMaxPoints", CCurves::MaxPoints},
		{"BlockFrames", _N_},		// (Synth_Dexed's: a TG renders whole blocks)
		{"PaletteSize", CScreenConsole::Colours},
		{"ScreenMaxText", CScreenConsole::MaxText},
		{"ScreenSourceWidth", CScreenConsole::DefaultSourceWidth},
	};
	for (const auto &C : Constants)
	{
		lua_pushnumber (L, C.nValue);
		lua_setfield (L, -2, C.pName);
	}
}

const char *md_tg_control_name (unsigned nControl)
{
	return CSynthEngine::GetTGControlName (nControl);
}

void md_tg_control (unsigned nTG, unsigned nControl, unsigned nValue)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetTGControl (nTG, nControl, nValue);
}

void md_tg_keydown_at (unsigned nTG, int nNote, unsigned nVelocity, unsigned nDelayUs)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->KeyDown ((int16_t) nNote, (uint8_t) nVelocity, nTG, nDelayUs);
}

void md_tg_keyup_at (unsigned nTG, int nNote, unsigned nDelayUs)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->KeyUp ((int16_t) nNote, nTG, nDelayUs);
}

void md_tg_keys (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs)
{
	if (pKeys != 0 && s_pEngine != 0) s_pEngine->KeysTogether (pKeys, nCount, nDelayUs);
}

void md_tg_control_at (unsigned nTG, unsigned nControl, unsigned nValue, unsigned nDelayUs)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetTGControl (nTG, nControl, nValue, nDelayUs);
}

void md_tg_note_gain (unsigned nTG, int nNote, float fGain)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetNoteGain ((int16_t) nNote, nTG, fGain);
}

void md_tg_response (unsigned nTG, unsigned nSource, const uint8_t *pTable)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetResponse (nTG, nSource, pTable);
}

void md_tg_note_pitch (unsigned nTG, int nNote, float fSemitones)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetNotePitch ((int16_t) nNote, nTG, fSemitones);
}

void md_master_volume (float fVolume)
{
	if (s_pSynth != 0) s_pEngine->SetMasterVolume (fVolume);
}

const char *md_fx_name (unsigned nEffect)
{
	return CEffects::GetName (nEffect);
}

const char *md_fx_section (unsigned nEffect)
{
	return CEffects::GetSection (nEffect);
}

int md_fx_param_info (unsigned nEffect, unsigned nParam, md_fx_param *pInfo)
{
	if (s_pSynth == 0 || pInfo == 0) return 0;
	const TEffectParameter *p = s_pEngine->GetEffects ()->GetParameterInfo (nEffect, nParam);
	if (p == 0) return 0;
	pInfo->name = p->pName;
	pInfo->min = p->fMin;
	pInfo->max = p->fMax;
	pInfo->def = p->fDefault;
	pInfo->step = p->fStep;
	pInfo->unit = p->pUnit;
	pInfo->choices = p->pChoices;
	pInfo->flags = p->nFlags;
	return 1;
}

void md_fx_set (unsigned nEffect, unsigned nParam, float fValue)
{
	if (s_pSynth != 0) s_pEngine->GetEffects ()->SetParameter (nEffect, nParam, fValue);
}


const char *md_fx_bus_name (unsigned nBus)
{
	return CEffects::GetBusName (nBus);
}

int md_fx_route_set (const uint8_t *pSteps, unsigned nSteps)
{
	if (s_pSynth == 0 || pSteps == 0 || nSteps > CEffects::MaxSteps) return 0;
	CEffects::TStep Steps[CEffects::MaxSteps];
	for (unsigned i = 0; i < nSteps; i++)
	{
		Steps[i] = { pSteps[3*i], pSteps[3*i+1], pSteps[3*i+2] };
	}
	return s_pEngine->GetEffects ()->SetRoute (Steps, nSteps) ? 1 : 0;
}

unsigned md_fx_route_get (uint8_t *pSteps, unsigned nMax)
{
	if (s_pSynth == 0) return 0;
	CEffects::TStep Steps[CEffects::MaxSteps];
	unsigned n = s_pEngine->GetEffects ()->GetRoute (Steps, CEffects::MaxSteps);
	for (unsigned i = 0; i < n && i < nMax && pSteps; i++)
	{
		pSteps[3*i] = Steps[i].nEffect;
		pSteps[3*i+1] = Steps[i].nFrom;
		pSteps[3*i+2] = Steps[i].nTo;
	}
	return n;
}

void md_fx_clear (void)
{
	if (s_pSynth != 0) s_pEngine->ClearEffects ();
}

float md_fade (float fTarget, float fMs)
{
	if (s_pSynth == 0) return 1.0f;
	if (fTarget >= 0.0f) s_pEngine->SetFade (fTarget, fMs);
	return s_pEngine->GetFade ();
}

void md_tg_param (unsigned nTG, unsigned nParam, int nValue)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (s_pSynth != 0 && nTG < CConfig::AllToneGenerators && nParam < TGParamCount)
	{
		s_pEngine->SetTGParam (nParam, nValue, nTG);
	}
}

int md_tg_param_info (unsigned nParam, md_param_info *pInfo)
{
	if (nParam >= TGParamCount || pInfo == 0)
	{
		return 0;
	}
	const TTGParamInfo &Info = TGParamInfo[nParam];
	pInfo->name = Info.pName;
	pInfo->min = Info.nMin;
	pInfo->max = Info.nMax;
	pInfo->def = Info.nDefault;
	pInfo->setting = Info.bSetting;
	return 1;
}

void md_tg_midi_channel (unsigned nTG, int nValue)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (   s_pSynth != 0 && nTG < CConfig::AllToneGenerators
	    && 0 <= nValue && nValue < CMiniDexed::ChannelUnknown)	// 0-15, omni, off
	{
		s_pSynth->SetMIDIChannel ((uint8_t) nValue, nTG);
	}
}

void md_tg_op_mask (unsigned nTG, unsigned nMask)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG)) s_pEngine->SetOPMask ((uint8_t) nMask, nTG);
}

// nIndex: the slot, from 1 (0 becomes no slot)
int md_control_encoder (unsigned nIndex, unsigned nClock, unsigned nData, unsigned nTransitions)
{
	return CControlEncoder::Set (nIndex - 1, nClock, nData, nTransitions) ? 1 : 0;
}

void md_test_control_encoder (unsigned nIndex, unsigned nClock, unsigned nData)
{
	CControlEncoder::Feed (nIndex - 1, nClock, nData);
}

// The test kernels' noise state (one, as one note's operator)
static FmNoise *TestNoise (void)
{
	static FmNoise Noise;
	static bool bSeeded = false;
	if (!bSeeded)
	{
		FmOpKernel::seed_noise (&Noise, 1);
		bSeeded = true;
	}
	return &Noise;
}

static uint8_t Byte (unsigned n) { return (uint8_t) (n < 256 ? n : 255); }

void md_test_op_kernel (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, const int32_t *pIn,
			int nPhase, int nFreq, int nGain, int32_t *pOut)
{
	if (pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_wave (Byte (nWave), Byte (nAmount), &Tables, pOut, pIn,
				  nPhase, nFreq, nGain, nGain, false, TestNoise (), Byte (nWidth));
}

// One block of the feedback kernel (FmOpKernel::compute_fb_wave), at a
// cycle a block and full gain, from feedback state pFb (2 samples)
void md_test_op_kernel_fb (unsigned nWave, unsigned nAmount, unsigned nWidth, int nSlot, int nShift,
			   int32_t *pFb, int32_t *pOut)
{
	if (pFb == 0 || pOut == 0) return;
	FmOpTables Tables = { FmOpKernel::table (nSlot - 1), 0, -1 };
	FmOpKernel::compute_fb_wave (Byte (nWave), Byte (nAmount), &Tables,
				     pOut, 0, (1 << 24) / 64,
				     1 << 24, 1 << 24, pFb, nShift, false, TestNoise (), Byte (nWidth));
}

// (Dexed's render is CDexedAdapter's to call)
class CBenchDexed : public Dexed
{
public:
	CBenchDexed (uint8_t nNotes, int nRate) : Dexed (nNotes, nRate) {}
	using Dexed::getSamples;
};

unsigned md_test_synth_bench (const uint8_t *pVoice, unsigned nNotes, unsigned nEngine,
			      unsigned nBlocks, unsigned nRate, uint32_t *pHash)
{
	if (pVoice == 0 || nNotes == 0 || nNotes > CConfig::MaxNotes || nEngine > 2 || nRate == 0) return 0;
	// (only the engine's rate: Dexed's constructor sets the rate tables
	// every TG shares, which another left wrong until a reboot: E6)
	if (s_pEngine == 0 || nRate != s_pEngine->GetSampleRate ()) return 0;
	CBenchDexed *pDexed = new CBenchDexed ((uint8_t) nNotes, nRate);
	if (pDexed == 0) return 0;
	uint8_t Voice[NUM_VOICE_PARAMETERS];
	memcpy (Voice, pVoice, sizeof Voice);
	pDexed->setEngineType ((uint8_t) nEngine);
	pDexed->seedPhase (1);
	pDexed->setMWController (99, 1, 0);	// the controllers set (no EG bias: else quiet)
	pDexed->setFCController (99, 0, 0);
	pDexed->setBCController (99, 0, 0);
	pDexed->setATController (99, 0, 0);
	pDexed->resetControllers ();
	pDexed->loadVoiceParameters (Voice);
	float Buffer[128];
	pDexed->getSamples (Buffer, 64);		// the load's refresh done (CDexedAdapter)
	for (unsigned i = 0; i < nNotes; i++)
		pDexed->keydown ((uint8_t) (36 + i), 100);
	for (unsigned i = 0; i < 8; i++)		// the attacks begun, the caches warm
		pDexed->getSamples (Buffer, 64);
	uint32_t nHash = 2166136261u;
	unsigned nTotal = 0;
	// (two blocks a call where it can, as a chunk of the audio's: the same
	// samples as one at a time)
	for (unsigned i = 0; i < nBlocks; )
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		unsigned nStart = CTimer::GetClockTicks ();
		pDexed->getSamples (Buffer, (uint16_t) nFrames);
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pDexed;
	if (pHash) *pHash = nHash;
	return nTotal;
}

unsigned md_test_filter_bench (unsigned nMode, unsigned nCutoff, unsigned nReso, unsigned nDrive,
			       unsigned nOut, unsigned nBlocks, uint32_t *pHash)
{
	if (nMode > 2 || s_pEngine == 0) return 0;
	PluginFx *pFx = new PluginFx;
	PluginFxNL *pNL = new PluginFxNL;
	if (pFx == 0 || pNL == 0) { delete pFx; delete pNL; return 0; }
	pFx->init (s_pEngine->GetSampleRate ());
	pNL->init (s_pEngine->GetSampleRate ());
	pFx->Cutoff = nCutoff >= 99 ? 1.0f : nCutoff / 99.0f;
	pFx->Reso = nReso / 99.0f;
	pFx->Mode = (uint8_t) nMode;			// (as Dexed::setFilterMode)
	pNL->Drive = nDrive / 99.0f;
	pNL->Output = (uint8_t) (nOut & 3);
	pNL->Poles = (uint8_t) (nOut < 1 ? 1 : nOut > 4 ? 4 : nOut);
	float Buffer[128];
	uint32_t nNoise = 1, nHash = 2166136261u;
	unsigned nTotal = 0;
	for (unsigned i = 0; i < nBlocks; )		// (two blocks a call, as the TGs have them)
	{
		unsigned nFrames = i + 1 < nBlocks ? 128 : 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			nNoise = nNoise * 1664525u + 1013904223u;
			Buffer[j] = (int32_t) nNoise * (0.5f / 2147483648.0f);
		}
		unsigned nStart = CTimer::GetClockTicks ();
		pFx->process (Buffer, (uint16_t) nFrames);	// (as Dexed::getSamples)
		if (pFx->Mode != 0)
			pNL->process (*pFx, Buffer, (uint16_t) nFrames);
		nTotal += CTimer::GetClockTicks () - nStart;
		i += nFrames / 64;
		for (unsigned j = 0; j < nFrames; j++)
		{
			uint32_t nBits;
			memcpy (&nBits, &Buffer[j], sizeof nBits);
			nHash = (nHash ^ nBits) * 16777619u;
		}
	}
	delete pFx;
	delete pNL;
	if (pHash) *pHash = nHash;
	return nTotal;
}

int md_mute (int nOn)
{
	if (s_pSynth == 0) return 0;
	bool bWas = s_pEngine->IsMuted ();
	if (nOn >= 0) s_pEngine->SetMute (nOn != 0);
	return bWas ? 1 : 0;
}

void md_tg_tuning (unsigned nTG, const double *pHz)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (s_pSynth != 0 && nTG < CConfig::AllToneGenerators) s_pEngine->SetTuning (nTG, pHz);
}

void md_tune_offset (float fCents)
{
	if (s_pSynth != 0) s_pEngine->SetTuneOffset (fCents);
}

int md_tg_note_logfreq (unsigned nTG, unsigned nNote)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 ? s_pEngine->GetNoteLogFreq (nTG, nNote) : 0;
}

void md_tg_voice_get (unsigned nTG, uint8_t *pVoice)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG) && pVoice != 0) s_pEngine->GetVoice (nTG, pVoice);
}

void md_tg_voice_load (unsigned nTG, const uint8_t *pVoice)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG) && pVoice != 0) s_pEngine->LoadVoice (pVoice, nTG);
}

void md_tg_voice_write (unsigned nTG, unsigned nOffset, const uint8_t *pData, unsigned nSize)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (ValidTG (nTG) && pData != 0) s_pEngine->WriteVoice (nOffset, pData, nSize, nTG);
}

unsigned md_voice_byte_max (unsigned nOffset)
{
	return CSynthEngine::VoiceByteMax (nOffset);
}

// nOp counts from 1 as the TGs do (OP1..OP6)
void md_tg_op_ext_set (unsigned nTG, unsigned nOp, const uint8_t *pExt)
{
	nTG--;
	if (ValidTG (nTG) && pExt != 0) s_pEngine->SetOpExt (nTG, nOp - 1, pExt);
}

void md_tg_op_ext_get (unsigned nTG, unsigned nOp, uint8_t *pExt)
{
	nTG--;
	if (pExt == 0) return;
	if (ValidTG (nTG)) s_pEngine->GetOpExt (nTG, nOp - 1, pExt);
	else memset (pExt, 0, OP_EXT_SIZE);
}

unsigned md_op_ext_max (unsigned nField)
{
	return Dexed::getOpExtMax ((uint8_t) (nField < 256 ? nField : 255));
}

int md_algorithm_set (unsigned n, const uint8_t *pProgram, unsigned nBytes)
{
	if (n < 33 || n > FmCore::Algorithms) return 0;
	if (pProgram == 0) return FmCore::set_extended ((int) n - 1, 0) ? 1 : 0;
	if (nBytes < 1) return 0;
	FmCore::ExtAlgorithm a;
	memset (&a, 0, sizeof a);
	a.steps = pProgram[0];
	if (a.steps < 1 || a.steps > 6 || nBytes != 1 + 18u * a.steps) return 0;
	for (unsigned i = 0; i < a.steps; i++)
	{
		const uint8_t *p = pProgram + 1 + 18 * i;
		FmCore::ExtStep &st = a.step[i];
		st.n = p[0], st.loop = p[1], st.level = p[2];
		st.trim = (int8_t) ((int) p[3] - 8);
		st.out = p[4], st.fresh = p[5];
		memcpy (st.ops, p + 6, 6);
		memcpy (st.in, p + 12, 6);
	}
	return FmCore::set_extended ((int) n - 1, &a) ? 1 : 0;
}

void md_key_curve_set (unsigned nCurve, const int8_t *pCurve)
{
	// (read at note on, on the audio cores: a curve half set plays a
	// note or two of both, as a voice edited while it plays)
	dx7_key_curve_set ((int) (nCurve <= DX7_KEY_CURVES ? nCurve : 0), pCurve);
}

double md_tx81z_freq (const uint8_t *pExt)
{
	return pExt != 0 ? tx81z_freq_value (pExt) : 0.0;
}

// Table slots count from 1, as Lua counts; 0 is none (the engine's -1)
int md_wave_table (int nSlot, const float *pAmps, const float *pPhases, unsigned nCount)
{
	if (s_pSynth == 0 || pAmps == 0 || nSlot < 1 || nSlot > (int) FmOpKernel::TableSlots)
	{
		return 0;
	}
	return s_pEngine->BuildWaveTable (nSlot - 1, pAmps, pPhases, nCount) ? 1 : 0;
}

unsigned md_wave_table_slots (void)
{
	return FmOpKernel::TableSlots;
}

void md_tg_op_table_set (unsigned nTG, unsigned nOp, int nSlot)
{
	nTG--;
	if (ValidTG (nTG)) s_pEngine->SetOpTable (nTG, nOp - 1, nSlot > 0 ? nSlot - 1 : -1);
}

int md_tg_op_table_get (unsigned nTG, unsigned nOp)
{
	nTG--;
	return ValidTG (nTG) ? s_pEngine->GetOpTable (nTG, nOp - 1) + 1 : 0;
}

void md_tg_op_table2_set (unsigned nTG, unsigned nOp, int nSlot)
{
	nTG--;
	if (ValidTG (nTG)) s_pEngine->SetOpTable2 (nTG, nOp - 1, nSlot > 0 ? nSlot - 1 : -1);
}

int md_tg_op_table2_get (unsigned nTG, unsigned nOp)
{
	nTG--;
	return ValidTG (nTG) ? s_pEngine->GetOpTable2 (nTG, nOp - 1) + 1 : 0;
}

void md_tg_op_amount_offset (unsigned nTG, unsigned nOp, int nOffset)
{
	nTG--;
	if (ValidTG (nTG)) s_pEngine->SetOpAmountOffset (nTG, nOp - 1, nOffset);
}

void md_tg_op_gain (unsigned nTG, unsigned nOp, int nGain)
{
	nTG--;
	if (ValidTG (nTG)) s_pEngine->SetOpGain (nTG, nOp - 1, nGain);
}

// User interface

// GPIO pins (support/gpio.h)
int md_gpio_read (unsigned nPin)
{
	return CGPIO::Read (nPin);
}

int md_gpio_write (unsigned nPin, int bHigh)
{
	return CGPIO::Write (nPin, !!bHigh) ? 1 : 0;
}

void md_fault_led (void)
{
	CFaultLED::Error ();
}

void md_midi_led (unsigned nPin, unsigned nFlashMs, int bActiveLow)
{
	CMIDILED::Configure (nPin, nFlashMs, !!bActiveLow);
}

// The other tasks run for a moment first, so the network sends what is
// queued: the console's last lines over telnet (a reboot does not close the
// connection: they would be lost). The main loop stops meanwhile.
unsigned md_boot_level (void)
{
	return CBootGuard::GetLevel ();
}

unsigned md_boot_unfinished (void)
{
	return CBootGuard::GetUnfinished ();
}

const char *md_boot_reason (void)
{
	return CBootGuard::GetLastReason ();
}

int md_boot_button (void)
{
	return CBootGuard::ButtonHeld () ? 1 : 0;
}

void md_reboot (void)
{
#ifdef ARM_ALLOW_MULTI_CORE
	// (mDNS's goodbye: sent while Reboot waits)
	if (s_pSynth != 0) s_pSynth->GetNetwork ()->UnpublishAll ();
#endif
	CBootGuard::Reboot ();		// (on purpose: not a boot that failed)
}

// (tools/deploy.py's "try": a kernel that hangs is reset by the watchdog
// into the old one)
int md_tryboot (void)
{
	static const u32 PropTagSetRebootFlags = 0x00038064;	// (Linux's RPI_FIRMWARE_SET_REBOOT_FLAGS)
	CBcmPropertyTags Tags;
	TPropertyTagSimple Flags;
	Flags.nValue = 1;					// tryboot
	if (!Tags.GetTag (PropTagSetRebootFlags, &Flags, sizeof Flags, 4))
	{
		return 0;
	}
	md_reboot ();
	return 1;
}

// The logger's device at log level 0: writes nothing. (Circle's
// CNullDevice registers itself by name, which a static object cannot.)
class CLogSink : public CDevice
{
public:
	int Write (const void *pBuffer, size_t nCount) { return (int) nCount; }
};

// The log level (md_log_level); at 0 the logger writes to s_LogSink and
// s_pLogTarget keeps its device. A NOLOG build (src/Makefile) is at level 0
// from the start (CKernel::Initialize) and stays there.
#ifndef MINIDEXED_NOLOG
static volatile int s_nLogLevel = LogDebug;
#else
static volatile int s_nLogLevel = 0;
#endif
static CLogSink s_LogSink;
static CDevice *s_pLogTarget = 0;

void md_log (unsigned nSeverity, const char *pText)
{
#ifdef MINIDEXED_NOLOG
	return;
#endif
	if (nSeverity == 0 || (int) nSeverity > s_nLogLevel || pText == 0)
	{
		return;
	}

	// A long line is cut: the log ring (16 KB) would take it all, and the
	// serial console drops what is over its 2 KB buffer (the end of line)
	static const size_t MaxLine = 1024;
	size_t nLength = strlen (pText);
	if (nLength > MaxLine)
	{
		static char Line[MaxLine + 1];		// (core 0 only)
		memcpy (Line, pText, MaxLine);
		Line[MaxLine] = '\0';
		CLogger::Get ()->Write ("lua", (TLogSeverity) nSeverity, "%s ... (%u bytes)",
					Line, (unsigned) nLength);

		return;
	}

	CLogger::Get ()->Write ("lua", (TLogSeverity) nSeverity, "%s", pText);
}

int md_log_level (int nLevel)
{
	int nPrevious = s_nLogLevel;
	if (nLevel < 0)
	{
		return nPrevious;
	}
	if (nLevel > LogDebug)
	{
		nLevel = LogDebug;
	}
#ifdef MINIDEXED_NOLOG
	nLevel = 0;
#endif

	CLogger *pLogger = CLogger::Get ();
	if (nLevel == 0 && s_pLogTarget == 0)
	{
		s_pLogTarget = pLogger->GetTarget ();
		pLogger->SetNewTarget (&s_LogSink);
	}
	else if (nLevel > 0 && s_pLogTarget != 0)
	{
		pLogger->SetNewTarget (s_pLogTarget);
		s_pLogTarget = 0;
	}
	s_nLogLevel = nLevel;

	return nPrevious;
}

// The telnet console's tee (net/telnet.cpp): in front of the logger's
// device, or of the one kept while the log is off
CDevice *LogInsertDevice (CDevice *pDevice)
{
	CDevice *pInner;
	if (s_pLogTarget != 0)
	{
		pInner = s_pLogTarget;
		s_pLogTarget = pDevice;
	}
	else
	{
		CLogger *pLogger = CLogger::Get ();
		pInner = pLogger->GetTarget ();
		pLogger->SetNewTarget (pDevice);
	}
	return pInner;
}

unsigned md_heap_free (void)
{
	return (unsigned) (CMemorySystem::Get ()->GetHeapFreeSpace (HEAP_ANY) / 1024);
}

unsigned md_log_read (char *pBuffer, unsigned nMax)
{
	if (pBuffer == 0)
	{
		return 0;
	}

	int nRead = CLogger::Get ()->Read (pBuffer, nMax, FALSE);

	return nRead > 0 ? (unsigned) nRead : 0;
}

void md_system_reset (int bSafe)
{
	CLuaEngine::Get ()->RequestReset (!!bSafe);
}

int md_watchdog_enable (int bEnable)
{
	bool bWas = CLuaEngine::Get ()->IsWatchdogEnabled ();
	CLuaEngine::Get ()->EnableWatchdog (!!bEnable);

	return bWas ? 1 : 0;
}

void md_watchdog_kick (void)
{
	CLuaEngine::Get ()->KickWatchdog ();
}

void md_watchdog_pass (void)
{
	CLuaEngine::Get ()->NewPass ();
}

// Curves: slots count from 1, and TGs (0: none, a target that is not a
// TG's). The engine has a target's argument as one number (CCurves::
// TTarget): the TG from 0 in its low byte, a TG parameter above it; an
// effect parameter's as Lua gives it. A TG is given exactly when the
// target is a TG's (md_curve_target_info's per_tg), and an operator's
// target has no argument: else the number would name another target's.
static bool CurveArg (unsigned nTarget, unsigned nTG, unsigned nArg, unsigned *pArg)
{
	const char *pName;
	float fMin, fMax;
	bool bPerTG;
	if (   !CSynthEngine::GetCurveTargetInfo (nTarget, &pName, &fMin, &fMax, &bPerTG)
	    || bPerTG != (nTG != 0)
	    || (bPerTG && nTarget != CCurves::TargetTGParam && nArg != 0))
	{
		return false;
	}
	if (nTG == 0)
	{
		*pArg = nArg;
		return true;
	}
	if (nTG > CConfig::AllToneGenerators || nArg > 0xFFFFFF)
	{
		return false;
	}
	*pArg = nArg << 8 | (nTG - 1);
	return true;
}

int md_curve_start (unsigned nSlot, unsigned nTarget, unsigned nTG, unsigned nArg, unsigned nInterp,
		    int bLoop, unsigned nPoints, const float *pTimes, const float *pValues)
{
	unsigned nEngineArg;
	return    s_pSynth != 0 && CurveArg (nTarget, nTG, nArg, &nEngineArg)
	       && s_pEngine->GetCurves ()->Start (nSlot - 1, nTarget, nEngineArg, nInterp,
						  bLoop != 0, nPoints, pTimes, pValues);
}

int md_curve_stop (unsigned nSlot, int bRestore)
{
	unsigned nTarget, nTG;
	if (s_pSynth == 0 || !s_pEngine->GetCurves ()->Stop (nSlot - 1, &nTarget, &nTG))
	{
		return 0;
	}
	if (bRestore)
	{
		s_pEngine->RestoreCurveTarget (nTarget, nTG);
	}

	return 1;
}

int md_curve_state (unsigned nSlot, float *pValue, float *pTime)
{
	return s_pSynth != 0 ? s_pEngine->GetCurves ()->GetState (nSlot - 1, pValue, pTime) : 0;
}

unsigned md_curve_slots (void)
{
	return CCurves::MaxCurves;
}

float md_curve_eval (unsigned nInterp, int bLoop, unsigned nPoints,
		     const float *pTimes, const float *pValues, float fTime)
{
	if (nPoints > CCurves::MaxPoints || pTimes == 0 || pValues == 0)
	{
		return 0.0f;
	}

	return CCurves::Evaluate (nInterp, bLoop != 0, nPoints, pTimes, pValues, fTime);
}

float md_curve_target (unsigned nTarget, unsigned nTG, unsigned nArg, int bApplied)
{
	unsigned nEngineArg;
	if (s_pSynth == 0 || !CurveArg (nTarget, nTG, nArg, &nEngineArg)) return NAN;
	return s_pEngine->GetCurveTarget (nTarget, nEngineArg, bApplied != 0);
}

int md_curve_target_info (unsigned nTarget, md_target_info *pInfo)
{
	bool bPerTG = false;
	if (pInfo == 0 || !CSynthEngine::GetCurveTargetInfo (nTarget, &pInfo->name, &pInfo->min,
							   &pInfo->max, &bPerTG))
	{
		return 0;
	}
	pInfo->per_tg = bPerTG ? 1 : 0;
	return 1;
}

static CUserInterface *s_pUI = 0;

void CLuaAPI::SetUserInterface (CUserInterface *pUI)
{
	s_pUI = pUI;
}

void md_lcd_write (const char *pData, size_t nLength)
{
	if (s_pUI != 0 && pData != 0)
	{
		s_pUI->LCDWrite (pData, nLength);
	}
}

// I2C and SPI (luaapi.h). An I2C transfer gives up after a time limit
// (src/patches/circle-i2c-timeout.diff): a device can stretch the clock, or
// hold it low for ever. SPI's clock is the Pi's own, so a transfer always
// ends, but QEMU does not emulate the SPI controller (Circle would wait for
// ever): there is no SPI bus there. (Nor an I2C controller: there every
// transfer times out, as on a stuck bus.)
static const int NoBus = -7;

static CI2CMaster *I2CBus (void)	{ return s_pUI != 0 ? s_pUI->GetI2CMaster () : 0; }
#ifdef LEAVE_QEMU_ON_HALT
static CSPIMaster *SPIBus (void)	{ return 0; }
#else
static CSPIMaster *SPIBus (void)	{ return s_pUI != 0 ? s_pUI->GetSPIMaster () : 0; }
#endif

int md_i2c_write (unsigned nAddress, const uint8_t *pData, unsigned nCount)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (nAddress > 0x7F || pData == 0 || nCount == 0) return -I2C_MASTER_INALID_PARM;
	return pI2C->Write ((u8) nAddress, pData, nCount);
}

int md_i2c_read (unsigned nAddress, uint8_t *pData, unsigned nCount)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (nAddress > 0x7F || pData == 0 || nCount == 0) return -I2C_MASTER_INALID_PARM;
	return pI2C->Read ((u8) nAddress, pData, nCount);
}

int md_i2c_write_read (unsigned nAddress, const uint8_t *pWrite, unsigned nWrite,
		       uint8_t *pRead, unsigned nRead)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (nAddress > 0x7F || pWrite == 0 || nWrite == 0 || pRead == 0 || nRead == 0)
	{
		return -I2C_MASTER_INALID_PARM;
	}
#if RASPPI >= 5
	// The Pi 5's I2C (RP1) has no repeated start: a write, a stop, then a read
	int nResult = pI2C->Write ((u8) nAddress, pWrite, nWrite);
	if (nResult < 0) return nResult;
	if ((unsigned) nResult != nWrite) return -I2C_MASTER_DATA_LEFT;
	return pI2C->Read ((u8) nAddress, pRead, nRead);
#else
	return pI2C->WriteReadRepeatedStart ((u8) nAddress, (void *) pWrite, nWrite, pRead, nRead);
#endif
}

// Circle's SPI master asserts (stops the system) on a clock outside 4 kHz
// to 125 MHz or over 65535 bytes; and a transfer waits in the main loop,
// so one of over a second (65535 bytes at 4 kHz take 131 s) is refused too
static const unsigned SPIMinClock = 4000, SPIMaxClock = 125000000;
static const unsigned SPIMaxCount = 0xFFFF, SPIMaxUs = 1000000;

int md_spi_transfer (unsigned nChipSelect, unsigned nClockHz, unsigned nMode,
		     const uint8_t *pWrite, uint8_t *pRead, unsigned nCount)
{
	if (   nChipSelect > 2 || nMode > 3 || nClockHz < SPIMinClock || nClockHz > SPIMaxClock
	    || pWrite == 0 || pRead == 0 || nCount == 0 || nCount > SPIMaxCount
	    || (u64) nCount * 8 * 1000000 / nClockHz > SPIMaxUs)
	{
		return -1;
	}
	CSPIMaster *pSPI = SPIBus ();
	if (pSPI == 0) return NoBus;
	pSPI->SetClock (nClockHz);		// (the ST7789 driver sets its own before each write)
	pSPI->SetMode (nMode >> 1, nMode & 1);
	return pSPI->WriteRead (nChipSelect == 2 ? pSPI->ChipSelectNone : nChipSelect, pWrite, pRead, nCount);
}

unsigned md_lcd_writes (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDWrites () : 0;
}

unsigned md_lcd_queued (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDQueued () : 0;
}

void md_audio_hdmi (md_hdmi_info *pInfo)
{
	if (pInfo == 0) return;
	memset (pInfo, 0, sizeof *pInfo);
	if (s_pSynth != 0) s_pSynth->GetHDMIInfo (pInfo);
}

unsigned md_audio_chunk_max (int nMode)
{
	return s_pSynth != 0 ? s_pSynth->GetChunkMax (nMode > 0 ? (unsigned) nMode : 0) : 0;
}

unsigned md_audio_underruns (void)
{
	return s_pSynth != 0 ? s_pSynth->GetUnderruns () : 0;
}

unsigned md_audio_dropped (void)
{
	return s_pSynth != 0 ? s_pSynth->GetDropped () : 0;
}

int md_audio_dac (void)
{
	return s_pSynth != 0 ? s_pSynth->GetDAC () : -1;
}

void md_audio_chunk_parts (unsigned *pMicros)
{
	if (pMicros == 0) return;
	for (unsigned i = 0; i < CMiniDexed::ChunkParts; i++) pMicros[i] = 0;
	if (s_pSynth != 0) s_pSynth->GetChunkParts (pMicros);
}

unsigned md_voices (unsigned nVoices)
{
	return s_pSynth != 0 ? s_pEngine->SetVoices (nVoices) : 0;
}

unsigned md_tg_voices (unsigned nTG)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 ? s_pEngine->GetVoices (nTG) : 0;
}

unsigned md_tg_voice_count (unsigned nTG, unsigned *pDown)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	unsigned nDown = 0;
	unsigned nSounding = s_pSynth != 0 ? s_pEngine->GetVoiceCount (nTG, nDown) : 0;
	if (pDown != 0) *pDown = nDown;
	return nSounding;
}

int md_tg_voice_info (unsigned nTG, unsigned nVoice, md_voice *pInfo)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	int nNote = -1;
	bool bDown = false, bSustained = false, bSounding = false;
	float fLevel = 0.0f, fGain = 1.0f, fPitch = 0.0f;
	if (   s_pSynth == 0 || pInfo == 0
	    || !s_pEngine->GetVoiceInfo (nTG, nVoice - 1, nNote, bDown, bSustained, bSounding, fLevel,
					fGain, fPitch))
	{
		return 0;
	}
	pInfo->gain = fGain;
	pInfo->pitch = fPitch;
	pInfo->note = nNote;
	pInfo->down = bDown;
	pInfo->sustained = bSustained;
	pInfo->sounding = bSounding;
	pInfo->level = fLevel;
	return 1;
}

int md_tg_notes (unsigned nTG, uint8_t *pState, uint8_t *pLevel)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 && pState != 0 && s_pEngine->GetNotes (nTG, pState, pLevel) ? 1 : 0;
}

float md_tg_peak (unsigned nTG)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 ? s_pEngine->GetTGPeak (nTG) : 0.0f;
}

float md_audio_peak (unsigned nChannel, int bReset)
{
	nChannel--;		// Lua counts channels from 1
	return s_pSynth != 0 ? s_pSynth->GetOutputPeak (nChannel, bReset != 0) : -1.0f;
}

// The most: where Circle slows the clock, socmaxtemp (cmdline.txt), unless
// the firmware's own limit is lower
unsigned md_cpu_temperature (int bMax)
{
	CCPUThrottle *pThrottle = CCPUThrottle::Get ();
	if (pThrottle == 0)
	{
		return 0;
	}
	if (!bMax)
	{
		return pThrottle->GetTemperature ();
	}

	unsigned nMax = pThrottle->GetMaxTemperature ();
	CKernelOptions *pOptions = CKernelOptions::Get ();
	if (pOptions != 0 && pOptions->GetSoCMaxTemp () < nMax)
	{
		nMax = pOptions->GetSoCMaxTemp ();
	}

	return nMax;
}

// As measured: the rate asked for (CCPUThrottle::GetClockRate) may not be
// the one it runs at
unsigned md_cpu_clock (int bMax)
{
	if (bMax)
	{
		CCPUThrottle *pThrottle = CCPUThrottle::Get ();
		return pThrottle != 0 && pThrottle->IsDynamic ()
		       ? pThrottle->GetMaxClockRate () / 1000000 : 0;
	}

	CBcmPropertyTags Tags;
	TPropertyTagClockRate TagClockRate;
	TagClockRate.nClockId = CLOCK_ID_ARM;
	if (!Tags.GetTag (PROPTAG_GET_CLOCK_RATE_MEASURED, &TagClockRate, sizeof TagClockRate, 4))
	{
		return 0;
	}

	return TagClockRate.nRate / 1000000;
}

// (read once: the firmware's answer does not change)
int md_session_id (char *pBuffer, unsigned nSize)
{
	static u32 Session[2];
	static bool bDrawn = false;
	if (!bDrawn)
	{
		CBcmRandomNumberGenerator Random;
		Session[0] = Random.GetNumber ();
		Session[1] = Random.GetNumber ();
		bDrawn = true;
	}
	if (pBuffer == 0 || nSize < 17)
	{
		return 0;
	}
	snprintf (pBuffer, nSize, "%08x%08x", (unsigned) Session[1], (unsigned) Session[0]);

	return 16;
}

int md_board_serial (char *pBuffer, unsigned nSize)
{
	static u32 Serial[2];
	static int nKnown = -1;
	if (nKnown < 0)
	{
		CBcmPropertyTags Tags;
		TPropertyTagSerial TagSerial;
		nKnown = Tags.GetTag (PROPTAG_GET_BOARD_SERIAL, &TagSerial, sizeof TagSerial)
			 && (TagSerial.Serial[0] | TagSerial.Serial[1]) != 0;
		if (nKnown)
		{
			Serial[0] = TagSerial.Serial[0];	// (the low word)
			Serial[1] = TagSerial.Serial[1];
		}
	}
	if (!nKnown || pBuffer == 0 || nSize < 17)
	{
		return 0;
	}
	snprintf (pBuffer, nSize, "%08x%08x", (unsigned) Serial[1], (unsigned) Serial[0]);
	return 16;
}

unsigned md_lcd_chunk (unsigned nBytes)
{
	return s_pUI != 0 ? s_pUI->SetLCDChunk (nBytes) : 0;
}



// Tests: the modulation a TG's controllers give (pitch, amplitude, EG bias),
// and the events it applied (md_test_tg_applied)
unsigned md_test_tg_modulation (unsigned nTG)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 ? s_pEngine->GetTGModulation (nTG) : 0;
}

unsigned md_test_tg_applied (unsigned nTG, uint32_t *pOut, unsigned nMax)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (pOut == 0) return 0;			// (E13)
	return s_pSynth != 0 ? s_pEngine->GetTGApplied (nTG, pOut, nMax) : 0;
}

// Tests: the engine's own state of a TG, or of the effects (TG 0)
void md_test_engine (int nTG, char *pDump, unsigned nSize)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	if (pDump == 0 || nSize == 0) return;
	if (s_pSynth != 0) s_pEngine->DumpEngine (nTG, pDump, nSize);
	else pDump[0] = '\0';
}

// Performances in Lua (lua/performance.lua)

void md_tg_note_limits (unsigned nTG, unsigned nLow, unsigned nHigh, int nShift)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	// (held to MIDI's notes: the engine adds the shift in 16 bits)
	if (ValidTG (nTG)) s_pEngine->SetNoteLimits (nLow < 127 ? nLow : 127, nHigh < 127 ? nHigh : 127,
						   nShift < -127 ? -127 : nShift > 127 ? 127 : nShift, nTG);
}



// ---------------------------------------------------------------------------
// Network bring-up: the steps, for lua/net.lua. Only multi-core
// builds have the network.

#ifdef ARM_ALLOW_MULTI_CORE

#include <circle/net/socket.h>
#include <circle/net/in.h>
#include <circle/net/ipaddress.h>
#include <circle/net/netsubsystem.h>

int md_net_start (const char *pType, const char *pHostname, uint32_t nIP, uint32_t nMask,
		  uint32_t nGateway, uint32_t nDNS, const char *pFirmwarePath,
		  const char *pWPAConfig)
{
	if (pType == 0 || pHostname == 0 || pFirmwarePath == 0 || pWPAConfig == 0) return 0;
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->Start (pType, pHostname, nIP, nMask, nGateway, nDNS,
						    pFirmwarePath, pWPAConfig) ? 1 : 0;
}

int md_net_running (void)
{
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->Running () ? 1 : 0;
}

unsigned md_net_state (void)
{
	return s_pSynth != 0 ? s_pSynth->GetNetwork ()->State () : 0;
}

uint32_t md_net_ip (void)
{
	return s_pSynth != 0 ? s_pSynth->GetNetwork ()->IPAddress () : 0;
}

int md_net_ssid (char *pBuffer, unsigned nSize)
{
	return s_pSynth != 0 && pBuffer != 0 && nSize > 0
	       ? s_pSynth->GetNetwork ()->SSID (pBuffer, nSize) : -1;
}

int md_net_rtpmidi (const char *pName, unsigned nPort)
{
	if (pName == 0 || nPort == 0 || nPort > 65534) return 0;	// (and nPort + 1)
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->StartRTPMIDI (pName, nPort) ? 1 : 0;
}

int md_net_udpmidi (unsigned nPort, uint32_t nSendIP)
{
	if (nPort == 0 || nPort > 65535) return 0;
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->StartUDPMIDI (nPort, nSendIP) ? 1 : 0;
}

int md_net_ftp (const char *pUser, const char *pPassword, unsigned nPort,
		unsigned nPassiveFirst, unsigned nPassiveLast)
{
	if (pUser == 0 || pPassword == 0 || nPort == 0 || nPort > 65535) return 0;
	if (nPassiveFirst == 0 || nPassiveLast < nPassiveFirst || nPassiveLast > 65535) return 0;
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->StartFTP (pUser, pPassword, nPort,
								  nPassiveFirst, nPassiveLast) ? 1 : 0;
}

int md_net_publish (const char *pName, const char *pType, unsigned nPort, const char *pText)
{
	if (pName == 0 || pType == 0 || nPort == 0 || nPort > 65535) return 0;
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->Publish (pName, pType, nPort, pText) ? 1 : 0;
}

void md_net_unpublish (const char *pName)
{
	if (s_pSynth != 0 && pName != 0) s_pSynth->GetNetwork ()->Unpublish (pName);
}

int md_net_mdns_probe (const char *pName)
{
	return s_pSynth != 0 && pName != 0 && s_pSynth->GetNetwork ()->MDNSProbe (pName) ? 1 : 0;
}

unsigned md_net_mdns_probe_state (void)
{
	return s_pSynth != 0 ? s_pSynth->GetNetwork ()->MDNSProbeState () : 0;
}

int md_net_mdns_name (const char *pName)
{
	return s_pSynth != 0 && pName != 0 && s_pSynth->GetNetwork ()->SetMDNSName (pName) ? 1 : 0;
}

int md_net_mdns_conflict (void)
{
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->MDNSConflict () ? 1 : 0;
}

int md_net_mdns_hostname (char *pBuffer, unsigned nSize)
{
	return s_pSynth != 0 && pBuffer != 0 && nSize > 0
	       ? s_pSynth->GetNetwork ()->MDNSName (pBuffer, nSize) : 0;
}

void md_net_syslog (uint32_t nServer, unsigned nPort)
{
	if (s_pSynth != 0) s_pSynth->GetNetwork ()->StartSyslog (nServer, nPort);
}

int md_net_telnet (unsigned nPort)
{
	if (nPort == 0 || nPort > 65535) return 0;
	return s_pSynth != 0 && s_pSynth->GetNetwork ()->StartTelnet (nPort) ? 1 : 0;
}

void md_net_ready (int bInit, int bReady)
{
	if (s_pSynth != 0) s_pSynth->GetNetwork ()->SetReady (bInit != 0, bReady != 0);
}

void md_net_test_link (int nState)
{
	if (s_pSynth != 0) s_pSynth->GetNetwork ()->TestLink (nState);
}

// UDP for Lua: a few sockets, each bound to a port. ReceiveFrom and SendTo
// with MSG_DONTWAIT neither wait nor yield, so the main loop calls them.
static const unsigned UDPSockets = 4;
static struct { CSocket *pSocket; unsigned nPort; } s_UDP[UDPSockets];

static CSocket *UDPSocket (int nHandle)
{
	return nHandle >= 0 && nHandle < (int) UDPSockets ? s_UDP[nHandle].pSocket : 0;
}

int md_udp_open (unsigned nPort)
{
	CNetSubSystem *pNet = CNetSubSystem::Get ();
	if (pNet == 0 || nPort == 0 || nPort > 65535)
	{
		return -1;
	}
	int nFree = -1;
	for (unsigned i = 0; i < UDPSockets; i++)
	{
		if (s_UDP[i].pSocket != 0 && s_UDP[i].nPort == nPort)
		{
			return i;
		}
		if (s_UDP[i].pSocket == 0 && nFree < 0)
		{
			nFree = i;
		}
	}
	if (nFree < 0)
	{
		return -1;
	}
	CSocket *pSocket = new CSocket (pNet, IPPROTO_UDP);
	if (pSocket == 0)
	{
		return -1;
	}
	if (pSocket->Bind ((u16) nPort) != 0)
	{
		delete pSocket;
		return -1;
	}
	s_UDP[nFree].pSocket = pSocket;
	s_UDP[nFree].nPort = nPort;
	return nFree;
}

int md_udp_recv (int nHandle, uint8_t *pBuffer, unsigned nSize, uint32_t *pIP, uint16_t *pPort)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket == 0 || pBuffer == 0)
	{
		return -1;
	}
	CIPAddress Sender;
	u16 nPort = 0;
	int nResult = pSocket->ReceiveFrom (pBuffer, nSize, MSG_DONTWAIT, &Sender, &nPort);
	if (nResult > 0)
	{
		if (pIP != 0)
		{
			memcpy (pIP, Sender.Get (), 4);
		}
		if (pPort != 0)
		{
			*pPort = nPort;
		}
	}
	return nResult;
}

int md_udp_send (int nHandle, uint32_t nIP, unsigned nPort, const uint8_t *pData, unsigned nLength)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket == 0 || pData == 0 || nPort == 0 || nPort > 65535)
	{
		return -1;
	}
	CIPAddress To (nIP);
	return pSocket->SendTo (pData, nLength, MSG_DONTWAIT, To, (u16) nPort);
}

void md_udp_close (int nHandle)
{
	CSocket *pSocket = UDPSocket (nHandle);
	if (pSocket != 0)
	{
		delete pSocket;
		s_UDP[nHandle].pSocket = 0;
	}
}

void CLuaAPI::CloseUDPSockets (void)
{
	for (unsigned i = 0; i < UDPSockets; i++)
	{
		md_udp_close (i);
	}
}

#else

int md_net_start (const char *, const char *, uint32_t, uint32_t, uint32_t, uint32_t,
		  const char *, const char *)		{ return -1; }
int md_net_running (void)				{ return 0; }
uint32_t md_net_ip (void)				{ return 0; }
int md_net_ssid (char *, unsigned)			{ return -1; }
unsigned md_net_state (void)				{ return 0; }
int md_net_rtpmidi (const char *, unsigned)		{ return 0; }
int md_net_udpmidi (unsigned, uint32_t)			{ return 0; }
int md_net_ftp (const char *, const char *, unsigned, unsigned, unsigned) { return 0; }
int md_net_publish (const char *, const char *, unsigned, const char *) { return 0; }
void md_net_unpublish (const char *)			{ }
int md_net_mdns_probe (const char *)			{ return 0; }
unsigned md_net_mdns_probe_state (void)			{ return 0; }
int md_net_mdns_name (const char *)			{ return 0; }
int md_net_mdns_conflict (void)				{ return 0; }
int md_net_mdns_hostname (char *, unsigned)		{ return 0; }
void md_net_syslog (uint32_t, unsigned)			{ }
int md_net_telnet (unsigned)				{ return 0; }
void md_net_ready (int, int)				{ }
void md_net_test_link (int)				{ }
int md_udp_open (unsigned)				{ return -1; }
int md_udp_recv (int, uint8_t *, unsigned, uint32_t *, uint16_t *) { return -1; }
int md_udp_send (int, uint32_t, unsigned, const uint8_t *, unsigned) { return -1; }
void md_udp_close (int)					{ }
void CLuaAPI::CloseUDPSockets (void)			{ }

#endif

void md_boot_mark (const char *pName)
{
	if (pName != 0) BootMark (pName);	// it copies the name
}

unsigned md_boot_marks (char *pBuffer, unsigned nSize)
{
	return pBuffer != 0 && nSize > 0 ? BootMarksText (pBuffer, nSize) : 0;
}

static volatile bool s_bUSBRequested = false;
static volatile bool s_bUSBStarted = false;

void md_usb_start (void)		{ s_bUSBRequested = true; }
int md_usb_started (void)		{ return s_bUSBStarted ? 1 : 0; }

int md_device_present (const char *pName)
{
	// (a character device, or a block device: a USB drive, umsd1)
	return    pName != 0
	       && (   CDeviceNameService::Get ()->GetDevice (pName, FALSE) != 0
		   || CDeviceNameService::Get ()->GetDevice (pName, TRUE) != 0) ? 1 : 0;
}

int md_pad_read (unsigned nPad, md_pad_state *pState)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->Read (pState) ? 1 : 0;
}

int md_pad_rumble (unsigned nPad, unsigned nMode)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->SetRumble (nMode) ? 1 : 0;
}

int md_pad_led (unsigned nPad, unsigned nMode)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->SetLED (nMode) ? 1 : 0;
}

void md_test_pad_push (unsigned nPad, const md_pad_state *pState)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	if (pPad != 0) pPad->Inject (pState);
}
bool CLuaAPI::USBRequested (void)	{ return s_bUSBRequested; }
void CLuaAPI::SetUSBStarted (void)	{ s_bUSBStarted = true; }

// The main loop's times (the kernel's)

static md_loop_info *s_pLoopStats = 0;

void CLuaAPI::SetLoopStats (md_loop_info *pStats)		{ s_pLoopStats = pStats; }

void md_loop_stats (md_loop_info *pStats, int bReset)
{
	if (pStats != 0)
	{
		memset (pStats, 0, sizeof *pStats);
		if (s_pLoopStats != 0) *pStats = *s_pLoopStats;
	}
	if (bReset && s_pLoopStats != 0)
	{
		memset (s_pLoopStats, 0, sizeof *s_pLoopStats);
	}
}

// The HDMI console (screenconsole.h, notes/hdmi.md)

static CScreenConsole *s_pScreenConsole = 0;

void CLuaAPI::SetScreenConsole (CScreenConsole *pConsole)	{ s_pScreenConsole = pConsole; }

void md_screen_stats (md_screen_info *pStats, int bReset)
{
	md_screen_info Info;
	memset (&Info, 0, sizeof Info);
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->GetStats (&Info, bReset != 0);
	}
	if (pStats != 0) *pStats = Info;
}

void md_screen_rate (unsigned nFPS, unsigned nBudgetMicros)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetRate (nFPS, nBudgetMicros);
}

// (none of these does anything if the console does not run)
int md_screen_layout (const md_pane_spec *pSpecs, unsigned nCount)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->SetLayout (pSpecs, nCount) : 0;
}

void md_screen_palette (unsigned nIndex, uint32_t nRGB)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetPalette (nIndex, nRGB);
}

void md_screen_log_colours (const uint16_t *pAttrs, unsigned nCount)
{
	if (s_pScreenConsole != 0 && pAttrs != 0) s_pScreenConsole->SetLogColours (pAttrs, nCount);
}

void md_screen_reset (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Reset ();
}

void md_screen_freeze (unsigned nMillis)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Freeze (nMillis);
}

void md_screen_blank (int bBlank)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Blank (bBlank != 0);
}

int md_screen_fade (unsigned nFadeMillis, unsigned nHoldMillis, unsigned nEaseMilli, unsigned nWhiteMillis)
{
	bool bFaded =    s_pScreenConsole != 0
		      && s_pScreenConsole->FadeIn (nFadeMillis, nHoldMillis, nEaseMilli, nWhiteMillis);
	CLuaEngine::Get ()->KickWatchdog ();	// (up to 30 s in C, timed on its own)
	return bFaded ? 1 : 0;
}

void md_pane_put (unsigned nPane, unsigned nCol, unsigned nRow, const char *pChars,
		  unsigned nLength, const uint16_t *pAttrs, unsigned nAttr)
{
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->Put (nPane, nCol, nRow, pChars, nLength, pAttrs, nAttr);
	}
}

unsigned md_pane_read (unsigned nPane, unsigned nCol, unsigned nRow, char *pChars,
		       uint16_t *pAttrs, unsigned nLength)
{
	return s_pScreenConsole != 0
	       ? s_pScreenConsole->ReadCells (nPane, nCol, nRow, pChars, pAttrs, nLength) : 0;
}

int md_pane_print (unsigned nPane, const char *pText, unsigned nAttr, uint32_t nKey)
{
	return s_pScreenConsole != 0 && pText != 0
	       && s_pScreenConsole->Print (nPane, pText, nAttr, nKey) ? 1 : 0;
}

void md_pane_clear (unsigned nPane, unsigned nAttr)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->ClearPane (nPane, nAttr);
}

int md_pane_scroll (unsigned nPane, int nRows)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->ScrollBack (nPane, nRows) : 0;
}

uint32_t md_test_screen_hash (void)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->Hash () : 0;
}

void md_test_screen_boot (int bOn)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->SetBooting (bOn != 0);
}

void md_test_screen_hold (int bHold)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Hold (bHold != 0);
}

void md_test_screen_line (unsigned nSeverity, const char *pTime, const char *pSource, const char *pText)
{
	if (s_pScreenConsole != 0)
	{
		s_pScreenConsole->InjectLine (nSeverity, pTime, pSource, pText);	// (NULL: "")
	}
}

void md_test_screen_clear (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Clear ();
}

unsigned md_test_screen_run (unsigned nMillis, unsigned nStallMillis)
{
	if (s_pScreenConsole == 0 || nMillis > 10000 || nStallMillis > 10000) return 0;
	unsigned nStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nStart < nStallMillis * 1000)
	{
		// a stall: no Update
	}
	md_screen_info Before, After;
	s_pScreenConsole->GetStats (&Before, false);
	nStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nStart < nMillis * 1000)
	{
		s_pScreenConsole->Update ();
	}
	s_pScreenConsole->GetStats (&After, false);
	return After.frames - Before.frames;
}

void md_test_screen_panic (void)
{
	if (s_pScreenConsole != 0) s_pScreenConsole->Panic ();
}

uint32_t md_test_screen_pixels (void)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->PixelHash () : 0;
}

unsigned md_test_screen_verify (int bScreen)
{
	return s_pScreenConsole != 0 ? s_pScreenConsole->Verify (bScreen != 0) : 0;
}

// Recording (core/recording.h): the frames for some seconds at the
// output's rate
static size_t RecordFrames (double fSeconds)
{
	if (!(fSeconds > 0.0))			// (NaN too)
	{
		return 0;
	}
	double fFrames = fSeconds * s_pSynth->GetSampleRate ();
	return fFrames > 4e9 ? (size_t) 4e9 : (size_t) fFrames;
}

double md_record_alloc (double fSeconds, unsigned nReserveMB)
{
	size_t nFrames = s_pSynth->GetRecording ()->Allocate (s_pSynth->GetOutChannels (),
							      RecordFrames (fSeconds),
							      (size_t) nReserveMB << 20);
	return (double) nFrames / s_pSynth->GetSampleRate ();
}

int md_record_configure (int bLoop, double fSeconds)
{
	if (s_pSynth->GetRecording ()->IsSaving ())	// (the save reads the buffer)
	{
		return 0;
	}
	return s_pSynth->GetRecording ()->GetRecorder ()->Configure (!!bLoop, RecordFrames (fSeconds)) ? 1 : 0;
}

static unsigned RecordMicros (void)
{
	return CTimer::GetClockTicks ();
}

int md_record_dry (int bDry)
{
	return s_pSynth->SetRecordDry (bDry != 0) ? 1 : 0;
}

int md_record_start (void)
{
	if (s_pSynth->GetRecording ()->IsSaving ())
	{
		return 0;
	}
	return s_pSynth->GetRecording ()->GetRecorder ()->Start () ? 1 : 0;
}

void md_record_stop (void)
{
	s_pSynth->GetRecording ()->GetRecorder ()->Stop (true, 50000, RecordMicros);
}

void md_record_clear (void)
{
	if (!s_pSynth->GetRecording ()->IsSaving ())
	{
		s_pSynth->GetRecording ()->GetRecorder ()->Clear (true, 50000, RecordMicros);
	}
}

void md_record_status (md_record_info *pInfo)
{
	if (pInfo == 0)
	{
		return;
	}
	CRecording *pRec = s_pSynth->GetRecording ();
	CRecorder *pR = pRec->GetRecorder ();
	pInfo->state = pR->GetState ();
	pInfo->loop = pR->IsLoop ();
	pInfo->channels = pR->GetChannels () != 0 ? pR->GetChannels () : s_pSynth->GetOutChannels ();
	pInfo->rate = s_pSynth->GetSampleRate ();
	pInfo->capacity = (double) pR->GetCapacity ();
	pInfo->limit = (double) pR->GetLimit ();
	pInfo->frames = (double) pR->GetFrames ();
	pInfo->total = (double) pR->GetTotalFrames ();
	pInfo->clips = pR->GetClips ();
	pInfo->peak = pR->GetPeak ();
	pInfo->save = pRec->GetSave ();
	pInfo->save_error = pRec->GetSaveError ();
	pInfo->save_done = (double) pRec->GetSaveDone ();
	pInfo->save_total = (double) pRec->GetSaveTotal ();
	pInfo->save_reserved = (double) pRec->GetSaveReserved ();
	pInfo->save_clips = pRec->GetSaveClips ();
	pInfo->save_runs = pRec->GetSaveRuns ();
	pInfo->save_us = pRec->GetSaveMicros ();
	pInfo->held_start = pR->GetState () != CRecorder::StateRecording
			    ? (double) pR->GetHeldStart () : 0.0;
	pInfo->clock = (double) pR->GetClock ();
}

double md_record_clock_at (uint32_t nMicros)
{
	return s_pSynth->GetRecording ()->GetRecorder ()->ClockAt (nMicros, s_pSynth->GetSampleRate ());
}

// The engine's event hook while the log is set up: each event at its frame
// (now, plus its delay: a note midi.play delayed sounds that much later)
static void RecordEventHook (void *pParam, unsigned nKind, unsigned nTG, unsigned nA, int nB,
			     unsigned nDelayUs)
{
	CRecording *pRec = (CRecording *) pParam;
	CEventLog *pLog = pRec->GetEventLog ();
	if (!pLog->IsOn ())
	{
		return;
	}
	unsigned nRate = s_pSynth->GetSampleRate ();
	double fFrame =   pRec->GetRecorder ()->ClockAt (CTimer::GetClockTicks (), nRate)
			+ (double) nDelayUs * nRate / 1000000.0;
	EnterCritical ();		// (the panics, from an interrupt, add too)
	pLog->Add (fFrame, nKind, nTG, nA, nB);
	LeaveCritical ();
}

static_assert (sizeof (md_tg_logged) == sizeof (TLoggedEvent), "md_tg_logged is not TLoggedEvent");
static_assert (offsetof (md_tg_logged, b) == offsetof (TLoggedEvent, nB), "md_tg_logged is not TLoggedEvent");

int md_record_tg_log (int nMode, unsigned nEvents)
{
	CRecording *pRec = s_pSynth->GetRecording ();
	CEventLog *pLog = pRec->GetEventLog ();
	if (nMode == 0)
	{
		pLog->Pause ();
		return 1;
	}
	if (pLog->GetCapacity () < nEvents && !pLog->SetCapacity (nEvents))
	{
		return 0;
	}
	s_pEngine->SetEventHook (RecordEventHook, pRec);
	EnterCritical ();
	pLog->Start ();
	LeaveCritical ();
	return pLog->IsOn () ? 1 : 0;
}

unsigned md_record_tg_log_count (void)
{
	return (unsigned) s_pSynth->GetRecording ()->GetEventLog ()->GetCount ();
}

unsigned md_record_tg_log_read (md_tg_logged *pOut, unsigned nMax)
{
	CEventLog *pLog = s_pSynth->GetRecording ()->GetEventLog ();
	if (pOut == 0 || pLog->IsOn ())
	{
		return 0;
	}
	return (unsigned) pLog->Read ((TLoggedEvent *) pOut, nMax);
}

int md_record_save (const char *pPath, int b16)
{
	if (pPath == 0)
	{
		return CRecording::ErrorFormat;
	}
	return s_pSynth->RecordSave (pPath, b16 ? CWavSave::FormatPCM16 : CWavSave::FormatFloat32);
}

int md_record_save_bwf (const char *pPath, int b16, const char *pDescription,
			const char *pReference, const char *pDate, const char *pTime)
{
	if (pPath == 0)
	{
		return CRecording::ErrorFormat;
	}
	static CWavSave::TBroadcast Broadcast;		// (the main loop's alone)
	memset (&Broadcast, 0, sizeof Broadcast);
	strncpy (Broadcast.Description, pDescription ? pDescription : "", sizeof Broadcast.Description - 1);
	strncpy (Broadcast.Originator, "MiniDexed", sizeof Broadcast.Originator - 1);
	strncpy (Broadcast.OriginatorReference, pReference ? pReference : "", sizeof Broadcast.OriginatorReference - 1);
	strncpy (Broadcast.Date, pDate ? pDate : "", sizeof Broadcast.Date - 1);
	strncpy (Broadcast.Time, pTime ? pTime : "", sizeof Broadcast.Time - 1);
	return s_pSynth->RecordSave (pPath, b16 ? CWavSave::FormatPCM16 : CWavSave::FormatFloat32, &Broadcast);
}

void md_record_abort (void)
{
	s_pSynth->GetRecording ()->RequestAbort ();
}

void md_record_abort_on_panic (int bAbort)
{
	s_pSynth->SetRecordAbortOnPanic (!!bAbort);
}

int md_test_record_slice (void)
{
	s_pSynth->RecordSlice ();
	return s_pSynth->GetRecording ()->IsSaving () ? 1 : 0;
}
