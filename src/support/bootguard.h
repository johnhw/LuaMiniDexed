//
// bootguard.h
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
// The boot-loop guard: the instrument must never stay down.
//
//   * The hardware watchdog runs from the first line of main() (each boot
//     step, BootMark, restarts it), so a hang anywhere becomes a restart.
//   * Every halt (an assert, a panic, an exception, abort, out of memory,
//     a failed start) restarts the Pi 2 s later (Circle's halt hook), the
//     panic screen seen meanwhile; its message is written to the boot record.
//     The sound is silenced first of all (circle-sound-unstuck.diff).
//   * The boot record (RecordFile: 512 bytes in a folder, never in the
//     card's root; rewritten in place, its sectors written directly at a
//     halt) has how far this boot came (nStage) and why it ends, if it is
//     known. The next boot finds how it ended (CKeptRAM::LastEnd, or the
//     card's record of a halt), once, and counts it by the table
//     (Counts, bootguard.cpp):
//
//                                  in the first    after it, till    later
//                                  minute          ten minutes
//       crashed, or hung           a crash         a crash           a crash
//       a reset with no word       a cut           a cut             nothing
//       the power cut, or away     a cut           nothing           nothing
//         for a moment
//       a reboot on purpose        a cut*          nothing           nothing
//
//     (* within QuickSeconds: nobody is so quick time after time, but a script or a boot.cmd
//     that reboots is. Later it is as one that ran its minute.)
//     Two crashes, early or late, or four cuts make the next boot safe (level 1), three safer
//     (level 2), four the safest (level 3): 2 * crashes + cuts from 4, 6 and 8; see config.lua
//     (SafeLevel) and CKernel. "Nothing" takes the cuts off, and that next boot is a normal one,
//     whatever crashes there were. Only SettledSeconds of running (Settled) takes those off, so a fault that
//     comes after 70 s each time makes safe boots too.
//   * Someone who tries things out (wires, settings) switches off and on
//     within the minute. So a settings file, startup.lua, script or module
//     changed since the last boot, at power-on, starts the count again (it
//     is what should be tried); and
//     cuts of the power add nothing from level 1 on, on a Pi seen to keep its
//     RAM through a reset (CBootMode): there a hang is told from a cut.
//   * The reset button held at power-on is level 2 at once (not if it was
//     held to open a locked card: that boot is to have everything).
//   * A hang is told from a power cut by a mark: when the hardware watchdog
//     is about to end the boot, the timer's interrupt or the audio's core
//     (Look), whichever still runs, puts one in the RAM that a reset leaves
//     as it is (CKeptRAM::SetHung). So does a restart because Lua is stuck
//     (Hung). A reset with no mark and no reason is one by hand
//     (a button on the Pi's RUN pin), a power cut too short to clear the RAM,
//     or a hang that stopped every core: it counts as a cut, also after the minute.
//   * The record is kept in RAM too (CKeptRAM), which a reset leaves as it
//     is: the count goes on while the card is locked (boot.mode), and from
//     the boot's first moments, before the card is known not to be (Commit
//     writes it there). There a power cut forgets it: the card's is cleared
//     as the card is locked, or each power-on would find the same count.
//
#ifndef _bootguard_h
#define _bootguard_h

#include <circle/types.h>

// One sector on the card, rewritten in place; and in the RAM that a reset leaves (CKeptRAM)
struct TBootRecord
{
	u32 nMagic;
	u32 nVersion;
	u32 nCrashes;			// as this boot began (the table above)
	u32 nBoots;
	u32 nResetPin;			// the reset button's (0: none), from the last stable boot
	char Reason[160];		// why this boot ends ("": nothing has said so)
	u32 nRAMState;			// CBootGuard::TRAMState, of the Pi
	u32 nRAMSerial;			// with this serial number (its low word)
	u32 nCuts;
	u32 nSettings;			// the settings' and scripts' stamp, as this boot found it (0: none)
	u32 nStage;			// how far this boot came: CBootGuard::TStage
	u8 Unused[512 - 10 * 4 - 160 - 4];
	u32 nCheck;			// (on the card only)
}
PACKED;

static_assert (sizeof (TBootRecord) == 512, "a boot record is one sector");

class CBootGuard
{
public:
	static const unsigned StableSeconds = 60;	// running this long: the boot worked
	static const unsigned SettledSeconds = 600;	// and this long: no fault that comes late
	static const unsigned QuickSeconds = 10;	// a reboot on purpose so soon counts as a cut
	static const unsigned WatchdogSeconds = 15;	// the most that the chip can
	static const unsigned HaltRebootSeconds = 2;	// the panic screen shown this long
	static const unsigned MaxLevel = 3;
	enum TStage { StageStarted, StageRan, StageSettled, StageUnknown };

	static void Install (void);		// main(): the watchdog, the halt hook

	// The hardware watchdog: this class's alone. It restarts the Pi unless Kick comes within
	// its time, WatchdogSeconds from Install on (a boot step may take that long).
	// Kick is cheap: once a second it does something, and nothing once the boot is failing (Note).
	// SetWatchdog: another time, at most that; 0: off
	static void SetWatchdog (unsigned nSeconds);
	static unsigned GetWatchdog (void)	{ return s_nWatchdogS; }
	static void Kick (void);
	// Whether it is about to end the boot: then this is marked as a hang (above). Any
	// context, any core, many times a second
	static void Look (void);
	static void Hung (void);		// before a reboot () for it

	// SD mounted: counts this boot, returns the level (0 if !bLevels: the
	// boots are counted, the reason kept, but none is a safe one)
	static unsigned Begin (bool bLevels = true);
	// The mode is known (CBootMode::Settle): the record to the card, if it is
	// not locked. False if it could not be written. bCleared: as of a boot
	// that went well, for a card about to be locked
	static bool Commit (bool bCleared = false);
	// The card's record has a count or a reason, which only Commit takes off it
	static bool CardCounts (void)		{ return s_bCardCounts; }
	// Ran StableSeconds (false: not, it is about to fail: Note)
	static bool Stable (unsigned nResetPin);

	// Who writes the record that Stable and Settled have changed, beside the main loop (CFileTask::Call: a card
	// may pause for seconds in a write, and the notes with it); none: they do, at once
	static void SetWriter (void (*pWriter) (void (*pWrite) (void)))	{ s_pWriter = pWriter; }
	// The reset button's pin as the settings have it, into the record now: a
	// card about to be locked would not learn it from Stable. Not one that is
	// low (held, or shorted: each power-on would be a safe boot). True if the
	// card's record has another: Commit writes it
	static bool KeepResetPin (unsigned nPin);
	static unsigned GetResetPin (void);		// (the record's; 0: none)
	static void Settled (void);		// ran SettledSeconds
	static void Clean (void);		// before a reboot on purpose
	// Reboots, 0.3 s on (the log written): on purpose (pReason 0: not
	// counted) or not (pReason kept, the boot counted as one that failed)
	static void Reboot (const char *pReason = 0);
	// Why the system may be about to go down (the audio stopped): the next
	// boot shows it, if this one does not end well. Not from an IRQ (it
	// writes a file: Hung)
	static void Note (const char *pReason);

	static unsigned GetLevel (void)		{ return s_nLevel; }
	static unsigned GetUnfinished (void)	{ return s_nUnfinished; }	// (boots, two cuts being one)
	static const char *GetLastReason (void);	// why the last boot ended, or ""
	static bool ButtonHeld (void)		{ return s_bButton; }

	// Whether this Pi's RAM was seen to live through a reset (CBootMode):
	// as the card's record has it, for this Pi
	enum TRAMState { RAMNotKnown, RAMTried, RAMKept, RAMTriedTwice };
	static TRAMState GetRAMState (void);
	static bool SetRAMState (TRAMState State);	// (false: no record. Commit writes it)

private:
	static void HaltHook (void);
	static void Failed (const char *pReason);	// the record: this boot ends so
	static bool Write (void);
	static bool WriteFile (void);
	static void WriteSoon (void);

	static volatile unsigned s_nWatchdogS;	// SHARED: core 0 sets it, core 1 and an interrupt read; guard: atomic
	static unsigned s_nLevel;
	static unsigned s_nUnfinished;
	static bool s_bButton;
	static bool s_bCardCounts;
	static void (*s_pWriter) (void (*pWrite) (void));
	static volatile bool s_bInWrite;	// SHARED: a Write of the main loop's, of the task for files or of a restart; guard: no yield; looked at and set in one, and WriteFile waits
	static unsigned s_nCardPin;
};

#endif
