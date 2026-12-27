//
// applemidi.cpp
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

#include <circle/logger.h>
#include <circle/macros.h>
#include <circle/net/in.h>
#include <circle/net/netsubsystem.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <circle/util.h>

#include "applemidi.h"
#include "midiparser.h"
#include "rtpjournal.h"

// MiniDexed: a peer that comes back is let in at once; long SysEx sent in
// segments; input from outside logged at debug level.

#define htons(VALUE)  le2be16(VALUE)
#define htonl(VALUE)  le2be32(VALUE)
#define htonll(VALUE) __builtin_bswap64(VALUE)
#define ntohs(VALUE)  be2le16(VALUE)
#define ntohl(VALUE)  be2le32(VALUE)
#define ntohll(VALUE) __builtin_bswap64(VALUE)

LOGMODULE("applemidi");

// A SysEx in segments goes on in the next packet (one session at a time)
static bool s_bSysExGoing = false;	// (until a message, a lost packet or the session ends it)

constexpr u16 AppleMIDISignature = 0xFFFF;
constexpr u8 AppleMIDIVersion    = 2;

constexpr u8 RTPMIDIPayloadType = 0x61;
constexpr u8 RTPMIDIVersion     = 2;

// Arbitrary value
constexpr size_t MaxNameLength = 256;

// Timeout period for invitation (5 seconds in 100 microsecond units)
constexpr unsigned int InvitationTimeout = 5 * 10000;

// A session from which nothing came for this long is over (90 seconds in 100
// microsecond units: a sync is asked for once a minute at least, and may be late)
constexpr unsigned int SyncTimeout = 90 * 10000;

// After this long without a word (15 seconds: the usual clients sync every
// 10) another program of the same computer may take the session's place
constexpr unsigned int SilentTimeout = 15 * 10000;

// Receiver feedback packet frequency (1 second in 100 microsecond units)
constexpr unsigned int ReceiverFeedbackPeriod = 1 * 10000;

// A SysEx longer than this is sent in segments, one a packet (RFC 6295
// 3.2): a UDP packet over a frame (about 1.5 KB) is not sent at all
constexpr size_t SegmentSize = 1000;

constexpr u16 CommandWord(const char Command[2]) { return Command[0] << 8 | Command[1]; }

enum TAppleMIDICommand : u16
{
	Invitation         = CommandWord("IN"),
	InvitationAccepted = CommandWord("OK"),
	InvitationRejected = CommandWord("NO"),
	Sync               = CommandWord("CK"),
	ReceiverFeedback   = CommandWord("RS"),
	EndSession         = CommandWord("BY"),
};

struct TAppleMIDISession
{
	u16 nSignature;
	u16 nCommand;
	u32 nVersion;
	u32 nInitiatorToken;
	u32 nSSRC;
	char Name[MaxNameLength];
}
PACKED;

// The Name field is optional
constexpr size_t NamelessSessionPacketSize = sizeof(TAppleMIDISession) - sizeof(TAppleMIDISession::Name);

struct TAppleMIDISync
{
	u16 nSignature;
	u16 nCommand;
	u32 nSSRC;
	u8 nCount;
	u8 Padding[3];
	u64 Timestamps[3];
}
PACKED;

struct TAppleMIDIReceiverFeedback
{
	u16 nSignature;
	u16 nCommand;
	u32 nSSRC;
	u32 nSequence;
}
PACKED;

struct TRTPMIDI
{
	u16 nFlags;
	u16 nSequence;
	u32 nTimestamp;
	u32 nSSRC;
}
PACKED;

u64 GetSyncClock()
{
	// (64 bits: the 32-bit clock wraps every 71.6 minutes, which looked
	// like the initiator timing out)
	static const u64 nStartTime = CTimer::GetClockTicks64();
	const u64 nMicrosSinceEpoch = CTimer::GetClockTicks64();

	// Units of 100 microseconds
	return (nMicrosSinceEpoch - nStartTime ) / 100;
}

// An invitation (IN) or the end of a session (BY)
bool ParseSessionPacket(const u8* pBuffer, size_t nSize, TAppleMIDICommand Command, TAppleMIDISession* pOutPacket)
{
	const TAppleMIDISession* const pInPacket = reinterpret_cast<const TAppleMIDISession*>(pBuffer);

	if (nSize < NamelessSessionPacketSize)
		return false;

	pOutPacket->nSignature = ntohs(pInPacket->nSignature);
	pOutPacket->nCommand = ntohs(pInPacket->nCommand);
	pOutPacket->nVersion = ntohl(pInPacket->nVersion);
	if (pOutPacket->nSignature != AppleMIDISignature || pOutPacket->nCommand != Command
	    || pOutPacket->nVersion != AppleMIDIVersion)
		return false;

	pOutPacket->nInitiatorToken = ntohl(pInPacket->nInitiatorToken);
	pOutPacket->nSSRC = ntohl(pInPacket->nSSRC);

	// (the name as sent, but never past the packet, and always ended)
	size_t nName = nSize - NamelessSessionPacketSize;
	if (nName > sizeof(pOutPacket->Name) - 1)
		nName = sizeof(pOutPacket->Name) - 1;
	memcpy(pOutPacket->Name, pInPacket->Name, nName);
	pOutPacket->Name[nName] = '\0';
	if (pOutPacket->Name[0] == '\0')
		strcpy(pOutPacket->Name, "<unknown>");

	return true;
}

bool ParseSyncPacket(const u8* pBuffer, size_t nSize, TAppleMIDISync* pOutPacket)
{
	const TAppleMIDISync* const pInPacket = reinterpret_cast<const TAppleMIDISync*>(pBuffer);

	if (nSize < sizeof(TAppleMIDISync))
		return false;

	const u32 nSignature = ntohs(pInPacket->nSignature);
	if (nSignature != AppleMIDISignature)
		return false;

	const u32 nCommand = ntohs(pInPacket->nCommand);
	if (nCommand != Sync)
		return false;

	pOutPacket->nSignature = nSignature;
	pOutPacket->nCommand = nCommand;
	pOutPacket->nSSRC = ntohl(pInPacket->nSSRC);
	pOutPacket->nCount = pInPacket->nCount;
	pOutPacket->Timestamps[0] = ntohll(pInPacket->Timestamps[0]);
	pOutPacket->Timestamps[1] = ntohll(pInPacket->Timestamps[1]);
	pOutPacket->Timestamps[2] = ntohll(pInPacket->Timestamps[2]);

	return true;
}

// The MIDI command list of an RTP-MIDI packet (RFC 6295), given on as the
// MIDI byte stream it stands for: the handler's parser (CMIDIParser) joins
// it into messages, a SysEx sent in segments too. Every length is checked
// against the section: a damaged or hostile packet ends the parse, it
// never reads past the packet nor loops.
bool ParseMIDICommandSection(const u8* pBuffer, size_t nSize, CAppleMIDIHandler* pHandler)
{
	// Must have at least a header byte and a single status byte
	if (nSize < 2)
		return false;

	const u8 nMIDIHeader = pBuffer[0];
	const u8* p = pBuffer + 1;
	size_t nBytesRemaining = nSize - 1;

	// Lower 4 bits of the header is length; if the B flag is set, 12 bits
	size_t nMIDICommandLength = nMIDIHeader & 0x0F;
	if (nMIDIHeader & (1 << 7))
	{
		nMIDICommandLength = (nMIDICommandLength << 8) | p[0];
		++p;
		--nBytesRemaining;
	}

	if (nMIDICommandLength > nBytesRemaining)
	{
		LOGDBG("Invalid MIDI command length");
		return false;
	}

	const u8* const pEnd = p + nMIDICommandLength;
	u8 nRunningStatus = 0;
	bool bFirst = true;
	while (p < pEnd)
	{
		// A delta time before each command, but the first unless the Z
		// flag is set: 1 to 4 bytes, the last without its top bit
		if (!bFirst || (nMIDIHeader & (1 << 5)))
		{
			for (unsigned i = 0; i < 4 && p < pEnd; i++)
			{
				if ((*p++ & 0x80) == 0)
					break;
			}

			if (p >= pEnd)
				break;
		}
		bFirst = false;

		u8 nByte = *p;

		// System Real-Time: one byte
		if (nByte >= 0xF8)
		{
			++p;
			if (nByte != 0xF9 && nByte != 0xFD)
				pHandler->OnAppleMIDIDataReceived(&nByte, 1);
			continue;
		}

		// SysEx, or a segment of one: F0 ... F7 (whole), F0 ... F0 (the
		// first), F7 ... F0 (a middle one), F7 ... F7 (the last), F7 ... F4
		// (cancelled)
		if (nByte == 0xF0 || nByte == 0xF7)
		{
			const u8* q = p + 1;
			while (q < pEnd && *q != 0xF0 && *q != 0xF7 && *q != 0xF4)
				++q;
			const u8 nTail = q < pEnd ? *q : 0;
			// A segment after the first (F7 ...) whose SysEx did not
			// begin here (its first segment lost): dropped, as its
			// bytes alone would be taken as data of the last status
			// (notes, that never end)
			const bool bOrphan = nByte == 0xF7 && !s_bSysExGoing;
			if (bOrphan)
				LOGDBG("SysEx segment without its start: dropped");
			if (nByte == 0xF0)
				pHandler->OnAppleMIDIDataReceived(p, 1);
			if (!bOrphan && nTail != 0xF4 && q > p + 1)
				pHandler->OnAppleMIDIDataReceived(p + 1, q - (p + 1));
			if (!bOrphan && nTail == 0xF7)
				pHandler->OnAppleMIDIDataReceived(q, 1);
			// (going on: it ends in F0, or the packet ends first)
			s_bSysExGoing = !bOrphan && (nTail == 0xF0 || nTail == 0);
			nRunningStatus = 0;
			p = q < pEnd ? q + 1 : pEnd;
			continue;
		}

		u8 nStatus;
		if (nByte & 0x80)
		{
			nStatus = nByte;
			nRunningStatus = nByte < 0xF0 ? nByte : 0;
			++p;
		}
		else if (nRunningStatus)
		{
			nStatus = nRunningStatus;
		}
		else
		{
			// a data byte without a status: not a command
			LOGDBG("MIDI command without a status");
			return false;
		}

		const int nDataBytes = CMIDIParser::DataBytes(nStatus);
		const size_t nData = nDataBytes > 0 ? nDataBytes : 0;	// (F4, F5: the parser drops them)
		if ((size_t) (pEnd - p) < nData)
		{
			LOGDBG("MIDI command cut short");
			return false;
		}

		u8 Message[3] = { nStatus, 0, 0 };
		for (size_t i = 0; i < nData; i++)
		{
			if (p[i] & 0x80)
			{
				LOGDBG("MIDI command with a status byte for data");
				return false;
			}
			Message[1 + i] = p[i];
		}
		p += nData;
		s_bSysExGoing = false;		// (its end was lost)
		pHandler->OnAppleMIDIDataReceived(Message, 1 + nData);
	}

	return true;
}

static void FromJournal(const u8 Message[3], void* pParam)
{
	static_cast<CAppleMIDIHandler*>(pParam)->OnAppleMIDIDataReceived(Message, 1 + CMIDIParser::DataBytes(Message[0]));
}

// Where the recovery journal starts in a MIDI command section (nullptr: none)
static const u8* JournalOf(const u8* pBuffer, size_t nSize, size_t* pJournalSize)
{
	if (nSize < 1 || !(pBuffer[0] & 0x40))		// J
		return nullptr;
	size_t nHeader = 1, nLength = pBuffer[0] & 0x0F;
	if (pBuffer[0] & 0x80)				// B
	{
		if (nSize < 2)
			return nullptr;
		nLength = (nLength << 8) | pBuffer[1];
		nHeader = 2;
	}
	if (nHeader + nLength >= nSize)
		return nullptr;
	*pJournalSize = nSize - nHeader - nLength;
	return pBuffer + nHeader + nLength;
}

bool ParseMIDIPacket(const u8* pBuffer, size_t nSize, TRTPMIDI* pOutPacket, CAppleMIDIHandler* pHandler,
		     int nExpectedSequence)
{
	assert(pHandler != nullptr);

	// Check size (RTP-MIDI header plus MIDI command section header)
	if (nSize < sizeof(TRTPMIDI) + 1)
		return false;

	const TRTPMIDI* const pInPacket = reinterpret_cast<const TRTPMIDI*>(pBuffer);
	const u16 nRTPFlags = ntohs(pInPacket->nFlags);

	// Check version
	if (((nRTPFlags >> 14) & 0x03) != RTPMIDIVersion)
		return false;

	// Ensure no CSRC identifiers
	if (((nRTPFlags >> 8) & 0x0F) != 0)
		return false;

	// Check payload type (7 bits: the 8th is the marker, which some set)
	if ((nRTPFlags & 0x7F) != RTPMIDIPayloadType)
		return false;

	pOutPacket->nFlags = nRTPFlags;
	pOutPacket->nSequence = ntohs(pInPacket->nSequence);
	pOutPacket->nSSRC = ntohl(pInPacket->nSSRC);	// (the time stamp is not used)

	// RTP-MIDI variable-length header
	const u8* const pMIDICommandSection = pBuffer + sizeof(TRTPMIDI);
	size_t nRemaining = nSize - sizeof(TRTPMIDI);

	// A packet late or repeated (UDP over Wi-Fi: up to 256 behind) is
	// dropped, and the sequence kept: a note on played after its note off,
	// which came before it, hung. From further behind: a new count, taken.
	const u16 nAhead = (u16) (pOutPacket->nSequence - (u16) nExpectedSequence);
	if (nExpectedSequence >= 0 && nAhead >= 0xFF00)
	{
		LOGDBG("Packet %u late or repeated: dropped", pOutPacket->nSequence);
		pOutPacket->nSequence = (u16) (nExpectedSequence - 1);
		return true;
	}

	// (the rest of a SysEx whose middle was lost is dropped: taken, it was
	// a SysEx with a hole, or notes that never end)
	if (nExpectedSequence < 0 || nAhead != 0)
		s_bSysExGoing = false;

	// a packet ahead of the one expected: some were lost
	if (nExpectedSequence >= 0 && nAhead != 0 && nAhead < 0x8000)
	{
		size_t nJournal = 0;
		const u8* pJournal = JournalOf(pMIDICommandSection, nRemaining, &nJournal);
		if (pJournal != nullptr)
		{
			unsigned nMessages = RTPJournalRecover(pJournal, nJournal, FromJournal, pHandler);
			if (nMessages != 0)
				LOGDBG("Packets lost: %u messages from the journal", nMessages);
		}
	}

	return ParseMIDICommandSection(pMIDICommandSection, nRemaining, pHandler);
}

CAppleMIDIParticipant::CAppleMIDIParticipant(CBcmRandomNumberGenerator* pRandom, CAppleMIDIHandler* pHandler, const char* pSessionName)
	: CTask(TASK_STACK_SIZE, true),

	  m_pRandom(pRandom),

	  m_pControlSocket(nullptr),
	  m_pMIDISocket(nullptr),

	  m_nForeignControlPort(0),
	  m_nForeignMIDIPort(0),
	  m_nInitiatorControlPort(0),
	  m_nInitiatorMIDIPort(0),
	  m_ControlBuffer{0},
	  m_MIDIBuffer{0},

	  m_nControlResult(0),
	  m_nMIDIResult(0),

	  m_pHandler(pHandler),

	  m_State(TState::ControlInvitation),

	  m_pSessionName(pSessionName)
{
}

CAppleMIDIParticipant::~CAppleMIDIParticipant()
{
	if (m_pControlSocket)
		delete m_pControlSocket;

	if (m_pMIDISocket)
		delete m_pMIDISocket;
}

bool CAppleMIDIParticipant::Initialize(u16 nPort)
{
	assert(m_pControlSocket == nullptr);
	assert(m_pMIDISocket == nullptr);

	CNetSubSystem* const pNet = CNetSubSystem::Get();

	if ((m_pControlSocket = new CSocket(pNet, IPPROTO_UDP)) == nullptr)
		return false;

	if ((m_pMIDISocket = new CSocket(pNet, IPPROTO_UDP)) == nullptr)
		return false;

	if (m_pControlSocket->Bind(nPort) != 0)
	{
		LOGERR("Couldn't bind to port %u", nPort);
		return false;
	}

	if (m_pMIDISocket->Bind(nPort + 1) != 0)
	{
		LOGERR("Couldn't bind to port %u", nPort + 1);
		return false;
	}

	// We started as a suspended task; run now that initialization is successful
	Start();

	return true;
}

void CAppleMIDIParticipant::Run()
{
	assert(m_pControlSocket != nullptr);
	assert(m_pMIDISocket != nullptr);

	CScheduler* const pScheduler = CScheduler::Get();

	while (true)
	{
		// Every packet waiting is read, up to MaxPacketsPerRound, and
		// the state runs once a round even with none (its timeouts):
		// one a round let a dense stream back up, late by the queue's
		// length. (An error is an ICMP answer to a packet of ours: the
		// peer's.)
		for (unsigned i = 0; i < MaxPacketsPerRound; i++)
		{
			if ((m_nControlResult = m_pControlSocket->ReceiveFrom(m_ControlBuffer, sizeof(m_ControlBuffer), MSG_DONTWAIT, &m_ForeignControlIPAddress, &m_nForeignControlPort)) < 0)
				LOGDBG("Control socket receive error: %d", m_nControlResult);

			if ((m_nMIDIResult = m_pMIDISocket->ReceiveFrom(m_MIDIBuffer, sizeof(m_MIDIBuffer), MSG_DONTWAIT, &m_ForeignMIDIIPAddress, &m_nForeignMIDIPort)) < 0)
				LOGDBG("MIDI socket receive error: %d", m_nMIDIResult);

			switch (m_State)
			{
			case TState::ControlInvitation:
				ControlInvitationState();
				break;

			case TState::MIDIInvitation:
				MIDIInvitationState();
				break;

			case TState::Connected:
				ConnectedState();
				break;
			}

			if (m_nControlResult <= 0 && m_nMIDIResult <= 0)
				break;
		}

		m_pHandler->OnAppleMIDIPoll();

		// Allow other tasks to run
		pScheduler->Yield();
	}
}

void CAppleMIDIParticipant::ControlInvitationState()
{
	TAppleMIDISession SessionPacket;

	// The session that ended as nothing came any more (the Wi-Fi gone for
	// a while) goes on when its initiator is heard again: it may not know
	// of the end, and it would play into nothing
	if (m_bForgotten && FromInitiator())
	{
		LOGNOTE("The initiator is back: its session goes on");
		m_bForgotten = false;
		m_nLastHeardTime = GetSyncClock();
		m_State = TState::Connected;
		ConnectedState();
		return;
	}

	if (m_nControlResult <= 0)
		return;

	if (!ParseSessionPacket(m_ControlBuffer, m_nControlResult, Invitation, &SessionPacket))
	{
		// (a peer that still thinks it is connected: after a reboot, say)
		LOGDBG("Unexpected packet");
		return;
	}

	if (m_bForgotten)
		Reset();

	// Store initiator details
	m_InitiatorIPAddress.Set(m_ForeignControlIPAddress);
	m_nInitiatorControlPort = m_nForeignControlPort;
	m_nInitiatorToken = SessionPacket.nInitiatorToken;
	m_nInitiatorSSRC = SessionPacket.nSSRC;

	// Generate random SSRC and accept
	m_nSSRC = m_pRandom->GetNumber();
	if (!SendAcceptInvitationPacket(m_pControlSocket, &m_InitiatorIPAddress, m_nInitiatorControlPort))
	{
		LOGDBG("Couldn't accept control invitation");
		return;
	}

	m_nLastHeardTime = GetSyncClock();
	m_State = TState::MIDIInvitation;
}

void CAppleMIDIParticipant::MIDIInvitationState()
{
	TAppleMIDISession SessionPacket;

	if (m_nControlResult > 0)
	{
		if (ParseSessionPacket(m_ControlBuffer, m_nControlResult, Invitation, &SessionPacket))
		{
			if (InvitedAgain(SessionPacket))
			{
				Reset();
				ControlInvitationState();
				return;
			}
		}
	}

	if (m_nMIDIResult > 0)
	{
		if (!ParseSessionPacket(m_MIDIBuffer, m_nMIDIResult, Invitation, &SessionPacket))
		{
			LOGDBG("Unexpected packet");
			return;
		}

		// Unexpected peer; reject invitation
		if (m_ForeignMIDIIPAddress != m_InitiatorIPAddress)
		{
			SendRejectInvitationPacket(m_pMIDISocket, &m_ForeignMIDIIPAddress, m_nForeignMIDIPort, SessionPacket.nInitiatorToken);
			return;
		}

		m_nInitiatorMIDIPort = m_nForeignMIDIPort;

		if (SendAcceptInvitationPacket(m_pMIDISocket, &m_InitiatorIPAddress, m_nInitiatorMIDIPort))
		{
			CString IPAddressString;
			m_InitiatorIPAddress.Format(&IPAddressString);
			LOGNOTE("Connection to %s (%s) established", SessionPacket.Name, static_cast<const char*>(IPAddressString));
			m_nLastHeardTime = GetSyncClock();
			m_State = TState::Connected;
		}
		else
		{
			LOGDBG("Couldn't accept MIDI invitation");
			Reset();
		}
	}

	// Timeout
	else if ((GetSyncClock() - m_nLastHeardTime) > InvitationTimeout)
	{
		LOGNOTE("MIDI port invitation timed out");
		Reset();
	}
}

void CAppleMIDIParticipant::ConnectedState()
{
	TAppleMIDISession SessionPacket;
	TRTPMIDI MIDIPacket;
	TAppleMIDISync SyncPacket;

	if (m_nControlResult > 0)
	{
		if (ParseSessionPacket(m_ControlBuffer, m_nControlResult, TAppleMIDICommand::EndSession, &SessionPacket))
		{
			if (m_ForeignControlIPAddress == m_InitiatorIPAddress &&
				m_nForeignControlPort == m_nInitiatorControlPort &&
				SessionPacket.nSSRC == m_nInitiatorSSRC)
			{
				LOGNOTE("Initiator ended session");
				EndSession();
				return;
			}
		}
		else if (ParseSessionPacket(m_ControlBuffer, m_nControlResult, Invitation, &SessionPacket))
		{
			// (its session ended without BY: it slept, restarted, lost
			// the Wi-Fi)
			if (InvitedAgain(SessionPacket))
			{
				LOGNOTE("Initiator started a new session");
				EndSession();
				ControlInvitationState();
				return;
			}
		}
	}

	if (m_nMIDIResult > 0)
	{
		if (m_ForeignMIDIIPAddress != m_InitiatorIPAddress || m_nForeignMIDIPort != m_nInitiatorMIDIPort)
			LOGDBG("Unexpected packet");
		else if (ParseMIDIPacket(m_MIDIBuffer, m_nMIDIResult, &MIDIPacket, m_pHandler,
					 m_bSequenceKnown ? (u16) (m_nSequence + 1) : -1))
		{
			m_nSequence = MIDIPacket.nSequence;
			m_bSequenceKnown = true;
			m_nLastHeardTime = GetSyncClock();	// (it plays: it is there)
		}
		else if (ParseSyncPacket(m_MIDIBuffer, m_nMIDIResult, &SyncPacket))
		{
			if (SyncPacket.nSSRC == m_nInitiatorSSRC && (SyncPacket.nCount == 0 || SyncPacket.nCount == 2))
			{
				if (SyncPacket.nCount == 0)
					SendSyncPacket(SyncPacket.Timestamps[0], GetSyncClock());

				m_nLastHeardTime = GetSyncClock();
			}
			else
			{
				LOGDBG("Unexpected sync packet");
			}
		}
		// The initiator's second invitation again: our answer was lost,
		// and without one it gives up
		else if (   ParseSessionPacket(m_MIDIBuffer, m_nMIDIResult, Invitation, &SessionPacket)
			 && SessionPacket.nInitiatorToken == m_nInitiatorToken)
			SendAcceptInvitationPacket(m_pMIDISocket, &m_InitiatorIPAddress, m_nInitiatorMIDIPort);
	}

	const u64 nTicks = GetSyncClock();

	if ((nTicks - m_nLastFeedbackTime) > ReceiverFeedbackPeriod)
	{
		if (m_nSequence != m_nLastFeedbackSequence)
		{
			SendFeedbackPacket();
			m_nLastFeedbackSequence = m_nSequence;
		}
		m_nLastFeedbackTime = nTicks;
	}

	if ((nTicks - m_nLastHeardTime) > SyncTimeout)
	{
		LOGNOTE("Initiator timed out");
		s_bSysExGoing = false;
		m_pHandler->OnAppleMIDISessionEnd();
		m_State = TState::ControlInvitation;
		m_bSequenceKnown = false;
		m_bForgotten = true;
	}
}

// Is the packet on the MIDI port the initiator's: from its address, with its SSRC?
bool CAppleMIDIParticipant::FromInitiator() const
{
	if (m_nMIDIResult < static_cast<int>(sizeof(TRTPMIDI)) || m_ForeignMIDIIPAddress != m_InitiatorIPAddress
	    || m_nForeignMIDIPort != m_nInitiatorMIDIPort)
		return false;

	const TAppleMIDISync* const pSync = reinterpret_cast<const TAppleMIDISync*>(m_MIDIBuffer);
	const TRTPMIDI* const pMIDI = reinterpret_cast<const TRTPMIDI*>(m_MIDIBuffer);
	const bool bSync = ntohs(pSync->nSignature) == AppleMIDISignature;
	return ntohl(bSync ? pSync->nSSRC : pMIDI->nSSRC) == m_nInitiatorSSRC;
}

// An invitation on the control port while there is a session, or one begins.
// True: a new session is to take its place, the initiator's own. Else it is
// answered here.
bool CAppleMIDIParticipant::InvitedAgain(const TAppleMIDISession& Packet)
{
	const bool bHost = m_ForeignControlIPAddress == m_InitiatorIPAddress;
	const bool bPort = bHost && m_nForeignControlPort == m_nInitiatorControlPort;

	// This session's again, late or repeated on the way: the same answer
	if (bPort && Packet.nSSRC == m_nInitiatorSSRC && Packet.nInitiatorToken == m_nInitiatorToken)
	{
		SendAcceptInvitationPacket(m_pControlSocket, &m_InitiatorIPAddress, m_nInitiatorControlPort);
		return false;
	}

	// From another port it may be a second program of that computer, which
	// must not cut the first one off
	if (bPort || (bHost && GetSyncClock() - m_nLastHeardTime > SilentTimeout))
		return true;

	SendRejectInvitationPacket(m_pControlSocket, &m_ForeignControlIPAddress, m_nForeignControlPort, Packet.nInitiatorToken);
	return false;
}

// A connected session has ended: the handler lets go of what it held
void CAppleMIDIParticipant::EndSession()
{
	s_bSysExGoing = false;
	m_pHandler->OnAppleMIDISessionEnd();
	Reset();
}

void CAppleMIDIParticipant::Reset()
{
	m_State = TState::ControlInvitation;

	m_nInitiatorToken = 0;
	m_nInitiatorSSRC = 0;
	m_nSSRC = 0;

	m_nLastHeardTime = 0;
	m_bForgotten = false;

	m_nSequence = 0;
	m_bSequenceKnown = false;
	m_nSendSequence = 0;
	m_nLastFeedbackSequence = 0;
	m_nLastFeedbackTime = 0;
}

// (a failure is the peer's absence, or a full queue: logged at debug level)
bool CAppleMIDIParticipant::SendPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort, const void* pData, size_t nSize)
{
	const int nResult = pSocket->SendTo(pData, nSize, MSG_DONTWAIT, *pIPAddress, nPort);

	if (nResult < 0)
	{
		LOGDBG("Send failure, error code: %d", nResult);
		return false;
	}

	if (static_cast<size_t>(nResult) != nSize)
	{
		LOGDBG("Send failure, only %d/%u bytes sent", nResult, (unsigned) nSize);
		return false;
	}

	return true;
}

bool CAppleMIDIParticipant::SendAcceptInvitationPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort)
{
	TAppleMIDISession AcceptPacket =
	{
		htons(AppleMIDISignature),
		htons(InvitationAccepted),
		htonl(AppleMIDIVersion),
		htonl(m_nInitiatorToken),
		htonl(m_nSSRC),
		{'\0'}
	};

	// Use hostname as the session name
	if (m_pSessionName && m_pSessionName[0])
		strncpy(AcceptPacket.Name, m_pSessionName, sizeof(AcceptPacket.Name));
	else
		strncpy(AcceptPacket.Name, "MiniDexed", sizeof(AcceptPacket.Name));

	AcceptPacket.Name[sizeof(AcceptPacket.Name) - 1] = 0;

	const size_t nSendSize = NamelessSessionPacketSize + strlen(AcceptPacket.Name) + 1;
	return SendPacket(pSocket, pIPAddress, nPort, &AcceptPacket, nSendSize);
}

bool CAppleMIDIParticipant::SendRejectInvitationPacket(CSocket* pSocket, CIPAddress* pIPAddress, u16 nPort, u32 nInitiatorToken)
{
	TAppleMIDISession RejectPacket =
	{
		htons(AppleMIDISignature),
		htons(InvitationRejected),
		htonl(AppleMIDIVersion),
		htonl(nInitiatorToken),
		htonl(m_nSSRC),
		{'\0'}
	};

	// Send without name
	return SendPacket(pSocket, pIPAddress, nPort, &RejectPacket, NamelessSessionPacketSize);
}

bool CAppleMIDIParticipant::SendSyncPacket(u64 nTimestamp1, u64 nTimestamp2)
{
	const TAppleMIDISync SyncPacket =
	{
		htons(AppleMIDISignature),
		htons(Sync),
		htonl(m_nSSRC),
		1,
		{0},
		{
			htonll(nTimestamp1),
			htonll(nTimestamp2),
			0
		}
	};

	return SendPacket(m_pMIDISocket, &m_InitiatorIPAddress, m_nInitiatorMIDIPort, &SyncPacket, sizeof(SyncPacket));
}

bool CAppleMIDIParticipant::SendFeedbackPacket()
{
	const TAppleMIDIReceiverFeedback FeedbackPacket =
	{
		htons(AppleMIDISignature),
		htons(ReceiverFeedback),
		htonl(m_nSSRC),
		htonl(m_nSequence << 16)
	};

	return SendPacket(m_pControlSocket, &m_InitiatorIPAddress, m_nInitiatorControlPort, &FeedbackPacket, sizeof(FeedbackPacket));
}

// One packet with one command list: nSize bytes (up to SegmentSize + 2)
bool CAppleMIDIParticipant::SendCommands(const u8* pData, size_t nSize)
{
	assert(nSize <= SegmentSize + 2);

	TRTPMIDI Header;
	Header.nFlags = htons((RTPMIDIVersion << 14) | RTPMIDIPayloadType);
	Header.nSequence = htons(++m_nSendSequence);	// (ours: m_nSequence is the initiator's)
	Header.nTimestamp = htonl(0);			// (no time stamps)
	Header.nSSRC = htonl(m_nSSRC);

	// The command section's header: the length in 4 bits, or in 12 with
	// the B flag
	u8 Buffer[sizeof(TRTPMIDI) + 2 + SegmentSize + 2];
	size_t nOffset = 0;
	memcpy(Buffer, &Header, sizeof(TRTPMIDI));
	nOffset += sizeof(TRTPMIDI);
	if (nSize < 0x0F)
		Buffer[nOffset++] = nSize;
	else
	{
		Buffer[nOffset++] = 0x80 | ((nSize >> 8) & 0x0F);
		Buffer[nOffset++] = nSize & 0xFF;
	}
	memcpy(Buffer + nOffset, pData, nSize);
	nOffset += nSize;

	return SendPacket(m_pMIDISocket, &m_InitiatorIPAddress, m_nInitiatorMIDIPort, Buffer, nOffset);
}

bool CAppleMIDIParticipant::SendMIDIToHost(const u8* pData, size_t nSize)
{
	if (m_State != TState::Connected || nSize == 0)
		return false;

	if (nSize <= SegmentSize)
		return SendCommands(pData, nSize);

	// Only a SysEx is this long: in segments, F0 ... F0 (the first),
	// F7 ... F0 (the middle ones), F7 ... F7 (the last), as received
	// (ParseMIDICommandSection)
	if (pData[0] != 0xF0 || pData[nSize - 1] != 0xF7)
		return false;

	u8 Segment[SegmentSize + 2];
	const u8* p = pData + 1;			// the data bytes
	size_t nLeft = nSize - 2;
	bool bFirst = true;
	while (nLeft > 0)
	{
		const size_t nData = nLeft > SegmentSize ? SegmentSize : nLeft;
		Segment[0] = bFirst ? 0xF0 : 0xF7;
		memcpy(Segment + 1, p, nData);
		p += nData;
		nLeft -= nData;
		Segment[1 + nData] = nLeft > 0 ? 0xF0 : 0xF7;
		if (!SendCommands(Segment, nData + 2))
			return false;
		bFirst = false;
	}

	return true;
}
