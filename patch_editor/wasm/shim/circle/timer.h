// The browser build's stand-in for Circle's timer (synth.h's millis: the
// compressor's, which MiniDexed does not use) and Circle's boolean type
#ifndef _circle_timer_h
#define _circle_timer_h
#include <stdint.h>
#include <circle/types.h>
#define CLOCKHZ 1000000
class CTimer
{
public:
	static CTimer *Get (void) { static CTimer s_Timer; return &s_Timer; }
	uint64_t GetClockTicks (void) const { return 0; }
};
#endif
