//
// udpmididevice.h
//
// The network MIDI devices: RTP-MIDI ("rtp") and MIDI over UDP ("udp")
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
#include <circle/bcmrandom.h>
#include <circle/net/ipaddress.h>
#include <circle/net/socket.h>
#include <circle/string.h>
#include "luaapi.h"
#include "net/applemidi.h"
#include "net/udpmidi.h"

class CMiniDexed;

// Each device has its own parser (running status and a SysEx in progress
// are one transport's) and sends from its own task: Send only queues, so
// that a thru route from USB (in the IRQ) never calls the network stack.

// RTP-MIDI (AppleMIDI), the device "rtp". A session that ends (BY, a
// time-out, the peer starting again) lets go of the notes it held.
class CRTPMIDIDevice : CAppleMIDIHandler, public CMIDIDevice
{
public:
	CRTPMIDIDevice (CMiniDexed *pSynthesizer);
	~CRTPMIDIDevice (void);

	// Under session name pName, on UDP ports nPort (control) and nPort + 1
	// (MIDI). False if it cannot listen. Started once; again: true.
	bool Start (const char *pName, u16 nPort);
	bool IsConnected (void) const	{ return m_pParticipant != 0 && m_pParticipant->IsConnected (); }

private:
	void OnAppleMIDIDataReceived (const u8 *pData, size_t nSize) override;
	void OnAppleMIDISessionEnd (void) override;
	void OnAppleMIDIPoll (void) override;

	// The command lists' bytes are a stream for CMIDIParser: it joins a
	// SysEx sent in segments
	void ParseRaw (const u8 *pData, size_t nLength) override;
	unsigned GetRawKind (void) const override { return MD_EV_BYTES; }
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	static void MessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

private:
	CBcmRandomNumberGenerator m_Random;
	CString m_SessionName;		// (the participant keeps a pointer to it)
	CAppleMIDIParticipant *m_pParticipant;
	CMIDIParser m_Parser;		// last: it needs only this
};

// MIDI over UDP, the device "udp": received on a port, sent to an address
// at the same port
class CUDPMIDIDevice : CUDPMIDIHandler, public CMIDIDevice
{
public:
	CUDPMIDIDevice (CMiniDexed *pSynthesizer);
	~CUDPMIDIDevice (void);

	// Received on nPort and sent to nSendIP (0xFFFFFFFF: broadcast; 0: not
	// sent) at nPort. False if it cannot listen. Started once; again: true.
	bool Start (u16 nPort, u32 nSendIP);

private:
	void OnUDPMIDIDataReceived (const u8 *pData, size_t nSize) override;
	void OnUDPMIDIPoll (void) override;

	// Datagrams are a byte stream for CMIDIParser: a datagram may hold
	// several messages, or part of one
	void ParseRaw (const u8 *pData, size_t nLength) override;
	unsigned GetRawKind (void) const override { return MD_EV_BYTES; }
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	static void MessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

private:
	CUDPMIDIReceiver *m_pReceiver;
	CSocket *m_pSendSocket;
	CIPAddress m_DestAddress;
	u16 m_nDestPort;
	CMIDIParser m_Parser;		// last: it needs only this
};

#endif
