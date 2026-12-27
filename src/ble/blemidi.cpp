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

void BLEMIDIWrite (const u8 *pMessage, size_t nLength, unsigned nTimeMs, size_t nMax,
		   TBLEMIDIPacketHandler *pHandler, void *pParam)
{
	u8 Packet[256];
	if (nMax > sizeof Packet)
	{
		nMax = sizeof Packet;
	}
	if (nLength == 0 || nMax < 5)
	{
		return;
	}
	const u8 uchHeader = 0x80 | (nTimeMs >> 7 & 0x3F), uchTime = 0x80 | (nTimeMs & 0x7F);
	size_t n = 0;
	Packet[n++] = uchHeader;
	Packet[n++] = uchTime;
	for (size_t i = 0; i < nLength; i++)
	{
		const bool bEnd = i > 0 && pMessage[i] == 0xF7;
		if (n + (bEnd ? 2 : 1) > nMax)
		{
			(*pHandler) (Packet, n, pParam);
			n = 1;
		}
		if (bEnd)
		{
			Packet[n++] = uchTime;
		}
		Packet[n++] = pMessage[i];
	}
	(*pHandler) (Packet, n, pParam);
}
