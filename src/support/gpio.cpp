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
#include <circle/gpiopin.h>
#include <circle/timer.h>
#include <circle/synchronize.h>

static CGPIOPin *s_pPins[CGPIO::MaxPins];
static bool s_bInput[CGPIO::MaxPins];		// set up as one (Read)
static bool s_bOutput[CGPIO::MaxPins];
static volatile bool s_bLevel[CGPIO::MaxPins];	// an output's level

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

bool CGPIO::Write (unsigned nPin, bool bHigh)
{
	if (nPin >= MaxPins)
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

// The MIDI LED: its pin is used from the MIDI interrupt handlers, so it is
// written directly (not through CGPIO::Write, which may make the pin)
static CGPIOPin *volatile s_pLED = 0;
static volatile unsigned s_nLEDPin = 0;
static volatile unsigned s_nFlashTicks = 0;
static volatile unsigned s_nOffTicks = 0;
static volatile bool s_bLit = false;
static volatile bool s_bActiveLow = false;
static bool s_bHeld = false;			// (Hold: the main loop only)

static void SetLED (bool bLit)
{
	s_bLit = bLit;
	s_bLevel[s_nLEDPin] = bLit != s_bActiveLow;
	s_pLED->Write (bLit != s_bActiveLow ? HIGH : LOW);
	TRACE (TraceGPIO, "midi_led pin=%u %s", s_nLEDPin, bLit ? "on" : "off");
}

void CMIDILED::Configure (unsigned nPin, unsigned nFlashMs, bool bActiveLow)
{
	TRACE (TraceGPIO, "midi_led_config pin=%u flash=%u low=%u", nPin, nFlashMs,
	       bActiveLow ? 1 : 0);

	EnterCritical ();
	if (s_pLED != 0 && s_bLit)
	{
		SetLED (false);
	}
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

	CGPIO::Write (nPin, bActiveLow);	// an output, off

	EnterCritical ();
	s_nLEDPin = nPin;
	s_nFlashTicks = nFlashMs * (CLOCKHZ / 1000);
	s_bActiveLow = bActiveLow;
	s_bLit = false;
	s_pLED = s_pPins[nPin];
	LeaveCritical ();
}

void CMIDILED::Trigger (void)
{
	if (s_pLED == 0)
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
	if (s_pLED == 0 || !s_bLit || s_bHeld)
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

void CFaultLED::Configure (unsigned nPin, unsigned nHoldMs, bool bActiveLow)
{
	TRACE (TraceGPIO, "fault_led_config pin=%u hold=%u low=%u", nPin, nHoldMs,
	       bActiveLow ? 1 : 0);

	SetFaultLED (false);
	s_nFaultPin = 0;
	if (nPin == 0 || nPin >= CGPIO::MaxPins)
	{
		return;
	}

	s_nHoldTicks = nHoldMs * (CLOCKHZ / 1000);
	s_bFaultActiveLow = bActiveLow;
	CGPIO::Write (nPin, bActiveLow);	// an output, off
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
	if (s_nFaultPin == 0)
	{
		return;
	}

	unsigned nNow = CTimer::GetClockTicks ();
	if (s_bError && s_nHoldTicks != 0 && nNow - s_nErrorTicks >= s_nHoldTicks)
	{
		s_bError = false;
	}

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
