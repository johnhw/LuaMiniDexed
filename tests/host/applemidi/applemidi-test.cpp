// Host test of the RTP-MIDI packet parser in src/net/applemidi.cpp
// (applemidi-test.sh cuts the parser out of the source, as parser.inc):
// what is played from packets in order, late, repeated, lost, from a new
// count; a SysEx in segments; then mutated packets, for the sanitizers.
#include <assert.h>
#include <circle/types.h>
#include <stdio.h>
#include <string.h>
#include <random>
#include <string>
#include <vector>
#define PACKED __attribute__ ((packed))
#define LOGMODULE(name)
#define LOGDBG(...)
#define le2be16(v) __builtin_bswap16 (v)
#define le2be32(v) __builtin_bswap32 (v)
#define be2le16(v) __builtin_bswap16 (v)
#define be2le32(v) __builtin_bswap32 (v)
struct CTimer { static u64 GetClockTicks64 () { return 0; } };
struct CAppleMIDIHandler
{
	std::string Heard;
	void OnAppleMIDIDataReceived (const u8 *p, size_t n)
	{
		char Hex[4];
		for (size_t i = 0; i < n; i++)
		{
			snprintf (Hex, sizeof Hex, "%02X ", p[i]);
			Heard += Hex;
		}
	}
};
#include "midiparser.h"
#include "rtpjournal.h"
#include "parser.inc"

static int s_nFailed = 0;
static CAppleMIDIHandler s_Handler;
static int s_nExpected;		// as CAppleMIDIParticipant keeps it

static std::vector<u8> Packet (u16 nSequence, const std::vector<u8> &MIDI)
{
	std::vector<u8> P = { 0x80, 0x61, (u8) (nSequence >> 8), (u8) nSequence,
			      0, 0, 0, 0, 0, 0, 0, 1, (u8) MIDI.size () };
	P.insert (P.end (), MIDI.begin (), MIDI.end ());
	return P;
}

static void Receive (const std::vector<u8> &P)
{
	TRTPMIDI Out;
	if (ParseMIDIPacket (P.data (), P.size (), &Out, &s_Handler, s_nExpected))
	{
		s_nExpected = (u16) (Out.nSequence + 1);
	}
}

static void Check (const char *pWhat, const char *pHeard, int nExpected)
{
	if (s_Handler.Heard != pHeard || s_nExpected != nExpected)
	{
		printf ("FAILED %s: heard %s(expected %s), next %d (expected %d)\n", pWhat,
			s_Handler.Heard.c_str (), pHeard, s_nExpected, nExpected);
		s_nFailed++;
	}
	s_Handler.Heard.clear ();
}

int main (void)
{
	s_nExpected = -1;
	Receive (Packet (10, { 0x90, 48, 100 }));
	Check ("the first", "90 30 64 ", 11);
	Receive (Packet (12, { 0x80, 60, 64 }));
	Receive (Packet (11, { 0x90, 60, 100 }));
	Check ("a note on after its note off", "80 3C 40 ", 13);
	Receive (Packet (12, { 0x80, 60, 64 }));
	Check ("a repeat", "", 13);
	Receive (Packet (13, { 0x90, 50, 100 }));
	Check ("the next in order", "90 32 64 ", 14);
	Receive (Packet (0x9000, { 0x90, 51, 100 }));
	Check ("a new count", "90 33 64 ", 0x9001);

	s_nExpected = 0xFFFF;
	Receive (Packet (0xFFFF, { 0x90, 1, 2 }));
	Receive (Packet (0, { 0x90, 3, 4 }));
	Receive (Packet (0xFFFF, { 0x90, 1, 2 }));
	Receive (Packet (1, { 0x90, 5, 6 }));
	Check ("over the wrap", "90 01 02 90 03 04 90 05 06 ", 2);

	Receive (Packet (2, { 0xF0, 1, 2, 0xF0 }));
	Receive (Packet (3, { 0xF7, 3, 4, 0xF7 }));
	Receive (Packet (2, { 0xF0, 1, 2, 0xF0 }));
	Receive (Packet (4, { 0xF7, 5, 0xF7 }));
	Check ("a SysEx in segments, one repeated", "F0 01 02 03 04 F7 ", 5);

	Receive (Packet (5, { 0xF0, 0x43, 1, 2, 0xF0 }));
	Receive (Packet (7, { 0xF7, 5, 6, 0xF7 }));
	Check ("a SysEx, its middle segment lost", "F0 43 01 02 ", 8);
	Receive (Packet (8, { 0xF0, 0x43, 1, 2, 0xF0 }));
	Receive (Packet (9, { 0x90, 60, 100 }));
	Receive (Packet (10, { 0xF7, 40, 41, 0xF7 }));
	Check ("a segment after a note", "F0 43 01 02 90 3C 64 ", 11);
	s_nExpected = -1;
	Receive (Packet (20, { 0xF0, 0x43, 1, 0xF0 }));
	s_nExpected = -1;
	Receive (Packet (30, { 0xF7, 40, 41, 0xF7 }));
	Check ("a segment of another session", "F0 43 01 ", 31);

	std::vector<u8> Marked = Packet (31, { 0x90, 61, 100 });
	Marked[1] |= 0x80;
	Receive (Marked);
	Check ("the marker bit set", "90 3D 64 ", 32);

	// (J: a journal, channel 1's pressure 5 and nothing else)
	std::vector<u8> Journal = Packet (34, { 0x90, 62, 100 });
	Journal[12] |= 0x40;
	for (u8 b : { 0x20, 0, 32, 0x00, 4, 0x02, 5 }) Journal.push_back (b);
	Receive (Journal);
	Check ("pressure from the journal", "D0 05 90 3E 64 ", 35);

	std::mt19937 Random (1);
	for (unsigned i = 0; i < 200000; i++)
	{
		std::vector<u8> P = Packet (Random (), { 0x90, 60, 100, 0, 0xF0, 1, 2, 0xF7, 0, 0xB0, 7, 9 });
		P[12] |= Random () & 0xE0;
		for (unsigned n = Random () % 4; n > 0; n--)
		{
			P[12 + Random () % (P.size () - 12)] = Random ();
		}
		P.resize (P.size () - Random () % 8);
		P.shrink_to_fit ();
		Receive (P);
		s_Handler.Heard.clear ();
	}

	if (s_nFailed == 0)
	{
		printf ("applemidi: all passed\n");
	}
	return s_nFailed != 0;
}
