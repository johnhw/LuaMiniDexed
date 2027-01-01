//
// btuart.cpp
//
#include "btuart.h"
#include <circle/bcm2835.h>
#include <circle/bcm2835int.h>
#include <circle/bcmpropertytags.h>
#include <circle/memio.h>
#include <circle/sched/scheduler.h>
#include <circle/synchronize.h>
#include <circle/timer.h>

#define MU_IO		(ARM_AUX_BASE + 0x40)
#define MU_IER		(ARM_AUX_BASE + 0x44)
#define MU_IIR		(ARM_AUX_BASE + 0x48)
#define MU_LCR		(ARM_AUX_BASE + 0x4C)
#define MU_MCR		(ARM_AUX_BASE + 0x50)
#define MU_LSR		(ARM_AUX_BASE + 0x54)
#define MU_CNTL		(ARM_AUX_BASE + 0x60)
#define MU_BAUD		(ARM_AUX_BASE + 0x68)

#define AUX_ENABLE_UART	(1 << 0)		// (SPI1 and SPI2 have the bits beside it)
#define IER_RX		0x05			// data, and errors (the bits of an 8250)
#define LSR_DATA	(1 << 0)
#define LSR_OVERRUN	(1 << 1)
#define LSR_TX_ROOM	(1 << 5)
#define LSR_TX_IDLE	(1 << 6)
#define CNTL_ON		0x03			// both ways
#define CNTL_HANDSHAKE	0xCC			// RTS and CTS done by the hardware, and low for "ready", as the chip has them (without
						// the upper two bits high is ready: each side waited for the other, seen on a Pi 4)

#ifndef ARM_IRQ_AUX
#define ARM_IRQ_AUX	GIC_SPI (93)		// (a Pi 4: 64 more than the older ones', as all of these)
#endif

CBTUART::CBTUART (CInterruptSystem *pInterrupt, bool bHandshake)
:	m_pInterrupt (pInterrupt), m_bHandshake (bHandshake), m_nIn (0), m_nOut (0), m_nErrors (0), m_nInterrupts (0)
{
	// (with enable_uart=1 the Pi's firmware may give this UART the header's GPIO 14 and 15: what goes to the chip would
	// go out there too. Taken back, if serial MIDI has not made them the other UART's already)
	PeripheralEntry ();
	const u32 nSelect = read32 (ARM_GPIO_GPFSEL1);
	for (unsigned nShift = 12; nShift <= 15; nShift += 3)
	{
		if ((nSelect >> nShift & 7) == 2)	// alternate function 5
		{
			write32 (ARM_GPIO_GPFSEL1, read32 (ARM_GPIO_GPFSEL1) & ~(7 << nShift));
		}
	}
	PeripheralExit ();
	for (unsigned i = bHandshake ? 0 : 2; i < 4; i++)	// CTS, RTS, TXD, RXD
	{
		m_Pins[i].AssignPin (30 + i);
		m_Pins[i].SetMode (GPIOModeAlternateFunction5);
		m_Pins[i].SetPullMode (i == 0 || i == 3 ? GPIOPullModeUp : GPIOPullModeOff);
	}
	PeripheralEntry ();
	write32 (ARM_AUX_ENABLE, read32 (ARM_AUX_ENABLE) | AUX_ENABLE_UART);
	write32 (MU_IER, 0);
	write32 (MU_CNTL, 0);
	write32 (MU_LCR, 3);			// 8 bits
	write32 (MU_MCR, 0);
	write32 (MU_IIR, 0xC6);			// both FIFOs emptied
	PeripheralExit ();
	SetBaud (115200);
	m_pInterrupt->ConnectIRQ (ARM_IRQ_AUX, Interrupt, this);
	Listen ();
}

CBTUART::~CBTUART (void)
{
	PeripheralEntry ();
	write32 (MU_IER, 0);
	write32 (MU_CNTL, 0);
	PeripheralExit ();
	m_pInterrupt->DisconnectIRQ (ARM_IRQ_AUX);
	PeripheralEntry ();
	write32 (ARM_AUX_ENABLE, read32 (ARM_AUX_ENABLE) & ~AUX_ENABLE_UART);
	PeripheralExit ();
	for (unsigned i = m_bHandshake ? 0 : 2; i < 4; i++)
	{
		m_Pins[i].SetMode (GPIOModeInput);
	}
}

unsigned CBTUART::GetCoreClock (void)
{
	CBcmPropertyTags Tags;
	TPropertyTagClockRate Rate;
	Rate.nClockId = CLOCK_ID_CORE;
	return Tags.GetTag (PROPTAG_GET_CLOCK_RATE_MEASURED, &Rate, sizeof Rate, 4) ? Rate.nRate : 0;
}

void CBTUART::SetBaud (unsigned nBaud)
{
	unsigned nClock = GetCoreClock ();
	if (nClock == 0)
	{
		nClock = 500000000;
	}
	PeripheralEntry ();
	write32 (MU_CNTL, 0);
	write32 (MU_BAUD, (nClock + 4 * nBaud) / (8 * nBaud) - 1);
	write32 (MU_CNTL, m_bHandshake ? CNTL_ON | CNTL_HANDSHAKE : CNTL_ON);
	PeripheralExit ();
}

// The interrupt is on while the ring has room for all that it may bring at once
void CBTUART::Listen (void)
{
	if (m_nIn - m_nOut <= RingSize - 16)
	{
		PeripheralEntry ();
		write32 (MU_IER, IER_RX);
		PeripheralExit ();
	}
}

void CBTUART::Interrupt (void *pParam)
{
	CBTUART *pThis = (CBTUART *) pParam;
	PeripheralEntry ();
	pThis->m_nInterrupts++;
	u32 nStatus;
	while ((nStatus = read32 (MU_LSR)) & LSR_DATA)
	{
		if (nStatus & LSR_OVERRUN)
		{
			pThis->m_nErrors++;
		}
		if (pThis->m_nIn - pThis->m_nOut >= RingSize)
		{
			write32 (MU_IER, 0);		// (RTS holds the chip until Listen)
			break;
		}
		pThis->m_Ring[pThis->m_nIn % RingSize] = read32 (MU_IO) & 0xFF;
		pThis->m_nIn++;
	}
	PeripheralExit ();
}

unsigned CBTUART::Peek (u8 *pBuffer, unsigned nSize)
{
	unsigned n = m_nIn - m_nOut;
	if (n > nSize)
	{
		n = nSize;
	}
	DataMemBarrier ();
	for (unsigned i = 0; i < n; i++)
	{
		pBuffer[i] = m_Ring[(m_nOut + i) % RingSize];
	}
	return n;
}

void CBTUART::WriteNow (const u8 *pData, unsigned nLength)
{
	PeripheralEntry ();
	for (; nLength > 0 && (read32 (MU_LSR) & LSR_TX_ROOM); nLength--)
	{
		write32 (MU_IO, *pData++);
	}
	PeripheralExit ();
}

// CRITICAL (stall): a dead radio holds the task for ever; held by: 500 ms
bool CBTUART::Write (const u8 *pData, unsigned nLength)
{
	unsigned nSince = CTimer::GetClockTicks ();
	while (nLength > 0)
	{
		PeripheralEntry ();
		const bool bRoom = read32 (MU_LSR) & LSR_TX_ROOM;
		if (bRoom)
		{
			write32 (MU_IO, *pData);
		}
		PeripheralExit ();
		if (bRoom)
		{
			pData++;
			nLength--;
			nSince = CTimer::GetClockTicks ();
		}
		else if (CTimer::GetClockTicks () - nSince > 500000)
		{
			return false;
		}
		else
		{
			CScheduler::Get ()->Yield ();
		}
	}
	return true;
}
