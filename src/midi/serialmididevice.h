//
// serialmididevice.h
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
#ifndef _serialmididevice_h
#define _serialmididevice_h

#include "mididevice.h"
#include "midiparser.h"
#include "luaapi.h"
#include "config.h"
#include <circle/interrupt.h>
#include <circle/serial.h>
#include <circle/spinlock.h>
#include <circle/types.h>

class CMiniDexed;

class CSerialMIDIDevice : public CMIDIDevice
{
public:
	CSerialMIDIDevice (CMiniDexed *pSynthesizer, CInterruptSystem *pInterrupt, CConfig *pConfig);
	~CSerialMIDIDevice (void);

	boolean Initialize (void);

	void Process (void);

	// Since the start: the bytes that came, and how often the line had an
	// error (a byte with no stop bit: noise, a wrong baud rate, an input
	// wired upside down). False without serial MIDI (the log has the UART)
	static bool GetReceived (unsigned *pBytes, unsigned *pErrors);

protected:
	void Transmit (const u8 *pMessage, size_t nLength, unsigned nCable) override;

	// The bytes go to CMIDIParser (MIDI 1.0), then MIDIMessageHandler
	void ParseRaw (const u8 *pData, size_t nLength) override;
	unsigned GetRawKind (void) const override { return MD_EV_BYTES; }

private:
	void Receive (void);
	static void MessageHandler (const u8 *pMessage, size_t nLength, void *pParam);

private:
	CConfig *m_pConfig;

	// Null if the UART is already in use (e.g. as the log device, "logdev=ttyS1")
	CSerialDevice *m_pSerial;
	CMIDIParser m_Parser;
	unsigned m_nResetTicks;			// us: the last System Reset not taken
	bool m_bReset;				// there was one

	// What is sent, whole messages only (one that does not fit is
	// dropped, not cut), and passed on to the UART as it takes it: Circle's
	// write buffer cut a bank dump's end, and lost what the UART's ring
	// did not take, at any byte (thru corrupted, note offs lost)
	static const unsigned SendSize = 16384;		// a power of 2
	u8 m_Send[SendSize];
	volatile unsigned m_nSendIn;
	volatile unsigned m_nSendOut;
	volatile unsigned m_nSendDropped;	// (under m_SendLock)
	CSpinLock m_SendLock;

	// (the main loop only)
	static CSerialMIDIDevice *s_pThis;
	unsigned m_nBytes;
	unsigned m_nErrors;
};

#endif
