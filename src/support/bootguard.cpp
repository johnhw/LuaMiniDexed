//
// bootguard.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#include "bootguard.h"
#include "gpio.h"
#include "bootmode.h"
#include "keptram.h"
#include <circle/startup.h>
#include <circle/bcm2835.h>
#include <circle/bcmpropertytags.h>
#include <circle/memio.h>
#include <circle/synchronize.h>
#include <circle/logger.h>
#include <circle/gpiopin.h>
#include <circle/timer.h>
#include <circle/sound/soundbasedevice.h>
#include <circle/sched/scheduler.h>
#ifdef ARM_ALLOW_MULTI_CORE
#include <circle/multicore.h>
#endif
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <stddef.h>
#include <string.h>
#include <strings.h>
#include <exception>

LOGMODULE ("bootguard");

static const char RecordDir[] = "SD:/data";
static const char RecordFile[] = "SD:/data/boot.dat";	// (never in the root: see bootguard.h)

static const char SettingsFile[] = "SD:/minidexed.lua";
static const char *const ScriptDirs[] = { "SD:/lua", "SD:/lua/scripts" };	// (modules, startup.lua; scripts)

static const u32 Magic = 0x5242444D;		// "MDBR"
static const u32 Version = 2;			// (1, until lua-1.6: another count, all else the same)

static bool s_bRecord = false;			// this boot's is there (Begin), so it may be kept
static LBA_t s_nSector = 0;			// its sector (0: not known: no raw write)
static BYTE s_nDrive = 0;
static volatile bool s_bFailing = false;	// SHARED: any core says that the boot is about to end, core 0 kicks no more; guard: atomic
static unsigned s_nBeginTicks = 0;		// us, at Begin
static char s_LastReason[sizeof TBootRecord::Reason] = "";

// This boot's record, in RAM: what is changed there is sealed (CKeptRAM::Seal) at once, and written
// to the card by Write or Commit
static TBootRecord &Record (void)
{
	return CKeptRAM::This ()->Record;
}

unsigned CBootGuard::s_nLevel = 0;
unsigned CBootGuard::s_nUnfinished = 0;
bool CBootGuard::s_bButton = false;
bool CBootGuard::s_bCardCounts = false;
void (*CBootGuard::s_pWriter) (void (*pWrite) (void)) = 0;
volatile bool CBootGuard::s_bInWrite = false;
unsigned CBootGuard::s_nCardPin = 0;

static u32 Check (const TBootRecord &R)
{
	return CKeptRAM::Hash (&R, offsetof (TBootRecord, nCheck));
}

// The record as the card has it
static const TBootRecord &ForCard (void)
{
	static TBootRecord Sector ALIGN (64);
	Sector = Record ();
	Sector.nCheck = Check (Sector);
	return Sector;
}

// The watchdog's registers directly: no object (main() runs it before
// anything is made), and usable in a halt
static void WatchdogStart (unsigned nSeconds)
{
#ifndef LEAVE_QEMU_ON_HALT			// (QEMU would restart at once)
	PeripheralEntry ();
	write32 (ARM_PM_WDOG, ARM_PM_PASSWD | ((nSeconds << 16) & ARM_PM_WDOG_TIME));
	write32 (ARM_PM_RSTC,   ARM_PM_PASSWD | ARM_PM_RSTC_REBOOT
			      | (read32 (ARM_PM_RSTC) & ARM_PM_RSTC_CLEAR));
	PeripheralExit ();
#else
	(void) nSeconds;
#endif
}

// The hardware watchdog
// SHARED: core 0 kicks, core 1 and an interrupt look whether it did, and mark a hang (one marked wrongly is taken back); guard: atomic
volatile unsigned CBootGuard::s_nWatchdogS = 0;		// 0: off
static volatile unsigned s_nKickTicks = 0;	// us, the last kick
static volatile bool s_bMarked = false;		// any core: the hang marked
static const unsigned KickMicros = 1000000;	// at most so often
static const unsigned HangMicros = 1500000;	// marked so long before the end

static void Terminate (void)
{
	// (std::bad_alloc and the like: logged, then the halt reboots. Without
	// allocating: a Write would fail again here, and the reason be lost)
	static const char Reason[] = "C++ terminate (out of memory?)";
	strcpy (g_LastPanic, Reason);
	CLogger::Get ()->WriteNoAlloc ("main", LogPanic, Reason);
	halt ();
}

void CBootGuard::Install (void)
{
	g_pHaltHook = HaltHook;
	g_pPanicHook = CSoundBaseDevice::SilenceAll;
	std::set_terminate (Terminate);
	SetWatchdog (WatchdogSeconds);
}

// CRITICAL (stall): a Pi that is well restarts, or one that hangs never does; held by: 5 to 15 s, and off while it is changed
void CBootGuard::SetWatchdog (unsigned nSeconds)
{
	s_nWatchdogS = 0;			// (Look: not between the two)
	s_nKickTicks = CTimer::GetClockTicks () - KickMicros;
	DataSyncBarrier ();
	if (nSeconds != 0)
	{
		s_nWatchdogS = nSeconds < WatchdogSeconds ? nSeconds : WatchdogSeconds;
		Kick ();
		return;
	}
#ifndef LEAVE_QEMU_ON_HALT
	PeripheralEntry ();
	write32 (ARM_PM_RSTC, ARM_PM_PASSWD | ARM_PM_RSTC_RESET);
	PeripheralExit ();
#endif
}

void CBootGuard::Kick (void)
{
	const unsigned nNow = CTimer::GetClockTicks ();
	if (s_nWatchdogS == 0 || s_bFailing || nNow - s_nKickTicks < KickMicros)
	{
		return;
	}
	WatchdogStart (s_nWatchdogS);
	s_nKickTicks = nNow;
	if (s_bMarked)				// (it was slow, and goes on)
	{
		s_bMarked = false;
		CKeptRAM::SetHung (false);
	}
}

void CBootGuard::Hung (void)
{
	CKeptRAM::SetHung (true);
}

void CBootGuard::Look (void)
{
	const unsigned nSeconds = s_nWatchdogS, nStart = s_nKickTicks;
	// (signed: started anew just now, it may be a little after this core's clock)
	if (   nSeconds != 0 && !s_bMarked
	    && (int) (CTimer::GetClockTicks () - nStart) >= (int) (nSeconds * 1000000 - HangMicros))
	{
		s_bMarked = true;		// (one that Kick misses, it takes back a second later)
		CKeptRAM::SetHung (true);
	}
}

// The last panic's text
static const char *PanicReason (void)
{
	return g_LastPanic[0] != '\0' ? g_LastPanic
				       : "halted (abort, out of memory or a failed start)";
}

void CBootGuard::Failed (const char *pReason)
{
	TBootRecord &R = Record ();
	strncpy (R.Reason, pReason, sizeof R.Reason - 1);
	R.Reason[sizeof R.Reason - 1] = '\0';
	CKeptRAM::Seal ();
}

// A halt, on each core that halts: the Pi restarts HaltRebootSeconds later,
// whatever the cores do meanwhile; core 0 writes why to the boot record
// CRITICAL (hardware): a crash hangs with its last note, or writes over somebody's file; held by: silence, the watchdog, the tasks stopped, then one sector, and only if it still has the record's magic
void CBootGuard::HaltHook (void)
{
	// (first: the sound's DMA goes round its last two chunks, loud, till the
	// restart. A panic has done it before it wrote anything: g_pPanicHook)
	CSoundBaseDevice::SilenceAll ();

	static volatile bool s_bArmed = false;		// SHARED: any core that halts, all with the same result; guard: atomic
	if (!s_bArmed)
	{
		s_bArmed = true;
		s_bFailing = true;		// (no kick of a core that still runs puts it off)
		WatchdogStart (HaltRebootSeconds);
	}

	static volatile bool s_bWritten = false;	// SHARED: core 0 says that it writes, another waits for that; guard: atomic
#ifdef ARM_ALLOW_MULTI_CORE
	if (CMultiCoreSupport::ThisCore () != 0)
	{
		// Core 0 cannot if it waits, its interrupts off, for a lock that
		// this core held as it failed (a TG's): then this one keeps the
		// reason in RAM at least, for the next boot
		for (unsigned i = 0; i < 500 && !s_bWritten; i++)
		{
			CTimer::SimpleMsDelay (1);
		}
		if (!s_bWritten && s_bRecord)
		{
			Failed (PanicReason ());
		}
		return;
	}
#endif
	if (s_bWritten || !s_bRecord)
	{
		return;
	}
	s_bWritten = true;

	// No other task from here: the card's driver yields as it waits, and a
	// task let run would go on as if nothing had happened (or panic again:
	// one that ran out of stack), its own transfer perhaps begun
	CScheduler::Freeze ();

	// (the sector directly: no FatFs, whose state a panic may have left
	// half done; the watchdog is armed if the card hangs)
	Failed (PanicReason ());
	if (s_nSector == 0 || CBootMode::IsLocked ())
	{
		return;
	}
	// Only over the record itself: the file may have been replaced since
	// the boot (over FTP), its sector then another file's
	static TBootRecord Sector ALIGN (64);
	if (   disk_read (s_nDrive, (BYTE *) &Sector, s_nSector, 1) != RES_OK
	    || Sector.nMagic != Magic)
	{
		return;
	}
	(void) disk_write (s_nDrive, (const BYTE *) &ForCard (), s_nSector, 1);	// (the last thing before the restart)
}

// The record to the file, unless the card is locked: in place (its sectors stay where they are)
// STEPS: 1 RAM's record sealed, 2 the card's one sector in its place; cut after 1: the next boot has RAM's, or after a power cut the card's old one; retry: at the next change
bool CBootGuard::Write (void)
{
	if (!s_bRecord)
	{
		return false;
	}
	CKeptRAM::Seal ();
	if (CBootMode::IsLocked ())
	{
		return true;
	}

	// (the task is in one, and has the file open: a restart asked for just then)
	const unsigned nStart = CTimer::GetClockTicks ();
	while (s_bInWrite && CScheduler::IsActive () && CTimer::GetClockTicks () - nStart < 3 * CLOCKHZ)
	{
		CScheduler::Get ()->Yield ();
	}
	s_bInWrite = true;
	const bool bOK = WriteFile ();
	s_bInWrite = false;
	return bOK;
}

void CBootGuard::WriteSoon (void)
{
	CKeptRAM::Seal ();
	if (s_pWriter != 0)
	{
		(*s_pWriter) ([] { Write (); });
	}
	else
	{
		Write ();
	}
}

bool CBootGuard::WriteFile (void)
{
	FIL File;
	if (f_open (&File, RecordFile, FA_WRITE | FA_OPEN_EXISTING) != FR_OK)
	{
		return false;
	}
	UINT nWritten = 0;
	const bool bWritten =    f_write (&File, &ForCard (), sizeof (TBootRecord), &nWritten) == FR_OK
			      && nWritten == sizeof (TBootRecord);

	return f_close (&File) == FR_OK && bWritten;		// (the sector goes to the card here)
}

static u32 FileStamp (const FILINFO &rInfo)
{
	return ((u32) rInfo.fdate << 16 | rInfo.ftime) ^ (u32) rInfo.fsize * 16777619u;
}

// What a person changes on a computer to try it, as one number: the settings file's size and
// date, and those of each .lua file among the modules and scripts (0: there is none)
static u32 SettingsStamp (void)
{
	FILINFO Info;
	u32 nStamp = f_stat (SettingsFile, &Info) == FR_OK ? FileStamp (Info) | 1 : 0;
	for (const char *pDir : ScriptDirs)
	{
		DIR Dir;
		if (f_opendir (&Dir, pDir) != FR_OK)
		{
			continue;
		}
		while (f_readdir (&Dir, &Info) == FR_OK && Info.fname[0] != '\0')
		{
			const size_t n = strlen (Info.fname);
			if ((Info.fattrib & AM_DIR) || n < 4 || strcasecmp (Info.fname + n - 4, ".lua") != 0)
			{
				continue;		// (nor the .bak, which MiniDexed writes)
			}
			u32 h = FileStamp (Info);
			for (const char *p = Info.fname; *p != '\0'; p++)
			{
				h = (h ^ (u8) *p) * 16777619u;
			}
			nStamp += h | 1;		// (in any order)
		}
		f_closedir (&Dir);
	}
	return nStamp;
}

// The record's sector, for direct writes (one cluster holds it)
static void FindSector (const FIL &rFile)
{
	const FATFS *pFS = rFile.obj.fs;
	if (pFS != 0 && rFile.obj.sclust >= 2)
	{
		s_nSector = pFS->database + (LBA_t) pFS->csize * (rFile.obj.sclust - 2);
		s_nDrive = pFS->pdrv;
	}
}

// (0: no pin)
static bool PinIsLow (unsigned nPin)
{
	if (!CGPIO::IsPin (nPin))
	{
		return false;
	}
	CGPIOPin Pin (nPin, GPIOModeInputPullUp);
	CTimer::SimpleMsDelay (10);
	return Pin.Read () == LOW;
}

// The card's record. False: there is none
static bool ReadCard (TBootRecord &R)
{
	FIL File;
	if (f_open (&File, RecordFile, FA_READ) != FR_OK)
	{
		return false;
	}
	UINT nRead = 0;
	bool bOK =    f_read (&File, &R, sizeof R, &nRead) == FR_OK && nRead == sizeof R
		   && R.nMagic == Magic && R.nVersion <= Version && R.nCheck == Check (R);
	if (bOK)
	{
		FindSector (File);
		R.Reason[sizeof R.Reason - 1] = '\0';
		if (R.nVersion < Version)
		{
			R.nVersion = Version;
			R.nCrashes = R.nCuts = 0;
			R.nStage = CBootGuard::StageRan;
		}
	}
	f_close (&File);
	return bOK;
}

// What a boot that ended so counts as, by how far it came (bootguard.h)
enum TCount { Nothing, Cut, Crash };
static const TCount Counts[EndUnknown][CBootGuard::StageUnknown] =
{				// StageStarted	StageRan	StageSettled
	/* EndCut */		{ Cut,		Nothing,	Nothing },
	/* EndWell */		{ Cut,		Nothing,	Nothing },	// (StageStarted: QuickSeconds)
	/* EndCrashed */	{ Crash,	Crash,		Crash },
	/* EndHung */		{ Crash,	Crash,		Crash },
	/* EndPowerDip */	{ Cut,		Nothing,	Nothing },
	/* EndUnsaid */		{ Cut,		Cut,		Nothing }
};

unsigned CBootGuard::Begin (bool bLevels)
{
	s_nBeginTicks = CTimer::GetClockTicks ();

	// RAM's is the last boot's, if it came through the reset, and the card's
	// too unless the card was locked, or not yet open: then only RAM's has it
	// (an older one, from a reset of an older kernel's: the card's)
	TBootRecord &R = Record (), Card;
	const bool bReset = CKeptRAM::IsWhole ();	// (else from power on, or the RAM was lost)
	const bool bCard = ReadCard (Card);
	if (bCard)
	{
		s_nCardPin = Card.nResetPin;
		// (one cut, found at each power-on, makes no safe boot)
		s_bCardCounts =    Card.nCrashes != 0 || Card.Reason[0] != '\0'
				|| Card.nCuts + (Card.nStage == StageStarted) > 1;
	}
	if (!bReset || R.nMagic != Magic || (bCard && R.nBoots < Card.nBoots))
	{
		if (!bCard)				// (none yet: a fresh start)
		{
			memset (&Card, 0, sizeof Card);
			Card.nMagic = Magic;
			Card.nVersion = Version;
			Card.nStage = StageRan;
		}
		R = Card;
	}

	// How the last boot ended, and why
	const TBootEnd End = R.Reason[0] != '\0' ? EndCrashed : CKeptRAM::LastEnd ();
	strcpy (s_LastReason,   End == EndHung ? "a hang: the main loop stopped"
			      : End == EndPowerDip ? "the power was lost for a moment: a weak supply or cable?"
						   : R.Reason);

	const TCount Count = Counts[End][R.nStage < StageUnknown ? R.nStage : StageRan];
	const u32 nSettings = SettingsStamp ();
	if (!bReset && nSettings != 0 && R.nSettings != 0 && nSettings != R.nSettings)
	{
		R.nCrashes = R.nCuts = 0;		// (edited on a computer: it is to be tried)
	}
	else if (Count == Crash)
	{
		R.nCrashes += R.nCrashes < 4;		// (level 3's)
	}
	else if (Count == Nothing)
	{
		R.nCuts = 0;
	}
	else if (   2 * R.nCrashes + R.nCuts < 4	// (the power's alone: no further than level 1)
		 || (End != EndCut && End != EndPowerDip) || GetRAMState () != RAMKept)
	{
		R.nCuts += R.nCuts < 8;
	}
	const unsigned nSum = Count != Nothing ? 2 * R.nCrashes + R.nCuts : 0;
	s_nUnfinished = (nSum + 1) / 2;

	// The reset button held at power-on (its pin as the last stable boot
	// had it: the settings are not read yet). Held to open a locked card
	// (reset_button.unlock_hold), it may still be down: that boot is open already
	s_bButton = CBootMode::GetRequest () != CBootMode::Normal && PinIsLow (R.nResetPin);
	if (s_bButton)
	{
		CBootMode::Override (CBootMode::Normal);	// (to put something right: the card open)
	}

	s_nLevel = nSum >= 8 ? 3 : nSum >= 6 ? 2 : nSum >= 4 ? 1 : 0;
	if (s_bButton && s_nLevel < 2)
	{
		s_nLevel = 2;
	}
	if (!bLevels)
	{
		s_nLevel = 0;
	}

	R.nSettings = nSettings;
	R.nBoots++;
	R.nStage = StageStarted;
	R.Reason[0] = '\0';
	s_bRecord = true;
	CKeptRAM::Seal ();			// (RAM only: the card is locked until Settle)

	if (s_nLevel != 0)
	{
		LOGWARN ("Safe boot, level %u: %u boots did not finish%s; the last: %s", s_nLevel,
			 s_nUnfinished, s_bButton ? ", the reset button held" : "",
			 s_LastReason[0] ? s_LastReason : "(no message)");
	}
	else if (s_LastReason[0] != '\0')
	{
		LOGWARN ("The last boot ended: %s", s_LastReason);
	}

	return s_nLevel;
}

// CRITICAL (transaction): a boot that failed is taken for good (a loop), or a good one for bad; held by: RAM sealed, then one sector in its place, before any other task runs
bool CBootGuard::Commit (bool bCleared)
{
	if (CBootMode::IsLocked ())
	{
		return false;
	}

	TBootRecord R = Record ();
	if (bCleared)
	{
		R.nCrashes = R.nCuts = 0;
		R.nStage = StageRan;
		R.Reason[0] = '\0';
	}
	R.nCheck = Check (R);

	// (the file is there: its one sector alone, where FatFs would take 20 ms
	// of every boot. No other task runs yet)
	if (   s_nSector != 0
	    && disk_write (s_nDrive, (const BYTE *) &R, s_nSector, 1) == RES_OK)
	{
		return true;
	}

	(void) f_mkdir (RecordDir);				// (there already: an error, ignored)
	FIL File;
	if (f_open (&File, RecordFile, FA_READ | FA_WRITE | FA_OPEN_ALWAYS) != FR_OK)
	{
		LOGWARN ("%s cannot be opened: boots that fail are counted only from one reset to the next",
			 RecordFile);

		return false;
	}
	UINT nWritten = 0;
	bool bOK =    f_write (&File, &R, sizeof R, &nWritten) == FR_OK
		   && nWritten == sizeof R
		   && f_sync (&File) == FR_OK;
	if (bOK)
	{
		FindSector (File);
	}
	f_close (&File);

	return bOK;
}

// This Pi's serial number's low word (0: not known, as in QEMU)
static u32 Serial (void)
{
	static u32 nSerial;
	static bool bRead = false;
	if (!bRead)
	{
		bRead = true;
		CBcmPropertyTags Tags;
		TPropertyTagSerial TagSerial;
		if (Tags.GetTag (PROPTAG_GET_BOARD_SERIAL, &TagSerial, sizeof TagSerial))
		{
			nSerial = TagSerial.Serial[0];
		}
	}
	return nSerial;
}

CBootGuard::TRAMState CBootGuard::GetRAMState (void)
{
	if (Record ().nRAMSerial != Serial () || Record ().nRAMState > RAMTriedTwice)
	{
		return RAMNotKnown;
	}
	return (TRAMState) Record ().nRAMState;
}

bool CBootGuard::SetRAMState (TRAMState State)
{
	TBootRecord &R = Record ();
	if (State != RAMKept)
	{
		R.nStage = StageRan;		// (this boot ends at once, to try it: it did not fail)
	}
	R.nRAMState = State;
	R.nRAMSerial = Serial ();
	CKeptRAM::Seal ();
	return s_bRecord;
}

bool CBootGuard::Stable (unsigned nResetPin)
{
	if (s_bFailing)
	{
		return false;
	}
	Record ().nStage = StageRan;
	Record ().nResetPin = nResetPin;
	WriteSoon ();
	return true;
}

bool CBootGuard::KeepResetPin (unsigned nPin)
{
	if (!s_bRecord || PinIsLow (nPin))
	{
		return false;
	}
	Record ().nResetPin = nPin;
	CKeptRAM::Seal ();
	return nPin != s_nCardPin;
}

unsigned CBootGuard::GetResetPin (void)
{
	return Record ().nResetPin;
}

void CBootGuard::Settled (void)
{
	if (s_bFailing)
	{
		return;
	}
	TBootRecord &R = Record ();
	const bool bCrashes = R.nCrashes != 0;
	R.nCrashes = R.nCuts = 0;
	R.nStage = StageSettled;
	CKeptRAM::Seal ();
	if (bCrashes)					// (else it is all one to the card)
	{
		WriteSoon ();
	}
}

void CBootGuard::Clean (void)
{
	TBootRecord &R = Record ();
	if (R.nStage == StageStarted && CTimer::GetClockTicks () - s_nBeginTicks >= QuickSeconds * 1000000)
	{
		R.nStage = StageRan;
	}
	R.Reason[0] = '\0';
	Write ();
	CKeptRAM::Close ();
}

// CRITICAL (transaction): a save or an upload cut as by a power cut; held by: every volume waited for, 3 s at most, and no task runs between the last look and the restart
void CBootGuard::Reboot (const char *pReason)
{
	if (pReason == 0)
	{
		Clean ();
	}
	else
	{
		Note (pReason);
	}
	if (CScheduler::IsActive ())
	{
		CTimer *pTimer = CTimer::Get ();
		unsigned nStart = pTimer->GetTicks ();
		while (pTimer->GetTicks () - nStart < HZ * 3 / 10)
		{
			CScheduler::Get ()->Yield ();
		}
		// What another task does with a volume (FTP's) done first: cut
		// part way, it is as a power cut. (No task gives way between a
		// look and the next one, nor from here to the reboot)
		auto Busy = [] { for (int n = 0; n < FF_VOLUMES; n++) if (ff_mutex_busy (n)) return true; return false; };
		while (Busy () && pTimer->GetTicks () - nStart < HZ * 3)
		{
			CScheduler::Get ()->Yield ();
		}
	}
	reboot ();
}

void CBootGuard::Note (const char *pReason)
{
	s_bFailing = true;
	Failed (pReason);
	Write ();
}

const char *CBootGuard::GetLastReason (void)
{
	return s_LastReason;
}
