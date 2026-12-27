//
// bootmode.h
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
// The boot's mode (boot.mode): whether anything may write to the SD card.
//
//   normal    it may
//   readonly  nothing does, from power on to power off: the card's driver
//             (CEMMCDevice::Write) refuses, and FatFs before it, with
//             FR_WRITE_PROTECTED. USB drives are written as ever
//   the rest  that, and less that could go wrong on a stage: what each is
//             without is a table, lua/bootmodes.lua. Its settings are held by
//             config.lua, and C++ reads what else it needs (boot.has.* in
//             CONFIG_FIELDS), so nothing here or elsewhere asks for a mode by name
//
// The card is locked from the first line of main() (Install) and opened
// once the settings are read, if the mode is normal (Settle): a boot in
// another mode writes nothing at all.
//
// THE WAY BACK. Request (Normal), then a reboot: the next boot, and only
// that one, is normal whatever boot.mode says. (Request (Iron) makes one
// boot iron, and with minutes that boot reboots by itself after so long: a way
// back from a mode on trial that needs nobody.) The request is kept in RAM, in a page nothing else uses: a
// reset leaves the RAM as it is, a power cut does not, and no card is
// written. It is taken as the next boot starts, so a crash or a reboot
// after that is boot.mode's again.
//
// Nobody must be locked out by a Pi whose RAM does not live through a
// reset, so a card is locked only on a Pi seen to keep it: each boot
// leaves its mark in that page, and the boot record (CBootGuard) says that
// this Pi, by its serial number, was seen to. If it does not say so yet, the
// first boot that would lock the card writes that it is trying, and
// reboots; if nothing came through (a power cut just then, perhaps), once
// more. If nothing does again, the card stays writable, and the problems say so.
//
#ifndef _bootmode_h
#define _bootmode_h

#include <circle/types.h>
#include "fromlua.h"

class CBootMode
{
public:
	// (lua/bootmodes.lua's, by their place in it: core/fromlua.h has their names. C++ knows the first, the way back;
	// what the others have is their capabilities, boot.has)
	enum TMode : unsigned { Normal, Unknown = BOOT_MODE_COUNT };

	static void Install (void);		// main(), first: the card locked, the page read

	// The settings are read: Configured is this boot's mode, but for the
	// request (config.lua has allowed for it: GetRequest). Opens the
	// card, or not; may reboot, once (above). nResetPin: the settings'
	// reset button, 0: none (CBootGuard::KeepResetPin). bLetGo: the card
	// will be in RAM (CRAMCard): the boot guard cannot tell it later that
	// this boot went well, so its count is RAM's, as on a locked card
	static void Settle (TMode Configured, unsigned nResetPin = 0, bool bLetGo = false);

	static TMode Get (void)			{ return s_Mode; }	// Unknown until Settle
	static const char *GetName (TMode Mode);
	// The mode asked for this boot, or Unknown: none was. Once settled, the boot's
	static TMode GetRequest (void)		{ return s_Mode != Unknown ? s_Mode : s_Request; }
	static void Override (TMode Mode)	{ s_Request = Mode; s_nMinutes = 0; }	// (the reset button held)
	static bool IsLocked (void)		{ return s_bLocked; }
	// Whether this Pi can lock its card: its RAM was not seen to fail
	static bool CanLock (void);

	// The next boot's mode, that boot only: before a reboot. Any context.
	// nMinutes: CKernel::Run reboots it after so long (0: not)
	static const unsigned MostMinutes = 24 * 60;
	static void Request (TMode Mode, unsigned nMinutes = 0);
	static unsigned GetMinutes (void)	{ return s_nMinutes; }	// this boot's

	// The boot-loop guard's record, kept in the page too (the card may be
	// locked): 512 bytes. ReadRecord: false if the page did not come through
	static bool ReadRecord (void *pRecord);
	static void KeepRecord (const void *pRecord);

private:
	static void Lock (bool bOn);
	static void Store (void);

	static volatile bool s_bLocked;
	static TMode s_Mode;
	static TMode s_Request;
	static unsigned s_nMinutes;
	static bool s_bKept;			// the page came through the last reset
};

#endif
