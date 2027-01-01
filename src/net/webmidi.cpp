//
// webmidi.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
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
#include "webmidi.h"
#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/ipaddress.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <string.h>

LOGMODULE ("webmidi");

static const unsigned IdleMs = 20;			// between two looks for a page, with none there
static const unsigned RequestUs = 5000000;		// a request must be whole by then
static const unsigned PingUs = 5000000;			// a page is asked whether it is there
static const unsigned LostUs = 20000000;		// one that says nothing for so long has gone
static const unsigned SendTimeoutUs = 3000000;		// and one that takes nothing
static const unsigned MaxSegmentsPerRound = 8;		// read in one turn at most
static const unsigned PieceSize = 1024;			// a frame's data at most, in one send with its head

CWebMIDIServer::CWebMIDIServer (CSocket *pListen, CNetMIDIHandler *pHandler, const char *pOrigins)
:	m_pListen (pListen),
	m_pHandler (pHandler),
	m_Origins (pOrigins),
	m_pPage (nullptr),
	m_bLost (false),
	m_nHeardAt (0),
	m_nPingAt (0),
	m_pNew (nullptr),
	m_nNewAt (0),
	m_nRequest (0)
{
	m_Refused[0] = '\0';
}

CWebMIDIServer::~CWebMIDIServer (void)
{
	delete m_pNew;
	delete m_pPage;
	delete m_pListen;
}

void CWebMIDIServer::Send (TWebSocketFrame Frame, const u8 *pData, size_t nLength)
{
	if (m_pPage == nullptr || m_bLost)
	{
		return;
	}
	u8 Out[4 + PieceSize];
	unsigned nHead = WebSocketHead (Frame, nLength, Out);
	if (nLength > 0) memcpy (Out + nHead, pData, nLength);
	m_bLost = m_pPage->Send (Out, nHead + nLength, 0) < 0;
}

void CWebMIDIServer::SendMIDI (const u8 *pData, size_t nSize)
{
	while (nSize > 0)
	{
		size_t n = nSize < PieceSize ? nSize : PieceSize;
		Send (WebSocketBinary, pData, n);
		pData += n;
		nSize -= n;
	}
}

void CWebMIDIServer::OnData (const u8 *pData, size_t nLength)
{
	m_pHandler->OnMIDIData (pData, nLength);
}

void CWebMIDIServer::OnPing (const u8 *pData, size_t nLength)
{
	Send (WebSocketPong, pData, nLength);
}

// The page's connection ends: what it held is let go
void CWebMIDIServer::End (const char *pWhy)
{
	static const u8 GoingAway[] = { 1001 >> 8, 1001 & 0xFF };
	Send (WebSocketClose, GoingAway, sizeof GoingAway);
	delete m_pPage;
	m_pPage = nullptr;
	LOGNOTE ("The page has gone (%s)", pWhy);
	m_pHandler->OnMIDISessionEnd ();
}

// One that asks, a look at a time: the page is served meanwhile
void CWebMIDIServer::Newcomer (void)
{
	if (m_pNew == nullptr)
	{
		CIPAddress IP;
		u16 nPort;
		m_pNew = m_pListen->AcceptWithTimeout (&IP, &nPort, 1);		// (one look)
		if (m_pNew == nullptr)
		{
			return;
		}
		m_pNew->SetOptionSendTimeout (SendTimeoutUs);
		m_nNewAt = CTimer::GetClockTicks64 ();
		m_nRequest = 0;
	}

	int n = m_pNew->Receive (m_Buffer, sizeof m_Buffer, MSG_DONTWAIT);
	if (n == 0 && CTimer::GetClockTicks64 () - m_nNewAt < RequestUs)
	{
		return;
	}
	if (n <= 0 || m_nRequest + n >= sizeof m_Request)
	{
		delete m_pNew;
		m_pNew = nullptr;
		return;
	}
	memcpy (m_Request + m_nRequest, m_Buffer, n);
	m_nRequest += n;
	m_Request[m_nRequest] = '\0';

	char Answer[WebSocketAnswerSize], Origin[WebSocketOriginSize];
	TWebSocketRequest Result = WebSocketAnswer (m_Request, m_Origins, Answer, Origin);
	if (Result == WebSocketMore)
	{
		return;
	}
	bool bSent = m_pNew->Send (Answer, strlen (Answer), 0) >= 0;
	if (Result == WebSocketNo || !bSent)
	{
		if (Result == WebSocketNo && strcmp (Origin, m_Refused) != 0)
		{
			strcpy (m_Refused, Origin);
			LOGWARN ("A page of %s refused (network.web_midi_origins)", Origin);
		}
		delete m_pNew;
		m_pNew = nullptr;
		return;
	}

	if (m_pPage != nullptr)
	{
		End ("another page");
	}
	m_pPage = m_pNew;
	m_pNew = nullptr;
	m_bLost = false;
	m_Reader.Reset ();
	m_nHeardAt = m_nPingAt = CTimer::GetClockTicks64 ();
	LOGNOTE ("A page has connected");
}

void CWebMIDIServer::Page (void)
{
	for (unsigned i = 0; i < MaxSegmentsPerRound; i++)
	{
		int n = m_pPage->Receive (m_Buffer, sizeof m_Buffer, MSG_DONTWAIT);
		if (n == 0)
		{
			break;
		}
		if (n < 0 || !m_Reader.Read (m_Buffer, n, this))
		{
			End ("closed");
			return;
		}
		m_nHeardAt = CTimer::GetClockTicks64 ();
	}

	u64 nNow = CTimer::GetClockTicks64 ();
	if (nNow - m_nHeardAt > PingUs && nNow - m_nPingAt > PingUs)
	{
		m_nPingAt = nNow;
		Send (WebSocketPing, nullptr, 0);
	}
	if (m_bLost || nNow - m_nHeardAt > LostUs)
	{
		End ("no answer");
	}
}

void CWebMIDIServer::Run (void)
{
	u64 nLookAt = 0;
	while (true)
	{
		u64 nNow = CTimer::GetClockTicks64 ();
		if (m_pPage == nullptr || nNow - nLookAt > IdleMs * 1000)
		{
			nLookAt = nNow;
			Newcomer ();
		}
		if (m_pPage != nullptr)
		{
			Page ();
		}
		m_pHandler->OnMIDIPoll ();

		if (m_pPage != nullptr)
		{
			CScheduler::Get ()->Yield ();
		}
		else
		{
			CScheduler::Get ()->MsSleep (IdleMs);
		}
	}
}
