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

// Sends a MIDI message out of a device. Returns 0 if there is no device
// with that name.
int md_midi_send (const char *pDevice, const uint8_t *pMessage,
		  unsigned nLength, unsigned nCable)
{
	return CMIDIDevice::SendTo (pDevice, pMessage, nLength, nCable) ? 1 : 0;
}

unsigned md_midi_prev_channel (unsigned nTG)
{
	return CMIDIDevice::GetPreviousChannel (nTG);
}

void md_ui_midi (unsigned nChannel, unsigned nType, unsigned nData1, unsigned nData2)
{
	if (s_pSynth != 0)
	{
		s_pSynth->GetUserInterface ()->UIMIDICmdHandler (nChannel, nType, nData1, nData2);
	}
}

// Notes are played with IRQs off: Lua calls these from the main loop, and a
// MIDI IRQ that C++ still handles may play the same TG meanwhile.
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

void md_program (unsigned nTG, unsigned nProgram)
{
	if (ValidTG (nTG)) s_pSynth->ProgramChange (nProgram, nTG);
}

void md_bank_msb (unsigned nTG, unsigned nBank)
{
	if (ValidTG (nTG)) s_pSynth->BankSelectMSB (nBank, nTG);
}

void md_bank_lsb (unsigned nTG, unsigned nBank)
{
	if (ValidTG (nTG)) s_pSynth->BankSelectLSB (nBank, nTG);
}

// nParameter: CMiniDexed::TTGParameter
void md_tg_set (unsigned nTG, unsigned nParameter, int nValue)
{
	if (ValidTG (nTG) && nParameter < CMiniDexed::TGParameterUnknown)
	{
		s_pSynth->SetTGParameter ((CMiniDexed::TTGParameter) nParameter, nValue, nTG);
	}
}

int md_tg_get (unsigned nTG, unsigned nParameter)
{
	if (ValidTG (nTG) && nParameter < CMiniDexed::TGParameterUnknown)
	{
		return s_pSynth->GetTGParameter ((CMiniDexed::TTGParameter) nParameter, nTG);
	}

	return 0;
}

// nParameter: CMiniDexed::TParameter
void md_global_set (unsigned nParameter, int nValue)
{
	if (s_pSynth != 0 && nParameter < CMiniDexed::ParameterUnknown)
	{
		s_pSynth->SetParameter ((CMiniDexed::TParameter) nParameter, nValue);
	}
}

int md_global_get (unsigned nParameter)
{
	if (s_pSynth != 0 && nParameter < CMiniDexed::ParameterUnknown)
	{
		return s_pSynth->GetParameter ((CMiniDexed::TParameter) nParameter);
	}

	return 0;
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

void md_perf_bank_msb (unsigned nValue)
{
	if (s_pSynth != 0) s_pSynth->BankSelectMSBPerformance (nValue);
}

void md_perf_bank_lsb (unsigned nValue)
{
	if (s_pSynth != 0) s_pSynth->BankSelectLSBPerformance (nValue);
}

void md_perf_program (unsigned nValue)
{
	if (s_pSynth != 0) s_pSynth->ProgramChangePerformance (nValue);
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

void md_menu_event (unsigned nEvent)
{
	if (s_pSynth != 0) s_pSynth->GetUserInterface ()->MenuEvent (nEvent);
}

void md_reboot (void)
{
	reboot ();
}

// Test only: an encoder event (CKY040::TEvent), as if the encoder sent it
void md_test_encoder (unsigned nEvent, unsigned nHoldSeconds)
{
	if (s_pSynth != 0) s_pSynth->GetUserInterface ()->InjectEncoderEvent (nEvent, nHoldSeconds);
}

// Performances. These ask the synthesizer to load or save; it does so in
// its next CMiniDexed::Process (main loop).
void md_perf_select (unsigned nID)
{
	if (s_pSynth != 0) s_pSynth->SetNewPerformance (nID);
}

void md_perf_bank_select (unsigned nBank)
{
	if (s_pSynth != 0) s_pSynth->SetNewPerformanceBank (nBank);
}

// Saves the current performance to its file. Returns 0 if there is no
// performance folder.
int md_perf_save (void)
{
	return s_pSynth != 0 && s_pSynth->SavePerformance (false) ? 1 : 0;
}
