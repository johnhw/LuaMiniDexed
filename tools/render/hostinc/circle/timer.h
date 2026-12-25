// host stand-in for Circle's timer, and its boolean type
#pragma once
#include <chrono>
typedef bool boolean;
#define CLOCKHZ 1000000
struct CTimer { static CTimer *Get () { static CTimer t; return &t; }
	unsigned long long GetClockTicks () { return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now ().time_since_epoch ()).count (); } };
