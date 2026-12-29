//
// midikeyboard.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Original author of this class:
//	R. Stange <rsta2@o2online.de>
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
#ifndef _midikeyboard_h
#define _midikeyboard_h

#include "mididevice.h"
#include "midiparser.h"
#include <circle/usb/usbmidi.h>
#include <circle/device.h>
#include <circle/types.h>

class CMiniDexed;

class CMIDIKeyboard : public CMIDIDevice
{
public:
	CMIDIKeyboard (CMiniDexed *pSynthesizer, unsigned nInstance = 0);
	~CMIDIKeyboard (void);

	void Process (boolean bPlugAndPlayUpdated);

private:
	static void MIDIPacketHandler (unsigned nCable, u8 *pPacket, unsigned nLength, unsigned nDevice, void *pParam);
	static void DeviceRemovedHandler (CDevice *pDevice, void *pContext);
	static void CableMessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

	void USBMIDIMessageHandler (const u8 *pPacket, unsigned nLength, unsigned nCable);

	bool HandlePacket (const u8 *pData, size_t nLength, unsigned nCable) override;

	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;
	size_t TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable) override;

private:
	// A packet's bytes go to its cable's parser (CMIDIParser, without
	// running status: each packet is a whole message), which joins a
	// SysEx sent in several packets
	static const unsigned MaxCables = 16;
	struct TCable
	{
		CMIDIKeyboard *pThis;
		unsigned nCable;
		CMIDIParser *pParser;
	};
	TCable m_Cable[MaxCables];

	unsigned m_nInstance;

	CUSBMIDIDevice * volatile m_pMIDIDevice;	// SHARED: set and cleared as it is plugged in and out, read as it is sent to; guard: one context: the main loop

	static const unsigned SendPassUs = 2000;	// sending in one Process at most
	static const size_t SysExPiece = 12;		// (4 ms of a DIN socket; a multiple of 3)
	static const unsigned StuckUs = 1000000;	// a send that failed after this long
	boolean m_bSendStuck;		// the device took nothing: not sent to

	static const unsigned RecoverEveryUs = 250000;	// a halted IN endpoint reset at most this often
	u64 m_nLastRecover;
};

#endif
