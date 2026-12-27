//
// rtpjournal.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
#include "rtpjournal.h"

// A controller whose last value a player hears for as long as it stays: the
// wheel, breath, foot, expression, and the pedals. (Others are settings: one
// from the journal would undo what was set here since.)
static bool Played (uint8_t nCC)
{
	return    nCC == 1 || nCC == 2 || nCC == 4 || nCC == 11
	       || nCC == 64 || nCC == 66 || nCC == 67 || nCC == 69;
}

// Chapter N, from q: the notes off given on; what comes after it
template <typename TGive>
static const uint8_t* Notes (const uint8_t* q, const uint8_t* qEnd, uint8_t nChannel, TGive Give)
{
	if (q + 2 > qEnd)
		return qEnd;
	unsigned nLogs = q[0] & 0x7F;
	const unsigned nLow = q[1] >> 4, nHigh = q[1] & 0x0F;
	if (nLogs == 127 && nLow == 15 && nHigh == 0)
		nLogs = 128;
	q += 2 + 2 * nLogs;
	for (unsigned b = nLow; b <= nHigh; b++, q++)
	{
		for (unsigned bit = 0; q < qEnd && bit < 8; bit++)
		{
			if (*q & (0x80 >> bit))
				Give (0x80 | nChannel, b * 8 + bit, 64);
		}
	}
	return q;
}

// A packet came after one or more were lost: what the sender's recovery
// journal says is played, so that a note off or a pedal's release lost on
// Wi-Fi does not leave notes hanging (M12). Notes on are not: they would come
// late. Every length is checked against the packet.
unsigned RTPJournalRecover (const uint8_t *p, size_t n,
			    void (*pMessage) (const uint8_t Message[3], void *pParam), void *pParam)
{
	unsigned nMessages = 0;
	auto Give = [&] (uint8_t nStatus, uint8_t nData1, uint8_t nData2)
	{
		const uint8_t Message[3] = { nStatus, nData1, nData2 };
		(*pMessage) (Message, pParam);
		nMessages++;
	};
	if (n < 3)
		return nMessages;
	const uint8_t nHeader = p[0];			// S Y A H TOTCHAN(4), then the checkpoint
	const unsigned nChannels = (nHeader & 0x0F) + 1;
	size_t i = 3;
	if (nHeader & 0x40)				// Y: the system journal first
	{
		if (i + 2 > n)
			return nMessages;
		const size_t nLength = ((p[i] & 0x03) << 8) | p[i + 1];
		if (nLength < 2)
			return nMessages;
		i += nLength;
	}
	if (!(nHeader & 0x20))				// A: no channel journals
		return nMessages;
	for (unsigned c = 0; c < nChannels; c++)
	{
		if (i + 3 > n)
			return nMessages;
		const uint8_t nChannel = (p[i] >> 3) & 0x0F;	// S CHAN(4) H LENGTH(10), TOC
		const size_t nLength = ((p[i] & 0x03) << 8) | p[i + 1];
		const uint8_t nTOC = p[i + 2];
		if (nLength < 3 || i + nLength > n)
			return nMessages;
		const uint8_t* q = p + i + 3;
		const uint8_t* const qEnd = p + i + nLength;
		i += nLength;
		if (nTOC & 0x80)			// P: a program change
			q += 3;
		if ((nTOC & 0x40) && q < qEnd)		// C: controllers
		{
			const uint8_t* const qNext = q + 1 + 2 * ((*q & 0x7F) + 1);
			for (q++; q < qNext && q + 2 <= qEnd; q += 2)
			{
				// S NUMBER(7), A VALUE(7); with A a count: of
				// its changes between on and off (T clear), or
				// of its uses (T set: no value)
				uint8_t nValue = q[1];
				if (nValue & 0x80)
				{
					if (nValue & 0x40)
						continue;
					nValue = nValue & 1 ? 127 : 0;
				}
				if (Played (q[0] & 0x7F))
					Give (0xB0 | nChannel, q[0] & 0x7F, nValue);
			}
			q = qNext;
		}
		if ((nTOC & 0x20) && q + 2 <= qEnd)	// M: (N)RPN, its own length
		{
			const size_t nM = ((q[0] & 0x03) << 8) | q[1];
			q += nM < 2 ? 2 : nM;
		}
		if (nTOC & 0x10)			// W: the pitch wheel
		{
			if (q + 2 <= qEnd)
				Give (0xE0 | nChannel, q[0] & 0x7F, q[1] & 0x7F);
			q += 2;
		}
		if (nTOC & 0x08)			// N: notes
			q = Notes (q, qEnd, nChannel, Give);
		if ((nTOC & 0x04) && q < qEnd)		// E: more of the notes
			q += 1 + 2 * ((*q & 0x7F) + 1);
		if ((nTOC & 0x02) && q < qEnd)		// T: channel pressure
			Give (0xD0 | nChannel, *q & 0x7F, 0);
	}
	return nMessages;
}
