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
#define CNTL_ON		0x0F			// both ways, with RTS and CTS done by the hardware

#ifndef ARM_IRQ_AUX
#define ARM_IRQ_AUX	GIC_SPI (93)		// (a Pi 4: 64 more than the older ones', as all of these)
#endif

CBTUART::CBTUART (CInterruptSystem *pInterrupt)
:	m_pInterrupt (pInterrupt), m_nIn (0), m_nOut (0), m_nErrors (0), m_nInterrupts (0)
{
	for (unsigned i = 0; i < 4; i++)	// CTS, RTS, TXD, RXD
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
	for (CGPIOPin &Pin : m_Pins)
	{
		Pin.SetMode (GPIOModeInput);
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
	write32 (MU_CNTL, CNTL_ON);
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
