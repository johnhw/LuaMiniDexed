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

#include <circle/logger.h>
#include <cstring>
#include "udpmididevice.h"
#include <assert.h>
#include <circle/net/netsubsystem.h>
#include <circle/net/in.h>

#define VIRTUALCABLE 0

LOGMODULE("udpmididevice");

CUDPMIDIDevice::CUDPMIDIDevice (CMiniDexed *pSynthesizer,
				      CConfig *pConfig)
:	CMIDIDevice (pSynthesizer, pConfig),
	m_pSynthesizer (pSynthesizer),
	m_pConfig (pConfig),
	m_Parser (MessageHandler, this)
{
	AddDevice ("udp");
}

CUDPMIDIDevice::~CUDPMIDIDevice (void)
{
	//m_pSynthesizer = 0;
}

boolean CUDPMIDIDevice::Initialize (void)
{
	if (m_pConfig->GetRTPMIDIEnabled())
	{
		m_pAppleMIDIParticipant = new CAppleMIDIParticipant(&m_Random, this, m_pConfig->GetNetworkHostname());
		if (!m_pAppleMIDIParticipant->Initialize())
		{
			LOGERR("Failed to init RTP listener");
			delete m_pAppleMIDIParticipant;
			m_pAppleMIDIParticipant = nullptr;
		}
		else
			LOGNOTE("RTP Listener initialized");
	}
	else
		LOGNOTE("RTP-MIDI not started (network.rtp_midi = false)");

	if (m_pConfig->GetUDPMIDIEnabled())
	{
		m_pUDPMIDIReceiver = new CUDPMIDIReceiver(this);
		if (!m_pUDPMIDIReceiver->Initialize(m_pConfig->GetUDPMIDIPort()))
		{
			LOGERR("Failed to init UDP MIDI receiver");
			delete m_pUDPMIDIReceiver;
			m_pUDPMIDIReceiver = nullptr;
		}
		else
			LOGNOTE("UDP MIDI receiver initialized");

		// UDP MIDI send socket setup (default: broadcast, to the port
		// it receives on: network.udp_midi_port)
		m_UDPDestAddress.Set(0xFFFFFFFF); // Broadcast by default
		m_UDPDestPort = m_pConfig->GetUDPMIDIPort();
		if (m_pConfig->GetUDPMIDIIPAddress().IsSet())
		{
			m_UDPDestAddress.Set( m_pConfig->GetUDPMIDIIPAddress() );
		}
		CString IPAddressString;
		m_UDPDestAddress.Format(&IPAddressString);

		// address 0.0.0.0 disables transmit
		if (!m_UDPDestAddress.IsNull())
		{
			CNetSubSystem* pNet = CNetSubSystem::Get();
			m_pUDPSendSocket = new CSocket(pNet, IPPROTO_UDP);
			m_pUDPSendSocket->Connect(m_UDPDestAddress, m_UDPDestPort);
			m_pUDPSendSocket->SetOptionBroadcast(TRUE);

			LOGNOTE("UDP MIDI sender initialized. target is %s",
					(const char*)IPAddressString);
		}
		else
			LOGNOTE("UDP MIDI sender disabled. target was %s",
					(const char*)IPAddressString);

	}
	else
		LOGNOTE("UDP MIDI is disabled in configuration");

	return true;
}

// Methods to handle MIDI events

// RTP-MIDI gives the MIDI byte stream (applemidi.cpp): parsed as UDP
// MIDI's is, which joins a SysEx sent in segments
void CUDPMIDIDevice::OnAppleMIDIDataReceived(const u8* pData, size_t nSize)
{
	HandleRaw (MD_EV_BYTES, pData, nSize);
}

void CUDPMIDIDevice::OnAppleMIDIConnect(const CIPAddress* pIPAddress, const char* pName)
{
	m_bIsAppleMIDIConnected = true;
	LOGNOTE("RTP Device connected");
}

void CUDPMIDIDevice::OnAppleMIDIDisconnect(const CIPAddress* pIPAddress, const char* pName)
{
	m_bIsAppleMIDIConnected = false;
	LOGNOTE("RTP Device disconnected");
}

void CUDPMIDIDevice::OnUDPMIDIDataReceived(const u8* pData, size_t nSize)
{
	HandleRaw (MD_EV_BYTES, pData, nSize);
}

void CUDPMIDIDevice::ParseRaw (const u8 *pData, size_t nLength)
{
	m_Parser.Parse (pData, nLength);
}

void CUDPMIDIDevice::MessageHandler (const u8 *pMessage, size_t nLength, void *pParam)
{
	static_cast<CUDPMIDIDevice *> (pParam)->MIDIMessageHandler (pMessage, nLength, VIRTUALCABLE);
}

void CUDPMIDIDevice::Send(const u8 *pMessage, size_t nLength, unsigned nCable)
{
    if (m_pAppleMIDIParticipant && m_bIsAppleMIDIConnected) {
	bool res = m_pAppleMIDIParticipant->SendMIDIToHost(pMessage, nLength);
        if (!res) {
            LOGERR("Failed to send %u bytes to RTP-MIDI host", (unsigned long) nLength);
	} else {
//		LOGDBG("Sent %u bytes to RTP-MIDI host", (unsigned long) nLength);
	}
    }

    if (m_pUDPSendSocket) {
        int res = m_pUDPSendSocket->SendTo(pMessage, nLength, 0, m_UDPDestAddress, m_UDPDestPort);
        if (res < 0) {
            LOGERR("Failed to send %u bytes to UDP MIDI host", (unsigned long) nLength);
        } else {
//            LOGDBG("Sent %u bytes to UDP MIDI host", (unsigned long) nLength);
        }
    }
}
