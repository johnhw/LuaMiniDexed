//
// gpio.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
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
//
#include "gpio.h"
#include "trace.h"
#include <circle/actled.h>
#include <circle/bcmpropertytags.h>
#include <circle/gpiopin.h>
#include <circle/machineinfo.h>
#include <circle/timer.h>
#include <circle/synchronize.h>

// SHARED: the main loop's; the MIDI interrupts set the MIDI LED's level; guard: atomic
static CGPIOPin *s_pPins[CGPIO::MaxPins];
static bool s_bInput[CGPIO::MaxPins];		// set up as one (Read)
static bool s_bOutput[CGPIO::MaxPins];
static volatile bool s_bLevel[CGPIO::MaxPins];	// an output's level
static u32 s_nShorted = 0;			// not to be driven (the main loop only)

int CGPIO::Read (unsigned nPin)
{
	if (nPin >= MaxPins)
	{
		return -1;
	}

	if (s_bOutput[nPin])
	{
		return s_bLevel[nPin] ? 1 : 0;
	}

	if (!s_bInput[nPin])
	{
		if (s_pPins[nPin] == 0)
		{
			s_pPins[nPin] = new CGPIOPin (nPin, GPIOModeInputPullUp);
		}
		else
		{
			s_pPins[nPin]->SetMode (GPIOModeInputPullUp);
		}
		s_bInput[nPin] = true;
	}

	return s_pPins[nPin]->Read () ? 1 : 0;
}

// CRITICAL (hardware): two outputs drive one wire; a pin past 27 takes the card or Wi-Fi away; held by: MaxPins, and none that is shorted
bool CGPIO::Write (unsigned nPin, bool bHigh)
{
	if (nPin >= MaxPins || (nPin < 32 && (s_nShorted >> nPin & 1)))
	{
		return false;
	}

	TRACE (TraceGPIO, "write pin=%u v=%u", nPin, bHigh ? 1 : 0);

	if (s_pPins[nPin] == 0)
	{
		s_pPins[nPin] = new CGPIOPin (nPin, GPIOModeOutput);
		s_bOutput[nPin] = true;
	}
	else if (!s_bOutput[nPin])
	{
		s_pPins[nPin]->SetMode (GPIOModeOutput, FALSE);
		s_bOutput[nPin] = true;
	}
	s_bInput[nPin] = false;

	s_bLevel[nPin] = bHigh;
	s_pPins[nPin]->Write (bHigh ? HIGH : LOW);

	return true;
}

void CGPIO::Release (unsigned nPin)
{
	if (nPin >= MaxPins)
	{
		return;
	}

	if (s_bOutput[nPin])
	{
		// (no pull: what an LED's transistor sees stays off)
		s_pPins[nPin]->SetMode (GPIOModeInput);
		s_bOutput[nPin] = false;
	}
	s_bInput[nPin] = false;
}

// ---------------------------------------------------------------------------
// The wiring tested (the main loop only)

// The pin's object, whatever its mode; 0 if it is no pin of the header, or an output
static CGPIOPin *TestPin (unsigned nPin)
{
	if (nPin >= CGPIO::MaxPins || s_bOutput[nPin])
	{
		return 0;
	}
	if (s_pPins[nPin] == 0)
	{
		s_pPins[nPin] = new CGPIOPin (nPin, GPIOModeInput);
	}
	s_bInput[nPin] = false;		// (Read sets it up again)
	return s_pPins[nPin];
}

u32 CGPIO::Levels (void)
{
	return CGPIOPin::ReadAll () & ((1u << MaxPins) - 1);
}

bool CGPIO::Pull (unsigned nPin, int nPull)
{
	CGPIOPin *pPin = TestPin (nPin);
	if (pPin == 0)
	{
		return false;
	}
	pPin->SetMode (nPull > 0 ? GPIOModeInputPullUp : nPull < 0 ? GPIOModeInputPullDown : GPIOModeInput);
	return true;
}

// SHARED: the pin is driven for a moment, with no interrupt in it; guard: irq off
// CRITICAL (hardware): a pin left driving what it must not; held by: 20 us at the most, interrupts off, and let go again
bool CGPIO::Try (unsigned nPin, bool bHigh, unsigned nMicros, u32 *pLevels)
{
	CGPIOPin *pPin = TestPin (nPin);
	if (pPin == 0 || pLevels == 0)
	{
		return false;
	}
	if (nMicros > MaxTryMicros)
	{
		nMicros = MaxTryMicros;
	}

	pPin->SetMode (GPIOModeInput);
	EnterCritical ();
	pPin->Write (bHigh ? HIGH : LOW);	// (the level it starts at)
	pPin->SetMode (GPIOModeOutput, FALSE);
	CTimer::SimpleusDelay (nMicros);
	*pLevels = Levels ();
	pPin->SetMode (GPIOModeInput, FALSE);
	LeaveCritical ();
	return true;
}

u32 CGPIO::Shorted (u32 nPins)
{
	nPins &= (1u << MaxPins) - 1;		// (the header's)
	s_nShorted |= nPins;
	for (; nPins != 0; nPins &= nPins - 1)
	{
		Release (__builtin_ctz (nPins));	// (if it was an output)
	}
	return s_nShorted;
}

unsigned CGPIO::Watch (unsigned nMicros, u32 *pChanges)
{
	if (pChanges == 0)
	{
		return 0;
	}
	if (nMicros > MaxWatchMicros)
	{
		nMicros = MaxWatchMicros;
	}

	unsigned nReads = 0;
	u32 nLast = Levels ();
	unsigned nStart = CTimer::GetClockTicks ();
	do
	{
		u32 nNow = Levels ();
		for (u32 nChanged = nNow ^ nLast; nChanged != 0; nChanged &= nChanged - 1)
		{
			pChanges[__builtin_ctz (nChanged)]++;
		}
		nLast = nNow;
		nReads++;
	}
	while (CTimer::GetClockTicks () - nStart < nMicros * (CLOCKHZ / 1000000));
	return nReads;
}

// I2C made by hand, open drain: a line is pulled low, or let go to be pulled
// up; never driven high, as a device may hold it low
static const unsigned I2CHalfMicros = 10;	// (50 kHz: slow enough for long wires)
static const unsigned I2CStretchMicros = 500;	// a device may hold SCL low so long

static void Line (CGPIOPin *pPin, bool bHigh)
{
	if (bHigh)
	{
		pPin->SetMode (GPIOModeInput, FALSE);
	}
	else
	{
		pPin->Write (LOW);		// (before it is an output)
		pPin->SetMode (GPIOModeOutput, FALSE);
	}
	CTimer::SimpleusDelay (I2CHalfMicros);
}

static bool ClockHigh (CGPIOPin *pSCL)
{
	Line (pSCL, true);
	unsigned nStart = CTimer::GetClockTicks ();
	while (pSCL->Read () == LOW)
	{
		if (CTimer::GetClockTicks () - nStart > I2CStretchMicros * (CLOCKHZ / 1000000))
		{
			return false;
		}
	}
	return true;
}

int CGPIO::ProbeI2C (unsigned nSDA, unsigned nSCL, unsigned nAddress)
{
	if (nSDA == nSCL || nAddress > 0x7F)
	{
		return -1;
	}
	CGPIOPin *pSDA = TestPin (nSDA);
	CGPIOPin *pSCL = TestPin (nSCL);
	if (pSDA == 0 || pSCL == 0)
	{
		return -1;
	}
	pSDA->SetMode (GPIOModeInputPullUp);
	pSCL->SetMode (GPIOModeInputPullUp);
	CTimer::SimpleusDelay (I2CHalfMicros);
	if (pSDA->Read () == LOW || pSCL->Read () == LOW)
	{
		return -1;
	}

	// a start, the address with "read", a device's answer (SDA low), a stop. A
	// device that answers a read has put its first bit on SDA: the ninth
	// clock's end and a stop at once would find it low, so one byte is read
	// and not acknowledged
	int nResult = -1;
	Line (pSDA, false);
	Line (pSCL, false);
	const unsigned nByte = nAddress << 1 | 1;
	bool bOK = true;
	for (int nBit = 7; bOK && nBit >= 0; nBit--)
	{
		Line (pSDA, (nByte >> nBit & 1) != 0);
		bOK = ClockHigh (pSCL);
		Line (pSCL, false);
	}
	if (bOK)
	{
		Line (pSDA, true);
		bOK = ClockHigh (pSCL);
		bool bAnswer = pSDA->Read () == LOW;
		Line (pSCL, false);
		for (unsigned nBit = 0; bOK && bAnswer && nBit < 9; nBit++)
		{
			bOK = ClockHigh (pSCL);
			Line (pSCL, false);
		}
		if (bOK)
		{
			nResult = bAnswer ? 1 : 0;
		}
	}
	Line (pSDA, false);
	Line (pSCL, true);
	Line (pSDA, true);
	return nResult;
}

unsigned CGPIO::RecoverI2C (void)
{
	static const unsigned SDA = 2, SCL = 3;
#if RASPPI >= 5
	static const TGPIOMode I2CMode = GPIOModeAlternateFunction3;
#else
	static const TGPIOMode I2CMode = GPIOModeAlternateFunction0;
#endif
	CGPIOPin *pSDA = TestPin (SDA);
	CGPIOPin *pSCL = TestPin (SCL);
	if (pSDA == 0 || pSCL == 0)
	{
		return 0;
	}
	pSDA->SetMode (GPIOModeInputPullUp);
	pSCL->SetMode (GPIOModeInputPullUp);
	CTimer::SimpleusDelay (I2CHalfMicros);

	unsigned nResult = (pSDA->Read () == LOW ? 1 : 0) | (pSCL->Read () == LOW ? 2 : 0);
	if (nResult == 1)
	{
		// (nine clocks end any byte: the rest of it and its answer)
		for (unsigned i = 0; i < 9 && pSDA->Read () == LOW; i++)
		{
			Line (pSCL, false);
			ClockHigh (pSCL);
		}
		Line (pSCL, false);		// a stop
		Line (pSDA, false);
		ClockHigh (pSCL);
		Line (pSDA, true);
	}
	nResult |= (pSDA->Read () == LOW ? 4 : 0) | (pSCL->Read () == LOW ? 8 : 0);

	pSDA->SetMode (I2CMode);
	pSDA->SetPullMode (GPIOPullModeUp);
	pSCL->SetMode (I2CMode);
	pSCL->SetPullMode (GPIOPullModeUp);
	return nResult;
}

// ---------------------------------------------------------------------------
// The Pi's own LEDs

// SHARED: the main loop, and the MIDI interrupts (ShowGreen, SetLED); guard: irq off
static volatile bool s_bBooting = false;
static volatile bool s_bGreenMIDI = false;
static volatile int s_nGreenTaken = -1;
static volatile bool s_bGreenLit = false;
static volatile bool s_bLit = false;		// the MIDI LED's flash

// Also from the MIDI interrupt handlers; in a critical section
static void ShowGreen (void)
{
	const bool bLit = s_nGreenTaken >= 0 ? s_nGreenTaken != 0
					     : s_bBooting || (s_bGreenMIDI && s_bLit);
	CActLED *pLED = CActLED::Get ();
	if (pLED == 0 || bLit == s_bGreenLit)
	{
		return;
	}
	s_bGreenLit = bLit;
	if (bLit)
	{
		pLED->On ();
	}
	else
	{
		pLED->Off ();
	}
	TRACE (TraceGPIO, "green_led %s", bLit ? "on" : "off");
}

// The pins are those of Raspberry Pi's device trees (led_pwr). On most models
// the LED is on a chip that only the firmware reaches: some 0.1 ms, so not
// for every note (main loop only)
static void WriteRed (bool bLit)
{
	TRACE (TraceGPIO, "red_led %s", bLit ? "on" : "off");

	unsigned nPin = 0;		// a GPIO of the chip, or
	unsigned nFirmwarePin = 0;	// one of the firmware's
	bool bActiveLow = false;
	switch (CMachineInfo::Get ()->GetMachineModel ())
	{
	case MachineModelAPlus:
	case MachineModelBPlus:
	case MachineModel2B:
		nPin = 35;
		break;

	case MachineModel3B:
		nFirmwarePin = EXP_GPIO_BASE + 7;
		break;

	case MachineModel3APlus:
	case MachineModel3BPlus:
	case MachineModel4B:
	case MachineModelCM4:
		nFirmwarePin = EXP_GPIO_BASE + 2;
		bActiveLow = true;
		break;

	case MachineModel5:
	case MachineModel500:
	case MachineModelCM5:
	case MachineModelCM5Lite:
		nPin = 44;
		bActiveLow = true;
		break;

	default:
		return;
	}

	const unsigned nLevel = bLit != bActiveLow ? HIGH : LOW;
	if (nPin != 0)
	{
		static CGPIOPin *pPin = 0;
		if (pPin == 0)
		{
			pPin = new CGPIOPin (nPin, GPIOModeOutput);
		}
		pPin->Write (nLevel);
	}
	else
	{
		CBcmPropertyTags Tags;
		TPropertyTagGPIOState State;
		State.nGPIO = nFirmwarePin;
		State.nState = nLevel;
		Tags.GetTag (PROPTAG_SET_SET_GPIO_STATE, &State, sizeof State, 8);
	}
}

void CBoardLED::Booting (void)
{
	EnterCritical ();
	s_bBooting = true;
	ShowGreen ();
	LeaveCritical ();
}

void CBoardLED::Booted (void)
{
	EnterCritical ();
	s_bBooting = false;
	ShowGreen ();
	LeaveCritical ();
}

bool CBoardLED::IsBooting (void)
{
	return s_bBooting;
}

void CBoardLED::ShowMIDI (bool bOn)
{
	EnterCritical ();
	s_bGreenMIDI = bOn;
	ShowGreen ();
	LeaveCritical ();
}

void CBoardLED::Take (int nLit)
{
	EnterCritical ();
	s_nGreenTaken = nLit;
	ShowGreen ();
	LeaveCritical ();
}

// The MIDI LED: written directly (not through CGPIO::Write, which may make the pin)
// SHARED: the main loop sets it up and puts it out, the MIDI interrupts light it; guard: irq off
static CGPIOPin *volatile s_pLED = 0;
static volatile unsigned s_nLEDPin = 0;
static volatile unsigned s_nFlashTicks = 0;
static volatile unsigned s_nOffTicks = 0;
static volatile bool s_bActiveLow = false;
static bool s_bHeld = false;			// (Hold: the main loop only)

static void SetLED (bool bLit)
{
	s_bLit = bLit;
	ShowGreen ();
	if (s_pLED == 0)
	{
		return;
	}
	s_bLevel[s_nLEDPin] = bLit != s_bActiveLow;
	s_pLED->Write (bLit != s_bActiveLow ? HIGH : LOW);
	TRACE (TraceGPIO, "midi_led pin=%u %s", s_nLEDPin, bLit ? "on" : "off");
}

void CMIDILED::Configure (unsigned nPin, unsigned nFlashMs, bool bActiveLow)
{
	TRACE (TraceGPIO, "midi_led_config pin=%u flash=%u low=%u", nPin, nFlashMs,
	       bActiveLow ? 1 : 0);

	EnterCritical ();
	if (s_bLit)
	{
		SetLED (false);
	}
	s_nFlashTicks = nFlashMs * (CLOCKHZ / 1000);
	bool bRelease = s_pLED != 0 && nPin != s_nLEDPin;
	s_pLED = 0;
	LeaveCritical ();
	if (bRelease)
	{
		CGPIO::Release (s_nLEDPin);
	}

	if (nPin == 0 || nPin >= CGPIO::MaxPins)
	{
		return;
	}

	if (!CGPIO::Write (nPin, bActiveLow))	// an output, off
	{
		return;
	}

	EnterCritical ();
	if (s_bLit)			// (a message meanwhile, on the Pi's own)
	{
		SetLED (false);
	}
	s_nLEDPin = nPin;
	s_bActiveLow = bActiveLow;
	s_pLED = s_pPins[nPin];
	LeaveCritical ();
}

void CMIDILED::Trigger (void)
{
	if (s_pLED == 0 && !s_bGreenMIDI)
	{
		return;
	}

	s_nOffTicks = CTimer::GetClockTicks () + s_nFlashTicks;
	if (!s_bLit)
	{
		SetLED (true);
	}
}

void CMIDILED::Hold (bool bHold)
{
	s_bHeld = bHold;
	if (bHold)
	{
		EnterCritical ();
		Trigger ();
		LeaveCritical ();
	}
}

void CMIDILED::Update (void)
{
	if (!s_bLit || s_bHeld)
	{
		return;
	}

	EnterCritical ();
	if (s_bLit && (int) (CTimer::GetClockTicks () - s_nOffTicks) >= 0)
	{
		SetLED (false);
	}
	LeaveCritical ();
}

// ---------------------------------------------------------------------------
// The fault LED (main loop only)

static const unsigned BlinkTicks = 250 * (CLOCKHZ / 1000);	// in safe mode

static unsigned s_nFaultPin = 0;
static unsigned s_nHoldTicks = 0;
static bool s_bFaultActiveLow = false;
static bool s_bFaultLit = false;
static CFaultLED::TState s_FaultState = CFaultLED::StateNormal;
static bool s_bError = false;
static unsigned s_nErrorTicks = 0;		// the last error
static bool s_bFaultBoard = false;		// the Pi's red LED too
static bool s_bFault = false;			// any of them now, since
static unsigned s_nFaultTicks = 0;
static int s_nRedLit = -1;			// (-1: as the firmware left it)

static void ShowRed (unsigned nNow)
{
	const bool bFault = s_bError || s_FaultState != CFaultLED::StateNormal;
	if (bFault && !s_bFault)
	{
		s_nFaultTicks = nNow;
	}
	s_bFault = bFault;
	if (!s_bFaultBoard)
	{
		return;
	}
	const bool bLit = bFault ? (nNow - s_nFaultTicks) / BlinkTicks % 2 == 0
				 : CBoardLED::IsBooting ();
	if (s_nRedLit != (bLit ? 1 : 0))
	{
		s_nRedLit = bLit ? 1 : 0;
		WriteRed (bLit);
	}
}

static void SetFaultLED (bool bLit)
{
	if (s_nFaultPin == 0 || bLit == s_bFaultLit)
	{
		return;
	}
	s_bFaultLit = bLit;
	CGPIO::Write (s_nFaultPin, bLit != s_bFaultActiveLow);
	TRACE (TraceGPIO, "fault_led pin=%u %s", s_nFaultPin, bLit ? "on" : "off");
}

void CFaultLED::Configure (unsigned nPin, unsigned nHoldMs, bool bActiveLow, bool bBoard)
{
	TRACE (TraceGPIO, "fault_led_config pin=%u hold=%u low=%u", nPin, nHoldMs,
	       bActiveLow ? 1 : 0);

	SetFaultLED (false);
	s_nFaultPin = 0;
	s_nHoldTicks = nHoldMs * (CLOCKHZ / 1000);
	s_bFaultBoard = bBoard;
	if (nPin == 0 || nPin >= CGPIO::MaxPins)
	{
		return;
	}

	s_bFaultActiveLow = bActiveLow;
	if (!CGPIO::Write (nPin, bActiveLow))	// an output, off
	{
		return;
	}
	s_nFaultPin = nPin;
	s_bFaultLit = false;
	Update ();
}

unsigned CFaultLED::GetPin (void)
{
	return s_nFaultPin;
}

void CFaultLED::Error (void)
{
	s_bError = true;
	s_nErrorTicks = CTimer::GetClockTicks ();
	Update ();
}

void CFaultLED::SetState (TState State)
{
	s_FaultState = State;
	s_bError = false;
	Update ();
}

void CFaultLED::Update (void)
{
	unsigned nNow = CTimer::GetClockTicks ();
	if (s_bError && s_nHoldTicks != 0 && nNow - s_nErrorTicks >= s_nHoldTicks)
	{
		s_bError = false;
	}
	ShowRed (nNow);

	switch (s_FaultState)
	{
	case StateFailed:
		SetFaultLED (true);
		break;

	case StateSafe:
		SetFaultLED ((nNow / BlinkTicks) % 2 == 0);
		break;

	default:
		SetFaultLED (s_bError);
		break;
	}
}
