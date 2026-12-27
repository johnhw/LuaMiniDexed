//
// serialmididevice.cpp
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

#include <circle/logger.h>
#include <circle/timer.h>
#include <cstring>
#include "serialmididevice.h"
#include "baudrate.h"
#include <circle/bcmpropertytags.h>
#include <circle/devicenameservice.h>
#include <circle/machineinfo.h>
#include <assert.h>

LOGMODULE("serialmididevice");

// There are several UART options - see circle/include/serial.h
// 0 corresponds to GP14/GP15 on all RPi versions.
#define SERIAL_MIDI_DEVICE 0

static const unsigned SendPassUs = 2000;	// at most so long a pass (the UART's ring is full before)

CSerialMIDIDevice *CSerialMIDIDevice::s_pThis = 0;

CSerialMIDIDevice::CSerialMIDIDevice (CMiniDexed *pSynthesizer, CInterruptSystem *pInterrupt,
				      CConfig *pConfig)
:	CMIDIDevice (pSynthesizer, SendQueued | TrackHeld | Bytes),
	m_pConfig (pConfig),
	m_pSerial (0),
	m_nResetTicks (0),
	m_bReset (false),
	m_nBytes (0),
	m_nErrors (0)
{
	s_pThis = this;
	// If the UART has already been claimed (serial debug logging via
	// "logdev=ttyS1" in cmdline.txt), serial MIDI is not available.
	if (CDeviceNameService::Get ()->GetDevice ("ttyS1", FALSE) == 0)
	{
		m_pSerial = new CSerialDevice (pInterrupt, TRUE, SERIAL_MIDI_DEVICE);
	}

	AddDevice ("ttyS1");
}

CSerialMIDIDevice::~CSerialMIDIDevice (void)

{
	delete m_pSerial;
}

boolean CSerialMIDIDevice::Initialize (void)
{
	assert (m_pConfig);
	if (m_pSerial == 0)
	{
		LOGNOTE ("Serial MIDI disabled: UART is used for logging (logdev=ttyS1)");
		return FALSE;
	}

	// (Circle asserts a rate that the UART's clock cannot be divided to)
#if RASPPI >= 5
	const unsigned nClock = 50000000;
#else
	const unsigned nClock = CMachineInfo::Get ()->GetClockRate (CLOCK_ID_UART);
#endif
	const unsigned nWanted = m_pConfig->GetMIDIBaudRate ();
	const unsigned nBaudRate = NearestBaudRate (nWanted, nClock);
	if (nBaudRate != nWanted)
	{
		LOGWARN ("%u baud is not to be had: %u (midi.baud_rate)", nWanted, nBaudRate);
	}

	boolean res = m_pSerial->Initialize (nBaudRate);
	unsigned ser_options = m_pSerial->GetOptions();
	// Ensure CR->CRLF translation is disabled for MIDI links
	ser_options &= ~(SERIAL_OPTION_ONLCR);
	m_pSerial->SetOptions(ser_options);
	return res;
}

void CSerialMIDIDevice::Process (void)
{
	if (m_pSerial == 0)
	{
		return;
	}

	ProcessSend (SendPassUs);
	Receive ();
	ProcessSensing ();
}

bool CSerialMIDIDevice::GetReceived (unsigned *pBytes, unsigned *pErrors)
{
	if (s_pThis == 0 || s_pThis->m_pSerial == 0)
	{
		return false;
	}
	*pBytes = s_pThis->m_nBytes;
	*pErrors = s_pThis->m_nErrors;
	return true;
}

void CSerialMIDIDevice::Receive (void)
{
	u8 Buffer[100];
	int nResult;
	bool bError = false;
	while ((nResult = m_pSerial->Read (Buffer, sizeof Buffer)) != 0)
	{
		if (nResult < 0)
		{
			// (a framing or overrun error: the line's, not ours)
			LOGDBG ("Serial.Read() error: %d", nResult);
			bError = true;
			m_nErrors++;
			continue;	// the error is cleared; read on
		}

		m_nBytes += nResult;
		HandleRaw (Buffer, nResult);
	}

	// Bytes were lost or wrong, among those just read: a note off may
	// have been, and with running status all that follows would be read a
	// byte out of step (offs as ons)
	if (bError)
	{
		InputLost ();
	}
}

// A System Reset is one byte, FF, which a spike on the line can be read as:
// on this line it takes two of them within ResetPairUs
static const unsigned ResetPairUs = 1000000;

void CSerialMIDIDevice::HandleParsed (const u8 *pMessage, size_t nLength)
{
	if (pMessage[0] == 0xFF)
	{
		unsigned nNow = CTimer::GetClockTicks ();
		bool bSecond = m_bReset && nNow - m_nResetTicks <= ResetPairUs;
		m_bReset = !bSecond;
		m_nResetTicks = nNow;
		if (!bSecond)
		{
			LOGDBG ("One System Reset alone: not taken (two in a second are)");
			return;
		}
	}

	MIDIMessageHandler (pMessage, nLength);
}

// (Circle's write buffer cut a bank dump's end, and lost what the UART's ring
// did not take, at any byte: thru corrupted, note offs lost)
size_t CSerialMIDIDevice::TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable)
{
	const int nWritten = m_pSerial->Write (pMessage + nDone, nLength - nDone);
	return nWritten > 0 ? nDone + nWritten : nDone;
}
