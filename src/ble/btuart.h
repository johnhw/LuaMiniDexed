//
// btuart.h: the mini UART (UART1), on the pins that go to the Bluetooth chip of a Pi 3 or 4
//
// The full UART (PL011) stays with serial MIDI on GPIO 14 and 15: this one is on GPIO 30 to 33, inside the board. Its rate
// comes from the VPU's core clock, so "enable_uart=1" has to hold that still (config.txt). It has 8
// bytes each way: the chip waits while RTS says so, and we while CTS does, so nothing is lost when a reader is late.
//
#ifndef _btuart_h
#define _btuart_h

#include <circle/gpiopin.h>
#include <circle/interrupt.h>
#include <circle/types.h>

class CBTUART
{
public:
	// bHandshake: RTS and CTS are wired (a Pi 3 B's are not)
	CBTUART (CInterruptSystem *pInterrupt, bool bHandshake);
	~CBTUART (void);			// silent, its pins inputs again

	void SetBaud (unsigned nBaud);		// after all is sent
	static unsigned GetCoreClock (void);	// Hz, measured by the firmware now

	// What has come, up to nSize bytes; Peek leaves it there, for Skip
	unsigned Peek (u8 *pBuffer, unsigned nSize);
	void Skip (unsigned nBytes)		{ m_nOut += nBytes; Listen (); }

	// Without a wait, as far as there is room (8 bytes): for a last word before a reboot
	static void WriteNow (const u8 *pData, unsigned nLength);

	// Gives way to other tasks while the chip takes the bytes. False: it takes none for half a second
	bool Write (const u8 *pData, unsigned nLength);

	unsigned GetErrors (void) const		{ return m_nErrors; }	// overruns: bytes lost
	unsigned GetInterrupts (void) const	{ return m_nInterrupts; }

private:
	void Listen (void);
	static void Interrupt (void *pParam);

	static const unsigned RingSize = 4096;	// a power of 2

	CInterruptSystem *m_pInterrupt;
	CGPIOPin m_Pins[4];
	const bool m_bHandshake;
	// SHARED: the interrupt adds, the one task of Bluetooth takes out (both core 0); guard: flag m_nIn + flag m_nOut
	volatile unsigned m_nIn, m_nOut;	// free running
	// SHARED: the interrupt counts, tasks of core 0 read; guard: atomic
	volatile unsigned m_nErrors, m_nInterrupts;
	u8 m_Ring[RingSize];
};

#endif
