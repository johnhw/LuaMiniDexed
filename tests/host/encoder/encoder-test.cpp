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

static void RunTo (double Time)
{
	for (; s_nNext < s_Edges.size () && s_Edges[s_nNext].Time <= Time; s_nNext++)
	{
		s_nLevels ^= 1u << s_Edges[s_nNext].nPin;
		s_nEvents |= 1u << s_Edges[s_nNext].nPin;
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

bool CLuaAPI::PushRaw (unsigned, unsigned, const uint8_t *pData, size_t)
{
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
	}	// (the manager's own check: no pin left connected)
	return nFailed != 0;
}
