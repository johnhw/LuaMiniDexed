//
// telnet.h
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
// The console over the network (network.telnet): one telnet client at a
// time gets the log, as the serial console does (a new client takes it
// from the one before, which is told so and closed: a session left open,
// by a laptop gone to sleep, say, keeps no one out), and its lines go to lua/console.lua as the
// serial console's do (md_con_read). The server echoes what is typed and
// takes Backspace, so any telnet client works (it asks the client not to
// echo, and to send each key: IAC WILL ECHO, IAC WILL SUPPRESS-GO-AHEAD).
// Only the bytes move here; the commands are Lua's.
//
#ifndef _telnet_h
#define _telnet_h

#include <circle/device.h>
#include <circle/net/socket.h>
#include <circle/sched/task.h>
#include <circle/spinlock.h>
#include <circle/types.h>

class CTelnetConsole : protected CTask
{
public:
	CTelnetConsole (CSocket *pListen);	// (OpenPort's. One only)
	~CTelnetConsole (void);

	void Run (void) override;

	// The lines typed so far (up to nSize bytes), for md_con_read; 0 if
	// none, or there is no telnet console
	static int Read (u8 *pBuffer, unsigned nSize);

	// Whether a client has the console
	static bool Connected (void)	{ return s_pThis != nullptr && s_pThis->m_pConnection != nullptr; }

private:
	// The logger writes through this, to its own device and to the client
	class CTee : public CDevice
	{
	public:
		CTee (CTelnetConsole *pOwner) : m_pOwner (pOwner), m_pInner (nullptr) {}
		int Write (const void *pBuffer, size_t nCount) override;
		CTelnetConsole *m_pOwner;
		CDevice *m_pInner;
	};

	void Output (const void *pBuffer, size_t nCount);	// any context
	void Session (void);
	bool TakeOver (void);
	bool SendPending (void);
	void Input (const u8 *pData, int nLength);
	bool Send (const char *pText, unsigned nLength);

private:
	CSocket *m_pListen;
	CSocket *volatile m_pConnection;	// SHARED: the console's task sets it, any context that logs reads whether there is one; guard: atomic
	CSocket *m_pNext;		// a client that takes the console from this one
	u8 m_NextData[256];		// what it sent while it was checked
	unsigned m_nNextData;
	static const unsigned TakeOverMs = 1000;	// a new client must stay this long

	CTee m_Tee;

	static const unsigned OutSize = 16384;	// (\n made \r\n)
	// SHARED: any context adds to the log for the client, the console's task sends it; guard: lock m_OutLock
	char m_Out[OutSize];
	volatile unsigned m_nOutIn, m_nOutOut;
	CSpinLock m_OutLock;

	static const unsigned InSize = 4096;	// (whole lines)
	// SHARED: the console's task adds what the client typed, the main loop takes it (Read); guard: no yield
	u8 m_In[InSize];
	unsigned m_nInLength;

	// The line being typed, and the telnet protocol's state. A line longer
	// than m_Line is refused whole (with a message), not run cut short.
	char m_Line[1024];
	unsigned m_nLine;
	bool m_bLong;			// the line being typed went past m_Line
	enum TState { StateData, StateIAC, StateOption, StateSB, StateSBIAC };
	TState m_State;			// in a telnet command, or not
	unsigned m_nSB;			// bytes in this subnegotiation (NET-16: at most MaxSB)
	static const unsigned MaxSB = 64;
	bool m_bCR;			// the last byte was \r (skip a \n or \0 after it)

	static CTelnetConsole *s_pThis;
};

#endif
