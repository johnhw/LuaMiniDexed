//
// bluetooth.cpp
//
#include "bluetooth.h"
#include "btuart.h"
#include "npl.h"
#include "service.h"
#include <circle/bcmpropertytags.h>
#include <circle/logger.h>
#include <circle/machineinfo.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

LOGMODULE ("bluetooth");

static const unsigned FirstBaud = 115200;	// a chip's own, once it is reset
static const unsigned Baud = 460800;		// (what Raspberry Pi OS uses on this UART)
static const unsigned FirmwareMax = 0x40000;	// (the largest there is has 64 KB)
static const unsigned FirmwareWaitMs = 10000;	// for Lua to read the file
static const unsigned ReadyMs = 10000;		// for NimBLE to advertise, at first and after it lost the chip
static const unsigned ClockLookMs = 30000;

enum
{
	OpReset			= 0x0C03,
	OpReadName		= 0x0C14,
	OpReadLocalVersion	= 0x1001,
	OpReadAddress		= 0x1009,
	OpSetAddress		= 0xFC01,	// (from here on Broadcom's)
	OpSetBaud		= 0xFC18,
	OpDownload		= 0xFC2E,
	OpWriteRAM		= 0xFC4C,
	OpLaunchRAM		= 0xFC4E
};

// --- the device ------------------------------------------------------------------------

CBLEMIDIDevice::CBLEMIDIDevice (CMiniDexed *pSynthesizer)
:	CMIDIDevice (pSynthesizer, SendQueued | TrackHeld | Network | Bytes)	// (anyone near can send to it)
{
	AddDevice ("ble");
}

void CBLEMIDIDevice::Received (const u8 *pPacket, size_t nLength)
{
	u8 Out[512];
	if (CBLEMIDIReader::MaxOut (nLength) <= sizeof Out)
	{
		HandleRaw (Out, m_Reader.Read (pPacket, nLength, Out));
	}
}

void CBLEMIDIDevice::Poll (void)
{
	ProcessSend (1000);
	ProcessSensing ();
}

void CBLEMIDIDevice::Ended (void)
{
	m_Reader.Reset ();
	InputLost ();
}

// A packet, when there is room; nobody listening: the message is done with
size_t CBLEMIDIDevice::TransmitPart (const u8 *pMessage, size_t nLength, size_t nDone, unsigned nCable)
{
	u8 Packet[256];
	const size_t nMax = CBluetooth::Listening ();
	if (nMax < 5)
	{
		return nLength;
	}
	if (!ble_service_room ())
	{
		return nDone;		// (a phone that takes nothing for 2 s is disconnected by the chip)
	}
	size_t nPacket;
	nDone = BLEMIDIPacket (pMessage, nLength, nDone, CTimer::GetClockTicks () / 1000, Packet,
			       nMax < sizeof Packet ? nMax : sizeof Packet, &nPacket);
	return CBluetooth::Get ()->SendMIDI (Packet, nPacket) ? nDone : nLength;
}

// --- what the port and the services ask for (npl.h, service.h, port/assert.h) ----------

extern "C" {

uint32_t ble_port_ms (void)
{
	// (the clock's us have 32 bits: ms of our own, or they would jump back after 71 minutes)
	static unsigned s_nLast, s_nRest;
	static uint32_t s_nMs;
	const unsigned nNow = CTimer::GetClockTicks ();
	s_nRest += nNow - s_nLast;
	s_nLast = nNow;
	s_nMs += s_nRest / 1000;
	s_nRest %= 1000;
	return s_nMs;
}

void ble_port_wait (void)
{
	CScheduler::Get ()->Yield ();
	CBluetooth::Get ()->Pump ();
}

void ble_port_failed (const char *pFile, int nLine)
{
	CBluetooth::Get ()->GaveUp (pFile, nLine);
}

void ble_port_send (unsigned nType, const uint8_t *pData, unsigned nLength)
{
	CBluetooth::Get ()->Send (nType, pData, nLength);
}

void ble_service_link (bool bUp)
{
	CBluetooth::Get ()->Linked (bUp);
}

void ble_service_midi (const uint8_t *pPacket, size_t nLength)
{
	CBluetooth::Get ()->Received (pPacket, nLength);
}

}

// --- for Lua ---------------------------------------------------------------------------

CBluetooth *CBluetooth::s_pThis;

bool CBluetooth::Start (CMiniDexed *pSynthesizer, const char *pName, unsigned nSteps)
{
	if (s_pThis == 0)
	{
		s_pThis = new CBluetooth (pSynthesizer);
	}
	CBluetooth *p = s_pThis;
	if (p->m_bWanted || p->m_pUART != 0 || p->m_bBroken || nSteps < 1 || nSteps > 3)
	{
		return false;
	}
	memset (&p->m_Info, 0, sizeof p->m_Info);
	p->m_Info.state = Asking;
	snprintf (p->m_Name, sizeof p->m_Name, "%.29s", pName);		// (29: with what is around it, an advertisement's most)
	p->m_nSteps = nSteps;
	p->m_bStop = false;
	p->m_bWanted = true;
	return true;
}

// The firmware is a list of the chip's own commands: opcode, length, data. No other command is taken from a file
bool CBluetooth::SetFirmware (const u8 *pData, unsigned nLength)
{
	if (s_pThis == 0 || s_pThis->m_Info.state != WantsFirmware || s_pThis->m_pFirmware != 0 || nLength > FirmwareMax)
	{
		return false;
	}
	unsigned i = 0, nOpcode = 0;
	while (i + 3 <= nLength)
	{
		nOpcode = pData[i] | pData[i + 1] << 8;
		if (nOpcode != OpWriteRAM && nOpcode != OpLaunchRAM)
		{
			return false;
		}
		i += 3 + pData[i + 2];
	}
	if (i != nLength || nOpcode != OpLaunchRAM)
	{
		return false;
	}
	u8 *pCopy = new u8[nLength];
	memcpy (pCopy, pData, nLength);
	s_pThis->m_nFirmware = nLength;
	s_pThis->m_pFirmware = pCopy;
	return true;
}

void CBluetooth::Stop (const char *pWhy)
{
	if (s_pThis != 0 && (s_pThis->m_bWanted || s_pThis->m_pUART != 0) && !s_pThis->m_bStop)
	{
		s_pThis->Fail ("%s", pWhy);
		s_pThis->m_bStop = true;
	}
}

void CBluetooth::GetInfo (md_ble_info *pInfo)
{
	if (s_pThis == 0)
	{
		memset (pInfo, 0, sizeof *pInfo);
		return;
	}
	if (s_pThis->m_pUART != 0)
	{
		s_pThis->m_Info.interrupts = s_pThis->m_pUART->GetInterrupts ();
		s_pThis->m_Info.lost = s_pThis->m_pUART->GetErrors ();
	}
	*pInfo = s_pThis->m_Info;
}

void CBluetooth::Goodbye (void)
{
	if (s_pThis != 0 && s_pThis->m_pUART != 0)
	{
		static const u8 Packet[] = {1, OpReset & 0xFF, OpReset >> 8, 0};
		CBTUART::WriteNow (Packet, sizeof Packet);
	}
}

// --- the task ----------------------------------------------------------------------------

CBluetooth::CBluetooth (CMiniDexed *pSynthesizer)
:	m_Device (pSynthesizer),
	m_pUART (0),
	m_bWanted (false), m_bStop (false), m_bBroken (false), m_bNoLine (false), m_bFast (false),
	m_nSteps (0), m_pFirmware (0), m_nFirmware (0), m_nLastPacket (0)
{
	memset (&m_Info, 0, sizeof m_Info);
	SetName ("bluetooth");
}

void CBluetooth::Run (void)
{
	while (true)
	{
		if (m_bWanted)
		{
			const TMachineModel Model = CMachineInfo::Get ()->GetMachineModel ();
			m_bNoLine = false;
			m_pUART = new CBTUART (CInterruptSystem::Get (), Model != MachineModel3B);
			m_bWanted = false;
			Steps ();
			Silence ();
		}
		m_Device.Poll ();		// (what is sent to nobody goes)
		CScheduler::Get ()->MsSleep (20);
	}
}

bool CBluetooth::Fail (const char *pFormat, ...)
{
	if (m_Info.why[0] == 0 && !m_bStop)
	{
		va_list Args;
		va_start (Args, pFormat);
		vsnprintf (m_Info.why, sizeof m_Info.why, pFormat, Args);
		va_end (Args);
	}
	return false;
}

// The end of every start, whatever ended it
void CBluetooth::Silence (void)
{
	m_Device.Ended ();
	m_bStop = false;		// (it would end the wait for this answer too)
	if (!m_bNoLine)
	{
		// (at the rate the next start begins with: one that it meets at another may hear nonsense, and then nothing)
		if (m_bFast && SetRate (FirstBaud))
		{
			m_bFast = false;
		}
		Command (OpReset, 0, 0, 500);
	}
	delete [] m_pFirmware;
	m_pFirmware = 0;
	md_ble_info Info;
	GetInfo (&Info);		// (the line's counts, before it goes)
	delete m_pUART;
	m_pUART = 0;
	m_Info.interval = 0;
	m_Info.state = Stopped;
}

// NimBLE found its own state wrong. Its stack cannot be left: the task stays here
void CBluetooth::GaveUp (const char *pFile, int nLine)
{
	const char *pName = strrchr (pFile, '/');
	Fail ("NimBLE gave up (%s:%d); it can start again when the Pi has", pName != 0 ? pName + 1 : pFile, nLine);
	m_bBroken = true;
	Silence ();
	while (true)
	{
		m_Device.Poll ();
		CScheduler::Get ()->MsSleep (20);
	}
}

void CBluetooth::Steps (void)
{
	m_Info.clock = CBTUART::GetCoreClock () / 1000;
	if (!Reset ())
	{
		Fail ("the chip does not answer: no Bluetooth on this Pi, or enable_uart=1 is missing in config.txt");
		return;
	}
	if (!Ask () || m_nSteps < 2)
	{
		return;
	}
	m_Info.state = WantsFirmware;
	const unsigned nStart = CTimer::GetClockTicks ();
	while (m_pFirmware == 0 && !m_bStop)
	{
		if (CTimer::GetClockTicks () - nStart > FirmwareWaitMs * 1000)
		{
			Fail ("nobody gave it its firmware");
			return;
		}
		CScheduler::Get ()->MsSleep (20);
	}
	if (m_bStop)
	{
		return;
	}
	m_Info.state = Loading;
	if (Load () && Ask () && m_nSteps > 2)
	{
		Serve ();
	}
}

// Sends a command and waits for its answer (m_Answer: what follows the status is from [6] on)
bool CBluetooth::Command (u16 nOpcode, const u8 *pParams, unsigned nParams, unsigned nTimeoutMs)
{
	u8 Packet[3 + 255] = {(u8) nOpcode, (u8) (nOpcode >> 8), (u8) nParams};
	memcpy (Packet + 3, pParams, nParams);
	Send (1, Packet, 3 + nParams);

	const unsigned nStart = CTimer::GetClockTicks ();
	unsigned nHave = 0;				// the type byte and the event
	u8 Event[1 + 2 + 255];
	while (CTimer::GetClockTicks () - nStart < nTimeoutMs * 1000 && !m_bStop && !m_bNoLine)
	{
		if (m_pUART->Peek (Event + nHave, 1) == 0)
		{
			CScheduler::Get ()->Yield ();
			continue;
		}
		m_pUART->Skip (1);
		if (nHave == 0 && Event[0] != 4)
		{
			continue;			// (not an event's beginning)
		}
		nHave++;
		if (nHave >= 3 && nHave == 3u + Event[2])
		{
			memset (m_Answer, 0, sizeof m_Answer);
			memcpy (m_Answer, Event + 1, nHave - 1);
			nHave = 0;
			if (m_Answer[0] == 0x0E && (m_Answer[3] | m_Answer[4] << 8) == nOpcode)
			{
				return m_Answer[5] == 0;
			}
		}
	}
	return false;
}

// (one that was left at our rate, by a restart that did not switch it off, is met there)
bool CBluetooth::Reset (void)
{
	for (unsigned nBaud : {FirstBaud, Baud, FirstBaud})
	{
		m_pUART->SetBaud (nBaud);
		if (Command (OpReset, 0, 0, 500))
		{
			return true;
		}
	}
	return false;
}

bool CBluetooth::Ask (void)
{
	const u8 *p = m_Answer + 6;
	if (!Command (OpReadLocalVersion))
	{
		return Fail ("the chip does not say what it is");
	}
	m_Info.version = p[0];
	m_Info.subversion = p[6] | p[7] << 8;
	if (Command (OpReadName))
	{
		snprintf (m_Info.chip, sizeof m_Info.chip, "%.47s", (const char *) p);
	}
	if (Command (OpReadAddress))
	{
		memcpy (m_Info.address, p, sizeof m_Info.address);
	}
	return true;
}

// Both ends of the line: the chip answers at the old rate, then changes
bool CBluetooth::SetRate (unsigned nBaud)
{
	const u8 Rate[] = {0, 0, (u8) nBaud, (u8) (nBaud >> 8), (u8) (nBaud >> 16), 0};
	if (!Command (OpSetBaud, Rate, sizeof Rate))
	{
		return false;
	}
	CScheduler::Get ()->MsSleep (10);
	m_pUART->SetBaud (nBaud);
	return true;
}

bool CBluetooth::Load (void)
{
	const unsigned nStart = CTimer::GetClockTicks ();
	if (!Command (OpDownload))
	{
		return Fail ("the chip does not take its firmware");
	}
	CScheduler::Get ()->MsSleep (50);
	for (unsigned i = 0; i < m_nFirmware; i += 3 + m_pFirmware[i + 2])	// (SetFirmware has looked at the lengths)
	{
		if (!Command (m_pFirmware[i] | m_pFirmware[i + 1] << 8, m_pFirmware + i + 3, m_pFirmware[i + 2]))
		{
			return Fail ("its firmware stopped at byte %u of %u", i, m_nFirmware);
		}
	}
	CScheduler::Get ()->MsSleep (250);
	if (!Reset ())
	{
		return Fail ("the chip does not answer once it has its firmware");
	}
	if (!SetRate (Baud))
	{
		return Fail ("the chip does not take the serial line's rate");
	}
	m_bFast = true;
	SetAddress ();
	LOGNOTE ("Firmware loaded in %u ms", (CTimer::GetClockTicks () - nStart) / 1000);
	return true;
}

// With its firmware a chip has everybody's address. Its own is made from the board's, as Raspberry Pi OS does it
void CBluetooth::SetAddress (void)
{
	CBcmPropertyTags Tags;
	TPropertyTagMACAddress MAC;
	if (!Tags.GetTag (PROPTAG_GET_MAC_ADDRESS, &MAC, sizeof MAC))
	{
		return;
	}
	u8 Address[6];
	for (unsigned i = 0; i < 6; i++)
	{
#if RASPPI == 3
		Address[5 - i] = i < 3 ? MAC.Address[i] : MAC.Address[i] ^ 0xAA;
#else
		Address[5 - i] = MAC.Address[i];
#endif
	}
#if RASPPI > 3
	Address[0] += 2;		// (its Ethernet's, then Wi-Fi's, then this)
#endif
	Command (OpSetAddress, Address, sizeof Address);
}

void CBluetooth::Serve (void)
{
	m_Reader.Reset ();
	ble_port_start ();
	if (!ble_service_init (m_Name))
	{
		Fail ("NimBLE does not start");
		return;
	}
	const unsigned nClock = m_Info.clock;
	unsigned nReady = CTimer::GetClockTicks (), nLook = nReady;
	while (!m_bStop)
	{
		const unsigned nBegin = CTimer::GetClockTicks ();
		Pump ();
		ble_port_poll ();
		m_Device.Poll ();
		const bool bReady = ble_service_ready ();
		m_Info.interval = ble_service_interval ();
		if (m_Info.state != Connected)
		{
			m_Info.state = bReady ? Advertising : Loading;
		}
		const unsigned nNow = CTimer::GetClockTicks ();
		if (bReady)
		{
			nReady = nNow;
			if (nNow - nBegin > m_Info.worst)
			{
				m_Info.worst = nNow - nBegin;
			}
		}
		if (m_bNoLine || m_Reader.IsLost () || nNow - nReady > ReadyMs * 1000)
		{
			Fail (  m_bNoLine ? "the chip takes nothing any more"
			      : m_Reader.IsLost () ? "what the chip sends makes no sense: bytes were lost on the way"
			      : "the chip does not begin, or does not go on");
			return;
		}
		if (nNow - nLook > ClockLookMs * 1000)
		{
			nLook = nNow;
			const unsigned nNew = CBTUART::GetCoreClock () / 1000;	// (0: the Pi's firmware did not say)
			m_Info.clock = nNew != 0 ? nNew : m_Info.clock;
			if (nClock != 0 && (m_Info.clock * 50 < nClock * 49 || m_Info.clock * 50 > nClock * 51))
			{
				Fail ("the core's clock went from %u to %u MHz: enable_uart=1 is missing in config.txt",
				      nClock / 1000, m_Info.clock / 1000);
				return;
			}
		}
		CScheduler::Get ()->Yield ();
	}
}

void CBluetooth::Pump (void)
{
	u8 Buffer[256];
	unsigned n;
	while ((n = m_pUART->Peek (Buffer, sizeof Buffer)) > 0)
	{
		const unsigned nTaken = m_Reader.Read (Buffer, n);
		m_pUART->Skip (nTaken);
		if (nTaken < n)
		{
			break;
		}
	}
}

void CBluetooth::Send (unsigned nType, const u8 *pData, unsigned nLength)
{
	const u8 uchType = nType;
	if (!m_bNoLine && !(m_pUART->Write (&uchType, 1) && m_pUART->Write (pData, nLength)))
	{
		m_bNoLine = true;
	}
}

void CBluetooth::Linked (bool bUp)
{
	m_Device.Ended ();		// (a new one begins with nothing held, too)
	m_Info.state = bUp ? Connected : Advertising;
	m_Info.links += bUp;
	m_nLastPacket = CTimer::GetClockTicks ();
}

size_t CBluetooth::Listening (void)
{
	return s_pThis != 0 && s_pThis->m_Info.state == Connected ? ble_service_max () : 0;
}

bool CBluetooth::SendMIDI (const u8 *pPacket, size_t nLength)
{
	const bool bSent = ble_service_send_midi (pPacket, nLength);
	m_Info.sent += bSent;
	return bSent;
}

void CBluetooth::Received (const u8 *pPacket, size_t nLength)
{
	static const unsigned Limits[] = {5, 10, 15, 20, 30, 50, 100};
	const unsigned nNow = CTimer::GetClockTicks ();
	unsigned i = 0;
	while (i < 7 && nNow - m_nLastPacket >= Limits[i] * 1000)
	{
		i++;
	}
	m_Info.gaps[i]++;
	m_nLastPacket = nNow;
	m_Info.received++;
	m_Info.bytes += nLength;
	m_Device.Received (pPacket, nLength);
}

// --- the natives (bleapi.h) -----------------------------------------------------------------

extern "C" {

int md_ble_start (const char *pName, unsigned nSteps)
{
	return pName != 0 && CLuaAPI::GetSynthesizer () != 0
	       && CBluetooth::Start (CLuaAPI::GetSynthesizer (), pName, nSteps) ? 1 : 0;
}

int md_ble_firmware (const uint8_t *pData, unsigned nLength)
{
	return pData != 0 && CBluetooth::SetFirmware (pData, nLength) ? 1 : 0;
}

void md_ble_stop (const char *pWhy)
{
	CBluetooth::Stop (pWhy != 0 ? pWhy : "");
}

void md_ble_state (md_ble_info *pInfo)
{
	if (pInfo != 0)
	{
		CBluetooth::GetInfo (pInfo);
	}
}

void md_ble_goodbye (void)
{
	CBluetooth::Goodbye ();
}

}
