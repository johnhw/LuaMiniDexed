//
// webmidi.h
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
// MIDI for a page in a browser (network.web_midi, the patch editor's live page): a WebSocket whose binary messages are
// MIDI bytes, both ways. One page at a time; a new one takes it from the one before (reloaded, or on a laptop that
// went to sleep), once it has asked as a browser does and its origin is allowed.
//
#ifndef _webmidi_h
#define _webmidi_h

#include <circle/net/socket.h>
#include <circle/sched/task.h>
#include <circle/string.h>
#include <circle/types.h>
#include "netmidi.h"
#include "websocket.h"

class CWebMIDIServer : protected CTask, private CWebSocketReader::CHandler
{
public:
	CWebMIDIServer (CSocket *pListen, CNetMIDIHandler *pHandler, const char *pOrigins);	// pListen: OpenPort's

	~CWebMIDIServer (void);

	void Run (void) override;

	bool IsConnected (void) const	{ return m_pPage != nullptr; }
	// (in the handler's OnMIDIPoll; no page: not sent, silently)
	void SendMIDI (const u8 *pData, size_t nSize);

private:
	void OnData (const u8 *pData, size_t nLength) override;
	void OnPing (const u8 *pData, size_t nLength) override;

	void Newcomer (void);
	void Page (void);
	void End (const char *pWhy);
	void Send (TWebSocketFrame Frame, const u8 *pData, size_t nLength);

	CSocket *m_pListen;
	CNetMIDIHandler *m_pHandler;
	CString m_Origins;

	CSocket *m_pPage;			// the page's, open
	bool m_bLost;				// it took nothing, or has gone
	u64 m_nHeardAt;				// (us) when it last sent anything
	u64 m_nPingAt;
	CWebSocketReader m_Reader;

	CSocket *m_pNew;			// one that is still asking
	u64 m_nNewAt;
	char m_Request[2048];
	unsigned m_nRequest;
	char m_Refused[WebSocketOriginSize];	// whose page was last refused: said once

	u8 m_Buffer[FRAME_BUFFER_SIZE];		// (a smaller one loses the rest of a segment)
};

#endif
