// host stand-in for Circle's timer
#pragma once
#include <chrono>
#define CLOCKHZ 1000000
struct CTimer { static CTimer *Get () { static CTimer t; return &t; }
	unsigned long long GetClockTicks () { return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now ().time_since_epoch ()).count (); } };
