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
//     halt) counts the boots that did not get to StableSeconds of running.
//     After 2 of them the next boot is safe (level 1), after 3 safer
//     (level 2), after 4 the safest (level 3): see config.lua (SafeLevel)
//     and CKernel. A boot that ended with no reason written (a power cut,
//     or a hang only the hardware watchdog saw) counts a half: power
//     cycles alone take 4, 6 and 8. The reset button held at power-on is
//     level 2 at once.
//   * A boot that runs StableSeconds clears the count (Stable); so does a
//     reboot on purpose (Clean: md_reboot).
//   * The record is kept in RAM too (CBootMode), which a reset leaves as it
//     is: the count goes on while the card is locked (boot.mode), and from
//     the boot's first moments, before the card is known not to be (Commit
//     writes it there). There a power cut forgets it.
//
#ifndef _bootguard_h
#define _bootguard_h

#include <circle/types.h>

class CBootGuard
{
public:
	static const unsigned StableSeconds = 60;	// running this long: the boot worked
	static const unsigned WatchdogSeconds = 15;	// a boot step may take this long
	static const unsigned HaltRebootSeconds = 2;	// the panic screen shown this long
	static const unsigned MaxLevel = 3;

	static void Install (void);		// main(): the watchdog, the halt hook
	static void Kick (void);		// a boot step done (BootMark)
	static void Handover (bool bStop);	// CKernel::Run has it now (bStop: the settings turn it off)

	// SD mounted: counts this boot, returns the level (0 if !bLevels: the
	// boots are counted, the reason kept, but none is a safe one)
	static unsigned Begin (bool bLevels = true);
	// The mode is known (CBootMode::Settle): the record to the card, if it is
	// not locked. False if it could not be written
	static bool Commit (void);
	static void Stable (unsigned nResetPin);	// ran StableSeconds: the count cleared
	static void Clean (void);		// before a reboot on purpose
	// Reboots, 0.3 s on (the log written): on purpose (pReason 0: not
	// counted) or not (pReason kept, the boot counted as one that failed)
	static void Reboot (const char *pReason = 0);
	// Why the system may be about to go down (the audio stopped): the next
	// boot shows it, if this one does not end well. Not from an IRQ (it
	// writes a file): the Lua watchdog's restart (lua.watchdog_reboot, a
	// safe reset while Lua is stuck) leaves no reason, and counts a half
	static void Note (const char *pReason);

	static unsigned GetLevel (void)		{ return s_nLevel; }
	static unsigned GetUnfinished (void)	{ return s_nUnfinished; }
	static const char *GetLastReason (void);	// why the last boot ended, or ""
	static bool ButtonHeld (void)		{ return s_bButton; }

	// Whether this Pi's RAM was seen to live through a reset (CBootMode):
	// as the card's record has it, for this Pi
	enum TRAMState { RAMNotKnown, RAMTried, RAMKept };
	static TRAMState GetRAMState (void);
	static bool SetRAMState (TRAMState State);	// (false: no record. Commit writes it)

private:
	static void HaltHook (void);
	static bool Write (void);

	static unsigned s_nLevel;
	static unsigned s_nUnfinished;
	static bool s_bButton;
};

#endif
