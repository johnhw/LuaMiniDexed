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

CSerialMIDIDevice *CSerialMIDIDevice::s_pThis = 0;

CSerialMIDIDevice::CSerialMIDIDevice (CMiniDexed *pSynthesizer, CInterruptSystem *pInterrupt,
				      CConfig *pConfig)
:	CMIDIDevice (pSynthesizer, TrackHeld),
	m_pConfig (pConfig),
	m_pSerial (0),
	m_Parser (MessageHandler, this),
	m_nResetTicks (0),
	m_bReset (false),
	m_nSendIn (0),
	m_nSendOut (0),
	m_nSendDropped (0),
	m_SendLock (IRQ_LEVEL),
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

	// as much as the UART's ring takes (it says how much)
	for (unsigned n = 0; n < 8; n++)
	{
		unsigned nIn = m_nSendIn;
		unsigned nOut = m_nSendOut;
		if (nIn == nOut)
		{
			break;
		}
		unsigned nFrom = nOut & (SendSize - 1);
		unsigned nCount = nIn - nOut;
		if (nCount > SendSize - nFrom)
		{
			nCount = SendSize - nFrom;	// (to the ring's end)
		}
		int nWritten = m_pSerial->Write (m_Send + nFrom, nCount);
		if (nWritten <= 0)
		{
			break;
		}
		m_nSendOut = nOut + nWritten;
		if ((unsigned) nWritten < nCount)
		{
			break;			// (the UART's ring is full)
		}
	}

	// (once all that was queued has gone: not a line for each one lost)
	if (m_nSendDropped != 0 && m_nSendIn == m_nSendOut)
	{
		m_SendLock.Acquire ();
		unsigned nDropped = m_nSendDropped;
		m_nSendDropped = 0;
		m_SendLock.Release ();
		LOGWARN ("%s: %u messages not sent (sent faster than the device takes them)",
			 GetDeviceName (), nDropped);
	}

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
		HandleRaw (MD_EV_BYTES, Buffer, nResult);
	}

	// Bytes were lost or wrong, among those just read: a note off may
	// have been, and with running status all that follows would be read a
	// byte out of step (offs as ons). As a USB error: what is held is let
	// go, and the parser waits for a status byte.
	if (bError)
	{
		m_Parser.Reset ();
		ReleaseHeld ();
	}
}

void CSerialMIDIDevice::ParseRaw (const u8 *pData, size_t nLength)
{
	StillThere ();
	m_Parser.Parse (pData, nLength);
}

// A System Reset is one byte, FF, which a spike on the line can be read as:
// on this line it takes two of them within ResetPairUs
static const unsigned ResetPairUs = 1000000;

void CSerialMIDIDevice::MessageHandler (const u8 *pMessage, size_t nLength, void *pParam)
{
	CSerialMIDIDevice *pThis = static_cast<CSerialMIDIDevice *> (pParam);

	if (pMessage[0] == 0xFF)
	{
		unsigned nNow = CTimer::GetClockTicks ();
		bool bSecond = pThis->m_bReset && nNow - pThis->m_nResetTicks <= ResetPairUs;
		pThis->m_bReset = !bSecond;
		pThis->m_nResetTicks = nNow;
		if (!bSecond)
		{
			LOGDBG ("One System Reset alone: not taken (two in a second are)");
			return;
		}
	}

	pThis->MIDIMessageHandler (pMessage, nLength);
}

// (in any context: the write buffer takes its lock at IRQ level)
void CSerialMIDIDevice::Transmit (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (m_pSerial == 0 || nLength == 0)
	{
		return;
	}

	m_SendLock.Acquire ();
	unsigned nIn = m_nSendIn;
	if (SendSize - (nIn - m_nSendOut) < nLength)
	{
		m_nSendDropped++;		// (whole: a part would corrupt)
	}
	else
	{
		for (size_t i = 0; i < nLength; i++)
		{
			m_Send[(nIn + i) & (SendSize - 1)] = pMessage[i];
		}
		m_nSendIn = nIn + nLength;
	}
	m_SendLock.Release ();
}
