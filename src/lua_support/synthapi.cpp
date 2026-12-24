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
// CMiniDexed and its CSynthEngine (sysapi.cpp, netapi.cpp, screenapi.cpp and
// recordapi.cpp have the rest). Invalid arguments are ignored.
//
#include "luaapi.h"
#include "minidexed.h"
#include "fm_op_kernel.h"
#include "fm_core.h"
#include "mididevice.h"
#include "midiparser.h"
#include "effect_param.h"
#include "encoder.h"
#include "gamepad.h"
#include <string.h>
#include <math.h>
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

CMiniDexed *CLuaAPI::GetSynthesizer (void)	{ return s_pSynth; }

unsigned CLuaAPI::GetTGEventsDropped (void)
{
	return s_pEngine != 0 ? s_pEngine->GetEventsDropped () : 0;
}

volatile bool &CLuaAPI::TGEndLost (void)
{
	return CDexedAdapter::EndLost ();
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

int md_midi_release (const char *pDevice)
{
	if (pDevice == 0) return 0;
	return CMIDIDevice::ReleaseDevice (pDevice) ? 1 : 0;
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
		{"FXFlagLog", TEffectParameter::FlagLog},
		{"CurveMaxPoints", CCurves::MaxPoints},
		{"BlockFrames", _N_},		// (Synth_Dexed's: a TG renders whole blocks)
		{"MaxPads", CGamePad::MaxPads},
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

void md_tg_keys (const int16_t *pKeys, unsigned nCount, unsigned nDelayUs)
{
	if (pKeys != 0 && s_pEngine != 0) s_pEngine->KeysTogether (pKeys, nCount, nDelayUs);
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

unsigned md_fx_not_finite (void)
{
	return s_pSynth != 0 ? s_pEngine->GetEffects ()->GetNotFinite () + s_pEngine->GetNotFinite () : 0;
}

void md_fade_set (float fTarget, float fMs)
{
	if (s_pSynth != 0 && fTarget >= 0.0f) s_pEngine->SetFade (fTarget, fMs);	// (not a NaN)
}

float md_fade_get (void)
{
	return s_pSynth != 0 ? s_pEngine->GetFade () : 1.0f;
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

void md_mute_set (int bOn)
{
	if (s_pSynth != 0) s_pEngine->SetMute (bOn != 0);
}

int md_mute_get (void)
{
	return s_pSynth != 0 && s_pEngine->IsMuted () ? 1 : 0;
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

int md_test_tg_note_logfreq (unsigned nTG, unsigned nNote)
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

int md_audio_failed (void)
{
	return s_pSynth != 0 && s_pSynth->HasSoundFailed () ? 1 : 0;
}

int md_audio_dac (void)
{
	return s_pSynth != 0 ? s_pSynth->GetDAC () : -1;
}

void md_test_audio_chunk_parts (unsigned *pMicros)
{
	if (pMicros == 0) return;
	for (unsigned i = 0; i < CMiniDexed::ChunkParts; i++) pMicros[i] = 0;
	if (s_pSynth != 0) s_pSynth->GetChunkParts (pMicros);
}

void md_voices_set (unsigned nVoices)
{
	if (s_pSynth != 0) s_pEngine->SetVoices (nVoices);
}

unsigned md_voices_get (void)
{
	return s_pSynth != 0 ? s_pEngine->SetVoices (0) : 0;	// (0: only reads it)
}

unsigned md_tg_voices (unsigned nTG)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	return s_pSynth != 0 ? s_pEngine->GetVoices (nTG) : 0;
}

unsigned md_tg_voice_count (unsigned nTG, unsigned *pDown, unsigned *pPedals)
{
	nTG--;			// Lua counts TGs from 1 (0 becomes no TG)
	unsigned nDown = 0, nPedals = 0;
	unsigned nSounding = s_pSynth != 0 ? s_pEngine->GetVoiceCount (nTG, nDown, nPedals) : 0;
	if (pDown != 0) *pDown = nDown;
	if (pPedals != 0) *pPedals = nPedals;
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
