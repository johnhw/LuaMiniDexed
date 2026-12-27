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
#include "config.h"
#include <circle/interrupt.h>
#include <circle/serial.h>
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
	// What the UART's ring takes now
	size_t TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable) override;
	void HandleParsed (const u8 *pMessage, size_t nLength) override;

private:
	void Receive (void);

private:
	CConfig *m_pConfig;

	// Null if the UART is already in use (e.g. as the log device, "logdev=ttyS1")
	CSerialDevice *m_pSerial;
	unsigned m_nResetTicks;			// us: the last System Reset not taken
	bool m_bReset;				// there was one

	// (the main loop only)
	static CSerialMIDIDevice *s_pThis;
	unsigned m_nBytes;
	unsigned m_nErrors;
};

#endif
