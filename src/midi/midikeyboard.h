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
#include "config.h"
#include <circle/usb/usbmidi.h>
#include <circle/device.h>
#include <circle/string.h>
#include <circle/types.h>
#include <circle/spinlock.h>

#define USB_SYSEX_BUFFER_SIZE (MAX_DX7_SYSEX_LENGTH+128) // Allow a bit spare to handle unexpected SysEx messages

class CMiniDexed;

class CMIDIKeyboard : public CMIDIDevice
{
public:
	CMIDIKeyboard (CMiniDexed *pSynthesizer, CConfig *pConfig, unsigned nInstance = 0);
	~CMIDIKeyboard (void);

	void Process (boolean bPlugAndPlayUpdated);

	void Send (const u8 *pMessage, size_t nLength, unsigned nCable = 0) override;

private:
	static void MIDIPacketHandler (unsigned nCable, u8 *pPacket, unsigned nLength, unsigned nDevice, void *pParam);
	static void DeviceRemovedHandler (CDevice *pDevice, void *pContext);
	
	void USBMIDIMessageHandler (const u8 *pPacket, unsigned nLength, unsigned nCable, unsigned nDevice);

	bool HandlePacket (const u8 *pData, size_t nLength, unsigned nCable) override;

	// A message to the handler; the keys and pedals it holds down noted
	void Received (const u8 *pMessage, unsigned nLength, unsigned nCable);
	// The device has gone: what it held down is let go, its SysEx dropped
	void Removed (void);

private:
	// A SysEx being built up from its packets, one for each cable
	static const unsigned MaxCables = 16;
	struct TSysEx
	{
		u8	 Data[USB_SYSEX_BUFFER_SIZE];
		unsigned nLength;	// 0: not in a SysEx
		boolean	 bTooLong;	// in a SysEx too long for Data: dropped
	};
	TSysEx m_SysEx[MaxCables];

	// What the device holds down, by cable and channel: the notes (a bit
	// each) and the pedals (Pedals' bits). Unplugged, it sends no note off
	// or pedal up: Removed sends them (else the notes would sound on)
	static const unsigned Channels = 16;
	static const u8 Pedals[4];		// CC 64, 66, 67, 69
	u32 m_Held[MaxCables][Channels][128 / 32];
	u8 m_PedalsHeld[MaxCables][Channels];

private:
	unsigned m_nInstance;
	CString m_DeviceName;

	CUSBMIDIDevice * volatile m_pMIDIDevice;

	// Messages waiting to be sent (Process): a ring of [cable, length low,
	// length high, bytes...]. Send may be called from the USB interrupt (a
	// MIDI thru route from another USB device) as well as from the main
	// loop: hence a ring of fixed size, and the lock at IRQ level.
	static const unsigned SendRingSize = 32768;
	static const unsigned MaxMessage = 8192;
	u8 m_SendRing[SendRingSize];
	unsigned m_nSendIn;		// where Send writes next
	unsigned m_nSendOut;		// where Process reads next
	unsigned m_nSendDropped;	// messages that did not fit
	u8 m_SendBuffer[MaxMessage];	// the message being sent (Process)
	CSpinLock m_SendLock;

	static const unsigned SendPassUs = 2000;	// sending in one Process at most
	static const unsigned StuckUs = 1000000;	// a send that failed after this long
	boolean m_bSendStuck;		// the device took nothing: not sent to
};

#endif
