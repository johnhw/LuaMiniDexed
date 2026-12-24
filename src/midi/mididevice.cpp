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

#include "mididevice.h"
#include "midiparser.h"
#include "minidexed.h"
#include <circle/logger.h>
#include <circle/timer.h>
#include <stdio.h>
#include <string.h>
#include <circle/synchronize.h>
#include <assert.h>
#include "luaapi.h"
#include "luaengine.h"
#include "bootmode.h"
#include "trace.h"
#include "gpio.h"

LOGMODULE ("mididevice");

#define MIDI_TIMING_CLOCK	0xF8
#define MIDI_ACTIVE_SENSING	0xFE

const u8 CMIDIDevice::Pedals[4] = { 64, 66, 67, 69 };

CMIDIDevice::TDeviceMap CMIDIDevice::s_DeviceMap;
char CMIDIDevice::s_ThruFrom[ThruRoutes][ThruNameSize];
char CMIDIDevice::s_ThruTo[ThruRoutes][ThruNameSize];
unsigned CMIDIDevice::s_ThruIgnore[ThruRoutes];

// The handlers read the routes as messages arrive (USB: in the IRQ), so
// they are changed with the IRQs off
void CMIDIDevice::SetThru (unsigned nRoute, const char *pFrom, const char *pTo, unsigned nIgnore)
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
	s_ThruIgnore[nRoute] = nIgnore;
	LeaveCritical ();
}

CMIDIDevice::CMIDIDevice (CMiniDexed *pSynthesizer, unsigned nFlags)
:	m_pSynthesizer (pSynthesizer),
	m_bNetwork ((nFlags & Network) != 0),
	m_nEventDevice (0),
	m_pSendRing (nullptr),
	m_nSendIn (0),
	m_nSendOut (0),
	m_nSendDropped (0),
	m_pSendBuffer (nullptr),
	m_SendLock (IRQ_LEVEL),
	m_pHeld (nullptr)
{
	if (nFlags & SendQueued)
	{
		m_pSendRing = new u8[SendRingSize];
		m_pSendBuffer = new u8[CMIDIParser::MaxSysEx];
	}

	if (nFlags & TrackHeld)
	{
		m_pHeld = new THeld;
		memset (m_pHeld, 0, sizeof *m_pHeld);
	}
}

CMIDIDevice::~CMIDIDevice (void)
{
	delete [] m_pSendRing;
	delete [] m_pSendBuffer;
	delete m_pHeld;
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

	if (m_pHeld)
	{
		NoteHeld (pMessage, nLength, nCable);
	}

	// The MIDI LED: not for the clock or active sensing
	if (!(nLength == 1 && (pMessage[0] == MIDI_TIMING_CLOCK || pMessage[0] == MIDI_ACTIVE_SENSING)))
	{
		CMIDILED::Trigger ();
	}

	// MIDI thru, but what a route ignores
	unsigned nKind = 0;
	if (nLength == 1)
	{
		nKind = pMessage[0] == MIDI_TIMING_CLOCK ? ThruIgnoreClock
		      : pMessage[0] == MIDI_ACTIVE_SENSING ? ThruIgnoreActiveSensing : 0;
	}
	for (unsigned i = 0; i < ThruRoutes; i++)
	{
		if (   s_ThruFrom[i][0] != '\0' && !(s_ThruIgnore[i] & nKind)
		    && m_DeviceName.compare (s_ThruFrom[i]) == 0)
		{
			SendTo (s_ThruTo[i], pMessage, nLength, nCable);
		}
	}

	// A full reset, F0 7D 4D 44 05 flags F7 (flags: 1 safe mode): taken
	// here, so that it works even if Lua is stuck. From network MIDI only
	// if allowed (s_bNetworkReset), as the other script commands.
	if (   nLength == 7 && pMessage[0] == 0xF0 && pMessage[1] == 0x7D
	    && pMessage[2] == 0x4D && pMessage[3] == 0x44 && pMessage[4] == 0x05
	    && pMessage[6] == 0xF7)
	{
		if (m_bNetwork && !s_bNetworkReset)
		{
			LOGWARN ("Reset SysEx from %s refused (lua.script_sysex_network)",
				 m_DeviceName.c_str ());
		}
		else if (CLuaEngine::Get () != 0)
		{
			CLuaEngine::Get ()->RequestReset (pMessage[5] & 1);
		}

		return;
	}

	// A reboot into a mode for the next boot only, F0 7D 4D 44 0A mode F7
	// (mode: 0 normal, 1 readonly, 2 iron: bootmode.h). 0 is the way out of
	// a locked card, so it is taken as the reset is
	if (   nLength == 7 && pMessage[0] == 0xF0 && pMessage[1] == 0x7D
	    && pMessage[2] == 0x4D && pMessage[3] == 0x44 && pMessage[4] == 0x0A
	    && pMessage[5] <= CBootMode::Iron && pMessage[6] == 0xF7)
	{
		if (m_bNetwork && !s_bNetworkReset)
		{
			LOGWARN ("Reboot SysEx from %s refused (lua.script_sysex_network)",
				 m_DeviceName.c_str ());
		}
		else if (CLuaEngine::Get () != 0)
		{
			CLuaEngine::Get ()->RequestReboot ((CBootMode::TMode) pMessage[5]);
		}

		return;
	}

	// The panics are taken here too, so that they work even if Lua is
	// busy, stuck or failing; Lua gets them as well (for its own state)
	m_pSynthesizer->Panic (pMessage, nLength);

	// To the Lua event queue: lua/midi.lua handles the message. MIDI thru
	// (above) stays in C++, for its latency.
	CLuaAPI::PushMIDI (m_nEventDevice, pMessage, nLength, nCable);
}

void CMIDIDevice::AddDevice (const char *pDeviceName)
{
	assert (pDeviceName);

	assert (m_DeviceName.empty ());
	m_DeviceName = pDeviceName;
	assert (!m_DeviceName.empty ());

	// (a thru route looks the map up in the USB IRQ: network devices are
	// added at run time)
	EnterCritical (IRQ_LEVEL);
	s_DeviceMap.insert (std::pair<std::string, CMIDIDevice *> (pDeviceName, this));
	LeaveCritical ();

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

volatile bool CMIDIDevice::s_bNetworkReset = false;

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

	if (nCable > 15)		// (USB MIDI has 16: Circle asserts past them)
	{
		return false;
	}
	Iterator->second->Send (pMessage, nLength, nCable);

	return true;
}

void CMIDIDevice::Send (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (m_pSendRing == nullptr)
	{
		Transmit (pMessage, nLength, nCable);

		return;
	}

	if (nLength == 0 || nLength > CMIDIParser::MaxSysEx)
	{
		return;
	}

	m_SendLock.Acquire ();
	unsigned nUsed = (m_nSendIn + SendRingSize - m_nSendOut) % SendRingSize;
	if (nUsed + 3 + nLength >= SendRingSize)	// (full: one byte stays free)
	{
		m_nSendDropped++;
		m_SendLock.Release ();
		return;
	}
	m_pSendRing[m_nSendIn] = (u8) nCable;
	m_pSendRing[(m_nSendIn + 1) % SendRingSize] = nLength & 0xFF;
	m_pSendRing[(m_nSendIn + 2) % SendRingSize] = nLength >> 8;
	for (unsigned i = 0; i < nLength; i++)
	{
		m_pSendRing[(m_nSendIn + 3 + i) % SendRingSize] = pMessage[i];
	}
	m_nSendIn = (m_nSendIn + 3 + nLength) % SendRingSize;
	m_SendLock.Release ();
}

void CMIDIDevice::ProcessSend (unsigned nMaxUs)
{
	if (m_pSendRing == nullptr)
	{
		return;
	}

	unsigned nPassStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nPassStart < nMaxUs)
	{
		m_SendLock.Acquire ();
		if (m_nSendOut == m_nSendIn)
		{
			m_SendLock.Release ();
			break;
		}
		unsigned nCable = m_pSendRing[m_nSendOut];
		unsigned nLength =   m_pSendRing[(m_nSendOut + 1) % SendRingSize]
				   | m_pSendRing[(m_nSendOut + 2) % SendRingSize] << 8;
		for (unsigned i = 0; i < nLength; i++)
		{
			m_pSendBuffer[i] = m_pSendRing[(m_nSendOut + 3 + i) % SendRingSize];
		}
		m_nSendOut = (m_nSendOut + 3 + nLength) % SendRingSize;
		unsigned nDropped = m_nSendDropped;
		m_nSendDropped = 0;
		m_SendLock.Release ();

		if (nDropped != 0)
		{
			LOGWARN ("%s: %u messages not sent (sent faster than the device takes them)",
				 m_DeviceName.c_str (), nDropped);
		}

		Transmit (m_pSendBuffer, nLength, nCable);
	}
}

void CMIDIDevice::NoteHeld (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (nLength != 3 || pMessage[1] >= 0x80 || nCable >= MaxCables)
	{
		return;
	}

	unsigned nChannel = pMessage[0] & 0x0F;
	u8 uchData = pMessage[1];
	u32 *pWord = &m_pHeld->Notes[nCable][nChannel][uchData / 32];
	u32 nBit = 1U << (uchData % 32);
	switch (pMessage[0] & 0xF0)
	{
	case 0x80:
		*pWord &= ~nBit;
		break;

	case 0x90:		// (velocity 0: a note off)
		if (pMessage[2] != 0)
		{
			*pWord |= nBit;
		}
		else
		{
			*pWord &= ~nBit;
		}
		break;

	case 0xE0:		// (centre: 00 40)
		if (pMessage[1] != 0 || pMessage[2] != 0x40)
		{
			m_pHeld->Moved[nCable][nChannel] |= 1;
		}
		else
		{
			m_pHeld->Moved[nCable][nChannel] &= ~1;
		}
		break;

	case 0xB0:
		if (uchData == 1)
		{
			if (pMessage[2] != 0)
			{
				m_pHeld->Moved[nCable][nChannel] |= 2;
			}
			else
			{
				m_pHeld->Moved[nCable][nChannel] &= ~2;
			}
		}
		for (unsigned i = 0; i < sizeof Pedals; i++)
		{
			if (uchData == Pedals[i])
			{
				if (pMessage[2] >= 64)
				{
					m_pHeld->Pedals[nCable][nChannel] |= 1 << i;
				}
				else
				{
					m_pHeld->Pedals[nCable][nChannel] &= ~(1 << i);
				}
			}
		}
		break;
	}
}

void CMIDIDevice::ReleaseHeld (void)
{
	if (m_pHeld == nullptr)
	{
		return;
	}

	for (unsigned nCable = 0; nCable < MaxCables; nCable++)
	{
		for (unsigned nChannel = 0; nChannel < Channels; nChannel++)
		{
			for (unsigned nNote = 0; nNote < 128; nNote++)
			{
				if (m_pHeld->Notes[nCable][nChannel][nNote / 32] & (1U << (nNote % 32)))
				{
					u8 Message[3] = { (u8) (0x80 | nChannel), (u8) nNote, 0 };
					MIDIMessageHandler (Message, sizeof Message, nCable);
				}
			}
			for (unsigned i = 0; i < sizeof Pedals; i++)
			{
				if (m_pHeld->Pedals[nCable][nChannel] & (1 << i))
				{
					u8 Message[3] = { (u8) (0xB0 | nChannel), Pedals[i], 0 };
					MIDIMessageHandler (Message, sizeof Message, nCable);
				}
			}
			// the bend and the mod wheel back (a device unplugged
			// mid-bend left its TGs detuned)
			if (m_pHeld->Moved[nCable][nChannel] & 1)
			{
				u8 Message[3] = { (u8) (0xE0 | nChannel), 0, 0x40 };
				MIDIMessageHandler (Message, sizeof Message, nCable);
			}
			if (m_pHeld->Moved[nCable][nChannel] & 2)
			{
				u8 Message[3] = { (u8) (0xB0 | nChannel), 1, 0 };
				MIDIMessageHandler (Message, sizeof Message, nCable);
			}
		}
	}

	memset (m_pHeld, 0, sizeof *m_pHeld);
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
