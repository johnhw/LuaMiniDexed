//
// websocket.h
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
// The WebSocket protocol (RFC 6455), a server's side of it, as far as MIDI bytes need: what a browser's page can open
// where it can open no socket. No sockets here: bytes in, bytes out (webmidi.h has the connection).
//
#ifndef _websocket_h
#define _websocket_h

#include <circle/types.h>
#include <stddef.h>

// A browser's request to open one: what there is to answer. pRequest: as far as it has come, a string
enum TWebSocketRequest
{
	WebSocketMore,			// not whole yet
	WebSocketYes,			// pAnswer is to be sent, and it is open
	WebSocketNo,			// pAnswer is to be sent, and the connection closed
};
static const unsigned WebSocketAnswerSize = 256;
static const unsigned WebSocketOriginSize = 80;
// pOrigins: whose pages may, apart by spaces ("*": anyone's), beside those that are a file of the computer's or
// its own server's (localhost), and what is no page (it names no origin). pOrigin (WebSocketOriginSize): whose it is,
// its printable part
TWebSocketRequest WebSocketAnswer (const char *pRequest, const char *pOrigins, char *pAnswer, char *pOrigin);

// The frames that come in, in pieces of any size
class CWebSocketReader
{
public:
	class CHandler
	{
	public:
		virtual void OnData (const u8 *pData, size_t nLength) = 0;	// (of a binary message: a part, as it comes)
		virtual void OnPing (const u8 *pData, size_t nLength) = 0;	// to be sent back as a pong
	protected:
		~CHandler () = default;
	};

	void Reset (void);
	// pData is unmasked in place. False: the connection is to be closed (the other end says so, or sends
	// what no browser does)
	bool Read (u8 *pData, size_t nLength, CHandler *pHandler);

private:
	bool Header (void);

	u8 m_Head[14];			// a frame's: two bytes, its length's 0, 2 or 8 more, the mask
	unsigned m_nHead = 0, m_nNeed = 2;
	u64 m_nLeft = 0;		// of the frame's data
	unsigned m_nMask = 0;		// which byte of the mask is next
	u8 m_Control[125];		// a ping's data
	unsigned m_nControl = 0;
};

// The head of a frame to send, its data nLength bytes (up to 65535): its length, up to 4
enum TWebSocketFrame { WebSocketBinary = 2, WebSocketClose = 8, WebSocketPing = 9, WebSocketPong = 10 };
unsigned WebSocketHead (TWebSocketFrame Frame, unsigned nLength, u8 *pHead);

#endif
