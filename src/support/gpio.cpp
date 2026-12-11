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

	if (s_pPins[nPin] == 0)
	{
		s_pPins[nPin] = new CGPIOPin (nPin, GPIOModeInputPullUp);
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

	s_bLevel[nPin] = bHigh;
	s_pPins[nPin]->Write (bHigh ? HIGH : LOW);

	return true;
}

// The MIDI LED: its pin is used from the MIDI interrupt handlers, so it is
// written directly (not through CGPIO::Write, which may make the pin)
static CGPIOPin *volatile s_pLED = 0;
static volatile unsigned s_nLEDPin = 0;
static volatile unsigned s_nFlashTicks = 0;
static volatile unsigned s_nOffTicks = 0;
static volatile bool s_bLit = false;
static volatile bool s_bActiveLow = false;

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
	s_pLED = 0;
	LeaveCritical ();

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

void CMIDILED::Update (void)
{
	if (s_pLED == 0 || !s_bLit)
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
