//
// rtpjournal.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
// RTP-MIDI's recovery journal (RFC 6295): the notes it says are off. No
// Circle: the host test builds it (tests/host/rtpjournal).
//
#ifndef _rtpjournal_h
#define _rtpjournal_h

#include <stddef.h>
#include <stdint.h>

// pNoteOff is called with a note off (80+channel, note, 64) for each note a
// channel journal's chapter N has in its OFFBITS. Returns how many.
unsigned RTPJournalNoteOffs (const uint8_t *pJournal, size_t nSize,
			     void (*pNoteOff) (const uint8_t Message[3], void *pParam), void *pParam);

#endif
