//
// midikeyboard.cpp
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
#include "midikeyboard.h"
#include <circle/devicenameservice.h>
#include <circle/logger.h>
#include <circle/timer.h>
#include <cstring>
#include <assert.h>

LOGMODULE ("midikeyboard");

const u8 CMIDIKeyboard::Pedals[4] = { 64, 66, 67, 69 };

CMIDIKeyboard::CMIDIKeyboard (CMiniDexed *pSynthesizer, CConfig *pConfig, unsigned nInstance)
:	CMIDIDevice (pSynthesizer, pConfig),
	m_nInstance (nInstance),
	m_pMIDIDevice (0),
	m_nSendIn (0),
	m_nSendOut (0),
	m_nSendDropped (0),
	m_SendLock (IRQ_LEVEL),
	m_bSendStuck (FALSE)
{
	for (unsigned i = 0; i < MaxCables; i++)
	{
		m_SysEx[i].nLength = 0;
		m_SysEx[i].bTooLong = FALSE;
	}
	memset (m_Held, 0, sizeof m_Held);
	memset (m_PedalsHeld, 0, sizeof m_PedalsHeld);

	m_DeviceName.Format ("umidi%u", nInstance+1);

	AddDevice (m_DeviceName);
}

CMIDIKeyboard::~CMIDIKeyboard (void)
{
}

// Sending waits for the device to take each message (Circle's Transfer):
// a device that takes them slowly (a DIN interface, at 3 bytes a ms) holds
// up the main loop, so a pass sends for SendPassUs at most, the rest next
// time. One that takes nothing for a transfer's whole time (3 s on a Pi 4:
// its firmware hung, say) is sent nothing more until it is plugged in
// again: else each message would stop the main loop (MIDI, the menus) for
// that long.
void CMIDIKeyboard::Process (boolean bPlugAndPlayUpdated)
{
	unsigned nPassStart = CTimer::GetClockTicks ();
	while (CTimer::GetClockTicks () - nPassStart < SendPassUs)
	{
		m_SendLock.Acquire ();
		if (m_nSendOut == m_nSendIn)
		{
			m_SendLock.Release ();
			break;
		}
		unsigned nCable = m_SendRing[m_nSendOut];
		unsigned nLength =   m_SendRing[(m_nSendOut + 1) % SendRingSize]
				   | m_SendRing[(m_nSendOut + 2) % SendRingSize] << 8;
		for (unsigned i = 0; i < nLength; i++)
		{
			m_SendBuffer[i] = m_SendRing[(m_nSendOut + 3 + i) % SendRingSize];
		}
		m_nSendOut = (m_nSendOut + 3 + nLength) % SendRingSize;
		unsigned nDropped = m_nSendDropped;
		m_nSendDropped = 0;
		m_SendLock.Release ();

		if (nDropped != 0)
		{
			LOGWARN ("%s: %u messages not sent (sent faster than the device takes them)",
				 (const char *) m_DeviceName, nDropped);
		}

		if (m_pMIDIDevice && !m_bSendStuck)
		{
			unsigned nStart = CTimer::GetClockTicks ();
			if (   !m_pMIDIDevice->SendPlainMIDI (nCable, m_SendBuffer, nLength)
			    && CTimer::GetClockTicks () - nStart >= StuckUs)
			{
				m_bSendStuck = TRUE;
				LOGWARN ("%s: takes no messages, none sent until it is plugged in again",
					 (const char *) m_DeviceName);
			}
		}
	}

	if (!bPlugAndPlayUpdated)
	{
		return;
	}

	if (m_pMIDIDevice == 0)
	{
		m_pMIDIDevice =
			(CUSBMIDIDevice *) CDeviceNameService::Get ()->GetDevice (m_DeviceName, FALSE);
		if (m_pMIDIDevice != 0)
		{
			m_pMIDIDevice->RegisterPacketHandler (MIDIPacketHandler, this);

			m_pMIDIDevice->RegisterRemovedHandler (DeviceRemovedHandler, this);
			m_bSendStuck = FALSE;
		}
	}
}

void CMIDIKeyboard::Send (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (nLength == 0 || nLength > MaxMessage)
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
	m_SendRing[m_nSendIn] = (u8) nCable;
	m_SendRing[(m_nSendIn + 1) % SendRingSize] = nLength & 0xFF;
	m_SendRing[(m_nSendIn + 2) % SendRingSize] = nLength >> 8;
	for (unsigned i = 0; i < nLength; i++)
	{
		m_SendRing[(m_nSendIn + 3 + i) % SendRingSize] = pMessage[i];
	}
	m_nSendIn = (m_nSendIn + 3 + nLength) % SendRingSize;
	m_SendLock.Release ();
}

// Most packets are passed straight on to the MIDI message handler, but a
// SysEx comes in several packets (on each cable separately), which are
// joined first. Real-time bytes inside a SysEx are passed on at once. Any
// other status byte ends the SysEx unsent (it is incomplete), and its packet
// is a message of its own. A SysEx longer than the buffer is dropped, and
// outside a SysEx so are data bytes and F7 alone.
void CMIDIKeyboard::USBMIDIMessageHandler (const u8 *pPacket, unsigned nLength, unsigned nCable, unsigned nDevice)
{
	assert (nDevice == m_nInstance + 1);

	if (nLength == 0 || nCable >= MaxCables)
	{
		return;
	}

	TSysEx &SysEx = m_SysEx[nCable];
	boolean bInSysEx = SysEx.nLength != 0 || SysEx.bTooLong;

	u8 uchFirst = pPacket[0];
	if (uchFirst == 0xF0)
	{
		// the start of a SysEx (an unfinished one is dropped)
		SysEx.nLength = 0;
		SysEx.bTooLong = FALSE;
	}
	else if (!bInSysEx && (uchFirst < 0x80 || uchFirst == 0xF7))
	{
		// not in a SysEx: data bytes and F7 alone are dropped
		return;
	}
	else if (!bInSysEx || (uchFirst & 0x80 && uchFirst < 0xF7))
	{
		// a message of its own, ending any SysEx unsent
		SysEx.nLength = 0;
		SysEx.bTooLong = FALSE;
		Received (pPacket, nLength, nCable);
		return;
	}

	for (unsigned i = 0; i < nLength; i++)
	{
		u8 uchByte = pPacket[i];
		if (uchByte >= 0xF8)
		{
			// single-byte system real-time messages can come at any time
			MIDIMessageHandler (&pPacket[i], 1, nCable);
			continue;
		}

		if (SysEx.nLength >= USB_SYSEX_BUFFER_SIZE)
		{
			SysEx.nLength = 0;
			SysEx.bTooLong = TRUE;
		}
		if (!SysEx.bTooLong)
		{
			SysEx.Data[SysEx.nLength++] = uchByte;
		}

		if (uchByte == 0xF7)
		{
			// the end of the SysEx
			if (!SysEx.bTooLong)
			{
				MIDIMessageHandler (SysEx.Data, SysEx.nLength, nCable);
			}
			SysEx.nLength = 0;
			SysEx.bTooLong = FALSE;
			return;
		}

		if (uchByte & 0x80 && !(i == 0 && uchByte == 0xF0))
		{
			// a status byte in the middle of a packet: give up
			SysEx.nLength = 0;
			SysEx.bTooLong = FALSE;
			return;
		}
	}
}

void CMIDIKeyboard::Received (const u8 *pMessage, unsigned nLength, unsigned nCable)
{
	if (nLength == 3 && pMessage[1] < 0x80)
	{
		unsigned nChannel = pMessage[0] & 0x0F;
		u8 uchData = pMessage[1];
		u32 *pWord = &m_Held[nCable][nChannel][uchData / 32];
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

		case 0xB0:
			for (unsigned i = 0; i < sizeof Pedals; i++)
			{
				if (uchData == Pedals[i])
				{
					if (pMessage[2] >= 64)
					{
						m_PedalsHeld[nCable][nChannel] |= 1 << i;
					}
					else
					{
						m_PedalsHeld[nCable][nChannel] &= ~(1 << i);
					}
				}
			}
			break;
		}
	}

	MIDIMessageHandler (pMessage, nLength, nCable);
}

void CMIDIKeyboard::Removed (void)
{
	for (unsigned nCable = 0; nCable < MaxCables; nCable++)
	{
		m_SysEx[nCable].nLength = 0;
		m_SysEx[nCable].bTooLong = FALSE;

		for (unsigned nChannel = 0; nChannel < Channels; nChannel++)
		{
			for (unsigned nNote = 0; nNote < 128; nNote++)
			{
				if (m_Held[nCable][nChannel][nNote / 32] & (1U << (nNote % 32)))
				{
					u8 Message[3] = { (u8) (0x80 | nChannel), (u8) nNote, 0 };
					MIDIMessageHandler (Message, sizeof Message, nCable);
				}
			}
			for (unsigned i = 0; i < sizeof Pedals; i++)
			{
				if (m_PedalsHeld[nCable][nChannel] & (1 << i))
				{
					u8 Message[3] = { (u8) (0xB0 | nChannel), Pedals[i], 0 };
					MIDIMessageHandler (Message, sizeof Message, nCable);
				}
			}
		}
	}

	memset (m_Held, 0, sizeof m_Held);
	memset (m_PedalsHeld, 0, sizeof m_PedalsHeld);
}

// A packet from a test (CMIDIDevice::InjectPacket)
bool CMIDIKeyboard::HandlePacket (const u8 *pData, size_t nLength, unsigned nCable)
{
	USBMIDIMessageHandler (pData, nLength, nCable, m_nInstance + 1);

	return true;
}

void CMIDIKeyboard::MIDIPacketHandler (unsigned nCable, u8 *pPacket, unsigned nLength, unsigned nDevice, void *pParam)
{
	CMIDIKeyboard *pThis = static_cast<CMIDIKeyboard *> (pParam);
	assert (pThis != 0);

	pThis->USBMIDIMessageHandler (pPacket, nLength, nCable, nDevice);
}

void CMIDIKeyboard::DeviceRemovedHandler (CDevice *pDevice, void *pContext)
{
	CMIDIKeyboard *pThis = static_cast<CMIDIKeyboard *> (pContext);
	assert (pThis != 0);

	pThis->m_pMIDIDevice = 0;
	pThis->Removed ();
}
