#pragma once
#include <chrono>
#include <circle/types.h>
#define CLOCKHZ 1000000
struct CTimer
{
	static CTimer *Get (void) { static CTimer t; return &t; }
	void MsDelay (unsigned) {}
	static unsigned GetClockTicks (void)
	{
		return std::chrono::duration_cast<std::chrono::microseconds> (std::chrono::steady_clock::now ().time_since_epoch ()).count ();
	}
};
