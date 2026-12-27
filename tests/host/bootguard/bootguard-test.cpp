//
// bootguard-test.cpp
//
// See bootguard-test.sh. A boot is a child process (the guard's state is
// static), in the kernel's order: Install, Begin, Settle, then how it ends.
// The card's one sector and the RAM page are shared with it, and so last.
// At its end, thousands of boots: every kind of fault at many times, and users
// with none, who switch off and on, reboot and edit as they like.
//
#include "bootguard.h"
#include "bootmode.h"
#include "keptram.h"
#define private public		// (s_bUnfinished: the boots here have no RAM card)
#include "ramcard.h"
#undef private
#include <initializer_list>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

static CBootMode::TMode ModeNamed (const char *pName)	// by its name in bootmodes.lua
{
	const char *Names[] = { BOOT_MODES };
	int n = 0;
	while (n < BOOT_MODE_COUNT && strcmp (Names[n], pName)) n++;
	return (CBootMode::TMode) n;
}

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
	unsigned nBoots;
	u32 nSettingsSize;		// minidexed.lua's (0: none)
	u32 nScriptSize;		// SD:/lua/scripts/mine.lua's (0: none)
	// what the boot saw
	unsigned nLevel;
	bool bButton, bLocked;
	bool bSettled;			// it did not reboot to try the RAM
	char Reason[160];
	CBootMode::TMode Asked;		// the mode asked for this boot, and its minutes
	unsigned nMinutes;
};
static const CBootMode::TMode Headless = (CBootMode::TMode) 4;	// (bootmodes.lua's last)

static TShared *s = 0;
static bool s_bProtected = false;
static bool s_bLetGo = false;		// boot.sdram: the card let go soon after Settle
static bool s_bInRAM = false;		// it is: what is written does not come to it
static FATFS s_FS = { 100, 64, 0 };

void reboot (void)	{ throw TEnded { true }; }
void halt (void)	{ throw TEnded { false }; }

FRESULT f_stat (const char *, FILINFO *pInfo)
{
	*pInfo = { s->nSettingsSize, 0x5D98, 0x7000, 0, "minidexed.lua" };
	return s->nSettingsSize != 0 ? FR_OK : FR_NO_FILE;
}
FRESULT f_opendir (DIR *pDir, const char *pPath)
{
	pDir->n = 0;
	return s->nScriptSize != 0 && strcmp (pPath, "SD:/lua/scripts") == 0 ? FR_OK : FR_NO_FILE;
}
FRESULT f_readdir (DIR *pDir, FILINFO *pInfo)
{
	// (the .bak: MiniDexed's own, another at each boot)
	*pInfo = { s->nScriptSize, 0x5D98, 0x7000, 0, "mine.lua" };
	if (pDir->n == 1) *pInfo = { s->nBoots, 0x5D98, 0x7000, 0, "mine.lua.bak" };
	if (pDir->n++ == 2) pInfo->fname[0] = '\0';
	return FR_OK;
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
	*pWritten = nBytes;
	if (s_bInRAM) return FR_OK;
	memcpy (s->Card, pBuffer, nBytes);
	s->nWrites++;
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
	if (s_bInRAM) return RES_OK;
	memcpy (s->Card, pBuffer, sizeof s->Card);
	s->nWrites++;
	return RES_OK;
}
void DiskProtect (unsigned, bool bOn)	{ s_bProtected = bOn; }

enum TEnd
{
	Off,		// a power cut in the first minute, or a reset that nothing foresaw
	Halt,		// a panic in it
	Hang,		// a hang in it: marked before the hardware watchdog ends it
	Ran,		// it ran for a minute or more, then the same
	LateHang,	// a hang after the minute
	Audio,		// the audio stopped 50 s after the start: the watchdog ends it at 65
	Slow,		// it ran, and was once so slow that it was nearly ended
	LateHalt,	// a panic after the minute
	LongRun,	// it ran over 10 minutes, then a panic
	Long,		// over 10 minutes, then as Ran
	Quick,		// a reboot on purpose, 3 s after the boot
	Reboot,		// the same, 20 s after it
	Try,		// the same, into headless-lockdown for 5 minutes
	Unlock		// the same, into normal
};

// One boot. bPower: from power on, else after a reset
// (nPin: the settings' reset button)
bool CRAMCard::s_bUnfinished = false;

static unsigned Boot (bool bPower, CBootMode::TMode Mode, TEnd End, unsigned nPin = 0)
{
	s->nBoots++;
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
			s->bSettled = false;
			CBootMode::Settle (Asked != CBootMode::Unknown ? Asked : Mode, nPin, s_bLetGo);
			s_bInRAM = s_bLetGo;
			s->bSettled = true;
			s->nMinutes = CBootMode::GetMinutes ();
			s->Asked = Asked;
			s->bLocked = CBootMode::IsLocked ();
			g_nClock = (End == Quick ? 3 : 20) * 1000000;
			if (End == Try) CBootMode::Request (ModeNamed ("headless-lockdown"), 5);
			if (End == Unlock) CBootMode::Request (CBootMode::Normal);
			if (End == Quick || End == Reboot || End == Try || End == Unlock) CBootGuard::Reboot ();
			CBootGuard::SetWatchdog (15);
			auto Look = [] (unsigned nSeconds) { g_nClock += nSeconds * 1000000; CBootGuard::Look (); };
			if (End == Audio)
			{
				CBootGuard::Note ("the audio stopped");
				Look (10);
				CBootGuard::Stable (nPin);
				Look (4);
			}
			const bool bLong = End == LongRun || End == Long;
			if (End == Ran || End == LateHalt || End == LateHang || End == Slow || bLong)
			{
				Look (10);
				CBootGuard::Stable (nPin);
				CBootGuard::Kick ();
			}
			if (bLong) CBootGuard::Settled ();
			if (End == Hang || End == LateHang || End == Slow) Look (14);
			if (End == Slow) CBootGuard::Kick (), Look (1);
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

// The table of bootguard.h once more, for a row of boots that each end in one of nine ways: the level of
// the boot after them
struct TModel
{
	unsigned nCrashes, nCuts;
	bool bKept;			// this Pi was seen to keep its RAM
	unsigned After (char c)
	{
		if (c == 'S' || c == 'D') nCrashes = nCuts = 0;
		bool bCount = strchr ("ELDcqX", c) != 0;
		if (strchr ("ELD", c)) nCrashes += nCrashes < 4;
		else if (!bCount) nCuts = 0;
		else if (c != 'c' || !bKept || 2 * nCrashes + nCuts < 4) nCuts += nCuts < 8;
		bKept = bKept || strchr ("ELDqRX", c);		// (as the boot that finds it goes on)
		const unsigned nSum = bCount ? 2 * nCrashes + nCuts : 0;
		return nSum >= 8 ? 3 : nSum >= 6 ? 2 : nSum >= 4 ? 1 : 0;
	}
};
static const struct { char c; TEnd End; bool bPower; } Ways[] =
{
	{ 'E', Halt, false },	{ 'L', LateHalt, false },	{ 'D', LongRun, false },	// crashes: early, late, after ten minutes
	{ 'c', Off, true },	{ 'C', Ran, true },		{ 'S', Long, true },		// the power cut then
	{ 'q', Quick, false },	{ 'R', Reboot, false },		{ 'X', Ran, false }		// reboots; a reset with no word
};
static unsigned s_nModelled = 0, s_nWrong = 0;

// Every row of nBoots, from here
static void Rows (TModel Model, unsigned nBoots, bool bPower, unsigned nLevel, char *pRow, unsigned nLength)
{
	if (nBoots == 0) return;
	const TShared Before = *s;
	for (const auto &rWay : Ways)
	{
		*s = Before;
		pRow[nLength] = rWay.c;
		pRow[nLength + 1] = '\0';
		s_nModelled++;
		if (Boot (bPower, CBootMode::Normal, rWay.End) != nLevel && s_nWrong++ < 10)
			printf ("  after %.*s: level %u, not %u\n", nLength, pRow, s->nLevel, nLevel);
		TModel Next = Model;
		Rows (Next, nBoots - 1, rWay.bPower, Next.After (rWay.c), pRow, nLength + 1);
	}
	*s = Before;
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
	const CBootMode::TMode Normal = CBootMode::Normal, ReadOnly = ModeNamed ("readonly");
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
	LEVELS ("resets that nothing foresaw go on to level 3", "000112233", 9, false, Normal, Off);
	NewCard ();
	LEVELS ("hangs count as halts do", "001233", 6, false, Normal, Hang);
	Check ("... and say so", strstr (s->Reason, "a hang") != 0);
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

	// Hangs after it: marked, and so told from a switch-off
	NewCard ();
	LEVELS ("late hangs count as late halts do", "001233", 6, false, Normal, LateHang);
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Reboot);
	LEVELS ("... on a locked card too", "001233", 6, false, ReadOnly, LateHang);
	NewCard ();
	LEVELS ("the audio stopped just before the minute: counted", "001233", 6, false, Normal, Audio);
	Check ("... with its reason", strcmp (s->Reason, "the audio stopped") == 0);
	NewCard ();
	LEVELS ("switched off after its minute, time after time: never", "00000000000000000000", 20, true, Normal, Ran);
	NewCard ();
	LEVELS ("a slow moment is no hang", "00000000", 8, true, Normal, Slow);
	NewCard ();
	LEVELS ("resets with no mark after it: from the fourth", "0000112233", 10, false, Normal, Ran);
	NewCard ();
	Boot (false, Normal, Ran);
	Boot (false, Normal, Ran);
	Boot (false, Normal, Ran);
	Boot (true, Normal, Ran);
	LEVELS ("... a power cut between them starts again", "0001", 4, false, Normal, Ran);
	for (TEnd Between : { Reboot, Long })
	{
		NewCard ();
		Boot (false, Normal, Ran);
		Boot (false, Normal, Ran);
		Boot (false, Normal, Between);
		LEVELS ("... so do a reboot on purpose and a long run", "0000", 4, false, Normal, Ran);
	}

	// A script tried out, 20 s a go: each edit is run
	NewCard ();
	s->nScriptSize = 100;
	Boot (true, Normal, Ran);
	Boot (false, Normal, Ran);
	LEVELS ("power cuts with a script unchanged", "0000111", 7, true, Normal, Off);
	bool bRun = true;
	for (int i = 0; i < 10; i++)
	{
		s->nScriptSize++;
		bRun = bRun && Boot (true, Normal, Off) == 0;
	}
	Check ("... and changed each time: run each time", bRun);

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
	const CBootMode::TMode Headless = ModeNamed ("headless-lockdown");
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

	// The reset button held till the Pi restarts, to open the card: that boot is a whole one
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Reboot);
	Boot (true, ReadOnly, Ran, 5);
	Boot (false, ReadOnly, Unlock, 5);
	g_nLowPin = 5;
	Check ("the button still held as the card opens: no safe boot", Boot (false, ReadOnly, Reboot, 5) == 0
	       && !s->bButton && !s->bLocked);
	g_nLowPin = 0;
	Boot (false, Normal, Try, 5);
	g_nLowPin = 5;
	Check ("held as a mode on trial starts: open, and for as long as one likes",
	       Boot (false, Normal, Off, 5) == 2 && s->bButton && !s->bLocked && s->nMinutes == 0);
	g_nLowPin = 0;

	// The pin learnt by a boot that hangs at once, its card locked: known to the next
	NewCard ();
	Boot (true, Normal, Ran);
	Boot (false, Normal, Reboot);
	Boot (false, Headless, Hang, 5);
	g_nLowPin = 5;
	Check ("a new button, a locked card and a hang: the button held then opens it",
	       Boot (false, Headless, Off, 5) == 2 && s->bButton && !s->bLocked);
	g_nLowPin = 0;

	// A card of lua-1.6: its count is dropped (it was of halves), its pin and what it says of the RAM are not
	NewCard ();
	Boot (true, Normal, Ran, 5);
	Boot (false, Normal, Halt, 5);
	Boot (false, Normal, Halt, 5);
	TBootRecord &R = *(TBootRecord *) s->Card;
	R.nVersion = 1;
	R.nCheck = CKeptRAM::Hash (&R, offsetof (TBootRecord, nCheck));
	Check ("a record of the last release: its reason, no count", Boot (true, ReadOnly, Ran, 5) == 0 && s->Reason[0] != '\0');
	Check ("... and the RAM is not tried again", s->bSettled && s->bLocked);
	g_nLowPin = 5;
	Check ("... and the pin is known", Boot (true, ReadOnly, Off, 5) == 2 && s->bButton);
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

	// The power cut in the one reboot that tries the RAM
	NewCard ();
	Boot (true, ReadOnly, Ran);			// (tries, and reboots: Settle)
	Check ("the RAM not known: a reboot to try it", !s->bSettled);
	Boot (true, ReadOnly, Ran);			// (the power cut then: tries again)
	Check ("cut off as it tries the RAM: it tries once more", !s->bSettled);
	Check ("... and locks the card then", Boot (false, ReadOnly, Ran) == 0 && s->bLocked);
	Check ("... and is locked from then on", Boot (true, ReadOnly, Ran) == 0 && s->bLocked);
	NewCard ();
	for (int i = 0; i < 3; i++) Boot (true, ReadOnly, Ran);
	Boot (true, ReadOnly, Off);
	Check ("a Pi that loses its RAM: tried twice, then left open", !s->bLocked && s->nLevel == 0);

	// A sync that could not be finished: nothing is written, whatever the mode (config.lua makes it ReadOnly), and no
	// reboot after reboot to try the RAM
	for (CBootMode::TMode Mode : { ReadOnly, (CBootMode::TMode) Normal })
	{
		NewCard ();
		CRAMCard::s_bUnfinished = true;
		for (int i = 0; i < 3; i++)
		{
			Boot (true, Mode, Ran);
			Check ("a card half written: locked, and the boot goes on", s->bLocked && s->bSettled);
		}
		CRAMCard::s_bUnfinished = false;
	}

	// The card in RAM (boot.sdram): a boot cannot tell it that it went well
	NewCard ();
	s_bLetGo = true;
	Check ("in RAM: power cuts after good boots make no safe one", !strcmp (Levels (12, true, Normal, Ran), "000000000000"));
	Check ("... nor do short ones", !strcmp (Levels (8, true, Normal, Off), "00000000"));
	Check ("... halts do", !strcmp (Levels (5, false, Normal, Halt), "00123"));
	Boot (true, Normal, Ran);
	Boot (true, Normal, Off, 7);
	g_nLowPin = 7;
	Boot (true, Normal, Ran, 7);
	Check ("... and the card knows the reset button's pin", s->bButton);
	g_nLowPin = 0;
	s_bLetGo = false;

	// Every row of up to four boots, and longer ones, against the table's model
	char Row[32];
	for (int bKept = 0; bKept < 2; bKept++)
	{
		NewCard ();
		Boot (true, Normal, Ran);
		if (bKept) Boot (false, Normal, Ran), Boot (true, Normal, Long);
		Rows ({ 0, 0, bKept != 0 }, 4, true, 0, Row, 0);
	}
	srand (3);
	for (unsigned nRow = 0; nRow < 300; nRow++)
	{
		NewCard ();
		Boot (true, Normal, Ran);
		TModel Model = { 0, 0, false };
		bool bPower = true;
		unsigned nLevel = 0;
		for (unsigned i = 0; i < 12; i++, s_nModelled++)
		{
			const auto &rWay = Ways[rand () % 9];
			if (Boot (bPower, Normal, rWay.End) != nLevel) s_nWrong++;
			bPower = rWay.bPower;
			nLevel = Model.After (rWay.c);
		}
	}
	printf ("%u boots against the model, %u at another level\n", s_nModelled, s_nWrong);
	Check ("as the table has it", s_nWrong == 0);

	// Many boots. A fault that comes at every boot but a safe one: caught within 9, every time.
	// (Level 1 leaves the scripts out, 2 the network and the screen, 3 USB)
	unsigned nBoots = 0;
	for (int bLocked = 0; bLocked < 2; bLocked++)
	{
		for (TEnd Fault : { Off, Halt, Hang, Ran, LateHang, LateHalt, Audio })
		{
			for (unsigned nCures = 1; nCures <= 3; nCures++)
			{
				NewCard ();
				Boot (true, Normal, Ran);
				Boot (false, Normal, Long);
				bool bPower = true;
				unsigned i = 0;
				while (i < 12 && Boot (bPower, bLocked ? ReadOnly : Normal, Fault) < nCures) bPower = false, i++;
				nBoots += i;
				if (i > 8) Check ("a fault at every boot is caught", false);
				for (i = 0; i < 3; i++) Boot (false, Normal, Long);
				if (s->nLevel != 0) Check ("... and forgotten once it is gone", false);
			}
		}
	}
	// No fault: the power cut at any time, and now and then so short that the RAM lives; reboots;
	// edits. Those who let one run a minute now and then meet no safe boot but by four starts
	// of under a minute, or resets that nobody asked for, in a row
	unsigned nNeedless = 0, nHigh = 0;
	srand (1);
	for (unsigned nUser = 0; nUser < 400; nUser++)
	{
		NewCard ();
		Boot (true, Normal, Ran);
		bool bPower = true;
		unsigned nShort = 0;
		for (unsigned i = 0; i < 25; i++, nBoots++)
		{
			static const TEnd Ends[] = { Off, Off, Quick, Reboot, Ran, Ran, Ran, Slow, Long, Long };
			const TEnd End = Ends[rand () % 10];
			if (rand () % 8 == 0) s->nSettingsSize++;
			const unsigned nLevel = Boot (bPower, nUser & 1 ? ReadOnly : Normal, End);
			nNeedless += nLevel > 0 && nShort < 4;
			if (nLevel > 0 && nShort < 4) printf ("user %u boot %u level %u power %d short %u: %s\n", nUser, i, nLevel, bPower, nShort, s->Reason);
			nHigh += nLevel > 1;
			bPower = End != Quick && End != Reboot && rand () % 20 != 0;
			nShort = End == Off || End == Quick || (!bPower && (End == Ran || End == Slow)) ? nShort + 1 : 0;
		}
	}
	printf ("%u boots; of users with no fault, %u needless safe ones\n", nBoots, nNeedless);
	Check ("no needless safe boot", nNeedless == 0);
	Check ("nor one past level 1 but after a row of short starts", nHigh < 20);

	printf ("bootguard: %u failed\n", s_nFailed);
	return s_nFailed != 0;
}
