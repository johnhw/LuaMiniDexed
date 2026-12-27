//
// gamepad.h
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
// USB game controllers (Circle's drivers: generic HID, wired Xbox 360 and
// One, PS3, PS4, Switch Pro), "upad1" to "upad4". Each status report is
// copied into a snapshot (it comes in USB interrupt context); Lua reads
// the snapshots from the main loop (md_pad_*, lua/gamepad.lua), which
// does all the rest: no events, nothing queued. Each is a MIDI device as
// well, of no transport: the notes and CCs a pad's buttons play are its
// (md_midi_inject), so the TGs and thru routes can tell them apart.
//
#ifndef _gamepad_h
#define _gamepad_h

#include "mididevice.h"
#include "luaapi.h"
#include <circle/usb/usbgamepad.h>
#include <circle/device.h>
#include <circle/types.h>

class CMiniDexed;

class CGamePad : public CMIDIDevice
{
public:
	static const unsigned MaxPads = 4;

	CGamePad (CMiniDexed *pSynthesizer, unsigned nIndex);
	~CGamePad (void);

	// Main loop: finds the pad, once plugged in
	void Process (boolean bPlugAndPlayUpdated);

	// The state into *pState, and the buttons pressed and released since
	// the last read (then cleared); false if there is no pad
	boolean Read (md_pad_state *pState);
	// Rumble (0 off, 1 low, 2 high) and the LEDs (0 off, 1 to 10 a
	// pattern, as TGamePadLEDMode): false if the pad has none, or not that
	boolean SetRumble (unsigned nMode);
	boolean SetLED (unsigned nMode);

	// Tests: a state as if the pad had sent it (a pad of no device;
	// pState 0: unplugged). Not over a real pad.
	void Inject (const md_pad_state *pState);

	// Pad nIndex (from 0), or 0
	static CGamePad *Get (unsigned nIndex)
	{
		return nIndex < MaxPads ? s_pThis[nIndex] : 0;
	}

private:
	static void StatusHandler (unsigned nDeviceIndex, const TGamePadState *pState);
	static void RemovedHandler (CDevice *pDevice, void *pContext);

	void Update (const md_pad_state &State);
	boolean Sent (boolean bOK, unsigned nStartTicks);	// bOK; and whether it is stuck

private:
	unsigned m_nIndex;

	// SHARED: USB's interrupt gives the state, core 0 reads it and clears what was pressed; guard: irq off
	CUSBGamePadDevice * volatile m_pDevice;
	bool m_bStuck;			// it takes no commands: none sent (main loop)
	boolean m_bPresent;		// a device, or a test's state
	md_pad_state m_State;		// pressed, released: since the last read

	static CGamePad *s_pThis[MaxPads];
};

#endif
