//
// usbminidexedmidigadget.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Based on circle/usb/gadget/usbmidigadget.h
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
#ifndef _usbminidexedmidigadget_h
#define _usbminidexedmidigadget_h

// (Circle has no gadget mode for a Pi 5)
#if RASPPI!=5
#include <circle/usb/gadget/usbmidigadget.h>
#include "config.h"

// The Pi as a USB MIDI device (usb.gadget), with the ID and the names the
// settings give it
class CUSBMiniDexedMIDIGadget : public CUSBMIDIGadget
{
public:
	CUSBMiniDexedMIDIGadget (CInterruptSystem *pInterruptSystem, const CConfig *pConfig)
	:	CUSBMIDIGadget (pInterruptSystem, pConfig->GetUSBGadgetVendor (),
				pConfig->GetUSBGadgetProduct ()),
		m_pConfig (pConfig)
	{
	}

protected:
	// (the strings: 0 the language, 1 the maker, 2 the name. Circle's buffer
	// holds 39 characters, and asserts: config.lua lets 32 through)
	const void *GetDescriptor (u16 wValue, u16 wIndex, size_t *pLength) override
	{
		switch (wValue)
		{
		case DESCRIPTOR_STRING << 8 | 1:
			return ToStringDescriptor (m_pConfig->GetUSBGadgetMaker (), pLength);
		case DESCRIPTOR_STRING << 8 | 2:
			return ToStringDescriptor (m_pConfig->GetUSBGadgetName (), pLength);
		default:
			return CUSBMIDIGadget::GetDescriptor (wValue, wIndex, pLength);
		}
	}

private:
	const CConfig *m_pConfig;
};
#endif

#endif
