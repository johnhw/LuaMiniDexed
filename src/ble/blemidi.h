//
// blemidi.h: MIDI in Bluetooth LE packets, there and back ("MIDI over Bluetooth Low Energy" 1.0, midi.org)
//
// A packet is a header (10hhhhhh: the time's upper bits), then for each message a time (1lllllll, ms) and the message.
// Its status byte may be left out (running status), and its time with it. A SysEx goes on in the next packet right after
// the header; its F7 has a time before it.
//
#ifndef _blemidi_h
#define _blemidi_h

#include <circle/types.h>
#include <stddef.h>

// Takes the header and the times out: what is left is a stream of MIDI bytes, for CMIDIParser. Any bytes may come in.
class CBLEMIDIReader
{
public:
	// pOut takes up to MaxOut (nLength) bytes. Returns how many; 0 for a packet that is none
	static size_t MaxOut (size_t nLength)	{ return 2 * nLength; }
	size_t Read (const u8 *pPacket, size_t nLength, u8 *pOut);

	void Reset (void)	{ m_uchRunning = 0; m_bSysEx = false; }

private:
	u8 m_uchRunning = 0;	// the last channel status: said again before its data, as system messages do not end it here
	bool m_bSysEx = false;
};

// One packet of a message, from its byte nDone on, in at most nMax bytes (5 or more: the connection's MTU less 3):
// returns how much of the message is done then, and the packet's length in *pLength
size_t BLEMIDIPacket (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nTimeMs,
		      u8 *pPacket, size_t nMax, size_t *pLength);

#endif
