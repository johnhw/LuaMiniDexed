//
// mididevice.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Original author of this class:
//	R. Stange <rsta2@o2online.de>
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

#include <circle/logger.h>
#include "mididevice.h"
#include "minidexed.h"
#include "config.h"
#include <stdio.h>
#include <string.h>
#include <circle/synchronize.h>
#include <assert.h>
#include "midi.h"
#include "luaapi.h"
#include "luaengine.h"
#include "trace.h"
#include "gpio.h"

LOGMODULE ("mididevice");

#define MIDI_SYSTEM_EXCLUSIVE_BEGIN	0xF0
#define MIDI_SYSTEM_EXCLUSIVE_END	0xF7
#define MIDI_TIMING_CLOCK	0xF8
#define MIDI_ACTIVE_SENSING	0xFE

CMIDIDevice::TDeviceMap CMIDIDevice::s_DeviceMap;
char CMIDIDevice::s_ThruFrom[ThruRoutes][ThruNameSize];
char CMIDIDevice::s_ThruTo[ThruRoutes][ThruNameSize];

// The handlers read the routes as messages arrive (USB: in the IRQ), so
// they are changed with the IRQs off
void CMIDIDevice::SetThru (unsigned nRoute, const char *pFrom, const char *pTo)
{
	if (nRoute >= ThruRoutes)
	{
		return;
	}

	EnterCritical (IRQ_LEVEL);
	strncpy (s_ThruFrom[nRoute], pFrom ? pFrom : "", ThruNameSize - 1);
	s_ThruFrom[nRoute][ThruNameSize - 1] = '\0';
	strncpy (s_ThruTo[nRoute], pTo ? pTo : "", ThruNameSize - 1);
	s_ThruTo[nRoute][ThruNameSize - 1] = '\0';
	LeaveCritical ();
}

CMIDIDevice::CMIDIDevice (CMiniDexed *pSynthesizer, CConfig *pConfig)
:	m_pSynthesizer (pSynthesizer),
	m_pConfig (pConfig),
	m_nEventDevice (0)
{
	for (unsigned nTG = 0; nTG < CConfig::AllToneGenerators; nTG++)
	{
		m_ChannelMap[nTG] = Disabled;
	}
}

CMIDIDevice::~CMIDIDevice (void)
{
	m_pSynthesizer = 0;
}

void CMIDIDevice::SetChannel (u8 ucChannel, unsigned nTG)
{
	assert (nTG < CConfig::AllToneGenerators);
	m_ChannelMap[nTG] = ucChannel;
}

u8 CMIDIDevice::GetChannel (unsigned nTG) const
{
	assert (nTG < CConfig::AllToneGenerators);
	return m_ChannelMap[nTG];
}

void CMIDIDevice::MIDIMessageHandler (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	// The packet contents are just normal MIDI data - see
	// https://www.midi.org/specifications/item/table-1-summary-of-midi-message

	if (g_nTraceMask & TraceMIDI)
	{
		char Hex[100];
		TraceHex (pMessage, nLength, Hex, sizeof Hex);
		TraceWrite (TraceMIDI, "%s %u %s", m_DeviceName.c_str (), nCable, Hex);
	}

	// The MIDI LED: not for the clock or active sensing
	if (!(nLength == 1 && (pMessage[0] == MIDI_TIMING_CLOCK || pMessage[0] == MIDI_ACTIVE_SENSING)))
	{
		CMIDILED::Trigger ();
	}

	// Handle MIDI Thru
	bool canThru = TRUE;
	if (nLength == 1)
	{
		if ((pMessage[0] == MIDI_TIMING_CLOCK) && m_pConfig->GetMIDIThruIgnoreClock())
		{
			canThru = FALSE;
		}
		if ((pMessage[0] == MIDI_ACTIVE_SENSING) && m_pConfig->GetMIDIThruIgnoreActiveSensing())
		{
			canThru = FALSE;
		}
	}

	if (canThru)
	{
		for (unsigned i = 0; i < ThruRoutes; i++)
		{
			if (s_ThruFrom[i][0] != '\0' && m_DeviceName.compare (s_ThruFrom[i]) == 0)
			{
				SendTo (s_ThruTo[i], pMessage, nLength, nCable);
			}
		}
	}

	// A full reset, F0 7D 4D 44 05 flags F7 (flags: 1 safe mode): taken
	// here, so that it works even if Lua is stuck
	if (   nLength == 7 && pMessage[0] == 0xF0 && pMessage[1] == 0x7D
	    && pMessage[2] == 0x4D && pMessage[3] == 0x44 && pMessage[4] == 0x05
	    && pMessage[6] == 0xF7)
	{
		if (CLuaEngine::Get () != 0)
		{
			CLuaEngine::Get ()->RequestReset (pMessage[5] & 1);
		}

		return;
	}

	// The panics are taken here too, so that they work even if Lua is
	// busy, stuck or failing; Lua gets them as well (for its own state)
	HandlePanic (pMessage, nLength);

	// To the Lua event queue: lua/midi.lua handles the message. MIDI thru
	// (above) stays in C++, for its latency.
	CLuaAPI::PushMIDI (m_nEventDevice, pMessage, nLength, nCable);
}

// The controllers back to their rest positions (Reset All Controllers)
void CMIDIDevice::ResetControllers (unsigned nTG)
{
	m_pSynthesizer->SetTGParam (TGParamPitchBend, 0, nTG);
	m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlModWheel, 0);
	m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlSustain, 0);
	m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlRefresh, 0);
}

// All Sound Off, Reset All Controllers and All Notes Off on each TG's
// channel; System Reset (FF) silences every TG. These mean the same
// whatever the scripts do with the notes. As in lua/midi.lua: All Notes
// Off is ignored by a TG in omni mode (MIDI 1.0), and if the settings say
// so (midi.ignore_all_notes_off).
void CMIDIDevice::HandlePanic (const u8 *pMessage, size_t nLength)
{
	bool bReset = nLength == 1 && pMessage[0] == 0xFF;
	if (   !bReset
	    && (   nLength != 3 || (pMessage[0] & 0xF0) != 0xB0
		|| (   pMessage[1] != MIDI_CC_ALL_SOUND_OFF && pMessage[1] != 121
		    && pMessage[1] != MIDI_CC_ALL_NOTES_OFF)))
	{
		return;
	}

	u8 ucChannel = pMessage[0] & 0x0F;

	m_MIDISpinLock.Acquire ();

	for (unsigned nTG = 0; nTG < m_pConfig->GetToneGenerators (); nTG++)
	{
		if (bReset)
		{
			ResetControllers (nTG);
			m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlPanic, 0);
			continue;
		}

		if (m_ChannelMap[nTG] != ucChannel && m_ChannelMap[nTG] != OmniMode)
		{
			continue;
		}

		switch (pMessage[1])
		{
		case MIDI_CC_ALL_SOUND_OFF:
			m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlPanic, pMessage[2]);
			break;

		case 121:	// reset all controllers
			ResetControllers (nTG);
			break;

		case MIDI_CC_ALL_NOTES_OFF:
			if (   m_ChannelMap[nTG] != OmniMode
			    && !m_pConfig->GetIgnoreAllNotesOff ())
			{
				m_pSynthesizer->SetTGControl (nTG, CMiniDexed::TGControlNotesOff, pMessage[2]);
			}
			break;
		}
	}

	m_MIDISpinLock.Release ();
}

void CMIDIDevice::AddDevice (const char *pDeviceName)
{
	assert (pDeviceName);

	assert (m_DeviceName.empty ());
	m_DeviceName = pDeviceName;
	assert (!m_DeviceName.empty ());

	s_DeviceMap.insert (std::pair<std::string, CMIDIDevice *> (pDeviceName, this));

	m_nEventDevice = CLuaAPI::RegisterDevice (pDeviceName);
}

bool CMIDIDevice::InjectMessage (const char *pDeviceName, const u8 *pMessage,
				 size_t nLength, unsigned nCable)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end ())
	{
		return false;
	}

	Iterator->second->MIDIMessageHandler (pMessage, nLength, nCable);

	return true;
}

void CMIDIDevice::HandleRaw (unsigned nKind, const u8 *pData, size_t nLength)
{
	// MIDI bytes are parsed here, as they arrive (CMIDIParser); the rest
	// (key reports) Lua parses
	if (nKind == MD_EV_BYTES)
	{
		ParseRaw (pData, nLength);
	}
	else
	{
		CLuaAPI::PushRaw (m_nEventDevice, nKind, pData, nLength);
	}
}

bool CMIDIDevice::InjectRaw (const char *pDeviceName, const u8 *pData, size_t nLength)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end () || Iterator->second->GetRawKind () == 0)
	{
		return false;
	}

	CMIDIDevice *pDevice = Iterator->second;
	pDevice->HandleRaw (pDevice->GetRawKind (), pData, nLength);

	return true;
}

bool CMIDIDevice::InjectPacket (const char *pDeviceName, const u8 *pData, size_t nLength,
				unsigned nCable)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	return Iterator != s_DeviceMap.end ()
	       && Iterator->second->HandlePacket (pData, nLength, nCable);
}

bool CMIDIDevice::SendTo (const char *pDeviceName, const u8 *pMessage,
			  size_t nLength, unsigned nCable)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end ())
	{
		return false;
	}

	if (g_nTraceMask & TraceMIDI)
	{
		char Hex[100];
		TraceHex (pMessage, nLength, Hex, sizeof Hex);
		TraceWrite (TraceMIDI, "send %s %u %s", pDeviceName, nCable, Hex);
	}

	Iterator->second->Send (pMessage, nLength, nCable);

	return true;
}

// Formats a message as hex bytes ("90 3C 64") into pBuffer, for trace lines.
// Long messages end in "... (n bytes)". Does not allocate (may run in an IRQ).
void CMIDIDevice::TraceHex (const u8 *pMessage, size_t nLength,
			    char *pBuffer, size_t nSize)
{
	static const char Digits[] = "0123456789ABCDEF";
	size_t nPos = 0;
	for (size_t i = 0; i < nLength; i++)
	{
		if (nPos + 4 + 20 > nSize)
		{
			snprintf (pBuffer + nPos, nSize - nPos, "... (%u bytes)", (unsigned) nLength);

			return;
		}

		if (i > 0)
		{
			pBuffer[nPos++] = ' ';
		}
		pBuffer[nPos++] = Digits[pMessage[i] >> 4];
		pBuffer[nPos++] = Digits[pMessage[i] & 0x0F];
	}

	pBuffer[nPos] = '\0';
}
