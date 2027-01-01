//
// websocket.cpp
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
#include "websocket.h"
#include "support/sha1.h"
#include <stdio.h>
#include <string.h>
#include <strings.h>

// A header's value in the request (pName: with its colon), up to the line's end: its length, 0 if there is none
static unsigned Field (const char *pRequest, const char *pName, const char **ppValue)
{
	size_t nName = strlen (pName);
	for (const char *p = strstr (pRequest, "\r\n"); p != nullptr; p = strstr (p, "\r\n"))
	{
		p += 2;
		if (strncasecmp (p, pName, nName) != 0) continue;
		p += nName;
		while (*p == ' ' || *p == '\t') p++;
		const char *pEnd = strstr (p, "\r\n");
		size_t n = pEnd != nullptr ? pEnd - p : strlen (p);
		while (n > 0 && (p[n-1] == ' ' || p[n-1] == '\t')) n--;
		*ppValue = p;
		return n;
	}
	return 0;
}

static bool Is (const char *p, unsigned n, const char *pWhat)
{
	return n == strlen (pWhat) && strncasecmp (p, pWhat, n) == 0;
}

// The computer's own: a file (browsers say "null" for one: so can a frame of any site's that is shut in, but to refuse it
// is to refuse the page that users have), or a server on it (at any port)
static bool OwnPage (const char *p, unsigned n)
{
	if (Is (p, n, "null") || Is (p, n, "file://")) return true;
	static const char *const Hosts[] = { "http://localhost", "http://127.0.0.1" };
	for (const char *pHost : Hosts)
	{
		unsigned nHost = strlen (pHost);
		if (n >= nHost && strncasecmp (p, pHost, nHost) == 0 && (n == nHost || p[nHost] == ':')) return true;
	}
	return false;
}

static bool Allowed (const char *p, unsigned n, const char *pOrigins)
{
	if (n == 0 || OwnPage (p, n)) return true;
	while (*pOrigins != '\0')
	{
		unsigned nOne = strcspn (pOrigins, " ");
		if ((nOne == 1 && *pOrigins == '*') || (nOne == n && strncasecmp (p, pOrigins, n) == 0)) return true;
		pOrigins += nOne;
		pOrigins += strspn (pOrigins, " ");
	}
	return false;
}

TWebSocketRequest WebSocketAnswer (const char *pRequest, const char *pOrigins, char *pAnswer, char *pOrigin)
{
	pOrigin[0] = '\0';
	if (strstr (pRequest, "\r\n\r\n") == nullptr)
	{
		return WebSocketMore;
	}

	const char *p = nullptr;
	unsigned n = Field (pRequest, "Origin:", &p);
	unsigned nOut = 0;
	for (unsigned i = 0; i < n && nOut < WebSocketOriginSize - 1; i++)
	{
		if (p[i] > 32 && p[i] < 127) pOrigin[nOut++] = p[i];
	}
	pOrigin[nOut] = '\0';
	bool bAllowed = Allowed (p, n, pOrigins);

	unsigned nUpgrade = Field (pRequest, "Upgrade:", &p);
	bool bSocket = Is (p, nUpgrade, "websocket") && strncmp (pRequest, "GET ", 4) == 0;
	unsigned nVersion = Field (pRequest, "Sec-WebSocket-Version:", &p);
	bSocket = bSocket && Is (p, nVersion, "13");
	unsigned nKey = Field (pRequest, "Sec-WebSocket-Key:", &p);
	if (!bSocket || nKey != 24 || !bAllowed)
	{
		const char *pWhy = bSocket && nKey == 24 ? "403 Forbidden" : "426 Upgrade Required";
		static const char Text[] = "LuaMiniDexed: for its live page\n";
		snprintf (pAnswer, WebSocketAnswerSize,
			  "HTTP/1.1 %s\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nContent-Length: %u\r\n"
			  "Connection: close\r\n\r\n%s", pWhy, (unsigned) sizeof Text - 1, Text);
		return WebSocketNo;
	}

	// (the key with the protocol's own text after it, its SHA-1 in base 64: that this end knows the protocol)
	CSHA1 Hash;
	Hash.Update (p, nKey);
	Hash.Update ("258EAFA5-E914-47DA-95CA-C5AB0DC85B11", 36);
	u8 Digest[21];
	Hash.Final (Digest);
	Digest[20] = 0;
	static const char Base64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	char Accept[29];
	for (unsigned i = 0; i < 7; i++)
	{
		u32 v = Digest[3*i] << 16 | Digest[3*i+1] << 8 | Digest[3*i+2];
		for (unsigned k = 0; k < 4; k++) Accept[4*i+k] = Base64[v >> (18 - 6*k) & 63];
	}
	Accept[27] = '=';
	Accept[28] = '\0';
	snprintf (pAnswer, WebSocketAnswerSize,
		  "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n",
		  Accept);
	return WebSocketYes;
}

void CWebSocketReader::Reset (void)
{
	m_nHead = 0;
	m_nNeed = 2;
	m_nLeft = 0;
}

// The head has the bytes it needs: more are needed, or the data is next. False: refused
bool CWebSocketReader::Header (void)
{
	unsigned nLength = m_Head[1] & 0x7F, nCode = m_Head[0] & 0x0F;
	if (m_nHead == 2)
	{
		bool bControl = nCode >= 8;
		if (   (m_Head[0] & 0x70) != 0			// (an extension: none was agreed on)
		    || (m_Head[1] & 0x80) == 0			// (a browser masks all it sends)
		    || (nCode != 0 && nCode != WebSocketBinary && nCode != WebSocketPing && nCode != WebSocketPong)
		    || (bControl && (nLength > 125 || (m_Head[0] & 0x80) == 0)))
		{
			return false;				// (a close too: the connection ends)
		}
		m_nNeed = 2 + (nLength == 126 ? 2 : nLength == 127 ? 8 : 0) + 4;
		return true;
	}
	m_nLeft = nLength;
	if (nLength >= 126)
	{
		m_nLeft = 0;
		for (unsigned i = 2; i < m_nNeed - 4; i++) m_nLeft = m_nLeft << 8 | m_Head[i];
	}
	m_nMask = 0;
	m_nControl = 0;
	return true;
}

bool CWebSocketReader::Read (u8 *pData, size_t nLength, CHandler *pHandler)
{
	while (nLength > 0 || (m_nHead == m_nNeed && m_nLeft == 0))
	{
		if (m_nHead < m_nNeed)
		{
			m_Head[m_nHead++] = *pData++;
			nLength--;
			if (m_nHead == m_nNeed && !Header ()) return false;
			continue;
		}

		size_t n = nLength < m_nLeft ? nLength : (size_t) m_nLeft;
		const u8 *pMask = m_Head + m_nNeed - 4;
		for (size_t i = 0; i < n; i++) pData[i] ^= pMask[m_nMask++ & 3];
		unsigned nCode = m_Head[0] & 0x0F;
		if (nCode == WebSocketPing)
		{
			memcpy (m_Control + m_nControl, pData, n);		// (125 at most: Header)
			m_nControl += n;
		}
		else if (nCode != WebSocketPong && n > 0)
		{
			pHandler->OnData (pData, n);
		}
		pData += n;
		nLength -= n;
		m_nLeft -= n;
		if (m_nLeft == 0)
		{
			if (nCode == WebSocketPing) pHandler->OnPing (m_Control, m_nControl);
			Reset ();
		}
	}
	return true;
}

unsigned WebSocketHead (TWebSocketFrame Frame, unsigned nLength, u8 *pHead)
{
	pHead[0] = 0x80 | Frame;
	if (nLength < 126)
	{
		pHead[1] = nLength;
		return 2;
	}
	pHead[1] = 126;
	pHead[2] = nLength >> 8;
	pHead[3] = nLength;
	return 4;
}
