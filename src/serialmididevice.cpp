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
#include <cstring>
#include "serialmididevice.h"
#include <circle/devicenameservice.h>
#include <assert.h>

LOGMODULE("serialmididevice");

// There are several UART options - see circle/include/serial.h
// 0 corresponds to GP14/GP15 on all RPi versions.
#define SERIAL_MIDI_DEVICE 0

CSerialMIDIDevice::CSerialMIDIDevice (CMiniDexed *pSynthesizer, CInterruptSystem *pInterrupt,
				      CConfig *pConfig)
:	CMIDIDevice (pSynthesizer, pConfig),
	m_pConfig (pConfig),
	m_pSerial (0),
	m_Parser (MessageHandler, this),
	m_bParsing (false),
	m_pSendBuffer (0)
{
	// If the UART has already been claimed (serial debug logging via
	// "logdev=ttyS1" in cmdline.txt), serial MIDI is not available.
	if (CDeviceNameService::Get ()->GetDevice ("ttyS1", FALSE) == 0)
	{
		m_pSerial = new CSerialDevice (pInterrupt, TRUE, SERIAL_MIDI_DEVICE);
		m_pSendBuffer = new CWriteBufferDevice (m_pSerial);
	}

	AddDevice ("ttyS1");
}

CSerialMIDIDevice::~CSerialMIDIDevice (void)

{
	delete m_pSendBuffer;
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

	boolean res = m_pSerial->Initialize (m_pConfig->GetMIDIBaudRate ());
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

	m_pSendBuffer->Update ();

	Receive ();
}

// From the Lua watchdog's timer IRQ, while Lua holds up the main loop
// (CLuaEngine::SetBusyPoll): the bytes are parsed and played by C++, as
// USB MIDI is. Not while the main loop is itself parsing (an injected
// test message): the bytes then wait for the next poll.
void CSerialMIDIDevice::PollWhileBusy (void)
{
	if (m_pSerial != 0 && !m_bParsing)
	{
		Receive ();
	}
}

void CSerialMIDIDevice::Receive (void)
{
	u8 Buffer[100];
	int nResult;
	while ((nResult = m_pSerial->Read (Buffer, sizeof Buffer)) != 0)
	{
		if (nResult < 0)
		{
			LOGERR ("Serial.Read() error: %d", nResult);
			continue;	// the error is cleared; read on
		}

		HandleRaw (MD_EV_BYTES, Buffer, nResult);
	}
}

void CSerialMIDIDevice::ParseRaw (const u8 *pData, size_t nLength)
{
	m_bParsing = true;
	m_Parser.Parse (pData, nLength);
	m_bParsing = false;
}

void CSerialMIDIDevice::MessageHandler (const u8 *pMessage, size_t nLength, void *pParam)
{
	static_cast<CSerialMIDIDevice *> (pParam)->MIDIMessageHandler (pMessage, nLength);
}

void CSerialMIDIDevice::Send (const u8 *pMessage, size_t nLength, unsigned nCable)
{
	if (m_pSendBuffer != 0)
	{
		m_pSendBuffer->Write (pMessage, nLength);
	}
}
