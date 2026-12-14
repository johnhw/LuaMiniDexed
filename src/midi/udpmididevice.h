//
// udpmididevice.h
//
// Virtual midi device for data recieved on network 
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
#ifndef _udpmididevice_h
#define _udpmididevice_h

#include "mididevice.h"
#include "midiparser.h"
#include "luaapi.h"
#include "config.h"
#include "net/applemidi.h"
#include "net/udpmidi.h"
#include "midi.h"

class CMiniDexed;

class CUDPMIDIDevice : CAppleMIDIHandler, CUDPMIDIHandler, public CMIDIDevice
{
public:
	CUDPMIDIDevice (CMiniDexed *pSynthesizer, CConfig *pConfig);
	~CUDPMIDIDevice (void);

	boolean Initialize (void);
	virtual void OnAppleMIDIDataReceived(const u8* pData, size_t nSize) override;
	virtual void OnAppleMIDIConnect(const CIPAddress* pIPAddress, const char* pName) override;
	virtual void OnAppleMIDIDisconnect(const CIPAddress* pIPAddress, const char* pName) override;
	virtual void OnUDPMIDIDataReceived(const u8* pData, size_t nSize) override;
	virtual void Send(const u8 *pMessage, size_t nLength, unsigned nCable = 0) override;

protected:
	// UDP MIDI datagrams are a byte stream for CMIDIParser: a datagram may
	// hold several messages, or part of one (RTP-MIDI is parsed already)
	void ParseRaw (const u8 *pData, size_t nLength) override;
	unsigned GetRawKind (void) const override { return MD_EV_BYTES; }

private:
	static void MessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

private:
	CMiniDexed *m_pSynthesizer;
	CConfig *m_pConfig;
	CBcmRandomNumberGenerator m_Random;
	CAppleMIDIParticipant* m_pAppleMIDIParticipant = nullptr; // AppleMIDI participant (network.rtp_midi)
	bool m_bIsAppleMIDIConnected = false;
	CUDPMIDIReceiver* m_pUDPMIDIReceiver;
	CSocket* m_pUDPSendSocket = nullptr;
	CIPAddress m_UDPDestAddress;
	unsigned m_UDPDestPort = 0;	// network.udp_midi_port
	CIPAddress m_LastUDPSenderAddress;
	unsigned m_LastUDPSenderPort = 0;
	CMIDIParser m_Parser;		// last: it needs only this
};

#endif
