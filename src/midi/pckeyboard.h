//
// pckeyboard.h
//
// MiniSynth Pi - A virtual analogue synthesizer for Raspberry Pi
// Copyright (C) 2017-2020  R. Stange <rsta2@o2online.de>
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
#ifndef _pckeyboard_h
#define _pckeyboard_h

#include "mididevice.h"
#include "luaapi.h"
#include "config.h"
#include <circle/usb/usbkeyboard.h>
#include <circle/device.h>
#include <circle/types.h>

class CMiniDexed;

class CPCKeyboard : public CMIDIDevice
{
public:
	// One for each USB keyboard: ukbd1, ukbd2, ... (DEV-D9: only ukbd1
	// was used, so a keypad beside a keyboard, or a receiver that types on
	// its second interface, did nothing)
	static const unsigned MaxKeyboards = 4;

	CPCKeyboard (CMiniDexed *pSynthesizer, unsigned nIndex);
	~CPCKeyboard (void);

	void Process (boolean bPlugAndPlayUpdated);

protected:
	// The key reports go to Lua (lua/pckeyboard.lua makes the notes)
	unsigned GetRawKind (void) const override { return MD_EV_KEYS; }

private:
	template <unsigned N>
	static void KeyStatusHandlerRaw (unsigned char ucModifiers, const unsigned char RawKeys[6]);
	void Report (unsigned char ucModifiers, const unsigned char RawKeys[6]);

	static void DeviceRemovedHandler (CDevice *pDevice, void *pContext);

private:
	unsigned m_nIndex;
	char m_Name[8];			// ukbdN
	CUSBKeyboardDevice * volatile m_pKeyboard;

	static CPCKeyboard *s_pThis[MaxKeyboards];
};

#endif
