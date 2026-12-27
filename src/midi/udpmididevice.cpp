//
// udpmididevice.cpp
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

#include "udpmididevice.h"
#include <circle/logger.h>
#include <circle/net/netsubsystem.h>
#include <circle/net/in.h>
#include <assert.h>

LOGMODULE ("udpmididevice");

// Sending from the device's task: at most this long a turn
static const unsigned SendPassUs = 2000;

// A UDP datagram over a frame (about 1.5 KB) is not sent: a longer message
// goes in parts this size (the receiver's parser joins them)
static const size_t DatagramSize = 1000;

CNetMIDIDevice::CNetMIDIDevice (CMiniDexed *pSynthesizer, const char *pName)
:	CMIDIDevice (pSynthesizer, SendQueued | TrackHeld | Network | Bytes)
{
	AddDevice (pName);
}

// (a stream: a SysEx may come in segments, a datagram may hold several messages or part of one)
void CNetMIDIDevice::OnMIDIData (const u8 *pData, size_t nSize)
{
	HandleRaw (pData, nSize);
}

void CNetMIDIDevice::OnMIDIPoll (void)
{
	ProcessSend (SendPassUs);
	ProcessSensing ();
}

void CNetMIDIDevice::OnMIDISessionEnd (void)
{
	InputLost ();
}

CRTPMIDIDevice::CRTPMIDIDevice (CMiniDexed *pSynthesizer)
:	CNetMIDIDevice (pSynthesizer, "rtp"),
	m_pParticipant (nullptr)
{
}

CRTPMIDIDevice::~CRTPMIDIDevice (void)
{
	delete m_pParticipant;
}

bool CRTPMIDIDevice::Start (const char *pName, u16 nPort)
{
	if (m_pParticipant != nullptr)
	{
		return true;
	}
	m_SessionName = pName;
	m_pParticipant = new CAppleMIDIParticipant (&m_Random, this, m_SessionName);
	if (!m_pParticipant->Initialize (nPort))
	{
		LOGERR ("Failed to init RTP listener");
		m_pParticipant = nullptr;	// (a task never started cannot be deleted: Circle asserts. It stays, suspended)
		return false;
	}
	LOGNOTE ("RTP Listener initialized");
	return true;
}

// (no session: not sent, silently)
void CRTPMIDIDevice::Transmit (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	assert (m_pParticipant != nullptr);
	m_pParticipant->SendMIDIToHost (pMessage, nLength);
}

CUDPMIDIDevice::CUDPMIDIDevice (CMiniDexed *pSynthesizer)
:	CNetMIDIDevice (pSynthesizer, "udp"),
	m_pReceiver (nullptr),
	m_pSendSocket (nullptr),
	m_nDestPort (0)
{
}

CUDPMIDIDevice::~CUDPMIDIDevice (void)
{
	delete m_pReceiver;
	delete m_pSendSocket;
}

bool CUDPMIDIDevice::Start (u16 nPort, u32 nSendIP)
{
	if (m_pReceiver != nullptr)
	{
		return true;
	}
	m_pReceiver = new CUDPMIDIReceiver (this);
	if (!m_pReceiver->Initialize (nPort))
	{
		LOGERR ("Failed to init UDP MIDI receiver");
		m_pReceiver = nullptr;		// (a task never started cannot be deleted: Circle asserts. It stays, suspended)
		return false;
	}
	LOGNOTE ("UDP MIDI receiver initialized");

	m_DestAddress.Set (nSendIP);
	m_nDestPort = nPort;
	CString IPAddressString;
	m_DestAddress.Format (&IPAddressString);

	// address 0.0.0.0 disables transmit
	if (!m_DestAddress.IsNull ())
	{
		m_pSendSocket = new CSocket (CNetSubSystem::Get (), IPPROTO_UDP);
		m_pSendSocket->Connect (m_DestAddress, m_nDestPort);
		m_pSendSocket->SetOptionBroadcast (TRUE);

		LOGNOTE ("UDP MIDI sender initialized. target is %s",
			 (const char *) IPAddressString);
	}
	else
	{
		LOGNOTE ("UDP MIDI sender disabled. target was %s",
			 (const char *) IPAddressString);
	}

	return true;
}

// (a failure is the network's or the peer's: debug level)
void CUDPMIDIDevice::Transmit (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (m_pSendSocket == nullptr)
	{
		return;
	}

	while (nLength > 0)
	{
		size_t nPart = nLength > DatagramSize ? DatagramSize : nLength;
		if (m_pSendSocket->SendTo (pMessage, nPart, MSG_DONTWAIT, m_DestAddress, m_nDestPort) < 0)
		{
			LOGDBG ("Failed to send %u bytes to UDP MIDI host", (unsigned) nPart);
			return;
		}
		pMessage += nPart;
		nLength -= nPart;
	}
}
