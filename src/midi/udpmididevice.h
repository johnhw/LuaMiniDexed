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
#include <circle/bcmrandom.h>
#include <circle/net/ipaddress.h>
#include <circle/net/socket.h>
#include <circle/string.h>
#include "net/applemidi.h"
#include "net/udpmidi.h"
#include "net/webmidi.h"

class CMiniDexed;

// A MIDI device on the network: what its service's task (net/) receives and
// sends. A thru route from USB (in the IRQ) never calls the network stack: Send only queues
class CNetMIDIDevice : protected CNetMIDIHandler, public CMIDIDevice
{
protected:
	CNetMIDIDevice (CMiniDexed *pSynthesizer, const char *pName);

private:
	void OnMIDIData (const u8 *pData, size_t nSize) override;
	void OnMIDIPoll (void) override;
	void OnMIDISessionEnd (void) override;
};

// RTP-MIDI (AppleMIDI), the device "rtp". A session that ends (BY, a
// time-out, the peer starting again) lets go of the notes it held.
class CRTPMIDIDevice : public CNetMIDIDevice
{
public:
	CRTPMIDIDevice (CMiniDexed *pSynthesizer);
	~CRTPMIDIDevice (void);

	// Under session name pName, on UDP ports nPort (control) and nPort + 1
	// (MIDI). False if it cannot listen. Started once; again: true.
	bool Start (const char *pName, u16 nPort);
	bool IsConnected (void) const	{ return m_pParticipant != 0 && m_pParticipant->IsConnected (); }

private:
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	CBcmRandomNumberGenerator m_Random;
	CString m_SessionName;		// (the participant keeps a pointer to it)
	CAppleMIDIParticipant *m_pParticipant;
};

// MIDI over UDP, the device "udp": received on a port, sent to an address
// at the same port
class CUDPMIDIDevice : public CNetMIDIDevice
{
public:
	CUDPMIDIDevice (CMiniDexed *pSynthesizer);
	~CUDPMIDIDevice (void);

	// Received on nPort and sent to nSendIP (0xFFFFFFFF: broadcast; 0: not
	// sent) at nPort. False if it cannot listen. Started once; again: true.
	bool Start (u16 nPort, u32 nSendIP);

private:
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	CUDPMIDIReceiver *m_pReceiver;
	CSocket *m_pSendSocket;
	CIPAddress m_DestAddress;
	u16 m_nDestPort;
};

// A page in a browser (net/webmidi.h), the device "web"
class CWebMIDIDevice : public CNetMIDIDevice
{
public:
	CWebMIDIDevice (CMiniDexed *pSynthesizer);
	~CWebMIDIDevice (void);

	// On TCP port nPort, for the pages of pOrigins. False if it cannot listen. Started once; again: true.
	bool Start (u16 nPort, const char *pOrigins);
	bool IsConnected (void) const	{ return m_pServer != 0 && m_pServer->IsConnected (); }

private:
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	CWebMIDIServer *m_pServer;
};

#endif
