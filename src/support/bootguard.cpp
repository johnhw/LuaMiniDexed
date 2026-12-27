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
#include "bootmode.h"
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
#include <string.h>
#include <strings.h>
#include <exception>

LOGMODULE ("bootguard");

static const char RecordDir[] = "SD:/data";
static const char RecordFile[] = "SD:/data/boot.dat";	// (never in the root: see bootguard.h)

static const char SettingsFile[] = "SD:/minidexed.lua";
static const char *const ScriptDirs[] = { "SD:/lua", "SD:/lua/scripts" };	// (modules, startup.lua; scripts)

static const u32 Magic = 0x5242444D;		// "MDBR"
static const u32 Version = 1;

// One sector, rewritten in place
struct TBootRecord
{
	u32 nMagic;
	u32 nVersion;
	u32 nUnfinished;		// halves of boots that did not run StableSeconds (Begin)
	u32 nBoots;
	u32 nResetPin;			// the reset button's (0: none), from the last stable boot
	char Reason[160];		// why the last boot ended ("" if it went well)
	u32 nRAMState;			// CBootGuard::TRAMState, of the Pi
	u32 nRAMSerial;			// with this serial number (its low word)
	u32 nLate;			// boots that ran StableSeconds, then failed (Settled clears it)
	u32 nSettings;			// the settings' and scripts' stamp, as the last boot found it (0: none)
	u32 nSilent;			// resets with no word after StableSeconds, in a row (SilentResets)
	u8 Unused[512 - 10 * 4 - 160 - 4];
	u32 nCheck;
}
PACKED;

static_assert (sizeof (TBootRecord) == 512, "a boot record is one sector");
static const u32 NotSilent = ~0u;		// nSilent: this boot ran SettledSeconds

static TBootRecord s_Record;
static bool s_bRecord = false;			// read (Begin), so it may be kept
static LBA_t s_nSector = 0;			// its sector (0: not known: no raw write)
static BYTE s_nDrive = 0;
static bool s_bStable = false;			// this boot ran StableSeconds
static bool s_bFailing = false;			// Note: it is about to end
static unsigned s_nBeginTicks = 0;		// us, at Begin
static char s_LastReason[sizeof s_Record.Reason] = "";

unsigned CBootGuard::s_nLevel = 0;
unsigned CBootGuard::s_nUnfinished = 0;
bool CBootGuard::s_bButton = false;
bool CBootGuard::s_bCardCounts = false;
unsigned CBootGuard::s_nCardPin = 0;

static u32 Check (const TBootRecord &R)
{
	const u8 *p = (const u8 *) &R;
	u32 h = 2166136261u;				// FNV-1a
	for (unsigned i = 0; i < sizeof R - sizeof R.nCheck; i++)
	{
		h = (h ^ p[i]) * 16777619u;
	}
	return h;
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

static volatile bool s_bWatching = false;	// the boot's watchdog runs (till Run takes it)

// The hardware watchdog as Look sees it (core 0's main context writes them, but s_bMarked)
static volatile unsigned s_nAliveTicks = 0;	// us, when it was started last
static volatile unsigned s_nAliveMicros = 0;	// for so long (0: off)
static volatile bool s_bMarked = false;		// any core: the hang marked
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
	s_bWatching = true;
	WatchdogStart (WatchdogSeconds);
	Alive (WatchdogSeconds);
}

void CBootGuard::Alive (unsigned nSeconds)
{
	s_nAliveMicros = 0;
	s_nAliveTicks = CTimer::GetClockTicks ();
	DataSyncBarrier ();
	s_nAliveMicros = nSeconds * 1000000;
	if (s_bMarked)				// (it was slow, and goes on)
	{
		s_bMarked = false;
		CBlackBox::SetHung (false);
	}
}

void CBootGuard::Look (void)
{
	const unsigned nMicros = s_nAliveMicros, nStart = s_nAliveTicks;
	// (signed: started anew just now, it may be a little after this core's clock)
	if (   nMicros != 0 && !s_bMarked
	    && (int) (CTimer::GetClockTicks () - nStart) >= (int) (nMicros - HangMicros))
	{
		s_bMarked = true;		// (one that Alive misses, it takes back a second later)
		CBlackBox::SetHung (true);
	}
}

void CBootGuard::Kick (void)
{
	if (s_bWatching)
	{
		WatchdogStart (WatchdogSeconds);
		Alive (WatchdogSeconds);
	}
}

void CBootGuard::Handover (bool bStop)
{
	s_bWatching = false;
	if (!bStop)
	{
		return;
	}
	Alive (0);
#ifndef LEAVE_QEMU_ON_HALT
	PeripheralEntry ();
	write32 (ARM_PM_RSTC, ARM_PM_PASSWD | ARM_PM_RSTC_RESET);
	PeripheralExit ();
#endif
}

// The last panic's text
static const char *PanicReason (void)
{
	return g_LastPanic[0] != '\0' ? g_LastPanic
				       : "halted (abort, out of memory or a failed start)";
}

// A boot that failed after StableSeconds, its count cleared: the count is of
// the late ones, two halves each (Begin adds this one's second)
static void CountLate (void)
{
	if (s_Record.nLate < 4)				// (level 3's)
	{
		s_Record.nLate++;
	}
	s_Record.nUnfinished = 2 * s_Record.nLate - 1;
}

// Why this boot ends, in the record. Its half is there already (Begin's), but
// after StableSeconds
void CBootGuard::Failed (const char *pReason)
{
	strncpy (s_Record.Reason, pReason, sizeof s_Record.Reason - 1);
	s_Record.Reason[sizeof s_Record.Reason - 1] = '\0';
	if (s_bStable && s_Record.nUnfinished == 0)
	{
		CountLate ();
	}
}

// A halt, on each core that halts: the Pi restarts HaltRebootSeconds later,
// whatever the cores do meanwhile; core 0 writes why to the boot record
void CBootGuard::HaltHook (void)
{
	// (first: the sound's DMA goes round its last two chunks, loud, till the
	// restart. A panic has done it before it wrote anything: g_pPanicHook)
	CSoundBaseDevice::SilenceAll ();

	static volatile bool s_bArmed = false;
	if (!s_bArmed)
	{
		s_bArmed = true;
		WatchdogStart (HaltRebootSeconds);
	}

	static volatile bool s_bWritten = false;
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
			s_Record.nCheck = Check (s_Record);
			CBootMode::KeepRecord (&s_Record);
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
	s_Record.nCheck = Check (s_Record);
	CBootMode::KeepRecord (&s_Record);
	if (s_nSector == 0 || CBootMode::IsLocked ())
	{
		return;
	}
	// Only over the record itself: the file may have been replaced since
	// the boot (over FTP), its sector then another file's
	static TBootRecord Sector ALIGN (64);
	if (   disk_read (s_nDrive, (BYTE *) &Sector, s_nSector, 1) != RES_OK
	    || Sector.nMagic != Magic || Sector.nVersion != Version)
	{
		return;
	}
	Sector = s_Record;
	disk_write (s_nDrive, (const BYTE *) &Sector, s_nSector, 1);
}

// s_Record to RAM, and to the file unless the card is locked: in place (its
// sectors stay where they are)
bool CBootGuard::Write (void)
{
	if (!s_bRecord)
	{
		return false;
	}
	s_Record.nCheck = Check (s_Record);
	CBootMode::KeepRecord (&s_Record);
	if (CBootMode::IsLocked ())
	{
		return true;
	}

	FIL File;
	if (f_open (&File, RecordFile, FA_WRITE | FA_OPEN_EXISTING) != FR_OK)
	{
		return false;
	}
	UINT nWritten = 0;
	bool bOK =    f_write (&File, &s_Record, sizeof s_Record, &nWritten) == FR_OK
		   && nWritten == sizeof s_Record;
	f_close (&File);

	return bOK;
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

static bool Valid (const TBootRecord &R)
{
	return R.nMagic == Magic && R.nVersion == Version && R.nCheck == Check (R);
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
	if (nPin == 0 || nPin >= GPIO_PINS)
	{
		return false;
	}
	CGPIOPin Pin (nPin, GPIOModeInputPullUp);
	CTimer::SimpleMsDelay (10);
	return Pin.Read () == LOW;
}

unsigned CBootGuard::Begin (bool bLevels)
{
	memset (&s_Record, 0, sizeof s_Record);
	s_Record.nMagic = Magic;		// (no record yet: a fresh start)
	s_Record.nVersion = Version;
	s_nBeginTicks = CTimer::GetClockTicks ();

	FIL File;
	TBootRecord Read;
	UINT nRead = 0;
	if (f_open (&File, RecordFile, FA_READ) == FR_OK)
	{
		if (   f_read (&File, &Read, sizeof Read, &nRead) == FR_OK
		    && nRead == sizeof Read && Valid (Read))
		{
			s_Record = Read;
			FindSector (File);
			// (a count of 1 makes no safe boot, however often it is found)
			s_nCardPin = Read.nResetPin;
			s_bCardCounts = Read.nUnfinished > 1 || Read.nLate != 0
					|| Read.Reason[0] != '\0';
		}
		f_close (&File);
	}
	// RAM's is the last boot's, if it came through the reset, and the card's
	// too unless the card was locked, or not yet open: then only RAM's has it
	// (an older one, from a reset of an older kernel's: the card's)
	const bool bReset = CBootMode::ReadRecord (&Read);	// (else from power on, or the RAM was lost)
	if (bReset && Valid (Read) && Read.nBoots >= s_Record.nBoots)
	{
		s_Record = Read;
	}
	s_Record.Reason[sizeof s_Record.Reason - 1] = '\0';

	strcpy (s_LastReason, s_Record.Reason);
	if (bReset && s_LastReason[0] == '\0' && CBlackBox::LastHung ())
	{
		strcpy (s_LastReason, "a hang: the main loop stopped");
		// (after its minute the count was cleared: Failed's, for one that could not)
		if (s_Record.nUnfinished == 0)
		{
			CountLate ();
		}
	}

	// The count is in halves of a boot: each boot adds one as it starts;
	// one that ended with a reason written (a halt, a hang the guard saw)
	// another here. One that ended with none was a power cut, or a hang
	// only the hardware watchdog saw: a half. (Two or three quick power
	// cycles, a supply that flickers, made a safe boot: no USB, defaults.
	// The PM_RSTS register reads the same after a power-on as after the
	// watchdog: it cannot tell.)
	unsigned nHalves = s_Record.nUnfinished;
	const bool bSilent =    bReset && nHalves == 0 && s_LastReason[0] == '\0' && CBlackBox::LastCut ()
			     && !CBlackBox::LastPowerLost ()
			     && s_Record.nSilent != NotSilent;
	s_Record.nSilent = !bSilent ? 0 : s_Record.nSilent < SilentResets + 2 ? s_Record.nSilent + 1
									       : s_Record.nSilent;
	const u32 nSettings = SettingsStamp ();
	if (!bReset && nSettings != 0 && s_Record.nSettings != 0 && nSettings != s_Record.nSettings)
	{
		nHalves = 0;				// (edited on a computer: it is to be tried)
		s_Record.nLate = 0;
	}
	else if (s_LastReason[0] != '\0' && nHalves > 0)
	{
		nHalves++;
	}
	else if (!bReset && nHalves > 4 && GetRAMState () == RAMKept)
	{
		nHalves--;				// (a power cut: level 1, or as it was)
	}
	else if (s_Record.nSilent >= SilentResets)
	{
		nHalves = 4 + 2 * (s_Record.nSilent - SilentResets);
	}
	s_Record.nSettings = nSettings;
	s_nUnfinished = (nHalves + 1) / 2;
	if (s_LastReason[0] == '\0' && CBlackBox::LastPowerLost ())	// (told, and counted as any power cut)
	{
		strcpy (s_LastReason, "the power was lost for a moment: a weak supply or cable?");
	}

	// The reset button held at power-on (its pin as the last stable boot
	// had it: the settings are not read yet). Held to open a locked card
	// (reset_button.unlock_hold), it may still be down: that boot is open already
	s_bButton = CBootMode::GetRequest () != CBootMode::Normal && PinIsLow (s_Record.nResetPin);
	if (s_bButton)
	{
		CBootMode::Override (CBootMode::Normal);	// (to put something right: the card open)
	}

	s_nLevel =   nHalves >= 8 ? 3
		   : nHalves >= 6 ? 2
		   : nHalves >= 4 ? 1 : 0;
	if (s_bButton && s_nLevel < 2)
	{
		s_nLevel = 2;
	}
	if (!bLevels)
	{
		s_nLevel = 0;
	}

	// This boot counts as unfinished until it runs StableSeconds
	s_Record.nUnfinished = nHalves + 1;
	s_Record.nBoots++;
	s_Record.Reason[0] = '\0';
	s_bRecord = true;
	Write ();				// (RAM only: the card is locked until Settle)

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

bool CBootGuard::Commit (bool bCleared)
{
	if (s_bRecord)			// (what Settle changed, for the next boot after a reset)
	{
		s_Record.nCheck = Check (s_Record);
		CBootMode::KeepRecord (&s_Record);
	}
	if (CBootMode::IsLocked ())
	{
		return false;
	}

	TBootRecord Record = s_Record;
	if (bCleared)
	{
		Record.nUnfinished = 0;
		Record.nLate = 0;
		Record.Reason[0] = '\0';
	}
	Record.nCheck = Check (Record);

	// (the file is there: its one sector alone, where FatFs would take 20 ms
	// of every boot. No other task runs yet)
	if (   s_nSector != 0
	    && disk_write (s_nDrive, (const BYTE *) &Record, s_nSector, 1) == RES_OK)
	{
		return true;
	}

	f_mkdir (RecordDir);				// (there already: an error, ignored)
	FIL File;
	if (f_open (&File, RecordFile, FA_READ | FA_WRITE | FA_OPEN_ALWAYS) != FR_OK)
	{
		LOGWARN ("%s cannot be opened: boots that fail are counted only from one reset to the next",
			 RecordFile);

		return false;
	}
	UINT nWritten = 0;
	bool bOK =    f_write (&File, &Record, sizeof Record, &nWritten) == FR_OK
		   && nWritten == sizeof Record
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
	if (s_Record.nRAMSerial != Serial () || s_Record.nRAMState > RAMTriedTwice)
	{
		return RAMNotKnown;
	}
	return (TRAMState) s_Record.nRAMState;
}

bool CBootGuard::SetRAMState (TRAMState State)
{
	if (State != RAMKept && s_Record.nUnfinished > 0)
	{
		s_Record.nUnfinished--;		// (this boot ends at once, to try it: it did not fail)
	}
	s_Record.nRAMState = State;
	s_Record.nRAMSerial = Serial ();
	return s_bRecord;
}

bool CBootGuard::Stable (unsigned nResetPin)
{
	if (s_bFailing)
	{
		return false;
	}
	s_bStable = true;
	s_Record.nUnfinished = 0;
	s_Record.nResetPin = nResetPin;
	s_Record.Reason[0] = '\0';
	Write ();
	return true;
}

bool CBootGuard::KeepResetPin (unsigned nPin)
{
	if (!s_bRecord || PinIsLow (nPin))
	{
		return false;
	}
	s_Record.nResetPin = nPin;
	return nPin != s_nCardPin;
}

unsigned CBootGuard::GetResetPin (void)
{
	return s_Record.nResetPin;
}

void CBootGuard::Settled (void)
{
	if (s_bFailing)
	{
		return;
	}
	const bool bLate = s_Record.nLate != 0;
	s_Record.nLate = 0;
	s_Record.nSilent = NotSilent;
	s_Record.nCheck = Check (s_Record);
	CBootMode::KeepRecord (&s_Record);		// (RAM's is all that counts resets)
	if (bLate)					// (else nothing to write to the card)
	{
		Write ();
	}
}

void CBootGuard::Clean (void)
{
	if (CTimer::GetClockTicks () - s_nBeginTicks >= QuickSeconds * 1000000)
	{
		s_Record.nUnfinished = 0;
	}
	s_Record.nSilent = 0;
	s_Record.Reason[0] = '\0';
	Write ();
	CBlackBox::Close ();
}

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
		while (   (ff_mutex_busy (0) || ff_mutex_busy (1) || ff_mutex_busy (2) || ff_mutex_busy (3))
		       && pTimer->GetTicks () - nStart < HZ * 3)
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
