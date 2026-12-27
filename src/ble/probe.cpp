//
// probe.cpp
//
#include "probe.h"
#include "btuart.h"
#include "npl.h"
#include "h4.h"
#include "service.h"
#include "blemidi.h"
#include "mididevice.h"
#include <circle/bcmpropertytags.h>
#include <circle/logger.h>
#include <circle/sched/scheduler.h>
#include <circle/timer.h>
#include <string.h>

LOGMODULE ("ble");

static const unsigned Baud = 460800;		// (what Raspberry Pi OS uses on this UART)

CBLEProbe *CBLEProbe::s_pThis;
volatile bool CBLEProbe::s_bStop;

static CH4Reader s_Reader;
static CBLEMIDIReader s_MIDI;
static bool s_bBroken;		// NimBLE has asserted: not again before the next boot
static bool s_bNimBLE;		// it has been started: once a boot

// Of what was played: how far apart the packets came
static struct
{
	unsigned nPackets, nBytes, nLast, nMost;
	unsigned Gaps[8];		// under 5, 10, 15, 20, 30, 50, 100 ms, longer
} s_Stats;

// --- what the port asks for (npl.h, port/assert.h, NimBLE's transport_impl.h) -----

extern "C" {

struct os_mbuf;
uint32_t ble_port_ms (void)
{
	// (CTimer's ticks are us in 32 bits: ms of our own, or they would jump back after 71 minutes)
	static unsigned s_nLast, s_nRest;
	static uint32_t s_nMs;
	const unsigned nNow = CTimer::GetClockTicks ();
	s_nRest += nNow - s_nLast;
	s_nLast = nNow;
	s_nMs += s_nRest / 1000;
	s_nRest %= 1000;
	return s_nMs;
}

static void Pump (void)
{
	u8 Buffer[256];
	unsigned n;
	while ((n = CBLEProbe::GetUART ()->Peek (Buffer, sizeof Buffer)) > 0)
	{
		const unsigned nTaken = s_Reader.Read (Buffer, n);
		CBLEProbe::GetUART ()->Skip (nTaken);
		if (nTaken < n)
		{
			break;
		}
	}
}

void ble_port_wait (void)
{
	CScheduler::Get ()->Yield ();
	Pump ();
}

void ble_port_failed (const char *pFile, int nLine)
{
	LOGERR ("NimBLE gave up (%s:%d): Bluetooth is off until the next start", pFile, nLine);
	s_bBroken = true;
	while (true)		// (its stack cannot be left: the task sleeps)
	{
		CScheduler::Get ()->Sleep (3600);
	}
}

void ble_probe_send (unsigned nType, const u8 *pData, unsigned nLength)
{
	const u8 uchType = nType;
	if (   !CBLEProbe::GetUART ()->Write (&uchType, 1)
	    || !CBLEProbe::GetUART ()->Write (pData, nLength))
	{
		LOGWARN ("The chip takes nothing");
	}
}

void ble_service_link (bool bUp)
{
	LOGNOTE (bUp ? "Connected" : "Disconnected");
	s_MIDI.Reset ();
	if (!bUp)
	{
		LOGNOTE ("%u packets, %u bytes; gaps under 5 ms %u, 10: %u, 15: %u, 20: %u, 30: %u, 50: %u, 100: %u, longer %u",
			 s_Stats.nPackets, s_Stats.nBytes, s_Stats.Gaps[0], s_Stats.Gaps[1], s_Stats.Gaps[2],
			 s_Stats.Gaps[3], s_Stats.Gaps[4], s_Stats.Gaps[5], s_Stats.Gaps[6], s_Stats.Gaps[7]);
		CMIDIDevice::ReleaseDevice ("ttyS1");
	}
	memset (&s_Stats, 0, sizeof s_Stats);
}

void ble_service_midi (const uint8_t *pPacket, size_t nLength)
{
	static const unsigned Limits[] = {5, 10, 15, 20, 30, 50, 100};
	const unsigned nNow = CTimer::GetClockTicks ();
	unsigned i = 0;
	while (i < 7 && nNow - s_Stats.nLast >= Limits[i] * 1000)
	{
		i++;
	}
	s_Stats.Gaps[i]++;
	s_Stats.nLast = nNow;
	s_Stats.nPackets++;
	s_Stats.nBytes += nLength;

	u8 Out[512];
	if (CBLEMIDIReader::MaxOut (nLength) <= sizeof Out)
	{
		CMIDIDevice::InjectRaw ("ttyS1", Out, s_MIDI.Read (pPacket, nLength, Out));
	}
}

void ble_service_uart (const uint8_t *, size_t)	{}

}

// --- the steps --------------------------------------------------------------------

bool CBLEProbe::Start (unsigned nSteps, const u8 *pFirmware, unsigned nFirmware)
{
	if (s_pThis || s_bBroken || (nSteps > 1 && nFirmware == 0) || (nSteps > 2 && s_bNimBLE))
	{
		return false;
	}
	u8 *pCopy = new u8[nFirmware + 1];
	memcpy (pCopy, pFirmware, nFirmware);
	s_bStop = false;
	new CBLEProbe (nSteps, pCopy, nFirmware);
	return true;
}

CBLEProbe::CBLEProbe (unsigned nSteps, u8 *pFirmware, unsigned nFirmware)
:	m_nSteps (nSteps), m_pFirmware (pFirmware), m_nFirmware (nFirmware), m_pUART (0)
{
	s_pThis = this;
	SetName ("ble");
}

CBLEProbe::~CBLEProbe (void)
{
	delete [] m_pFirmware;
}

void CBLEProbe::Run (void)
{
	m_pUART = new CBTUART (CInterruptSystem::Get ());
	Steps ();
	LOGNOTE ("Done: %u interrupts, %u bytes lost", m_pUART->GetInterrupts (), m_pUART->GetErrors ());
	delete m_pUART;
	m_pUART = 0;
	s_pThis = 0;		// (the scheduler deletes the task)
}

void CBLEProbe::Steps (void)
{
	LOGNOTE ("Core clock %u kHz", CBTUART::GetCoreClock () / 1000);
	if (!Command (0x0C03, 0, 0))			// Reset
	{
		LOGERR ("The chip does not answer");
		return;
	}
	if (!Ask () || m_nSteps < 2 || !Load ())
	{
		return;
	}
	Ask ();
	if (m_nSteps > 2)
	{
		Serve ();
	}
	s_bStop = false;				// (it would end the wait for this answer too)
	if (Command (0x0C03, 0, 0))
	{
		LOGNOTE ("The chip is silent again");
	}
	CScheduler::Get ()->MsSleep (1000);
	LOGNOTE ("Core clock %u kHz", CBTUART::GetCoreClock () / 1000);
}

// Sends a command and waits for its answer (m_Answer: what follows the status from [6] on)
bool CBLEProbe::Command (u16 nOpcode, const u8 *pParams, unsigned nParams, unsigned nTimeoutMs)
{
	const u8 Head[] = {(u8) nOpcode, (u8) (nOpcode >> 8), (u8) nParams};
	u8 Packet[3 + 255];
	memcpy (Packet, Head, 3);
	memcpy (Packet + 3, pParams, nParams);
	ble_probe_send (1, Packet, 3 + nParams);

	const unsigned nStart = CTimer::GetClockTicks ();
	unsigned nHave = 0;				// the type byte and the event
	u8 Event[1 + sizeof m_Answer];
	while (CTimer::GetClockTicks () - nStart < nTimeoutMs * 1000 && !s_bStop)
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
				if (m_Answer[5] != 0)
				{
					LOGWARN ("Command %04X: status %02X", nOpcode, m_Answer[5]);
				}
				return m_Answer[5] == 0;
			}
		}
	}
	LOGWARN ("Command %04X: no answer", nOpcode);
	return false;
}

bool CBLEProbe::Ask (void)
{
	if (!Command (0x1001, 0, 0))			// Read Local Version
	{
		return false;
	}
	const u8 *p = m_Answer + 6;
	LOGNOTE ("HCI version %u (6: 4.0, 8: 4.2, 9: 5.0), revision %04X, LMP %u, subversion %04X, maker %u",
		 p[0], p[1] | p[2] << 8, p[3], p[6] | p[7] << 8, p[4] | p[5] << 8);
	if (Command (0xFC14, 0, 0))			// the chip's name (Broadcom's)
	{
		m_Answer[sizeof m_Answer - 1] = 0;
		LOGNOTE ("Chip: %s", (const char *) m_Answer + 6);
	}
	if (Command (0x1009, 0, 0))			// Read BD_ADDR
	{
		LOGNOTE ("Address %02X:%02X:%02X:%02X:%02X:%02X", p[5], p[4], p[3], p[2], p[1], p[0]);
	}
	if (Command (0x2002, 0, 0))			// LE Read Buffer Size
	{
		LOGNOTE ("LE buffers: %u of %u bytes", p[2], p[0] | p[1] << 8);
	}
	return true;
}

// The firmware is a list of commands: opcode, length, data
bool CBLEProbe::Load (void)
{
	const unsigned nStart = CTimer::GetClockTicks ();
	if (!Command (0xFC2E, 0, 0))			// Download Minidriver
	{
		return false;
	}
	CScheduler::Get ()->MsSleep (50);
	for (unsigned i = 0; i + 3 <= m_nFirmware; i += 3 + m_pFirmware[i + 2])
	{
		if (   i + 3 + m_pFirmware[i + 2] > m_nFirmware
		    || !Command (m_pFirmware[i] | m_pFirmware[i + 1] << 8, m_pFirmware + i + 3, m_pFirmware[i + 2]))
		{
			LOGERR ("The firmware stopped at byte %u of %u", i, m_nFirmware);
			return false;
		}
	}
	CScheduler::Get ()->MsSleep (250);
	LOGNOTE ("Firmware loaded in %u ms", (CTimer::GetClockTicks () - nStart) / 1000);

	if (!Command (0x0C03, 0, 0))
	{
		return false;
	}
	const u8 Rate[] = {0, 0, (u8) Baud, (u8) (Baud >> 8), (u8) (Baud >> 16), 0};
	if (!Command (0xFC18, Rate, sizeof Rate))
	{
		return false;
	}
	CScheduler::Get ()->MsSleep (10);
	m_pUART->SetBaud (Baud);

	// Its address: from the board's own, as Raspberry Pi OS has it (a Pi 4: two more; others: b8:27:eb, the rest inverted by half)
	CBcmPropertyTags Tags;
	TPropertyTagMACAddress MAC;
	if (Tags.GetTag (PROPTAG_GET_MAC_ADDRESS, &MAC, sizeof MAC))
	{
		u8 Address[6];
		for (unsigned i = 0; i < 6; i++)
		{
			Address[5 - i] = MAC.Address[i] ^ (RASPPI < 4 && i > 2 ? 0xAA : 0);
		}
#if RASPPI == 4
		Address[0] += 2;
#endif
		Command (0xFC01, Address, sizeof Address);
	}
	return true;
}

void CBLEProbe::Serve (void)
{
	s_bNimBLE = true;
	s_Reader.Reset ();
	ble_port_start ();
	if (!ble_service_init ("MiniDexed", false))
	{
		LOGERR ("NimBLE does not start");
		return;
	}
	bool bReady = false;
	unsigned nInterval = 0, nPass = CTimer::GetClockTicks (), nLongest = 0;
	while (!s_bStop && !s_Reader.IsLost ())
	{
		const unsigned nBegin = CTimer::GetClockTicks ();
		Pump ();
		ble_port_poll ();
		const unsigned nTook = CTimer::GetClockTicks () - nBegin;
		if (nTook > nLongest && bReady)
		{
			nLongest = nTook;
		}
		if (ble_service_ready () != bReady)
		{
			bReady = !bReady;
			LOGNOTE (bReady ? "Advertising as MiniDexed" : "Not advertising");
		}
		if (ble_service_interval () != nInterval)
		{
			nInterval = ble_service_interval ();
			LOGNOTE ("Connection interval %u us", nInterval);
		}
		if (nBegin - nPass > 30000000)
		{
			nPass = nBegin;
			LOGNOTE ("%u interrupts, longest pass %u us, %u packets, core clock %u kHz", m_pUART->GetInterrupts (),
				 nLongest, s_Stats.nPackets, CBTUART::GetCoreClock () / 1000);
		}
		CScheduler::Get ()->Yield ();
	}
	if (s_Reader.IsLost ())
	{
		LOGERR ("Lost the line to the chip");
	}
}
