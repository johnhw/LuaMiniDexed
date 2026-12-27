//
// applemidi.h
//
// mt32-pi - A baremetal MIDI synthesizer for Raspberry Pi
// Copyright (C) 2020-2023 Dale Whinham <daleyo@gmail.com>
//
// This file is part of mt32-pi.
//
// mt32-pi is free software: you can redistribute it and/or modify it under the
// terms of the GNU General Public License as published by the Free Software
// Foundation, either version 3 of the License, or (at your option) any later
// version.
//
// mt32-pi is distributed in the hope that it will be useful, but WITHOUT ANY
// WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
// FOR A PARTICULAR PURPOSE. See the GNU General Public License for more
// details.
//
// You should have received a copy of the GNU General Public License along with
// mt32-pi. If not, see <http://www.gnu.org/licenses/>.
//

#ifndef _applemidi_h
#define _applemidi_h

#include <circle/bcmrandom.h>
#include <circle/net/ipaddress.h>
#include <circle/net/socket.h>
#include <circle/sched/task.h>

// Called in the participant's task
class CAppleMIDIHandler
{
public:
	virtual void OnAppleMIDIDataReceived(const u8* pData, size_t nSize) = 0;
	// The session has ended (BY, a time-out, or the initiator starting
	// a new one): what it held down must be let go
	virtual void OnAppleMIDISessionEnd() = 0;
	// Each turn of the task: the time to send (SendMIDIToHost)
	virtual void OnAppleMIDIPoll() = 0;

protected:
	~CAppleMIDIHandler() = default;		// (nobody deletes one as such)
};

class CAppleMIDIParticipant : protected CTask
{
public:
	CAppleMIDIParticipant(CBcmRandomNumberGenerator* pRandom, CAppleMIDIHandler* pHandler, const char* pSessionName);
	virtual ~CAppleMIDIParticipant() override;

	// Control on nPort, MIDI on nPort + 1: false if either is not free
	bool Initialize(u16 nPort);

	virtual void Run() override;

public:
	// In the participant's task (OnAppleMIDIPoll). False (silently) if
	// no session is connected.
	bool SendMIDIToHost(const u8* pData, size_t nSize);
	bool IsConnected() const { return m_State == TState::Connected; }

private:
	// read in one scheduler round at most (the rest wait for the next)
	static const unsigned MaxPacketsPerRound = 32;

	void ControlInvitationState();
	void MIDIInvitationState();
	void ConnectedState();
	void EndSession();
	bool FromInitiator() const;
	bool InvitedAgain(const struct TAppleMIDISession& Packet);
	void Reset();

	bool SendPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort, const void* pData, size_t nSize);
	bool SendAcceptInvitationPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort);
	bool SendRejectInvitationPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort, u32 nInitiatorToken);
	bool SendSyncPacket(u64 nTimestamp1, u64 nTimestamp2);
	bool SendFeedbackPacket();
	bool SendCommands(const u8* pData, size_t nSize);

	CBcmRandomNumberGenerator* m_pRandom;

	// UDP sockets
	CSocket* m_pControlSocket;
	CSocket* m_pMIDISocket;

	// Foreign peers
	CIPAddress m_ForeignControlIPAddress;
	CIPAddress m_ForeignMIDIIPAddress;
	u16 m_nForeignControlPort;
	u16 m_nForeignMIDIPort;

	// Connected peer
	CIPAddress m_InitiatorIPAddress;
	u16 m_nInitiatorControlPort;
	u16 m_nInitiatorMIDIPort;

	// Socket receive buffers
	u8 m_ControlBuffer[FRAME_BUFFER_SIZE];
	u8 m_MIDIBuffer[FRAME_BUFFER_SIZE];

	int m_nControlResult;
	int m_nMIDIResult;

	// Callback handler
	CAppleMIDIHandler* m_pHandler;

	// Participant state machine
	enum class TState
	{
		ControlInvitation,
		MIDIInvitation,
		Connected
	};

	TState m_State;

	u32 m_nInitiatorToken = 0;
	u32 m_nInitiatorSSRC = 0;
	u32 m_nSSRC = 0;

	u64 m_nLastHeardTime = 0;
	bool m_bForgotten = false;	// (timed out: the initiator's details are kept)

	u16 m_nSequence = 0;		// the initiator's last packet's
	bool m_bSequenceKnown = false;	// (a packet seen this session: M12)
	u16 m_nSendSequence = 0;	// our packets'
	u16 m_nLastFeedbackSequence = 0;
	u64 m_nLastFeedbackTime = 0;

	const char* m_pSessionName;
};

#endif
