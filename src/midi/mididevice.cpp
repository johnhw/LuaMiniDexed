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

// Silence from a cable that sent an FE, in us: it has gone (MIDI 1.0: more
// than 300 ms; the network's delays are longer)
static const unsigned SensingUs = 500000;
static const unsigned SensingNetworkUs = 1500000;

const u8 CMIDIDevice::Pedals[4] = { 64, 66, 67, 69 };
const CMIDIDevice::TController CMIDIDevice::Controllers[4] = { {1, 0}, {2, 0}, {4, 0}, {11, 127} };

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
	m_nFlags (nFlags),
	m_pParser (nullptr),
	m_nEventDevice (0),
	m_pSendRing (nullptr),
	m_nSendIn (0),
	m_nSendOut (0),
	m_nSendDropped (0),
	m_SendLock (IRQ_LEVEL),
	m_pSendBuffer (nullptr),
	m_nSendLength (0),
	m_nSendDone (0),
	m_nSendCable (0),
	m_pHeld (nullptr)
{
	if (nFlags & Bytes)
	{
		m_pParser = new CMIDIParser ([] (const u8 *pMessage, size_t nLength, void *pThis)
		{
			static_cast<CMIDIDevice *> (pThis)->HandleParsed (pMessage, nLength);
		}, this);
	}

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
	delete m_pParser;
	delete [] m_pSendRing;
	delete [] m_pSendBuffer;
	delete m_pHeld;
}

// The SysEx taken here, so that it works even if Lua is stuck: F0 7D 4D 44 command value F7. Which one a
// message is; 0: none, or its value is none
static const u8 CommandReset = 0x05;	// a full reset. value: 1 in safe mode
static const u8 CommandReboot = 0x0A;	// a reboot into a mode, that boot only: its number (bootmode.h). 0 is
					// the way out of a locked card
static u8 Command (const u8 *pMessage, size_t nLength)
{
	static const u8 Start[] = { 0xF0, 0x7D, 0x4D, 0x44 };
	if (nLength != 7 || memcmp (pMessage, Start, sizeof Start) != 0 || pMessage[6] != 0xF7)
	{
		return 0;
	}
	return pMessage[4] == CommandReset || (pMessage[4] == CommandReboot && pMessage[5] < CBootMode::Unknown)
	       ? pMessage[4] : 0;
}

// CRITICAL (race): a Lua that is stuck cannot be reset or silenced over MIDI; held by: reset and panic act here, before Lua's queue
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

	const u8 uchCommand = Command (pMessage, nLength);
	if (!s_bSysEx && nLength != 0 && pMessage[0] == 0xF0 && uchCommand != CommandReboot)
	{
		return;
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

	// From network MIDI only if allowed (s_bNetworkReset), as the other script commands
	if (uchCommand != 0)
	{
		if ((m_nFlags & Network) && !s_bNetworkReset)
		{
			LOGWARN ("%s SysEx from %s refused (lua.script_sysex_network)",
				 uchCommand == CommandReset ? "Reset" : "Reboot", m_DeviceName.c_str ());
		}
		else if (CLuaEngine::Get () != 0)
		{
			if (uchCommand == CommandReset) CLuaEngine::Get ()->RequestReset (pMessage[5] & 1);
			else CLuaEngine::Get ()->RequestReboot ((CBootMode::TMode) pMessage[5]);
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

	// (an FE from here is not the device's: no silence is waited for)
	// (One of its own just now, lost with it: the next comes in 300 ms.)
	THeld *pHeld = Iterator->second->m_pHeld;
	u16 nSensing = pHeld != nullptr ? pHeld->nSensing : 0;
	Iterator->second->MIDIMessageHandler (pMessage, nLength, nCable);
	if (pHeld != nullptr)
	{
		pHeld->nSensing = nSensing;
	}

	return true;
}

void CMIDIDevice::HandleRaw (const u8 *pData, size_t nLength)
{
	if (m_pParser != nullptr)
	{
		StillThere ();
		m_pParser->Parse (pData, nLength);
	}
	else
	{
		CLuaAPI::PushRaw (m_nEventDevice, MD_EV_KEYS, pData, nLength);
	}
}

void CMIDIDevice::InputLost (void)
{
	m_pParser->Reset ();
	ReleaseHeld ();
}

bool CMIDIDevice::InjectRaw (const char *pDeviceName, const u8 *pData, size_t nLength)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end () || !(Iterator->second->m_nFlags & (Bytes | Keys)))
	{
		return false;
	}

	Iterator->second->HandleRaw (pData, nLength);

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
bool CMIDIDevice::s_bSysEx = true;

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

// CRITICAL (race): a broken ring: nonsense sent for ever; held by: m_SendLock for the ring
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
		if (m_nSendLength != 0)
		{
			const size_t nBefore = m_nSendDone;
			m_nSendDone = TransmitPart (m_pSendBuffer, m_nSendLength, m_nSendDone, m_nSendCable);
			if (m_nSendDone == nBefore)
			{
				break;
			}
			if (m_nSendDone >= m_nSendLength)
			{
				m_nSendLength = 0;
			}
			continue;
		}

		m_SendLock.Acquire ();
		if (m_nSendOut == m_nSendIn)
		{
			unsigned nDropped = m_nSendDropped;
			m_nSendDropped = 0;
			m_SendLock.Release ();
			if (nDropped != 0)	// (now, and not a line for each one)
			{
				LOGWARN ("%s: %u messages not sent (sent faster than the device takes them)",
					 m_DeviceName.c_str (), nDropped);
			}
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
		m_SendLock.Release ();

		m_nSendLength = nLength;
		m_nSendDone = 0;
		m_nSendCable = nCable;
	}
}

bool CMIDIDevice::ReleaseDevice (const char *pDeviceName)
{
	TDeviceMap::const_iterator Iterator = s_DeviceMap.find (pDeviceName);
	if (Iterator == s_DeviceMap.end ())
	{
		return false;
	}

	Iterator->second->ReleaseHeld ();

	return true;
}

static inline void SetBits (u8 *pByte, u8 uchBits, bool bOn)
{
	*pByte = bOn ? *pByte | uchBits : *pByte & ~uchBits;
}

void CMIDIDevice::NoteHeld (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (nCable >= MaxCables)
	{
		return;
	}

	if (pMessage[0] == MIDI_ACTIVE_SENSING)
	{
		m_pHeld->nSensing = m_pHeld->nSensing | 1 << nCable;
	}
	StillThere (nCable);

	if (nLength < 2 || nLength > 3 || pMessage[1] >= 0x80)
	{
		return;
	}

	unsigned nChannel = pMessage[0] & 0x0F;
	u8 uchData = pMessage[1];
	u8 *pMoved = &m_pHeld->Moved[nCable][nChannel];
	if (nLength == 2)
	{
		if ((pMessage[0] & 0xF0) == 0xD0)
		{
			SetBits (pMoved, MovedPressure, uchData != 0);
		}
		return;
	}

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
		SetBits (pMoved, MovedBend, pMessage[1] != 0 || pMessage[2] != 0x40);
		break;

	case 0xB0:
		for (unsigned i = 0; i < sizeof Controllers / sizeof Controllers[0]; i++)
		{
			if (uchData == Controllers[i].uchCC)
			{
				SetBits (pMoved, 1 << i, pMessage[2] != Controllers[i].uchRest);
			}
		}
		for (unsigned i = 0; i < sizeof Pedals; i++)
		{
			if (uchData == Pedals[i])
			{
				SetBits (&m_pHeld->Pedals[nCable][nChannel], 1 << i, pMessage[2] >= 64);
			}
		}
		break;
	}
}

void CMIDIDevice::StillThere (unsigned nCable)
{
	if (m_pHeld != nullptr && nCable < MaxCables && (m_pHeld->nSensing & 1 << nCable))
	{
		m_pHeld->nLastTicks[nCable] = CTimer::GetClockTicks ();
	}
}

// (each message goes through NoteHeld, which takes it off what is held)
void CMIDIDevice::ReleaseHeld (u16 nCables)
{
	if (m_pHeld == nullptr)
	{
		return;
	}

	// (the device may still send, in the USB IRQ)
	EnterCritical (IRQ_LEVEL);

	for (unsigned nCable = 0; nCable < MaxCables; nCable++)
	{
		if (!(nCables & 1 << nCable))
		{
			continue;
		}

		for (unsigned nChannel = 0; nChannel < Channels; nChannel++)
		{
			for (unsigned nNote = 0; nNote < 128; nNote++)
			{
				u32 nWord = m_pHeld->Notes[nCable][nChannel][nNote / 32];
				if (nWord == 0)
				{
					nNote |= 31;		// (none of these 32)
				}
				else if (nWord & (1U << (nNote % 32)))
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
			// what it moved back at rest (a device unplugged mid-bend
			// left its TGs detuned; an expression pedal at its heel,
			// silent)
			u8 uchMoved = m_pHeld->Moved[nCable][nChannel];
			for (unsigned i = 0; i < sizeof Controllers / sizeof Controllers[0]; i++)
			{
				if (uchMoved & (1 << i))
				{
					u8 Message[3] = { (u8) (0xB0 | nChannel), Controllers[i].uchCC,
							  Controllers[i].uchRest };
					MIDIMessageHandler (Message, sizeof Message, nCable);
				}
			}
			if (uchMoved & MovedBend)
			{
				u8 Message[3] = { (u8) (0xE0 | nChannel), 0, 0x40 };
				MIDIMessageHandler (Message, sizeof Message, nCable);
			}
			if (uchMoved & MovedPressure)
			{
				u8 Message[2] = { (u8) (0xD0 | nChannel), 0 };
				MIDIMessageHandler (Message, sizeof Message, nCable);
			}
		}
	}

	m_pHeld->nSensing = m_pHeld->nSensing & ~nCables;	// (until it sends an FE again)

	LeaveCritical ();
}

void CMIDIDevice::ProcessSensing (void)
{
	if (m_pHeld == nullptr || m_pHeld->nSensing == 0)
	{
		return;
	}

	u16 nGone = 0;
	EnterCritical (IRQ_LEVEL);
	for (unsigned nCable = 0; nCable < MaxCables; nCable++)
	{
		if (   (m_pHeld->nSensing & 1 << nCable)
		    &&    CTimer::GetClockTicks () - m_pHeld->nLastTicks[nCable]
		       > ((m_nFlags & Network) ? SensingNetworkUs : SensingUs))
		{
			nGone |= 1 << nCable;
		}
	}
	if (nGone != 0)
	{
		ReleaseHeld (nGone);
	}
	LeaveCritical ();

	if (nGone != 0)
	{
		LOGNOTE ("%s: its active sensing stopped (unplugged?): what it held is let go",
			 m_DeviceName.c_str ());
	}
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
