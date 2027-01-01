//
// pins.h
//
// Stand-ins for what encoder.cpp and Circle's gpiomanager.cpp include: a
// GPIO pin with the interface of Circle's (circle/gpiopin.h), on registers
// that encoder-test.cpp keeps.
//
#pragma once
#include <assert.h>
#include <stddef.h>
#include <stdint.h>

typedef uint8_t u8;
typedef int8_t s8;
typedef uint32_t u32;
typedef bool boolean;
#define TRUE true
#define FALSE false

#define GPIO_PINS 54
struct CGPIO { static bool IsPin (unsigned nPin) { return nPin >= 1 && nPin < 28; } };	// (support/gpio.h)
#define ARM_GPIO_GPEDS0 0x40
#define ARM_IRQ_GPIO3 52
#define PeripheralEntry() ((void) 0)
#define PeripheralExit() ((void) 0)
void EnterCritical (void);
void LeaveCritical (void);
#define TRACE(...) ((void) 0)

u32 read32 (u32 nAddress);
void write32 (u32 nAddress, u32 nValue);

class CInterruptSystem
{
public:
	void ConnectIRQ (unsigned, void (*pHandler) (void *), void *pParam)
	{
		m_pHandler = pHandler;
		m_pParam = pParam;
	}
	void DisconnectIRQ (unsigned) { m_pHandler = 0; }
	void Fire (void) { (*m_pHandler) (m_pParam); }

private:
	void (*m_pHandler) (void *) = 0;
	void *m_pParam = 0;
};

enum { GPIOModeInputPullUp };
enum { GPIOInterruptOnFallingEdge, GPIOInterruptOnRisingEdge };

class CGPIOManager;
typedef void TGPIOInterruptHandler (void *pParam);

class CGPIOPin
{
public:
	CGPIOPin (unsigned nPin, int, CGPIOManager *pManager)
	:	m_nPin (nPin), m_nRegOffset (0), m_nRegMask (1u << nPin), m_bAutoAck (TRUE),
		m_pManager (pManager), m_pHandler (0), m_pParam (0) {}

	unsigned Read (void);
	void ConnectInterrupt (TGPIOInterruptHandler *pHandler, void *pParam, boolean bAutoAck = TRUE);
	void DisconnectInterrupt (void);
	// (Circle asserts that one is off as it is switched on, and the other way round)
	void EnableInterrupt (int) { assert (!m_bOn[0]); SetOn (0, true); Storm (this); }
	void EnableInterrupt2 (int) { assert (!m_bOn[1]); SetOn (1, true); Storm (this); }
	void DisableInterrupt (void) { assert (m_bOn[0]); SetOn (0, false); }
	void DisableInterrupt2 (void) { assert (m_bOn[1]); SetOn (1, false); }
	void AcknowledgeInterrupt (void);
	static void DisableAllInterrupts (unsigned) {}

private:
	friend class CGPIOManager;
	friend void LeaveCritical (void);
	void InterruptHandler (void) { (*m_pHandler) (m_pParam); }
	void SetOn (unsigned n, bool bOn);
	static void Storm (CGPIOPin *pPin);

	bool m_bOn[2] = { false, false };
	unsigned m_nPin;
	u32 m_nRegOffset;
	u32 m_nRegMask;
	boolean m_bAutoAck;
	CGPIOManager *m_pManager;
	TGPIOInterruptHandler *m_pHandler;
	void *m_pParam;
};

enum { MD_EV_UI = 1, MD_UI_CONTROL = 2, MD_UI_STORM = 3 };

#define CLOCKHZ 1000000
class CTimer
{
public:
	static unsigned GetClockTicks (void);	// us
};

class CLuaAPI
{
public:
	static unsigned RegisterDevice (const char *) { return 0; }
	static bool PushRaw (unsigned nDevice, unsigned nKind, const uint8_t *pData, size_t nLength);
};
