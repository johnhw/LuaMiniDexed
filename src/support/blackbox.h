//
// blackbox.h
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
//
// The black box: the last things that went wrong, and the end of the log, kept where a reset
// leaves them, so that the boot after a crash or a hang can say what came before it
// (lua/blackbox.lua writes them to the card and names them).
//
// It is in the page of RAM that a reset leaves as it is (support/keptram.h). What is written goes
// out of the caches at once: nobody says that a hang comes. A power cut loses it all.
//
//   * Events: a time, a kind, two numbers. No text, no memory, no waiting, so an audio core
//     may add one. Two rings, each written by one side only: the audio's (core 1; with a single
//     core the main loop as it makes sound), and all the rest's (core 0, any context).
//   * What repeats is counted: an event of the ring's last kind within RepeatMs of it adds one to
//     its count, keeps the greater a and the newer b. A fault that comes with every chunk
//     would else push out all that led to it.
//   * The log: what the logger writes, as it writes it (circle-log-hooks.diff), under its lock.
//
// Not for what happens all the time (notes, controllers): the ring is for what explains trouble.
//
// What is read of the last boot is not trusted: RAM without power for a moment comes back
// with bits changed. Each event has a check of its own, and one that fails is left out.
//
#ifndef _blackbox_h
#define _blackbox_h

#include <circle/types.h>
#include <circle/sysconfig.h>
#include <circle/memorymap.h>

// How a boot ended: the one answer to it (CKeptRAM::LastEnd), which the boot guard counts by and Lua
// has as a word (md_box_last_end)
enum TBootEnd
{
	EndCut,			// nothing says it, and no RAM came through: the power was cut
	EndWell,		// as it should: a reboot on purpose
	EndCrashed,		// with a reason written: a halt, a panic, the audio stopped
	EndHung,		// a hang: marked (CBootGuard::Look) before the hardware watchdog ended it
	EndPowerDip,		// the RAM came through with bits changed, as no reset leaves it: the power was away for a moment
	EndUnsaid,		// a reset, and no word: by hand, or a hang that stopped every core
	EndUnknown
};

class CBlackBox
{
public:
	// (GetKindName, and what a and b are: lua/blackbox.lua's Texts. New ones at the end: the
	// last boot's may be another version's)
	enum TKind
	{
		KindNone,
		KindBoot,		// a: the safe boot's level
		KindLate,		// sound came late. a: the chunk's time (us), b: how many so far
		KindRefused,		// the sound device took no chunk. b: how many so far
		KindNotFinite,		// a sound that was no number was silenced. b: chunks so far
		KindSlowPass,		// a slow pass of the main loop. a: us, b: of these Lua's
		KindReset,		// a full reset. a: 1 in safe mode
		KindAudioStopped,	// no chunk for some seconds
		KindLoad,		// a performance applied. a: bank, b: number
		KindGuard,		// the CPU guard. a: notes per TG now, b: degrees C
		KindProblem,		// a problem or an error (the log has it). b: how many so far
		KindLost,		// input lost, a queue was full. a: since the last, b: so far
		KindDrive,		// a USB drive. a: which, b: 1 mounted, 0 not readable, -1 taken out
		KindScript,		// a script's own (blackbox.add)
		KindUnknown
	};

	struct TEvent
	{
		u32 nTime;		// ms since the start
		u8 nKind;
		u8 nCheck;
		u16 nCount;		// of these, together
		s32 a;
		s32 b;
	};

	static void Install (void);		// CKeptRAM::Install: this boot's begun
	static void Add (TKind Kind, s32 a = 0, s32 b = 0);		// core 0, any context
	static void AddAudio (TKind Kind, s32 a = 0, s32 b = 0);	// the audio's core
	// This boot ends as it should. If the card is locked and the last one ended badly, what that
	// one left is put back, for the boot that opens the card to write it down
	static void Close (void);

	// Of the last boot (bLast) or this one: up to nMax events, the oldest first in each ring;
	// and the end of its log, up to nSize characters. How many
	static unsigned GetEvents (bool bLast, TEvent *pOut, unsigned nMax);
	static unsigned GetLog (bool bLast, char *pOut, unsigned nSize);

	// How the boot ended whose box the last one left: its own, or one put back. EndCut: there is none
	static TBootEnd GetLastEnd (void);
	static const char *GetEndName (TBootEnd End);

	static const char *GetKindName (unsigned nKind);	// 0: past the last
	static TKind GetKind (const char *pName);		// KindNone: no such name

	static const unsigned RepeatMs = 1000;
	static const bool Large = PAGE_SIZE >= 0x10000;	// (a 32-bit Pi's page is 4 KB)
	static const unsigned Events = Large ? 1024 : 64;
	static const unsigned AudioEvents = Large ? 512 : 32;
	static const unsigned LogSize = Large ? 32768 : 1280;

	// SHARED: core 0 with its interrupts adds to Main, core 1 to Audio; whoever reads leaves out what fails its check; guard: irq off + flag nCount
	template <unsigned N> struct TRing
	{
		u32 nCount;			// events since the start
		u32 nCountCheck;		// ~nCount
		u32 Pattern[14];		// (a cache line of its own; what they are for: Damaged)
		TEvent Event[N];
	};
	struct TBox
	{
		u32 nLogIn;			// characters since the start
		u32 nLogCheck;			// ~nLogIn
		u32 nKept;			// put back by Close: the TBootEnd of the boot it is of. 0: this boot's own
		u32 Pattern[13];
		TRing<Events> Main;
		TRing<AudioEvents> Audio;
		char Log[LogSize];
	};
	static_assert (sizeof (TEvent) == 16, "an event is 16 bytes");
	static bool Damaged (const TBox &rBox);			// bits of its patterns changed

private:

	template <unsigned N> static void Put (TRing<N> &rRing, TKind Kind, s32 a, s32 b);
	template <unsigned N> static unsigned Get (const TRing<N> &rRing, TEvent *pOut, unsigned nMax);
	static u8 Check (const TEvent &rEvent);
	template <unsigned N> static unsigned Flipped (const u32 (&rPattern)[N]);
	static void LogWritten (const char *pText, unsigned nLength);

	static const TBox *Box (bool bLast);
	static TBox *s_pBox;		// this boot's; 0 until Install, and once it is closed for another's
};

#endif
