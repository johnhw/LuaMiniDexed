//
// telnet.cpp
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
#include "telnet.h"
#include <circle/logger.h>
#include <circle/net/in.h>
#include <circle/net/ipaddress.h>
#include <circle/net/netsubsystem.h>
#include <circle/sched/scheduler.h>
#include <circle/netdevice.h>
#include <circle/string.h>
#include <string.h>
#include <assert.h>

LOGMODULE ("telnet");

// sysapi.cpp: puts a device in front of the logger's (also while the log
// is off); returns the device it is to write to
CDevice *LogInsertDevice (CDevice *pDevice);

// Telnet's bytes
static const u8 IAC = 255, DONT = 254, DO = 253, WONT = 252, WILL = 251, SB = 250, SE = 240;
static const u8 OptEcho = 1, OptSuppressGoAhead = 3;

static const unsigned PollMs = 5;		// between two looks at the socket
// A client that takes nothing for this long is dropped (TCP's Send waits
// for ever otherwise, and the console with it)
static const unsigned SendTimeoutUs = 10000000;

CTelnetConsole *CTelnetConsole::s_pThis = nullptr;

CTelnetConsole::CTelnetConsole (unsigned nPort)
:	CTask (TASK_STACK_SIZE, true),
	m_nPort (nPort),
	m_pListen (nullptr),
	m_pConnection (nullptr),
	m_pNext (nullptr),
	m_nNextData (0),
	m_Tee (this),
	m_nOutIn (0),
	m_nOutOut (0),
	m_nInLength (0),
	m_nLine (0),
	m_bLong (false),
	m_State (StateData),
	m_nSB (0),
	m_bCR (false)
{
}

CTelnetConsole::~CTelnetConsole (void)
{
	// (never: the console lasts until the next boot; the logger writes
	// through m_Tee)
	delete m_pListen;
}

bool CTelnetConsole::Initialize (void)
{
	if (s_pThis != nullptr)
	{
		return false;
	}

	m_pListen = new CSocket (CNetSubSystem::Get (), IPPROTO_TCP);
	if (m_pListen == nullptr || m_pListen->Bind (m_nPort) != 0 || m_pListen->Listen () != 0)
	{
		LOGERR ("Cannot listen on port %u", m_nPort);
		delete m_pListen;
		m_pListen = nullptr;
		return false;
	}

	m_Tee.m_pInner = LogInsertDevice (&m_Tee);
	s_pThis = this;
	Start ();		// (made suspended)

	LOGNOTE ("Console on port %u", m_nPort);
	return true;
}

int CTelnetConsole::CTee::Write (const void *pBuffer, size_t nCount)
{
	m_pOwner->Output (pBuffer, nCount);
	return m_pInner != nullptr ? m_pInner->Write (pBuffer, nCount) : (int) nCount;
}

void CTelnetConsole::Output (const void *pBuffer, size_t nCount)
{
	if (m_pConnection == nullptr)
	{
		return;
	}

	const char *p = (const char *) pBuffer;
	m_OutLock.Acquire ();
	for (size_t i = 0; i < nCount; i++)
	{
		unsigned nFree = OutSize - 1 - (m_nOutIn - m_nOutOut) % OutSize;
		if (nFree < 2)
		{
			break;			// the client is slow: the rest is lost
		}
		if (p[i] == '\n')
		{
			m_Out[m_nOutIn % OutSize] = '\r';
			m_nOutIn = (m_nOutIn + 1) % OutSize;
		}
		m_Out[m_nOutIn % OutSize] = p[i];
		m_nOutIn = (m_nOutIn + 1) % OutSize;
	}
	m_OutLock.Release ();
}

bool CTelnetConsole::Send (const char *pText, unsigned nLength)
{
	return nLength == 0 || m_pConnection->Send (pText, nLength, 0) >= 0;
}

// Sends what the log has written since; false if the client has gone
bool CTelnetConsole::SendPending (void)
{
	char Chunk[1024];
	while (true)
	{
		m_OutLock.Acquire ();
		unsigned n = 0;
		while (n < sizeof Chunk && m_nOutOut != m_nOutIn)
		{
			Chunk[n++] = m_Out[m_nOutOut];
			m_nOutOut = (m_nOutOut + 1) % OutSize;
		}
		m_OutLock.Release ();

		if (n == 0)
		{
			return true;
		}
		if (!Send (Chunk, n))
		{
			return false;
		}
	}
}

// The client's bytes: the telnet commands skipped, the line edited and
// echoed, each whole line queued for Read
void CTelnetConsole::Input (const u8 *pData, int nLength)
{
	char Echo[512];
	unsigned nEcho = 0;
	auto echo = [&] (const char *s, unsigned n)
	{
		if (nEcho + n > sizeof Echo)
		{
			Send (Echo, nEcho);
			nEcho = 0;
		}
		memcpy (Echo + nEcho, s, n);
		nEcho += n;
	};

	for (int i = 0; i < nLength; i++)
	{
		u8 c = pData[i];
		switch (m_State)
		{
		case StateIAC:
			m_nSB = 0;
			m_State =   c == SB ? StateSB
				 : (c >= WILL && c <= DONT) ? StateOption
				 : StateData;		// a two-byte command, or IAC IAC
			continue;
		case StateOption:
			m_State = StateData;
			continue;
		case StateSB:
			// (one never ended swallowed all input: NET-16)
			if (c == IAC) m_State = StateSBIAC;
			else if (++m_nSB > MaxSB) m_State = StateData;
			continue;
		case StateSBIAC:
			m_State = c == SE ? StateData : StateSB;
			continue;
		default:
			break;
		}

		if (c == IAC)
		{
			m_State = StateIAC;
			continue;
		}
		bool bAfterCR = m_bCR;
		m_bCR = false;
		if (c == '\r' || c == '\n')
		{
			if (c == '\n' && bAfterCR)
			{
				continue;		// \r\n: one line end
			}
			m_bCR = c == '\r';
			echo ("\r\n", 2);
			static const char Long[] = "line too long: not run\r\n";
			static const char Full[] = "busy: line not run (too many lines waiting)\r\n";
			if (m_bLong)
			{
				echo (Long, sizeof Long - 1);
			}
			else if (m_nInLength + m_nLine + 1 <= InSize)
			{
				memcpy (m_In + m_nInLength, m_Line, m_nLine);
				m_nInLength += m_nLine;
				m_In[m_nInLength++] = '\n';
			}
			else
			{
				echo (Full, sizeof Full - 1);
			}
			m_nLine = 0;
			m_bLong = false;
		}
		else if (c == 0)
		{
			// \r\0: a line end too
		}
		else if (c == 8 || c == 127)		// Backspace, Delete
		{
			if (m_nLine > 0)
			{
				m_nLine--;
				echo ("\b \b", 3);
			}
		}
		else if (c == 3)			// Ctrl-C: the line is dropped
		{
			// on an empty line, the console's waiting commands too
			// (console.lua: a line of Ctrl-C)
			if (m_nLine == 0 && !m_bLong && m_nInLength + 2 <= InSize)
			{
				m_In[m_nInLength++] = 3;
				m_In[m_nInLength++] = '\n';
			}
			m_nLine = 0;
			m_bLong = false;
			echo ("^C\r\n", 4);
		}
		else if (c == 4 && m_nLine == 0)	// Ctrl-D: goodbye
		{
			Send (Echo, nEcho);
			m_pConnection->Send ("bye\r\n", 5, 0);
			m_nLine = 0;
			m_bCR = false;
			m_State = StateData;
			CSocket *p = m_pConnection;
			m_pConnection = nullptr;
			delete p;
			return;
		}
		else if (c >= 32)
		{
			if (m_nLine < sizeof m_Line)
			{
				m_Line[m_nLine++] = c;
				echo ((const char *) &c, 1);
			}
			else
			{
				m_bLong = true;
			}
		}
	}
	Send (Echo, nEcho);
}

int CTelnetConsole::Read (u8 *pBuffer, unsigned nSize)
{
	CTelnetConsole *p = s_pThis;
	if (p == nullptr || p->m_nInLength == 0)
	{
		return 0;
	}
	unsigned n = p->m_nInLength < nSize ? p->m_nInLength : nSize;
	memcpy (pBuffer, p->m_In, n);
	memmove (p->m_In, p->m_In + n, p->m_nInLength - n);
	p->m_nInLength -= n;
	return (int) n;
}

void CTelnetConsole::Session (void)
{
	static const u8 Hello[] = { IAC, WILL, OptEcho, IAC, WILL, OptSuppressGoAhead };
	static const char Banner[] =
		"MiniDexed console: 'help' lists the commands, Ctrl-D closes.\r\n";
	if (   m_pConnection->Send (Hello, sizeof Hello, 0) < 0
	    || !Send (Banner, sizeof Banner - 1))
	{
		return;
	}

	if (m_nNextData > 0)			// (sent while it was checked: TakeOver)
	{
		Input (m_NextData, m_nNextData);
		m_nNextData = 0;
		if (m_pConnection == nullptr)
		{
			return;
		}
	}

	u8 Buffer[FRAME_BUFFER_SIZE];	// (a smaller one loses the rest of a segment)
	while (m_pConnection != nullptr)
	{
		int n = m_pConnection->Receive (Buffer, sizeof Buffer, MSG_DONTWAIT);
		if (n < 0)
		{
			break;				// the client has gone
		}
		if (n > 0)
		{
			Input (Buffer, n);
			if (m_pConnection == nullptr)
			{
				return;			// Ctrl-D
			}
		}
		if (!SendPending ())
		{
			break;
		}
		if (TakeOver ())			// a new client
		{
			static const char Taken[] = "MiniDexed console: taken by another client\r\n";
			Send (Taken, sizeof Taken - 1);
			LOGNOTE ("Another client takes the console");
			break;
		}
		if (n == 0)
		{
			CScheduler::Get ()->MsSleep (PollMs);
		}
	}
}

// A new client takes the console only if it stays connected TakeOverMs: a
// port scan, or a connection closed at once, does not end the session
// (NET-16). True if it takes it (m_pNext: Run's next session).
bool CTelnetConsole::TakeOver (void)
{
	CIPAddress IP;
	u16 nPort;
	CSocket *pNew = m_pListen->AcceptWithTimeout (&IP, &nPort, 1);	// (one look)
	if (pNew == nullptr)
	{
		return false;
	}
	m_nNextData = 0;
	for (unsigned nMs = 0; nMs < TakeOverMs; nMs += PollMs)
	{
		u8 Buffer[FRAME_BUFFER_SIZE];
		int n = pNew->Receive (Buffer, sizeof Buffer, MSG_DONTWAIT);
		if (n < 0)
		{
			delete pNew;
			LOGNOTE ("A connection closed at once: the console is kept");
			return false;
		}
		for (int i = 0; i < n && m_nNextData < sizeof m_NextData; i++)
		{
			m_NextData[m_nNextData++] = Buffer[i];
		}
		CScheduler::Get ()->MsSleep (PollMs);
	}
	m_pNext = pNew;
	return true;
}

void CTelnetConsole::Run (void)
{
	while (true)
	{
		CIPAddress IP;
		u16 nPort;
		CSocket *pConnection = m_pNext;
		m_pNext = nullptr;
		if (pConnection == nullptr)
		{
			m_nNextData = 0;
			pConnection = m_pListen->Accept (&IP, &nPort);
		}
		else if (pConnection->GetForeignIP () != nullptr)
		{
			IP.Set (pConnection->GetForeignIP ());
		}
		else				// (reset in the last moment)
		{
			delete pConnection;
			continue;
		}
		if (pConnection == nullptr)
		{
			CScheduler::Get ()->MsSleep (100);
			continue;
		}

		CString Address;
		IP.Format (&Address);
		LOGNOTE ("Client %s connected", (const char *) Address);

		m_OutLock.Acquire ();
		m_nOutIn = m_nOutOut = 0;		// the log from here on
		m_OutLock.Release ();
		m_nLine = 0;
		m_bLong = false;
		m_State = StateData;
		m_bCR = false;
		pConnection->SetOptionSendTimeout (SendTimeoutUs);
		m_pConnection = pConnection;

		Session ();

		CSocket *p = m_pConnection;
		m_pConnection = nullptr;
		delete p;
		LOGNOTE ("Client %s disconnected", (const char *) Address);
	}
}
