//
// inflate.c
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
// A small decoder for raw deflate data (RFC 1951), for the Lua modules that
// are built into the kernel compressed (lua/embed.py), and for users' zips
// (md_inflate). It favours size and
// simplicity over speed: Huffman codes are decoded bit by bit, as in Mark
// Adler's "puff". Corrupt or truncated input gives an error, never a read or
// write outside the buffers. Tested on the host by tests/host/inflate.
//
#include "inflate.h"

#define MAXBITS		15	// longest code
#define MAXLCODES	286	// literal/length codes
#define MAXDCODES	30	// distance codes
#define MAXCODES	(MAXLCODES + MAXDCODES)
#define FIXLCODES	288	// literal/length codes in the fixed table

struct TState
{
	unsigned char *pOut;
	size_t nOutSize;
	size_t nOut;

	const unsigned char *pIn;
	size_t nInSize;
	size_t nIn;

	unsigned long nBitBuf;
	int nBitCount;
	int bError;		// ran out of input
};

struct THuffman
{
	short *pCount;		// codes of each length, [0..MAXBITS]
	short *pSymbol;		// symbols, in canonical order
};

// The next nBits bits of input, least significant first
static int Bits (struct TState *s, int nBits)
{
	unsigned long nValue = s->nBitBuf;
	while (s->nBitCount < nBits)
	{
		if (s->nIn == s->nInSize)
		{
			s->bError = 1;
			return 0;
		}
		nValue |= (unsigned long) s->pIn[s->nIn++] << s->nBitCount;
		s->nBitCount += 8;
	}

	s->nBitBuf = nValue >> nBits;
	s->nBitCount -= nBits;

	return (int) (nValue & ((1UL << nBits) - 1));
}

static int Stored (struct TState *s)
{
	s->nBitBuf = 0;			// to a byte boundary
	s->nBitCount = 0;

	if (s->nIn + 4 > s->nInSize)
	{
		return -2;
	}
	unsigned nLength = s->pIn[s->nIn] | (s->pIn[s->nIn + 1] << 8);
	unsigned nCheck = s->pIn[s->nIn + 2] | (s->pIn[s->nIn + 3] << 8);
	s->nIn += 4;
	if (nLength != (~nCheck & 0xFFFF))
	{
		return -2;
	}

	if (s->nIn + nLength > s->nInSize || s->nOut + nLength > s->nOutSize)
	{
		return -1;
	}
	while (nLength--)
	{
		s->pOut[s->nOut++] = s->pIn[s->nIn++];
	}

	return 0;
}

// Decodes one symbol, or returns a negative number
static int Decode (struct TState *s, const struct THuffman *h)
{
	int nCode = 0;		// bits read so far
	int nFirst = 0;		// first code of this length
	int nIndex = 0;		// index of the first code of this length in pSymbol

	for (int nLength = 1; nLength <= MAXBITS; nLength++)
	{
		nCode |= Bits (s, 1);
		if (s->bError)
		{
			return -1;
		}
		int nCount = h->pCount[nLength];
		if (nCode - nCount < nFirst)
		{
			return h->pSymbol[nIndex + (nCode - nFirst)];
		}
		nIndex += nCount;
		nFirst += nCount;
		nFirst <<= 1;
		nCode <<= 1;
	}

	return -10;		// no such code
}

// Builds a Huffman table from code lengths. Returns 0 for a complete code,
// a positive number for an incomplete one, negative if over-subscribed.
static int Construct (struct THuffman *h, const short *pLength, int n)
{
	for (int nLen = 0; nLen <= MAXBITS; nLen++)
	{
		h->pCount[nLen] = 0;
	}
	for (int nSymbol = 0; nSymbol < n; nSymbol++)
	{
		h->pCount[pLength[nSymbol]]++;
	}
	if (h->pCount[0] == n)
	{
		return 0;	// no codes: complete, but Decode() fails on it
	}

	int nLeft = 1;		// codes of this length still free
	for (int nLen = 1; nLen <= MAXBITS; nLen++)
	{
		nLeft <<= 1;
		nLeft -= h->pCount[nLen];
		if (nLeft < 0)
		{
			return nLeft;
		}
	}

	short Offsets[MAXBITS + 1];
	Offsets[1] = 0;
	for (int nLen = 1; nLen < MAXBITS; nLen++)
	{
		Offsets[nLen + 1] = Offsets[nLen] + h->pCount[nLen];
	}
	for (int nSymbol = 0; nSymbol < n; nSymbol++)
	{
		if (pLength[nSymbol] != 0)
		{
			h->pSymbol[Offsets[pLength[nSymbol]]++] = nSymbol;
		}
	}

	return nLeft;
}

static int Codes (struct TState *s, const struct THuffman *pLen, const struct THuffman *pDist)
{
	static const short LengthBase[29] = {
		3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
		35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
	static const short LengthExtra[29] = {
		0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
		3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
	static const short DistBase[30] = {
		1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
		257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
		8193, 12289, 16385, 24577};
	static const short DistExtra[30] = {
		0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
		7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13};

	for (;;)
	{
		int nSymbol = Decode (s, pLen);
		if (nSymbol < 0)
		{
			return nSymbol;
		}

		if (nSymbol < 256)		// a literal
		{
			if (s->nOut == s->nOutSize)
			{
				return -1;
			}
			s->pOut[s->nOut++] = (unsigned char) nSymbol;
		}
		else if (nSymbol == 256)	// end of block
		{
			return 0;
		}
		else				// a length and a distance
		{
			nSymbol -= 257;
			if (nSymbol >= 29)
			{
				return -10;
			}
			size_t nLength = LengthBase[nSymbol] + Bits (s, LengthExtra[nSymbol]);

			nSymbol = Decode (s, pDist);
			if (nSymbol < 0)
			{
				return nSymbol;
			}
			if (nSymbol >= 30)
			{
				return -10;
			}
			size_t nDist = DistBase[nSymbol] + Bits (s, DistExtra[nSymbol]);
			if (s->bError)
			{
				return -2;
			}
			if (nDist > s->nOut)
			{
				return -11;		// before the start
			}
			if (s->nOut + nLength > s->nOutSize)
			{
				return -1;
			}
			while (nLength--)
			{
				s->pOut[s->nOut] = s->pOut[s->nOut - nDist];
				s->nOut++;
			}
		}
	}
}

static int Fixed (struct TState *s)
{
	short LenCount[MAXBITS + 1], LenSymbol[FIXLCODES];
	short DistCount[MAXBITS + 1], DistSymbol[MAXDCODES];
	struct THuffman Len = {LenCount, LenSymbol};
	struct THuffman Dist = {DistCount, DistSymbol};
	short Lengths[FIXLCODES];

	int nSymbol = 0;
	for (; nSymbol < 144; nSymbol++) Lengths[nSymbol] = 8;
	for (; nSymbol < 256; nSymbol++) Lengths[nSymbol] = 9;
	for (; nSymbol < 280; nSymbol++) Lengths[nSymbol] = 7;
	for (; nSymbol < FIXLCODES; nSymbol++) Lengths[nSymbol] = 8;
	Construct (&Len, Lengths, FIXLCODES);

	for (nSymbol = 0; nSymbol < MAXDCODES; nSymbol++) Lengths[nSymbol] = 5;
	Construct (&Dist, Lengths, MAXDCODES);

	return Codes (s, &Len, &Dist);
}

static int Dynamic (struct TState *s)
{
	static const short Order[19] = {
		16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};

	short Lengths[MAXCODES];
	short LenCount[MAXBITS + 1], LenSymbol[MAXLCODES];
	short DistCount[MAXBITS + 1], DistSymbol[MAXDCODES];
	struct THuffman Len = {LenCount, LenSymbol};
	struct THuffman Dist = {DistCount, DistSymbol};

	int nLen = Bits (s, 5) + 257;
	int nDist = Bits (s, 5) + 1;
	int nCode = Bits (s, 4) + 4;
	if (s->bError)
	{
		return -2;
	}
	if (nLen > MAXLCODES || nDist > MAXDCODES)
	{
		return -3;
	}

	// The code length code
	int nIndex;
	for (nIndex = 0; nIndex < nCode; nIndex++)
	{
		Lengths[Order[nIndex]] = (short) Bits (s, 3);
	}
	for (; nIndex < 19; nIndex++)
	{
		Lengths[Order[nIndex]] = 0;
	}
	if (s->bError)
	{
		return -2;
	}
	if (Construct (&Len, Lengths, 19) != 0)
	{
		return -4;		// must be complete
	}

	// The literal/length and distance code lengths
	nIndex = 0;
	while (nIndex < nLen + nDist)
	{
		int nSymbol = Decode (s, &Len);
		if (nSymbol < 0)
		{
			return nSymbol;
		}
		if (nSymbol < 16)
		{
			Lengths[nIndex++] = (short) nSymbol;
			continue;
		}

		short nValue = 0;	// the length to repeat
		int nRepeat;
		if (nSymbol == 16)
		{
			if (nIndex == 0)
			{
				return -5;	// nothing to repeat
			}
			nValue = Lengths[nIndex - 1];
			nRepeat = 3 + Bits (s, 2);
		}
		else if (nSymbol == 17)
		{
			nRepeat = 3 + Bits (s, 3);
		}
		else
		{
			nRepeat = 11 + Bits (s, 7);
		}
		if (s->bError)
		{
			return -2;
		}
		if (nIndex + nRepeat > nLen + nDist)
		{
			return -6;
		}
		while (nRepeat--)
		{
			Lengths[nIndex++] = nValue;
		}
	}

	if (Lengths[256] == 0)
	{
		return -9;		// no end-of-block code
	}

	// Incomplete codes are allowed only for a single length
	int nError = Construct (&Len, Lengths, nLen);
	if (nError < 0 || (nError > 0 && nLen - Len.pCount[0] != 1))
	{
		return -7;
	}
	nError = Construct (&Dist, Lengths + nLen, nDist);
	if (nError < 0 || (nError > 0 && nDist - Dist.pCount[0] != 1))
	{
		return -8;
	}

	return Codes (s, &Len, &Dist);
}

long Inflate (void *pOut, size_t nOutSize, const void *pIn, size_t nInSize)
{
	struct TState s;
	s.pOut = (unsigned char *) pOut;
	s.nOutSize = nOutSize;
	s.nOut = 0;
	s.pIn = (const unsigned char *) pIn;
	s.nInSize = nInSize;
	s.nIn = 0;
	s.nBitBuf = 0;
	s.nBitCount = 0;
	s.bError = 0;

	int bLast;
	do
	{
		bLast = Bits (&s, 1);
		int nType = Bits (&s, 2);
		if (s.bError)
		{
			return -2;
		}

		int nResult;
		switch (nType)
		{
		case 0:	nResult = Stored (&s);	break;
		case 1:	nResult = Fixed (&s);	break;
		case 2:	nResult = Dynamic (&s);	break;
		default: nResult = -1;		break;
		}
		if (nResult != 0)
		{
			return nResult;
		}
		if (s.bError)
		{
			return -2;
		}
	}
	while (!bLast);

	return (long) s.nOut;
}
