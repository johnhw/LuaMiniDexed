//
// blemidi.cpp
//
#include "blemidi.h"

size_t CBLEMIDIReader::Read (const u8 *pPacket, size_t nLength, u8 *pOut)
{
	if (nLength < 2 || (pPacket[0] & 0xC0) != 0x80)
	{
		return 0;
	}
	size_t nOut = 0;
	bool bTime = false;		// the last byte was a time
	for (size_t i = 1; i < nLength; i++)
	{
		u8 uchByte = pPacket[i];
		if (uchByte < 0x80)
		{
			if (bTime && !m_bSysEx && m_uchRunning)
			{
				pOut[nOut++] = m_uchRunning;
			}
			bTime = false;
			pOut[nOut++] = uchByte;
			continue;
		}
		if (!bTime)
		{
			bTime = true;
			continue;
		}
		bTime = false;
		pOut[nOut++] = uchByte;
		if (uchByte < 0xF0)
		{
			m_uchRunning = uchByte;
		}
		if (uchByte < 0xF8)
		{
			m_bSysEx = uchByte == 0xF0;
		}
	}
	return nOut;
}

size_t BLEMIDIPacket (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nTimeMs,
		      u8 *pPacket, size_t nMax, size_t *pLength)
{
	const u8 uchTime = 0x80 | (nTimeMs & 0x7F);
	size_t n = 0;
	pPacket[n++] = 0x80 | (nTimeMs >> 7 & 0x3F);
	if (nDone == 0)
	{
		pPacket[n++] = uchTime;
	}
	while (nDone < nLength)
	{
		const bool bEnd = nDone > 0 && pMessage[nDone] == 0xF7;
		if (n + (bEnd ? 2 : 1) > nMax)
		{
			break;
		}
		if (bEnd)
		{
			pPacket[n++] = uchTime;
		}
		pPacket[n++] = pMessage[nDone++];
	}
	*pLength = n;
	return nDone;
}
