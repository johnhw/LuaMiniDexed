//
// dnsscan.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
// Reads what a message from the network says, so every length and offset
// is checked against the message before it is used.
//
#include "dnsscan.h"
#include <string.h>

static const unsigned MaxPointers = 16;		// (a loop of pointers ends)
static const unsigned MaxRecords = 256;		// (a count no message holds)

static const uint16_t TypeA = 1;
static const uint16_t TypeAny = 255;

static unsigned Word (const uint8_t *p)
{
	return (unsigned) p[0] << 8 | p[1];
}

static bool SameName (const char *a, const char *b)
{
	for (; *a && *b; a++, b++)
	{
		char x = *a >= 'A' && *a <= 'Z' ? *a - 'A' + 'a' : *a;
		char y = *b >= 'A' && *b <= 'Z' ? *b - 'A' + 'a' : *b;
		if (x != y)
		{
			return false;
		}
	}
	return *a == *b;
}

bool DNSReadName (const uint8_t *pMsg, size_t nLength, size_t *pOffset,
		  char *pOut, size_t nOutSize)
{
	if (nOutSize == 0)
	{
		return false;
	}
	size_t nOffset = *pOffset;
	size_t nOut = 0;
	bool bJumped = false;
	unsigned nPointers = 0;
	while (true)
	{
		if (nOffset >= nLength)
		{
			return false;
		}
		const uint8_t uchLength = pMsg[nOffset];
		if ((uchLength & 0xC0) == 0xC0)			// a pointer
		{
			if (nOffset + 1 >= nLength || ++nPointers > MaxPointers)
			{
				return false;
			}
			if (!bJumped)
			{
				*pOffset = nOffset + 2;
				bJumped = true;
			}
			nOffset = (uchLength & 0x3F) << 8 | pMsg[nOffset + 1];
			continue;
		}
		if (uchLength & 0xC0)				// (reserved label types)
		{
			return false;
		}
		nOffset++;
		if (uchLength == 0)
		{
			break;
		}
		if (nOffset + uchLength > nLength)
		{
			return false;
		}
		if (nOut != 0)
		{
			if (nOut + 1 >= nOutSize)
			{
				return false;
			}
			pOut[nOut++] = '.';
		}
		if (nOut + uchLength >= nOutSize)
		{
			return false;
		}
		memcpy (pOut + nOut, pMsg + nOffset, uchLength);
		nOut += uchLength;
		nOffset += uchLength;
	}
	if (!bJumped)
	{
		*pOffset = nOffset;
	}
	pOut[nOut] = '\0';
	return true;
}

bool DNSScan (const uint8_t *pMsg, size_t nLength, const char *pName,
	      const uint8_t OwnIP[4], TDNSScan *pResult)
{
	pResult->bQuery = false;
	pResult->bAsked = false;
	pResult->bOtherAddress = false;
	if (nLength < 12)
	{
		return false;
	}
	pResult->bQuery = (pMsg[2] & 0x80) == 0;
	const unsigned nQuestions = Word (pMsg + 4);
	const unsigned nRecords = Word (pMsg + 6) + Word (pMsg + 8) + Word (pMsg + 10);
	if (nQuestions > MaxRecords || nRecords > MaxRecords)
	{
		return false;
	}

	char Name[256];
	size_t nOffset = 12;
	for (unsigned i = 0; i < nQuestions; i++)
	{
		if (!DNSReadName (pMsg, nLength, &nOffset, Name, sizeof Name)
		    || nOffset + 4 > nLength)
		{
			return false;
		}
		const unsigned nType = Word (pMsg + nOffset);
		nOffset += 4;					// type, class
		if (pResult->bQuery && (nType == TypeA || nType == TypeAny)
		    && SameName (Name, pName))
		{
			pResult->bAsked = true;
		}
	}

	for (unsigned i = 0; i < nRecords; i++)
	{
		if (!DNSReadName (pMsg, nLength, &nOffset, Name, sizeof Name)
		    || nOffset + 10 > nLength)
		{
			return false;
		}
		const unsigned nType = Word (pMsg + nOffset);
		const bool bGoodbye = Word (pMsg + nOffset + 4) == 0 && Word (pMsg + nOffset + 6) == 0;
		const unsigned nDataLength = Word (pMsg + nOffset + 8);
		nOffset += 10;
		if (nOffset + nDataLength > nLength)
		{
			return false;
		}
		if (nType == TypeA && nDataLength == 4 && !bGoodbye
		    && memcmp (pMsg + nOffset, OwnIP, 4) != 0 && SameName (Name, pName))
		{
			pResult->bOtherAddress = true;
		}
		nOffset += nDataLength;
	}
	return true;
}
