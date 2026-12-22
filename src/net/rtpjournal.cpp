//
// rtpjournal.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
#include "rtpjournal.h"

// A packet came after one or more were lost: the notes the sender's
// recovery journal says are off (chapter N's OFFBITS, RFC 6295 A.6) are
// played off, so that a note off lost on Wi-Fi does not leave the note
// hanging (M12). The rest of the journal (controllers, notes on) is not
// applied. Every length is checked against the packet.
unsigned RTPJournalNoteOffs (const uint8_t *p, size_t n,
			     void (*pNoteOff) (const uint8_t Message[3], void *pParam), void *pParam)
{
	unsigned nOffs = 0;
	if (n < 3)
		return nOffs;
	const uint8_t nHeader = p[0];			// S Y A H TOTCHAN(4), then the checkpoint
	const unsigned nChannels = (nHeader & 0x0F) + 1;
	size_t i = 3;
	if (nHeader & 0x40)				// Y: the system journal first
	{
		if (i + 2 > n)
			return nOffs;
		const size_t nLength = ((p[i] & 0x03) << 8) | p[i + 1];
		if (nLength < 2)
			return nOffs;
		i += nLength;
	}
	if (!(nHeader & 0x20))				// A: no channel journals
		return nOffs;
	for (unsigned c = 0; c < nChannels; c++)
	{
		if (i + 3 > n)
			return nOffs;
		const uint8_t nChannel = (p[i] >> 3) & 0x0F;	// S CHAN(4) H LENGTH(10), TOC
		const size_t nLength = ((p[i] & 0x03) << 8) | p[i + 1];
		const uint8_t nTOC = p[i + 2];
		if (nLength < 3 || i + nLength > n)
			return nOffs;
		const uint8_t* q = p + i + 3;
		const uint8_t* const qEnd = p + i + nLength;
		i += nLength;
		if (nTOC & 0x80)			// P: a program change
			q += 3;
		if ((nTOC & 0x40) && q < qEnd)		// C: controllers
			q += 1 + 2 * ((*q & 0x7F) + 1);
		if ((nTOC & 0x20) && q + 2 <= qEnd)	// M: (N)RPN, its own length
		{
			const size_t nM = ((q[0] & 0x03) << 8) | q[1];
			q += nM < 2 ? 2 : nM;
		}
		if (nTOC & 0x10)			// W: the pitch wheel
			q += 2;
		if (!(nTOC & 0x08) || q + 2 > qEnd)	// N: notes
			continue;
		unsigned nLogs = q[0] & 0x7F;
		const unsigned nLow = q[1] >> 4, nHigh = q[1] & 0x0F;
		if (nLogs == 127 && nLow == 15 && nHigh == 0)
			nLogs = 128;
		q += 2 + 2 * nLogs;
		for (unsigned b = nLow; b <= nHigh && q < qEnd; b++, q++)
		{
			for (unsigned bit = 0; bit < 8; bit++)
			{
				if (*q & (0x80 >> bit))
				{
					const uint8_t Message[3] = { (uint8_t) (0x80 | nChannel), (uint8_t) (b * 8 + bit), 64 };
					(*pNoteOff) (Message, pParam);
					nOffs++;
				}
			}
		}
	}
	return nOffs;
}

