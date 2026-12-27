//
// rtpjournal.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
//
// RTP-MIDI's recovery journal (RFC 6295): what it says has ended, or where a
// pedal, a wheel or the pressure is. No Circle: the host test builds it
// (tests/host/rtpjournal).
//
#ifndef _rtpjournal_h
#define _rtpjournal_h

#include <stddef.h>
#include <stdint.h>

// pMessage is called with a MIDI message for each thing the channel journals
// have: a note off (velocity 64) for each note that is off (chapter N's
// OFFBITS), the controllers played with (chapter C: the pedals and wheels),
// the pitch wheel (W) and the channel pressure (T). Each is as it is now,
// also if it has not changed. Returns how many.
unsigned RTPJournalRecover (const uint8_t *pJournal, size_t nSize,
			    void (*pMessage) (const uint8_t Message[3], void *pParam), void *pParam);

#endif
