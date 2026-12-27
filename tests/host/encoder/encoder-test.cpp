//
// encoder-test.cpp
//
// src/core/encoder.cpp and Circle's gpiomanager.cpp on two simulated pins, in
// simulated time (us). A pin's edge sets its bit in the event register; while
// one is set an interrupt comes, some us late. Every access to a register
// takes time, in which the contacts go on bouncing.
//
#include "encoder.h"
#include "luaapi.h"
#include <algorithm>
#include <assert.h>
#include <math.h>
#include <random>
#include <stdio.h>
#include <vector>

static const unsigned ClockPin = 5, DataPin = 6;
static const double AccessTime = 0.1;		// a register's

struct TEdge { double Time; unsigned nPin; };	// the pin's level turns over

static std::vector<TEdge> s_Edges;		// in order
static size_t s_nNext;				// the next of them
static double s_Now;
static u32 s_nLevels = 1u << ClockPin | 1u << DataPin;
static u32 s_nEvents;				// ARM_GPIO_GPEDS0
static int s_nForward, s_nBack;			// the steps made
static int s_nStorms;				// times it said that it is off
static u32 s_nEnabled;				// the pins whose edges are looked for

// Edges without a pause on a pin as its interrupt is switched on: as many
// interrupts as it takes, at once or as soon as they are let in
static bool s_bStorm;
static unsigned s_nCritical;
static CGPIOPin *s_pStorm;

void EnterCritical (void)
{
	s_nCritical++;
}

void LeaveCritical (void)
{
	assert (s_nCritical > 0);
	if (--s_nCritical == 0 && s_pStorm != 0)
	{
		CGPIOPin *pPin = s_pStorm;
		s_pStorm = 0;
		for (unsigned i = 0; i < 1000 && (pPin->m_bOn[0] || pPin->m_bOn[1]); i++)
		{
			s_nCritical++;		// (an interrupt handler's)
			pPin->InterruptHandler ();
			s_nCritical--;
		}
	}
}

void CGPIOPin::Storm (CGPIOPin *pPin)
{
	if (s_bStorm)
	{
		s_pStorm = pPin;
		EnterCritical ();
		LeaveCritical ();
	}
}

static void RunTo (double Time)
{
	for (; s_nNext < s_Edges.size () && s_Edges[s_nNext].Time <= Time; s_nNext++)
	{
		s_nLevels ^= 1u << s_Edges[s_nNext].nPin;
		s_nEvents |= 1u << s_Edges[s_nNext].nPin & s_nEnabled;
	}
	s_Now = Time;
}

u32 read32 (u32 nAddress)
{
	RunTo (s_Now + AccessTime);
	return nAddress == ARM_GPIO_GPEDS0 ? s_nEvents : 0;
}

void write32 (u32 nAddress, u32 nValue)
{
	RunTo (s_Now + AccessTime);
	if (nAddress == ARM_GPIO_GPEDS0)
	{
		s_nEvents &= ~nValue;
	}
}

unsigned CTimer::GetClockTicks (void)
{
	return (unsigned) s_Now;
}

void CGPIOPin::SetOn (unsigned n, bool bOn)
{
	m_bOn[n] = bOn;
	s_nEnabled = (s_nEnabled & ~m_nRegMask) | (m_bOn[0] || m_bOn[1] ? m_nRegMask : 0);
}

unsigned CGPIOPin::Read (void)
{
	RunTo (s_Now + AccessTime);
	return s_nLevels >> m_nPin & 1;
}

void CGPIOPin::ConnectInterrupt (TGPIOInterruptHandler *pHandler, void *pParam, boolean bAutoAck)
{
	m_pHandler = pHandler;
	m_pParam = pParam;
	m_bAutoAck = bAutoAck;
	m_pManager->ConnectInterrupt (this);
}

void CGPIOPin::DisconnectInterrupt (void)
{
	m_pManager->DisconnectInterrupt (this);
}

void CGPIOPin::AcknowledgeInterrupt (void)
{
	assert (!m_bAutoAck);
	write32 (ARM_GPIO_GPEDS0, m_nRegMask);
}

bool CLuaAPI::PushRaw (unsigned, unsigned, const uint8_t *pData, size_t nLength)
{
	if (pData[0] == MD_UI_STORM)
	{
		assert (nLength == 2 && pData[1] == 1);
		s_nStorms++;
		return true;
	}
	((s8) pData[2] > 0 ? s_nForward : s_nBack)++;
	return true;
}

// nDetents (of 4 transitions) either way at random, TurnMs each, contacts
// bouncing for up to BounceUs, interrupts about LatencyUs late. Returns
// how many gave other than the steps due
static int Turn (CInterruptSystem *pInterrupt, unsigned nTransitions, double TurnMs,
		 double BounceUs, double LatencyUs, int nDetents)
{
	static const unsigned States[5] = { 3, 1, 0, 2, 3 };	// forward (bit 1: clock)
	std::mt19937 Random (1);
	std::uniform_real_distribution<double> U (0, 1);
	auto Gap = [&] { return 0.3 * pow (333, U (Random)); };	// 0.3 to 100 us
	int nWrong = 0;

	for (int i = 0; i < nDetents; i++)
	{
		bool bForward = U (Random) < 0.5;
		s_Edges.clear ();
		s_nNext = 0;
		double Start = s_Now;
		for (unsigned k = 1; k <= 4; k++)
		{
			unsigned nChanged = bForward ? States[k] ^ States[k - 1]
						     : States[4 - k] ^ States[5 - k];
			unsigned nPin = nChanged == 2 ? ClockPin : DataPin;
			double First = Start + TurnMs * 1000 * k / 5, Time = First;
			s_Edges.push_back ({ Time, nPin });
			// an even number of bounces: it settles at the new level
			double Until = First + BounceUs * U (Random);
			for (unsigned n = 0; Time < Until || n % 2 != 0; n++)
			{
				Time += Gap ();
				s_Edges.push_back ({ Time, nPin });
			}
		}
		std::sort (s_Edges.begin (), s_Edges.end (),
			   [] (const TEdge &a, const TEdge &b) { return a.Time < b.Time; });

		s_nForward = s_nBack = 0;
		while (s_nEvents != 0 || s_nNext < s_Edges.size ())
		{
			if (s_nEvents != 0)
			{
				RunTo (s_Now + LatencyUs * (0.5 + U (Random)));
				pInterrupt->Fire ();
			}
			else
			{
				RunTo (s_Edges[s_nNext].Time);
			}
		}
		RunTo (std::max (s_Now, Start + TurnMs * 1000));

		// A quarter step encoder's bounces are steps there and back
		int nDue = 4 / (int) nTransitions * (bForward ? 1 : -1);
		bool bThereAndBack = s_nForward != 0 && s_nBack != 0;
		if (s_nForward - s_nBack != nDue || (nTransitions != 1 && bThereAndBack))
		{
			nWrong++;
		}
	}
	return nWrong;
}

// A signal on the clock pin, PeriodUs from edge to edge, for Ms: how many
// interrupts come of it
static unsigned Signal (CInterruptSystem *pInterrupt, double PeriodUs, double Ms)
{
	s_Edges.clear ();
	s_nNext = 0;
	for (double Time = s_Now + PeriodUs; Time < s_Now + Ms * 1000; Time += PeriodUs)
	{
		s_Edges.push_back ({ Time, ClockPin });
	}
	unsigned nInterrupts = 0;
	while (s_nEvents != 0 || s_nNext < s_Edges.size ())
	{
		if (s_nEvents != 0)
		{
			RunTo (s_Now + 1);
			pInterrupt->Fire ();
			nInterrupts++;
		}
		else
		{
			RunTo (s_Edges[s_nNext].Time);
		}
	}
	return nInterrupts;
}

static int Check (const char *pWhat, bool bOK)
{
	printf ("%s%s\n", bOK ? "" : "FAILED: ", pWhat);
	return bOK ? 0 : 1;
}

int main (void)
{
	int nFailed = 0;
	CInterruptSystem Interrupt;
	{
		CGPIOManager Manager (&Interrupt);
		Manager.Initialize ();
		CControlEncoder::Initialize (&Manager);

		static const int Detents = 3000;
		static const struct { double TurnMs, BounceUs, LatencyUs; } Cases[] =
		{
			{ 60, 0, 2 }, { 60, 200, 2 }, { 60, 1000, 2 }, { 200, 5000, 2 },
			{ 10, 1000, 2 }, { 60, 1000, 10 }, { 60, 1000, 100 },
		};
		for (unsigned nTransitions : { 4, 2, 1 })
		{
			for (auto &c : Cases)
			{
				CControlEncoder::Set (0, ClockPin, DataPin, nTransitions);
				int nWrong = Turn (&Interrupt, nTransitions, c.TurnMs, c.BounceUs,
						   c.LatencyUs, Detents);
				printf ("%s%u transitions, %3.0f ms a detent, bounce %4.0f us, latency %3.0f us: "
					"%d of %d wrong\n", nWrong != 0 ? "FAILED: " : "", nTransitions,
					c.TurnMs, c.BounceUs, c.LatencyUs, nWrong, Detents);
				nFailed += nWrong != 0;
				CControlEncoder::Set (0, 0, 0, 4);
			}
		}

		// A signal on a pin: switched off, or core 0 has time for nothing else
		// (no knob above was: its storms would be counted)
		nFailed += Check ("a knob is never switched off", s_nStorms == 0);
		CControlEncoder::Set (0, ClockPin, DataPin, 4);
		unsigned nCount = Signal (&Interrupt, 0.17, 50);	// (a DAC's bit clock, 3 MHz)
		nFailed += Check ("a clock on a pin: off", s_nStorms == 1 && nCount < 450);
		nFailed += Check ("it stays off", Signal (&Interrupt, 0.17, 50) == 0 && s_nStorms == 1);
		CControlEncoder::Set (0, ClockPin, DataPin, 4);
		s_nLevels |= 1u << ClockPin;
		int nWrong = Turn (&Interrupt, 4, 60, 1000, 2, 100);
		nFailed += Check ("set again, it turns", nWrong <= 1);	(void) nWrong;
		CControlEncoder::Set (0, 0, 0, 4);
		nFailed += Check ("nothing is left on", s_nEnabled == 0);
		s_nStorms = 0;
		s_bStorm = true;
		CControlEncoder::Set (0, ClockPin, DataPin, 4);
		s_bStorm = false;
		nFailed += Check ("edges without a pause as it is set up: off", s_nStorms == 1 && s_nEnabled == 0);
		CControlEncoder::Set (0, 0, 0, 4);
		s_nStorms = 1;
		CControlEncoder::SetStorm (0, 10);
		CControlEncoder::Set (0, ClockPin, DataPin, 4);
		nFailed += Check ("with no limit: never off", Signal (&Interrupt, 10, 50) > 4000 && s_nStorms == 1);
		CControlEncoder::Set (0, 0, 0, 4);
	}	// (the manager's own check: no pin left connected)
	return nFailed != 0;
}
