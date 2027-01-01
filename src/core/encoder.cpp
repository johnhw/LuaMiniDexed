//
// encoder.cpp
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
#include "encoder.h"
#include "gpio.h"
#include "luaapi.h"
#include "trace.h"
#include <circle/synchronize.h>
#include <circle/timer.h>
#include <assert.h>

static CGPIOManager *s_pManager = 0;
static unsigned s_nEventDevice = 0;
// SHARED: core 0 sets, the GPIO interrupt reads; guard: irq off + atomic
static CControlEncoder *s_pEncoders[CControlEncoder::MaxEncoders];
// (a knob spun by hand makes some 50 in 10 ms, its contacts' bounces included)
static volatile unsigned s_nStormEdges = 400;
static volatile unsigned s_nStormMicros = 10000;

void CControlEncoder::Initialize (CGPIOManager *pManager)
{
	s_pManager = pManager;
	s_nEventDevice = CLuaAPI::RegisterDevice ("ui");
}

bool CControlEncoder::Set (unsigned nIndex, unsigned nClock, unsigned nData, unsigned nTransitions)
{
	if (nIndex >= MaxEncoders)
	{
		return false;
	}

	CControlEncoder *pOld = s_pEncoders[nIndex];
	if (   pOld != 0 && pOld->m_nClockPin == nClock && pOld->m_nDataPin == nData
	    && pOld->m_nTransitions == nTransitions && !pOld->m_bOff)
	{
		return true;		// as it is
	}

	TRACE (TraceGPIO, "encoder %u clock=%u data=%u transitions=%u", nIndex + 1, nClock,
	       nData, nTransitions);

	EnterCritical ();
	s_pEncoders[nIndex] = 0;
	LeaveCritical ();
	delete pOld;		// its interrupts go

	if (nClock == 0)
	{
		return true;
	}
	if (   s_pManager == 0 || !CGPIO::IsPin (nClock) || !CGPIO::IsPin (nData) || nClock == nData
	    || (nTransitions != 1 && nTransitions != 2 && nTransitions != 4))
	{
		return false;
	}

	// Another slot's pins are freed first (a GPIO pin takes one interrupt
	// handler): the settings swapped two encoders' pins, say, and the
	// other slot is set next
	for (unsigned i = 0; i < MaxEncoders; i++)
	{
		CControlEncoder *pOther = s_pEncoders[i];
		if (   pOther != 0
		    && (   pOther->m_nClockPin == nClock || pOther->m_nClockPin == nData
			|| pOther->m_nDataPin == nClock || pOther->m_nDataPin == nData))
		{
			EnterCritical ();
			s_pEncoders[i] = 0;
			LeaveCritical ();
			delete pOther;
		}
	}

	CControlEncoder *pNew = new CControlEncoder (nIndex, nClock, nData, nTransitions);
	EnterCritical ();
	s_pEncoders[nIndex] = pNew;
	LeaveCritical ();

	return true;
}

void CControlEncoder::Feed (unsigned nIndex, unsigned nClock, unsigned nData)
{
	if (nIndex < MaxEncoders && s_pEncoders[nIndex] != 0)
	{
		if (!s_pEncoders[nIndex]->m_bOff)
		{
			s_pEncoders[nIndex]->Step ((nClock ? 2 : 0) | (nData ? 1 : 0));
			EnterCritical ();	// (as its interrupt handler)
			s_pEncoders[nIndex]->CountEdge ();
			LeaveCritical ();
		}
	}
}

void CControlEncoder::SetStorm (unsigned nEdges, unsigned nMs)
{
	s_nStormEdges = nEdges;
	s_nStormMicros = (nMs == 0 ? 1 : nMs > 1000 ? 1000 : nMs) * 1000;
}

CControlEncoder::CControlEncoder (unsigned nIndex, unsigned nClock, unsigned nData,
				  unsigned nTransitions)
:	m_nIndex (nIndex),
	m_nClockPin (nClock),
	m_nDataPin (nData),
	m_nTransitions (nTransitions),
	m_Clock (nClock, GPIOModeInputPullUp, s_pManager),
	m_Data (nData, GPIOModeInputPullUp, s_pManager),
	m_nState ((m_Clock.Read () ? 2 : 0) | (m_Data.Read () ? 1 : 0)),
	m_nCount (0),
	m_nStormStart (CTimer::GetClockTicks ()),
	m_nStormEdges (0),
	m_bOff (false)
{
	m_Clock.ConnectInterrupt (ClockHandler, this, FALSE);	// (acknowledged there)
	m_Data.ConnectInterrupt (DataHandler, this, FALSE);
	EnterCritical ();		// (a storm at once would switch off one not on yet)
	m_Clock.EnableInterrupt (GPIOInterruptOnFallingEdge);
	m_Clock.EnableInterrupt2 (GPIOInterruptOnRisingEdge);
	m_Data.EnableInterrupt (GPIOInterruptOnFallingEdge);
	m_Data.EnableInterrupt2 (GPIOInterruptOnRisingEdge);
	LeaveCritical ();
}

CControlEncoder::~CControlEncoder (void)
{
	EnterCritical ();		// (its interrupt handler may switch it off)
	if (!m_bOff)
	{
		SwitchOff ();
	}
	LeaveCritical ();
	m_Clock.DisconnectInterrupt ();
	m_Data.DisconnectInterrupt ();
}

void CControlEncoder::SwitchOff (void)
{
	m_bOff = true;
	m_Clock.DisableInterrupt2 ();
	m_Clock.DisableInterrupt ();
	m_Data.DisableInterrupt2 ();
	m_Data.DisableInterrupt ();
}

// Each interrupt (the handler): too many in a while, and it is switched off
// CRITICAL (stall): a pin that floats stops the main loop with its interrupts; held by: too many edges switch it off; a slot is emptied, interrupts off, before its delete
void CControlEncoder::CountEdge (void)
{
	unsigned nNow = CTimer::GetClockTicks ();
	if (nNow - m_nStormStart >= s_nStormMicros * (CLOCKHZ / 1000000))
	{
		m_nStormStart = nNow;
		m_nStormEdges = 0;
	}
	if (++m_nStormEdges > s_nStormEdges && s_nStormEdges != 0 && !m_bOff)
	{
		SwitchOff ();
		m_Clock.AcknowledgeInterrupt ();	// (what came meanwhile)
		m_Data.AcknowledgeInterrupt ();
		u8 Data[] = { MD_UI_STORM, (u8) (m_nIndex + 1) };
		CLuaAPI::PushRaw (s_nEventDevice, MD_EV_UI, Data, sizeof Data);
	}
}

// The interrupts are acknowledged before the pins are read. Circle does it after
// the handler: a contact that bounced once more in between lost that edge, and
// the level read stayed wrong until the next one (steps missed, or back)
void CControlEncoder::ClockHandler (void *pParam)
{
	CControlEncoder *pThis = static_cast<CControlEncoder *> (pParam);
	assert (pThis != 0);
	pThis->m_Clock.AcknowledgeInterrupt ();
	pThis->ReadPins ();
	pThis->CountEdge ();
}

void CControlEncoder::DataHandler (void *pParam)
{
	CControlEncoder *pThis = static_cast<CControlEncoder *> (pParam);
	assert (pThis != 0);
	pThis->m_Data.AcknowledgeInterrupt ();
	pThis->ReadPins ();
	pThis->CountEdge ();
}

void CControlEncoder::ReadPins (void)
{
	Step ((m_Clock.Read () ? 2 : 0) | (m_Data.Read () ? 1 : 0));
}

// Quadrature: the change from the last levels to these is a step forward
// (+1), back (-1) or none (no change, or a bounce that skipped a state)
void CControlEncoder::Step (unsigned nLevels)
{
	static const int Delta[16] = { 0, -1, 1, 0, 1, 0, 0, -1, -1, 0, 0, 1, 0, 1, -1, 0 };

	m_nState = ((m_nState << 2) | (nLevels & 3)) & 15;
	m_nCount += Delta[m_nState];

	// A full step rests with both levels high: there, a detent if most of
	// it was seen, and the count from 0 whatever was missed (a transition
	// lost to a late interrupt put every later detent out of step)
	bool bRest = m_nTransitions == 4 && nLevels == 3;
	int nNeeded = bRest ? 2 : (int) m_nTransitions;
	int nSteps = m_nCount >= nNeeded ? 1 : m_nCount <= -nNeeded ? -1 : 0;
	if (nSteps != 0 || bRest)
	{
		m_nCount = 0;
	}
	if (nSteps == 0)
	{
		return;
	}

	u8 Data[] = { MD_UI_CONTROL, (u8) (m_nIndex + 1), (u8) (s8) nSteps };	// (Lua's slot, from 1)
	CLuaAPI::PushRaw (s_nEventDevice, MD_EV_UI, Data, sizeof Data);
}
