//
// sha1.cpp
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
#include "sha1.h"
#include <stdio.h>
#include <string.h>

static inline uint32_t Rotl (uint32_t x, unsigned n)
{
	return (x << n) | (x >> (32 - n));
}

CSHA1::CSHA1 (void)
:	m_nBuffered (0),
	m_nLength (0)
{
	m_H[0] = 0x67452301;
	m_H[1] = 0xEFCDAB89;
	m_H[2] = 0x98BADCFE;
	m_H[3] = 0x10325476;
	m_H[4] = 0xC3D2E1F0;
}

void CSHA1::Block (const uint8_t *p)
{
	uint32_t W[80];
	for (unsigned t = 0; t < 16; t++)
	{
		W[t] = (uint32_t) p[4*t] << 24 | (uint32_t) p[4*t+1] << 16
		     | (uint32_t) p[4*t+2] << 8 | p[4*t+3];
	}
	for (unsigned t = 16; t < 80; t++)
	{
		W[t] = Rotl (W[t-3] ^ W[t-8] ^ W[t-14] ^ W[t-16], 1);
	}

	uint32_t a = m_H[0], b = m_H[1], c = m_H[2], d = m_H[3], e = m_H[4];
	for (unsigned t = 0; t < 80; t++)
	{
		uint32_t f, k;
		if (t < 20)	 { f = (b & c) | (~b & d);		k = 0x5A827999; }
		else if (t < 40) { f = b ^ c ^ d;			k = 0x6ED9EBA1; }
		else if (t < 60) { f = (b & c) | (b & d) | (c & d);	k = 0x8F1BBCDC; }
		else		 { f = b ^ c ^ d;			k = 0xCA62C1D6; }
		uint32_t x = Rotl (a, 5) + f + e + k + W[t];
		e = d; d = c; c = Rotl (b, 30); b = a; a = x;
	}
	m_H[0] += a; m_H[1] += b; m_H[2] += c; m_H[3] += d; m_H[4] += e;
}

void CSHA1::Update (const void *pData, size_t nLength)
{
	const uint8_t *p = (const uint8_t *) pData;
	m_nLength += nLength;
	while (nLength > 0)
	{
		size_t n = 64 - m_nBuffered;
		if (n > nLength) n = nLength;
		memcpy (m_Buffer + m_nBuffered, p, n);
		m_nBuffered += n;
		p += n;
		nLength -= n;
		if (m_nBuffered == 64)
		{
			Block (m_Buffer);
			m_nBuffered = 0;
		}
	}
}

void CSHA1::Final (uint8_t Digest[20])
{
	uint64_t nBits = m_nLength * 8;
	uint8_t Pad = 0x80;
	Update (&Pad, 1);
	Pad = 0;
	while (m_nBuffered != 56)
	{
		Update (&Pad, 1);
	}
	uint8_t Length[8];
	for (unsigned i = 0; i < 8; i++)
	{
		Length[i] = (uint8_t) (nBits >> (56 - 8*i));
	}
	Update (Length, 8);
	for (unsigned i = 0; i < 20; i++)
	{
		Digest[i] = (uint8_t) (m_H[i/4] >> (24 - 8*(i%4)));
	}
}

bool CSHA1::File (const char *pPath, char *pHex)
{
	FILE *pFile = fopen (pPath, "rb");
	if (pFile == 0)
	{
		return false;
	}
	CSHA1 Hash;
	uint8_t Buffer[512];
	size_t n;
	while ((n = fread (Buffer, 1, sizeof Buffer, pFile)) > 0)
	{
		Hash.Update (Buffer, n);
	}
	bool bOK = !ferror (pFile);
	fclose (pFile);

	uint8_t Digest[20];
	Hash.Final (Digest);
	for (unsigned i = 0; i < 20; i++)
	{
		snprintf (pHex + 2*i, 3, "%02x", Digest[i]);
	}
	return bOK;
}
