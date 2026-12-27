// Host test of rtpjournal.cpp (M12): the messages a recovery journal gives (notes
// off, pedals, wheels, pressure), from journals built here, then mutated ones (run under ASan and UBSan)
#include "rtpjournal.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <vector>
#include <string>

static int s_nFailed = 0;
static std::string s_Got;

static void Message (const uint8_t Message[3], void *pParam)
{
	char Text[32];
	snprintf (Text, sizeof Text, "%02X %d %d;", Message[0], Message[1], Message[2]);
	s_Got += Text;
	(*(unsigned *) pParam)++;
}

static void Check (const char *pWhat, const std::vector<uint8_t> &J, const char *pExpect)
{
	s_Got.clear ();
	unsigned nCalls = 0;
	unsigned n = RTPJournalRecover (J.data (), J.size (), Message, &nCalls);
	if (s_Got != pExpect || n != nCalls)
	{
		printf ("FAIL %s: got \"%s\" (%u), expected \"%s\"\n", pWhat, s_Got.c_str (), n, pExpect);
		s_nFailed++;
	}
	else
	{
		printf ("ok   %s\n", pWhat);
	}
}

// A channel journal: header (S CHAN H LENGTH), TOC, then the chapters
static std::vector<uint8_t> Channel (unsigned nChannel, uint8_t nTOC, const std::vector<uint8_t> &Chapters)
{
	size_t nLength = 3 + Chapters.size ();
	std::vector<uint8_t> C = { (uint8_t) (nChannel << 3 | (nLength >> 8 & 3)), (uint8_t) nLength, nTOC };
	C.insert (C.end (), Chapters.begin (), Chapters.end ());
	return C;
}

static std::vector<uint8_t> Journal (bool bSystem, const std::vector<std::vector<uint8_t>> &Channels)
{
	std::vector<uint8_t> J = { (uint8_t) ((bSystem ? 0x40 : 0) | 0x20 | (Channels.size () - 1)), 0x12, 0x34 };
	if (bSystem)		// a system journal of 4 bytes: header (length 4), 2 bytes
	{
		std::vector<uint8_t> S = { 0x00, 0x04, 0xAA, 0xBB };
		J.insert (J.end (), S.begin (), S.end ());
	}
	for (auto &C : Channels)
	{
		J.insert (J.end (), C.begin (), C.end ());
	}
	return J;
}

int main (void)
{
	// chapter N: 1 note log (60 on), OFFBITS for 64..71 (LOW = HIGH = 8): 64 and 66 off
	std::vector<uint8_t> N = { 0x01, 0x88, 60, 100, 0xA0 };
	Check ("chapter N alone", Journal (false, { Channel (0, 0x08, N) }), "80 64 64;80 66 64;");
	Check ("channel 10", Journal (false, { Channel (9, 0x08, N) }), "89 64 64;89 66 64;");
	// P (3 bytes), C (1 log: 1 + 2), M (length 4), W (2 bytes) before N
	std::vector<uint8_t> All = { 1, 2, 3,  0x00, 7, 100,  0x00, 0x04, 9, 9,  0x40, 0x00 };
	All.insert (All.end (), N.begin (), N.end ());
	Check ("P C M W then N", Journal (false, { Channel (2, 0xF8, All) }), "E2 64 0;82 64 64;82 66 64;");
	Check ("after a system journal", Journal (true, { Channel (0, 0x08, N) }), "80 64 64;80 66 64;");
	// two channels, the first with no N
	Check ("two channels", Journal (false, { Channel (0, 0x10, { 0x40, 0x00 }), Channel (1, 0x08, N) }),
	       "E0 64 0;81 64 64;81 66 64;");
	// C: volume (a setting: not given), the pedal up, the wheel, soft pressed 3 times
	// (a count), sostenuto's uses (no value); W: the centre; N; E (2 logs); T
	std::vector<uint8_t> Ends = { 0x04, 7, 100,  64, 0,  1, 12,  67, 0x83,  66, 0xC5,  0x00, 0x40 };
	Ends.insert (Ends.end (), N.begin (), N.end ());
	for (uint8_t b : { 0x01, 60, 1, 61, 2,  0x85 }) Ends.push_back (b);
	Check ("pedals, wheels and pressure", Journal (false, { Channel (0, 0x5E, Ends) }),
	       "B0 64 0;B0 1 12;B0 67 127;E0 0 64;80 64 64;80 66 64;D0 5 0;");
	// no OFFBITS (LOW > HIGH)
	Check ("no OFFBITS", Journal (false, { Channel (0, 0x08, { 0x01, 0x10, 60, 100 }) }), "");
	// OFFBITS over 0..15: notes 0 and 15
	Check ("notes 0 and 15", Journal (false, { Channel (0, 0x08, { 0x00, 0x01, 0x80, 0x01 }) }),
	       "80 0 64;80 15 64;");
	// no channel journals (A clear)
	Check ("A clear", { 0x00, 0x12, 0x34, 0x00, 0x04, 0x08, 0x00, 0x88, 0xFF }, "");
	// cut short: nothing past the end
	auto Short = Journal (false, { Channel (0, 0x08, N) });
	Short.pop_back ();
	Check ("cut short", Short, "");
	Check ("empty", {}, "");

	// mutations: anything may come, nothing is read out of bounds
	srand (12345);
	std::vector<std::vector<uint8_t>> Seeds = {
		Journal (false, { Channel (0, 0x08, N) }), Journal (false, { Channel (2, 0xF8, All) }), Journal (false, { Channel (0, 0x5E, Ends) }),
		Journal (true, { Channel (0, 0x10, { 0x40, 0x00 }), Channel (1, 0x08, N) }) };
	for (unsigned i = 0; i < 200000; i++)
	{
		std::vector<uint8_t> M = Seeds[i % Seeds.size ()];
		unsigned nChanges = 1 + rand () % 4;
		for (unsigned k = 0; k < nChanges; k++)
		{
			switch (rand () % 4)
			{
			case 0: if (!M.empty ()) M[rand () % M.size ()] = rand (); break;
			case 1: if (!M.empty ()) M.resize (rand () % M.size ()); break;
			case 2: M.push_back (rand ()); break;
			case 3: if (!M.empty ()) M[rand () % M.size ()] ^= 1 << (rand () % 8); break;
			}
		}
		// (a copy of its own size: ASan sees a read past it)
		uint8_t *p = (uint8_t *) malloc (M.size () ? M.size () : 1);
		memcpy (p, M.data (), M.size ());
		unsigned nCalls = 0;
		s_Got.clear ();
		RTPJournalRecover (p, M.size (), Message, &nCalls);
		free (p);
	}
	printf ("200000 mutated journals: no fault\n");

	if (s_nFailed)
	{
		printf ("%d FAILED\n", s_nFailed);
		return 1;
	}
	printf ("all passed\n");
	return 0;
}
