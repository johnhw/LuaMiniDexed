//
// midiparser.h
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
#ifndef _midiparser_h
#define _midiparser_h

#include <circle/types.h>
#include <stddef.h>

// Turns a MIDI byte stream (serial MIDI, UDP MIDI) into messages, as MIDI
// 1.0 says. Each parser keeps its own state between chunks.
//   * channel messages, with running status;
//   * system common messages: F1 and F3 (one data byte), F2 (two), F6
//     (none). They cancel running status. F4, F5 and a stray F7 are
//     dropped;
//   * real-time bytes F8 FA FB FC FE FF pass through at once, also inside
//     other messages, which go on. F9 and FD (undefined) are dropped, and
//     do not disturb the message in progress either;
//   * SysEx runs from F0 to F7, in a buffer of its own. Any other status
//     byte (not real-time) ends it: the SysEx is dropped as incomplete, and
//     the status byte starts its own message (F0 starts a new SysEx).
//     A SysEx longer than MaxSysEx bytes (F0 and F7 included) is dropped,
//     and counted (GetTooLong).
// The protocol has nothing to configure: it runs in C++ as the bytes
// arrive (from Lua until Step 9: lua/midiparse.lua).
class CMIDIParser
{
public:
	static const size_t MaxSysEx = 4104;	// MAX_MIDI_MESSAGE (a DX7 bank dump)

	// Gets each message; pMessage is valid only during the call
	typedef void TMessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

	CMIDIParser (TMessageHandler *pHandler, void *pParam);

	void Parse (const u8 *pData, size_t nLength);

	void Reset (void);		// forget any message in progress

	unsigned GetTooLong (void) const { return m_nTooLong; }

private:
	void Status (u8 uchByte);

private:
	TMessageHandler *m_pHandler;
	void *m_pParam;

	u8 m_Message[3];
	u8 m_uchRunning;	// status for running status (0: none)
	unsigned m_nNeed;	// data bytes the message needs
	unsigned m_nHave;	// data bytes so far
	size_t m_nSysEx;	// SysEx bytes so far (0: not in SysEx)
	bool m_bOverflow;	// this SysEx is too long
	unsigned m_nTooLong;

	u8 m_SysEx[MaxSysEx];
};

#endif
