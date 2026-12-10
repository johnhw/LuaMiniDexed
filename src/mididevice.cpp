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
#include <assert.h>
#include "midi.h"
#include "luaapi.h"
#include "luaengine.h"
#include "trace.h"

LOGMODULE ("mididevice");

#define MIDI_SYSTEM_EXCLUSIVE_BEGIN	0xF0
#define MIDI_SYSTEM_EXCLUSIVE_END	0xF7
#define MIDI_TIMING_CLOCK	0xF8
#define MIDI_ACTIVE_SENSING	0xFE

CMIDIDevice::TDeviceMap CMIDIDevice::s_DeviceMap;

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

	if (m_pConfig->GetMIDIDumpEnabled ())
	{
		switch (nLength)
		{
		case 1:
			if (   pMessage[0] != MIDI_TIMING_CLOCK
			    && pMessage[0] != MIDI_ACTIVE_SENSING)
			{
				LOGNOTE("MIDI%u: %02X", nCable, (unsigned) pMessage[0]);
			}
			break;

		case 2:
			LOGNOTE("MIDI%u: %02X %02X", nCable,
				(unsigned) pMessage[0], (unsigned) pMessage[1]);
			break;

		case 3:
			LOGNOTE("MIDI%u: %02X %02X %02X", nCable,
				(unsigned) pMessage[0], (unsigned) pMessage[1],
				(unsigned) pMessage[2]);
			break;
				
		default:
			switch(pMessage[0])
			{
				case MIDI_SYSTEM_EXCLUSIVE_BEGIN:
					LOGNOTE("MIDI%u: SysEx data length: [%d]:",nCable, uint16_t(nLength));
					for (uint16_t i = 0; i < nLength; i++)
					{
						if((i % 16) == 0)
							LOGNOTE("%04d:",i);
						LOGNOTE(" 0x%02x",pMessage[i]);
					}
					LOGNOTE("");
					break;
				default:
					LOGNOTE("MIDI%u: Unhandled MIDI event type %0x02x",nCable,pMessage[0]);
			}
			break;
		}
	}

	if (g_nTraceMask & TraceMIDI)
	{
		char Hex[100];
		TraceHex (pMessage, nLength, Hex, sizeof Hex);
		TraceWrite (TraceMIDI, "%s %u %s", m_DeviceName.c_str (), nCable, Hex);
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
		if (m_DeviceName.compare (m_pConfig->GetMIDIThruIn ()) == 0)
		{
			SendTo (m_pConfig->GetMIDIThruOut (), pMessage, nLength, nCable);
		}

		// Handle MIDI Thru 2
		if (m_DeviceName.compare (m_pConfig->GetMIDIThru2In ()) == 0)
		{
			SendTo (m_pConfig->GetMIDIThru2Out (), pMessage, nLength, nCable);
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

	// To the Lua event queue: lua/midi.lua handles the message. MIDI thru
	// (above) stays in C++, for its latency.
	if (CLuaAPI::PushMIDI (m_nEventDevice, pMessage, nLength, nCable))
	{
		return;
	}

	HandleFallback (pMessage, nLength);
}

// The controllers back to their rest positions (Reset All Controllers)
void CMIDIDevice::ResetControllers (unsigned nTG)
{
	m_pSynthesizer->setPitchbend (0, nTG);
	m_pSynthesizer->setModWheel (0, nTG);
	m_pSynthesizer->setSustain (false, nTG);
	m_pSynthesizer->ControllersRefresh (nTG);
}

// Only if Lua does not take the message (it failed or stopped): the
// instrument still plays. Notes, pitch bend, the modulation wheel,
// sustain, all sound off, reset all controllers and all notes off, on each
// TG's channel; System Reset (FF) silences every TG.
void CMIDIDevice::HandleFallback (const u8 *pMessage, size_t nLength)
{
	if (nLength >= 1 && pMessage[0] == 0xFF)
	{
		m_MIDISpinLock.Acquire ();
		for (unsigned nTG = 0; nTG < m_pConfig->GetToneGenerators (); nTG++)
		{
			ResetControllers (nTG);
			m_pSynthesizer->panic (0, nTG);
		}
		m_MIDISpinLock.Release ();

		return;
	}

	if (nLength < 3 || pMessage[0] >= 0xF0)
	{
		return;
	}

	u8 ucChannel = pMessage[0] & 0x0F;
	u8 ucType = pMessage[0] >> 4;

	m_MIDISpinLock.Acquire ();

	for (unsigned nTG = 0; nTG < m_pConfig->GetToneGenerators (); nTG++)
	{
		if (m_ChannelMap[nTG] != ucChannel && m_ChannelMap[nTG] != OmniMode)
		{
			continue;
		}

		switch (ucType)
		{
		case MIDI_NOTE_ON:
			if (pMessage[2] > 0)
			{
				m_pSynthesizer->keydown (pMessage[1], pMessage[2], nTG);
			}
			else
			{
				m_pSynthesizer->keyup (pMessage[1], nTG);
			}
			break;

		case MIDI_NOTE_OFF:
			m_pSynthesizer->keyup (pMessage[1], nTG);
			break;

		case MIDI_PITCH_BEND:
			m_pSynthesizer->setPitchbend ((pMessage[1] | pMessage[2] << 7) - 0x2000, nTG);
			break;

		case MIDI_CONTROL_CHANGE:
			switch (pMessage[1])
			{
			case MIDI_CC_MODULATION:
				m_pSynthesizer->setModWheel (pMessage[2], nTG);
				m_pSynthesizer->ControllersRefresh (nTG);
				break;

			case MIDI_CC_SUSTAIN:
				m_pSynthesizer->setSustain (pMessage[2] >= 64, nTG);
				break;

			case MIDI_CC_ALL_SOUND_OFF:
				m_pSynthesizer->panic (pMessage[2], nTG);
				break;

			case 121:	// reset all controllers
				ResetControllers (nTG);
				break;

			case MIDI_CC_ALL_NOTES_OFF:
				m_pSynthesizer->notesOff (pMessage[2], nTG);
				break;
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
	// MIDI bytes are always parsed here, as they arrive (CMIDIParser)
	if (   nKind == MD_EV_BYTES
	    || !CLuaAPI::PushRaw (m_nEventDevice, nKind, pData, nLength))
	{
		ParseRaw (pData, nLength);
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

bool CMIDIDevice::Fallback (const char *pDeviceName, const u8 *pData, size_t nLength,
			    bool bRaw)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end ())
	{
		return false;
	}

	if (bRaw)
	{
		Iterator->second->ParseRaw (pData, nLength);
	}
	else
	{
		Iterator->second->HandleFallback (pData, nLength);
	}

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
