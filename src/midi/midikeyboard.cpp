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
#include "luaapi.h"
#include <circle/devicenameservice.h>
#include <circle/logger.h>
#include <circle/string.h>
#include <circle/timer.h>
#include <assert.h>

LOGMODULE ("midikeyboard");

CMIDIKeyboard::CMIDIKeyboard (CMiniDexed *pSynthesizer, unsigned nInstance)
:	CMIDIDevice (pSynthesizer, SendQueued | TrackHeld),
	m_nInstance (nInstance),
	m_pMIDIDevice (0),
	m_bSendStuck (FALSE),
	m_nLastRecover (0)
{
	for (unsigned i = 0; i < MaxCables; i++)
	{
		m_Cable[i].pThis = this;
		m_Cable[i].nCable = i;
		m_Cable[i].pParser = new CMIDIParser (CableMessageHandler, &m_Cable[i], false);
	}

	CString Name;
	Name.Format ("umidi%u", nInstance+1);
	AddDevice (Name);
}

CMIDIKeyboard::~CMIDIKeyboard (void)
{
	for (unsigned i = 0; i < MaxCables; i++)
	{
		delete m_Cable[i].pParser;
	}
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
	ProcessSend (SendPassUs);
	ProcessSensing ();

	// An IN endpoint halted by an error (a STALL): reset here, a task's work,
	// not in Circle's interrupt (circle-usb-errors.diff). Else the device's
	// input stays dead until it is plugged in again (DEV-D6).
	CUSBMIDIDevice *pDevice = m_pMIDIDevice;
	if (pDevice != 0)
	{
		const u64 nNow = CTimer::GetClockTicks64 ();
		if (   nNow - m_nLastRecover >= RecoverEveryUs
		    && pDevice->RecoverHalted ())
		{
			m_nLastRecover = nNow;
			LOGNOTE ("%s: input started again after a USB error", GetDeviceName ());
		}
	}

	if (!bPlugAndPlayUpdated)
	{
		return;
	}

	if (m_pMIDIDevice == 0)
	{
		m_pMIDIDevice =
			(CUSBMIDIDevice *) CDeviceNameService::Get ()->GetDevice (GetDeviceName (), FALSE);
		if (m_pMIDIDevice != 0)
		{
			m_pMIDIDevice->RegisterPacketHandler (MIDIPacketHandler, this);
			// a transfer error: every channel's sound off, not notes
			// held until a panic (the endpoint is then reset, above)
			m_pMIDIDevice->SetAllSoundOffOnUSBError (TRUE);

			m_pMIDIDevice->RegisterRemovedHandler (DeviceRemovedHandler, this);
			m_bSendStuck = FALSE;

			// (Circle read it as it set the device up: "" if it has none)
			const char *pProduct = m_pMIDIDevice->GetProperty (CDevice::PropertyProduct);
			CLuaAPI::SetDeviceProduct (GetDeviceName (), pProduct);
			LOGNOTE ("%s: ready%s%s", GetDeviceName (),
				 pProduct != 0 && *pProduct ? ": " : "", pProduct != 0 ? pProduct : "");
		}
	}
}

void CMIDIKeyboard::Transmit (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	TransmitPart (pMessage, nLength, 0, nCable);
}

// A long SysEx goes in pieces of SysExPiece bytes: an interface to a DIN socket
// takes 3 bytes a ms, a bank dump 1.3 s
size_t CMIDIKeyboard::TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable)
{
	if (m_pMIDIDevice == 0 || m_bSendStuck)
	{
		return nLength;
	}

	bool bSent;
	unsigned nStart = CTimer::GetClockTicks ();
	if (nLength <= SysExPiece || pMessage[0] != 0xF0 || pMessage[nLength-1] != 0xF7)
	{
		bSent = m_pMIDIDevice->SendPlainMIDI (nCable, pMessage, nLength);
		nDone = nLength;
	}
	else
	{
		// (USB MIDI 1.0, 4: three bytes a packet, of the kind 4; the last,
		// of one to three, of 5 to 7)
		u8 Packets[SysExPiece / 3 * 4];
		unsigned nSize = 0;
		while (nDone < nLength && nSize < sizeof Packets)
		{
			unsigned nBytes = nLength - nDone < 3 ? nLength - nDone : 3;
			bool bLast = nDone + nBytes == nLength;
			Packets[nSize++] = nCable << 4 | (bLast ? 4 + nBytes : 4);
			for (unsigned i = 0; i < 3; i++)
			{
				Packets[nSize++] = i < nBytes ? pMessage[nDone + i] : 0;
			}
			nDone += nBytes;
		}
		bSent = m_pMIDIDevice->SendEventPackets (Packets, nSize);
	}

	if (!bSent)
	{
		if (CTimer::GetClockTicks () - nStart >= StuckUs)
		{
			m_bSendStuck = TRUE;
			LOGWARN ("%s: takes no messages, none sent until it is plugged in again",
				 GetDeviceName ());
		}
		return nLength;			// (its rest would mean nothing)
	}

	return nDone;
}

void CMIDIKeyboard::USBMIDIMessageHandler (const u8 *pPacket, unsigned nLength, unsigned nCable)
{
	if (nCable < MaxCables)
	{
		StillThere (nCable);
		m_Cable[nCable].pParser->Parse (pPacket, nLength);
	}
}

void CMIDIKeyboard::CableMessageHandler (const u8 *pMessage, size_t nLength, void *pParam)
{
	TCable *pCable = static_cast<TCable *> (pParam);
	pCable->pThis->MIDIMessageHandler (pMessage, nLength, pCable->nCable);
}

// A packet from a test (CMIDIDevice::InjectPacket)
bool CMIDIKeyboard::HandlePacket (const u8 *pData, size_t nLength, unsigned nCable)
{
	USBMIDIMessageHandler (pData, nLength, nCable);

	return true;
}

void CMIDIKeyboard::MIDIPacketHandler (unsigned nCable, u8 *pPacket, unsigned nLength, unsigned nDevice, void *pParam)
{
	CMIDIKeyboard *pThis = static_cast<CMIDIKeyboard *> (pParam);
	assert (pThis != 0);
	assert (nDevice == pThis->m_nInstance + 1);

	pThis->USBMIDIMessageHandler (pPacket, nLength, nCable);
}

// Unplugged, the device sends no note off or pedal up: they are sent for
// it (else the notes would sound on), and any SysEx half-sent is dropped
void CMIDIKeyboard::DeviceRemovedHandler (CDevice *pDevice, void *pContext)
{
	CMIDIKeyboard *pThis = static_cast<CMIDIKeyboard *> (pContext);
	assert (pThis != 0);

	pThis->m_pMIDIDevice = 0;
	for (unsigned i = 0; i < MaxCables; i++)
	{
		pThis->m_Cable[i].pParser->Reset ();
	}
	pThis->ReleaseHeld ();
}
