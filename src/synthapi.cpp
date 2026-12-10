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
// The synthesizer part of the Lua API (see luaapi.h). For now these call
// the existing CMiniDexed methods, so Lua and the C++ code paths produce the
// same "trace: synth" lines. Invalid arguments are ignored.
//
#include "luaapi.h"
#include "minidexed.h"
#include "mididevice.h"
#include "userinterface.h"
#include "luaengine.h"
#include <string.h>
#include <math.h>
#include <circle/synchronize.h>
#include <circle/gpiopin.h>
#include <circle/startup.h>
#include <assert.h>

static CMiniDexed *s_pSynth = 0;

void CLuaAPI::SetSynthesizer (CMiniDexed *pSynthesizer)
{
	s_pSynth = pSynthesizer;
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

// Any TG, also inactive ones: their methods trace the call, then ignore it
// (as LoadPerformanceParameters calls them for every TG)
static inline bool AnyTG (unsigned nTG)
{
	return s_pSynth != 0 && nTG < CConfig::AllToneGenerators;
}

// Passes a MIDI message to a MIDI device's handler, as if the device had
// received it. Returns 0 if there is no device with that name.
int md_midi_inject (const char *pDevice, const uint8_t *pMessage,
		    unsigned nLength, unsigned nCable)
{
	return CMIDIDevice::InjectMessage (pDevice, pMessage, nLength, nCable) ? 1 : 0;
}

// Passes raw input (MIDI bytes, a key report) to a device, as if its
// transport had received it. Returns 0 if there is no such device or it
// has no raw input.
int md_midi_inject_raw (const char *pDevice, const uint8_t *pData, unsigned nLength)
{
	return CMIDIDevice::InjectRaw (pDevice, pData, nLength) ? 1 : 0;
}

// Passes a transport packet (USB MIDI: the bytes of one packet) on a cable
// to a device, for tests. Returns 0 if there is no such device or it has no
// packets.
int md_midi_inject_packet (const char *pDevice, const uint8_t *pData, unsigned nLength,
			   unsigned nCable)
{
	return CMIDIDevice::InjectPacket (pDevice, pData, nLength, nCable) ? 1 : 0;
}

// Lua failed on this message (bRaw: raw input) from a device: the C++
// fallback plays it (raw input: C++ parses it). 0 if there is no device.
int md_midi_fallback (const char *pDevice, const uint8_t *pData, unsigned nLength, int bRaw)
{
	return CMIDIDevice::Fallback (pDevice, pData, nLength, bRaw != 0) ? 1 : 0;
}

// Sends a MIDI message out of a device. Returns 0 if there is no device
// with that name.
int md_midi_send (const char *pDevice, const uint8_t *pMessage,
		  unsigned nLength, unsigned nCable)
{
	return CMIDIDevice::SendTo (pDevice, pMessage, nLength, nCable) ? 1 : 0;
}

// Notes are played with IRQs off: Lua calls these from the main loop, and
// the C++ fallback (CMIDIDevice::HandleFallback, from a MIDI IRQ when the
// queue is full) may play the same TG meanwhile.
void md_keydown (unsigned nTG, int nNote, unsigned nVelocity)
{
	if (!ValidTG (nTG)) return;
	EnterCritical ();
	s_pSynth->keydown ((int16_t) nNote, (uint8_t) nVelocity, nTG);
	LeaveCritical ();
}

void md_keyup (unsigned nTG, int nNote)
{
	if (!ValidTG (nTG)) return;
	EnterCritical ();
	s_pSynth->keyup ((int16_t) nNote, nTG);
	LeaveCritical ();
}

void md_sustain (unsigned nTG, int bOn)
{
	if (ValidTG (nTG)) s_pSynth->setSustain (!!bOn, nTG);
}

void md_sostenuto (unsigned nTG, int bOn)
{
	if (ValidTG (nTG)) s_pSynth->setSostenuto (!!bOn, nTG);
}

void md_hold (unsigned nTG, int bOn)
{
	if (ValidTG (nTG)) s_pSynth->setHoldMode (!!bOn, nTG);
}

void md_panic (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->panic ((uint8_t) nValue, nTG);
}

void md_notes_off (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->notesOff ((uint8_t) nValue, nTG);
}

void md_pitchbend (unsigned nTG, int nValue)
{
	if (ValidTG (nTG)) s_pSynth->setPitchbend ((int16_t) nValue, nTG);
}

void md_modwheel (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->setModWheel ((uint8_t) nValue, nTG);
}

void md_breath (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->setBreathController ((uint8_t) nValue, nTG);
}

void md_foot (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->setFootController ((uint8_t) nValue, nTG);
}

void md_aftertouch (unsigned nTG, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->setAftertouch ((uint8_t) nValue, nTG);
}

// nParameter: CMiniDexed::TTGParameter
void md_tg_set (unsigned nTG, unsigned nParameter, int nValue)
{
	if (ValidTG (nTG) && nParameter < CMiniDexed::TGParameterUnknown)
	{
		s_pSynth->SetTGParameter ((CMiniDexed::TTGParameter) nParameter, nValue, nTG);
	}
}

// nParameter: CMiniDexed::TParameter
void md_global_set (unsigned nParameter, int nValue)
{
	if (s_pSynth != 0 && nParameter < CMiniDexed::ParameterUnknown)
	{
		s_pSynth->SetParameter ((CMiniDexed::TParameter) nParameter, nValue);
	}
}

void md_master_volume (float fVolume)
{
	if (s_pSynth != 0) s_pSynth->setMasterVolume (fVolume);
}

void md_controllers_refresh (unsigned nTG)
{
	if (ValidTG (nTG)) s_pSynth->ControllersRefresh (nTG);
}

// The TG setters of LUAAPI_TG_SETTER_LIST. The methods themselves ignore
// inactive TGs (after their trace line, as for the C++ MIDI handler).
#define TG_SETTER(X, name, method, type)				\
	void name (unsigned nTG, int nValue)				\
	{								\
		if (s_pSynth != 0 && nTG < CConfig::AllToneGenerators)	\
		{							\
			s_pSynth->method ((type) nValue, nTG);		\
		}							\
	}
LUAAPI_TG_SETTER_LIST (TG_SETTER, _)
#undef TG_SETTER

void md_op_mask (unsigned nTG, unsigned nMask)
{
	if (ValidTG (nTG)) s_pSynth->setOPMask ((uint8_t) nMask, nTG);
}

int md_sysex_check (unsigned nTG, const uint8_t *pMessage, unsigned nLength)
{
	if (!ValidTG (nTG) || nLength > 0xFFFF) return 0;
	return s_pSynth->checkSystemExclusive (pMessage, (uint16_t) nLength, nTG);
}

// pMessage: a single voice dump (F0 43 0n 00 01 1B, 155 bytes, ...)
void md_voice_load (unsigned nTG, const uint8_t *pMessage)
{
	if (ValidTG (nTG)) s_pSynth->loadVoiceParameters (pMessage, nTG);
}

// As the C++ MIDI handler calls it: setVoiceDataElement (data, number),
// with data the parameter offset and number its value
void md_voice_data (unsigned nTG, unsigned nOffset, unsigned nValue)
{
	if (ValidTG (nTG)) s_pSynth->setVoiceDataElement ((uint8_t) nOffset, (uint8_t) nValue, nTG);
}

void md_voice_dump (unsigned nTG, uint8_t *pBuffer)
{
	if (s_pSynth != 0 && nTG < CConfig::AllToneGenerators)
	{
		s_pSynth->getSysExVoiceDump (pBuffer, nTG);
	}
}

// User interface

static const unsigned MaxGPIOPins = 54;
static CGPIOPin *s_pGPIOPins[MaxGPIOPins];

// Reads a GPIO pin as an input with pull-up (set up on the first read).
// Returns 0 or 1, or -1 for an invalid pin.
int md_gpio_read (unsigned nPin)
{
	if (nPin >= MaxGPIOPins)
	{
		return -1;
	}

	if (s_pGPIOPins[nPin] == 0)
	{
		s_pGPIOPins[nPin] = new CGPIOPin (nPin, GPIOModeInputPullUp);
	}

	return s_pGPIOPins[nPin]->Read () ? 1 : 0;
}

void md_reboot (void)
{
	reboot ();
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

int md_safe_mode (void)
{
	return CLuaEngine::Get ()->IsSafe () ? 1 : 0;
}

// The menus (lua/menu.lua): the voice parameters

// Copies a string into a Lua buffer; returns its full length
static unsigned CopyString (const std::string &String, char *pBuffer, unsigned nSize)
{
	if (nSize > 0)
	{
		size_t nCopy = String.length () < nSize - 1 ? String.length () : nSize - 1;
		memcpy (pBuffer, String.c_str (), nCopy);
		pBuffer[nCopy] = 0;
	}

	return String.length ();
}

int md_curve_start (unsigned nSlot, unsigned nTarget, unsigned nTG, unsigned nInterp,
		    int bLoop, unsigned nPoints, const float *pTimes, const float *pValues)
{
	return s_pSynth != 0 && s_pSynth->GetCurves ()->Start (nSlot, nTarget, nTG, nInterp,
							       bLoop != 0, nPoints, pTimes, pValues);
}

int md_curve_stop (unsigned nSlot, int bRestore)
{
	unsigned nTarget, nTG;
	if (s_pSynth == 0 || !s_pSynth->GetCurves ()->Stop (nSlot, &nTarget, &nTG))
	{
		return 0;
	}
	if (bRestore)
	{
		s_pSynth->RestoreCurveTarget (nTarget, nTG);
	}

	return 1;
}

int md_curve_state (unsigned nSlot, float *pValue, float *pTime)
{
	return s_pSynth != 0 ? s_pSynth->GetCurves ()->GetState (nSlot, pValue, pTime) : 0;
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

float md_curve_target (unsigned nTarget, unsigned nTG, int bApplied)
{
	return s_pSynth != 0 ? s_pSynth->GetCurveTarget (nTarget, nTG, bApplied != 0) : NAN;
}

static CUserInterface *s_pUI = 0;

void CLuaAPI::SetUserInterface (CUserInterface *pUI)
{
	s_pUI = pUI;
}

void md_lcd_write (const char *pData, size_t nLength)
{
	if (s_pUI != 0)
	{
		s_pUI->LCDWrite (pData, nLength);
	}
}

unsigned md_lcd_writes (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDWrites () : 0;
}

unsigned md_lcd_queued (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDQueued () : 0;
}

unsigned md_lcd_chunk (unsigned nBytes)
{
	return s_pUI != 0 ? s_pUI->SetLCDChunk (nBytes) : 0;
}

unsigned md_menu_pending (void)
{
	return s_pSynth != 0 ? s_pSynth->GetUserInterface ()->GetMenuPending () : 0;
}

// nOP: 0..5, or 6 (CMiniDexed::NoOP) for a voice parameter; nOffset: a
// DexedVoiceOPParameters or DexedVoiceParameters value, or DEXED_OP_ENABLE
int md_voice_param_get (unsigned nTG, unsigned nOP, unsigned nOffset)
{
	if (!ValidTG (nTG) || nOP > CMiniDexed::NoOP || nOffset > 21)
	{
		return 0;
	}

	return s_pSynth->GetVoiceParameter (nOffset, nOP, nTG);
}

void md_voice_param_set (unsigned nTG, unsigned nOP, unsigned nOffset, unsigned nValue)
{
	if (ValidTG (nTG) && nOP <= CMiniDexed::NoOP && nOffset <= 21)
	{
		s_pSynth->SetVoiceParameter (nOffset, nValue, nOP, nTG);
	}
}

unsigned md_voice_name (unsigned nTG, char *pBuffer, unsigned nSize)
{
	return ValidTG (nTG) ? CopyString (s_pSynth->GetVoiceName (nTG), pBuffer, nSize)
			     : CopyString ("", pBuffer, nSize);
}

void md_voice_name_set (unsigned nTG, const char *pName)
{
	if (ValidTG (nTG)) s_pSynth->SetVoiceName (pName, nTG);
}

void md_tg_controller (unsigned nTG, unsigned nKind, unsigned nRange, unsigned nAssign,
		       unsigned nMode)
{
	if (s_pSynth != 0) s_pSynth->SetTGController (nTG, nKind, nRange, nAssign, nMode);
}

// Tests: the engine's own state of a TG, or of the effects (nTG < 0)
void md_test_engine (int nTG, char *pDump, unsigned nSize)
{
	if (s_pSynth != 0) s_pSynth->DumpEngine (nTG, pDump, nSize);
	else if (nSize > 0) pDump[0] = '\0';
}

unsigned md_master_volume_get (void)
{
	return s_pSynth != 0 ? s_pSynth->GetMasterVolume127 () : 0;
}

void md_master_volume_change (int nDelta)
{
	if (s_pSynth != 0) s_pSynth->ChangeMasterVolume (nDelta);
}

// Test only: an encoder event (CKY040::TEvent), as if the encoder sent it
void md_test_encoder (unsigned nEvent, unsigned nHoldSeconds)
{
	if (s_pSynth != 0) s_pSynth->GetUserInterface ()->InjectEncoderEvent (nEvent, nHoldSeconds);
}

// Performances in Lua (lua/performance.lua)

void md_note_limits (unsigned nTG, unsigned nLow, unsigned nHigh, int nShift)
{
	if (AnyTG (nTG)) s_pSynth->SetNoteLimits (nLow, nHigh, nShift, nTG);
}

void md_perf_voice_load (unsigned nTG, const uint8_t *pVoice)
{
	if (AnyTG (nTG)) s_pSynth->LoadPerformanceVoice (pVoice, nTG);
}

void md_tg_voice (unsigned nTG, uint8_t *pVoice)
{
	if (ValidTG (nTG)) s_pSynth->GetTGVoice (nTG, pVoice);
}

void md_parameter_changed (void)
{
	if (s_pSynth != 0) s_pSynth->GetUserInterface ()->ParameterChanged ();
}

void md_display_changed (void)
{
	if (s_pSynth != 0) s_pSynth->GetUserInterface ()->DisplayChanged ();
}

// ---------------------------------------------------------------------------
// Network bring-up (phase I): the steps, for lua/net.lua. Only multi-core
// builds have the network.

#ifdef ARM_ALLOW_MULTI_CORE

int md_net_start (const char *pType, const char *pHostname, uint32_t nIP, uint32_t nMask,
		  uint32_t nGateway, uint32_t nDNS, const char *pFirmwarePath,
		  const char *pWPAConfig)
{
	return s_pSynth != 0 && s_pSynth->NetStart (pType, pHostname, nIP, nMask, nGateway, nDNS,
						    pFirmwarePath, pWPAConfig) ? 1 : 0;
}

int md_net_running (void)
{
	return s_pSynth != 0 && s_pSynth->NetRunning () ? 1 : 0;
}

unsigned md_net_state (void)
{
	return s_pSynth != 0 ? s_pSynth->NetState () : 0;
}

uint32_t md_net_ip (void)
{
	return s_pSynth != 0 ? s_pSynth->NetIPAddress () : 0;
}

void md_net_udpmidi (void)
{
	if (s_pSynth != 0) s_pSynth->NetStartUDPMIDI ();
}

int md_net_ftp (const char *pUser, const char *pPassword)
{
	return s_pSynth != 0 && s_pSynth->NetStartFTP (pUser, pPassword) ? 1 : 0;
}

int md_net_publish (const char *pName, const char *pType, unsigned nPort, const char *pText)
{
	return s_pSynth != 0 && s_pSynth->NetPublish (pName, pType, nPort, pText) ? 1 : 0;
}

void md_net_unpublish (const char *pName)
{
	if (s_pSynth != 0) s_pSynth->NetUnpublish (pName);
}

void md_net_syslog (uint32_t nServer, unsigned nPort)
{
	if (s_pSynth != 0) s_pSynth->NetStartSyslog (nServer, nPort);
}

void md_net_ready (int bInit, int bReady)
{
	if (s_pSynth != 0) s_pSynth->NetSetReady (bInit != 0, bReady != 0);
}

void md_net_test_link (int nState)
{
	if (s_pSynth != 0) s_pSynth->NetTestLink (nState);
}

#else

int md_net_start (const char *, const char *, uint32_t, uint32_t, uint32_t, uint32_t,
		  const char *, const char *)		{ return -1; }
int md_net_running (void)				{ return 0; }
uint32_t md_net_ip (void)				{ return 0; }
unsigned md_net_state (void)				{ return 0; }
void md_net_udpmidi (void)				{ }
int md_net_ftp (const char *, const char *)		{ return 0; }
int md_net_publish (const char *, const char *, unsigned, const char *) { return 0; }
void md_net_unpublish (const char *)			{ }
void md_net_syslog (uint32_t, unsigned)			{ }
void md_net_ready (int, int)				{ }
void md_net_test_link (int)				{ }

#endif
