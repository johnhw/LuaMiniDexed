//
// blackbox-test.cpp
//
// See blackbox-test.sh. Install () stands for a reset: the page is what it left.
//
#include "blackbox.h"
#include "stub.h"
#include <stdint.h>
#define private public		// (bootmode.cpp is not here: its lock is the test's)
#include "bootmode.h"
#undef private
#include <stdio.h>
#include <stdlib.h>

void (*g_pLogWriteHook) (const char *pText, unsigned nLength) = 0;
unsigned g_nClock = 0;
volatile bool CBootMode::s_bLocked = false;
alignas (PAGE_SIZE) u8 g_Page[PAGE_SIZE];

static int s_nFailed = 0;
static void Check (bool bOK, const char *pWhat)
{
	if (!bOK) s_nFailed++, printf ("FAILED: %s\n", pWhat);
}

typedef CBlackBox B;
static B::TEvent E[B::Events + B::AudioEvents];
static char Log[B::LogSize];

static void Write (const char *p)	{ (*g_pLogWriteHook) (p, strlen (p)); }

int main (void)
{
	memset (g_Page, 0xA5, sizeof g_Page);
	B::Add (B::KindReset);				// (before Install: nothing)
	B::Install ();
	Check (B::GetLastEnd () == 0 && B::GetEvents (true, E, 5) == 0 && B::GetLog (true, Log, 5) == 0, "a power cut: nothing");
	for (unsigned i = 0; i < 1024; i++) if (g_Page[i] != 0xA5) { Check (false, "the boot mode's part left alone"); break; }

	// A reset nobody asked for
	Write ("one\n");
	g_nClock = 5000000;
	B::Add (B::KindLoad, 1, 2);
	B::AddAudio (B::KindLate, 3000, 1);
	g_nClock += 400000;
	B::AddAudio (B::KindLate, 2500, 2);
	g_nClock += 700000;				// (a second after the first: another)
	B::AddAudio (B::KindLate, 1, 3);
	B::Install ();
	unsigned n = B::GetEvents (true, E, 9);
	Check (B::GetLastEnd () == 2 && n == 3, "a reset: kept");
	Check (!B::LastPowerLost (), "... and its power was never away");
	Check (E[0].nKind == B::KindLoad && E[0].nTime == 5000 && E[0].a == 1 && E[0].b == 2, "an event");
	Check (E[1].nKind == B::KindLate && E[1].nCount == 2 && E[1].a == 3000 && E[1].b == 2, "repeats together");
	Check (E[2].nCount == 1 && E[2].b == 3, "after a second: another");
	Check (B::GetLog (true, Log, sizeof Log) == 4 && !memcmp (Log, "one\n", 4), "the log");
	Check (B::GetEvents (false, E, 9) == 0, "this boot's: none yet");
	B::Close ();
	B::Install ();
	Check (B::GetLastEnd () == 1, "a reboot: as it should");
	Check (!B::LastCut () && !B::LastHung (), "... no cut, no hang");

	// The hardware watchdog is about to end it; or is not, after all
	B::SetHung (true);
	B::Install ();
	Check (B::GetLastEnd () == 2 && B::LastCut () && B::LastHung (), "a hang");
	B::SetHung (true);
	B::SetHung (false);
	B::Install ();
	Check (B::LastCut () && !B::LastHung (), "slow, then a reset: no hang");

	// A crash, then boots with the card locked, which cannot write it down: kept for
	// the one that opens the card
	Write ("the crash\n");
	B::Add (B::KindScript, 42, 0);
	for (int i = 0; i < 3; i++)
	{
		CBootMode::s_bLocked = true;
		B::Install ();
		Check (B::GetLastEnd () == 2 && B::LastCut () == (i == 0), "a crash before a locked boot");
		Write ("the locked boot\n");
		B::Add (B::KindScript, 1, 0);
		B::Close ();
		B::Add (B::KindScript, 2, 0);		// (nothing more: not over what is kept)
		B::AddAudio (B::KindLate, 2, 0);
		B::SetHung (true);
		if (g_pLogWriteHook != 0) Write ("more\n");
	}
	CBootMode::s_bLocked = false;
	B::Install ();
	n = B::GetEvents (true, E, 9);
	Check (B::GetLastEnd () == 2 && !B::LastCut () && !B::LastHung () && n == 1 && E[0].a == 42
	       && B::GetLog (true, Log, sizeof Log) == 10 && !memcmp (Log, "the crash\n", 10), "... told once the card is open");
	B::Close ();
	B::Install ();
	Check (B::GetLastEnd () == 1, "... and once only");

	// Round, many times
	for (int i = 0; i < 10000; i++)
	{
		g_nClock += 1000000;
		B::Add (B::KindScript, i, -i);
		B::AddAudio (B::KindRefused, i);
		char Line[64];
		snprintf (Line, sizeof Line, "line %d\n", i);
		Write (Line);
	}
	B::Install ();
	n = B::GetEvents (true, E, sizeof E / sizeof E[0]);
	bool bOK = n == B::Events + B::AudioEvents;
	for (unsigned i = 0; bOK && i < B::Events; i++) bOK = E[i].a == (int) (10000 - B::Events + i) && E[i].b == -E[i].a;
	for (unsigned i = 0; bOK && i < B::AudioEvents; i++) bOK = E[B::Events + i].a == (int) (10000 - B::AudioEvents + i);
	Check (bOK, "round: the latest, in order");
	n = B::GetLog (true, Log, sizeof Log);
	Check (n == B::LogSize && !memcmp (Log + n - 10, "line 9999\n", 10), "the log, round");
	n = B::GetLog (true, Log, 10);
	Check (n == 10 && !memcmp (Log, "line 9999\n", 10), "the log's end, for a small buffer");
	static char Long[B::LogSize * 2 + 8];
	memset (Long, 'x', sizeof Long);
	memcpy (Long + sizeof Long - 5, "end\n", 5);
	Write (Long);
	Check (B::GetLog (false, Log, sizeof Log) == B::LogSize && !memcmp (Log + B::LogSize - 4, "end\n", 4), "a line longer than the log");

	// The power away for a moment: one bit in 100 changed, but for the first words, without which nothing is read
	for (int nClosed = 0; nClosed < 2; nClosed++)
	{
		B::Install ();
		if (nClosed) B::Close ();
		srand (2);
		for (unsigned i = 1024 + 8; i < PAGE_SIZE; i++)
			for (int nBit = 0; nBit < 8; nBit++) if (rand () % 100 == 0) g_Page[i] ^= 1 << nBit;
		B::Install ();
		Check (B::LastPowerLost () == !nClosed, nClosed ? "... after a reboot: no matter" : "the power was away for a moment");
	}

	// Bits that changed (RAM a moment without power): never a wrong event, nor a read outside
	srand (1);
	unsigned nSeen = 0, nWrong = 0;
	for (int nRound = 0; nRound < 400; nRound++)
	{
		B::Install ();
		for (int i = 0; i < 20; i++) g_nClock += 2000000, B::Add (B::KindScript, i, 1234);
		for (int i = rand () % 200; i > 0; i--) g_Page[1024 + rand () % (PAGE_SIZE - 1024)] ^= 1 << rand () % 8;
		for (int i = rand () % 6; i > 0; i--) g_Page[1024 + rand () % 1024] ^= 1 << rand () % 8;
		B::Install ();
		n = B::GetEvents (true, E, sizeof E / sizeof E[0]);
		for (unsigned i = 0; i < n; i++) nSeen++, nWrong += E[i].nKind != B::KindScript || E[i].b != 1234;
		B::GetLog (true, Log, sizeof Log);
	}
	Check (nSeen > 400 && nWrong * 50 <= nSeen, "damaged: what is left is right");	// (a check of 8 bits)

	printf (s_nFailed ? "%d FAILED\n" : "blackbox: ok (a page of %d)\n", s_nFailed ? s_nFailed : PAGE_SIZE);
	return s_nFailed != 0;
}
