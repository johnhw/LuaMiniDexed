//
// bootguard-test.cpp
//
// See bootguard-test.sh. A boot is a child process (the guard's state is
// static), in the kernel's order: Install, Begin, Settle, then how it ends.
// The card's one sector and the RAM page are shared with it, and so last.
//
#include "bootguard.h"
#include "bootmode.h"
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

void (*g_pHaltHook) (void) = 0;
void (*g_pLogWriteHook) (const char *pText, unsigned nLength) = 0;
char g_LastPanic[160] = "";
unsigned g_nLowPin = 0;
unsigned g_nClock = 0;
alignas (PAGE_SIZE) u8 g_Page[PAGE_SIZE];

struct TShared
{
	u8 Page[PAGE_SIZE];
	u8 Card[512];
	bool bCard;			// the record is there
	bool bFull;			// it cannot be made
	unsigned nWrites;		// to the card
	u32 nSettingsSize;		// minidexed.lua's (0: none)
	// what the boot saw
	unsigned nLevel;
	bool bButton, bLocked;
	char Reason[160];
	CBootMode::TMode Asked;		// the mode asked for this boot, and its minutes
	unsigned nMinutes;
};
static TShared *s = 0;
static bool s_bProtected = false;
static FATFS s_FS = { 100, 64, 0 };

void reboot (void)	{ throw TEnded { true }; }
void halt (void)	{ throw TEnded { false }; }

FRESULT f_stat (const char *, FILINFO *pInfo)
{
	*pInfo = { s->nSettingsSize, 0x5D98, 0x7000 };
	return s->nSettingsSize != 0 ? FR_OK : FR_NO_FILE;
}
FRESULT f_open (FIL *pFile, const char *, int nMode)
{
	if ((nMode & FA_WRITE) && s_bProtected) return FR_WRITE_PROTECTED;
	if (!s->bCard)
	{
		if (!(nMode & FA_OPEN_ALWAYS)) return FR_NO_FILE;
		if (s->bFull) return FR_DENIED;
		s->bCard = true;
	}
	pFile->obj.fs = &s_FS;
	pFile->obj.sclust = 5;
	return FR_OK;
}
FRESULT f_read (FIL *, void *pBuffer, UINT nBytes, UINT *pRead)
{
	memcpy (pBuffer, s->Card, nBytes);
	*pRead = nBytes;
	return FR_OK;
}
FRESULT f_write (FIL *, const void *pBuffer, UINT nBytes, UINT *pWritten)
{
	memcpy (s->Card, pBuffer, nBytes);
	s->nWrites++;
	*pWritten = nBytes;
	return FR_OK;
}
DRESULT disk_read (BYTE, BYTE *pBuffer, LBA_t, UINT)
{
	memcpy (pBuffer, s->Card, sizeof s->Card);
	return RES_OK;
}
DRESULT disk_write (BYTE, const BYTE *pBuffer, LBA_t, UINT)
{
	if (s_bProtected) return RES_ERROR;
	memcpy (s->Card, pBuffer, sizeof s->Card);
	s->nWrites++;
	return RES_OK;
}
void disk_protect (BYTE, int bOn)	{ s_bProtected = bOn; }

enum TEnd
{
	Off,		// a power cut, or a hang, in the first minute
	Halt,		// a panic in it
	Ran,		// it ran for a minute or more, then a power cut
	LateHalt,	// a panic after the minute
	LongRun,	// it ran over 10 minutes, then a panic
	Quick,		// a reboot on purpose, 3 s after the boot
	Reboot,		// the same, 20 s after it
	Try		// the same, into headless-lockdown for 5 minutes
};

// One boot. bPower: from power on, else after a reset
// (nPin: the settings' reset button)
static unsigned Boot (bool bPower, CBootMode::TMode Mode, TEnd End, unsigned nPin = 0)
{
	if (bPower)
	{
		memset (s->Page, 0xA5, sizeof s->Page);
	}
	fflush (stdout);
	pid_t nChild = fork ();
	if (nChild == 0)
	{
		memcpy (g_Page, s->Page, sizeof g_Page);
		try
		{
			CBootMode::Install ();
			CBootGuard::Install ();
			s->nLevel = CBootGuard::Begin ();
			s->bButton = CBootGuard::ButtonHeld ();
			strcpy (s->Reason, CBootGuard::GetLastReason ());
			CBootMode::TMode Asked = CBootMode::GetRequest ();
			CBootMode::Settle (Asked != CBootMode::Unknown ? Asked : Mode, nPin);
			s->nMinutes = CBootMode::GetMinutes ();
			s->Asked = Asked;
			s->bLocked = CBootMode::IsLocked ();
			g_nClock = (End == Quick ? 3 : 20) * 1000000;
			if (End == Try) CBootMode::Request (CBootMode::HeadlessLockdown, 5);
			if (End == Quick || End == Reboot || End == Try) CBootGuard::Reboot ();
			if (End == Ran || End == LateHalt || End == LongRun) CBootGuard::Stable (nPin);
			if (End == LongRun) CBootGuard::Settled ();
			if (End == Halt || End == LateHalt || End == LongRun)
			{
				strcpy (g_LastPanic, "x: assertion failed");
				(*g_pHaltHook) ();
			}
		}
		catch (TEnded &)
		{
		}
		memcpy (s->Page, g_Page, sizeof g_Page);
		_exit (0);
	}
	int nStatus;
	waitpid (nChild, &nStatus, 0);
	if (nStatus != 0)
	{
		printf ("FAILED: a boot crashed\n");
		exit (1);
	}
	return s->nLevel;
}

static unsigned s_nFailed = 0;

static void Check (const char *pWhat, bool bOK)
{
	printf ("%s: %s\n", bOK ? "ok" : "FAILED", pWhat);
	s_nFailed += !bOK;
}

static void NewCard (void)
{
	memset (s, 0, sizeof *s);
	s->nSettingsSize = 5000;
}

// Boots that end so, one after the other: their levels as digits
static const char *Levels (unsigned nBoots, bool bPower, CBootMode::TMode Mode, TEnd End)
{
	static char Digits[32];
	for (unsigned i = 0; i < nBoots; i++)
	{
		Digits[i] = '0' + Boot (bPower, Mode, End);
	}
	Digits[nBoots] = '\0';
	return Digits;
}
#define LEVELS(what, want, ...)	{ const char *p = Levels (__VA_ARGS__);		\
				  Check (what, strcmp (p, want) == 0);		\
				  if (strcmp (p, want) != 0) printf ("  %s, not %s\n", p, want); }

int main (void)
{
	const CBootMode::TMode Normal = CBootMode::Normal, ReadOnly = CBootMode::ReadOnly;
	s = (TShared *) mmap (0, sizeof *s, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);

	NewCard ();
	LEVELS ("halts: level 1 after two, then 2, 3", "001233", 6, false, Normal, Halt);
	NewCard ();
	LEVELS ("power cuts count a half", "0000112233", 10, true, Normal, Off);
	Boot (true, Normal, Ran);
	Check ("a boot that ran: normal again", Boot (true, Normal, Off) == 0);

	// Trying things out, switched off within the minute (LONGRUN-2)
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Ran);		// (a reset: this Pi keeps its RAM)
	LEVELS ("power cuts alone, on a Pi that keeps its RAM: level 1 at most", "000011111111", 12, true, Normal, Off);
	s->nSettingsSize++;
	LEVELS ("the settings edited: used, the count again", "00001", 5, true, Normal, Off);
	NewCard ();
	Boot (false, Normal, Halt);
	Boot (false, Normal, Halt);
	s->nSettingsSize++;
	Check ("edited after two halts: used", Boot (true, Normal, Halt) == 0 && s->Reason[0] != '\0');
	LEVELS ("... and if that halts too: safe again", "0123", 4, false, Normal, Halt);
	Check ("a power cut then: as safe as it was", Boot (true, Normal, Off) == 3);
	Check ("... and again", Boot (true, Normal, Off) == 3);
	NewCard ();
	Boot (true, Normal, Ran);
	LEVELS ("hangs (a reset, no reason) go on to level 3", "000011223", 9, false, Normal, Off);
	NewCard ();
	for (int i = 0; i < 4; i++)
	{
		Boot (false, Normal, Halt);
		s->nSettingsSize++;		// (by a script, say)
	}
	Check ("changed by itself, at a reset: still a loop", s->nLevel == 2);

	// Halts after the first minute (BOOT-12)
	NewCard ();
	LEVELS ("late halts count too", "001233", 6, false, Normal, LateHalt);
	Boot (true, Normal, Ran);
	Check ("a boot that ran a minute after them: normal again", Boot (true, Normal, Ran) == 0);
	NewCard ();
	LEVELS ("halts each after 10 minutes are not a loop", "000000", 6, false, Normal, LongRun);

	// Reboots on purpose (BOOT-8)
	NewCard ();
	LEVELS ("reboots at once: a loop", "00001", 5, false, Normal, Quick);
	NewCard ();
	LEVELS ("reboots a while later: not", "000000000", 9, false, Normal, Reboot);
	NewCard ();
	Boot (false, Normal, Quick);
	Boot (false, Normal, Quick);
	Boot (false, Normal, Reboot);
	LEVELS ("one of those between them starts the count again", "0000", 4, false, Normal, Quick);

	// A card locked after boots that failed (BOOT-3)
	NewCard ();
	Boot (true, Normal, Ran);		// (then a reset: this Pi keeps its RAM)
	Boot (false, Normal, Halt);
	Boot (false, Normal, Halt);
	Check ("locked after two halts: this boot safe", Boot (true, ReadOnly, Ran) == 1 && s->bLocked);
	unsigned nWrites = s->nWrites;
	LEVELS ("the power-ons after it: not", "00000", 5, true, ReadOnly, Ran);
	Check ("... nor is a reason given again", s->Reason[0] == '\0');
	Check ("... nor anything written", s->nWrites == nWrites);
	LEVELS ("halts while it is locked are counted, in RAM", "001233", 6, false, ReadOnly, Halt);
	Check ("... and forgotten in a power cut", Boot (true, ReadOnly, Off) == 0 && s->nWrites == nWrites);

	// The reset button
	NewCard ();
	Boot (true, Normal, Ran, 5);
	g_nLowPin = 5;
	Check ("the button held at power-on: level 2", Boot (true, Normal, Off, 5) == 2 && s->bButton);
	Boot (true, Normal, Ran, 0);		// (0: what CKernel gives for a pin still low)
	Check ("a pin low for good is let go", Boot (true, Normal, Ran, 0) == 0 && !s->bButton);
	g_nLowPin = 0;

	// The button set together with a mode that locks the card (and that may have no
	// other use for it): known from the first such boot, though none ran a minute unlocked
	const CBootMode::TMode Headless = CBootMode::HeadlessLockdown;
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Reboot);		// (this Pi keeps its RAM)
	nWrites = s->nWrites;
	Boot (true, Headless, Ran, 5);
	Check ("a new button and a locked card: the pin written, once", s->bLocked && s->nWrites == nWrites + 1);
	LEVELS ("... and no more", "000", 3, true, Headless, Ran);
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Reboot);
	Boot (true, Headless, Ran, 5);
	nWrites = s->nWrites;
	Boot (true, Headless, Ran, 5);
	Check ("... nor written again", s->bLocked && s->nWrites == nWrites);
	g_nLowPin = 5;
	Check ("... held at power-on: the card open", Boot (true, Headless, Ran, 0) == 2 && s->bButton && !s->bLocked);
	Boot (true, Headless, Ran, 5);
	Check ("... low for good: locked again, not a safe boot each time", s->bLocked && s->nLevel == 0);
	Check ("... nor the next", Boot (true, Headless, Ran, 5) == 0 && s->bLocked);
	g_nLowPin = 0;

	// A mode asked for, for so many minutes
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Try);
	Check ("none asked for yet", s->Asked == CBootMode::Unknown && s->nMinutes == 0 && !s->bLocked);
	Boot (false, Normal, Reboot);
	Check ("asked for, with its minutes", s->Asked == Headless && s->nMinutes == 5 && s->bLocked);
	Boot (false, Normal, Reboot);
	Check ("that boot only", s->Asked == CBootMode::Unknown && s->nMinutes == 0 && !s->bLocked);
	Boot (false, Normal, Try);
	Boot (true, Normal, Reboot);
	Check ("nor after a power cut", s->Asked == CBootMode::Unknown && s->nMinutes == 0 && !s->bLocked);

	// No record can be made: the card is not locked (BOOT-14: main.lua says so)
	NewCard ();
	s->bFull = true;
	Boot (true, ReadOnly, Off);
	Check ("a card with no room for the record is not locked", !s->bLocked);

	printf ("bootguard: %u failed\n", s_nFailed);
	return s_nFailed != 0;
}
